import Convert
import Foundation
import Library
import Navidrome
import Observation
import PodDB
import PodDevice
import PodDiagnostics
import PodSync

public enum Screen: Sendable, Hashable, CaseIterable { case pod, selection, changes, pastSyncs, diagnostics, artists, albums, singles, playlists }

public enum LibraryState: Sendable, Equatable {
    /// No library chosen yet.
    case unset
    case scanning(done: Int, total: Int)
    case ready
    /// There's no audio in it.
    case empty
    case unreachable(String)
}

/// Everything the window shows, and what its buttons do.
@MainActor @Observable public final class AppModel {
    @ObservationIgnored let backend: any Backend
    @ObservationIgnored let preferences: Preferences
    /// Where jacket keeps its own files.
    @ObservationIgnored public let home: URL
    @ObservationIgnored private let states: PodStateStore
    /// Called when a sync is over, for the notification and the announcement.
    @ObservationIgnored public var onSyncEnd: (@MainActor (PastSync) -> Void)?
    /// Called when the app may quit after the person chose to finish the track first.
    @ObservationIgnored public var onReadyToQuit: (@MainActor () -> Void)?

    public var screen = Screen.pod { didSet { if screen != oldValue, !isLibraryScreen { search = "" } } }
    public var search = "" { didSet { if search != oldValue { rebuildRows() } } }
    public var showsOnlyTicked = false { didSet { if showsOnlyTicked != oldValue { rebuildRows() } } }
    /// Hides what the next sync doesn't touch.
    public var showsOnlyChanges = false { didSet { if showsOnlyChanges != oldValue { rebuildRows() } } }
    /// Rows picked in the table.
    public var selectedRows: Set<String> = []
    public var alert: AppAlert?

    public private(set) var libraryState = LibraryState.unset
    /// The folder with the music, unless it comes from a server.
    public private(set) var libraryFolder: URL?
    /// The Navidrome server with the music, unless it comes from a folder.
    public private(set) var serverAddress: URL?
    /// Why the server's library isn't there.
    public private(set) var serverProblem: NavidromeError?
    /// Plays and ratings that the server hasn't taken yet, and why.
    public private(set) var unsent: (counts: PlayCountSummary, problem: NavidromeError?)?
    public private(set) var library: Library?
    public private(set) var catalog = Catalog()
    public private(set) var ticks = Ticks()
    public private(set) var device = Device.none
    /// The connected iPod's content, or the last known one's.
    public private(set) var podState: PodState?
    public private(set) var plan: SyncPlan?
    public private(set) var rows: [SelectionRow] = []
    public private(set) var changeRows: [ChangeRow] = []
    public private(set) var capacity: CapacityModel?
    public private(set) var running: RunningSync?
    /// Stays between two tracks, so that the picture doesn't flicker.
    public private(set) var currentTrack: CurrentTrack?
    /// An iPod is on the cable and its disk is on the way.
    public private(set) var isMounting = false
    /// Rows of the running sync; the plan changes when it's over.
    public private(set) var runningRows: [ChangeRow] = []
    public private(set) var runningPlaylists: [PlannedPlaylist] = []
    public private(set) var pastSyncs: [PastSync] = []
    /// The sync that just ended, until something changes.
    public private(set) var latest: PastSync?
    public private(set) var showsWelcome = false
    public private(set) var isEjecting = false
    /// How the iPod itself is doing.
    public let diagnostics: Diagnostics

    /// Ticked in the list.
    private var ticked: Set<String> = []
    /// Songs of ticked playlists, by path, with the name of the first playlist that has them.
    private var listed: [String: String] = [:]
    /// All that goes on the iPod.
    private var wanted: Set<String> = []
    /// Where the library has some audio, by its id.
    private var places: [String: String] = [:]
    @ObservationIgnored private var account: NavidromeAccount?
    /// The choices in the library that another one takes the place of, by audio. Nil where two copies disagree.
    @ObservationIgnored private var choicesBefore: [String: Bool?]?
    /// Counts the changes between folder and server, so that nothing from one of them is undone in the other.
    @ObservationIgnored private var sourceNumber = 0
    @ObservationIgnored private var isReporting = false
    private var startFresh = false
    /// Counts changes to the answers kept in the preferences, which aren't observed.
    private var answers = 0
    private var ejected: ConnectedPod?
    private var ejectedID: String? { ejected?.id }
    /// On the cable, but without a disk so far.
    private var attached: AttachedPod?
    private var ejectProblem: (title: String, text: String)?
    private var syncProblem: String?
    private var podProblem: String?
    private var isBusy = false
    private var automatic = AutomaticSync.off
    /// The first thing the monitor reports is what's there already. Only an iPod that's plugged in later starts a sync by itself.
    @ObservationIgnored private var knowsDevices = false
    @ObservationIgnored private var control: SyncControl?
    @ObservationIgnored private var deviceTask: Task<Void, Never>?
    @ObservationIgnored private var lateDevice: Task<Void, Never>?
    @ObservationIgnored private var scanNumber = 0
    @ObservationIgnored private var wantsToQuit = false
    /// How long a disk may take to appear after the iPod shows up on the cable.
    @ObservationIgnored var mountPatience = Duration.seconds(10)

    public init(backend: any Backend, preferences: Preferences, home: URL) {
        self.backend = backend; self.preferences = preferences; self.home = home
        diagnostics = Diagnostics(backend: backend, store: ReadingStore(folder: home.appending(path: "Diagnostics", directoryHint: .isDirectory)))
        states = PodStateStore(folder: home.appending(path: "iPods", directoryHint: .isDirectory))
        serverAddress = preferences.serverAddress
        if let data = try? Data(contentsOf: ticksFile), let t = try? JSONDecoder().decode(Ticks.self, from: data) { ticks = t }
        if let data = try? Data(contentsOf: historyFile), let h = try? JSONDecoder().decode([PastSync].self, from: data) { pastSyncs = h }
        podState = states.all().first
        diagnostics.onFacts = { [weak self] facts in
            guard let self else { return }
            models.remember(facts)
            knownModels = models.all
        }
        knownModels = models.all
    }
    private var models: ModelStore { ModelStore(home: home) }
    /// What a diagnosis found out about iPods that have no order number on file, by GUID.
    private var knownModels: [String: PodModel] = [:]

    public static var standardHome: URL { URL.applicationSupportDirectory.appending(path: "jacket", directoryHint: .isDirectory) }
    private var ticksFile: URL { home.appending(path: usesServer ? "ticks-navidrome.json" : "ticks.json") }
    private var historyFile: URL { home.appending(path: "history.json") }
    public var isDemo: Bool { backend.isDemo }
    var demoBackend: DemoBackend? { backend as? DemoBackend }

    private func save(_ value: some Encodable, to file: URL) {
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try? JSONEncoder().encode(value).write(to: file, options: .atomic)
    }

    // MARK: Starting

