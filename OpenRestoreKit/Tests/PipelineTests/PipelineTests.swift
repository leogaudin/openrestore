import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Pipeline

private func folder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Writes a 40×20 picture, left half red and right half blue, as a camera would.
private func sample(_ url: URL, type: UTType, space: CFString = CGColorSpace.displayP3, bits: Int = 8,
                    orientation: Int = 1) throws {
    let colorSpace = CGColorSpace(name: space)!
    let gray = colorSpace.model == .monochrome
    let info = (gray ? CGImageAlphaInfo.none : .noneSkipLast).rawValue
    let context = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: bits, bytesPerRow: 0,
                            space: colorSpace, bitmapInfo: info)!
    for (x, components) in [(0, gray ? [0.25, 1] : [1, 0, 0, 1]), (20, gray ? [0.75, 1] : [0, 0, 1, 1])] {
        context.setFillColor(CGColor(colorSpace: colorSpace, components: components.map { CGFloat($0) })!)
        context.fill(CGRect(x: x, y: 0, width: 20, height: 20))
    }
    let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
    let properties: [CFString: Any] = [
        kCGImagePropertyOrientation: orientation,
        kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "1936:03:01 12:00:00"],
        kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 35.4, kCGImagePropertyGPSLatitudeRef: "N",
                                        kCGImagePropertyGPSLongitude: 119.0, kCGImagePropertyGPSLongitudeRef: "W"],
        kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCaptionAbstract: "At the lake"],
    ]
    CGImageDestinationAddImage(destination, context.makeImage()!, properties as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
}

private func read(_ url: URL) throws -> (image: CGImage, properties: [CFString: Any]) {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    return (try #require(CGImageSourceCreateImageAtIndex(source, 0, nil)),
            try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]))
}

private func doubled(_ image: RGBImage) -> RGBImage {
    var out = RGBImage(width: image.width * 2, height: image.height * 2)
    for y in 0..<out.height {
        for x in 0..<out.width {
            for c in 0..<3 { out[x, y, c] = image[x / 2, y / 2, c] }
        }
    }
    return out
}

@Suite struct PhotoTests {
    @Test(arguments: [UTType.jpeg, .heic, .png, .tiff])
    func keepsFormatProfileAndMetadata(type: UTType) throws {
        let dir = try folder()
        let input = dir.appendingPathComponent("in"), output = dir.appendingPathComponent("out")
        try sample(input, type: type)
        let photo = try Photo(contentsOf: input)
        #expect(photo.outputType == type)
        try photo.write(doubled(photo.image), to: output)

        let (image, properties) = try read(output)
        #expect(image.width == 80 && image.height == 40)
        #expect(image.colorSpace?.name == CGColorSpace.displayP3)
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        #expect(exif?[kCGImagePropertyExifDateTimeOriginal] as? String == "1936:03:01 12:00:00")
        let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any]
        #expect(abs((gps?[kCGImagePropertyGPSLatitude] as? Double ?? 0) - 35.4) < 0.001)
        let iptc = properties[kCGImagePropertyIPTCDictionary] as? [CFString: Any]
        #expect(iptc?[kCGImagePropertyIPTCCaptionAbstract] as? String == "At the lake")
        // Still red on the left, in the file's own space.
        let result = try Photo(contentsOf: output).image
        #expect(result[5, 5, 0] > 0.95 && result[5, 5, 2] < 0.05)
    }

    @Test func turnsSidewaysPhotosUprightOnce() throws {
        let dir = try folder()
        let input = dir.appendingPathComponent("in.jpg"), output = dir.appendingPathComponent("out.jpg")
        try sample(input, type: .jpeg, orientation: 6)  // a quarter turn clockwise: red ends up on top
        let photo = try Photo(contentsOf: input)
        #expect(photo.image.width == 20 && photo.image.height == 40)
        #expect(photo.image[10, 5, 0] > 0.9 && photo.image[10, 35, 2] > 0.9)
        try photo.write(photo.image, to: output)
        #expect(try read(output).properties[kCGImagePropertyOrientation] as? Int ?? 1 == 1)
        #expect(try Photo(contentsOf: output).image.height == 40)
    }

    @Test func keepsGrayAndSixteenBits() throws {
        let dir = try folder()
        let input = dir.appendingPathComponent("in.tif"), output = dir.appendingPathComponent("out.tif")
        try sample(input, type: .tiff, space: CGColorSpace.genericGrayGamma2_2, bits: 16)
        let photo = try Photo(contentsOf: input)
        try photo.write(photo.image, to: output)
        let image = try read(output).image
        #expect(image.colorSpace?.model == .monochrome)
        #expect(image.bitsPerComponent == 16)
        let result = try Photo(contentsOf: output).image
        #expect(abs(result[5, 5, 0] - photo.image[5, 5, 0]) < 0.002)
    }

    @Test func readsAHugeScanNoLargerThanAResult() throws {
        let dir = try folder()
        let input = dir.appendingPathComponent("huge.png")
        let context = CGContext(data: nil, width: 9600, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 9600, height: 40))
        let destination = CGImageDestinationCreateWithURL(input as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(destination))
        let photo = try Photo(contentsOf: input)
        #expect(photo.fileSize == PixelSize(width: 9600, height: 40))
        #expect(photo.image.width == 7680 && photo.image.height == 32)
        #expect(photo.image[4000, 16, 0] > 0.98 && photo.image[4000, 16, 1] < 0.02)
    }

    @Test(arguments: ["empty.jpg", "text.jpg", "cut.jpg"])
    func aBrokenFileIsRefusedNotACrash(name: String) throws {
        let url = try folder().appendingPathComponent(name)
        let portrait = try Data(contentsOf: Bundle.module.url(forResource: "Fixtures/portrait", withExtension: "jpg")!)
        try (name == "empty.jpg" ? Data() : name == "text.jpg" ? Data("not a photo".utf8) : portrait.prefix(200)).write(to: url)
        #expect(throws: PhotoError.unreadable) { try Photo(contentsOf: url) }
    }

    @Test func writesHEICWithTenBits() throws {
        let dir = try folder()
        let input = dir.appendingPathComponent("in.png"), output = dir.appendingPathComponent("out.heic")
        try sample(input, type: .png)
        let photo = try Photo(contentsOf: input)
        try photo.write(photo.image, to: output, options: ExportOptions(type: .heic, deepColour: true))
        #expect(try read(output).image.bitsPerComponent == 10)
    }

    @Test func neverReplacesAFile() throws {
        let input = try folder().appendingPathComponent("in.png")
        try sample(input, type: .png)
        let before = try Data(contentsOf: input)
        let photo = try Photo(contentsOf: input)
        #expect(throws: PhotoError.alreadyExists) { try photo.write(photo.image, to: input) }
        #expect(try Data(contentsOf: input) == before)
    }
}

