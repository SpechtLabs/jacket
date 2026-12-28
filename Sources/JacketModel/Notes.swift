import Foundation

public enum NoteAction: Sendable, Hashable {
    case retryLibrary, chooseLibrary, rescan, showChanges, showSelection, showPodInFinder, showFailed, sync
    case openMusic, checkMusicAgain, allowMusic, usePod, leavePodAlone, setUpPod, tryEject, checkPod
    case dismiss(String)

    public var label: String {
        switch self {
        case .retryLibrary, .checkPod, .tryEject: "Try again"
        case .chooseLibrary: "Choose library folder\u{2026}"
        case .rescan: "Rescan"
        case .showChanges: "Review the changes"
        case .showSelection: "Go to Selection"
        case .showPodInFinder: "Open the iPod in Finder"
        case .showFailed: "Show"
        case .sync: "Sync"
        case .openMusic: "Open Music"
        case .checkMusicAgain: "Check again"
        case .allowMusic: "Sync anyway"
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
    case unknownPod(name: String, songs: Int)
    case erase(name: String, songs: Int)
    case unreadablePod
    case quitDuringSync
    case forget(name: String, isConnected: Bool)
    public var id: String { switch self { case .unknownPod: "unknown"; case .erase: "erase"; case .unreadablePod: "unreadable"; case .quitDuringSync: "quit"; case .forget: "forget" } }

    public var title: String {
        switch self {
        case .unknownPod: "This iPod has music jacket didn't put there"
        case .erase(let name, let n): "Erase all \(Wording.count(n, "song")) on \(name)?"
        case .unreadablePod: "jacket can't read this iPod's music database"
        case .quitDuringSync: "A sync is running"
        case .forget(let name, _): "Forget \(name)?"
        }
    }
    public var text: String {
        switch self {
        case .unknownPod(let name, let n): "\(name) holds \(Wording.count(n, "song")) from another library. jacket can add your selection next to them, or leave the iPod alone."
        case .erase: "They'll be gone from the iPod for good. jacket doesn't keep a copy. Nothing happens until you press Sync."
        case .unreadablePod: "It may be damaged. jacket won't write to the iPod in this state."
        case .quitDuringSync: "jacket will finish the current track, then quit. The rest waits for next time."
        case .forget(let name, let isConnected): isConnected ? "jacket forgets what it put on \(name). The music on the iPod stays and counts as music from elsewhere from now on."
            : "jacket forgets \(name) on this Mac. If you plug it in again, jacket recognises the music it put there."
        }
    }
}

public struct SyncButton: Sendable, Equatable {
    public enum Role: Sendable { case sync, stop }
    public var title: String, role: Role, isEnabled: Bool, help: String
}
