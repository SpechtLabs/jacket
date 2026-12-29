import Foundation
@testable import PodDB
import Testing
import TestSupport

func fixture(_ name: String) throws -> [UInt8] {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
    return [UInt8](try Data(contentsOf: url))
}

@Suite struct Hash58Tests {
    @Test func boxesAreAES() {
        // Spot values from the tables in FIPS 197, figures 7 and 14.
        let (s, i) = Hash58.sBoxes
        #expect(s[0x00] == 0x63); #expect(s[0x53] == 0xED); #expect(s[0xFF] == 0x16); #expect(s[0x01] == 0x7C)
        #expect(i[0x63] == 0x00); #expect(i[0x00] == 0x52); #expect(i[0xFF] == 0x7D)
        #expect(Set(s).count == 256)
        #expect((0...255).allSatisfy { i[Int(s[$0])] == UInt8($0) })
    }

    @Test func acceptsLibgpodsSignature() throws {
        var db = try fixture("libgpod-iTunesDB")
        #expect(try Hash58.verify(db, guid: Sample.guid))
        #expect(try !Hash58.verify(db, guid: FireWireGUID("000A27001A2B3C4E")!))
        db[5000] ^= 1
        #expect(try !Hash58.verify(db, guid: Sample.guid))
        let before = try fixture("libgpod-iTunesDB")
        db = before
        for i in 0x58..<0x6C { db[i] = 0 }
        try Hash58.sign(&db, guid: Sample.guid)
        #expect((db == before) as Bool)
    }

    @Test func refusesOtherSchemes() throws {
        var db = try fixture("libgpod-iTunesDB")
        db[0x30] = 2
        #expect(throws: PodDBError.unsupportedSignature(scheme: 2)) { try Hash58.verify(db, guid: Sample.guid) }
        #expect(throws: PodDBError.self) { try Hash58.verify([1, 2, 3], guid: Sample.guid) }
    }

    @Test(arguments: ["", "0000000000000000", "000A27001A2B3C4", "000A27001A2B3C4D0", "000A27001A2B3C4G", "+00A27001A2B3C4D", "00 A27001A2B3C4D"])
    func refusesBadGUIDs(text: String) { #expect(FireWireGUID(text) == nil) }

    @Test func readsGUIDs() throws {
        #expect(FireWireGUID("0x000A27001A2B3C4D") == Sample.guid)
        #expect(FireWireGUID(" 000a27001a2b3c4d\0\n") == Sample.guid)
        #expect(try JSONDecoder().decode([FireWireGUID].self, from: JSONEncoder().encode([Sample.guid])) == [Sample.guid])
    }
}

@Suite struct DatabaseTests {
    @Test func unchangedDatabaseKeepsEveryByte() throws {
        let bytes = try fixture("libgpod-iTunesDB")
        var db = try MusicDatabase(parsing: bytes)
        #expect(db.tracks.count == 3)
        #expect(db.deviceName == "REF")
        #expect(db.playlists.map(\.name) == ["REF", "PL"])
        #expect((try db.serialized(signedFor: Sample.guid) == bytes) as Bool)
        #expect((try db.serialized(signedFor: nil) == bytes) as Bool)
    }

    @Test func readsLibgpodsTracks() throws {
        let t = try MusicDatabase(parsing: fixture("libgpod-iTunesDB")).tracks[2]
        #expect(t.id == 0x36)
        #expect(t.tags.title == "Song 2"); #expect(t.tags.artist == "Ünï"); #expect(t.tags.album == "Zweites"); #expect(t.tags.trackNumber == 3)
        #expect(t.path == "iPod_Control/Music/F32/libgpod575616.m4a")
        #expect(t.gapless == GaplessInfo(encoderDelay: 2112, padding: 100, sampleCount: 44100, mp3PayloadSize: 12345))
        #expect(t.sampleRate == 44100); #expect(t.milliseconds == 1000); #expect(t.fileSize == 5000); #expect(t.hasArtwork); #expect(t.artworkID == 101)
    }

    /// Our index objects for libgpod's tracks agree with the ones libgpod wrote, except that an accented letter
    /// jumps with its base letter here.
    @Test func indexesMatchLibgpods() throws {
        let db = try MusicDatabase(parsing: fixture("libgpod-iTunesDB"))
        let theirs = db.playlists[0].objects.filter { $0.kind == 52 }
        let ours = SortedIndex.objects(for: db.tracks).filter { $0.kind == 52 }
        #expect(ours.count == 5)
        #expect((Set(ours.map(\.bytes)) == Set(theirs.map(\.bytes))) as Bool)
    }

