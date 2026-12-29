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
        // What it said about the music is old now, so it looks again by itself.
        let before = m.diagnostics.report?.date
        try #require(await wait { !m.isSyncing && m.diagnostics.report?.date != before })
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
