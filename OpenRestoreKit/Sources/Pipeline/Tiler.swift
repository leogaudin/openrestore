import Foundation

/// Runs a fixed-size upscaler over an image of any size: overlapping tiles, blended with a Hann window.
public struct Tiler: Sendable {
    public let tileSize: Int
    public let scale: Int
    let stride: Int

    /// - Parameters:
    ///   - tileSize: side of the square the model takes, in input pixels.
    ///   - overlap: fraction of a tile shared with its neighbour.
    public init(tileSize: Int, scale: Int, overlap: Double = 0.25) {
        precondition(tileSize > 1 && scale > 0 && overlap > 0 && overlap < 1)
        self.tileSize = tileSize
        self.scale = scale
        stride = max(1, Int(Double(tileSize) * (1 - overlap)))
    }

    /// Where tiles start along one side. The last one ends exactly on the edge.
    func positions(_ length: Int) -> [Int] {
        guard length > tileSize else { return [0] }
        var out = Array(Swift.stride(from: 0, to: length - tileSize, by: stride))
        if out.last! + tileSize < length { out.append(length - tileSize) }
        return out
    }

    public func tileCount(width: Int, height: Int) -> Int {
        positions(width).count * positions(height).count
    }

    /// - Parameters:
    ///   - progress: called before each tile and at the end, with the tiles done and the total.
    ///   - model: takes a `tileSize` square and returns it `scale` times larger.
    public func upscale(_ image: RGBImage, progress: ((Int, Int) -> Void)? = nil,
                        model: (RGBImage) throws -> RGBImage) throws -> RGBImage {
        let side = tileSize * scale
        var out = RGBImage(width: image.width * scale, height: image.height * scale)
        var weights = [Float](repeating: 0, count: out.width * out.height)
        let columns = positions(image.width), rows = positions(image.height)

        for (row, top) in rows.enumerated() {
            for (column, left) in columns.enumerated() {
                try Task.checkCancellation()
                progress?(row * columns.count + column, rows.count * columns.count)
                let result = try model(tile(of: image, left: left, top: top))
                precondition(result.width == side && result.height == side, "the model returned the wrong size")
                let across = window(first: column == 0, last: column == columns.count - 1)
                let down = window(first: row == 0, last: row == rows.count - 1)
                for y in 0..<min(side, out.height - top * scale) {
                    for x in 0..<min(side, out.width - left * scale) {
                        let ox = left * scale + x, oy = top * scale + y
                        let weight = across[x] * down[y]
                        weights[oy * out.width + ox] += weight
                        for c in 0..<3 { out[ox, oy, c] += result[x, y, c] * weight }
                    }
                }
            }
        }
        progress?(rows.count * columns.count, rows.count * columns.count)
        for i in weights.indices {
            for c in 0..<3 { out.pixels[i * 3 + c] /= max(weights[i], 1e-6) }
        }
        return out
    }

    /// Images smaller than a tile are extended by repeating their last row and column.
    private func tile(of image: RGBImage, left: Int, top: Int) -> RGBImage {
        var out = RGBImage(width: tileSize, height: tileSize)
        for y in 0..<tileSize {
            for x in 0..<tileSize {
                let sx = min(left + x, image.width - 1), sy = min(top + y, image.height - 1)
                for c in 0..<3 { out[x, y, c] = image[sx, sy, c] }
            }
        }
        return out
    }

    /// Flat on the image's own edges, fading where another tile takes over.
    private func window(first: Bool, last: Bool) -> [Float] {
        let side = tileSize * scale
        return (0..<side).map { i in
            if (first && i < side / 2) || (last && i >= side / 2) { return 1 }
            return Float(0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(side)))
        }
    }
}
