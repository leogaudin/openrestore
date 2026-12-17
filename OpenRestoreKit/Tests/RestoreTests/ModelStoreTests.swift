import Foundation
import Testing
@testable import Restore

@MainActor @Suite struct ModelStoreTests {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    /// Stands in for the network: makes a file of the right size.
    private static let pretend: @Sendable (ModelFile, URL, @escaping @Sendable (Int64) -> Void) async throws -> Void = {
        file, url, received in
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(file.bytes))  // a sparse file takes no room
        try handle.close()
        received(file.bytes)
    }

    @Test func installsAllOfAModelsFiles() async {
        let store = ModelStore(folder: folder, fetch: Self.pretend)
        #expect(store.installed.isEmpty)
        store.install(.recommended)
        await store.finish(.recommended)
        #expect(store.installed == [Model.recommended.id])
        #expect(store.progress.isEmpty && store.message == nil)
    }

    @Test func saysWhenADownloadFails() async {
        let store = ModelStore(folder: folder) { _, _, _ in throw DownloadError.server(500) }
        store.install(.recommended)
        await store.finish(.recommended)
        #expect(store.installed.isEmpty)
        #expect(store.message?.contains("500") == true)
    }

    @Test func checksumsAsSHA256() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("abc")
        try Data("abc".utf8).write(to: url)
        #expect(try ModelStore.checksum(url) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    /// The real download, of the smallest file, when asked for with OPENRESTORE_NETWORK_TESTS=1.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENRESTORE_NETWORK_TESTS"] != nil))
    func downloadsAPublishedFile() async throws {
        let file = try #require(Model.all.last?.files.last)
        let url = folder.appendingPathComponent("Manifest.json")
        try await ModelStore.download(file, to: url) { _ in }
        #expect(try ModelStore.checksum(url) == file.sha256)
    }
}
