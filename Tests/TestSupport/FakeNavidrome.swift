import CryptoKit
import Foundation
import Network

/// A server that answers like Navidrome 0.66, as far as jacket asks it. It serves a folder laid out like ``FakeLibrary`` and
/// gives the songs the kind of paths that Navidrome makes up. What it answers was compared with a real one.
public final class FakeNavidrome: @unchecked Sendable {
    public struct Call: Sendable { public let name: String, parameters: [String: String], target: String, range: String? }
    public struct Playlist: Sendable {
        public var id: String, name: String, owner: String, isPublic: Bool, files: [String]
        public init(id: String, name: String, owner: String, isPublic: Bool = false, files: [String]) { self.id = id; self.name = name; self.owner = owner; self.isPublic = isPublic; self.files = files }
    }

    // One after the other: a serial queue gets a thread even if the tests keep all others waiting.
    private let lock = NSRecursiveLock(), queue = DispatchQueue(label: "fake.navidrome", qos: .userInteractive)
    private let listener: NWListener
    private let root: URL
    private var ids: [String: String] = [:], next = 1
    private var log: [Call] = []

    // What a test can set. Files are named by their place in the folder.
    private var _user: (name: String, password: String)?, _apiKey: String?, _playlists: [Playlist] = [], _starred: [String] = []
    private var _isDown = false, _isScanning = false, _lostAnswers = 0, _knowsRanges = true, _hidesName = false, _scans = 1
    private var plays: [String: [Int64]] = [:], ratings: [String: Int] = [:]
    private func locked<T>(_ body: () -> T) -> T { lock.withLock(body) }
    /// Who may come in. Nil lets everybody in, like a proxy that knows who it is.
    public var user: (name: String, password: String)? { get { locked { _user } } set { locked { _user = newValue } } }
    /// Who a proxy says it is, and whose the API key is. The account is an admin and sees everybody's playlists.
    public static let proxied = "marlow"
    public var apiKey: String? { get { locked { _apiKey } } set { locked { _apiKey = newValue } } }
    public var playlists: [Playlist] { get { locked { _playlists } } set { locked { _playlists = newValue } } }
    /// The newest one last.
    public var starred: [String] { get { locked { _starred } } set { locked { _starred = newValue } } }
    public var isDown: Bool { get { locked { _isDown } } set { locked { _isDown = newValue } } }
    public var isScanning: Bool { get { locked { _isScanning } } set { locked { _isScanning = newValue } } }
    /// So many scrobbles are counted, but the connection breaks before the answer.
    public var lostAnswers: Int { get { locked { _lostAnswers } } set { locked { _lostAnswers = newValue } } }
    public var knowsRanges: Bool { get { locked { _knowsRanges } } set { locked { _knowsRanges = newValue } } }
    /// It doesn't say whose account this is.
    public var hidesName: Bool { get { locked { _hidesName } } set { locked { _hidesName = newValue } } }
    public var calls: [Call] { locked { log } }
    public func forgetCalls() { locked { log = [] } }
    public func times(_ file: String) -> [Int64] { locked { plays[id(file)] ?? [] } }
    public func rating(_ file: String) -> Int? { locked { ratings[id(file)] } }
    public func play(_ file: String) { locked { plays[id(file), default: []].append(0) } }
    /// The song keeps its id when its file gets another name, as Navidrome does with a track id in the tags.
    public func move(_ from: String, to: String) throws {
        try FileManager.default.createDirectory(at: root.appending(path: to).deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: root.appending(path: from), to: root.appending(path: to))
        locked { ids[to] = ids.removeValue(forKey: from) }
        rescan()
    }
    /// As after the server looked at its files again.
    public func rescan() { locked { _scans += 1 } }

    public var address: String { "http://127.0.0.1:\(listener.port!.rawValue)" }
    public func id(_ file: String) -> String { locked { if let i = ids[file] { return i }; ids[file] = "song\(next)"; next += 1; return ids[file]! } }

