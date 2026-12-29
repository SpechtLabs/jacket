import Darwin
import Foundation
import PodDB
import PodDevice
@testable import PodDiagnostics
@testable import PodSync
import Testing
import TestSupport

@Suite(.serialized) struct DiskImageTests {
    /// Everything that could change on a volume: names, sizes, all dates, attributes and content.
    private func snapshot(_ volume: URL) throws -> [String: String] {
        var out: [String: String] = [:]
        let walk = FileManager.default.enumerator(at: volume, includingPropertiesForKeys: nil)!
        for case let url as URL in walk {
            let path = String(url.path.dropFirst(volume.path.count))
            // The system's own notes come and go by themselves.
            if [".fseventsd", ".Spotlight-V100", ".Trashes"].contains(where: { path.hasPrefix("/" + $0) }) { continue }
            var s = stat()
            guard lstat(url.path, &s) == 0 else { continue }
            var line = "\(s.st_mode) \(s.st_size) \(s.st_mtimespec.tv_sec) \(s.st_ctimespec.tv_sec) \(s.st_atimespec.tv_sec) \(s.st_birthtimespec.tv_sec) \(listxattr(url.path, nil, 0, XATTR_NOFOLLOW))"
            if s.st_mode & S_IFMT == S_IFREG {
                line += " " + DurableFiles.sha256([UInt8](try Data(contentsOf: url)))
            }
            out[path] = line
        }
        return out
    }

