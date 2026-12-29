import Convert
import Foundation
import Library

/// An album, or an artist's loose tracks.
public struct Album: Sendable, Identifiable, Hashable {
    /// The folder in the library.
    public let id: String
    public let title: String, year: Int, isSingles: Bool
    public let tracks: [LibraryTrack]
    /// The fuller edition that holds every recording of this one.
    public internal(set) var fuller: String?
    public internal(set) var fullerTitle = ""

    public var name: String { year > 0 && !title.contains(String(year)) ? "\(title) (\(year))" : title }
    public static func == (a: Album, b: Album) -> Bool { a.id == b.id && a.tracks == b.tracks && a.fuller == b.fuller }
    public func hash(into h: inout Hasher) { h.combine(id) }
}

public struct Artist: Sendable, Identifiable, Hashable {
    public let id: String, name: String
    public internal(set) var albums: [Album]
}

/// The library as artists and albums.
public struct Catalog: Sendable {
    public private(set) var artists: [Artist] = []
    private var index: [String: (artist: Int, album: Int)] = [:]

    public init() {}

    public init(_ library: Library) {
        var folders: [String: [LibraryTrack]] = [:]
        for t in library.tracks { folders[t.folder, default: []].append(t) }
        var byArtist: [String: (names: [String], albums: [Album])] = [:]
        for (folder, unsorted) in folders {
            let tracks = unsorted.sorted { a, b in
                a.isSingle ? a.tags.title.localizedStandardCompare(b.tags.title) == .orderedAscending
                    : (a.tags.discNumber, a.tags.trackNumber, a.path) < (b.tags.discNumber, b.tags.trackNumber, b.path)
            }
            let first = tracks[0], parent = (folder as NSString).deletingLastPathComponent
            let names = tracks.map { $0.tags.albumArtist.isEmpty ? $0.tags.artist : $0.tags.albumArtist }
            // The folder decides what belongs together: a guest in a single's artist tag doesn't make a new artist.
            let key = (parent.isEmpty ? names[0] : (parent as NSString).lastPathComponent).lowercased()
            let album = Album(id: folder, title: first.isSingle ? "Singles" : first.tags.album.isEmpty ? (folder as NSString).lastPathComponent : first.tags.album,
                              year: first.isSingle ? 0 : first.tags.year, isSingles: first.isSingle, tracks: tracks)
            byArtist[key, default: ([], [])].albums.append(album)
            // Album artists are more reliable than the artists of loose tracks.
            byArtist[key]!.names += first.isSingle ? (parent.isEmpty ? [] : [(parent as NSString).lastPathComponent]) : names
        }
        artists = byArtist.map { key, v in
            Artist(id: key, name: Self.mostCommon(v.names) ?? key, albums: v.albums.sorted {
                ($0.isSingles ? 1 : 0, $0.title.lowercased(), $0.year, $0.id) < ($1.isSingles ? 1 : 0, $1.title.lowercased(), $1.year, $1.id)
            })
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        for i in artists.indices { Self.findEditions(&artists[i].albums) }
        for (i, a) in artists.enumerated() { for (j, b) in a.albums.enumerated() { index[b.id] = (i, j) } }
    }

    public var albums: [Album] { artists.flatMap(\.albums).filter { !$0.isSingles } }
    public var singles: [LibraryTrack] { artists.flatMap(\.albums).filter(\.isSingles).flatMap(\.tracks) }
    public func album(_ id: String) -> Album? { index[id].map { artists[$0.artist].albums[$0.album] } }
    public func artist(ofAlbum id: String) -> Artist? { index[id].map { artists[$0.artist] } }

    private static func mostCommon(_ names: [String]) -> String? {
        Dictionary(names.filter { !$0.isEmpty }.map { ($0, 1) }, uniquingKeysWith: +).max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    /// Whether two files are the same recording: by MusicBrainz if both know it, otherwise by title and length.
    static func isSameRecording(_ a: LibraryTrack, _ b: LibraryTrack) -> Bool {
        if a.audioID == b.audioID { return true }
        if !a.tags.recordingID.isEmpty, !b.tags.recordingID.isEmpty { return a.tags.recordingID == b.tags.recordingID }
        return a.tags.title.lowercased() == b.tags.title.lowercased() && abs(a.format.seconds - b.format.seconds) <= 1
    }

    private static func findEditions(_ albums: inout [Album]) {
        func isFuller(_ b: Album, than a: Album) -> Bool {
            guard !a.isSingles, !b.isSingles, b.tracks.count >= a.tracks.count, a.tracks.allSatisfy({ t in b.tracks.contains { isSameRecording(t, $0) } }) else { return false }
            if b.tracks.count != a.tracks.count { return true }
            // Two copies of the same album: the lossless one, then the later one, counts as the fuller.
            func rank(_ x: Album) -> (Int, Int, String) { (x.tracks.filter(\.format.isLossless).count, x.year, x.id) }
            return rank(b) > rank(a)
        }
        for i in albums.indices {
            if let best = albums.indices.filter({ $0 != i && isFuller(albums[$0], than: albums[i]) }).max(by: { albums[$0].tracks.count < albums[$1].tracks.count }) {
                albums[i].fuller = albums[best].id
                albums[i].fullerTitle = albums[best].title == albums[i].title ? albums[best].name : albums[best].title
            }
        }
    }
}