    /// Watches for iPods and opens the library. Call once.
    public func start() {
        guard deviceTask == nil else { return }
        let stream = backend.devices()
        deviceTask = Task { [weak self] in for await d in stream { self?.received(d) } }
        if serverAddress != nil { openLibrary(mounting: false) } else if let path = preferences.libraryPath {
            libraryFolder = URL(filePath: path, directoryHint: .isDirectory)
            // Without a rescan the folder is still listed once: the list of files is needed, and unchanged files come from the cache.
            openLibrary(mounting: false)
        }
    }

    // MARK: Library

    public func chooseLibrary(_ url: URL) {
        guard !isSyncing else { return }
        if usesServer { leaveLibrary() }
        preferences.serverAddress = nil
        serverAddress = nil; serverProblem = nil; account = nil; unsent = nil
        loadTicks()
        preferences.libraryPath = url.path
        preferences.libraryBookmark = try? url.bookmarkData()
        libraryFolder = url
        openLibrary(mounting: false)
    }

    /// Reads the library from a server from now on.
    func use(_ account: NavidromeAccount) throws {
        guard !isSyncing else { return }
        try preferences.signIns.write(account.signIn, account.address)
        if !usesServer { leaveLibrary() }
        preferences.serverAddress = account.address
        serverAddress = account.address; self.account = account; libraryFolder = nil; serverProblem = nil
        loadTicks()
        openLibrary(mounting: false)
    }
    func reach(_ address: String, _ signIn: NavidromeSignIn) async throws -> NavidromeAccount { try await backend.connect(to: address, signIn: signIn) }
    func found(_ address: String) async -> URL? { await backend.find(address) }

    /// Before the music comes from somewhere else: keeps in mind what was ticked. Paths differ from library to library, audio doesn't.
    private func leaveLibrary() {
        sourceNumber += 1
        if let library, libraryState != .empty {
            choicesBefore = Dictionary(library.tracks.map { ($0.audioID, ticked.contains($0.path)) }, uniquingKeysWith: { a, b in a == b ? a : nil })
        }
        library = nil; catalog = Catalog(); selectedRows = []; latest = nil; automatic = .off
        // A folder has no playlists, and no page for them.
        if screen == .playlists { show(.selection) }
        refresh()
    }
    private func loadTicks() { ticks = (try? Data(contentsOf: ticksFile)).flatMap { try? JSONDecoder().decode(Ticks.self, from: $0) } ?? Ticks() }

    public var hasLibrary: Bool { libraryFolder != nil || serverAddress != nil }
    public func rescan() { if !isSyncing, hasLibrary { openLibrary(mounting: true) } }

    private func openLibrary(mounting: Bool) {
        scanNumber += 1
        let number = scanNumber, path = preferences.libraryPath, bookmark = preferences.libraryBookmark, backend = backend, isFirst = library == nil
        let server = serverAddress, known = account, signIns = preferences.signIns
        if isFirst { libraryState = .scanning(done: 0, total: 0) }
        Task { [weak self] in
            var source: LibrarySource?
            if let server {
                // The keychain may ask the person first.
                if let known { source = .navidrome(known) } else { source = .navidrome(NavidromeAccount(address: server, signIn: await Task.detached { signIns.read(server) }.value ?? .none)) }
            } else if let root = backend.isDemo ? path.map({ URL(filePath: $0, directoryHint: .isDirectory) })
                : await Task.detached(operation: { Preferences.resolve(path: path, bookmark: bookmark, mounting: mounting) }).value { source = .folder(root) }
            guard let source else { return }
            do {
                let found = try await backend.scan(source) { done, total in
                    guard done % 25 == 0 || done == total else { return }
                    Task { @MainActor in
                        guard let self, number == self.scanNumber, case .scanning(let before, _) = self.libraryState, done >= before else { return }
                        self.libraryState = .scanning(done: done, total: total)
                    }
                }
                guard let self, number == scanNumber, !isSyncing else { return }
                if case .navidrome(let a) = source { account = a }
                opened(found)
            } catch {
                guard let self, number == scanNumber else { return }
                serverProblem = server == nil ? nil : error as? NavidromeError ?? .unreachable("")
                libraryState = .unreachable(Library.place(source.root))
                automatic = .off
                refresh()
            }
        }
    }

    private func opened(_ found: Library) {
        library = found
        serverProblem = nil
        if !usesServer { libraryFolder = found.root; preferences.libraryPath = found.root.path }
        guard !found.tracks.isEmpty else { libraryState = .empty; catalog = Catalog(); automatic = .off; refresh(); return }
        catalog = Catalog(found)
        places = Dictionary(found.tracks.map { ($0.audioID, $0.path) }, uniquingKeysWith: { a, _ in a })
        if let choices = choicesBefore {
            ticks.carry(choices.compactMapValues { $0 }, into: catalog, skippingSmallerEditions: skipsSmallerEditions)
            choicesBefore = nil
        } else if usesServer, ticks.known.isEmpty, let ours = podState?.jacketTracks, !ours.isEmpty { ticks.keepHome(allBut: Set(ours.compactMap { $0.record?.audioID }), in: catalog) }
        ticks.learn(catalog)
        save(ticks, to: ticksFile)
        if !preferences.hasSeenWelcome { showsWelcome = true; preferences.hasSeenWelcome = true }
        libraryState = .ready
        refresh()
        syncByItself()
        reportPlays()
    }

    public var isLibraryScreen: Bool { screen != .changes && screen != .pastSyncs && screen != .pod && screen != .diagnostics }
    var filter: LibraryFilter { switch screen { case .albums: .albums; case .singles: .singles; case .playlists: .playlists; default: .artists } }

    // MARK: Ticks

    public var canChangeTicks: Bool { !isSyncing }
    public static let lockedHelp = "You can change the selection when the sync is done."

    /// Ticks or unticks rows. `name` goes into the Undo menu.
    public func setTick(_ paths: [String], _ on: Bool, name: String, undo: UndoManager?) {
        guard canChangeTicks, !paths.isEmpty else { return }
        apply(ticks: { var t = ticks; t.set(paths, on); return t }(), name: "\(on ? "Tick" : "Untick") \(name)", undo: undo)
    }

    /// Ticks or unticks a row of any kind.
    public func setTick(_ row: SelectionRow, _ on: Bool, undo: UndoManager?) { setTicks([row], on, name: row.name, undo: undo) }

    private func setTicks(_ rows: [SelectionRow], _ on: Bool, name: String, undo: UndoManager?) {
        let paths = Set(rows.flatMap(\.paths)), lists = rows.compactMap(\.playlistID)
        guard canChangeTicks, !paths.isEmpty || !lists.isEmpty else { return }
        apply(ticks: { var t = ticks; t.set(paths, on); t.set(playlists: lists, on); return t }(), name: "\(on ? "Tick" : "Untick") \(name)", undo: undo)
    }

    private func apply(ticks new: Ticks, name: String, undo: UndoManager?) {
        guard canChangeTicks else { return }
        let old = ticks, source = sourceNumber
        undo?.registerUndo(withTarget: self) { model in MainActor.assumeIsolated { guard model.sourceNumber == source else { return }; model.apply(ticks: old, name: name, undo: undo) } }
        undo?.setActionName(name)
        ticks = new
        // Somebody is choosing music. The sync waits for them.
        automatic = .off
        save(ticks, to: ticksFile)
        latest = nil
        refresh()
    }

