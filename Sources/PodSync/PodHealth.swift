import Foundation
import PodDB
import PodDevice

/// Compares an iPod's databases with its files. Reads only.
public struct PodHealth: Sendable, Equatable {
    /// Tracks whose file is gone, by path.
    public var missing: [String] = []
    /// Files whose size differs from the database.
    public var wrongSize: [String] = []
    /// Of those: files that are shorter than the database says, and files without any content.
    public var short: [String] = [], empty: [String] = []
    /// Files in the music folders no track uses. They take up room but do no harm.
    public var unused: [String] = [], unusedSize = 0
    /// What's wrong with the pictures.
    public var artwork: [String] = []
    /// Everything the databases mention is there.
    public var isSound: Bool { missing.isEmpty && wrongSize.isEmpty && artwork.isEmpty }

    public init(of pod: Pod) throws {
        let files = FileManager.default, layout = pod.layout
        let database = try MusicDatabase(parsing: DurableFiles.contents(layout.database))
        func size(_ url: URL) -> Int? { (try? files.attributesOfItem(atPath: url.path))?[.size] as? Int }
        var used: Set<String> = []
        for t in database.tracks {
            used.insert(t.path.lowercased())
            guard let url = layout.file(t.path), let actual = size(url) else { missing.append(t.path); continue }
            if actual != t.fileSize {
                wrongSize.append(t.path)
                if actual == 0 { empty.append(t.path) } else if actual < t.fileSize { short.append(t.path) }
            }
        }
        for folder in (try? files.contentsOfDirectory(atPath: layout.music.path)) ?? [] {
            for name in (try? files.contentsOfDirectory(atPath: layout.music.appending(path: folder).path)) ?? [] where !name.hasPrefix(".") {
                let path = "iPod_Control/Music/\(folder)/\(name)"
                if !used.contains(path.lowercased()) { unused.append(path); unusedSize += size(layout.volume.appending(path: path)) ?? 0 }
            }
        }

        let shown = database.tracks.filter { $0.artworkID != 0 }
        guard files.fileExists(atPath: layout.artworkDatabase.path) else {
            if !shown.isEmpty { artwork.append("there is no artwork database") }
            return
        }
        do {
            let pictures = try ArtworkDatabase(parsing: DurableFiles.contents(layout.artworkDatabase)), ids = Set(pictures.images.map(\.id))
            for t in shown where !ids.contains(t.artworkID) { artwork.append("\(t.path) shows picture \(t.artworkID), which doesn't exist") }
            var sizes: [String: Int] = [:]
            for thumbnail in pictures.images.flatMap(\.thumbnails) {
                if sizes[thumbnail.file] == nil { sizes[thumbnail.file] = size(layout.artwork.appending(path: thumbnail.file)) ?? 0 }
                if thumbnail.offset + thumbnail.length > sizes[thumbnail.file]! { artwork.append("\(thumbnail.file) is too short") }
            }
        } catch { artwork.append("the artwork database can't be read: \(error)") }
    }
}
