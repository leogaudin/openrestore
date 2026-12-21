import Foundation
import MLX
import MLXRandom
import Pipeline

/// 4× restoration with SeedVR2 7B (Apache-2.0), 4-bit or 8-bit.
///
/// The transformer's weights are 4.4 GB and the autoencoder's working memory at 1024 pixels is several more, so
/// they are never in memory together: every tile is encoded, then every tile goes through the transformer, which is
/// dropped, then every tile is decoded.
public final class SeedVR2Upscaler {
    public static let tiler = Tiler(tileSize: 256, scale: 4)

    /// What one tile carries between the three passes.
    private struct Tile {
        let source: RGBImage
        /// The picture's latent and a mask of ones: (1, height, width, 17).
        let condition: MLXArray
        /// The restored latent, once the transformer has run.
        var latent: MLXArray?
    }

    private let folder: URL
    private let bits: Int
    private let vae: VAE
    /// The fixed prompt's embedding, (1, 58, 5120).
    private let text: MLXArray

    /// - Parameters:
    ///   - folder: holds `transformer/`, `vae/` and `pos_emb.safetensors`.
    ///   - bits: how the weights were quantized, 4 or 8.
    public init(folder: URL, bits: Int = 4) throws {
        self.folder = folder
        self.bits = bits
        vae = VAE(weights: try Self.load(folder, "vae"), bits: bits)
        text = try loadArrays(url: folder.appendingPathComponent("pos_emb.safetensors"))["embedding"]!
            .expandedDimensions(axis: 0)
        // The buffers MLX keeps for reuse would otherwise grow to many gigabytes.
        Memory.cacheLimit = 512 * 1024 * 1024
    }

    private static func load(_ folder: URL, _ directory: String) throws -> [String: MLXArray] {
        let base = folder.appendingPathComponent(directory)
        let files = try FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "safetensors" }
        return try files.reduce(into: [:]) { all, file in
            all.merge(try loadArrays(url: file)) { first, _ in first }
        }
    }

    /// - Parameters:
    ///   - steps: more steps give the model more room to invent. Left out, a tile takes the model's own single step,
    ///     and is redone in four when that step left its noise behind as a fine grid.
    ///   - refining: told when such a redo starts and ends, as it takes several times longer than the first try.
    public func upscale(_ image: RGBImage, steps: Int? = nil, seed: UInt64 = 42,
                        progress: ((Int, Int) -> Void)? = nil,
                        refining: ((Bool) -> Void)? = nil) throws -> RGBImage {
        precondition(steps ?? 1 >= 1, "At least one step")
        var transformer: Transformer?
        let tiles = Self.tiler.tileCount(width: image.width, height: image.height)
        var processed = 0
        return try Self.tiler.upscale(image, progress: progress, prepare: { tile in
            try encode(tile)
        }, process: { tile in
            if transformer == nil { transformer = Transformer(weights: try Self.load(folder, "transformer"), bits: bits) }
            var tile = tile
            tile.latent = try denoise(tile.condition, transformer!, steps: steps ?? 1, seed: seed)
            processed += 1
            if processed == tiles {
                transformer = nil
                Memory.clearCache()
            }
            return tile
        }, finish: { try finish($0, automatic: steps == nil, seed: seed, refining: refining) })
    }

    private func encode(_ tile: RGBImage) throws -> Tile {
        let big = Resize.enlarge(tile, by: 4)
        let pixels = MLXArray(big.pixels, [1, big.height, big.width, 3]) * 2 - 1
        let latent = try vae.encode(pixels.asType(.bfloat16)).asType(.float32)
        let condition = concatenated([latent, MLXArray.ones([latent.dim(0), latent.dim(1), latent.dim(2), 1])], axis: -1)
        eval(condition)
        return Tile(source: tile, condition: condition, latent: nil)
    }

    private func denoise(_ condition: MLXArray, _ transformer: Transformer, steps: Int, seed: UInt64) throws -> MLXArray {
        let (h, w) = (condition.dim(1), condition.dim(2))
        var sample = MLXRandom.normal([1, 16, h, w], key: MLXRandom.key(seed)).transposed(0, 2, 3, 1)
        for i in 0..<steps {
            let t = 1000 - Float(i) * 1000 / Float(steps)
            let s = 1000 - Float(i + 1) * 1000 / Float(steps)
            let out = try transformer(concatenated([sample, condition], axis: -1), text: text, timestep: t)
                .asType(.float32)
            let (tn, sn) = (t / 1000, s / 1000)
            let x0 = sample - tn * out
            sample = s > 0 ? (1 - sn) * x0 + sn * (sample + (1 - tn) * out) : x0
            eval(sample)
        }
        return sample
    }

    private func finish(_ tile: Tile, automatic: Bool, seed: UInt64, refining: ((Bool) -> Void)?) throws -> RGBImage {
        let big = Resize.enlarge(tile.source, by: 4)
        let pixels = MLXArray(big.pixels, [1, big.height, big.width, 3]) * 2 - 1
        var decoded = try decode(tile.latent!)
        if automatic && Residue.isPresent(in: decoded, source: pixels) {
            refining?(true)
            defer { refining?(false) }
            // The autoencoder's working memory goes before the transformer comes back.
            Memory.clearCache()
            var latent: MLXArray?
            do {
                let transformer = Transformer(weights: try Self.load(folder, "transformer"), bits: bits)
                latent = try denoise(tile.condition, transformer, steps: Residue.refineSteps, seed: seed)
            }
            Memory.clearCache()
            decoded = try decode(latent!)
        }
        let result = (Wavelet.reconstruct(content: decoded, style: pixels) + 1) * 0.5
        return RGBImage(width: big.width, height: big.height, pixels: result.asArray(Float.self))
    }

    private func decode(_ latent: MLXArray) throws -> MLXArray {
        let decoded = clip(try vae.decode(latent.asType(.bfloat16)).asType(.float32), min: -1, max: 1)
        eval(decoded)
        return decoded
    }
}

