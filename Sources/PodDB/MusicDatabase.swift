import Foundation

/// The iPod's `iTunesDB`.
///
/// Reading and writing back an unchanged database gives the same bytes. Sections and fields that aren't understood are
/// carried along. After changing tracks, ``serialized(signedFor:)`` brings the lists that depend on them up to date.
public struct MusicDatabase: Sendable, Equatable {
    struct Section: Sendable, Equatable {
        enum Body: Sendable, Equatable {
            case tracks(listHeader: [UInt8])
            case playlists(listHeader: [UInt8], [Playlist])
            case groups(tag: String, listHeader: [UInt8], [TrackGroup])
            case other([UInt8])
        }
        var header: [UInt8]
        var body: Body
        var trailing: [UInt8] = []
        var kind: UInt32 { header.u32(0x0C) }

        init(header: [UInt8], body: Body, trailing: [UInt8] = []) { self.header = header; self.body = body; self.trailing = trailing }
        init(kind: UInt32, _ body: Body) {
            header = .header("mhsd", 96)
            header.set32(kind, at: 0x0C)
            self.body = body
        }
    }

    var header: [UInt8]
    var sections: [Section]
    var trailing: [UInt8] = []
    /// All tracks in the database's own order, which play counts and On-The-Go lists refer to by position.
    public private(set) var tracks: [Track]
    /// Set by every change that affects the lists.
    private var isStale = false

    // MARK: Making and reading

    /// A database without tracks.
    public init(named name: String, timeZone: TimeZone = .current, now: Date = .now, random: () -> UInt64 = { .random(in: 1...(.max)) }) {
        var h = [UInt8].header("mhbd", 0xF4)
        h.set32(1, at: 0x0C)
        h.set32(0x30, at: 0x10)
        h.set64(random(), at: 0x18)
        h.set16(1, at: 0x20)
        h.set64(random(), at: 0x24)
        h.set16(0x6E65, at: 0x46)       // "en"
        h.set64(random(), at: 0x48)
        h.set32(UInt32(bitPattern: Int32(timeZone.secondsFromGMT(for: now))), at: 0x6C)
        header = h
        let master = Playlist(name: name, persistentID: random(), isMaster: true, created: PodTime(now, timeZone: timeZone))
        func list(_ tag: String) -> [UInt8] { var l = [UInt8].header(tag, 92); l.set32(0, at: 8); return l }
        sections = [
            Section(kind: 1, .tracks(listHeader: list("mhlt"))),
            Section(kind: 3, .playlists(listHeader: list("mhlp"), [master])),
            Section(kind: 2, .playlists(listHeader: list("mhlp"), [master])),
            Section(kind: 4, .groups(tag: "mhia", listHeader: list("mhla"), [])),
            Section(kind: 8, .groups(tag: "mhii", listHeader: list("mhli"), [])),
            Section(kind: 6, .other(list("mhlt"))),
            Section(kind: 10, .other(list("mhlt"))),
            Section(kind: 5, .playlists(listHeader: list("mhlp"), [])),
        ]
        tracks = []
    }

    public init(parsing data: Data) throws { try self.init(parsing: [UInt8](data)) }

    public init(parsing bytes: [UInt8]) throws {
        var file = ChunkReader(bytes)
        var (h, body) = try file.chunk("mhbd", minimumHeader: 0x68)
        header = h
        var tracks: [Track]?
        sections = []
        for _ in 0..<Int(h.u32(0x14)) {
            var (sh, content) = try body.chunk("mhsd", minimumHeader: 0x10)
            let kind = sh.u32(0x0C)
            let parsed: Section.Body
            switch (kind, content.peekTag()) {
            case (1, "mhlt") where tracks == nil:
                let (lh, count) = try content.list("mhlt")
                var list: [Track] = []
                for _ in 0..<count { list.append(try Track.read(&content)) }
                tracks = list
                parsed = .tracks(listHeader: lh)
            case (2, "mhlp"), (3, "mhlp"), (5, "mhlp"):
                let (lh, count) = try content.list("mhlp")
                var list: [Playlist] = []
                for _ in 0..<count { list.append(try Playlist.read(&content)) }
                parsed = .playlists(listHeader: lh, list)
            case (4, "mhla"), (8, "mhli"):
                let tag = kind == 4 ? "mhia" : "mhii"
                let (lh, count) = try content.list(kind == 4 ? "mhla" : "mhli")
                var list: [TrackGroup] = []
                for _ in 0..<count { list.append(try TrackGroup.read(tag, &content)) }
                parsed = .groups(tag: tag, listHeader: lh, list)
            default:
                parsed = .other(content.rest())
            }
            sections.append(Section(header: sh, body: parsed, trailing: content.rest()))
        }
        trailing = body.rest() + file.rest()
        self.tracks = tracks ?? []
        guard masterPlaylist != nil else { throw PodDBError.missingMasterPlaylist }
    }

