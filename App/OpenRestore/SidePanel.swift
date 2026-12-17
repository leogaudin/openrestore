import Pipeline
import Restore
import SwiftUI

/// The model and its settings.
struct SidePanel: View {
    @Bindable var session: Session
    let store: ModelStore

    var body: some View {
        Form {
            Section("Model") {
                ForEach(Model.all) { ModelRow(model: $0, session: session, store: store) }
            }
            if session.model.hasCreativity {
                Section("Creativity") {
                    Slider(value: Binding(get: { Double(session.creativity) },
                                          set: { session.creativity = Int($0.rounded()) }), in: 0...8, step: 1) {
                        Text("Creativity")
                    } minimumValueLabel: {
                        Text("0")
                    } maximumValueLabel: {
                        Text("8")
                    }
                    .labelsHidden()
                    Text(session.creativity == 0
                        ? "Closest to the original."
                        : "Sharper, with more invented detail. It can change how someone looks.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Size") {
                Picker("Size", selection: $session.size) {
                    Text("2×").tag(OutputSize.times(2))
                    Text("4×").tag(OutputSize.times(4))
                    Text("Print 13×18 cm").tag(OutputSize.print(widthCM: 13, heightCM: 18))
                    Text("Print 20×30 cm").tag(OutputSize.print(widthCM: 20, heightCM: 30))
                    Text("Print 30×45 cm").tag(OutputSize.print(widthCM: 30, heightCM: 45))
                }
                if let size = session.resultSize {
                    LabeledContent("Result", value: "\(size.width)×\(size.height) pixels")
                }
            }
        }
        .formStyle(.grouped)
        .disabled(session.isWorking)
    }
}

private struct ModelRow: View {
    let model: Model
    @Bindable var session: Session
    let store: ModelStore

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Button {
                session.model = model
            } label: {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: session.model == model ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(session.model == model ? Color.accentColor : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.name)
                        Text(model.detail).font(.caption).foregroundStyle(.secondary)
                        Text(model.bytes, format: .byteCount(style: .file)).font(.caption).foregroundStyle(.secondary)
                        if let progress = store.progress[model.id] { ProgressView(value: progress) }
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(session.model == model ? .isSelected : [])
            Spacer()
            if store.progress[model.id] != nil {
                Button("Cancel download", systemImage: "xmark.circle") { store.cancel(model) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
            } else if !store.installed.contains(model.id) {
                Button("Download", systemImage: "arrow.down.circle") { store.install(model) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help("Download \(model.name)")
            }
        }
    }
}
