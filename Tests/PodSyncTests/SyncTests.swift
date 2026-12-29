import Foundation
import Library
@testable import PodDB
import PodDevice
@testable import PodSync
import Testing
import TestSupport

/// A library, an iPod in a folder, and a place for everything else.
final class Bench: @unchecked Sendable {
    let scratch = Scratch(), root: URL, volume: URL
    var options: SyncOptions
    init(foreignTracks: Int = 3, model: String = "C293") throws {
        root = scratch.folder("library"); volume = scratch.folder("ipod")
        try FakeLibrary.make(at: root)
        try FakePod.make(at: volume, foreignTracks: foreignTracks, model: model)
        options = SyncOptions(backups: BackupStore(folder: scratch.folder("backups")), workFolder: scratch.folder("work"), tracksPerCommit: 3)
    }
    var pod: Pod { Pod(at: volume)! }
    var state: PodState { get throws { try PodState(reading: pod) } }
    var database: MusicDatabase { get throws { try MusicDatabase(parsing: DurableFiles.contents(pod.layout.database)) } }
    func scan() async throws -> Library { try await LibraryScanner(root: root, cache: nil).scan() }
    func selection(_ l: Library, without: Set<String> = []) -> Selection {
        Selection(libraryRoot: l.root, wanted: l.tracks.filter { !without.contains($0.path) }.map { .init($0) }, leftOut: Dictionary(uniqueKeysWithValues: without.map { ($0, .unticked) }))
    }
    @discardableResult func sync(without: Set<String> = [], startFresh: Bool = false, control: SyncControl = SyncControl(), onEvent: @escaping @Sendable (SyncEvent) -> Void = { _ in }) async throws -> SyncReport {
        let l = try await scan(), plan = SyncPlan(selection(l, without: without), for: try state, startFresh: startFresh)
        return try await SyncEngine(options: options).run(plan, library: l, access: .checking(pod), control: control, onEvent: onEvent)
    }
    func check(unused: Int = 0) throws {
        let h = try PodHealth(of: pod)
        #expect(h.isSound, "\(h)"); #expect(h.unused.count == unused, "\(h.unused)")
        _ = try WriteAccess.checking(pod)
        #expect(!FileManager.default.fileExists(atPath: Journal.url(pod.layout).path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.url.appending(path: "work").path).filter { !$0.hasSuffix(".lock") }.isEmpty)
    }
}

final class Events: @unchecked Sendable {
    private let lock = NSLock(); private var list: [SyncEvent] = []
    func add(_ e: SyncEvent) { lock.withLock { list.append(e) } }
    var all: [SyncEvent] { lock.withLock { list } }
}

@Suite struct SyncTests {
    @Test func firstSync() async throws {
        let b = try Bench(), before = try b.database, events = Events()
        let r = try await b.sync(onEvent: events.add)
        #expect(r.ending == .complete); #expect(r.added == 9); #expect(r.converted == 8); #expect(r.copied == 1); #expect(r.failures.isEmpty); #expect(r.remaining == 0)
        try b.check()
        let db = try b.database, state = try b.state
        #expect(state.jacketTracks.count == 9); #expect(state.otherTracks.count == 3); #expect(state.libraryRoot == b.root.path); #expect(state.lastSync != nil); #expect(state.interruption == nil)
        // Music from elsewhere is byte for byte what it was.
        #expect((Array(db.tracks.prefix(3)) == before.tracks) as Bool)

        // The audio on the iPod is the audio in the library.
        let first = try #require(db.tracks.first { $0.tags.title == "First 1" })
        #expect((Synth.decode(b.pod.layout.file(first.path)!).samples == Synth.pcm(seconds: 0.2, seed: 1).map { $0 << 16 }) as Bool)
        #expect(first.tags.albumArtist == "Ünits"); #expect(first.tags.trackNumber == 1); #expect(first.tags.year == 2001); #expect(first.path.utf16.count < 56); #expect(first.milliseconds == 200)
        // One picture per cover, shared: red (album and single), blue. The Opus file has none.
        let art = try ArtworkDatabase(parsing: DurableFiles.contents(b.pod.layout.artworkDatabase))
        #expect(art.images.count == 2); #expect(Set(db.tracks.filter { $0.tags.album == "First" }.map(\.artworkID)).count == 1)
        #expect(db.tracks.first { $0.tags.title == "Loose" }?.artworkID == first.artworkID); #expect(db.tracks.first { $0.tags.title == "Opus One" }?.hasArtwork == false)
        // Red in the pixels: RGB565, little endian.
        let t = art.image(id: first.artworkID)!.thumbnails[0], pixels = try Data(contentsOf: b.pod.layout.artwork.appending(path: t.file))
        #expect(pixels[t.offset + t.length / 2 + 128] == 0x00); #expect(pixels[t.offset + t.length / 2 + 129] == 0xF8)

        let commits = events.all.compactMap { if case .committed(let d, let n) = $0 { [d, n] } else { nil } }
        #expect(commits.first == [3, 9]); #expect(commits.last == [9, 9])
        // Nothing left to do.
        #expect(SyncPlan(b.selection(try await b.scan()), for: state).isEmpty)
        // The library is as it was.
        #expect(try await b.scan().tracks.count == 9)
    }

