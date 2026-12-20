import SwiftUI

/// One quiet palette: a dark lightbox for the photo, a single warm accent.
enum Palette {
    static let canvas = Color(red: 0.07, green: 0.07, blue: 0.075)
    static let panel = Color(red: 0.115, green: 0.115, blue: 0.12)
    static let hairline = Color.white.opacity(0.09)
    static let accent = Color(red: 0.87, green: 0.70, blue: 0.46)
}

extension Font {
    /// Serif, for the few words that carry a stage.
    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .regular, design: .serif) }
}

struct Primary: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Color.black.opacity(0.85))
            .padding(.horizontal, 22).padding(.vertical, 10)
            .background(Palette.accent.opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.3),
                        in: .rect(cornerRadius: 8))
    }
}

struct Quiet: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Color.white.opacity(configuration.isPressed ? 0.10 : 0.05), in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.hairline))
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// Lays a photo out as large as it fits, centred, and tells the content how big that is.
struct Fitted<Content: View>: View {
    let width: Int
    let height: Int
    @ViewBuilder var content: (CGSize) -> Content

    var body: some View {
        GeometryReader { space in
            let scale = min(space.size.width / Double(width), space.size.height / Double(height))
            let size = CGSize(width: Double(width) * scale, height: Double(height) * scale)
            content(size)
                .frame(width: size.width, height: size.height)
                .position(x: space.size.width / 2, y: space.size.height / 2)
        }
    }
}

func pictureView(_ image: CGImage, _ size: CGSize) -> some View {
    Image(decorative: image, scale: 1).resizable().interpolation(.high).frame(width: size.width, height: size.height)
}

/// Where the person is in the work: prepare, restore, review.
struct Steps: View {
    let current: Int

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(["Prepare", "Restore", "Review"].enumerated()), id: \.offset) { index, name in
                HStack(spacing: 6) {
                    Circle().fill(index <= current ? Palette.accent : Color.white.opacity(0.18)).frame(width: 6, height: 6)
                    Text(name.uppercased()).font(.system(size: 10.5, weight: .medium)).tracking(1.4)
                        .foregroundStyle(index == current ? Color.primary : Color.secondary)
                }
                if index < 2 { Rectangle().fill(Palette.hairline).frame(width: 28, height: 1) }
            }
        }
        .animation(.smooth, value: current)
    }
}
