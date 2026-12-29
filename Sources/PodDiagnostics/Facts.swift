import Darwin
import Foundation
import PodDB
import PodDevice
import PodSync

/// Something that may not be there, with the reason.
public enum Lookup<Value: Sendable & Hashable>: Sendable, Hashable {
    case found(Value)
    case missing(String)
    public var value: Value? { if case .found(let v) = self { v } else { nil } }
    public var reason: String? { if case .missing(let r) = self { r } else { nil } }
}

/// What the music databases and folders of an iPod say.
public struct MusicFacts: Sendable, Hashable {
    public enum Signature: Sendable, Hashable { case valid, wrong, unchecked(String)
        /// The iPod doesn't check.
        case notNeeded
    }
    public struct Unused: Sendable, Hashable { public var paths: [String], bytes: Int; public init(paths: [String], bytes: Int) { self.paths = paths; self.bytes = bytes } }

    public var databaseVersion: Int, sections: [Int], signature: Signature
    /// Nil if reading and writing the database gives every byte back, otherwise why not.
    public var writeProblem: String?
    public var songs: Int, bytes: Int64, fromJacket: Int, playlists: Int
    /// "Artist - Title (path)", for songs in the list.
    public var missing: [String] = [], empty: [String] = [], short: [String] = [], otherSize: [String] = []
    public var unused = Unused(paths: [], bytes: 0)
    public var pictureProblems: [String] = [], withPicture = 0
    public var lastPlayed: Date?, lastAdded: Date?, lastSync: Date?
    /// Files of a sync that was cut off, and half-written files with jacket's temporary name.
    public var leftovers: [String] = []
    public init(databaseVersion: Int, sections: [Int], signature: Signature, songs: Int, bytes: Int64, fromJacket: Int, playlists: Int) {
        self.databaseVersion = databaseVersion; self.sections = sections; self.signature = signature
        self.songs = songs; self.bytes = bytes; self.fromJacket = fromJacket; self.playlists = playlists
    }
}

/// Everything a report is made from. Collected once; read tests and typed-in values are added later.
public struct Facts: Sendable, Hashable {
    public var date: Date
    public var name: String, volumePath: String
    /// "HFS+" and so on, as macOS names it.
    public var fileSystem: String
    public var isJournaled = false, isReadOnly = false
    public var capacity: Int64, free: Int64, clusterSize: Int
    public var guid: String?
    /// Order number without its first letter.
    public var order: String?
    /// The iPod's own description, asked live, and the copies on its disk.
    public var sysInfo: Lookup<SysInfo>, storedSysInfo: SysInfo?, sysInfoText: [String: String]
    public var registry: DiskRegistry?
    public var music: Lookup<MusicFacts>
    public var hasRockbox = false
    public var files: [TestFile] = []
    public var readTest: ReadTestResult?
    public var readings: [Reading] = []

    public init(date: Date = .now, name: String, volumePath: String, fileSystem: String, capacity: Int64, free: Int64, clusterSize: Int, guid: String?, order: String?,
                sysInfo: Lookup<SysInfo>, storedSysInfo: SysInfo? = nil, sysInfoText: [String: String] = [:], registry: DiskRegistry?, music: Lookup<MusicFacts>) {
        self.date = date; self.name = name; self.volumePath = volumePath; self.fileSystem = fileSystem; self.capacity = capacity; self.free = free; self.clusterSize = clusterSize
        self.guid = guid; self.order = order; self.sysInfo = sysInfo; self.storedSysInfo = storedSysInfo; self.sysInfoText = sysInfoText; self.registry = registry; self.music = music
    }

    /// The live description, or the copy on the disk.
    var info: SysInfo? { sysInfo.value ?? storedSysInfo }
    public var serial: String? { info?["SerialNumber"] ?? sysInfoText["pszSerialNumber"].flatMap { $0.isEmpty ? nil : $0 } }
    /// The model of an invented iPod.
    public var inventedModel: PodModel?
    /// Told the same way as everywhere in jacket. If that leaves the generation of a classic open, the kind of hardware settles it.
    public var model: PodModel {
        if let inventedModel { return inventedModel }
        var m = PodModel.identify(usbProduct: usbProduct, orderNumber: order, serialNumber: serial)
        if m.generation == .classicAny || m.generation == .unknown && usbProduct == nil, let family = info?.number("UpdaterFamilyID"), let g = ClassicFirmware.generations[family] { m.generation = g }
        return m
    }
    /// Nil without a USB device, 0 for one that isn't Apple's.
    var usbProduct: Int? { registry?.usb.map { $0.vendorID == USBIdentity.apple ? $0.productID : 0 } }

