import SwiftUI

/// System colours, so light and dark both follow the Mac: the photo sits on a neutral ground, controls on the window.
enum Palette {
    static let canvas = Color(nsColor: .underPageBackgroundColor)
    static let panel = Color(nsColor: .windowBackgroundColor)
    static let hairline = Color.primary.opacity(0.1)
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

    /// A strip along the bottom of a stage.
    func bottomBar() -> some View {
        padding(16).background(Palette.panel).overlay(alignment: .top) { Divider() }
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
