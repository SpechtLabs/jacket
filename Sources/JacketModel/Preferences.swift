import Foundation

/// Settings and small decisions that outlive the app.
public final class Preferences {
    private let store: UserDefaults?
    private var memory: [String: Any] = [:]

    let signIns: any SignInStore

    public init(_ store: UserDefaults = .standard, signIns: any SignInStore = KeychainSignIns()) { self.store = store; self.signIns = signIns }
    /// Forgotten when the app ends, for the demo and for tests.
    public init(inMemory: Void) { store = nil; signIns = MemorySignIns() }

    private func get<T>(_ key: String) -> T? { (store?.object(forKey: key) ?? memory[key]) as? T }
    private func set(_ value: Any?, _ key: String) { if let store { store.set(value, forKey: key) } else { memory[key] = value } }

    var libraryPath: String? { get { get("libraryPath") } set { set(newValue, "libraryPath") } }
    var libraryBookmark: Data? { get { get("libraryBookmark") } set { set(newValue, "libraryBookmark") } }
    /// The address of the server. Set while the music comes from there and not from the folder.
    var serverAddress: URL? { get { get("serverAddress").flatMap { (s: String) in URL(string: s) } } set { set(newValue?.absoluteString, "serverAddress") } }
    var sendPlays: Bool { get { get("sendPlays") ?? false } set { set(newValue, "sendPlays") } }
    var aacBitRate: Int { get { get("aacBitRate") ?? 256 } set { set(newValue, "aacBitRate") } }
    var skipSmallerEditions: Bool { get { get("skipSmallerEditions") ?? true } set { set(newValue, "skipSmallerEditions") } }
    var ejectAfterSync: Bool { get { get("ejectAfterSync") ?? false } set { set(newValue, "ejectAfterSync") } }
    var syncOnConnect: Bool { get { get("syncOnConnect") ?? false } set { set(newValue, "syncOnConnect") } }
    var albumsAsGrid: Bool { get { get("albumsAsGrid") ?? true } set { set(newValue, "albumsAsGrid") } }
    var notify: Bool { get { get("notify") ?? true } set { set(newValue, "notify") } }
    var hasSeenWelcome: Bool { get { get("hasSeenWelcome") ?? false } set { set(newValue, "hasSeenWelcome") } }
    /// What the person said about iPods with music from elsewhere, by id: true to use them, false to leave them alone.
    var podDecisions: [String: Bool] { get { get("podDecisions") ?? [:] } set { set(newValue, "podDecisions") } }

    /// iPods, by id, for which the person said that the Finder doesn't sync them.
    var finderChecked: [String] { get { get("finderChecked") ?? [] } set { set(newValue, "finderChecked") } }
    /// iPods, by id, for which the person agreed to try jacket although it was never tried on their model.
    var experimentalAccepted: [String] { get { get("experimentalAccepted") ?? [] } set { set(newValue, "experimentalAccepted") } }
    /// iPods that jacket made the database for.
    var setUpHere: [String] { get { get("setUpHere") ?? [] } set { set(newValue, "setUpHere") } }
    /// iPods for which the advice to start with one album was dismissed.
    var smallStartDismissed: [String] { get { get("smallStartDismissed") ?? [] } set { set(newValue, "smallStartDismissed") } }

    /// The case colours people picked for their iPods, by id: "blue" or "blue 2015".
    var podFinishes: [String: String] { get { get("podFinishes") ?? [:] } set { set(newValue, "podFinishes") } }

    /// The library folder. Follows it if it was moved. `mounting` may connect to a server and take a while, so call it off the main thread.
    nonisolated static func resolve(path: String?, bookmark: Data?, mounting: Bool) -> URL? {
        if let path, FileManager.default.fileExists(atPath: path) { return URL(filePath: path, directoryHint: .isDirectory) }
        var isStale = false
        if let bookmark, let url = try? URL(resolvingBookmarkData: bookmark, options: mounting ? [] : [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &isStale),
           FileManager.default.fileExists(atPath: url.path) { return url }
        return path.map { URL(filePath: $0, directoryHint: .isDirectory) }
    }
}
