#if DEBUG
import AppKit
import JacketModel

/// Pictures of the demo's own windows. The system lets an app look at its own windows without the right to record the screen.
@MainActor enum Capture {
    static func run(_ file: URL, model: AppModel, window state: WindowState) async {
        let a = CommandLine.arguments
        func value(_ name: String) -> String? { a.firstIndex(of: name).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
        if let size = value("--size")?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 { NSApp.windows.first { $0.canBecomeMain }?.setContentSize(NSSize(width: size[0], height: size[1])) }
        if let name = value("--inspect"), let album = model.catalog.artists.flatMap(\.albums).first(where: { $0.title == name }) {
            model.show(.albums)
            model.selectedRows = [album.id]
            state.showsInspector = true
        }
        if let text = value("--search") { model.search = text }
        if a.contains("--settings") { NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil); if let i = NSApp.mainMenu?.items.first?.submenu?.items.first(where: { $0.keyEquivalent == "," }), let action = i.action { NSApp.sendAction(action, to: i.target, from: i) } }
        try? await Task.sleep(for: .seconds(Double(value("--wait") ?? "2") ?? 2))
        for (i, w) in NSApp.windows.filter({ $0.isVisible && $0.frame.height > 100 }).enumerated() {
            let to = i == 0 ? file : file.deletingPathExtension().appendingPathExtension("\(i).png")
            if let image = image(of: w) { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: to) }
            print(to.lastPathComponent, w.title, w.frame.size, "children", w.childWindows?.count ?? 0, "sheet", w.attachedSheet != nil)
        }
        exit(0)
    }

    private static func image(of w: NSWindow) -> CGImage? {
        typealias Take = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        // Only this window (8), without its shadow (1).
        return unsafeBitCast(f, to: Take.self)(.null, 8, UInt32(w.windowNumber), 1)?.takeRetainedValue()
    }
}
#endif
