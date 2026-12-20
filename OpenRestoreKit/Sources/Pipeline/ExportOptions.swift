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

    public init(type: UTType, quality: Double = 0.95, keepsMetadata: Bool = true) {
        self.type = type
        self.quality = quality
        self.keepsMetadata = keepsMetadata
    }

    public var isLossy: Bool { type == .jpeg || type == .heic }

    /// The formats offered, and this Mac can write.
    public static var formats: [UTType] {
        let writable = Set(CGImageDestinationCopyTypeIdentifiers() as! [String])
        return [UTType.jpeg, .png, .tiff, .heic].filter { writable.contains($0.identifier) }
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