    public func toggle(_ ids: Set<String>, undo: UndoManager?) {
        let picked = Self.find(ids, in: rows).filter(\.canTick)
        guard !picked.isEmpty else { return }
        setTicks(picked, !picked.allSatisfy { $0.tick == .on }, name: picked.count == 1 ? picked[0].name : Wording.count(picked.count, "Row"), undo: undo)
    }

    public func setAll(_ on: Bool, undo: UndoManager?) { setTick(library?.tracks.map(\.path) ?? [], on, name: "Everything", undo: undo) }

    /// The list leaves nothing out: no search, no filter, and not just the albums or the singles.
    public var showsWholeLibrary: Bool { (screen == .selection || screen == .artists) && search.isEmpty && !showsOnlyTicked && !showsOnlyChanges }
    private var shownPaths: [String] { showsWholeLibrary ? library?.tracks.map(\.path) ?? [] : rows.flatMap(\.paths) }

    /// What the buttons above the list say and can do.
    public var selectionBar: SelectionBar {
        if screen == .playlists { return SelectionBar(on: rows.count { $0.tick == .on }, of: rows.count, isWhole: search.isEmpty && !showsOnlyTicked && !showsOnlyChanges, canChange: canChangeTicks, unit: "playlist") }
        let shown = shownPaths, on = shown.count { ticked.contains($0) }
        return SelectionBar(on: on, of: shown.count, isWhole: showsWholeLibrary, canChange: canChangeTicks)
    }
    /// Ticks or unticks what the list shows, and nothing that a search or a filter hides.
    public func setShown(_ on: Bool, undo: UndoManager?) {
        if screen == .playlists { setTicks(rows, on, name: "Playlists", undo: undo); return }
        setTick(shownPaths, on, name: showsWholeLibrary ? "Everything" : "Shown", undo: undo)
    }

    static func find(_ ids: Set<String>, in rows: [SelectionRow]) -> [SelectionRow] {
        rows.flatMap { ids.contains($0.id) ? [$0] : find(ids, in: $0.children) }
    }

    /// The first file at home below some rows, to show in Finder.
    public func firstPath(of ids: Set<String>) -> String? { Self.find(ids, in: rows).first.flatMap { $0.paths.first ?? $0.songPath } }
    /// Whether any of these rows has a box to tick.
    public static func canTick(_ ids: Set<String>, in model: AppModel) -> Bool { find(ids, in: model.rows).contains(where: \.canTick) }

    /// The album the inspector shows.
    public var inspected: Album? {
        guard selectedRows.count == 1, let row = Self.find(selectedRows, in: rows).first else { return nil }
        return row.albumID.flatMap(catalog.album)
    }
    public func isTicked(_ t: LibraryTrack) -> Bool { wanted.contains(t.path) }

    /// "On the iPod since 12 March", "Will be added", "Stays home".
    public func whereabouts(_ album: Album) -> String {
        let row = touched.changes(album.tracks)
        if row.contains(.add) || row.contains(.remove) { return row.count > 1 ? "Will change" : row == [.add] ? "Will be added" : "Will be removed" }
        let sources = Set(album.tracks.map(\.path)), audio = Set(album.tracks.map(\.audioID)), dates = podState?.jacketTracks.compactMap { $0.record }.filter { sources.contains($0.source) || audio.contains($0.audioID) }.map(\.added) ?? []
        guard let first = dates.min() else { return "Stays home" }
        return "On the iPod since " + first.formatted(Date.FormatStyle(locale: Wording.locale).day().month(.wide))
    }

    /// Takes a line out of the plan: what would be added stays home, what would be removed stays on.
    public func leaveOut(_ row: ChangeRow, undo: UndoManager?) {
        guard let paths = leaveOutPaths(row) else { return }
        setTick(paths, row.section == .remove, name: row.album, undo: undo)
    }
    public func canLeaveOut(_ row: ChangeRow) -> Bool { canChangeTicks && leaveOutPaths(row) != nil }
    /// The first file at home that a line is about.
    public func libraryPath(of row: ChangeRow) -> String? {
        row.changes.lazy.compactMap { c in switch c.kind { case .add(let t, _, _), .update(let t, _): t.path; case .remove: nil } }.first
    }
    private func leaveOutPaths(_ row: ChangeRow) -> [String]? {
        let paths = row.changes.compactMap { c -> String? in
            switch c.kind {
            // A replacement or an update can't be skipped without removing the track.
            case .add(let t, _, let old): old == nil && listed[t.path] == nil ? t.path : nil
            case .remove(let p): place(of: p)
            case .update: nil
            }
        }
        return paths.count == row.changes.count ? paths : nil
    }

    // MARK: Plan

    private var touched = TouchedTracks()
    /// Where the library has a track that's on the iPod.
    private func place(of p: PodTrack) -> String? { p.record.flatMap { places[$0.audioID] } }
    private func touched(by plan: SyncPlan?) -> TouchedTracks {
        guard let plan else { return TouchedTracks() }
        var t = TouchedTracks()
        for c in plan.additions { if case .add(let x, _, _) = c.kind { t.adding.insert(x.path) } }
        for c in plan.removals { if case .remove(let p) = c.kind, let s = place(of: p) { t.removing.insert(s) } }
        for c in plan.updates { if case .update(let x, _) = c.kind { t.updating.insert(x.path) } }
        return t
    }

    /// Works everything out again: ticked tracks, plan, rows and bar.
    private func refresh() {
        guard !isSyncing else { return }
        ticked = []
        let skip = skipsSmallerEditions
        for album in catalog.artists.flatMap(\.albums) { for t in album.tracks where ticks.isTicked(t, in: album, skippingSmallerEditions: skip) { ticked.insert(t.path) } }
        listed = [:]
        for p in library?.playlists ?? [] where ticks.isTicked(p) { for t in p.tracks where listed[t] == nil { listed[t] = p.name } }
        wanted = ticked.union(listed.keys)
        let isAllowed = !isLeftAlone && !isUnknown
        plan = isAllowed ? makePlan(startFresh: startFresh) : nil
        touched = touched(by: plan)
        changeRows = plan.map(ChangeRow.rows) ?? []
        capacity = podState.map { CapacityModel($0, plan: plan, isConnected: connectedPod != nil) }
        rebuildRows()
    }

    private func rebuildRows() {
        rows = RowBuilder(catalog: catalog, ticked: ticked, listed: listed, playlists: (library?.playlists ?? []).map { ($0, ticks.isTicked($0)) }, plannedPlaylists: plan?.playlists ?? [], touched: touched, aacBitRate: aacBitRate, search: search, onlyTicked: showsOnlyTicked, onlyChanges: showsOnlyChanges).rows(filter)
    }
    /// The table shows another part of the library after a click in the sidebar.
    public func show(_ s: Screen) { guard s != screen else { return }; screen = s; if isLibraryScreen { rebuildRows() }; diagnose() }