    // MARK: Reading it

    public var version: UInt32 { header.u32(0x10) }
    public var signatureScheme: Int { Int(header.u16(0x30)) }
    /// How a database says it's signed; 0 is not at all.
    public static func signatureScheme(of database: [UInt8]) throws -> Int {
        guard database.starts(with: Array("mhbd".utf8)), database.count >= 0x68 else { throw PodDBError.truncated(at: 0) }
        return Int(database.u16(0x30))
    }
    public var persistentID: UInt64 { header.u64(0x18) }
    /// Section types in file order.
    public var sectionKinds: [UInt32] { sections.map(\.kind) }

    /// The ordinary playlists, the master playlist first.
    public var playlists: [Playlist] {
        for kind: UInt32 in [2, 3] {
            for s in sections where s.kind == kind { if case .playlists(_, let list) = s.body { return list } }
        }
        return []
    }
    private var masterPlaylist: Playlist? { playlists.first(where: \.isMaster) }
    public var deviceName: String { masterPlaylist?.name ?? "" }

    public func track(persistentID: UInt64) -> Track? { tracks.first { $0.persistentID == persistentID } }

    // MARK: Changing it

    /// Adds a track at the end and gives it its number in this database.
    public mutating func add(_ track: Track) {
        add([track])
    }

    /// Adds many tracks at once.
    public mutating func add(_ new: [Track]) {
        var next = max(51, tracks.map(\.id).max() ?? 0)
        let length = tracks.map(\.header.count).max() ?? 0
        for var t in new {
            next += 1
            t.id = next
            t.padHeader(to: length)
            t.header.set64(header.u64(0x24), at: 0x124)
            tracks.append(t)
        }
        if !new.isEmpty { isStale = true }
    }

    /// Brings the short track records of old desktop software to the length written today. Without it there's no place
    /// for album and artist ids, and the album menu would mix up its songs.
    public mutating func lengthenRecords() {
        let length = max(tracks.map(\.header.count).max() ?? 0, Track.newHeaderLength)
        guard tracks.contains(where: { $0.header.count < Track.newHeaderLength }) else { return }
        for i in tracks.indices where tracks[i].header.count < length {
            let had = tracks[i].header.count
            tracks[i].padHeader(to: length)
            if had <= 0x124 { tracks[i].header.set64(header.u64(0x24), at: 0x124) }
        }
        if version < 0x30 { header.set32(0x30, at: 0x10) }
        isStale = true
    }

    /// Fills in the picture of tracks that have one but don't say which. Old records have no place for it.
    /// `images` are picture ids by the persistent id of their track.
    public mutating func linkArtwork(_ images: [UInt64: UInt32]) {
        for i in tracks.indices where tracks[i].hasArtwork && tracks[i].artworkID == 0 {
            if let image = images[tracks[i].persistentID] { tracks[i].header.set32(image, at: 0x160); isStale = true }
        }
    }

    public mutating func removeTracks(persistentIDs: Set<UInt64>) {
        let before = tracks.count
        tracks.removeAll { persistentIDs.contains($0.persistentID) }
        if tracks.count != before { isStale = true }
    }

    public mutating func updateTrack(persistentID: UInt64, _ change: (inout Track) -> Void) throws {
        guard let i = tracks.firstIndex(where: { $0.persistentID == persistentID }) else { throw PodDBError.notFound("track") }
        let id = tracks[i].id
        change(&tracks[i])
        tracks[i].id = id
        isStale = true
    }

    /// Changes every track in place, for merging play counts and the like.
    public mutating func updateTracks(_ change: (Int, inout Track) -> Void) {
        for i in tracks.indices { let id = tracks[i].id; change(i, &tracks[i]); tracks[i].id = id }
        isStale = true
    }

    /// Adds an ordinary playlist.
    public mutating func addPlaylist(named name: String, trackIDs: [UInt32], persistentID: UInt64 = .random(in: 1...(.max)), created: PodTime = PodTime(.now)) {
        let list = Playlist(name: name, persistentID: persistentID, isMaster: false, created: created, trackIDs: trackIDs)
        for i in sections.indices where sections[i].kind == 2 || sections[i].kind == 3 {
            if case .playlists(let h, let lists) = sections[i].body { sections[i].body = .playlists(listHeader: h, lists + [list]) }
        }
        isStale = true
    }

