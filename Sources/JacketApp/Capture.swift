#if DEBUG
import AppKit
import JacketModel

/// Pictures of the demo's own windows, for the documentation. The system lets an app look at its own windows without
/// the right to record the screen.
@MainActor enum Capture {
    /// Makes all windows draw as if they were in front, so that taking pictures doesn't take the focus.
    static func pretendToBeActive() {
        let yes: @convention(block) (AnyObject) -> Bool = { _ in true }
        for name in ["isKeyWindow", "isMainWindow", "hasKeyAppearance", "hasMainAppearance", "_hasActiveAppearance", "_hasKeyAppearance", "_hasMainAppearance", "_hasActiveControls"] {
            if let m = class_getInstanceMethod(NSWindow.self, Selector((name))) { method_setImplementation(m, imp_implementationWithBlock(yes)) }
        }
        if let m = class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.isActive)) { method_setImplementation(m, imp_implementationWithBlock(yes)) }
    }

    static func run(_ file: URL, model: AppModel, window state: WindowState) async {
        let a = CommandLine.arguments
        func value(_ name: String) -> String? { a.firstIndex(of: name).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
        if let size = value("--size")?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 { Quiet.mainWindow?.setContentSize(NSSize(width: size[0], height: size[1])) }
        if let name = value("--select"), let album = model.catalog.artists.flatMap(\.albums).first(where: { $0.title == name }) { model.selectedRows = [album.id] }
        if let name = value("--page"), let screen = Screen.allCases.first(where: { "\($0)" == name }) { model.show(screen) }
        if let id = value("--sheet") { state.openSheet = id }
        if let id = value("--scroll-to") { try? await Task.sleep(for: .seconds(3)); state.scrollTarget = id }
        if a.contains("--list") { model.showsAlbumsAsGrid = false }
        if a.contains("--only-changes") { model.showsOnlyChanges = true }
        if let text = value("--search") { model.search = text }
        if let name = value("--inspect"), let album = model.catalog.artists.flatMap(\.albums).first(where: { $0.title == name }) {
            model.selectedRows = [album.id]
            state.showsInspector = true
        }
        if a.contains("--settings") { _ = Quiet.openSettings() }
        for w in NSApp.windows {
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: w)
            NotificationCenter.default.post(name: NSWindow.didBecomeMainNotification, object: w)
        }
        try? await Task.sleep(for: .seconds(Double(value("--wait") ?? "2") ?? 2))
        for (i, w) in NSApp.windows.filter({ $0.isVisible && $0.frame.height > 100 }).enumerated() {
            let to = i == 0 ? file : file.deletingPathExtension().appendingPathExtension("\(i).png")
            if let image = image(of: w) { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: to) }
            print(to.lastPathComponent, w.title, w.frame.size)
        }
        exit(0)
    }

    private static func image(of w: NSWindow) -> CGImage? {
        typealias Take = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        // Only this window (8), without its shadow (1), at full resolution (8).
        return unsafeBitCast(f, to: Take.self)(.null, 8, UInt32(w.windowNumber), 1 | 8)?.takeRetainedValue()
    }
}
#endif
