import CoreGraphics
import Foundation
import ImageIO
import Pipeline
import Testing
import UniformTypeIdentifiers
@testable import Restore

private struct Doubler: Upscaling {
    func upscale(_ image: RGBImage, to size: PixelSize, model: Model, creativity: Int,
                 progress: @escaping @Sendable (Int, Int) -> Void,
                 refining: @escaping @Sendable (Bool) -> Void) async throws -> RGBImage {
        let big = Enlargement(of: image, to: size, filter: .torch)
        return try Tiler(tileSize: 256, scale: 1).upscale(size, cut: { big.tile(left: $0, top: $1, side: 256) },
                                                         progress: progress) { $0 }
    }
}

private func picture(in folder: URL) throws -> URL {
    let url = folder.appendingPathComponent("old.png")
    let context = CGContext(data: nil, width: 20, height: 10, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    #expect(CGImageDestinationFinalize(destination))
    return url
}

@MainActor @Suite struct FolderRunTests {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    @Test func restoresAFolderWithoutReplacingAnything() async throws {
        let original = try picture(in: folder)
        try Data("notes".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        try Data("not a photo".utf8).write(to: folder.appendingPathComponent("broken.jpg"))
        let session = Session(engine: Doubler(), stateFolder: folder.appendingPathComponent("state"))
        session.size = .times(2)
        let run = session.folderRun
        run.choose(folder)
        #expect(run.plan?.photos.map(\.url.lastPathComponent) == [original.lastPathComponent])
        #expect(run.plan?.unreadable.map(\.lastPathComponent) == ["broken.jpg"])
        let out = folder.appendingPathComponent("Restored photos")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try Data("kept".utf8).write(to: out.appendingPathComponent("old restored.png"))

        await run.start(session.folderSettings)
        #expect(run.secondsLeft ?? 0 > 0)
        await run.finish()
        #expect(run.done == 1 && run.failed == 0 && !run.isRunning && run.secondsLeft == nil)
        #expect(try Data(contentsOf: out.appendingPathComponent("old restored.png")) == Data("kept".utf8))
        #expect(try Photo(contentsOf: out.appendingPathComponent("old restored 2.png")).image.width == 40)
    }

    @Test func doesNotStartWithoutRoomForTheResults() async throws {
        _ = try picture(in: folder)
        let run = FolderRun(engine: Doubler(), stateFolder: nil, freeSpace: { _ in 1_000_000_000 })
        run.choose(folder)
        await run.start(Session(engine: Doubler()).folderSettings)
        #expect(run.plan != nil && !run.isRunning && run.message?.hasPrefix("Not enough room") == true)

        let store = ModelStore(folder: folder, freeSpace: { _ in 0 })
        store.install(.recommended)
        #expect(store.progress.isEmpty && store.message?.hasPrefix("Not enough room for Kandinsky") == true)
    }

    @Test func carriesOnWhereAnEarlierRunStopped() async throws {
        _ = try picture(in: folder)
        let state = folder.appendingPathComponent("state")
        let first = Session(engine: Failing(), stateFolder: state).folderRun
        first.choose(folder)
        await first.start(Session(engine: Failing()).folderSettings)
        await first.finish()
        #expect(first.failed == 1)

        let second = Session(engine: Doubler(), stateFolder: state).folderRun
        await second.restoreSaved()
        #expect(second.failed == 1 && !second.isRunning)
        second.resume()
        await second.finish()
        #expect(second.done == 1)

        let third = Session(engine: Doubler(), stateFolder: state).folderRun
        await third.restoreSaved()
        #expect(!third.isShown)
    }
}

private struct Failing: Upscaling {
    func upscale(_ image: RGBImage, to size: PixelSize, model: Model, creativity: Int,
                 progress: @escaping @Sendable (Int, Int) -> Void,
                 refining: @escaping @Sendable (Bool) -> Void) async throws -> RGBImage {
        throw MissingModel(name: model.name)
    }
}

@MainActor @Suite struct SessionTests {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    @Test func addsRestoresAndExports() async throws {
        let session = Session(engine: Doubler())
        let original = try picture(in: folder)
        session.size = .times(2)
        await session.add([original, original, folder.appendingPathComponent("missing.jpg")])
        #expect(session.items.count == 1)
        #expect(session.message == "Couldn't open missing.jpg.")
        let item = try #require(session.selected)
        #expect(item.exportName == "old restored.png")

        session.restoreSelected()
        await session.finish()
        #expect(item.after?.width == 40 && item.progress == nil && !session.isWorking)

        let output = folder.appendingPathComponent(item.exportName)
        session.export(item, to: output)
        #expect(try Photo(contentsOf: output).image.width == 40)
    }

    @Test func previewsOnlyTheFace() async throws {
        let session = Session(engine: Doubler())
        let portrait = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../PipelineTests/Fixtures/portrait.jpg")
        await session.add([portrait])
        let item = try #require(session.selected)
        let face = try #require(item.face)
        #expect(face.width == face.height && face.width <= 256)
        session.previewSelected()
        await session.finish()
        #expect(item.preview?.width == Int(face.width) * 4 && item.after == nil)
    }

    @Test func previewsTheAreaDragged() async throws {
        let session = Session(engine: Doubler())
        let portrait = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../PipelineTests/Fixtures/portrait.jpg")
        await session.add([portrait])
        let item = try #require(session.selected)
        let (w, h) = (Double(item.before.width), Double(item.before.height))
        // Dragged from outside the photo and too small: kept inside, and at least 48 pixels each way.
        let area = item.area(from: CGPoint(x: -20, y: -20), to: CGPoint(x: 10, y: 10))
        #expect(area.minX == 0 && area.minY == 0 && area.width == 48 && area.height == 48)
        let corner = item.area(from: CGPoint(x: w + 50, y: h + 50), to: CGPoint(x: w + 80, y: h + 80))
        #expect(Int(corner.maxX) == Int(w) && Int(corner.maxY) == Int(h))
        session.preview(area: area)
        await session.finish()
        #expect(item.previewArea == area && item.showsPreview && item.preview?.width == 192 && !item.isStopping)
    }

    @Test func exportsInTheFormatChosen() async throws {
        let session = Session(engine: Doubler())
        await session.add([try picture(in: folder)])
        session.size = .times(2)
        session.restoreSelected()
        await session.finish()
        let item = try #require(session.selected)
        session.exportType = .tiff
        session.keepsMetadata = false
        #expect(item.exportName(as: .tiff) == "old restored.tiff")
        let output = folder.appendingPathComponent("chosen.tiff")
        session.export(item, to: output)
        let source = try #require(CGImageSourceCreateWithURL(output as CFURL, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.tiff.identifier)
        session.exportDeepColour = true
        let deep = folder.appendingPathComponent("deep.tiff")
        session.export(item, to: deep)
        let deepSource = try #require(CGImageSourceCreateWithURL(deep as CFURL, nil))
        #expect(try #require(CGImageSourceCreateImageAtIndex(deepSource, 0, nil)).bitsPerComponent == 16)
        #expect(!ExportOptions.formats.isEmpty && ExportOptions(type: .jpeg).isLossy && !ExportOptions(type: .png).isLossy)
    }

    @Test func freeStopsAtItsLimitAndProLiftsIt() async throws {
        let wide = folder.appendingPathComponent("wide.png")
        let context = CGContext(data: nil, width: 1000, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let destination = CGImageDestinationCreateWithURL(wide as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(destination))

        let session = Session(engine: Doubler())
        session.isPro = false
        session.size = .times(2)
        await session.add([wide])
        #expect(session.isSizeLimited && session.resultSize?.width == 1600)
        session.restoreSelected()
        await session.finish()
        let item = try #require(session.selected)
        #expect(item.after?.width == 1600)

        session.isPro = true
        #expect(!session.isSizeLimited && session.resultSize?.width == 2000)
    }

    @Test func aBigPhotoTakesNoMoreTilesThanItsResult() {
        let photo = PixelSize(width: 3148, height: 4616)
        let size = OutputSize.times(4).pixels(width: photo.width, height: photo.height, isPro: true)
        #expect(size.height == 7680 && Model.recommended.tileCount(from: photo, to: size) == 70)
        // True 4× is as it always was.
        #expect(Model.recommended.tileCount(from: PixelSize(width: 300, height: 398),
                                            to: PixelSize(width: 1200, height: 1592)) == 4)
    }

    @Test(.timeLimit(.minutes(1))) func addsManyPhotosAtOnceWithoutWaitingForEver() async throws {
        let portrait = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../PipelineTests/Fixtures/portrait.jpg")
        let session = Session(engine: Doubler())
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<24 {
                let copy = folder.appendingPathComponent("\(i).jpg")
                try? FileManager.default.copyItem(at: portrait, to: copy)
                group.addTask { await session.add([copy]) }
            }
        }
        #expect(session.items.count == 24)
    }

    @Test func restoresAndExportsAPhotoWhoseFileIsGone() async throws {
        // As when it was dropped on the window, and can no longer be opened.
        let session = Session(engine: Doubler())
        let photo = try picture(in: folder)
        await session.add([photo, photo])
        #expect(session.items.count == 1)
        try FileManager.default.removeItem(at: photo)
        session.restoreSelected()
        await session.finish()
        let item = try #require(session.selected)
        #expect(session.message == nil && item.after?.width == 80)
        let output = folder.appendingPathComponent("kept.png")
        session.export(item, to: output)
        #expect(try Photo(contentsOf: output).image.width == 80)
    }

    @Test func advisesMoreMemoryOnlyWhereItHelps() {
        #expect(Model.seedvr2.memoryAdvice(memory: 8 << 30) != nil)
        #expect(Model.seedvr2.memoryAdvice(memory: 16 << 30) == nil)
        #expect(Model.recommended.memoryAdvice(memory: 8 << 30) == nil)
    }

    @Test func showsFadedColoursPutRightAndRestoresFromThem() async throws {
        let session = Session(engine: Doubler())
        await session.add([URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../PipelineTests/Fixtures/portrait.jpg")])
        let item = try #require(session.selected)
        item.fixesFading = true
        for _ in 0..<200 where item.corrected == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(item.corrected != nil && item.shown === item.corrected)
        item.fixesFading = false
        #expect(item.shown === item.before)
    }

    @Test func aRunSavedBeforeFadingWasAChoiceStillLoads() throws {
        var settings = Session(engine: Doubler()).folderSettings
        settings.fixesFading = nil
        let data = try JSONEncoder().encode(settings)
        #expect(!String(decoding: data, as: UTF8.self).contains("fixesFading"))
        #expect(try JSONDecoder().decode(FolderRun.Settings.self, from: data).fixesFading == nil)
    }

    @Test func neverExportsOverTheOriginal() async throws {
        let session = Session(engine: Doubler())
        let original = try picture(in: folder)
        let before = try Data(contentsOf: original)
        await session.add([original])
        session.restoreSelected()
        await session.finish()
        session.export(try #require(session.selected), to: original)
        #expect(try Data(contentsOf: original) == before)
    }

    @Test func saysWhereAMissingModelGoes() async throws {
        let session = Session(engine: Engine(modelsFolder: folder))
        await session.add([try picture(in: folder)])
        session.restoreSelected()
        await session.finish()
        #expect(session.message == "Download Kandinsky first.")
    }
}
