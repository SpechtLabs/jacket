import Foundation

/// iPod times: seconds since 1 January 1904 on the clock on the wall, without a time zone.
public struct PodTime: Sendable, Hashable, Codable {
    public var seconds: UInt32
    static let epochOffset: Int64 = 2_082_844_800

    public init(seconds: UInt32) { self.seconds = seconds }
    public init(_ date: Date, timeZone: TimeZone = .current) {
        let s = Int64(date.timeIntervalSince1970) + Int64(timeZone.secondsFromGMT(for: date)) + Self.epochOffset
        seconds = UInt32(clamping: s)
    }
    /// Nil for 0, which means "never".
    public func date(timeZone: TimeZone = .current) -> Date? {
        guard seconds != 0 else { return nil }
        let local = Date(timeIntervalSince1970: TimeInterval(Int64(seconds) - Self.epochOffset))
        return local.addingTimeInterval(-TimeInterval(timeZone.secondsFromGMT(for: local)))
    }
}

/// What the iPod shows and sorts by.
public struct TrackTags: Sendable, Hashable, Codable {
    public var title = "", artist = "", album = "", albumArtist = "", genre = "", composer = "", comment = "", grouping = ""
    public var sortTitle = "", sortArtist = "", sortAlbum = "", sortAlbumArtist = "", sortComposer = ""
    public var trackNumber = 0, trackTotal = 0, discNumber = 0, discTotal = 0, year = 0
    public var isCompilation = false
    public init() {}
    public init(title: String, artist: String, album: String) { self.title = title; self.artist = artist; self.album = album }
}

/// Samples a decoder must drop at both ends, and what remains.
public struct GaplessInfo: Sendable, Hashable, Codable {
    public var encoderDelay: Int, padding: Int, sampleCount: Int
    /// MP3 only: bytes from the first sync frame to the eighth frame from the end. 0 otherwise.
    public var mp3PayloadSize: Int
    public init(encoderDelay: Int, padding: Int, sampleCount: Int, mp3PayloadSize: Int = 0) {
        self.encoderDelay = encoderDelay; self.padding = padding; self.sampleCount = sampleCount; self.mp3PayloadSize = mp3PayloadSize
    }
}

/// The facts about an audio file as it lies on the iPod.
public struct AudioProperties: Sendable, Hashable, Codable {
    public enum Codec: String, Sendable, Codable, CaseIterable { case appleLossless, aac, mp3, mp3VariableRate }
    public var codec: Codec
    public var fileSize: Int, milliseconds: Int, kilobitsPerSecond: Int, sampleRate: Int
    public var gapless: GaplessInfo?
    public init(codec: Codec, fileSize: Int, milliseconds: Int, kilobitsPerSecond: Int, sampleRate: Int, gapless: GaplessInfo? = nil) {
        self.codec = codec; self.fileSize = fileSize; self.milliseconds = milliseconds
        self.kilobitsPerSecond = kilobitsPerSecond; self.sampleRate = sampleRate; self.gapless = gapless
    }
}

/// An `mhit`. The header is kept whole, so fields nobody knows survive; the properties below read and write single fields in it.
public struct Track: Sendable, Equatable {
    public internal(set) var header: [UInt8]
    public internal(set) var objects: [DataObject]
    var trailing: [UInt8] = []

    /// Header length of the tracks made here; the length libgpod writes with version 0x30 databases.
    static let newHeaderLength = 0x248

    public init(id: UInt32, persistentID: UInt64) {
        var h = [UInt8].header("mhit", Self.newHeaderLength)
        h.set32(id, at: 0x10)
        h.set32(1, at: 0x14)            // visible
        h.set64(persistentID, at: 0x70)
        h.set64(persistentID, at: 0xA8)
        h.set8(2, at: 0xA4)             // no artwork
        h.set8(1, at: 0xB2)             // no "unplayed" dot
        h.set32(1, at: 0xD0)            // audio
        h.set32(0x8080_8080, at: 0x134) // constants seen in every reference database
        h.set32(0x0000_8080, at: 0x138)
        h.set32(1, at: 0x168)
        header = h
        objects = []
    }

    /// Makes the header at least this long, with zeros. iTunes' own headers are longer than ours, and all tracks of one database should agree.
    mutating func padHeader(to length: Int) {
        guard length > header.count else { return }
        header += [UInt8](repeating: 0, count: length - header.count)
        header.set32(UInt32(length), at: 4)
    }

    init(header: [UInt8], objects: [DataObject], trailing: [UInt8]) { self.header = header; self.objects = objects; self.trailing = trailing }

