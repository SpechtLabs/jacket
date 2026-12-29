import Foundation
import Observation
import PodDB
import PodDevice
import PodDiagnostics
import PodSync

/// The page about the iPod's health: looks, tests the disk, and keeps what someone read off the iPod's own screen.
@MainActor @Observable public final class Diagnostics {
    @ObservationIgnored private let backend: any Backend
    @ObservationIgnored private let store: ReadingStore

    public private(set) var report: Report?
    /// What it's looking at right now.
    public private(set) var stage: GatherStage?
    public private(set) var problem: String?
    /// The running test, and the kind of the last one.
    public private(set) var progress: ReadProgress?
    public private(set) var kind = ReadPlan.Kind.quick
    public private(set) var isTesting = false
    public private(set) var isCancelling = false
    /// A read never came back, and the disk still owes it. Nothing else may use the iPod until it's unplugged or answers.
    public private(set) var isStuck = false
    /// Whether the iPod in the report is on the cable.
    public private(set) var isConnected = false

    private var facts: Facts?
    private var pod: ConnectedPod?
    /// The iPod the facts belong to.
    private var factsID: String?
    /// Something happened to the iPod since the report was made.
    public private(set) var isOutdated = false
    @ObservationIgnored private var test: (any DiskTest)?
    @ObservationIgnored private var looking: Task<Void, Never>?

    /// Called with everything that was found out, each time.
    @ObservationIgnored var onFacts: ((Facts) -> Void)?

    init(backend: any Backend, store: ReadingStore) { self.backend = backend; self.store = store }

    public var isLooking: Bool { stage != nil }
    public var isBusy: Bool { isLooking || isTesting || isStuck }

    // MARK: Looking

    /// Another iPod, or none. The report of the last one stays until there's something newer to show.
    func connected(_ new: ConnectedPod?) {
        guard new?.id != pod?.id || (new == nil) == isConnected else { pod = new; return }
        pod = new
        isConnected = new != nil
        isStuck = false
        guard let new else {
            looking?.cancel()
            // A running test notices by itself, and then says that the iPod went away.
            return
        }
        isOutdated = true
        if new.id != factsID { facts = nil; report = nil; factsID = nil; progress = nil; problem = nil }
    }

    /// A sync changes what the report says about the music.
    func outdate() { isOutdated = true }
    func lookIfNeeded() { if pod != nil, !isBusy, report == nil && problem == nil || isOutdated { look() } }

    func look() {
        guard let pod, !isBusy else { return }
        stage = .identity
        problem = nil
        isOutdated = false
        looking = Task { [backend, store] in
            defer { stage = nil; looking = nil }
            do {
                var found = try await backend.gather(pod) { s in Task { @MainActor in if self.stage != nil { self.stage = s } } }
                // Unplugged or swapped in the meantime.
                guard !Task.isCancelled, self.pod?.id == pod.id else { isOutdated = true; return }
                // The result of the test still belongs to this disk.
                if factsID == pod.id { found.readTest = facts?.readTest }
                if let key = found.readingKey { found.readings = store.readings(of: key) }
                facts = found
                factsID = pod.id
                rebuild()
                onFacts?(found)
            } catch is CancellationError { isOutdated = true } catch { problem = Wording.sync(error) }
        }
    }

    private func rebuild() { report = facts.map(Report.init) }

    // MARK: Testing the disk

    public var hasMusic: Bool { facts?.files.contains { $0.size > 0 } ?? false }

    /// "The full test reads all 62.6 GB of music. That's about 50 minutes at the speed of the last test."
    public var fullEstimate: String {
        guard let facts else { return "" }
        let plan = facts.plan(.full), all = "The full test reads all \(Wording.size(plan.bytes)) of music."
        if let speed = facts.readTest?.averageSpeed, speed > 0 { return "\(all) That's about \(Wording.duration(plan.seconds(at: speed))) at the speed of the last test." }
        return "\(all) That's between \(Wording.duration(plan.seconds(at: 30e6))) and \(Wording.duration(plan.seconds(at: 12e6))), if the disk manages 12 to 30 MB/s, which is a guess. The quick test measures it."
    }

