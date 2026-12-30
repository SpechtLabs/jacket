import Foundation
import PodSync

/// What the iPod page is about at the moment.
public struct PodPage: Sendable, Equatable {
    public enum Kind: Sendable, Equatable, CaseIterable {
        /// Nothing on the cable, or its disk isn't there yet, or can't be seen.
        case waiting, mounting, withoutDisk
        case safeToUnplug
        /// Can't be written to.
        case needsSetup, blank, unreadable, refused
        /// jacket knows this iPod, but the engine can't write to its model.
        case unsupported
        /// Someone else's music on it: undecided, or decided to leave it alone.
        case stranger, leftAlone
        case withoutLibrary, tooMuch
        /// Everything is ready, but nobody has said yet that the Finder leaves this iPod alone.
        case finderCheck
        /// jacket was never tried on this model, and nobody has agreed to do it yet.
        case experimental
        case erasing, pending, upToDate
        case syncing, done
    }
    public var kind: Kind, headline: String, text: String
}

/// What is on an iPod that jacket hasn't filled.
public struct PodContents: Sendable, Equatable {
    public var songs = 0, albums = 0, bytes: Int64 = 0
    /// The artists with the most songs, first ones first.
    public var artists: [String] = [], artistCount = 0

    init(_ tracks: [PodTrack]) {
        songs = tracks.count
        bytes = tracks.reduce(0) { $0 + Int64($1.size) }
        func name(_ t: PodTrack) -> String { t.albumArtist.isEmpty ? t.artist : t.albumArtist }
        albums = Set(tracks.filter { !$0.album.isEmpty }.map { name($0) + "\n" + $0.album }).count
        let counts = Dictionary(tracks.map(name).filter { !$0.isEmpty }.map { ($0, 1) }, uniquingKeysWith: +)
        artistCount = counts.count
        artists = counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(3).map(\.key)
    }

    /// "Mostly The Glass Lanterns, Mira Vale and Copper Weather."
    public var sentence: String {
        guard !artists.isEmpty else { return "" }
        let list = artists.count == 1 ? artists[0] : artists.dropLast().joined(separator: ", ") + " and " + artists.last!
        return artistCount > artists.count ? "Mostly \(list)." : "By \(list)."
    }
}

/// What the choices for an iPod with other music would do.
public struct FirstContact: Sendable, Equatable {
    public var contents: PodContents
    /// Adding next to the music that's there.
    public var keeping: String, keepingFits: Bool
    public var erasing: String, erasingFits: Bool
    public var leaving = "Nothing on it changes. You can come back to this at any time."
    public static let backup = "Nothing happens before you press Sync. The first thing it does is back up the iPod's music database to this Mac. The songs themselves aren't copied."
}

/// The track a running sync is at.
public struct CurrentTrack: Sendable, Equatable {
    public var title: String, artist: String, album: String, albumID: String, section: ChangeSection
}

