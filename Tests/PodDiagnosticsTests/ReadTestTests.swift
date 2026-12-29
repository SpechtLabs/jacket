import Foundation
import os
@testable import PodDiagnostics
import Testing

/// A disk that behaves as told. Time is made up, except for hanging, which is real.
final class FakeDisk: DiskReader, @unchecked Sendable {
    enum Behaviour { case speed(Double), error(Int32), hang(DispatchSemaphore) }
    private let lock = NSLock()
    private var current = "", reads = 0
    let behaviour: @Sendable (String, Int, Int) -> Behaviour
    /// Gets the path, the offset and how often this place was read before.
    init(_ behaviour: @escaping @Sendable (String, Int, Int) -> Behaviour) { self.behaviour = behaviour }
    private var seen: [String: Int] = [:]
    var count: Int { lock.withLock { reads } }

    func open(_ file: TestFile) throws(ReadError) { lock.withLock { current = file.path } }
    func read(offset: Int, length: Int, isJump: Bool) throws(ReadError) -> (bytes: Int, seconds: Double) {
        let (path, before) = lock.withLock { () -> (String, Int) in
            reads += 1
            let key = "\(current)#\(offset)#\(isJump)"
            defer { seen[key, default: 0] += 1 }
            return (current, seen[key] ?? 0)
        }
        if isJump { return (length, 0.02) }
        switch behaviour(path, offset, before) {
        case .speed(let s): return (length, Double(length) / s)
        case .error(let e): throw ReadError(e)
        case .hang(let s): s.wait(); return (length, 1)
        }
    }
    func close() {}
}

@Suite struct ReadTestTests {
    private let mb = 1 << 20
    private func files(_ n: Int, size: Int = 5 << 20) -> [TestFile] { (0..<n).map { TestFile(path: "F\($0)", size: size, position: Int64($0) * Int64(size)) } }
    private func full(_ files: [TestFile]) -> ReadPlan { ReadPlan(.full, files: files, diskSize: files.reduce(0) { $0 + Int64($1.size) }) }

    @Test func fullPlanReadsEveryByteOnce() {
        var list = files(7)
        list.append(TestFile(path: "short", size: 3, position: 900 << 20)); list.append(TestFile(path: "empty", size: 0, position: 901 << 20)); list.append(TestFile(path: "odd", size: 2 * mb + 1, position: 1 << 30))
        let p = ReadPlan(.full, files: list.shuffled(), diskSize: 2 << 30)
        #expect(p.bytes == list.reduce(0) { $0 + Int64($1.size) }); #expect(p.knowsPositions)
        let places = p.chunks.map(p.place)
        #expect(places == places.sorted()); #expect(places.allSatisfy { (0...1).contains($0) })
        #expect(ReadPlan(.full, files: [], diskSize: nil).bytes == 0)
    }

    @Test func quickPlanCoversTheWholeDiskEvenIfItEndsEarly() {
        let list = files(2000, size: 8 << 20), p = ReadPlan(.quick, files: list, diskSize: 2000 * 8 << 20)
        #expect(p.bytes < p.musicBytes / 5); #expect(p.jumps.count == 100)
        for part in [p.chunks.count / 8, p.chunks.count] {
            let hit = Set(p.chunks.prefix(part).map { Int(p.place($0) * 32) })
            #expect(hit.count >= 32, "only \(hit.count) of 32 parts after \(part) chunks")
        }
        #expect(p.chunks.allSatisfy { $0.offset + $0.length <= list[0].size && $0.length > 0 && $0.offset % (1 << 20) == 0 })
        // Little music is read completely; without positions the scale is the music.
        let small = ReadPlan(.quick, files: files(3).map { TestFile(path: $0.path, size: $0.size, position: nil) }, diskSize: 1 << 30)
        #expect(small.bytes == small.musicBytes); #expect(!small.knowsPositions); #expect(small.scale == small.musicBytes)
    }

    @Test func aGoodDisk() async {
        let r = await ReadTest(full(files(10)), reader: FakeDisk { _, _, _ in .speed(25e6) }).run()
        #expect(r.ending == .complete); #expect(r.bytesRead == Int64(50 * mb)); #expect(r.unreadable.isEmpty); #expect(r.slow.isEmpty); #expect(r.filesTouched == 10)
        #expect(abs(r.averageSpeed - 25e6) < 1); #expect(abs(r.medianSpeed / 25e6 - 1) < 0.06); #expect(r.jumps?.median == 0.02)
    }

    @Test func errorsNameTheFileAndDontEndTheTest() async {
        let disk = FakeDisk { path, offset, _ in path == "F3" ? .error(EIO) : path == "F5" && offset == 1 << 20 ? .error(EIO) : .speed(25e6) }
        let r = await ReadTest(full(files(10)), reader: disk).run()
        #expect(r.ending == .complete); #expect(r.unreadableFiles == ["F3", "F5"]); #expect(r.unreadable.count == 4, "a bad file is left alone after three places")
        #expect(r.bytesRead == Int64(44 * mb)); #expect(r.bins.reduce(0) { $0 + $1.failures } == 4); #expect(r.unreadable[0].reason == "Input/output error")
    }

