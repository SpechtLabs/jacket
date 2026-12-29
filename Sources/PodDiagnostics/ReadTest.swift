import Darwin
import Foundation

public struct ReadError: Error, Sendable, Hashable {
    public var code: Int32
    public init(_ code: Int32) { self.code = code }
    public var isDeviceGone: Bool { [ENXIO, ENODEV, EBADF, ESTALE].contains(code) }
    var text: String { String(cString: strerror(code)) }
}

/// Reads parts of files. Called from one thread only, and may block for as long as the disk likes.
public protocol DiskReader: Sendable {
    /// Makes a file ready. Not timed.
    func open(_ file: TestFile) throws(ReadError)
    /// Reads from the file opened last; the number of bytes and the seconds it took. Fewer bytes than asked for mean the file ended.
    func read(offset: Int, length: Int, isJump: Bool) throws(ReadError) -> (bytes: Int, seconds: Double)
    func close()
}

/// How a read test went.
public struct ReadTestResult: Sendable, Codable, Hashable {
    public enum Ending: String, Sendable, Codable {
        case complete, cancelled
        /// The iPod went away.
        case disconnected
        /// A read didn't come back at all.
        case noAnswer
    }
    /// A piece of the scale.
    public struct Bin: Sendable, Codable, Hashable {
        public var bytes: Int64 = 0, seconds = 0.0
        /// The longest a single read of up to 1 MB took.
        public var slowest = 0.0
        public var failures = 0
        public var speed: Double? { seconds > 0 && bytes > 0 ? Double(bytes) / seconds : nil }
        public init() {}
        public init(bytes: Int64, seconds: Double, slowest: Double, failures: Int = 0) { self.bytes = bytes; self.seconds = seconds; self.slowest = slowest; self.failures = failures }
    }
    public struct Spot: Sendable, Codable, Hashable {
        public var path: String, offset: Int, length: Int
        /// Place on the scale, 0 to 1.
        public var place: Double
        public var seconds: Double
        /// What the same read took a second time. Nil if it wasn't repeated.
        public var again: Double?
        public init(path: String, offset: Int, length: Int, place: Double, seconds: Double, again: Double? = nil) { self.path = path; self.offset = offset; self.length = length; self.place = place; self.seconds = seconds; self.again = again }
    }
    public struct Unreadable: Sendable, Codable, Hashable {
        public var path: String, offset: Int, place: Double
        /// What macOS said.
        public var reason: String
        public init(path: String, offset: Int, place: Double, reason: String) { self.path = path; self.offset = offset; self.place = place; self.reason = reason }
    }
    public struct Jumps: Sendable, Codable, Hashable {
        /// Seconds for a small read somewhere else on the disk.
        public var median: Double, slowest: Double, count: Int
        public init(median: Double, slowest: Double, count: Int) { self.median = median; self.slowest = slowest; self.count = count }
    }

    public var kind: ReadPlan.Kind
    public var started: Date, seconds = 0.0
    public var ending = Ending.complete
    /// Bytes read, and the bytes of all music files.
    public var bytesRead: Int64 = 0, bytesPlanned: Int64, musicBytes: Int64
    public var filesTouched = 0, fileCount: Int
    /// Read speed over the scale: the disk from its beginning to its end, or the music in the order of the files.
    public var bins: [Bin]
    public var scale: Int64, isDiskMap: Bool
    /// Bytes per second, over all reads and in the middle.
    public var averageSpeed = 0.0, medianSpeed = 0.0
    public var unreadable: [Unreadable] = []
    /// Errors right before the iPod went away or stopped answering. A pulled cable gives the same ones, so they aren't
    /// counted as ``unreadable``.
    public var uncertainErrors = 0
    /// Files that ended before their size says.
    public var short: [String] = []
    public var slow: [Spot] = []
    /// Times a read took longer than ``ReadTest/stallLimit``, and the longest.
    public var stalls = 0, longestStall = 0.0
    public var jumps: Jumps?
    /// What macOS counted for this disk during the test.
    public var counters: DiskRegistry.Counters?

