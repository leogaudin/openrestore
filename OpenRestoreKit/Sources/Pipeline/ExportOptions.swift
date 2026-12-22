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
    /// More than 8 bits a colour (true) or 8 (false), where the format can hold more; nil follows the original.
    public var deepColour: Bool?

    public init(type: UTType, quality: Double = 0.95, keepsMetadata: Bool = true, deepColour: Bool? = nil) {
        self.type = type
        self.quality = quality
        self.keepsMetadata = keepsMetadata
        self.deepColour = deepColour
    }

    /// The most bits a colour the format can hold here: macOS writes HEIC with 10 at most.
    public var deepestBits: Int { type == .png || type == .tiff ? 16 : type == .heic ? 10 : 8 }
    public var supportsDeepColour: Bool { deepestBits > 8 }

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