    func test(_ kind: ReadPlan.Kind) {
        guard let pod, let facts, !isBusy, hasMusic else { return }
        self.kind = kind
        problem = nil
        let test: any DiskTest
        do { test = try backend.readTest(facts.plan(kind), on: pod) } catch { problem = Wording.sync(error); return }
        self.test = test
        isTesting = true
        isCancelling = false
        progress = nil
        Task {
            let result = await test.run { p in Task { @MainActor in
                // Messages can overtake each other.
                if self.isTesting, p.elapsed >= self.progress?.elapsed ?? 0 { self.progress = p }
            } }
            self.test = nil
            isTesting = false
            progress = nil
            if factsID == pod.id { self.facts?.readTest = result; rebuild() }
            if test.isReading {
                isStuck = true
                while test.isReading { try? await Task.sleep(for: .milliseconds(500)) }
                isStuck = false
            }
        }
    }

    public func cancelTest() { isCancelling = true; test?.cancel() }

    // MARK: Values from the iPod's screen

    public var readings: [Reading] { facts?.readings ?? [] }
    /// Without the iPod's GUID there's nothing to file them under.
    public var canKeepReadings: Bool { facts?.readingKey != nil }

    public func add(_ reading: Reading) { keep(readings + [reading]) }
    public func remove(_ id: Reading.ID) { keep(readings.filter { $0.id != id }) }
    private func keep(_ list: [Reading]) {
        guard let key = facts?.readingKey else { return }
        do { try store.save(list, of: key); problem = nil } catch { problem = "The values couldn't be saved. \(error.localizedDescription)" }
        facts?.readings = store.readings(of: key)
        rebuild()
    }

    // MARK: Handing on

    /// Without anything that identifies this iPod, unless asked for.
    public func report(withPrivateData: Bool) -> Report? { withPrivateData ? report : report?.withoutPrivateData() }
    public var fileName: String { "iPod diagnostics \((report?.date ?? .now).formatted(.iso8601.year().month().day().dateSeparator(.dash)))" }
}

/// Keeps syncs away, also those of the command-line tool, for as long as the disk is being read.
private final class LockedTest: DiskTest, Sendable {
    private let test: ReadTest, lock: PodLock?
    init(_ test: ReadTest, _ lock: PodLock?) { self.test = test; self.lock = lock }
    var isReading: Bool { test.isReading }
    func cancel() { test.cancel() }
    func run(_ onProgress: @escaping @Sendable (ReadProgress) -> Void) async -> ReadTestResult {
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Testing an iPod's disk")
        let result = await test.run(onProgress)
        ProcessInfo.processInfo.endActivity(activity)
        Task.detached { [test, lock] in
            while test.isReading { try? await Task.sleep(for: .milliseconds(200)) }
            lock?.release()
        }
        return result
    }
}

extension LiveBackend {
    public func gather(_ expected: ConnectedPod, onStage: @escaping @Sendable (GatherStage) -> Void) async throws -> Facts {
        // A sync has the iPod to itself, also one from the command line.
        let lock = try FireWireGUID(expected.id).map { try PodLock($0, folder: workFolder) }
        defer { lock?.release() }
        return try await Facts.gather(try await DiskThread.run(limit: 60) { try pod(expected) }, ask: ask, onStage: onStage)
    }

    public func readTest(_ plan: ReadPlan, on expected: ConnectedPod) throws -> any DiskTest {
        let volume = expected.volume, lock = try FireWireGUID(expected.id).map { try PodLock($0, folder: workFolder) }
        return LockedTest(ReadTest(plan, reader: UncachedReader(volume: volume)) { DiskRegistry(behind: volume)?.counters }, lock)
    }

    /// Reading a file leaves a date on the iPod's disk otherwise.
    public static func leaveNoAccessDates() { DiskThread.leaveNoAccessDatesAnywhere() }
}
