import CoreGraphics
import Foundation
import Observation
import Pipeline

/// One photo in the window.
@MainActor @Observable
public final class Item: Identifiable {
    public nonisolated let id = UUID()
    public nonisolated let url: URL
    let photo: Photo
    public let before: CGImage
    public fileprivate(set) var after: CGImage?
    fileprivate var result: RGBImage?
    /// Between 0 and 1 while this photo is being worked on.
    public fileprivate(set) var progress: Double?
    /// The largest face's surroundings, in pixels of the original: what a preview restores and the zoom shows.
    public let face: CGRect?
    /// The face area restored on its own, while the whole photo hasn't been.
    public fileprivate(set) var preview: CGImage?

    public var name: String { url.lastPathComponent }
    public var size: String { "\(photo.image.width)×\(photo.image.height)" }

    fileprivate init(url: URL) throws {
        self.url = url
        photo = try Photo(contentsOf: url)
        before = try photo.makeCGImage(photo.image)
        let image = photo.image
        face = try photo.faces().first.map { Item.area(around: $0, in: image) }
    }

    /// A square with room around a face, kept inside the image.
    static func area(around face: CGRect, in image: RGBImage) -> CGRect {
        let side = min(Int(max(face.width, face.height) * 1.8), min(image.width, image.height, 256))
        let left = min(max(Int(face.midX) - side / 2, 0), image.width - side)
        let top = min(max(Int(face.midY) - side / 2, 0), image.height - side)
        return CGRect(x: left, y: top, width: side, height: side)
    }

    /// The name offered when exporting: the original's, marked as restored, in a format that can be written.
    public var exportName: String {
        let ext = photo.outputType.preferredFilenameExtension ?? url.pathExtension
        return url.deletingPathExtension().lastPathComponent + " restored." + ext
    }
}

/// What the window shows and does.
@MainActor @Observable
public final class Session {
    public private(set) var items: [Item] = []
    public var selection: Item.ID?
    public var model = Model.recommended
    public var size = OutputSize.times(4)
    /// 0 stays closest to the original; 8 adds the most.
    public var creativity = 0
    public var message: String?
    public var isWorking: Bool { task != nil }
    public var selected: Item? { items.first { $0.id == selection } }

    /// The size the selected photo would come out at.
    public var resultSize: (width: Int, height: Int)? {
        selected.map { size.pixels(width: $0.photo.image.width, height: $0.photo.image.height, isPro: true) }
    }

    private let engine: any Upscaling
    private var task: Task<Void, Never>?

    public init(engine: any Upscaling) {
        self.engine = engine
    }

    public func add(_ urls: [URL]) {
        var unreadable: [String] = []
        for url in urls where !items.contains(where: { $0.url == url }) {
            do {
                let item = try Item(url: url)
                items.append(item)
                selection = selection ?? item.id
            } catch {
                unreadable.append(url.lastPathComponent)
            }
        }
        if !unreadable.isEmpty { message = "Couldn't open \(unreadable.joined(separator: ", "))." }
    }

    public func restoreSelected() {
        guard task == nil, let item = selected else { return }
        let (model, creativity, image) = (model, creativity, item.photo.image)
        let target = size.pixels(width: image.width, height: image.height, isPro: true)
        item.progress = 0
        task = Task {
            defer {
                item.progress = nil
                task = nil
            }
            do {
                let result = try await engine.upscale(image, model: model, creativity: creativity) { done, total in
                    Task { @MainActor in
                        if item.progress != nil { item.progress = Double(done) / Double(total) }
                    }
                }
                // The models work at 4×; bring that to the size asked for.
                let sized = result.resized(width: target.width, height: target.height)
                item.result = sized
                item.after = try item.photo.makeCGImage(sized)
            } catch is CancellationError {
            } catch {
                message = error.localizedDescription
            }
        }
    }

    /// Restores only the face area, a single tile: a minute, not many, to judge the settings by.
    public func previewSelected() {
        guard task == nil, let item = selected, let face = item.face else { return }
        let (model, creativity) = (model, creativity)
        let crop = item.photo.image.cropped(to: face)
        item.progress = 0
        task = Task {
            defer {
                item.progress = nil
                task = nil
            }
            do {
                let result = try await engine.upscale(crop, model: model, creativity: creativity) { _, _ in }
                item.preview = try item.photo.makeCGImage(result)
            } catch is CancellationError {
            } catch {
                message = error.localizedDescription
            }
        }
    }

    public func cancel() {
        task?.cancel()
    }

    /// Waits for the photo being restored, if any.
    public func finish() async {
        await task?.value
    }

    /// Writes the restored photo. `url` may name an existing file the user agreed to replace, never the original.
    public func export(_ item: Item, to url: URL) {
        guard let result = item.result else { return }
        do {
            guard url.standardizedFileURL != item.url.standardizedFileURL else {
                message = "Choose another name: the original is never replaced."
                return
            }
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            try item.photo.write(result, to: url)
        } catch {
            message = "Couldn't export \(item.name)."
        }
    }
}