    public init(kind: ReadPlan.Kind, started: Date, bytesPlanned: Int64, musicBytes: Int64, fileCount: Int, bins: [Bin], scale: Int64, isDiskMap: Bool) {
        self.kind = kind; self.started = started; self.bytesPlanned = bytesPlanned; self.musicBytes = musicBytes; self.fileCount = fileCount
        self.bins = bins; self.scale = scale; self.isDiskMap = isDiskMap
    }

    public var unreadableFiles: [String] { var seen: Set<String> = []; return unreadable.map(\.path).filter { seen.insert($0).inserted } }
    /// Slow both times, so it wasn't the Mac doing something else.
    public var confirmedSlow: [Spot] { slow.filter { ($0.again ?? 0) >= $0.seconds / 4 && ($0.again ?? 0) >= ReadTest.slowSeconds / 2 } }
}

/// What a running test shows.
public struct ReadProgress: Sendable, Hashable {
    public var result: ReadTestResult
    /// Seconds since the test began, and seconds left if there's enough to tell.
    public var elapsed: Double, remaining: Double?
    /// The file being read, and since how long the current read is waiting.
    public var file: String?, waiting: Double
    public var isStalled: Bool { waiting >= ReadTest.stallLimit }
    /// Goes back over slow places at the end.
    public var isRepeating: Bool
    public var fraction: Double
    public init(result: ReadTestResult, elapsed: Double, remaining: Double?, file: String?, waiting: Double = 0, isRepeating: Bool = false, fraction: Double) {
        self.result = result; self.elapsed = elapsed; self.remaining = remaining; self.file = file; self.waiting = waiting; self.isRepeating = isRepeating; self.fraction = fraction
    }
}

/// A read test, real or invented.
public protocol DiskTest: Sendable {
    /// Can be used once.
    func run(_ onProgress: @escaping @Sendable (ReadProgress) -> Void) async -> ReadTestResult
    func cancel()
    /// Whether the disk still owes an answer, even after the test has ended.
    var isReading: Bool { get }
}

/// Reads music files and measures. Never writes.
///
/// The reading happens on a thread of its own. ``run(_:)`` watches it from outside, so a read that hangs can be shown,
/// and cancelling works at once even then. The hanging thread ends by itself when the disk answers or is unplugged.
public final class ReadTest: DiskTest, @unchecked Sendable {
    /// Seconds after which a read counts as hanging. Our own choice: a healthy disk answers within a tenth of a second.
    public static let stallLimit = 10.0
    /// A read of 1 MB is slow if it takes this long and also `slowFactor` times as long as the middle one. Our own choice.
    public static let slowSeconds = 0.5, slowFactor = 8.0
    static let binCount = 120
    /// Failing places per file before the test goes on with the next. Each costs a dying disk many attempts.
    static let failuresPerFile = 3
    static let repeats = 20

    private let plan: ReadPlan, reader: any DiskReader, counters: @Sendable () -> DiskRegistry.Counters?
    private let stallLimit: Double, giveUp: Double, tick: Double

    private let lock = NSLock()
    private var result: ReadTestResult
    private var isCancelled = false, isOver = false, threadIsAlive = false, isRepeating = false
    private var opStarted: UInt64?, file: String?, done = 0
    private var speeds = SpeedHistogram()
    private var candidates: [(chunk: ReadPlan.Chunk, seconds: Double)] = []
    private var began: UInt64 = 0
    /// How many errors there were when something could last be read.
    private var errorsBeforeLastRead = 0

    /// `giveUp`: seconds after which a hanging read ends the test.
    public init(_ plan: ReadPlan, reader: any DiskReader, giveUp: Double = 120, counters: @escaping @Sendable () -> DiskRegistry.Counters? = { nil }) {
        self.plan = plan; self.reader = reader; self.counters = counters; self.giveUp = giveUp
        stallLimit = min(Self.stallLimit, giveUp / 2); tick = min(0.25, giveUp / 10)
        result = ReadTestResult(kind: plan.kind, started: .now, bytesPlanned: plan.bytes, musicBytes: plan.musicBytes, fileCount: plan.files.count,
                                bins: Array(repeating: .init(), count: Self.binCount), scale: plan.scale, isDiskMap: plan.knowsPositions)
    }

