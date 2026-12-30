import Convert
import CoreGraphics
import Foundation
import ImageIO
import Library
import Navidrome
import PodDB
import PodDevice
import PodDiagnostics
import PodSync

/// The states the demo can start in, for trying the interface and taking pictures of it.
public enum DemoScene: String, CaseIterable, Sendable {
    case selection, changes, syncing, done, stopped, interrupted, upToDate = "up-to-date", tooMuch = "too-much", past
    case firstRun = "first-run", scanning, libraryMissing = "library-missing"
    case noPod = "no-ipod", neverPod = "never-ipod", noDisk = "no-disk", unknownPod = "unknown-ipod", newPod = "new-ipod", needsSetup = "no-database", blank = "empty-disk", unreadable, arriving, finderCheck = "finder-check", erasing, experimental, unsupported, otherLibrary = "other-library"
    case healthyDisk = "healthy-disk", wornDisk = "worn-disk", littleKnown = "little-known", diskTest = "disk-test"
    case playlists, plays, playlistChanges = "playlist-changes", connect, signIn = "sign-in", serverAway = "server-away"

    /// The music comes from an invented Navidrome server.
    var isOnServer: Bool { [.playlists, .plays, .playlistChanges, .serverAway].contains(self) }
}

/// Invented music and an invented iPod. Touches no files outside its own temporary folder and no devices.
public final class DemoBackend: Backend, @unchecked Sendable {
    public let isDemo = true
    let scene: DemoScene
    public let library: Library
    private let lock = NSLock()
    private var state: PodState?
    private var device: Device = .none
    private var kept = PlayCountSummary()
    private var feed: AsyncStream<Device>.Continuation?
    /// Pause between two tracks of a pretended sync.
    let pace: Duration

    static let guid = FireWireGUID("000A27001DEC0DE5")!
    public static let root = URL(filePath: "/Volumes/Media/Music", directoryHint: .isDirectory)

    public static let server = URL(string: "https://music.example.org")!
    private struct Server: LibraryServer {
        func fetch(_ track: LibraryTrack, to file: URL, isCancelled: @escaping @Sendable () -> Bool) throws {}
        func coverData(for track: LibraryTrack) throws -> Data? { nil }
        func isReachable() -> Bool { true }
    }

    /// The model that plays the iPod.
    let model: PodModel
    private var isExperimental: Bool { model.generation.capabilities?.isExperimental == true }

