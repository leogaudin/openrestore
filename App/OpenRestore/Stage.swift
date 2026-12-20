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
            Steps(current: phase.rawValue).padding(.top, 18)
            Group {
                switch phase {
                case .prepare: PrepareView(session: session, store: store, item: item)
                case .working: WorkingView(session: session, item: item)
                case .review: ReviewView(session: session, item: item)
                }
            }
            .transition(.opacity)
        }
        .animation(.smooth(duration: 0.4), value: phase)
    }
}

// MARK: - Prepare

private struct PrepareView: View {
    @Bindable var session: Session
    let store: ModelStore
    @Bindable var item: Item
    private enum Mode { case photo, placing, area }
    @State private var mode = Mode.photo
    @State private var center: CGPoint?
    @State private var choosing = false
    @State private var options = false

    private var installed: Bool { store.installed.contains(session.model.id) }

    var body: some View {
        VStack(spacing: 0) {
            canvas
            switch mode {
            case .photo: bar
            case .placing: placingBar
            case .area: areaBar
            }
        }
        .onChange(of: item.activity) { old, new in
            if old == .previewing, new == nil, item.preview != nil { mode = .area }
        }
        .sheet(isPresented: $choosing) { ModelSheet(session: session, store: store) }
    }

    @ViewBuilder private var canvas: some View {
        switch mode {
        case .photo:
            Fitted(width: item.before.width, height: item.before.height) { size in
                pictureView(item.before, size).shadow(color: .black.opacity(0.5), radius: 24, y: 10)
            }
            .padding(28)
        case .placing:
            Fitted(width: item.before.width, height: item.before.height) { size in
                let scale = size.width / Double(item.before.width)
                let area = item.area(centeredAt: center ?? CGPoint(x: item.face?.midX ?? Double(item.before.width) / 2,
                                                                      y: item.face?.midY ?? Double(item.before.height) / 2))
                ZStack(alignment: .topLeading) {
                    pictureView(item.before, size).opacity(0.45)
                    pictureView(item.before, size)
                        .mask(alignment: .topLeading) {
                            Rectangle().frame(width: area.width * scale, height: area.height * scale)
                                .offset(x: area.minX * scale, y: area.minY * scale)
                        }
                    Rectangle().stroke(Palette.accent, lineWidth: 2)
                        .frame(width: area.width * scale, height: area.height * scale)
                        .offset(x: area.minX * scale, y: area.minY * scale)
                }
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged {
                    center = CGPoint(x: $0.location.x / scale, y: $0.location.y / scale)
                })
            }
            .padding(28)
        case .area:
            if let area = item.previewArea, let preview = item.preview, let crop = item.before.cropping(to: area) {
                CompareView(before: crop, after: preview)
            }
        }
    }

    private var bar: some View {
        HStack(spacing: 12) {
            field("Model", session.model.name) { choosing = true }
            field("Size", session.resultSize.map { "\($0.width)×\($0.height)" } ?? "") { options = true }
                .popover(isPresented: $options, arrowEdge: .top) { Options(session: session).frame(width: 300).padding(18) }
            Spacer()
            Menu {
                Button("Try on one area first…") { mode = .placing }
                    .disabled(!installed)
            } label: {
                Text("More")
            }
            .menuStyle(.button).buttonStyle(Quiet()).fixedSize()
            action
        }
        .padding(18)
        .background(Palette.panel)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    @ViewBuilder private var action: some View {
        if installed {
            Button("Restore", action: session.restoreSelected).buttonStyle(Primary()).keyboardShortcut(.defaultAction)
        } else if let progress = store.progress[session.model.id] {
            HStack(spacing: 10) {
                ProgressView(value: progress).frame(width: 120)
                Button("Cancel") { store.cancel(session.model) }.buttonStyle(Quiet())
            }
        } else {
            Button("Get Model · \(session.model.bytes.formatted(.byteCount(style: .file)))") { store.install(session.model) }
                .buttonStyle(Primary())
        }
    }

    private var placingBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Choose an area").font(.display(18))
                Text("Click or drag on the photo. Only this square is restored, so it takes about a minute.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel") { mode = .photo }.buttonStyle(Quiet())
            Button("Restore This Area") {
                session.preview(area: item.area(centeredAt: center ?? CGPoint(x: item.face?.midX ?? Double(item.before.width) / 2,
                                                                             y: item.face?.midY ?? Double(item.before.height) / 2)))
            }
            .buttonStyle(Primary()).disabled(!installed)
        }
        .padding(18).background(Palette.panel)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    private var areaBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("This area, restored with \(session.model.name)").font(.display(18))
                Text("Not happy? Change the model or the creativity and try again.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Try Another Area") { mode = .placing }.buttonStyle(Quiet())
            Button("Back to the Photo") { mode = .photo }.buttonStyle(Quiet())
            Button("Restore the Whole Photo") { mode = .photo; session.restoreSelected() }
                .buttonStyle(Primary()).disabled(!installed)
        }
        .padding(18).background(Palette.panel)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    private func field(_ label: String, _ value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label.uppercased()).font(.system(size: 9.5, weight: .medium)).tracking(1.3).foregroundStyle(.secondary)
                Text(value).font(.system(size: 13, weight: .medium)).lineLimit(1)
            }
            .frame(minWidth: 110, alignment: .leading)
        }
        .buttonStyle(Quiet())
    }
}

