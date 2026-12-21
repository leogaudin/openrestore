import MLX
import MLXFast

/// The SeedVR2 video autoencoder (Apache-2.0), channels last, for a single frame.
///
/// Its convolutions work over time as well. A picture is one frame, and the model repeats that frame to fill
/// the time padding, so each 3D kernel acts as its sum over time: a plain 2D kernel.
struct VAE {
    private let weights: [String: MLXArray]
    private let bits: Int
    static let scale: Float = 0.9152

    init(weights: [String: MLXArray], bits: Int = 4) {
        // Kernels are stored (out, time, height, width, in); MLX wants (out, height, width, in).
        self.weights = weights.mapValues { $0.ndim == 5 ? $0.sum(axis: 1) : $0 }
        self.bits = bits
    }

    private func weight(_ name: String) -> MLXArray { weights[name]! }

    private func conv(_ x: MLXArray, _ name: String, stride: Int = 1, padding: Int = 1) -> MLXArray {
        let w = weight(name + ".weight").asType(x.dtype)
        let bias = weight(name + ".bias").asType(x.dtype)
        let padding = w.dim(1) == 1 ? 0 : padding
        // A large 3×3 convolution takes gigabytes of working memory. Run in strips of rows, each with the row
        // above and below it, it gives the same numbers in a fraction of that.
        let height = x.dim(1), rows = 128
        guard stride == 1, padding == 1, height > rows * 2 else {
            return conv2d(x, w, stride: IntOrPair(stride), padding: IntOrPair(padding)) + bias
        }
        let framed = padded(x, widths: [0, 1, 1, 0])
        let strips = Swift.stride(from: 0, to: height, by: rows).map { top in
            let strip = conv2d(framed[0..., top..<(min(top + rows, height) + 2)], w) + bias
            eval(strip)
            return strip
        }
        let out = concatenated(strips, axis: 1)
        eval(out)
        return out
    }

    /// Group normalisation over 32 groups, as a layer normalisation of each group laid out flat.
    private func norm(_ x: MLXArray, _ name: String) -> MLXArray {
        let (b, h, w, c) = (x.dim(0), x.dim(1), x.dim(2), x.dim(3))
        let grouped = x.reshaped([b, h, w, 32, c / 32]).transposed(0, 3, 1, 2, 4)
        let normed = layerNorm(grouped.reshaped([b, 32, h * w * (c / 32)]), eps: 1e-6)
            .reshaped([b, 32, h, w, c / 32]).transposed(0, 2, 3, 1, 4).reshaped([b, h, w, c])
        let out = normed * weight(name + ".weight").asType(x.dtype) + weight(name + ".bias").asType(x.dtype)
        eval(out)
        return out
    }

    private func resnet(_ input: MLXArray, _ p: String) throws -> MLXArray {
        // Each block is computed before the next, so a Stop is heard between them.
        try Task.checkCancellation()
        var y = conv(silu(norm(input, p + ".norm1")), p + ".conv1")
        eval(y)
        y = conv(silu(norm(y, p + ".norm2")), p + ".conv2")
        let x = weights[p + ".conv_shortcut.weight"] == nil ? input : conv(input, p + ".conv_shortcut")
        let out = x + y
        eval(out)
        return out
    }

    private func linear(_ x: MLXArray, _ name: String) -> MLXArray {
        let y: MLXArray
        if let scales = weights[name + ".scales"] {
            let packed = weight(name + ".weight")
            y = quantizedMM(x, packed, scales: scales, biases: weights[name + ".biases"],
                            groupSize: packed.dim(1) * 32 / bits / scales.dim(1), bits: bits)
        } else {
            y = matmul(x, weight(name + ".weight").transposed().asType(x.dtype))
        }
        return y + weight(name + ".bias").asType(x.dtype)
    }

    private func middle(_ input: MLXArray, _ side: String) throws -> MLXArray {
        var x = try resnet(input, "\(side).mid_block.resnets.0")
        let p = "\(side).mid_block.attentions.0"
        let (b, h, w, c) = (x.dim(0), x.dim(1), x.dim(2), x.dim(3))
        let g = norm(x, p + ".group_norm").reshaped([b, h * w, c])
        func head(_ name: String) -> MLXArray { linear(g, "\(p).\(name)").reshaped([b, 1, h * w, c]) }
        let y = MLXFast.scaledDotProductAttention(
            queries: head("to_q"), keys: head("to_k"), values: head("to_v"),
            scale: 1 / Float(c).squareRoot(), mask: nil)
        x = x + linear(y.reshaped([b, h * w, c]), "\(p).to_out.0").reshaped([b, h, w, c])
        return try resnet(x, "\(side).mid_block.resnets.1")
    }

    /// `pixels` in -1...1, (1, height, width, 3), both sides multiples of 8.
    /// Returns the latent mean times the latent scale: (1, height / 8, width / 8, 16).
    func encode(_ pixels: MLXArray) throws -> MLXArray {
        var x = conv(pixels, "encoder.conv_in")
        for i in 0..<4 {
            let p = "encoder.down_blocks.\(i)"
            for j in 0..<2 { x = try resnet(x, "\(p).resnets.\(j)") }
            if i < 3 {
                x = padded(x, widths: [0, [0, 1], [0, 1], 0])
                x = conv(x, "\(p).downsamplers.0.conv", stride: 2, padding: 0)
            }
        }
        x = try middle(x, "encoder")
        x = conv(silu(norm(x, "encoder.conv_norm_out")), "encoder.conv_out")
        return x.split(parts: 2, axis: -1)[0] * Self.scale
    }

    /// Latent (1, height, width, 16) to pixels, about -1...1: (1, height × 8, width × 8, 3).
    func decode(_ latent: MLXArray) throws -> MLXArray {
        var x = try middle(conv(latent / Self.scale, "decoder.conv_in"), "decoder")
        for i in 0..<4 {
            let p = "decoder.up_blocks.\(i)"
            for j in 0..<3 { x = try resnet(x, "\(p).resnets.\(j)") }
            if i < 3 {
                // A 1 × 1 convolution makes each pixel four, and for the first two blocks eight (two frames, of
                // which a single picture keeps the first). The four sit in a 2 × 2 square.
                let (h, w, c) = (x.dim(1), x.dim(2), x.dim(3))
                let frames = i < 2 ? 2 : 1
                x = conv(x, "\(p).upsamplers.0.upscale_conv")
                    .reshaped(1, h, w, 2, 2, frames, c)[0..., 0..., 0..., 0..., 0..., 0]
                    .transposed(0, 1, 3, 2, 4, 5).reshaped(1, h * 2, w * 2, c)
                x = conv(x, "\(p).upsamplers.0.conv")
            }
        }
        return conv(silu(norm(x, "decoder.conv_norm_out")), "decoder.conv_out")
    }
}
