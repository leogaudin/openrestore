import Foundation
import MLX
import Pipeline

/// Restoration with Kandinsky ImageSR 2.0 (MIT), 4-bit, at up to 4× the original's size.
public final class KandinskyUpscaler {
    /// Tiles of the finished picture.
    public static func tiler(for size: PixelSize) -> Tiler { .fitting(size) }
    /// The flow timesteps for Creativity 0 (closest to the original) to 8, as the authors set them for 2× and 4×: the
    /// less a photo is enlarged, the less there is to redraw. Theirs for 1× start so low that a damaged photo comes
    /// back as it was, so a photo kept at its size takes those for 2×.
    static func timesteps(enlargedBy factor: Double) -> [Float] {
        // A little over is rounding, not a larger scale.
        factor < 2.05 ? [0.07, 0.086, 0.118, 0.134, 0.15, 0.18, 0.21, 0.27, 0.30]
            : [0.17, 0.1885, 0.207, 0.2255, 0.244, 0.278, 0.312, 0.346, 0.38]
    }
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

    public func upscale(_ image: RGBImage, to size: PixelSize, creativity: Int = 0,
                        progress: ((Int, Int) -> Void)? = nil) throws -> RGBImage {
        precondition((0...8).contains(creativity), "Creativity goes from 0 to 8")
        let timestep = Self.timesteps(enlargedBy: Double(size.width) / Double(image.width))[creativity]
        let big = Enlargement(of: image, to: size, filter: .torch)
        let tiler = Self.tiler(for: size)
        return try tiler.upscale(size, cut: { big.tile(left: $0, top: $1, size: tiler.tile) }, progress: progress) {
            try run($0, timestep: timestep)
        }
    }

    private func run(_ big: RGBImage, timestep: Float) throws -> RGBImage {
        let pixels = MLXArray(big.pixels, [1, big.height, big.width, 3]) * 2 - 1
        let latent = try vae.encode(pixels.asType(.bfloat16)).asType(.float32) * Self.latentScale
        eval(latent)
        let step = Transformer.bakedTimesteps.firstIndex(of: timestep)!
        var prediction = try transformer(latent, step: step).asType(.float32)
        // Should a value ever outgrow 16 bits, the tile is worth the time it takes in 32.
        if !isFinite(prediction).all().item(Bool.self) {
            prediction = try transformer(latent, step: step, dtype: .float32)
        }
        let decoded = try vae.decode(((latent - timestep * prediction) / Self.latentScale).asType(.bfloat16))
        let result = (clip(decoded.asType(.float32), min: -1, max: 1) + 1) * 0.5
        return RGBImage(width: big.width, height: big.height, pixels: result.asArray(Float.self))
    }
}
