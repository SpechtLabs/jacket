import Foundation
import PodDB
import PodDevice
import PodDiagnostics
import PodSync
import TestSupport
import Testing
@testable import JacketModel

@Suite @MainActor struct DiagnosticsTests {
    private func demo(_ scene: DemoScene) async throws -> AppModel {
        let m = DemoBackend.model(scene, pace: .milliseconds(1))
        m.start()
        await DemoBackend.play(scene, on: m)
        try #require(await wait { m.diagnostics.report != nil })
        return m
    }

    @Test func aHealthyIPodAndAWornOne() async throws {
        let good = try await demo(.healthyDisk)
        try #require(await wait { good.diagnostics.report?.readTest != nil && !good.diagnostics.isBusy })
        #expect(good.diagnostics.report!.attention.isEmpty); #expect(good.diagnostics.report!.readTest!.ending == .complete)
        let worn = try await demo(.wornDisk)
        try #require(await wait { worn.diagnostics.report?.readTest != nil && !worn.diagnostics.isBusy })
        let r = worn.diagnostics.report!
        #expect(r["disk.unreadable"]?.value == "2 files"); #expect(r["disk.slow"]?.state == .look); #expect(r["smart.pending"]?.state == .problem)
        #expect(worn.diagnostics.fullEstimate.contains("at the speed of the last test"))
        let shared = worn.diagnostics.report(withPrivateData: false)!.text(), whole = worn.diagnostics.report(withPrivateData: true)!.text()
        #expect(!shared.contains(DemoBackend.serialNumber) && !shared.contains(DemoBackend.guid.description)); #expect(whole.contains(DemoBackend.serialNumber))
    }

    @Test func littleToSee() async throws {
        let m = try await demo(.littleKnown)
        #expect(!m.diagnostics.hasMusic)
        m.testDisk(.quick)
        #expect(!m.diagnostics.isTesting); #expect(m.diagnostics.report!["identity.firmware"]?.state == .notAvailable)
    }

    @Test func aTestAndASyncKeepOutOfEachOthersWay() async throws {
        let m = try await demo(.diskTest)
        try #require(await wait { m.diagnostics.isTesting })
        #expect(!m.syncButton.isEnabled); #expect(m.syncButton.help.contains("being tested")); #expect(!m.canEject); #expect(!m.canForget)
        m.sync()
        #expect(!m.isSyncing)
        m.show(.pod)
        #expect(m.note("test") != nil)
        m.diagnostics.cancelTest()
        try #require(await wait { !m.diagnostics.isBusy })
        #expect(m.diagnostics.report?.readTest?.ending == .cancelled)
        m.sync()
        #expect(m.isSyncing)
        // And the other way round.
        #expect(!m.canTest)
        m.testDisk(.quick); m.checkHealthAgain(); m.show(.diagnostics)
        #expect(!m.diagnostics.isBusy)
        m.stop()
        // What it said about the music is old now. It says so, and looks again when the page is opened the next time.
        try #require(await wait { !m.isSyncing })
        #expect(!m.diagnostics.isBusy); #expect(m.diagnostics.isOutdated)
        let before = m.diagnostics.report?.date
        m.show(.pod); m.show(.diagnostics)
        try #require(await wait { m.diagnostics.report?.date != before })
        #expect(!m.diagnostics.isOutdated)
    }

    @Test func readingsAreKeptAfterUnplugging() async throws {
        let m = try await demo(.healthyDisk)
        try #require(await wait { !m.diagnostics.isBusy && m.canEject })
        m.eject()
        try #require(await wait { m.connectedPod == nil && !m.isEjecting })
        // The values are read off an iPod that isn't plugged in.
        #expect(m.diagnostics.report != nil); #expect(!m.diagnostics.isConnected); #expect(m.diagnostics.canKeepReadings)
        m.diagnostics.add(Reading(reallocs: 2, pending: 0))
        #expect(m.diagnostics.report?["smart.reallocs"]?.state == .look)
        #expect(ReadingStore(folder: m.home.appending(path: "Diagnostics")).readings(of: DemoBackend.guid.description).count == 1)
        m.diagnostics.remove(m.diagnostics.readings[0].id)
        #expect(m.diagnostics.readings.isEmpty)
    }

