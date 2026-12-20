import Restore
import SwiftUI

@main
struct OpenRestoreApp: App {
    private static let models = URL.applicationSupportDirectory.appending(path: "Models", directoryHint: .isDirectory)

    @State private var session = Session(engine: Engine(modelsFolder: models))
    @State private var store = ModelStore(folder: models)

    var body: some Scene {
        Window("OpenRestore", id: "main") {
            ContentView(session: session, store: store)
                .frame(minWidth: 960, minHeight: 500)
                .onOpenURL { session.add([$0]) }
        }
        .windowToolbarStyle(.unified(showsTitle: false))
    }
}