    /// What a sync would do to an iPod with someone else's music, to help decide. Never synced from.
    func proposal(erasing: Bool) -> SyncPlan? { makePlan(startFresh: erasing) }

    private func makePlan(startFresh: Bool) -> SyncPlan? {
        // Never plan against a library that isn't there: everything would look deleted.
        guard let library, libraryState == .ready, let podState else { return nil }
        var chosen: [Selection.Wanted] = [], leftOut: [String: Selection.LeftOut] = [:], leftOutAudio: [String: Selection.LeftOut] = [:]
        for album in catalog.artists.flatMap(\.albums) {
            let fullerStays = album.fuller.flatMap(catalog.album)?.tracks.allSatisfy { wanted.contains($0.path) } ?? false
            for t in album.tracks {
                if ticked.contains(t.path) { chosen.append(.init(t, cause: ticks.cause(t))) } else if let name = listed[t.path] { chosen.append(.init(t, cause: .inPlaylist(name))) } else {
                    leftOut[t.path] = fullerStays ? .smallerEdition(of: album.fullerTitle) : .unticked
                    leftOutAudio[t.audioID] = leftOut[t.path]
                }
            }
        }
        return SyncPlan(Selection(libraryRoot: library.root, wanted: chosen, leftOut: leftOut, leftOutAudio: leftOutAudio, aacBitRate: aacBitRate, playlists: library.playlists.filter(ticks.isTicked)), for: podState, startFresh: startFresh)
    }

    // MARK: Device

    private var isWithoutDisk: Bool { if case .withoutDisk = device { true } else { false } }
    public var connectedPod: ConnectedPod? { if case .pod(let p) = device { p } else { nil } }
    public var podName: String { connectedPod?.name ?? ejected?.name ?? podState?.name ?? "No iPod" }
    private var podID: String? { connectedPod?.id ?? ejected?.id ?? attached?.id ?? podState?.guid?.description }
    /// The next sync deletes the music from elsewhere. Can be taken back until it has.
    public var isErasing: Bool { startFresh && connectedPod != nil }
    /// Whether the person still has to say that the Finder doesn't sync this iPod.
    public var needsFinderCheck: Bool { _ = answers; return connectedPod.map { $0.finderMaySync && !preferences.finderChecked.contains($0.id) } ?? false }
    /// Whether the person still has to agree to a first sync with a model that jacket was never tried on.
    public var needsConsent: Bool { _ = answers; return connectedPod.map { $0.state?.needsConsent == true && !preferences.experimentalAccepted.contains($0.id) } ?? false }
    /// jacket hasn't written music to this iPod yet, and the first sync would be a long one.
    private var shouldStartSmall: Bool {
        _ = answers
        guard let pod = connectedPod, let s = pod.state, pod.problem == nil, s.jacketTracks.isEmpty, s.lastSync == nil, !preferences.smallStartDismissed.contains(pod.id), let plan else { return false }
        return Set(plan.additions.map(\.group)).count > 1
    }
    var isLeftAlone: Bool { podID.map { preferences.podDecisions[$0] == false } ?? false }
    /// Has music from elsewhere, none from jacket, and nobody has said what to do with it.
    var isUnknown: Bool {
        guard let pod = connectedPod, let s = pod.state else { return false }
        return s.jacketTracks.isEmpty && s.lastSync == nil && !s.otherTracks.isEmpty && !startFresh && preferences.podDecisions[pod.id] == nil
    }

    func received(_ new: Device) {
        // The engine notices by itself when the iPod goes away during a sync.
        guard !isSyncing else { knowsDevices = true; return }
        defer { knowsDevices = true }
        lateDevice?.cancel()
        isMounting = false
        if case .withoutDisk(let pod) = new, ejectedID == nil, !isWithoutDisk {
            attached = pod
            // Right after plugging in, the disk needs a moment.
            isMounting = true
            lateDevice = Task { [weak self, mountPatience] in try? await Task.sleep(for: mountPatience); if !Task.isCancelled { self?.settle(new) } }
            return
        }
        let before = connectedPod?.id
        settle(new)
        if knowsDevices, let pod = connectedPod, pod.id != before { arrived(pod) }
    }

    // MARK: Syncing by itself

    private enum AutomaticSync: Equatable { case off, waiting(pod: String), held(pod: String) }

    /// An iPod was plugged in. The library is read again first, or the sync would miss what's new since the app was opened.
    private func arrived(_ pod: ConnectedPod) {
        guard preferences.syncOnConnect, hasLibrary, let s = pod.state, pod.problem == nil else { return }
        // The first sync is for the person to start: it takes long, and there's something to decide.
        guard !s.jacketTracks.isEmpty, s.lastSync != nil, !isLeftAlone else { return }
        automatic = .waiting(pod: pod.id)
        openLibrary(mounting: true)
    }

    private func syncByItself() {
        guard case .waiting(let id) = automatic else { return }
        automatic = .off
        guard preferences.syncOnConnect, let plan, connectedPod?.id == id, syncButton.isEnabled, syncButton.role == .sync, !startFresh, plan.otherLibrary == nil else { return }
        if Self.removesALot(plan, of: podState?.jacketTracks.count ?? 0) { automatic = .held(pod: id) } else { sync() }
    }

    /// More than an album or two, or a good part of a small collection. That may be a library that isn't complete right now.
    static func removesALot(_ plan: SyncPlan, of songs: Int) -> Bool { plan.removals.count > 25 || plan.removals.count * 4 > songs }

    private func settle(_ new: Device) {
        let before = connectedPod?.id
        device = new
        if connectedPod?.id != before { automatic = .off }
        isMounting = false
        switch new {
        case .none:
            // The last iPod may have been one that jacket keeps nothing about.
            if podState == nil { podState = states.all().first }
            attached = nil; ejected = nil; ejectProblem = nil; podProblem = nil
        case .withoutDisk(let pod): attached = pod
        case .pod(let p):
            // The command-line tool may have asked it since.
            knownModels = models.all
            attached = nil
            if p.id != before { ejected = nil; ejectProblem = nil; startFresh = false; latest = nil; syncProblem = nil; podProblem = nil }
            podState = p.state
            if let s = p.state { try? states.save(s) }
            if p.id != before {
                // These need an answer, and the page about the iPod asks for it.
                if p.problem != nil || isUnknown { screen = .pod }
            }
        }
        diagnostics.connected(connectedPod)
        refresh()
    }

    /// Looks at the iPod's health when somebody opens the page about it. Connecting an iPod isn't enough, even with the page
    /// open: a diagnosis sends the iPod a request, and that's for the person to start.
    private func diagnose() { if screen == .diagnostics, !isSyncing, !isBusy, !isEjecting { diagnostics.lookIfNeeded() } }
    public var canTest: Bool { connectedPod != nil && !isSyncing && !isBusy && !isEjecting && !diagnostics.isBusy }
    public func checkHealthAgain() { if canTest { diagnostics.look() } }
    public func testDisk(_ kind: ReadPlan.Kind) { if canTest { diagnostics.test(kind) } }