    @Test func everyFieldSurvives() throws {
        var db = Sample.database(25)
        let bytes = try db.serialized(signedFor: Sample.guid)
        #expect(try Hash58.verify(bytes, guid: Sample.guid))
        var again = try MusicDatabase(parsing: bytes)
        for (a, b) in zip(again.tracks, db.tracks) { #expect((a.header.dropFirst(16) == b.header.dropFirst(16) && a.objects == b.objects) as Bool) }
        for (n, t) in again.tracks.enumerated() {
            var expected = Sample.track(n + 1, artist: ["The Testers", "Ärger", "99 Problems"][(n + 1) % 3], album: "Album \((n + 1) / 10)")
            #expect(t.tags == expected.tags); #expect(t.path == expected.path); #expect(t.gapless == expected.gapless)
            #expect(t.persistentID == expected.persistentID); #expect(t.id == UInt32(52 + n)); #expect(t.fileSize == expected.fileSize)
            expected.rating = 80
            #expect(expected.rating == 80)
        }
        #expect(again.sectionKinds == [1, 3, 2, 4, 8, 6, 10, 5])
        #expect((try again.serialized(signedFor: Sample.guid) == bytes) as Bool)
    }

    @Test func masterPlaylistListsEveryTrackInOrder() throws {
        var db = Sample.database(30)
        db.removeTracks(persistentIDs: [0x1003, 0x1009])
        db.add(Sample.track(40))
        let read = try MusicDatabase(parsing: db.serialized(signedFor: nil))
        #expect(read.playlists[0].trackIDs == read.tracks.map(\.id))
        #expect(read.tracks.count == 29)
        #expect(Set(read.tracks.map(\.id)).count == 29)
    }

    /// What iTunes writes: longer track headers than ours, and podcasts only in their own playlist.
    @Test func podcastsStayOutOfTheMasterPlaylist() throws {
        var old = Sample.database(4)
        old.updateTracks { i, t in t.padHeader(to: 0x270); if i == 1 { t.header.set32(4, at: 0xD0) } }
        let podcast = old.tracks[1].id
        for i in old.sections.indices {
            guard case .playlists(let h, var lists) = old.sections[i].body else { continue }
            for j in lists.indices where lists[j].isMaster { lists[j].items.removeAll { $0.trackID == podcast } }
            old.sections[i].body = .playlists(listHeader: h, lists)
        }
        var db = try MusicDatabase(parsing: old.serialized(signedFor: nil))
        db.addPlaylist(named: "Podcasts", trackIDs: [podcast])
        db.add(Sample.track(40))
        let read = try MusicDatabase(parsing: db.serialized(signedFor: Sample.guid))
        #expect(read.tracks.count == 5)
        #expect(read.tracks.last?.id == podcast)
        #expect(read.playlists[0].trackIDs == read.tracks.dropLast().map(\.id))
        #expect(read.playlists[1].trackIDs == [podcast])
        let index = try #require(read.playlists[0].objects.first { $0.kind == DataObject.Kind.sortedIndex })
        #expect(index.bytes.u32(24 + 4) == 4)
        #expect(read.tracks.allSatisfy { $0.header.count == 0x270 && $0.header.u32(4) == 0x270 })
    }

    @Test func otherPlaylistsLoseOnlyRemovedTracks() throws {
        var db = Sample.database(5)
        let ids = db.tracks.map(\.id)
        db.addPlaylist(named: "Mine", trackIDs: [ids[0], ids[1], ids[1], ids[4]])
        db.removeTracks(persistentIDs: [db.tracks[0].persistentID])
        let read = try MusicDatabase(parsing: db.serialized(signedFor: nil))
        #expect(read.playlists.map(\.name) == ["Test iPod", "Mine"])
        #expect(read.playlists[1].trackIDs == [ids[1], ids[1], ids[4]])
    }

    /// Fields and sections nobody understands stay where they were.
    @Test func unknownPartsAreCarriedThroughAChange() throws {
        var db = Sample.database(3)
        var bytes = try db.serialized(signedFor: nil)
        // An unknown section at the end, unknown header fields in the file and in the second track.
        var extra = [UInt8].header("mhsd", 96); extra.set32(77, at: 0x0C); extra += Array("mystery payload!".utf8); extra.set32(UInt32(extra.count), at: 8)
        bytes += extra
        bytes.set32(UInt32(bytes.count), at: 8); bytes.set32(9, at: 0x14)
        bytes.set32(0xDEAD_BEEF, at: 0xEC)
        var changed = try MusicDatabase(parsing: bytes)
        changed.updateTracks { i, t in if i == 1 { t.header.set32(0xCAFE_F00D, at: 0x204); t.objects.append(.raw(99, body: [1, 2, 3, 4])) } }
        changed.removeTracks(persistentIDs: [0x1001])
        changed.add(Sample.track(9))
        let out = try changed.serialized(signedFor: Sample.guid)
        #expect(out.u32(0xEC) == 0xDEAD_BEEF)
        let read = try MusicDatabase(parsing: out)
        #expect(read.sectionKinds.last == 77)
        #expect(out.suffix(16).elementsEqual("mystery payload!".utf8))
        #expect(read.tracks[0].header.u32(0x204) == 0xCAFE_F00D)
        #expect(read.tracks[0].objects.contains(.raw(99, body: [1, 2, 3, 4])))
    }

    @Test func groupsFollowTheTracks() throws {
        var db = Sample.database(30)
        var read = try MusicDatabase(parsing: db.serialized(signedFor: nil))
        func groups(_ db: MusicDatabase, _ kind: UInt32) -> [TrackGroup] {
            for s in db.sections where s.kind == kind { if case .groups(_, _, let g) = s.body { return g } }
            return []
        }
        for t in read.tracks {
            let album = groups(read, 4).first { $0.id == t.albumID }, artist = groups(read, 8).first { $0.id == t.artistID }
            #expect(album?.objects.text(200) == t.tags.album); #expect(album?.objects.text(201) == t.tags.albumArtist)
            #expect(artist?.objects.text(300) == t.tags.artist)
            #expect(t.composerID != 0)
        }
        let first = read.tracks[0].persistentID
        try read.updateTrack(persistentID: first) { $0.tags.album = "Renamed"; $0.tags.artist = "Someone"; $0.tags.albumArtist = "Someone" }
        db = try MusicDatabase(parsing: read.serialized(signedFor: nil))
        #expect(groups(db, 4).contains { $0.objects.text(200) == "Renamed" && $0.id == db.tracks[0].albumID })
        db.removeTracks(persistentIDs: [first])
        db = try MusicDatabase(parsing: db.serialized(signedFor: nil))
        #expect(!groups(db, 4).contains { $0.objects.text(200) == "Renamed" }); #expect(!groups(db, 8).contains { $0.objects.text(300) == "Someone" })
    }

    @Test func textKeepsItsUnicode() throws {
        var db = Sample.database(1)
        try db.updateTrack(persistentID: 0x1001) { $0.tags.title = "Ça 夜 🎧 e\u{301}"; $0.tags.comment = "" }
        let t = try MusicDatabase(parsing: db.serialized(signedFor: nil)).tracks[0]
        #expect(t.tags.title.unicodeScalars.elementsEqual("Ça 夜 🎧 e\u{301}".unicodeScalars)); #expect(t.tags.comment.isEmpty)
        #expect(!t.objects.contains { $0.kind == DataObject.Kind.comment })
    }

    @Test func timesAreLocalSecondsSince1904() {
        let berlin = TimeZone(identifier: "Europe/Berlin")!
        #expect(PodTime(Date(timeIntervalSince1970: 0), timeZone: Sample.utc).seconds == 2_082_844_800)
        #expect(PodTime(Sample.now, timeZone: berlin).seconds - PodTime(Sample.now, timeZone: Sample.utc).seconds == 3600)
        #expect(PodTime(Sample.now, timeZone: berlin).date(timeZone: berlin) == Sample.now)
        #expect(PodTime(seconds: 0).date() == nil)
    }
}

@Suite struct IndexTests {
    func order(_ kind: SortedIndex, _ tracks: [Track]) -> [Int] {
        let o = SortedIndex.objects(for: tracks).first { $0.kind == 52 && $0.bytes.u32(0x18) == kind.rawValue }!
        return (0..<Int(o.bytes.u32(0x1C))).map { Int(o.bytes.u32(0x48 + 4 * $0)) }
    }
    func jumps(_ kind: SortedIndex, _ tracks: [Track]) -> [(UInt32, Int, Int)] {
        let o = SortedIndex.objects(for: tracks).first { $0.kind == 53 && $0.bytes.u32(0x18) == kind.rawValue }!
        return (0..<Int(o.bytes.u32(0x1C))).map { (o.bytes.u32(0x28 + 12 * $0), Int(o.bytes.u32(0x2C + 12 * $0)), Int(o.bytes.u32(0x30 + 12 * $0))) }
    }

