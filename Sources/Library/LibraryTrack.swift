import CryptoKit
import Foundation

public enum LibraryCodec: String, Sendable, Codable, CaseIterable { case flac, mp3, opus, vorbis, aac, appleLossless }

/// How the audio is stored at home.
public struct LibraryFormat: Sendable, Hashable, Codable {
    public var codec: LibraryCodec
    public var sampleRate: Int
    public var channels: Int
    /// Only lossless files have one.
    public var bitsPerSample: Int?
    /// Samples per channel without encoder padding, as far as the headers tell.
    public var sampleCount: Int
    /// Average over the audio data, in kbit/s.
    public var kilobitsPerSecond: Int
    public init(codec: LibraryCodec, sampleRate: Int, channels: Int, bitsPerSample: Int?, sampleCount: Int, kilobitsPerSecond: Int) {
        self.codec = codec; self.sampleRate = sampleRate; self.channels = channels; self.bitsPerSample = bitsPerSample
        self.sampleCount = sampleCount; self.kilobitsPerSecond = kilobitsPerSecond
    }
    public var seconds: Double { sampleRate > 0 ? Double(sampleCount) / Double(sampleRate) : 0 }
    public var isLossless: Bool { codec == .flac || codec == .appleLossless }
}

public struct LibraryTags: Sendable, Hashable, Codable {
    public var title = "", artist = "", album = "", albumArtist = "", genre = "", composer = "", comment = "", grouping = ""
    public var sortTitle = "", sortArtist = "", sortAlbum = "", sortAlbumArtist = "", sortComposer = ""
    public var trackNumber = 0, trackTotal = 0, discNumber = 0, discTotal = 0, year = 0
    public var isCompilation = false
    public var recordingID = "", releaseID = ""
    public init() {}
}

/// Where a track's cover comes from, and a hash of the picture so that a changed cover is noticed.
public struct LibraryCover: Sendable, Hashable, Codable {
    /// Picture file relative to the library folder, or the server's name for it; nil if the picture is inside the audio file.
    public var file: String?
    public var sha256: String
    public init(file: String?, sha256: String) { self.file = file; self.sha256 = sha256 }
}

/// One audio file of the library.
public struct LibraryTrack: Sendable, Hashable, Codable, Identifiable {
    /// Relative to the library folder.
    public var path: String
    public var size: Int
    /// Modification time in milliseconds since 1970.
    public var modified: Int64
    public var format: LibraryFormat
    public var tags: LibraryTags
    public var cover: LibraryCover?
    /// Identifies the audio regardless of tags and file name.
    public var audioID: String
    /// The server's name for this song, which stays when the song gets another path.
    public var songID: String?
    /// The server's name for its album.
    public var albumID: String?

    public init(path: String, size: Int, modified: Int64, format: LibraryFormat, tags: LibraryTags, cover: LibraryCover?, audioID: String, songID: String? = nil) {
        self.songID = songID
        self.path = path; self.size = size; self.modified = modified; self.format = format; self.tags = tags; self.cover = cover; self.audioID = audioID
    }

    public var id: String { path }
    /// Folder relative to the library: the album, or an artist's "Singles".
    public var folder: String { (path as NSString).deletingLastPathComponent }
    public var isSingle: Bool { (folder as NSString).lastPathComponent == "Singles" }
}

extension LibraryTrack {
    /// Reads a file on a server through `fetch`, with the same readers as a file in a folder: the same audio gets the same
    /// ``audioID`` either way. `picture` is false if the album has a picture of its own.
    package static func reading(_ path: String, size: Int, songID: String, picture: Bool, fetch: @escaping (_ offset: Int, _ count: Int) throws -> [UInt8]) throws -> LibraryTrack {
        let p = try LibraryScanner.parse(FileWindow(path: path, size: size, fetch: fetch), (path as NSString).pathExtension, wantsPicture: picture)
        var tags = p.tags
        tags.fillIn(from: path)
        return LibraryTrack(path: path, size: size, modified: 0, format: p.format, tags: tags, cover: p.picture.map { LibraryCover(file: nil, sha256: LibraryCover.hash(Data($0))) }, audioID: p.audioID, songID: songID)
    }
    package static func picture(in path: String, size: Int, fetch: @escaping (_ offset: Int, _ count: Int) throws -> [UInt8]) throws -> Data? {
        try LibraryScanner.parse(FileWindow(path: path, size: size, fetch: fetch), (path as NSString).pathExtension, wantsPicture: true).picture.map { Data($0) }
    }
}
extension LibraryCover {
    package static func hash(_ picture: Data) -> String { SHA256.hash(data: picture).map { String(format: "%02x", $0) }.joined() }
}

