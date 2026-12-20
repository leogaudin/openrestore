import SwiftUI

/// System colours, so light and dark both follow the Mac: the photo sits on a neutral ground, controls on the window.
enum Palette {
    /// A muted indigo: the one colour the app owns.
    static let accent = Color(red: 0.36, green: 0.42, blue: 0.84)
    static let canvas = Color(nsColor: .underPageBackgroundColor)
    static let panel = Color(nsColor: .windowBackgroundColor)
    static let hairline = Color.primary.opacity(0.1)
}

/// The ground a photo sits on: neutral, with a faint light behind the middle.
struct Canvas: View {
    var body: some View {
        ZStack {
            Palette.canvas
            RadialGradient(colors: [Color.primary.opacity(0.06), .clear], center: .center, startRadius: 0, endRadius: 520)
        }
        .ignoresSafeArea()
    }
}

/// A small floating strip over the canvas, for what the photo is asking right now.
struct FloatingBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 12) { content }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.regularMaterial, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.hairline))
            .shadow(color: .black.opacity(0.18), radius: 14, y: 5)
            .padding(18)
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

extension View {
    /// The look of a photo on the canvas: rounded, lifted a little.
    func photoFrame() -> some View {
        clipShape(.rect(cornerRadius: 8)).shadow(color: .black.opacity(0.22), radius: 12, y: 4)
    }
}

/// Where the person is in the work: prepare, restore, review.
struct Steps: View {
    let current: Int

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(["Prepare", "Restore", "Review"].enumerated()), id: \.offset) { index, name in
                Text(name).foregroundStyle(index == current ? Color.primary : Color.secondary.opacity(0.7))
                    .fontWeight(index == current ? .semibold : .regular)
                if index < 2 { Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(.quaternary) }
            }
        }
        .font(.system(size: 12))
        .animation(.smooth, value: current)
    }
}
