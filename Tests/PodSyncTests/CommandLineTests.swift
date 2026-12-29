import Foundation
import PodDB
import PodDevice
@testable import PodSync
import Testing
import TestSupport

@Suite struct CommandLineTests {
    @Test func fromEmptyToFullAndBack() throws {
        let s = Scratch(), root = s.folder("library"), volume = s.folder("ipod"), home = s.url.appending(path: "home").path
        try FakeLibrary.make(at: root)
        try FileManager.default.createDirectory(at: volume.appending(path: "iPod_Control/Device"), withIntermediateDirectories: true)
        try Data("ModelNumStr: xC293\nFirewireGuid: 0x\(Sample.guid)\n".utf8).write(to: volume.appending(path: "iPod_Control/Device/SysInfo"))
        func cli(_ a: String...) throws -> (output: String, status: Int32) { try run(InterruptionTests.cli.path, a + ["--home", home], allowFailure: true) }

        // Without a database nothing happens until someone asks for it.
        var r = try cli("sync", volume.path, root.path)
        #expect(r.status == 1); #expect(r.output.contains("initialize"))
        // Not while something else, such as a disk test in the app, has the iPod.
        let lock = try PodLock(Sample.guid, folder: URL(filePath: home).appending(path: "Work"))
        r = try cli("initialize", volume.path, "My iPod")
        #expect(r.status == 1); #expect(r.output.contains("A sync with this iPod is running"))
        #expect(!FileManager.default.fileExists(atPath: PodLayout(volume: volume).itunes.path))
        lock.release()

        // Not without a backup either. Here something is in the way of its folder.
        let store = URL(filePath: home).appending(path: "Backups")
        try Data().write(to: store)
        r = try cli("initialize", volume.path, "My iPod")
        #expect(r.status == 1); #expect(r.output.contains("couldn't be backed up, so nothing was changed"), "\(r.output)")
        #expect(!FileManager.default.fileExists(atPath: PodLayout(volume: volume).itunes.path))
        try FileManager.default.removeItem(at: store)

        r = try cli("initialize", volume.path, "My iPod")
        #expect(r.status == 0, "\(r.output)")
        let first = try #require(BackupStore(folder: store).list(for: Sample.guid).first)
        // From before the first write: only what was there.
        #expect(first.files.map(\.path) == ["iPod_Control/Device/SysInfo"]); #expect(r.output.contains(first.id))
        r = try cli("inspect", volume.path)
        #expect(r.status == 0); #expect(r.output.contains("My iPod")); #expect(r.output.contains("0 tracks"))

        // One track, as for a first try with a real iPod.
        r = try cli("sync", volume.path, root.path, "--only", "Ünits/First (2001)/01 - First 1.flac", "--no-artwork")
        #expect(r.status == 0, "\(r.output)"); #expect(r.output.contains("complete: 1 added"))
        #expect(try cli("verify", volume.path).status == 0)
        let backups = try cli("backups", volume.path).output.split(separator: "\n")
        // The newest comes first; the other one is from setting up.
        #expect(backups.count == 2); #expect(backups.last?.hasPrefix(first.id) == true)

        r = try cli("plan", volume.path, root.path)
        #expect(r.output.contains("8 to add, 0 to remove, 1 to update"), "\(r.output)")
        #expect(try cli("sync", volume.path, root.path).status == 0)
        #expect(try cli("backup", volume.path, "--everything").status == 0)

        // A track that lost its file is noticed.
        let db = try MusicDatabase(parsing: DurableFiles.contents(PodLayout(volume: volume).database)), file = PodLayout(volume: volume).file(db.tracks[4].path)!, data = try Data(contentsOf: file)
        try FileManager.default.removeItem(at: file)
        r = try cli("verify", volume.path)
        #expect(r.status == 1); #expect(r.output.contains("1 missing"))
        try data.write(to: file)

        // Back to the empty database, but not while a sync or a disk test has the iPod. That comes before any other check.
        let backup = String(backups[0].prefix { $0 != " " }), database = PodLayout(volume: volume).database, full = try DurableFiles.contents(database)
        let busy = try PodLock(Sample.guid, folder: URL(filePath: home).appending(path: "Work"))
        for id in [backup, "nonsense"] {
            r = try cli("restore", volume.path, id)
            #expect(r.status == 1); #expect(r.output.contains("A sync with this iPod is running"), "\(r.output)")
        }
        #expect(try DurableFiles.contents(database) == full)
        busy.release()
        r = try cli("restore", volume.path, backup)
        #expect(r.status == 0, "\(r.output)")
        #expect(try MusicDatabase(parsing: DurableFiles.contents(PodLayout(volume: volume).database)).tracks.isEmpty)
        #expect(try cli("nonsense").status == 1); #expect(try cli("sync", volume.path, root.path, "--only", "nothing").status == 1)
    }

