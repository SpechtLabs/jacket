import Foundation
import Library
import Navidrome
import PodDB
import PodDevice
import PodDiagnostics
import PodSync

/// Why an iPod can be looked at but not written to.
public enum PodProblem: Sendable, Equatable {
    /// No music database, as after a restore. jacket can make one if asked.
    case needsSetup
    /// The disk is empty: not even the iPod's folders are there, as after erasing. jacket can make them too.
    case blank
    case unreadable
    /// The gate doesn't let jacket write to this model.
    case unsupported
    /// The gate said no; the text says why.
    case refused(String)
}

/// An iPod whose disk is mounted.
public struct ConnectedPod: Sendable, Equatable {
    public var id: String
    public var name: String
    public var volume: URL
    public var model: PodModel
    /// Nil if there's no readable database.
    public var state: PodState?
    public var problem: PodProblem?
    /// A real iPod, which the Finder may be set to sync by itself. jacket can't read that setting.
    public var finderMaySync = false
    /// The person agreed to try a model that jacket was never tried on.
    public var acceptsExperimental = false
    public init(id: String, name: String, volume: URL, state: PodState?, model: PodModel = .unknown, problem: PodProblem? = nil, finderMaySync: Bool = false) {
        self.id = id; self.name = name; self.volume = volume; self.state = state; self.model = model; self.problem = problem; self.finderMaySync = finderMaySync
    }
}

/// An iPod on the cable whose disk can't be seen.
public struct AttachedPod: Sendable, Equatable {
    /// The same as ``ConnectedPod/id`` once its disk is there, if the device gives it.
    public var id: String?
    public var model: PodModel
    public init(id: String? = nil, model: PodModel = .unknown) { self.id = id; self.model = model }
}

public enum Device: Sendable, Equatable {
    case none
    /// On the cable, but its disk can't be seen.
    case withoutDisk(AttachedPod)
    case pod(ConnectedPod)
}

/// Everything the app does to the world outside its window. The real one works on iPods; the demo makes everything up.
public protocol Backend: Sendable {
    /// Whether the app runs on invented data.
    var isDemo: Bool { get }
    func devices() -> AsyncStream<Device>
    /// Looks at the connected iPod again.
    func currentDevice() async -> Device
    func scan(_ source: LibrarySource, progress: @escaping @Sendable (Int, Int) -> Void) async throws -> Library
    /// Finds a server by what somebody typed and signs in.
    func connect(to address: String, signIn: NavidromeSignIn) async throws -> NavidromeAccount
    /// The address that answers, whether or not it lets us in.
    func find(_ address: String) async -> URL?
    /// Tells the server what was played and rated on iPods. Whatever can't be sent now waits.
    func report(to account: NavidromeAccount) async -> (report: PlayReport, error: NavidromeError?)
    func cover(of track: LibraryTrack, in library: Library) async -> Data?
    /// `keepsPlays` puts what was played on the iPod aside for the server.
    func sync(_ plan: SyncPlan, library: Library, pod: ConnectedPod, keepsPlays: Bool, control: SyncControl, onEvent: @escaping @Sendable (SyncEvent) -> Void) async throws -> SyncReport
    func setUp(_ pod: ConnectedPod, name: String) async throws
    func forget(_ pod: ConnectedPod) async throws
    func eject(_ pod: ConnectedPod) async throws
    /// Looks at the iPod's health. Changes nothing on it.
    func gather(_ pod: ConnectedPod, onStage: @escaping @Sendable (GatherStage) -> Void) async throws -> Facts
    /// A test that reads the iPod's music. No sync can start until it's over.
    func readTest(_ plan: ReadPlan, on pod: ConnectedPod) throws -> any DiskTest
}

/// The real thing. Every write goes through ``WriteAccess`` and after a backup.
public struct LiveBackend: Backend {
    public let isDemo = false
    let home: URL
    /// For tests: a folder that plays the iPod. Real iPods aren't looked for then.
    private let onlyVolume: URL?

    /// The one request jacket sends to an iPod, and only for a diagnosis. Never when one is connected.
    let ask: @Sendable (URL) -> Lookup<SysInfo>

    public init(home: URL, onlyVolume: URL? = nil, ask: @escaping @Sendable (URL) -> Lookup<SysInfo> = Facts.askThePod) {
        self.home = home; self.onlyVolume = onlyVolume; self.ask = ask
    }

    private var backups: BackupStore { BackupStore(folder: home.appending(path: "Backups", directoryHint: .isDirectory)) }
    var workFolder: URL { home.appending(path: "Work", directoryHint: .isDirectory) }
    private var options: SyncOptions { SyncOptions(backups: backups, workFolder: workFolder) }
    private var engine: SyncEngine { SyncEngine(options: options) }

