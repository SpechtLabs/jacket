import AppKit
import JacketModel
import SwiftUI

@main
struct JacketApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    private let model = Launch.shared.model

    var body: some Scene {
        Window("jacket", id: "main") {
            MainView()
                .environment(model)
                .environment(delegate.window)
                .tint(.jacketAccent)
                .task {
                    model.start()
                    if let scene = Launch.shared.scene { await DemoBackend.play(scene, on: model) }
                    #if DEBUG
                    if let c = Launch.shared.capture { await Capture.run(c, model: model, window: delegate.window) }
                    #endif
                }
        }
        .defaultSize(width: 1080, height: 680)
        .windowResizability(.contentMinSize)
        .commands { MenuCommands(model: model, window: delegate.window) }

        Settings { SettingsView().environment(model).environment(delegate.window).tint(.jacketAccent) }
    }
}

/// What the command line asks for: `--demo [scene]` runs on invented music and an invented iPod,
/// `--appearance light|dark` fixes the appearance.
@MainActor final class Launch {
    static let shared = Launch()
    let model: AppModel
    let scene: DemoScene?
    let appearance: NSAppearance?
    /// `--capture file.png` (debug builds, demo only): takes a picture of the window and quits.
    let capture: URL?

    /// Called while the process ends, on the main thread.
    nonisolated static func removeDemoFolder() { MainActor.assumeIsolated { if shared.model.isDemo { try? FileManager.default.removeItem(at: shared.model.home) } } }

    private init() {
        let a = CommandLine.arguments
        func value(_ name: String) -> String? { a.firstIndex(of: name).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
        appearance = switch value("--appearance") { case "dark": NSAppearance(named: .darkAqua); case "light": NSAppearance(named: .aqua); default: nil }
        capture = a.contains("--demo") ? value("--capture").map { URL(filePath: $0) } : nil
        if a.contains("--demo") {
            let scene = value("--demo").flatMap(DemoScene.init) ?? .selection
            self.scene = scene
            model = DemoBackend.model(scene, pace: scene == .done || scene == .stopped ? .milliseconds(5) : .milliseconds(150))
        } else {
            scene = nil
            model = AppModel(backend: LiveBackend(home: AppModel.standardHome), preferences: Preferences(), home: AppModel.standardHome)
        }
    }
}

/// Things that belong to the window rather than to the music.
@MainActor @Observable final class WindowState {
    var isChoosingLibrary = false
    var showsInspector = false
}

extension Color {
    static let jacketAccent = Color(nsColor: NSColor(name: "JacketAccent") { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 1, green: 0x8A / 255, blue: 0x47 / 255, alpha: 1) : NSColor(srgbRed: 0xD9 / 255, green: 0x4F / 255, blue: 0, alpha: 1)
    })
}
