import Testing
@testable import SeedVR2
import Pipeline

@Suite struct WindowTests {
    @Test(arguments: [(64, 64), (90, 160), (37, 53)], [false, true])
    func windowsTileTheGridOnce(size: (Int, Int), shifted: Bool) {
        let windows = Transformer(weights: [:]).windows(height: size.0, width: size.1, shifted: shifted)
        #expect(windows.order.sorted() == (0..<Int32(size.0 * size.1)).map { $0 })
        #expect(windows.spans.reduce(0) { $0 + $1.height * $1.width } == size.0 * size.1)
        #expect(windows.angles.count == size.0 * size.1 * 60)
        for (i, token) in windows.order.enumerated() { #expect(windows.inverse[Int(token)] == Int32(i)) }
    }

    @Test func windowsKeepTheSizeTheyHadInTheTrainingFrame() {
        // 90 × 160 tokens are twice the 45 × 80 frame the model was trained on: 3 × 3 windows there, 6 × 6 here.
        let windows = Transformer(weights: [:]).windows(height: 90, width: 160, shifted: false)
        #expect(windows.spans.count == 36)
        #expect(windows.spans.allSatisfy { $0.height <= 15 && $0.width <= 27 })
    }

    @Test func enlargingKeepsAFlatPictureFlatAndTheRightSize() {
        var image = RGBImage(width: 7, height: 5)
        for i in image.pixels.indices { image.pixels[i] = 0.5 }
        let big = Enlargement(of: image, to: PixelSize(width: image.width * 4, height: image.height * 4), filter: .pillow)
            .tile(left: 0, top: 0, side: image.width * 4)
        #expect(big.width == 28 && big.height == 28)
        #expect(big.pixels.allSatisfy { abs($0 - 0.5) < 1 / 255 })
    }
}
