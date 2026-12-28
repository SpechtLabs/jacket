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

    public init() {}

    static func key(_ path: String) -> String { (path as NSString).deletingPathExtension.lowercased() }

    /// Notes what's new after a scan. A new track in an album that stays home stays home too.
    mutating func learn(_ catalog: Catalog) {
        let isFirst = known.isEmpty
        for album in catalog.artists.flatMap(\.albums) {
            let keys = album.tracks.map { Self.key($0.path) }, old = keys.filter(known.contains), new = keys.filter { !known.contains($0) }
            if !isFirst {
                let staysHome = !album.isSingles && !old.isEmpty && old.allSatisfy { decided[$0] == false }
                for k in new { if staysHome { decided[k] = false } else { arrivals.insert(k) } }
            }
            known.formUnion(new)
        }
    }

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
