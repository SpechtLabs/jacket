import Foundation
import Library
import PodSync

/// What the person wants on the iPod. Tracks are remembered by path without extension, so a better copy in another
/// format keeps its tick.
public struct Ticks: Sendable, Codable, Equatable {
    /// Decisions by hand.
    var decided: [String: Bool] = [:]
    /// Everything seen in the library so far.
    var known: Set<String> = []
    /// Came into the library after the first scan and hasn't been touched since.
    var arrivals: Set<String> = []
    /// Decisions about playlists, by id. Nil in files from before there were any.
    var playlists: [String: Bool]?
    /// Where a server's songs were at the last look, by the server's id. A decision stays with a song that got another name.
    var places: [String: String]?

    public init() {}

    static func key(_ path: String) -> String { (path as NSString).deletingPathExtension.lowercased() }

    /// Notes what's new after a scan. A new track in an album that stays home stays home too.
    mutating func learn(_ catalog: Catalog) {
        let isFirst = known.isEmpty
        follow(catalog)
        for album in catalog.artists.flatMap(\.albums) {
            let keys = album.tracks.map { Self.key($0.path) }, old = keys.filter(known.contains), new = keys.filter { !known.contains($0) }
            if !isFirst {
                let staysHome = !album.isSingles && !old.isEmpty && old.allSatisfy { decided[$0] == false }
                for k in new { if staysHome { decided[k] = false } else { arrivals.insert(k) } }
            }
            known.formUnion(new)
        }
    }

    private mutating func follow(_ catalog: Catalog) {
        var now: [String: String] = [:], moves: [(from: String, to: String)] = []
        for t in catalog.artists.lazy.flatMap(\.albums).flatMap(\.tracks) {
            guard let id = t.songID else { continue }
            let key = Self.key(t.path)
            now[id] = key
            if let old = places?[id], old != key { moves.append((old, key)) }
        }
        // All leave before any arrives: two songs may have changed places.
        let bags = moves.map { (to: $0.to, decision: decided.removeValue(forKey: $0.from), wasKnown: known.remove($0.from) != nil, isNews: arrivals.remove($0.from) != nil) }
        for b in bags { decided[b.to] = b.decision; if b.wasKnown { known.insert(b.to) }; if b.isNews { arrivals.insert(b.to) } }
        if !now.isEmpty { places = now }
    }

    /// Takes over what was ticked in another library. The same song is the one with the same audio.
    mutating func carry(_ choices: [String: Bool], into catalog: Catalog, skippingSmallerEditions skip: Bool) {
        for album in catalog.artists.flatMap(\.albums) {
            for t in album.tracks {
                guard let on = choices[t.audioID] else { continue }
                let key = Self.key(t.path)
                known.insert(key); arrivals.remove(key)
                decided[key] = nil
                if isTicked(t, in: album, skippingSmallerEditions: skip) != on { decided[key] = on }
            }
        }
    }

    /// Without another library to ask, what's on the iPod says what was chosen: the rest stays home.
    mutating func keepHome(allBut audio: Set<String>, in catalog: Catalog) {
        for t in catalog.artists.lazy.flatMap(\.albums).flatMap(\.tracks) where !audio.contains(t.audioID) { decided[Self.key(t.path)] = false }
    }

    /// One's own playlists come along unless decided otherwise, those of others don't.
    func isTicked(_ p: LibraryPlaylist) -> Bool { playlists?[p.id] ?? (p.sharedBy == nil) }
    mutating func set(playlists ids: some Sequence<String>, _ on: Bool) { for id in ids { playlists = (playlists ?? [:]).merging([id: on]) { $1 } } }

    /// Ticked unless decided otherwise; smaller editions the other way round.
    func isTicked(_ track: LibraryTrack, in album: Album, skippingSmallerEditions: Bool) -> Bool {
        decided[Self.key(track.path)] ?? !(skippingSmallerEditions && album.fuller != nil)
    }

    mutating func set(_ paths: some Sequence<String>, _ on: Bool) {
        for p in paths { decided[Self.key(p)] = on; arrivals.remove(Self.key(p)) }
    }

    func cause(_ track: LibraryTrack) -> Selection.Cause { arrivals.contains(Self.key(track.path)) ? .newInLibrary : .ticked }

    /// Tracks that made it onto the iPod aren't news any more.
    mutating func settle(_ paths: some Sequence<String>) { for p in paths { arrivals.remove(Self.key(p)) } }
}
