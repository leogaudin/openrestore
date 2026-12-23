import Foundation

/// A width and height in pixels.
public struct PixelSize: Sendable, Equatable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// A photo enlarged to the size asked for, computed one tile at a time: a big one would not fit in memory whole.
/// The models that redraw a picture start from this, so they work at the final size and not beyond it.
public struct Enlargement: Sendable {
    /// Whose bicubic filter to follow: each model was trained on one.
    public enum Filter: Sendable {
        /// PyTorch's: a = -0.75, the edge pixels repeated.
        case torch
        /// Pillow's: a = -0.5, the weights renormalised at the edges, rounded to 8 bits after each pass.
        case pillow
    }

    public let size: PixelSize
    private let image: RGBImage
    private let filter: Filter
    private let columns: [(start: Int, weights: [Float])]
    private let rows: [(start: Int, weights: [Float])]

    public init(of image: RGBImage, to size: PixelSize, filter: Filter) {
        self.size = size
        self.filter = filter
        // Bicubic skips pixels when it makes a picture smaller, so that is done with a proper filter first.
        self.image = image.resized(width: min(image.width, size.width), height: min(image.height, size.height))
        columns = Self.taps(from: self.image.width, to: size.width, filter)
        rows = Self.taps(from: self.image.height, to: size.height, filter)
    }

    /// For each output position, the first input position it reads and the weights from there.
    private static func taps(from count: Int, to length: Int, _ filter: Filter) -> [(start: Int, weights: [Float])] {
        let a = filter == .torch ? -0.75 : -0.5
        func kernel(_ x: Double) -> Double {
            let x = abs(x)
            if x <= 1 { return ((a + 2) * x - (a + 3)) * x * x + 1 }
            return x < 2 ? (((x - 5) * x + 8) * x - 4) * a : 0
        }
        let factor = Double(length) / Double(count)
        return (0..<length).map { i in
            let center = (Double(i) + 0.5) / factor
            switch filter {
            case .pillow:
                let start = max(Int(center - 2 + 0.5), 0), end = min(Int(center + 2 + 0.5), count)
                let raw = (start..<end).map { kernel(Double($0) - center + 0.5) }
                let sum = raw.reduce(0, +)
                return (start, raw.map { Float($0 / sum) })
            case .torch:
                let source = center - 0.5, base = Int(source.rounded(.down))
                let start = min(max(base - 1, 0), count - 1), end = min(max(base + 2, 0), count - 1)
                var weights = [Float](repeating: 0, count: end - start + 1)
                for position in base - 1...base + 2 {
                    weights[min(max(position, 0), count - 1) - start] += Float(kernel(source - Double(position)))
                }
                return (start, weights)
            }
        }
    }

    /// The part of `size` at (`left`, `top`). Past the picture's edge, its last row and column repeat.
    public func tile(left: Int, top: Int, side: Int) -> RGBImage {
        tile(left: left, top: top, size: PixelSize(width: side, height: side))
    }

    public func tile(left: Int, top: Int, size part: PixelSize) -> RGBImage {
        func rounded(_ value: Float) -> Float {
            let value = min(max(value, 0), 1)
            return filter == .pillow ? (value * 255).rounded() / 255 : value
        }
        let across = (0..<part.width).map { columns[min(left + $0, size.width - 1)] }
        let down = (0..<part.height).map { rows[min(top + $0, size.height - 1)] }
        let first = down.map(\.start).min()!, last = down.map { $0.start + $0.weights.count }.max()!
        var wide = RGBImage(width: part.width, height: last - first)
        for y in 0..<wide.height {
            for (x, tap) in across.enumerated() {
                for c in 0..<3 {
                    var sum: Float = 0
                    for (k, weight) in tap.weights.enumerated() { sum += image[tap.start + k, first + y, c] * weight }
                    wide[x, y, c] = filter == .pillow ? rounded(sum) : sum
                }
            }
        }
        var out = RGBImage(width: part.width, height: part.height)
        for (y, tap) in down.enumerated() {
            for x in 0..<part.width {
                for c in 0..<3 {
                    var sum: Float = 0
                    for (k, weight) in tap.weights.enumerated() { sum += wide[x, tap.start - first + k, c] * weight }
                    out[x, y, c] = rounded(sum)
                }
            }
        }
        return out
    }
}
