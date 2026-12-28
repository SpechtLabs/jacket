import Foundation
import Library
import PodSync
import Testing
@testable import JacketModel

@Suite struct CatalogTests {
    @Test func smallerEditionIsFoundByRecordingAndByTitleAndLength() {
        let small = (1...3).map { song("A/Small/\($0).flac", "T\($0)", album: "Small", number: $0) }
        let big = (1...4).map { song("A/Big/\($0).flac", "T\($0)", album: "Big", number: $0, seconds: 200.5) }
        let c = Catalog(library(small + big))
        #expect(c.album("A/Small")?.fuller == "A/Big")
        #expect(c.album("A/Big")?.fuller == nil)
    }
    @Test func anAlbumWithOneRecordingOfItsOwnIsNoSmallerEdition() {
        let small = [song("A/S/1.flac", "One", album: "S"), song("A/S/2.flac", "Only here", album: "S")], big = ["One", "Two", "Three"].map { (t: String) in song("A/B/\(t).flac", t, album: "B") }
        #expect(Catalog(library(small + big)).album("A/S")?.fuller == nil)
        // Same title, but a live version that's longer.
        let live = [song("A/L/1.flac", "One", album: "L", seconds: 320)]
        #expect(Catalog(library(live + big)).album("A/L")?.fuller == nil)
        // MusicBrainz says they differ, whatever the title says.
        let a = [song("A/X/1.flac", "One", album: "X", recording: "r1")], b = [song("A/Y/1.flac", "One", album: "Y", recording: "r2"), song("A/Y/2.flac", "Two", album: "Y", recording: "r3")]
        #expect(Catalog(library(a + b)).album("A/X")?.fuller == nil)
    }
    @Test func twoCopiesOfAnAlbumDontBothStayHome() {
        let c = Catalog(library([song("A/One/1.flac", "T"), song("A/Two/1.mp3", "T", codec: .mp3)]))
        #expect(c.album("A/Two")?.fuller == "A/One")
        #expect(c.album("A/One")?.fuller == nil)
    }
    @Test func singlesStayWithTheirFolder() {
        let c = Catalog(library([song("Solo/Singles/a.mp3", artist: "Solo feat. Guest"), song("Solo/Album/1.flac", artist: "Solo")]))
        #expect(c.artists.map(\.name) == ["Solo"])
        #expect(c.singles.count == 1 && c.albums.count == 1)
    }
}

@Suite struct TicksTests {
    let first = library([song("A/One/1.flac", "Eins"), song("A/Two/1.flac", "Zwei")])
    func ticked(_ t: Ticks, _ l: Library) -> Set<String> {
        Set(Catalog(l).artists.flatMap(\.albums).flatMap { a in a.tracks.filter { t.isTicked($0, in: a, skippingSmallerEditions: true) }.map(\.path) })
    }
    @Test func everythingIsTickedAtFirstAndIsntNews() {
        var t = Ticks(); t.learn(Catalog(first))
        #expect(ticked(t, first).count == 2 && t.arrivals.isEmpty)
    }
    @Test func newMusicIsTickedAndNews() {
        var t = Ticks(); t.learn(Catalog(first))
        let more = library(first.tracks + [song("B/New/1.flac")])
        t.learn(Catalog(more))
        #expect(ticked(t, more).contains("B/New/1.flac"))
        #expect(t.cause(more.tracks[2]) == .newInLibrary && t.cause(more.tracks[0]) == .ticked)
        t.settle(["B/New/1.flac"])
        #expect(t.cause(more.tracks[2]) == .ticked)
    }
    @Test func aNewTrackInAnAlbumThatStaysHomeStaysHome() {
        var t = Ticks(); t.learn(Catalog(first)); t.set(["A/One/1.flac"], false)
        let more = library(first.tracks + [song("A/One/2.flac", "Drei")])
        t.learn(Catalog(more))
        #expect(ticked(t, more) == ["A/Two/1.flac"])
    }
    @Test func aBetterCopyKeepsItsTick() {
        var t = Ticks(); t.set(["A/One/1.mp3"], false)
        #expect(!t.isTicked(song("A/One/1.flac"), in: Catalog(first).album("A/One")!, skippingSmallerEditions: true))
    }
    @Test func decisionsSurviveSaving() throws {
        var t = Ticks(); t.learn(Catalog(first)); t.set(["A/One/1.flac"], false)
        #expect(try JSONDecoder().decode(Ticks.self, from: JSONEncoder().encode(t)) == t)
    }
}

