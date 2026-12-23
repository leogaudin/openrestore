import Foundation
import MLX
import MLXFast

/// Sigmoid linear unit.
func silu(_ x: MLXArray) -> MLXArray { x * sigmoid(x) }

/// The SeedVR2 7B diffusion transformer (Apache-2.0), 36 blocks, for one still image.
///
/// A picture is a video of one frame. The tokens of each block are split into windows, every window attends to
/// itself and to the text tokens, and the text tokens attend to everything. Alternate blocks shift the windows.
struct Transformer {
    let weights: [String: MLXArray]
    /// 4 or 8, as the weights were quantized.
    let bits: Int
    let blocks = 36
    let heads = 24
    let headSize = 128
    let dim = 3072
    /// Window size in the 45 × 80 token frame the model was trained on: (time, height, width).
    let window = (4, 3, 3)

    /// Rotary frequencies over the unit interval: (time, height, width) each get 20 of the head's 64 rotary values.
    private let frequencies: [Float] = (0..<10).map { Float(1 + 127 * Double($0) / 9) * Float.pi }

    init(weights: [String: MLXArray], bits: Int = 4) {
        self.weights = weights
        self.bits = bits
    }

    private func weight(_ name: String) -> MLXArray { weights[name]! }

    private func linear(_ input: MLXArray, _ name: String) -> MLXArray {
        let kind = input.dtype
        var y: MLXArray
        if let scales = weights[name + ".scales"] {
            let packed = weight(name + ".weight")
            let inputs = packed.dim(1) * 32 / bits
            y = quantizedMM(input, packed, scales: scales, biases: weights[name + ".biases"],
                            groupSize: inputs / scales.dim(1), bits: bits)
        } else {
            y = matmul(input, weight(name + ".weight").transposed().asType(kind))
        }
        if let bias = weights[name + ".bias"] { y = y + bias.asType(kind) }
        return y.asType(kind)
    }

    private func rmsNormalized(_ x: MLXArray) -> MLXArray {
        MLXFast.rmsNorm(x, weight: MLXArray.ones([x.dim(-1)], dtype: x.dtype), eps: 1e-5)
    }

    // MARK: Windows

    /// Where each token goes when grouped into windows, and the windows' sizes.
    struct Windows {
        /// Token indices, window after window.
        var order: [Int32] = []
        /// The inverse permutation.
        var inverse: [Int32] = []
        /// (offset, height, width) of each window in `order`.
        var spans: [(offset: Int, height: Int, width: Int)] = []
        /// Rotary angles of each token in `order`, from its place inside its window: (count, 60).
        var angles: [Float] = []
    }

    /// The windows of a (height, width) token grid. Ported from the reference; a single frame has one window in time.
    func windows(height h: Int, width w: Int, shifted: Bool) -> Windows {
        let scale = (Double(45 * 80) / Double(h * w)).squareRoot()
        let resizedH = Int((Double(h) * scale).rounded(.toNearestOrEven))
        let resizedW = Int((Double(w) * scale).rounded(.toNearestOrEven))
        let wh = Int((Double(resizedH) / Double(window.1)).rounded(.up))
        let ww = Int((Double(resizedW) / Double(window.2)).rounded(.up))
        var sh = 0.0, sw = 0.0
        var nh = Int((Double(h) / Double(wh)).rounded(.up)), nw = Int((Double(w) / Double(ww)).rounded(.up))
        if shifted {
            sh = wh < h ? 0.5 : 0
            sw = ww < w ? 0.5 : 0
            nh = sh > 0 ? Int(((Double(h) - sh) / Double(wh)).rounded(.up)) + 1 : 1
            nw = sw > 0 ? Int(((Double(w) - sw) / Double(ww)).rounded(.up)) + 1 : 1
        }
        var result = Windows()
        for iw in 0..<nw {
            let w0 = max(Int((Double(iw) - sw) * Double(ww)), 0)
            let w1 = min(Int((Double(iw) - sw + 1) * Double(ww)), w)
            if w1 <= w0 { continue }
            for ih in 0..<nh {
                let h0 = max(Int((Double(ih) - sh) * Double(wh)), 0)
                let h1 = min(Int((Double(ih) - sh + 1) * Double(wh)), h)
                if h1 <= h0 { continue }
                result.spans.append((result.order.count, h1 - h0, w1 - w0))
                for y in h0..<h1 { for x in w0..<w1 { result.order.append(Int32(y * w + x)) } }
                result.angles += rotaryAngles(height: h1 - h0, width: w1 - w0)
            }
        }
        result.inverse = [Int32](repeating: 0, count: result.order.count)
        for (i, token) in result.order.enumerated() { result.inverse[Int(token)] = Int32(i) }
        return result
    }

