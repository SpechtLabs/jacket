import AppKit
import JacketModel
import SwiftUI

/// Demo runs from scripts: no focus, no Dock icon, windows outside the screen, and a crash ends the process with a
/// message and the call stack instead of the system's dialog.
@MainActor enum Quiet {
    private static var watcher: (any NSObjectProtocol)?

    static func begin() {
        keepSavedFrames()
        for s in [SIGTRAP, SIGILL, SIGABRT, SIGSEGV, SIGBUS, SIGFPE] {
            signal(s) { number in
                // Only calls that are allowed in a signal handler.
                let text: StaticString = "jacket: crashed\n"
                write(2, text.utf8Start, text.utf8CodeUnitCount)
                withUnsafeTemporaryAllocation(of: UnsafeMutableRawPointer?.self, capacity: 60) { frames in
                    backtrace_symbols_fd(frames.baseAddress!, backtrace(frames.baseAddress!, 60), 2)
                }
                _exit(128 + number)
            }
        }
        // What AppKit complains about, before the signal arrives.
        NSSetUncaughtExceptionHandler { e in
            FileHandle.standardError.write(Data("jacket: \(e.name.rawValue): \(e.reason ?? "")\n\(e.callStackSymbols.prefix(40).joined(separator: "\n"))\n".utf8))
        }
        // A window that never comes, or a main thread that hangs.
        signal(SIGALRM) { _ in
            let text: StaticString = "jacket: timed out\n"
            write(2, text.utf8Start, text.utf8CodeUnitCount)
            _exit(3)
        }
        alarm(CommandLine.arguments.contains("--stress") ? 170 : 90)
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
        // `--stress <rounds>`: over and over, with pauses of any length, to find what depends on timing.
        let a = CommandLine.arguments, rounds = a.firstIndex(of: "--stress").flatMap { Int(a.dropFirst($0 + 1).first ?? "") } ?? 1
        func pause() async { try? await Task.sleep(for: .milliseconds(rounds > 1 ? Int.random(in: 0...120) : 250)) }
        func fail(_ why: String) -> Never { FileHandle.standardError.write(Data("jacket: \(why)\n".utf8)); exit(1) }
        try? await Task.sleep(for: .seconds(1))
        guard let main = mainWindow else { fail("no window") }
        guard let view = main.contentView, view.frame.width >= 860, view.frame.height >= 520 else { fail("the window is empty or too small") }
        // With another iPod only the pages that show it matter; the others are the same as without.
        if a.contains("--ipod") {
            for _ in 0..<rounds { for screen in [Screen.changes, .diagnostics, .pod] { model.show(screen); await pause() } }
            print("ok")
            exit(0)
        }
        for _ in 0..<rounds {
            for screen in Screen.allCases where screen != .playlists || model.usesServer {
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
        }
        // Every page can be reached from the sidebar and is marked there.
        if model.library != nil {
            func sidebar(in view: NSView) -> NSTableView? { (view as? NSTableView).flatMap { $0.style == .sourceList || $0.effectiveStyle == .sourceList ? $0 : nil } ?? view.subviews.lazy.compactMap(sidebar).first }
            guard let list = sidebar(in: view) else { fail("there's no sidebar") }
            func until(_ done: () -> Bool) async { for _ in 0..<30 where !done() { try? await Task.sleep(for: .milliseconds(100)) } }
            var rows: [Int: Screen] = [:]
            for screen in Screen.allCases where screen != .playlists || model.usesServer {
                let before = list.selectedRow, isThere = model.screen == screen
                model.show(screen)
                await until { isThere || list.selectedRow != before }
                try? await Task.sleep(for: .milliseconds(100))
                guard list.selectedRow >= 0, rows.updateValue(screen, forKey: list.selectedRow) == nil else { fail("the sidebar doesn't mark \(screen)") }
            }
            for (row, screen) in rows.sorted(by: { $0.key < $1.key }) {
                list.selectRowIndexes([row], byExtendingSelection: false)
                await until { model.screen == screen }
                guard model.screen == screen else { fail("the sidebar doesn't lead to \(screen)") }
            }
        }
        // Opening the inspector makes a new table with fewer columns. The keyboard has to stay with it.
        if model.library != nil {
            model.show(.artists); await pause(); await pause()
            func table(in view: NSView) -> NSOutlineView? { view as? NSOutlineView ?? view.subviews.lazy.compactMap(table).first }
            for _ in 0..<rounds {
                // The inspector may still be closing, which makes a new table as well.
                var settled = table(in: view), quiet = 0
                while quiet < 10 {
                    try? await Task.sleep(for: .milliseconds(100))
                    let now = table(in: view)
                    quiet = now === settled ? quiet + 1 : 0
                    settled = now
                }
                if let first = settled, let row = model.rows.first {
                    main.makeFirstResponder(first); try? await Task.sleep(for: .milliseconds(500))
                    let before = main.firstResponder === first, columns = first.numberOfColumns
                    model.selectedRows = [row.children.first?.id ?? row.id]; window.showsInspector = true
                    for _ in 0..<50 where table(in: view) === first || main.firstResponder !== table(in: view) { try? await Task.sleep(for: .milliseconds(100)) }
                    guard let now = table(in: view), main.firstResponder === now else { fail("the song table lost the keyboard when the inspector opened (had it: \(before), new table: \(table(in: view) !== first), has it now: \(main.firstResponder.map { "\(type(of: $0))" } ?? "nobody"))") }
                    guard first !== now || now.numberOfColumns == columns else { fail("the song table changed its columns in place") }
                }
                window.showsInspector = false
            }
        }
        guard openSettings() else { fail("no settings in the menu") }
        try? await Task.sleep(for: .milliseconds(600))
        guard NSApp.windows.filter({ $0.isVisible && $0.frame.height > 150 }).count > 1 else { fail("the settings window didn't open") }
        print("ok")
        exit(0)
    }
}