    // MARK: Identity and state

    public internal(set) var id: UInt32 { get { header.u32(0x10) } set { header.set32(newValue, at: 0x10) } }
    /// The 64-bit "dbid". Ties the track to its artwork and to jacket's own record.
    public var persistentID: UInt64 { header.u64(0x70) }
    public var isVisible: Bool { header.u32(0x14) == 1 }
    public var mediaType: UInt32 { header.u32(0xD0) }

    /// Rating in fifths of 100: 20 per star.
    public var rating: UInt8 { get { header.u8(0x1F) } set { header.set8(newValue, at: 0x1F) } }
    public var playCount: UInt32 { get { header.u32(0x50) } set { header.set32(newValue, at: 0x50); header.set32(newValue, at: 0x54) } }
    public var lastPlayed: PodTime { get { .init(seconds: header.u32(0x58)) } set { header.set32(newValue.seconds, at: 0x58) } }
    public var dateModified: PodTime { get { .init(seconds: header.u32(0x20)) } set { header.set32(newValue.seconds, at: 0x20) } }
    public var dateAdded: PodTime { get { .init(seconds: header.u32(0x68)) } set { header.set32(newValue.seconds, at: 0x68) } }
    public var bookmark: UInt32 { get { header.u32(0x6C) } set { header.set32(newValue, at: 0x6C) } }
    /// libgpod and the wiki keep the skip count here; a reading of firmware 2.0.1 says the total is at 0x98.
    /// Until a real iPod decides it, additions go to both.
    public var skipCount: UInt32 { header.u32(0x9C) }
    public var lastSkipped: PodTime { get { .init(seconds: header.u32(0xA0)) } set { header.set32(newValue.seconds, at: 0xA0) } }
    mutating func addSkips(_ n: UInt32) {
        for o in [0x98, 0x9C] { header.set32(header.u32(o).addingReportingOverflow(n).partialValue, at: o) }
    }

    /// Path relative to the volume, such as "iPod_Control/Music/F07/ABCD.m4a".
    public var path: String {
        get {
            let t = objects.text(DataObject.Kind.location)
            return (t.hasPrefix(":") ? String(t.dropFirst()) : t).replacingOccurrences(of: ":", with: "/")
        }
        set { objects.setText(":" + newValue.replacingOccurrences(of: "/", with: ":"), DataObject.Kind.location) }
    }

    // MARK: Groups and artwork

    var albumID: UInt32 { get { header.u32(0x120) } set { header.set32(newValue, at: 0x120) } }
    var artistID: UInt32 { get { header.u32(0x1E0) } set { header.set32(newValue, at: 0x1E0) } }
    var composerID: UInt32 { get { header.u32(0x1F4) } set { header.set32(newValue, at: 0x1F4) } }
    /// Id of the image in the ArtworkDB, 0 for none.
    public var artworkID: UInt32 { header.u32(0x160) }
    public var hasArtwork: Bool { header.u8(0xA4) == 1 }

    /// Points the track at an image, or at none.
    public mutating func setArtwork(id: UInt32, sourceSize: Int) {
        header.set32(id, at: 0x160)
        header.set8(id == 0 ? 2 : 1, at: 0xA4)
        header.set16(id == 0 ? 0 : 1, at: 0x7C)
        header.set32(id == 0 ? 0 : UInt32(clamping: sourceSize), at: 0x80)
    }

    // MARK: Tags