@Suite struct TilerTests {
    @Test func lastTileEndsOnTheEdge() {
        let tiler = Tiler(tileSize: 256, scale: 4)
        #expect(tiler.positions(256, tile: 256) == [0])
        #expect(tiler.positions(305, tile: 256) == [0, 49])
        #expect(tiler.positions(500, tile: 256) == [0, 192, 244])
        #expect(tiler.tileCount(width: 305, height: 500) == 6)
    }

    @Test func fittedTilesCoverEverySizeWithNoMoreThanSquaresWould() {
        let squares = Tiler(tileSize: 1024, scale: 1)
        for length in Array(stride(from: 1, through: 7680, by: 7)) + [1024, 1025, 1792, 1793, 7680] {
            let fitted = Tiler.fitting(PixelSize(width: length, height: 900))
            let side = fitted.tile.width, places = fitted.positions(length, tile: side)
            #expect(side % 16 == 0 && side >= 512 && side <= 1024)
            #expect(places.count <= squares.positions(length, tile: 1024).count, "\(length)")
            #expect(places[0] == 0 && places.last! + side >= length)
            for (a, b) in zip(places, places.dropFirst()) { #expect(a + side - b >= side / 4 - 1, "\(length)") }
        }
        // A portrait enlarged to 1200×1600: four tiles either way, of 60% of the pixels.
        let portrait = Tiler.fitting(PixelSize(width: 1200, height: 1600))
        #expect(portrait.tileCount(width: 1200, height: 1600) == 4 && portrait.work(width: 1200, height: 1600) < 2.5)
    }

    @Test func fittedTilingIsInvisibleForALocalModel() throws {
        var image = RGBImage(width: 1100, height: 640)
        for i in image.pixels.indices { image.pixels[i] = Float((i * 37) % 101) / 100 }
        let size = PixelSize(width: 1100, height: 640), tiler = Tiler.fitting(size)
        let whole = Enlargement(of: image, to: size, filter: .torch)
        let out = try tiler.upscale(size, cut: { whole.tile(left: $0, top: $1, size: tiler.tile) }) { $0 }
        #expect(zip(out.pixels, image.pixels).allSatisfy { abs($0 - $1) < 1e-4 })
    }

    @Test(arguments: [(5, 3), (16, 16), (41, 23)])
    func tilingIsInvisibleForALocalModel(size: (Int, Int)) throws {
        var image = RGBImage(width: size.0, height: size.1)
        for i in image.pixels.indices { image.pixels[i] = Float((i * 37) % 101) / 100 }
        let out = try Tiler(tileSize: 16, scale: 2).upscale(image, model: doubled)
        let want = doubled(image)
        #expect(out.width == want.width && out.height == want.height)
        #expect(zip(out.pixels, want.pixels).allSatisfy { abs($0 - $1) < 1e-4 })
    }

    @Test(arguments: [Enlargement.Filter.torch, .pillow])
    func tilesOfAnEnlargementAreCutFromTheWhole(filter: Enlargement.Filter) {
        var image = RGBImage(width: 30, height: 20)
        for i in image.pixels.indices { image.pixels[i] = Float((i * 37) % 101) / 100 }
        let big = Enlargement(of: image, to: PixelSize(width: 50, height: 33), filter: filter)
        let whole = big.tile(left: 0, top: 0, side: 50), part = big.tile(left: 20, top: 9, side: 16)
        for y in 0..<16 { for x in 0..<16 { #expect(abs(part[x, y, 1] - whole[20 + x, 9 + y, 1]) < 1e-5) } }
        // The same size changes nothing, and past the edge the last pixels repeat.
        let same = Enlargement(of: image, to: PixelSize(width: 30, height: 20), filter: filter).tile(left: 0, top: 0, side: 32)
        #expect(abs(same[7, 5, 0] - image[7, 5, 0]) < 0.003 && same[31, 31, 2] == same[29, 19, 2])
    }

    @Test(arguments: [(5, 3), (41, 23)])
    func threePassesGiveTheSameAsOne(size: (Int, Int)) throws {
        var image = RGBImage(width: size.0, height: size.1)
        for i in image.pixels.indices { image.pixels[i] = Float((i * 37) % 101) / 100 }
        let tiler = Tiler(tileSize: 16, scale: 2)
        var order = [String]()
        var last = 0
        let want = try tiler.upscale(image, model: doubled)
        let whole = Enlargement(of: image, to: PixelSize(width: size.0, height: size.1), filter: .torch)
        let out = try tiler.upscale(whole.size, progress: { done, total in
            #expect(done >= last && done <= total)
            last = done
        }, prepare: { left, top -> RGBImage in
            order.append("prepare")
            return whole.tile(left: left, top: top, side: 16)
        },
           process: { order.append("process"); return $0 },
           finish: { order.append("finish"); return doubled($0) })
        #expect(zip(out.pixels, want.pixels).allSatisfy { abs($0 - $1) < 1e-4 })
        // Every tile goes through each pass before the next pass starts.
        let n = tiler.tileCount(width: size.0, height: size.1)
        #expect(order == Array(repeating: "prepare", count: n) + Array(repeating: "process", count: n)
            + Array(repeating: "finish", count: n))
        #expect(last == n * 10)
    }
}

@Suite struct FolderQueueTests {
    private struct Broken: Error {}

    @Test func failuresDoNotStopTheRestAndStateSurvivesReopening() async throws {
        let dir = try folder()
        let file = dir.appendingPathComponent("queue.json")
        let queue = try FolderQueue(file: file)
        try await queue.add(["a", "b", "c"].map { (dir.appendingPathComponent($0), dir.appendingPathComponent($0 + "-out")) })
        try await queue.run { if $0.source.lastPathComponent == "b" { throw Broken() } }
        let states = try await FolderQueue(file: file).jobs.map(\.state)
        #expect(states == [.done, .failed("Broken()"), .done])
    }

    @Test(arguments: [false, true])
    func interruptedJobIsRedoneUnlessItsResultExists(resultExists: Bool) async throws {
        let dir = try folder()
        let file = dir.appendingPathComponent("queue.json")
        let destination = dir.appendingPathComponent("out")
        let job = FolderQueue.Job(id: UUID(), source: dir, destination: destination, state: .running)
        try JSONEncoder().encode([job]).write(to: file)
        if resultExists { try Data().write(to: destination) }
        let state = try await FolderQueue(file: file).jobs[0].state
        #expect(state == (resultExists ? .done : .waiting))
    }

    @Test func cancelledJobWaitsAgain() async throws {
        let dir = try folder()
        let queue = try FolderQueue(file: dir.appendingPathComponent("queue.json"))
        try await queue.add([(dir, dir.appendingPathComponent("out"))])
        try await queue.run { _ in throw CancellationError() }
        #expect(await queue.jobs[0].state == .waiting)
    }
}

@Suite struct FaceTests {
    @Test func findsTheFaceAndCentresThePreviewOnIt() throws {
        let url = try #require(Bundle.module.url(forResource: "portrait", withExtension: "jpg", subdirectory: "Fixtures"))
        let photo = try Photo(contentsOf: url)
        let faces = try photo.faces()
        #expect(faces.count == 1)
        let face = try #require(faces.first)
        #expect(CGRect(x: 0, y: 0, width: photo.image.width, height: photo.image.height).contains(face))
        // A head is in the upper part of a portrait: a flipped axis would put it in the lower one.
        #expect(face.midY < Double(photo.image.height) * 0.6)
        let crop = photo.image.cropped(to: CGRect(x: 10, y: 20, width: 30, height: 40))
        #expect(crop.width == 30 && crop.height == 40 && crop[0, 0, 0] == photo.image[10, 20, 0])
    }

    @Test func findsNoneInAPlainPicture() throws {
        let input = try folder().appendingPathComponent("in.png")
        try sample(input, type: .png)
        #expect(try Photo(contentsOf: input).faces().isEmpty)
    }
}

@Suite struct FadingTests {
    /// Greys and colours over the whole range.
    private func chart() -> RGBImage {
        var image = RGBImage(width: 64, height: 64)
        for y in 0..<64 {
            for x in 0..<64 {
                let grey = Float(x) / 63, tint = Float(y % 8) / 7 * 0.2
                image[x, y, 0] = min(grey + tint, 1)
                image[x, y, 1] = grey
                image[x, y, 2] = max(grey - tint, 0)
            }
        }
        return image
    }

    @Test func takesOutAPinkCast() {
        let original = chart()
        var faded = original
        for i in 0..<(64 * 64) {
            faded.pixels[i * 3] = 0.45 + 0.5 * original.pixels[i * 3]
            faded.pixels[i * 3 + 1] = 0.25 + 0.4 * original.pixels[i * 3 + 1]
            faded.pixels[i * 3 + 2] = 0.35 + 0.45 * original.pixels[i * 3 + 2]
        }
        func distance(_ a: RGBImage) -> Float {
            zip(a.pixels, original.pixels).map { abs($0 - $1) }.reduce(0, +) / Float(a.pixels.count)
        }
        let fixed = Fading(of: faded).corrected(faded)
        #expect(distance(faded) > 0.15 && distance(fixed) < 0.05)
    }

    @Test func keepsGreyGreyAndAFlatPictureQuiet() {
        var grey = chart()
        for i in 0..<(64 * 64) {
            let level = 0.3 + 0.4 * grey.pixels[i * 3 + 1]
            for c in 0..<3 { grey.pixels[i * 3 + c] = level }
        }
        let fixed = Fading(of: grey).corrected(grey)
        var isGrey = true
        for i in 0..<(64 * 64) where fixed.pixels[i * 3] != fixed.pixels[i * 3 + 2] { isGrey = false }
        #expect(isGrey)
        var flat = RGBImage(width: 32, height: 32)
        for i in flat.pixels.indices { flat.pixels[i] = 0.5 + Float(i % 5) * 0.001 }
        let quiet = Fading(of: flat).corrected(flat)
        #expect(quiet.pixels.max()! - quiet.pixels.min()! < 0.05)
    }
}

@Suite struct OutputSizeTests {
    @Test(arguments: [
        (OutputSize.times(4), true, 1200, 1600),
        (.times(4), false, 1200, 1600),
        (.times(2), true, 600, 800),
        // 20×30 cm at 300 ppi is 2362×3543, and a 3:4 picture meets the width first.
        (.print(widthCM: 30, heightCM: 20), true, 2362, 3150),
        (.print(widthCM: 20, heightCM: 30), false, 1200, 1600),
    ])
    func keepsTheShape(size: OutputSize, isPro: Bool, width: Int, height: Int) {
        let result = size.pixels(width: 300, height: 400, isPro: isPro)
        #expect(result == PixelSize(width: width, height: height))
    }

    @Test func largeResultsStopAtTheLimit() {
        #expect(OutputSize.times(4).pixels(width: 4000, height: 3000, isPro: true) == PixelSize(width: 7680, height: 5760))
    }

    @Test func resizingKeepsColourAndPlace() {
        var image = RGBImage(width: 40, height: 20)
        for y in 0..<20 {
            for x in 0..<40 { image[x, y, x < 20 ? 0 : 2] = 1 }
        }
        let small = image.resized(width: 20, height: 10)
        #expect(small[3, 5, 0] > 0.99 && small[3, 5, 2] < 0.01)
        #expect(small[16, 5, 2] > 0.99 && small[16, 5, 0] < 0.01)
    }
}
