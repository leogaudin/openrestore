import Restore
import SwiftUI

@main
struct OpenRestoreApp: App {
    private static let models = URL.applicationSupportDirectory.appending(path: "Models", directoryHint: .isDirectory)

    @State private var session = Session(engine: Engine(modelsFolder: models))
    @State private var store = ModelStore(folder: models)
    @AppStorage("appearance") private var appearance = Appearance.system

    var body: some Scene {
        Window("OpenRestore", id: "main") {
            ContentView(session: session, store: store)
                .frame(minWidth: 960, minHeight: 540)
                .preferredColorScheme(appearance.scheme)
                .onOpenURL { session.add([$0]) }
        }
        .windowToolbarStyle(.unified(showsTitle: false))

        Settings {
            SettingsView().preferredColorScheme(appearance.scheme)
        }
    }
}