    /// The angles of the tokens of one window, row by row: (height × width, 60). A single frame sits at time -1.
    private func rotaryAngles(height: Int, width: Int) -> [Float] {
        func position(_ i: Int, _ count: Int) -> Float { count == 1 ? -1 : -1 + 2 * Float(i) / Float(count - 1) }
        var out = [Float]()
        out.reserveCapacity(height * width * 60)
        for y in 0..<height {
            for x in 0..<width {
                for p in [Float(-1), position(y, height), position(x, width)] {
                    for f in frequencies { out.append(p * f); out.append(p * f) }
                }
            }
        }
        return out
    }

    // MARK: Layers

    /// Rotates neighbouring pairs of the first 60 values of each head.
    private func rotated(_ x: MLXArray, cos: MLXArray, sin: MLXArray) -> MLXArray {
        let kind = x.dtype
        let head = x[0..., 0..., ..<60].asType(.float32)
        let pairs = head.reshaped(head.dim(0), head.dim(1), 30, 2)
        let turned = stacked([-pairs[0..., 0..., 0..., 1], pairs[0..., 0..., 0..., 0]], axis: -1)
            .reshaped(head.shape)
        let rotated = (head * cos + turned * sin).asType(kind)
        return concatenated([rotated, x[0..., 0..., 60...]], axis: -1)
    }

    private func attention(vid: MLXArray, txt: MLXArray, prefix p: String, windows: Windows,
                           cos: MLXArray, sin: MLXArray, textOutput: Bool) -> (MLXArray, MLXArray?) {
        let count = vid.dim(1)
        func project(_ x: MLXArray, _ side: String) -> (MLXArray, MLXArray, MLXArray) {
            let qkv = linear(x.reshaped(-1, dim), "\(p).proj_qkv_\(side)").reshaped(-1, 3, heads, headSize)
            let q = MLXFast.rmsNorm(qkv[0..., 0], weight: weight("\(p).norm_q_\(side).weight"), eps: 1e-5)
            let k = MLXFast.rmsNorm(qkv[0..., 1], weight: weight("\(p).norm_k_\(side).weight"), eps: 1e-5)
            return (q, k, qkv[0..., 2])
        }
        let (qv, kv, vv) = project(vid, "vid")
        let (qt, kt, vt) = project(txt, "txt")
        let order = MLXArray(windows.order)
        let q = rotated(qv[order], cos: cos, sin: sin)
        let k = rotated(kv[order], cos: cos, sin: sin)
        let v = vv[order]
        let scale = 1 / Float(headSize).squareRoot()
        func perHead(_ x: MLXArray) -> MLXArray { x.transposed(1, 0, 2).expandedDimensions(axis: 0) }
        let textKeys = perHead(kt), textValues = perHead(vt)

        // Each window's tokens look at themselves and at the text.
        var parts = [MLXArray]()
        for span in windows.spans {
            let range = span.offset..<(span.offset + span.height * span.width)
            let keys = concatenated([perHead(k[range]), textKeys], axis: 2)
            let values = concatenated([perHead(v[range]), textValues], axis: 2)
            let out = MLXFast.scaledDotProductAttention(
                queries: perHead(q[range]), keys: keys, values: values, scale: scale, mask: nil)
            parts.append(out.squeezed(axis: 0).transposed(1, 0, 2))
            eval(parts[parts.count - 1])
        }
        let ordered = concatenated(parts, axis: 0)[MLXArray(windows.inverse)]
        let visual = linear(ordered.reshaped(1, count, -1), "\(p).proj_out_vid")

        guard textOutput else { return (visual, nil) }
        // The text looks at all of the picture, without rotary positions, and at itself.
        let out = MLXFast.scaledDotProductAttention(
            queries: perHead(qt), keys: concatenated([perHead(kv), textKeys], axis: 2),
            values: concatenated([perHead(vv), textValues], axis: 2), scale: scale, mask: nil)
        let text = linear(out.squeezed(axis: 0).transposed(1, 0, 2).reshaped(1, txt.dim(1), -1), "\(p).proj_out_txt")
        return (visual, text)
    }