    @Test func namesSortLikeTheMenus() {
        let sorted = ["99 Problems", "Zebra", "The Beatles", "ärger", "Apple", "beach", "(What)"].sorted { SortedIndex.Name($0) < SortedIndex.Name($1) }
        #expect(sorted == ["Apple", "ärger", "beach", "The Beatles", "Zebra", "(What)", "99 Problems"])
        #expect(!(SortedIndex.Name("The") < SortedIndex.Name("the")))
        #expect(SortedIndex.Name("Whatever", sortText: "Aardvark") < SortedIndex.Name("Apple"))
    }

    @Test func jumpTablesCoverTheList() {
        let tracks = Sample.database(100).tracks
        for kind in SortedIndex.allCases {
            #expect(order(kind, tracks).sorted() == Array(0..<100))
            var next = 0
            var seen: Set<UInt32> = []
            for (letter, start, count) in jumps(kind, tracks) { #expect(start == next); #expect(count > 0); #expect(seen.insert(letter).inserted); next += count }
            #expect(next == 100)
        }
    }

    /// Albums whose names differ only in "The" or in case must not interleave, or the iPod lists them twice.
    @Test func albumsStayInOnePiece() throws {
        var db = MusicDatabase(named: "x")
        var n = 0
        for track in 1...4 {
            for album in ["Nexus", "The Nexus", "NEXUS"] {
                n += 1
                var t = Sample.track(n, artist: "Band", album: album)
                t.tags.trackNumber = track
                if track == 2 { t.tags.sortAlbum = "Zzz" }
                db.add(t)
            }
        }
        _ = try db.serialized(signedFor: nil)
        let albums = order(.album, db.tracks).map { db.tracks[$0].albumID }
        var runs = 0
        for i in albums.indices where i == 0 || albums[i] != albums[i - 1] { runs += 1 }
        #expect(runs == 3)
    }
}

@Suite struct PlayCountTests {
    @Test func mergesWhatHappenedOnTheIPod() throws {
        var db = Sample.database(3)
        db.updateTracks { i, t in t.playCount = 10; t.rating = 60; t.bookmark = 5; if i == 2 { t.lastPlayed = PodTime(seconds: 900) } }
        var a = PlayCounts.Row(), b = PlayCounts.Row(), c = PlayCounts.Row()
        a.plays = 2; a.lastPlayed = .init(seconds: 500); a.rating = 100; a.skips = 3; a.lastSkipped = .init(seconds: 600)
        b.rating = 0
        c.rating = 60; c.lastPlayed = .init(seconds: 100); c.bookmark = 77
        let counts = try PlayCounts(parsing: PlayCounts(rows: [a, b, c]).serialized())
        let summary = try db.merge(counts)
        #expect(summary.plays == 2); #expect(summary.skips == 3); #expect(summary.ratings == 2)
        #expect(db.tracks.map(\.playCount) == [12, 10, 10]); #expect(db.tracks.map(\.rating) == [100, 0, 60]); #expect(db.tracks.map(\.bookmark) == [0, 0, 77])
        #expect(db.tracks[0].skipCount == 3); #expect(db.tracks[0].lastSkipped.seconds == 600); #expect(db.tracks[2].lastPlayed.seconds == 900)
    }

