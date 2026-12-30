import Convert
import Foundation
import Library
import PodDB

/// What should be on the iPod.
public struct Selection: Sendable {
    public enum Cause: Sendable, Hashable, Codable { case ticked, newInLibrary, inPlaylist(String) }
    public enum LeftOut: Sendable, Hashable, Codable { case unticked, smallerEdition(of: String) }
    public struct Wanted: Sendable, Hashable {
        public var track: LibraryTrack
        /// The reason to show if the track isn't on the iPod yet.
        public var cause: Cause
        public init(_ track: LibraryTrack, cause: Cause = .ticked) { self.track = track; self.cause = cause }
        var reason: ChangeReason { switch cause { case .ticked: .ticked; case .newInLibrary: .newInLibrary; case .inPlaylist(let name): .inPlaylist(name) } }
    }

    public var libraryRoot: URL
    public var wanted: [Wanted]
    /// Library tracks that stay home, by path. A track on the iPod that's neither here nor wanted has left the library.
    public var leftOut: [String: LeftOut]
    /// The same by audio, for tracks that jacket put on the iPod from another library or another path.
    public var leftOutAudio: [String: LeftOut]
    /// kbit/s for Opus and Vorbis.
    public var aacBitRate: Int
    /// Playlists for the iPod, in this order. Tracks that aren't wanted are left out of them.
    public var playlists: [LibraryPlaylist]

    public init(libraryRoot: URL, wanted: [Wanted], leftOut: [String: LeftOut] = [:], leftOutAudio: [String: LeftOut] = [:], aacBitRate: Int = 256, playlists: [LibraryPlaylist] = []) {
        self.leftOutAudio = leftOutAudio; self.playlists = playlists
        self.libraryRoot = libraryRoot; self.wanted = wanted; self.leftOut = leftOut; self.aacBitRate = aacBitRate
    }
}

/// Why a line is in the plan.
public enum ChangeReason: Sendable, Hashable, Codable {
    case ticked, newInLibrary
    /// Not ticked itself, but on a playlist with this name.
    case inPlaylist(String)
    case betterCopy(from: LibraryCodec, to: LibraryCodec)
    /// Same format, different audio.
    case audioChanged
    case unticked, noLongerInLibrary
    case smallerEdition(of: String)
    case tagsChanged, coverChanged, tagsAndCoverChanged
    /// Music from elsewhere, removed because the person chose to start fresh.
    case startingFresh
}

/// One line of the plan.
public struct PlannedChange: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable {
        /// Copies a track. `replacing` is the copy on the iPod whose place, ratings and playlists it takes over.
        case add(LibraryTrack, ConversionTarget, replacing: PodTrack?)
        case remove(PodTrack)
        /// Changes the database only.
        case update(LibraryTrack, PodTrack)
    }
    public var kind: Kind
    public var reason: ChangeReason
    /// Expected size on the iPod of what's added, or the size of what's removed. 0 for updates.
    public var bytes: Int

    public var id: String {
        switch kind {
        case .add(let t, _, _): "add:" + t.path
        case .remove(let p): "remove:\(p.persistentID)"
        case .update(let t, _): "update:" + t.path
        }
    }
    public var title: String { switch kind { case .add(let t, _, _), .update(let t, _): t.tags.title; case .remove(let p): p.title } }
    public var artist: String { switch kind { case .add(let t, _, _), .update(let t, _): t.tags.albumArtist.isEmpty ? t.tags.artist : t.tags.albumArtist; case .remove(let p): p.albumArtist.isEmpty ? p.artist : p.albumArtist } }
    public var album: String { switch kind { case .add(let t, _, _), .update(let t, _): t.tags.album; case .remove(let p): p.album } }
    /// Lines with the same group belong to one album: the folder for library tracks.
    public var group: String {
        switch kind {
        case .add(let t, _, _), .update(let t, _): t.folder
        case .remove(let p): p.record.map { ($0.source as NSString).deletingLastPathComponent } ?? artist + "/" + p.album
        }
    }
}

/// A playlist that the next sync makes, changes or removes. Its tracks are lines of their own.
public struct PlannedPlaylist: Sendable, Hashable, Codable, Identifiable {
    public enum Kind: Sendable, Hashable, Codable { case add, update, remove }
    public var id: String, name: String, kind: Kind
    /// Tracks in it afterwards, or before it's removed.
    public var count: Int
    public init(id: String, name: String, kind: Kind, count: Int) { self.id = id; self.name = name; self.kind = kind; self.count = count }
}

/// Numbers for the capacity bar, in bytes.
public struct SpaceForecast: Sendable, Hashable, Codable {
    public var capacity: Int64, staying: Int64, removing: Int64, adding: Int64, other: Int64
    /// Free after the sync. Negative means that much too much is selected.
    public var freeAfter: Int64
    public var isTooMuch: Bool { freeAfter < 0 }

