import CoreGraphics
import Vision

extension Photo {
    /// The faces in the photo, largest first, in pixels from the top left of the upright image.
    public func faces() throws -> [CGRect] {
        let request = VNDetectFaceRectanglesRequest()
        try VNImageRequestHandler(cgImage: makeCGImage(image)).perform([request])
        let width = CGFloat(image.width), height = CGFloat(image.height)
        return (request.results ?? [])
            .map { face in
                // Vision measures in fractions, from the bottom left.
                let box = face.boundingBox
                return CGRect(x: box.minX * width, y: (1 - box.maxY) * height,
                              width: box.width * width, height: box.height * height)
            }
            .sorted { $0.width * $0.height > $1.width * $1.height }
    }
}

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
