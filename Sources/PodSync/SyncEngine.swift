import Convert
import Foundation
import IOKit.pwr_mgt
import Library
import PodDB
import PodDevice

/// Lets the interface stop a running sync.
public final class SyncControl: @unchecked Sendable {
    private let lock = NSLock()
    private var stopping = false
    public init() {}
    /// Finishes the track that's being copied, writes the database and ends.
    public func stopAfterCurrentTrack() { lock.withLock { stopping = true } }
    public var isStopping: Bool { lock.withLock { stopping } }
}

public enum ChangeFailure: Sendable, Hashable, Codable {
    /// Gone or not readable in the library.
    case sourceUnreadable
    /// Broken audio; the position in seconds if it's known.
    case sourceDamaged(at: Double?)
    /// The file isn't the one that was scanned. A new scan will plan it again.
    case sourceChanged
    case notSupported(String)
}

public enum SyncEvent: Sendable {
    public enum Phase: Sendable, Hashable { case backingUp, cleaningUp, removing, updating, adding, finishing }
    case phase(Phase)
    /// Work on this line has begun.
    case started(String)
    /// Finished lines. They're safely on the iPod once `committed` follows.
    case finished(String)
    case failed(String, ChangeFailure)
    /// The database on the iPod now contains this many of the plan's changes.
    case committed(done: Int, total: Int)
}

public struct SyncReport: Sendable, Codable, Hashable {
    public enum Ending: String, Sendable, Codable {
        case complete, stopped
        /// No room for the next track.
        case podFull
        /// The library folder went away.
        case libraryUnreachable
        /// The iPod refused to take a file.
        case podRefusedFile
    }
    public struct Failure: Sendable, Codable, Hashable {
        public var id: String, title: String, failure: ChangeFailure
        public init(id: String, title: String, failure: ChangeFailure) { self.id = id; self.title = title; self.failure = failure }
    }

    public var started: Date, ended: Date
    public var ending: Ending
    public var total = 0, added = 0, removed = 0, updated = 0
    public var failures: [Failure] = []
    public var bytesAdded: Int64 = 0, bytesRemoved: Int64 = 0
    /// Of the added tracks: how many were converted, and how many copied as they are.
    public var converted = 0, copied = 0
    /// Tracks whose copy on the iPod stayed, because the new one would have sounded exactly the same. Nil in reports from before jacket 0.1.1.
    public var kept: Int?
    /// Covers that couldn't be read; their tracks are on the iPod without one.
    public var coversMissing: [String] = []
    public var playCounts = PlayCountSummary()
    /// Playlists made, changed and removed. Nil in reports from before jacket kept any.
    public var playlists: Int?
    /// Files left over from an earlier, interrupted sync that were removed.
    public var cleaned: [String] = []
    /// Set if pictures were left out because the iPod's artwork database can't be read.
    public var artworkSkipped = false
    /// Backup made before the first change.
    public var backupID: String
    public init(started: Date, ended: Date, ending: Ending, backupID: String) { self.started = started; self.ended = ended; self.ending = ending; self.backupID = backupID }

    /// Changes that weren't reached.
    public var remaining: Int { total - added - (kept ?? 0) - removed - updated - failures.count }
}

public enum SyncError: Error, Equatable, Sendable {
    /// Another sync with this iPod is running on this Mac.
    case alreadyRunning
    /// This model's support is experimental, and nobody has agreed to try it. See ``SyncOptions/acceptsExperimental``.
    case needsConsent
    /// The iPod changed since the plan was made. Plan again.
    case planOutdated
    /// Another program, probably Finder or Music, wrote the database during the sync. Nothing was overwritten.
    case databaseChangedByOthers
    case tooMuchSelected(bytes: Int64)
    /// The new database didn't pass its check, so it wasn't put on the iPod.
    case internalCheckFailed(String)
    /// The iPod is gone or doesn't take writes any more. Everything up to the last commit is on it.
    case podFailed(String)
}

public struct SyncOptions: Sendable {
    public var backups: BackupStore
    /// Where converted files wait for their turn. Emptied at the start and the end.
    public var workFolder: URL
    /// Files converted at the same time.
    public var parallelConversions: Int
    /// Reads every copied file back from the iPod and compares it. Safer with an old disk, and slower.
    public var readsBack: Bool
    /// Writes the database after this many tracks, or this many seconds, whichever comes first.
    public var tracksPerCommit: Int, secondsPerCommit: Double
    public var writesArtwork: Bool
    /// Where to write down plays and ratings for the library's server. Nil if it shouldn't hear about them.
    public var outbox: PlayOutbox?
    /// The person knows that jacket was never tried on a real iPod of this model. Only asked before the first sync.
    public var acceptsExperimental = false
    /// For tests: called before each step that changes the iPod.
    public var step: StepHook

