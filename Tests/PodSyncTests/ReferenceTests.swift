import Foundation
@testable import PodDB
import PodDevice
@testable import PodSync
import Testing
import TestSupport

/// Compares with libgpod, which runs in a container. Needs Docker and, the first time, the network; switched on with JACKET_REFERENCE=1.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["JACKET_REFERENCE"] != nil)) struct ReferenceTests {
    static let docker = ["/usr/local/bin/docker", "/opt/homebrew/bin/docker", NSHomeDirectory() + "/.orbstack/bin/docker", "/etc/profiles/per-user/\(NSUserName())/bin/docker"].first { FileManager.default.isExecutableFile(atPath: $0) } ?? "docker"
    static let image: Result<String, any Error> = Result {
        try run(docker, ["build", "-q", "-t", "jacket-reference", URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Reference").path])
        return "jacket-reference"
    }
    /// Works on a copy in a folder no container has seen: folders shared with a container can report a replaced file's old size.
    func reference(_ arguments: String..., on volume: URL, model: String = "C293", sizes: [Int] = [55, 128, 320]) throws -> String {
        let files = FileManager.default, scratch = Scratch(), copy = scratch.url.appending(path: "ipod", directoryHint: .isDirectory)
        try files.copyItem(at: volume, to: copy)
        let output = try run(Self.docker, ["run", "--rm", "--network", "none", "-e", "TZ=UTC", "-e", "MODEL=x\(model)", "-e", "SIZES=" + sizes.map(String.init).joined(separator: ","), "-v", "\(copy.path):/ipod", Self.image.get(), arguments[0], "/ipod"] + arguments.dropFirst()).output
        if arguments[0] != "dump" {
            #expect(!output.contains("CRITICAL") && !output.contains("WARNING"), "\(output)")
            try files.removeItem(at: volume)
            try files.copyItem(at: copy, to: volume)
        }
        return output
    }

    typealias Fields = [String: String]
    func dump(_ volume: URL, sizes: [Int] = [55, 128, 320]) throws -> (tracks: [Fields], playlists: [Fields]) {
        var tracks: [Fields] = [], playlists: [Fields] = [], inTracks = true
        let output = try reference("dump", on: volume, sizes: sizes)
        try #require(output.hasPrefix("track\n"), "libgpod complains: \(output.prefix(1500))")
        for line in output.split(separator: "\n") {
            if line == "track" { tracks.append([:]); inTracks = true; continue }
            if line == "playlist" { playlists.append([:]); inTracks = false; continue }
            let p = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard p.count == 2 else { continue }
            if inTracks { tracks[tracks.count - 1][p[0]] = p[1] } else { playlists[playlists.count - 1][p[0]] = p[1].trimmingCharacters(in: .whitespaces) }
        }
        return (tracks, playlists)
    }
    func hex(_ s: String) -> String { s.utf8.map { String(format: "%02x", $0) }.joined() }

    /// Our reading of a track in the reference's words.
    func fields(_ t: Track) -> Fields {
        let g = t.tags, h = t.header
        func time(_ p: PodTime) -> String { p.seconds == 0 ? "0" : "\(Int64(p.seconds) - 2_082_844_800)" }
        return ["title": hex(g.title), "artist": hex(g.artist), "album": hex(g.album), "albumartist": hex(g.albumArtist), "genre": hex(g.genre), "composer": hex(g.composer), "comment": hex(g.comment), "grouping": hex(g.grouping),
                "sort_title": hex(g.sortTitle), "sort_artist": hex(g.sortArtist), "sort_album": hex(g.sortAlbum), "sort_albumartist": hex(g.sortAlbumArtist), "sort_composer": hex(g.sortComposer),
                "filetype": hex(t.fileTypeName), "ipod_path": hex(":" + t.path.replacingOccurrences(of: "/", with: ":")),
                "id": "\(t.id)", "dbid": "\(Int64(bitPattern: t.persistentID))", "size": "\(t.fileSize)", "tracklen": "\(t.milliseconds)", "bitrate": "\(t.kilobitsPerSecond)", "samplerate": "\(t.sampleRate)",
                "cd_nr": "\(g.discNumber)", "cds": "\(g.discTotal)", "track_nr": "\(g.trackNumber)", "tracks": "\(g.trackTotal)", "year": "\(g.year)", "time_added": time(t.dateAdded), "time_modified": time(t.dateModified),
                "time_played": time(t.lastPlayed), "last_skipped": time(t.lastSkipped), "bookmark_time": "\(t.bookmark)", "rating": "\(t.rating)", "playcount": "\(t.playCount)", "skipcount": "\(t.skipCount)", "compilation": g.isCompilation ? "1" : "0",
                "has_artwork": "\(h.u8(0xA4))", "artwork_size": "\(h.u32(0x80))", "artwork_count": "\(h.u16(0x7C))", "mhii_link": "\(t.artworkID)", "mark_unplayed": "\(h.u8(0xB2))",
                "pregap": "\(t.gapless?.encoderDelay ?? 0)", "samplecount": "\(t.gapless?.sampleCount ?? 0)", "postgap": "\(t.gapless?.padding ?? 0)", "gapless_data": "\(t.gapless?.mp3PayloadSize ?? 0)", "gapless_track_flag": t.gapless == nil ? "0" : "1",
                "mediatype": "\(t.mediaType)", "visible": "\(h.u32(0x14))", "type1": "\(h.u8(0x1C))", "type2": "\(h.u8(0x1D))"]
    }

    func compare(_ volume: URL, _ comment: Comment, ignoring: Set<String> = []) throws {
        let db = try MusicDatabase(parsing: DurableFiles.contents(PodLayout(volume: volume).database)), theirs = try dump(volume)
        try #require(theirs.tracks.count == db.tracks.count, comment)
        for (a, b) in zip(db.tracks, theirs.tracks) {
            for (k, v) in fields(a) where !ignoring.contains(k) { #expect(b[k] == v, "\(comment): \(k) of \(a.tags.title)") }
        }
        #expect(theirs.playlists.map { $0["name"]! } == db.playlists.map { hex($0.name) }, comment)
        #expect(theirs.playlists.map { $0["members"]! } == db.playlists.map { $0.trackIDs.map(String.init).joined(separator: " ") }, comment)
        #expect(theirs.playlists.first?["master"] == "1", comment)
    }

    @Test func itReadsWhatWeWrite() async throws {
        let b = try Bench()
        try await b.sync()
        try FakeLibrary.change(at: b.root)
        try await b.sync()
        try compare(b.volume, "synced")
        // The pictures are there in all three sizes, in the right colour.
        let theirs = try dump(b.volume).tracks
        func pixels(_ title: String) -> [String?] { let t = theirs.first { $0["title"] == hex(title) }!; return [t["pixels55"], t["pixels128"], t["pixels320"]] }
        #expect(pixels("First 1") == ["55x55 31,0,0", "128x128 31,0,0", "320x320 31,0,0"]); #expect(pixels("Second 1") == ["55x55 0,63,0", "128x128 0,63,0", "320x320 0,63,0"])
        #expect(pixels("Third 1")[2] == "320x320 31,63,0"); #expect(pixels("Opus One") == [nil, nil, nil])

        // And writes it back with the signature we'd make.
        let before = try b.database
        _ = try reference("rewrite", on: b.volume)
        _ = try WriteAccess.checking(b.pod)
        let after = try b.database
        #expect(after.tracks.count == before.tracks.count)
        for (x, y) in zip(before.tracks, after.tracks) {
            var f = fields(x), g = fields(y)
            for k in ["id", "mhii_link", "artwork_size"] { f[k] = nil; g[k] = nil } // numbered anew
            for k in f.keys { #expect(f[k] == g[k], "\(k) of \(x.tags.title)") }
        }
        try compare(b.volume, "written back")
        #expect(try PodHealth(of: b.pod).isSound)
    }

    /// Both directions once more for every other model.
    @Test(arguments: Experimental.all) func otherModels(_ m: Experimental) async throws {
        let needs = m.generation.capabilities!, sizes = Set(needs.artwork.map(\.side)).sorted()
        let b = try Bench(model: m.number)
        b.options.acceptsExperimental = true
        try await b.sync()
        try FakeLibrary.change(at: b.root)
        try await b.sync()
        try compare(b.volume, "\(m.number) synced")
        func checkPictures(_ comment: Comment) throws {
            let theirs = try dump(b.volume, sizes: sizes).tracks
            for (title, colour) in [("First 1", "31,0,0"), ("First 3 (new name)", "31,0,0"), ("Second 1", "0,63,0"), ("Third 1", "31,63,0")] {
                let t = try #require(theirs.first { $0["title"] == hex(title) })
                for s in sizes { #expect(t["pixels\(s)"] == "\(s)x\(s) \(colour)", "\(comment): \(title)") }
                if sizes.isEmpty { #expect(t["has_artwork"] != "1", comment) }
            }
        }
        try checkPictures("\(m.number) synced")

        // libgpod writes it back in the form it uses for this model, and jacket's gate and next sync take that.
        _ = try reference("rewrite", on: b.volume, model: m.number)
        _ = try WriteAccess.checking(b.pod)
        try compare(b.volume, "\(m.number) written back")
        try checkPictures("\(m.number) written back")
        #expect(try PodHealth(of: b.pod).isSound)

        // One that libgpod made from nothing, joined by our music.
        let c = try Bench(model: m.number)
        c.options.acceptsExperimental = true
        for d in [c.pod.layout.itunes, c.pod.layout.artwork, c.pod.layout.music] { try FileManager.default.removeItem(at: d) }
        try FakeLibrary.blue.write(to: c.volume.appending(path: "cover.png"))
        for e in ["m4a", "mp3"] { try Data(count: 5000).write(to: c.volume.appending(path: "source." + e)) }
        _ = try reference("create", "/ipod/cover.png", on: c.volume, model: m.number)
        #expect(Pod(at: c.volume)?.model.generation == m.generation)
        _ = try WriteAccess.checking(c.pod)
        let folders = try FileManager.default.contentsOfDirectory(atPath: c.pod.layout.music.path).filter { $0.hasPrefix("F") }.count
        try await c.sync()
        #expect(try FileManager.default.contentsOfDirectory(atPath: c.pod.layout.music.path).filter { $0.hasPrefix("F") }.count == folders)
        try compare(c.volume, "\(m.number) joined")
        #expect(try PodHealth(of: c.pod).isSound)
        let joined = try dump(c.volume, sizes: sizes).tracks
        for s in sizes { #expect(joined[0]["pixels\(s)"] == "\(s)x\(s) 0,0,31", "\(m.number)"); #expect(joined.first { $0["title"] == hex("First 1") }?["pixels\(s)"] == "\(s)x\(s) 31,0,0", "\(m.number)") }
    }

    @Test func weReadWhatItWrites() async throws {
        let b = try Bench()
        for d in [b.pod.layout.itunes, b.pod.layout.artwork, b.pod.layout.music] { try FileManager.default.removeItem(at: d) }
        try FakeLibrary.blue.write(to: b.volume.appending(path: "cover.png"))
        for e in ["m4a", "mp3"] { try Data(count: 5000).write(to: b.volume.appending(path: "source." + e)) }
        _ = try reference("create", "/ipod/cover.png", on: b.volume)
        _ = try WriteAccess.checking(b.pod)
        try compare(b.volume, "created")
        #expect(try PodHealth(of: b.pod).isSound)
        let first = try b.database.tracks[0]
        #expect(first.tags.title == "title 1 ä🎵"); #expect(first.playCount == 8); #expect(first.gapless?.padding == 101)

        // Our tracks join theirs, and everything still reads the same on both sides.
        let theirs = try b.database.tracks
        try await b.sync()
        #expect((Array(try b.database.tracks.prefix(3)) == theirs) as Bool)
        try compare(b.volume, "joined")
        try b.check()
        let pictures = try dump(b.volume).tracks
        #expect(pictures[0]["pixels320"] == "320x320 0,0,31"); #expect(pictures.first { $0["title"] == hex("First 1") }?["pixels128"] == "128x128 31,0,0")
    }
}
