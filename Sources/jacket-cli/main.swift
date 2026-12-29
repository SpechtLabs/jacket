import Convert
import Foundation
import Library
import PodDB
import PodDevice
import PodSync

let help = """
jacket-cli: puts a music library on an iPod

  jacket-cli ipods                       iPods connected to this Mac
  jacket-cli inspect <volume>            what's on an iPod, without changing anything
  jacket-cli verify <volume>             may jacket write to it? are all files there? changes nothing
  jacket-cli backup <volume>             copies the databases to the Mac (--everything: the whole disk)
  jacket-cli backups <volume>            lists the backups of an iPod
  jacket-cli restore <volume> <backup>   puts the databases of a backup back
  jacket-cli initialize <volume> <name>  sets up an iPod classic without any music
  jacket-cli plan <volume> <library>     shows what a sync would do
  jacket-cli sync <volume> <library>     does it
  jacket-cli eject <volume>

A volume is a mounted iPod or any folder laid out like one. plan and sync make the iPod match the selection:
tracks jacket put there earlier and that aren't selected are removed. Music from elsewhere stays.

  --only <path>          select just this file or folder of the library; can be repeated
  --aac <kbit/s>         for Opus and Vorbis files, 256 unless given
  --start-fresh          also remove music that jacket didn't put there
  --no-artwork           leave out covers
  --no-read-back         don't read copied files back from the iPod
  --experimental         sync although jacket was never tried on this model; only needed the first time
  --home <folder>        where backups, work files and the library cache go
"""

let finderHint = """
Make sure the Finder doesn't sync this iPod as well: select it in the Finder's sidebar, open General, and see that
"Automatically sync when this iPod is connected" isn't ticked. An iPod that was never set up in the Finder doesn't sync by itself.
"""

