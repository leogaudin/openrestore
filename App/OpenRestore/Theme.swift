import SwiftUI

extension Color {
    /// One colour for light, one for dark, following the window's appearance.
    init(light: Color, dark: Color) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(dark) : NSColor(light)
        })
    }
}

/// A darkroom: near-black and near-white neutrals, hairlines, and one safelight-red accent.
enum Palette {
    static let canvas = Color(light: Color(red: 0.89, green: 0.89, blue: 0.88), dark: Color(red: 0.047, green: 0.047, blue: 0.055))
    static let panel = Color(light: Color(red: 0.965, green: 0.965, blue: 0.957), dark: Color(red: 0.09, green: 0.09, blue: 0.10))
    static let field = Color(light: .white, dark: Color(red: 0.15, green: 0.15, blue: 0.17))
    static let hairline = Color(light: Color(red: 0.83, green: 0.83, blue: 0.82), dark: Color(red: 0.17, green: 0.17, blue: 0.19))
    static let accent = Color(light: Color(red: 0.80, green: 0.255, blue: 0.16), dark: Color(red: 0.94, green: 0.345, blue: 0.25))
    static let onAccent = Color(light: .white, dark: Color(red: 0.10, green: 0.04, blue: 0.03))
    static let radius: CGFloat = 6
}

extension Font {
    /// For numbers and measurements, and the small labels over them.
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

struct Primary: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold)).lineLimit(1)
            .foregroundStyle(Palette.onAccent)
            .padding(.horizontal, 16).frame(height: 32)
            .background(Palette.accent.opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1) : 0.35),
                        in: .rect(cornerRadius: Palette.radius))
    }
}

struct Secondary: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var highlighted = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium)).lineLimit(1)
            .foregroundStyle(highlighted ? Palette.accent : Color.primary)
            .padding(.horizontal, 14).frame(height: 32)
            .background(Color.primary.opacity(configuration.isPressed ? 0.10 : 0.0), in: .rect(cornerRadius: Palette.radius))
            .overlay(RoundedRectangle(cornerRadius: Palette.radius).stroke(highlighted ? Palette.accent : Color.primary.opacity(0.22)))
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// A toggle that looks like a Secondary button, lit when on.
struct ToolToggle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: { configuration.label }
            .buttonStyle(Secondary(highlighted: configuration.isOn))
    }
}

/// A pop-up control's face: the current value, and a chevron saying it can change.
struct PopUpFace: View {
    let text: String

    var body: some View {
        HStack {
            Text(text).font(.system(size: 13))
            Spacer(minLength: 8)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(Palette.field, in: .rect(cornerRadius: Palette.radius))
        .overlay(RoundedRectangle(cornerRadius: Palette.radius).stroke(Palette.hairline))
        .contentShape(.rect)
    }
}

/// The ground a photo sits on.
struct Canvas: View {
    var body: some View {
        Palette.canvas.ignoresSafeArea()
    }
}

/// A small floating strip over the canvas, for what the photo is asking right now.
struct FloatingBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 12) { content }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(Palette.panel.opacity(0.94), in: .rect(cornerRadius: Palette.radius + 2))
            .overlay(RoundedRectangle(cornerRadius: Palette.radius + 2).stroke(Palette.hairline))
            .shadow(color: .black.opacity(0.25), radius: 14, y: 5)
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
        clipShape(.rect(cornerRadius: 4)).shadow(color: .black.opacity(0.28), radius: 14, y: 5)
    }
}

/// Where the person is in the work: prepare, restore, review. Only the current step when there is no room for all.
struct Steps: View {
    let current: Int
    private static let names: [LocalizedStringResource] = ["Prepare", "Restore", "Review"]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                ForEach(Self.names.indices, id: \.self) { index in
                    step(index)
                    if index < 2 { Text(verbatim: "/").font(.mono(10.5)).foregroundStyle(.quaternary) }
                }
            }
            step(current)
        }
        .animation(.smooth, value: current)
    }

    private func step(_ index: Int) -> some View {
        Text(String(localized: Self.names[index]).localizedUppercase)
            .font(.mono(10.5, index == current ? .semibold : .regular)).tracking(0.9).lineLimit(1).fixedSize()
            .foregroundStyle(index == current ? Color.primary : Color.secondary.opacity(0.75))
            .padding(.vertical, 4)
            .overlay(alignment: .bottom) {
                Rectangle().fill(index == current ? Palette.accent : .clear).frame(height: 2)
            }
    }
}

/// Lets the app quit while a sheet with this in it is open. AppKit refuses by default.
struct AllowsQuitting: NSViewRepresentable {
    private final class Probe: NSView {
        override func viewDidMoveToWindow() { window?.preventsApplicationTerminationWhenModal = false }
    }

    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) {}
}
