import CoreML
import Pipeline

/// Real-ESRGAN x4plus on Core ML, as converted by scripts/convert_fast_model.py.
public struct FastUpscaler {
    public static let tiler = Tiler(tileSize: 256, scale: 4)
    private let model: MLModel

    /// - Parameter package: the `.mlpackage`, compiled on each load.
    public init(package: URL) async throws {
        let compiled = try await MLModel.compileModel(at: package)
        model = try await MLModel.load(contentsOf: compiled, configuration: MLModelConfiguration())
    }

    public func upscale(_ image: RGBImage, progress: ((Int, Int) -> Void)? = nil) throws -> RGBImage {
        try Self.tiler.upscale(image, progress: progress, model: run)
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
