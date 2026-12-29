import AppKit
import JacketModel
import SwiftUI

/// Demo runs from scripts: no focus, no Dock icon, windows outside the screen, and a crash ends the process with a
/// message instead of the system's dialog.
@MainActor enum Quiet {
    private static var watcher: (any NSObjectProtocol)?

    static func begin() {
        keepSavedFrames()
        for s in [SIGTRAP, SIGILL, SIGABRT, SIGSEGV, SIGBUS, SIGFPE] {
            signal(s) { number in
                // Only calls that are allowed in a signal handler.
                let text: StaticString = "jacket: crashed\n"
                write(2, text.utf8Start, text.utf8CodeUnitCount)
                _exit(128 + number)
            }
        }
        // A window that never comes, or a main thread that hangs.
        signal(SIGALRM) { _ in
            let text: StaticString = "jacket: timed out\n"
            write(2, text.utf8Start, text.utf8CodeUnitCount)
            _exit(3)
        }
        alarm(45)
        NSApp.setActivationPolicy(.accessory)
        watcher = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: nil) { note in
            nonisolated(unsafe) let object = note.object
            MainActor.assumeIsolated { if let w = object as? NSWindow, w.sheetParent == nil {
                if w.frame.minX > -10_000 { w.setFrameOrigin(NSPoint(x: -20_000, y: 200)) }
            } }
        }
    }

    /// The app next opened by a person must not appear where a quiet run put its windows, so nothing about them is saved.
    private static func keepSavedFrames() {
        let name: @convention(block) (AnyObject, NSString) -> Bool = { _, _ in true }
        if let m = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.setFrameAutosaveName(_:))) { method_setImplementation(m, imp_implementationWithBlock(name)) }
        let save: @convention(block) (AnyObject, NSString) -> Void = { _, _ in }
        if let m = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.saveFrame(usingName:))) { method_setImplementation(m, imp_implementationWithBlock(save)) }
    }

    static var mainWindow: NSWindow? { NSApp.windows.first { $0.isVisible && $0.canBecomeMain && $0.styleMask.contains(.resizable) } }

    static func openSettings() -> Bool {
        guard let item = NSApp.mainMenu?.items.first?.submenu?.items.first(where: { $0.keyEquivalent == "," }), let action = item.action else { return false }
        return NSApp.sendAction(action, to: item.target, from: item)
    }

    /// `--check`: opens every page, the inspector and the settings, and quits with 0 if the app lived through it.
    static func check(_ model: AppModel, _ window: WindowState) async {
        func pause() async { try? await Task.sleep(for: .milliseconds(250)) }
        func fail(_ why: String) -> Never { FileHandle.standardError.write(Data("jacket: \(why)\n".utf8)); exit(1) }
        try? await Task.sleep(for: .seconds(1))
        guard let main = mainWindow else { fail("no window") }
        guard let view = main.contentView, view.frame.width >= 860, view.frame.height >= 520 else { fail("the window is empty or too small") }
        // With another iPod only the pages that show it matter; the others are the same as without.
        if CommandLine.arguments.contains("--ipod") {
            for screen in [Screen.changes, .pod] { model.show(screen); await pause() }
            print("ok")
            exit(0)
        }
        for screen in Screen.allCases {
            model.show(screen)
            await pause()
            if screen == .diagnostics, model.diagnostics.report != nil {
                for sheet in ["smart", "voltage", "runTime"] { window.openSheet = sheet; await pause(); window.openSheet = nil; await pause() }
            }
            guard model.isLibraryScreen, let row = model.rows.first else { continue }
            model.selectedRows = [row.children.first?.id ?? row.id]
            window.showsInspector = true
            await pause()
            if screen == .albums { model.showsAlbumsAsGrid.toggle(); await pause() }
            model.showsOnlyChanges = true; await pause(); model.showsOnlyChanges = false
            model.search = "tolliver"; await pause(); model.search = ""
            window.showsInspector = false
        }
        guard openSettings() else { fail("no settings in the menu") }
        try? await Task.sleep(for: .milliseconds(600))
        guard NSApp.windows.filter({ $0.isVisible && $0.frame.height > 150 }).count > 1 else { fail("the settings window didn't open") }
        print("ok")
        exit(0)
    }
}