    private func lookAgain() async { settle(await backend.currentDevice()) }

    /// Looks at an iPod with a problem again, for example when the app comes to the front.
    public func appBecameActive() {
        guard !isSyncing, !isBusy, !diagnostics.isBusy, connectedPod?.problem != nil else { return }
        Task { await lookAgain() }
    }

    public func decide(use: Bool, erase: Bool = false) {
        guard let pod = connectedPod else { return }
        // Erasing isn't remembered: after unplugging or quitting, jacket asks again instead of guessing.
        preferences.podDecisions[pod.id] = erase ? nil : use
        startFresh = use && erase
        alert = nil
        if erase { screen = .changes }
        refresh()
    }
    /// Takes back the decision to erase; the question is open again.
    public func dontErase() {
        guard !isSyncing, startFresh, let pod = connectedPod else { return }
        startFresh = false
        preferences.podDecisions[pod.id] = nil
        refresh()
        show(.pod)
    }
    public func askToErase() { if let p = connectedPod { alert = .erase(name: p.name, songs: p.state?.otherTracks.count ?? 0) } }

    // MARK: Which iPod it is

    /// The iPod that's connected, or the last known one.
    public var podModel: PodModel {
        if let pod = connectedPod ?? ejected { return known(pod.model, pod.id) }
        if let attached, attached.id != podState?.guid?.description { return known(attached.model, attached.id) }
        return known(podState?.model ?? .unknown, podState?.guid?.description)
    }
    /// Adds what an earlier diagnosis found out, unless what's on file already says more or something else.
    private func known(_ model: PodModel, _ id: String?) -> PodModel {
        guard model.finish == nil, let k = id.flatMap({ knownModels[$0] }), model.generation == .unknown || model.generation.candidates.contains(k.generation) else { return model }
        return k
    }

    /// The case colour to draw. Nil if it isn't known; then the plain one is drawn.
    public var podFinish: PodModel.Finish? {
        _ = answers
        let model = podModel
        if let chosen = chosenFinish, finishChoices.contains(chosen) { return chosen }
        return model.finish
    }
    private var chosenFinish: PodModel.Finish? { podID.flatMap { preferences.podFinishes[$0] }.flatMap(PodModel.Finish.init(description:)) }

    /// The colours to choose from. Empty if there's nothing to choose: the order number on file is certain.
    public var finishChoices: [PodModel.Finish] {
        let model = podModel
        guard podID != nil, model.finish == nil || model.source != .orderNumber else { return [] }
        // Of colours that look alike in two years, one is enough.
        var all: [PodModel.Finish] = [], looks: [PodLook] = []
        for f in model.generation.finishes {
            let look = PodLook(model.generation, f)
            if !looks.contains(look) { all.append(f); looks.append(look) }
        }
        return all.count > 1 ? all : []
    }
    /// Whether the iPod is drawn in this colour because it's known, guessed or chosen.
    public func isDrawn(in finish: PodModel.Finish) -> Bool { podFinish.map { PodLook(podModel.generation, $0) == PodLook(podModel.generation, finish) } ?? false }
    /// Remembers the colour for this iPod. Nil goes back to what jacket found out by itself.
    public func choose(finish: PodModel.Finish?) {
        guard let id = podID else { return }
        preferences.podFinishes[id] = finish?.description
        answers += 1
    }

    /// "iPod classic 160 GB (late 2009), black"
    public var podDescription: String { Wording.model(podModel, podFinish) }

    // MARK: Sync

    public var isSyncing: Bool { running != nil }

    public var syncButton: SyncButton {
        if let running { return running.isStopping ? SyncButton(title: "Stopping\u{2026}", role: .stop, isEnabled: false, help: "The current track is being finished") : SyncButton(title: "Stop after this track", role: .stop, isEnabled: true, help: "Stopping is safe: finished tracks stay") }
        func off(_ title: String, _ help: String) -> SyncButton { SyncButton(title: title, role: .sync, isEnabled: false, help: help) }
        guard let pod = connectedPod else { return off("Sync", "Connect an iPod to sync") }
        if isBusy || isEjecting { return off("Sync", "One moment") }
        if diagnostics.isBusy { return off("Sync", diagnostics.isTesting ? "The iPod's disk is being tested. Cancel the test first." : diagnostics.isStuck ? "The iPod's disk doesn't answer" : "jacket is having a look at the iPod") }
        if pod.problem != nil { return off("Sync", "jacket can't write to this iPod") }
        if isLeftAlone || isUnknown { return off("Sync", "jacket leaves this iPod alone") }
        guard let plan else { return off("Sync", "Your library isn't available") }
        if plan.isEmpty, playsToSend == nil { return off("Up to date", "The iPod matches your selection") }
        if plan.space.isTooMuch { return off("Sync", "\(Wording.size(-plan.space.freeAfter)) too much. Untick something first.") }
        if needsConsent { return off("Sync", "First decide whether to try jacket with this model") }
        if needsFinderCheck { return off("Sync", "First make sure that the Finder doesn't sync this iPod") }
        return Self.button(for: plan, plays: playsToSend)
    }

    /// What was played and rated on the connected iPod and goes to the server with the next sync.
    public var playsToSend: PlayCountSummary? {
        guard sendsPlays, usesServer, connectedPod != nil, let n = podState?.news, n.plays + n.ratings > 0 else { return nil }
        return n
    }

    static func button(for plan: SyncPlan, plays: PlayCountSummary? = nil) -> SyncButton {
        if plan.count == 0 {
            let lists = plan.playlists.count, what = [lists > 0 ? Wording.count(lists, "playlist") : nil, plays.map(Wording.plays)].compactMap { $0 }
            let help = [lists > 0 ? "Changes \(Wording.count(lists, "playlist")) on the iPod." : nil, plays.map { "Tells Navidrome about \(Wording.plays($0)) from the iPod." }].compactMap { $0 }.joined(separator: " ")
            return SyncButton(title: "Sync: " + what.joined(separator: ", "), role: .sync, isEnabled: true, help: help, detail: "no music is copied", spoken: "Sync. " + help)
        }
        return button(new: plan.additions.count, gone: plan.removals.count, updated: plan.updates.count,
               replaced: plan.additions.filter { if case .add(_, _, _?) = $0.kind { true } else { false } }.count,
               erased: plan.erased.count, adding: plan.space.adding, removing: plan.space.removing, goneBytes: plan.removals.reduce(0) { $0 + $1.bytes } - plan.erased.reduce(0) { $0 + $1.bytes })
    }

