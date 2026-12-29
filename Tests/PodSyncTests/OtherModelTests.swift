import Foundation
import Library
@testable import PodDB
@testable import PodDevice
@testable import PodSync
import Testing
import TestSupport

/// One iPod of every generation that jacket can write to but was never tried on.
struct Experimental: Sendable, CustomTestStringConvertible {
    let number: String, generation: PodModel.Generation
    var testDescription: String { PodModel(generation).name }
    static let all: [Experimental] = [
        Experimental(number: "9244", generation: .third),
        Experimental(number: "9282", generation: .fourth),
        Experimental(number: "9829", generation: .photo),
        Experimental(number: "A002", generation: .fifth),
        Experimental(number: "A448", generation: .fifthLate),
        Experimental(number: "9160", generation: .mini1),
        Experimental(number: "9801", generation: .mini2),
        Experimental(number: "A005", generation: .nano1),
        Experimental(number: "A487", generation: .nano2),
        Experimental(number: "B261", generation: .nano3),
        Experimental(number: "B754", generation: .nano4),
    ]
}

@Suite struct OtherModelTests {
    @Test func theListIsComplete() {
        let supported = PodModel.Generation.allCases.filter { $0.capabilities != nil }
        #expect(Set(supported) == Set(Experimental.all.map(\.generation) + [.classic2007, .classic2008, .classic2009, .classicAny, .miniAny, .fifthAny]))
        // Every model either has what jacket needs or a reason why not, and only the classic counts as known to work.
        #expect(PodModel.Generation.allCases.allSatisfy { $0 == .unknown || ($0.capabilities == nil) == ($0.obstacle != nil) })
        #expect(supported.filter { !$0.capabilities!.isExperimental }.allSatisfy { $0.family == .classic })
    }

    @Test(arguments: Experimental.all) func wholeSyncs(_ m: Experimental) async throws {
        let b = try Bench(model: m.number), needs = try #require(m.generation.capabilities), foreign = try b.database.tracks
        #expect(b.pod.model.generation == m.generation)
        // Nothing happens before someone agreed.
        let untouched = try DurableFiles.contents(b.pod.layout.database)
        await #expect(throws: SyncError.needsConsent) { try await b.sync() }
        #expect(try DurableFiles.contents(b.pod.layout.database) == untouched)

        b.options.acceptsExperimental = true
        let r = try await b.sync()
        #expect(r.ending == .complete && r.added == 9 && r.coversMissing.isEmpty)
        try b.check()
        // Asked once: from here on it goes without.
        b.options.acceptsExperimental = false
        #expect(try !b.state.needsConsent && b.state.isExperimental)
        #expect(SyncPlan(b.selection(try await b.scan()), for: try b.state).isEmpty)

        var db = try b.database
        #expect(db.signatureScheme == (needs.signature == .hash58 ? 1 : 0))
        #expect((Array(db.tracks.prefix(3)) == foreign) as Bool)
        // All of these play Apple Lossless, so FLAC becomes that.
        #expect(db.tracks.first { $0.tags.title == "First 1" }?.path.hasSuffix(".m4a") == true && r.converted == 8)
        try checkPictures(b, needs, songs: 8, covers: 2)

        try FakeLibrary.change(at: b.root)
        try await b.sync()
        try b.check()
        db = try b.database
        #expect(db.tracks.count == 14 && db.tracks.contains { $0.tags.title == "Third 1" })
        try checkPictures(b, needs, songs: 10, covers: 3)
        #expect(SyncPlan(b.selection(try await b.scan()), for: try b.state).isEmpty)

        try await b.sync(without: Set(try await b.scan().tracks.map(\.path)))
        try b.check()
        #expect((try b.database.tracks == foreign) as Bool)
        try checkPictures(b, needs, songs: 0, covers: 0)
    }