    /// Brings some playlists into line: `lists` are there afterwards, in this order and behind all others, and those of `managed`
    /// that aren't among them are gone. What's known about a list apart from its name and tracks stays.
    public mutating func setPlaylists(_ lists: [(persistentID: UInt64, name: String, trackIDs: [UInt32])], managed: Set<UInt64>, now: PodTime = PodTime(.now)) {
        let ours = managed.union(lists.map(\.persistentID))
        for i in sections.indices where sections[i].kind == 2 || sections[i].kind == 3 {
            guard case .playlists(let h, let old) = sections[i].body else { continue }
            let known = Dictionary(old.filter { !$0.isMaster && ours.contains($0.persistentID) }.map { ($0.persistentID, $0) }, uniquingKeysWith: { a, _ in a })
            let new = old.filter { $0.isMaster || !ours.contains($0.persistentID) } + lists.map { l in
                guard var p = known[l.persistentID] else { return Playlist(name: l.name, persistentID: l.persistentID, isMaster: false, created: now, trackIDs: l.trackIDs) }
                if p.name != l.name { p.objects.setText(l.name, DataObject.Kind.title) }
                if p.trackIDs != l.trackIDs { p.items = l.trackIDs.enumerated().map { Playlist.Item(trackID: $1, position: $0, added: now.seconds) } }
                return p
            }
            if new != old { sections[i].body = .playlists(listHeader: h, new); isStale = true }
        }
    }

    public mutating func rename(device name: String) {
        for i in sections.indices {
            guard case .playlists(let h, var lists) = sections[i].body else { continue }
            for j in lists.indices where lists[j].isMaster { lists[j].objects.setText(name, DataObject.Kind.title) }
            sections[i].body = .playlists(listHeader: h, lists)
        }
    }

    // MARK: Derived lists

    /// Brings album and artist lists, playlists and browse indexes in line with the tracks.
    mutating func refresh() {
        guard isStale else { return }
        isStale = false
        refreshGroups(kind: 4, tag: "mhia", list: "mhla", length: 88, id: \.albumID, describe: Self.album)
        refreshGroups(kind: 8, tag: "mhii", list: "mhli", length: 80, id: \.artistID, describe: Self.artist)
        refreshComposers()

        // iTunes keeps podcasts and the like out of the master playlist, or they'd show up under Songs. They stay out,
        // behind everything else, so that a position means the same track in the list, the playlist and the indexes.
        let listed = Set(playlists.first(where: \.isMaster)?.trackIDs ?? [])
        func belongs(_ t: Track) -> Bool { listed.contains(t.id) || t.mediaType <= 1 }
        let master = tracks.filter(belongs)
        if master.count < tracks.count { tracks = master + tracks.filter { !belongs($0) } }

        let ids = Set(tracks.map(\.id))
        let indexes = SortedIndex.objects(for: master)
        for i in sections.indices {
            guard case .playlists(let h, var lists) = sections[i].body else { continue }
            for j in lists.indices {
                if lists[j].isMaster {
                    // Same order as the track list: positions in the indexes mean both.
                    let known = Dictionary(lists[j].items.map { ($0.trackID, $0) }, uniquingKeysWith: { a, _ in a })
                    lists[j].items = master.enumerated().map { n, t in
                        guard var item = known[t.id] else { return Playlist.Item(trackID: t.id, position: n, added: t.dateAdded.seconds) }
                        if let p = item.objects.firstIndex(where: { $0.kind == DataObject.Kind.playlist }) { item.objects[p] = .position(n) }
                        return item
                    }
                    lists[j].objects.removeAll { $0.kind == DataObject.Kind.sortedIndex || $0.kind == DataObject.Kind.jumpTable }
                    lists[j].objects += indexes
                } else if lists[j].items.contains(where: { !$0.isHeading && !ids.contains($0.trackID) }) {
                    lists[j].items.removeAll { !$0.isHeading && !ids.contains($0.trackID) }
                }
            }
            sections[i].body = .playlists(listHeader: h, lists)
        }
    }

