import SwiftUI

/// What the menu bar asked of the window, for the window to do.
@MainActor @Observable
final class MenuRequests {
    enum Request { case add, addFolder, restore, export }
    var pending: Request?
}

struct Menus: Commands {
    let requests: MenuRequests
    @Environment(\.openWindow) private var openWindow
    private static let home = URL(string: "https://github.com/leogaudin/openrestore")!

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Photos") { ask(.add) }.keyboardShortcut("o")
            Button("Restore a Folder") { ask(.addFolder) }.keyboardShortcut("o", modifiers: [.command, .shift])
            Divider()
            // Always enabled: SwiftUI doesn't pass a later change on to the menu. The window beeps when it can't.
            Button("Restore") { ask(.restore) }.keyboardShortcut("r")
            Button("Export") { ask(.export) }.keyboardShortcut("e")
        }
        CommandGroup(replacing: .help) {
            Link("OpenRestore on GitHub", destination: Self.home)
            Link("Report a Problem", destination: Self.home.appending(path: "issues"))
        }
    }

    private func ask(_ request: MenuRequests.Request) {
        // The window may have been closed while a folder goes on.
        openWindow(id: "main")
        requests.pending = request
    }
}
