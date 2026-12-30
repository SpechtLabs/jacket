import Convert
import CryptoKit
import Foundation
import Library
import PodDB
import PodDevice

/// What jacket remembers about a track it put on an iPod.
public struct RecordEntry: Sendable, Codable, Hashable {
    public var persistentID: UInt64
    /// Path in the library, relative to its folder.
    public var source: String
    public var audioID: String
    public var tagsHash: String
    public var coverHash: String?
    public var sourceCodec: LibraryCodec
    /// Names to find the same recording again in a better copy.
    public var recordingID: String, releaseID: String
    public var added: Date
    /// The server's name for the song, if the library is on one.
    public var songID: String?

    /// The entry for a library track as it is now. `coverHash` is what was put on the iPod, which may lag behind the library.
    public init(_ track: LibraryTrack, persistentID: UInt64, coverHash: String?, added: Date) {
        self.persistentID = persistentID; self.coverHash = coverHash; self.added = added
        songID = track.songID
        source = track.path; audioID = track.audioID; tagsHash = track.tags.podHash; sourceCodec = track.format.codec
        recordingID = track.tags.recordingID; releaseID = track.tags.releaseID
    }
}

/// A playlist that jacket put on the iPod.
public struct PlaylistEntry: Sendable, Codable, Hashable { public var source: String, persistentID: UInt64 }

/// Everything jacket remembers about an iPod. Lives on the iPod, next to the database it describes.
public struct PodRecord: Sendable, Codable, Hashable {
    public var libraryRoot: String?
    public var lastSync: Date?
    public var entries: [RecordEntry] = []
    /// The playlists that jacket keeps. Nil in records from before it did. All others are somebody else's.
    public var playlists: [PlaylistEntry]?
    /// Hashes of files from the iPod (play counts, On-The-Go playlists) that are already in the database but may not be cleared away yet.
    var imported: Set<String> = []
}

/// The record's file. It holds the record for the database before and after a commit, each with that database's hash.
/// Whichever database is on the iPod after an interruption, its record is there.
struct RecordFile: Codable {
    struct Generation: Codable { var databaseHash: String; var record: PodRecord }
    var version = 1
    var generations: [Generation]

    static func url(_ layout: PodLayout) -> URL { layout.jacket.appending(path: "record.json") }

    static func load(_ layout: PodLayout, databaseHash: String, database: MusicDatabase) -> PodRecord {
        guard let data = try? Data(contentsOf: url(layout)), let file = try? JSONDecoder().decode(RecordFile.self, from: data), file.version == 1 else { return PodRecord() }
        let present = Set(database.tracks.map(\.persistentID))
        var record: PodRecord
        if let match = file.generations.last(where: { $0.databaseHash == databaseHash }) { record = match.record } else {
            // Someone else changed the database. Tracks that are still in it under jacket's ids are still jacket's.
            record = file.generations.last?.record ?? PodRecord()
            let known = Set(record.entries.map(\.persistentID))
            for g in file.generations.dropLast() { record.entries += g.record.entries.filter { !known.contains($0.persistentID) } }
            record.imported = []
        }
        record.entries.removeAll { !present.contains($0.persistentID) }
        return record
    }

    func bytes() throws -> [UInt8] { [UInt8](try JSONEncoder().encode(self)) }
}

/// Files touched since the last commit, written down before they're touched. After an interruption, those the
/// database doesn't mention are leftovers.
struct Journal: Codable {
    var started: Date
    /// Changes in the whole sync, and how many were done before this batch.
    var total: Int, done: Int
    var files: [String] = []
    var adding: [UInt64] = [], removing: [UInt64] = []

    static func url(_ layout: PodLayout) -> URL { layout.jacket.appending(path: "journal.json") }
    static func load(_ layout: PodLayout) -> Journal? { (try? Data(contentsOf: url(layout))).flatMap { try? JSONDecoder().decode(Journal.self, from: $0) } }
    func save(_ layout: PodLayout, step: StepHook) throws { try DurableFiles.replace(Self.url(layout), with: [UInt8](JSONEncoder().encode(self)), step: step) }

    func progress(in database: MusicDatabase) -> Int {
        let present = Set(database.tracks.map(\.persistentID))
        return min(total, done + adding.count { present.contains($0) } + removing.count { !present.contains($0) })
    }
}