    /// Whether the disk still owes an answer, even after the test has ended.
    public var isReading: Bool { lock.withLock { threadIsAlive } }

    /// Ends the test. What was measured so far is kept.
    public func cancel() { lock.withLock { isCancelled = true } }

    /// Runs the test and returns its result, also after ``cancel()``. Can be used once.
    public func run(_ onProgress: @escaping @Sendable (ReadProgress) -> Void = { _ in }) async -> ReadTestResult {
        let before = counters()
        lock.withLock { threadIsAlive = true; began = Self.now(); result.started = .now }
        DiskThread.start("jacket.read-test") { [self] in
            work()
            reader.close()
            lock.withLock { threadIsAlive = false; opStarted = nil }
        }
        await withTaskCancellationHandler {
            var cancelledAt: UInt64?
            while true {
                try? await Task.sleep(for: .seconds(tick))
                // A cancelled task doesn't sleep any more; the thread ends within one read, or is left behind.
                if Task.isCancelled { cancel(); await Task.detached { try? await Task.sleep(for: .milliseconds(20)) }.value }
                let (alive, cancelled, waiting) = lock.withLock { (threadIsAlive, isCancelled, opStarted.map { Self.seconds(since: $0) } ?? 0) }
                if !alive { break }
                if cancelled {
                    if cancelledAt == nil { cancelledAt = Self.now() }
                    if waiting > 1, Self.seconds(since: cancelledAt!) > 1 { lock.withLock { note(stall: waiting); isOver = true }; break }
                } else if waiting >= giveUp {
                    lock.withLock { note(stall: waiting); result.ending = .noAnswer; isOver = true }
                    break
                }
                onProgress(progress())
            }
        } onCancel: { cancel() }
        // After the disk hung, asking for its counters is still safe: they're macOS's own.
        let after = counters()
        return lock.withLock {
            isOver = true
            if isCancelled, result.ending == .complete, result.bytesRead < result.bytesPlanned { result.ending = .cancelled }
            if result.ending == .disconnected || result.ending == .noAnswer { dropLastErrors() }
            summarise()
            result.seconds = Self.seconds(since: began)
            if let before, let after { result.counters = after.since(before) }
            return result
        }
    }

    // MARK: Outside

    private func progress() -> ReadProgress {
        lock.withLock {
            summarise()
            let elapsed = Self.seconds(since: began), left = Double(result.bytesPlanned - result.bytesRead)
            var remaining: Double? = elapsed > 5 && result.averageSpeed > 0 ? left / result.averageSpeed : nil
            var fraction = result.bytesPlanned > 0 ? Double(result.bytesRead) / Double(result.bytesPlanned) : 1
            if let budget = plan.budget { remaining = min(remaining ?? budget, max(0, budget - elapsed)); fraction = max(fraction, min(elapsed / budget, 1)) }
            result.seconds = elapsed
            return ReadProgress(result: result, elapsed: elapsed, remaining: isRepeating ? nil : remaining, file: file, waiting: opStarted.map { Self.seconds(since: $0) } ?? 0, isRepeating: isRepeating, fraction: min(fraction, 1))
        }
    }

    /// A cable that comes off gives errors before macOS notices that the disk is gone. So neither the errors since the last
    /// successful read nor those in the file read last say anything about the disk.
    private func dropLastErrors() {
        let all = result.unreadable
        result.unreadable = all.prefix(errorsBeforeLastRead).filter { isRepeating || $0.path != file }
        result.uncertainErrors = all.count - result.unreadable.count
        for i in result.bins.indices { result.bins[i].failures = 0 }
        for u in result.unreadable { result.bins[bin(u.place)].failures += 1 }
    }

    private func bin(_ place: Double) -> Int { min(Int(place * Double(Self.binCount)), Self.binCount - 1) }

