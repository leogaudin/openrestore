import AppKit
import Pipeline
import Restore
import SwiftUI

/// One photo, in whichever of its stages it is in.
struct Stage: View {
    @Bindable var session: Session
    let store: ModelStore
    @Bindable var item: Item

    private enum Phase: Int { case prepare, working, review }

    private var phase: Phase {
        if item.activity != nil { .working } else if item.after != nil && !item.isAdjusting { .review } else { .prepare }
    }

    var body: some View {
        VStack(spacing: 0) {
            Steps(current: phase.rawValue).padding(.top, 14)
            Group {
                switch phase {
                case .prepare: PrepareView(session: session, store: store, item: item)
                case .working: WorkingView(session: session, item: item)
                case .review: ReviewView(session: session, item: item)
                }
            }
            .transition(.opacity)
        }
        .animation(.smooth(duration: 0.35), value: phase)
    }
}

// MARK: - Prepare

private struct PrepareView: View {
    @Bindable var session: Session
    let store: ModelStore
    @Bindable var item: Item
    private enum Mode { case photo, selecting, comparing }
    @State private var mode: Mode
    @State private var selection: CGRect?
    @State private var choosing = false

    init(session: Session, store: ModelStore, item: Item) {
        self.session = session
        self.store = store
        self.item = item
        _mode = State(initialValue: item.showsPreview && item.preview != nil ? .comparing : .photo)
    }

    private var installed: Bool { store.installed.contains(session.model.id) }

    var body: some View {
        VStack(spacing: 0) {
            canvas
            switch mode {
            case .photo: controls
            case .selecting: selectingBar
            case .comparing: comparingBar
            }
        }
        .sheet(isPresented: $choosing) { ModelSheet(session: session, store: store) }
    }

    // The photo, or the area being chosen, or the area restored.
    @ViewBuilder private var canvas: some View {
        switch mode {
        case .photo, .selecting:
            Fitted(width: item.before.width, height: item.before.height) { size in
                let scale = size.width / Double(item.before.width)
                ZStack(alignment: .topLeading) {
                    pictureView(item.before, size)
                    if mode == .selecting { selector(size: size, scale: scale) }
                }
                .photoFrame()
                .contentShape(.rect)
                .gesture(mode == .selecting ? DragGesture(minimumDistance: 3).onChanged {
                    selection = item.area(from: CGPoint(x: $0.startLocation.x / scale, y: $0.startLocation.y / scale),
                                          to: CGPoint(x: $0.location.x / scale, y: $0.location.y / scale))
                } : nil)
                .onContinuousHover { phase in
                    if mode == .selecting { if case .active = phase { NSCursor.crosshair.set() } else { NSCursor.arrow.set() } }
                }
            }
            .padding(28)
            .overlay(alignment: .topTrailing) { cropButton.padding(16) }
        case .comparing:
            if let area = item.previewArea, let preview = item.preview, let crop = item.before.cropping(to: area) {
                CompareView(before: crop, after: preview)
            }
        }
    }

    private func selector(size: CGSize, scale: Double) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(.black.opacity(selection == nil ? 0.15 : 0.45))
            if let area = selection {
                pictureView(item.before, size)
                    .mask(alignment: .topLeading) {
                        Rectangle().frame(width: area.width * scale, height: area.height * scale)
                            .offset(x: area.minX * scale, y: area.minY * scale)
                    }
                Rectangle().stroke(.white, lineWidth: 1.5)
                    .frame(width: area.width * scale, height: area.height * scale)
                    .offset(x: area.minX * scale, y: area.minY * scale)
            } else {
                Text("Drag on the photo to choose an area")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6).background(.black.opacity(0.55), in: .capsule)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private var cropButton: some View {
        Button {
            selection = nil
            mode = mode == .selecting ? .photo : .selecting
        } label: {
            Image(systemName: "crop").font(.system(size: 14, weight: .medium)).frame(width: 18, height: 18)
        }
        .buttonStyle(.bordered).controlSize(.large)
        .tint(mode == .selecting ? .accentColor : nil)
        .help("Try the model on one area first")
        .accessibilityLabel("Try on one area")
    }

    // MARK: Bars

