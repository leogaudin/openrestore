import AppKit
import Pipeline
import Restore
import SwiftUI

enum Phase: Int { case prepare, working, review }

extension Item {
    var phase: Phase {
        if activity != nil { .working } else if after != nil && !isAdjusting { .review } else { .prepare }
    }
}

/// One photo, in whichever of its stages it is in.
struct Stage: View {
    @Bindable var session: Session
    let store: ModelStore
    @Bindable var item: Item

    var body: some View {
        VStack(spacing: 0) {
            Steps(current: item.phase.rawValue).padding(.top, 12)
            Group {
                switch item.phase {
                case .prepare: PrepareView(session: session, store: store, item: item)
                case .working: WorkingView(session: session, item: item)
                case .review: ReviewView(item: item)
                }
            }
            .transition(.opacity)
        }
        .animation(.smooth(duration: 0.35), value: item.phase)
    }
}

// MARK: - Prepare

private struct PrepareView: View {
    @Bindable var session: Session
    let store: ModelStore
    @Bindable var item: Item

    private var installed: Bool { store.installed.contains(session.model.id) }

    var body: some View {
        ZStack(alignment: .bottom) {
            if item.showsPreview, let area = item.previewArea, let preview = item.preview, let crop = item.before.cropping(to: area) {
                CompareView(before: crop, after: preview)
                FloatingBar {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("This area, with \(session.model.name)").font(.headline)
                        Text("Not what you hoped for? Change the options on the right and try again.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Try Another Area") { item.showsPreview = false; item.selection = nil; item.isChoosingArea = true }
                    Button("Back to the Photo") { item.showsPreview = false }
                    Button("Restore the Whole Photo") { item.showsPreview = false; session.restoreSelected() }
                        .buttonStyle(.borderedProminent).disabled(!installed)
                }
            } else {
                photo
                if item.isChoosingArea {
                    FloatingBar {
                        Text(item.selection == nil ? "Drag on the photo to choose an area" : "Restore only this area to judge the options")
                            .font(.callout)
                        Button("Cancel") { item.selection = nil; item.isChoosingArea = false }
                        Button("Restore This Area") { item.selection.map(session.preview(area:)) }
                            .buttonStyle(.borderedProminent).disabled(item.selection == nil || !installed)
                    }
                }
            }
        }
    }

    private var photo: some View {
        Fitted(width: item.before.width, height: item.before.height) { size in
            let scale = size.width / Double(item.before.width)
            ZStack(alignment: .topLeading) {
                pictureView(item.before, size)
                if item.isChoosingArea { selector(size: size, scale: scale) }
            }
            .photoFrame()
            .contentShape(.rect)
            .gesture(item.isChoosingArea ? DragGesture(minimumDistance: 3).onChanged {
                item.selection = item.area(from: CGPoint(x: $0.startLocation.x / scale, y: $0.startLocation.y / scale),
                                           to: CGPoint(x: $0.location.x / scale, y: $0.location.y / scale))
            } : nil)
            .onContinuousHover { phase in
                guard item.isChoosingArea else { return }
                if case .active = phase { NSCursor.crosshair.set() } else { NSCursor.arrow.set() }
            }
        }
        .padding(.horizontal, 28).padding(.vertical, 28)
    }

    private func selector(size: CGSize, scale: Double) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(.black.opacity(item.selection == nil ? 0.12 : 0.45))
            if let area = item.selection {
                pictureView(item.before, size)
                    .mask(alignment: .topLeading) {
                        Rectangle().frame(width: area.width * scale, height: area.height * scale)
                            .offset(x: area.minX * scale, y: area.minY * scale)
                    }
                Rectangle().stroke(.white, lineWidth: 1.5)
                    .frame(width: area.width * scale, height: area.height * scale)
                    .offset(x: area.minX * scale, y: area.minY * scale)
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

// MARK: - Working

private struct WorkingView: View {
    let session: Session
    let item: Item

    private var isArea: Bool { item.activity == .previewing }

    var body: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 0)
            picture
            VStack(spacing: 8) {
                Text(item.isStopping ? "Stopping…" : isArea ? "Restoring this area" : "Restoring").font(.title2.weight(.semibold))
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(detail).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
                // Within one tile nothing is reported, so the bar says only that it is working until a tile is done.
                Tips(startedAt: item.startedAt)
                if isArea || (item.progress ?? 0) == 0 {
                    ProgressView().progressViewStyle(.linear).frame(width: 260)
                } else {
                    ProgressView(value: item.progress).frame(width: 260).animation(.smooth, value: item.progress)
                }
            }
            Button("Stop", action: session.cancel).buttonStyle(.bordered).controlSize(.large).disabled(item.isStopping)
            Spacer(minLength: 0)
        }
        .padding(28)
    }

    private var picture: some View {
        let source: CGImage = isArea ? (item.previewArea.flatMap { item.before.cropping(to: $0) } ?? item.before) : item.before
        return Fitted(width: source.width, height: source.height) { size in
            // A slow breath, nothing more.
            TimelineView(.animation) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                pictureView(source, size).opacity(0.62 + 0.16 * sin(t * 1.6)).photoFrame()
            }
        }
        .frame(maxHeight: 420)
    }

    private var detail: String {
        guard let started = item.startedAt else { return "" }
        let elapsed = Date.now.timeIntervalSince(started)
        let progress = item.progress ?? 0
        var text = "\(session.model.name) · \(Duration.seconds(Int(elapsed)).formatted(.time(pattern: .minuteSecond)))"
        if !isArea, progress > 0.04, elapsed > 10 {
            let left = Int((elapsed * (1 - progress) / progress / 60).rounded(.up))
            text += " · about \(max(left, 1)) min left"
        }
        return text
    }
}