    /// `model` is the iPod to pretend; by default it's a classic, black if it's a guest.
    public init(_ scene: DemoScene = .selection, model: PodModel? = nil, pace: Duration = .milliseconds(150), now: Date = .now) {
        self.scene = scene; self.pace = pace
        let usual = switch scene {
        case .littleKnown: PodModel.identify(usbProduct: 0x1261)
        case .unknownPod, .erasing: PodModel(orderNumber: "MB565")!
        case .experimental: PodModel(orderNumber: "MA450")!
        case .unsupported: PodModel(description: "nano5 blue")!
        default: PodModel(orderNumber: "MC293")!
        }
        self.model = model ?? usual
        let music = Self.makeLibrary()
        library = scene.isOnServer ? Library(root: Self.server, tracks: music.tracks, server: Server(), playlists: Self.makePlaylists(music)) : music
        var pod = Self.makePod(library, now: now)
        pod.model = self.model; pod.modelName = self.model.name
        switch scene {
        case .playlists, .plays, .playlistChanges:
            let ids = Dictionary(uniqueKeysWithValues: pod.tracks.compactMap { t in t.record.map { ($0.source, t.persistentID) } })
            pod.playlists = library.playlists.dropFirst().filter { $0.sharedBy == nil }.map { p in PodPlaylist(persistentID: UInt64.random(in: 1 ... .max), name: p.name, tracks: p.tracks.compactMap { ids[$0] }, source: p.id) }
            if scene == .plays {
                pod.tracks = Self.tracks(Self.wanted(library), offset: 0, added: now.addingTimeInterval(-40 * 86400))
                let all = Dictionary(uniqueKeysWithValues: pod.tracks.map { ($0.record!.source, $0.persistentID) })
                pod.playlists = library.playlists.filter { $0.sharedBy == nil }.map { p in PodPlaylist(persistentID: UInt64.random(in: 1 ... .max), name: p.name, tracks: p.tracks.compactMap { all[$0] }, source: p.id) }
                var news = PlayCountSummary(); news.plays = 48; news.ratings = 3
                pod.news = news
            }
        case .upToDate: pod.tracks = Self.tracks(Self.wanted(library), offset: 0, added: now.addingTimeInterval(-40 * 86400)); pod.lastSync = now.addingTimeInterval(-600)
        case .tooMuch: pod.capacity = 55_300_000_000; pod.freeSpace = 300_000_000
        case .interrupted: pod.interruption = Interruption(started: now.addingTimeInterval(-86400), done: 43, total: 160, leftovers: ["iPod_Control/Music/F07/QK3PZD.m4a"])
        case .unknownPod, .erasing: pod.name = "Ines's iPod"; pod.capacity = 119_700_000_000; pod.tracks = Self.foreign(1204); pod.lastSync = nil; pod.libraryRoot = nil; pod.freeSpace = pod.capacity - 9_000_000_000
        case .newPod: pod.tracks = []; pod.lastSync = nil; pod.libraryRoot = nil; pod.freeSpace = pod.capacity - 300_000_000
        case .otherLibrary: pod.libraryRoot = "/Volumes/Old/Music"
        default: break
        }
        if isExperimental {
            pod.tracks = []; pod.lastSync = nil; pod.libraryRoot = nil
            pod.capacity = Int64((self.model.gigabytes ?? (self.model.family == .nano ? 8 : self.model.family == .mini ? 4 : 30)) * 997_500_000); pod.freeSpace = pod.capacity - 300_000_000
        }
        state = scene == .neverPod || scene == .firstRun || scene == .scanning || scene == .connect || scene == .signIn ? nil : pod
        var connected = ConnectedPod(id: Self.guid.description, name: pod.name, volume: URL(filePath: "/Volumes/IPOD"), state: pod, model: self.model)
        if scene == .unreadable { connected.state = nil; connected.problem = .unreadable; state = nil }
        if scene == .needsSetup || scene == .littleKnown { connected.state = nil; connected.problem = .needsSetup; connected.name = "IPOD"; state = nil }
        if scene == .blank { connected.state = nil; connected.problem = .blank; connected.name = "IPOD"; state = nil }
        // As the gate would say about a real one.
        if self.model.generation.capabilities == nil { connected.state = nil; connected.problem = .unsupported; state = nil }
        if scene == .finderCheck { connected.finderMaySync = true }
        device = switch scene { case .noPod, .neverPod, .firstRun, .scanning, .arriving, .connect, .signIn: .none; case .noDisk: .withoutDisk(AttachedPod(id: Self.guid.description, model: self.model)); default: .pod(connected) }
    }

    /// What the Mac remembers from before, and which tracks are new since then.
    var remembered: PodState? { lock.withLock { isExperimental || [.unknownPod, .erasing, .newPod, .needsSetup, .littleKnown, .blank, .unreadable].contains(scene) ? nil : state } }

    public func devices() -> AsyncStream<Device> { AsyncStream { c in lock.withLock { feed = c; c.yield(device) } } }
    public func currentDevice() async -> Device { lock.withLock { device } }

    public func scan(_ source: LibrarySource, progress: @escaping @Sendable (Int, Int) -> Void) async throws -> Library {
        let n = library.tracks.count
        switch scene {
        case .libraryMissing: throw LibraryError(.unreachable, source.root.path)
        case .serverAway: throw NavidromeError.unreachable("")
        case .scanning: progress(1400, n); try await Task.sleep(for: .seconds(3600))
        case .firstRun: for i in stride(from: 0, through: n, by: 25) { progress(i, n); try await Task.sleep(for: .milliseconds(15)) }
        default: break
        }
        return library
    }