    /// Sizes and number of pictures on the iPod, and whether every song that needs its own has one.
    func checkPictures(_ b: Bench, _ needs: PodCapabilities, songs: Int, covers: Int) throws {
        let layout = b.pod.layout, tracks = try b.database.tracks.filter(\.hasArtwork)
        guard !needs.artwork.isEmpty else {
            #expect(tracks.isEmpty && !FileManager.default.fileExists(atPath: layout.artworkDatabase.path))
            return
        }
        let art = try ArtworkDatabase(parsing: DurableFiles.contents(layout.artworkDatabase))
        #expect(tracks.count == songs); #expect(art.images.count == (needs.sharesArtwork ? covers : songs))
        for t in tracks {
            let image = try #require(art.image(id: t.artworkID))
            if !needs.sharesArtwork { #expect(image.trackID == t.persistentID) }
            #expect(image.thumbnails.map(\.formatID) == needs.artwork.map(\.id)); #expect(image.thumbnails.map(\.length) == needs.artwork.map(\.byteCount))
            for p in image.thumbnails {
                let pixels = try Data(contentsOf: layout.artwork.appending(path: p.file)), middle = p.offset + p.length / 2
                #expect(pixels.count >= p.offset + p.length && pixels[middle..<middle + 8].contains { $0 != 0 })
            }
        }
        // No two songs' pixels overlap.
        let places = art.images.flatMap(\.thumbnails).map { "\($0.file) \($0.offset)" }
        #expect(Set(places).count == places.count)
    }

    @Test func coversThatArentSharedCountAsSpace() async throws {
        let classic = try Bench(), video = try Bench(model: "A002"), l = try await classic.scan()
        let state = try classic.state
        var other = state
        other.model = PodModel(.fifth)
        let a = SyncPlan(classic.selection(l), for: state).space.freeAfter, c = SyncPlan(classic.selection(l), for: other).space.freeAfter
        #expect(a - c == Int64(8 * (100 * 200 + 200 * 400)))
        other.model = PodModel(.mini2)
        #expect(SyncPlan(classic.selection(l), for: other).space.freeAfter == a)
        _ = video
    }

    /// Databases from the time of these iPods have short track records and no album list.
    @Test(arguments: [0x9C, 0xF4, 0x148]) func oldRecordsGetRoomForAlbums(_ length: Int) async throws {
        let b = try Bench(foreignTracks: 0, model: "A002")
        b.options.acceptsExperimental = true
        var old = Sample.database(25)
        old.sections.removeAll { ![1, 2].contains($0.kind) }
        old.header.set32(0x0D, at: 0x10)
        var bytes = try old.serialized(signedFor: nil)
        // Cut every track record short, as it was then.
        var db = try MusicDatabase(parsing: bytes)
        bytes = db.header
        var body: [UInt8] = []
        for s in db.sections where s.kind == 1 {
            var tracks: [UInt8] = []
            for var t in db.tracks { t.header.removeSubrange(length...); t.header.set32(UInt32(length), at: 4); t.write(to: &tracks) }
            guard case .tracks(var h) = s.body else { continue }
            h.set32(UInt32(db.tracks.count), at: 8)
            var sh = s.header
            sh.set32(UInt32(sh.count + h.count + tracks.count), at: 8)
            body += sh + h + tracks
        }
        for s in db.sections where s.kind == 2 {
            guard case .playlists(var h, let lists) = s.body else { continue }
            var out: [UInt8] = []
            for p in lists { p.write(to: &out) }
            h.set32(UInt32(lists.count), at: 8)
            var sh = s.header
            sh.set32(UInt32(sh.count + h.count + out.count), at: 8)
            body += sh + h + out
        }
        bytes.set32(2, at: 0x14)
        bytes += body
        bytes.set32(UInt32(bytes.count), at: 8)
        db = try MusicDatabase(parsing: bytes)
        #expect(db.tracks.count == 25 && db.tracks.allSatisfy { $0.header.count == length })
        try Data(bytes).write(to: b.pod.layout.database)
        for t in db.tracks { try Data(count: t.fileSize).write(to: b.pod.layout.file(t.path)!) }

        try await b.sync()
        try b.check()
        let new = try b.database
        #expect(Set(new.tracks.map(\.header.count)) == [Track.newHeaderLength] && new.version == 0x30)
        // Same songs, and every album has its own number.
        #expect((new.tracks.prefix(25).map(\.tags) == db.tracks.map(\.tags)) as Bool)
        #expect(new.tracks.prefix(25).map(\.path) == db.tracks.map(\.path) && new.tracks.prefix(25).map(\.persistentID) == db.tracks.map(\.persistentID))
        #expect(new.tracks.allSatisfy { $0.albumID != 0 || $0.tags.album.isEmpty })
        #expect(Set(new.tracks.map(\.albumID)).count == Set(new.tracks.map { $0.tags.album + "\n" + $0.tags.albumArtist }).count)
    }

    @Test func oldPicturesKeepTheirTracks() throws {
        var db = Sample.database(2)
        try db.updateTrack(persistentID: 0x1001) { $0.setArtwork(id: 0, sourceSize: 0); $0.header.set8(1, at: 0xA4) }
        db.linkArtwork([0x1001: 120, 0x1002: 121])
        #expect(db.tracks.map(\.artworkID) == [120, 0])
    }

    @Test func refusals() throws {
        let s = Scratch()
        for (number, g) in [("8541", PodModel.Generation.first), ("8737", .second), ("C031", .nano5), ("C525", .nano6), ("D475", .nano7), ("9724", .shuffle1), ("A947", .shuffle2), ("C306", .shuffle3), ("C584", .shuffle4)] {
            let pod = try FakePod.make(at: s.folder(number), model: number)
            #expect(pod.model.generation == g)
            #expect(throws: GateError.unsupportedGeneration(g)) { try WriteAccess.checking(pod) }
            #expect(throws: GateError.unsupportedGeneration(g)) { try WriteAccess.initializing(pod, named: "x") }
            let store = BackupStore(folder: s.folder("backups")), backup = try store.create(of: pod)
            #expect(throws: GateError.unsupportedGeneration(g)) { try store.restore(backup, to: pod) }
            #expect(g.refusal.contains(PodModel(g).name))
        }
    }

    @Test(arguments: Experimental.all) func theGateIsTheSame(_ m: Experimental) throws {
        let s = Scratch(), pod = try FakePod.make(at: s.url, model: m.number), database = pod.layout.database, good = try DurableFiles.contents(database)
        _ = try WriteAccess.checking(pod)
        // Signed for the other kind of model, or for another iPod.
        var bytes = good
        if m.generation.capabilities!.signature == .none {
            try Hash58.sign(&bytes, guid: Sample.guid)
            try Data(bytes).write(to: database)
            #expect(throws: GateError.unsupportedSignature(1)) { try WriteAccess.checking(pod) }
        } else {
            bytes[0x30] = 0
            try Data(bytes).write(to: database)
            #expect(throws: GateError.unsupportedSignature(0)) { try WriteAccess.checking(pod) }
            bytes = good; bytes[0x60] ^= 1
            try Data(bytes).write(to: database)
            #expect(throws: GateError.signatureMismatch) { try WriteAccess.checking(pod) }
        }
        // Something in it that jacket doesn't reproduce.
        bytes = good
        bytes[try #require(bytes.indices.first { bytes[$0...].starts(with: Array("mhip".utf8)) }) + 0x0C] = 9
        if m.generation.capabilities!.signature == .hash58 { try Hash58.sign(&bytes, guid: Sample.guid) }
        try Data(bytes).write(to: database)
        #expect { try WriteAccess.checking(pod) } throws: { if case GateError.notReproducible = $0 { true } else { false } }
        // jacket doesn't make the first database here, but it does finish a replacement of its own.
        try FileManager.default.removeItem(at: database)
        #expect(throws: GateError.needsFinderSetup) { try WriteAccess.checking(pod) }
        #expect(throws: GateError.needsFinderSetup) { try WriteAccess.initializing(pod, named: "x") }
        try Data(good).write(to: database.appendingPathExtension("jacket-tmp"))
        #expect(throws: GateError.unfinishedReplacement) { try WriteAccess.checking(pod) }
        #expect(try WriteAccess.checking(pod, lockingIn: Scratch().folder("work")).databaseHash == DurableFiles.sha256(good))
    }
}
