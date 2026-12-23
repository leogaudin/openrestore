import Foundation

/// Runs a fixed-size upscaler over an image of any size: overlapping tiles, blended with a Hann window.
public struct Tiler: Sendable {
    /// What the model is given at a time, in input pixels.
    public let tile: PixelSize
    public let scale: Int
    private let overlap: Double

    /// - Parameters:
    ///   - tileSize: side of the square a model with a fixed size takes, in input pixels.
    ///   - overlap: fraction of a tile shared with its neighbour.
    public init(tileSize: Int, scale: Int, overlap: Double = 0.25) {
        self.init(tile: PixelSize(width: tileSize, height: tileSize), scale: scale, overlap: overlap)
    }

    private init(tile: PixelSize, scale: Int, overlap: Double) {
        precondition(tile.width > 1 && tile.height > 1 && scale > 0 && overlap > 0 && overlap < 1)
        self.tile = tile
        self.scale = scale
        self.overlap = overlap
    }

    /// Tiles cut to fit a picture, for a model that takes any size: as few as with squares of `largest`, but no
    /// larger than covering it with the same overlap needs. A model's time goes with the pixels it is given.
    public static func fitting(_ size: PixelSize, largest: Int = 1024, smallest: Int = 512, step: Int = 16,
                               overlap: Double = 0.25) -> Tiler {
        func side(_ length: Int) -> Int {
            let stride = Double(largest) * (1 - overlap)
            let count = length <= largest ? 1 : Int((Double(length - largest) / stride).rounded(.up)) + 1
            // Each tile after the first adds what it doesn't share. Rounding down strides must not leave a gap.
            let needed = Double(length + count) / (Double(count) - overlap * Double(count - 1))
            return min(max(Int((needed / Double(step)).rounded(.up)) * step, smallest), largest)
        }
        return Tiler(tile: PixelSize(width: side(size.width), height: side(size.height)), scale: 1, overlap: overlap)
    }

    /// Where tiles start along one side. The last one ends exactly on the edge.
    func positions(_ length: Int, tile side: Int) -> [Int] {
        guard length > side else { return [0] }
        let stride = max(1, Int(Double(side) * (1 - overlap)))
        var out = Array(Swift.stride(from: 0, to: length - side, by: stride))
        if out.last! + side < length { out.append(length - side) }
        return out
    }

    public func tileCount(width: Int, height: Int) -> Int {
        positions(width, tile: tile.width).count * positions(height, tile: tile.height).count
    }

    /// The work a picture is, in squares of 1024: what its time goes with.
    public func work(width: Int, height: Int) -> Double {
        Double(tileCount(width: width, height: height) * tile.width * tile.height) / Double(1024 * 1024)
    }

    /// - Parameters:
    ///   - progress: called before each tile and at the end, with the tiles done and the total.
    ///   - model: takes a tile and returns it `scale` times larger.
    public func upscale(_ image: RGBImage, progress: ((Int, Int) -> Void)? = nil,
                        model: (RGBImage) throws -> RGBImage) throws -> RGBImage {
        try upscale(PixelSize(width: image.width, height: image.height),
                    cut: { cut(image, left: $0, top: $1) }, progress: progress, model: model)
    }

    /// The same for a picture that is not in memory: `cut` makes the tile whose corner is at (left, top).
    public func upscale(_ size: PixelSize, cut: (Int, Int) -> RGBImage, progress: ((Int, Int) -> Void)? = nil,
                        model: (RGBImage) throws -> RGBImage) throws -> RGBImage {
        var blend = Blend(tiler: self, width: size.width, height: size.height)
        let columns = positions(size.width, tile: tile.width), rows = positions(size.height, tile: tile.height)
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
        let columns = positions(size.width, tile: tile.width), rows = positions(size.height, tile: tile.height)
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
            let across = tiler.positions(width, tile: tiler.tile.width), down = tiler.positions(height, tile: tiler.tile.height)
            columns = across.count
            rows = down.count
            out = RGBImage(width: width * tiler.scale, height: height * tiler.scale)
            self.across = tiler.sums(across, tile: tiler.tile.width, length: width)
            self.down = tiler.sums(down, tile: tiler.tile.height, length: height)
        }

        mutating func add(_ result: RGBImage, row: Int, column: Int, left: Int, top: Int) {
            let scale = tiler.scale, width = tiler.tile.width * scale, height = tiler.tile.height * scale
            precondition(result.width == width && result.height == height, "the model returned the wrong size")
            let across = tiler.window(width, first: column == 0, last: column == columns - 1)
            let down = tiler.window(height, first: row == 0, last: row == rows - 1)
            for y in 0..<min(height, out.height - top * scale) {
                for x in 0..<min(width, out.width - left * scale) {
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

    private func sums(_ positions: [Int], tile side: Int, length: Int) -> [Float] {
        var out = [Float](repeating: 0, count: length * scale)
        for (i, position) in positions.enumerated() {
            let window = window(side * scale, first: i == 0, last: i == positions.count - 1)
            for x in 0..<min(window.count, out.count - position * scale) { out[position * scale + x] += window[x] }
        }
        return out
    }

    /// Images smaller than a tile are extended by repeating their last row and column.
    private func cut(_ image: RGBImage, left: Int, top: Int) -> RGBImage {
        var out = RGBImage(width: tile.width, height: tile.height)
        for y in 0..<tile.height {
            for x in 0..<tile.width {
                let sx = min(left + x, image.width - 1), sy = min(top + y, image.height - 1)
                for c in 0..<3 { out[x, y, c] = image[sx, sy, c] }
            }
        }
        return out
    }

    /// Flat on the image's own edges, fading where another tile takes over.
    private func window(_ side: Int, first: Bool, last: Bool) -> [Float] {
        (0..<side).map { i in
            if (first && i < side / 2) || (last && i >= side / 2) { return 1 }
            return Float(0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(side)))
        }
    }
}
