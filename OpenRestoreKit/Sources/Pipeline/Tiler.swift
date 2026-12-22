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
        try upscale(PixelSize(width: image.width, height: image.height),
                    cut: { tile(of: image, left: $0, top: $1) }, progress: progress, model: model)
    }

    /// The same for a picture that is not in memory: `cut` makes the tile whose corner is at (left, top).
    public func upscale(_ size: PixelSize, cut: (Int, Int) -> RGBImage, progress: ((Int, Int) -> Void)? = nil,
                        model: (RGBImage) throws -> RGBImage) throws -> RGBImage {
        var blend = Blend(tiler: self, width: size.width, height: size.height)
        let columns = positions(size.width), rows = positions(size.height)
        for (row, top) in rows.enumerated() {
            for (column, left) in columns.enumerated() {
                try Task.checkCancellation()
                progress?(row * columns.count + column, rows.count * columns.count)
                blend.add(try model(cut(left, top)), row: row, column: column, left: left, top: top)
            }
        }
        progress?(rows.count * columns.count, rows.count * columns.count)
        return blend.finish()
    }

    /// The same in three passes over all the tiles, for a model whose parts are too big to keep in memory together:
    /// each part is loaded, used on every tile, and dropped before the next. `progress` counts the three passes
    /// as 1, 8 and 1 parts in 10 of a tile, with the total 10 times the tiles.
    /// - Parameters:
    ///   - prepare: from a tile's left and top to what the middle part needs (small, as it is kept for every tile).
    ///   - process: the middle part, run on every tile's result of `prepare`.
    ///   - finish: from the middle part's result to the tile `scale` times larger.
    public func upscale<State>(_ size: PixelSize, progress: ((Int, Int) -> Void)? = nil,
                               prepare: (Int, Int) throws -> State, process: (State) throws -> State,
                               finish: (State) throws -> RGBImage) throws -> RGBImage {
        var blend = Blend(tiler: self, width: size.width, height: size.height)
        let columns = positions(size.width), rows = positions(size.height)
        let places = rows.enumerated().flatMap { row, top in
            columns.enumerated().map { column, left in (row: row, column: column, left: left, top: top) }
        }
        let total = places.count * 10
        var states = [State]()
        for (i, place) in places.enumerated() {
            try Task.checkCancellation()
            progress?(i, total)
            states.append(try prepare(place.left, place.top))
        }
        for i in states.indices {
            try Task.checkCancellation()
            progress?(places.count + i * 8, total)
            states[i] = try process(states[i])
        }
        for (i, place) in places.enumerated() {
            try Task.checkCancellation()
            progress?(places.count * 9 + i, total)
            blend.add(try finish(states[i]), row: place.row, column: place.column, left: place.left, top: place.top)
        }
        progress?(total, total)
        return blend.finish()
    }

    /// The tiles' results laid over each other, weighted by the Hann windows.
    private struct Blend {
        let tiler: Tiler
        let columns: Int, rows: Int
        var out: RGBImage
        /// The windows' sums. Tiles form a grid, so each pixel's is the product of its column's and its row's.
        var across: [Float], down: [Float]

        init(tiler: Tiler, width: Int, height: Int) {
            self.tiler = tiler
            columns = tiler.positions(width).count
            rows = tiler.positions(height).count
            out = RGBImage(width: width * tiler.scale, height: height * tiler.scale)
            across = tiler.sums(tiler.positions(width), length: width)
            down = tiler.sums(tiler.positions(height), length: height)
        }

        mutating func add(_ result: RGBImage, row: Int, column: Int, left: Int, top: Int) {
            let scale = tiler.scale, side = tiler.tileSize * scale
            precondition(result.width == side && result.height == side, "the model returned the wrong size")
            let across = tiler.window(first: column == 0, last: column == columns - 1)
            let down = tiler.window(first: row == 0, last: row == rows - 1)
            for y in 0..<min(side, out.height - top * scale) {
                for x in 0..<min(side, out.width - left * scale) {
                    let ox = left * scale + x, oy = top * scale + y
                    let weight = across[x] * down[y]
                    for c in 0..<3 { out[ox, oy, c] += result[x, y, c] * weight }
                }
            }
        }

        mutating func finish() -> RGBImage {
            for y in 0..<out.height {
                for x in 0..<out.width {
                    let weight = max(across[x] * down[y], 1e-6)
                    for c in 0..<3 { out[x, y, c] /= weight }
                }
            }
            return out
        }
    }

    private func sums(_ positions: [Int], length: Int) -> [Float] {
        var out = [Float](repeating: 0, count: length * scale)
        for (i, position) in positions.enumerated() {
            let window = window(first: i == 0, last: i == positions.count - 1)
            for x in 0..<min(window.count, out.count - position * scale) { out[position * scale + x] += window[x] }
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