    @Test func aWeekLater() async throws {
        let b = try Bench()
        try await b.sync()
        // Listened to on the iPod.
        let old = try b.database
        let rows = old.tracks.map { t -> PlayCounts.Row in var r = PlayCounts.Row(); if t.tags.title == "Loose" { r.plays = 5; r.rating = 80 }; if t.tags.title == "First 2" { r.plays = 9 }; if t.tags.title == "Second 1" { r.skips = 2 }; return r }
        try Data(PlayCounts(rows: rows).serialized()).write(to: b.pod.layout.playCounts)
        let loose = try #require(old.tracks.first { $0.tags.title == "Loose" })
        try FakeLibrary.change(at: b.root)

        let l = try await b.scan(), plan = SyncPlan(b.selection(l), for: try b.state)
        #expect(plan.removals.map(\.reason) == [.noLongerInLibrary]); #expect(plan.removals.map(\.title) == ["First 2"])
        #expect(plan.updates.map(\.title) == ["First 3 (new name)", "Second 1", "Second 2", "Second 3", "Second 4"]); #expect(plan.updates.map(\.reason) == [.tagsChanged] + Array(repeating: .coverChanged, count: 4))
        #expect(Set(plan.additions.map(\.title)) == ["Loose", "Third 1", "Third 2", "Third 3"]); #expect(plan.additions.first { $0.title == "Loose" }?.reason == .betterCopy(from: .mp3, to: .flac))

        let r = try await b.sync()
        #expect(r.removed == 1); #expect(r.updated == 5); #expect(r.added == 4); #expect(r.playCounts.plays == 14); #expect(r.playCounts.skips == 2)
        try b.check()
        let db = try b.database, now = try #require(db.tracks.first { $0.tags.title == "Loose" })
        #expect(now.playCount == 5); #expect(now.rating == 80); #expect(now.persistentID == loose.persistentID); #expect(now.dateAdded == loose.dateAdded); #expect(now.path.hasSuffix("m4a"))
        #expect(!FileManager.default.fileExists(atPath: b.pod.layout.playCounts.path)); #expect(!FileManager.default.fileExists(atPath: b.pod.layout.file(loose.path)!.path))
        #expect(db.tracks.first { $0.tags.title == "Second 1" }?.skipCount == 2)
        #expect(try ArtworkDatabase(parsing: DurableFiles.contents(b.pod.layout.artworkDatabase)).images.count == 3) // red, green, yellow
        #expect(SyncPlan(b.selection(try await b.scan()), for: try b.state).isEmpty)
    }

    @Test func reasonsForRemoval() async throws {
        let b = try Bench()
        try await b.sync()
        let l = try await b.scan(), gone = l.tracks.filter { $0.path.contains("First (2001)") }.map(\.path), small = l.tracks.filter { $0.path.contains("Second") }.map(\.path)
        var s = b.selection(l, without: Set(gone + small))
        for p in small { s.leftOut[p] = .smallerEdition(of: "Second (Deluxe)") }
        let plan = SyncPlan(s, for: try b.state)
        #expect(plan.removals.count == 7); #expect(plan.removals.filter { $0.reason == .unticked }.count == 3); #expect(plan.removals.filter { $0.reason == .smallerEdition(of: "Second (Deluxe)") }.count == 4)
        #expect(plan.count == 7)
        #expect(plan.space.freeAfter == (try b.state.freeSpace) + Int64(plan.removals.reduce(0) { $0 + $1.bytes }) || plan.space.freeAfter > 0)
        #expect(plan.space.staying + plan.space.removing == Int64(try b.state.jacketTracks.reduce(0) { $0 + $1.size }))
    }

    @Test func movedFilesArentCopiedAgain() async throws {
        let b = try Bench()
        try await b.sync()
        try FileManager.default.moveItem(at: b.root.appending(path: "Ünits/First (2001)"), to: b.root.appending(path: "Ünits/First (Remaster) (2001)"))
        let plan = SyncPlan(b.selection(try await b.scan()), for: try b.state)
        #expect(plan.isEmpty)
    }