/// A sync that didn't end properly.
public struct Interruption: Sendable, Codable, Hashable {
    public var started: Date
    /// Changes that are safely on the iPod, of all that were planned.
    public var done: Int, total: Int
    /// Half-copied files that are, or were, lying around.
    public var leftovers: [String]
    public init(started: Date, done: Int, total: Int, leftovers: [String]) { self.started = started; self.done = done; self.total = total; self.leftovers = leftovers }
}

/// A track on the iPod.
public struct PodTrack: Sendable, Codable, Hashable, Identifiable {
    public var persistentID: UInt64
    public var title: String, artist: String, album: String, albumArtist: String
    public var path: String, size: Int
    /// Nil for music that jacket didn't put there.
    public var record: RecordEntry?
    public init(persistentID: UInt64, title: String, artist: String, album: String, albumArtist: String, path: String, size: Int, record: RecordEntry?) {
        self.persistentID = persistentID; self.title = title; self.artist = artist; self.album = album; self.albumArtist = albumArtist
        self.path = path; self.size = size; self.record = record
    }
    public var id: UInt64 { persistentID }
}

/// A playlist on the iPod.
public struct PodPlaylist: Sendable, Codable, Hashable {
    public var persistentID: UInt64, name: String
    /// Persistent ids of its tracks.
    public var tracks: [UInt64]
    /// Which one of the library's it is. Nil for those that jacket didn't make.
    public var source: String?
    public init(persistentID: UInt64, name: String, tracks: [UInt64], source: String?) { self.persistentID = persistentID; self.name = name; self.tracks = tracks; self.source = source }
}

/// What's on an iPod. Can be stored on the Mac, to plan while the iPod is away.
public struct PodState: Sendable, Codable, Hashable {
    public var guid: FireWireGUID?
    public var name: String
    public var modelName: String
    /// Which iPod it is. Nil in states saved before jacket knew that.
    public var model: PodModel?
    public var capacity: Int64, freeSpace: Int64
    public var tracks: [PodTrack]
    /// Nil in states saved before jacket knew about playlists.
    public var playlists: [PodPlaylist]?
    /// What was played and rated on the iPod since the last sync.
    public var news: PlayCountSummary?
    public var libraryRoot: String?
    public var lastSync: Date?
    public var interruption: Interruption?
    /// Identifies the database this was read from.
    public var databaseHash: String
    public var readAt: Date

    public var jacketTracks: [PodTrack] { tracks.filter { $0.record != nil } }
    public var otherTracks: [PodTrack] { tracks.filter { $0.record == nil } }
    /// jacket's support for this model was never tried on a device.
    public var isExperimental: Bool { model?.generation.capabilities?.isExperimental ?? false }
    /// The person has to agree before the first sync with such a model.
    public var needsConsent: Bool { isExperimental && lastSync == nil && !tracks.contains { $0.record != nil } }

    public init(guid: FireWireGUID?, name: String, modelName: String, capacity: Int64, freeSpace: Int64, tracks: [PodTrack], libraryRoot: String? = nil,
                lastSync: Date? = nil, interruption: Interruption? = nil, databaseHash: String = "", readAt: Date = .now, model: PodModel? = nil) {
        self.guid = guid; self.name = name; self.modelName = modelName; self.capacity = capacity; self.freeSpace = freeSpace; self.tracks = tracks
        self.libraryRoot = libraryRoot; self.lastSync = lastSync; self.interruption = interruption; self.databaseHash = databaseHash; self.readAt = readAt; self.model = model
    }

    /// Reads an iPod's database and jacket's record. Changes nothing and needs no permission to write.
    public init(reading pod: Pod) throws {
        let bytes = try DurableFiles.contents(pod.layout.database), database = try MusicDatabase(parsing: bytes)
        self.init(pod: pod, database: database, hash: DurableFiles.sha256(bytes))
    }

