import AppKit
import Restore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var session: Session
    @Bindable var store: ModelStore
    @State private var isAdding = false
    @State private var isTargeted = false

    var body: some View {
        NavigationSplitView {
            Sidebar(session: session, add: { isAdding = true })
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 300)
        } detail: {
            ZStack {
                Palette.canvas.ignoresSafeArea()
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
        }
        .toolbarBackground(.hidden, for: .windowToolbar)
        .dropDestination(for: URL.self, action: { urls, _ in
            session.add(urls)
            return true
        }, isTargeted: { isTargeted = $0 })
        .tint(Palette.accent)
        .preferredColorScheme(.dark)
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
}

private struct Welcome: View {
    let add: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Text("OpenRestore").font(.display(40))
            Text("Bring old photos back. Everything stays on this Mac.")
                .font(.system(size: 14)).foregroundStyle(.secondary)
            Button("Choose Photos…", action: add).buttonStyle(Primary()).padding(.top, 10)
            Text("or drop them anywhere in this window").font(.caption).foregroundStyle(.tertiary)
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
        .background(Palette.panel)
        .safeAreaInset(edge: .bottom) {
            Button(action: add) {
                Label("Add Photos", systemImage: "plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(Quiet()).padding(12)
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
                .frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Palette.hairline))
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
            .font(.caption).foregroundStyle(Palette.accent)
        } else if item.activity == .previewing {
            Text("Trying an area…").font(.caption).foregroundStyle(Palette.accent)
        } else if item.after != nil {
            Label("Restored", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(Palette.accent)
        } else {
            Text(item.size).font(.caption).foregroundStyle(.secondary)
        }
    }
}