struct Failure: Error { let text: String }
func fail(_ s: String) -> Failure { Failure(text: s) }
func size(_ bytes: some BinaryInteger) -> String { Int64(bytes).formatted(.byteCount(style: .file)) }
func warn(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

struct Arguments {
    var values: [String] = [], flags: Set<String> = [], only: [String] = [], options: [String: String] = [:]
    init(_ list: [String]) throws {
        var i = list.startIndex
        while i < list.endIndex {
            let a = list[i]
            i += 1
            switch a {
            case "--only", "--home", "--aac":
                guard i < list.endIndex else { throw fail("\(a) needs a value") }
                if a == "--only" { only.append(list[i]) } else { options[a] = list[i] }
                i += 1
            case "--everything", "--start-fresh", "--no-artwork", "--no-read-back", "--experimental": flags.insert(a)
            default:
                guard !a.hasPrefix("-") else { throw fail("unknown option \(a)") }
                values.append(a)
            }
        }
    }
    func value(_ i: Int, _ name: String) throws -> String { guard i < values.count else { throw fail("\(name) is missing") }; return values[i] }
    var home: URL { options["--home"].map { URL(filePath: $0, directoryHint: .isDirectory) } ?? URL.applicationSupportDirectory.appending(path: "jacket", directoryHint: .isDirectory) }
    var backups: BackupStore { BackupStore(folder: home.appending(path: "Backups", directoryHint: .isDirectory)) }
    func pod() throws -> Pod {
        let path = try value(0, "the volume")
        guard let pod = Pod(at: URL(filePath: path, directoryHint: .isDirectory)) else { throw fail("\(path) doesn't look like an iPod") }
        return pod
    }
}

func describe(_ r: ChangeReason) -> String {
    switch r {
    case .ticked: "selected"
    case .newInLibrary: "new in the library"
    case .betterCopy(let a, let b): "\(a) became \(b) in the library"
    case .audioChanged: "other audio in the library"
    case .unticked: "not selected any more"
    case .noLongerInLibrary: "no longer in the library"
    case .smallerEdition(let of): "smaller edition of \(of)"
    case .tagsChanged: "tags changed"
    case .coverChanged: "cover changed"
    case .tagsAndCoverChanged: "tags and cover changed"
    case .startingFresh: "not from jacket"
    }
}

func describe(_ e: any Error) -> String {
    switch e {
    case let e as Failure: e.text
    case GateError.noGUID: "The iPod's FireWire GUID can't be found, so its database can't be signed."
    case GateError.unsupportedModel: "jacket can't tell which model this is, or the disk seems to come from another one. It won't write to it."
    case GateError.unsupportedGeneration(let g): g.refusal
    case GateError.needsFinderSetup: "There's no music database, and on this model jacket doesn't make the first one. Set the iPod up in the Finder first."
    case SyncError.needsConsent: "jacket was never tried on a real iPod of this model. It was only checked on disk images. The databases are backed up before a sync, the songs aren't. To try it, add --experimental."
    case GateError.readOnlyVolume: "The iPod is mounted read-only. It may be formatted for a system this Mac can't write to, or its file system may be damaged."
    case GateError.noDatabase: "There's no music database. If the iPod is empty, set it up with: jacket-cli initialize"
    case GateError.unreadableDatabase(let why): "The music database can't be read, so jacket won't touch it. (\(why))"
    case GateError.unsupportedSignature(let n): "The database uses signature scheme \(n), which belongs to other models."
    case GateError.signatureMismatch: "The database's signature doesn't match this iPod's GUID. jacket won't write to it."
    case GateError.notReproducible(let at): "The database holds something jacket would change by accident (byte \(at)). jacket won't write to it."
    case GateError.notEmpty: "There's music on this iPod already."
    case GateError.changedSinceCheck, SyncError.planOutdated: "The iPod changed since it was checked. Try again."
    case SyncError.alreadyRunning: "Another sync with this iPod is running."
    case SyncError.databaseChangedByOthers: "Another program changed the iPod's database during the sync. jacket stopped without overwriting it."
    case SyncError.tooMuchSelected(let n): "The selection doesn't fit: \(size(n)) too much."
    case SyncError.podFailed(let why): "The iPod stopped taking data: \(why). Everything up to the last database write is on it."
    case SyncError.internalCheckFailed(let what): "The new \(what) didn't pass its check, so it wasn't written."
    case let e as EjectError: e.isBusy ? "A program is still using the iPod." : "The iPod can't be ejected (\(e.status))."
    default: "\(e)"
    }
}

func showBasics(_ pod: Pod) {
    print("\(pod.modelName), \(pod.volumeName)")
    print("  model number  \(pod.modelNumber ?? "unknown")")
    print("  GUID          \(pod.guid?.description ?? "not found")\(pod.guidSource.map { " (from \($0.rawValue))" } ?? "")")
    if let g = pod.generation { print("  support       \(g.capabilities.map { $0.isExperimental ? "experimental, never tried on this model" : "yes" } ?? "no")") }
    print("  file system   \(pod.filesystem.rawValue)\(pod.isReadOnly ? ", read-only" : "")")
    print("  space         \(size(pod.freeSpace)) free of \(size(pod.capacity))")
}

func scan(_ args: Arguments) async throws -> Library {
    let root = URL(filePath: try args.value(1, "the library folder"), directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: args.home, withIntermediateDirectories: true)
    let library = try await LibraryScanner(root: root, cache: args.home.appending(path: "library.json")).scan()
    for p in library.problems { warn("\(p)") }
    return library
}

func makePlan(_ args: Arguments, _ library: Library, _ state: PodState) throws -> SyncPlan {
    let only = args.only.map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
    func isWanted(_ p: String) -> Bool { only.isEmpty || only.contains { p == $0 || p.hasPrefix($0 + "/") } }
    for o in only where !library.tracks.contains(where: { $0.path == o || $0.path.hasPrefix(o + "/") }) { throw fail("\(o) isn't in the library") }
    let rate = try args.options["--aac"].map { v in guard let n = Int(v), (96...320).contains(n) else { throw fail("--aac takes 96 to 320") }; return n } ?? 256
    let wanted = library.tracks.filter { isWanted($0.path) }.map { Selection.Wanted($0) }
    let leftOut = Dictionary(uniqueKeysWithValues: library.tracks.filter { !isWanted($0.path) }.map { ($0.path, Selection.LeftOut.unticked) })
    return SyncPlan(Selection(libraryRoot: library.root, wanted: wanted, leftOut: leftOut, aacBitRate: rate), for: state, startFresh: args.flags.contains("--start-fresh"))
}

func show(_ plan: SyncPlan) {
    for c in plan.changes {
        let sign = switch c.kind { case .add(_, _, let old): old == nil ? "+" : "±"; case .remove: "-"; case .update: "~" }
        print("\(sign) \(c.artist) - \(c.album) - \(c.title)  [\(describe(c.reason))]")
    }
    print("\(plan.additions.count) to add, \(plan.removals.count) to remove, \(plan.updates.count) to update; \(size(plan.space.freeAfter)) free afterwards")
    if let other = plan.otherLibrary { print("This iPod was filled from \(other).") }
}

func main() async throws {
    let list = CommandLine.arguments.dropFirst()
    guard let command = list.first, command != "help", command != "--help", command != "-h" else { print(help); return }
    let args = try Arguments(Array(list.dropFirst()))
    switch command {
    case "ipods":
        switch PodMonitor.current() {
        case .none: print("No iPod is connected.")
        case .attachedWithoutDisk(let usb): print("An iPod is attached, but its disk isn't mounted. \(usb)")
        case .blank(let pod): showBasics(pod); print("  volume        \(pod.layout.volume.path)\nThe disk has no iPod folders. Set it up with: jacket-cli initialize")
        case .connected(let pod): showBasics(pod); print("  volume        \(pod.layout.volume.path)\n\(finderHint)")
        }

    case "inspect":
        let pod = try args.pod()
        showBasics(pod)
        let state = try PodState(reading: pod), db = try MusicDatabase(parsing: DurableFiles.contents(pod.layout.database))
        print("  name          \(state.name)")
        print("  database      version \(db.version), signature scheme \(db.signatureScheme), sections \(db.sectionKinds)")
        print("  music         \(state.tracks.count) tracks, \(size(state.tracks.reduce(0) { $0 + $1.size })); \(state.jacketTracks.count) from jacket")
        print("  playlists     \(max(db.playlists.count - 1, 0))")
        if let d = state.lastSync { print("  last sync     \(d.formatted(.iso8601))") }
        if let i = state.interruption { print("  A sync was cut off: \(i.done) of \(i.total) changes made it, \(i.leftovers.count) files are left over.") }

    case "verify":
        let pod = try args.pod()
        let health = try PodHealth(of: pod)
        print("files: \(health.missing.count) missing, \(health.wrongSize.count) with another size, \(health.unused.count) unused; \(health.artwork.count) problems with pictures")
        for line in health.missing.map({ "missing " + $0 }) + health.wrongSize.map({ "size " + $0 }) + health.artwork { print("  \(line)") }
        let access = try WriteAccess.checking(pod)
        print("signature: matches GUID \(access.guid); jacket reproduces the database byte for byte. jacket may write to this iPod.")
        if !health.isSound { throw fail("The database and the files don't agree.") }

    case "backup":
        let pod = try args.pod(), store = args.backups
        let b = try store.create(of: pod, scope: args.flags.contains("--everything") ? .everything : .databases)
        print("\(b.id): \(b.files.count) files, \(size(b.totalSize)), checked\n\(store.location(of: b).path)")
        if !b.skipped.isEmpty { print("not readable, left out: \(b.skipped.joined(separator: ", "))") }

    case "backups":
        guard let guid = try args.pod().guid else { throw GateError.noGUID }
        for b in args.backups.list(for: guid) { print("\(b.id)  \(b.files.count) files, \(size(b.totalSize))") }

    case "restore":
        let pod = try args.pod(), id = try args.value(1, "the backup")
        guard let guid = pod.guid else { throw GateError.noGUID }
        guard let b = args.backups.list(for: guid).first(where: { $0.id == id }) else { throw fail("There's no backup \(id).") }
        let missing = try args.backups.restore(b, to: pod)
        print("Databases of \(id) are back.")
        if !missing.isEmpty { print("\(missing.count) files they mention are no longer on the iPod:\n" + missing.map { "  " + $0 }.joined(separator: "\n")) }

    case "initialize":
        let pod = try args.pod(), access = try WriteAccess.initializing(pod, named: args.value(1, "the name"))
        print("Set up. GUID \(access.guid).")

    case "plan":
        let pod = try args.pod(), state = try PodState(reading: pod)
        show(try await makePlan(args, scan(args), state))

    case "sync":
        let pod = try args.pod()
        if pod.usb != nil { warn(finderHint) }
        let access = try WriteAccess.checking(pod), library = try await scan(args), plan = try makePlan(args, library, PodState(reading: pod))
        var options = SyncOptions(backups: args.backups, workFolder: args.home.appending(path: "Work", directoryHint: .isDirectory))
        options.writesArtwork = !args.flags.contains("--no-artwork")
        options.readsBack = !args.flags.contains("--no-read-back")
        options.acceptsExperimental = args.flags.contains("--experimental")
        #if DEBUG
        let faults = Faults()
        options.step = faults.step
        if let n = ProcessInfo.processInfo.environment["JACKET_TRACKS_PER_COMMIT"].flatMap(Int.init) { options.tracksPerCommit = n }
        #endif

        let control = SyncControl()
        signal(SIGINT, SIG_IGN)
        let interrupts = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
        interrupts.setEventHandler { warn("Stopping after this track."); control.stopAfterCurrentTrack() }
        interrupts.resume()

        let titles = Dictionary(plan.changes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let report = try await SyncEngine(options: options).run(plan, library: library, access: access, control: control) { event in
            switch event {
            case .started(let id): if let c = titles[id], c.bytes > 0 { print("\(c.artist) - \(c.title)") }
            case .failed(let id, let why): warn("failed: \(titles[id]?.title ?? id): \(why)")
            case .committed(let done, let total): print("database written, \(done) of \(total)")
            default: break
            }
        }
        interrupts.cancel()
        #if DEBUG
        faults.report()
        #endif
        if let now = Pod(at: pod.layout.volume) { try PodStateStore(folder: args.home.appending(path: "iPods", directoryHint: .isDirectory)).save(PodState(reading: now)) }
        print("\(report.ending.rawValue): \(report.added) added (\(report.converted) converted), \(report.removed) removed, \(report.updated) updated, \(report.failures.count) failed, \(report.remaining) not reached; \(size(report.bytesAdded)) in \(Int(report.ended.timeIntervalSince(report.started))) s")
        if !report.playCounts.isEmpty { print("from the iPod: \(report.playCounts.plays) plays, \(report.playCounts.skips) skips, \(report.playCounts.ratings) ratings") }
        if !report.cleaned.isEmpty { print("removed \(report.cleaned.count) files left over from a sync that was cut off") }
        if !report.coversMissing.isEmpty { print("\(report.coversMissing.count) covers couldn't be read") }
        if report.artworkSkipped { print("The iPod's artwork database can't be read, so covers were left out.") }
        print("backup before this sync: \(report.backupID)")
        if report.ending != .complete || !report.failures.isEmpty { exit(2) }

    case "eject": try await args.pod().eject(); print("Ejected.")
    default: throw fail("unknown command \(command)\n\n\(help)")
    }
}

#if DEBUG
/// Kills this process at a chosen step, the way a pulled cable would end it. For tests.
final class Faults: @unchecked Sendable {
    private let lock = NSLock()
    private var names: [String] = []
    private let dieAt = ProcessInfo.processInfo.environment["JACKET_DIE_AT"].flatMap(Int.init)
    func step(_ name: String) {
        lock.withLock { names.append(name) }
        if names.count == dieAt { kill(getpid(), SIGKILL) }
    }
    func report() { if ProcessInfo.processInfo.environment["JACKET_LIST_STEPS"] != nil { for n in names { print("step: \(n)") } } }
}
#endif

setvbuf(stdout, nil, _IOLBF, 0)
do { try await main() } catch { warn(describe(error)); exit(1) }