@Suite struct RowTests {
    let c = Catalog(library([song("A/One/1.flac", "Alpha", album: "One", artist: "Äther"), song("A/One/2.flac", "Beta", album: "One", artist: "Äther"), song("Bell/Two/1.mp3", "Gamma", album: "Two", artist: "Bell", codec: .mp3), song("Bell/Singles/Delta.opus", "Delta", artist: "Bell", codec: .opus)]))
    func rows(_ f: LibraryFilter = .artists, ticked: Set<String> = [], adding: Set<String> = [], removing: Set<String> = [], search: String = "", only: Bool = false) -> [SelectionRow] {
        RowBuilder(catalog: c, ticked: ticked, adding: adding, removing: removing, aacBitRate: 256, search: search, onlyTicked: only).rows(f)
    }
    @Test func boxesFollowTheTracks() {
        #expect(rows(ticked: ["A/One/1.flac", "A/One/2.flac"])[0].tick == .on)
        let half = rows(ticked: ["A/One/1.flac"])[0]
        #expect(half.tick == .mixed && half.children[0].tick == .mixed)
        #expect(rows()[0].tick == .off && rows()[0].size == 0 && rows()[0].children[0].onPod == "stays home")
    }
    @Test func marksGoUpToTheArtist() {
        let r = rows(ticked: ["A/One/1.flac"], adding: ["A/One/1.flac"], removing: ["A/One/2.flac"])
        #expect(r[0].change == .both && r[1].change == nil)
    }
    @Test func searchIgnoresCaseAndAccentsAndLooksAtSingles() {
        #expect(rows(search: "ather").map(\.name) == ["Äther"])
        #expect(rows(search: "two")[0].children.map(\.name) == ["Two (2000)"])
        #expect(rows(search: "delta").map(\.name) == ["Bell"])
        #expect(rows(search: "nothing").isEmpty)
        #expect(rows(.singles, search: "delta").count == 1)
    }
    @Test func onlyTickedHidesTheRest() { #expect(rows(ticked: ["Bell/Two/1.mp3"], only: true).map(\.name) == ["Bell"]) }
}

@Suite struct CapacityTests {
    let t = (1...4).map { song("A/One/\($0).flac", number: $0) }
    func model(capacity: Int64, wanted: [LibraryTrack], connected: Bool = true) -> CapacityModel {
        let foreign = PodTrack(persistentID: 99, title: "F", artist: "", album: "", albumArtist: "", path: "x", size: 50_000_000, record: nil)
        let state = PodState(guid: nil, name: "P", modelName: "", capacity: capacity, freeSpace: capacity - 110_000_000, tracks: [onPod(t[0], 1), onPod(t[1], 2), foreign], libraryRoot: "/library", lastSync: nil)
        let plan = SyncPlan(Selection(libraryRoot: URL(filePath: "/library", directoryHint: .isDirectory), wanted: wanted.map { .init($0, cause: .ticked) }, leftOut: [:], aacBitRate: 256), for: state)
        return CapacityModel(state, plan: plan, isConnected: connected)
    }
    @Test func theBarIsFullLengthAndAddsUp() {
        let m = model(capacity: 400_000_000, wanted: [t[0], t[2]])
        #expect(abs(m.segments.reduce(0) { $0 + $1.share } - 1) < 0.0001)
        #expect(m.segments.reduce(0) { $0 + $1.bytes } == 400_000_000)
        #expect(m.segments.map(\.kind) == [.stays, .removing, .adding, .other, .free])
        // 50 MB of other music and 10 MB that belongs to no track.
        #expect(m.segments.first { $0.kind == .other }?.bytes == 60_000_000)
        #expect(!m.isOver && m.trailing.hasPrefix("After the next sync"))
    }
    @Test func tooMuchIsSaid() {
        let m = model(capacity: 130_000_000, wanted: t)
        #expect(m.isOver && m.trailing.contains("too much") && m.segments.contains { $0.kind == .over })
        #expect(abs(m.segments.reduce(0) { $0 + $1.share } - 1) < 0.0001)
    }
    @Test func awayMeansAsOfLastTime() { #expect(model(capacity: 400_000_000, wanted: t, connected: false).leading.hasPrefix("As ")) }
    @Test func voiceOverHearsEverything() {
        let m = model(capacity: 400_000_000, wanted: [t[0], t[2]])
        for l in m.legend { #expect(m.spoken.contains(l.words)) }
    }
}

@Suite @MainActor struct RunningTests {
    @Test func statusAndTimeLeftFollowTheEvents() async throws {
        let model = DemoBackend.model(.changes)
        model.start()
        try #require(await wait { model.plan != nil })
        let plan = model.plan!, start = Date.now
        var run = RunningSync(plan, now: start)
        let row = model.changeRows.first { $0.section == .add && $0.changes.count > 4 }!
        #expect(run.status(row) == .waiting && run.remaining(now: start) == nil)
        run.apply(.phase(.adding), now: start)
        run.apply(.started(row.changes[0].id), now: start)
        #expect(run.status(row) == .current(done: 1, of: row.changes.count, track: row.changes[0].title))
        for c in row.changes.prefix(4) { run.apply(.finished(c.id), now: start) }
        #expect(run.done == 4)
        let left = try #require(run.remaining(now: start.addingTimeInterval(20)))
        #expect(left > 0)
        for c in row.changes.dropFirst(4) { run.apply(.failed(c.id, .sourceUnreadable), now: start) }
        #expect(run.status(row) == .failed(row.changes.count - 4))
    }
}

@Suite @MainActor struct DemoSceneTests {
    func ready(_ scene: DemoScene) async -> AppModel {
        let m = DemoBackend.model(scene, pace: scene == .stopped ? .milliseconds(5) : .zero)
        m.mountPatience = .milliseconds(20)
        m.start()
        await DemoBackend.play(scene, on: m)
        return m
    }

    @Test(arguments: [DemoScene.selection, .changes, .tooMuch, .noPod, .music, .newPod, .otherLibrary, .interrupted]) func hasAPlan(_ scene: DemoScene) async {
        let m = await ready(scene)
        #expect(await wait { m.plan?.isEmpty == false })
        #expect(m.changeRows.reduce(0) { $0 + $1.changes.count } == m.changeCount)
        #expect(m.syncButton.isEnabled == ![.tooMuch, .noPod, .music].contains(scene))
    }
    @Test func aSyncEndsWithNothingButTheFailedTrackLeft() async throws {
        let m = await ready(.done)
        try #require(await wait { m.latest != nil })
        let r = m.latest!.report
        #expect(r.total == r.added + r.removed + r.updated + r.failures.count + r.remaining)
        #expect(m.changeCount == r.failures.count && m.note("failed") != nil && m.pastSyncs.count == 1)
        m.perform(.showFailed)
        #expect(m.screen == .pastSyncs)
    }
    @Test func stoppingLeavesTheRestInTheList() async throws {
        let m = await ready(.stopped)
        try #require(await wait { m.latest != nil })
        #expect(m.latest!.report.ending == .stopped && m.latest!.report.remaining > 0)
        #expect(m.note("stopped") != nil && m.changeCount >= m.latest!.report.remaining)
    }
    @Test func whileSyncingNothingElseCanBeChanged() async throws {
        let m = DemoBackend.model(.syncing, pace: .milliseconds(20))
        m.start(); await DemoBackend.play(.syncing, on: m)
        #expect(m.isSyncing && !m.canChangeTicks && !m.canEject && !m.canForget && m.syncButton.role == .stop)
        let before = m.ticks
        m.setAll(false, undo: nil)
        #expect(m.ticks == before)
        #expect(!m.mayQuit() && m.alert == .quitDuringSync)
        var quit = false
        m.onReadyToQuit = { quit = true }
        m.finishTrackAndQuit()
        #expect(await wait { quit } && !m.isSyncing && m.mayQuit())
    }
    @Test func anUnknownPodIsLeftAloneUntilSomeoneDecides() async {
        let m = await ready(.unknownPod)
        #expect(await wait { m.alert != nil })
        #expect(m.plan == nil && !m.syncButton.isEnabled && m.changeCount == 0)
        m.decide(use: false)
        #expect(m.plan == nil && !m.syncButton.isEnabled && m.note("alone") != nil)
        m.decide(use: true)
        #expect(m.plan!.removals.isEmpty && m.syncButton.isEnabled)
        let songs = m.podState!.otherTracks.count
        m.askToErase()
        #expect(m.alert == .erase(name: m.podName, songs: songs))
        m.decide(use: true, erase: true)
        #expect(m.plan!.removals.count == songs && m.screen == .changes)
    }
    @Test func musicMustBeToldToKeepOutOrOverruled() async {
        let m = await ready(.music)
        #expect(await wait { m.note("music") != nil })
        m.sync()
        #expect(!m.isSyncing)
        m.perform(.allowMusic)
        #expect(m.syncButton.isEnabled && m.note("music") == nil)
    }
    @Test func aMissingLibraryNeverLooksLikeAnEmptyOne() async {
        let m = await ready(.libraryMissing)
        #expect(await wait { m.note("library") != nil })
        #expect(m.plan == nil && m.changeCount == 0 && !m.syncButton.isEnabled)
    }
    @Test func theOtherStatesSayWhatToDo() async {
        for (scene, id) in [(DemoScene.noDisk, "disk"), (.unreadable, "unreadable"), (.interrupted, "interrupted"), (.otherLibrary, "other"), (.newPod, "first")] {
            let m = await ready(scene)
            #expect(await wait { m.note(id) != nil }, "\(scene)")
        }
        #expect(await ready(.firstRun).libraryState == .unset)
        let done = await ready(.upToDate)
        #expect(await wait { done.syncButton.title == "Up to date" })
    }
    @Test func undoPutsATickBack() async throws {
        let m = await ready(.selection), undo = UndoManager()
        undo.groupsByEvent = false
        try #require(await wait { m.plan != nil })
        let before = m.ticks, count = m.changeCount, album = m.album("Breakwater")
        undo.beginUndoGrouping()
        m.setTick(album.tracks.map(\.path), false, name: album.name, undo: undo)
        undo.endUndoGrouping()
        #expect(m.changeCount == count + album.tracks.count && m.whereabouts(album) == "Will be removed" && undo.undoActionName.contains("Breakwater"))
        undo.undo()
        #expect(m.ticks == before && m.changeCount == count)
        undo.redo()
        #expect(m.changeCount == count + album.tracks.count)
    }
    @Test func leavingALineOutTakesItFromThePlan() async throws {
        let m = await ready(.changes)
        try #require(await wait { m.plan != nil })
        let add = m.changeRows.first { $0.album == "Wren" }!, count = m.changeCount
        #expect(m.canLeaveOut(add))
        m.leaveOut(add, undo: nil)
        #expect(m.changeCount == count - add.changes.count && !m.changeRows.contains { $0.album == "Wren" })
        // Better copies and new tags can't be left out without taking the track off.
        #expect(!m.canLeaveOut(m.changeRows.first { $0.section == .update }!))
        let removal = m.changeRows.first { $0.section == .remove }!
        m.leaveOut(removal, undo: nil)
        #expect(!m.changeRows.contains { $0.section == .remove })
    }
    /// The whole library is planned again at every click.
    @Test func aClickIsFastWithAFullLibrary() async throws {
        let m = await ready(.selection)
        try #require(await wait { m.plan != nil })
        let paths = m.album("Breakwater").tracks.map(\.path), clock = ContinuousClock()
        let time = clock.measure { for i in 0..<10 { m.setTick(paths, i % 2 == 1, name: "x", undo: nil) } } / 10
        print("one click with \(m.library!.tracks.count) tracks: \(time)")
        #expect(time < .milliseconds(500))
    }
}
