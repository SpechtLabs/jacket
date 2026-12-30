import Foundation
import Library
import Navidrome
import PodDB
import PodDevice
import PodSync
import TestSupport
import Testing
@testable import JacketModel

/// The app's model with its music on a server.
@Suite(.timeLimit(.minutes(5))) @MainActor struct ServerTests {
    let scratch = Scratch(), home: URL, volume: URL, music: URL, server: FakeNavidrome, preferences = Preferences(inMemory: ()), pod: Pod
    let one = "Ünits/First (2001)/01 - First 1.flac", loose = "Solo/Singles/Loose.mp3"

    init() throws {
        home = scratch.folder("home"); volume = scratch.folder("pod"); music = scratch.folder("music")
        try FakeLibrary.make(at: music)
        pod = try FakePod.make(at: volume)
        server = try FakeNavidrome(serving: music)
        server.user = ("marlow", "secret")
        server.playlists = [.init(id: "p", name: "Tea time", owner: "marlow", files: [loose, one])]
    }

    func model() async -> AppModel {
        let m = AppModel(backend: LiveBackend(home: home, onlyVolume: volume), preferences: preferences, home: home)
        m.start()
        _ = await wait { m.device != .none && m.libraryState != .scanning(done: 0, total: 0) }
        return m
    }
    func connect(_ m: AppModel) async throws {
        let c = m.connection()
        c.address = server.address
        #expect(await !c.connect() && c.needsSignIn && c.problem == nil)
        c.user = "marlow"; c.password = "secret"
        #expect(await c.connect())
        try #require(await wait { m.libraryState == .ready })
        if m.plan == nil { m.decide(use: true) }
    }
    func sync(_ m: AppModel) async throws { m.sync(); try #require(await wait { !m.isSyncing && m.latest != nil }) }
    /// Plugs the iPod in again after somebody listened.
    func listen(_ m: AppModel, _ title: String, plays: UInt32, stars: UInt8 = 0) async throws {
        let tracks = try PodState(reading: pod).tracks
        try Data(PlayCounts(rows: tracks.map { t in var r = PlayCounts.Row(); r.rating = t.title == title ? stars * 20 : 0; if t.title == title { r.plays = plays; r.lastPlayed = PodTime(Sample.now) }; return r }).serialized()).write(to: pod.layout.playCounts)
        await m.received(m.backend.currentDevice())
    }

    @Test func asksForASignInOnlyIfTheServerDoes() async throws {
        let m = await model(), c = m.connection()
        #expect(m.libraryState == .unset && !c.canConnect)
        c.address = server.address
        #expect(await !c.connect() && c.needsSignIn && !c.canConnect && c.isOpenToOthers)
        c.user = "marlow"; c.password = "guess"
        #expect(await !c.connect() && c.problem?.contains("doesn't accept") == true && m.libraryState == .unset)
        server.user = nil
        let d = m.connection()
        d.address = server.address
        #expect(await d.connect())
        #expect(await wait { m.libraryState == .ready }); #expect(m.usesServer && m.libraryFolder == nil && !m.sendsPlays)
    }

    @Test func fromTheFolderToTheServerAndBack() async throws {
        let m = await model()
        m.chooseLibrary(music)
        try #require(await wait { m.libraryState == .ready })
        m.decide(use: true)
        let undo = UndoManager()
        m.setTick(m.album("Second").tracks.map(\.path), false, name: "Second", undo: undo)
        try await sync(m)
        #expect(m.latest!.report.added == 5)

        try await connect(m)
        // The same songs are on it already, and what was left at home stays there.
        #expect(m.plan!.count == 0 && m.plan!.playlists.map(\.name) == ["Tea time"] && m.note("other") == nil)
        #expect(m.album("Second").tracks.allSatisfy { !m.isTicked($0) } && m.syncButton.title == "Sync: 1 playlist")
        undo.undo()
        #expect(m.plan!.count == 0, "a decision about the folder isn't undone on the server")
        try await sync(m)
        #expect(m.podState!.playlists!.contains { $0.name == "Tea time" && $0.source == "p" } && m.syncButton.title == "Up to date")
        #expect(m.latest!.short == "1 playlist changed.")

        m.setTick(m.album("Second").tracks.map(\.path), true, name: "Second", undo: nil)
        m.show(.playlists)
        m.chooseLibrary(music)
        #expect(m.screen == .selection)
        try #require(await wait { m.libraryState == .ready && !m.usesServer })
        #expect(m.album("Second").tracks.allSatisfy(m.isTicked))
        #expect(m.plan!.additions.count == 4 && m.plan!.removals.isEmpty && m.plan!.playlists.map(\.kind) == [.remove])
    }

    @Test func thePlaylistBringsItsSongs() async throws {
        let m = await model()
        try await connect(m)
        m.setAll(false, undo: nil)
        #expect(m.plan!.additions.map(\.reason) == [.inPlaylist("Tea time"), .inPlaylist("Tea time")])
        #expect(m.changeRows.allSatisfy { !m.canLeaveOut($0) })
        m.show(.selection)
        #expect(m.rows.contains { $0.name == "Ünits" && $0.tick == .off && !$0.staysHome && $0.children[0].note.contains("1 track comes along with Tea time") })

        m.show(.playlists)
        #expect(m.rows.map(\.name) == ["Favorites", "Tea time"] && m.selectionBar.text == "2 of 2 playlists selected")
        let tea = m.rows[1]
        #expect(tea.note == "brings 2 songs you didn't tick" && tea.children.map(\.name) == ["Loose", "First 1"] && tea.children.allSatisfy { !$0.canTick })
        try await sync(m)
        #expect(m.latest!.report.added == 2)
        // A sync goes to the list of changes.
        m.show(.playlists)
        let undo = UndoManager()
        m.toggle([tea.children[0].id], undo: undo)
        #expect(m.plan!.isEmpty, "a song on a playlist has no tick of its own")
        m.toggle([tea.id], undo: undo)
        #expect(m.plan!.removals.count == 2 && m.plan!.playlists.map(\.kind) == [.remove])
        undo.undo()
        #expect(m.plan!.isEmpty)
        m.search = "loose"
        #expect(m.rows.map(\.name) == ["Tea time"] && m.rows[0].children.count == 1)
    }

    @Test func playsGoBackOnlyIfWanted() async throws {
        let m = await model()
        try await connect(m)
        try await sync(m)
        try await listen(m, "First 1", plays: 2)
        #expect(m.playsToSend == nil && m.syncButton.title == "Up to date")
        try m.wipeCounts(pod)
        m.sendsPlays = true
        try await listen(m, "First 1", plays: 3, stars: 4)
        #expect(m.syncButton.title == "Sync: 3 plays and 1 rating"); #expect(m.podPage.kind == .pending)
        try await sync(m)
        #expect(await wait { m.latest?.sent?.plays == 3 })
        #expect(server.times(one).count == 3 && server.rating(one) == 4 && m.pastSyncs[0].sent?.ratings == 1 && m.syncButton.title == "Up to date")

        // The server is away for a while.
        try await listen(m, "First 1", plays: 1)
        let sending = m.syncButton
        #expect(sending.title.hasPrefix("Sync: 1 play"))
        m.sync()
        server.isDown = true
        try #require(await wait { !m.isSyncing && m.note("plays") != nil })
        #expect(server.times(one).count == 3)
        server.isDown = false
        let again = await model()
        #expect(await wait { server.times(one).count == 4 }); #expect(again.sendsPlays)
        #expect(await wait { again.note("plays") == nil })
    }

    @Test func remembersTheServerAndNoticesATrouble() async throws {
        try await connect(model())
        let m = await model()
        #expect(await wait { m.libraryState == .ready }); #expect(m.usesServer && m.libraryPlace == Wording.place(URL(string: server.address)!))
        server.user = ("marlow", "changed")
        m.rescan()
        #expect(await wait { m.note("library")?.actions == [.connectServer] }); #expect(m.plan == nil && m.connection().needsSignIn)
        server.isDown = true
        m.rescan()
        #expect(await wait { m.note("library")?.actions == [.retryLibrary, .connectServer] })
    }

    @Test func aRenamedSongStaysAtHome() async throws {
        let m = await model()
        try await connect(m)
        m.show(.playlists); m.setShown(false, undo: nil)
        m.setTick(["Ünits/First/01 - First 1.flac"], false, name: "", undo: nil)
        try server.move(one, to: "Ünits/First (2001)/01 - Prima.flac")
        m.rescan()
        try #require(await wait { m.library!.tracks.contains { $0.path.hasSuffix("Prima.flac") } })
        #expect(!m.isTicked(m.library!.tracks.first { $0.path.hasSuffix("Prima.flac") }!) && m.plan!.additions.count == 8)
    }

    /// Someone used the iPod with jacket before, but this Mac knows nothing about what was ticked.
    @Test func aFullIPodSaysWhatWasChosen() async throws {
        let folder = await model()
        folder.chooseLibrary(music)
        try #require(await wait { folder.libraryState == .ready })
        folder.decide(use: true)
        folder.setTick(folder.album("Second").tracks.map(\.path), false, name: "", undo: nil)
        try await sync(folder)
        preferences.libraryPath = nil
        let m = await model()
        try await connect(m)
        #expect(m.plan!.count == 0 && m.album("Second").tracks.allSatisfy { !m.isTicked($0) })
    }

    @Test func ticksFromEarlierVersionsAreRead() throws {
        let t = try JSONDecoder().decode(Ticks.self, from: Data(#"{"decided":{"a/b":false},"known":["a/b"],"arrivals":[]}"#.utf8))
        #expect(t.decided == ["a/b": false] && t.playlists == nil)
        #expect(t.isTicked(LibraryPlaylist(id: "1", name: "", tracks: [])) && !t.isTicked(LibraryPlaylist(id: "2", name: "", sharedBy: "ines", tracks: [])))
    }
}

private extension AppModel {
    /// As if those plays had never been.
    func wipeCounts(_ pod: Pod) throws { try FileManager.default.removeItem(at: pod.layout.playCounts) }
}
