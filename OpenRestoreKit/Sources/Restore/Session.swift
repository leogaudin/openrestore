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
    /// The file as it was when added. It is read again from here: a photo dropped on the window can only be opened
    /// for a moment, and any file can be moved while its photo waits.
    private let file: Data
    /// The file's own size, which can be more than what is read of it.
    let fileSize: PixelSize
    /// The original in pixels. Only what is shown stays in memory: the model's copy is read again when needed.
    let width, height: Int
    var pixels: PixelSize { PixelSize(width: width, height: height) }
    public let before: CGImage
    public fileprivate(set) var after: CGImage?
    fileprivate var result: RGBImage?
    /// Between 0 and 1 while this photo is being worked on.
    public fileprivate(set) var progress: Double?
    public enum Activity: Sendable { case restoring, previewing }
    /// What the photo is being used for right now, if anything.
    public fileprivate(set) var activity: Activity?
    public fileprivate(set) var startedAt: Date?
    /// The original with its faded colours put right, while that is asked for.
    public fileprivate(set) var corrected: CGImage?
    /// Whether the restoration starts from the corrected colours.
    public var fixesFading = false { didSet { if fixesFading != oldValue { showColours() } } }
    /// What to show as the photo to restore.
    public var shown: CGImage { fixesFading ? corrected ?? before : before }

    private func showColours() {
        guard fixesFading, corrected == nil else { return }
        Task {
            guard let photo = try? await load() else { return }
            corrected = await Task.detached {
                try? photo.makeCGImage(Fading(of: photo.image).corrected(photo.image), deep: false)
            }.value
        }
    }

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
    public var size: String { "\(fileSize.width)×\(fileSize.height)" }
    /// True between asking to stop and the work coming to a halt.
    public fileprivate(set) var isStopping = false

    /// The rectangle between two points (pixels of the original), kept inside the photo and at least 48 pixels
    /// each way: the smallest area a model can make something of.
    public func area(from a: CGPoint, to b: CGPoint) -> CGRect {
        let (w, h) = (width, height)
        let minimum = min(48, w, h)
        var left = Int(min(a.x, b.x)), right = Int(max(a.x, b.x))
        var top = Int(min(a.y, b.y)), bottom = Int(max(a.y, b.y))
        (left, right) = (max(left, 0), min(right, w))
        (top, bottom) = (max(top, 0), min(bottom, h))
        if right - left < minimum { right = min(left + minimum, w); left = right - minimum }
        if bottom - top < minimum { bottom = min(top + minimum, h); top = bottom - minimum }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// What reading a file gives, worked out away from the window.
    fileprivate struct Contents: @unchecked Sendable {
        let file: Data
        let fileSize: PixelSize, pixels: PixelSize
        let type: UTType
        let before: CGImage

        /// One photo at a time, away from the window and from Swift's shared threads: a big scan takes seconds.
        private static let queue = DispatchQueue(label: "org.leogaudin.openrestore.reading", qos: .userInitiated)

        static func read(_ url: URL) async throws -> Contents {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { continuation.resume(with: Result { try Contents(of: url) }) }
            }
        }

        private init(of url: URL) throws {
            // Big scans are left on disk until they are needed.
            let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            file = try Data(contentsOf: url, options: bytes > 50_000_000 ? .mappedIfSafe : [])
            let photo = try Photo(file)
            pixels = PixelSize(width: photo.image.width, height: photo.image.height)
            fileSize = photo.fileSize
            type = photo.outputType
            before = try photo.makeCGImage(photo.image, deep: false)
        }
    }

    fileprivate init(url: URL, _ contents: Contents) {
        self.url = url
        file = contents.file
        (width, height) = (contents.pixels.width, contents.pixels.height)
        fileSize = contents.fileSize
        originalType = contents.type
        before = contents.before
    }

    fileprivate func load() async throws -> Photo {
        let file = file
        return try await Task.detached { try Photo(file) }.value
    }

    fileprivate func original() throws -> Photo { try Photo(file) }

    /// The format the original is written back as.
    public let originalType: UTType

    /// The name offered when exporting: the original's, marked as restored, in the format chosen.
    public func exportName(as type: UTType? = nil) -> String {
        let ext = ExportOptions.fileExtension(for: type ?? originalType, original: url)
        return String(localized: "\(url.deletingPathExtension().lastPathComponent) restored") + "." + ext
    }

    public var exportName: String { exportName() }
}

