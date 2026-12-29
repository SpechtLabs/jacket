import Foundation
import PodSync
import Testing
@testable import JacketModel

/// The option to sync when an iPod is plugged in.
@Suite @MainActor struct AutomaticSyncTests {
    /// Starts without an iPod, then plugs one in that `change` has prepared.
    func plugIn(_ isOn: Bool = true, _ change: (inout ConnectedPod) -> Void = { _ in }) async throws -> AppModel {
        let m = DemoBackend.model(.changes, pace: .zero)
        m.syncsOnConnect = isOn
        m.start()
        try #require(await wait { m.library != nil && m.connectedPod != nil })
        // It was there when the app started, so nothing happens.
        #expect(!m.isSyncing && m.latest == nil && m.note("automatic") == nil)
        var pod = m.connectedPod!
        change(&pod)
        m.received(.none)
        m.received(.pod(pod))
        return m
    }
    /// The library was read again and nothing started.
    func staysQuiet(_ m: AppModel) async -> Bool {
        _ = await wait { m.note("automatic") == nil }
        _ = await wait(0.3) { m.isSyncing }
        return !m.isSyncing && m.latest == nil && m.pastSyncs.count == DemoBackend.model(.changes).pastSyncs.count
    }

    @Test func isOffUntilSomeoneTurnsItOn() async throws {
        #expect(!DemoBackend.model(.changes).syncsOnConnect)
        let m = try await plugIn(false)
        #expect(m.note("automatic") == nil)
        #expect(await staysQuiet(m)); #expect(m.syncButton.isEnabled)
    }
    @Test func readsTheLibraryAndSyncsOnce() async throws {
        let m = try await plugIn(), before = m.pastSyncs.count
        #expect(m.note("automatic")?.actions == [.dontSync])
        try #require(await wait { m.latest != nil })
        #expect(m.pastSyncs.count == before + 1 && !m.isSyncing)
        // The same iPod reporting itself again is no new connection.
        m.received(m.device)
        #expect(m.note("automatic") == nil && !m.isSyncing)
    }
    @Test func canBeCalledOff() async throws {
        let m = try await plugIn()
        m.perform(.dontSync)
        #expect(await staysQuiet(m)); #expect(m.syncButton.isEnabled)
    }
    @Test func waitsForSomebodyWhoIsChoosingMusic() async throws {
        let m = try await plugIn()
        m.setAll(true, undo: nil)
        #expect(await staysQuiet(m))
    }
    @Test func theFirstSyncIsNotAutomatic() async throws {
        let m = try await plugIn { $0.state!.tracks = []; $0.state!.lastSync = nil; $0.state!.libraryRoot = nil }
        #expect(m.note("automatic") == nil)
        #expect(await staysQuiet(m)); #expect(m.syncButton.isEnabled)
    }
    @Test func anotherLibraryIsAskedAbout() async throws {
        let m = try await plugIn { $0.state!.libraryRoot = "/Volumes/Old/Music" }
        #expect(await staysQuiet(m)); #expect(m.note("other") != nil)
    }
    @Test func theFinderQuestionComesFirst() async throws {
        let m = try await plugIn { $0.finderMaySync = true }
        #expect(await staysQuiet(m)); #expect(m.needsFinderCheck)
    }
    @Test func asksBeforeRemovingALot() async throws {
        let m = try await plugIn { p in for i in 0..<30 { p.state!.tracks.append(onPod(song("Gone/Album/\(i).flac", artist: "Gone"), UInt64(900_000 + i))) } }
        try #require(await wait { m.note("held") != nil })
        #expect(await staysQuiet(m))
        #expect(m.note("held")!.text.contains("tracks from")); #expect(m.note("held")!.actions.contains(.sync))
        m.perform(.sync)
        #expect(m.isSyncing && m.note("held") == nil)
    }
}
