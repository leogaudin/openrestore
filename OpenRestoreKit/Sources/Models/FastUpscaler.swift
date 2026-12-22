import CoreML
import Pipeline

/// Real-ESRGAN x4plus on Core ML, as converted by scripts/convert_fast_model.py.
public struct FastUpscaler {
    /// The model always enlarges 4×. When less is asked for, its tiles are brought down to 2× or 1× as they come, so
    /// that a big photo never exists at 4×.
    public static func tiler(from image: PixelSize, to size: PixelSize) -> Tiler {
        let factor = Double(size.width) / Double(image.width)
        return Tiler(tileSize: 256, scale: factor <= 1 ? 1 : factor <= 2 ? 2 : 4)
    }
    private let model: MLModel

    /// - Parameter package: the `.mlpackage`, compiled on each load.
    public init(package: URL) async throws {
        let compiled = try await MLModel.compileModel(at: package)
        model = try await MLModel.load(contentsOf: compiled, configuration: MLModelConfiguration())
    }

    public func upscale(_ image: RGBImage, to size: PixelSize,
                        progress: ((Int, Int) -> Void)? = nil) throws -> RGBImage {
        let tiler = Self.tiler(from: PixelSize(width: image.width, height: image.height), to: size)
        let result = try tiler.upscale(image, progress: progress) { tile in
            try run(tile).averaged(by: 4 / tiler.scale)
        }
        return result.resized(width: size.width, height: size.height)
    }

    private func run(_ tile: RGBImage) throws -> RGBImage {
        let count = tile.width * tile.height
        // The model wants one plane per colour; the pixels here are interleaved.
        var input = MLShapedArray<Float>(repeating: 0, shape: [1, 3, tile.height, tile.width])
        input.withUnsafeMutableShapedBufferPointer { buffer, _, strides in
            for c in 0..<3 {
                for y in 0..<tile.height {
                    for x in 0..<tile.width { buffer[c * strides[1] + y * strides[2] + x] = tile[x, y, c] }
                }
            }
        }
        let features = try MLDictionaryFeatureProvider(dictionary: ["image": MLMultiArray(input)])
        let output = try model.prediction(from: features)
        let result = output.featureValue(for: "upscaled")!.shapedArrayValue(of: Float.self)!
        let width = result.shape[3], height = result.shape[2]
        precondition(width * height == count * 16)
        var out = RGBImage(width: width, height: height)
        let planes = result.scalars
        for i in 0..<(width * height) {
            for c in 0..<3 { out.pixels[i * 3 + c] = planes[c * width * height + i] }
        }
        return out
    }
}

extension RGBImage {
    /// Smaller by a whole number, each pixel the mean of the ones it covers.
    func averaged(by factor: Int) -> RGBImage {
        guard factor > 1 else { return self }
        var out = RGBImage(width: width / factor, height: height / factor)
        let share = 1 / Float(factor * factor)
        for y in 0..<out.height * factor {
            for x in 0..<out.width * factor {
                for c in 0..<3 { out[x / factor, y / factor, c] += self[x, y, c] * share }
            }
        }
        return out
    }
}