    public var tags: TrackTags {
        get {
            typealias K = DataObject.Kind
            var t = TrackTags()
            t.title = objects.text(K.title); t.artist = objects.text(K.artist); t.album = objects.text(K.album)
            t.albumArtist = objects.text(K.albumArtist); t.genre = objects.text(K.genre); t.composer = objects.text(K.composer)
            t.comment = objects.text(K.comment); t.grouping = objects.text(K.grouping)
            t.sortTitle = objects.text(K.sortTitle); t.sortArtist = objects.text(K.sortArtist); t.sortAlbum = objects.text(K.sortAlbum)
            t.sortAlbumArtist = objects.text(K.sortAlbumArtist); t.sortComposer = objects.text(K.sortComposer)
            t.trackNumber = Int(header.u32(0x2C)); t.trackTotal = Int(header.u32(0x30))
            t.discNumber = Int(header.u32(0x5C)); t.discTotal = Int(header.u32(0x60))
            t.year = Int(header.u32(0x34)); t.isCompilation = header.u8(0x1E) != 0
            return t
        }
        set {
            typealias K = DataObject.Kind
            let t = newValue, old = tags
            // Let the database find the right album and artist entry again.
            if (t.album, t.albumArtist, t.artist, t.isCompilation) != (old.album, old.albumArtist, old.artist, old.isCompilation) { albumID = 0 }
            if t.artist != old.artist { artistID = 0 }
            for (text, kind) in [
                (t.title, K.title), (t.artist, K.artist), (t.album, K.album), (t.albumArtist, K.albumArtist), (t.genre, K.genre),
                (t.composer, K.composer), (t.comment, K.comment), (t.grouping, K.grouping), (t.sortTitle, K.sortTitle),
                (t.sortArtist, K.sortArtist), (t.sortAlbum, K.sortAlbum), (t.sortAlbumArtist, K.sortAlbumArtist), (t.sortComposer, K.sortComposer),
            ] { objects.setText(text, kind) }
            for (n, o) in [(t.trackNumber, 0x2C), (t.trackTotal, 0x30), (t.discNumber, 0x5C), (t.discTotal, 0x60), (t.year, 0x34)] {
                header.set32(UInt32(clamping: n), at: o)
            }
            header.set8(t.isCompilation ? 1 : 0, at: 0x1E)
        }
    }

    // MARK: Audio

    public var fileSize: Int { Int(header.u32(0x24)) }
    public var milliseconds: Int { Int(header.u32(0x28)) }
    public var kilobitsPerSecond: Int { Int(header.u32(0x38)) }
    public var sampleRate: Int { Int(header.u32(0x3C) >> 16) }
    public var fileTypeName: String { objects.text(DataObject.Kind.fileType) }

    public var gapless: GaplessInfo? {
        guard header.u16(0x100) == 1 else { return nil }
        return GaplessInfo(encoderDelay: Int(header.u32(0xB8)), padding: Int(header.u32(0xC8)), sampleCount: Int(clamping: header.u64(0xBC)),
                           mp3PayloadSize: Int(clamping: header.u64(0xF8)))
    }

    public mutating func setAudio(_ a: AudioProperties) {
        let mp3 = a.codec == .mp3 || a.codec == .mp3VariableRate
        header.set32(mp3 ? 0x4D50_3320 : 0x4D34_4120, at: 0x18)     // "MP3 " or "M4A "
        header.set8(a.codec == .mp3VariableRate ? 1 : 0, at: 0x1C)
        header.set8(mp3 ? 1 : 0, at: 0x1D)
        header.set32(UInt32(clamping: a.fileSize), at: 0x24)
        header.set32(UInt32(clamping: a.fileSize), at: 0x12C)
        header.set32(UInt32(clamping: a.milliseconds), at: 0x28)
        header.set32(UInt32(clamping: a.kilobitsPerSecond), at: 0x38)
        header.set32(UInt32(clamping: min(a.sampleRate, 0xFFFF) << 16), at: 0x3C)
        header.set32(Float32(a.sampleRate).bitPattern, at: 0x88)
        header.set16(a.codec == .appleLossless ? 0 : 0xFFFF, at: 0x7E)
        header.set16(mp3 ? 0x0C : a.codec == .aac ? 0x33 : 0, at: 0x90)
        header.set32(mp3 ? 1 : 0, at: 0xCC)
        header.set32(UInt32(clamping: a.gapless?.encoderDelay ?? 0), at: 0xB8)
        header.set64(UInt64(clamping: a.gapless?.sampleCount ?? 0), at: 0xBC)
        header.set32(UInt32(clamping: a.gapless?.padding ?? 0), at: 0xC8)
        header.set64(UInt64(clamping: a.gapless?.mp3PayloadSize ?? 0), at: 0xF8)
        header.set16(a.gapless == nil ? 0 : 1, at: 0x100)
        objects.setText(mp3 ? "MPEG audio file" : a.codec == .aac ? "AAC audio file" : "Apple Lossless audio file", DataObject.Kind.fileType)
    }

    // MARK: Bytes

    static func read(_ r: inout ChunkReader) throws -> Track {
        var (header, body) = try r.chunk("mhit", minimumHeader: 0x9C)
        let objects = try DataObject.read(&body, count: header.u32(0x0C))
        return Track(header: header, objects: objects, trailing: body.rest())
    }

    func write(to out: inout [UInt8]) {
        var h = header
        h.set32(UInt32(objects.count), at: 0x0C)
        h.set32(UInt32(header.count + objects.reduce(trailing.count) { $0 + $1.bytes.count }), at: 8)
        out += h
        for o in objects { out += o.bytes }
        out += trailing
    }
}
