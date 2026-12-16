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
    /// The square around a face that a quick preview runs on: the face with room around it, kept inside the image.
    public func square(around face: CGRect, side: Int) -> RGBImage {
        let w = min(side, width), h = min(side, height)
        let left = min(max(Int(face.midX) - w / 2, 0), width - w)
        let top = min(max(Int(face.midY) - h / 2, 0), height - h)
        var out = RGBImage(width: w, height: h)
        for y in 0..<h {
            for x in 0..<w {
                for c in 0..<3 { out[x, y, c] = self[left + x, top + y, c] }
            }
        }
        return out
    }
}
