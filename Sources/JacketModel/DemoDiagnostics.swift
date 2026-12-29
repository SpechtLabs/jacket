import Foundation
import PodDevice
import PodDiagnostics
import PodSync

/// Invented health for the invented iPod. The test is the real one on an invented disk.
extension DemoBackend {
    static let diskSize: Int64 = 160_041_885_696
    /// Where the invented disk is worn, and the two songs that can't be read any more.
    static let wornPlaces = 0.2905...0.2985, brokenSongs = [2012, 2018]

    /// Invented, but it ends like the ones of a silver classic of 2009.
    static let serialNumber = "XX023DEM9ZS"

    private var isWorn: Bool { scene == .wornDisk }

    public func gather(_ pod: ConnectedPod, onStage: @escaping @Sendable (GatherStage) -> Void) async throws -> Facts {
        for s in GatherStage.allCases { onStage(s); try await Task.sleep(for: .milliseconds(scene == .diskTest || scene == .healthyDisk || scene == .wornDisk || scene == .littleKnown ? 5 : 300)) }
        let state = pod.state, tracks = state?.tracks ?? [], isOther = pod.model.family != .classic, isLittle = scene == .littleKnown || isOther, capabilities = pod.model.generation.capabilities
        let info = SysInfo(values: ["SerialNumber": Self.serialNumber, "FireWireGUID": pod.id, "UpdaterFamilyID": "35", "BuildID": isWorn ? "9.0.3" : "9.0.4", "VisibleBuildID": isWorn ? "2.0.3" : "2.0.4",
                                    "RAM": "64", "MaxTracks": "65534", "BatteryPollInterval": "30", "CorruptDataPartition": "false", "ForcedDiskMode": "false"])
        let size = isOther ? Int64((pod.model.gigabytes ?? 8) * 1e9) : Self.diskSize
        var counters = DiskRegistry.Counters()
        counters.bytesRead = 212_000_000
        if isWorn { counters.readRetries = 14 }
        let usb = DiskRegistry.USB(vendorID: 0x05AC, productID: 0x1261, serialNumber: pod.id, linkSpeed: 480_000_000, available: 500, hubs: isLittle ? ["USB2.0 Hub"] : [])
        let registry = DiskRegistry(usb: usb, size: size, sectorSize: 4096, scheme: "Apple_partition_scheme",
                                    partitions: [.init(name: "", content: "Apple_partition_map", start: 4096, size: 258_048), .init(name: "firmware", content: "Apple_MDFW", start: 262_144, size: 134_217_728),
                                                 .init(name: "disk", content: "Apple_HFS", start: 134_479_872, size: max(size - 134_479_872, 0))], counters: isLittle ? nil : counters)
        var music = MusicFacts(databaseVersion: 0x30, sections: [4, 8, 1, 3, 2, 5], signature: capabilities?.signature == PodCapabilities.Signature.none ? .notNeeded : .valid, songs: tracks.count, bytes: tracks.reduce(0) { $0 + Int64($1.size) }, fromJacket: state?.jacketTracks.count ?? 0, playlists: 3)
        music.withPicture = max(tracks.count - 96, 0)
        music.lastSync = state?.lastSync; music.lastAdded = state?.lastSync; music.lastPlayed = .now.addingTimeInterval(-86400)
        if isWorn { music.short = [tracks[31]].map { "\($0.artist) - \($0.title) (\($0.path))" } }
        var f = Facts(name: pod.name, volumePath: pod.volume.path, fileSystem: "HFS+", capacity: state?.capacity ?? 159_900_000_000, free: state?.freeSpace ?? 159_600_000_000, clusterSize: 4096, guid: pod.id, order: isLittle ? nil : "C293",
                      sysInfo: isLittle ? .missing("the request failed (0xe00002eb)") : .found(info), registry: registry, music: state == nil || scene == .littleKnown ? .missing("there's no music database, as after a restore") : .found(music))
        f.isJournaled = true
        // Another one with `--ipod`.
        f.inventedModel = pod.model == PodModel(orderNumber: "C293") ? nil : pod.model
        // One song after the other, with the free space at the end of the disk.
        var at: Int64 = 400_000_000
        f.files = scene == .littleKnown ? [] : tracks.enumerated().map { i, t in defer { at += Int64(t.size) }; return TestFile(path: "iPod_Control/Music/F\(i % 50 < 10 ? "0" : "")\(i % 50)/S\(1000 + i).m4a", size: t.size, position: at) }
        return f
    }