    /// `gone` counts all removals, `erased` those of music from elsewhere. `removing` counts the replaced copies too, `goneBytes` only the other tracks that leave.
    static func button(new: Int, gone: Int, updated: Int, replaced: Int = 0, erased: Int = 0, adding: Int64 = 0, removing: Int64 = 0, goneBytes: Int = 0) -> SyncButton {
        let n = { (x: Int) in x.formatted(.number.locale(Wording.locale)) }
        var short: [String] = []
        if new > 0 { short.append("\(n(new)) new") }
        // Removing belongs on the button that does it.
        let gone = gone - erased
        if gone > 0 { short.append("\(n(gone)) removed") }
        if erased > 0 { short.append("\(n(erased)) erased") }
        if short.isEmpty { short.append("\(n(updated)) updated") }
        var sizes: [String] = []
        if erased > 0 { sizes.append("erases \(Wording.count(erased, "song")) for good") }
        if adding > 0 { sizes.append("adds \(Wording.size(adding))") }
        if removing > 0, erased == 0 { sizes.append("removes \(Wording.size(removing))") }
        if sizes.isEmpty { sizes.append("tags and covers only") }
        var spoken = [erased > 0 ? "Deletes the \(Wording.count(erased, "song")) from elsewhere for good." : nil,
                      new > 0 ? "Adds \(Wording.count(new, "track")), \(Wording.size(adding))." : nil,
                      gone > 0 ? "Removes \(Wording.count(gone, "track")), \(Wording.size(goneBytes))." : nil,
                      replaced > 0 ? "\(n(replaced)) of the new ones \(replaced == 1 ? "replaces an older copy" : "replace older copies")." : nil,
                      updated > 0 ? "Updates tags or covers of \(Wording.count(updated, "track"))." : nil].compactMap { $0 }
        let help = spoken.joined(separator: " ")
        spoken.insert("Sync.", at: 0)
        return SyncButton(title: "Sync: " + short.joined(separator: ", "), role: .sync, isEnabled: true, help: help, detail: sizes.joined(separator: ", "), spoken: spoken.joined(separator: " "))
    }

    public func pressSyncButton() {
        let b = syncButton
        guard b.isEnabled else { return }
        if b.role == .stop { stop() } else { sync() }
    }

    public func stop() { control?.stopAfterCurrentTrack(); running?.isStopping = true }

