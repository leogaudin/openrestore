import Foundation
import MLX
import MLXFast

/// Sigmoid linear unit.
func silu(_ x: MLXArray) -> MLXArray { x * sigmoid(x) }

/// The Kandinsky ImageSR 2.0 transformer with its text conditioning and modulation baked into tables.
/// Weights: typealias/Kandinsky-ImageSR-2.0-MLX.
struct Transformer {
    /// The timesteps the weights hold, in table order.
    static let bakedTimesteps: [Float] = [
        0.005, 0.01, 0.015, 0.02, 0.025, 0.035, 0.05, 0.07, 0.086, 0.10, 0.118, 0.134, 0.15, 0.17, 0.18,
        0.1885, 0.207, 0.21, 0.2255, 0.244, 0.27, 0.278, 0.30, 0.312, 0.346, 0.38,
    ]

    let weights: [String: MLXArray]

    /// - Parameter precise: keeps the weights as they are stored, to compare with the reference in 32 bits.
    init(weights: [String: MLXArray], precise: Bool = false) {
        // Stored in bfloat16, which Apple's chips before the M3 only emulate: attention and the large layers take
        // twice as long in it. float16 is also the more exact of the two, and nothing here outgrows its range.
        self.weights = precise ? weights : weights.mapValues { $0.dtype == .bfloat16 ? $0.asType(.float16) : $0 }
    }

    var blocks = 50
    var headSize = 128
    /// How the head's rotary positions are shared between time, height and width.
    var axes = (32, 48, 48)
    /// The quantized weights' rows were rotated by an orthonormal Hadamard matrix of 256 (ConvRot), so what they
    /// multiply has to be too. That matrix is one of 4 multiplied into itself four times: `s - 2x` for each value of
    /// a group of four, over groups 1, 4, 16 and 64 apart. As a product of matrices this took a quarter of the
    /// model's time.
    private static let rotation = MLXFast.metalKernel(
        name: "hadamard256", inputNames: ["x"], outputNames: ["y"],
        source: """
            uint start = thread_position_in_grid.x * 256;
            float v[256];
            for (uint i = 0; i < 256; i++) { v[i] = float(x[start + i]); }
            for (uint gap = 1; gap < 256; gap *= 4) {
                for (uint block = 0; block < 256; block += gap * 4) {
                    for (uint i = block; i < block + gap; i++) {
                        float a = v[i], b = v[i + gap], c = v[i + 2 * gap], d = v[i + 3 * gap];
                        float s = a + b + c + d;
                        v[i] = s - 2 * d;
                        v[i + gap] = s - 2 * c;
                        v[i + 2 * gap] = s - 2 * b;
                        v[i + 3 * gap] = s - 2 * a;
                    }
                }
            }
            for (uint i = 0; i < 256; i++) { y[start + i] = T(v[i] / 16); }
        """)

    static func rotated(_ input: MLXArray) -> MLXArray {
        rotation([input], template: [("T", input.dtype)], grid: (input.size / 256, 1, 1), threadGroup: (64, 1, 1),
                 outputShapes: [input.shape], outputDTypes: [input.dtype])[0]
    }

    private func weight(_ name: String) -> MLXArray { weights[name]! }

    /// - Parameter rotated: `input` already rotated, where several layers share it.
    private func linear(_ input: MLXArray, _ name: String, rotated shared: MLXArray? = nil) -> MLXArray {
        let kind = input.dtype
        var y: MLXArray
        if let scales = weights[name + ".scales"] {
            let rotated = shared ?? Self.rotated(input)
            let packed = weight(name + ".weight")
            // 3 or 4 bits, from how many 32-bit words a row of weights was packed into.
            y = quantizedMM(rotated, packed, scales: scales, biases: weights[name + ".biases"],
                            groupSize: 64, bits: packed.dim(1) * 32 / (scales.dim(1) * 64))
        } else {
            y = matmul(input, weight(name + ".weight").transposed().asType(kind))
        }
        if let bias = weights[name + ".bias"] { y = y + bias }
        return y.asType(kind)
    }

    private func rotaryAngles(height: Int, width: Int) -> (cos: MLXArray, sin: MLXArray) {
        func angles(_ count: Int, _ size: Int) -> MLXArray {
            var values = [Float]()
            values.reserveCapacity(count * size / 2)
            for position in 0..<count {
                for i in 0..<(size / 2) {
                    values.append(Float(position) * Float(exp(-log(10000.0) * Double(i) / Double(size / 2))))
                }
            }
            return MLXArray(values, [count, size / 2])
        }
        let time = MLXArray.zeros([height, width, axes.0 / 2], dtype: .float32)
        let rows = broadcast(angles(height, axes.1).reshaped([height, 1, -1]), to: [height, width, axes.1 / 2])
        let columns = broadcast(angles(width, axes.2).reshaped([1, width, -1]), to: [height, width, axes.2 / 2])
        let all = concatenated([time, rows, columns], axis: -1).reshaped([1, height * width, 1, -1])
        return (cos(all), sin(all))
    }

    private static let turn = compile(shapeless: true) { (inputs: [MLXArray]) -> [MLXArray] in
        let (a, b, cos, sin) = (inputs[0], inputs[1], inputs[2], inputs[3])
        return [cos * a - sin * b, sin * a + cos * b]
    }

