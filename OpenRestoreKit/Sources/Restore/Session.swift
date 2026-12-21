import CoreGraphics
import Foundation
import Observation
import Pipeline
import UniformTypeIdentifiers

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
    public enum Activity: Sendable { case restoring, previewing }
    /// What the photo is being used for right now, if anything.
    public fileprivate(set) var activity: Activity?
    public fileprivate(set) var startedAt: Date?
    /// The largest face's surroundings, in pixels of the original: where the area to try starts.
    public let face: CGRect?
    /// One area restored on its own, to judge the settings by before restoring the whole photo.
    public fileprivate(set) var preview: CGImage?
    public fileprivate(set) var previewArea: CGRect?
    /// True from the moment an area is done until the person leaves the comparison.
    public var showsPreview = false
    /// True while the person is drawing an area on the photo, and the area drawn so far.
    public var isChoosingArea = false
    public var selection: CGRect?
    /// The name of the model that made `after`, and the pixels it has.
    public fileprivate(set) var restoredWith: String?
    /// True while the person is changing settings to restore again; `after` stays until the new result replaces it.
    public var isAdjusting = false

    public var name: String { url.lastPathComponent }
    public var size: String { "\(photo.image.width)×\(photo.image.height)" }
    /// True between asking to stop and the work coming to a halt.
    public fileprivate(set) var isStopping = false
    /// True while the model is redoing a part that came out with a grid in it.
    public fileprivate(set) var isRefining = false

    /// The rectangle between two points (pixels of the original), kept inside the photo and at least 48 pixels
    /// each way: the smallest area a model can make something of.
    public func area(from a: CGPoint, to b: CGPoint) -> CGRect {
        let (w, h) = (photo.image.width, photo.image.height)
        let minimum = min(48, w, h)
        var left = Int(min(a.x, b.x)), right = Int(max(a.x, b.x))
        var top = Int(min(a.y, b.y)), bottom = Int(max(a.y, b.y))
        (left, right) = (max(left, 0), min(right, w))
        (top, bottom) = (max(top, 0), min(bottom, h))
        if right - left < minimum { right = min(left + minimum, w); left = right - minimum }
        if bottom - top < minimum { bottom = min(top + minimum, h); top = bottom - minimum }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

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

    /// The format the original is written back as.
    public var originalType: UTType { photo.outputType }

    /// The name offered when exporting: the original's, marked as restored, in the format chosen.
    public func exportName(as type: UTType? = nil) -> String {
        let ext = ExportOptions.fileExtension(for: type ?? photo.outputType, original: url)
        return url.deletingPathExtension().lastPathComponent + " restored." + ext
    }

    public var exportName: String { exportName() }
}

/// What the window shows and does.
@MainActor @Observable
public final class Session {
    public private(set) var items: [Item] = []
    public var selection: Item.ID? {
        didSet { if selection != oldValue { isViewingFolder = false } }
    }
    /// True while the window shows the folder's screen rather than a photo.
    public var isViewingFolder = false
    public var model = Model.recommended
    public var size = OutputSize.times(4)
    /// 0 stays closest to the original; 8 adds the most.
    public var creativity = 0
    /// How restored photos are written. The format follows each original until one is chosen.
    public var exportType: UTType?
    public var exportQuality = 0.95
    public var keepsMetadata = true
    /// nil follows the original.
    public var exportSixteenBit: Bool?
    public var message: String?
    public var isWorking: Bool { task != nil || folderRun.isRunning }
    /// A whole folder, restored on its own screen.
    public let folderRun: FolderRun
    public var selected: Item? { items.first { $0.id == selection } }

    /// The size the selected photo would come out at.
    public var resultSize: (width: Int, height: Int)? {
        selected.map { size.pixels(width: $0.photo.image.width, height: $0.photo.image.height, isPro: true) }
    }

    /// About how many seconds restoring the selected photo with the chosen model will take.
    public var estimatedSeconds: Double? {
        guard let item = selected else { return nil }
        let image = item.photo.image
        let tiles = model.tileCount(width: image.width, height: image.height)
        let learned = UserDefaults.standard.double(forKey: "secondsPerTile." + model.id)
        return Double(tiles) * (learned > 0 ? learned : model.secondsPerTile)
    }

    private let engine: any Upscaling
    private var task: Task<Void, Never>?
    private var working: Item?

    public init(engine: any Upscaling, stateFolder: URL? = nil) {
        self.engine = engine
        folderRun = FolderRun(engine: engine, stateFolder: stateFolder)
    }

