import Convert
import Foundation
import Library
import PodSync

public enum TickState: Sendable, Hashable { case on, off, mixed }

/// What the next sync does to a row.
public enum RowChange: Sendable, Hashable {
    case add, remove, both
    public var sign: String { switch self { case .add: "+"; case .remove: "\u{2212}"; case .both: "\u{00B1}" } }
    public var spoken: String { switch self { case .add: "will be added"; case .remove: "will be removed"; case .both: "some tracks will be added, some removed" } }
}

/// A line of the selection table.
public struct SelectionRow: Sendable, Identifiable, Hashable {
    public enum Kind: Sendable, Hashable { case artist, album, singles, track }
    public var id: String, kind: Kind, name: String
    /// Second line, about editions.
    public var note = ""
    public var trackCount: Int
    public var atHome = "", onPod = "", onPodHelp = ""
    public var size: Int
    public var tick: TickState, change: RowChange?
    /// Library paths this row stands for.
    public var paths: [String]
    public var albumID: String?
    public var children: [SelectionRow] = []
}

public enum LibraryFilter: Sendable, Hashable { case artists, albums, singles }

struct RowBuilder {
    var catalog: Catalog, ticked: Set<String>, adding: Set<String>, removing: Set<String>, aacBitRate: Int
    var search = "", onlyTicked = false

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
        let albums = a.albums.filter { whole || matches($0.name) || $0.isSingles && $0.tracks.contains { matches($0.tags.title) } }.compactMap { album($0, artist: nil) }
        guard !albums.isEmpty else { return nil }
        var row = SelectionRow(id: "artist:" + a.id, kind: .artist, name: a.name, trackCount: albums.reduce(0) { $0 + $1.trackCount }, size: albums.reduce(0) { $0 + $1.size },
                               tick: combine(albums.map(\.tick)), change: combine(albums.map(\.change)), paths: albums.flatMap(\.paths))
        row.children = albums
        return row
    }

    private func album(_ a: Album, artist: String?) -> SelectionRow? {
        let on = a.tracks.filter { ticked.contains($0.path) }
        if onlyTicked, on.isEmpty { return nil }
        let targets = a.tracks.map { ConversionTarget(for: $0.format, aacBitRate: aacBitRate) }
        var row = SelectionRow(id: a.id, kind: a.isSingles ? .singles : .album, name: artist.map { "\(a.name), \($0)" } ?? a.name, trackCount: a.tracks.count, size: size(on),
                               tick: on.isEmpty ? .off : on.count == a.tracks.count ? .on : .mixed, change: change(a.tracks), paths: a.tracks.map(\.path), albumID: a.id)
        row.atHome = Wording.summary(a.tracks.map { Wording.atHome($0.format) })
        row.onPod = on.isEmpty ? "stays home" : Wording.summary(zip(targets, a.tracks).map { Wording.onPod($0, $1.format) })
        if targets.contains(where: { if case .reduced = $0 { true } else { false } }), !on.isEmpty { row.onPodHelp = Wording.reducedHelp }
        if let f = a.fuller.flatMap(catalog.album) {
            let fullerIsOn = f.tracks.allSatisfy { ticked.contains($0.path) }
            if on.isEmpty { row.note = a.tracks.count == 1 ? "its track is on \(a.fullerTitle)" : "all \(a.tracks.count) tracks are on \(a.fullerTitle)" } else if fullerIsOn { row.note = "also on \(a.fullerTitle), takes \(Wording.size(row.size)) more" }
        }
        if a.isSingles { row.children = a.tracks.compactMap { track($0, a, artist: nil) } }
        return row
    }

    private func track(_ t: LibraryTrack, _ a: Album, artist: String?) -> SelectionRow? {
        let on = ticked.contains(t.path)
        if onlyTicked, !on { return nil }
        let target = ConversionTarget(for: t.format, aacBitRate: aacBitRate)
        var row = SelectionRow(id: t.path, kind: .track, name: artist.map { "\(t.tags.title), \($0)" } ?? t.tags.title, trackCount: 1, size: on ? target.estimatedSize(of: t) : 0,
                               tick: on ? .on : .off, change: change([t]), paths: [t.path], albumID: a.id)
        row.atHome = Wording.atHome(t.format)
        row.onPod = on ? Wording.onPod(target, t.format) : "stays home"
        if case .reduced = target, on { row.onPodHelp = Wording.reducedHelp }
        return row
    }

    private func size(_ tracks: [LibraryTrack]) -> Int { tracks.reduce(0) { $0 + ConversionTarget(for: $1.format, aacBitRate: aacBitRate).estimatedSize(of: $1) } }
    private func change(_ tracks: [LibraryTrack]) -> RowChange? {
        let add = tracks.contains { adding.contains($0.path) }, remove = tracks.contains { removing.contains($0.path) }
        return add && remove ? .both : add ? .add : remove ? .remove : nil
    }
    private func combine(_ c: [RowChange?]) -> RowChange? {
        let s = Set(c.compactMap { $0 })
        return s.count > 1 ? .both : s.first
    }
    private func combine(_ t: [TickState]) -> TickState { Set(t).count == 1 ? t[0] : .mixed }
}