/// What the format readers hand back.
struct ParsedAudio {
    var format: LibraryFormat
    var tags = LibraryTags()
    var picture: [UInt8]?
    var audioID: String
}

func fingerprint(_ codec: String, _ numbers: [Int], _ sample: [UInt8]) -> String {
    let hash = SHA256.hash(data: sample).prefix(12).map { String(format: "%02x", $0) }.joined()
    return ([codec] + numbers.map(String.init) + [hash]).joined(separator: ":")
}

/// Collects tag values by name and turns them into ``LibraryTags``.
struct TagCollector {
    private var values: [String: [String]] = [:]

    mutating func add(_ name: String, _ value: String) {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        if !v.isEmpty { values[name.uppercased(), default: []].append(v) }
    }
    private func all(_ names: String...) -> String { for n in names { if let v = values[n] { return v.joined(separator: ", ") } }; return "" }
    private func one(_ names: String...) -> String { for n in names { if let v = values[n]?.first { return v } }; return "" }

    var tags: LibraryTags {
        var t = LibraryTags()
        t.title = all("TITLE"); t.artist = all("ARTIST"); t.album = one("ALBUM"); t.albumArtist = all("ALBUMARTIST", "ALBUM ARTIST")
        t.genre = one("GENRE"); t.composer = all("COMPOSER"); t.comment = one("COMMENT", "DESCRIPTION"); t.grouping = one("GROUPING", "CONTENTGROUP")
        t.sortTitle = one("TITLESORT"); t.sortArtist = one("ARTISTSORT"); t.sortAlbum = one("ALBUMSORT")
        t.sortAlbumArtist = one("ALBUMARTISTSORT"); t.sortComposer = one("COMPOSERSORT")
        func pair(_ value: String, _ total: String) -> (Int, Int) {
            let p = value.split(separator: "/", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
            func sane(_ n: Int) -> Int { (0...99_999).contains(n) ? n : 0 }
            return (sane(p.first ?? 0), sane(p.count > 1 ? p[1] : Int(total) ?? 0))
        }
        (t.trackNumber, t.trackTotal) = pair(one("TRACKNUMBER", "TRACK"), one("TRACKTOTAL", "TOTALTRACKS"))
        (t.discNumber, t.discTotal) = pair(one("DISCNUMBER", "DISC"), one("DISCTOTAL", "TOTALDISCS"))
        t.year = Int(one("DATE", "YEAR", "ORIGINALDATE").prefix(4)) ?? 0
        t.isCompilation = ["1", "TRUE", "YES"].contains(one("COMPILATION").uppercased())
        t.recordingID = one("MUSICBRAINZ_TRACKID"); t.releaseID = one("MUSICBRAINZ_ALBUMID")
        return t
    }
}

extension LibraryTags {
    /// Fills empty fields from the usual folder layout: Artist/Album (Year)/1-02 - Title.ext or Artist/Singles/Title.ext.
    mutating func fillIn(from path: String) {
        let parts = path.split(separator: "/").map(String.init)
        guard let file = parts.last else { return }
        var name = (file as NSString).deletingPathExtension
        if let m = name.firstMatch(of: /^(?:(\d{1,2})-)?(\d{1,3}) - (.+)$/) {
            if discNumber == 0, let d = m.1 { discNumber = Int(d) ?? 0 }
            if trackNumber == 0 { trackNumber = Int(m.2) ?? 0 }
            name = String(m.3)
        }
        if title.isEmpty { title = name }
        guard parts.count >= 3 else { return }
        if artist.isEmpty { artist = parts[parts.count - 3] }
        let folder = parts[parts.count - 2]
        guard folder != "Singles" else { return }
        if let m = folder.firstMatch(of: /^(.+?) \((\d{4})\)$/) {
            if album.isEmpty { album = String(m.1) }
            if year == 0 { year = Int(m.2) ?? 0 }
        } else if album.isEmpty { album = folder }
    }
}
