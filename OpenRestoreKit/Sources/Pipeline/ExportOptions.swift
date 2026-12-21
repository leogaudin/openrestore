import Foundation
import ImageIO
import UniformTypeIdentifiers

/// How a restored photo is written.
public struct ExportOptions: Equatable, Sendable {
    public var type: UTType
    /// 0 to 1, for the formats that lose a little to be smaller.
    public var quality = 0.95
    /// Keeps the original's date, camera, place and the like.
    public var keepsMetadata = true
    /// 16 bits a colour (true) or 8 (false), where the format can hold 16; nil follows the original.
    public var sixteenBit: Bool?

    public init(type: UTType, quality: Double = 0.95, keepsMetadata: Bool = true, sixteenBit: Bool? = nil) {
        self.type = type
        self.quality = quality
        self.keepsMetadata = keepsMetadata
        self.sixteenBit = sixteenBit
    }

    /// PNG and TIFF can hold 16 bits a colour: finer gradients, much bigger files.
    public var supportsSixteenBit: Bool { type == .png || type == .tiff }

    public var isLossy: Bool { type == .jpeg || type == .heic }

    /// The formats offered, and this Mac can write.
    public static var formats: [UTType] {
        let writable = Set(CGImageDestinationCopyTypeIdentifiers() as! [String])
        return [UTType.jpeg, .png, .tiff, .heic].filter { writable.contains($0.identifier) }
    }

    /// The extension to write `type` with: the original's own when it is already of that type, so "jpg" stays "jpg".
    public static func fileExtension(for type: UTType, original: URL) -> String {
        let own = original.pathExtension
        if UTType(filenameExtension: own) == type { return own }
        return type.preferredFilenameExtension ?? own
    }

    public static func name(of type: UTType) -> String {
        switch type {
        case .jpeg: "JPEG"
        case .png: "PNG"
        case .tiff: "TIFF"
        case .heic: "HEIC"
        default: type.localizedDescription ?? type.identifier
        }
    }
}
