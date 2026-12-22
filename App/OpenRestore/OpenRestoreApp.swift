import Restore
import SwiftUI

/// Asks before a quit throws work away. Closing the window doesn't: a restoration goes on behind it.
final class AppDelegate: NSObject, NSApplicationDelegate {
    var session: Session?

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
        let session = Session(engine: Engine(modelsFolder: models),
                              stateFolder: models.deletingLastPathComponent().appending(path: "Folder run"))
        session.isPro = !Purchases.startsFree
        return session
    }()
    @State private var store = ModelStore(folder: models)
    @State private var purchases = Purchases()
    @AppStorage("appearance") private var appearance = Appearance.system

    /// Open filling the visible screen, below the menu bar and above the Dock.
    private func fillScreen() {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "debugSize") != nil { return }
        #endif
        DispatchQueue.main.async {
            guard let window = NSApp.windows.first(where: { $0.isVisible }), let screen = window.screen ?? NSScreen.main else { return }
            window.setFrame(screen.visibleFrame, display: true)
        }
    }

    var body: some Scene {
        Window("OpenRestore", id: "main") {
            ContentView(session: session, store: store, purchases: purchases)
                .frame(minWidth: 960, minHeight: 540)
                .preferredColorScheme(appearance.scheme)
                .onOpenURL { session.add([$0]) }
                .onAppear {
                    delegate.session = session
                    fillScreen()
                }
        }
        .windowStyle(.hiddenTitleBar)

        Settings {
            SettingsView(session: session, purchases: purchases).preferredColorScheme(appearance.scheme)
        }
    }
}
