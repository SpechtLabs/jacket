import Foundation
import Library
import PodDevice
import PodSync
import TestSupport
@testable import JacketModel

func song(_ path: String, _ title: String? = nil, album: String = "Album", artist: String = "Artist", number: Int = 1, year: Int = 2000, seconds: Double = 200, codec: LibraryCodec = .flac, bits: Int = 16, recording: String = "") -> LibraryTrack {
    var t = LibraryTags()
    t.title = title ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    t.artist = artist; t.albumArtist = artist; t.album = album; t.trackNumber = number; t.year = year; t.recordingID = recording
    return LibraryTrack(path: path, size: 30_000_000, modified: 0, format: LibraryFormat(codec: codec, sampleRate: 44100, channels: 2, bitsPerSample: codec == .flac ? bits : nil, sampleCount: Int(seconds * 44100), kilobitsPerSecond: codec == .flac ? 900 : 320), tags: t, cover: nil, audioID: path)
}

func library(_ tracks: [LibraryTrack]) -> Library { Library(root: URL(filePath: "/library", directoryHint: .isDirectory), tracks: tracks) }

func onPod(_ t: LibraryTrack, _ id: UInt64, size: Int = 25_000_000) -> PodTrack {
    PodTrack(persistentID: id, title: t.tags.title, artist: t.tags.artist, album: t.tags.album, albumArtist: t.tags.albumArtist, path: "F00/\(id).m4a", size: size,
             record: RecordEntry(t, persistentID: id, coverHash: nil, added: Date(timeIntervalSince1970: 1_700_000_000)))
}

/// Waits for something that happens on other tasks.
/// The limit is for what hangs. On a slow Mac all the tests share the main thread, and what takes a second alone takes a minute.
@MainActor func wait(_ seconds: Double = 240, until done: () -> Bool) async -> Bool {
    let end = Date.now.addingTimeInterval(seconds)
    while Date.now < end { if done() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
    return done()
}

extension AppModel {
    func note(_ id: String) -> Note? { notes.first { $0.id == id } }
    func album(_ title: String) -> Album { catalog.artists.flatMap(\.albums).first { $0.title == title }! }
}

/// Every file below a folder with its content.
func content(_ folder: URL) -> [String: Data] {
    var out: [String: Data] = [:]
    for case let u as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)! { if let d = try? Data(contentsOf: u) { out[u.path] = d } }
    return out
}
