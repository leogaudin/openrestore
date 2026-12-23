import Restore
import SwiftUI

/// Asks before a quit throws work away. Closing the window doesn't: a restoration goes on behind it.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var session: Session?
    /// The frame the window was given to fill the screen, until the person changes it.
    private var filled: NSRect?

    /// Fills the visible screen, below the menu bar and above the Dock. macOS can leave the Dock out of that for a
    /// while and correct it later, so a window still where it was put follows.
    func fillScreen() {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "debugSize") != nil { return }
        #endif
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }),
              let screen = window.screen ?? NSScreen.main else { return }
        window.setFrame(screen.visibleFrame, display: true)
        filled = window.frame
    }

    private func refill() {
        guard let filled, let window = NSApp.windows.first(where: { $0.isVisible && $0.frame == filled }),
              let screen = window.screen, screen.visibleFrame != filled else { return }
        window.setFrame(screen.visibleFrame, display: true, animate: true)
        self.filled = window.frame
    }

    func applicationDidBecomeActive(_ notification: Notification) { refill() }
    func applicationDidResignActive(_ notification: Notification) { refill() }
    func applicationDidChangeScreenParameters(_ notification: Notification) { refill() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        session?.isWorking != true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let session, session.isWorking else { return .terminateNow }
        #if DEBUG
        if UserDefaults.standard.string(forKey: "debugSnapshot") != nil { return .terminateNow }
        #endif
        let alert = NSAlert()
        alert.messageText = String(localized: "Quit while restoring?")
        alert.informativeText = session.folderRun.isRunning
            ? String(localized: "Restoring stops when OpenRestore quits. Finished photos are saved, and you can resume the rest next time you open the app.")
            : String(localized: "Restoring stops when OpenRestore quits, and this photo would have to start again.")
        alert.addButton(withTitle: String(localized: "Keep Restoring"))
        alert.addButton(withTitle: String(localized: "Quit"))
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }
}

@main
struct OpenRestoreApp: App {
    private static let models = URL.applicationSupportDirectory.appending(path: "Models", directoryHint: .isDirectory)

    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var session = {
        var stateFolder = models.deletingLastPathComponent().appending(path: "Folder run")
        #if DEBUG
        // The harness shares the app's container: it must not touch a run someone left there.
        if UserDefaults.standard.string(forKey: "debugPhoto") != nil { stateFolder = .temporaryDirectory.appending(path: "Debug run") }
        #endif
        let session = Session(engine: Engine(modelsFolder: models), stateFolder: stateFolder)
        session.isPro = !Purchases.startsFree
        return session
    }()
    @State private var store = {
        #if DEBUG
        // As on a Mac where the app was never opened.
        if UserDefaults.standard.bool(forKey: "debugNoModels") {
            return ModelStore(folder: .temporaryDirectory.appending(path: "No models"))
        }
        #endif
        return ModelStore(folder: models)
    }()
    @State private var purchases = Purchases()
    @State private var requests = MenuRequests()
    @AppStorage("appearance") private var appearance = Appearance.system

    var body: some Scene {
        Window("OpenRestore", id: "main") {
            ContentView(session: session, store: store, purchases: purchases, requests: requests)
                .frame(minWidth: 960, minHeight: 540)
                .preferredColorScheme(appearance.scheme)
                .onOpenURL { url in
                    _ = url.startAccessingSecurityScopedResource()
                    Task { await session.add([url]) }
                }
                .onAppear {
                    delegate.session = session
                    DispatchQueue.main.async { delegate.fillScreen() }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .commands { Menus(requests: requests) }

        Settings {
            SettingsView(session: session, purchases: purchases).preferredColorScheme(appearance.scheme)
        }
    }
}