/// What the window shows and does.
@MainActor @Observable
public final class Session {
    public private(set) var items: [Item] = []
    public var selection: Item.ID? {
        didSet {
            guard selection != oldValue else { return }
            isViewingFolder = false
            forgetRange()
        }
    }
    /// True while the window shows the folder's screen rather than a photo.
    public var isViewingFolder = false { didSet { if isViewingFolder != oldValue { forgetRange() } } }
    /// The rows chosen in the sidebar besides the one shown, and the one a Shift-click counts from.
    private var others: Set<Row> = []
    private var anchor: Row?
    public var model = Model.recommended
    public var size = OutputSize.times(4)
    /// The free version restores one photo at a time, up to `OutputSize.freeLongestSide`. Pro adds full size and folders.
    public var isPro = true
    /// 0 stays closest to the original; 8 adds the most.
    public var creativity = 0
    /// How restored photos are written. The format follows each original until one is chosen.
    public var exportType: UTType?
    public var exportQuality = 0.95
    public var keepsMetadata = true
    /// nil follows the original.
    public var exportDeepColour: Bool?
    /// Puts right the faded colours of every photo of a folder; a single photo has its own switch.
    public var fixesFolderFading = false
    public var message: String?
    public var isWorking: Bool { task != nil || folderRun.isRunning }
    /// A whole folder, restored on its own screen.
    public let folderRun: FolderRun
    public var selected: Item? { items.first { $0.id == selection } }

    /// The size the selected photo would come out at.
    public var resultSize: PixelSize? {
        selected.map { size.pixels(width: $0.width, height: $0.height, isPro: isPro) }
    }

    /// True when even the largest result is smaller than the selected photo's file.
    public var isSmallerThanOriginal: Bool {
        guard isPro, let item = selected, let size = resultSize else { return false }
        return size.width < item.fileSize.width
    }

    /// True when the size asked for is more than the free version writes, for the selected photo.
    public var isSizeLimited: Bool {
        guard !isPro, let item = selected else { return false }
        return size.pixels(width: item.width, height: item.height, isPro: true).width
            > size.pixels(width: item.width, height: item.height, isPro: false).width
    }

