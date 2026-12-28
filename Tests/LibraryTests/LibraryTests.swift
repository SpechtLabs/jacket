import Foundation
@testable import Library
import Testing
import TestSupport

@Suite struct ReaderTests {
    let s = Scratch()
    let tags = [("TITLE", "Tïtle"), ("ARTIST", "One"), ("ARTIST", "Two"), ("ALBUM", "Bench"), ("ALBUMARTIST", "One"), ("TRACKNUMBER", "3"), ("TRACKTOTAL", "12"),
                ("DISCNUMBER", "2/2"), ("DATE", "2019-05-04"), ("GENRE", "Noise"), ("COMPILATION", "1"), ("ARTISTSORT", "Two, One"), ("MUSICBRAINZ_TRACKID", "abc")]
    func check(_ t: LibraryTags) {
        #expect(t.title == "Tïtle"); #expect(t.artist == "One, Two"); #expect(t.album == "Bench"); #expect(t.albumArtist == "One"); #expect(t.trackNumber == 3); #expect(t.trackTotal == 12)
        #expect(t.discNumber == 2); #expect(t.discTotal == 2); #expect(t.year == 2019); #expect(t.genre == "Noise"); #expect(t.isCompilation); #expect(t.sortArtist == "Two, One"); #expect(t.recordingID == "abc")
    }

    @Test(arguments: [(16, 44100), (24, 96000)]) func flac(bits: Int, rate: Int) throws {
        let url = s.url.appending(path: "a.flac"), picture = Sample.png(width: 9, height: 9, red: 1, green: 0, blue: 0)
        Synth.flac(Synth.pcm(seconds: 0.5, rate: rate, bits: bits), rate: rate, bits: bits, tags: tags, picture: picture, to: url)
        let p = try LibraryScanner.parse(url, wantsPicture: true)
        check(p.tags)
        #expect(p.format.codec == .flac); #expect(p.format.sampleRate == rate); #expect(p.format.bitsPerSample == bits); #expect(p.format.sampleCount == rate / 2); #expect(p.format.channels == 2)
        #expect(p.picture.map { Data($0) } == picture)
        #expect(p.audioID.hasPrefix("flac:"))
        // New tags, same audio.
        Synth.flac(Synth.pcm(seconds: 0.5, rate: rate, bits: bits), rate: rate, bits: bits, tags: [("TITLE", "Other")], to: url)
        #expect(try LibraryScanner.parse(url, wantsPicture: true).audioID == p.audioID)
    }

    @Test func opus() throws {
        let url = s.url.appending(path: "a.opus"), picture = Sample.png(width: 900, height: 700, red: 0.3, green: 0, blue: 0.9)
        Synth.opus(Synth.pcm(seconds: 1.5, rate: 48000), tags: tags, picture: Data(picture + Data(count: 120_000)), to: url)
        let p = try LibraryScanner.parse(url, wantsPicture: true)
        check(p.tags)
        #expect(p.format.codec == .opus); #expect(p.format.sampleRate == 48000); #expect(p.format.sampleCount == 72000)
        #expect(p.picture?.count == picture.count + 120_000)
        Synth.opus(Synth.pcm(seconds: 1.5, rate: 48000), startingAt: 360, to: url)
        #expect(try LibraryScanner.parse(url, wantsPicture: false).format.sampleCount == 72000)
        Synth.opus(Synth.pcm(seconds: 1.5, rate: 48000), tags: [("TITLE", "x")], to: url)
        #expect(try LibraryScanner.parse(url, wantsPicture: false).audioID == p.audioID)
    }

    @Test func mp3() throws {
        let url = s.url.appending(path: "a.mp3"), picture = Sample.png(width: 9, height: 9, red: 1, green: 0, blue: 0)
        let tag = Synth.id3([("TIT2", "Tïtle"), ("TPE1", "One"), ("TRCK", "3/12"), ("TCON", "(17)"), ("TYER", "1999"), ("TCMP", "1")], picture: picture)
        Synth.mp3(frames: 100, variable: true, gapless: (576, 1000), id3: tag, to: url)
        let p = try LibraryScanner.parse(url, wantsPicture: true)
        #expect(p.tags.title == "Tïtle"); #expect(p.tags.trackNumber == 3); #expect(p.tags.trackTotal == 12); #expect(p.tags.genre == "Rock"); #expect(p.tags.year == 1999); #expect(p.tags.isCompilation)
        #expect(p.format.sampleCount == 100 * 1152 - 1576); #expect(p.format.sampleRate == 44100); #expect(p.picture.map { Data($0) } == picture)
        Synth.mp3(frames: 100, variable: true, gapless: (576, 1000), tail: Array("TAG".utf8) + [UInt8](repeating: 0x41, count: 125), to: url)
        let q = try LibraryScanner.parse(url, wantsPicture: true)
        #expect(q.audioID == p.audioID); #expect(q.tags.title == String(repeating: "A", count: 30))
    }

