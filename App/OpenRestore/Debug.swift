#if DEBUG
import AppKit
import Restore
import SwiftUI
import UniformTypeIdentifiers

/// Lets a developer, or a script, open the app in a given state and take a picture of its window:
///
///     OpenRestore -debugPhoto <file> -debugStage prepare|selecting|area|working|review
///                 -debugFolder <folder> -debugRunning YES, or -debugStart YES -debugModel <id> to really run it
///                 -debugResume YES to show the folder run left unfinished
///                 -debugResult <file> for the restored photo to review, -debugDestination <folder> to show
///                 -debugNoModels YES to look as on a new Mac
///                 -debugFading YES to put faded colours right
///                 -debugKey r to press ⌘R
///                 -debugAlbum <folder> to add its photos too, -debugClick 2,shift-down to click the second row, then press ⇧↓
///                 -debugMenus <name> to write the menus and the window's place
///                 -debugActive YES to bring the window forward for the picture
///                 -debugSnapshot <name> -debugSize 1280x800 -debugZoom 3 -debugModel <id>
///                 -debugFree YES to start without Pro, -debugOffer YES for its screen, -debugPurchase buying|unlocked -appearance dark|light
///
/// The app is sandboxed, so the photo and the picture both live in its own temporary folder
/// (`~/Library/Containers/<id>/Data/tmp`). Debug builds only.
@MainActor
enum Debug {
    static func run(session: Session, zoom: ZoomState, purchases: Purchases) async {
        let defaults = UserDefaults.standard
        guard let photo = defaults.string(forKey: "debugPhoto") else { return }
        await session.add([URL(fileURLWithPath: photo)])
        if let album = defaults.string(forKey: "debugAlbum") {
            let files = try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: album), includingPropertiesForKeys: nil)
            await session.add((files ?? []).sorted { $0.path < $1.path })
        }
        try? await Task.sleep(for: .milliseconds(400))
        if let window = NSApp.windows.first(where: { $0.isVisible }) ?? NSApp.windows.first {
            if let size = defaults.string(forKey: "debugSize")?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
                window.setContentSize(CGSize(width: size[0], height: size[1]))
                window.center()
            }
        }
        if let name = defaults.string(forKey: "debugStage"), let stage = Session.DebugStage(rawValue: name) {
            session.debugShow(stage, result: defaults.string(forKey: "debugResult").map { URL(fileURLWithPath: $0) })
        }
        if let id = defaults.string(forKey: "debugModel"), let model = Model.all.first(where: { $0.id == id }) {
            session.model = model
        }
        if let type = defaults.string(forKey: "debugFormat") { session.exportType = UTType(type) }
        if defaults.bool(forKey: "debugOffer") { purchases.isOffering = true }
        if let step = defaults.string(forKey: "debugPurchase") { purchases.debugShow(step) }
        if defaults.bool(forKey: "debugFading") {
            session.selected?.fixesFading = true
            session.fixesFolderFading = true
            try? await Task.sleep(for: .seconds(2))
        }
        if let folder = defaults.string(forKey: "debugFolder") {
            session.folderRun.choose(URL(fileURLWithPath: folder))
            session.isViewingFolder = true
            if let path = defaults.string(forKey: "debugDestination") { session.folderRun.choose(destination: URL(fileURLWithPath: path)) }
            if defaults.bool(forKey: "debugRunning") { session.folderRun.debugRunning() }
            if defaults.bool(forKey: "debugStart") {
                await session.folderRun.start(session.folderSettings)
                await session.folderRun.finish()
            }
        }
        if defaults.bool(forKey: "debugResume") { session.isViewingFolder = true }
        if let level = defaults.string(forKey: "debugZoom").flatMap(Double.init) {
            try? await Task.sleep(for: .milliseconds(300))
            zoom.set(level)
        }
        if defaults.bool(forKey: "debugActive") { NSApp.activate(ignoringOtherApps: true) }
        try? await Task.sleep(for: .milliseconds(900))
        if let key = defaults.string(forKey: "debugKey"), let window = NSApp.keyWindow,
           let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                        windowNumber: window.windowNumber, context: nil, characters: key,
                                        charactersIgnoringModifiers: key, isARepeat: false,
                                        keyCode: ["o": 31, "r": 15, "e": 14][key] ?? 0) {
            NSApp.sendEvent(event)
            try? await Task.sleep(for: .milliseconds(900))
        }
        for step in defaults.string(forKey: "debugClick")?.split(separator: ",") ?? [] {
            click(String(step))
            try? await Task.sleep(for: .milliseconds(500))
        }
        if let name = defaults.string(forKey: "debugMenus") {
            describe(to: name, extra: "working \(session.isWorking), sheets \(NSApp.windows.filter { $0.isVisible }.count)")
        }
        guard let name = defaults.string(forKey: "debugSnapshot") else { return }
        try? await Task.sleep(for: .milliseconds(1800))
        snapshot(to: name)
        NSApp.terminate(nil)
    }

    /// Clicks a row of the sidebar, by number, or presses an arrow or the Delete key.
    private static func click(_ step: String) {
        guard let window = NSApp.windows.first(where: { $0.isVisible }) else { return }
        if let row = Int(step) {
            let place = NSPoint(x: 120, y: window.frame.height - 72 - 26 - 54 * Double(row - 1))
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    NSApp.sendEvent(event)
                }
            }
        } else {
            let (code, character): (UInt16, Int) = step.hasSuffix("up") ? (126, NSUpArrowFunctionKey)
                : step.hasSuffix("down") ? (125, NSDownArrowFunctionKey) : (51, NSDeleteCharacter)
            let text = String(UnicodeScalar(character)!)
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: step.hasPrefix("shift-") ? [.shift, .function, .numericPad] : [.function, .numericPad],
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                            characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) {
                NSApp.sendEvent(event)
            }
        }
    }

    /// Writes what the File menu can do now, and where the window is.
    private static func describe(to name: String, extra: String) {
        let menus = NSApp.mainMenu?.items.compactMap(\.submenu) ?? []
        menus.forEach { $0.update() }
        var lines = [extra] + menus.flatMap { menu in
            menu.items.filter { !$0.isSeparatorItem }.map { "\(menu.title) > \($0.title) [\($0.keyEquivalent)] \($0.isEnabled ? "on" : "off")" }
        }
        for window in NSApp.windows where window.isVisible {
            lines.append("window \(window.frame), visible screen \(window.screen?.visibleFrame ?? .zero)")
        }
        try? lines.joined(separator: "\n").write(to: URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: name + ".txt"),
                                                 atomically: true, encoding: .utf8)
    }

    private static func snapshot(to name: String) {
        guard let main = NSApp.windows.first(where: { $0.isVisible }) ?? NSApp.windows.first,
              let frame = (main.attachedSheet ?? main).contentView?.superview else { return }
        let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds)!
        frame.cacheDisplay(in: frame.bounds, to: rep)
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: name + ".png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
#endif