    public init(capacity: Int64, staying: Int64, removing: Int64, adding: Int64, other: Int64, freeAfter: Int64) {
        self.capacity = capacity; self.staying = staying; self.removing = removing; self.adding = adding; self.other = other; self.freeAfter = freeAfter
    }
}

/// What the next sync will do, in the order it will do it.
public struct SyncPlan: Sendable {
    public let removals: [PlannedChange], updates: [PlannedChange], additions: [PlannedChange]
    public let playlists: [PlannedPlaylist]
    public let space: SpaceForecast
    /// Tracks that are on the iPod already, by path in the library: which copy there it is.
    let matches: [String: UInt64]
    /// Those whose copy is remembered under another path. Only jacket's record changes.
    let moved: [UInt64: LibraryTrack]
    /// The iPod was filled from another library. If one of the two is on a server, only if syncing removes music that isn't in
    /// this one.
    public let otherLibrary: String?
    public let selection: Selection
    /// The database the plan was made against.
    public let databaseHash: String

    public var changes: [PlannedChange] { removals + updates + additions }
    public var count: Int { removals.count + updates.count + additions.count }
    public var isEmpty: Bool { count == 0 && playlists.isEmpty }
    /// Music from elsewhere that goes because the person chose to start fresh.
    public var erased: [PlannedChange] { removals.filter { $0.reason == .startingFresh } }

    /// Room kept free for the databases and the iPod's own files.
    static let reserve: Int64 = 40_000_000
    /// Files take up whole blocks.
    static let blockLoss = 16_384