    /// The iPod gets a request from jacket only when somebody wants a diagnosis.
    @Test func connectingSendsNoRequest() async throws {
        // Off the main thread: hdiutil takes seconds, and the other tests in this process wait for that thread.
        let image = try await Task.detached { try DiskImage(.hfsPlusJournaled) }.value, home = Scratch(), asked = Requests()
        try FakePod.make(at: image.volume)
        // Like most iPods, it doesn't say on its disk which colour it has.
        try Data("FirewireGuid: 0x\(Sample.guid)\n".utf8).write(to: PodLayout(volume: image.volume).device.appending(path: "SysInfo"))
        let backend = LiveBackend(home: home.url, onlyVolume: image.volume) { _ in asked.add(); return .found(SysInfo(values: ["SerialNumber": "8K0230ZZ9ZU"])) }
        func start() async throws -> AppModel {
            let m = AppModel(backend: backend, preferences: Preferences(inMemory: ()), home: home.url)
            m.start()
            try #require(await wait { m.connectedPod != nil })
            // Otherwise the question about the unknown iPod opens its page each time.
            m.decide(use: true)
            return m
        }
        let m = try await start()
        #expect(m.podFinish == nil); #expect(m.connectedPod?.problem == nil)
        m.appBecameActive()
        // Connected again, once with the page open.
        for screen in [Screen.pod, .changes] { m.show(screen); m.received(.none); m.received(await backend.currentDevice()) }
        #expect(asked.count == 0)

        // While something else has the iPod to itself, not even then.
        let lock = try PodLock(Sample.guid, folder: home.url.appending(path: "Work"))
        m.show(.diagnostics)
        try #require(await wait { m.diagnostics.problem != nil })
        #expect(asked.count == 0); #expect(m.diagnostics.problem!.contains("is running")); #expect(m.diagnostics.report == nil)
        lock.release()
        m.checkHealthAgain()
        try #require(await wait { m.diagnostics.report != nil })
        #expect(asked.count == 1); #expect(m.podFinish == .init(.black)); #expect(m.podDescription == "iPod classic 160 GB (late 2009), black")

        m.received(.none); m.received(await backend.currentDevice())
        #expect(m.screen == .diagnostics); #expect(!m.diagnostics.isBusy); #expect(asked.count == 1)
        // And it's still black the next day.
        let later = try await start()
        #expect(later.podFinish == .init(.black)); #expect(asked.count == 1)
        try await Task.detached { try image.detach() }.value
    }

    /// Finishing a save that a power cut stopped is a write, so it waits until nothing else has the iPod.
    @Test func aCutOffSaveIsFinishedOnlyWithTheLock() async throws {
        let s = Scratch(), volume = s.folder("pod"), home = s.folder("home")
        let pod = try FakePod.make(at: volume), database = pod.layout.database, waiting = database.appendingPathExtension("jacket-tmp"), good = try Data(contentsOf: database)
        try FileManager.default.moveItem(at: database, to: waiting)
        let before = content(volume), backend = LiveBackend(home: home, onlyVolume: volume), lock = try PodLock(pod.guid!, folder: home.appending(path: "Work"))
        guard case .pod(let busy) = await backend.currentDevice() else { Issue.record("not found"); return }
        #expect(content(volume) == before)
        if case .refused(let why)? = busy.problem { #expect(why.contains("cut off")) } else { Issue.record("\(String(describing: busy.problem))") }
        lock.release()
        guard case .pod(let free) = await backend.currentDevice() else { Issue.record("not found"); return }
        #expect(free.problem == nil); #expect(free.state != nil); #expect(try Data(contentsOf: database) == good); #expect(!FileManager.default.fileExists(atPath: waiting.path))
    }

    /// A sync can't start while the iPod is being asked and read.
    @Test func gatheringHoldsTheLock() async throws {
        let s = Scratch(), volume = s.folder("pod"), home = s.folder("home"), gate = DispatchSemaphore(value: 0), asked = Requests()
        let pod = try FakePod.make(at: volume)
        let backend = LiveBackend(home: home, onlyVolume: volume) { _ in asked.add(); gate.wait(); return .missing("no answer") }
        guard case .pod(let connected) = await backend.currentDevice() else { Issue.record("not found"); return }
        let facts = Task { try await backend.gather(connected) { _ in } }
        #expect(await wait { asked.count == 1 })
        #expect(throws: SyncError.alreadyRunning) { try PodLock(pod.guid!, folder: home.appending(path: "Work")) }
        gate.signal()
        _ = try await facts.value
        try PodLock(pod.guid!, folder: home.appending(path: "Work")).release()
    }

    @Test func realFilesStayAsTheyAre() async throws {
        let s = Scratch(), volume = s.folder("pod"), home = s.folder("home")
        let pod = try FakePod.make(at: volume), before = content(volume)
        // Without a library, too.
        let m = AppModel(backend: LiveBackend(home: home, onlyVolume: volume), preferences: Preferences(inMemory: ()), home: home)
        m.start()
        try #require(await wait { m.connectedPod != nil })
        m.show(.diagnostics)
        try #require(await wait { m.diagnostics.report != nil && m.canTest })
        // A sync from the command line holds the same lock.
        let lock = try PodLock(pod.guid!, folder: home.appending(path: "Work"))
        m.testDisk(.full)
        #expect(!m.diagnostics.isTesting); #expect(m.diagnostics.problem != nil)
        lock.release()
        m.testDisk(.full)
        #expect(m.diagnostics.isTesting)
        #expect(throws: (any Error).self) { try PodLock(pod.guid!, folder: home.appending(path: "Work")) }
        try #require(await wait { m.diagnostics.report?.readTest != nil && !m.diagnostics.isBusy })
        #expect(m.diagnostics.report?["disk.unreadable"]?.state == .fine); #expect(m.diagnostics.problem == nil)
        #expect(content(volume) == before)
        #expect(await wait(5) { (try? PodLock(pod.guid!, folder: home.appending(path: "Work")))?.release() != nil })
    }
}

private final class Requests: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    var count: Int { lock.withLock { n } }
    func add() { lock.withLock { n += 1 } }
}