    @Test func restoringCanBeUndone() throws {
        let s = Scratch(), pod = try FakePod.make(at: s.folder("ipod")), l = pod.layout, home = s.url.appending(path: "home"), store = BackupStore(folder: home.appending(path: "Backups"))
        func restore(_ b: Backup, _ more: String...) throws -> (output: String, status: Int32) {
            try run(InterruptionTests.cli.path, ["restore", l.volume.path, b.id, "--home", home.path] + more, allowFailure: true)
        }
        let good = try DurableFiles.contents(l.database), old = try store.create(of: pod)
        // Even a damaged database is kept.
        let broken = [UInt8]("broken".utf8)
        try DurableFiles.replace(l.database, with: broken)
        var r = try restore(old)
        #expect(r.status == 0, "\(r.output)"); #expect(try DurableFiles.contents(l.database) == good)
        let before = try #require(store.list(for: Sample.guid).first)
        #expect(before != old); #expect(r.output.contains("backup from before: \(before.id)"))
        #expect(try DurableFiles.contents(store.location(of: before).appending(path: "files/iPod_Control/iTunes/iTunesDB")) == broken)

        // One that can't be read at all stops it, until someone says that it may go.
        try DurableFiles.replace(l.database, with: broken)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: l.database.path)
        r = try restore(old)
        #expect(r.status == 1); #expect(r.output.contains("nothing was changed")); #expect(r.output.contains("--without-backup"), "\(r.output)")
        #expect(throws: (any Error).self) { try DurableFiles.contents(l.database) }
        r = try restore(old, "--without-backup")
        #expect(r.status == 0, "\(r.output)"); #expect(r.output.contains("Going on without")); #expect(try DurableFiles.contents(l.database) == good)
        #expect(store.list(for: Sample.guid).count == 2)
    }

    @Test func aBackupWaitsForASync() throws {
        let s = Scratch(), pod = try FakePod.make(at: s.folder("ipod")), home = s.url.appending(path: "home"), store = BackupStore(folder: home.appending(path: "Backups"))
        let lock = try PodLock(Sample.guid, folder: home.appending(path: "Work"))
        for more in [[], ["--everything"]] {
            let r = try run(InterruptionTests.cli.path, ["backup", pod.layout.volume.path, "--home", home.path] + more, allowFailure: true)
            #expect(r.status == 1); #expect(r.output.contains("A sync with this iPod is running"), "\(r.output)")
        }
        #expect(store.list(for: Sample.guid).isEmpty)
        lock.release()
        let r = try run(InterruptionTests.cli.path, ["backup", pod.layout.volume.path, "--home", home.path], allowFailure: true)
        #expect(r.status == 0, "\(r.output)"); #expect(store.list(for: Sample.guid).count == 1)
    }

    @Test func ejectingWaitsForASync() throws {
        let s = Scratch(), image = try DiskImage(.hfsPlusJournaled), home = s.url.appending(path: "home"), eject = ["eject", image.volume.path, "--home", home.path]
        try FakePod.make(at: image.volume)
        let lock = try PodLock(Sample.guid, folder: home.appending(path: "Work"))
        var r = try run(InterruptionTests.cli.path, eject, allowFailure: true)
        #expect(r.status == 1); #expect(r.output.contains("A sync with this iPod is running"), "\(r.output)"); #expect(Pod(at: image.volume) != nil)
        lock.release()
        r = try run(InterruptionTests.cli.path, eject, allowFailure: true)
        #expect(r.status == 0, "\(r.output)"); #expect(Pod(at: image.volume) == nil)
        if r.status == 0 { image.forget() }
    }

    @Test func aForeignSignatureIsRefused() throws {
        let s = Scratch(), volume = s.folder("ipod")
        let pod = try FakePod.make(at: volume), before = try DurableFiles.contents(pod.layout.database)
        try Data("ModelNumStr: xC293\nFirewireGuid: 0x000A270099999999\n".utf8).write(to: pod.layout.device.appending(path: "SysInfo"))
        let r = try run(InterruptionTests.cli.path, ["verify", volume.path], allowFailure: true)
        #expect(r.status == 1); #expect(r.output.contains("doesn't match"))
        #expect(try DurableFiles.contents(pod.layout.database) == before)
    }
}
