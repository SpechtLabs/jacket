import Foundation
import Library

/// Reads a library from a Navidrome server. Only the beginning of each file travels, and only once: the server's list says
/// what's new since the last time.
public struct NavidromeSource: Sendable {
    public let client: NavidromeClient
    /// Where to remember results between scans, on the Mac.
    public let cache: URL?
    public let width: Int
    public init(_ account: NavidromeAccount, cache: URL?, width: Int = 12) { client = NavidromeClient(account); self.cache = cache; self.width = width }

    private struct Remembered: Codable, Sendable { var version: String; var track: LibraryTrack?; var problem: LibraryError.Reason?; var detail: String? }
    /// Without a hash the album has no cover.
    private struct RememberedCover: Codable, Sendable { var hash: String?; var tag: String? }
    private struct CacheFile: Codable { var version: Int; var address: URL; var lastScan: String?; var songs: [String: Remembered]; var covers: [String: RememberedCover] }
    private static let cacheVersion = 1

    /// The server's list at one moment.
    private struct Listing { var songs: [Song], lastScan: String? }

    /// Pages through all songs. If the server scans its own files meanwhile, songs may be missing for a moment. They'd look
    /// deleted, so then it starts again.
    private func list() throws -> Listing {
        for n in 0..<4 {
            if n > 0 { Thread.sleep(forTimeInterval: 3) }
            guard let before = try client.call("getScanStatus").scanStatus, !before.scanning else { continue }
            var songs: [Song] = [], page = 500
            repeat {
                let next = try client.call("search3", [("query", ""), ("songCount", "500"), ("songOffset", "\(songs.count)"), ("albumCount", "0"), ("artistCount", "0")]).searchResult3?.song ?? []
                songs += next; page = next.count
            } while page == 500
            let after = try client.call("getScanStatus").scanStatus
            guard after?.scanning == false, after?.lastScan == before.lastScan, Set(songs.map(\.id)).count == songs.count else { continue }
            return Listing(songs: songs, lastScan: before.lastScan)
        }
        throw NavidromeError.busy
    }

    /// Gives every song a path like "Artist/Album/01-02 - Title.flac". The server makes them from the tags, so two editions
    /// with the same name would share a folder; all but one get a mark.
    static func paths(_ songs: [Song]) -> [String: String] {
        func clean(_ s: Song) -> String {
            let given = (s.path ?? "").split(separator: "/").filter { $0 != "." && $0 != ".." }.joined(separator: "/")
            return given.isEmpty ? "Unknown/\(s.id).\(s.suffix ?? "")" : given
        }
        func folder(_ p: String) -> String { (p as NSString).deletingLastPathComponent }
        var albums: [String: Set<String>] = [:], out: [String: String] = [:], taken: Set<String> = []
        for s in songs { albums[folder(clean(s)).lowercased(), default: []].insert(s.albumId ?? "") }
        for s in songs.sorted(by: { $0.id < $1.id }) {
            var p = clean(s)
            let f = folder(p), sharing = albums[f.lowercased()] ?? []
            if sharing.count > 1, (f as NSString).lastPathComponent != "Singles", let a = s.albumId, a != sharing.min() { p = f + " [\(a.prefix(6))]/" + (p as NSString).lastPathComponent }
            if !taken.insert(p.lowercased()).inserted {
                p = (p as NSString).deletingPathExtension + " [\(s.id)]." + (p as NSString).pathExtension
                taken.insert(p.lowercased())
            }
            out[s.id] = p
        }
        return out
    }

    /// `progress` is called from other threads with the number of songs done and in total.
    public func scan(progress: (@Sendable (_ done: Int, _ total: Int) -> Void)? = nil) async throws -> Library {
        let queue = DispatchQueue(label: "jacket.navidrome", qos: .userInitiated)
        return try await withCheckedThrowingContinuation { c in queue.async { c.resume(with: Result { try self.read(progress) }) } }
    }

