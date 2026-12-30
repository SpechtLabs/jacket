import AppKit
import JacketModel
import PodDevice
import SwiftUI

struct MenuCommands: Commands {
    @Bindable var model: AppModel
    @Bindable var window: WindowState
    private var undo: UndoManager? { NSApp.keyWindow?.undoManager }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Choose Library Folder\u{2026}") { window.isChoosingLibrary = true }.keyboardShortcut("o", modifiers: [.command, .shift]).disabled(model.isSyncing)
            Button("Connect to Navidrome\u{2026}") { window.isConnecting = true }.disabled(model.isSyncing)
            Button("Rescan Library") { model.rescan() }.keyboardShortcut("r").disabled(model.isSyncing || !model.hasLibrary)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Select Everything") { model.setAll(true, undo: undo) }.disabled(!model.canChangeTicks || model.library == nil)
            Button("Select Nothing") { model.setAll(false, undo: undo) }.disabled(!model.canChangeTicks || model.library == nil)
        }
        CommandGroup(before: .sidebar) {
            Button("iPod") { model.show(.pod) }.keyboardShortcut("1")
            Button("Selection") { model.show(.selection) }.keyboardShortcut("2")
            Button("Changes") { model.show(.changes) }.keyboardShortcut("3")
            Button("Past Syncs") { model.show(.pastSyncs) }.keyboardShortcut("4")
            Button("Albums") { model.show(.albums) }.keyboardShortcut("5")
            Button("Diagnostics") { model.show(.diagnostics) }.keyboardShortcut("6")
            Button("Playlists") { model.show(.playlists) }.keyboardShortcut("7").disabled(!model.usesServer)
            Divider()
            Button(window.showsInspector ? "Hide Inspector" : "Show Inspector") { window.showsInspector.toggle() }.keyboardShortcut("i", modifiers: [.command, .option]).disabled(!model.isLibraryScreen)
            Toggle("Albums as Covers", isOn: $model.showsAlbumsAsGrid)
            Toggle("Show Only Changes", isOn: $model.showsOnlyChanges).keyboardShortcut("c", modifiers: [.command, .option])
            Toggle("Show Only Ticked", isOn: $model.showsOnlyTicked).keyboardShortcut("t", modifiers: [.command, .option])
            Divider()
        }
        CommandMenu("iPod") {
            Button(model.syncButton.role == .sync && model.syncButton.isEnabled ? model.syncButton.title : "Sync") { model.sync() }.keyboardShortcut("s", modifiers: [.command, .option]).disabled(!model.syncButton.isEnabled || model.syncButton.role != .sync)
            Button("Stop After This Track") { model.stop() }.keyboardShortcut(".").disabled(!model.isSyncing || model.running?.isStopping == true)
            Divider()
            Button("Eject") { model.eject() }.keyboardShortcut("e").disabled(!model.canEject)
            Button("Show iPod in Finder") { Actions.showPod(model) }.disabled(model.connectedPod == nil)
            FinishMenu(model: model)
            Divider()
            Button("Show Diagnostics") { model.show(.diagnostics) }.disabled(model.connectedPod == nil)
            Button("Quick Disk Test") { model.show(.diagnostics); model.testDisk(.quick) }.disabled(!model.canTest || !model.diagnostics.hasMusic)
            Divider()
            Button("Forget This iPod\u{2026}") { model.askToForget() }.disabled(!model.canForget)
        }
    }
}

/// Lets the person say which colour their iPod has, if it can't be told.
struct FinishMenu: View {
    let model: AppModel
    var title = "Colour of This iPod"
    var body: some View {
        let all = model.finishChoices
        Menu(title) {
            ForEach(all, id: \.self) { f in
                Toggle(Wording.finish(f, among: all), isOn: Binding { model.isDrawn(in: f) } set: { on in if on { model.choose(finish: f) } })
            }
        }.disabled(all.isEmpty)
    }
}

/// Actions that need AppKit.
@MainActor enum Actions {
    static func showPod(_ model: AppModel) { if let v = model.connectedPod?.volume { NSWorkspace.shared.open(v) } }
    static func show(_ path: String, _ model: AppModel) {
        guard let root = model.library?.root else { return }
        if model.usesServer {
            if let album = model.catalog.album((path as NSString).deletingLastPathComponent), let page = model.page(of: album) { NSWorkspace.shared.open(page) }
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([root.appending(path: path)])
    }
    static func showLabel(_ model: AppModel) -> String { model.usesServer ? "Show in Navidrome" : "Show in Finder" }
    static func perform(_ action: NoteAction, _ model: AppModel, _ window: WindowState) {
        guard !model.perform(action) else { return }
        switch action {
        case .chooseLibrary: window.isChoosingLibrary = true
        case .connectServer: window.isConnecting = true
        case .showPodInFinder, .openFinder: showPod(model)
        default: break
        }
    }
}
