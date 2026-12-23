import Pipeline
import Restore
import SwiftUI
import UniformTypeIdentifiers

/// What can be changed: before restoring, the model and size; after, how the result is written.
struct Inspector: View {
    @Bindable var session: Session
    let store: ModelStore
    let offerPro: () -> Void
    @State private var choosing = false

    private var installed: Bool { store.installed.contains(session.model.id) }
    private var isFolder: Bool { session.isViewingFolder && session.folderRun.isShown }
    private var isReviewing: Bool { !isFolder && session.selected?.phase == .review }
    /// The original whose format "same as original" stands for; a folder has many.
    private var originalType: UTType? { isFolder ? nil : session.selected?.originalType }

    private static let sizes: [(String, OutputSize)] = [
        ("2×", .times(2)), ("4×", .times(4)),
        (String(localized: "Print 13×18 cm"), .print(widthCM: 13, heightCM: 18)),
        (String(localized: "Print 20×30 cm"), .print(widthCM: 20, heightCM: 30)),
        (String(localized: "Print 30×45 cm"), .print(widthCM: 30, heightCM: 45)),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if isReviewing {
                    restoredSection
                    exportSection
                } else {
                    restoreSections
                    if isFolder { exportSection }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Palette.panel)
        .disabled(session.isWorking)
        .sheet(isPresented: $choosing) { ModelSheet(session: session, store: store) }
    }

    // MARK: Before restoring

    @ViewBuilder private var restoreSections: some View {
        Group2("Model") {
            Button { choosing = true } label: { PopUpFace(text: session.model.name) }.buttonStyle(.plain)
            Note(verbatim: session.model.detail)
            if let advice = session.model.memoryAdvice() { Note(verbatim: advice) }
            if !installed, store.progress[session.model.id] == nil {
                Note("Not downloaded yet · \(session.model.bytes.formatted(.byteCount(style: .file)))")
            }
        }

        Group2("Size") {
            Menu {
                Picker("Enlarge to", selection: $session.size) {
                    ForEach(Self.sizes, id: \.0) { Text($0.0).tag($0.1) }
                }
                .pickerStyle(.inline).labelsHidden()
            } label: {
                PopUpFace(text: Self.sizes.first { $0.1 == session.size }?.0 ?? "")
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            if !isFolder, let size = session.resultSize {
                Row("Output size", "\(size.width)×\(size.height)")
            }
            if session.isSmallerThanOriginal, !isFolder {
                Note("Smaller than the original: results stop at 7680 pixels on the long side.")
            }
            if !isFolder, session.isSizeLimited {
                Note("The free version stops at 1600 pixels on the long side.")
                Button("Get Full Size", action: offerPro).buttonStyle(Secondary())
            }
        }

        if isFolder || session.selected != nil {
            Group2("Colours") {
                Toggle("Fix faded colours", isOn: Binding(
                    get: { isFolder ? session.fixesFolderFading : session.selected?.fixesFading ?? false },
                    set: { if isFolder { session.fixesFolderFading = $0 } else { session.selected?.fixesFading = $0 } }
                ))
                .toggleStyle(.switch).tint(Palette.accent)
                Note(isFolder ? "Takes out a pink, yellow or pale cast. Best when every photo in the folder has faded."
                     : "Takes out a pink, yellow or pale cast. The photo shows the change at once.")
            }
        }

        if session.model.hasCreativity {
            Group2("Creativity") {
                HStack(spacing: 10) {
                    Slider(value: Binding(get: { Double(session.creativity) }, set: { session.creativity = Int($0.rounded()) }),
                           in: 0...8, step: 1)
                    Text("\(session.creativity)").font(.mono(13, .medium)).frame(width: 14)
                }
                Note(session.creativity == 0 ? "Closest to the original."
                     : "Sharper, with more invented detail. It can change how someone looks.")
            }
        }

        if !isFolder, let seconds = session.estimatedSeconds {
            Group2("Time") {
                Row("Estimated", Self.duration(seconds))
                Note("Based on this Mac's speed once you've restored a photo.")
            }
        }
    }

    // MARK: After restoring

    @ViewBuilder private var restoredSection: some View {
        if let item = session.selected, let after = item.after {
            Group2("Restored") {
                Row("Model", item.restoredWith ?? "")
                Row("Output size", "\(after.width)×\(after.height)")
            }
        }
    }

    private var exportSection: some View {
        Group2("Export") {
          VStack(alignment: .leading, spacing: 18) {
            Menu {
                Picker("Format", selection: Binding(
                    get: { session.exportType?.identifier ?? "original" },
                    set: { session.exportType = UTType($0) })) {
                        if let original = originalType {
                            Text("Same as original (\(ExportOptions.name(of: original)))").tag("original")
                        } else {
                            Text("Same as each original").tag("original")
                        }
                        ForEach(ExportOptions.formats, id: \.self) { Text(ExportOptions.name(of: $0)).tag($0.identifier) }
                    }
                    .pickerStyle(.inline).labelsHidden()
            } label: {
                PopUpFace(text: formatName)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)

            if options.isLossy {
                HStack(spacing: 10) {
                    Text("Quality").font(.system(size: 13))
                    Slider(value: $session.exportQuality, in: 0.5...1)
                    Text(session.exportQuality, format: .percent.precision(.fractionLength(0)))
                        .font(.mono(12, .medium)).frame(width: 40, alignment: .trailing)
                }
            }
            if options.supportsDeepColour {
                Text("Bit depth").font(.system(size: 13)).padding(.bottom, -10)
                Picker("Bit depth", selection: Binding(
                    get: { session.exportDeepColour.map { $0 ? "deep" : "8" } ?? "auto" },
                    set: { session.exportDeepColour = $0 == "auto" ? nil : $0 == "deep" }
                )) {
                    Text("Original").tag("auto")
                    Text("8-bit").tag("8")
                    Text("\(options.deepestBits)-bit").tag("deep")
                }
                .pickerStyle(.segmented).labelsHidden()
                Note("\(options.deepestBits) bits keep finer gradients, in a bigger file.").padding(.top, -8)
            }
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Keep metadata", isOn: $session.keepsMetadata).toggleStyle(.switch).tint(Palette.accent)
                Note("Date, camera, location and the rest of what the original carries.")
            }
          }
        }
    }