    private func read(_ progress: (@Sendable (Int, Int) -> Void)?) throws -> Library {
        let listing = try list(), client = client
        let songs = listing.songs.filter { LibraryScanner.audioExtensions.contains(($0.suffix ?? "").lowercased()) && ($0.size ?? 0) > 0 }
        let paths = Self.paths(songs)
        let file = cache.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(CacheFile.self, from: $0) }
        let before = file.flatMap { $0.version == Self.cacheVersion && $0.address == client.account.address ? $0 : nil }
        var known = before?.songs ?? [:]

        // One picture per album. Loose tracks have their own.
        func isSingle(_ s: Song) -> Bool { ((paths[s.id]! as NSString).deletingLastPathComponent as NSString).lastPathComponent == "Singles" }
        let albums = Set(songs.filter { !isSingle($0) }.compactMap(\.albumId)).sorted(), isSameScan = before?.lastScan != nil && before?.lastScan == listing.lastScan, remembered = before?.covers ?? [:]
        let found = try Self.many(albums, width: width) { id -> RememberedCover in
            let old = remembered[id]
            if isSameScan, let old { return old }
            return switch try client.cover("al-" + id, unless: old?.tag) {
            case .picture(let data, let tag): RememberedCover(hash: LibraryCover.hash(data), tag: tag)
            case .unchanged: old!
            case .none: RememberedCover()
            }
        }
        let albumCovers = Dictionary(uniqueKeysWithValues: zip(albums, found))
        let covers = Dictionary(uniqueKeysWithValues: songs.filter { !isSingle($0) }.compactMap { s in
            s.albumId.flatMap { id in albumCovers[id]?.hash.map { (s.id, LibraryCover(file: "al-" + id, sha256: $0)) } }
        })

        let versions = Dictionary(uniqueKeysWithValues: songs.map { ($0.id, $0.version(hasAlbumCover: covers[$0.id] != nil)) })
        let new = songs.filter { known[$0.id]?.version != versions[$0.id] }
        let counter = Counter(songs.count - new.count, of: songs.count, progress)
        let read = try Self.many(new, width: width) { s -> Remembered in
            defer { counter.step() }
            let path = paths[s.id]!, version = versions[s.id]!
            do {
                return Remembered(version: version, track: try LibraryTrack.reading(path, size: s.size!, songID: s.id, picture: covers[s.id] == nil) { try client.part(of: s.id, $0..<$0 + $1) })
            } catch let e as LibraryError { return Remembered(version: version, problem: e.reason, detail: e.detail) } catch NavidromeError.notFound {
                // In the server's list, but its file is gone.
                return Remembered(version: "", problem: .unreadable, detail: "")
            }
        }
        for (s, r) in zip(new, read) { known[s.id] = r }

