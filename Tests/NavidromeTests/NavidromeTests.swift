import Foundation
import Library
import PodDB
import PodDevice
import PodSync
import TestSupport
import Testing
@testable import Navidrome

let me = "marlow", secret = "correct horse"

/// A small library on a server, and a folder that plays the iPod.
struct Bench {
    let scratch = Scratch(), music: URL, home: URL, pod: Pod, server: FakeNavidrome, account: NavidromeAccount
    var outbox: PlayOutbox { PlayOutbox(folder: home.appending(path: "Plays")) }

    init() throws {
        music = scratch.folder("music"); home = scratch.folder("home")
        try FakeLibrary.make(at: music)
        pod = try FakePod.make(at: scratch.folder("pod"))
        server = try FakeNavidrome(serving: music)
        server.user = (me, secret)
        account = NavidromeAccount(address: URL(string: server.address)!, signIn: .password(user: me, secret))
    }
    func scan() async throws -> Library { try await NavidromeSource(account, cache: home.appending(path: "navidrome.json")).scan() }
    func folder() async throws -> Library { try await LibraryScanner(root: music, cache: nil).scan() }

    func plan(_ l: Library, _ lists: [LibraryPlaylist]? = nil) throws -> SyncPlan {
        SyncPlan(Selection(libraryRoot: l.root, wanted: l.tracks.map { .init($0) }, playlists: lists ?? l.playlists.filter { $0.sharedBy == nil }), for: try PodState(reading: pod))
    }
    @discardableResult func sync(_ l: Library, _ lists: [LibraryPlaylist]? = nil, keepsPlays: Bool = false) async throws -> SyncReport {
        var o = SyncOptions(backups: BackupStore(folder: home.appending(path: "Backups")), workFolder: home.appending(path: "Work"))
        if keepsPlays { o.outbox = outbox }
        return try await SyncEngine(options: o).run(plan(l, lists), library: l, access: WriteAccess.checking(pod))
    }
    /// The iPod counts by position in its database.
    func listen(_ plays: [String: (UInt32, UInt8)], at time: Date = Sample.now) throws {
        let tracks = try PodState(reading: pod).tracks
        try Data(PlayCounts(rows: tracks.map { t in
            var r = PlayCounts.Row()
            r.rating = 0
            if let p = plays[t.title] { r.plays = p.0; r.rating = p.1 * 20; if p.0 > 0 { r.lastPlayed = PodTime(time) } }
            return r
        }).serialized()).write(to: pod.layout.playCounts)
    }
}

let first = "Ünits/First (2001)/", second = "Ünits/Second (2002)/"

@Suite struct ScanTests {
    @Test func isTheSameMusicAsInTheFolder() async throws {
        let b = try Bench(), there = try await b.scan(), here = try await b.folder()
        #expect(there.tracks.count == 9 && there.problems.isEmpty)
        func facts(_ l: Library) -> [String: [String?]] { Dictionary(uniqueKeysWithValues: l.tracks.map { ($0.audioID, [$0.tags.title, $0.tags.artist, $0.tags.album, $0.cover?.sha256, "\($0.format)"]) }) }
        #expect(facts(there) == facts(here))
        #expect(there.tracks.contains { $0.path == "Ünits/First/01 - First 1.flac" && $0.songID == b.server.id(first + "01 - First 1.flac") })
        #expect(there.tracks.allSatisfy { ($0.albumID ?? "").hasPrefix("a") })
    }

    @Test func readsOnlyWhatChanged() async throws {
        let b = try Bench()
        #expect(try await b.scan().filesRead == 9)
        b.server.forgetCalls()
        // Plays and stars aren't news about the file.
        b.server.play(first + "01 - First 1.flac"); b.server.starred = [first + "02 - First 2.flac"]
        #expect(try await b.scan().filesRead == 0)
        #expect(!b.server.calls.contains { ["stream", "getCoverArt"].contains($0.name) })
        try FakeLibrary.change(at: b.music); b.server.rescan()
        let l = try await b.scan()
        #expect(l.filesRead == 5)
        let green = LibraryCover.hash(try Data(contentsOf: b.music.appending(path: second + "cover.jpg")))
        #expect(l.tracks.filter { $0.tags.album == "Second" }.allSatisfy { $0.cover?.sha256 == green })
    }