    private var options: ExportOptions {
        ExportOptions(type: session.exportType ?? originalType ?? .jpeg)
    }

    private var formatName: String {
        if let type = session.exportType { return ExportOptions.name(of: type) }
        guard let original = originalType else { return String(localized: "Same as each original") }
        return String(localized: "Same as original (\(ExportOptions.name(of: original)))")
    }

    static func duration(_ seconds: Double) -> String {
        if seconds < 60 { return String(localized: "under a minute") }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 90 { return String(localized: "about \(minutes) min") }
        // Nobody plans a night around the minutes: the nearest half hour.
        let halves = Int((seconds / 1800).rounded())
        let hours = "\(halves / 2)" + (halves.isMultiple(of: 2) ? "" : "½")
        return String(localized: "about \(hours) hours")
    }
}

/// A group of controls under a small monospaced heading.
private struct Group2<Content: View>: View {
    let title: LocalizedStringResource
    @ViewBuilder var content: Content

    init(_ title: LocalizedStringResource, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(String(localized: title).localizedUppercase).font(.mono(10.5, .medium)).tracking(0.9).foregroundStyle(.secondary)
            content
        }
    }
}

private struct Note: View {
    let text: String
    init(_ text: LocalizedStringResource) { self.text = String(localized: text) }
    init(verbatim text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct Row: View {
    let label: LocalizedStringResource
    let value: String
    init(_ label: LocalizedStringResource, _ value: String) { self.label = label; self.value = value }

    var body: some View {
        HStack {
            Text(label).font(.system(size: 12.5)).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.mono(12.5, .medium))
        }
    }
}
