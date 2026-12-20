import SwiftUI

/// The original and the restored photo, with a divider to drag between them.
struct CompareView: View {
    let before: CGImage
    let after: CGImage
    @State private var divider = 0.0
    @State private var revealed = false

    var body: some View {
        Fitted(width: before.width, height: before.height) { size in
            ZStack(alignment: .leading) {
                pictureView(before, size)
                pictureView(after, size)
                    .mask(alignment: .trailing) { Rectangle().frame(width: size.width * (1 - divider)) }
                Rectangle().fill(.white.opacity(0.9)).frame(width: 1.5).shadow(radius: 3)
                    .offset(x: size.width * divider - 0.75)
                Handle().offset(x: size.width * divider - 15, y: 0)
                label("Original").frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                label("Restored").frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            .clipShape(.rect(cornerRadius: 2))
            .shadow(color: .black.opacity(0.5), radius: 24, y: 10)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged {
                revealed = true
                divider = min(max($0.location.x / size.width, 0), 1)
            })
            .accessibilityElement()
            .accessibilityLabel("Before and after")
            .accessibilityValue("\(Int(divider * 100)) percent original")
            .accessibilityAdjustableAction { direction in
                divider = min(max(divider + (direction == .increment ? 0.1 : -0.1), 0), 1)
            }
        }
        .padding(28)
        .onAppear {
            // The restored photo is shown first, then the original is swept in to the middle.
            withAnimation(.easeInOut(duration: 1.1).delay(0.25)) { if !revealed { divider = 0.5 } }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1.2)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.black.opacity(0.55), in: .capsule).padding(12)
    }

    private struct Handle: View {
        var body: some View {
            Image(systemName: "arrow.left.and.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                .frame(width: 30, height: 30).background(.white, in: .circle).shadow(radius: 4)
                .frame(maxHeight: .infinity)
        }
    }
}