    @Test func constantRateMP3WithoutHeader() throws {
        let url = s.url.appending(path: "a.mp3")
        Synth.mp3(frames: 50, to: url)
        let f = try LibraryScanner.parse(url, wantsPicture: false).format
        #expect(abs(f.sampleCount - 50 * 1152) < 200); #expect(f.kilobitsPerSecond == 128)
    }

    @Test func id3Encodings() throws {
        func frame(_ id: String, _ body: [UInt8]) -> [UInt8] { Array(id.utf8) + [0, 0, 0, UInt8(body.count), 0, 0] + body }
        func tag(_ body: [UInt8], version: UInt8 = 4) -> [UInt8] { Array("ID3".utf8) + [version, 0, 0, 0, 0, UInt8(body.count >> 7), UInt8(body.count & 0x7F)] + body }
        var c = TagCollector()
        let body = frame("TIT2", [1, 0xFF, 0xFE, 0x5A, 0x59, 0x41, 0]) + frame("TPE1", [0, 0xDC, 0x62]) + frame("TPE2", [3] + Array("A\0B".utf8))
            + frame("TALB", [2, 0, 0x41, 0, 0x42]) + frame("TXXX", [3] + Array("MusicBrainz Album Id\0xyz".utf8)) + frame("UFID", Array("http://musicbrainz.org\0rec".utf8))
        _ = ID3.read(tag(body), into: &c, wantsPicture: false)
        let t = c.tags
        #expect(t.title == "奚A" || t.title == "\u{595A}A"); #expect(t.artist == "Üb"); #expect(t.albumArtist == "A, B"); #expect(t.album == "AB"); #expect(t.releaseID == "xyz"); #expect(t.recordingID == "rec")
    }

    @Test func m4a() throws {
        let url = s.url.appending(path: "a.m4a")
        Synth.alac(Synth.pcm(seconds: 0.5, rate: 48000, bits: 24), rate: 48000, bits: 24, to: url)
        var p = try LibraryScanner.parse(url, wantsPicture: true)
        #expect(p.format.codec == .appleLossless); #expect(p.format.bitsPerSample == 24); #expect(p.format.sampleRate == 48000); #expect(p.format.sampleCount == 24000)
        Synth.aac(Synth.pcm(seconds: 1), to: url)
        p = try LibraryScanner.parse(url, wantsPicture: true)
        #expect(p.format.codec == .aac); #expect(p.format.sampleCount == 44100); #expect(p.format.bitsPerSample == nil)
        let id = p.audioID
        Synth.moveIndexToEnd(url)
        #expect(try LibraryScanner.parse(url, wantsPicture: true).audioID == id)
    }

    @Test func foldersFillGaps() {
        var t = LibraryTags()
        t.fillIn(from: "Some Band/An Album [Deluxe] (2004)/2-07 - A - B.flac")
        #expect(t.artist == "Some Band"); #expect(t.album == "An Album [Deluxe]"); #expect(t.year == 2004); #expect(t.discNumber == 2); #expect(t.trackNumber == 7); #expect(t.title == "A - B")
        t = LibraryTags(); t.album = "Kept"
        t.fillIn(from: "Some Band/Singles/7 Seconds.mp3")
        #expect(t.title == "7 Seconds"); #expect(t.album == "Kept"); #expect(t.trackNumber == 0)
    }