    @Test func asksForPartsOfTheFilesAndKeepsTheSignInOutOfAddresses() async throws {
        let b = try Bench()
        _ = try await b.scan()
        #expect(b.server.calls.filter { $0.name == "stream" }.allSatisfy { $0.range != nil })
        #expect(b.server.calls.allSatisfy { !$0.target.contains("?") && $0.parameters["t"] != nil && !$0.parameters.values.contains(secret) })
        // A proxy may drop the range.
        b.server.knowsRanges = false
        #expect(try await NavidromeSource(b.account, cache: nil).scan().tracks.count == 9)
    }

    @Test func neverAcceptsHalfALibrary() async throws {
        let b = try Bench()
        _ = try await b.scan()
        b.server.isScanning = true
        await #expect(throws: NavidromeError.busy) { try await b.scan() }
        b.server.isScanning = false; b.server.isDown = true
        await #expect(throws: NavidromeError.self) { try await b.scan() }
    }

    @Test func listsPlaylists() async throws {
        let b = try Bench()
        b.server.starred = [first + "01 - First 1.flac", second + "02 - Second 2.flac"]
        b.server.playlists = [.init(id: "p2", name: "Tea time", owner: me, files: ["Solo/Singles/Loose.mp3", first + "03 - First 3.flac", "Solo/Singles/Loose.mp3"]), .init(id: "p1", name: "Night", owner: "ines", isPublic: true, files: [second + "01 - Second 1.flac"])]
        let l = try await b.scan().playlists
        #expect(l.map(\.name) == ["Favorites", "Night", "Tea time"] && l.map(\.sharedBy) == [nil, "ines", nil])
        #expect(l[0].tracks == ["Ünits/Second/02 - Second 2.flac", "Ünits/First/01 - First 1.flac"], "the newest star first")
        #expect(l[2].tracks == ["Solo/Singles/Loose.mp3", "Ünits/First/03 - First 3.flac", "Solo/Singles/Loose.mp3"])
    }

    /// To an admin the server lists everybody's playlists, whichever way one signs in.
    @Test(arguments: ["password", "key", "proxy"]) func leavesPrivatePlaylistsOfOthersAlone(_ way: String) async throws {
        let b = try Bench(), one = first + "01 - First 1.flac"
        b.server.playlists = [.init(id: "mine", name: "Tea time", owner: me, files: [one]), .init(id: "private", name: "Diary", owner: "ines", files: [one]), .init(id: "open", name: "Party", owner: "ines", isPublic: true, files: [one])]
        var account = b.account
        if way == "key" { b.server.apiKey = "k3y"; account.signIn = .apiKey("k3y") }
        if way == "proxy" { b.server.user = nil; account.signIn = .none }
        let l = try await NavidromeSource(account, cache: nil).scan().playlists
        #expect(l.map(\.name) == ["Favorites", "Party", "Tea time"] && l.map(\.sharedBy) == [nil, "ines", nil])
        #expect(!b.server.calls.contains { $0.parameters["id"] == "private" }, "doesn't even look inside")
    }

    /// Without the name all could be somebody else's, and without any the iPod would lose its own.
    @Test func doesNotGuessWhosePlaylistsTheyAre() async throws {
        let b = try Bench()
        b.server.playlists = [.init(id: "p", name: "Tea time", owner: me, files: [first + "01 - First 1.flac"])]
        b.server.hidesName = true
        await #expect(throws: NavidromeError.self) { try await b.scan() }
    }

