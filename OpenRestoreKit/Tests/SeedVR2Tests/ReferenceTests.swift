import Foundation
import MLX
import Pipeline
import Testing
@testable import SeedVR2

/// Compares the port with `mlx-gen` on one 256-pixel tile, one step, seed 42. Needs the weights and the tile with
/// the Python result: set TEST_RUNNER_SEEDVR2_WEIGHTS, TEST_RUNNER_SEEDVR2_INPUT and TEST_RUNNER_SEEDVR2_REFERENCE,
/// made with `mlxgen upscale --resolution 4x --seed 42 --steps 1`.
private let environment = ProcessInfo.processInfo.environment

@Test(.enabled(if: environment["SEEDVR2_WEIGHTS"] != nil && environment["SEEDVR2_INPUT"] != nil
    && environment["SEEDVR2_REFERENCE"] != nil))
func matchesMLXGen() throws {
    let input = try Photo(contentsOf: URL(fileURLWithPath: environment["SEEDVR2_INPUT"]!)).image
    let want = try Photo(contentsOf: URL(fileURLWithPath: environment["SEEDVR2_REFERENCE"]!)).image
    let got = try SeedVR2Upscaler(folder: URL(fileURLWithPath: environment["SEEDVR2_WEIGHTS"]!))
        .upscale(input, to: PixelSize(width: input.width * 4, height: input.height * 4), steps: 1)
    #expect(got.width == want.width && got.height == want.height)
    let squared = zip(got.pixels, want.pixels).reduce(Float(0)) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }
    let psnr = 10 * log10(1 / (squared / Float(want.pixels.count)))
    print("PSNR against mlx-gen: \(psnr) dB")
    // The two differ in the rounding of 16-bit floats; the port measured 49.6 dB.
    #expect(psnr > 45)
}