    private var controls: some View {
        HStack(alignment: .bottom, spacing: 22) {
            labelled("Model") {
                Button { choosing = true } label: {
                    HStack(spacing: 8) {
                        Text(session.model.name)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    .frame(minWidth: 130)
                }
                .buttonStyle(.bordered)
            }
            labelled("Size") {
                Picker("Size", selection: $session.size) {
                    Text("2×").tag(OutputSize.times(2))
                    Text("4×").tag(OutputSize.times(4))
                    Text("Print 13×18 cm").tag(OutputSize.print(widthCM: 13, heightCM: 18))
                    Text("Print 20×30 cm").tag(OutputSize.print(widthCM: 20, heightCM: 30))
                    Text("Print 30×45 cm").tag(OutputSize.print(widthCM: 30, heightCM: 45))
                }
                .labelsHidden().fixedSize()
            } hint: {
                session.resultSize.map { "\($0.width)×\($0.height) pixels" } ?? ""
            }
            if session.model.hasCreativity {
                labelled("Creativity") {
                    HStack(spacing: 8) {
                        Slider(value: Binding(get: { Double(session.creativity) }, set: { session.creativity = Int($0.rounded()) }),
                               in: 0...8, step: 1).frame(width: 130)
                        Text("\(session.creativity)").monospacedDigit().frame(width: 12)
                    }
                } hint: {
                    session.creativity == 0 ? "Closest to the original" : "More invented detail"
                }
            }
            Spacer()
            action
        }
        .bottomBar()
    }

    private func labelled<Control: View>(_ title: String, @ViewBuilder control: () -> Control,
                                         hint: () -> String = { "" }) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            control()
            let text = hint()
            if !text.isEmpty { Text(text).font(.caption2).foregroundStyle(.tertiary) }
        }
    }

    @ViewBuilder private var action: some View {
        if installed {
            Button("Restore", action: session.restoreSelected)
                .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
        } else if let progress = store.progress[session.model.id] {
            HStack(spacing: 10) {
                ProgressView(value: progress).frame(width: 120)
                Button("Cancel") { store.cancel(session.model) }.buttonStyle(.bordered).controlSize(.large)
            }
        } else {
            Button("Get Model · \(session.model.bytes.formatted(.byteCount(style: .file)))") { store.install(session.model) }
                .buttonStyle(.borderedProminent).controlSize(.large)
        }
    }

    private var selectingBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Try an area").font(.headline)
                Text("Only the area you draw is restored, so you can judge the settings in a minute or so. A larger area takes longer.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel") { selection = nil; mode = .photo }.buttonStyle(.bordered).controlSize(.large)
            Button("Restore This Area") { selection.map(session.preview(area:)) }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(selection == nil || !installed)
        }
        .bottomBar()
    }

    private var comparingBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("This area, with \(session.model.name)").font(.headline)
                Text("Not what you hoped for? Change the model or creativity and try the area again.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Try Another Area") { item.showsPreview = false; selection = nil; mode = .selecting }
                .buttonStyle(.bordered).controlSize(.large)
            Button("Back to the Photo") { item.showsPreview = false; mode = .photo }
                .buttonStyle(.bordered).controlSize(.large)
            Button("Restore the Whole Photo") { item.showsPreview = false; mode = .photo; session.restoreSelected() }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(!installed)
        }
        .bottomBar()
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

// MARK: - Review

private struct ReviewView: View {
    let session: Session
    @Bindable var item: Item

    var body: some View {
        VStack(spacing: 0) {
            if let after = item.after {
                CompareView(before: item.before, after: after)
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Label("Restored", systemImage: "checkmark.circle.fill").font(.title3.weight(.semibold))
                    if let after = item.after {
                        Text("\(item.restoredWith ?? "") · \(after.width)×\(after.height) pixels")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Restore Again…") { item.isAdjusting = true }.buttonStyle(.bordered).controlSize(.large)
                Button("Export…", action: export).buttonStyle(.borderedProminent).controlSize(.large)
            }
            .bottomBar()
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = item.exportName
        panel.directoryURL = item.url.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url { session.export(item, to: url) }
    }
}

// MARK: - Models

private struct ModelSheet: View {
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
                    ForEach(Model.all) { Card(model: $0, session: session, store: store) }
                }
                .padding(.horizontal, 24)
            }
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
