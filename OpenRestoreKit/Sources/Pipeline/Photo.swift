import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum PhotoError: Error, Equatable, LocalizedError {
    case unreadable
    case unwritable
    case alreadyExists

    public var errorDescription: String? {
        switch self {
        case .unreadable: String(localized: "The photo couldn't be read. It may have been moved or changed.")
        case .unwritable: String(localized: "The photo couldn't be written.")
        case .alreadyExists: String(localized: "A file with that name is already there.")
        }
    }
}

/// A photo read from disk: its pixels for the model, and everything the model must not see,
/// kept aside to be written back.
public struct Photo: @unchecked Sendable {
    /// No larger than the largest result: a bigger scan is read smaller, as its extra pixels could not be kept.
    public let image: RGBImage
    /// The file's own size, upright.
    public let fileSize: PixelSize
    /// The space the pixels are in: the file's own if it is RGB, so wide gamuts aren't clipped.
    let workingSpace: CGColorSpace
    /// The space to write in. Grayscale files stay grayscale.
    let fileSpace: CGColorSpace
    let metadata: CGImageMetadata?
    let isDeep: Bool
    let type: UTType

    public init(contentsOf url: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw PhotoError.unreadable }
        try self.init(source)
    }

    /// From a file's bytes, already read.
    public init(_ data: Data) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw PhotoError.unreadable }
        try self.init(source)
    }

    private init(_ source: CGImageSource) throws {
        guard
              let identifier = CGImageSourceGetType(source), let type = UTType(identifier as String),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw PhotoError.unreadable }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = properties?[kCGImagePropertyOrientation] as? Int ?? 1
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        let original = cgImage.colorSpace ?? sRGB

        self.type = type
        workingSpace = original.model == .rgb && original.supportsOutput ? original : sRGB
        fileSpace = original.model == .monochrome && original.supportsOutput ? original : workingSpace
        isDeep = cgImage.bitsPerComponent > 8
        metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil)
        image = try Self.pixels(of: cgImage, in: workingSpace).oriented(orientation)
        let turned = orientation >= 5
        fileSize = PixelSize(width: turned ? cgImage.height : cgImage.width, height: turned ? cgImage.width : cgImage.height)
    }

    private static let floatLayout = CGImageAlphaInfo.noneSkipLast.rawValue
        | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    /// Transparent areas are laid over white.
    private static func pixels(of cgImage: CGImage, in space: CGColorSpace) throws -> RGBImage {
        let shrink = min(1, Double(OutputSize.longestSide) / Double(max(cgImage.width, cgImage.height)))
        let width = max(1, Int((Double(cgImage.width) * shrink).rounded()))
        let height = max(1, Int((Double(cgImage.height) * shrink).rounded()))
        var rgba = [Float](repeating: 1, count: width * height * 4)
        try rgba.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 32, bytesPerRow: width * 16, space: space,
                                          bitmapInfo: floatLayout)
            else { throw PhotoError.unreadable }
            context.interpolationQuality = .high
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        var image = RGBImage(width: width, height: height)
        for i in 0..<(width * height) {
            for c in 0..<3 { image.pixels[i * 3 + c] = min(max(rgba[i * 4 + c], 0), 1) }
        }
        return image
    }

    /// The type a result is written as: the original's, or TIFF when macOS can't write that one (camera RAW).
    public var outputType: UTType {
        let writable = CGImageDestinationCopyTypeIdentifiers() as! [String]
        return writable.contains(type.identifier) ? type : .tiff
    }

    /// Writes `result` with this photo's colour profile and, unless asked not to, its metadata. Never replaces a
    /// file, and the destination only appears once it is complete.
    public func write(_ result: RGBImage, to url: URL, options: ExportOptions? = nil) throws {
        let options = options ?? ExportOptions(type: outputType)
        let manager = FileManager.default
        guard !manager.fileExists(atPath: url.path) else { throw PhotoError.alreadyExists }
        let folder = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                     appropriateFor: url, create: true)
        defer { try? manager.removeItem(at: folder) }
        let partial = folder.appendingPathComponent(url.lastPathComponent)

        guard let destination = CGImageDestinationCreateWithURL(partial as CFURL, options.type.identifier as CFString, 1, nil)
        else { throw PhotoError.unwritable }
        let cgImage = try makeCGImage(result, deep: options.supportsDeepColour ? options.deepColour : nil)
        let properties = [kCGImageDestinationLossyCompressionQuality: options.quality] as CFDictionary
        if options.keepsMetadata, let metadata, let copy = CGImageMetadataCreateMutableCopy(metadata) {
            // The pixels are already upright, and their size has changed.
            set(copy, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFOrientation, 1)
            set(copy, kCGImagePropertyExifDictionary, kCGImagePropertyExifPixelXDimension, result.width)
            set(copy, kCGImagePropertyExifDictionary, kCGImagePropertyExifPixelYDimension, result.height)
            CGImageDestinationAddImageAndMetadata(destination, cgImage, copy, properties)
        } else {
            CGImageDestinationAddImage(destination, cgImage, properties)
        }
        guard CGImageDestinationFinalize(destination) else { throw PhotoError.unwritable }
        try manager.moveItem(at: partial, to: url)
    }

    private func set(_ metadata: CGMutableImageMetadata, _ dictionary: CFString, _ property: CFString, _ value: Int) {
        CGImageMetadataSetValueMatchingImageProperty(metadata, dictionary, property, value as CFNumber)
    }

    /// `pixels` in this photo's colour space, for showing or writing.
    public func makeCGImage(_ result: RGBImage, deep: Bool? = nil) throws -> CGImage {
        let count = result.width * result.height
        var data = Data(count: count * 4 * MemoryLayout<Float>.size)
        data.withUnsafeMutableBytes { bytes in
            let rgba = bytes.bindMemory(to: Float.self)
            for i in 0..<count {
                for c in 0..<3 { rgba[i * 4 + c] = min(max(result.pixels[i * 3 + c], 0), 1) }
                rgba[i * 4 + 3] = 1
            }
        }
        guard let provider = CGDataProvider(data: data as CFData),
              let floats = CGImage(width: result.width, height: result.height, bitsPerComponent: 32,
                                   bitsPerPixel: 128, bytesPerRow: result.width * 16, space: workingSpace,
                                   bitmapInfo: CGBitmapInfo(rawValue: Self.floatLayout), provider: provider,
                                   decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw PhotoError.unwritable }

        let gray = fileSpace.model == .monochrome
        let isDeep = deep ?? self.isDeep
        let bits = isDeep ? 16 : 8
        let alpha = gray ? CGImageAlphaInfo.none : .noneSkipLast
        let order: CGBitmapInfo = isDeep ? .byteOrder16Little : []
        guard let context = CGContext(data: nil, width: result.width, height: result.height, bitsPerComponent: bits,
                                      bytesPerRow: 0, space: fileSpace, bitmapInfo: alpha.rawValue | order.rawValue)
        else { throw PhotoError.unwritable }
        context.draw(floats, in: CGRect(x: 0, y: 0, width: result.width, height: result.height))
        guard let image = context.makeImage() else { throw PhotoError.unwritable }
        return image
    }
}
