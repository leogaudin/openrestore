import Foundation
import MLX
import Testing
@testable import SeedVR2

/// A smooth 256×512 picture with fine diagonal detail, and `grid` added on every eighth pixel both ways.
private func picture(grid: Float) -> MLXArray {
    var values = [Float]()
    for y in 0..<512 {
        for x in 0..<256 {
            var v = 0.5 * sin(Float(x) * 0.07) * cos(Float(y) * 0.05) + 0.02 * sin(Float(x) * 1.3 + Float(y) * 0.9)
            if x % 8 == 0 && y % 8 == 0 { v += grid }
            values += [v, v, v]
        }
    }
    return MLXArray(values, [1, 512, 256, 3])
}

/// The expected shares are mlx-gen's own measure of the same pictures.
@Test func measuresTheGridAsMLXGenDoes() {
    #expect(Residue.latticePercent(picture(grid: 0)) < 0.01)
    #expect(abs(Residue.latticePercent(picture(grid: 0.03)) - 6.473) < 0.05)
}

@Test func redoesOnlyAGridTheSourceDoesNotHave() {
    #expect(Residue.isPresent(in: picture(grid: 0.03), source: picture(grid: 0)))
    #expect(!Residue.isPresent(in: picture(grid: 0), source: picture(grid: 0)))
    #expect(!Residue.isPresent(in: picture(grid: 0.03), source: picture(grid: 0.03)))
}
