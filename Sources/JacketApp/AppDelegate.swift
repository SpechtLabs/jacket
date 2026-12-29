import AppKit
import JacketModel
import Observation
import SwiftUI
import UserNotifications

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let window = WindowState()
    private var model: AppModel { Launch.shared.model }

    private var isQuiet: Bool { Launch.shared.isCheck || Launch.shared.capture != nil }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.appearance = Launch.shared.appearance
        NSWindow.allowsAutomaticWindowTabbing = false
        if isQuiet {
            Quiet.begin()
            #if DEBUG
            if Launch.shared.capture != nil, !CommandLine.arguments.contains("--inactive") { Capture.pretendToBeActive() }
            #endif
        } else {
            // Started from a terminal there is no bundle to say that this is an app with a Dock icon.
            NSApp.setActivationPolicy(.regular)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !isQuiet { NSApp.activate() }
        model.onSyncEnd = { [weak self] in self?.syncEnded($0) }
        model.onReadyToQuit = { NSApp.terminate(nil) }
        if model.isDemo { atexit { Launch.removeDemoFolder() } }
        followProgress()
    }

    /// A saved position can be on a display that's gone.
    func bringWindowOnScreen() async {
        for _ in 0..<20 {
            guard let w = Quiet.mainWindow else { try? await Task.sleep(for: .milliseconds(50)); continue }
            if !Placement.isReachable(w.frame, on: NSScreen.screens.map(\.visibleFrame)) { w.center() }
            return
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) { model.appBecameActive() }

    /// Closing the window ends the app, unless a sync or a disk test still runs.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !model.isSyncing && !model.diagnostics.isTesting }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if model.mayQuit() { return .terminateNow }
        // The question is asked in the window; saying yes there ends the app when the track is done.
        NSApp.activate()
        if !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) { askWithoutWindow() }
        return .terminateCancel
    }

    private func askWithoutWindow() {
        model.alert = nil
        let a = NSAlert(), text = AppAlert.quitDuringSync
        a.messageText = text.title; a.informativeText = text.text
        a.addButton(withTitle: "Finish Track and Quit"); a.addButton(withTitle: "Keep Syncing")
        if a.runModal() == .alertFirstButtonReturn { model.finishTrackAndQuit() }
    }

    // MARK: After a sync

    private func syncEnded(_ sync: PastSync) {
        AccessibilityNotification.Announcement("Sync finished. " + sync.notification).post()
        guard model.notifies, !NSApp.isActive, !model.isDemo, Bundle.main.bundleIdentifier != nil else { return }
        let text = sync.notification
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = "jacket"; content.body = text
            try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    // MARK: Progress in the Dock

    private func followProgress() {
        withObservationTracking { showProgress(model.running.map { Double($0.done) / Double(max($0.total, 1)) }) } onChange: { [weak self] in
            Task { @MainActor in try? await Task.sleep(for: .milliseconds(200)); self?.followProgress() }
        }
    }

    private func showProgress(_ share: Double?) {
        let tile = NSApp.dockTile
        guard let share else { if tile.contentView != nil { tile.contentView = nil; tile.display() }; return }
        let view = NSHostingView(rootView: ZStack(alignment: .bottom) {
            Image(nsImage: NSApp.applicationIconImage).resizable()
            Capsule().fill(.black.opacity(0.7)).frame(height: 14).overlay(alignment: .leading) {
                Capsule().fill(Color.jacketAccent).frame(width: max(8, 104 * share), height: 8).padding(.horizontal, 3)
            }.padding(.horizontal, 9).padding(.bottom, 12)
        }.frame(width: 128, height: 128))
        view.frame = NSRect(x: 0, y: 0, width: 128, height: 128)
        tile.contentView = view
        tile.display()
    }
}