extension AppModel {
    public var podPage: PodPage {
        func page(_ kind: PodPage.Kind, _ headline: String, _ text: String) -> PodPage { PodPage(kind: kind, headline: headline, text: text) }
        if let running { return page(.syncing, running.isStopping ? "Finishing this track" : running.headline, running.sentence) }
        guard let pod = connectedPod else {
            if wasEjected { return page(.safeToUnplug, "\(podName) is safe to unplug", "Take it with you. jacket notices when it's back.") }
            if isMounting { return page(.mounting, "Found an iPod", "Waiting for its disk to appear. That can take a few seconds.") }
            if case .withoutDisk = device { return page(.withoutDisk, "The iPod's disk isn't showing", Wording.withoutDisk) }
            return podState == nil ? page(.waiting, "Connect your iPod", "Plug an iPod into this Mac with its cable. jacket recognises it by itself and shows what a sync would do.")
                : page(.waiting, "\(podName) isn't connected", "Plug it in and jacket carries on by itself. Until then you can choose the music for the next sync.")
        }
        switch pod.problem {
        case .needsSetup: return page(.needsSetup, "This iPod has no music database yet", "jacket can set it up. That adds folders and an empty database, and removes nothing. What is there now is backed up first.")
        case .blank: return page(.blank, "This iPod's disk is empty", Wording.blank)
        case .unreadable: return page(.unreadable, "jacket can't read this iPod's music database", "It may be damaged. jacket won't write to the iPod in this state, so nothing on it changes.")
        case .unsupported: return page(.unsupported, "jacket can't sync this iPod", Wording.unsupported(pod.model))
        case .refused(let why): return page(.refused, "jacket won't write to this iPod", why)
        case nil: break
        }
        if isLeftAlone { return page(.leftAlone, "jacket leaves this iPod alone", "It has music from somewhere else, and you chose not to touch it.") }
        if isUnknown { return page(.stranger, "This iPod already has music", "What should happen to it?") }
        guard let plan else { return page(.withoutLibrary, "Your music isn't there yet", library == nil ? "jacket needs your library before it can compare it with the iPod." : "jacket can't reach your library, so it doesn't know what to sync. The iPod isn't affected.") }
        if let latest, latest.report.ending == .complete, playsToSend == nil, plan.isEmpty || latest.report.failures.count >= plan.count { return page(.done, "Done", latest.short + " Eject it before you unplug it.") }
        if plan.isEmpty, playsToSend == nil { return page(.upToDate, "Up to date", "\(pod.name) matches your selection.") }
        if plan.space.isTooMuch { return page(.tooMuch, "That's \(Wording.size(-plan.space.freeAfter)) too much", "Untick some music, then sync.") }
        if needsConsent { return page(.experimental, Wording.experimentalTitle, Wording.experimental(pod.state?.modelName)) }
        if needsFinderCheck { return page(.finderCheck, Wording.finderTitle, Wording.finder) }
        if isErasing { return page(.erasing, "Ready to erase and sync", Wording.plan(plan) + " Nothing has been deleted yet.") }
        let isFirst = pod.state?.tracks.isEmpty == true
        return page(.pending, isFirst ? "Ready for its first sync" : "Ready to sync", [plan.isEmpty ? "The music on it matches your selection." : Wording.plan(plan), playsToSend.map { "Navidrome hears about \(Wording.plays($0)) from the iPod." }].compactMap { $0 }.joined(separator: " ") + (isFirst ? " A first sync can take hours. You can stop at any time and carry on later." : ""))
    }

    /// For the page about an iPod with someone else's music.
    public var firstContact: FirstContact? {
        guard let state = connectedPod?.state, isUnknown || isLeftAlone, let keep = proposal(erasing: false), let erase = proposal(erasing: true) else {
            return connectedPod?.state.flatMap { isUnknown ? FirstContact(contents: PodContents($0.otherTracks), keeping: "Its songs stay as they are. jacket adds your selection once it can reach your library.", keepingFits: true, erasing: "Its songs are deleted and your selection takes their place.", erasingFits: true) : nil }
        }
        let contents = PodContents(state.otherTracks)
        func rest(_ p: SyncPlan) -> String { p.space.isTooMuch ? "That's \(Wording.size(-p.space.freeAfter)) more than fits, so you'd untick some first." : "\(Wording.size(p.space.freeAfter)) stay free." }
        let adds = "\(Wording.count(keep.additions.count, "track")), \(Wording.size(keep.space.adding))"
        return FirstContact(contents: contents, keeping: "All \(Wording.count(contents.songs, "song")) stay. jacket adds your selection next to them (\(adds)). \(rest(keep))", keepingFits: !keep.space.isTooMuch,
                            erasing: "Its \(Wording.count(contents.songs, "song")) are deleted for good and your selection takes their place (\(adds)). \(rest(erase))", erasingFits: !erase.space.isTooMuch)
    }
}
