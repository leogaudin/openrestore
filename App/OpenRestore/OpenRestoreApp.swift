import Restore
import SwiftUI

@main
struct OpenRestoreApp: App {
    private static let models = URL.applicationSupportDirectory.appending(path: "Models", directoryHint: .isDirectory)

    @State private var session = Session(engine: Engine(modelsFolder: models),
                                         stateFolder: models.deletingLastPathComponent().appending(path: "Folder run"))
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
                    if Purchases.startsFree { session.isPro = false }
                    fillScreen()
                }
        }
        .windowStyle(.hiddenTitleBar)

        Settings {
            SettingsView(session: session, purchases: purchases).preferredColorScheme(appearance.scheme)
        }
    }
}