    @Test func shortRowsHaveNoRating() throws {
        var file = [UInt8].header("mhdp", 0x60)
        file.set32(12, at: 8); file.set32(1, at: 12)
        file += [1, 0, 0, 0, 9, 0, 0, 0, 0, 0, 0, 0]
        var db = Sample.database(1)
        db.updateTracks { _, t in t.rating = 40 }
        try db.merge(PlayCounts(parsing: file))
        #expect(db.tracks[0].rating == 40); #expect(db.tracks[0].playCount == 1)
    }

    @Test func refusesMoreRowsThanTracks() throws {
        var db = Sample.database(1)
        #expect(throws: PodDBError.self) { try db.merge(PlayCounts(rows: [.init(), .init()])) }
        var file = PlayCounts(rows: [.init()]).serialized()
        file.set32(.max, at: 12)
        #expect(throws: PodDBError.self) { try PlayCounts(parsing: file) }
        file.set32(0, at: 8)
        #expect(throws: PodDBError.self) { try PlayCounts(parsing: file) }
    }

    @Test func readsOnTheGoLists() throws {
        let db = Sample.database(3)
        var f = [UInt8].header("mhpo", 20)
        f.set32(3, at: 12)
        for n: UInt32 in [2, 0, 9] { f += withUnsafeBytes(of: n.littleEndian, Array.init) }
        #expect(try db.onTheGoTracks(parsing: f) == [db.tracks[2].id, db.tracks[0].id])
        #expect(try db.onTheGoTracks(parsing: []) == [])
    }
}

@Suite struct ArtworkTests {
    @Test func unchangedDatabaseKeepsEveryByte() throws {
        let bytes = try fixture("libgpod-ArtworkDB")
        let db = try ArtworkDatabase(parsing: bytes)
        #expect((db.serialized() == bytes) as Bool)
        #expect(db.images.map(\.id) == [100, 101])
        #expect(db.images[1].thumbnails.contains(ThumbnailLocation(formatID: 1060, file: "F1060_1.ithmb", offset: 204800, length: 204800)))
        #expect(db.images[0].thumbnails.count == 4)
    }

