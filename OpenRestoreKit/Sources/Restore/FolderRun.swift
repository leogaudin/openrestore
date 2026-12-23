import CoreGraphics
import Foundation
import ImageIO
import Observation
import Pipeline
import UniformTypeIdentifiers

/// Restores every photo of a folder, one after the other, into another folder. What is left to do is saved after
/// each photo, so a stopped, quit or crashed run carries on where it was.
@MainActor @Observable
public final class FolderRun {
    /// The photos found in a folder, before anything is done with them.
    public struct Plan: Sendable {
        public struct Entry: Sendable {
            public let url: URL
            public let width, height: Int
        }
        public let source: URL
        public var destination: URL
        public let photos: [Entry]
        /// Files named like photos that could not be opened, and will be left out.
        public let unreadable: [URL]
    }

    /// The options every photo of a run is restored and written with.
    public struct Settings: Codable, Sendable, Equatable {
        public var model: Model.ID
        public var creativity: Int
        public var size: OutputSize
        /// The type identifier to write; nil follows each original.
        public var type: String?
        public var quality: Double
        public var keepsMetadata: Bool
        /// More than 8 bits a colour, where the format can; nil follows each original.
        public var deepColour: Bool?
        /// Optional, so that a run saved before there was a choice can still be resumed.
        public var fixesFading: Bool?
    }

    private struct Saved: Codable {
        var settings: Settings
        var name: String
        var destination: URL
        /// What the sandbox needs to open the two folders again after a relaunch.
        var bookmarks: [Data]
    }

    public private(set) var plan: Plan?
    public private(set) var jobs: [FolderQueue.Job] = []
    public private(set) var destination: URL?
    /// The name of the folder the photos come from.
    public private(set) var name = ""
    public private(set) var isRunning = false
    public private(set) var isStopping = false
    /// Between 0 and 1 for the photo being restored.
    public private(set) var progress = 0.0
    public var message: String?

    public var isShown: Bool { plan != nil || !jobs.isEmpty }
    public var done: Int { jobs.count { $0.state == .done } }
    public var failed: Int { jobs.count { if case .failed = $0.state { true } else { false } } }
    public var waiting: Int { jobs.count { $0.state == .waiting || $0.state == .running } }

    private let engine: any Upscaling
    private let freeSpace: @Sendable (URL) -> Int64?
    private let stateFolder: URL?
    /// The name of the model a started run uses, which is not necessarily the one chosen since.
    public var modelName: String? { Model.all.first { $0.id == settings?.model }?.name }

    /// How much work each photo of the run is, for the time left.
    private var work: [URL: Double] = [:]
    private var queue: FolderQueue?
    private var settings: Settings?
    private var task: Task<Void, Never>?

    private var queueFile: URL? { stateFolder?.appending(path: "queue.json") }
    private var settingsFile: URL? { stateFolder?.appending(path: "run.json") }

    /// - Parameter stateFolder: where an unfinished run is kept; without one, nothing outlives the app.
    public init(engine: any Upscaling, stateFolder: URL?,
                freeSpace: @escaping @Sendable (URL) -> Int64? = Disk.free) {
        self.freeSpace = freeSpace
        self.engine = engine
        self.stateFolder = stateFolder
    }