    /// Blocking work off Swift's shared threads.
    private static func blocking<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in DispatchQueue.global(qos: .userInitiated).async { c.resume(with: Result(catching: work)) } }
    }

    public func devices() -> AsyncStream<Device> {
        if let onlyVolume {
            return AsyncStream { c in c.yield(Pod(at: onlyVolume).map(look) ?? .none); c.finish() }
        }
        let connections = PodMonitor.changes()
        return AsyncStream { c in
            let task = Task.detached {
                for await connection in connections { c.yield((try? await Self.blocking { device(connection) }) ?? .none) }
                c.finish()
            }
            c.onTermination = { _ in task.cancel() }
        }
    }

    public func currentDevice() async -> Device {
        (try? await Self.blocking { onlyVolume.map { Pod(at: $0).map(look) ?? .none } ?? device(PodMonitor.current()) }) ?? .none
    }

    func device(_ connection: PodConnection) -> Device {
        switch connection {
        case .none: .none
        case .attachedWithoutDisk(let usb): .withoutDisk(AttachedPod(id: usb.serialNumber.flatMap(FireWireGUID.init)?.description, model: .identify(usbProduct: usb.productID)))
        case .connected(let pod), .blank(let pod): look(pod)
        }
    }

    /// Tries the gate and reads the iPod.
    private func look(_ pod: Pod) -> Device {
        var out = ConnectedPod(id: pod.id, name: pod.volumeName, volume: pod.layout.volume, state: nil, model: pod.model, finderMaySync: pod.usb != nil)
        // The gate comes first: it may finish a replacement of the database that a power cut stopped.
        var refusal: (any Error)?
        do { _ = try WriteAccess.checking(pod, lockingIn: workFolder) } catch { refusal = error }
        // Whether a model is supported is for the gate alone to say. Other iPods are only named.
        switch refusal {
        case GateError.unsupportedModel?, GateError.unsupportedGeneration?: out.problem = .unsupported; out.finderMaySync = false; return .pod(out)
        default: break
        }
        if FileManager.default.fileExists(atPath: pod.layout.database.path) {
            out.state = try? PodState(reading: pod)
            out.state?.model = out.model
            out.state?.modelName = out.model.name
            out.name = out.state?.name ?? out.name
        }
        switch refusal {
        case nil: if out.state == nil { out.problem = .unreadable }
        case GateError.noDatabase?: out.problem = pod.isBlank ? .blank : .needsSetup
        case GateError.unreadableDatabase?: out.problem = .unreadable
        case GateError.unreadable?: out.problem = .refused(Wording.gate(refusal!))
        case let error as GateError where error == .unfinishedReplacement: out.problem = .refused(Wording.gate(error))
        // Not "can't be read": there is none yet.
        case GateError.needsFinderSetup?: out.problem = .refused(pod.isBlank ? Wording.blankElsewhere : Wording.gate(refusal!))
        case let error?: out.problem = out.state == nil ? .unreadable : .refused(Wording.gate(error))
        }
        return .pod(out)
    }

    /// The iPod at the same place, if it's still the same one.
    func pod(_ expected: ConnectedPod) throws -> Pod {
        guard let pod = Pod(at: expected.volume), pod.id == expected.id else { throw GateError.changedSinceCheck }
        return pod
    }

    public func scan(_ source: LibrarySource, progress: @escaping @Sendable (Int, Int) -> Void) async throws -> Library {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return switch source {
        case .folder(let root): try await LibraryScanner(root: root, cache: home.appending(path: "library.json")).scan(progress: progress)
        case .navidrome(let account): try await NavidromeSource(account, cache: home.appending(path: "navidrome.json")).scan(progress: progress)
        }
    }

    private var outbox: PlayOutbox { PlayOutbox(folder: home.appending(path: "Plays", directoryHint: .isDirectory)) }
    public func connect(to address: String, signIn: NavidromeSignIn) async throws -> NavidromeAccount { try await Self.blocking { try NavidromeClient.connect(to: address, signIn: signIn) } }
    public func find(_ address: String) async -> URL? { try? await Self.blocking { try NavidromeClient.find(address).address } }
    public func report(to account: NavidromeAccount) async -> (report: PlayReport, error: NavidromeError?) {
        (try? await Self.blocking { [outbox] in NavidromeClient(account).report(outbox) }) ?? (PlayReport(), nil)
    }

    public func cover(of track: LibraryTrack, in library: Library) async -> Data? {
        (try? await Self.blocking { try library.coverData(for: track) }) ?? nil
    }

    public func sync(_ plan: SyncPlan, library: Library, pod expected: ConnectedPod, keepsPlays: Bool, control: SyncControl, onEvent: @escaping @Sendable (SyncEvent) -> Void) async throws -> SyncReport {
        let access = try await Self.blocking { try WriteAccess.checking(pod(expected), lockingIn: workFolder) }
        var options = options
        options.acceptsExperimental = expected.acceptsExperimental
        if keepsPlays { options.outbox = outbox }
        return try await SyncEngine(options: options).run(plan, library: library, access: access, control: control, onEvent: onEvent)
    }

    public func setUp(_ expected: ConnectedPod, name: String) async throws {
        let backups = backups
        try await Self.blocking {
            let pod = try pod(expected), lock = try pod.guid.map { try PodLock($0, folder: workFolder) }
            defer { lock?.release() }
            _ = try backups.create(of: pod)
            _ = try WriteAccess.initializing(pod, named: name)
        }
    }

    public func forget(_ expected: ConnectedPod) async throws {
        let access = try await Self.blocking { try WriteAccess.checking(pod(expected), lockingIn: workFolder) }
        try await engine.forget(access)
    }

    /// Not while a sync from the command line has the iPod. Between two songs no file is open, so macOS wouldn't refuse.
    public func eject(_ expected: ConnectedPod) async throws {
        let pod = try pod(expected), lock = try pod.guid.map { try PodLock($0, folder: workFolder) }
        defer { lock?.release() }
        try await pod.eject()
    }
}
