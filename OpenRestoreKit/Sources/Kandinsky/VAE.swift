import MLX
import MLXFast

/// The FLUX.1 autoencoder (Apache-2.0), channels last.
struct VAE {
    private let weights: [String: MLXArray]

    init(weights: [String: MLXArray]) {
        // Convolutions are stored (out, in, height, width); MLX wants (out, height, width, in).
        self.weights = weights.mapValues { $0.ndim == 4 ? $0.transposed(0, 2, 3, 1) : $0 }
    }

    private func weight(_ name: String) -> MLXArray { weights[name]! }

    private func conv(_ x: MLXArray, _ name: String, stride: Int = 1, padding: Int = 1) -> MLXArray {
        let w = weight(name + ".weight")
        return conv2d(x, w, stride: IntOrPair(stride), padding: IntOrPair(w.dim(1) == 1 ? 0 : padding))
            + weight(name + ".bias")
    }

    /// Group normalisation over 32 groups.
    private func norm(_ x: MLXArray, _ name: String) -> MLXArray {
        let (b, h, w, c) = (x.dim(0), x.dim(1), x.dim(2), x.dim(3))
        var g = x.asType(.float32).reshaped([b, h * w, 32, c / 32])
        let mean = g.mean(axes: [1, 3], keepDims: true)
        let variance = (g - mean).square().mean(axes: [1, 3], keepDims: true)
        g = ((g - mean) / sqrt(variance + 1e-6)).reshaped([b, h, w, c])
        return (g * weight(name + ".weight").asType(.float32) + weight(name + ".bias").asType(.float32))
            .asType(x.dtype)
    }

    private func resnet(_ input: MLXArray, _ p: String) -> MLXArray {
        var y = conv(silu(norm(input, p + ".norm1")), p + ".conv1")
        y = conv(silu(norm(y, p + ".norm2")), p + ".conv2")
        let x = weights[p + ".conv_shortcut.weight"] == nil ? input : conv(input, p + ".conv_shortcut")
        let out = x + y
        eval(out)
        return out
    }

    private func middle(_ input: MLXArray, _ side: String) -> MLXArray {
        var x = resnet(input, "\(side).mid_block.resnets.0")
        let p = "\(side).mid_block.attentions.0"
        let (b, h, w, c) = (x.dim(0), x.dim(1), x.dim(2), x.dim(3))
        let g = norm(x, p + ".group_norm").reshaped([b, h * w, c])
        func linear(_ t: MLXArray, _ name: String) -> MLXArray {
            matmul(t, weight("\(p).\(name).weight").transposed()) + weight("\(p).\(name).bias")
        }
        func head(_ name: String) -> MLXArray { linear(g, name).reshaped([b, 1, h * w, c]) }
        let y = MLXFast.scaledDotProductAttention(
            queries: head("to_q"), keys: head("to_k"), values: head("to_v"),
            scale: 1 / Float(c).squareRoot(), mask: nil)
        x = x + linear(y.reshaped([b, h * w, c]), "to_out.0").reshaped([b, h, w, c])
        return resnet(x, "\(side).mid_block.resnets.1")
    }

    /// `pixels` in -1...1, (batch, height, width, 3). Returns the latent mean, an eighth the size, 16 channels.
    func encode(_ pixels: MLXArray) -> MLXArray {
        var x = conv(pixels, "encoder.conv_in")
        for i in 0..<4 {
            let p = "encoder.down_blocks.\(i)"
            for j in 0..<2 { x = resnet(x, "\(p).resnets.\(j)") }
            if i < 3 {
                x = padded(x, widths: [0, [0, 1], [0, 1], 0])
                x = conv(x, "\(p).downsamplers.0.conv", stride: 2, padding: 0)
            }
        }
        x = middle(x, "encoder")
        x = conv(silu(norm(x, "encoder.conv_norm_out")), "encoder.conv_out")
        return x.split(parts: 2, axis: -1)[0]
    }

    func decode(_ latent: MLXArray) -> MLXArray {
        var x = middle(conv(latent, "decoder.conv_in"), "decoder")
        for i in 0..<4 {
            let p = "decoder.up_blocks.\(i)"
            for j in 0..<3 { x = resnet(x, "\(p).resnets.\(j)") }
            if i < 3 {
                x = repeated(repeated(x, count: 2, axis: 1), count: 2, axis: 2)
                x = conv(x, "\(p).upsamplers.0.conv")
            }
        }
        return conv(silu(norm(x, "decoder.conv_norm_out")), "decoder.conv_out")
    }
}