    /// The library changes from Apple Lossless to FLAC. Only the album whose audio differs is copied again.
    @Test func sameAudioInAnotherFormatStays() async throws {
        let b = try Bench(), files = FileManager.default, album = b.root.appending(path: "Ünits/First (2001)")
        for n in 1...3 {
            try files.removeItem(at: album.appending(path: "0\(n) - First \(n).flac"))
            Synth.alac(Synth.pcm(seconds: 0.2, seed: UInt64(n)), to: album.appending(path: "0\(n) - First \(n).m4a"))
        }
        try await b.sync()
        let before = try b.database
        func path(_ n: Int, _ db: MusicDatabase) -> String? { db.tracks.first { $0.tags.title == "First \(n)" }?.path }
        func tags(_ n: Int) -> [(String, String)] { [("TITLE", "First \(n)"), ("ARTIST", "Ünits"), ("ALBUM", "First"), ("ALBUMARTIST", "Ünits"), ("TRACKNUMBER", "\(n)"), ("DATE", "2001"), ("GENRE", "Rock")] }
        for n in 1...3 {
            try files.removeItem(at: album.appending(path: "0\(n) - First \(n).m4a"))
            // The third is as long as before, but one sample near the end differs.
            var pcm = Synth.pcm(seconds: 0.2, seed: UInt64(n))
            if n == 3 { pcm[pcm.count - 5] ^= 1 }
            Synth.flac(pcm, tags: tags(n), to: album.appending(path: "0\(n) - First \(n).flac"))
        }
        let plan = SyncPlan(b.selection(try await b.scan()), for: try b.state)
        #expect(plan.additions.count == 3); #expect(plan.additions.allSatisfy { $0.reason == .betterCopy(from: .appleLossless, to: .flac) })

        let events = Events(), r = try await b.sync(onEvent: events.add)
        #expect(r.kept == 2); #expect(r.added == 1); #expect(r.converted == 1); #expect(r.failures.isEmpty); #expect(r.remaining == 0)
        #expect(events.all.count { if case .finished = $0 { true } else { false } } == 3)
        try b.check()
        let after = try b.database
        #expect(path(1, after) == path(1, before)); #expect(path(2, after) == path(2, before)); #expect(path(3, after) != path(3, before))
        #expect(after.tracks.first { $0.tags.title == "First 1" }?.tags.genre == "Rock"); #expect(after.tracks.first { $0.tags.title == "First 1" }?.hasArtwork == true)
        #expect(SyncPlan(b.selection(try await b.scan()), for: try b.state).isEmpty)
    }

    /// A damaged copy on the iPod is never kept.
    @Test func damagedCopyIsReplaced() async throws {
        let b = try Bench(), album = b.root.appending(path: "Ünits/First (2001)"), flac = album.appending(path: "01 - First 1.flac")
        try await b.sync()
        let old = try #require(try b.database.tracks.first { $0.tags.title == "First 1" }), file = b.pod.layout.file(old.path)!
        var bytes = try Data(contentsOf: file)
        for i in bytes.count * 3 / 4..<bytes.count * 3 / 4 + 64 { bytes[i] ^= 0x5A }
        try bytes.write(to: file)
        try FileManager.default.removeItem(at: flac)
        Synth.alac(Synth.pcm(seconds: 0.2, seed: 1), to: album.appending(path: "01 - First 1.m4a"))
        let r = try await b.sync()
        #expect(r.kept == nil); #expect(r.added == 1)
        try b.check()
        let now = try #require(try b.database.tracks.first { $0.persistentID == old.persistentID })
        #expect((Synth.decode(b.pod.layout.file(now.path)!).samples == Synth.pcm(seconds: 0.2, seed: 1).map { $0 << 16 }) as Bool)
    }

    @Test func startingFresh() async throws {
        let b = try Bench(), l = try await b.scan()
        let plan = SyncPlan(b.selection(l), for: try b.state, startFresh: true)
        #expect(plan.removals.map(\.reason) == Array(repeating: .startingFresh, count: 3))
        try await b.sync(startFresh: true)
        try b.check()
        #expect(try b.state.otherTracks.isEmpty); #expect(try b.database.tracks.count == 9)
    }

    @Test func stoppingKeepsWhatsDone() async throws {
        let b = try Bench(), control = SyncControl()
        let r = try await b.sync(control: control) { if case .finished = $0 { control.stopAfterCurrentTrack() } }
        #expect(r.ending == .stopped); #expect(r.added == 1); #expect(r.remaining == 8)
        try b.check()
        #expect(try b.state.jacketTracks.count == 1)
        #expect(try await b.sync().added == 8)
        try b.check()
    }