        var tracks: [LibraryTrack] = [], problems: [LibraryError] = [], next: [String: Remembered] = [:]
        for s in songs {
            guard let r = known[s.id] else { continue }
            if !r.version.isEmpty { next[s.id] = r }
            if var t = r.track {
                // The path can change without the file, when another edition comes or goes.
                t.path = paths[s.id]!
                t.albumID = s.albumId
                if let c = covers[s.id] { t.cover = c }
                tracks.append(t)
            } else if let p = r.problem { problems.append(LibraryError(p, paths[s.id]!, r.detail ?? "")) }
        }
        if let cache, let data = try? JSONEncoder().encode(CacheFile(version: Self.cacheVersion, address: client.account.address, lastScan: listing.lastScan, songs: next, covers: albumCovers)) {
            try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: cache, options: .atomic)
        }
        let present = Dictionary(tracks.map { ($0.songID!, $0.path) }, uniquingKeysWith: { a, _ in a })
        return Library(root: client.account.address, tracks: tracks.sorted { $0.path < $1.path }, problems: problems, filesRead: new.count, server: NavidromeFiles(client: client), playlists: try playlists(present))
    }

    /// The favourite songs first, then the playlists by name.
    private func playlists(_ paths: [String: String]) throws -> [LibraryPlaylist] {
        let user = (try? client.call("getUser", client.account.userParameter).user?.username) ?? nil
        let starred = (try client.call("getStarred2").starred2?.song ?? []).sorted { ($0.starred ?? "", $0.id) > ($1.starred ?? "", $1.id) }
        let lists = try client.call("getPlaylists").playlists?.playlist ?? []
        let entries = try Self.many(lists.map(\.id), width: 6) { [client] id -> [String]? in
            do { return (try client.call("getPlaylist", [("id", id)]).playlist?.entry ?? []).compactMap { paths[$0.id] } } catch NavidromeError.notFound { return nil }
        }
        let all = zip(lists, entries).compactMap { l, e in e.map { LibraryPlaylist(id: l.id, name: l.name, sharedBy: l.owner.flatMap { user == nil || $0 == user ? nil : $0 }, tracks: $0) } }
        return [LibraryPlaylist(id: LibraryPlaylist.favoritesID, name: "Favorites", tracks: starred.compactMap { paths[$0.id] })]
            + all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Blocking work on several threads. The first error that isn't about a single song ends it all.
    private static func many<Input: Sendable, Output: Sendable>(_ inputs: [Input], width: Int, _ body: @escaping @Sendable (Input) throws -> Output) throws -> [Output] {
        let state = Work<Output>(inputs.count), group = DispatchGroup(), queue = DispatchQueue(label: "jacket.navidrome.many", attributes: .concurrent)
        for _ in 0..<min(width, inputs.count) {
            queue.async(group: group) {
                while true {
                    let i: Int? = state.lock.withLock { guard state.error == nil, state.next < inputs.count else { return nil }; state.next += 1; return state.next - 1 }
                    guard let i else { return }
                    do { let r = try body(inputs[i]); state.lock.withLock { state.out[i] = r } } catch { state.lock.withLock { if state.error == nil { state.error = error } } }
                }
            }
        }
        group.wait()
        if let e = state.error { throw e }
        return state.out.map { $0! }
    }

    private final class Work<Output>: @unchecked Sendable { let lock = NSLock(); var next = 0, out: [Output?], error: (any Error)?; init(_ n: Int) { out = Array(repeating: nil, count: n) } }
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock(), total: Int, report: (@Sendable (Int, Int) -> Void)?
        private var done: Int
        init(_ done: Int, of total: Int, _ report: (@Sendable (Int, Int) -> Void)?) { self.done = done; self.total = total; self.report = report; report?(done, total) }
        func step() { let n = lock.withLock { done += 1; return done }; report?(n, total) }
    }
}

extension NavidromeAccount {
    /// `getUser` wants a name although it only ever answers about oneself.
    var userParameter: [(String, String)] { if case .token(let user, _, _) = signIn { [("username", user)] } else { [("username", "me")] } }
    /// The page about an album in Navidrome's own interface.
    public func page(ofAlbum id: String) -> URL? { URL(string: address.absoluteString + "/app/#/album/\(id)/show") }
}

/// The server's files, for the sync.
struct NavidromeFiles: LibraryServer {
    let client: NavidromeClient

    func fetch(_ track: LibraryTrack, to file: URL, isCancelled: @escaping @Sendable () -> Bool) throws {
        guard let id = track.songID else { throw LibraryError(.unreadable, track.path) }
        do { try client.original(of: id, to: file, isCancelled: isCancelled) } catch NavidromeError.notFound { throw LibraryError(.changed, track.path) }
        // The same song as in the list, and all of it.
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        guard size == track.size else { throw LibraryError(.changed, track.path) }
        let data = try FileHandle(forReadingFrom: file)
        defer { try? data.close() }
        let now = try LibraryTrack.reading(track.path, size: size, songID: id, picture: false) { offset, count in
            try data.seek(toOffset: UInt64(offset))
            return [UInt8](try data.read(upToCount: count) ?? Data())
        }
        guard now.audioID == track.audioID else { throw LibraryError(.changed, track.path) }
    }

    func coverData(for track: LibraryTrack) throws -> Data? {
        guard let cover = track.cover, let id = track.songID else { return nil }
        if let file = cover.file { if case .picture(let data, _) = try client.cover(file) { return data } else { return nil } }
        return try LibraryTrack.picture(in: track.path, size: track.size) { try client.part(of: id, $0..<$0 + $1) }
    }

    func isReachable() -> Bool { (try? client.check()) != nil }
}
