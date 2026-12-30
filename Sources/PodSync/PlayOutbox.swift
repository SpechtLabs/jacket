import Foundation
import PodDB
import PodDevice

/// What was played and rated on an iPod between two syncs, on its way to the library's server.
public struct PlayBatch: Sendable, Codable, Hashable, Identifiable {
    public struct Song: Sendable, Codable, Hashable {
        /// The server's name for the song.
        public var id: String, title: String
        public var plays: Int
        /// The iPod only remembers when a song was played last.
        public var lastPlayed: Date?
        /// 0 to 5 stars; nil if it didn't change.
        public var rating: Int?
        /// How often the server had counted the song when jacket began to report it. If the answer gets lost, this tells
        /// whether the plays arrived.
        public var countBefore: Int?
        public var isDone = false
        public init(id: String, title: String, plays: Int, lastPlayed: Date?, rating: Int?) { self.id = id; self.title = title; self.plays = plays; self.lastPlayed = lastPlayed; self.rating = rating }
    }
    /// Hash of the iPod's file, so that one file never counts twice.
    public var id: String
    public var pod: String
    /// The server's address.
    public var place: String
    public var songs: [Song]
    /// The counts are safely in the iPod's own database, so its file is done with.
    public var isConfirmed = false
    public init(id: String, pod: String, place: String, songs: [Song]) { self.id = id; self.pod = pod; self.place = place; self.songs = songs }

    public var open: [Song] { songs.filter { !$0.isDone } }
}

/// Plays and ratings wait here, on the Mac, until the server has them. A batch is written before the iPod is changed and
/// counts from the moment the iPod has saved the same plays. Whatever gets interrupted, nothing is lost and nothing counts twice.
public struct PlayOutbox: Sendable {
    public let folder: URL
    public init(folder: URL) { self.folder = folder }

    private func file(_ b: PlayBatch) -> URL { folder.appending(path: "\(b.pod)-\(b.id.prefix(16)).json") }
    private func all() -> [PlayBatch] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }
            .compactMap { try? JSONDecoder().decode(PlayBatch.self, from: Data(contentsOf: $0)) }
    }

    public func save(_ b: PlayBatch) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try DurableFiles.replace(file(b), with: [UInt8](JSONEncoder().encode(b)), step: { _ in })
    }
    public func remove(_ b: PlayBatch) throws { try DurableFiles.remove(file(b)) }

    func add(_ b: PlayBatch) throws { try save(b) }
    func confirm(_ id: String, of guid: FireWireGUID) throws {
        for var b in all() where b.id == id && b.pod == guid.description { b.isConfirmed = true; try save(b) }
    }
    /// Decides about batches of a sync that was cut off: `isSaved` says whether the iPod has the plays of a file.
    func settle(_ guid: FireWireGUID, isSaved: (String) -> Bool) throws {
        for var b in all() where b.pod == guid.description && !b.isConfirmed {
            if isSaved(b.id) { b.isConfirmed = true; try save(b) } else { try remove(b) }
        }
    }

    /// What may be reported to a server.
    public func waiting(for place: String) -> [PlayBatch] { all().filter { $0.isConfirmed && $0.place == place } }
}