    public func sync() {
        guard syncButton.isEnabled, syncButton.role == .sync, let plan, let library, var pod = connectedPod else { return }
        pod.acceptsExperimental = preferences.experimentalAccepted.contains(pod.id)
        let control = SyncControl(), backend = backend, keepsPlays = sendsPlays && usesServer
        self.control = control
        runningRows = changeRows; runningPlaylists = plan.playlists
        running = RunningSync(plan)
        latest = nil; syncProblem = nil; ejectProblem = nil; showsWelcome = false
        automatic = .off
        diagnostics.outdate()
        // From the iPod's page the sync is watched there, from anywhere else in the list.
        if screen != .pod { screen = .changes }
        currentTrack = nil
        let changes = Dictionary((plan.additions + plan.removals + plan.updates).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let target = pod
        let (events, feed) = AsyncStream.makeStream(of: SyncEvent.self)
        Task {
            async let result: Result<SyncReport, any Error> = {
                defer { feed.finish() }
                do { return .success(try await backend.sync(plan, library: library, pod: target, keepsPlays: keepsPlays, control: control) { feed.yield($0) }) } catch { return .failure(error) }
            }()
            for await e in events {
                running?.apply(e)
                if case .started(let id) = e, let c = changes[id] {
                    currentTrack = CurrentTrack(title: c.title, artist: c.artist, album: c.album, albumID: c.group, section: c.id.hasPrefix("add:") ? .add : c.id.hasPrefix("remove:") ? .remove : .update)
                }
            }
            await ended(await result, pod: pod)
        }
    }

    private func ended(_ result: Result<SyncReport, any Error>, pod: ConnectedPod) async {
        guard let run = running else { return }
        let rows = runningRows, lists = runningPlaylists, now = await backend.currentDevice()
        running = nil; runningRows = []; runningPlaylists = []; control = nil; currentTrack = nil
        switch result {
        case .success(let report):
            // A sync that was cut short goes on erasing next time.
            if report.ending == .complete { startFresh = false }
            let past = PastSync(report, rows: rows, playlists: lists, run: run, pod: pod)
            pastSyncs.insert(past, at: 0)
            pastSyncs = Array(pastSyncs.prefix(200))
            save(pastSyncs, to: historyFile)
            settle(now)
            latest = past
            ticks.settle(podState?.jacketTracks.compactMap { $0.record?.source } ?? [])
            save(ticks, to: ticksFile)
            onSyncEnd?(past)
            reportPlays()
            if report.ending == .libraryUnreachable { libraryState = .unreachable(library?.place ?? ""); refresh() }
            if report.failures.contains(where: { $0.failure == .sourceChanged || $0.failure == .sourceUnreadable }) { openLibrary(mounting: false) }
            if preferences.ejectAfterSync, report.ending == .complete, report.failures.isEmpty, !wantsToQuit { await ejectNow() }
        case .failure(let error):
            settle(now)
            syncProblem = Wording.sync(error)
        }
        if wantsToQuit { onReadyToQuit?() }
    }

    /// Tells the server what was played on iPods. What it can't take now waits on this Mac.
    private func reportPlays() {
        guard sendsPlays, !isReporting, let account else { return }
        isReporting = true
        let sync = latest?.id
        Task { [backend] in
            let (report, error) = await backend.report(to: account)
            isReporting = false
            guard self.account == account else { return }
            unsent = report.waiting.plays + report.waiting.ratings > 0 ? (report.waiting, error) : nil
            // A sync may have ended meanwhile and left something more.
            if latest?.id != sync { reportPlays() }
            guard report.sent.plays + report.sent.ratings > 0, let i = pastSyncs.firstIndex(where: { $0.id == sync }) else { return }
            pastSyncs[i].sent = report.sent
            if latest?.id == sync { latest?.sent = report.sent }
            save(pastSyncs, to: historyFile)
        }
    }

    /// Whether the app may quit now. If a sync runs, asks first.
    public func mayQuit() -> Bool {
        if isSyncing { alert = .quitDuringSync; return false }
        return !isBusy
    }
    public func finishTrackAndQuit() { wantsToQuit = true; stop(); if !isSyncing { onReadyToQuit?() } }

    // MARK: Eject, set up, forget

    public var canEject: Bool { connectedPod != nil && !isSyncing && !isBusy && !isEjecting && !diagnostics.isBusy }

    public func eject() { if canEject { Task { await ejectNow() } } }

    private func ejectNow() async {
        guard let pod = connectedPod else { return }
        isEjecting = true
        ejectProblem = nil
        do {
            try await backend.eject(pod)
            ejected = pod
            device = .none
            diagnostics.connected(nil)
            refresh()
        } catch SyncError.alreadyRunning {
            ejectProblem = ("The iPod can't be ejected now", Wording.gate(SyncError.alreadyRunning))
        } catch {
            ejectProblem = ("The iPod is still in use by another app", "Quit Finder windows or apps that show the iPod and try again.")
        }
        isEjecting = false
    }

    private func work(_ body: @escaping @MainActor () async throws -> Void) {
        guard !isSyncing, !isBusy, !diagnostics.isBusy else { return }
        isBusy = true
        podProblem = nil
        Task {
            do { try await body() } catch { podProblem = Wording.gate(error) }
            isBusy = false
            await lookAgain()
        }
    }

    public func setUpPod() {
        guard let pod = connectedPod, pod.problem == .needsSetup || pod.problem == .blank else { return }
        work { [backend, preferences] in
            try await backend.setUp(pod, name: pod.name)
            preferences.setUpHere = preferences.setUpHere.filter { $0 != pod.id } + [pod.id]
        }
    }

    public var canForget: Bool { podState != nil && !isSyncing && !isBusy && !diagnostics.isBusy }
    public func askToForget() { if canForget { alert = .forget(name: podName, isConnected: connectedPod != nil) } }
    public func forgetPod() {
        alert = nil
        guard canForget, let id = podID else { return }
        preferences.podDecisions[id] = nil
        if let guid = podState?.guid { states.forget(guid) }
        if let pod = connectedPod { latest = nil; work { [backend] in try await backend.forget(pod) } } else { podState = states.all().first; refresh() }
    }

    // MARK: Text

    public var title: String {
        switch screen { case .pod: "iPod"; case .selection: "Selection"; case .changes: "Changes"; case .pastSyncs: "Past Syncs"; case .diagnostics: "Diagnostics"; case .artists: "Artists"; case .albums: "Albums"; case .singles: "Singles"; case .playlists: "Playlists" }
    }

    public var subtitle: String {
        if let running { return "Syncing since \(Wording.time(running.started)). Don't unplug yet." }
        let last = podState?.lastSync.map { " Last synced \(Wording.day($0))." } ?? ""
        if wasEjected { return "\(podName) is safe to unplug." }
        guard connectedPod != nil else { return podState == nil ? "No iPod connected." : "Not connected.\(last)" }
        if screen == .diagnostics { return "Connected. Looking changes nothing on the iPod." }
        if screen == .pod { return "Connected. Eject before you unplug it." }
        if screen == .changes, changeCount > 0 { return "Connected. \(Wording.count(changeCount, "change")) waiting." }
        return "Connected.\(last)"
    }

    /// "2,443 of 2,565 tracks ticked, 62.6 GB", for when no iPod has been seen yet.
    public var tickedSummary: String {
        guard let library else { return "" }
        let bytes = library.tracks.filter { wanted.contains($0.path) }.reduce(0) { $0 + ConversionTarget(for: $1.format, aacBitRate: aacBitRate).estimatedSize(of: $1) }
        return "\(ticked.count.formatted(.number.locale(Wording.locale))) of \(Wording.count(library.tracks.count, "track")) ticked, \(Wording.size(bytes)) on an iPod"
    }

    /// The iPod was ejected and is still on the cable, or was just now.
    public var wasEjected: Bool { ejectedID != nil && connectedPod == nil }

    public var changeCount: Int { running.map { $0.total - $0.done } ?? plan.map { $0.count + $0.playlists.count } ?? 0 }

    public var notes: [Note] {
        var out: [Note] = []
        if case .unreachable = libraryState, usesServer {
            let (title, text, again) = Wording.away(serverProblem, at: libraryPlace)
            out.append(Note("library", .warning, title, text + " The iPod isn't affected.", again ? [.connectServer] : [.retryLibrary, .connectServer]))
        } else if case .unreachable(let path) = libraryState {
            out.append(Note("library", .warning, "jacket can't reach your library", "It was at \(path). If it's on a server, that may not be connected. The iPod isn't affected.", [.retryLibrary, .chooseLibrary]))
        }
        if isSyncing { return out }
        if diagnostics.isTesting, screen != .diagnostics { out.append(Note("test", .info, "The iPod's disk is being tested", "Syncing waits until that's over.", [.showDiagnostics])) }
        if let e = ejectProblem { out.append(Note("eject", .warning, e.title, e.text, [.tryEject])) }
        if case .withoutDisk = device, ejectedID == nil {
            out.append(Note("disk", .warning, "This iPod is connected but jacket can't see its disk",
                            Wording.withoutDisk, [.checkPod]))
        }
        if let pod = connectedPod {
            switch pod.problem {
            case .needsSetup: out.append(Note("setup", .info, "This iPod has no music database yet", "jacket can set it up. That adds folders and an empty database and removes nothing.", [.setUpPod]))
            case .blank: out.append(Note("setup", .info, "This iPod's disk is empty", Wording.blank, [.setUpPod]))
            case .unreadable: out.append(Note("unreadable", .warning, "jacket can't read this iPod's music database", "It may be damaged. jacket won't write to the iPod in this state.", [.showPodInFinder, .checkPod]))
            case .unsupported: out.append(Note("unsupported", .info, "jacket can't sync this iPod", Wording.unsupported(pod.model)))
            case .refused(let why): out.append(Note("refused", .warning, "jacket won't write to this iPod", why, [.checkPod]))
            case nil:
                if needsConsent, plan?.isEmpty == false { out.append(Note("experimental", .info, Wording.experimentalTitle, Wording.experimental(pod.state?.modelName), [.tryExperimental])) }
                if needsFinderCheck, plan?.isEmpty == false { out.append(Note("finder", .info, Wording.finderTitle, Wording.finder + " " + Wording.finderNew, [.openFinder, .finderIsOff])) }
                if isErasing, let n = plan?.erased.count, n > 0 { out.append(Note("erase", .warning, "The next sync erases \(Wording.count(n, "song")) on \(pod.name)", "They're gone for good then. Nothing has been deleted yet.", [.dontErase])) }
                if shouldStartSmall {
                    let why = preferences.setUpHere.contains(pod.id) ? "This iPod was set up from scratch, so only the iPod itself can show that it accepts jacket's database." : "This is jacket's first sync with this iPod."
                    out.append(Note("small", .info, "Start with one album", why + " Tick just one, sync, eject and play it. If that works, tick the rest.", [.showSelection, .dismiss("small")]))
                }
            }
            if isLeftAlone || isUnknown { out.append(Note("alone", .info, "jacket leaves this iPod alone", "It has music from another library.", [.usePod])) }
        }
        if case .waiting = automatic { out.append(Note("automatic", .info, "jacket is reading your library, then it syncs", "It starts by itself, because you chose that in Settings.", [.dontSync])) }
        if case .held = automatic, let n = plan?.removals.count, n > 0 {
            out.append(Note("held", .warning, "jacket didn't sync by itself", "It would remove \(Wording.count(n, "track")) from \(podName). If you didn't expect that, check whether your library is complete.", (screen == .changes ? [] : [.showChanges]) + [.sync]))
        }
        if let unsent, sendsPlays, usesServer { out.append(Note("plays", .info, "\(Wording.plays(unsent.counts)) \(unsent.counts.plays + unsent.counts.ratings == 1 ? "waits" : "wait") for Navidrome", "They're safe on this Mac. \(unsent.problem.map(Wording.server) ?? "")", [.sendPlays])) }
        if let podProblem { out.append(Note("pod", .warning, "That didn't work", podProblem)) }
        if let syncProblem { out.append(Note("sync", .warning, "The sync ended early", syncProblem, [.dismiss("sync")])) }
        if let latest { out += Self.notes(after: latest, changesLeft: changeCount) }
        if latest == nil, let i = podState?.interruption {
            let files = i.leftovers.isEmpty ? "" : " \(Wording.count(i.leftovers.count, "half-copied file")) will be cleaned up at the next sync."
            out.append(Note("interrupted", .warning, "The last sync was cut off", "\(i.done) of \(Wording.count(i.total, "track")) made it and they play.\(files) The rest are listed in Changes.", screen == .changes ? [] : [.showChanges]))
        }
        if let other = plan?.otherLibrary {
            out.append(Note("other", .warning, "This iPod was filled from another library", "It was \(other). Syncing makes the iPod match your current selection.", (screen == .changes ? [] : [.showChanges]) + [.leavePodAlone]))
        }
        if showsWelcome, isLibraryScreen, libraryState == .ready {
            out.append(Note("welcome", .info, "Everything is ticked to start with", "Except smaller editions of albums you have in a fuller one. Untick what should stay home.", [.dismiss("welcome")]))
        }
        if let n = library?.problems.count, n > 0, isLibraryScreen, !dismissed.contains("problems") {
            out.append(Note("problems", .warning, "\(Wording.count(n, "file")) in your library can't be read", library!.problems.prefix(3).map { ($0.path as NSString).lastPathComponent }.joined(separator: ", ") + (n > 3 ? " and \(n - 3) more" : "") + ". jacket leaves \(n == 1 ? "it" : "them") out.", [.dismiss("problems")]))
        }
        // The iPod's own page says these itself.
        return screen == .pod ? out.filter { !["disk", "setup", "unreadable", "refused", "unsupported", "alone", "finder", "experimental"].contains($0.id) && ($0.id != "erase" || podPage.kind != .erasing) } : out
    }
    private var dismissed: Set<String> = []

    static func notes(after past: PastSync, changesLeft: Int) -> [Note] {
        let r = past.report, done = r.added + (r.kept ?? 0) + r.removed + r.updated
        var out: [Note] = []
        let made = "\(done) of \(Wording.count(r.total, "track"))"
        switch r.ending {
        case .complete: break
        case .stopped: out.append(Note("stopped", .info, "Stopped at \(made)", "The iPod is fine and plays everything that made it. \(r.remaining == 1 ? "The other one is" : "The other \(r.remaining) are") still listed below."))
        case .podFull: out.append(Note("full", .warning, "The iPod filled up sooner than expected", "\(made) are on it and play. Untick something and sync again.", [.showSelection]))
        case .libraryUnreachable: out.append(Note("gone", .warning, "The library went away during the sync", "\(made) made it and play. The rest waits until the library is back."))
        case .podRefusedFile: out.append(Note("refusedFile", .warning, "The iPod stopped accepting files at track \(done + r.failures.count + 1)", "Nothing already on it was harmed. Old iPod disks do this when they're failing. Try once more, and if it happens again, check the disk in Disk Utility."))
        }
        let changed = r.failures.filter { $0.failure == .sourceChanged }, broken = r.failures.filter { $0.failure != .sourceChanged }
        if !broken.isEmpty {
            let first = past.rows.flatMap(\.tracks).first { $0.status == .failed && !$0.note.contains("changed in the library") }?.note ?? ""
            out.append(Note("failed", .warning, "\(Wording.count(broken.count, "track")) didn't make it", first + (r.ending == .complete ? " Everything else is on the iPod." : ""), [.showFailed]))
        }
        if !changed.isEmpty { out.append(Note("changed", .info, "The library changed while syncing", "jacket finished with what it had. \(Wording.count(changesLeft, "more change", "more changes")) \(changesLeft == 1 ? "is" : "are") waiting now.")) }
        if r.artworkSkipped { out.append(Note("artwork", .warning, "Covers were left out", "The iPod's cover database can't be read, so jacket didn't touch it.")) }
        return out
    }

    /// Carries out what a note's button says, apart from the ones only the window can do. Returns whether it did.
    @discardableResult public func perform(_ action: NoteAction) -> Bool {
        switch action {
        case .retryLibrary, .rescan: openLibrary(mounting: true)
        case .sendPlays: reportPlays()
        case .showChanges: show(.changes)
        case .showSelection: show(.selection)
        case .showDiagnostics: show(.diagnostics)
        case .showFailed: show(.pastSyncs)
        case .sync: sync()
        case .checkPod: Task { await lookAgain() }
        case .finderIsOff: if let p = connectedPod, needsFinderCheck { preferences.finderChecked.append(p.id); answers += 1 }
        case .tryExperimental: if let p = connectedPod, needsConsent { preferences.experimentalAccepted.append(p.id); answers += 1 }
        case .dontErase: dontErase()
        case .dontSync: automatic = .off
        case .dismiss("small"): if let p = connectedPod { preferences.smallStartDismissed.append(p.id); answers += 1 }
        case .usePod: if let p = connectedPod { startFresh = false; preferences.podDecisions[p.id] = nil; refresh(); show(.pod) }
        case .leavePodAlone: decide(use: false)
        case .setUpPod: setUpPod()
        case .tryEject: eject()
        case .dismiss("welcome"): showsWelcome = false
        case .dismiss("sync"): syncProblem = nil
        case .dismiss(let id): dismissed.insert(id)
        case .chooseLibrary, .connectServer, .openFinder, .showPodInFinder: return false
        }
        return true
    }

    public func cover(_ track: LibraryTrack) async -> Data? {
        guard let library else { return nil }
        return await backend.cover(of: track, in: library)
    }

    // MARK: Settings

    private var settingsVersion = 0
    private func setting<T>(_ get: () -> T) -> T { _ = settingsVersion; return get() }
    private func change(_ set: () -> Void) { set(); settingsVersion += 1; latest = nil; refresh() }

    public var aacBitRate: Int { get { setting { preferences.aacBitRate } } set { change { preferences.aacBitRate = newValue } } }
    public var skipsSmallerEditions: Bool { get { setting { preferences.skipSmallerEditions } } set { change { preferences.skipSmallerEditions = newValue } } }
    public var ejectsAfterSync: Bool { get { setting { preferences.ejectAfterSync } } set { preferences.ejectAfterSync = newValue; settingsVersion += 1 } }
    public var syncsOnConnect: Bool { get { setting { preferences.syncOnConnect } } set { preferences.syncOnConnect = newValue; if !newValue { automatic = .off }; settingsVersion += 1 } }
    /// Whether Navidrome hears what was played and rated on an iPod.
    public var sendsPlays: Bool { get { setting { preferences.sendPlays } } set { preferences.sendPlays = newValue; settingsVersion += 1; if newValue { reportPlays() } } }
    public var showsAlbumsAsGrid: Bool { get { setting { preferences.albumsAsGrid } } set { preferences.albumsAsGrid = newValue; settingsVersion += 1 } }
    public var notifies: Bool { get { setting { preferences.notify } } set { preferences.notify = newValue; settingsVersion += 1 } }
}
