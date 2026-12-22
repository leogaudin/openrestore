import CryptoKit
import Foundation
import Observation

public enum DownloadError: Error, LocalizedError {
    case server(Int)
    case damaged

    public var errorDescription: String? {
        switch self {
        case .server(let code): String(localized: "The download server answered \(code).")
        case .damaged: String(localized: "The downloaded file was damaged. Try again.")
        }
    }
}

/// Which models are on this Mac, and fetching the others. Files are checked before they count.
@MainActor @Observable
public final class ModelStore {
    public nonisolated let folder: URL
    /// Between 0 and 1 for each model being downloaded.
    public private(set) var progress: [Model.ID: Double] = [:]
    public private(set) var installed: Set<Model.ID> = []
    public var message: String?

    private var tasks: [Model.ID: Task<Void, Never>] = [:]
    private let fetch: @Sendable (ModelFile, URL, @escaping @Sendable (Int64) -> Void) async throws -> Void

    private let freeSpace: @Sendable (URL) -> Int64?

    public init(folder: URL,
                fetch: @escaping @Sendable (ModelFile, URL, @escaping @Sendable (Int64) -> Void) async throws -> Void
                    = ModelStore.download,
                freeSpace: @escaping @Sendable (URL) -> Int64? = Disk.free) {
        self.folder = folder
        self.fetch = fetch
        self.freeSpace = freeSpace
        refresh()
    }

    private func has(_ file: ModelFile) -> Bool {
        let url = folder.appending(path: file.location)
        let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64
        return size == file.bytes
    }

    public func refresh() {
        installed = Set(Model.all.filter { $0.files.allSatisfy(has) }.map(\.id))
    }

    public func install(_ model: Model) {
        guard tasks[model.id] == nil else { return }
        let missing = model.files.filter { !has($0) }.reduce(0) { $0 + $1.bytes }
        if let shortfall = Disk.shortfall(of: missing, free: freeSpace(folder), for: model.name) {
            message = shortfall
            return
        }
        progress[model.id] = 0
        tasks[model.id] = Task {
            defer {
                progress[model.id] = nil
                tasks[model.id] = nil
                refresh()
            }
            var done: Int64 = 0
            do {
                for file in model.files {
                    if !has(file) {
                        let before = done
                        try await fetch(file, folder.appending(path: file.location)) { received in
                            Task { @MainActor in
                                if self.progress[model.id] != nil {
                                    self.progress[model.id] = Double(before + received) / Double(model.bytes)
                                }
                            }
                        }
                    }
                    done += file.bytes
                }
            } catch is CancellationError {
            } catch let error as URLError where error.code == .cancelled {
            } catch {
                message = String(localized: "Couldn't download \(model.name): \(error.localizedDescription)")
            }
        }
    }

    public func cancel(_ model: Model) {
        tasks[model.id]?.cancel()
    }

    /// Waits for a download, if one is running.
    public func finish(_ model: Model) async {
        await tasks[model.id]?.value
    }

    /// Downloads one file, resuming where an earlier attempt stopped, and moves it into place only if its
    /// checksum is the expected one.
    public static func download(_ file: ModelFile, to destination: URL,
                                received: @escaping @Sendable (Int64) -> Void) async throws {
        let manager = FileManager.default
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let resume = destination.appendingPathExtension("resume")
        let partial = destination.appendingPathExtension("partial")
        let transfer = Transfer(partial: partial, resume: resume, received: received)
        try await transfer.run(file.url, resumeData: try? Data(contentsOf: resume))
        try? manager.removeItem(at: resume)
        guard try checksum(partial) == file.sha256 else {
            try? manager.removeItem(at: partial)
            throw DownloadError.damaged
        }
        try? manager.removeItem(at: destination)
        try manager.moveItem(at: partial, to: destination)
    }

    nonisolated static func checksum(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// A download task with its progress, awaitable. All state is set before the task starts, or only touched
/// on the session's delegate queue.
private final class Transfer: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let partial: URL
    private let resume: URL
    private let received: @Sendable (Int64) -> Void
    private var continuation: CheckedContinuation<Void, any Error>?
    private var failure: (any Error)?

    init(partial: URL, resume: URL, received: @escaping @Sendable (Int64) -> Void) {
        self.partial = partial
        self.resume = resume
        self.received = received
    }

    func run(_ url: URL, resumeData: Data?) async throws {
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = resumeData.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: url)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                task.resume()
            }
        } onCancel: {
            task.cancel(byProducingResumeData: { [resume] data in try? data?.write(to: resume) })
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        received(totalBytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...206).contains(code) else {
            failure = DownloadError.server(code)
            return
        }
        do {
            try? FileManager.default.removeItem(at: partial)
            try FileManager.default.moveItem(at: location, to: partial)
        } catch {
            failure = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let data = (error as? URLError)?.downloadTaskResumeData {
            try? data.write(to: resume)
        } else if error != nil {
            try? FileManager.default.removeItem(at: resume)
        }
        if let error = error ?? failure {
            continuation?.resume(throwing: error)
        } else {
            continuation?.resume()
        }
        continuation = nil
    }
}