    public func connect(to address: String, signIn: NavidromeSignIn) async throws -> NavidromeAccount {
        try await Task.sleep(for: pace * 4)
        guard signIn != .none || !address.contains("private") else { throw NavidromeError.signInNeeded }
        return NavidromeAccount(address: NavidromeAccount.addresses(from: address).first ?? Self.server, signIn: signIn)
    }
    public func find(_ address: String) async -> URL? { NavidromeAccount.addresses(from: address).first }
    public func report(to account: NavidromeAccount) async -> (report: PlayReport, error: NavidromeError?) {
        lock.withLock { var r = PlayReport(); r.sent = kept; kept = PlayCountSummary(); return (r, nil) }
    }

    public func cover(of track: LibraryTrack, in library: Library) async -> Data? { track.cover.map { Self.cover($0.sha256) } }

    public func sync(_ plan: SyncPlan, library: Library, pod: ConnectedPod, keepsPlays: Bool, control: SyncControl, onEvent: @escaping @Sendable (SyncEvent) -> Void) async throws -> SyncReport {
        var report = SyncReport(started: .now, ended: .now, ending: .complete, backupID: "demo")
        report.total = plan.count
        onEvent(.phase(.backingUp))
        try await Task.sleep(for: pace * 4)
        var tracks = lock.withLock { state!.tracks }, freed = 0, used = 0
        onEvent(.phase(.removing))
        for c in plan.removals {
            guard case .remove(let p) = c.kind else { continue }
            tracks.removeAll { $0.persistentID == p.persistentID }
            onEvent(.started(c.id)); onEvent(.finished(c.id))
            report.removed += 1; report.bytesRemoved += Int64(c.bytes); freed += c.bytes
        }
        onEvent(.phase(.updating))
        for c in plan.updates {
            guard case .update(let t, let p) = c.kind, let i = tracks.firstIndex(where: { $0.persistentID == p.persistentID }) else { continue }
            onEvent(.started(c.id))
            tracks[i] = Self.podTrack(t, id: p.persistentID, added: p.record?.added ?? .now)
            onEvent(.finished(c.id))
            report.updated += 1
        }
        onEvent(.phase(.adding))
        for (n, c) in plan.additions.enumerated() {
            // Always the same track, so that pictures of this scene are alike.
            if scene == .stopped, n == 50 { control.stopAfterCurrentTrack() }
            if control.isStopping { report.ending = .stopped; break }
            guard case .add(let t, let target, let old) = c.kind else { continue }
            onEvent(.started(c.id))
            try await Task.sleep(for: pace)
            // One track fails, so that this can be seen too.
            if n == 30 {
                report.failures.append(.init(id: c.id, title: c.title, failure: .sourceDamaged(at: 134)))
                onEvent(.failed(c.id, .sourceDamaged(at: 134)))
                continue
            }
            if let old { tracks.removeAll { $0.persistentID == old.persistentID }; freed += old.size }
            tracks.append(Self.podTrack(t, id: old?.persistentID ?? UInt64.random(in: 1 << 40 ... .max), added: .now))
            report.added += 1; report.bytesAdded += Int64(c.bytes); used += c.bytes
            if target == .copy { report.copied += 1 } else { report.converted += 1 }
            onEvent(.finished(c.id))
            if n % 25 == 24 { onEvent(.committed(done: n, total: plan.count)) }
        }
        onEvent(.phase(.finishing))
        report.ended = .now
        report.playlists = plan.playlists.count
        lock.withLock {
            if keepsPlays, let n = state!.news { kept = n; report.playCounts = n }
            state!.news = nil
            let ids = Dictionary(tracks.compactMap { t in t.record.map { ($0.source, t.persistentID) } }, uniquingKeysWith: { a, _ in a })
            state!.playlists = plan.selection.playlists.map { p in PodPlaylist(persistentID: UInt64.random(in: 1 ... .max), name: p.name, tracks: p.tracks.compactMap { ids[$0] }, source: p.id) }
            state!.tracks = tracks; state!.freeSpace += Int64(freed - used); state!.lastSync = .now; state!.libraryRoot = library.place; state!.interruption = nil
            var p = pod
            p.state = state
            device = .pod(p)
        }
        return report
    }

