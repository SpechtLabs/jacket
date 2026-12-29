import Foundation
import PodDB
import PodDevice
@testable import PodSync
import Testing
import TestSupport

/// Kills jacket-cli in the middle of a sync, takes the disk image as it is at that moment, as if the cable had been
/// pulled, and looks at what a freshly mounted copy holds. By default some of the steps; all of them with JACKET_ALL_STEPS=1.
@Suite(.serialized) struct InterruptionTests {
    /// Built next to the bundle this code is in.
    static let cli: URL = {
        final class Here {}
        return Bundle(for: Here.self).bundleURL.deletingLastPathComponent().appending(path: "jacket-cli")
    }()

    /// What someone would notice: the songs with their details, counts and sound.
    struct Song: Hashable { var title, artist, album: String, plays: UInt32, rating: UInt8, picture: [UInt8], audio: String }
    static func songs(_ volume: URL) throws -> Set<Song> {
        let pod = Pod(at: volume)!, db = try MusicDatabase(parsing: DurableFiles.contents(pod.layout.database))
        let art = try? ArtworkDatabase(parsing: DurableFiles.contents(pod.layout.artworkDatabase))
        return Set(try db.tracks.map { t in
            let g = t.tags, place = art?.image(id: t.artworkID)?.thumbnails.first
            let picture = try place.map { p in Array(try Data(contentsOf: pod.layout.artwork.appending(path: p.file))[p.offset + p.length / 2..<p.offset + p.length / 2 + 64]) } ?? []
            return Song(title: g.title, artist: g.artist, album: g.album, plays: t.playCount, rating: t.rating, picture: picture, audio: try DurableFiles.sha256(Array(audio(pod.layout.file(t.path)!))))
        })
    }
    /// Encoded files hold their date, so only the audio data counts.
    static func audio(_ url: URL) throws -> Data {
        let d = try Data(contentsOf: url)
        guard url.pathExtension == "m4a", let r = d.range(of: Data("mdat".utf8)) else { return d }
        return Data(d[r.upperBound...])
    }

    @Test(arguments: ImageFormat.allCases) func anyMoment(_ format: ImageFormat) async throws { try await interrupt(format) }

    /// A few steps on every other model. Old covers are written in another way, and some models have none.
    @Test(arguments: Experimental.all) func otherModels(_ m: Experimental) async throws { try await interrupt(m.generation.capabilities!.signature == .none ? .fat32 : .hfsPlusJournaled, model: m) }

    func interrupt(_ format: ImageFormat, model: Experimental? = nil) async throws {
        let scratch = Scratch(), root = scratch.folder("library"), base = try DiskImage(format, megabytes: 64)
        try FakeLibrary.make(at: root)
        try FakePod.make(at: base.volume, model: model?.number ?? "C293")
        func sync(_ volume: URL, home: String, _ environment: [String: String] = [:]) throws -> (output: String, status: Int32) {
            try run(Self.cli.path, ["sync", volume.path, root.path, "--home", scratch.folder(home).path] + (model != nil && home == "first" ? ["--experimental"] : []), environment: environment.merging(["JACKET_TRACKS_PER_COMMIT": "2"]) { $1 }, allowFailure: true)
        }
        let first = try sync(base.volume, home: "first")
        #expect(first.status == 0, "\(first.output)")
        let old = try Self.songs(base.volume), layout = PodLayout(volume: base.volume)
        // Plays from the iPod wait to be read, and the library changes.
        let db = try MusicDatabase(parsing: DurableFiles.contents(layout.database))
        try Data(PlayCounts(rows: db.tracks.map { t in var r = PlayCounts.Row(); r.plays = t.tags.title == "Second 2" ? 4 : 0; return r }).serialized()).write(to: layout.playCounts)
        try FakeLibrary.change(at: root)
        try base.detach()

        let whole = try DiskImage(cloning: base), complete = try sync(whole.volume, home: "whole", ["JACKET_LIST_STEPS": "1"])
        #expect(complete.status == 0, "\(complete.output)")
        let new = try Self.songs(whole.volume), names = complete.output.split(separator: "\n").filter { $0.hasPrefix("step: ") }, steps = names.count
        #expect(steps > (model == nil ? 40 : 30)); #expect(new != old)
        try whole.detach()

        // The other models share two ways of writing: with a cover for every song, and without covers. One of each is enough for every step.
        let everyStep = ProcessInfo.processInfo.environment["JACKET_ALL_STEPS"] != nil && (model == nil || model!.generation == .video5 || model!.generation == .mini2)
        let picks = everyStep ? Array(1...steps) : Array(stride(from: 1, through: steps, by: max(1, steps / (model == nil ? 12 : 2))))
        let states = Counter()
        try await withThrowingTaskGroup(of: Void.self) { group in
            var next = picks.makeIterator()
            func start(_ n: Int) {
                group.addTask {
                    let label = "\(model?.number ?? "classic"), \(format.rawValue), step \(n) of \(steps), \(names[n - 1])"
                    let disk = try DiskImage(cloning: base), killed = try sync(disk.volume, home: "\(n)", ["JACKET_DIE_AT": "\(n)"])
                    #expect(killed.status == -9, "\(label): \(killed.output)")
                    let after = try DiskImage(cloning: disk)
                    try disk.detach(force: true)

                    // The iPod would work: valid signature, and every song and picture is there.
                    let pod = try #require(Pod(at: after.volume)), health = try PodHealth(of: pod), db = try MusicDatabase(parsing: DurableFiles.contents(pod.layout.database))
                    _ = try WriteAccess.checking(pod)
                    #expect(health.isSound, "\(label): \(health)")
                    // Everyone from elsewhere is still here.
                    let songs = try Self.songs(after.volume)
                    #expect(old.filter { $0.title.hasPrefix("Song ") }.isSubset(of: songs), "\(label)")
                    // Nothing half-done: every song looks like before, or like after, apart from the counts merged on the way.
                    func plain(_ s: Song) -> [String] { [s.title, s.artist, s.album, s.audio] }
                    #expect(Set(songs.map(plain)).isSubset(of: Set(old.map(plain)).union(new.map(plain))), "\(label)")
                    // jacket still knows its own tracks, so nothing gets copied twice.
                    let state = try PodState(reading: pod)
                    #expect(state.otherTracks.count == 3, "\(label): \(state.otherTracks.map(\.title))")
                    await states.add(songs == old ? "old" : songs == new ? "new" : "between")

                    // The next sync gets to the same result as an uninterrupted one.
                    let again = try sync(after.volume, home: "\(n)")
                    #expect(again.status == 0, "\(label): \(again.output)")
                    let end = try PodHealth(of: Pod(at: after.volume)!), final = try Self.songs(after.volume)
                    #expect(end.isSound && end.unused.isEmpty, "\(label): \(end)")
                    #expect(final == new, "\(label): \(final.symmetricDifference(new).map { "\($0.title) \($0.plays)" })")
                    #expect(db.tracks.count >= 3)
                }
            }
            for _ in 0..<6 { if let n = next.next() { start(n) } }
            while try await group.next() != nil { if let n = next.next() { start(n) } }
        }
        let seen = await states.counts
        print("\(model?.number ?? "classic"), \(format.rawValue): \(picks.count) of \(steps) steps, \(seen)")
        if model == nil { #expect(seen["between", default: 0] > 0) }
    }

    actor Counter { var counts: [String: Int] = [:]; func add(_ s: String) { counts[s, default: 0] += 1 } }
}
