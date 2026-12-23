// Faces: finds the faces in the first image (Vision) and crops each one the same way from every image given.
//   faces out.jpg  Label=path ...   one sheet, a column per image, under its label
//   faces outdir/  Label=path ...   one file per face and image: outdir/f<n>-<Label>.jpg
// Every image is mapped onto the first image's size.
import AppKit
import Vision

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 3 else { print("usage: faces out.jpg|outdir/ Label=path ..."); exit(1) }
let toDir = args[0].hasSuffix("/")
let columns: [(String, CGImage)] = args.dropFirst().map { arg in
    let parts = arg.split(separator: "=", maxSplits: 1).map(String.init)
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: parts[1]) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { print("can't read \(parts[1])"); exit(1) }
    return (parts[0], img)
}
let base = columns[0].1
let W = base.width, H = base.height
let request = VNDetectFaceRectanglesRequest()
try VNImageRequestHandler(cgImage: base).perform([request])
let faces = Array((request.results ?? []).map(\.boundingBox)
    .sorted { $0.width * $0.height > $1.width * $1.height }.prefix(4))
guard !faces.isEmpty else { print("no face found"); exit(2) }

let tile = 320, head = 28
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
func context(_ w: Int, _ h: Int) -> CGContext {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    c.interpolationQuality = .high
    return c
}
func save(_ image: CGImage, _ path: String) {
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.jpeg" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
    CGImageDestinationFinalize(dest)
}
func part(_ img: CGImage, _ box: CGRect) -> CGImage? {
    let side = max(box.width * Double(W), box.height * Double(H)) * 1.8
    let crop = CGRect(x: box.midX * Double(W) - side / 2, y: (1 - box.midY) * Double(H) - side / 2, width: side, height: side)
        .intersection(CGRect(x: 0, y: 0, width: W, height: H))
    let sx = Double(img.width) / Double(W), sy = Double(img.height) / Double(H)
    return img.cropping(to: CGRect(x: crop.minX * sx, y: crop.minY * sy, width: crop.width * sx, height: crop.height * sy).integral)
}

// "faces --distance Truth=path Label=path ...": for each face, how far each image's crop is from the first one's,
// by Vision's image feature print (0 = the same picture; smaller is closer).
func print_(_ img: CGImage) -> VNFeaturePrintObservation? {
    let r = VNGenerateImageFeaturePrintRequest()
    try? VNImageRequestHandler(cgImage: img).perform([r])
    return r.results?.first
}
if args[0] == "--distance" {
    var sums = [Float](repeating: 0, count: columns.count)
    for box in faces {
        guard let ref = part(columns[0].1, box).flatMap(print_) else { continue }
        for (k, (_, img)) in columns.enumerated().dropFirst() {
            var d: Float = 0
            if let p = part(img, box).flatMap(print_) { try? ref.computeDistance(&d, to: p) }
            sums[k] += d
        }
    }
    print(columns.dropFirst().enumerated().map { "\($0.element.0) \(String(format: "%.3f", sums[$0.offset + 1] / Float(faces.count)))" }
        .joined(separator: "  "))
    exit(0)
}
if toDir {
    for (row, box) in faces.enumerated() {
        for (label, img) in columns {
            guard let p = part(img, box) else { continue }
            let c = context(480, 480); c.draw(p, in: CGRect(x: 0, y: 0, width: 480, height: 480))
            save(c.makeImage()!, args[0] + "f\(row + 1)-\(label).jpg")
        }
    }
} else {
    let sheet = context(tile * columns.count, head + tile * faces.count)
    for (row, box) in faces.enumerated() {
        for (col, (_, img)) in columns.enumerated() {
            guard let p = part(img, box) else { continue }
            sheet.draw(p, in: CGRect(x: col * tile, y: sheet.height - head - (row + 1) * tile, width: tile, height: tile))
        }
    }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: sheet, flipped: false)
    for (col, (label, _)) in columns.enumerated() {
        (label as NSString).draw(at: CGPoint(x: col * tile + 8, y: sheet.height - head + 6),
                                 withAttributes: [.font: NSFont.boldSystemFont(ofSize: 15), .foregroundColor: NSColor.black])
    }
    save(sheet.makeImage()!, args[0])
}
print("\(faces.count) faces")
