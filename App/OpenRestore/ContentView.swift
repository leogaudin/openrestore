import Restore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var session: Session
    @Bindable var store: ModelStore
    @State private var isAdding = false
    @State private var showsPanel = true
    @State private var showsFace = false

    var body: some View {
        NavigationSplitView {
            List(session.items, selection: $session.selection) { item in
                Row(item: item)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 220)
        } detail: {
            Group {
                if let item = session.selected {
                    // The preview exists only for the face, so it is shown there until the whole photo is done.
                    let previewing = item.after == nil && item.preview != nil
                    let zoomed = previewing || (showsFace && item.face != nil)
                    CompareView(before: item.before, after: previewing ? item.preview : item.after,
                                zoom: zoomed ? item.face : nil, afterIsCrop: previewing)
                        .id(item.id)
                } else {
                    ContentUnavailableView("Drop photos here", systemImage: "photo.on.rectangle",
                                           description: Text("They stay on this Mac."))
                }
            }
            .safeAreaInset(edge: .bottom) { Controls(session: session, store: store) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            session.add(urls)
            return true
        }
        .inspector(isPresented: $showsPanel) {
            SidePanel(session: session, store: store)
                .inspectorColumnWidth(min: 260, ideal: 300, max: 380)
        }
        .toolbar {
            Button("Add Photos…", systemImage: "plus") { isAdding = true }
            Toggle("Zoom on Face", systemImage: "person.crop.square", isOn: $showsFace)
                .disabled(session.selected?.face == nil)
            Button("Export…", systemImage: "square.and.arrow.up", action: export)
                .disabled(session.selected?.after == nil)
            Button("Settings", systemImage: "sidebar.trailing") { showsPanel.toggle() }
        }
        .fileImporter(isPresented: $isAdding, allowedContentTypes: [.image], allowsMultipleSelection: true) {
            guard case .success(let urls) = $0 else { return }
            // Access lasts as long as the app runs: the photo is written from its metadata later.
            urls.forEach { _ = $0.startAccessingSecurityScopedResource() }
            session.add(urls)
        }
        .alert(session.message ?? "", isPresented: Binding(
            get: { session.message != nil }, set: { if !$0 { session.message = nil } })) {}
        .alert(store.message ?? "", isPresented: Binding(
            get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {}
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
    let store: ModelStore

    var body: some View {
        HStack(spacing: 16) {
            Text(session.model.name).foregroundStyle(.secondary)
            Spacer()
            if session.isWorking {
                Button("Stop", action: session.cancel)
            } else {
                Button("Preview Face", action: session.previewSelected)
                    .disabled(session.selected?.face == nil || !store.installed.contains(session.model.id))
                Button("Restore", action: session.restoreSelected)
                    .keyboardShortcut(.defaultAction)
                    .disabled(session.selected == nil || !store.installed.contains(session.model.id))
            }
        }
        .padding(12)
        .background(.bar)
    }
}