    @Test func slowPlacesAreReadTwice() async {
        let disk = FakeDisk { path, offset, before in path == "F2" && offset == 0 ? .speed(0.5e6) : path == "F7" && offset == 0 && before == 0 ? .speed(0.5e6) : .speed(25e6) }
        let r = await ReadTest(full(files(10)), reader: disk).run()
        #expect(r.slow.map(\.path).sorted() == ["F2", "F7"]); #expect(r.confirmedSlow.map(\.path) == ["F2"]); #expect(r.bytesRead == Int64(50 * mb), "a second reading doesn't count")
    }

    @Test func anEvenlySlowDiskHasNoSlowPlaces() async {
        let r = await ReadTest(full(files(4)), reader: FakeDisk { _, _, _ in .speed(1.5e6) }).run()
        #expect(r.slow.isEmpty); #expect(abs(r.averageSpeed - 1.5e6) < 1)
    }

    @Test func pullingTheCableEndsIt() async {
        let r = await ReadTest(full(files(10)), reader: FakeDisk { path, _, _ in path == "F4" ? .error(ENXIO) : .speed(25e6) }).run()
        #expect(r.ending == .disconnected); #expect(r.unreadable.isEmpty); #expect(r.bytesRead == Int64(20 * mb))
    }

    /// macOS says "input/output error" for a while before it notices that the disk is gone.
    @Test func aPulledCableLeavesNoUnreadableSongs() async {
        let test = ReadTest(full(files(10)), reader: FakeDisk { path, offset, _ in
            switch path { case "F1": offset == 0 ? .error(EIO) : .speed(25e6); case "F4": offset < 2 << 20 ? .speed(25e6) : .error(EIO); case "F5": .error(EIO); case "F6": .error(ENXIO); default: .speed(25e6) }
        })
        let r = await test.run()
        #expect(r.ending == .disconnected)
        // The bad place in F1 is real: the disk went on reading after it.
        #expect(r.unreadableFiles == ["F1"]); #expect(r.uncertainErrors == 6); #expect(r.bins.reduce(0) { $0 + $1.failures } == 1)
    }

    /// The disk hangs in a file it had just given errors for.
    @Test func aHangingDiskLeavesNoUnreadableSongs() async {
        let gate = DispatchSemaphore(value: 0)
        let test = ReadTest(full(files(4)), reader: FakeDisk { path, offset, _ in path != "F2" ? .speed(25e6) : offset == 0 ? .error(EIO) : offset == 1 << 20 ? .speed(25e6) : .hang(gate) }, giveUp: 0.5)
        let r = await test.run()
        #expect(r.ending == .noAnswer); #expect(r.unreadable.isEmpty); #expect(r.uncertainErrors == 1)
        gate.signal(); gate.signal(); gate.signal()
    }

    @Test func cancellingWorksWhileTheDiskHangs() async {
        let gate = DispatchSemaphore(value: 0), test = ReadTest(full(files(10)), reader: FakeDisk { path, _, _ in path == "F2" ? .hang(gate) : .speed(25e6) })
        let started = Date.now
        let r = await test.run { if $0.waiting > 0.3 { test.cancel() } }
        #expect(r.ending == .cancelled); #expect(r.bytesRead == Int64(10 * mb)); #expect(Date.now.timeIntervalSince(started) < 10); #expect(test.isReading, "the thread is still in there")
        for _ in 0..<20 { gate.signal() }
        for _ in 0..<100 where test.isReading { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(!test.isReading, "and ends when the disk answers")
    }

    @Test func cancellingTheTaskWorksToo() async {
        let gate = DispatchSemaphore(value: 0), test = ReadTest(full(files(10)), reader: FakeDisk { path, _, _ in path == "F2" ? .hang(gate) : .speed(25e6) })
        let task = Task { await test.run() }
        try? await Task.sleep(for: .milliseconds(300))
        task.cancel()
        #expect(await task.value.ending == .cancelled)
        for _ in 0..<20 { gate.signal() }
    }

    @Test func aDiskThatNeverAnswersEndsTheTest() async {
        let gate = DispatchSemaphore(value: 0), stalled = OSAllocatedUnfairLock(initialState: 0.0)
        // Long enough for a busy Mac to report the wait in between.
        let r = await ReadTest(full(files(3)), reader: FakeDisk { path, _, _ in path == "F1" ? .hang(gate) : .speed(25e6) }, giveUp: 3).run { p in stalled.withLock { $0 = max($0, p.waiting) } }
        #expect(r.ending == .noAnswer); #expect(r.stalls == 1); #expect(r.longestStall >= 3); #expect(stalled.withLock { $0 } > 0.3); #expect(r.bytesRead == Int64(5 * mb))
        for _ in 0..<20 { gate.signal() }
    }

    @Test func workThatHangsDoesntHoldUpTheRest() async throws {
        let gate = DispatchSemaphore(value: 0)
        await #expect(throws: NoAnswer(seconds: 0.2)) { try await DiskThread.run(limit: 0.2) { gate.wait() } }
        let task = Task { try await DiskThread.run(limit: 60) { gate.wait() } }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        gate.signal(); gate.signal()
        #expect(try await DiskThread.run(limit: 5) { 7 } == 7)
    }
}
