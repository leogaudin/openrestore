import SwiftUI

/// The restored photo over the original, with a divider to drag between them.
struct CompareView: View {
    let before: CGImage
    let after: CGImage?
    /// The part of `before` to fill the view with, or nil for the whole photo. `after` covers the same part
    /// if it is the whole photo, and is used as it is when `afterIsCrop`.
    var zoom: CGRect? = nil
    var afterIsCrop = false
    @State private var divider = 0.5

    var body: some View {
        let before = zoom.flatMap { self.before.cropping(to: $0) } ?? self.before
        let after = zoom.map { area -> CGImage? in
            guard let full = self.after, !afterIsCrop else { return self.after }
            let scale = Double(full.width) / Double(self.before.width)
            return full.cropping(to: area.applying(.init(scaleX: scale, y: scale)))
        } ?? self.after
        return GeometryReader { space in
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