    /// The photos directly inside `folder`, by name. Subfolders are left alone, where earlier results may be.
    static func photos(in folder: URL) -> (found: [Plan.Entry], unreadable: [URL]) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                  options: .skipsHiddenFiles)) ?? []
        let images = files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
        let found = images.compactMap(entry)
        let readable = Set(found.map(\.url))
        return (found, images.filter { !readable.contains($0) })
    }

    private static func entry(_ url: URL) -> Plan.Entry? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return Plan.Entry(url: url, width: width, height: height)
    }

    /// Looks into a folder. Results go to a "Restored photos" folder inside it unless another is chosen.
    public func choose(_ source: URL) {
        guard !isRunning else { return }
        let (found, unreadable) = Self.photos(in: source)
        guard !found.isEmpty else {
            message = String(localized: "There are no photos in \(source.lastPathComponent).")
            return
        }
        jobs = []
        name = source.lastPathComponent
        plan = Plan(source: source, destination: source.appending(path: String(localized: "Restored photos"), directoryHint: .isDirectory),
                    photos: found, unreadable: unreadable)
    }

    public func choose(destination: URL) {
        plan?.destination = destination
    }

    /// About how many seconds the planned photos will take with this model.
    public func estimatedSeconds(model: Model, size: OutputSize) -> Double {
        let work = plan?.photos.reduce(0.0) { total, photo in
            total + model.work(from: PixelSize(width: photo.width, height: photo.height),
                                    to: size.pixels(width: photo.width, height: photo.height, isPro: true))
        } ?? 0
        return work * Speed.secondsPerTile(model)
    }

    /// About how many seconds the run going on still needs; nil when nothing is running.
    public var secondsLeft: Double? {
        guard isRunning, let model = Model.all.first(where: { $0.id == settings?.model }) else { return nil }
        let left = jobs.reduce(0.0) { total, job in
            let count = work[job.source] ?? 0
            switch job.state {
            case .waiting: return total + count
            case .running: return total + count * (1 - progress)
            case .done, .failed: return total
            }
        }
        return left * Speed.secondsPerTile(model)
    }

    public func start(_ settings: Settings) async {
        guard !isRunning, let plan else { return }
        // The results at their largest, uncompressed: compressed formats come out well under this.
        let depth: Int64 = settings.deepColour == true ? 6 : 3
        let bytes = plan.photos.reduce(Int64(0)) { total, photo in
            let size = settings.size.pixels(width: photo.width, height: photo.height, isPro: true)
            return total + Int64(size.width) * Int64(size.height) * depth
        }
        if let shortfall = Disk.shortfall(of: bytes, free: freeSpace(plan.destination), for: String(localized: "the restored photos")) {
            message = shortfall
            return
        }
        do {
            try FileManager.default.createDirectory(at: plan.destination, withIntermediateDirectories: true)
            forgetSaved()
            let file = queueFile ?? FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".json")
            if let stateFolder {
                try FileManager.default.createDirectory(at: stateFolder, withIntermediateDirectories: true)
                let bookmarks = [plan.source, plan.destination].compactMap {
                    try? $0.bookmarkData(options: .withSecurityScope)
                }
                let saved = Saved(settings: settings, name: name, destination: plan.destination, bookmarks: bookmarks)
                try JSONEncoder().encode(saved).write(to: settingsFile!, options: .atomic)
            }
            let queue = try FolderQueue(file: file)
            var taken = Set<String>()
            try await queue.add(plan.photos.map { entry in
                let type = settings.type.flatMap { UTType($0) } ?? Self.outputType(of: entry.url)
                return (entry.url, Self.freeName(for: entry.url, type: type, in: plan.destination, taken: &taken))
            })
            self.queue = queue
            self.settings = settings
            destination = plan.destination
            jobs = await queue.jobs
            self.plan = nil
            resume()
        } catch {
            message = String(localized: "Couldn't write to \(plan.destination.lastPathComponent).")
        }
    }

    /// Brings back a run the app left unfinished, without starting it.
    public func restoreSaved() async {
        guard !isShown, let settingsFile, let queueFile,
              let saved = try? JSONDecoder().decode(Saved.self, from: Data(contentsOf: settingsFile)),
              let queue = try? FolderQueue(file: queueFile) else { return }
        for bookmark in saved.bookmarks {
            var isStale = false
            let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, bookmarkDataIsStale: &isStale)
            _ = url?.startAccessingSecurityScopedResource()
        }
        let found = await queue.jobs
        guard found.contains(where: { $0.state != .done }) else { return forgetSaved() }
        self.queue = queue
        settings = saved.settings
        destination = saved.destination
        name = saved.name
        jobs = found
    }

    /// Runs what is waiting, and what failed before.
    public func resume() {
        guard !isRunning, let queue, let settings,
              let model = Model.all.first(where: { $0.id == settings.model }) else { return }
        for photo in jobs.compactMap({ Self.entry($0.source) }) {
            work[photo.url] = model.work(
                from: PixelSize(width: photo.width, height: photo.height),
                to: settings.size.pixels(width: photo.width, height: photo.height, isPro: true))
        }
        isRunning = true
        isStopping = false
        task = Task {
            // A folder can take the night: the Mac stays awake for it.
            let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                              reason: "Restoring a folder of photos")
            defer { ProcessInfo.processInfo.endActivity(awake) }
            do {
                try await queue.retryFailed()
                try await queue.run { [engine] job in
                    await self.show(queue)
                    try await Self.restore(job, with: engine, model: model, settings: settings) { done, total in
                        Task { @MainActor in self.progress = Double(done) / Double(total) }
                    }
                }
            } catch {
                message = String(localized: "Couldn't save the folder's progress: \(error.localizedDescription)")
            }
            await show(queue)
            isRunning = false
            isStopping = false
            if waiting == 0 && failed == 0 { forgetSaved() }
        }
    }

    public func stop() {
        guard isRunning else { return }
        isStopping = true
        task?.cancel()
    }

    /// Waits for the run going on, if any.
    public func finish() async {
        await task?.value
    }

    /// Puts the folder away. Photos already restored stay where they are.
    public func close() {
        guard !isRunning else { return }
        plan = nil
        jobs = []
        queue = nil
        destination = nil
        forgetSaved()
    }

    /// Puts the folder away even while it is being restored, which stops it.
    public func remove() async {
        stop()
        await finish()
        close()
    }

    private func show(_ queue: FolderQueue) async {
        progress = 0
        jobs = await queue.jobs
    }

    private func forgetSaved() {
        for file in [queueFile, settingsFile].compactMap({ $0 }) { try? FileManager.default.removeItem(at: file) }
    }

    private nonisolated static func outputType(of url: URL) -> UTType {
        let type = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap(CGImageSourceGetType)
            .flatMap { UTType($0 as String) }
        let writable = CGImageDestinationCopyTypeIdentifiers() as! [String]
        return type.flatMap { writable.contains($0.identifier) ? $0 : nil } ?? .tiff
    }

    /// "name restored.ext", numbered when something already has that name. Nothing is ever replaced.
    private static func freeName(for source: URL, type: UTType, in folder: URL, taken: inout Set<String>) -> URL {
        let base = String(localized: "\(source.deletingPathExtension().lastPathComponent) restored")
        let ext = ExportOptions.fileExtension(for: type, original: source)
        var name = "\(base).\(ext)", number = 1
        while taken.contains(name.lowercased())
                || FileManager.default.fileExists(atPath: folder.appending(path: name).path) {
            number += 1
            name = "\(base) \(number).\(ext)"
        }
        taken.insert(name.lowercased())
        return folder.appending(path: name)
    }

    private nonisolated static func restore(_ job: FolderQueue.Job, with engine: any Upscaling, model: Model,
                                            settings: Settings,
                                            progress: @escaping @Sendable (Int, Int) -> Void) async throws {
        let photo = try Photo(contentsOf: job.source)
        let target = settings.size.pixels(width: photo.image.width, height: photo.image.height, isPro: true)
        // A clock that stops while the Mac sleeps.
        let clock = SuspendingClock(), start = clock.now
        let image = await Session.source(of: photo, fixesFading: settings.fixesFading == true)
        let result = try await engine.upscale(image, to: target, model: model, creativity: settings.creativity,
                                              progress: progress)
        let source = PixelSize(width: photo.image.width, height: photo.image.height)
        Speed.learn(model, work: model.work(from: source, to: target), took: clock.now - start)
        let type = settings.type.flatMap { UTType($0) } ?? photo.outputType
        try photo.write(result, to: job.destination,
                        options: ExportOptions(type: type, quality: settings.quality,
                                               keepsMetadata: settings.keepsMetadata, deepColour: settings.deepColour))
    }
}

#if DEBUG
extension FolderRun {
    /// A run part way through, without a model.
    public func debugRunning() {
        guard let plan else { return }
        jobs = plan.photos.enumerated().map { index, entry in
            FolderQueue.Job.debug(entry.url, state: index < 2 ? .done : index == 2 ? .running : .waiting)
        }
        destination = plan.destination
        settings = Settings(model: Model.recommended.id, creativity: 0, size: .times(4), quality: 0.95, keepsMetadata: true)
        for photo in plan.photos { work[photo.url] = 24 }
        self.plan = nil
        isRunning = true
        progress = 0.6
    }
}
#endif