    /// Compares the selection with the iPod. `startFresh` also removes music jacket didn't put there; without it that music never appears.
    public init(_ selection: Selection, for pod: PodState, startFresh: Bool = false) {
        self.selection = selection
        databaseHash = pod.databaseHash

        let ours = pod.jacketTracks
        var open = Dictionary(uniqueKeysWithValues: ours.map { ($0.persistentID, $0) })
        var match: [Int: PodTrack] = [:]
        let wanted = Self.unique(selection.wanted)

        /// Pairs wanted tracks with copies on the iPod by some key, each at most once.
        func pair(_ wantedKey: (LibraryTrack) -> String?, _ podKey: (RecordEntry) -> String?) {
            var byKey: [String: [UInt64]] = [:]
            for p in ours where open[p.persistentID] != nil { if let k = podKey(p.record!) { byKey[k, default: []].append(p.persistentID) } }
            for (i, w) in wanted.enumerated() where match[i] == nil {
                guard let k = wantedKey(w.track), let id = byKey[k]?.first else { continue }
                byKey[k]!.removeFirst()
                match[i] = open.removeValue(forKey: id)
            }
        }
        func stem(_ path: String) -> String { (path as NSString).deletingPathExtension.lowercased() }
        pair({ $0.path }, { $0.source })
        pair({ $0.audioID }, { $0.audioID })                                              // moved or renamed
        pair({ stem($0.path) }, { stem($0.source) })                                      // same place, other format
        pair({ $0.tags.recordingID.isEmpty || $0.tags.releaseID.isEmpty ? nil : $0.tags.recordingID + $0.tags.releaseID },
             { $0.recordingID.isEmpty || $0.releaseID.isEmpty ? nil : $0.recordingID + $0.releaseID })

        var moved: [UInt64: LibraryTrack] = [:]
        for (i, old) in match { let t = wanted[i].track; if old.record?.source != t.path || old.record?.songID != t.songID { moved[old.persistentID] = t } }
        self.moved = moved
        let matches = Dictionary(uniqueKeysWithValues: match.map { (wanted[$0].track.path, $1.persistentID) })
        self.matches = matches
        playlists = Self.playlists(selection.playlists, wanted: Set(wanted.map(\.track.path)), matches: matches, on: pod)

        var additions: [PlannedChange] = [], updates: [PlannedChange] = [], replacedBytes: Int64 = 0
        for (i, w) in wanted.enumerated() {
            let t = w.track, target = ConversionTarget(for: t.format, aacBitRate: selection.aacBitRate)
            guard let old = match[i], let record = old.record else {
                additions.append(PlannedChange(kind: .add(t, target, replacing: nil), reason: w.reason, bytes: target.estimatedSize(of: t)))
                continue
            }
            if record.audioID != t.audioID {
                let reason: ChangeReason = record.sourceCodec == t.format.codec ? .audioChanged : .betterCopy(from: record.sourceCodec, to: t.format.codec)
                additions.append(PlannedChange(kind: .add(t, target, replacing: old), reason: reason, bytes: target.estimatedSize(of: t)))
                replacedBytes += Int64(old.size)
                continue
            }
            let tags = record.tagsHash != t.tags.podHash, cover = record.coverHash != t.cover?.sha256
            if tags || cover { updates.append(PlannedChange(kind: .update(t, old), reason: tags && cover ? .tagsAndCoverChanged : tags ? .tagsChanged : .coverChanged, bytes: 0)) }
        }
        var removals = ours.filter { open[$0.persistentID] != nil }.map { p in
            let reason: ChangeReason = switch selection.leftOut[p.record!.source] ?? selection.leftOutAudio[p.record!.audioID] {
            case .unticked: .unticked
            case .smallerEdition(let of): .smallerEdition(of: of)
            case nil: .noLongerInLibrary
            }
            return PlannedChange(kind: .remove(p), reason: reason, bytes: p.size)
        }
        if startFresh { removals += pod.otherTracks.map { PlannedChange(kind: .remove($0), reason: .startingFresh, bytes: $0.size) } }

        let losesMusic = removals.contains { $0.reason == .noLongerInLibrary }, isServer = !selection.libraryRoot.isFileURL
        otherLibrary = pod.libraryRoot.flatMap { before in
            guard !ours.isEmpty, before != Library.place(selection.libraryRoot) else { return nil }
            // From a folder to the server that serves it, or to another address of the same server, isn't worth a question.
            return losesMusic || !isServer && !before.hasPrefix("http") ? before : nil
        }

        // Small albums first: stopping early then leaves the most albums complete.
        var albumSize: [String: Int] = [:]
        for a in additions { albumSize[a.group, default: 0] += a.bytes }
        func position(_ c: PlannedChange) -> (Int, Int) { if case .add(let t, _, _) = c.kind { (t.tags.discNumber, t.tags.trackNumber) } else { (0, 0) } }
        additions.sort { a, b in
            if a.group != b.group { let x = albumSize[a.group]!, y = albumSize[b.group]!; return x != y ? x < y : a.group < b.group }
            return position(a) != position(b) ? position(a) < position(b) : a.id < b.id
        }
        self.additions = additions
        self.updates = updates.sorted { ($0.group, $0.id) < ($1.group, $1.id) }
        self.removals = removals.sorted { ($0.group, $0.id) < ($1.group, $1.id) }

        let removing = removals.reduce(Int64(0)) { $0 + Int64($1.bytes) } + replacedBytes, adding = additions.reduce(Int64(0)) { $0 + Int64($1.bytes) }
        // Where every song needs its own copy of the cover, covers add up.
        let perCover = pod.model?.generation.capabilities?.artworkBytesPerTrack ?? 0
        let covers = perCover == 0 ? 0 : additions.filter { if case .add(let t, _, nil) = $0.kind { t.cover != nil } else { false } }.count * perCover
        let other = startFresh ? 0 : pod.otherTracks.reduce(Int64(0)) { $0 + Int64($1.size) }
        space = SpaceForecast(capacity: pod.capacity, staying: ours.reduce(Int64(0)) { $0 + Int64($1.size) } - (removing - (startFresh ? pod.otherTracks.reduce(Int64(0)) { $0 + Int64($1.size) } : 0)),
                              removing: removing, adding: adding, other: other,
                              freeAfter: pod.freeSpace + removing - adding - Int64(additions.count * Self.blockLoss + covers) - (additions.isEmpty ? 0 : Self.reserve))
    }

    private static func playlists(_ lists: [LibraryPlaylist], wanted: Set<String>, matches: [String: UInt64], on pod: PodState) -> [PlannedPlaylist] {
        let old = Dictionary((pod.playlists ?? []).compactMap { p in p.source.map { ($0, p) } }, uniquingKeysWith: { a, _ in a })
        var out: [PlannedPlaylist] = [], kept: Set<String> = []
        for l in lists {
            let tracks = l.tracks.filter(wanted.contains)
            guard !tracks.isEmpty, kept.insert(l.id).inserted else { continue }
            guard let p = old[l.id] else { out.append(PlannedPlaylist(id: l.id, name: l.name, kind: .add, count: tracks.count)); continue }
            // A track that isn't there yet has no match, so it makes a difference too.
            if p.name != l.name || tracks.map({ matches[$0] }) != p.tracks.map(Optional.some) { out.append(PlannedPlaylist(id: l.id, name: l.name, kind: .update, count: tracks.count)) }
        }
        return out + (pod.playlists ?? []).compactMap { p in p.source.flatMap { kept.contains($0) ? nil : PlannedPlaylist(id: $0, name: p.name, kind: .remove, count: p.tracks.count) } }
    }

    private static func unique(_ wanted: [Selection.Wanted]) -> [Selection.Wanted] {
        var seen: Set<String> = []
        return wanted.filter { seen.insert($0.track.path).inserted }
    }
}
