import Convert
import Foundation
import Library
import Navidrome
import PodDB
import PodDevice
import PodDiagnostics
import PodSync

let help = """
jacket-cli: puts a music library on an iPod

  jacket-cli ipods                       iPods connected to this Mac
  jacket-cli inspect <volume>            what's on an iPod, without changing anything
  jacket-cli verify <volume>             may jacket write to it? are all files there? changes nothing
  jacket-cli diagnose <volume>           how the iPod is doing: disk, connection, firmware, music data; changes nothing
  jacket-cli backup <volume>             copies the databases to the Mac (--everything: the whole disk)
  jacket-cli backups <volume>            lists the backups of an iPod
  jacket-cli restore <volume> <backup>   puts the databases of a backup back; backs up the present ones first
  jacket-cli initialize <volume> <name>  sets up an iPod classic without any music
  jacket-cli plan <volume> <library>     shows what a sync would do
  jacket-cli sync <volume> <library>     does it
  jacket-cli eject <volume>

A volume is a mounted iPod or any folder laid out like one. A library is a folder, or the address of a Navidrome server
such as https://music.example.org. If that wants a sign-in, set JACKET_NAVIDROME_USER and JACKET_NAVIDROME_PASSWORD, or
JACKET_NAVIDROME_API_KEY. plan and sync make the iPod match the selection:
tracks jacket put there earlier and that aren't selected are removed. Music from elsewhere stays.

  --only <path>          select just this file or folder of the library; can be repeated
  --playlist <name>      only this playlist and its songs, from Navidrome; can be repeated, and "Favorites" is one
  --no-playlists         no playlists on the iPod, only songs
  --report-plays         with sync: tells Navidrome what was played and rated on the iPod
  --aac <kbit/s>         for Opus and Vorbis files, 256 unless given
  --start-fresh          also remove music that jacket didn't put there
  --no-artwork           leave out covers
  --no-read-back         don't read copied files back from the iPod
  --experimental         sync although jacket was never tried on this model; only needed the first time
  --without-backup       with restore: go on even if the present databases can't be backed up
  --read-test <kind>     with diagnose: also reads songs from the disk; quick (about a minute) or full (everything, hours)
  --json                 with diagnose: prints the report as JSON
  --anonymous            with diagnose: leaves out the serial number, the GUID and the volume's name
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
    var values: [String] = [], flags: Set<String> = [], only: [String] = [], playlists: [String] = [], options: [String: String] = [:]
    init(_ list: [String]) throws {
        var i = list.startIndex
        while i < list.endIndex {
            let a = list[i]
            i += 1
            switch a {
            case "--only", "--playlist", "--home", "--aac", "--read-test":
                guard i < list.endIndex else { throw fail("\(a) needs a value") }
                if a == "--only" { only.append(list[i]) } else if a == "--playlist" { playlists.append(list[i]) } else { options[a] = list[i] }
                i += 1
            case "--everything", "--start-fresh", "--no-artwork", "--no-read-back", "--experimental", "--without-backup", "--json", "--anonymous", "--no-playlists", "--report-plays": flags.insert(a)
            default:
                guard !a.hasPrefix("-") else { throw fail("unknown option \(a)") }
                values.append(a)
            }
        }
    }
    func value(_ i: Int, _ name: String) throws -> String { guard i < values.count else { throw fail("\(name) is missing") }; return values[i] }
    var home: URL { options["--home"].map { URL(filePath: $0, directoryHint: .isDirectory) } ?? URL.applicationSupportDirectory.appending(path: "jacket", directoryHint: .isDirectory) }
    var work: URL { home.appending(path: "Work", directoryHint: .isDirectory) }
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
    case .inPlaylist(let name): "on the playlist \(name)"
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
    case GateError.unsupportedModel: "jacket can't tell which iPod this is, so it won't write to it."
    case GateError.unsupportedGeneration(let g): g.refusal
    case GateError.needsFinderSetup: "This iPod has no music database, and jacket can't make the first one on this model yet. Its songs may still be there. Restoring it in the Finder would erase them, so copy what you need first."
    case SyncError.needsConsent: "jacket was never tried on a real iPod of this model. It was only checked on disk images. The databases are backed up before a sync, the songs aren't. To try it, add --experimental."
    case GateError.readOnlyVolume: "The iPod is mounted read-only. It may be formatted for a system this Mac can't write to, or its file system may be damaged."
    case GateError.noDatabase: "There's no music database. If the iPod is empty, set it up with: jacket-cli initialize"
    case GateError.unfinishedReplacement: "A save was cut off right before its end. The new database is complete. The next sync puts it in place, as long as nothing else is using the iPod."
    case GateError.unreadableDatabase(let why): "The music database can't be read, so jacket won't touch it. (\(why))"
    case GateError.unreadable(let path): "\(path) can't be read, so jacket can't tell whether there's music on the iPod. Nothing was changed. Unplug it, plug it in and try again. If that doesn't help, the disk may be failing."
    case BackupError.unreadable(let path): "\(path.isEmpty ? "The volume" : path) can't be read, so there's no complete backup, and nothing was changed. Unplug the iPod, plug it in and try again. If that doesn't help, the disk may be failing."
    case GateError.unsupportedSignature(let n): "The database uses signature scheme \(n), which belongs to other models."
    case GateError.signatureMismatch: "The database's signature doesn't match this iPod's GUID. jacket won't write to it."
    case GateError.notReproducible(let at): "The database holds something jacket would change by accident (byte \(at)). jacket won't write to it."
    case GateError.notEmpty: "There's music on this iPod already."
    case GateError.changedSinceCheck, SyncError.planOutdated: "The iPod changed since it was checked. Try again."
    case SyncError.alreadyRunning: "A sync with this iPod is running, or jacket is testing its disk. Try again when that's over."
    case SyncError.databaseChangedByOthers: "Another program changed the iPod's database during the sync. jacket stopped without overwriting it."
    case SyncError.tooMuchSelected(let n): "The selection doesn't fit: \(size(n)) too much."
    case SyncError.podFailed(let why): "The iPod stopped taking data: \(why). Everything up to the last database write is on it."
    case SyncError.internalCheckFailed(let what): "The new \(what) didn't pass its check, so it wasn't written."
    case let e as NavidromeError: describe(e)
    case let e as EjectError: e.isBusy ? "A program is still using the iPod." : "The iPod can't be ejected (\(e.status))."
    default: "\(e)"
    }
}

func describe(_ e: NavidromeError) -> String {
    switch e {
    case .unreachable(let why): "The server doesn't answer. \(why)"
    case .signInNeeded: "The server wants a sign-in. Set JACKET_NAVIDROME_USER and JACKET_NAVIDROME_PASSWORD, or JACKET_NAVIDROME_API_KEY."
    case .signInWrong: "The server doesn't accept this sign-in."
    case .notNavidrome(let what): "That isn't a Navidrome server. It answers with \(what)."
    case .notAllowed: "The server doesn't allow this account to do that."
    case .notFound: "The server doesn't know that any more."
    case .refused(let why): "The server refused: \(why)"
    case .busy: "Navidrome is reading its own library. Try again when that's done."
    case .cancelled: "Stopped."
    }
}

/// The server, if the library is one.
func server(_ args: Arguments) throws -> NavidromeAccount? {
    let text = try args.value(1, "the library")
    guard text.hasPrefix("http://") || text.hasPrefix("https://") else { return nil }
    let e = ProcessInfo.processInfo.environment
    let signIn: NavidromeSignIn = e["JACKET_NAVIDROME_API_KEY"].map { .apiKey($0) } ?? e["JACKET_NAVIDROME_USER"].map { .password(user: $0, e["JACKET_NAVIDROME_PASSWORD"] ?? "") } ?? .none
    return try NavidromeClient.connect(to: text, signIn: signIn)
}

/// Asks the gate, and says so if the iPod isn't just without a database but empty.
func access<T>(_ pod: Pod, _ gate: (Pod) throws -> T) throws -> T {
    do { return try gate(pod) } catch GateError.needsFinderSetup where pod.isBlank {
        throw fail("This iPod's disk is empty, and jacket can't set up this model yet. The Finder can, by restoring it. That erases everything on the iPod.")
    }
}

func showBasics(_ pod: Pod) {
    print("\(pod.modelName), \(pod.volumeName)")
    print("  model number  \(pod.modelNumber ?? "unknown")")
    print("  GUID          \(pod.guid?.description ?? "not found")\(pod.guidSource.map { " (from \($0.rawValue))" } ?? "")")
    if pod.model != .unknown { print("  support       \(pod.model.generation.capabilities.map { $0.isExperimental ? "experimental, never tried on this model" : "yes" } ?? "no")") }
    print("  file system   \(pod.filesystem.rawValue)\(pod.isReadOnly ? ", read-only" : "")")
    print("  space         \(size(pod.freeSpace)) free of \(size(pod.capacity))")
}

func scan(_ args: Arguments) async throws -> Library {
    try FileManager.default.createDirectory(at: args.home, withIntermediateDirectories: true)
    if let account = try server(args) {
        let library = try await NavidromeSource(account, cache: args.home.appending(path: "navidrome.json")).scan()
        for p in library.problems { warn("\(p)") }
        warn("\(library.tracks.count) songs and \(library.playlists.count - 1) playlists on Navidrome, \(library.filesRead) songs read")
        return library
    }
    let root = URL(filePath: try args.value(1, "the library folder"), directoryHint: .isDirectory)
    let library = try await LibraryScanner(root: root, cache: args.home.appending(path: "library.json")).scan()
    for p in library.problems { warn("\(p)") }
    return library
}

func makePlan(_ args: Arguments, _ library: Library, _ state: PodState) throws -> SyncPlan {
    let only = args.only.map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
    let isAll = only.isEmpty && args.playlists.isEmpty
    let lists = try args.flags.contains("--no-playlists") ? [] : isAll ? library.playlists.filter { $0.sharedBy == nil } : args.playlists.map { name in
        guard let l = library.playlists.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { throw fail("There's no playlist \(name).") }
        return l
    }
    let listed = Set(lists.flatMap(\.tracks))
    func isWanted(_ p: String) -> Bool { isAll || listed.contains(p) || only.contains { p == $0 || p.hasPrefix($0 + "/") } }
    for o in only where !library.tracks.contains(where: { $0.path == o || $0.path.hasPrefix(o + "/") }) { throw fail("\(o) isn't in the library") }
    let rate = try args.options["--aac"].map { v in guard let n = Int(v), (96...320).contains(n) else { throw fail("--aac takes 96 to 320") }; return n } ?? 256
    let wanted = library.tracks.filter { isWanted($0.path) }.map { Selection.Wanted($0) }
    let leftOut = Dictionary(uniqueKeysWithValues: library.tracks.filter { !isWanted($0.path) }.map { ($0.path, Selection.LeftOut.unticked) })
    return SyncPlan(Selection(libraryRoot: library.root, wanted: wanted, leftOut: leftOut, leftOutAudio: Dictionary(library.tracks.filter { !isWanted($0.path) }.map { ($0.audioID, .unticked) }, uniquingKeysWith: { a, _ in a }), aacBitRate: rate, playlists: lists), for: state, startFresh: args.flags.contains("--start-fresh"))
}

func show(_ plan: SyncPlan) {
    for c in plan.changes {
        let sign = switch c.kind { case .add(_, _, let old): old == nil ? "+" : "±"; case .remove: "-"; case .update: "~" }
        print("\(sign) \(c.artist) - \(c.album) - \(c.title)  [\(describe(c.reason))]")
    }
    for p in plan.playlists { print("\(p.kind == .add ? "+" : p.kind == .remove ? "-" : "~") playlist \(p.name), \(p.count) songs") }
    print("\(plan.additions.count) to add, \(plan.removals.count) to remove, \(plan.updates.count) to update; \(size(plan.space.freeAfter)) free afterwards")
    if let other = plan.otherLibrary { print("This iPod was filled from \(other).") }
}

/// Looks at an iPod's health. Progress goes to standard error, the report to standard output.
func diagnose(_ args: Arguments) async throws {
    DiskThread.leaveNoAccessDatesAnywhere()
    let pod = try args.pod()
    let kind = try args.options["--read-test"].map { v in guard let k = ReadPlan.Kind(rawValue: v) else { throw fail("--read-test takes quick or full") }; return k }
    let readings = pod.guid.map { ReadingStore(folder: args.home.appending(path: "Diagnostics", directoryHint: .isDirectory)).readings(of: $0.description) } ?? []
    // Neither asks nor reads while a sync is running. The lock also holds against the app.
    let lock = try pod.guid.map { try PodLock($0, folder: args.work) }
    defer { lock?.release() }
    var facts = try await Facts.gather(pod, readings: readings, onStage: { warn($0.text + "...") })
    ModelStore(home: args.home).remember(facts)

    if let kind {
        let plan = facts.plan(kind), volume = pod.layout.volume
        guard plan.bytes > 0 else { throw fail("There are no songs to read.") }
        warn(kind == .quick ? "Reading samples of \(size(plan.musicBytes)) of music for about a minute. Ctrl-C ends the test."
            : "Reading \(size(plan.bytes)). That takes \(time(plan.seconds(at: 30e6))) at 30 MB/s and \(time(plan.seconds(at: 12e6))) at 12 MB/s. Ctrl-C ends the test.")
        let test = ReadTest(plan, reader: UncachedReader(volume: volume)) { DiskRegistry(behind: volume)?.counters }
        signal(SIGINT, SIG_IGN)
        let interrupts = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
        interrupts.setEventHandler { test.cancel() }
        interrupts.resume()
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Testing an iPod's disk")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let ticker = Ticker()
        facts.readTest = await test.run { ticker.show($0) }
        ticker.end()
        interrupts.cancel()
        signal(SIGINT, SIG_DFL)
        if test.isReading { warn("The disk still hasn't answered the last read. Unplug the iPod if this program doesn't end.") }
    }

    var report = Report(facts)
    if args.flags.contains("--anonymous") { report = report.withoutPrivateData() }
    if args.flags.contains("--json") { print(String(decoding: try report.json(), as: UTF8.self)) } else {
        print(report.text())
        if readings.isEmpty {
            print("HOW TO READ THE DISK'S AND THE BATTERY'S VALUES ON THE IPOD")
            for s in ServiceGuide.enter { print("  \(s.id). \(s.text)") }
            print("  For the disk: " + ServiceGuide.smart.map(\.text).joined(separator: " "))
            print("  For the battery: " + ServiceGuide.battery.map(\.text).joined(separator: " "))
            print("  To leave: \(ServiceGuide.leave)")
            for w in ServiceGuide.warnings { print("  Note: \(w)") }
        }
    }
    if report.findings.contains(where: { $0.state == .problem }) { exit(2) }
}

func time(_ seconds: Double) -> String { seconds < 5400 ? "\(max(1, Int((seconds / 60).rounded()))) min" : String(format: "%.1f h", seconds / 3600) }

/// One line about a running read test, rewritten in a terminal and printed now and then elsewhere.
final class Ticker: @unchecked Sendable {
    private let lock = NSLock(), isTerminal = isatty(STDERR_FILENO) == 1
    private var last = Date.distantPast, reported = false
    func show(_ p: ReadProgress) {
        lock.withLock {
            // A hanging read is worth a line of its own, once.
            if p.isStalled, !reported { reported = true; put("The disk hasn't answered for \(Int(p.waiting)) s, at \(p.file ?? "?"). Waiting; Ctrl-C ends the test.", line: true) }
            if !p.isStalled { reported = false }
            guard Date.now.timeIntervalSince(last) >= (isTerminal ? 0.5 : 10) else { return }
            last = .now
            var t = "\(Int(p.fraction * 100)) %, \(size(p.result.bytesRead)), \(String(format: "%.1f", p.result.averageSpeed / 1e6)) MB/s"
            if !p.result.unreadable.isEmpty { t += ", \(p.result.unreadableFiles.count) unreadable" }
            if !p.result.slow.isEmpty { t += ", \(p.result.slow.count) slow" }
            if p.isRepeating { t += ", reading slow places again" } else if let r = p.remaining { t += ", \(time(r)) left" }
            put(t, line: !isTerminal)
        }
    }
    func end() { if isTerminal { put("", line: true) } }
    private func put(_ s: String, line: Bool) { FileHandle.standardError.write(Data(((isTerminal ? "\r\u{1B}[K" : "") + s + (line ? "\n" : "")).utf8)) }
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
        case .blank(let pod):
            showBasics(pod)
            print("  volume        \(pod.layout.volume.path)")
            do {
                try access(pod, WriteAccess.checkSettingUp)
                print("The disk has no iPod folders. Set it up with: jacket-cli initialize")
            } catch { print(describe(error)) }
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
        for p in state.playlists ?? [] { print("    \(p.name), \(p.tracks.count) songs\(p.source == nil ? "" : ", from jacket")") }
        if let n = state.news, !n.isEmpty { print("  since last sync  \(n.plays) plays, \(n.ratings) ratings") }
        if let d = state.lastSync { print("  last sync     \(d.formatted(.iso8601))") }
        if let i = state.interruption { print("  A sync was cut off: \(i.done) of \(i.total) changes made it, \(i.leftovers.count) files are left over.") }

    case "verify":
        let pod = try args.pod()
        // Says why there's no database. A save that was cut off is reported here, not finished.
        if !FileManager.default.fileExists(atPath: pod.layout.database.path) { _ = try access(pod) { try WriteAccess.checking($0) } }
        let health = try PodHealth(of: pod)
        print("files: \(health.missing.count) missing, \(health.wrongSize.count) with another size, \(health.unused.count) unused; \(health.artwork.count) problems with pictures")
        for line in health.missing.map({ "missing " + $0 }) + health.wrongSize.map({ "size " + $0 }) + health.artwork { print("  \(line)") }
        let access = try WriteAccess.checking(pod)
        print("signature: matches GUID \(access.guid); jacket reproduces the database byte for byte. jacket may write to this iPod.")
        if !health.isSound { throw fail("The database and the files don't agree.") }

    case "diagnose": try await diagnose(args)

    case "backup":
        let pod = try args.pod(), store = args.backups
        guard let guid = pod.guid else { throw GateError.noGUID }
        // Copied during a sync, the databases might not belong together.
        let lock = try PodLock(guid, folder: args.work)
        defer { lock.release() }
        let b = try store.create(of: pod, scope: args.flags.contains("--everything") ? .everything : .databases)
        print("\(b.id): \(b.files.count) files, \(size(b.totalSize)), checked\n\(store.location(of: b).path)")
        if !b.skipped.isEmpty { print("not readable, left out: \(b.skipped.joined(separator: ", "))") }

    case "backups":
        guard let guid = try args.pod().guid else { throw GateError.noGUID }
        for b in args.backups.list(for: guid) { print("\(b.id)  \(b.files.count) files, \(size(b.totalSize))") }

    case "restore":
        let pod = try args.pod(), id = try args.value(1, "the backup")
        guard let guid = pod.guid else { throw GateError.noGUID }
        let lock = try PodLock(guid, folder: args.work)
        defer { lock.release() }
        guard let b = args.backups.list(for: guid).first(where: { $0.id == id }) else { throw fail("There's no backup \(id).") }
        // Before anything is written, so that this can be undone. A damaged database is copied as it is; only a disk that can't be read stops it.
        do { print("backup from before: \(try args.backups.create(of: pod, sparing: b).id)") } catch {
            guard args.flags.contains("--without-backup") else {
                throw fail("What's on the iPod now couldn't be backed up, so nothing was changed. (\(describe(error)))\nTo restore anyway and lose the present databases, add --without-backup.")
            }
            warn("What's on the iPod now couldn't be backed up. Going on without. (\(describe(error)))")
        }
        let missing = try args.backups.restore(b, to: pod)
        print("Databases of \(id) are back.")
        if !missing.isEmpty { print("\(missing.count) files they mention are no longer on the iPod:\n" + missing.map { "  " + $0 }.joined(separator: "\n")) }

    case "initialize":
        let pod = try args.pod(), name = try args.value(1, "the name")
        _ = try pod.supportedCapabilities
        guard let guid = pod.guid else { throw GateError.noGUID }
        let lock = try PodLock(guid, folder: args.work)
        defer { lock.release() }
        // As in the app: no write without a backup.
        let backup: Backup
        do { backup = try args.backups.create(of: pod) } catch { throw fail("The iPod couldn't be backed up, so nothing was changed. (\(describe(error)))") }
        let access = try access(pod) { try WriteAccess.initializing($0, named: name) }
        print("Set up. GUID \(access.guid).\nbackup from before: \(backup.id)")

    case "plan":
        let pod = try args.pod(), state = try PodState(reading: pod)
        show(try await makePlan(args, scan(args), state))

    case "sync":
        let pod = try args.pod()
        if pod.usb != nil { warn(finderHint) }
        let access = try access(pod) { try WriteAccess.checking($0, lockingIn: args.work) }, library = try await scan(args), plan = try makePlan(args, library, PodState(reading: pod))
        var options = SyncOptions(backups: args.backups, workFolder: args.work)
        options.writesArtwork = !args.flags.contains("--no-artwork")
        options.readsBack = !args.flags.contains("--no-read-back")
        let account = args.flags.contains("--report-plays") ? try server(args) : nil
        if account != nil { options.outbox = PlayOutbox(folder: args.home.appending(path: "Plays", directoryHint: .isDirectory)) }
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
        print("\(report.ending.rawValue): \(report.added) added (\(report.converted) converted), \(report.kept ?? 0) kept, \(report.removed) removed, \(report.updated) updated, \(report.failures.count) failed, \(report.remaining) not reached; \(size(report.bytesAdded)) in \(Int(report.ended.timeIntervalSince(report.started))) s")
        if !report.playCounts.isEmpty { print("from the iPod: \(report.playCounts.plays) plays, \(report.playCounts.skips) skips, \(report.playCounts.ratings) ratings") }
        if let n = report.playlists, n > 0 { print("\(n) playlists changed") }
        if let account, let outbox = options.outbox {
            let (told, error) = NavidromeClient(account).report(outbox)
            print("Navidrome: \(told.sent.plays) plays and \(told.sent.ratings) ratings reported, \(told.waiting.plays) plays and \(told.waiting.ratings) ratings waiting")
            if let error { warn(describe(error)) }
        }
        if !report.cleaned.isEmpty { print("removed \(report.cleaned.count) files left over from a sync that was cut off") }
        if !report.coversMissing.isEmpty { print("\(report.coversMissing.count) covers couldn't be read") }
        if report.artworkSkipped { print("The iPod's artwork database can't be read, so covers were left out.") }
        print("backup before this sync: \(report.backupID)")
        if report.ending != .complete || !report.failures.isEmpty { exit(2) }

    case "eject":
        // Between two songs of a sync no file is open, so macOS wouldn't refuse.
        let pod = try args.pod(), lock = try pod.guid.map { try PodLock($0, folder: args.work) }
        defer { lock?.release() }
        try await pod.eject()
        print("Ejected.")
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