/// Resizing as the reference does it, with Pillow's bicubic filter.
enum Resize {
    /// Pillow's `Image.resize(..., BICUBIC)`: Catmull-Rom (a = -0.5), weights renormalised where the picture ends,
    /// the horizontal pass rounded to 8 bits before the vertical one.
    static func enlarge(_ image: RGBImage, by factor: Int) -> RGBImage {
        func kernel(_ x: Double) -> Double {
            let x = abs(x), a = -0.5
            if x < 1 { return ((a + 2) * x - (a + 3)) * x * x + 1 }
            return x < 2 ? (((x - 5) * x + 8) * x - 4) * a : 0
        }
        func taps(_ count: Int) -> [(start: Int, weights: [Float])] {
            (0..<count * factor).map { i in
                let center = (Double(i) + 0.5) / Double(factor)
                let start = max(Int(center - 2 + 0.5), 0), end = min(Int(center + 2 + 0.5), count)
                let raw = (start..<end).map { kernel(Double($0) - center + 0.5) }
                let sum = raw.reduce(0, +)
                return (start, raw.map { Float($0 / sum) })
            }
        }
        func eight(_ v: Float) -> Float { (min(max(v * 255, 0), 255)).rounded() / 255 }
        var wide = RGBImage(width: image.width * factor, height: image.height)
        for (x, tap) in taps(image.width).enumerated() {
            for y in 0..<image.height {
                for c in 0..<3 {
                    var sum: Float = 0
                    for (k, weight) in tap.weights.enumerated() { sum += image[tap.start + k, y, c] * weight }
                    wide[x, y, c] = eight(sum)
                }
            }
        }
        var out = RGBImage(width: wide.width, height: image.height * factor)
        for (y, tap) in taps(image.height).enumerated() {
            for x in 0..<wide.width {
                for c in 0..<3 {
                    var sum: Float = 0
                    for (k, weight) in tap.weights.enumerated() { sum += wide[x, tap.start + k, c] * weight }
                    out[x, y, c] = eight(sum)
                }
            }
        }
        return out
    }
}

/// Keeps the restored picture's detail and gives it back the colours of the enlarged original.
enum Wavelet {
    /// `content` and `style` in -1...1, (1, height, width, 3).
    static func reconstruct(content: MLXArray, style: MLXArray) -> MLXArray {
        func blur(_ image: MLXArray, radius: Int) -> MLXArray {
            let (h, w) = (image.dim(1), image.dim(2))
            let radius = min(radius, max(1, min(h, w) / 8))
            let edge = padded(image, widths: [0, [radius, radius], [radius, radius], 0], mode: .edge)
            let kernel: [[Float]] = [[0.0625, 0.125, 0.0625], [0.125, 0.25, 0.125], [0.0625, 0.125, 0.0625]]
            var out = MLXArray.zeros(image.shape)
            for (ky, dy) in [-1, 0, 1].enumerated() {
                for (kx, dx) in [-1, 0, 1].enumerated() {
                    let y = radius + dy * radius, x = radius + dx * radius
                    out = out + kernel[ky][kx] * edge[0..., y..<(y + h), x..<(x + w), 0...]
                }
            }
            return out
        }
        /// The sum of the detail at five scales, and what is left.
        func decompose(_ image: MLXArray) -> (high: MLXArray, low: MLXArray) {
            var high = MLXArray.zeros(image.shape), current = image
            for i in 0..<5 {
                let low = blur(current, radius: 1 << i)
                high = high + current - low
                current = low
            }
            return (high, current)
        }
        let result = clip(decompose(content).high + decompose(style).low, min: -1, max: 1)
        eval(result)
        return result
    }
}