    private func summarise() {
        let bytes = result.bins.reduce(0) { $0 + $1.bytes }, seconds = result.bins.reduce(0) { $0 + $1.seconds }
        result.averageSpeed = seconds > 0 ? Double(bytes) / seconds : 0
        result.medianSpeed = speeds.median ?? 0
        let limit = slowLimit
        let again = Dictionary(result.slow.map { ("\($0.path)#\($0.offset)", $0.again) }, uniquingKeysWith: { a, _ in a })
        result.slow = candidates.filter { $0.seconds >= limit }.map { c in
            let f = plan.files[c.chunk.file]
            return .init(path: f.path, offset: c.chunk.offset, length: c.chunk.length, place: plan.place(c.chunk), seconds: c.seconds, again: again["\(f.path)#\(c.chunk.offset)"] ?? nil)
        }
    }

    private var slowLimit: Double { speeds.median.map { max(Self.slowSeconds, Double(ReadPlan.step) / $0 * Self.slowFactor) } ?? Self.slowSeconds }

    // MARK: On the thread

    private func work() {
        var opened = -1
        /// Opens the chunk's file if it isn't yet. False if it can't be read.
        func ready(_ c: ReadPlan.Chunk) -> Bool {
            if opened == c.file { return true }
            opened = -1
            lock.withLock { file = plan.files[c.file].path }
            do { try timed { () throws(ReadError) in try reader.open(plan.files[c.file]) }; opened = c.file; return true } catch { fail(c, error); return false }
        }

        // Wakes a sleeping disk, so that spinning up isn't taken for slowness.
        if let first = plan.jumps.first, ready(first) { _ = try? timed { () throws(ReadError) in try reader.read(offset: first.offset, length: first.length, isJump: true) } }
        var times: [Double] = []
        for c in plan.jumps.dropFirst() {
            if shouldStop { return }
            guard ready(c) else { continue }
            do { times.append(try timed { () throws(ReadError) in try reader.read(offset: c.offset, length: c.length, isJump: true) }.seconds) } catch { fail(c, error) }
        }
        times.sort()
        if times.count >= 10 { lock.withLock { result.jumps = .init(median: times[times.count / 2], slowest: times.last!, count: times.count) } }

        var failures: [Int: Int] = [:], touched: Set<Int> = []
        for f in lock.withLock({ Set(result.unreadable.map(\.path)) }) { if let i = plan.files.firstIndex(where: { $0.path == f }) { failures[i] = 1 } }
        for c in plan.chunks {
            if shouldStop { return }
            if let budget = plan.budget, Self.seconds(since: began) >= budget { break }
            if failures[c.file, default: 0] >= Self.failuresPerFile { continue }
            guard ready(c) else { failures[c.file] = Self.failuresPerFile; continue }
            do {
                let (bytes, seconds) = try timed { () throws(ReadError) in try reader.read(offset: c.offset, length: c.length, isJump: false) }
                touched.insert(c.file)
                lock.withLock {
                    guard !isOver else { return }
                    let bin = bin(plan.place(c))
                    result.bins[bin].bytes += Int64(bytes); result.bins[bin].seconds += seconds; result.bins[bin].slowest = max(result.bins[bin].slowest, seconds)
                    result.bytesRead += Int64(bytes); result.filesTouched = touched.count
                    // Short pieces at the end of a file say little about speed.
                    if bytes >= ReadPlan.step / 2, seconds > 0 { speeds.add(Double(bytes) / seconds) }
                    if seconds >= Self.slowSeconds, candidates.count < 5000 { candidates.append((c, seconds)) }
                    if bytes < c.length, result.short.last != plan.files[c.file].path { result.short.append(plan.files[c.file].path) }
                }
            } catch {
                failures[c.file, default: 0] += 1
                fail(c, error)
            }
        }

        // Once more over the slowest places, which are out of the disk's own memory by now.
        let limit = lock.withLock { isRepeating = true; return slowLimit }
        for (chunk, seconds) in lock.withLock({ candidates }).sorted(by: { $0.seconds > $1.seconds }).prefix(Self.repeats) where seconds >= limit {
            if shouldStop { return }
            opened = -1
            guard ready(chunk), let again = try? timed({ () throws(ReadError) in try reader.read(offset: chunk.offset, length: chunk.length, isJump: false) }) else { continue }
            lock.withLock {
                guard !isOver else { return }
                summarise()
                if let i = result.slow.firstIndex(where: { $0.path == plan.files[chunk.file].path && $0.offset == chunk.offset }) { result.slow[i].again = again.seconds }
            }
        }
    }

