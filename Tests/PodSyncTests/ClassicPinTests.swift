import Foundation
@testable import PodDB
import PodDevice
@testable import PodSync
import Testing
import TestSupport

/// Holds what jacket writes to an iPod classic in place. The values were taken before jacket learned about other models.
/// If one of them changes, the classic gets something it didn't get before; that has to be on purpose.
@Suite struct ClassicPinTests {
    static func hash(_ bytes: [UInt8]) -> String { String(DurableFiles.sha256(bytes).prefix(16)) }

    @Test func theDatabaseAlone() throws {
        var db = Sample.database(120)
        let fresh = Self.hash(try db.serialized(signedFor: Sample.guid))
        #expect(fresh == "97f6332ac911b1f9")
        try db.updateTrack(persistentID: 0x1005) { $0.setArtwork(id: 100, sourceSize: 1234); $0.tags.album = "Another" }
        db.removeTracks(persistentIDs: [0x1001, 0x1040])
        let changed = Self.hash(try db.serialized(signedFor: Sample.guid))
        #expect(changed == "0cafc3f4cc6179c6")
    }

    @Test func theFormats() throws {
        #expect(ArtworkFormat.classic.map { "\($0.id) \($0.side) \($0.bytesPerRow)" } == ["1055 128 256", "1060 320 640", "1061 55 112"])
        let pixels = try Thumbnail.render(FakeLibrary.red)
        #expect(pixels.keys.sorted().map { Self.hash(pixels[$0]!) } == ["c6e7ca137fe470d1", "8f3d36f33ece56a3", "a233008db271921d"])
    }

    /// Two whole syncs. Random numbers, dates and what the system's encoder decides are made equal first.
    @Test func wholeSyncs() async throws {
        let b = try Bench(), steps = Steps()
        b.options.step = steps.add
        try await b.sync()
        let first = try Self.normalized(b)
        #expect(first == ["dc47eeec313eed7a", "cd0a27e7bcf71f9f", "267ee429b08c6a20", "F1055_1.ithmb 218ee1cad5ad36b4", "F1060_1.ithmb 9c1f56c6411175f5", "F1061_1.ithmb a20908e03a045ec6"])
        try FakeLibrary.change(at: b.root)
        try await b.sync()
        let second = try Self.normalized(b)
        #expect(second == ["6f902eda7d4685e8", "1696027e6713fdf3", "417fc83e312c8290", "F1055_1.ithmb ead5f7ac1c4e183f", "F1060_1.ithmb 960cf57151e882b4", "F1061_1.ithmb d2c4e2c48d718fa7"])
        let order = Self.hash(Array(steps.names.joined(separator: "\n").utf8))
        #expect(order == "b74d9d1f456ec8d3", "\(steps.names)")
    }

    final class Steps: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var names: [String] = []
        /// Without the random part of file names.
        func add(_ s: String) { lock.withLock { names.append(s.replacing(/[A-Z2-9]{6}\.(m4a|mp3)/) { "x.\($0.1)" }) } }
    }

    /// Music database, artwork database and pixel files, each as a hash.
    static func normalized(_ b: Bench) throws -> [String] {
        let layout = b.pod.layout
        var db = try b.database, art = try ArtworkDatabase(parsing: DurableFiles.contents(layout.artworkDatabase))
        // Order of the songs as written, by title.
        let names = Dictionary(uniqueKeysWithValues: db.tracks.enumerated().map { ($1.persistentID, UInt64($0 + 1)) })
        for image in art.images { art.setTrack(names[image.trackID] ?? 0, forImage: image.id) }
        for i in db.sections.indices {
            switch db.sections[i].body {
            case .groups(let tag, let h, var list):
                for j in list.indices { list[j].representative = names[list[j].representative] ?? 0 }
                db.sections[i].body = .groups(tag: tag, listHeader: h, list)
            case .playlists(let h, var lists):
                for j in lists.indices { for k in lists[j].items.indices { lists[j].items[k].header.set32(0, at: 0x1C) } }
                db.sections[i].body = .playlists(listHeader: h, lists)
            default: break
            }
        }
        var tracks: [[UInt8]] = []
        for t in db.tracks {
            var t = t
            let number = names[t.persistentID]!
            for o in [0x70, 0xA8] { t.header.set64(number, at: o) }
            // Dates, then sizes, bit rate.
            for o in [0x20, 0x68, 0x24, 0x12C, 0x38] { t.header.set32(0, at: o) }
            t.path = "x." + (t.path as NSString).pathExtension
            var out: [UInt8] = []
            t.write(to: &out)
            tracks.append(out)
        }
        // The rest of the database, with the tracks taken out: their bytes are in the first hash.
        var rest: [UInt8] = db.header
        for r in [0x08..<0x0C, 0x58..<0x6C] { for i in r { rest[i] = 0 } }
        for s in db.sections {
            rest += s.header
            switch s.body {
            case .tracks(let h): rest += h
            case .playlists(let h, let lists): rest += h; for p in lists { p.write(to: &rest) }
            case .groups(_, let h, let groups): rest += h; for g in groups { g.write(to: &rest) }
            case .other(let raw): rest += raw
            }
            rest += s.trailing
        }
        let pixels = try FileManager.default.contentsOfDirectory(atPath: layout.artwork.path).filter { $0.hasSuffix(".ithmb") }.sorted()
        return try [hash(tracks.flatMap(\.self)), hash(rest), hash(art.serialized())] + pixels.map { "\($0) \(hash(try DurableFiles.contents(layout.artwork.appending(path: $0))))" }
    }
}