    @Test func badFilesDontStopTheRest() async throws {
        let b = try Bench(), album = b.root.appending(path: "Ünits/First (2001)"), broken = album.appending(path: "01 - First 1.flac")
        let l0 = try Data(contentsOf: broken)
        var d = l0
        for i in d.count / 2..<d.count / 2 + 200 { d[i] ^= 0x55 }
        try d.write(to: broken)
        let l = try await b.scan(), plan = SyncPlan(b.selection(l), for: try b.state)
        // One goes missing and one changes between looking and syncing.
        try FileManager.default.removeItem(at: album.appending(path: "02 - First 2.flac"))
        Synth.flac(Synth.pcm(seconds: 0.3), to: album.appending(path: "03 - First 3.flac"))
        let r = try await SyncEngine(options: b.options).run(plan, library: l, access: .checking(b.pod))
        #expect(r.ending == .complete); #expect(r.added == 6); #expect(r.failures.count == 3)
        func failure(_ t: String) -> ChangeFailure? { r.failures.first { $0.title == t }?.failure }
        if case .sourceDamaged = failure("First 1") {} else { Issue.record("\(String(describing: failure("First 1")))") }
        #expect(failure("First 2") == .sourceUnreadable); #expect(failure("First 3") == .sourceChanged)
        try b.check()
    }

    @Test func theLibraryGoingAwayEndsTheSync() async throws {
        let b = try Bench(), l = try await b.scan(), plan = SyncPlan(b.selection(l), for: try b.state)
        try FileManager.default.moveItem(at: b.root, to: b.scratch.url.appending(path: "elsewhere"))
        let r = try await SyncEngine(options: b.options).run(plan, library: l, access: .checking(b.pod))
        #expect(r.ending == .libraryUnreachable); #expect(r.failures.isEmpty); #expect(r.added == 0)
        try b.check()
    }

    @Test func refusesWhenThingsChanged() async throws {
        let b = try Bench(), l = try await b.scan(), plan = SyncPlan(b.selection(l), for: try b.state), access = try WriteAccess.checking(b.pod)
        var db = try b.database
        db.rename(device: "Other")
        let other = try db.serialized(signedFor: Sample.guid)
        try Data(other).write(to: b.pod.layout.database)
        await #expect(throws: GateError.changedSinceCheck) { try await SyncEngine(options: b.options).run(plan, library: l, access: access) }
        let fresh = try WriteAccess.checking(b.pod)
        await #expect(throws: SyncError.planOutdated) { try await SyncEngine(options: b.options).run(plan, library: l, access: fresh) }
        #expect(try DurableFiles.contents(b.pod.layout.database) == other)
    }

    @Test func neverOverwritesAnotherProgramsDatabase() async throws {
        let b = try Bench(), layout = b.pod.layout
        var db = try b.database
        db.rename(device: "Written by Finder")
        let other = Data(try db.serialized(signedFor: Sample.guid))
        b.options.step = { if $0.hasPrefix("pixels") { try? other.write(to: layout.database) } }
        await #expect(throws: SyncError.databaseChangedByOthers) { try await b.sync() }
        #expect(try Data(contentsOf: layout.database) == other)
        // The next sync cleans up after the broken one.
        b.options.step = { _ in }
        let r = try await b.sync()
        #expect(!r.cleaned.isEmpty); #expect(r.added == 9)
        try b.check()
    }