    @Test func addsAndRemovesImages() throws {
        var db = ArtworkDatabase()
        var room = ThumbnailAllocator(database: db, sizes: [:])
        for n in 0..<3 {
            let id = db.add(trackID: UInt64(n + 1), sourceSize: 5000, thumbnails: ArtworkFormat.classic.map { ($0, room.allocate($0)) })
            #expect(id == UInt32(100 + n))
        }
        db.removeImages(ids: [101])
        db.setTrack(77, forImage: 100)
        let read = try ArtworkDatabase(parsing: db.serialized())
        #expect((read.serialized() == db.serialized()) as Bool)
        #expect(read.images.map(\.trackID) == [77, 3])
        #expect(read.images[1].thumbnails == [
            .init(formatID: 1055, file: "F1055_1.ithmb", offset: 65536, length: 32768), .init(formatID: 1060, file: "F1060_1.ithmb", offset: 409600, length: 204800),
            .init(formatID: 1061, file: "F1061_1.ithmb", offset: 12320, length: 6160),
        ])
        // Freed room is used again once no database refers to it.
        var again = ThumbnailAllocator(database: read, sizes: ["F1060_1.ithmb": 614400])
        #expect(again.allocate(ArtworkFormat.classic[1]).offset == 204800)
        #expect(again.allocate(ArtworkFormat.classic[1]).offset == 614400)
    }

    /// A file with other slot sizes, as libgpod writes for 1061, is left alone.
    @Test func leavesForeignLayoutsAlone() throws {
        let db = try ArtworkDatabase(parsing: fixture("libgpod-ArtworkDB"))
        var room = ThumbnailAllocator(database: db, sizes: ["F1061_1.ithmb": 12544, "F1060_1.ithmb": 409600])
        #expect(room.allocate(ArtworkFormat.classic[2]) == .init(formatID: 1061, file: "F1061_2.ithmb", offset: 0, length: 6160))
        #expect(room.allocate(ArtworkFormat.classic[1]) == .init(formatID: 1060, file: "F1060_1.ithmb", offset: 409600, length: 204800))
    }

