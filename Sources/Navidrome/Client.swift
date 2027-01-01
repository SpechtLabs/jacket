import CryptoKit
import Foundation

/// How jacket says who it is.
public enum NavidromeSignIn: Sendable, Hashable, Codable {
    /// The server knows by itself, for example from a proxy in front of it.
    case none
    /// A token made from the password. The password itself is never kept.
    case token(user: String, salt: String, token: String)
    case apiKey(String)

    public static func password(user: String, _ password: String) -> NavidromeSignIn {
        let salt = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        return .token(user: user, salt: salt, token: Insecure.MD5.hash(data: Data((password + salt).utf8)).map { String(format: "%02x", $0) }.joined())
    }

    var parameters: [(String, String)] {
        switch self {
        case .none: []
        case .token(let user, let salt, let token): [("u", user), ("s", salt), ("t", token)]
        case .apiKey(let key): [("apiKey", key)]
        }
    }
}

public struct NavidromeAccount: Sendable, Hashable, Codable {
    public var address: URL, signIn: NavidromeSignIn
    public init(address: URL, signIn: NavidromeSignIn = .none) { self.address = address; self.signIn = signIn }

    /// Makes an address of what somebody typed: "music.example.org", "http://nas:4533/", "https://example.org/navidrome/app/#/".
    /// Without a scheme, the first one is https and the second http.
    public static func addresses(from text: String) -> [URL] {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = t.range(of: "/app/") ?? t.range(of: "/#") ?? t.range(of: "?") { t = String(t[..<r.lowerBound]) }
        if t.hasSuffix("/app") { t.removeLast(4) }
        while t.hasSuffix("/") { t.removeLast() }
        let all = t.contains("://") ? [t] : ["https://" + t, "http://" + t]
        return all.compactMap(URL.init(string:)).filter { ["http", "https"].contains($0.scheme?.lowercased()) && !($0.host() ?? "").isEmpty && $0.user() == nil }
    }
}

public enum NavidromeError: Error, Equatable, Sendable {
    /// No answer; the text says why.
    case unreachable(String)
    case signInNeeded, signInWrong
    /// Something answered, but not a Navidrome server.
    case notNavidrome(String)
    /// The account may not do this.
    case notAllowed
    case notFound
    case refused(String)
    /// The server is reading its own library right now, or it changed while jacket read the list.
    case busy
    case cancelled
}

/// Talks to a Navidrome server through its Subsonic interface. Calls block; use it off the main thread.
public final class NavidromeClient: Sendable {
    public let account: NavidromeAccount
    private let session: URLSession
    private let patience: Double

    public init(_ account: NavidromeAccount, patience: Double = 30) {
        self.account = account; self.patience = patience
        let c = URLSessionConfiguration.ephemeral
        c.httpMaximumConnectionsPerHost = 16
        c.timeoutIntervalForRequest = patience
        c.httpCookieStorage = nil; c.urlCache = nil; c.requestCachePolicy = .reloadIgnoringLocalCacheData
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        c.httpAdditionalHeaders = ["User-Agent": "jacket" + (version.map { "/" + $0 } ?? "")]
        session = URLSession(configuration: c)
    }
    deinit { session.finishTasksAndInvalidate() }

    // MARK: Requests