    @Test func aSecondSyncAtTheSameTimeIsRefused() async throws {
        let b = try Bench(), inside = Events()
        b.options.step = { _ in
            guard inside.all.isEmpty else { return }
            inside.add(.phase(.adding))
            let done = DispatchSemaphore(value: 0)
            Task.detached {
                do { _ = try await b.sync(); inside.add(.finished("no error")) } catch SyncError.alreadyRunning { inside.add(.finished("refused")) } catch { inside.add(.finished("\(error)")) }
                done.signal()
            }
            done.wait()
        }
        try await b.sync()
        if case .finished(let s) = inside.all.last { #expect(s == "refused") } else { Issue.record("nothing happened") }
    }

    @Test func unreadableArtworkStaysAsItIs() async throws {
        let b = try Bench(), junk = Data("not an artwork database".utf8)
        try junk.write(to: b.pod.layout.artworkDatabase)
        let r = try await b.sync()
        #expect(r.artworkSkipped); #expect(r.added == 9); #expect(try Data(contentsOf: b.pod.layout.artworkDatabase) == junk)
        #expect(try b.database.tracks.allSatisfy { !$0.hasArtwork })
    }

    @Test func coversCanFollowLater() async throws {
        let b = try Bench()
        b.options.writesArtwork = false
        try await b.sync()
        #expect(!FileManager.default.fileExists(atPath: b.pod.layout.artworkDatabase.path))
        b.options.writesArtwork = true
        let r = try await b.sync()
        #expect(r.updated == 8); #expect(r.added == 0)
        try b.check()
        #expect(try b.database.tracks.filter(\.hasArtwork).count == 8)
    }

    @Test func playsAndOnTheGoListsArriveOnce() async throws {
        let b = try Bench()
        try await b.sync()
        var rows = [PlayCounts.Row](repeating: .init(), count: 12)
        rows[4].plays = 3
        try Data(PlayCounts(rows: rows).serialized()).write(to: b.pod.layout.playCounts)
        var list = [UInt8].header("mhpo", 0x14)
        list.set32(4, at: 8); list.set32(2, at: 12)
        for p in [5, 1] as [UInt32] { list += withUnsafeBytes(of: p.littleEndian, Array.init) }
        try Data(list).write(to: b.pod.layout.itunes.appending(path: "OTGPlaylistInfo"))
        let ids = try b.database.tracks.map(\.id)
        let layout = b.pod.layout, played = try Data(contentsOf: layout.playCounts)
        try await b.sync()
        try played.write(to: layout.playCounts)
        try Data(list).write(to: layout.itunes.appending(path: "OTGPlaylistInfo"))
        var db = try b.database
        #expect(db.tracks[4].playCount == 3); #expect(db.playlists.filter { $0.name.hasPrefix("On-The-Go") }.map(\.trackIDs) == [[ids[5], ids[1]]])
        // Later files are new ones, even with equal content.
        try await b.sync()
        db = try b.database
        #expect(db.tracks[4].playCount == 6); #expect(db.playlists.filter { $0.name.hasPrefix("On-The-Go") }.map(\.name) == ["On-The-Go 1", "On-The-Go 2"])
    }

    @Test func anotherLibraryReplacesTheMusic() async throws {
        let b = try Bench()
        try await b.sync()
        let copy = b.scratch.url.appending(path: "other")
        try FileManager.default.copyItem(at: b.root, to: copy)
        let l = try await LibraryScanner(root: copy, cache: nil).scan(), plan = SyncPlan(b.selection(l), for: try b.state)
        #expect(plan.otherLibrary == b.root.path)
        #expect(plan.isEmpty) // same files, nothing to copy
    }

    @Test func tooMuchIsRefused() async throws {
        let b = try Bench(), l = try await b.scan()
        var s = try b.state
        s.freeSpace = 1_000_000
        let plan = SyncPlan(b.selection(l), for: s)
        #expect(plan.space.isTooMuch)
        await #expect(throws: SyncError.tooMuchSelected(bytes: -plan.space.freeAfter)) { try await SyncEngine(options: b.options).run(plan, library: l, access: .checking(b.pod)) }
        #expect(try b.state.jacketTracks.isEmpty)
    }

    @Test func statesAreKeptForLater() async throws {
        let b = try Bench(), store = PodStateStore(folder: b.scratch.url.appending(path: "states"))
        try await b.sync()
        let s = try b.state
        try store.save(s)
        #expect(store.all().count == 1); #expect(store.all()[0].tracks == s.tracks); #expect(store.all()[0].guid == Sample.guid)
    }

    @Test func aFullDiskEndsTheSyncCleanly() async throws {
        let image = try DiskImage(.hfsPlusJournaled, megabytes: 60), b = try Bench()
        try FakePod.make(at: image.volume)
        let l = try await b.scan(), pod = Pod(at: image.volume)!, state = try PodState(reading: pod), plan = SyncPlan(b.selection(l), for: state)
        // Someone else fills the disk after the check.
        let filler = image.volume.appending(path: "filler")
        nonisolated(unsafe) var filled = false
        b.options.step = { s in
            guard !filled, s.contains("Music") || s.hasPrefix("copy") else { return }
            filled = true
            let fd = open(filler.path, O_CREAT | O_WRONLY, 0o600)
            var chunk = [UInt8](repeating: 1, count: 1 << 20)
            while pod.currentFreeSpace() > 12_000_000, write(fd, &chunk, chunk.count) > 0 {}
            close(fd)
        }
        let r = try await SyncEngine(options: b.options).run(plan, library: l, access: .checking(pod))
        #expect(r.ending == .podFull, "\(r)"); #expect(r.added >= 1); #expect(r.remaining > 0)
        #expect(try PodHealth(of: pod).isSound); #expect(try PodState(reading: pod).jacketTracks.count == r.added)
    }
}