private struct Options: View {
    @Bindable var session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Size").font(.headline)
                Picker("Size", selection: $session.size) {
                    Text("2×").tag(OutputSize.times(2))
                    Text("4×").tag(OutputSize.times(4))
                    Text("Print 13×18 cm").tag(OutputSize.print(widthCM: 13, heightCM: 18))
                    Text("Print 20×30 cm").tag(OutputSize.print(widthCM: 20, heightCM: 30))
                    Text("Print 30×45 cm").tag(OutputSize.print(widthCM: 30, heightCM: 45))
                }
                .labelsHidden()
                if let size = session.resultSize {
                    Text("\(size.width)×\(size.height) pixels").font(.caption).foregroundStyle(.secondary)
                }
            }
            if session.model.hasCreativity {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Creativity").font(.headline)
                        Spacer()
                        Text("\(session.creativity)").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: Binding(get: { Double(session.creativity) }, set: { session.creativity = Int($0.rounded()) }),
                           in: 0...8, step: 1)
                    Text(session.creativity == 0 ? "Closest to the original."
                         : "Sharper, with more invented detail. It can change how someone looks.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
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
                Text(isArea ? "Restoring this area" : "Restoring").font(.display(26))
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(detail).font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit()
                }
                ProgressView(value: item.progress ?? 0).progressViewStyle(.linear).frame(width: 280)
                    .animation(.smooth, value: item.progress)
            }
            Button("Stop", action: session.cancel).buttonStyle(Quiet())
            Spacer(minLength: 0)
        }
        .padding(28)
    }

    private var picture: some View {
        let source: CGImage = isArea ? (item.face.flatMap { item.before.cropping(to: $0) } ?? item.before) : item.before
        return Fitted(width: source.width, height: source.height) { size in
            ZStack(alignment: .top) {
                pictureView(source, size).opacity(0.55)
                TimelineView(.animation) { timeline in
                    let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.6) / 2.6
                    LinearGradient(colors: [.clear, Palette.accent.opacity(0.4), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 110).offset(y: size.height * phase - 55)
                }
            }
            .clipShape(.rect(cornerRadius: 2))
            .shadow(color: .black.opacity(0.5), radius: 24, y: 10)
        }
        .frame(maxHeight: 420)
    }

    private var detail: String {
        guard let started = item.startedAt else { return "" }
        let elapsed = Date.now.timeIntervalSince(started)
        let progress = item.progress ?? 0
        var text = "\(session.model.name) · \(Duration.seconds(Int(elapsed)).formatted(.time(pattern: .minuteSecond))) elapsed"
        if progress > 0.04, elapsed > 10 {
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
                    Label("Restored", systemImage: "checkmark.circle.fill").font(.display(22)).foregroundStyle(Palette.accent)
                    if let after = item.after {
                        Text("\(item.restoredWith ?? "") · \(after.width)×\(after.height) pixels")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Restore Again…") { item.isAdjusting = true }.buttonStyle(Quiet())
                Button("Export…", action: export).buttonStyle(Primary())
            }
            .padding(18).background(Palette.panel)
            .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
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
            Text("Choose a model").font(.display(24)).padding([.top, .horizontal], 24)
            Text("The recommended one is the best start. The others trade speed, size and look.")
                .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 24).padding(.bottom, 14)
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(Model.all) { Card(model: $0, session: session, store: store) }
                }
                .padding(.horizontal, 24)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(Primary()).keyboardShortcut(.defaultAction)
            }
            .padding(18)
        }
        .frame(width: 520, height: 560)
        .background(Palette.panel)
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
                        .foregroundStyle(selected ? Palette.accent : .secondary).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(model.name).font(.system(size: 14, weight: .medium))
                            if model == .recommended {
                                Text("RECOMMENDED").font(.system(size: 9, weight: .semibold)).tracking(1)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Palette.accent.opacity(0.18), in: .capsule).foregroundStyle(Palette.accent)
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
                Button("Cancel") { store.cancel(model) }.buttonStyle(Quiet())
            } else if !installed {
                Button("Download") { store.install(model) }.buttonStyle(Quiet())
            } else {
                Label("Installed", systemImage: "checkmark").labelStyle(.titleAndIcon).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Color.white.opacity(selected ? 0.07 : 0.03), in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? Palette.accent.opacity(0.6) : Palette.hairline))
    }
}