    /// About how many seconds restoring the selected photo with the chosen model will take.
    public var estimatedSeconds: Double? {
        guard let item = selected, let size = resultSize else { return nil }
        return model.work(from: item.pixels, to: size) * Speed.secondsPerTile(model)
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
                           quality: exportQuality, keepsMetadata: keepsMetadata, deepColour: exportDeepColour,
                           fixesFading: fixesFolderFading)
    }

    /// Adds photos one by one, reading them away from the window so that it stays alive with hundreds.
    public func add(_ urls: [URL]) async {
        var unreadable: [String] = []
        for url in urls where !items.contains(where: { $0.url == url }) {
            do {
                let contents = try await Item.Contents.read(url)
                // The same photo can have been added twice in the meantime.
                guard !items.contains(where: { $0.url == url }) else { continue }
                let item = Item(url: url, contents)
                items.append(item)
                selection = selection ?? item.id
            } catch {
                unreadable.append(url.lastPathComponent)
            }
        }
        if !unreadable.isEmpty { message = String(localized: "Couldn't open \(unreadable.joined(separator: ", ")).") }
    }

    public func restoreSelected() {
        guard !isWorking, let item = selected else { return }
        let (model, creativity) = (model, creativity)
        let target = size.pixels(width: item.width, height: item.height, isPro: isPro)
        let fixesFading = item.fixesFading
        begin(item, .restoring)
        task = Task {
            defer { end(item) }
            do {
                let photo = try await item.load()
                let image = await Self.source(of: photo, fixesFading: fixesFading)
                let clock = SuspendingClock(), start = clock.now
                let result = try await engine.upscale(image, to: target, model: model, creativity: creativity) { done, total in
                    Task { @MainActor in
                        if item.progress != nil { item.progress = Double(done) / Double(total) }
                    }
                }
                item.result = result
                item.after = try photo.makeCGImage(result)
                item.restoredWith = model.name
                // What this Mac really takes, for the next estimate.
                Speed.learn(model, work: model.work(from: item.pixels, to: target), took: clock.now - start)
                item.isAdjusting = false
            } catch is CancellationError {
            } catch {
                message = error.localizedDescription
            }
        }
    }

    /// Restores one area, a single tile: a minute or so, not many, to judge the settings by.
    public func preview(area: CGRect) {
        guard !isWorking, let item = selected else { return }
        let (model, creativity) = (model, creativity)
        // At the scale the whole photo would be restored at, so that the area shows what it would become.
        let whole = size.pixels(width: item.width, height: item.height, isPro: isPro)
        let target = PixelSize(width: max(1, Int(area.width) * whole.width / item.width),
                               height: max(1, Int(area.height) * whole.height / item.height))
        let fixesFading = item.fixesFading
        begin(item, .previewing)
        item.previewArea = area
        task = Task {
            defer { end(item) }
            do {
                let photo = try await item.load()
                let image = await Self.source(of: photo, fixesFading: fixesFading)
                let result = try await engine.upscale(image.cropped(to: area), to: target, model: model, creativity: creativity) { done, total in
                    Task { @MainActor in
                        if item.progress != nil { item.progress = Double(done) / Double(total) }
                    }
                }
                item.preview = try photo.makeCGImage(result)
                item.showsPreview = true
            } catch is CancellationError {
            } catch {
                message = error.localizedDescription
            }
        }
    }

    nonisolated static func source(of photo: Photo, fixesFading: Bool) async -> RGBImage {
        fixesFading ? Fading(of: photo.image).corrected(photo.image) : photo.image
    }

    public func cancel() {
        working?.isStopping = true
        task?.cancel()
    }

    /// Takes a photo out of the window. Never touches the file.
    public func remove(_ item: Item) {
        if working === item { task?.cancel() }
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        let wasViewingFolder = isViewingFolder
        items.remove(at: index)
        others.remove(.photo(item.id))
        if selection == item.id { selection = items.indices.contains(index) ? items[index].id : items.last?.id }
        isViewingFolder = folderRun.isShown && (wasViewingFolder || items.isEmpty)
    }

    // MARK: The sidebar

    /// A row of the sidebar: the folder, or a photo.
    public enum Row: Hashable, Sendable { case folder, photo(Item.ID) }

    public var rows: [Row] { (folderRun.isShown ? [.folder] : []) + items.map { .photo($0.id) } }

    /// The row whose screen the window shows.
    public var shownRow: Row? {
        isViewingFolder && folderRun.isShown ? .folder : selection.map { .photo($0) }
    }

    /// Every row chosen, the one shown included, from top to bottom.
    public var chosenRows: [Row] {
        let shown = shownRow
        return rows.filter { $0 == shown || others.contains($0) }
    }

    public enum Choice: Sendable { case only, range, toggle }

    /// Chooses a row as the Finder does: on its own, up to it from the last one clicked (Shift), or added to or
    /// taken from the others (Command).
    public func choose(_ row: Row, _ choice: Choice = .only) {
        let rows = rows, chosen = chosenRows
        guard let index = rows.firstIndex(of: row) else { return }
        switch choice {
        case .only:
            show(row, with: [], from: row)
        case .range:
            let start = anchor.flatMap { rows.contains($0) ? $0 : nil } ?? shownRow ?? row
            let first = rows.firstIndex(of: start) ?? index
            show(row, with: Set(rows[min(first, index)...max(first, index)]), from: start)
        case .toggle where !chosen.contains(row):
            show(row, with: Set(chosen), from: row)
        case .toggle:
            // The last one stays: the window always shows something.
            let left = chosen.filter { $0 != row }
            guard let shown = shownRow == row ? left.last : shownRow else { return }
            show(shown, with: Set(left), from: shown)
        }
    }

    /// Goes to the row above or below; `extending` keeps those already chosen (Shift).
    public func move(_ step: Int, extending: Bool = false) {
        let rows = rows
        guard let index = shownRow.flatMap({ rows.firstIndex(of: $0) }) else { return }
        choose(rows[min(max(index + step, 0), rows.count - 1)], extending ? .range : .only)
    }

    /// Takes rows out of the window. A folder being restored is stopped first; what it has restored stays.
    public func remove(_ rows: [Row]) async {
        for item in items where rows.contains(.photo(item.id)) { remove(item) }
        guard rows.contains(.folder) else { return }
        await folderRun.remove()
        if !folderRun.isShown { isViewingFolder = false }
    }

    private func show(_ row: Row, with others: Set<Row>, from anchor: Row) {
        if case .photo(let id) = row { selection = id }
        isViewingFolder = row == .folder
        self.others = others
        self.anchor = anchor
    }

    private func forgetRange() {
        others = []
        anchor = nil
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
                message = String(localized: "Choose another name: the original is never replaced.")
                return
            }
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            let type = exportType ?? item.originalType
            try item.original().write(result, to: url, options: ExportOptions(type: type, quality: exportQuality,
                                                                         keepsMetadata: keepsMetadata, deepColour: exportDeepColour))
        } catch {
            message = String(localized: "Couldn't export \(item.name).")
        }
    }
}

#if DEBUG
/// Puts a photo in a given stage without a model, to look at the window. Debug builds only.
extension Session {
    public enum DebugStage: String { case prepare, selecting, area, working, review }

    /// `result` is a real restoration to review; without one the original is only enlarged.
    public func debugShow(_ stage: DebugStage, result: URL? = nil) {
        guard let item = selected else { return }
        guard let photo = try? item.original() else { return }
        let image = photo.image
        let big = result.flatMap { try? Photo(contentsOf: $0).image }
            ?? image.resized(width: image.width * 2, height: image.height * 2)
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
            item.preview = try? photo.makeCGImage(image.cropped(to: area).resized(width: Int(area.width) * 2, height: Int(area.height) * 2))
            item.showsPreview = true
        case .working:
            item.activity = .restoring
            item.progress = 0.42
            item.startedAt = Date().addingTimeInterval(-95)
        case .review:
            item.result = big
            item.after = try? photo.makeCGImage(big)
            item.restoredWith = model.name
        }
    }
}
#endif
