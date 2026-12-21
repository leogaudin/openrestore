import Foundation
import Kandinsky
import Models
import Pipeline
import SeedVR2

/// Enlarges pixels. The app uses `Engine`; tests stand in for it.
public protocol Upscaling: Sendable {
    /// `refining` is told when a model starts and stops redoing part of the picture.
    func upscale(_ image: RGBImage, model: Model, creativity: Int,
                 progress: @escaping @Sendable (Int, Int) -> Void,
                 refining: @escaping @Sendable (Bool) -> Void) async throws -> RGBImage
}

public struct MissingModel: Error, LocalizedError {
    public let name: String
    public var errorDescription: String? { "Download \(name) first." }
}

/// Loads each model once and runs one photo at a time, off the main thread.
public actor Engine: Upscaling {
    private let folder: URL
    /// The last model used, kept loaded. Only one, to hold memory down.
    private var loaded: (id: Model.ID, upscaler: Loaded)?

    private enum Loaded {
        case kandinsky(KandinskyUpscaler)
        case seedvr2(SeedVR2Upscaler)
        case fast(FastUpscaler)
    }

    public init(modelsFolder: URL) {
        folder = modelsFolder
    }

    public func upscale(_ image: RGBImage, model: Model, creativity: Int,
                        progress: @escaping @Sendable (Int, Int) -> Void,
                        refining: @escaping @Sendable (Bool) -> Void) async throws -> RGBImage {
        let files = model.files.map { folder.appending(path: $0.location) }
        guard files.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
            throw MissingModel(name: model.name)
        }
        if loaded?.id != model.id {
            loaded = nil
            let home = folder.appending(path: model.files[0].repository.split(separator: "/").last!)
            switch model.engine {
            case .kandinsky(let transformer):
                loaded = (model.id, .kandinsky(try KandinskyUpscaler(folder: home, transformer: transformer)))
            case .seedvr2(let bits):
                loaded = (model.id, .seedvr2(try SeedVR2Upscaler(folder: home, bits: bits)))
            case .realESRGAN(let package):
                loaded = (model.id, .fast(try await FastUpscaler(package: home.appending(path: package))))
            }
        }
        switch loaded!.upscaler {
        case .kandinsky(let upscaler): return try upscaler.upscale(image, creativity: creativity, progress: progress)
        case .seedvr2(let upscaler): return try upscaler.upscale(image, progress: progress, refining: refining)
        case .fast(let upscaler): return try upscaler.upscale(image, progress: progress)
        }
    }
}

extension Model {
    /// How many tiles a photo of this size is cut into.
    func tileCount(width: Int, height: Int) -> Int {
        let tiler = switch engine {
        case .kandinsky: KandinskyUpscaler.tiler
        case .seedvr2: SeedVR2Upscaler.tiler
        case .realESRGAN: FastUpscaler.tiler
        }
        return tiler.tileCount(width: width, height: height)
    }
}
