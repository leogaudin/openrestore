import Foundation

/// A folder's worth of work, saved after every change so that a quit, crash or sleep loses nothing.
public actor FolderQueue {
    public struct Job: Codable, Sendable, Equatable, Identifiable {
        public enum State: Codable, Sendable, Equatable {
            case waiting, running, done
            case failed(String)
        }

        public let id: UUID
        public let source: URL
        public let destination: URL
        public internal(set) var state: State

        #if DEBUG
        /// A job in a given state, for looking at the window.
        public static func debug(_ source: URL, state: State) -> Job {
            Job(id: UUID(), source: source, destination: source, state: state)
        }
        #endif
    }

    public private(set) var jobs: [Job]
    private let file: URL
    private var isRunning = false

    /// Opens the queue saved in `file`, or an empty one. A job that was running when the app stopped is
    /// done if its result exists (results only appear complete), and waits to be run again if not.
    public init(file: URL) throws {
        self.file = file
        guard FileManager.default.fileExists(atPath: file.path) else {
            jobs = []
            return
        }
        jobs = try JSONDecoder().decode([Job].self, from: Data(contentsOf: file))
        for i in jobs.indices where jobs[i].state == .running {
            jobs[i].state = FileManager.default.fileExists(atPath: jobs[i].destination.path) ? .done : .waiting
        }
    }

    public func add(_ pairs: [(source: URL, destination: URL)]) throws {
        jobs += pairs.map { Job(id: UUID(), source: $0.source, destination: $0.destination, state: .waiting) }
        try save()
    }

    public func retryFailed() throws {
        for i in jobs.indices {
            if case .failed = jobs[i].state { jobs[i].state = .waiting }
        }
        try save()
    }

    /// Runs the waiting jobs one at a time. One that throws is marked failed and the rest go on.
    /// Cancelling stops after the current job, which waits to be run again.
    public func run(_ process: @Sendable (Job) async throws -> Void) async throws {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        while !Task.isCancelled, let job = jobs.first(where: { $0.state == .waiting }) {
            try update(job.id, .running)
            do {
                try await process(job)
                try update(job.id, .done)
            } catch is CancellationError {
                try update(job.id, .waiting)
                return
            } catch {
                try update(job.id, .failed((error as? LocalizedError)?.errorDescription ?? String(describing: error)))
            }
        }
    }

    private func update(_ id: UUID, _ state: Job.State) throws {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[i].state = state
        try save()
    }

    private func save() throws {
        try JSONEncoder().encode(jobs).write(to: file, options: .atomic)
    }
}