    public init(backups: BackupStore = BackupStore(folder: BackupStore.standardFolder), workFolder: URL = URL.cachesDirectory.appending(path: "jacket/Work", directoryHint: .isDirectory),
                parallelConversions: Int = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount - 2)), readsBack: Bool = true,
                tracksPerCommit: Int = 25, secondsPerCommit: Double = 120, writesArtwork: Bool = true, step: @escaping StepHook = { _ in }) {
        self.backups = backups; self.workFolder = workFolder; self.parallelConversions = max(1, parallelConversions); self.readsBack = readsBack
        self.tracksPerCommit = max(1, tracksPerCommit); self.secondsPerCommit = secondsPerCommit; self.writesArtwork = writesArtwork; self.step = step
    }
}

/// Carries out a plan. Blocking work happens on a thread of its own.
public actor SyncEngine {
    private let queue = DispatchSerialQueue(label: "jacket.sync", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    private let options: SyncOptions

    public init(options: SyncOptions = SyncOptions()) { self.options = options }

    /// Runs the plan to its end, or until `control` says stop. `access` must be fresh: its iPod is checked once more.
    ///
    /// Each track is either completely on the iPod and in its database, or not there. If this throws or the cable
    /// is pulled, the iPod keeps the state of the last commit.
    public func run(_ plan: SyncPlan, library: Library, access: WriteAccess, control: SyncControl = SyncControl(),
                    onEvent: @escaping @Sendable (SyncEvent) -> Void = { _ in }) async throws -> SyncReport {
        let lock = try PodLock(access.guid, folder: options.workFolder)
        defer { lock.release() }
        let wake = WakeAssertion()
        defer { wake.release() }
        try access.confirm()
        guard access.databaseHash == plan.databaseHash else { throw SyncError.planOutdated }
        if !options.acceptsExperimental, try PodState(reading: access.pod).needsConsent { throw SyncError.needsConsent }
        if plan.space.isTooMuch { throw SyncError.tooMuchSelected(bytes: -plan.space.freeAfter) }

        onEvent(.phase(.backingUp))
        let backup = try options.backups.create(of: access.pod)
        let work = options.workFolder.appending(path: access.guid.description, directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: work)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        let run = try SyncRun(plan: plan, library: library, access: access, options: options, control: control, work: work, backupID: backup.id, onEvent: onEvent)
        return try await run.perform()
    }
}

extension SyncEngine {
    /// Removes jacket's own notes from an iPod. The music stays and counts as music from elsewhere from then on.
    public func forget(_ access: WriteAccess) throws {
        let lock = try PodLock(access.guid, folder: options.workFolder)
        defer { lock.release() }
        try access.confirm()
        _ = try options.backups.create(of: access.pod)
        for url in [RecordFile.url(access.pod.layout), Journal.url(access.pod.layout)] {
            options.step("forget \(url.lastPathComponent)")
            try DurableFiles.remove(url)
        }
        try DurableFiles.flushDrive(access.pod.layout.volume)
    }
}

/// Keeps two syncs from writing to one iPod, and a sync away from a disk that's being tested.
public final class PodLock: Sendable {
    private let fd: Int32
    public init(_ guid: FireWireGUID, folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fd = open(folder.appending(path: "\(guid).lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); throw SyncError.alreadyRunning }
    }
    public func release() { close(fd) }
}

extension WriteAccess {
    /// The gate, for a program that's about to use the iPod. If a power cut stopped a replacement of the database, it's
    /// finished here, but only if nothing else has the iPod to itself. Otherwise that stays for the next time.
    public static func checking(_ pod: Pod, lockingIn workFolder: URL) throws -> WriteAccess {
        do { return try checking(pod) } catch GateError.unfinishedReplacement {
            guard let guid = pod.guid, let lock = try? PodLock(guid, folder: workFolder) else { throw GateError.unfinishedReplacement }
            defer { lock.release() }
            return try checking(pod, finishing: true)
        }
    }
}

/// Keeps the Mac awake.
private final class WakeAssertion {
    private var id = IOPMAssertionID(0)
    init() { IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "jacket is syncing an iPod" as CFString, &id) }
    func release() { IOPMAssertionRelease(id) }
}