    /// The options as they stand, for every photo of a folder.
    public var folderSettings: FolderRun.Settings {
        FolderRun.Settings(model: model.id, creativity: creativity, size: size, type: exportType?.identifier,
                           quality: exportQuality, keepsMetadata: keepsMetadata, sixteenBit: exportSixteenBit)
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
        guard !isWorking, let item = selected else { return }
        let (model, creativity, image) = (model, creativity, item.photo.image)
        let target = size.pixels(width: image.width, height: image.height, isPro: true)
        begin(item, .restoring)
        task = Task {
            defer { end(item) }
            do {
                let result = try await engine.upscale(image, model: model, creativity: creativity) { done, total in
                    Task { @MainActor in
                        if item.progress != nil { item.progress = Double(done) / Double(total) }
                    }
                } refining: { redoing in
                    Task { @MainActor in item.isRefining = redoing && item.activity != nil }
                }
                // The models work at 4×; bring that to the size asked for.
                let sized = result.resized(width: target.width, height: target.height)
                item.result = sized
                item.after = try item.photo.makeCGImage(sized)
                item.restoredWith = model.name
                // What this Mac really takes, for the next estimate.
                if let started = item.startedAt {
                    let key = "secondsPerTile." + model.id
                    let tiles = Double(model.tileCount(width: image.width, height: image.height))
                    let seen = Date.now.timeIntervalSince(started) / tiles, before = UserDefaults.standard.double(forKey: key)
                    UserDefaults.standard.set(before > 0 ? (before + seen) / 2 : seen, forKey: key)
                }
                item.isAdjusting = false
            } catch is CancellationError {
            } catch {
                message = error.localizedDescription
            }
        }
    }

    /// Restores only the face area, a single tile: a minute, not many, to judge the settings by.
    public func previewSelected() {
        guard let face = selected?.face else { return }
        preview(area: face)
    }

    /// Restores one area, a single tile: a minute or so, not many, to judge the settings by.
    public func preview(area: CGRect) {
        guard !isWorking, let item = selected else { return }
        let (model, creativity) = (model, creativity)
        let crop = item.photo.image.cropped(to: area)
        begin(item, .previewing)
        item.previewArea = area
        task = Task {
            defer { end(item) }
            do {
                let result = try await engine.upscale(crop, model: model, creativity: creativity) { done, total in
                    Task { @MainActor in
                        if item.progress != nil { item.progress = Double(done) / Double(total) }
                    }
                } refining: { redoing in
                    Task { @MainActor in item.isRefining = redoing && item.activity != nil }
                }
                item.preview = try item.photo.makeCGImage(result)
                item.showsPreview = true
            } catch is CancellationError {
            } catch {
                message = error.localizedDescription
            }
        }
    }

    public func cancel() {
        working?.isStopping = true
        task?.cancel()
    }

    /// Takes a photo out of the window. Never touches the file.
    public func remove(_ item: Item) {
        if working === item { task?.cancel() }
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items.remove(at: index)
        if selection == item.id { selection = items.indices.contains(index) ? items[index].id : items.last?.id }
    }

    private func begin(_ item: Item, _ activity: Item.Activity) {
        working = item
        item.activity = activity
        item.startedAt = .now
        item.progress = 0
        item.isStopping = false
        item.showsPreview = false
        item.isChoosingArea = false
        if activity == .previewing { item.preview = nil }
    }

    private func end(_ item: Item) {
        item.progress = nil
        item.activity = nil
        item.startedAt = nil
        item.isStopping = false
        item.isRefining = false
        working = nil
        task = nil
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
            let type = exportType ?? item.originalType
            try item.photo.write(result, to: url, options: ExportOptions(type: type, quality: exportQuality,
                                                                         keepsMetadata: keepsMetadata, sixteenBit: exportSixteenBit))
        } catch {
            message = "Couldn't export \(item.name)."
        }
    }
}

#if DEBUG
/// Puts a photo in a given stage without a model, to look at the window. Debug builds only.
extension Session {
    public enum DebugStage: String { case prepare, selecting, area, working, review }

    public func debugShow(_ stage: DebugStage) {
        guard let item = selected else { return }
        let image = item.photo.image
        let big = image.resized(width: image.width * 2, height: image.height * 2)
        switch stage {
        case .prepare: break
        case .selecting:
            item.isChoosingArea = true
            item.selection = item.area(from: CGPoint(x: Double(image.width) * 0.3, y: Double(image.height) * 0.2),
                                       to: CGPoint(x: Double(image.width) * 0.7, y: Double(image.height) * 0.5))
        case .area:
            let area = item.area(from: CGPoint(x: Double(image.width) * 0.3, y: Double(image.height) * 0.2),
                                 to: CGPoint(x: Double(image.width) * 0.7, y: Double(image.height) * 0.5))
            item.previewArea = area
            item.preview = try? item.photo.makeCGImage(image.cropped(to: area).resized(width: Int(area.width) * 2, height: Int(area.height) * 2))
            item.showsPreview = true
        case .working:
            item.activity = .restoring
            item.progress = 0.42
            item.startedAt = Date().addingTimeInterval(-95)
        case .review:
            item.result = big
            item.after = try? item.photo.makeCGImage(big)
            item.restoredWith = model.name
        }
    }
}
#endif