    private var shouldStop: Bool { lock.withLock { isCancelled || isOver || result.ending != .complete } }

    private func fail(_ c: ReadPlan.Chunk, _ error: ReadError) {
        lock.withLock {
            guard !isOver else { return }
            if error.isDeviceGone { result.ending = .disconnected; return }
            result.unreadable.append(.init(path: plan.files[c.file].path, offset: c.offset, place: plan.place(c), reason: error.text))
            result.bins[bin(plan.place(c))].failures += 1
        }
    }

    /// Lets the outside see how long the current operation takes.
    private func timed<T>(_ body: () throws(ReadError) -> T) throws(ReadError) -> T {
        lock.withLock { opStarted = Self.now() }
        defer {
            lock.withLock {
                if let s = opStarted, !isOver, Self.seconds(since: s) >= stallLimit { note(stall: Self.seconds(since: s)) }
                opStarted = nil
            }
        }
        let out = try body()
        // Opening a file proves nothing: macOS may still know it from before.
        if T.self != Void.self { lock.withLock { errorsBeforeLastRead = result.unreadable.count } }
        return out
    }

    private func note(stall seconds: Double) {
        if seconds >= stallLimit { result.stalls += 1 }
        result.longestStall = max(result.longestStall, seconds)
    }

    private static func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
    private static func seconds(since t: UInt64) -> Double { Double(now() &- t) / 1e9 }
}

/// Finds the middle of many speeds without keeping them: steps of 5 percent.
struct SpeedHistogram {
    private var counts = [Int](repeating: 0, count: 400), total = 0
    mutating func add(_ speed: Double) {
        counts[min(max(Int(log(max(speed, 1000) / 1000) / log(1.05)), 0), counts.count - 1)] += 1
        total += 1
    }
    var median: Double? {
        guard total > 0 else { return nil }
        var seen = 0
        for (i, n) in counts.enumerated() { seen += n; if seen * 2 >= total { return 1000 * pow(1.05, Double(i) + 0.5) } }
        return nil
    }
}

/// Reads from the disk itself: neither from the Mac's memory nor into it.
public final class UncachedReader: DiskReader, @unchecked Sendable {
    private let volume: URL
    /// The disk the volume was on at first. An empty mount point looks like a missing file otherwise.
    private let device: dev_t?
    // Used by the test's thread only.
    private var fd: Int32 = -1
    private let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: ReadPlan.step, alignment: 16384)

    public init(volume: URL) { self.volume = volume; device = Self.device(volume) }
    deinit { close(); buffer.deallocate() }

    private static func device(_ url: URL) -> dev_t? { var s = stat(); return stat(url.path, &s) == 0 ? s.st_dev : nil }
    private func failure(_ code: Int32) -> ReadError { device != nil && Self.device(volume) == device ? ReadError(code) : ReadError(ENXIO) }

    public func open(_ file: TestFile) throws(ReadError) {
        close()
        fd = Darwin.open(volume.appending(path: file.path).path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw failure(errno) }
        _ = fcntl(fd, F_NOCACHE, 1)
        _ = fcntl(fd, F_RDAHEAD, 0)
        // F_NOCACHE still takes what's in memory already, for example after a sync. This drops it. Nothing was changed, so nothing is written.
        if file.size > 0, let map = mmap(nil, file.size, PROT_READ, MAP_SHARED, fd, 0), map != MAP_FAILED {
            msync(map, file.size, MS_INVALIDATE)
            munmap(map, file.size)
        }
    }

    public func read(offset: Int, length: Int, isJump _: Bool) throws(ReadError) -> (bytes: Int, seconds: Double) {
        let started = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        var done = 0
        while done < min(length, buffer.count) {
            let n = pread(fd, buffer.baseAddress! + done, min(length, buffer.count) - done, off_t(offset + done))
            if n < 0 { if errno == EINTR { continue }; throw failure(errno) }
            if n == 0 { break }
            done += n
        }
        return (done, Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - started) / 1e9)
    }

    public func close() { if fd >= 0 { Darwin.close(fd); fd = -1 } }
}
