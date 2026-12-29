import Foundation
import PodDB
import PodDevice
import PodSync
import TestSupport
import Testing
@testable import JacketModel

/// The app's model on real files: a small library and a folder that plays the iPod.
@Suite @MainActor struct LiveTests {
    let scratch = Scratch(), home: URL, volume: URL, music: URL

    init() throws {
        home = scratch.folder("home"); volume = scratch.folder("pod"); music = scratch.folder("music")
        try FakeLibrary.make(at: music)
    }
    func model(_ preferences: Preferences = Preferences(inMemory: ())) async -> AppModel {
        let m = AppModel(backend: LiveBackend(home: home, onlyVolume: volume), preferences: preferences, home: home)
        m.start()
        m.chooseLibrary(music)
        _ = await wait { m.libraryState == .ready && m.device != .none }
        return m
    }
    var backups: [URL] { (try? FileManager.default.contentsOfDirectory(at: home.appending(path: "Backups"), includingPropertiesForKeys: nil)) ?? [] }

    @Test func fromPluggingInToUpToDate() async throws {
        let pod = try FakePod.make(at: volume), library = content(music)
        let m = await model()
        // Music from elsewhere: nothing is written before someone decides.
        let untouched = content(volume)
        #expect(m.plan == nil)
        m.sync()
        #expect(!m.isSyncing && content(volume) == untouched && backups.isEmpty)
        m.decide(use: true)
        #expect(m.changeCount == 9)
        m.sync()
        try #require(await wait(60) { m.latest != nil })
        #expect(m.latest!.report.added == 9 && m.latest!.report.failures.isEmpty)
        #expect(!backups.isEmpty && !m.latest!.report.backupID.isEmpty)
        #expect(m.syncButton.title == "Up to date" && m.changeCount == 0)
        #expect(m.podState!.otherTracks.count == 3 && m.podState!.jacketTracks.count == 9)
        #expect(content(music) == library, "the library is read only")
        _ = try WriteAccess.checking(pod)

        // A week later.
        try FakeLibrary.change(at: music)
        m.rescan()
        try #require(await wait { m.changeCount > 0 })
        #expect(Set(m.changeRows.map(\.section)) == [.add, .remove, .update])
        m.sync()
        try #require(await wait(60) { m.latest != nil })
        #expect(m.changeCount == 0 && m.pastSyncs.count == 2)
        // The history and the ticks are still there next time.
        let again = await model()
        #expect(again.pastSyncs.count == 2 && again.changeCount == 0)
    }

    /// The power went between removing the old database's name and giving the new one.
    @Test func songsShowUpAfterAPowerCutDuringASave() async throws {
        let pod = try FakePod.make(at: volume), database = pod.layout.database
        try FileManager.default.moveItem(at: database, to: database.appendingPathExtension("jacket-tmp"))
        let m = await model()
        #expect(m.connectedPod?.problem == nil && m.podState?.otherTracks.count == 3)
    }

    @Test func aPodWithAWrongSignatureIsRefusedAndNotTouched() async throws {
        let pod = try FakePod.make(at: volume, foreignTracks: 0)
        var bytes = try Data(contentsOf: pod.layout.database)
        bytes[0x58] ^= 1
        try bytes.write(to: pod.layout.database)
        let before = content(volume), m = await model()
        #expect(m.connectedPod?.problem != nil && !m.syncButton.isEnabled)
        m.sync(); m.setUpPod(); m.forgetPod()
        _ = await wait(1) { false }
        #expect(content(volume) == before && m.latest == nil)
    }

    @Test func aDatabaseDamagedAfterTheLookStopsTheSync() async throws {
        let pod = try FakePod.make(at: volume, foreignTracks: 0), m = await model()
        #expect(m.syncButton.isEnabled)
        try Data("rubbish".utf8).write(to: pod.layout.database)
        let before = content(volume)
        m.sync()
        try #require(await wait { m.note("sync") != nil })
        #expect(content(volume) == before && m.latest == nil && m.connectedPod?.problem == .unreadable)
    }

    @Test func settingUpBacksUpFirstAndGivesAnEmptyPod() async throws {
        let pod = try FakePod.make(at: volume, foreignTracks: 0)
        try FileManager.default.removeItem(at: pod.layout.database)
        let m = await model()
        #expect(m.connectedPod?.problem == .needsSetup && !m.syncButton.isEnabled)
        m.perform(.setUpPod)
        try #require(await wait { m.connectedPod?.problem == nil })
        #expect(backups.count >= 1 && m.podState?.tracks.isEmpty == true && m.syncButton.isEnabled)
    }

