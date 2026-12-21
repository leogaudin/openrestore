import Foundation
import MLX
import Pipeline

/// 4× upscaling with Kandinsky ImageSR 2.0 (MIT), 4-bit.
public final class KandinskyUpscaler {
    public static let tiler = Tiler(tileSize: 256, scale: 4)
    /// Flow timesteps for Creativity 0 (closest to the original) to 8, at 4×.
    static let timesteps: [Float] = [0.17, 0.1885, 0.207, 0.2255, 0.244, 0.278, 0.312, 0.346, 0.38]
    /// The autoencoder's latent scale.
    private static let latentScale: Float = 0.3611

    private let transformer: Transformer
    private let vae: VAE

    /// - Parameters:
    ///   - folder: holds the transformer and `flux1-schnell-vae.safetensors`.
    ///   - transformer: the file name of the transformer, in any of its quantizations.
    public init(folder: URL, transformer file: String = "transformer-mlx-q4-convrot.safetensors") throws {
        transformer = Transformer(weights: try loadArrays(
            url: folder.appendingPathComponent(file)))
        vae = VAE(weights: try loadArrays(url: folder.appendingPathComponent("flux1-schnell-vae.safetensors")))
        // The buffers MLX keeps for reuse would otherwise grow to many gigabytes.
        Memory.cacheLimit = 512 * 1024 * 1024
    }

    public func upscale(_ image: RGBImage, creativity: Int = 0,
                        progress: ((Int, Int) -> Void)? = nil) throws -> RGBImage {
        precondition(Self.timesteps.indices.contains(creativity), "Creativity goes from 0 to 8")
        return try Self.tiler.upscale(image, progress: progress) { try run($0, timestep: Self.timesteps[creativity]) }
    }

    private func run(_ tile: RGBImage, timestep: Float) throws -> RGBImage {
        let big = Self.bicubic4x(tile)
        let pixels = MLXArray(big.pixels, [1, big.height, big.width, 3]) * 2 - 1
        let latent = try vae.encode(pixels.asType(.bfloat16)).asType(.float32) * Self.latentScale
        eval(latent)
        let step = Transformer.bakedTimesteps.firstIndex(of: timestep)!
        let prediction = try transformer(latent, step: step).asType(.float32)
        let decoded = try vae.decode(((latent - timestep * prediction) / Self.latentScale).asType(.bfloat16))
        let result = (clip(decoded.asType(.float32), min: -1, max: 1) + 1) * 0.5
        return RGBImage(width: big.width, height: big.height, pixels: result.asArray(Float.self))
    }

    /// Bicubic enlargement as the model was trained with: PyTorch's kernel (a = -0.75, pixel centres).
    static func bicubic4x(_ image: RGBImage) -> RGBImage {
        func kernel(_ x: Double) -> Double {
            let x = abs(x), a = -0.75
            if x <= 1 { return (a + 2) * x * x * x - (a + 3) * x * x + 1 }
            return x < 2 ? a * x * x * x - 5 * a * x * x + 8 * a * x - 4 * a : 0
        }
        /// For each output position, the four input positions it reads and their weights.
        func taps(_ count: Int) -> [[(Int, Float)]] {
            (0..<count * 4).map { i in
                let source = (Double(i) + 0.5) / 4 - 0.5
                let base = Int(source.rounded(.down))
                return (base - 1...base + 2).map { (min(max($0, 0), count - 1), Float(kernel(source - Double($0)))) }
            }
        }
        var wide = RGBImage(width: image.width * 4, height: image.height)
        for (x, tap) in taps(image.width).enumerated() {
            for y in 0..<image.height {
                for c in 0..<3 { wide[x, y, c] = tap.reduce(0) { $0 + image[$1.0, y, c] * $1.1 } }
            }
        }
        var out = RGBImage(width: wide.width, height: image.height * 4)
        for (y, tap) in taps(image.height).enumerated() {
            for x in 0..<wide.width {
                for c in 0..<3 { out[x, y, c] = min(max(tap.reduce(0) { $0 + wide[x, $1.0, c] * $1.1 }, 0), 1) }
            }
        }
        return out
    }
}