    /// Key under which readings of this iPod are kept.
    public var readingKey: String? { guid }

    public func plan(_ kind: ReadPlan.Kind) -> ReadPlan { ReadPlan(kind, files: files, diskSize: registry?.size ?? (capacity > 0 ? capacity : nil)) }
}

public enum GatherStage: String, Sendable, CaseIterable { case identity, disk, music, files
    public var text: String {
        switch self {
        case .identity: "Asking the iPod what it is"
        case .disk: "Looking at its disk"
        case .music: "Comparing the list of songs with the files"
        case .files: "Finding out where the songs are on the disk"
        }
    }
}

extension Facts {
    public static let askThePod: @Sendable (URL) -> Lookup<SysInfo> = { volume in
        do throws(SysInfoFailure) { return .found(try DiskRegistry.readSysInfo(behind: volume)) } catch { return .missing(error.description) }
    }

    /// Looks at an iPod. Reads only, and leaves no access dates behind. Blocks, so it runs on a thread of its own;
    /// a disk that doesn't answer ends a step with "not available" and not the whole diagnosis.
    ///
    /// This is the only place that sends the iPod a request of jacket's own, so call it only when somebody asked for a
    /// diagnosis, and hold the iPod's ``PodLock`` meanwhile. `ask` is the request, for tests.
    public static func gather(_ pod: Pod, readings: [Reading] = [], limit: Double = 600, ask: @escaping @Sendable (URL) -> Lookup<SysInfo> = Facts.askThePod, onStage: @escaping @Sendable (GatherStage) -> Void = { _ in }) async throws -> Facts {
        /// Runs a step; nil if the disk doesn't answer.
        func step<T: Sendable>(_ s: GatherStage, limit: Double, _ work: @escaping @Sendable () -> T) async throws -> T? {
            onStage(s)
            do { return try await DiskThread.run(limit: limit, work) } catch is NoAnswer { return nil }
        }
        let volume = pod.layout.volume
        let live: Lookup<SysInfo> = try await step(.identity, limit: 30) { ask(volume) } ?? .missing("the iPod didn't answer within 30 seconds")

        struct Disk: Sendable { var registry: DiskRegistry?, stored: SysInfo?, text: [String: String], fs: (type: String, journaled: Bool, cluster: Int), rockbox: Bool }
        let disk = try await step(.disk, limit: 60) {
            var fs = statfs()
            _ = statfs(volume.path, &fs)
            let type = withUnsafeBytes(of: fs.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let device = pod.layout.device
            return Disk(registry: DiskRegistry(behind: volume), stored: (try? Data(contentsOf: device.appending(path: "SysInfoExtended"))).flatMap(SysInfo.init(parsing:)),
                        text: parseSysInfoText((try? String(contentsOf: device.appending(path: "SysInfo"), encoding: .utf8)) ?? ""),
                        fs: (type, fs.f_flags & UInt32(MNT_JOURNALED) != 0, Int(fs.f_bsize)), rockbox: FileManager.default.fileExists(atPath: volume.appending(path: ".rockbox").path))
        }
        let music: Lookup<MusicFacts> = pod.isBlank ? .missing("the disk has no iPod folders") : try await step(.music, limit: limit) { Self.music(pod) } ?? .missing("the disk didn't answer within \(Format.duration(limit))")
        let start = disk?.registry?.volumeStart ?? 0
        let files = try await step(.files, limit: limit) { ReadPlan.musicFiles(on: volume, volumeStart: start) }

        let kind = switch disk?.fs.type { case "hfs": "HFS+"; case "msdos": "FAT32"; case let t?: t; case nil: "unknown" }
        var f = Facts(name: pod.volumeName, volumePath: volume.path, fileSystem: kind, capacity: pod.capacity, free: pod.freeSpace, clusterSize: disk?.fs.cluster ?? 0,
                      guid: pod.guid?.description, order: pod.modelNumber, sysInfo: live, storedSysInfo: disk?.stored, sysInfoText: disk?.text ?? [:], registry: disk?.registry, music: music)
        f.isJournaled = disk?.fs.journaled ?? false; f.isReadOnly = pod.isReadOnly; f.hasRockbox = disk?.rockbox ?? false
        f.files = files ?? []; f.readings = readings
        return f
    }

    static func music(_ pod: Pod) -> Lookup<MusicFacts> {
        let layout = pod.layout
        guard FileManager.default.fileExists(atPath: layout.database.path) else {
            return .missing(FileManager.default.fileExists(atPath: layout.database.appendingPathExtension("jacket-tmp").path)
                ? "a save was cut off right before the end. The new database is still there under its temporary name, and jacket puts it in place before it syncs" : "there's no music database, as after a restore")
        }
        do {
            let bytes = try DurableFiles.contents(layout.database), db = try MusicDatabase(parsing: bytes), state = try PodState(reading: pod), health = try PodHealth(of: pod)
            var signature = MusicFacts.Signature.unchecked("the GUID isn't known")
            let wanted = (try? pod.supportedCapabilities)?.signature
            if wanted == nil { signature = .unchecked("jacket only knows the signatures of models it can write to") } else if let wanted, let guid = pod.guid {
                do { signature = try wanted.isValid(on: bytes, for: guid) ? wanted == .none ? .notNeeded : .valid : .wrong } catch { signature = .unchecked("the database is signed in a way only other models use") }
            }
            var m = MusicFacts(databaseVersion: Int(db.version), sections: db.sectionKinds.map(Int.init), signature: signature, songs: db.tracks.count,
                               bytes: db.tracks.reduce(0) { $0 + Int64($1.fileSize) }, fromJacket: state.jacketTracks.count, playlists: max(db.playlists.count - 1, 0))
            if pod.isReadOnly { m.writeProblem = "The disk is mounted read-only." } else if signature == .valid || signature == .notNeeded, let wanted, let guid = pod.guid {
                // The same comparison as WriteAccess makes, but in memory only: the gate may finish a save that was cut off, and that's a change.
                var copy = db
                if let again = try? copy.serialized(signedFor: wanted.signer(guid)), again != bytes { m.writeProblem = "The database holds something jacket doesn't know." }
            }
            let titles = Dictionary(db.tracks.map { t in let g = t.tags; return (t.path, "\(g.artist.isEmpty ? "Unknown artist" : g.artist) - \(g.title) (\(t.path))") }, uniquingKeysWith: { a, _ in a })
            func named(_ paths: [String]) -> [String] { paths.map { titles[$0] ?? $0 } }
            m.missing = named(health.missing); m.empty = named(health.empty); m.short = named(health.short)
            m.otherSize = named(health.wrongSize.filter { !health.empty.contains($0) && !health.short.contains($0) })
            m.pictureProblems = health.artwork; m.withPicture = db.tracks.count { $0.artworkID != 0 }
            let left = Set(state.interruption?.leftovers ?? [])
            m.leftovers = health.unused.filter { left.contains($0) || $0.hasSuffix(DurableFiles.temporarySuffix) }
            m.unused = .init(paths: health.unused, bytes: health.unusedSize)
            let counts = (try? DurableFiles.contents(layout.playCounts)).flatMap { try? PlayCounts(parsing: $0) }
            m.lastPlayed = ((counts?.rows.map(\.lastPlayed.seconds) ?? []) + db.tracks.map(\.lastPlayed.seconds)).max().flatMap { PodTime(seconds: $0).date() }
            m.lastAdded = db.tracks.map(\.dateAdded.seconds).max().flatMap { PodTime(seconds: $0).date() }
            m.lastSync = state.lastSync
            return .found(m)
        } catch { return .missing("the music database can't be read (\(error))") }
    }
}
