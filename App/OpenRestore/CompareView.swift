import SwiftUI

/// The original and the restored photo, with a divider to drag between them, and a zoom to look closely.
struct CompareView: View {
    let before: CGImage
    let after: CGImage
    @State private var divider = 0.0
    @State private var revealed = false
    @State private var zoom = 1.0
    @State private var offset = CGSize.zero
    @State private var panStart = CGSize.zero
    @State private var pinchStart: Double?
    private enum Drag { case divider, pan }
    @State private var drag: Drag?

    var body: some View {
        Fitted(width: before.width, height: before.height) { size in
            ZStack(alignment: .leading) {
                zoomed(before, size)
                zoomed(after, size)
                    .mask(alignment: .trailing) { Rectangle().frame(width: size.width * (1 - divider)) }
                Rectangle().fill(.white).frame(width: 1.5).shadow(color: .black.opacity(0.4), radius: 2)
                    .offset(x: size.width * divider - 0.75)
                Handle().offset(x: size.width * divider - 15, y: 0)
                label("Original").frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                label("Restored").frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            .photoFrame()
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                if drag == nil {
                    let near = abs(value.startLocation.x - size.width * divider) < 28
                    drag = near || zoom == 1 ? .divider : .pan
                    panStart = offset
                }
                switch drag {
                case .divider:
                    revealed = true
                    divider = min(max(value.location.x / size.width, 0), 1)
                case .pan:
                    offset = clamped(CGSize(width: panStart.width + value.translation.width,
                                            height: panStart.height + value.translation.height), size)
                case nil: break
                }
            }.onEnded { _ in drag = nil })
            .simultaneousGesture(MagnifyGesture().onChanged { value in
                let start = pinchStart ?? zoom
                pinchStart = start
                setZoom(start * value.magnification, size)
            }.onEnded { _ in pinchStart = nil })
            .accessibilityElement()
            .accessibilityLabel("Before and after")
            .accessibilityValue("\(Int(divider * 100)) percent original")
            .accessibilityAdjustableAction { direction in
                divider = min(max(divider + (direction == .increment ? 0.1 : -0.1), 0), 1)
            }
            .overlay(alignment: .bottomLeading) { zoomControls(size) }
        }
        .padding(28)
        .onAppear {
            // The restored photo is shown first, then the original is swept in to the middle.
            withAnimation(.easeInOut(duration: 1.1).delay(0.25)) { if !revealed { divider = 0.5 } }
        }
    }

    private func zoomed(_ image: CGImage, _ size: CGSize) -> some View {
        pictureView(image, size).scaleEffect(zoom).offset(offset)
    }

    private func clamped(_ offset: CGSize, _ size: CGSize) -> CGSize {
        let limit = CGSize(width: size.width * (zoom - 1) / 2, height: size.height * (zoom - 1) / 2)
        return CGSize(width: min(max(offset.width, -limit.width), limit.width),
                      height: min(max(offset.height, -limit.height), limit.height))
    }

    private func setZoom(_ value: Double, _ size: CGSize) {
        zoom = min(max(value, 1), 8)
        offset = clamped(offset, size)
    }

    private func zoomControls(_ size: CGSize) -> some View {
        HStack(spacing: 2) {
            Button { withAnimation(.snappy) { setZoom(zoom / 1.5, size) } } label: { Image(systemName: "minus") }
                .keyboardShortcut("-", modifiers: .command).help("Zoom out")
            Button { withAnimation(.snappy) { zoom = 1; offset = .zero } } label: {
                Text(zoom, format: .percent.precision(.fractionLength(0))).font(.mono(12)).frame(width: 48)
            }
            .keyboardShortcut("0", modifiers: .command).help("Fit the photo")
            Button { withAnimation(.snappy) { setZoom(zoom * 1.5, size) } } label: { Image(systemName: "plus") }
                .keyboardShortcut("=", modifiers: .command).help("Zoom in")
        }
        .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Palette.panel.opacity(0.94), in: .rect(cornerRadius: Palette.radius))
        .overlay(RoundedRectangle(cornerRadius: Palette.radius).stroke(Palette.hairline))
        .padding(10)
    }

    private func label(_ text: String) -> some View {
        Text(text.uppercased()).font(.mono(10, .medium)).tracking(0.6).foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(.black.opacity(0.5), in: .rect(cornerRadius: 3)).padding(10)
    }

    private struct Handle: View {
        var body: some View {
            Image(systemName: "arrow.left.and.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                .frame(width: 30, height: 30).background(.white, in: .circle).shadow(radius: 4)
                .frame(maxHeight: .infinity)
        }
    }
}