    init(pod: Pod, database: MusicDatabase, hash: String) {
        let saved = RecordFile.load(pod.layout, databaseHash: hash, database: database)
        let entries = Dictionary(saved.entries.map { ($0.persistentID, $0) }, uniquingKeysWith: { a, _ in a })
        guid = pod.guid
        name = database.deviceName.isEmpty ? pod.volumeName : database.deviceName
        modelName = pod.modelName
        model = pod.model
        capacity = pod.capacity
        freeSpace = pod.currentFreeSpace()
        tracks = database.tracks.map { t in
            let g = t.tags
            return PodTrack(persistentID: t.persistentID, title: g.title, artist: g.artist, album: g.album, albumArtist: g.albumArtist, path: t.path, size: t.fileSize, record: entries[t.persistentID])
        }
        let ids = Dictionary(database.tracks.map { ($0.id, $0.persistentID) }, uniquingKeysWith: { a, _ in a })
        let sources = Dictionary((saved.playlists ?? []).map { ($0.persistentID, $0.source) }, uniquingKeysWith: { a, _ in a })
        playlists = database.playlists.filter { !$0.isMaster }.map { p in PodPlaylist(persistentID: p.persistentID, name: p.name, tracks: p.trackIDs.compactMap { ids[$0] }, source: sources[p.persistentID]) }
        // Counts that are in the database already don't count twice.
        if let bytes = try? DurableFiles.contents(pod.layout.playCounts), !saved.imported.contains(DurableFiles.sha256(bytes)), let counts = try? PlayCounts(parsing: bytes) {
            var copy = database
            news = try? copy.merge(counts)
        }
        libraryRoot = saved.libraryRoot
        lastSync = saved.lastSync
        databaseHash = hash
        readAt = .now
        interruption = Journal.load(pod.layout).map { j in
            Interruption(started: j.started, done: j.progress(in: database), total: j.total, leftovers: Recovery.leftovers(j, pod.layout, database))
        }
    }
}

enum Recovery {
    /// Files from the journal that the database doesn't use, whole or half-copied.
    static func leftovers(_ journal: Journal, _ layout: PodLayout, _ database: MusicDatabase) -> [String] {
        // FAT and HFS+ don't tell upper from lower case.
        let used = Set(database.tracks.map { $0.path.lowercased() })
        return journal.files.filter { p in
            guard !used.contains(p.lowercased()), let url = layout.file(p) else { return false }
            return [url, url.appendingPathExtension("jacket-tmp")].contains { FileManager.default.fileExists(atPath: $0.path) }
        }
    }

    static func clean(_ files: [String], _ layout: PodLayout, step: StepHook) throws {
        for p in files {
            guard let url = layout.file(p) else { continue }
            step("clean \(url.lastPathComponent)")
            try DurableFiles.remove(url.appendingPathExtension("jacket-tmp"))
            try DurableFiles.remove(url)
        }
    }
}

extension LibraryTags {
    /// Changes when something the iPod shows or sorts by changes.
    var podHash: String {
        let parts = [title, artist, album, albumArtist, genre, composer, sortTitle, sortArtist, sortAlbum, sortAlbumArtist, sortComposer,
                     "\(trackNumber)/\(trackTotal)/\(discNumber)/\(discTotal)/\(year)/\(isCompilation)"]
        return SHA256.hash(data: Data(parts.joined(separator: "\u{1F}").utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    var podTags: TrackTags {
        var t = TrackTags(title: title, artist: artist, album: album)
        t.albumArtist = albumArtist; t.genre = genre; t.composer = composer
        t.sortTitle = sortTitle; t.sortArtist = sortArtist; t.sortAlbum = sortAlbum; t.sortAlbumArtist = sortAlbumArtist; t.sortComposer = sortComposer
        t.trackNumber = trackNumber; t.trackTotal = trackTotal; t.discNumber = discNumber; t.discTotal = discTotal; t.year = year; t.isCompilation = isCompilation
        return t
    }
}

/// The last known state of every iPod, kept on the Mac for planning while they're away.
public struct PodStateStore: Sendable {
    public let folder: URL
    public static var standardFolder: URL { URL.applicationSupportDirectory.appending(path: "jacket/iPods", directoryHint: .isDirectory) }
    public init(folder: URL = PodStateStore.standardFolder) { self.folder = folder }

    public func save(_ state: PodState) throws {
        guard let guid = state.guid else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: folder.appending(path: "\(guid).json"), options: .atomic)
    }

    public func forget(_ guid: FireWireGUID) { try? FileManager.default.removeItem(at: folder.appending(path: "\(guid).json")) }

    /// Most recently seen first. Files that can't be read are left out.
    public func all() -> [PodState] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(PodState.self, from: Data(contentsOf: $0)) }.sorted { $0.readAt > $1.readAt }
    }
}
