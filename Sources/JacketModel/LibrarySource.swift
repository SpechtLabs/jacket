import Foundation
import Library
import Navidrome
import Observation
import PodDB
import PodSync
import Security

/// Where the music comes from.
public enum LibrarySource: Sendable, Equatable {
    case folder(URL)
    case navidrome(NavidromeAccount)
    public var root: URL { switch self { case .folder(let u): u; case .navidrome(let a): a.address } }
}

/// Keeps what jacket needs to sign in to a server.
public protocol SignInStore: Sendable {
    func read(_ address: URL) -> NavidromeSignIn?
    func write(_ signIn: NavidromeSignIn, _ address: URL) throws
}

/// The person's keychain. A password is never in there, only the token made from it.
public struct KeychainSignIns: SignInStore {
    static let service = "de.specht-labs.jacket"
    public init() {}
    private func query(_ address: URL) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrAccount: address.absoluteString] }

    public func read(_ address: URL) -> NavidromeSignIn? {
        var out: CFTypeRef?
        let q = query(address).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(NavidromeSignIn.self, from: data)
    }

    public func write(_ signIn: NavidromeSignIn, _ address: URL) throws {
        let q = query(address)
        if signIn == .none { SecItemDelete(q as CFDictionary); return }
        let data = try JSONEncoder().encode(signIn)
        var status = SecItemUpdate(q as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(q.merging([kSecValueData: data, kSecAttrLabel: "jacket: \(address.host() ?? "Navidrome")"]) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}

/// Forgotten when the app ends, for the demo and for tests.
public final class MemorySignIns: SignInStore, @unchecked Sendable {
    private let lock = NSLock()
    private var all: [URL: NavidromeSignIn] = [:]
    public init() {}
    public func read(_ address: URL) -> NavidromeSignIn? { lock.withLock { all[address] } }
    public func write(_ signIn: NavidromeSignIn, _ address: URL) { lock.withLock { all[address] = signIn } }
}

/// The sheet that connects jacket to a Navidrome server. It asks for the address alone, and for a sign-in only if the server
/// wants one.
@MainActor @Observable public final class ServerConnection {
    public enum Way: Sendable, Hashable, CaseIterable { case password, apiKey }
    public var address = "" { didSet { if address != oldValue { needsSignIn = false; problem = nil } } }
    public var way = Way.password { didSet { problem = nil } }
    public var user = ""
    public var password = ""
    public var apiKey = ""
    public internal(set) var needsSignIn = false
    public internal(set) var isWorking = false
    public internal(set) var problem: String?
    @ObservationIgnored private weak var model: AppModel?

    init(_ model: AppModel) {
        self.model = model
        address = model.serverAddress?.absoluteString ?? ""
        // didSet doesn't run in here.
        needsSignIn = model.serverAddress != nil && [.signInNeeded, .signInWrong].contains(model.serverProblem)
    }

    public var canConnect: Bool {
        !isWorking && !address.trimmingCharacters(in: .whitespaces).isEmpty && (!needsSignIn || (way == .password ? !user.isEmpty && !password.isEmpty : !apiKey.isEmpty))
    }
    /// The sign-in would travel readable for others in the network.
    public var isOpenToOthers: Bool { needsSignIn && address.lowercased().hasPrefix("http://") }

    /// Returns whether jacket is connected now.
    public func connect() async -> Bool {
        guard canConnect, let model else { return false }
        isWorking = true; problem = nil
        defer { isWorking = false }
        let signIn: NavidromeSignIn = !needsSignIn ? .none : way == .password ? .password(user: user, password) : .apiKey(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
        do {
            let account = try await model.reach(address, signIn)
            guard !model.isSyncing else { problem = "A sync has just started. Connect when it's done."; return false }
            try model.use(account)
            password = ""; apiKey = ""
            return true
        } catch NavidromeError.signInNeeded where !needsSignIn {
            // Found; now it's known which address answers.
            if let found = await model.found(address) { address = found.absoluteString }
            needsSignIn = true
        } catch { problem = Wording.server(error) }
        return false
    }
}

extension AppModel {
    /// For the sheet that connects to a server.
    public func connection() -> ServerConnection { ServerConnection(self) }

    /// "music.example.org", or the folder's path.
    public var libraryPlace: String { serverAddress.map(Wording.place) ?? libraryFolder?.path ?? "" }
    public var usesServer: Bool { serverAddress != nil }
    /// The page about an album in Navidrome.
    public func page(of album: Album) -> URL? {
        guard let serverAddress, let id = album.tracks.lazy.compactMap(\.albumID).first else { return nil }
        return NavidromeAccount(address: serverAddress).page(ofAlbum: id)
    }
}
