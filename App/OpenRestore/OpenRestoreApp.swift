import Restore
import SwiftUI

@main
struct OpenRestoreApp: App {
    @State private var session = Session(engine: Engine(modelsFolder: URL.applicationSupportDirectory
        .appending(path: "Models", directoryHint: .isDirectory)))

    var body: some Scene {
        Window("OpenRestore", id: "main") {
            ContentView(session: session)
                .frame(minWidth: 800, minHeight: 500)
                .onOpenURL { session.add([$0]) }
        }
    }
}
