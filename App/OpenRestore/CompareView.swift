import AppKit
import SwiftUI

/// The original and the restored photo, with a divider to drag between them, and a zoom to look closely.
/// Zoom with the top bar, a pinch, or ⌥/⌘ and the scroll wheel; drag to move around once zoomed in.
struct CompareView: View {
    let before: CGImage
    let after: CGImage
    @Bindable var zoom: ZoomState
    @State private var divider = 0.0
    @State private var revealed = false
    @State private var panStart = CGSize.zero
    @State private var hovering = false
    @State private var monitor: Any?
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
            .onHover { hovering = $0 }
            .onAppear { zoom.photoSize = size }
            .onChange(of: size) { zoom.photoSize = $1 }
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                if drag == nil {
                    let near = abs(value.startLocation.x - size.width * divider) < 28
                    drag = near || zoom.level == 1 ? .divider : .pan
                    panStart = zoom.offset
                }
                switch drag {
                case .divider:
                    revealed = true
                    divider = min(max(value.location.x / size.width, 0), 1)
                case .pan:
                    zoom.offset = zoom.clamped(CGSize(width: panStart.width + value.translation.width,
                                                      height: panStart.height + value.translation.height))
                case nil: break
                }
            }.onEnded { _ in drag = nil })
            .accessibilityElement()
            .accessibilityLabel("Before and after")
            .accessibilityValue("\(Int(divider * 100)) percent original")
            .accessibilityAdjustableAction { direction in
                divider = min(max(divider + (direction == .increment ? 0.1 : -0.1), 0), 1)
            }
        }
        .padding(28)
        .onAppear {
            zoom.reset()
            // The restored photo is shown first, then the original is swept in to the middle.
            withAnimation(.easeInOut(duration: 1.1).delay(0.25)) { if !revealed { divider = 0.5 } }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.magnify, .scrollWheel]) { event in
                MainActor.assumeIsolated { handle(event) } ? nil : event
            }
        }
        .onDisappear { monitor.map(NSEvent.removeMonitor) }
    }

    /// A pinch, or the wheel with ⌥ or ⌘, zooms; the wheel alone moves a zoomed photo around.
    private func handle(_ event: NSEvent) -> Bool {
        guard hovering else { return false }
        switch event.type {
        case .magnify:
            zoom.set(zoom.level * (1 + event.magnification))
            return true
        case .scrollWheel:
            if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command) {
                zoom.set(zoom.level * exp(event.scrollingDeltaY * 0.01))
                return true
            }
            guard zoom.level > 1 else { return false }
            zoom.offset = zoom.clamped(CGSize(width: zoom.offset.width + event.scrollingDeltaX,
                                              height: zoom.offset.height + event.scrollingDeltaY))
            return true
        default:
            return false
        }
    }

    private func zoomed(_ image: CGImage, _ size: CGSize) -> some View {
        pictureView(image, size).scaleEffect(zoom.level).offset(zoom.offset)
    }

    private func label(_ text: LocalizedStringResource) -> some View {
        Text(String(localized: text).localizedUppercase).font(.mono(10, .medium)).tracking(0.6).foregroundStyle(.white)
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
