import Foundation
import MLX
import MLXFFT

/// The one-step sampler can leave a trace of its noise in flat or dark areas, which the autoencoder decodes as a
/// regular 8 pixel texture. This measures it, as mlx-gen does, so that only the tiles showing it are redone.
enum Residue {
    static let refineSteps = 4
    private static let side = 256
    private static let minimumPercent: Float = 3
    private static let minimumOverSource: Float = 2

    /// Both pictures are (1, height, width, 3), in any value range: only shares of energy are compared.
    static func isPresent(in decoded: MLXArray, source: MLXArray) -> Bool {
        let out = latticePercent(decoded)
        return out > max(minimumPercent, minimumOverSource * max(latticePercent(source), 0.5))
    }

    /// The largest share, among 256 pixel squares, of the fine detail's energy that sits on the 8 pixel grid.
    /// Zero for a picture smaller than a square.
    static func latticePercent(_ image: MLXArray) -> Float {
        let (height, width) = (image.dim(1), image.dim(2))
        guard height >= side, width >= side else { return 0 }
        let luminance = image[0].asType(.float32).mean(axis: -1)
        var squares = [MLXArray]()
        for y in stride(from: 0, through: height - side, by: side) {
            for x in stride(from: 0, through: width - side, by: side) {
                squares.append(luminance[y..<(y + side), x..<(x + side)])
            }
        }
        let hann = MLXArray((0..<side).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(side - 1))) })
        let stacked = stacked(squares)
        let windowed = (stacked - stacked.mean(axes: [1, 2], keepDims: true))
            * hann.reshaped([side, 1]) * hann.reshaped([1, side])
        let magnitude = abs(fft2(windowed, axes: [1, 2]))
        let spectrum = magnitude * magnitude

        var high = [Float](repeating: 0, count: side * side)
        var lattice = high
        for row in 0..<side {
            for column in 0..<side {
                // Frequencies in the transform's own order: 0...127, then -128...-1.
                let fy = row < side / 2 ? row : row - side, fx = column < side / 2 ? column : column - side
                guard fy * fy + fx * fx >= side else { continue }
                high[row * side + column] = 1
                let near = { (f: Int) in abs(f) % 32 <= 1 || abs(f) % 32 >= 31 }
                if near(fy) && near(fx) { lattice[row * side + column] = 1 }
            }
        }
        let total = (spectrum * MLXArray(high, [side, side])).sum(axes: [1, 2])
        let onGrid = (spectrum * MLXArray(lattice, [side, side])).sum(axes: [1, 2])
        return (100 * onGrid / maximum(total, MLXArray(Float(1e-12)))).max().item(Float.self)
    }
}