    public init(serving root: URL) throws {
        self.root = root
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: p)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] c in
            guard let self else { c.cancel(); return }
            c.start(queue: queue)
            receive(c, Data())
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 20) == .success else { throw POSIXError(.EADDRNOTAVAIL) }
    }
    deinit { listener.cancel() }

    // MARK: HTTP

    private func receive(_ c: NWConnection, _ before: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, isDone, error in
            guard let self, error == nil else { c.cancel(); return }
            var all = before
            if let data { all.append(data) }
            guard let end = all.range(of: Data("\r\n\r\n".utf8)) else { if isDone { c.cancel() } else { receive(c, all) }; return }
            let head = String(decoding: all[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            let headers = Dictionary(head.dropFirst().compactMap { l in l.firstIndex(of: ":").map { (l[..<$0].lowercased(), l[l.index(after: $0)...].trimmingCharacters(in: .whitespaces)) } }, uniquingKeysWith: { a, _ in a })
            let body = all[end.upperBound...]
            guard body.count >= Int(headers["content-length"] ?? "0")! else { receive(c, all); return }
            guard let answer = answer(String(head[0].split(separator: " ")[1]), String(decoding: body, as: UTF8.self), headers) else { c.cancel(); return }
            var out = Data("HTTP/1.1 \(answer.status) x\r\nContent-Length: \(answer.body.count)\r\nConnection: close\r\n".utf8)
            for (k, v) in answer.headers { out.append(Data("\(k): \(v)\r\n".utf8)) }
            out.append(Data("\r\n".utf8)); out.append(answer.body)
            c.send(content: out, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
        }
    }

    private struct Response { var status = 200, headers: [String: String] = [:], body = Data() }
    private func json(_ fields: [String: Any], failed: Bool = false) -> Response {
        let inner = ["status": failed ? "failed" : "ok", "version": "1.16.1", "type": "navidrome", "serverVersion": "0.66.0 (fake)", "openSubsonic": true].merging(fields) { $1 }
        return Response(headers: ["Content-Type": "application/json"], body: try! JSONSerialization.data(withJSONObject: ["subsonic-response": inner]))
    }
    private func failure(_ code: Int, _ message: String) -> Response { json(["error": ["code": code, "message": message]], failed: true) }

    /// Nil breaks the connection.
    private func answer(_ target: String, _ body: String, _ headers: [String: String]) -> Response? {
        let form = body + "&" + (target.split(separator: "?", maxSplits: 1).dropFirst().first ?? "")
        var p: [String: String] = [:]
        for pair in form.split(separator: "&") { let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { String($0).removingPercentEncoding ?? "" }; p[kv[0]] = kv.count > 1 ? kv[1] : "" }
        let name = (target.components(separatedBy: "?")[0] as NSString).lastPathComponent
        lock.lock(); defer { lock.unlock() }
        if _isDown { return nil }
        log.append(Call(name: name, parameters: p, target: target, range: headers["range"]))
        if let _user {
            if let key = p["apiKey"] { guard key == _apiKey else { return failure(44, "Invalid API key") } } else {
                guard let u = p["u"], let t = p["t"], let s = p["s"] else { return failure(10, "Missing required parameter \"u\"") }
                guard u == _user.name, t == Insecure.MD5.hash(data: Data((_user.password + s).utf8)).map({ String(format: "%02x", $0) }).joined() else { return failure(40, "Wrong username or password") }
            }
        }
        func file(_ id: String?) -> String? { ids.first { $0.value == id }?.key }
        switch name {
        case "ping": return json([:])
        case "getScanStatus": return json(["scanStatus": ["scanning": _isScanning, "count": 1, "lastScan": "2030-01-01T00:00:\(_scans)Z"]])
        case "getUser":
            let name = _user?.name ?? Self.proxied
            return p["username"]?.lowercased() == name.lowercased() ? json(["user": ["username": name]]) : failure(50, "User is not authorized for the given operation")
        case "getUsers":
            if _hidesName { return failure(0, "Internal error") }
            return json(["users": ["user": [["username": _user?.name ?? Self.proxied, "adminRole": true]]]])
        case "search3":
            let all = songs(), from = Int(p["songOffset"] ?? "0")!
            return json(["searchResult3": ["song": Array(all.dropFirst(from).prefix(Int(p["songCount"] ?? "20")!))]])
        case "getStarred2": return json(["starred2": ["song": songs().filter { $0["starred"] != nil }]])
        case "getPlaylists": return json(["playlists": ["playlist": _playlists.map { l in ["id": l.id, "name": l.name, "owner": l.owner, "songCount": l.files.count].merging(l.isPublic ? ["public": true] : [:]) { $1 } as [String: Any] }]])
        case "getPlaylist":
            guard let l = _playlists.first(where: { $0.id == p["id"] }) else { return failure(70, "not found") }
            let all = Dictionary(uniqueKeysWithValues: songs().map { ($0["id"] as! String, $0) })
            return json(["playlist": ["id": l.id, "name": l.name, "owner": l.owner, "entry": l.files.compactMap { all[id($0)] }]])
        case "getSong":
            guard let s = songs().first(where: { $0["id"] as? String == p["id"] }) else { return failure(70, "not found") }
            return json(["song": s])
        case "stream":
            guard let f = file(p["id"]), let data = try? Data(contentsOf: root.appending(path: f)) else { return failure(70, "not found") }
            guard _knowsRanges, let r = headers["range"]?.dropFirst(6).split(separator: "-").compactMap({ Int($0) }), r.count == 2 else { return Response(headers: ["Content-Type": "audio/x"], body: data) }
            guard r[0] < data.count else { return Response(status: 416) }
            return Response(status: 206, headers: ["Content-Type": "audio/x"], body: data[r[0]...min(r[1], data.count - 1)])
        case "getCoverArt":
            guard let id = p["id"], id.hasPrefix("al-"), let folder = folders().first(where: { Self.album($0) == id.dropFirst(3) }) else { return failure(70, "not found") }
            guard let data = try? Data(contentsOf: root.appending(path: folder + "/cover.jpg")) else { return Response(headers: ["Content-Type": "image/webp"], body: Data("RIFFstand-in".utf8)) }
            let tag = "\"" + SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined() + "\""
            if headers["if-none-match"] == tag { return Response(status: 304, headers: ["ETag": tag]) }
            return Response(headers: ["Content-Type": "image/png", "ETag": tag], body: data)
        case "scrobble":
            guard file(p["id"]) != nil else { return failure(70, "not found") }
            plays[p["id"]!, default: []].append(Int64(p["time"] ?? "0")!)
            if _lostAnswers > 0 { _lostAnswers -= 1; return nil }
            return json([:])
        case "setRating":
            guard file(p["id"]) != nil else { return failure(70, "not found") }
            ratings[p["id"]!] = Int(p["rating"] ?? "0")!
            return json([:])
        default: return Response(status: 404, body: Data("<html>".utf8))
        }
    }

    // MARK: The library

    private static func album(_ folder: String) -> String { "a" + Insecure.MD5.hash(data: Data(folder.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined() }
    private func files() -> [String] {
        let all = FileManager.default.enumerator(atPath: root.path)?.compactMap { $0 as? String } ?? []
        return all.map { $0.precomposedStringWithCanonicalMapping }.filter { ["flac", "mp3", "opus", "m4a"].contains(($0 as NSString).pathExtension) }.sorted()
    }
    private func folders() -> Set<String> { Set(files().map { ($0 as NSString).deletingLastPathComponent }) }

    private func songs() -> [[String: Any]] {
        files().map { f in
            let folder = (f as NSString).deletingLastPathComponent, id = id(f)
            // "Artist/Album (2001)/01 - Title.flac" is "Artist/Album/01 - Title.flac" there.
            let path = f.replacing(#/ \(\d{4}\)//#, with: "/")
            let attributes = (try? FileManager.default.attributesOfItem(atPath: root.appending(path: f).path)) ?? [:]
            var s: [String: Any] = ["id": id, "title": ((f as NSString).lastPathComponent as NSString).deletingPathExtension, "albumId": Self.album(folder), "path": path, "size": attributes[.size] as? Int ?? 0,
                                    "suffix": (f as NSString).pathExtension, "created": "\((attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)", "coverArt": "al-" + Self.album(folder)]
            if let n = plays[id]?.count { s["playCount"] = n }
            if let r = ratings[id] { s["userRating"] = r }
            if let i = _starred.firstIndex(of: f) { s["starred"] = String(format: "2030-01-01T00:%02d:00Z", i) }
            return s
        }
    }
}
