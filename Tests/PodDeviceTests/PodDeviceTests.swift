import Foundation
import PodDB
@testable import PodDevice
import Testing
import TestSupport

@Suite struct PodTests {
    @Test func readsAFolderThatLooksLikeAnIPod() throws {
        let s = Scratch()
        #expect(Pod(at: s.url) == nil)
        let pod = try FakePod.make(at: s.url)
        #expect(pod.guid == Sample.guid); #expect(pod.guidSource == .sysInfo); #expect(pod.usb == nil)
        #expect(pod.modelNumber == "C293"); #expect(pod.modelName == "iPod classic 160 GB (late 2009)"); #expect(pod.firmwareVersion == "2.0.5")
        #expect(pod.capacity > 0); #expect(pod.freeSpace > 0)
    }

    /// A whole volume without `iPod_Control`, on a USB device with the given product number.
    @Test func aBlankDiskIsAPodOnlyIfTheDeviceIsOne() throws {
        let image = try DiskImage(.hfsPlusJournaled)
        func look(_ product: Int) -> Pod? { Pod(at: image.volume) { _ in USBIdentity(vendorID: USBIdentity.apple, productID: product, serialNumber: Sample.guid.description) } }
        #expect(Pod(at: image.volume) == nil && look(0x8600) == nil)
        // An empty nano is recognised, but the gate doesn't let anybody set it up.
        let nano = try #require(look(0x1260))
        #expect(nano.isBlank && nano.model.generation == .nano2)
        #expect(throws: GateError.needsFinderSetup) { try WriteAccess.initializing(nano, named: "No") }
        #expect(throws: GateError.needsFinderSetup) { try WriteAccess.checking(nano) }
        // `jacket-cli ipods` asks this before it suggests setting one up.
        #expect(throws: GateError.needsFinderSetup) { try WriteAccess.checkSettingUp(nano) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: image.volume.path).allSatisfy { $0.hasPrefix(".") })
        let pod = try #require(look(USBIdentity.classicProduct))
        #expect(pod.isBlank && pod.guid == Sample.guid && PodConnection(pod) == .blank(pod))
        #expect(throws: Never.self) { try WriteAccess.checkSettingUp(pod) }
        // Setting up makes the folders; afterwards it's an ordinary iPod.
        let store = BackupStore(folder: Scratch().folder("backups"))
        #expect(try store.create(of: pod).files.isEmpty)
        #expect(throws: GateError.noDatabase) { try WriteAccess.checking(pod) }
        _ = try WriteAccess.initializing(pod, named: "Fresh")
        let after = try #require(look(USBIdentity.classicProduct))
        #expect(!after.isBlank && PodConnection(after) == .connected(after))
    }
    @Test func aDiskThatCantBeReadIsNotBlank() throws {
        let image = try DiskImage(.hfsPlusJournaled)
        try FakePod.make(at: image.volume)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: image.volume.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: image.volume.path) }
        #expect(Pod(at: image.volume) { _ in USBIdentity(vendorID: USBIdentity.apple, productID: USBIdentity.classicProduct, serialNumber: Sample.guid.description) } == nil)
    }

    @Test func prefersTheExtendedFile() throws {
        let s = Scratch()
        try FakePod.make(at: s.url)
        let extended = "<plist><dict>\n<key>FireWireGUID</key>\n<string>000A270011223344</string><key>VisibleBuildID</key><string>2.0.4</string></dict>"
        try Data(extended.utf8).write(to: PodLayout(volume: s.url).device.appending(path: "SysInfoExtended"))
        let pod = try #require(Pod(at: s.url))
        #expect(pod.guid == FireWireGUID("000A270011223344")); #expect(pod.guidSource == .sysInfoExtended); #expect(pod.firmwareVersion == "2.0.4")
    }

    @Test(arguments: ImageFormat.allCases) func readsAndEjectsVolumes(format: ImageFormat) async throws {
        let image = try DiskImage(format)
        let pod = try FakePod.make(at: image.volume)
        #expect(pod.filesystem == (format == .fat32 ? .fat32 : .hfsPlus)); #expect(!pod.isReadOnly)
        let handle = try FileHandle(forReadingFrom: pod.layout.database)
        await #expect(throws: EjectError.self) { try await pod.eject() }
        #expect(Pod(at: image.volume) != nil)
        try handle.close()
        try await pod.eject()
        image.forget()
        #expect(Pod(at: image.volume) == nil)
    }

    /// `statfs` on a folder answers with the disk it's on, here the Mac's own. Doesn't eject anything.
    @Test func onlyAVolumeOfItsOwnCanBeEjected() throws {
        func canBeEjected(_ pod: Pod) -> Bool {
            var fs = statfs()
            return statfs(pod.layout.volume.path, &fs) == 0 && pod.isMounted(fs)
        }
        let s = Scratch(), image = try DiskImage(.hfsPlusJournaled)
        #expect(try !canBeEjected(FakePod.make(at: s.url)))
        #expect(try canBeEjected(FakePod.make(at: image.volume)))
        let inside = image.volume.appending(path: "copy", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        #expect(try !canBeEjected(FakePod.make(at: inside)))
    }

    @Test func pathsStayInTheMusicFolder() {
        let l = PodLayout(volume: URL(filePath: "/Volumes/X"))
        #expect(l.file("iPod_Control/Music/F00/a.mp3")?.path == "/Volumes/X/iPod_Control/Music/F00/a.mp3")
        for bad in ["", "a.mp3", "iPod_Control/iTunes/iTunesDB", "iPod_Control/Music/../iTunes/iTunesDB", "../x/y", "iPod_Control/Music//a", "iPod_Control/Music/F00/."] { #expect(l.file(bad) == nil) }
    }

    @Test func reportsConnections() async throws {
        let s = Scratch()
        try FakePod.make(at: s.url)
        for await c in PodMonitor.changes(extraVolumes: [s.url]) {
            if case .connected(let pod) = c { #expect(pod.guid == Sample.guid) } else { Issue.record("\(c)") }
            break
        }
    }
}

@Suite struct GateTests {
    @Test func passesForTheRightDevice() throws {
        let s = Scratch()
        let pod = try FakePod.make(at: s.url)
        let access = try WriteAccess.checking(pod)
        try access.confirm()
        // Any change to the database afterwards closes the gate again.
        var db = Sample.database(1)
        try Data(db.serialized(signedFor: Sample.guid)).write(to: pod.layout.database)
        #expect(throws: GateError.changedSinceCheck) { try access.confirm() }
        #expect(try access.renewed().databaseHash != access.databaseHash)
    }

    @Test func staysShutOtherwise() throws {
        let s = Scratch()
        var pod = try FakePod.make(at: s.url)
        let database = pod.layout.database, sysInfo = pod.layout.device.appending(path: "SysInfo"), good = try Data(contentsOf: database)

        try Data("FirewireGuid: 0x000A270011223344\n".utf8).write(to: sysInfo)
        #expect(throws: GateError.signatureMismatch) { try WriteAccess.checking(#require(Pod(at: s.url))) }
        try Data("nothing here".utf8).write(to: sysInfo)
        #expect(throws: GateError.noGUID) { try WriteAccess.checking(#require(Pod(at: s.url))) }
        #expect(throws: GateError.noGUID) { try WriteAccess.initializing(#require(Pod(at: s.url)), named: "x") }
        try Data("FirewireGuid: 0x\(Sample.guid)\n".utf8).write(to: sysInfo)
        pod = try #require(Pod(at: s.url))

        var bytes = [UInt8](good)
        bytes[0x30] = 3
        try Data(bytes).write(to: database)
        #expect(throws: GateError.unsupportedSignature(3)) { try WriteAccess.checking(pod) }
        try good.prefix(good.count / 2).write(to: database)
        #expect { try WriteAccess.checking(pod) } throws: { if case GateError.unreadableDatabase = $0 { true } else { false } }
        #expect { try WriteAccess.initializing(pod, named: "x") } throws: { if case GateError.unreadableDatabase = $0 { true } else { false } }
        // A properly signed database with a count that contradicts its content can't be reproduced.
        bytes = [UInt8](good)
        let mhit = try #require(bytes.indices.first { bytes[$0...].starts(with: Array("mhip".utf8)) })
        bytes[mhit + 0x0C] = 9
        try Hash58.sign(&bytes, guid: Sample.guid)
        try Data(bytes).write(to: database)
        #expect(throws: GateError.notReproducible(offset: 0x58)) { try WriteAccess.checking(pod) }
        try FileManager.default.removeItem(at: database)
        #expect(throws: GateError.noDatabase) { try WriteAccess.checking(pod) }
        // Music files without a database: still not empty.
        #expect(throws: GateError.notEmpty) { try WriteAccess.initializing(pod, named: "x") }
    }

    /// The power went between removing the old name and giving the new one.
    @Test func finishesAnInterruptedReplacement() throws {
        let s = Scratch()
        let pod = try FakePod.make(at: s.url)
        let database = pod.layout.database, waiting = database.appendingPathExtension("jacket-tmp")
        let good = try Data(contentsOf: database)
        try FileManager.default.removeItem(at: database)
        try good.prefix(good.count - 9).write(to: waiting)
        #expect(throws: GateError.noDatabase) { try WriteAccess.checking(pod) }
        try good.write(to: waiting)
        // It's a change, so only somebody who holds the lock may ask for it.
        #expect(throws: GateError.unfinishedReplacement) { try WriteAccess.checking(pod) }
        #expect(FileManager.default.fileExists(atPath: waiting.path) && !FileManager.default.fileExists(atPath: database.path))
        #expect(try WriteAccess.checking(pod, finishing: true).databaseHash == DurableFiles.sha256([UInt8](good)))
        #expect(try Data(contentsOf: database) == good)
        #expect(!FileManager.default.fileExists(atPath: waiting.path))
    }

    @Test func setsUpAnEmptyIPodOnRequest() throws {
        let s = Scratch()
        let device = s.folder("iPod_Control/Device")
        try Data("FirewireGuid: 0x\(Sample.guid)\n".utf8).write(to: device.appending(path: "SysInfo"))
        let pod = try #require(Pod(at: s.url))
        let access = try WriteAccess.initializing(pod, named: "Fresh")
        let db = try MusicDatabase(parsing: Data(contentsOf: pod.layout.database))
        #expect(db.deviceName == "Fresh"); #expect(db.tracks.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: pod.layout.music.path).count == 50)
        try access.confirm()
        _ = try WriteAccess.initializing(pod, named: "Again")
        #expect(throws: GateError.notEmpty) { try WriteAccess.initializing(FakePod.make(at: s.url), named: "x") }
    }

    @Test func refusesReadOnlyVolumes() throws {
        let image = try DiskImage(.hfsPlusJournaled)
        try FakePod.make(at: image.volume)
        try image.detach()
        try image.attach(readOnly: true)
        #expect(throws: GateError.readOnlyVolume) { try WriteAccess.checking(#require(Pod(at: image.volume))) }
        try image.detach()
        image.forget()
    }
}

/// A disk that doesn't answer isn't an empty one. Folders without the right to list them play the failing disk.
@Suite struct UnreadableTests {
    let s = Scratch()
    func mode(_ url: URL, _ m: Int) throws { try FileManager.default.setAttributes([.posixPermissions: m], ofItemAtPath: url.path) }

    @Test func aDatabaseOutOfSightIsNotAMissingOne() throws {
        let pod = try FakePod.make(at: s.folder("pod")), l = pod.layout
        try mode(l.itunes, 0)
        #expect(throws: GateError.unreadable(l.database.path)) { try WriteAccess.checking(pod) }
        #expect(throws: GateError.unreadable(l.database.path)) { try WriteAccess.initializing(pod, named: "x") }
        try mode(l.itunes, 0o755)
        _ = try WriteAccess.checking(pod)
        // Nor is a save that was cut off and can't be read now.
        let waiting = l.database.appendingPathExtension("jacket-tmp")
        try FileManager.default.moveItem(at: l.database, to: waiting)
        try mode(waiting, 0)
        #expect(throws: GateError.unreadable(waiting.path)) { try WriteAccess.checking(pod) }
        try mode(waiting, 0o644)
        #expect(throws: GateError.unfinishedReplacement) { try WriteAccess.checking(pod) }
    }

    @Test func songsOutOfSightStopSettingUp() throws {
        let pod = try FakePod.make(at: s.folder("pod")), l = pod.layout, inside = l.music.appending(path: "F00")
        try FileManager.default.removeItem(at: l.database)
        // Can be written to, so only the search stands in the way.
        for folder in [l.music, inside] {
            try mode(folder, 0o300)
            #expect(throws: (any Error).self) { try WriteAccess.initializing(pod, named: "x") }
            #expect(!FileManager.default.fileExists(atPath: l.database.path))
            try mode(folder, 0o755)
        }
        #expect(throws: GateError.notEmpty) { try WriteAccess.initializing(pod, named: "x") }
        for f in try FileManager.default.subpathsOfDirectory(atPath: l.music.path) where f.contains(".") { try FileManager.default.removeItem(at: l.music.appending(path: f)) }
        try mode(inside, 0o300)
        #expect(throws: GateError.unreadable(inside.path)) { try WriteAccess.initializing(pod, named: "x") }
        // Without the folder there are no songs, and that's fine.
        try mode(inside, 0o755)
        try FileManager.default.removeItem(at: l.music)
        _ = try WriteAccess.initializing(pod, named: "x")
    }

    @Test func aBackupIsCompleteOrFails() throws {
        let pod = try FakePod.make(at: s.folder("pod")), l = pod.layout, store = BackupStore(folder: s.folder("backups"))
        for (url, path) in [(l.itunes, "iPod_Control/iTunes"), (l.artwork, "iPod_Control/Artwork"), (l.database, "iPod_Control/iTunes/iTunesDB")] {
            try mode(url, 0)
            #expect(throws: BackupError.unreadable(path)) { try store.create(of: pod) }
            // A copy of the whole disk goes on without it and says so.
            #expect(try store.create(of: pod, scope: .everything).skipped == [path])
            try mode(url, 0o755)
        }
        #expect(store.list(for: Sample.guid).allSatisfy { $0.scope == .everything })
        // jacket only reads this one, so it doesn't stop a sync.
        try mode(l.device, 0)
        #expect(try store.create(of: pod).skipped == ["iPod_Control/Device"])
        try mode(l.device, 0o755)
        // A folder that isn't there has nothing to back up.
        try FileManager.default.removeItem(at: l.artwork)
        #expect(try store.create(of: pod).skipped.isEmpty)
    }
}

@Suite struct BackupTests {
    @Test func copiesAndRestoresTheDatabases() throws {
        let s = Scratch(), pod = try FakePod.make(at: s.folder("pod")), store = BackupStore(folder: s.folder("backups"))
        let original = try Data(contentsOf: pod.layout.database)
        let backup = try store.create(of: pod)
        #expect(Set(backup.files.map(\.path)) == ["iPod_Control/iTunes/iTunesDB", "iPod_Control/iTunes/iTunesPrefs", "iPod_Control/Device/SysInfo"])
        #expect(store.list(for: Sample.guid) == [backup])
        try store.verify(backup)

        try Data("broken".utf8).write(to: pod.layout.database)
        try Data("counts of the broken one".utf8).write(to: pod.layout.playCounts)
        try FileManager.default.removeItem(at: #require(pod.layout.file("iPod_Control/Music/F01/T1.m4a")))
        #expect(try store.restore(backup, to: pod) == ["iPod_Control/Music/F01/T1.m4a"])
        #expect(try Data(contentsOf: pod.layout.database) == original)
        #expect(!FileManager.default.fileExists(atPath: pod.layout.playCounts.path))
        _ = try WriteAccess.checking(pod)
    }

    @Test func theBackupToRestoreIsNotCleanedUp() throws {
        let s = Scratch(), pod = try FakePod.make(at: s.folder("pod")), store = BackupStore(folder: s.folder("backups"), keep: 3)
        let made = try (0..<3).map { try store.create(of: pod, now: Date(timeIntervalSince1970: 1_700_000_000 + Double($0))) }
        let new = try store.create(of: pod, sparing: made[1], now: Date(timeIntervalSince1970: 1_700_000_009))
        #expect(store.list(for: Sample.guid) == [new, made[2], made[1], made[0]])
        try store.restore(made[1], to: pod)
    }

    @Test func noticesDamageAndOtherDevices() throws {
        let s = Scratch(), pod = try FakePod.make(at: s.folder("pod")), store = BackupStore(folder: s.folder("backups"))
        let backup = try store.create(of: pod)
        let other = try FakePod.make(at: s.folder("other"), guid: FireWireGUID("000A270011223344")!)
        #expect(throws: BackupError.otherDevice) { try store.restore(backup, to: other) }
        try Data("x".utf8).write(to: store.location(of: backup).appending(path: "files/iPod_Control/iTunes/iTunesPrefs"))
        #expect(throws: BackupError.damaged("iPod_Control/iTunes/iTunesPrefs")) { try store.restore(backup, to: pod) }
    }

    @Test func copiesEverythingIncludingHiddenFiles() throws {
        let s = Scratch(), pod = try FakePod.make(at: s.folder("pod")), store = BackupStore(folder: s.folder("backups"))
        try Data("h".utf8).write(to: pod.layout.volume.appending(path: ".hidden"))
        try FileManager.default.createDirectory(at: pod.layout.volume.appending(path: "Notes"), withIntermediateDirectories: true)
        try Data("n".utf8).write(to: pod.layout.volume.appending(path: "Notes/Ünï.txt"))
        let backup = try store.create(of: pod, scope: .everything)
        #expect(backup.files.count == 8)
        #expect(backup.files.contains { $0.path == ".hidden" }); #expect(backup.files.contains { $0.path.hasPrefix("Notes/") })
        try store.verify(backup)
    }

    @Test func keepsTheFirstAndTheLatest() throws {
        let s = Scratch(), pod = try FakePod.make(at: s.folder("pod")), store = BackupStore(folder: s.folder("backups"), keep: 3)
        let all = try (0..<6).map { try store.create(of: pod, now: Sample.now.addingTimeInterval(Double($0) * 60)).id }
        #expect(store.list(for: Sample.guid).map(\.id) == [all[5], all[4], all[0]])
    }
}

@Suite struct DurableFilesTests {
    @Test(arguments: ImageFormat.allCases) func replacesAndCopies(format: ImageFormat) throws {
        let image = try DiskImage(format, megabytes: 40), s = Scratch()
        let target = image.volume.appending(path: "f")
        try DurableFiles.replace(target, with: [1, 2, 3])
        try DurableFiles.replace(target, with: [4])
        #expect(try DurableFiles.contents(target) == [4])
        let big = (0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }
        let source = s.url.appending(path: "big")
        try Data(big).write(to: source)
        #expect(try DurableFiles.copy(source, to: target, readBack: true) == DurableFiles.sha256(big))
        #expect(try DurableFiles.contents(target) == big)
        // A full volume leaves neither a new file nor a temporary one.
        try Data(count: 60_000_000).write(to: source)
        #expect { try DurableFiles.copy(source, to: image.volume.appending(path: "g"), readBack: false) } throws: { ($0 as? FileError)?.isOutOfSpace == true }
        #expect(try FileManager.default.contentsOfDirectory(atPath: image.volume.path).filter { !$0.hasPrefix(".") } == ["f"])
    }
}

@Suite struct CapabilityTests {
    /// The device is believed before a file on its disk, and an unknown device isn't written to.
    @Test func theProductNumberDecides() throws {
        let image = try DiskImage(.fat32)
        try FakePod.make(at: image.volume, model: "C293")
        func look(_ product: Int) throws -> Pod { try #require(Pod(at: image.volume) { _ in USBIdentity(vendorID: USBIdentity.apple, productID: product, serialNumber: Sample.guid.description) }) }
        #expect(try !WriteAccess.checking(look(0x1261)).capabilities.isExperimental)
        #expect(try WriteAccess.checking(look(0x1262)).capabilities == PodModel.Generation.nano3.capabilities)
        // This one wants no signature, and the database has one.
        #expect(throws: GateError.unsupportedSignature(1)) { try WriteAccess.checking(look(0x1209)) }
        #expect(throws: GateError.unsupportedGeneration(.nano5)) { try WriteAccess.checking(look(0x1265)) }
        for p in [0x1206, 0x1290] { #expect(throws: GateError.unsupportedModel) { try WriteAccess.checking(look(p)) } }
    }

    /// If only the family is certain, that has to be enough to know what it needs.
    @Test func sharedProductNumbersNeedTheSame() {
        for g in PodModel.Generation.allCases { for c in g.candidates { #expect(c.capabilities == g.capabilities, "\(g)") } }
    }

    /// Sizes in bytes, as libgpod's table and real iPods' own descriptions give them.
    @Test func coverSizes() {
        func sizes(_ g: PodModel.Generation) -> [UInt32: Int] { Dictionary(uniqueKeysWithValues: g.capabilities!.artwork.map { ($0.id, $0.byteCount) }) }
        #expect(sizes(.photo) == [1016: 39200, 1017: 6272])
        #expect(sizes(.fifth) == [1028: 20000, 1029: 80000])
        #expect(sizes(.nano1) == [1027: 20000, 1031: 3528] && sizes(.nano2) == sizes(.nano1))
        #expect(sizes(.nano3) == [1055: 32768, 1060: 204_800, 1061: 6160, 1068: 32768])
        #expect(sizes(.nano4) == [1055: 32768, 1068: 32768, 1071: 115_200, 1074: 5000, 1078: 12800, 1084: 115_200])
        for g in [PodModel.Generation.third, .fourth, .miniAny] { #expect(sizes(g).isEmpty) }
    }
}
