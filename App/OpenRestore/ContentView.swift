import Restore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var session: Session
    @State private var isAdding = false

    var body: some View {
        NavigationSplitView {
            List(session.items, selection: $session.selection) { item in
                Row(item: item)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 220)
        } detail: {
            Group {
                if let item = session.selected {
                    CompareView(before: item.before, after: item.after).id(item.id)
                } else {
                    ContentUnavailableView("Drop photos here", systemImage: "photo.on.rectangle",
                                           description: Text("They stay on this Mac."))
                }
            }
            .safeAreaInset(edge: .bottom) { Controls(session: session) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            session.add(urls)
            return true
        }
        .toolbar {
            Button("Add Photos…", systemImage: "plus") { isAdding = true }
            Button("Export…", systemImage: "square.and.arrow.up", action: export)
                .disabled(session.selected?.after == nil)
        }
        .fileImporter(isPresented: $isAdding, allowedContentTypes: [.image], allowsMultipleSelection: true) {
            guard case .success(let urls) = $0 else { return }
            // Access lasts as long as the app runs: the photo is written from its metadata later.
            urls.forEach { _ = $0.startAccessingSecurityScopedResource() }
            session.add(urls)
        }
        .alert(session.message ?? "", isPresented: Binding(
            get: { session.message != nil }, set: { if !$0 { session.message = nil } })) {}
    }

    private func export() {
        guard let item = session.selected else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = item.exportName
        panel.directoryURL = item.url.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url { session.export(item, to: url) }
    }
}

private struct Row: View {
    let item: Item

    var body: some View {
        HStack {
            Image(decorative: item.before, scale: 1).resizable().scaledToFill()
                .frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 4))
            VStack(alignment: .leading) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                if let progress = item.progress {
                    ProgressView(value: progress)
                } else {
                    Text(item.after == nil ? item.size : "Restored").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct Controls: View {
    @Bindable var session: Session

    var body: some View {
        HStack(spacing: 16) {
            Picker("Model", selection: $session.model) {
                ForEach(Model.allCases) { Text($0.name).tag($0) }
            }
            .fixedSize()
            if session.model == .recommended {
                Slider(value: Binding(get: { Double(session.creativity) },
                                      set: { session.creativity = Int($0.rounded()) }), in: 0...8) {
                    Text("Creativity")
                } minimumValueLabel: {
                    Text("Faithful").font(.caption)
                } maximumValueLabel: {
                    Text("Sharper").font(.caption)
                }
                .frame(maxWidth: 320)
            }
            Spacer()
            if session.isWorking {
                Button("Stop", action: session.cancel)
            } else {
                Button("Restore", action: session.restoreSelected)
                    .keyboardShortcut(.defaultAction)
                    .disabled(session.selected == nil)
            }
        }
        .padding(12)
        .background(.bar)
    }
}