/// Something to read while waiting, changing every few seconds.
private struct Tips: View {
    let startedAt: Date?
    private static let all = [
        "Your photo never leaves this Mac.",
        "The original file is never changed. The restored photo is a new one.",
        "Faces are the hardest part. The model rebuilds eyes, skin and hair from the little detail it can see.",
        "Creativity 0 stays closest to the original. Higher values invent more detail.",
        "Large photos are cut into overlapping tiles, restored one by one, then blended back together.",
        "Trying an area first is a quick way to judge the options before a long restore.",
        "The restored photo keeps the original's date and camera details, unless you turn that off.",
    ]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let seconds = Int(context.date.timeIntervalSince(startedAt ?? context.date))
            let index = (seconds / 8) % Self.all.count
            Text(Self.all[index])
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(width: 360, height: 44, alignment: .top)
                .id(index)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.6), value: index)
        }
    }
}

// MARK: - Review

private struct ReviewView: View {
    @Bindable var item: Item

    var body: some View {
        ZStack(alignment: .bottom) {
            if let after = item.after {
                CompareView(before: item.before, after: after)
                FloatingBar {
                    Label("Restored", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(Palette.accent)
                    Text("\(item.restoredWith ?? "") · \(after.width)×\(after.height) pixels")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Models

struct ModelSheet: View {
    @Bindable var session: Session
    let store: ModelStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Choose a model").font(.title2.weight(.semibold)).padding([.top, .horizontal], 24)
            Text("The recommended one is the best start. The others trade speed, download size and look.")
                .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 24).padding(.bottom, 14)
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(Model.all.filter { !$0.isExperimental }) { Card(model: $0, session: session, store: store) }
                    DisclosureGroup("Smaller Kandinsky downloads") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("The recommended Kandinsky stores each of its numbers in 4 bits. These store some in 3 bits instead: a smaller download, and a little less faithful. They are experimental.")
                                .font(.caption).foregroundStyle(.secondary)
                            ForEach(Model.all.filter(\.isExperimental)) { Card(model: $0, session: session, store: store) }
                        }
                        .padding(.top, 8)
                    }
                    .padding(.top, 6)
                }
                .padding(.horizontal, 24).padding(.vertical, 4)
            }
            .scrollClipDisabled(false)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            }
            .padding(18)
        }
        .frame(width: 520, height: 560)
    }
}

private struct Card: View {
    let model: Model
    @Bindable var session: Session
    let store: ModelStore

    private var selected: Bool { session.model == model }
    private var installed: Bool { store.installed.contains(model.id) }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button { session.model = model } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(selected ? Color.accentColor : .secondary).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(model.name).font(.system(size: 14, weight: .medium))
                            if model == .recommended {
                                Text("Recommended").font(.caption2.weight(.medium))
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.15), in: .capsule).foregroundStyle(Color.accentColor)
                            }
                        }
                        Text(model.detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                        Text(model.bytes, format: .byteCount(style: .file)).font(.caption).foregroundStyle(.tertiary)
                        if let progress = store.progress[model.id] { ProgressView(value: progress).padding(.top, 4) }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            if store.progress[model.id] != nil {
                Button("Cancel") { store.cancel(model) }.buttonStyle(.bordered)
            } else if !installed {
                Button("Download") { store.install(model) }.buttonStyle(.bordered)
            } else {
                Label("Installed", systemImage: "checkmark").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Color.primary.opacity(selected ? 0.07 : 0.03), in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? Color.accentColor.opacity(0.6) : Palette.hairline))
    }
}
