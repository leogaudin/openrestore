import Foundation
import Kandinsky
import Models
import Pipeline

public enum Model: String, CaseIterable, Sendable, Identifiable {
    case recommended, fast

    public var id: String { rawValue }
    public var name: String { self == .recommended ? "Best (Kandinsky)" : "Fast (Real-ESRGAN)" }
    /// The file or folder it needs, inside the models folder.
    var item: String { self == .recommended ? "kandinsky-imagesr-2.0-4bit-mlx" : "RealESRGAN-x4plus.mlpackage" }
}

/// Enlarges pixels. The app uses `Engine`; tests stand in for it.
public protocol Upscaling: Sendable {
    func upscale(_ image: RGBImage, model: Model, creativity: Int,
                 progress: @escaping @Sendable (Int, Int) -> Void) async throws -> RGBImage
}

public struct MissingModel: Error, LocalizedError {
    public let path: String
    public var errorDescription: String? { "The model isn't installed. It goes in \(path)." }
}

/// Loads each model once and runs one photo at a time, off the main thread.
public actor Engine: Upscaling {
    private let folder: URL
    private var kandinsky: KandinskyUpscaler?
    private var fast: FastUpscaler?

    public init(modelsFolder: URL) {
        folder = modelsFolder
    }

    public func upscale(_ image: RGBImage, model: Model, creativity: Int,
                        progress: @escaping @Sendable (Int, Int) -> Void) async throws -> RGBImage {
        let url = folder.appendingPathComponent(model.item)
        guard FileManager.default.fileExists(atPath: url.path) else { throw MissingModel(path: url.path) }
        switch model {
        case .recommended:
            let upscaler = try kandinsky ?? KandinskyUpscaler(folder: url)
            kandinsky = upscaler
            return try upscaler.upscale(image, creativity: creativity, progress: progress)
        case .fast:
            if fast == nil { fast = try await FastUpscaler(package: url) }
            return try fast!.upscale(image, progress: progress)
        }
    }
}