    public func readTest(_ plan: ReadPlan, on pod: ConnectedPod) throws -> any DiskTest {
        InventedTest(plan, isWorn: isWorn, pause: scene == .healthyDisk || scene == .wornDisk ? nil : scene == .diskTest ? 0.02 : 0.004)
    }

    /// Two readings of the worn disk, a good month apart.
    static func readings(now: Date) -> [Reading] {
        [Reading(date: now.addingTimeInterval(-38 * 86400), retracts: 611, reallocs: 3, pending: 0, hours: 1874, startStops: 40_210, temperature: 27, coldest: 9, hottest: 51),
         Reading(date: now.addingTimeInterval(-3600), retracts: 623, reallocs: 11, pending: 8, hours: 1896, startStops: 40_655, temperature: 29, coldest: 9, hottest: 51, millivolts: 4082, hoursPlayed: 21)]
    }
}

/// Makes up the time each read takes, so that a test of a minute can be over at once.
private final class InventedDisk: DiskReader, @unchecked Sendable {
    private let plan: ReadPlan, isWorn: Bool, pause: Double?
    // Used by the test's thread only.
    private var file: TestFile?, random = DemoBackend.Random("disk"), broken: Set<String>
    private let lock = NSLock()
    private var spent = 0.0
    var seconds: Double { lock.withLock { spent } }

    init(_ plan: ReadPlan, isWorn: Bool, pause: Double?) {
        self.plan = plan; self.isWorn = isWorn; self.pause = pause
        broken = isWorn ? Set(DemoBackend.brokenSongs.filter(plan.files.indices.contains).map { plan.files[$0].path }) : []
    }
    func open(_ file: TestFile) { self.file = file }
    func close() {}
    func read(offset: Int, length: Int, isJump: Bool) throws(ReadError) -> (bytes: Int, seconds: Double) {
        if let pause { Thread.sleep(forTimeInterval: pause) }
        guard let file else { throw ReadError(EIO) }
        if !isJump, broken.contains(file.path), offset >= file.size / 2 { throw ReadError(EIO) }
        let place = Double((file.position ?? 0) + Int64(offset)) / Double(plan.scale)
        var time = isJump ? Double.random(in: 0.011...0.029, using: &random) : Double(length) / ((31e6 - 13e6 * place) * Double.random(in: 0.93...1.05, using: &random))
        if isWorn, !isJump, DemoBackend.wornPlaces.contains(place) { time *= offset >> 20 == 3 && Int(file.size) % 3 == 0 ? Double.random(in: 14...48, using: &random) : Double.random(in: 1.5...3, using: &random) }
        lock.withLock { spent += time }
        return (length, time)
    }
}

private final class InventedTest: DiskTest, Sendable {
    private let test: ReadTest, disk: InventedDisk, bytes: Int64
    init(_ plan: ReadPlan, isWorn: Bool, pause: Double?) {
        disk = InventedDisk(plan, isWorn: isWorn, pause: pause)
        test = ReadTest(plan, reader: disk)
        bytes = plan.bytes
    }
    var isReading: Bool { test.isReading }
    func cancel() { test.cancel() }
    func run(_ onProgress: @escaping @Sendable (ReadProgress) -> Void) async -> ReadTestResult {
        var r = await test.run { [disk, bytes] p in
            var p = p
            p.elapsed = disk.seconds; p.result.seconds = p.elapsed
            p.remaining = p.result.averageSpeed > 0 ? Double(bytes - p.result.bytesRead) / p.result.averageSpeed : nil
            onProgress(p)
        }
        r.seconds = disk.seconds
        var c = DiskRegistry.Counters()
        c.bytesRead = Int(r.bytesRead); c.readRetries = r.unreadable.isEmpty ? 0 : 31; c.readErrors = r.unreadable.count
        r.counters = c
        return r
    }
}