    private func attention(_ x: MLXArray, _ name: String, cos: MLXArray, sin: MLXArray) -> MLXArray {
        let (batch, count, channels) = (x.dim(0), x.dim(1), x.dim(2))
        let heads = channels / headSize

        let shared = weights["\(name).to_query.scales"] == nil ? nil : Self.rotated(x)
        func split(_ part: String) -> MLXArray {
            linear(x, "\(name).\(part)", rotated: shared).reshaped([batch, count, heads, headSize])
        }
        /// RMS normalisation, then the rotary position embedding on neighbouring pairs.
        func rotate(_ q: MLXArray, _ scale: MLXArray) -> MLXArray {
            let q = MLXFast.rmsNorm(q.asType(.float32), weight: scale.asType(.float32).reshaped([-1]), eps: 1e-8)
            let pairs = q.reshaped([batch, count, heads, headSize / 2, 2])
            let turned = Self.turn([pairs[.ellipsis, 0], pairs[.ellipsis, 1], cos, sin])
            return stacked(turned, axis: -1)
                .reshaped([batch, count, heads, headSize])
                .asType(x.dtype)
                .transposed(0, 2, 1, 3)
        }

        let q = rotate(split("to_query"), weight("\(name).query_norm.weight"))
        let k = rotate(split("to_key"), weight("\(name).key_norm.weight"))
        let v = split("to_value").transposed(0, 2, 1, 3)
        let out = MLXFast.scaledDotProductAttention(
            queries: q, keys: k, values: v, scale: 1 / Float(headSize).squareRoot(), mask: nil)
        return linear(out.transposed(0, 2, 1, 3).reshaped([batch, count, channels]), "\(name).out_layer")
    }

    private func modulated(_ x: MLXArray, shift: MLXArray, scale: MLXArray) -> MLXArray {
        let weight = scale.asType(.float32).reshaped([-1]) + 1, bias = shift.asType(.float32).reshaped([-1])
        return MLXFast.layerNorm(x.asType(.float32), weight: weight, bias: bias, eps: 1e-5).asType(x.dtype)
    }

    /// Fused into one pass over the pixels each: a kernel per operation spends its time moving memory.
    private static let gated = compile(shapeless: true) { (inputs: [MLXArray]) -> [MLXArray] in
        let (x, gate, y) = (inputs[0], inputs[1], inputs[2])
        return [(x.asType(.float32) + gate.asType(.float32) * y.asType(.float32)).asType(x.dtype)]
    }

    private func gated(_ x: MLXArray, _ gate: MLXArray, _ y: MLXArray) -> MLXArray { Self.gated([x, gate, y])[0] }

    private static let gelu = compile(shapeless: true) { (inputs: [MLXArray]) -> [MLXArray] in
        let f = inputs[0].asType(.float32)
        return [(f * 0.5 * (1 + erf(f / Float(2).squareRoot()))).asType(inputs[0].dtype)]
    }

    private func gelu(_ x: MLXArray) -> MLXArray { Self.gelu([x])[0] }

    /// - Parameters:
    ///   - latent: (batch, height, width, channels).
    ///   - step: index into `bakedTimesteps`.
    /// - Returns: the predicted correction, shaped like `latent`.
    func callAsFunction(_ latent: MLXArray, step: Int, dtype: DType = .float16) throws -> MLXArray {
        let (batch, height, width, channels) = (latent.dim(0), latent.dim(1), latent.dim(2), latent.dim(3))
        let (h, w) = (height / 2, width / 2)
        var x = latent.reshaped([batch, h, 2, w, 2, channels])
            .transposed(0, 1, 3, 2, 4, 5)
            .reshaped([batch, h * w, 4 * channels])
        x = linear(x.asType(dtype), "visual_embeddings.in_layer")
        let angles = rotaryAngles(height: h, width: w)
        for i in 0..<blocks {
            let p = "visual_transformer_blocks.\(i)"
            let table = weight("\(p).visual_modulation_table")[step].reshaped([1, 1, -1]).split(parts: 6, axis: -1)
            let attended = attention(modulated(x, shift: table[0], scale: table[1]), "\(p).self_attention",
                                     cos: angles.cos, sin: angles.sin)
            x = gated(x, table[2], attended)
            x = (x.asType(.float32) + weight("\(p).xattn_bias_table")[step]).asType(dtype)
            var y = linear(modulated(x, shift: table[3], scale: table[4]), "\(p).feed_forward.in_layer")
            y = linear(gelu(y), "\(p).feed_forward.out_layer")
            x = gated(x, table[5], y)
            eval(x)
            try Task.checkCancellation()
        }
        let time = weight("time_embed_table")[step].reshaped([1, -1])
        let modulation = (matmul(silu(time), weight("out_layer.modulation.out_layer.weight").transposed())
            + weight("out_layer.modulation.out_layer.bias")).reshaped([1, 1, -1]).split(parts: 2, axis: -1)
        x = linear(modulated(x, shift: modulation[0], scale: modulation[1]), "out_layer.out_layer")
        // Each output token holds (channels, 1, 2, 2): channel first, unlike the input patches.
        return x.reshaped([batch, h, w, channels, 2, 2])
            .transposed(0, 1, 4, 2, 5, 3)
            .reshaped([batch, height, width, channels])
    }
}