    /// Gives every file old dates, so that a new access date would show.
    private func age(_ folder: URL) {
        for case let url as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)! {
            var old = [timeval(tv_sec: 1_600_000_000, tv_usec: 0), timeval(tv_sec: 1_600_000_000, tv_usec: 0)]
            utimes(url.path, &old)
        }
    }

    /// Reads a snapshot without leaving access dates itself.
    private func quietly(_ volume: URL) async throws -> [String: String] { try await DiskThread.run(limit: 60) { DiskThread.leaveNoAccessDates(); return try self.snapshot(volume) } }

    @Test(arguments: ImageFormat.allCases) func nothingChanges(_ format: ImageFormat) async throws {
        let image = try DiskImage(format)
        let pod = try FakePod.make(at: image.volume, foreignTracks: 12)
        // Songs of a size that takes more than one read, with old dates, as on a real iPod.
        let big = pod.layout.music.appending(path: "F49/BIG.m4a")
        try Data((0..<(3 << 20)).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: big)
        try FileManager.default.removeItem(at: pod.layout.file(try MusicDatabase(parsing: DurableFiles.contents(pod.layout.database)).tracks[4].path)!)
        age(image.volume.appending(path: "iPod_Control"))
        try image.detach(); try image.attach()
        let fresh = try #require(Pod(at: image.volume)), before = try await quietly(image.volume)
        #expect(before.count > 60)

        var facts = try await Facts.gather(fresh)
        let plan = facts.plan(.full), volume = image.volume
        #expect(facts.files.count == 12); #expect(plan.knowsPositions); #expect(plan.bytes > 3 << 20)
        let result = await ReadTest(plan, reader: UncachedReader(volume: volume)) { DiskRegistry(behind: volume)?.counters }.run()
        #expect(result.ending == .complete); #expect(result.unreadable.isEmpty); #expect(result.bytesRead == plan.bytes); #expect(result.short.isEmpty)
        // It really came from the disk and not out of the Mac's memory.
        let counted = try #require(result.counters)
        #expect(counted.bytesRead >= 3 << 20, "macOS counted \(counted.bytesRead)")
        facts.readTest = result
        let report = Report(facts)
        _ = try report.withoutPrivateData().json()

        let after = try await quietly(image.volume)
        #expect(Set(after.keys) == Set(before.keys))
        for (path, line) in before where after[path] != line { Issue.record("\(path) changed: \(line) -> \(after[path] ?? "gone")") }

        // And it found what was there to find.
        #expect(report["music.signature"]?.state == .fine); #expect(report["music.missing"]?.details.count == 1); #expect(report["music.unused"]?.value?.hasPrefix("1 file") == true)
        #expect(report["disk.filesystem"]?.value == (format == .fat32 ? "FAT32" : "HFS+, journaled")); #expect(report["connection.usb"]?.state == .notAvailable)
        #expect(report["identity.model"]?.value == "iPod classic 160 GB (late 2009)"); #expect(report["identity.colour"]?.value == "silver"); #expect(report["identity.firmware"]?.value == "2.0.5")
        #expect(facts.sysInfo.reason == "the volume isn't on a USB device")
    }

    @Test(arguments: ImageFormat.allCases) func positionsAreWhereTheBytesAre(_ format: ImageFormat) throws {
        let image = try DiskImage(format)
        try FakePod.make(at: image.volume, foreignTracks: 0)
        var marks: [String: [UInt8]] = [:]
        for n in 0..<4 {
            let bytes = (0..<300_000).map { UInt8(truncatingIfNeeded: ($0 &* (n * 2 + 3)) >> 3 ^ n) }
            marks["iPod_Control/Music/F0\(n)/P\(n).m4a"] = Array(bytes.prefix(512))
            try Data(bytes).write(to: image.volume.appending(path: "iPod_Control/Music/F0\(n)/P\(n).m4a"))
        }
        let registry = try #require(DiskRegistry(behind: image.volume))
        #expect(registry.size == 60 << 20); #expect(registry.usb == nil)
        let files = ReadPlan.musicFiles(on: image.volume, volumeStart: registry.volumeStart)
        try image.detach()
        // The image has no partitions and isn't compressed, so a position on the disk is a position in the file.
        let disk = try Data(contentsOf: image.file)
        #expect(files.count == 4)
        for f in files {
            let real = try #require(disk.range(of: Data(marks[f.path]!))).lowerBound, told = try #require(f.position)
            // On FAT the tables in front are left out.
            #expect(format == .fat32 ? (0..<(2 << 20)).contains(real - Int(told)) : real == Int(told), "\(f.path): \(told), really \(real)")
        }
    }

    /// The command as people run it, from finding the iPod to the last byte read.
    @Test func theCommandChangesNothingEither() async throws {
        let image = try DiskImage(.hfsPlusJournaled), home = Scratch()
        try FakePod.make(at: image.volume, foreignTracks: 12)
        age(image.volume.appending(path: "iPod_Control"))
        try image.detach(); try image.attach()
        let before = try await quietly(image.volume)
        let r = try run(DiagnoseCommandTests.cli.path, ["diagnose", image.volume.path, "--read-test", "full", "--home", home.url.path], allowFailure: true)
        #expect(r.status == 0, "\(r.output)")
        let after = try await quietly(image.volume)
        #expect(Set(after.keys) == Set(before.keys))
        for (path, line) in before where after[path] != line { Issue.record("\(path) changed: \(line) -> \(after[path] ?? "gone")") }
    }

    @Test func aVanishedVolumeIsNotABrokenSong() throws {
        let image = try DiskImage(.hfsPlusJournaled)
        let pod = try FakePod.make(at: image.volume), reader = UncachedReader(volume: image.volume), file = ReadPlan.musicFiles(on: pod.layout.volume, volumeStart: 0)[0]
        try reader.open(file)
        #expect(throws: ReadError(ENOENT)) { try reader.open(TestFile(path: "iPod_Control/Music/F00/none.m4a", size: 1, position: nil)) }
        try image.detach(force: true)
        do { try reader.open(file); Issue.record("opened a file that's gone") } catch { #expect(error.isDeviceGone) }
    }
}

@Suite struct OtherModelMusicTests {
    /// An iPod 5.5 doesn't sign its database, a nano 3 signs it like the classic, and a nano 5 in a way jacket can't check.
    @Test(arguments: [("A450", "not needed", nil), ("A978", "valid", nil), ("C027", nil, "models it can write to")] as [(String, String?, String?)]) func signatures(order: String, value: String?, why: String?) async throws {
        let s = Scratch(), pod = try FakePod.make(at: s.folder("ipod"), model: order), facts = try await Facts.gather(pod), found = Report(facts)["music.signature"]
        #expect(found?.value == value, "\(pod.model.name)"); #expect(facts.music.value?.writeProblem == nil)
        if let why { #expect(found?.meaning.contains(why) == true) } else { #expect(found?.state == .fine) }
    }
}

@Suite struct CutOffSaveTests {
    /// jacket's gate finishes such a save. Looking must not.
    @Test func aCutOffSaveIsLeftAsItIs() async throws {
        let s = Scratch(), pod = try FakePod.make(at: s.folder("ipod")), waiting = pod.layout.database.appendingPathExtension("jacket-tmp")
        try FileManager.default.moveItem(at: pod.layout.database, to: waiting)
        let facts = try await Facts.gather(try #require(Pod(at: pod.layout.volume)))
        #expect(facts.music.reason?.contains("cut off") == true)
        #expect(FileManager.default.fileExists(atPath: waiting.path)); #expect(!FileManager.default.fileExists(atPath: pod.layout.database.path))
    }
}

@Suite struct DiagnoseCommandTests {
    static var cli: URL { Bundle(for: Marker.self).bundleURL.deletingLastPathComponent().appending(path: "jacket-cli") }
    private final class Marker {}

