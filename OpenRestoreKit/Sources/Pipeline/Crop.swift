import CoreGraphics

extension RGBImage {
    /// The part of the image inside `area`, which is in whole pixels and inside the image.
    public func cropped(to area: CGRect) -> RGBImage {
        let (left, top) = (Int(area.minX), Int(area.minY))
        var out = RGBImage(width: Int(area.width), height: Int(area.height))
        for y in 0..<out.height {
            for x in 0..<out.width {
                for c in 0..<3 { out[x, y, c] = self[left + x, top + y, c] }
            }
        }
        return out
    }
}
