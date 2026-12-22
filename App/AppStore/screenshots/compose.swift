import AppKit

// A store slide: a headline over the app's window, on a darkroom background. [ ] colours the words, | ends a line.
// usage: compose window.png out.png "Old photos,|[sharp again]"

let arguments = CommandLine.arguments
let window = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: arguments[1])))!
let (width, height) = (2560.0, 1600.0)
let accent = NSColor(srgbRed: 0.94, green: 0.345, blue: 0.25, alpha: 1)

// The store refuses pictures with transparency, so the bitmap has none.
let context = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
NSColor(srgbRed: 0.05, green: 0.047, blue: 0.05, alpha: 1).setFill()
NSRect(x: 0, y: 0, width: width, height: height).fill()
// The glow of a safelight, from above.
NSGradient(colors: [accent.withAlphaComponent(0.34), accent.withAlphaComponent(0)])!
    .draw(fromCenter: NSPoint(x: width / 2, y: height + 150), radius: 0,
          toCenter: NSPoint(x: width / 2, y: height + 150), radius: 1500, options: [])

let lines = arguments[3].split(separator: "|")
let size = 112.0, lineHeight = size * 1.12
let paragraph = NSMutableParagraphStyle()
paragraph.alignment = .center
for (index, line) in lines.enumerated() {
    let text = NSMutableAttributedString()
    for part in line.split(separator: "[", omittingEmptySubsequences: false) {
        let pieces = part.split(separator: "]", omittingEmptySubsequences: false)
        for (position, piece) in pieces.enumerated() {
            let isAccent = pieces.count == 2 && position == 0
            text.append(NSAttributedString(string: String(piece), attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: .bold), .kern: -size * 0.02,
                .foregroundColor: isAccent ? accent : NSColor(white: 0.97, alpha: 1), .paragraphStyle: paragraph,
            ]))
        }
    }
    text.draw(in: NSRect(x: 0, y: height - 96 - lineHeight * Double(index + 1), width: width, height: lineHeight * 1.1))
}

let top = 96 + lineHeight * Double(lines.count) + 84
let shownWidth = 2100.0, shownHeight = shownWidth * Double(window.pixelsHigh) / Double(window.pixelsWide)
let frame = NSRect(x: (width - shownWidth) / 2, y: height - top - shownHeight, width: shownWidth, height: shownHeight)
let shape = NSBezierPath(roundedRect: frame, xRadius: 22, yRadius: 22)
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowBlurRadius = 90
shadow.shadowOffset = NSSize(width: 0, height: -20)
shadow.shadowColor = .black
shadow.set()
NSColor.black.setFill()
shape.fill()
NSGraphicsContext.restoreGraphicsState()
NSGraphicsContext.saveGraphicsState()
shape.addClip()
NSGraphicsContext.current!.imageInterpolation = .high
window.draw(in: frame)
NSGraphicsContext.restoreGraphicsState()
NSColor(white: 1, alpha: 0.16).setStroke()
shape.lineWidth = 2
shape.stroke()

try! NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: arguments[2]))
