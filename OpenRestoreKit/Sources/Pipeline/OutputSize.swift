import CoreGraphics

/// How large a result should be. The picture keeps its shape: nothing is cropped or stretched.
public enum OutputSize: Sendable, Hashable, Codable {
    case times(Int)
    /// A paper size: the picture is fitted inside it, turned whichever way suits the picture.
    case print(widthCM: Double, heightCM: Double, ppi: Int = 300)

    /// The longest side Pro writes.
    public static let longestSide = 7680
    /// The longest side the free version writes.
    public static let freeLongestSide = 1600

    public func pixels(width: Int, height: Int, isPro: Bool) -> PixelSize {
        let long = Double(max(width, height)), short = Double(min(width, height))
        var factor: Double
        switch self {
        case .times(let n):
            factor = Double(n)
        case .print(let a, let b, let ppi):
            let perCM = Double(ppi) / 2.54
            factor = min(max(a, b) * perCM / long, min(a, b) * perCM / short)
        }
        let limit = Double(isPro ? Self.longestSide : Self.freeLongestSide)
        factor = min(factor, limit / long)
        return PixelSize(width: max(1, Int((Double(width) * factor).rounded())),
                         height: max(1, Int((Double(height) * factor).rounded())))
    }
}

extension RGBImage {
    /// Resamples with Core Graphics' best filter, for the step from a model's fixed scale to the size asked for.
    public func resized(width newWidth: Int, height newHeight: Int) -> RGBImage {
        if newWidth == width && newHeight == height { return self }
        var input = [Float](repeating: 1, count: width * height * 4)
        for i in 0..<(width * height) {
            for c in 0..<3 { input[i * 4 + c] = pixels[i * 3 + c] }
        }
        // The same space on both sides, so the values are resampled and not converted.
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let layout = CGImageAlphaInfo.noneSkipLast.rawValue
            | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        var output = [Float](repeating: 1, count: newWidth * newHeight * 4)
        input.withUnsafeMutableBytes { source in
            output.withUnsafeMutableBytes { destination in
                let from = CGContext(data: source.baseAddress, width: width, height: height, bitsPerComponent: 32,
                                     bytesPerRow: width * 16, space: space, bitmapInfo: layout)!
                let to = CGContext(data: destination.baseAddress, width: newWidth, height: newHeight,
                                   bitsPerComponent: 32, bytesPerRow: newWidth * 16, space: space,
                                   bitmapInfo: layout)!
                to.interpolationQuality = .high
                to.draw(from.makeImage()!, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))
            }
        }
        var out = RGBImage(width: newWidth, height: newHeight)
        for i in 0..<(newWidth * newHeight) {
            for c in 0..<3 { out.pixels[i * 3 + c] = min(max(output[i * 4 + c], 0), 1) }
        }
        return out
    }
}