    private func gelu(_ x: MLXArray) -> MLXArray {
        let f = x.asType(.float32)
        let inner = 0.7978845608 * (f + 0.044715 * f * f * f)
        return (0.5 * f * (1 + tanh(inner))).asType(x.dtype)
    }

    /// - Parameters:
    ///   - latent: (1, height, width, 33): noise, the picture's latent and a mask of ones.
    ///   - text: (1, 58, 5120), the fixed positive prompt's embedding.
    ///   - timestep: 0...1000.
    ///   - dtype: not float16: this model's values outgrow it.
    /// - Returns: (1, height, width, 16).
    func callAsFunction(_ latent: MLXArray, text: MLXArray, timestep: Float, dtype: DType = .bfloat16) throws -> MLXArray {
        let (height, width) = (latent.dim(1), latent.dim(2))
        let (h, w) = (height / 2, width / 2)
        var txt = linear(text.asType(dtype), "txt_in")
        var vid = linear(
            latent.reshaped(1, h, 2, w, 2, -1).transposed(0, 1, 3, 2, 4, 5).reshaped(1, h * w, -1).asType(dtype),
            "vid_in.proj")

        // The timestep's embedding: (dim, layer, shift/scale/gate).
        let steps = exp(MLXArray((0..<128).map { Float($0) }) * Float(-log(10000.0) / 128))
        let args = MLXArray(timestep) * steps
        var emb = concatenated([sin(args), cos(args)]).reshaped(1, 256).asType(dtype)
        emb = silu(linear(emb, "emb_in.proj_in"))
        emb = silu(linear(emb, "emb_in.proj_hid"))
        emb = linear(emb, "emb_in.proj_out").reshaped(dim, 2, 3)
        eval(emb)

        let plain = windows(height: h, width: w, shifted: false)
        let shifted = windows(height: h, width: w, shifted: true)
        func table(_ windows: Windows) -> (MLXArray, MLXArray) {
            let angles = MLXArray(windows.angles, [windows.order.count, 1, 60])
            return (cos(angles), sin(angles))
        }
        let tables = [table(plain), table(shifted)]

        /// shift, scale and gate of one stream for one half of the block.
        func modulation(_ block: String, _ side: String, _ part: String, _ layer: Int) -> (MLXArray, MLXArray, MLXArray) {
            let p = "\(block).ada.params_\(side)"
            return (emb[0..., layer, 0] + weight("\(p).\(part)_shift").asType(dtype),
                    emb[0..., layer, 1] + weight("\(p).\(part)_scale").asType(dtype),
                    emb[0..., layer, 2] + weight("\(p).\(part)_gate").asType(dtype))
        }

        for i in 0..<blocks {
            let p = "blocks.\(i)"
            let last = i == blocks - 1
            let (cos, sin) = tables[i % 2]
            let vidIn = modulation(p, "vid", "attn", 0), txtIn = modulation(p, "txt", "attn", 0)
            let (visual, text) = attention(
                vid: rmsNormalized(vid) * vidIn.1 + vidIn.0,
                txt: rmsNormalized(txt) * txtIn.1 + txtIn.0,
                prefix: "\(p).attn", windows: i % 2 == 0 ? plain : shifted, cos: cos, sin: sin, textOutput: !last)
            vid = vid + visual * vidIn.2
            if let text { txt = txt + text * txtIn.2 }

            let vidMLP = modulation(p, "vid", "mlp", 1), txtMLP = modulation(p, "txt", "mlp", 1)
            func feed(_ x: MLXArray, _ side: String) -> MLXArray {
                linear(gelu(linear(x, "\(p).mlp.\(side).proj_in")), "\(p).mlp.\(side).proj_out")
            }
            vid = vid + feed(rmsNormalized(vid) * vidMLP.1 + vidMLP.0, "vid") * vidMLP.2
            if !last { txt = txt + feed(rmsNormalized(txt) * txtMLP.1 + txtMLP.0, "txt") * txtMLP.2 }
            eval(vid, txt)
            try Task.checkCancellation()
        }

        // Each token holds a 2 × 2 patch of 16 channels.
        return linear(vid, "vid_out.proj").reshaped(1, h, w, 2, 2, 16)
            .transposed(0, 1, 3, 2, 4, 5).reshaped(1, height, width, 16)
    }
}
