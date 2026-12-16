/// Pixels as the models see them: interleaved RGB floats in 0...1, upright.
public struct RGBImage: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public var pixels: [Float]

    public init(width: Int, height: Int, pixels: [Float]? = nil) {
        precondition(width > 0 && height > 0)
        precondition(pixels == nil || pixels!.count == width * height * 3)
        self.width = width
        self.height = height
        self.pixels = pixels ?? [Float](repeating: 0, count: width * height * 3)
    }

    public subscript(x: Int, y: Int, channel: Int) -> Float {
        get { pixels[(y * width + x) * 3 + channel] }
        set { pixels[(y * width + x) * 3 + channel] = newValue }
    }

    /// Applies an EXIF orientation (1...8), giving the picture the way it is meant to be seen.
    func oriented(_ orientation: Int) -> RGBImage {
        guard (2...8).contains(orientation) else { return self }
        let swaps = orientation >= 5
        var out = RGBImage(width: swaps ? height : width, height: swaps ? width : height)
        for y in 0..<out.height {
            for x in 0..<out.width {
                let (sx, sy): (Int, Int) = switch orientation {
                case 2: (width - 1 - x, y)
                case 3: (width - 1 - x, height - 1 - y)
                case 4: (x, height - 1 - y)
                case 5: (y, x)
                case 6: (y, height - 1 - x)
                case 7: (width - 1 - y, height - 1 - x)
                default: (width - 1 - y, x)
                }
                for c in 0..<3 { out[x, y, c] = self[sx, sy, c] }
            }
        }
        return out
    }
}
