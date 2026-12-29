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
    func rows(_ f: LibraryFilter = .artists, ticked: Set<String> = [], adding: Set<String> = [], removing: Set<String> = [], updating: Set<String> = [], search: String = "", only: Bool = false, changes: Bool = false) -> [SelectionRow] {
        RowBuilder(catalog: c, ticked: ticked, touched: TouchedTracks(adding: adding, removing: removing, updating: updating), search: search, onlyTicked: only, onlyChanges: changes).rows(f)
    }
    @Test func boxesFollowTheTracks() {
        #expect(rows(ticked: ["A/One/1.flac", "A/One/2.flac"])[0].tick == .on)
        let half = rows(ticked: ["A/One/1.flac"])[0]
        #expect(half.tick == .mixed && half.children[0].tick == .mixed)
        #expect(rows()[0].tick == .off && rows()[0].size == 0 && rows()[0].children[0].onPod == "Stays home")
    }
    @Test func marksGoUpToTheArtist() {
        let r = rows(ticked: ["A/One/1.flac"], adding: ["A/One/1.flac"], removing: ["A/One/2.flac"])
        #expect(r[0].changes == [.add, .remove] && r[1].changes.isEmpty)
        #expect(rows(updating: ["Bell/Two/1.mp3"])[1].changes == [.update])
        #expect(r[0].changeWords == "Tracks will be added. Tracks will be removed.")
    }
    @Test func searchIgnoresCaseAndAccentsAndLooksAtSingles() {
        #expect(rows(search: "ather").map(\.name) == ["Äther"])
        #expect(rows(search: "two")[0].children.map(\.name) == ["Two (2000)"])
        #expect(rows(search: "delta").map(\.name) == ["Bell"])
        #expect(rows(search: "nothing").isEmpty)
        #expect(rows(.singles, search: "delta").count == 1)
    }
    @Test func onlyChangesKeepsWhatTheSyncTouches() {
        let r = rows(ticked: ["A/One/1.flac"], adding: ["A/One/1.flac"], updating: ["Bell/Singles/Delta.opus"], changes: true)
        #expect(r.map(\.name) == ["Äther", "Bell"])
        // Of the singles only the one that changes, and the album without changes is gone.
        #expect(r[1].children.map(\.kind) == [.singles] && r[1].children[0].children.map(\.name) == ["Delta"])
        #expect(rows(.albums, adding: ["A/One/1.flac"], changes: true).map(\.name) == ["One (2000)"])
        #expect(rows(changes: true).isEmpty)
    }
    @Test func artistsSayWhatTheirMusicIsAndBecomes() {
        let all = rows(ticked: ["A/One/1.flac", "A/One/2.flac", "Bell/Two/1.mp3", "Bell/Singles/Delta.opus"])
        #expect(all[0].atHome == "FLAC" && all[0].onPod == "Apple Lossless" && all[0].atHomeHelp.isEmpty)
        #expect(all[0].children[0].atHome == "FLAC, 16 bit")
        #expect(all[1].atHome == "Mixed" && all[1].atHomeHelp == "1 MP3, 1 Opus")
        #expect(all[1].onPod == "Mixed" && all[1].onPodHelp == "1 AAC, 1 MP3")
        // What stays home doesn't count for the iPod.
        let one = rows(ticked: ["Bell/Two/1.mp3"])
        #expect(one[1].onPod == "MP3" && one[0].onPod == "Stays home" && one[0].atHome == "FLAC")
    }
    @Test func aMixIsListedByNumber() {
        #expect(Wording.mix(Array(repeating: "MP3", count: 13) + Array(repeating: "FLAC", count: 38)) == ("Mixed", "38 FLAC, 13 MP3"))
        #expect(Wording.mix([]) == ("", ""))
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

    @Test(arguments: [DemoScene.selection, .changes, .tooMuch, .noPod, .finderCheck, .newPod, .otherLibrary, .interrupted]) func hasAPlan(_ scene: DemoScene) async {
        let m = await ready(scene)
        #expect(await wait { m.plan?.isEmpty == false })
        #expect(m.changeRows.reduce(0) { $0 + $1.changes.count } == m.changeCount)
        #expect(m.syncButton.isEnabled == ![.tooMuch, .noPod, .finderCheck].contains(scene))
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
    @Test func theButtonsAboveTheListChangeWhatItShows() async throws {
        let m = await ready(.changes), all = Set(m.library!.tracks.map(\.path)), undo = UndoManager()
        m.show(.selection)
        m.setShown(false, undo: undo)
        #expect(m.selectionBar.text.hasPrefix("0 of ") && m.selectionBar.none == "Select Nothing" && !m.selectionBar.canSelectNone && m.selectionBar.canSelectAll)
        #expect(m.library!.tracks.allSatisfy { !m.isTicked($0) })
        // A search limits them to what it finds.
        m.search = m.catalog.artists[0].name
        let found = Set(m.rows.flatMap(\.paths))
        #expect(!found.isEmpty && found.count < all.count && m.selectionBar.all == "Select Shown")
        m.setShown(true, undo: undo)
        #expect(Set(m.library!.tracks.filter(m.isTicked).map(\.path)) == found && !m.selectionBar.canSelectAll)
        m.search = ""
        // So does a page with only a part of the library.
        m.show(.albums)
        #expect(!m.showsWholeLibrary && m.selectionBar.all == "Select Shown")
        m.show(.selection)
        m.setShown(true, undo: undo)
        #expect(m.library!.tracks.allSatisfy(m.isTicked) && !m.selectionBar.canSelectAll)
    }
    @Test func anUnknownPodIsLeftAloneUntilSomeoneDecides() async {
        let m = await ready(.unknownPod)
        #expect(await wait { m.podPage.kind == .stranger && m.firstContact?.keepingFits == true && m.library != nil })
        #expect(m.screen == .pod && m.alert == nil)
        #expect(m.plan == nil && !m.syncButton.isEnabled && m.changeCount == 0)
        let songs = m.podState!.otherTracks.count, contact = m.firstContact!
        #expect(contact.contents.songs == songs && contact.contents.artistCount == 8 && contact.contents.artists.count == 3)
        #expect(contact.keeping.contains("All 1") && contact.erasing.contains("deleted for good"))
        m.decide(use: false)
        #expect(m.plan == nil && !m.syncButton.isEnabled && m.podPage.kind == .leftAlone)
        m.show(.selection)
        #expect(m.note("alone") != nil)
        m.perform(.usePod)
        #expect(m.podPage.kind == .stranger && m.screen == .pod)
        m.decide(use: true)
        #expect(m.plan!.removals.isEmpty && m.syncButton.isEnabled && m.podPage.kind == .pending)
        m.askToErase()
        #expect(m.alert == .erase(name: m.podName, songs: songs) && m.plan!.removals.isEmpty)
        m.decide(use: true, erase: true)
        #expect(m.plan!.removals.count == songs && m.screen == .changes && m.syncButton.title.contains("erased"))
    }
    @Test func thePageFollowsThePod() async {
        for (scene, kind) in [(DemoScene.neverPod, PodPage.Kind.waiting), (.noPod, .waiting), (.noDisk, .withoutDisk), (.needsSetup, .needsSetup), (.blank, .blank), (.finderCheck, .finderCheck), (.erasing, .erasing), (.unreadable, .unreadable), (.changes, .pending), (.newPod, .pending), (.tooMuch, .tooMuch), (.upToDate, .upToDate), (.libraryMissing, .withoutLibrary), (.done, .done)] {
            let m = await ready(scene)
            #expect(await wait { m.podPage.kind == kind }, "\(scene) shows \(m.podPage.kind)")
            #expect(!m.podPage.headline.isEmpty && !m.podPage.text.isEmpty)
        }
    }
    @Test func pluggingInMovesOnByItselfAndEjectingSaysSo() async throws {
        let m = DemoBackend.model(.arriving, pace: .zero)
        m.start()
        try #require(await wait { m.library != nil })
        #expect(m.podPage.kind == .waiting)
        await m.demoBackend!.arrive()
        #expect(await wait { m.podPage.kind == .pending })
        m.eject()
        #expect(await wait { m.podPage.kind == .safeToUnplug })
    }
    @Test func theButtonSaysWhatIsRemoved() async throws {
        let m = await ready(.changes)
        try #require(await wait { m.plan != nil })
        func count(_ s: ChangeSection) -> Int { m.changeRows.filter { $0.section == s }.reduce(0) { $0 + $1.changes.count } }
        #expect(m.syncButton.title == "Sync: \(count(.add)) new, \(count(.remove)) removed")
        #expect(m.syncButton.detail == "adds \(Wording.size(m.plan!.space.adding)), removes \(Wording.size(m.plan!.space.removing))")
        for words in ["Adds \(count(.add)) tracks", "Removes \(count(.remove)) tracks", "Updates tags or covers of \(count(.update)) tracks"] { #expect(m.syncButton.spoken.contains(words)) }
        // Updates are only named when nothing else happens.
        #expect(AppModel.button(new: 60, gone: 0, updated: 12, adding: 5).title == "Sync: 60 new")
        #expect(AppModel.button(new: 0, gone: 12, updated: 3, removing: 5).title == "Sync: 12 removed")
        let updates = AppModel.button(new: 0, gone: 0, updated: 12)
        #expect(updates.title == "Sync: 12 updated" && updates.detail == "tags and covers only" && updates.spoken == "Sync. Updates tags or covers of 12 tracks.")
    }
    @Test func progressIsWeighedBySizeAndEndsAtOne() async throws {
        let m = await ready(.changes)
        try #require(await wait { m.plan != nil })
        let p = m.plan!
        var run = RunningSync(p), last = 0.0
        for c in p.removals + p.updates + p.additions { run.apply(.started(c.id)); run.apply(.finished(c.id)); #expect(run.fraction > last); last = run.fraction }
        #expect(abs(last - 1) < 0.0001)
    }
    @Test func aWindowMostlyOffTheDisplayIsNoticed() {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1130)
        #expect(Placement.isReachable(CGRect(x: 300, y: 200, width: 1120, height: 720), on: [screen]))
        #expect(!Placement.isReachable(CGRect(x: -1006, y: 200, width: 1120, height: 720), on: [screen]))
        #expect(Placement.isReachable(CGRect(x: -1500, y: 200, width: 1120, height: 720), on: [screen, CGRect(x: -1800, y: 0, width: 1800, height: 1130)]))
        #expect(!Placement.isReachable(CGRect(x: 0, y: 0, width: 900, height: 600), on: []))
    }
    @Test func damageIsWordedWithAndWithoutAPosition() {
        #expect(Wording.failure(.sourceDamaged(at: 134), file: "a.flac") == "a.flac is damaged at 2:14.")
        #expect(Wording.failure(.sourceDamaged(at: nil), file: "a.flac") == "a.flac is damaged. jacket can't tell where.")
        #expect(Wording.failure(.sourceDamaged(at: 0), file: "a.flac") == Wording.failure(.sourceDamaged(at: nil), file: "a.flac"))
    }
    @Test func theFinderQuestionComesOncePerPod() async throws {
        let home = URL.temporaryDirectory.appending(path: "jacket-test-\(UUID().uuidString)"), preferences = Preferences(inMemory: ())
        defer { try? FileManager.default.removeItem(at: home) }
        preferences.libraryPath = DemoBackend.root.path
        func model() async -> AppModel {
            let m = AppModel(backend: DemoBackend(.finderCheck, pace: .zero), preferences: preferences, home: home)
            m.start()
            _ = await wait { m.plan != nil }
            return m
        }
        let m = await model()
        #expect(m.needsFinderCheck && m.podPage.kind == .finderCheck && !m.syncButton.isEnabled)
        #expect(m.podPage.text.contains("Automatically sync when this iPod is connected") && m.podPage.text.contains("General"))
        m.sync()
        #expect(!m.isSyncing)
        m.show(.changes)
        // Not a dead end for an iPod that never saw the Finder, and it can be answered from every page.
        #expect(m.note("finder")?.text.contains("never set up in the Finder doesn't sync by itself") == true && m.note("finder")?.actions == [.openFinder, .finderIsOff])
        m.perform(.finderIsOff)
        #expect(m.syncButton.isEnabled && m.note("finder") == nil && m.podPage.kind == .pending)
        // Next time it isn't asked for this iPod, but it is for another one.
        let again = await model()
        #expect(!again.needsFinderCheck && again.syncButton.isEnabled)
        var other = again.connectedPod!
        other.id = "000A270011223344"
        again.received(.pod(other))
        #expect(again.needsFinderCheck && !again.syncButton.isEnabled)
    }
    @Test func anEmptyDiskIsSetUpNotSentToDiskUse() async throws {
        let m = await ready(.blank)
        try #require(await wait { m.podPage.kind == .blank })
        #expect(!m.podPage.text.contains("Enable disk use") && m.podPage.text.contains("you don't need that"))
        m.show(.selection)
        #expect(m.note("disk") == nil && m.note("setup")?.actions == [.setUpPod] && !m.syncButton.isEnabled)
        m.setUpPod()
        try #require(await wait { m.connectedPod?.problem == nil && m.plan != nil })
        #expect(m.syncButton.isEnabled)
        // Nothing has confirmed the signature yet, so one album first is the advice, not a must.
        #expect(m.note("small")?.text.contains("set up from scratch") == true)
        m.perform(.dismiss("small"))
        #expect(m.note("small") == nil && m.syncButton.isEnabled)
    }
    @Test func theAdviceToStartSmallEndsWithTheFirstSync() async throws {
        let m = await ready(.newPod)
        try #require(await wait { m.note("small") != nil })
        #expect(m.screen == .pod)
        m.sync()
        try #require(await wait { m.latest != nil })
        #expect(m.note("small") == nil)
        let known = await ready(.changes)
        #expect(await wait { known.plan != nil } && known.note("small") == nil)
    }
    @Test func erasingCanBeTakenBackUntilSync() async throws {
        let m = await ready(.unknownPod)
        try #require(await wait { m.firstContact?.keepingFits == true && m.library != nil })
        let songs = m.podState!.otherTracks.count, n = songs.formatted(.number.locale(Wording.locale))
        m.decide(use: true, erase: true)
        #expect(m.isErasing && m.plan!.erased.count == songs)
        #expect(m.syncButton.title.hasSuffix("\(n) erased") && !m.syncButton.title.contains("removed"))
        #expect(m.syncButton.detail.hasPrefix("erases \(n) songs for good") && m.syncButton.spoken.contains("Deletes the \(n) songs"))
        #expect(m.note("erase")?.actions == [.dontErase])
        m.show(.pod)
        #expect(m.podPage.kind == .erasing && m.podPage.text.contains("deletes the \(n) songs"))
        m.dontErase()
        #expect(!m.isErasing && m.plan == nil && m.podPage.kind == .stranger && !m.syncButton.isEnabled)
        m.decide(use: true)
        #expect(m.plan!.removals.isEmpty)
        // Unplugging forgets the decision to erase, and jacket asks again.
        m.perform(.usePod)
        m.decide(use: true, erase: true)
        let pod = m.connectedPod!
        m.received(.none); m.received(.pod(pod))
        #expect(!m.isErasing && m.podPage.kind == .stranger && m.plan == nil)
        m.decide(use: true, erase: true)
        m.sync()
        try #require(await wait { m.latest != nil })
        #expect(!m.isErasing && m.podState!.otherTracks.isEmpty && m.note("erase") == nil)
        m.dontErase()
        #expect(m.connectedPod != nil && m.podState!.otherTracks.isEmpty)
    }
    @Test func aMissingLibraryNeverLooksLikeAnEmptyOne() async {
        let m = await ready(.libraryMissing)
        #expect(await wait { m.note("library") != nil })
        #expect(m.plan == nil && m.changeCount == 0 && !m.syncButton.isEnabled)
    }
    @Test func theOtherStatesSayWhatToDo() async {
        for (scene, id) in [(DemoScene.noDisk, "disk"), (.unreadable, "unreadable"), (.interrupted, "interrupted"), (.otherLibrary, "other"), (.newPod, "small"), (.erasing, "erase"), (.blank, "setup")] {
            let m = await ready(scene)
            _ = await wait { m.device != .none }
            m.show(.changes)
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
