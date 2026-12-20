import Pipeline
import Restore
import SwiftUI
import UniformTypeIdentifiers

/// What can be changed: the model, the size, and how the result is written.
struct Inspector: View {
    @Bindable var session: Session
    let store: ModelStore
    @State private var choosing = false

    private var installed: Bool { store.installed.contains(session.model.id) }

    private var isReviewing: Bool { session.selected?.phase == .review }

    var body: some View {
        Form {
            if isReviewing {
                exportSections
            } else {
                restoreSections
            }
        }
        .formStyle(.grouped)
        .disabled(session.isWorking)
        .sheet(isPresented: $choosing) { ModelSheet(session: session, store: store) }
    }

    @ViewBuilder private var restoreSections: some View {
        Section("Model") {
            Button { choosing = true } label: {
                HStack {
                    Text(session.model.name)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Text(session.model.detail).font(.caption).foregroundStyle(.secondary)
            if !installed, store.progress[session.model.id] == nil {
                Text("Not downloaded yet · \(session.model.bytes.formatted(.byteCount(style: .file)))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }

        Section("Size") {
            Picker("Enlarge to", selection: $session.size) {
                Text("2×").tag(OutputSize.times(2))
                Text("4×").tag(OutputSize.times(4))
                Text("Print 13×18 cm").tag(OutputSize.print(widthCM: 13, heightCM: 18))
                Text("Print 20×30 cm").tag(OutputSize.print(widthCM: 20, heightCM: 30))
                Text("Print 30×45 cm").tag(OutputSize.print(widthCM: 30, heightCM: 45))
            }
            if let size = session.resultSize {
                LabeledContent("Output size", value: "\(size.width)×\(size.height)")
            }
        }

        if session.model.hasCreativity {
            Section("Creativity") {
                HStack {
                    Slider(value: Binding(get: { Double(session.creativity) }, set: { session.creativity = Int($0.rounded()) }),
                           in: 0...8, step: 1)
                    Text("\(session.creativity)").monospacedDigit().frame(width: 14)
                }
                Text(session.creativity == 0 ? "Closest to the original."
                     : "Sharper, with more invented detail. It can change how someone looks.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }

        if let seconds = session.estimatedSeconds {
            Section {
                LabeledContent("Estimated time", value: Self.duration(seconds))
            } footer: {
                Text("Based on this Mac's speed once you've restored a photo.").font(.caption)
            }
        }
    }

    @ViewBuilder private var exportSections: some View {
        if let item = session.selected, let after = item.after {
            Section("Restored") {
                LabeledContent("Model", value: item.restoredWith ?? "")
                LabeledContent("Output size", value: "\(after.width)×\(after.height)")
            }
        }
        Section("Export") {
            Picker("Format", selection: Binding(
                get: { session.exportType?.identifier ?? "original" },
                set: { session.exportType = UTType($0) })) {
                    if let original = session.selected?.originalType {
                        Text("Same as original (\(ExportOptions.name(of: original)))").tag("original")
                    }
                    ForEach(ExportOptions.formats, id: \.self) { Text(ExportOptions.name(of: $0)).tag($0.identifier) }
                }
            if isLossy {
                LabeledContent("Quality") {
                    HStack {
                        Slider(value: $session.exportQuality, in: 0.5...1)
                        Text(session.exportQuality, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }
                }
            }
            Toggle("Keep metadata", isOn: $session.keepsMetadata)
            Text("Date, camera, location and the rest of what the original carries.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var isLossy: Bool {
        ExportOptions(type: session.exportType ?? session.selected?.originalType ?? .jpeg).isLossy
    }

    static func duration(_ seconds: Double) -> String {
        seconds < 60 ? "under a minute" : "about \(Int((seconds / 60).rounded())) min"
    }
}