    public func setUp(_ pod: ConnectedPod, name: String) async throws {
        lock.withLock {
            var p = pod
            state = PodState(guid: Self.guid, name: name, modelName: model.name, capacity: 148_000_000_000, freeSpace: 147_700_000_000, tracks: [], model: model)
            p.state = state; p.problem = nil; device = .pod(p)
        }
    }
    /// Plugs the invented iPod in: first the cable, then the disk.
    func arrive() async {
        lock.withLock { _ = feed?.yield(.withoutDisk(AttachedPod(id: Self.guid.description, model: model))) }
        try? await Task.sleep(for: .milliseconds(1500))
        lock.withLock {
            device = .pod(ConnectedPod(id: Self.guid.description, name: state!.name, volume: URL(filePath: "/Volumes/IPOD"), state: state, model: model))
            _ = feed?.yield(device)
        }
    }
    public func forget(_ pod: ConnectedPod) async throws {
        lock.withLock {
            for i in state!.tracks.indices { state!.tracks[i].record = nil }
            state!.lastSync = nil
            var p = pod; p.state = state; device = .pod(p)
        }
    }
    public func eject(_ pod: ConnectedPod) async throws {
        try await Task.sleep(for: pace * 4)
        lock.withLock { device = .none }
    }

    // MARK: Invented data

