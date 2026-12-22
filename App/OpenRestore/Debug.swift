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
        session.add([URL(fileURLWithPath: photo)])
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
        guard let name = defaults.string(forKey: "debugSnapshot") else { return }
        if defaults.bool(forKey: "debugActive") { NSApp.activate(ignoringOtherApps: true) }
        try? await Task.sleep(for: .milliseconds(1800))
        snapshot(to: name)
        NSApp.terminate(nil)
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
