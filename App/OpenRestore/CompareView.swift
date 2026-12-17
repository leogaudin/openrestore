import SwiftUI

/// The restored photo over the original, with a divider to drag between them.
struct CompareView: View {
    let before: CGImage
    let after: CGImage?
    @State private var divider = 0.5

    var body: some View {
        GeometryReader { space in
            let scale = min(space.size.width / Double(before.width), space.size.height / Double(before.height))
            let size = CGSize(width: Double(before.width) * scale, height: Double(before.height) * scale)
            ZStack(alignment: .leading) {
                picture(before, size)
                if let after {
                    picture(after, size)
                        .mask(alignment: .trailing) { Rectangle().frame(width: size.width * (1 - divider)) }
                    Rectangle().fill(.white).frame(width: 2).shadow(radius: 2)
                        .offset(x: size.width * divider - 1)
                }
            }
            .frame(width: size.width, height: size.height)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged {
                divider = min(max($0.location.x / size.width, 0), 1)
            })
            .position(x: space.size.width / 2, y: space.size.height / 2)
            .accessibilityElement()
            .accessibilityLabel(after == nil ? "The original photo" : "Before and after")
            .accessibilityValue(after == nil ? "" : "\(Int(divider * 100)) percent original")
            .accessibilityAdjustableAction { direction in
                divider = min(max(divider + (direction == .increment ? 0.1 : -0.1), 0), 1)
            }
        }
        .padding()
    }

    private func picture(_ image: CGImage, _ size: CGSize) -> some View {
        Image(decorative: image, scale: 1).resizable().interpolation(.high)
            .frame(width: size.width, height: size.height)
    }
}
