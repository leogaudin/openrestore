import Foundation
import MLX
import Pipeline
import Testing
@testable import Kandinsky

/// Compares the port with the Python runner, stage by stage. Needs the weights and a reference made with
/// bench/kandinsky/reference.py: set TEST_RUNNER_KANDINSKY_WEIGHTS and TEST_RUNNER_KANDINSKY_REFERENCE.
private let environment = ProcessInfo.processInfo.environment

@Test(.enabled(if: environment["KANDINSKY_WEIGHTS"] != nil && environment["KANDINSKY_REFERENCE"] != nil))
func matchesThePythonRunner() throws {
    let weights = URL(fileURLWithPath: environment["KANDINSKY_WEIGHTS"]!)
    let reference = URL(fileURLWithPath: environment["KANDINSKY_REFERENCE"]!)
    func load(_ name: String) throws -> [Float] {
        let data = try Data(contentsOf: reference.appendingPathComponent(name + ".f32"))
        return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }
    /// The largest difference, as a fraction of the reference's range.
    func check(_ name: String, _ mine: [Float], limit: Float) throws {
        let want = try load(name)
        #expect(mine.count == want.count)
        let range = want.map(abs).max()!
        let worst = zip(mine, want).map { abs($0 - $1) }.max()! / range
        let mean = zip(mine, want).map { abs($0 - $1) }.reduce(0, +) / Float(want.count) / range
        print("\(name): worst \(worst), mean \(mean)")
        #expect(worst < limit, "\(name)")
    }

    let tile = RGBImage(width: 64, height: 64, pixels: try load("tile"))
    try check("bicubic", Enlargement(of: tile, to: PixelSize(width: 256, height: 256), filter: .torch)
        .tile(left: 0, top: 0, side: 256).pixels, limit: 1e-5)

    // Everything in 32-bit floats: in bfloat16 the order of operations alone moves results by several percent.
    let raw = try loadArrays(url: weights.appendingPathComponent("flux1-schnell-vae.safetensors"))
    let vae = VAE(weights: raw.mapValues { $0.asType(.float32) })
    let transformer = Transformer(weights: try loadArrays(
        url: weights.appendingPathComponent("transformer-mlx-q4-convrot.safetensors")))
    let pixels = MLXArray(try load("bicubic"), [1, 256, 256, 3]) * 2 - 1
    let latent = try vae.encode(pixels) * Float(0.3611)
    try check("latent", latent.asArray(Float.self), limit: 1e-3)

    // Each stage starts from the reference's input, so that one difference doesn't hide the next.
    let input = MLXArray(try load("latent"), [1, 32, 32, 16])
    let t = KandinskyUpscaler.timesteps(enlargedBy: 4)[0]
    let step = Transformer.bakedTimesteps.firstIndex(of: t)!
    let prediction = try transformer(input, step: step, dtype: .float32)
    try check("prediction", prediction.asArray(Float.self), limit: 1e-2)

    let corrected = (input - t * MLXArray(try load("prediction"), [1, 32, 32, 16])) / Float(0.3611)
    let decoded = try vae.decode(corrected)
    try check("result", ((clip(decoded, min: -1, max: 1) + 1) * 0.5).asArray(Float.self), limit: 1e-3)
}

@Test(arguments: [0.4, 1, 1.7, 2, 3, 4])
func everyCreativityIsAStepTheWeightsHold(factor: Double) {
    let steps = KandinskyUpscaler.timesteps(enlargedBy: factor)
    #expect(steps.count == 9 && steps == steps.sorted() && steps[0] >= 0.07)
    #expect(steps.allSatisfy(Transformer.bakedTimesteps.contains))
}