    struct Random: RandomNumberGenerator {
        var state: UInt64
        init(_ seed: String) { state = seed.utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 } }
        mutating func next() -> UInt64 { state &+= 0x9E37_79B9_7F4A_7C15; var z = state; z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB; return z ^ (z >> 31) }
    }

    static func track(_ path: String, _ title: String, artist: String, album: String, number: Int, year: Int, codec: LibraryCodec, bits: Int? = nil, recording: String? = nil) -> LibraryTrack {
        var r = Random(recording ?? path)
        let seconds = Double.random(in: 150...330, using: &r), rate = codec == .opus ? 48000 : 44100
        let kbps = switch codec { case .flac: bits == 24 ? Int.random(in: 1500...1700, using: &r) : Int.random(in: 780...980, using: &r); case .opus: 160; default: 320 }
        let f = LibraryFormat(codec: codec, sampleRate: rate, channels: 2, bitsPerSample: codec == .flac ? bits ?? 16 : nil, sampleCount: Int(seconds * Double(rate)), kilobitsPerSecond: kbps)
        var t = LibraryTags()
        t.title = title; t.artist = artist; t.albumArtist = artist; t.album = album; t.trackNumber = number; t.year = year; t.recordingID = recording ?? ""
        return LibraryTrack(path: path, size: Int(seconds * Double(kbps) * 125), modified: 0, format: f, tags: t, cover: LibraryCover(file: nil, sha256: (path as NSString).deletingLastPathComponent), audioID: "\(codec):" + path)
    }

    static func makeLibrary() -> Library {
        let a = ["Amber", "Hollow", "Northern", "Paper", "Quiet", "Salt", "Second", "Slow", "Copper", "Winter", "Distant", "Velvet", "Low", "Early", "Broken", "Glass", "Silver", "Long"]
        let b = ["Harbour", "Signal", "Lantern", "Orchard", "Ferry", "Kiln", "Meridian", "Tide", "Atlas", "Causeway", "Motel", "Weather", "Engine", "Garden", "Static", "Parade", "Window", "Almanac"]
        var random = Random("demo"), tracks: [LibraryTrack] = [], taken: Set<String> = []
        func words() -> String {
            var tries = 0
            while true {
                tries += 1
                // Two words run out at some point.
                let s = (tries > 20 ? "\(b.randomElement(using: &random)!) and " : "") + "\(a.randomElement(using: &random)!) \(b.randomElement(using: &random)!)"
                if taken.insert(s).inserted { return s }
            }
        }
        func title() -> String { ["\(a.randomElement(using: &random)!) \(b.randomElement(using: &random)!)", b.randomElement(using: &random)!, "The \(b.randomElement(using: &random)!)", "\(b.randomElement(using: &random)!) at Night"].randomElement(using: &random)! }
        func album(_ artist: String, _ name: String, _ year: Int, _ n: Int, _ codec: LibraryCodec, bits: Int? = nil, folder: String? = nil, titles: [String] = [], recordings: String? = nil) {
            for i in 1...n {
                let t = i <= titles.count ? titles[i - 1] : title(), ext = codec == .mp3 ? "mp3" : codec == .opus ? "opus" : "flac"
                tracks.append(track("\(artist)/\(folder ?? "\(name) (\(year))")/\(i < 10 ? "0" : "")\(i) - \(t).\(ext)", t, artist: artist, album: name, number: i, year: year, codec: codec, bits: bits, recording: recordings.map { "\($0)-\(i)" }))
            }
        }
        func singles(_ artist: String, _ n: Int, _ codec: LibraryCodec) {
            var seen: Set<String> = []
            while seen.count < n { let t = title(); if seen.insert(t).inserted { tracks.append(track("\(artist)/Singles/\(t).\(codec == .mp3 ? "mp3" : codec == .opus ? "opus" : "flac")", t, artist: artist, album: "", number: 0, year: 2020, codec: codec)) } }
        }
        // The cast of the design document.
        album("Harbour Static", "Night Ferry Timetable", 2011, 12, .mp3); album("Harbour Static", "Breakwater", 2014, 10, .flac); singles("Harbour Static", 9, .mp3)
        album("Kiln & Tide", "Ash Glaze", 2008, 10, .flac)
        album("Odile Marrow", "Glasshouse Weather", 2019, 14, .flac, bits: 24); singles("Odile Marrow", 2, .mp3)
        album("The Paper Meridians", "Low Sun Motel", 2005, 11, .flac); album("The Paper Meridians", "Fold Along the Line", 2007, 12, .flac)
        album("Tolliver Finch", "Signal Fires", 2016, 11, .flac); album("Tolliver Finch", "Wren", 2018, 9, .flac)
        let salt = ["Salt Year", "Tidewrack", "Slipway", "Undertow", "Lamplighter", "Marram", "Cold Front", "The Long Pier", "Gannets", "Half Tide", "Kelp", "Leaving Light"]
        album("Vesper Lanes", "Salt Year (Japan edition)", 2010, 14, .flac, folder: "Salt Year (Japan edition) (2010)", titles: salt, recordings: "salt")
        album("Vesper Lanes", "Salt Year", 2009, 12, .flac, titles: salt, recordings: "salt")
        for i in 0..<55 {
            let artist = ["The \(words())s", words(), "\(words()) Trio", "\(["Mira", "Anton", "Jonas", "Ilse", "Tomas", "Greta", "Pavel", "Noor"].randomElement(using: &random)!) \(["Vale", "Okafor", "Lindqvist", "Marsh", "Hartmann", "Ruiz"].randomElement(using: &random)!)"][i % 4]
            for _ in 0..<Int.random(in: 1...6, using: &random) {
                let codec: LibraryCodec = [.flac, .flac, .flac, .flac, .flac, .mp3].randomElement(using: &random)!
                album(artist, words(), Int.random(in: 1968...2025, using: &random), Int.random(in: 8...14, using: &random), codec, bits: Int.random(in: 0..<25, using: &random) == 0 && codec == .flac ? 24 : nil)
            }
            if i % 3 == 0 { singles(artist, Int.random(in: 1...12, using: &random), i % 9 == 0 ? .opus : .mp3) }
        }
        var seen: Set<String> = []
        return Library(root: root, tracks: tracks.filter { seen.insert($0.path).inserted }.sorted { $0.path < $1.path })
    }

    static func makePlaylists(_ l: Library) -> [LibraryPlaylist] {
        let songs = wanted(l)
        func list(_ id: String, _ name: String, _ n: Int, by other: String? = nil) -> LibraryPlaylist {
            var r = Random(name)
            return LibraryPlaylist(id: id, name: name, sharedBy: other, tracks: (0..<n).map { _ in songs.randomElement(using: &r)!.path })
        }
        return [list(LibraryPlaylist.favoritesID, "Favorites", 31), list("1", "Early train", 24), list("2", "Kitchen", 42), list("3", "Long way home", 18), list("4", "Rain on the tent", 27), list("5", "Sunday, slowly", 35, by: "ines")]
    }

    static func podTrack(_ t: LibraryTrack, id: UInt64, added: Date) -> PodTrack {
        PodTrack(persistentID: id, title: t.tags.title, artist: t.tags.artist, album: t.tags.album, albumArtist: t.tags.albumArtist, path: "iPod_Control/Music/F\(id % 50)/\(id).m4a",
                 size: ConversionTarget(for: t.format).estimatedSize(of: t), record: RecordEntry(t, persistentID: id, coverHash: t.cover?.sha256, added: added))
    }
    static func tracks(_ list: [LibraryTrack], offset: UInt64, added: Date) -> [PodTrack] { list.enumerated().map { podTrack($1, id: UInt64($0) + 1 + offset, added: added) } }
    static func foreign(_ n: Int) -> [PodTrack] {
        let names = ["The Tin Observatory", "Ruth Calloway", "Marsh Radio", "Tenfold", "Oriel & Finn", "Low Lamps", "Pale Orchard", "Dunes"]
        return (0..<n).map { i in
            let album = i / 11, artist = names[(album * album / 7 + album % 3) % names.count]
            return PodTrack(persistentID: UInt64(i) + 1 << 32, title: "Song \(i)", artist: artist, album: "Album \(album)", albumArtist: "", path: "iPod_Control/Music/F00/\(i).m4a", size: 7_000_000, record: nil)
        }
    }
    static func wanted(_ l: Library) -> [LibraryTrack] { l.tracks.filter { !$0.path.contains("/Salt Year (2009)/") } }

    /// Albums that came into the library after the last sync.
    static let arrivals = ["Odile Marrow/Glasshouse Weather (2019)", "Tolliver Finch/Wren (2018)"]

    /// An iPod that's a few weeks behind the library.
    static func makePod(_ l: Library, now: Date) -> PodState {
        var list: [LibraryTrack] = []
        for t in l.tracks {
            var t = t
            if arrivals.contains(t.folder) || t.folder == "Harbour Static/Night Ferry Timetable (2011)" || t.folder == "Vesper Lanes/Salt Year (Japan edition) (2010)" { continue }
            if t.folder == "The Paper Meridians/Low Sun Motel (2005)" {
                // Was an MP3 back then.
                let title = t.tags.title
                t = track((t.path as NSString).deletingPathExtension + ".mp3", title, artist: t.tags.artist, album: t.tags.album, number: t.tags.trackNumber, year: t.tags.year, codec: .mp3)
            }
            if t.folder == "Tolliver Finch/Signal Fires (2016)", t.tags.trackNumber < 3 { t.tags.title += " (demo)" }
            if t.folder == "Kiln & Tide/Ash Glaze (2008)" { t.cover?.sha256 = "old" }
            list.append(t)
        }
        let ours = tracks(list, offset: 0, added: now.addingTimeInterval(-290 * 86400)), other = (0..<96).map { PodTrack(persistentID: UInt64($0) + 1 << 32, title: "Field Recording \($0 + 1)", artist: "Marlow", album: "Field Recordings", albumArtist: "", path: "x", size: 9_000_000, record: nil) }
        let capacity: Int64 = 148_000_000_000, used = (ours + other).reduce(Int64(0)) { $0 + Int64($1.size) } + 300_000_000
        return PodState(guid: guid, name: "Marlow's iPod", modelName: "", capacity: capacity, freeSpace: capacity - used, tracks: ours + other, libraryRoot: l.place, lastSync: now.addingTimeInterval(-3 * 86400))
    }

    /// A cover drawn from the album's name.
    static func cover(_ name: String) -> Data {
        var r = Random(name)
        let n = 320, c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        func colour(_ saturation: Double, _ lightness: Double, _ hue: Double) -> CGColor {
            func channel(_ k: Double) -> Double { let x = (k + hue * 12).truncatingRemainder(dividingBy: 12); return lightness - saturation * min(lightness, 1 - lightness) * max(-1, min(x - 3, 9 - x, 1)) }
            return CGColor(srgbRed: channel(0), green: channel(8), blue: channel(4), alpha: 1)
        }
        let hue = Double.random(in: 0...1, using: &r), side = Double(n)
        c.setFillColor(colour(0.35, Double.random(in: 0.2...0.85, using: &r), hue)); c.fill(CGRect(x: 0, y: 0, width: n, height: n))
        for _ in 0..<Int.random(in: 1...4, using: &r) {
            c.setFillColor(colour(0.55, Double.random(in: 0.2...0.8, using: &r), (hue + Double.random(in: 0.08...0.5, using: &r)).truncatingRemainder(dividingBy: 1)))
            let w = side * Double.random(in: 0.2...0.7, using: &r), box = CGRect(x: Double.random(in: 0...(side - w), using: &r), y: Double.random(in: 0...(side - w), using: &r), width: w, height: w * Double.random(in: 0.3...1, using: &r))
            if Bool.random(using: &r) { c.fillEllipse(in: CGRect(origin: box.origin, size: CGSize(width: w, height: w))) } else { c.fill(box) }
        }
        let out = NSMutableData(), d = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(d, c.makeImage()!, nil)
        CGImageDestinationFinalize(d)
        return out as Data
    }

    // MARK: Setting the stage

    /// A model with its own settings and folder, showing the scene.
    @MainActor public static func model(_ scene: DemoScene, showing pod: PodModel? = nil, pace: Duration = .milliseconds(150)) -> AppModel {
        let backend = DemoBackend(scene, model: pod, pace: pace), name = "jacket-demo-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString.prefix(8))"
        let home = URL.temporaryDirectory.appending(path: name, directoryHint: .isDirectory), preferences = Preferences(inMemory: ())
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        if scene.isOnServer { preferences.serverAddress = server; preferences.sendPlays = true }
        if scene != .firstRun, scene != .connect, scene != .signIn { preferences.libraryPath = root.path; preferences.hasSeenWelcome = scene != .newPod }
        if let s = backend.remembered { try? PodStateStore(folder: home.appending(path: "iPods", directoryHint: .isDirectory)).save(s) }
        // Everything but the arrivals was known at the last sync.
        var ticks = Ticks()
        if ![.firstRun, .connect, .signIn, .newPod].contains(scene) { ticks.known = Set(backend.library.tracks.filter { !arrivals.contains($0.folder) }.map { Ticks.key($0.path) }) }
        // Something that only comes along with a playlist.
        if scene.isOnServer, scene != .plays { ticks.set(backend.library.tracks.filter { $0.folder.hasPrefix("The Paper Meridians/Fold") }.map(\.path), false) }
        if let data = try? JSONEncoder().encode(ticks) { try? data.write(to: home.appending(path: scene.isOnServer ? "ticks-navidrome.json" : "ticks.json")) }
        if scene == .past || scene == .selection || scene == .changes { try? JSONEncoder().encode(history()).write(to: home.appending(path: "history.json")) }
        if scene == .wornDisk { try? ReadingStore(folder: home.appending(path: "Diagnostics", directoryHint: .isDirectory)).save(readings(now: .now), of: guid.description) }
        return AppModel(backend: backend, preferences: preferences, home: home)
    }

    /// Goes to the state the scene is about, as soon as the model has the library and the iPod.
    @MainActor public static func play(_ scene: DemoScene, on model: AppModel) async {
        let isDiagnosis = [.healthyDisk, .wornDisk, .littleKnown, .diskTest].contains(scene)
        for _ in 0..<200 where model.libraryState != .ready || (isDiagnosis ? model.connectedPod == nil : model.podState == nil) { if [.firstRun, .scanning, .libraryMissing, .neverPod, .unreadable, .needsSetup, .blank, .connect, .signIn, .serverAway].contains(scene) || !isDiagnosis && model.connectedPod?.problem == .unsupported { return }; try? await Task.sleep(for: .milliseconds(20)) }
        switch scene {
        case .selection, .tooMuch, .noPod: model.show(.selection)
        case .playlists: model.show(.playlists)
        case .changes, .playlistChanges, .interrupted, .otherLibrary: model.show(.changes)
        case .stopped: model.show(.changes); model.sync()
        case .arriving: try? await Task.sleep(for: .milliseconds(1500)); await model.demoBackend?.arrive()
        case .erasing: model.decide(use: true, erase: true); model.show(.pod)
        case .past: model.show(.pastSyncs)
        case .healthyDisk, .wornDisk, .littleKnown, .diskTest:
            model.show(.diagnostics)
            for _ in 0..<200 where !model.canTest || model.diagnostics.report == nil { try? await Task.sleep(for: .milliseconds(20)) }
            if scene != .littleKnown { model.testDisk(scene == .wornDisk ? .full : .quick) }
        case .syncing, .done: model.sync()
        default: break
        }
    }

    static func history() -> [PastSync] {
        func sync(_ days: Double, added: Int, removed: Int, updated: Int, failed: Int, minutes: Double, name: String) -> PastSync {
            let start = Date.now.addingTimeInterval(-days * 86400)
            var r = SyncReport(started: start, ended: start.addingTimeInterval(minutes * 60), ending: .complete, backupID: "demo")
            r.total = added + removed + updated + failed; r.added = added; r.removed = removed; r.updated = updated; r.converted = added; r.bytesAdded = Int64(added) * 29_000_000; r.bytesRemoved = Int64(removed) * 28_000_000
            r.failures = (0..<failed).map { .init(id: "\($0)", title: "Slipway", failure: .sourceUnreadable) }
            var rows = [PastSync.Row(id: "a", section: .add, title: name, detail: "You ticked it. \(added) tracks become Apple Lossless.", bytes: Int(r.bytesAdded),
                                     tracks: (0..<added).map { .init(title: "Track \($0 + 1)", status: .done, note: "") } + (0..<failed).map { _ in .init(title: "Slipway", status: .failed, note: "Slipway.mp3 couldn't be read from the library.") })]
            if removed > 0 { rows.append(.init(id: "r", section: .remove, title: "Kiln & Tide, Unfired", detail: "You unticked it.", bytes: Int(r.bytesRemoved), tracks: (0..<removed).map { .init(title: "Track \($0 + 1)", status: .done, note: "") })) }
            return PastSync(report: r, rows: rows, podID: guid.description, podName: "Marlow's iPod")
        }
        return [sync(3, added: 24, removed: 10, updated: 0, failed: 1, minutes: 4, name: "Kiln & Tide, Ash Glaze"), sync(31, added: 12, removed: 0, updated: 0, failed: 0, minutes: 2, name: "The Paper Meridians, Fold Along the Line")]
    }
}