    @Test func textAndJSON() throws {
        let s = Scratch(), volume = s.folder("ipod"), home = s.url.appending(path: "home").path
        try FakePod.make(at: volume)
        func cli(_ a: String...) throws -> (output: String, status: Int32) { try run(Self.cli.path, ["diagnose", volume.path, "--home", home] + a, allowFailure: true) }
        var r = try cli()
        #expect(r.status == 0, "\(r.output)"); #expect(r.output.contains("Read test")); #expect(r.output.contains("HDSMARTData")); #expect(r.output.contains(Sample.guid.description))
        r = try cli("--read-test", "full", "--anonymous")
        #expect(r.status == 0, "\(r.output)"); #expect(!r.output.contains(Sample.guid.description)); #expect(r.output.contains("Every byte of every song came back."))
        // Standard output is JSON and nothing else.
        let p = Process(), out = Pipe()
        p.executableURL = Self.cli; p.arguments = ["diagnose", volume.path, "--json", "--home", home]; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile(), d = JSONDecoder()
        p.waitUntilExit()
        d.dateDecodingStrategy = .iso8601
        #expect(try d.decode(Report.self, from: data).groups.count == 6)
        #expect(try cli("--read-test", "thorough").status == 1)
    }

    /// `verify` says that a save was cut off, and leaves it alone.
    @Test func aCutOffSaveIsFinishedBySyncAndNotByVerify() throws {
        let s = Scratch(), pod = try FakePod.make(at: s.folder("ipod")), waiting = pod.layout.database.appendingPathExtension("jacket-tmp")
        try FileManager.default.moveItem(at: pod.layout.database, to: waiting)
        let r = try run(Self.cli.path, ["verify", pod.layout.volume.path, "--home", s.url.appending(path: "home").path], allowFailure: true)
        #expect(r.status == 1); #expect(r.output.contains("cut off"))
        #expect(FileManager.default.fileExists(atPath: waiting.path)); #expect(!FileManager.default.fileExists(atPath: pod.layout.database.path))
        // The next sync does, but not while something else has the iPod.
        let home = s.url.appending(path: "home"), sync = ["sync", pod.layout.volume.path, s.folder("library").path, "--home", home.path]
        let lock = try PodLock(Sample.guid, folder: home.appending(path: "Work"))
        #expect(try run(Self.cli.path, sync, allowFailure: true).status == 1); #expect(FileManager.default.fileExists(atPath: waiting.path))
        lock.release()
        let done = try run(Self.cli.path, sync, allowFailure: true)
        #expect(done.status == 0, "\(done.output)"); #expect(!FileManager.default.fileExists(atPath: waiting.path)); #expect(FileManager.default.fileExists(atPath: pod.layout.database.path))
    }

    @Test func notWhileSyncing() throws {
        let s = Scratch(), volume = s.folder("ipod"), home = s.url.appending(path: "home")
        try FakePod.make(at: volume)
        let lock = try PodLock(Sample.guid, folder: home.appending(path: "Work"))
        for test in [[], ["--read-test", "quick"]] {
            let r = try run(Self.cli.path, ["diagnose", volume.path, "--home", home.path] + test, allowFailure: true)
            // It stops before it has looked at anything.
            #expect(r.status == 1); #expect(r.output.contains("A sync with this iPod is running")); #expect(!r.output.contains("Asking the iPod"))
        }
        lock.release()
        #expect(try run(Self.cli.path, ["diagnose", volume.path, "--read-test", "quick", "--home", home.path], allowFailure: true).status == 0)
    }
}
