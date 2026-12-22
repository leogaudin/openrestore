import Foundation

/// Room on disk, checked before work that would fill it.
public enum Disk {
    /// Left free for everything else on the Mac.
    static let margin: Int64 = 1_000_000_000

    /// Bytes macOS would make available at `url`, or at the nearest folder above it that exists.
    public static func free(at url: URL) -> Int64? {
        var folder = url
        while !FileManager.default.fileExists(atPath: folder.path), folder.pathComponents.count > 1 {
            folder = folder.deletingLastPathComponent()
        }
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// nil when `bytes` fit; otherwise what to tell the person.
    static func shortfall(of bytes: Int64, free: Int64?, for what: String) -> String? {
        guard let free, free < bytes + margin else { return nil }
        let missing = (bytes + margin - free).formatted(.byteCount(style: .file))
        return String(localized: "Not enough room for \(what). Free about \(missing) and try again.")
    }
}
