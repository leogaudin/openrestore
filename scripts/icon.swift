import AppKit

// Draws the app icon: a stack of prints on a dark tile, the top one restored.
// usage: swift scripts/icon.swift   (writes every size into the asset catalog)

let set = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("App/OpenRestore/Assets.xcassets/AppIcon.appiconset")
let accent = NSColor(srgbRed: 0.94, green: 0.345, blue: 0.25, alpha: 1)

func gray(_ white: CGFloat) -> NSColor { NSColor(srgbRed: white, green: white * 0.985, blue: white * 0.96, alpha: 1) }

func shadow(_ blur: CGFloat, _ drop: CGFloat, _ alpha: CGFloat, _ unit: CGFloat) {
    let shadow = NSShadow()
    shadow.shadowBlurRadius = blur * unit
    shadow.shadowOffset = NSSize(width: 0, height: -drop * unit)
    shadow.shadowColor = NSColor.black.withAlphaComponent(alpha)
    shadow.set()
}

func saved(_ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

/// A star with four points and hollow sides.
func star(_ center: NSPoint, _ radius: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: center.x, y: center.y + radius))
    for (x, y) in [(1.0, 0.0), (0.0, -1.0), (-1.0, 0.0), (0.0, 1.0)] {
        let end = NSPoint(x: center.x + radius * x, y: center.y + radius * y)
        let start = path.currentPoint
        let pull: CGFloat = 0.12
        let inner = NSPoint(x: center.x + (start.x + end.x - 2 * center.x) * pull,
                            y: center.y + (start.y + end.y - 2 * center.y) * pull)
        path.curve(to: end, controlPoint1: inner, controlPoint2: inner)
    }
    path.close()
    return path
}

/// One print, drawn about the origin. `fade` goes from an old, washed-out print (1) to a restored one (0).
func print(fade: CGFloat) {
    let paper = NSRect(x: -205, y: -255, width: 410, height: 510)
    saved {
        shadow(38, 16, 0.5, 1)
        gray(0.97 - 0.36 * fade).setFill()
        NSBezierPath(roundedRect: paper, xRadius: 20, yRadius: 20).fill()
    }
    saved {
        let picture = paper.insetBy(dx: 32, dy: 32)
        NSBezierPath(roundedRect: picture, xRadius: 6, yRadius: 6).addClip()
        let (dark, light) = (0.13 + 0.25 * fade, 0.80 - 0.27 * fade)
        NSGradient(starting: gray(light), ending: gray(light - 0.28))!.draw(in: picture, angle: -90)
        // A person, head and shoulders.
        gray(dark).setFill()
        NSBezierPath(ovalIn: NSRect(x: -138, y: -410, width: 276, height: 370)).fill()
        NSBezierPath(ovalIn: NSRect(x: -76, y: -62, width: 152, height: 186)).fill()
    }
}

func draw(_ size: Int) -> Data {
    let unit = CGFloat(size) / 1024
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!.retagging(with: .sRGB)!
    saved {
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let scale = NSAffineTransform()
        scale.scale(by: unit)
        scale.concat()
        // Apple's grid: a tile of 824 in 1024, with a soft shadow in the margin.
        let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
        saved {
            shadow(20, 10, 0.3, unit)
            NSColor.black.setFill()
            tile.fill()
        }
        tile.addClip()
        NSGradient(starting: gray(0.23), ending: gray(0.07))!.draw(in: tile, angle: -90)
        for (angle, x, y, fade) in [(13.0, -92.0, -4.0, 1.0), (-11.0, 88.0, -8.0, 0.65), (0.0, 0.0, -14.0, 0.0)] {
            saved {
                let place = NSAffineTransform()
                place.translateX(by: 512 + x, yBy: 512 + y)
                place.rotate(byDegrees: angle)
                place.concat()
                print(fade: fade)
            }
        }
        accent.setFill()
        saved {
            shadow(16, 4, 0.35, unit)
            star(NSPoint(x: 706, y: 724), 118).fill()
        }
        if size >= 64 { star(NSPoint(x: 806, y: 610), 46).fill() }
    }
    return rep.representation(using: .png, properties: [:])!
}

try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 64, 128, 256, 512, 1024] {
    try! draw(size).write(to: set.appendingPathComponent("icon-\(size).png"))
}
let images = [16, 32, 128, 256, 512].flatMap { points in
    [1, 2].map { ["idiom": "mac", "size": "\(points)x\(points)", "scale": "\($0)x", "filename": "icon-\(points * $0).png"] }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try! JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: set.appendingPathComponent("Contents.json"))
