import CoreGraphics
import Foundation
import ImageIO
import Pipeline
import Testing
import UniformTypeIdentifiers
@testable import Restore

private struct Doubler: Upscaling {
    func upscale(_ image: RGBImage, model: Model, creativity: Int,
                 progress: @escaping @Sendable (Int, Int) -> Void,
                 refining: @escaping @Sendable (Bool) -> Void) async throws -> RGBImage {
        try Tiler(tileSize: 16, scale: 2).upscale(image, progress: progress) { tile in
            tile.resized(width: 32, height: 32)
        }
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

@MainActor @Suite struct SessionTests {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    @Test func addsRestoresAndExports() async throws {
        let session = Session(engine: Doubler())
        let original = try picture(in: folder)
        session.size = .times(2)
        session.add([original, original, folder.appendingPathComponent("missing.jpg")])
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
        session.add([portrait])
        let item = try #require(session.selected)
        let face = try #require(item.face)
        #expect(face.width == face.height && face.width <= 256)
        session.previewSelected()
        await session.finish()
        #expect(item.preview?.width == Int(face.width) * 2 && item.after == nil)
    }

    @Test func previewsTheAreaDragged() async throws {
        let session = Session(engine: Doubler())
        let portrait = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../PipelineTests/Fixtures/portrait.jpg")
        session.add([portrait])
        let item = try #require(session.selected)
        let (w, h) = (Double(item.before.width), Double(item.before.height))
        // Dragged from outside the photo and too small: kept inside, and at least 48 pixels each way.
        let area = item.area(from: CGPoint(x: -20, y: -20), to: CGPoint(x: 10, y: 10))
        #expect(area.minX == 0 && area.minY == 0 && area.width == 48 && area.height == 48)
        let corner = item.area(from: CGPoint(x: w + 50, y: h + 50), to: CGPoint(x: w + 80, y: h + 80))
        #expect(Int(corner.maxX) == Int(w) && Int(corner.maxY) == Int(h))
        session.preview(area: area)
        await session.finish()
        #expect(item.previewArea == area && item.showsPreview && item.preview?.width == 96 && !item.isStopping)
    }

    @Test func exportsInTheFormatChosen() async throws {
        let session = Session(engine: Doubler())
        session.add([try picture(in: folder)])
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
        session.exportSixteenBit = true
        let deep = folder.appendingPathComponent("deep.tiff")
        session.export(item, to: deep)
        let deepSource = try #require(CGImageSourceCreateWithURL(deep as CFURL, nil))
        #expect(try #require(CGImageSourceCreateImageAtIndex(deepSource, 0, nil)).bitsPerComponent == 16)
        #expect(!ExportOptions.formats.isEmpty && ExportOptions(type: .jpeg).isLossy && !ExportOptions(type: .png).isLossy)
    }

    @Test func neverExportsOverTheOriginal() async throws {
        let session = Session(engine: Doubler())
        let original = try picture(in: folder)
        let before = try Data(contentsOf: original)
        session.add([original])
        session.restoreSelected()
        await session.finish()
        session.export(try #require(session.selected), to: original)
        #expect(try Data(contentsOf: original) == before)
    }

    @Test func saysWhereAMissingModelGoes() async throws {
        let session = Session(engine: Engine(modelsFolder: folder))
        session.add([try picture(in: folder)])
        session.restoreSelected()
        await session.finish()
        #expect(session.message == "Download Kandinsky first.")
    }
}
