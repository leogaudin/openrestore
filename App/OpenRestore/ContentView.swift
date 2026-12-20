import AppKit
import Pipeline
import Restore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var session: Session
    @Bindable var store: ModelStore
    @State private var isAdding = false
    @State private var isTargeted = false
    @State private var showsInspector = true
    @AppStorage("skipLongRestoreWarning") private var skipsWarning = false

    var body: some View {
        NavigationSplitView {
            Sidebar(session: session, add: { isAdding = true })
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 300)
        } detail: {
            ZStack {
                Canvas()
                if let item = session.selected {
                    Stage(session: session, store: store, item: item)
                        .id(item.id)
                        .transition(.opacity)
                } else {
                    Welcome(add: { isAdding = true })
                }
                if isTargeted {
                    RoundedRectangle(cornerRadius: 12).stroke(Palette.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                        .padding(14).allowsHitTesting(false)
                }
            }
            .inspector(isPresented: Binding(get: { showsInspector && session.selected != nil }, set: { showsInspector = $0 })) {
                Inspector(session: session, store: store)
                    .inspectorColumnWidth(min: 260, ideal: 290, max: 340)
            }
        }
        .toolbar { toolbarContent }
        .tint(Palette.accent)
        .dropDestination(for: URL.self, action: { urls, _ in
            session.add(urls)
            return true
        }, isTargeted: { isTargeted = $0 })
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

    private var installed: Bool { store.installed.contains(session.model.id) }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        // The buttons draw their own faces; macOS 26 would put a glass pill behind them.
        if #available(macOS 26, *) {
            ToolbarItemGroup(placement: .primaryAction) { actions }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItemGroup(placement: .primaryAction) { actions }
        }
        ToolbarItem(placement: .primaryAction) {
            if session.selected != nil {
                Button("Options", systemImage: "sidebar.trailing") { showsInspector.toggle() }.help("Show or hide the options")
            }
        }
    }

    @ViewBuilder private var actions: some View {
        if let item = session.selected {
            switch item.phase {
            case .prepare:
                Toggle(isOn: Binding(get: { item.isChoosingArea }, set: {
                    item.isChoosingArea = $0
                    item.selection = nil
                    item.showsPreview = false
                })) {
                    Label("Try an Area", systemImage: "crop")
                }
                .toggleStyle(ToolToggle()).help("Restore just one area first, to judge the options")
                .disabled(!installed)
                restoreButton
            case .working:
                EmptyView()
            case .review:
                Button("Restore Again") { item.isAdjusting = true }
                Button("Export") { export(item) }.buttonStyle(Primary())
            }
        }
    }

    @ViewBuilder private var restoreButton: some View {
        if installed {
            Button("Restore", action: requestRestore).buttonStyle(Primary()).keyboardShortcut(.defaultAction)
        } else if let progress = store.progress[session.model.id] {
            HStack(spacing: 8) {
                ProgressView(value: progress).frame(width: 90)
                Button("Cancel") { store.cancel(session.model) }
            }
        } else {
            Button("Get Model") { store.install(session.model) }.buttonStyle(Primary())
                .help("Download \(session.model.name), \(session.model.bytes.formatted(.byteCount(style: .file)))")
        }
    }

    /// A long restore is worth a question first: an area takes about a minute and shows what the options will do.
    private func requestRestore() {
        guard let item = session.selected else { return }
        guard let seconds = session.estimatedSeconds, seconds >= 300, !skipsWarning, item.preview == nil else {
            session.restoreSelected()
            return
        }
        let alert = NSAlert()
        alert.messageText = "This will take \(Inspector.duration(seconds))"
        alert.informativeText = "A big photo takes a while with \(session.model.name). Trying one area first takes about a minute and shows what the options will do."
        alert.addButton(withTitle: "Try an Area First")
        alert.addButton(withTitle: "Restore Anyway")
        alert.addButton(withTitle: "Cancel")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don't ask again"
        let response = alert.runModal()
        if alert.suppressionButton?.state == .on { skipsWarning = true }
        switch response {
        case .alertFirstButtonReturn: item.selection = nil; item.isChoosingArea = true
        case .alertSecondButtonReturn: session.restoreSelected()
        default: break
        }
    }

    private func export(_ item: Item) {
        let type = session.exportType ?? item.originalType
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = item.exportName(as: type)
        panel.directoryURL = item.url.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url { session.export(item, to: url) }
    }
}

private struct Welcome: View {
    let add: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                ForEach(0..<3) { index in
                    RoundedRectangle(cornerRadius: 6)
                        .fill(LinearGradient(colors: [Color.primary.opacity(0.16 + 0.06 * Double(index)),
                                                      Color.primary.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Palette.hairline))
                        .frame(width: 96, height: 120)
                        .rotationEffect(.degrees(Double(index - 1) * 9))
                        .offset(x: Double(index - 1) * 16, y: Double(abs(index - 1)) * 3)
                        .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
                }
                Image(systemName: "sparkles").font(.system(size: 22)).foregroundStyle(Palette.accent)
                    .offset(x: 30, y: -38)
            }
            .frame(height: 140)
            Text("OpenRestore").font(.system(size: 28, weight: .semibold))
            Text("Bring old photos back. Everything stays on this Mac.")
                .font(.system(size: 14)).foregroundStyle(.secondary)
            Button("Choose Photos", action: add).buttonStyle(Primary()).padding(.top, 6)
            Text("OR DROP THEM ANYWHERE IN THIS WINDOW").font(.mono(10)).tracking(0.8).foregroundStyle(.tertiary)
        }
    }
}

private struct Sidebar: View {
    @Bindable var session: Session
    let add: () -> Void

    var body: some View {
        List(session.items, selection: $session.selection) { item in
            Row(item: item)
                .contextMenu {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                    Divider()
                    Button("Remove from List") { session.remove(item) }
                }
        }
        .onDeleteCommand { if let item = session.selected { session.remove(item) } }
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) {
            Button(action: add) {
                Label("Add Photos", systemImage: "plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(Secondary()).padding(12)
        }
        .overlay {
            if session.items.isEmpty {
                Text("No photos yet").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }
}

private struct Row: View {
    let item: Item

    var body: some View {
        HStack(spacing: 10) {
            Image(decorative: item.before, scale: 1).resizable().scaledToFill()
                .frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Palette.hairline))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                status
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var status: some View {
        if let progress = item.progress, item.activity == .restoring {
            HStack(spacing: 6) {
                ProgressView(value: progress).progressViewStyle(.linear).frame(width: 70)
                Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit()
            }
            .font(.mono(11)).foregroundStyle(Palette.accent)
        } else if item.activity == .previewing {
            Text("Trying an area…").font(.mono(11)).foregroundStyle(Palette.accent)
        } else if item.after != nil {
            Label("Restored", systemImage: "checkmark.circle.fill").font(.mono(11)).foregroundStyle(Palette.accent)
        } else {
            Text(item.size).font(.mono(11)).foregroundStyle(.secondary)
        }
    }
}
