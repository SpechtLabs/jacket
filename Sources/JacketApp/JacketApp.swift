import AppKit
import JacketModel
import PodDevice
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
                #if DEBUG
                .transformEnvironment(\._colorSchemeContrast) { if CommandLine.arguments.contains("--more-contrast") { $0 = .increased } }
                #endif
                .task {
                    model.start()
                    if !Launch.shared.isCheck, Launch.shared.capture == nil { await delegate.bringWindowOnScreen() }
                    if let scene = Launch.shared.scene { await DemoBackend.play(scene, on: model) }
                    if [.connect, .signIn].contains(Launch.shared.scene) {
                        let c = model.connection()
                        delegate.window.connection = c
                        if Launch.shared.scene == .signIn { c.address = "https://private.example.org"; c.user = "marlow"; _ = await c.connect() }
                        delegate.window.isConnecting = true
                    }
                    if Launch.shared.isCheck { await Quiet.check(model, delegate.window) }
                    #if DEBUG
                    if let c = Launch.shared.capture { await Capture.run(c, model: model, window: delegate.window) }
                    #endif
                }
        }
        .defaultSize(width: 1120, height: 720)
        .windowResizability(.contentMinSize)
        .commands { MenuCommands(model: model, window: delegate.window) }

        Settings { SettingsView().environment(model).environment(delegate.window).tint(.jacketAccent) }
    }
}

/// What the command line asks for: `--demo [scene]` runs on invented music and an invented iPod,
/// `--ipod "nano4 blue"` makes that one another model, `--appearance light|dark` fixes the appearance.
@MainActor final class Launch {
    static let shared = Launch()
    let model: AppModel
    let scene: DemoScene?
    let appearance: NSAppearance?
    /// `--check` (demo only): opens every page and quits, with 0 if all went well.
    let isCheck: Bool
    /// `--capture file.png` (debug builds, demo only): takes a picture of the window and quits.
    let capture: URL?

    /// Called while the process ends, on the main thread.
    nonisolated static func removeDemoFolder() { MainActor.assumeIsolated { if shared.model.isDemo { try? FileManager.default.removeItem(at: shared.model.home) } } }

    private init() {
        // Otherwise AppKit takes a leftover argument for a document to open, and then shows no window.
        UserDefaults.standard.register(defaults: ["NSTreatUnknownArgumentsAsOpen": "NO"])
        let a = CommandLine.arguments
        if a.contains("--scenes") { print(DemoScene.allCases.map(\.rawValue).joined(separator: "\n")); exit(0) }
        if a.contains("--ipods") { print(PodModel.Generation.allCases.filter { $0.candidates == [$0] }.map(\.rawValue).joined(separator: "\n")); exit(0) }
        func value(_ name: String) -> String? { a.firstIndex(of: name).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
        appearance = switch value("--appearance") { case "dark": NSAppearance(named: .darkAqua); case "light": NSAppearance(named: .aqua); default: nil }
        isCheck = a.contains("--demo") && a.contains("--check")
        capture = a.contains("--demo") ? value("--capture").map { URL(filePath: $0) } : nil
        if a.contains("--demo") {
            let scene = value("--demo").flatMap(DemoScene.init) ?? .selection
            self.scene = scene
            let pod = value("--ipod").flatMap(PodModel.init(description:))
            if a.contains("--ipod"), pod == nil { FileHandle.standardError.write(Data("jacket: there was no such iPod\n".utf8)); exit(2) }
            model = DemoBackend.model(scene, showing: pod, pace: scene == .done || scene == .stopped ? .milliseconds(5) : .milliseconds(capture == nil ? 150 : 700))
        } else {
            scene = nil
            LiveBackend.leaveNoAccessDates()
            model = AppModel(backend: LiveBackend(home: AppModel.standardHome), preferences: Preferences(), home: AppModel.standardHome)
        }
    }
}

/// Things that belong to the window rather than to the music.
@MainActor @Observable final class WindowState {
    var isChoosingLibrary = false
    var isConnecting = false
    /// For pictures: the sheet with something in it already.
    var connection: ServerConnection?
    var showsInspector = false
    /// For pictures: which sheet of the diagnostics to open.
    var openSheet: String?
    /// For pictures: the section of the diagnostics to scroll to.
    var scrollTarget: String?
}