    private static func album(_ t: Track) -> [(UInt32, String)] {
        let g = t.tags
        guard !g.album.isEmpty else { return [] }
        let owner = !g.albumArtist.isEmpty ? g.albumArtist : g.isCompilation ? "" : g.artist
        return [(DataObject.Kind.groupAlbum, g.album), (DataObject.Kind.groupAlbumArtist, owner)]
    }
    private static func artist(_ t: Track) -> [(UInt32, String)] {
        let name = t.tags.artist
        return name.isEmpty ? [] : [(DataObject.Kind.groupArtist, name)]
    }

    /// Keeps the entries that still fit their tracks, adds missing ones and drops the ones nobody uses.
    private mutating func refreshGroups(kind: UInt32, tag: String, list listTag: String, length: Int,
                                        id: WritableKeyPath<Track, UInt32>, describe: (Track) -> [(UInt32, String)]) {
        var at = sections.firstIndex { $0.kind == kind }
        if at == nil {
            var lh = [UInt8].header(listTag, 92)
            lh.set32(0, at: 8)
            sections.append(Section(kind: kind, .groups(tag: tag, listHeader: lh, [])))
            at = sections.count - 1
        }
        guard let at, case .groups(_, let listHeader, let old) = sections[at].body else { return }

        func key(_ texts: [(UInt32, String)]) -> [String] { texts.map(\.1) }
        let kinds: [UInt32] = kind == 4 ? [DataObject.Kind.groupAlbum, DataObject.Kind.groupAlbumArtist] : [DataObject.Kind.groupArtist]
        var byID: [UInt32: [String]] = [:], byKey: [[String]: UInt32] = [:]
        for g in old {
            let k = kinds.map { g.objects.text($0) }
            byID[g.id] = k
            if byKey[k] == nil { byKey[k] = g.id }
        }
        var next = old.map(\.id).max() ?? 0
        var added: [TrackGroup] = []
        var used: [UInt32: UInt64] = [:]
        for i in tracks.indices {
            let texts = describe(tracks[i]), k = key(texts)
            let current = tracks[i][keyPath: id]
            let wanted: UInt32
            if texts.isEmpty { wanted = 0 }
            else if current != 0, byID[current] != nil { wanted = current }
            else if let known = byKey[k] { wanted = known }
            else {
                next += 1
                added.append(TrackGroup(tag: tag, length: length, id: next, representative: tracks[i].persistentID, texts: texts))
                byKey[k] = next; byID[next] = k
                wanted = next
            }
            if wanted != current { tracks[i][keyPath: id] = wanted }
            if wanted != 0, used[wanted] == nil { used[wanted] = tracks[i].persistentID }
        }
        sections[at].body = .groups(tag: tag, listHeader: listHeader, old.filter { used[$0.id] != nil } + added)
    }

    /// Composers have ids but no list of their own.
    private mutating func refreshComposers() {
        var ids: [String: UInt32] = [:]
        var next = tracks.map(\.composerID).max() ?? 0
        for t in tracks where t.composerID != 0 { let n = t.tags.composer; if !n.isEmpty, ids[n] == nil { ids[n] = t.composerID } }
        for i in tracks.indices {
            let name = tracks[i].objects.text(DataObject.Kind.composer)
            if name.isEmpty { if tracks[i].composerID != 0 { tracks[i].composerID = 0 }; continue }
            if ids[name] == nil { next += 1; ids[name] = next }
            if tracks[i].composerID != ids[name]! { tracks[i].composerID = ids[name]! }
        }
    }

    // MARK: Writing

    /// The file's bytes, signed for the device if a GUID is given.
    public mutating func serialized(signedFor guid: FireWireGUID?) throws -> [UInt8] {
        refresh()
        var out = header
        out.reserveCapacity(tracks.count * 2400 + 4096)
        out.set32(UInt32(sections.count), at: 0x14)
        for s in sections {
            let start = out.count
            out += s.header
            func list(_ h: [UInt8], _ count: Int) { var h = h; h.set32(UInt32(count), at: 8); out += h }
            switch s.body {
            case .tracks(let h): list(h, tracks.count); for t in tracks { t.write(to: &out) }
            case .playlists(let h, let lists): list(h, lists.count); for p in lists { p.write(to: &out) }
            case .groups(_, let h, let groups): list(h, groups.count); for g in groups { g.write(to: &out) }
            case .other(let raw): out += raw
            }
            out += s.trailing
            out.set32(UInt32(out.count - start), at: start + 8)
        }
        out += trailing
        out.set32(UInt32(out.count), at: 8)
        if let guid { try Hash58.sign(&out, guid: guid) }
        return out
    }
}
