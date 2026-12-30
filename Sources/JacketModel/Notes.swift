import Foundation

public enum NoteAction: Sendable, Hashable {
    case retryLibrary, chooseLibrary, rescan, showChanges, showSelection, showPodInFinder, showFailed, sync, showDiagnostics, connectServer, sendPlays
    case openFinder, finderIsOff, tryExperimental, dontErase, usePod, leavePodAlone, setUpPod, tryEject, checkPod, dontSync
    case dismiss(String)

    public var label: String {
        switch self {
        case .retryLibrary, .checkPod, .tryEject, .sendPlays: "Try again"
        case .connectServer: "Connect again\u{2026}"
        case .chooseLibrary: "Choose library folder\u{2026}"
        case .rescan: "Rescan"
        case .showChanges: "Review the changes"
        case .showSelection: "Go to Selection"
        case .showPodInFinder: "Open the iPod in Finder"
        case .showFailed, .showDiagnostics: "Show"
        case .sync: "Sync"
        case .dontSync: "Don't Sync"
        case .openFinder: "Open the Finder"
        case .finderIsOff: "It's Off"
        case .tryExperimental: "Try It"
        case .dontErase: "Don't Erase"
        case .usePod: "Use this iPod\u{2026}"
        case .leavePodAlone: "Don't touch this iPod"
        case .setUpPod: "Set up this iPod"
        case .dismiss: "Dismiss"
        }
    }
}

/// A message above a list.
public struct Note: Sendable, Identifiable, Equatable {
    public enum Style: Sendable { case info, warning, success }
    public var id: String, style: Style, title: String, text: String, actions: [NoteAction]
    init(_ id: String, _ style: Style = .info, _ title: String, _ text: String = "", _ actions: [NoteAction] = []) {
        self.id = id; self.style = style; self.title = title; self.text = text; self.actions = actions
    }
}

public enum AppAlert: Sendable, Equatable, Identifiable {
    case erase(name: String, songs: Int)
    case quitDuringSync
    case forget(name: String, isConnected: Bool)
    public var id: String { switch self { case .erase: "erase"; case .quitDuringSync: "quit"; case .forget: "forget" } }

    public var title: String {
        switch self {
        case .erase(let name, let n): "Erase all \(Wording.count(n, "song")) on \(name)?"
        case .quitDuringSync: "A sync is running"
        case .forget(let name, _): "Forget \(name)?"
        }
    }
    public var text: String {
        switch self {
        case .erase: "They'll be gone from the iPod for good. jacket doesn't keep a copy. Nothing happens until you press Sync."
        case .quitDuringSync: "jacket will finish the current track, then quit. The rest waits for next time."
        case .forget(let name, let isConnected): isConnected ? "jacket forgets what it put on \(name). The music on the iPod stays and counts as music from elsewhere from now on."
            : "jacket forgets \(name) on this Mac. If you plug it in again, jacket recognises the music it put there."
        }
    }
}

public struct SyncButton: Sendable, Equatable {
    public enum Role: Sendable { case sync, stop }
    /// Short, for the toolbar and the menu: "Sync: 60 new, 12 removed".
    public var title: String, role: Role, isEnabled: Bool, help: String
    /// Second line of the large button: "adds 1.5 GB, removes 452 MB".
    public var detail = ""
    /// The whole sentence, for VoiceOver.
    public var spoken = ""
}
