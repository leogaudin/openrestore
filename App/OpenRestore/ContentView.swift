import AppKit
import Pipeline
import Restore
import SwiftUI
import UniformTypeIdentifiers

/// How far the comparison is zoomed in, shared by the top bar's controls and the photo.
@MainActor @Observable
final class ZoomState {
    var level = 1.0
    var offset = CGSize.zero
    /// The photo's size on screen at 100%.
    var photoSize = CGSize.zero

    func set(_ value: Double) {
        level = min(max(value, 1), 10)
        offset = clamped(offset)
    }

    func clamped(_ offset: CGSize) -> CGSize {
        let limit = CGSize(width: photoSize.width * (level - 1) / 2, height: photoSize.height * (level - 1) / 2)
        return CGSize(width: min(max(offset.width, -limit.width), limit.width),
                      height: min(max(offset.height, -limit.height), limit.height))
    }

    func reset() {
        level = 1
        offset = .zero
    }
}

struct ContentView: View {
    @Bindable var session: Session
    @Bindable var store: ModelStore
    @Bindable var purchases: Purchases
    let requests: MenuRequests
    @State private var isAdding = false
    @State private var isTargeted = false
    @State private var showsSidebar = true
    @State private var showsInspector = true
    @State private var zoom = ZoomState()
    @AppStorage("skipLongRestoreWarning") private var skipsWarning = false

    private var showsFolder: Bool { session.isViewingFolder && session.folderRun.isShown }
    /// A folder's options can be changed until it starts; a started run keeps the ones it was given.
    private var hasOptions: Bool { showsFolder ? session.folderRun.plan != nil : session.selected != nil }
    private var inspectorVisible: Bool { showsInspector && hasOptions }

