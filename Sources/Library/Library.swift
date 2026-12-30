import CryptoKit
import Foundation

/// Runs blocking work on up to `width` threads of its own, so that it never starves Swift's shared pool. Results keep their order.
package func concurrently<Input: Sendable, Output: Sendable>(_ inputs: [Input], width: Int, _ body: @escaping @Sendable (Input) -> Output) async -> [Output] {
    let queue = DispatchQueue(label: "jacket.concurrently", attributes: .concurrent)
    return await withTaskGroup(of: (Int, Output).self) { group in
        var next = 0, out = [Output?](repeating: nil, count: inputs.count)
        func start() {
            guard next < inputs.count else { return }
            let i = next, input = inputs[i]
            next += 1
            group.addTask { await withCheckedContinuation { c in queue.async { c.resume(returning: (i, body(input))) } } }
        }
        for _ in 0..<max(width, 1) { start() }
        for await (i, r) in group { out[i] = r; start() }
        return out.map { $0! }
    }
}

/// Where a library's files come from if they aren't in a folder. Everything here blocks; call it off the main thread.
public protocol LibraryServer: Sendable {
    /// Gets the original file of a track. Throws ``LibraryError/Reason/changed`` if it isn't the one that was scanned.
    func fetch(_ track: LibraryTrack, to file: URL, isCancelled: @escaping @Sendable () -> Bool) throws
    func coverData(for track: LibraryTrack) throws -> Data?
    func isReachable() -> Bool
}

/// A list of songs that somebody put together, in its order.
public struct LibraryPlaylist: Sendable, Hashable, Codable, Identifiable {
    /// The favourite songs count as a playlist of their own.
    public static let favoritesID = "favorites"
    public var id: String, name: String
    /// Who shares it, if it's somebody else's.
    public var sharedBy: String?
    /// Paths of its tracks. A song can be in it twice.
    public var tracks: [String]
    public init(id: String, name: String, sharedBy: String? = nil, tracks: [String]) { self.id = id; self.name = name; self.sharedBy = sharedBy; self.tracks = tracks }
}

/// The music at home, as the last scan found it.
public struct Library: Sendable {
    /// The folder, or the server's address.
    public let root: URL
    /// Nil if the music is in a folder.
    public let server: (any LibraryServer)?
    public let playlists: [LibraryPlaylist]
    /// Sorted by path.
    public let tracks: [LibraryTrack]
    /// Audio files that couldn't be understood.
    public let problems: [LibraryError]
    /// How many files had to be opened; the rest came from the cache.
    public let filesRead: Int

    public init(root: URL, tracks: [LibraryTrack], problems: [LibraryError] = [], filesRead: Int = 0, server: (any LibraryServer)? = nil, playlists: [LibraryPlaylist] = []) {
        self.server = server; self.playlists = playlists
        self.root = root; self.tracks = tracks; self.problems = problems; self.filesRead = filesRead
    }

    /// What the iPod's record calls this library.
    public var place: String { Self.place(root) }
    public static func place(_ root: URL) -> String { root.isFileURL ? root.path : root.absoluteString }
    public var isReachable: Bool { server?.isReachable() ?? FileManager.default.fileExists(atPath: root.path) }

    /// Only for a library in a folder.
    public func url(of track: LibraryTrack) -> URL { root.appending(path: track.path) }

    /// The picture for a track. Reads the file; nil if there is none any more.
    public func coverData(for track: LibraryTrack) throws -> Data? {
        guard let cover = track.cover else { return nil }
        if let server { return try server.coverData(for: track) }
        if let file = cover.file { return try Data(contentsOf: root.appending(path: file)) }
        return try LibraryScanner.parse(url(of: track), wantsPicture: true).picture.map { Data($0) }
    }
}

/// Reads tags, lengths and covers from a folder tree. Only ever reads.
public struct LibraryScanner: Sendable {
    public let root: URL
    /// Where to remember results between scans, on the Mac. Nil to remember nothing.
    public let cache: URL?
    /// Files opened at the same time. A NAS answers many small requests at once much faster than one after the other.
    public let width: Int

    public init(root: URL, cache: URL?, width: Int = 24) { self.root = root; self.cache = cache; self.width = width }

    public static let audioExtensions: Set<String> = ["flac", "mp3", "opus", "ogg", "oga", "m4a"]
    private static let coverNames = ["cover.jpg", "cover.jpeg", "cover.png", "folder.jpg"]

    private struct Entry: Sendable { let path: String, size: Int, modified: Int64 }
    private struct Remembered: Codable, Sendable { var size: Int, modified: Int64; var track: LibraryTrack?; var problem: LibraryError.Reason?; var detail: String?; var hash: String? }
    private struct CacheFile: Codable { var version: Int; var root: String; var entries: [String: Remembered] }
    private static let cacheVersion = 1

