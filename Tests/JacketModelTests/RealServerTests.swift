import Foundation
@testable import Navidrome
import PodDB
import PodDevice
import PodSync
import TestSupport
import Testing
@testable import JacketModel

/// Against a Navidrome that somebody started for this, because a fake only knows what we know. It changes play counts there!
/// JACKET_TEST_NAVIDROME is its address, and JACKET_NAVIDROME_USER and _PASSWORD sign in.
@Suite @MainActor struct RealServerTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["JACKET_TEST_NAVIDROME"] != nil), .timeLimit(.minutes(3)))
    func everythingOnce() async throws {
        let e = ProcessInfo.processInfo.environment, scratch = Scratch(), home = scratch.folder("home"), volume = scratch.folder("pod")
        let pod = try FakePod.make(at: volume), m = AppModel(backend: LiveBackend(home: home, onlyVolume: volume), preferences: Preferences(inMemory: ()), home: home)
        m.start()
        let c = m.connection()
        c.address = e["JACKET_TEST_NAVIDROME"]!
        #expect(await !c.connect() && c.needsSignIn)
        c.user = e["JACKET_NAVIDROME_USER"]!; c.password = "wrong"
        #expect(await !c.connect() && c.problem != nil)
        c.password = e["JACKET_NAVIDROME_PASSWORD"]!
        #expect(await c.connect())
        try #require(await wait { m.libraryState == .ready })
        if m.plan == nil { m.decide(use: true) }
        m.sendsPlays = true
        let songs = m.library!.tracks.count, lists = m.plan!.playlists.count
        #expect(songs > 0 && lists > 0 && m.plan!.additions.count == songs)
        m.sync()
        try #require(await wait { !m.isSyncing && m.latest != nil })
        #expect(m.latest!.report.ending == .complete && m.latest!.report.added == songs && m.latest!.report.playlists == lists && m.syncButton.title == "Up to date")

        let song = m.library!.tracks[0], client = NavidromeClient(NavidromeAccount(address: m.serverAddress!, signIn: .password(user: e["JACKET_NAVIDROME_USER"]!, e["JACKET_NAVIDROME_PASSWORD"]!)))
        let before = try client.call("getSong", [("id", song.songID!)]).song
        try Data(PlayCounts(rows: try PodState(reading: pod).tracks.map { t in
            var r = PlayCounts.Row(); r.rating = 0
            if t.title == song.tags.title { r.plays = 2; r.rating = 60; r.lastPlayed = PodTime(Date(timeIntervalSinceNow: -600)) }
            return r
        }).serialized()).write(to: pod.layout.playCounts)
        await m.received(m.backend.currentDevice())
        #expect(m.syncButton.title == "Sync: 2 plays and 1 rating")
        m.sync()
        #expect(await wait { m.latest?.sent?.plays == 2 && !m.isSyncing })
        let after = try client.call("getSong", [("id", song.songID!)]).song
        #expect((after?.playCount ?? 0) == (before?.playCount ?? 0) + 2 && after?.userRating == 3 && m.syncButton.title == "Up to date")
    }
}