    @Test(arguments: 0..<4) func survivesDamage(seed: Int) throws {
        var random = Seeded(UInt64(seed) + 50), sources: [(String, [UInt8])] = []
        let picture = Sample.png(width: 20, height: 20, red: 1, green: 0, blue: 0), pcm = Synth.pcm(seconds: 0.1, rate: 48000)
        for ext in ["flac", "opus", "mp3", "m4a"] {
            let url = s.url.appending(path: "x." + ext)
            switch ext {
            case "flac": Synth.flac(pcm, rate: 48000, tags: tags, picture: picture, to: url)
            case "opus": Synth.opus(pcm, tags: tags, picture: picture, to: url)
            case "mp3": Synth.mp3(frames: 20, gapless: (1, 2), id3: Synth.id3([("TIT2", "a"), ("TRCK", "1")], picture: picture), to: url)
            default: Synth.aac(pcm, rate: 48000, to: url)
            }
            sources.append((ext, [UInt8](try Data(contentsOf: url))))
        }
        for round in 0..<600 {
            var (ext, b) = sources[round % 4]
            for _ in 0..<Int.random(in: 1...8, using: &random) {
                let at = Int.random(in: 0..<min(b.count, 3000), using: &random)
                if Bool.random(using: &random) { b[at] = UInt8.random(in: 0...255, using: &random) } else if at + 4 < b.count { for k in 0..<4 { b[at + k] = [0, 0xFF, 0x7F, 0x80].randomElement(using: &random)! } }
            }
            if round % 5 == 0 { b.removeLast(Int.random(in: 0..<b.count, using: &random)) }
            let url = s.url.appending(path: "damaged." + ext)
            try Data(b).write(to: url)
            do { _ = try LibraryScanner.parse(url, wantsPicture: true) } catch is LibraryError {}
        }
    }
}

@Suite struct ScannerTests {
    func library() throws -> (Scratch, URL) {
        let s = Scratch(), root = s.folder("lib"), a = s.folder("lib/Band/Album (2001)"), b = s.folder("lib/Band/Singles")
        Synth.flac(Synth.pcm(seconds: 0.1), tags: [("TITLE", "One")], picture: Data("inner".utf8), to: a.appending(path: "01 - One.flac"))
        Synth.flac(Synth.pcm(seconds: 0.1, seed: 2), to: a.appending(path: "02 - Two.flac"))
        try Data("picture".utf8).write(to: a.appending(path: "cover.jpg"))
        Synth.mp3(frames: 10, id3: Synth.id3([("TIT2", "Solo")], picture: Data("solo cover".utf8)), to: b.appending(path: "Solo.mp3"))
        try Data("junk".utf8).write(to: b.appending(path: "Broken.mp3"))
        try Data("x".utf8).write(to: b.appending(path: "._Solo.mp3"))
        try Data("x".utf8).write(to: a.appending(path: "notes.txt"))
        return (s, root)
    }

    @Test func scansAndRemembers() async throws {
        let (s, root) = try library(), scanner = LibraryScanner(root: root, cache: s.url.appending(path: "cache.json"))
        let first = try await scanner.scan()
        #expect(first.tracks.map(\.path) == ["Band/Album (2001)/01 - One.flac", "Band/Album (2001)/02 - Two.flac", "Band/Singles/Solo.mp3"])
        #expect(first.problems.map(\.path) == ["Band/Singles/Broken.mp3"]); #expect(first.filesRead == 4)
        #expect(first.tracks[0].cover?.file == "Band/Album (2001)/cover.jpg"); #expect(first.tracks[1].tags.title == "Two"); #expect(first.tracks[1].tags.album == "Album")
        #expect(try first.coverData(for: first.tracks[0]) == Data("picture".utf8)); #expect(try first.coverData(for: first.tracks[2]) == Data("solo cover".utf8))
        #expect(first.tracks[2].isSingle)

        let second = try await scanner.scan()
        #expect(second.filesRead == 0); #expect(second.tracks == first.tracks); #expect(second.problems.map(\.path) == first.problems.map(\.path))

        // A changed file is read again, and without its folder picture an album shows the one inside.
        Synth.mp3(frames: 12, to: root.appending(path: "Band/Singles/Broken.mp3"))
        try FileManager.default.removeItem(at: root.appending(path: "Band/Album (2001)/cover.jpg"))
        let third = try await scanner.scan()
        #expect(third.filesRead == 3); #expect(third.problems.isEmpty); #expect(third.tracks.count == 4)
        #expect(try third.coverData(for: third.tracks[0]) == Data("inner".utf8)); #expect(third.tracks[1].cover == nil)
    }

    @Test func aMissingFolderIsAnErrorNotAnEmptyLibrary() async throws {
        let s = Scratch()
        await #expect(throws: LibraryError.self) { try await LibraryScanner(root: s.url.appending(path: "gone"), cache: nil).scan() }
        let locked = s.folder("lib/locked")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        await #expect(throws: LibraryError.self) { try await LibraryScanner(root: s.url.appending(path: "lib"), cache: nil).scan() }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
    }
}