    /// `progress` is called from other threads with the number of files done and in total.
    public func scan(progress: (@Sendable (_ done: Int, _ total: Int) -> Void)? = nil) async throws -> Library {
        let entries = try await list()
        var known: [String: Remembered] = [:]
        if let cache, let data = try? Data(contentsOf: cache), let file = try? JSONDecoder().decode(CacheFile.self, from: data), file.version == Self.cacheVersion, file.root == root.path {
            known = file.entries
        }
        func fresh(_ e: Entry) -> Remembered? { known[e.path].flatMap { $0.size == e.size && $0.modified == e.modified ? $0 : nil } }

        let isAudio = { (e: Entry) in Self.audioExtensions.contains((e.path as NSString).pathExtension.lowercased()) }
        let audio = entries.filter(isAudio), root = root

        // One picture per folder.
        var covers: [String: (rank: Int, entry: Entry)] = [:]
        for e in entries where !isAudio(e) {
            let p = e.path as NSString, folder = p.deletingLastPathComponent
            guard let rank = Self.coverNames.firstIndex(of: p.lastPathComponent.lowercased()), (folder as NSString).lastPathComponent != "Singles" else { continue }
            if rank < covers[folder]?.rank ?? .max { covers[folder] = (rank, e) }
        }
        let coverList = covers.values.map(\.entry), newCovers = coverList.filter { fresh($0)?.hash == nil }
        let hashes = await concurrently(newCovers, width: width) { e in
            (try? Data(contentsOf: root.appending(path: e.path))).map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() }
        }
        var next: [String: Remembered] = [:]
        for e in coverList { next[e.path] = fresh(e) }
        for (e, hash) in zip(newCovers, hashes) { next[e.path] = Remembered(size: e.size, modified: e.modified, hash: hash) }
        let folderCover = covers.compactMapValues { c in next[c.entry.path]?.hash.map { LibraryCover(file: c.entry.path, sha256: $0) } }

        // A file with a folder picture is read without its own; if the folder picture goes away it has to be read again.
        let new = audio.filter { e in
            guard let r = fresh(e) else { return true }
            return folderCover[(e.path as NSString).deletingLastPathComponent] == nil && r.track?.cover?.file != nil
        }
        let counter = Counter(total: audio.count, done: audio.count - new.count, report: progress)
        let parsed = await concurrently(new, width: width) { e -> Result<LibraryTrack, LibraryError> in
            defer { counter.step() }
            let wantsPicture = folderCover[(e.path as NSString).deletingLastPathComponent] == nil
            do {
                let p = try Self.parse(root.appending(path: e.path), wantsPicture: wantsPicture)
                var tags = p.tags
                tags.fillIn(from: e.path)
                let cover = p.picture.map { LibraryCover(file: nil, sha256: SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined()) }
                return .success(LibraryTrack(path: e.path, size: e.size, modified: e.modified, format: p.format, tags: tags, cover: cover, audioID: p.audioID))
            } catch let error as LibraryError { return .failure(LibraryError(error.reason, e.path, error.detail)) } catch { return .failure(LibraryError(.unreadable, e.path, "\(error)")) }
        }
        let results = Dictionary(uniqueKeysWithValues: zip(new.map(\.path), parsed))

        var tracks: [LibraryTrack] = [], problems: [LibraryError] = []
        for e in audio {
            var track: LibraryTrack?, problem: LibraryError?
            switch results[e.path] {
            case .success(let t): track = t
            case .failure(let p): problem = p
            case nil:
                let r = fresh(e)
                track = r?.track
                problem = r?.problem.map { LibraryError($0, e.path, r?.detail ?? "") }
            }
            if let c = folderCover[(e.path as NSString).deletingLastPathComponent] { track?.cover = c }
            if let track { tracks.append(track) }
            if let problem { problems.append(problem) }
            // A file that couldn't be opened gets another chance next time.
            if problem?.reason != .unreadable { next[e.path] = Remembered(size: e.size, modified: e.modified, track: track, problem: problem?.reason, detail: problem?.detail) }
        }
        if let cache, let data = try? JSONEncoder().encode(CacheFile(version: Self.cacheVersion, root: root.path, entries: next)) {
            try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: cache, options: .atomic)
        }
        return Library(root: root, tracks: tracks.sorted { $0.path < $1.path }, problems: problems, filesRead: new.count)
    }

    /// Lists the tree one level after the other, many folders at once.
    private func list() async throws -> [Entry] {
        var out: [Entry] = [], folders = [""]
        let root = root, keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        while !folders.isEmpty {
            let level = await concurrently(folders, width: width) { folder -> Result<([Entry], [String]), LibraryError> in
                var files: [Entry] = [], sub: [String] = []
                do {
                    for url in try FileManager.default.contentsOfDirectory(at: folder.isEmpty ? root : root.appending(path: folder), includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles) {
                        let path = folder.isEmpty ? url.lastPathComponent : folder + "/" + url.lastPathComponent
                        let v = try url.resourceValues(forKeys: keys)
                        if v.isDirectory == true { sub.append(path) } else if v.isRegularFile == true {
                            files.append(Entry(path: path, size: v.fileSize ?? 0, modified: Int64(((v.contentModificationDate ?? .distantPast).timeIntervalSince1970 * 1000).rounded())))
                        }
                    }
                    return .success((files, sub))
                } catch { return .failure(LibraryError(.unreachable, folder.isEmpty ? root.path : folder, error.localizedDescription)) }
            }
            folders = []
            // A folder that can't be listed must stop the scan: its tracks would look deleted.
            for r in level { let (f, s) = try r.get(); out += f; folders += s }
        }
        return out
    }

    static func parse(_ url: URL, wantsPicture: Bool) throws -> ParsedAudio {
        try parse(FileWindow(url), url.pathExtension, wantsPicture: wantsPicture)
    }

    static func parse(_ f: FileWindow, _ fileExtension: String, wantsPicture: Bool) throws -> ParsedAudio {
        switch fileExtension.lowercased() {
        case "flac": try FLACReader.read(f, wantsPicture: wantsPicture)
        case "mp3": try MP3Reader.read(f, wantsPicture: wantsPicture)
        case "opus", "ogg", "oga": try OggReader.read(f, wantsPicture: wantsPicture)
        default: try MP4Reader.read(f, wantsPicture: wantsPicture)
        }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock(), total: Int, report: (@Sendable (Int, Int) -> Void)?
        private var done: Int
        init(total: Int, done: Int, report: (@Sendable (Int, Int) -> Void)?) { self.total = total; self.done = done; self.report = report; report?(done, total) }
        func step() { let n = lock.withLock { done += 1; return done }; report?(n, total) }
    }
}