    @Test func settingUpWaitsUntilNothingElseHasTheIPod() async throws {
        let pod = try FakePod.make(at: volume, foreignTracks: 0)
        try FileManager.default.removeItem(at: pod.layout.database)
        // As a sync from the command line or a disk test does.
        let lock = try PodLock(#require(pod.guid), folder: home.appending(path: "Work")), before = content(volume), m = await model()
        m.setUpPod()
        try #require(await wait { m.note("pod") != nil })
        #expect(m.note("pod")?.text.contains("is running") == true); #expect(content(volume) == before); #expect(backups.isEmpty)
        lock.release()
        m.setUpPod()
        try #require(await wait { m.connectedPod?.problem == nil })
        #expect(m.podState?.tracks.isEmpty == true); #expect(m.note("pod") == nil)
    }

    /// The app can't know that the command line is syncing, so its button is there.
    @Test func ejectingWaitsForASyncFromTheCommandLine() async throws {
        let s = Scratch(), image = try await Task.detached { try DiskImage(.hfsPlusJournaled) }.value
        try FakePod.make(at: image.volume)
        let lock = try PodLock(Sample.guid, folder: s.url.appending(path: "Work"))
        let m = AppModel(backend: LiveBackend(home: s.url, onlyVolume: image.volume), preferences: Preferences(inMemory: ()), home: s.url)
        m.start()
        try #require(await wait { m.canEject })
        m.eject()
        try #require(await wait { m.note("eject") != nil })
        #expect(m.note("eject")?.text.contains("is running") == true); #expect(Pod(at: image.volume) != nil)
        lock.release()
        m.eject()
        try #require(await wait { m.wasEjected })
        #expect(Pod(at: image.volume) == nil)
        image.forget()
    }

    @Test func aDiskThatDoesntAnswerIsNotOfferedForSettingUp() async throws {
        let s = Scratch(), volume = s.folder("ipod"), itunes = try FakePod.make(at: volume).layout.itunes, backend = LiveBackend(home: s.folder("home"), onlyVolume: volume)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: itunes.path)
        guard case .pod(let pod) = await backend.currentDevice(), case .refused(let why) = pod.problem else { Issue.record("offered"); return }
        #expect(why.contains("can't tell whether there's music on it"))
        await #expect(throws: BackupError.unreadable("iPod_Control/iTunes")) { try await backend.setUp(pod, name: "x") }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: itunes.path)
        guard case .pod(let again) = await backend.currentDevice() else { Issue.record("gone"); return }
        #expect(again.problem == nil)
    }

    @Test func settingUpIsRefusedWhileMusicFilesAreThere() async throws {
        let pod = try FakePod.make(at: volume)
        try FileManager.default.removeItem(at: pod.layout.database)
        let before = content(volume), m = await model()
        m.setUpPod()
        try #require(await wait { m.note("pod") != nil })
        #expect(content(volume) == before && !m.syncButton.isEnabled)
    }

    @Test func forgettingKeepsTheMusic() async throws {
        try FakePod.make(at: volume, foreignTracks: 0)
        let m = await model()
        m.sync()
        try #require(await wait(60) { m.latest != nil })
        let songs = content(PodLayout(volume: volume).music)
        m.askToForget()
        #expect(m.alert != nil)
        m.forgetPod()
        try #require(await wait { m.podState?.jacketTracks.isEmpty == true })
        #expect(m.podState!.otherTracks.count == 9 && content(PodLayout(volume: volume).music) == songs)
        // It now counts as music from elsewhere, so jacket asks again.
        #expect(m.plan == nil)
    }

    @Test func aLibraryThatGoesAwayRemovesNothing() async throws {
        try FakePod.make(at: volume, foreignTracks: 0)
        let m = await model()
        m.sync()
        try #require(await wait(60) { m.latest != nil })
        let away = scratch.url.appending(path: "away")
        try FileManager.default.moveItem(at: music, to: away)
        // An empty folder is left behind, as when a server isn't mounted.
        try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
        m.rescan()
        try #require(await wait { m.libraryState != .ready })
        #expect(m.plan == nil && m.changeCount == 0 && !m.syncButton.isEnabled)
        try FileManager.default.removeItem(at: music)
        try FileManager.default.moveItem(at: away, to: music)
        m.rescan()
        try #require(await wait { m.libraryState == .ready })
        #expect(m.changeCount == 0)
    }
}
