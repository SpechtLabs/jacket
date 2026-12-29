import Convert
import Foundation
import Library

public enum TickState: Sendable, Hashable { case on, off, mixed }

/// A line of the selection table, or a cover in the grid.
public struct SelectionRow: Sendable, Identifiable, Hashable {
    public enum Kind: Sendable, Hashable { case artist, album, singles, track }
    public var id: String, kind: Kind, name: String
    /// Only where the row doesn't stand below its artist.
    public var artist = ""
    /// Second line, about editions.
    public var note = ""
    public var trackCount: Int
    public var atHome = "", atHomeHelp = "", onPod = "", onPodHelp = ""
    public var size: Int
    public var tick: TickState
    /// Every kind of change among the row's tracks.
    public var changes: [ChangeSection]
    /// Library paths this row stands for.
    public var paths: [String]
    public var albumID: String?
    public var children: [SelectionRow] = []

    /// "Tracks will be added. Tracks will be removed." for VoiceOver and help tags.
    public var changeWords: String {
        changes.map { c in
            switch c { case .add: kind == .track ? "Will be added." : "Tracks will be added."; case .remove: kind == .track ? "Will be removed." : "Tracks will be removed."; case .update: "New tags or a new cover." }
        }.joined(separator: " ")
    }
}

/// "29 of 2,443 tracks selected", and the two buttons next to it.
public struct SelectionBar: Sendable, Equatable {
    public let text: String, all: String, none: String, canSelectAll: Bool, canSelectNone: Bool

    init(on: Int, of count: Int, isWhole: Bool, canChange: Bool) {
        text = "\(on.formatted(.number.locale(Wording.locale))) of \(Wording.count(count, isWhole ? "track" : "shown track")) selected"
        all = isWhole ? "Select Everything" : "Select Shown"
        none = isWhole ? "Select Nothing" : "Deselect Shown"
        canSelectAll = canChange && on < count
        canSelectNone = canChange && on > 0
    }
}

public enum LibraryFilter: Sendable, Hashable { case artists, albums, singles }

/// The tracks that the next sync touches, by path in the library.
struct TouchedTracks: Sendable, Equatable {
    var adding: Set<String> = [], removing: Set<String> = [], updating: Set<String> = []
    func changes(_ tracks: [LibraryTrack]) -> [ChangeSection] {
        if adding.isEmpty, removing.isEmpty, updating.isEmpty { return [] }
        return ChangeSection.shown.filter { s in
            let set = switch s { case .add: adding; case .remove: removing; case .update: updating }
            return !set.isEmpty && tracks.contains { set.contains($0.path) }
        }
    }
}

struct RowBuilder {
    var catalog: Catalog, ticked: Set<String>, touched = TouchedTracks(), aacBitRate = 256
    var search = "", onlyTicked = false, onlyChanges = false

    func rows(_ filter: LibraryFilter) -> [SelectionRow] {
        switch filter {
        case .artists: catalog.artists.compactMap(artist)
        case .albums: catalog.artists.flatMap { a in a.albums.filter { !$0.isSingles && (matches(a.name) || matches($0.name)) }.compactMap { album($0, artist: a.name) } }
        case .singles: catalog.artists.flatMap { a in a.albums.filter(\.isSingles).flatMap { s in s.tracks.filter { matches(a.name) || matches($0.tags.title) }.compactMap { track($0, s, artist: a.name) } } }
        }
    }

    private func matches(_ text: String) -> Bool { search.isEmpty || text.range(of: search, options: [.caseInsensitive, .diacriticInsensitive]) != nil }

    private func artist(_ a: Artist) -> SelectionRow? {
        let whole = matches(a.name)
        let shown = a.albums.filter { whole || matches($0.name) || $0.isSingles && $0.tracks.contains { matches($0.tags.title) } }.compactMap { b in album(b, artist: nil).map { (b, $0) } }
        guard !shown.isEmpty else { return nil }
        let albums = shown.map(\.1), tracks = shown.flatMap(\.0.tracks), ticks = Set(albums.map(\.tick))
        var row = SelectionRow(id: "artist:" + a.id, kind: .artist, name: a.name, trackCount: tracks.count, size: albums.reduce(0) { $0 + $1.size },
                               tick: ticks.count == 1 ? albums[0].tick : .mixed, changes: ChangeSection.shown.filter { s in albums.contains { $0.changes.contains(s) } }, paths: tracks.map(\.path))
        describe(&row, tracks, inDetail: false)
        row.children = albums
        return row
    }

    private func album(_ a: Album, artist: String?) -> SelectionRow? {
        let on = a.tracks.filter { ticked.contains($0.path) }, changes = touched.changes(a.tracks)
        if onlyTicked, on.isEmpty { return nil }
        if onlyChanges, changes.isEmpty { return nil }
        var row = SelectionRow(id: a.id, kind: a.isSingles ? .singles : .album, name: a.name, artist: artist ?? "", trackCount: a.tracks.count, size: size(on),
                               tick: on.isEmpty ? .off : on.count == a.tracks.count ? .on : .mixed, changes: changes, paths: a.tracks.map(\.path), albumID: a.id)
        describe(&row, a.tracks, inDetail: true)
        if let f = a.fuller.flatMap(catalog.album) {
            let fullerIsOn = f.tracks.allSatisfy { ticked.contains($0.path) }
            if on.isEmpty { row.note = a.tracks.count == 1 ? "its track is on \(a.fullerTitle)" : "all \(a.tracks.count) tracks are on \(a.fullerTitle)" } else if fullerIsOn { row.note = "also on \(a.fullerTitle), takes \(Wording.size(row.size)) more" }
        }
        if a.isSingles { row.children = a.tracks.compactMap { track($0, a, artist: nil) } }
        return row
    }

    private func track(_ t: LibraryTrack, _ a: Album, artist: String?) -> SelectionRow? {
        let on = ticked.contains(t.path), changes = touched.changes([t])
        if onlyTicked, !on { return nil }
        if onlyChanges, changes.isEmpty { return nil }
        var row = SelectionRow(id: t.path, kind: .track, name: t.tags.title, artist: artist ?? "", trackCount: 1, size: on ? size([t]) : 0,
                               tick: on ? .on : .off, changes: changes, paths: [t.path], albumID: a.id)
        describe(&row, [t], inDetail: true)
        return row
    }

    /// Fills in what the tracks are at home and what they become.
    private func describe(_ row: inout SelectionRow, _ tracks: [LibraryTrack], inDetail: Bool) {
        (row.atHome, row.atHomeHelp) = Wording.mix(tracks.map { Wording.codec($0.format.codec) }, detailed: inDetail ? tracks.map { Wording.atHome($0.format) } : nil)
        let on = tracks.filter { ticked.contains($0.path) }.map { (target($0), $0.format) }
        if on.isEmpty { row.onPod = "Stays home"; return }
        (row.onPod, row.onPodHelp) = Wording.mix(on.map { Wording.onPodBriefly($0, $1) }, detailed: inDetail ? on.map { Wording.onPod($0, $1) } : nil)
        if on.contains(where: { if case .reduced = $0.0 { true } else { false } }) { row.onPodHelp = [row.onPodHelp, Wording.reducedHelp].filter { !$0.isEmpty }.joined(separator: ". ") }
    }

    private func target(_ t: LibraryTrack) -> ConversionTarget { ConversionTarget(for: t.format, aacBitRate: aacBitRate) }
    private func size(_ tracks: [LibraryTrack]) -> Int { tracks.reduce(0) { $0 + target($1).estimatedSize(of: $1) } }
}