    var body: some View {
        HStack(spacing: 0) {
            if showsSidebar {
                Sidebar(session: session, add: { isAdding = true }, addFolder: chooseFolder)
                    .frame(width: 232)
                    .transition(.move(edge: .leading))
                Rectangle().fill(Palette.hairline).frame(width: 1)
            }
            VStack(spacing: 0) {
                TopBar(session: session, store: store, zoom: zoom, showsSidebar: $showsSidebar, showsInspector: $showsInspector,
                       restore: requestRestore, export: export, resumeFolder: resumeFolder)
                Rectangle().fill(Palette.hairline).frame(height: 1)
                ZStack {
                    Canvas()
                    if showsFolder {
                        FolderView(session: session, run: session.folderRun)
                    } else if let item = session.selected {
                        Stage(session: session, store: store, item: item, zoom: zoom)
                            .id(item.id)
                            .transition(.opacity)
                    } else {
                        Welcome(add: { isAdding = true }, addFolder: chooseFolder)
                    }
                    if isTargeted {
                        RoundedRectangle(cornerRadius: Palette.radius)
                            .stroke(Palette.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                            .padding(14).allowsHitTesting(false)
                    }
                }
            }
            if inspectorVisible {
                Rectangle().fill(Palette.hairline).frame(width: 1)
                Inspector(session: session, store: store, offerPro: { purchases.isOffering = true })
                    .frame(width: 292)
                    .transition(.move(edge: .trailing))
            }
        }
        .background(Palette.canvas)
        .ignoresSafeArea()
        .animation(.smooth(duration: 0.25), value: showsSidebar)
        .animation(.smooth(duration: 0.25), value: inspectorVisible)
        .tint(Palette.accent)
        .dropDestination(for: URL.self, action: { urls, _ in
            open(urls)
            return true
        }, isTargeted: { isTargeted = $0 })
        .fileImporter(isPresented: $isAdding, allowedContentTypes: [.image], allowsMultipleSelection: true) {
            guard case .success(let urls) = $0 else { return }
            open(urls)
        }
        .alert(session.message ?? "", isPresented: Binding(
            get: { session.message != nil }, set: { if !$0 { session.message = nil } })) {}
        .alert(store.message ?? "", isPresented: Binding(
            get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {}
        .alert(session.folderRun.message ?? "", isPresented: Binding(
            get: { session.folderRun.message != nil }, set: { if !$0 { session.folderRun.message = nil } })) {}
        .onChange(of: requests.pending, initial: true) { answer($1) }
        .sheet(isPresented: $purchases.isOffering) { ProSheet(purchases: purchases) }
        .task { await purchases.start { session.isPro = $0 } }
        // A folder left unfinished comes back, waiting to be resumed.
        .task {
            await session.folderRun.restoreSaved()
            if session.folderRun.isShown { session.isViewingFolder = true }
        }
        #if DEBUG
        .task { await Debug.run(session: session, zoom: zoom, purchases: purchases) }
        #endif
    }

    private func answer(_ request: MenuRequests.Request?) {
        guard let request else { return }
        requests.pending = nil
        let item = showsFolder ? nil : session.selected
        switch request {
        case .add: isAdding = true
        case .addFolder: chooseFolder()
        case .restore where item?.phase == .prepare && !session.isWorking && store.installed.contains(session.model.id):
            requestRestore()
        case .export where item?.phase == .review: export()
        case .restore, .export: NSSound.beep()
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
        alert.messageText = String(localized: "This will take \(Inspector.duration(seconds))")
        alert.informativeText = String(localized: "A big photo takes a while with \(session.model.name). Trying one area first takes about a minute and shows what the options will do.")
        alert.addButton(withTitle: String(localized: "Try an Area First"))
        alert.addButton(withTitle: String(localized: "Restore Anyway"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = String(localized: "Don't ask again")
        let response = alert.runModal()
        if alert.suppressionButton?.state == .on { skipsWarning = true }
        switch response {
        case .alertFirstButtonReturn: item.selection = nil; item.isChoosingArea = true
        case .alertSecondButtonReturn: session.restoreSelected()
        default: break
        }
    }

    /// Photos chosen or dropped; a folder dropped is restored as one.
    private func open(_ urls: [URL]) {
        urls.forEach { _ = $0.startAccessingSecurityScopedResource() }
        if let folder = urls.first(where: \.hasDirectoryPath) { plan(folder) }
        let photos = urls.filter { !$0.hasDirectoryPath }
        if !photos.isEmpty { Task { await session.add(photos) } }
    }

    private func plan(_ folder: URL) {
        guard session.isPro else { return purchases.isOffering = true }
        if !session.folderRun.isRunning { session.folderRun.choose(folder) }
        if session.folderRun.isShown { session.isViewingFolder = true }
    }

    private func resumeFolder() {
        guard session.isPro else { return purchases.isOffering = true }
        session.folderRun.resume()
    }

    private func chooseFolder() {
        guard session.isPro else { return purchases.isOffering = true }
        guard !session.folderRun.isRunning else {
            session.isViewingFolder = true
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = String(localized: "Choose")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        plan(url)
    }

    private func export() {
        guard let item = session.selected else { return }
        let type = session.exportType ?? item.originalType
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = item.exportName(as: type)
        panel.directoryURL = item.url.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url { session.export(item, to: url) }
    }
}

// MARK: - Top bar

/// A small square button with just a symbol.
struct IconButton: View {
    let symbol: String
    let help: LocalizedStringResource
    var isOn = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .regular))
                .frame(width: 32, height: 32)
                .foregroundStyle(isOn ? Palette.accent : Color.primary.opacity(0.85))
                .background(Color.primary.opacity(hovering ? 0.08 : (isOn ? 0.06 : 0)), in: .rect(cornerRadius: Palette.radius))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(Text(help))
        .accessibilityLabel(Text(help))
    }
}

private struct TopBar: View {
    @Bindable var session: Session
    let store: ModelStore
    let zoom: ZoomState
    @Binding var showsSidebar: Bool
    @Binding var showsInspector: Bool
    let restore: () -> Void
    let export: () -> Void
    let resumeFolder: () -> Void

    private var installed: Bool { store.installed.contains(session.model.id) }

    var body: some View {
        HStack(spacing: 14) {
            // The window's own buttons float over the top left while the sidebar is hidden.
            if !showsSidebar { Color.clear.frame(width: 70, height: 1) }
            IconButton(symbol: "sidebar.left", help: "Show or hide the photos") { showsSidebar.toggle() }
            if showsFolder {
                Text("FOLDER").font(.mono(11, .medium)).tracking(0.9)
            } else if let item = session.selected {
                Steps(current: item.phase.rawValue)
            }
            Spacer(minLength: 0)
            if showsFolder || session.selected != nil {
                if showsFolder { folderActions } else if let item = session.selected { actions(item) }
                if !showsFolder || session.folderRun.plan != nil {
                    IconButton(symbol: "sidebar.right", help: "Show or hide the options") { showsInspector.toggle() }
                }
            }
        }
        .padding(.horizontal, 12).frame(height: 48)
        .background(Palette.panel)
        .gesture(WindowDragGesture())
    }

    private var showsFolder: Bool { session.isViewingFolder && session.folderRun.isShown }

    private var folderActions: some View {
        let run = session.folderRun
        return HStack(spacing: 8) {
            if run.isRunning {
                Button("Stop", action: run.stop).buttonStyle(Secondary()).disabled(run.isStopping)
            } else {
                if let plan = run.plan {
                    if installed {
                        Button(plan.photos.count == 1 ? "Restore 1 Photo" : "Restore \(plan.photos.count) Photos") {
                            let settings = session.folderSettings
                            Task { await run.start(settings) }
                        }
                        .buttonStyle(Primary()).disabled(session.isWorking).keyboardShortcut(.defaultAction)
                    } else {
                        restoreButton
                    }
                } else {
                    if let folder = run.destination {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                            .buttonStyle(Secondary())
                    }
                    if run.waiting > 0 || run.failed > 0 {
                        Button(run.waiting > 0 ? "Resume" : "Try Again", action: resumeFolder)
                            .buttonStyle(Primary()).disabled(session.isWorking)
                    }
                }
            }
        }
        .fixedSize()
    }

    private var canZoom: Bool { session.selected.map { $0.phase == .review || ($0.showsPreview && $0.preview != nil) } ?? false }

    @ViewBuilder private func actions(_ item: Item) -> some View {
        HStack(spacing: 8) {
            if canZoom {
                HStack(spacing: 0) {
                    IconButton(symbol: "minus", help: "Zoom out") { withAnimation(.snappy) { zoom.set(zoom.level / 1.5) } }
                        .keyboardShortcut("-", modifiers: .command)
                    Button { withAnimation(.snappy) { zoom.reset() } } label: {
                        Text(zoom.level, format: .percent.precision(.fractionLength(0))).font(.mono(12)).frame(width: 48)
                    }
                    .buttonStyle(.plain).help("Fit the photo").keyboardShortcut("0", modifiers: .command)
                    IconButton(symbol: "plus", help: "Zoom in") { withAnimation(.snappy) { zoom.set(zoom.level * 1.5) } }
                        .keyboardShortcut("=", modifiers: .command)
                }
                .padding(.trailing, 6)
            }
            switch item.phase {
            case .prepare:
                if !item.showsPreview {
                    Toggle(isOn: Binding(get: { item.isChoosingArea }, set: {
                        item.isChoosingArea = $0
                        item.selection = nil
                    })) {
                        HStack(spacing: 6) { Image(systemName: "crop"); Text("Area") }
                    }
                    .toggleStyle(ToolToggle()).disabled(!installed)
                    .help("Restore just one area first, to judge the options")
                }
                restoreButton
            case .working:
                EmptyView()
            case .review:
                Button("Restore Again") { item.isAdjusting = true }.buttonStyle(Secondary())
                Button("Export", action: export).buttonStyle(Primary())
            }
        }
        .fixedSize()
    }

    @ViewBuilder private var restoreButton: some View {
        if installed {
            Button("Restore", action: restore).buttonStyle(Primary()).keyboardShortcut(.defaultAction)
                .disabled(session.folderRun.isRunning)
        } else if let progress = store.progress[session.model.id] {
            HStack(spacing: 8) {
                ProgressView(value: progress).frame(width: 90)
                Button("Cancel") { store.cancel(session.model) }.buttonStyle(Secondary())
            }
        } else {
            Button("Download") { store.install(session.model) }.buttonStyle(Primary())
                .help("Download \(session.model.name), \(session.model.bytes.formatted(.byteCount(style: .file)))")
        }
    }
}

// MARK: - Welcome

private struct Welcome: View {
    let add: () -> Void
    let addFolder: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                ForEach(0..<3) { index in
                    RoundedRectangle(cornerRadius: 5)
                        .fill(LinearGradient(colors: [Color.primary.opacity(0.16 + 0.06 * Double(index)),
                                                      Color.primary.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Palette.hairline))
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
            HStack(spacing: 8) {
                Button("Choose Photos", action: add).buttonStyle(Primary())
                Button("Restore a Folder", action: addFolder).buttonStyle(Secondary())
            }
            .padding(.top, 6)
            Text("OR DROP THEM ANYWHERE IN THIS WINDOW").font(.mono(10)).tracking(0.8).foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @Bindable var session: Session
    let add: () -> Void
    let addFolder: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Room for the window's own buttons.
            Color.clear.frame(height: 48).gesture(WindowDragGesture())
            HStack {
                Text("PHOTOS").font(.mono(10.5, .medium)).tracking(0.9).foregroundStyle(.secondary)
                Spacer()
                Text("\(session.items.count)").font(.mono(10.5)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16).padding(.bottom, 8)
            ScrollView {
                VStack(spacing: 2) {
                    let chosen = Set(session.chosenRows)
                    if session.folderRun.isShown {
                        entry(.folder, chosen: chosen) { FolderLabel(run: session.folderRun, isShown: $0) }
                    }
                    ForEach(session.items) { item in
                        entry(.photo(item.id), chosen: chosen) { PhotoLabel(item: item, isShown: $0) }
                    }
                }
                .padding(.horizontal, 8)
            }
            .overlay {
                if session.items.isEmpty && !session.folderRun.isShown { Text("No photos yet").font(.caption).foregroundStyle(.tertiary).lineLimit(1).fixedSize() }
            }
            VStack(spacing: 8) {
                Button(action: add) {
                    Label("Add Photos", systemImage: "plus").frame(maxWidth: .infinity)
                }
                Button(action: addFolder) {
                    Label("Restore a Folder", systemImage: "folder").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(Secondary()).padding(12)
        }
        .background(Palette.panel)
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onDeleteCommand { remove(session.chosenRows) }
        .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
            session.move(press.key == .upArrow ? -1 : 1, extending: press.modifiers.contains(.shift))
            return .handled
        }
    }

    /// A folder and a photo look and act the same here.
    private func entry(_ row: Session.Row, chosen: Set<Session.Row>,
                       @ViewBuilder label: (_ isShown: Bool) -> some View) -> some View {
        let isShown = session.shownRow == row, isChosen = chosen.contains(row)
        return label(isShown)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
            .background(isChosen ? Color.primary.opacity(0.09) : .clear, in: .rect(cornerRadius: Palette.radius))
            .overlay(alignment: .leading) {
                if isShown { Capsule().fill(Palette.accent).frame(width: 2, height: 22).offset(x: -3) }
            }
            .contentShape(.rect)
            .onTapGesture {
                isFocused = true
                let keys = NSEvent.modifierFlags
                session.choose(row, keys.contains(.shift) ? .range : keys.contains(.command) ? .toggle : .only)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { session.choose(row) }
            .contextMenu {
                // On one of several rows chosen, the menu is about them all.
                let rows = isChosen ? session.chosenRows : [row]
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(rows.compactMap(file)) }
                Divider()
                Button("Remove from List") { remove(rows) }
            }
    }

    private func file(_ row: Session.Row) -> URL? {
        switch row {
        case .folder: session.folderRun.plan?.source ?? session.folderRun.destination
        case .photo(let id): session.items.first { $0.id == id }?.url
        }
    }

    /// A folder part way through can't be picked up again once it is gone, so that is asked first.
    private func remove(_ rows: [Session.Row]) {
        let run = session.folderRun
        if rows.contains(.folder), run.waiting > 0 {
            let alert = NSAlert()
            alert.messageText = String(localized: "Remove \(run.name) before it's finished?")
            alert.informativeText = String(localized: "The photos already restored stay where they are. The others won't be restored.")
            alert.addButton(withTitle: String(localized: "Remove from List"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        Task { await session.remove(rows) }
    }
}

private struct FolderLabel: View {
    let run: FolderRun
    let isShown: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "folder").font(.system(size: 17)).frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(run.name).font(.system(size: 13, weight: isShown ? .medium : .regular)).lineLimit(1).truncationMode(.middle)
                Text(run.plan.map { FolderView.photos($0.photos.count) } ?? String(localized: "\(run.done) of \(run.jobs.count) restored"))
                    .font(.mono(11)).foregroundStyle(.secondary)
            }
        }
    }
}

private struct PhotoLabel: View {
    let item: Item
    let isShown: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(decorative: item.before, scale: 1).resizable().scaledToFill()
                .frame(width: 40, height: 40).clipShape(.rect(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Palette.hairline))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.system(size: 13, weight: isShown ? .medium : .regular)).lineLimit(1).truncationMode(.middle)
                status
            }
        }
    }

    @ViewBuilder private var status: some View {
        if let progress = item.progress, item.activity == .restoring {
            HStack(spacing: 6) {
                ProgressView(value: progress).progressViewStyle(.linear).frame(width: 64)
                Text(progress, format: .percent.precision(.fractionLength(0)))
            }
            .font(.mono(11)).foregroundStyle(.secondary)
        } else if item.activity == .previewing {
            Text("Trying an area").font(.mono(11)).foregroundStyle(.secondary)
        } else if item.after != nil {
            Label("Restored", systemImage: "checkmark").font(.mono(11)).foregroundStyle(.secondary)
        } else {
            Text(item.size).font(.mono(11)).foregroundStyle(.secondary)
        }
    }
}
