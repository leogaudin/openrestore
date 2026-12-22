import Foundation

/// Undoes the fading of a print. Each of its dyes, red, green and blue, has lost a different amount, which is what
/// turns old colour prints pink: every channel is stretched back over the full range, then their middles are brought
/// together. Measured on the whole photo, so that a part of it is corrected like the rest.
public struct Fading: Sendable {
    private struct Channel {
        var low: Float = 0, span: Float = 1, power: Float = 1

        func apply(_ value: Float) -> Float { pow(min(max((value - low) / span, 0), 1), power) }
    }

    private var channels = [Channel](repeating: Channel(), count: 3)

    public init(of image: RGBImage) {
        let bins = 1024
        // A few hundred thousand pixels say as much as all of them.
        let step = max(1, image.width * image.height / 400_000)
        var medians = [Float](repeating: 0, count: 3)
        for c in 0..<3 {
            var counts = [Int](repeating: 0, count: bins), total = 0
            for i in stride(from: 0, to: image.width * image.height, by: step) {
                counts[min(max(Int(image.pixels[i * 3 + c] * Float(bins - 1)), 0), bins - 1)] += 1
                total += 1
            }
            /// The value that this share of the pixels is under.
            func value(at share: Double) -> Float {
                var seen = 0
                for (bin, count) in counts.enumerated() {
                    seen += count
                    if Double(seen) >= share * Double(total) { return Float(bin) / Float(bins - 1) }
                }
                return 1
            }
            // Dust and scratches are the darkest and lightest pixels of all, so those don't count. No channel is
            // stretched more than three times: past that there is only noise in it.
            let low = value(at: 0.005)
            channels[c].low = low
            channels[c].span = max(value(at: 0.995) - low, 1 / 3)
            medians[c] = min(max(channels[c].apply(value(at: 0.5)), 0.05), 0.95)
        }
        let target = exp(medians.map { log($0) }.reduce(0, +) / 3)
        // Not all the way: a photo of a meadow is meant to be green.
        for c in 0..<3 { channels[c].power = 1 + (log(target) / log(medians[c]) - 1) * 0.7 }
    }

    public func corrected(_ image: RGBImage) -> RGBImage {
        // A table: working out a power for every pixel of a big scan takes seconds.
        let steps = 4096
        let tables = channels.map { channel in (0...steps).map { channel.apply(Float($0) / Float(steps)) } }
        var out = image
        out.pixels.withUnsafeMutableBufferPointer { pixels in
            for c in 0..<3 {
                tables[c].withUnsafeBufferPointer { table in
                    for i in stride(from: c, to: pixels.count, by: 3) {
                        let place = min(max(pixels[i], 0), 1) * Float(steps)
                        let step = min(Int(place), steps - 1)
                        pixels[i] = table[step] + (table[step + 1] - table[step]) * (place - Float(step))
                    }
                }
            }
        }
        return out
    }
}