    @Test func editionsWithTheSameNameStayApart() throws {
        func song(_ id: String, _ album: String, _ path: String) throws -> Song { try JSONDecoder().decode(Song.self, from: Data(#"{"id":"\#(id)","albumId":"\#(album)","path":"\#(path)"}"#.utf8)) }
        let p = NavidromeSource.paths([try song("1", "aaaaaaaa", "A/B/01 - X.flac"), try song("2", "bbbbbbbb", "a/b/01 - X.flac"), try song("3", "cc", "A/Singles/Y.mp3"), try song("4", "dd", "A/Singles/Y.mp3"), try song("5", "e", "../../etc/x.mp3")])
        #expect(p["1"] == "A/B/01 - X.flac" && p["2"] == "a/b [bbbbbb]/01 - X.flac")
        #expect(p["3"] == "A/Singles/Y.mp3" && p["4"] == "A/Singles/Y [4].mp3" && p["5"] == "etc/x.mp3")
    }
}

@Suite struct SignInTests {
    @Test func signsIn() throws {
        let b = try Bench(), a = b.server.address
        #expect(throws: NavidromeError.signInNeeded) { try NavidromeClient.connect(to: a, signIn: .none) }
        #expect(throws: NavidromeError.signInWrong) { try NavidromeClient.connect(to: a, signIn: .password(user: me, "guess")) }
        #expect(try NavidromeClient.connect(to: a + "/app/#/album/all", signIn: .password(user: me, secret)).address.absoluteString == a)
        b.server.apiKey = "k3y"
        #expect(try NavidromeClient.connect(to: a, signIn: .apiKey("k3y")).signIn == .apiKey("k3y"))
        #expect(throws: NavidromeError.signInWrong) { try NavidromeClient.connect(to: a, signIn: .apiKey("other")) }
        b.server.user = nil
        #expect(try NavidromeClient.connect(to: a, signIn: .none).signIn == .none)
        #expect(throws: NavidromeError.self) { try NavidromeClient.connect(to: "http://127.0.0.1:1", signIn: .none) }
    }

    @Test func showsTheSignInOnlyToServersThatAsk() throws {
        let b = try Bench()
        _ = try? NavidromeClient.connect(to: b.server.address, signIn: .password(user: me, secret))
        #expect(b.server.calls.first?.parameters["t"] == nil && b.server.calls.count == 2)
    }

    @Test(arguments: [("music.example.org", ["https://music.example.org", "http://music.example.org"]), (" http://nas:4533/ ", ["http://nas:4533"]), ("https://example.org/navidrome/app/#/login", ["https://example.org/navidrome"]),
                      ("example.org/app", ["https://example.org", "http://example.org"]), ("ftp://example.org", []), ("https://a:b@example.org", []), ("", [])])
    func understandsAddresses(_ typed: String, _ expected: [String]) { #expect(NavidromeAccount.addresses(from: typed).map(\.absoluteString) == expected) }
}

@Suite struct PlaylistSyncTests {
    @Test func aFolderAndAServerAreTheSameToTheIPod() async throws {
        let b = try Bench()
        #expect(try await b.sync(b.folder()).added == 9)
        let l = try await b.scan(), plan = try b.plan(l, [])
        #expect(plan.isEmpty && plan.otherLibrary == nil)
        #expect(try b.plan(await b.folder()).isEmpty, "and back")
    }

    @Test func playlistsFollowTheServer() async throws {
        let b = try Bench(), loose = "Solo/Singles/Loose.mp3", one = first + "01 - First 1.flac"
        b.server.playlists = [.init(id: "p", name: "Tea time", owner: me, files: [loose, one, loose])]
        func lists() throws -> [String: [String]] {
            let s = try PodState(reading: b.pod), titles = Dictionary(uniqueKeysWithValues: s.tracks.map { ($0.persistentID, $0.title) })
            return Dictionary(uniqueKeysWithValues: s.playlists!.filter { $0.source != nil }.map { ($0.name, $0.tracks.map { titles[$0]! }) })
        }
        let others = try PodState(reading: b.pod).playlists!
        #expect(try await b.sync(b.scan()).playlists == 1)
        #expect(try lists() == ["Tea time": ["Loose", "First 1", "Loose"]])
        #expect(try b.plan(await b.scan()).isEmpty)

        b.server.playlists[0].files = [one, loose]; b.server.playlists[0].name = "Tee"; b.server.starred = [one]
        let plan = try b.plan(await b.scan())
        #expect(plan.count == 0 && plan.playlists.map(\.kind) == [.add, .update])
        try await b.sync(b.scan())
        #expect(try lists() == ["Tee": ["First 1", "Loose"], "Favorites": ["First 1"]])

        // Without them they go, and what was on the iPod before stays.
        try await b.sync(b.scan(), [])
        #expect(try lists().isEmpty)
        let left = try PodState(reading: b.pod).playlists!
        #expect(left.map(\.name) == others.map(\.name) && left.map(\.tracks) == others.map(\.tracks))
    }

    @Test func aRenamedSongStaysTheSame() async throws {
        let b = try Bench()
        b.server.playlists = [.init(id: "p", name: "Tea time", owner: me, files: [first + "01 - First 1.flac"])]
        try await b.sync(b.scan())
        try b.server.move(first + "01 - First 1.flac", to: "Ünits/First (2001)/01 - Prima.flac")
        b.server.playlists[0].files = ["Ünits/First (2001)/01 - Prima.flac"]
        #expect(try b.plan(await b.scan()).isEmpty)
    }

    @Test func aSongThatDisappearsOnTheServerFailsAlone() async throws {
        let b = try Bench(), l = try await b.scan()
        try FileManager.default.removeItem(at: b.music.appending(path: first + "02 - First 2.flac"))
        let r = try await b.sync(l, [])
        #expect(r.added == 8 && r.failures.map(\.failure) == [.sourceChanged])
    }

    @Test func anOfflineServerRemovesNothing() async throws {
        let b = try Bench()
        try await b.sync(b.scan())
        try FakeLibrary.change(at: b.music); b.server.rescan()
        let l = try await b.scan()
        b.server.isDown = true
        #expect(try await b.sync(l, []).ending == .libraryUnreachable)
        #expect(try PodState(reading: b.pod).tracks.count >= 9)
    }
}

@Suite struct ReportTests {
    let one = first + "01 - First 1.flac", two = second + "02 - Second 2.flac"

    @Test func tellsPlaysAndRatingsOnce() async throws {
        let b = try Bench(), client = NavidromeClient(b.account)
        try await b.sync(b.scan())
        b.server.play(one)
        try b.listen(["First 1": (3, 0), "Second 2": (0, 4)])
        #expect(try PodState(reading: b.pod).news?.plays == 3)
        #expect(try await b.sync(b.scan(), keepsPlays: true).playCounts.plays == 3)
        let (r, e) = client.report(b.outbox)
        #expect(e == nil && r.sent.plays == 3 && r.sent.ratings == 1 && r.waiting.plays == 0)
        #expect(b.server.times(one).count == 4 && Set(b.server.times(one).dropFirst()) == [Int64(Sample.now.timeIntervalSince1970 * 1000)])
        #expect(b.server.rating(two) == 4 && b.server.rating(one) == nil)
        // Nothing is left to say.
        try await b.sync(b.scan(), keepsPlays: true)
        #expect(client.report(b.outbox).report.sent.plays == 0 && b.server.times(one).count == 4)
        #expect(try PodState(reading: b.pod).news?.plays ?? 0 == 0)
        // Stars that were taken away on the iPod go on the server too.
        try b.listen([:])
        try await b.sync(b.scan(), keepsPlays: true)
        #expect(client.report(b.outbox).report.sent.ratings == 1 && b.server.rating(two) == 0)
    }

    @Test func staysQuietUnlessAsked() async throws {
        let b = try Bench()
        try await b.sync(b.scan())
        try b.listen(["First 1": (3, 0)])
        try await b.sync(b.scan())
        #expect(b.outbox.waiting(for: b.account.address.absoluteString).isEmpty)
    }

    /// The server counted a play, but the answer got lost. Asking again must not count it twice.
    @Test func aLostAnswerDoesNotCountTwice() async throws {
        let b = try Bench(), client = NavidromeClient(b.account)
        try await b.sync(b.scan())
        try b.listen(["First 1": (3, 0), "Second 2": (2, 5)])
        try await b.sync(b.scan(), keepsPlays: true)
        b.server.lostAnswers = 1
        let (r, e) = client.report(b.outbox)
        #expect(e != nil && r.waiting.plays > 0)
        for _ in 0..<3 { b.server.lostAnswers = 1; _ = client.report(b.outbox) }
        b.server.lostAnswers = 0
        #expect(client.report(b.outbox).report.waiting.plays == 0)
        #expect(b.server.times(one).count == 3 && b.server.times(two).count == 2 && b.server.rating(two) == 5)
        #expect(b.outbox.waiting(for: b.account.address.absoluteString).isEmpty)
    }

    @Test func waitsForTheServerAndForTheRightOne() async throws {
        let b = try Bench(), client = NavidromeClient(b.account)
        try await b.sync(b.scan())
        try b.listen(["First 1": (2, 0)])
        try await b.sync(b.scan(), keepsPlays: true)
        b.server.isDown = true
        #expect(client.report(b.outbox).report.waiting.plays == 2)
        let other = try Bench()
        #expect(NavidromeClient(other.account).report(b.outbox).report.waiting.plays == 0 && other.server.times(one).isEmpty)
        b.server.isDown = false
        #expect(client.report(b.outbox).report.sent.plays == 2 && b.server.times(one).count == 2)
    }

    @Test func forgetsSongsTheServerDoesNotKnow() async throws {
        let b = try Bench()
        try await b.sync(b.scan())
        try b.listen(["First 1": (2, 0), "Second 2": (1, 0)])
        try await b.sync(b.scan(), keepsPlays: true)
        try FileManager.default.removeItem(at: b.music.appending(path: one))
        let (r, e) = NavidromeClient(b.account).report(b.outbox)
        #expect(e == nil && r.unknown == 1 && r.sent.plays == 1 && r.waiting.plays == 0)
    }
}