    @Test func rendersLittleEndianRGB565() throws {
        let t = try Thumbnail.render(Sample.png(width: 200, height: 200, red: 1, green: 0, blue: 0))
        #expect(t[1060]?.count == 204800); #expect(t[1055]?.count == 32768); #expect(t[1061]?.count == 6160)
        let small = try #require(t[1061])
        #expect(small.u16(0) == 0xF800); #expect(small[1] == 0xF8)
        #expect(small.u16(54 * 2) == 0xF800); #expect(small.u16(110) == 0) // row padding
        #expect(small.u16(112) == 0xF800)
        let wide = try #require(Thumbnail.render(Sample.png(width: 200, height: 100, red: 0, green: 1, blue: 1))[1055])
        #expect(wide.u16(0) == 0); #expect(wide.u16(64 * 256 + 128) == 0x07FF)
        #expect(throws: ThumbnailError.unreadableImage) { try Thumbnail.render(Data("not a picture".utf8)) }
    }
}

@Suite struct HostileInputTests {
    /// Parses, and if that works uses everything the parser hands out.
    func exercise(_ bytes: [UInt8]) {
        if var db = try? MusicDatabase(parsing: bytes) {
            for t in db.tracks { _ = t.tags; _ = t.path; _ = t.gapless }
            _ = db.playlists.map { ($0.name, $0.trackIDs) }
            db.updateTracks { _, t in t.playCount = t.playCount &+ 1 }
            db.add(Sample.track(1))
            if let out = try? db.serialized(signedFor: Sample.guid) { #expect((try? MusicDatabase(parsing: out)) != nil) }
        }
        if let art = try? ArtworkDatabase(parsing: bytes) {
            _ = art.images.map(\.thumbnails)
            var room = ThumbnailAllocator(database: art, sizes: ["F1060_1.ithmb": 1 << 20])
            _ = room.allocate(ArtworkFormat.classic[1])
            #expect((try? ArtworkDatabase(parsing: art.serialized())) != nil)
        }
        if let counts = try? PlayCounts(parsing: bytes) { var db = Sample.database(3); _ = try? db.merge(counts) }
        _ = try? Sample.database(2).onTheGoTracks(parsing: bytes)
        _ = try? Hash58.verify(bytes, guid: Sample.guid)
    }

    @Test func survivesEveryTruncation() throws {
        for name in ["libgpod-iTunesDB", "libgpod-ArtworkDB"] {
            let bytes = try fixture(name)
            for n in stride(from: 0, to: bytes.count, by: 7) {
                #expect((try? MusicDatabase(parsing: Array(bytes[..<n]))) == nil)
                exercise(Array(bytes[..<n]))
            }
        }
    }

    @Test(arguments: 0..<8) func survivesDamage(seed: Int) throws {
        var random = Seeded(UInt64(seed) + 100)
        var small = Sample.database(4)
        let sources = [try fixture("libgpod-iTunesDB"), try fixture("libgpod-ArtworkDB"), try small.serialized(signedFor: nil), PlayCounts(rows: [.init(), .init()]).serialized()]
        for round in 0..<1500 {
            var bytes = sources[round % sources.count]
            for _ in 0..<Int.random(in: 1...6, using: &random) {
                let at = Int.random(in: 0..<bytes.count, using: &random)
                switch Int.random(in: 0..<5, using: &random) {
                case 0: bytes[at] = UInt8.random(in: 0...255, using: &random)
                case 1: bytes.set32([0, 1, 11, 12, 0x7FFF_FFFF, 0x8000_0000, 0xFFFF_FFFF].randomElement(using: &random)!, at: at / 4 * 4)
                case 2:
                    // Aim at a length or count field of a real chunk.
                    let chunks = bytes.indices.filter { bytes.has($0, 12) && bytes[$0] == 0x6D && bytes[$0 + 1] == 0x68 }
                    if let c = chunks.randomElement(using: &random) { bytes.set32(UInt32.random(in: 0...4096, using: &random), at: c + 4 * Int.random(in: 1...4, using: &random)) }
                case 3: bytes.removeSubrange(at..<min(at + Int.random(in: 1...40, using: &random), bytes.count)); if bytes.isEmpty { bytes = [0] }
                default: bytes.insert(contentsOf: (0..<Int.random(in: 1...40, using: &random)).map { _ in UInt8.random(in: 0...255, using: &random) }, at: at)
                }
            }
            exercise(bytes)
        }
    }

    @Test func survivesNoise() {
        var random = Seeded(1)
        for tag in ["mhbd", "mhfd", "mhdp", "mhpo", "zzzz"] {
            for _ in 0..<200 {
                var b = Array(tag.utf8) + (0..<Int.random(in: 0...600, using: &random)).map { _ in UInt8.random(in: 0...255, using: &random) }
                if Bool.random(using: &random) { b.set32(0x10, at: 4); b.set32(UInt32(b.count), at: 8) }
                exercise(b)
            }
        }
    }
}