    /// Everything goes into the body: addresses end up in logs, and the sign-in is part of the request.
    private func request(_ call: String, _ parameters: [(String, String)], range: Range<Int>? = nil, unless tag: String? = nil) -> URLRequest {
        var r = URLRequest(url: account.address.appending(path: "rest/\(call)"))
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        if let range { r.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range") }
        if let tag { r.setValue(tag, forHTTPHeaderField: "If-None-Match") }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        func encode(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
        let all = parameters + account.signIn.parameters + [("v", "1.16.1"), ("c", "jacket"), ("f", "json")]
        r.httpBody = Data(all.map { encode($0.0) + "=" + encode($0.1) }.joined(separator: "&").utf8)
        return r
    }

    private final class Box: @unchecked Sendable { var result: Result<(Data, HTTPURLResponse), any Error> = .failure(NavidromeError.cancelled); let done = DispatchSemaphore(value: 0) }

    private func once(_ r: URLRequest, isCancelled: () -> Bool) throws -> (Data, HTTPURLResponse) {
        let box = Box()
        let task = session.dataTask(with: r) { data, response, error in
            if let response = response as? HTTPURLResponse, let data, error == nil { box.result = .success((data, response)) } else { box.result = .failure(error ?? URLError(.badServerResponse)) }
            box.done.signal()
        }
        task.resume()
        while box.done.wait(timeout: .now() + 0.25) == .timedOut { if isCancelled() { task.cancel(); throw NavidromeError.cancelled } }
        return try box.result.get()
    }

    /// Tries again after a hiccup, but only what can safely happen twice.
    private func send(_ r: URLRequest, tries: Int = 3, isCancelled: () -> Bool = { false }) throws -> (Data, HTTPURLResponse) {
        var last = NavidromeError.unreachable("")
        for n in 0..<tries {
            if n > 0 { Thread.sleep(forTimeInterval: 0.5 * Double(n)) }
            do {
                let (data, response) = try once(r, isCancelled: isCancelled)
                switch response.statusCode {
                case 200..<300, 304, 412: return (data, response)
                case 401: throw NavidromeError.signInNeeded
                case 403: throw NavidromeError.notAllowed
                case 404: throw NavidromeError.notNavidrome("404")
                case 500...: last = .unreachable("HTTP \(response.statusCode)")
                default: throw NavidromeError.notNavidrome("HTTP \(response.statusCode)")
                }
            } catch let e as URLError { last = .unreachable(e.localizedDescription) }
        }
        throw last
    }

    @discardableResult func call(_ name: String, _ parameters: [(String, String)] = [], tries: Int = 3) throws -> Answer {
        let (data, _) = try send(request(name, parameters), tries: tries)
        return try Self.answer(data)
    }

    static func answer(_ data: Data) throws -> Answer {
        let answer: Answer
        do { answer = try JSONDecoder().decode(Envelope.self, from: data).response } catch { throw NavidromeError.notNavidrome(data.starts(with: Data("<".utf8)) ? "a web page" : "something else") }
        guard answer.status != "ok" else { return answer }
        switch answer.error?.code ?? 0 {
        case 10, 42, 43: throw NavidromeError.signInNeeded
        case 40, 41, 44: throw NavidromeError.signInWrong
        case 50: throw NavidromeError.notAllowed
        case 70: throw NavidromeError.notFound
        default: throw NavidromeError.refused(answer.error?.message ?? "")
        }
    }

    /// Bytes of an original file. `stream` with the format "raw" never converts, whatever the server is set to.
    func part(of song: String, _ range: Range<Int>) throws -> [UInt8] {
        let (data, response) = try send(request("stream", [("id", song), ("format", "raw")], range: range))
        // An error comes with status 200 and an explanation.
        if response.mimeType == "application/json" { _ = try Self.answer(data) }
        if response.statusCode == 206 { return [UInt8](data) }
        // A server or a proxy that doesn't know ranges sends everything.
        return range.lowerBound < data.count ? [UInt8](data[range.lowerBound..<min(range.upperBound, data.count)]) : []
    }

    func original(of song: String, to file: URL, isCancelled: @escaping @Sendable () -> Bool) throws {
        final class Result: @unchecked Sendable { var error: (any Error)?, response: HTTPURLResponse?; let done = DispatchSemaphore(value: 0) }
        var last = NavidromeError.unreachable("")
        for n in 0..<3 {
            if n > 0 { Thread.sleep(forTimeInterval: Double(n)) }
            if isCancelled() { throw NavidromeError.cancelled }
            let result = Result()
            let task = session.downloadTask(with: request("stream", [("id", song), ("format", "raw")])) { temporary, response, error in
                result.error = error; result.response = response as? HTTPURLResponse
                if let temporary, error == nil {
                    do { try? FileManager.default.removeItem(at: file); try FileManager.default.moveItem(at: temporary, to: file) } catch { result.error = error }
                }
                result.done.signal()
            }
            task.resume()
            while result.done.wait(timeout: .now() + 0.25) == .timedOut { if isCancelled() { task.cancel(); result.done.wait(); throw NavidromeError.cancelled } }
            if let e = result.error as? URLError { last = .unreachable(e.localizedDescription); continue }
            if let e = result.error { throw e }
            let status = result.response?.statusCode ?? 0
            if status >= 500 { last = .unreachable("HTTP \(status)"); continue }
            if result.response?.mimeType == "application/json" { _ = try Self.answer(Data(contentsOf: file)) }
            guard status == 200 else { throw status == 401 ? NavidromeError.signInNeeded : .notAllowed }
            return
        }
        throw last
    }

    enum Cover { case picture(Data, tag: String?), unchanged, none }

    /// The original picture, or word that it's still the one with this tag.
    func cover(_ id: String, unless tag: String? = nil) throws -> Cover {
        let (data, response) = try send(request("getCoverArt", [("id", id)], unless: tag))
        if tag != nil, response.statusCode != 200 { return .unchanged }
        if response.mimeType == "application/json" { do { _ = try Self.answer(data) } catch NavidromeError.notFound { return .none } }
        let now = response.value(forHTTPHeaderField: "ETag")
        // Navidrome's stand-in for albums without a cover. Real covers have a tag.
        if now == nil, response.mimeType == "image/webp" || data.isEmpty { return .none }
        return .picture(data, tag: now)
    }

    // MARK: Connecting

    /// Finds out whether this is a Navidrome server that lets us in.
    public func check() throws -> String {
        let a = try call("ping", tries: 1)
        guard a.type?.lowercased() == "navidrome" else { throw NavidromeError.notNavidrome(a.type ?? "something else") }
        return a.serverVersion?.split(separator: " ").first.map(String.init) ?? ""
    }

    /// Who the server takes us for. With a proxy or an API key only the server knows. `getUsers` lists just oneself there, while
    /// `getUser` refuses unless the name is right already.
    func accountName() throws -> String {
        guard let all = try call("getUsers").users?.user, all.count == 1, let name = all[0].username, !name.isEmpty else { throw NavidromeError.refused("It didn't say whose account this is.") }
        return name
    }

    /// The server behind what somebody typed, and whether it wants a sign-in. Without a scheme, http has its turn only if https
    /// doesn't answer at all.
    public static func find(_ text: String) throws -> (address: URL, needsSignIn: Bool) {
        let all = NavidromeAccount.addresses(from: text)
        guard !all.isEmpty else { throw NavidromeError.unreachable("That's not an address.") }
        var first: NavidromeError?
        for url in all {
            do { return try probe(url) } catch let e as NavidromeError {
                guard case .unreachable = e else { throw e }
                first = first ?? e
            }
        }
        throw first!
    }

    private static func probe(_ url: URL, isRedirected: Bool = false) throws -> (URL, Bool) {
        let client = NavidromeClient(NavidromeAccount(address: url), patience: 10)
        let (data, response) = try client.send(client.request("ping", []), tries: 1)
        // On the way to another address the body gets lost, and with it the sign-in. So jacket goes there itself.
        if !isRedirected, let end = response.url?.absoluteString.components(separatedBy: "?")[0], end.hasSuffix("/rest/ping"), let other = URL(string: String(end.dropLast(10))), other != url { return try probe(other, isRedirected: true) }
        do {
            let a = try answer(data)
            guard a.type?.lowercased() == "navidrome" else { throw NavidromeError.notNavidrome(a.type ?? "something else") }
            return (url, false)
        } catch NavidromeError.signInNeeded { return (url, true) }
    }

    /// Finds the server without the sign-in first, so that it only ever goes to a server that asked for it.
    public static func connect(to text: String, signIn: NavidromeSignIn) throws -> NavidromeAccount {
        let (address, needsSignIn) = try find(text), account = NavidromeAccount(address: address, signIn: signIn)
        if signIn == .none, needsSignIn { throw NavidromeError.signInNeeded }
        if signIn != .none { _ = try NavidromeClient(account, patience: 10).check() }
        return account
    }
}

// MARK: Answers

struct Envelope: Decodable { let response: Answer; enum CodingKeys: String, CodingKey { case response = "subsonic-response" } }

struct Answer: Decodable {
    struct Failure: Decodable { let code: Int?, message: String? }
    struct Songs: Decodable { let song: [Song]? }
    struct Lists: Decodable { let playlist: [List]? }
    struct Scan: Decodable { let scanning: Bool, count: Int?, lastScan: String? }
    struct User: Decodable { let username: String? }
    struct Users: Decodable { let user: [User]? }
    let status: String, type: String?, serverVersion: String?, error: Failure?
    let searchResult3: Songs?, starred2: Songs?, playlists: Lists?, playlist: List?, scanStatus: Scan?, users: Users?, song: Song?
}

struct List: Decodable { let id: String, name: String, owner: String?, `public`: Bool?, songCount: Int?, entry: [Song]? }

struct Song: Codable, Hashable {
    struct Name: Codable, Hashable { let name: String? }
    let id: String, title: String?, album: String?, artist: String?, albumId: String?, track: Int?, discNumber: Int?, year: Int?, genre: String?
    let size: Int?, suffix: String?, path: String?, coverArt: String?, duration: Int?, bitRate: Int?, samplingRate: Int?, bitDepth: Int?
    let musicBrainzId: String?, sortName: String?, displayArtist: String?, displayAlbumArtist: String?, displayComposer: String?, comment: String?, created: String?
    let albumArtists: [Name]?, genres: [Name]?
    var playCount: Int?, starred: String?, userRating: Int?

    /// Changes when the file does, as far as the server tells, and not when somebody plays or likes the song.
    func version(hasAlbumCover: Bool) -> String {
        var s = self
        s.playCount = nil; s.starred = nil; s.userRating = nil
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return SHA256.hash(data: ((try? e.encode(s)) ?? Data()) + Data((hasAlbumCover ? "album" : "own").utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}
