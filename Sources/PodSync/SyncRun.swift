import Convert
import Foundation
import Library
import PodDB
import PodDevice

/// One sync from start to end. Used on the engine's queue only.
final class SyncRun {
    private let plan: SyncPlan, library: Library, options: SyncOptions, control: SyncControl, work: URL
    private let layout: PodLayout, pod: Pod, guid: FireWireGUID, model: PodCapabilities
    private let onEvent: @Sendable (SyncEvent) -> Void

    private var database: MusicDatabase
    /// Hash of the database file on the iPod, as this run knows it.
    private var databaseHash: String
    private var record: PodRecord, committedRecord: PodRecord
    private var entries: [UInt64: RecordEntry]
    private var artwork: ArtworkDatabase?
    private var artworkChanged = false
    private var room: ThumbnailAllocator?
    private var imageForCover: [String: UInt32] = [:]
    /// The cover rendered last, for models where the next song of the album needs its own copy.
    private var rendered: (cover: String, size: Int, pixels: [UInt32: [UInt8]])?
    /// Images no track shows any more. They leave the artwork database after the music database stopped mentioning them.
    private var unusedImages: Set<UInt32> = []

    private var journal: Journal
    private var filesToDelete: [String] = []
    private var onTheGoFiles: [URL] = []
    private var hasPlayCounts = false
    /// The batch in the outbox that counts once the counts are on the iPod.
    private var writtenDown: String?
    private var done = 0, uncommitted = 0, lastCommit = Date()
    private var report: SyncReport

    init(plan: SyncPlan, library: Library, access: WriteAccess, options: SyncOptions, control: SyncControl, work: URL, backupID: String, onEvent: @escaping @Sendable (SyncEvent) -> Void) throws {
        self.plan = plan; self.library = library; self.options = options; self.control = control; self.work = work; self.onEvent = onEvent
        pod = access.pod; layout = access.pod.layout; guid = access.guid; model = access.capabilities
        let bytes = try DurableFiles.contents(layout.database)
        databaseHash = DurableFiles.sha256(bytes)
        guard databaseHash == access.databaseHash else { throw GateError.changedSinceCheck }
        database = try MusicDatabase(parsing: bytes)
        record = RecordFile.load(layout, databaseHash: databaseHash, database: database)
        committedRecord = record
        entries = Dictionary(uniqueKeysWithValues: record.entries.map { ($0.persistentID, $0) })
        report = SyncReport(started: .now, ended: .now, ending: .complete, backupID: backupID)
        report.total = plan.count
        journal = Journal(started: .now, total: plan.count, done: 0)
    }

    func perform() async throws -> SyncReport {
        do {
            try prepare()
            for (id, t) in plan.moved { if var e = entries[id] { e.source = t.path; e.songID = t.songID; entries[id] = e } }
            try removeTracks()
            try updateTracks()
            if report.ending == .complete { try await addTracks() }
            onEvent(.phase(.finishing))
            report.playlists = plan.playlists.count
            record.lastSync = .now
            record.libraryRoot = library.place
            try commit(force: true)
            if !record.imported.isEmpty {
                // Those files are gone now. A later one with the same content is a new one.
                record.imported = []
                try commit(force: true)
            }
            try DurableFiles.remove(Journal.url(layout))
            try DurableFiles.flushDrive(layout.volume)
        } catch let e as FileError {
            throw SyncError.podFailed(e.description)
        }
        report.ended = .now
        return report
    }

    // MARK: Before the first change

    private func prepare() throws {
        onEvent(.phase(.cleaningUp))
        try FileManager.default.createDirectory(at: layout.jacket, withIntermediateDirectories: true)
        if !model.artwork.isEmpty { try FileManager.default.createDirectory(at: layout.artwork, withIntermediateDirectories: true) }
        if let old = Journal.load(layout) {
            let leftovers = Recovery.leftovers(old, layout, database)
            try Recovery.clean(leftovers, layout, step: options.step)
            report.cleaned = leftovers
        }
        for folder in [layout.itunes, layout.artwork, layout.jacket] {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasSuffix(DurableFiles.temporarySuffix) { try DurableFiles.remove(folder.appending(path: name)) }
        }
        try journal.save(layout, step: options.step)

        // The classic keeps the records it has.
        if model.isExperimental { database.lengthenRecords() }
        try importFromPod()

        guard options.writesArtwork, !model.artwork.isEmpty else { return }
        if FileManager.default.fileExists(atPath: layout.artworkDatabase.path) {
            // Better no new covers than losing the ones that are there.
            artwork = try? ArtworkDatabase(parsing: DurableFiles.contents(layout.artworkDatabase))
            report.artworkSkipped = artwork == nil
        } else { artwork = ArtworkDatabase() }
        if let artwork {
            var sizes: [String: Int] = [:]
            for name in (try? FileManager.default.contentsOfDirectory(atPath: layout.artwork.path)) ?? [] where name.hasSuffix(".ithmb") {
                sizes[name] = (try? FileManager.default.attributesOfItem(atPath: layout.artwork.appending(path: name).path)[.size] as? Int) ?? 0
            }
            room = ThumbnailAllocator(database: artwork, sizes: sizes, formats: model.artwork)
            guard model.sharesArtwork else {
                database.linkArtwork(Dictionary(artwork.images.map { ($0.trackID, $0.id) }, uniquingKeysWith: { a, _ in a }))
                return
            }
            let images = Set(artwork.images.map(\.id))
            for t in database.tracks { if let c = entries[t.persistentID]?.coverHash, images.contains(t.artworkID) { imageForCover[c] = t.artworkID } }
        }
    }

    /// Plays, ratings and On-The-Go playlists made on the iPod, before track positions change.
    private func importFromPod() throws {
        var present: Set<String> = []
        let bytes = try? DurableFiles.contents(layout.playCounts)
        // What an earlier sync wrote down counts if that sync got as far as saving the counts on the iPod.
        let aside = (try? DurableFiles.contents(layout.itunes.appending(path: Self.playCountsAside))).map(DurableFiles.sha256)
        try options.outbox?.settle(guid) { [record] in record.imported.contains($0) || $0 == aside }
        if let bytes {
            hasPlayCounts = true
            let hash = DurableFiles.sha256(bytes)
            present.insert(hash)
            if !record.imported.contains(hash) { try writeDown(bytes, hash) }
            if !record.imported.contains(hash), let counts = try? PlayCounts(parsing: bytes), let summary = try? database.merge(counts) { report.playCounts = summary }
        }
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: layout.itunes.path)) ?? []).filter { $0.hasPrefix("OTGPlaylistInfo") }.sorted()
        for name in names {
            let url = layout.itunes.appending(path: name)
            onTheGoFiles.append(url)
            guard let bytes = try? DurableFiles.contents(url) else { continue }
            let hash = DurableFiles.sha256(bytes)
            present.insert(hash)
            guard !record.imported.contains(hash), let tracks = try? database.onTheGoTracks(parsing: bytes), !tracks.isEmpty else { continue }
            let taken = Set(database.playlists.map(\.name))
            let title = (1...).lazy.map { "On-The-Go \($0)" }.first { !taken.contains($0) }!
            database.addPlaylist(named: title, trackIDs: tracks)
        }
        record.imported = present
    }

    private static let playCountsAside = "Play Counts.bak"

    /// Notes for the library's server what was played and rated, before the counts become part of the database.
    private func writeDown(_ bytes: [UInt8], _ hash: String) throws {
        guard let outbox = options.outbox, library.server != nil, let counts = try? PlayCounts(parsing: bytes), counts.rows.count <= database.tracks.count else { return }
        let songs = Set(library.tracks.compactMap(\.songID))
        let byAudio = Dictionary(library.tracks.compactMap { t in t.songID.map { (t.audioID, $0) } }, uniquingKeysWith: { a, _ in a })
        let news = zip(database.tracks, counts.rows).compactMap { t, r -> PlayBatch.Song? in
            let rating = r.rating.flatMap { $0 <= 100 && $0 != t.rating ? Int($0) / 20 : nil }
            guard r.plays > 0 || rating != nil, let e = entries[t.persistentID],
                  // The track may have come from a folder, or from another server.
                  let song = e.songID.flatMap({ songs.contains($0) ? $0 : nil }) ?? byAudio[e.audioID] else { return nil }
            return PlayBatch.Song(id: song, title: t.tags.title, plays: Int(r.plays), lastPlayed: r.lastPlayed.date().map { min($0, .now) }, rating: rating)
        }
        guard !news.isEmpty else { return }
        try outbox.add(PlayBatch(id: hash, pod: guid.description, place: library.place, songs: news))
        writtenDown = hash
    }

    // MARK: Playlists

    /// Makes jacket's playlists on the iPod what they should be, as far as their tracks are there. Runs before every save, so
    /// that a sync that's cut short leaves playlists that work.
    private func setPlaylists() {
        let old = record.playlists ?? [], wanted = plan.selection.playlists
        guard !old.isEmpty || !wanted.isEmpty else { return }
        let here = Dictionary(database.tracks.map { ($0.persistentID, $0.id) }, uniquingKeysWith: { a, _ in a })
        let bySource = Dictionary(entries.values.map { ($0.source, $0.persistentID) }, uniquingKeysWith: { a, _ in a })
        var ids = Dictionary(old.map { ($0.source, $0.persistentID) }, uniquingKeysWith: { a, _ in a }), taken = Set(database.playlists.map(\.persistentID)).union(ids.values)
        var lists: [(persistentID: UInt64, name: String, trackIDs: [UInt32])] = [], kept: [PlaylistEntry] = []
        for l in wanted where !kept.contains(where: { $0.source == l.id }) {
            let tracks = l.tracks.compactMap { (bySource[$0] ?? plan.matches[$0]).flatMap { here[$0] } }
            guard !tracks.isEmpty else { continue }
            if ids[l.id] == nil { var id = UInt64.random(in: 1...(.max)); while !taken.insert(id).inserted { id = .random(in: 1...(.max)) }; ids[l.id] = id }
            lists.append((ids[l.id]!, l.name, tracks))
            kept.append(PlaylistEntry(source: l.id, persistentID: ids[l.id]!))
        }
        database.setPlaylists(lists, managed: Set(old.map(\.persistentID)))
        record.playlists = kept
    }

    // MARK: Changes

    private func removeTracks() throws {
        guard !plan.removals.isEmpty else { return }
        onEvent(.phase(.removing))
        var ids: Set<UInt64> = [], paths: [String] = []
        for change in plan.removals {
            guard case .remove(let p) = change.kind, let track = database.track(persistentID: p.persistentID) else { continue }
            // Two entries can point at one file; it goes with the last of them.
            ids.insert(p.persistentID)
            paths.append(track.path)
            report.bytesRemoved += Int64(track.fileSize)
        }
        for t in database.tracks where ids.contains(t.persistentID) { releaseImage(of: t, except: ids) }
        database.removeTracks(persistentIDs: ids)
        for id in ids { entries[id] = nil }
        let used = Set(database.tracks.map { $0.path.lowercased() })
        filesToDelete += paths.filter { !used.contains($0.lowercased()) }
        journal.files += filesToDelete
        journal.removing = Array(ids)
        try journal.save(layout, step: options.step)
        for change in plan.removals { onEvent(.started(change.id)); onEvent(.finished(change.id)) }
        report.removed = plan.removals.count
        done += plan.removals.count
        uncommitted += plan.removals.count
        try commit(force: true)
    }

    private func updateTracks() throws {
        guard !plan.updates.isEmpty else { return }
        onEvent(.phase(.updating))
        for change in plan.updates {
            if control.isStopping { report.ending = .stopped; return }
            guard case .update(let t, let p) = change.kind, let entry = entries[p.persistentID], database.track(persistentID: p.persistentID) != nil else { continue }
            onEvent(.started(change.id))
            try database.updateTrack(persistentID: p.persistentID) { $0.tags = merge(t.tags.podTags, into: $0.tags); $0.dateModified = PodTime(.now) }
            if entry.coverHash != t.cover?.sha256 { try setCover(t, on: p.persistentID) }
            entries[p.persistentID] = makeEntry(t, p.persistentID, added: entry.added)
            onEvent(.finished(change.id))
            report.updated += 1
            done += 1
            uncommitted += 1
            if uncommitted >= 500 { try commit(force: true) }
        }
        try commit(force: true)
    }

    /// Comments and groupings on the iPod aren't jacket's business.
    private func merge(_ new: TrackTags, into old: TrackTags) -> TrackTags { var t = new; t.comment = old.comment; t.grouping = old.grouping; return t }

    private func makeEntry(_ t: LibraryTrack, _ id: UInt64, added: Date) -> RecordEntry {
        RecordEntry(t, persistentID: id, coverHash: artwork == nil && !model.artwork.isEmpty ? entries[id]?.coverHash : t.cover?.sha256, added: added)
    }

    // MARK: Adding

    private struct Job: Sendable { let change: PlannedChange; var track: LibraryTrack; let target: ConversionTarget, replacing: UInt64?, id: UInt64, path: String }
    private enum Prepared: Sendable { case ready(ConvertedAudio), failed(ChangeFailure), cancelled }

    private func addTracks() async throws {
        guard !plan.additions.isEmpty else { return }
        onEvent(.phase(.adding))
        var names = FileNames(layout, used: database.tracks.map(\.path)), ids = Set(database.tracks.map(\.persistentID))
        let jobs = plan.additions.compactMap { change -> Job? in
            guard case .add(let t, let target, let old) = change.kind else { return nil }
            var id = old?.persistentID ?? .random(in: 1...(.max))
            while old == nil, !ids.insert(id).inserted { id = .random(in: 1...(.max)) }
            return Job(change: change, track: t, target: target, replacing: old?.persistentID, id: id, path: names.next(target.fileExtension(for: t.format)))
        }

        let cancelled = SyncControl()
        var running: [Int: Task<Prepared, Never>] = [:], failure: (any Error)?
        do { try await addTracks(jobs, cancelled, &running) } catch { failure = error }
        // Nothing may still be reading the library or writing to the work folder after the sync.
        cancelled.stopAfterCurrentTrack()
        for t in running.values { _ = await t.value }
        if let failure { throw failure }
    }

    private func addTracks(_ jobs: [Job], _ cancelled: SyncControl, _ running: inout [Int: Task<Prepared, Never>]) async throws {
        // Several conversions run ahead of the one copy; the window keeps the Mac's disk from filling up.
        let converting = OperationQueue(), window = options.parallelConversions * 2
        converting.maxConcurrentOperationCount = options.parallelConversions
        converting.qualityOfService = .userInitiated
        var journaled = 0
        for (i, job) in jobs.enumerated() {
            if control.isStopping { report.ending = .stopped; break }
            for k in i..<min(i + window, jobs.count) where running[k] == nil {
                let next = jobs[k], library = library, work = work, target = work.appending(path: "\(k)." + next.target.fileExtension(for: next.track.format))
                running[k] = Task { await withCheckedContinuation { c in converting.addOperation { c.resume(returning: Self.prepare(next, library, target, cancelled)) } } }
            }
            // Names go into the journal before the files exist.
            if i == journaled {
                let batch = jobs[i..<min(i + options.tracksPerCommit, jobs.count)]
                journaled = i + batch.count
                journal = Journal(started: journal.started, total: plan.count, done: done, files: batch.map(\.path) + batch.compactMap { j in j.replacing.flatMap { database.track(persistentID: $0)?.path } },
                                  adding: batch.filter { $0.replacing == nil }.map(\.id))
                try journal.save(layout, step: options.step)
            }
            onEvent(.started(job.change.id))
            let prepared = await running.removeValue(forKey: i)!.value
            switch prepared {
            case .cancelled: report.ending = .stopped
            case .failed(let failure):
                if !library.isReachable { report.ending = .libraryUnreachable; break }
                report.failures.append(.init(id: job.change.id, title: job.track.tags.title, failure: failure))
                onEvent(.failed(job.change.id, failure))
                done += 1
            case .ready(let audio):
                defer { try? FileManager.default.removeItem(at: audio.url) }
                do {
                    if try keep(job, audio) { onEvent(.finished(job.change.id)); break }
                    guard pod.currentFreeSpace() > Int64(audio.size) + SyncPlan.reserve / 2 else { report.ending = .podFull; break }
                    try copy(job, audio)
                    onEvent(.finished(job.change.id))
                } catch let e as FileError where e.isOutOfSpace { report.ending = .podFull } catch let e as FileError where Pod(at: layout.volume) != nil {
                    // The iPod is still there but didn't take this file. What's done so far can be saved.
                    _ = e
                    report.ending = .podRefusedFile
                }
            }
            if report.ending != .complete { break }
            if i + 1 == journaled || Date().timeIntervalSince(lastCommit) > options.secondsPerCommit { try commit(force: false) }
        }
    }

    /// Gets the file from the server first if that's where it is, and converts it.
    private static func prepare(_ job: Job, _ library: Library, _ target: URL, _ cancelled: SyncControl) -> Prepared {
        guard let server = library.server else { return convert(job, library.url(of: job.track), target, cancelled) }
        if cancelled.isStopping { return .cancelled }
        let ext = (job.track.path as NSString).pathExtension
        let original = target.deletingPathExtension().appendingPathExtension("original." + ext)
        defer { try? FileManager.default.removeItem(at: original) }
        do { try server.fetch(job.track, to: original, isCancelled: { cancelled.isStopping }) } catch {
            if cancelled.isStopping { return .cancelled }
            return .failed((error as? LibraryError)?.reason == .changed ? .sourceChanged : .sourceUnreadable)
        }
        // The date on the server doesn't matter: `fetch` has compared the file itself.
        var fetched = job
        fetched.track.modified = (try? original.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) } ?? 0
        return convert(fetched, original, target, cancelled)
    }

    private static func convert(_ job: Job, _ source: URL, _ target: URL, _ cancelled: SyncControl) -> Prepared {
        if cancelled.isStopping { return .cancelled }
        // The system's encoders use large buffers; without this the allocator holds on to more than a gigabyte of them.
        defer { malloc_zone_pressure_relief(nil, 0) }
        func isUnchanged() -> Bool {
            var fresh = source
            fresh.removeAllCachedResourceValues()
            guard let v = try? fresh.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return false }
            return v.fileSize == job.track.size && Int64(((v.contentModificationDate ?? .distantPast).timeIntervalSince1970 * 1000).rounded()) == job.track.modified
        }
        guard FileManager.default.isReadableFile(atPath: source.path) else { return .failed(.sourceUnreadable) }
        guard isUnchanged() else { return .failed(.sourceChanged) }
        do {
            let audio = try Converter().convert(job.track, at: source, to: target, target: job.target, isCancelled: { cancelled.isStopping })
            guard isUnchanged() else { try? FileManager.default.removeItem(at: target); return .failed(.sourceChanged) }
            return .ready(audio)
        } catch ConversionError.cancelled { return .cancelled } catch ConversionError.unreadable { return .failed(.sourceUnreadable) } catch ConversionError.damagedSource(let s) { return .failed(isUnchanged() ? .sourceDamaged(at: s) : .sourceChanged) } catch ConversionError.unsupportedChannels(let n) { return .failed(.notSupported("\(n) channels")) } catch { return .failed(.notSupported("\(error)")) }
    }

    /// Leaves the copy on the iPod where it is if the new one has the same samples, for example after Apple Lossless
    /// became FLAC in the library. Reading it is quicker than writing, and easier on an old disk.
    private func keep(_ job: Job, _ audio: ConvertedAudio) throws -> Bool {
        let t = job.track
        guard audio.codec == .appleLossless, job.replacing != nil, let entry = entries[job.id], entry.sourceCodec == .flac || entry.sourceCodec == .appleLossless,
              let old = database.track(persistentID: job.id), old.sampleRate == audio.sampleRate, old.milliseconds == audio.milliseconds,
              let file = layout.file(old.path), Converter.haveSameSamples(file, audio.url) else { return false }
        try database.updateTrack(persistentID: job.id) { $0.tags = merge(t.tags.podTags, into: $0.tags); $0.dateModified = PodTime(.now) }
        if entry.coverHash != t.cover?.sha256 || !old.hasArtwork { try setCover(t, on: job.id) }
        entries[job.id] = makeEntry(t, job.id, added: entry.added)
        report.kept = (report.kept ?? 0) + 1
        done += 1
        uncommitted += 1
        return true
    }

    private func copy(_ job: Job, _ audio: ConvertedAudio) throws {
        guard let target = layout.file(job.path) else { throw SyncError.internalCheckFailed("path") }
        try DurableFiles.copy(audio.url, to: target, readBack: options.readsBack, step: options.step)
        let t = job.track, now = PodTime(.now)
        func fill(_ p: inout Track) {
            p.tags = merge(t.tags.podTags, into: p.tags)
            p.setAudio(AudioProperties(codec: AudioProperties.Codec(rawValue: audio.codec.rawValue)!, fileSize: audio.size, milliseconds: audio.milliseconds, kilobitsPerSecond: audio.kilobitsPerSecond,
                                       sampleRate: audio.sampleRate, gapless: audio.gapless.map { GaplessInfo(encoderDelay: $0.encoderDelay, padding: $0.padding, sampleCount: $0.sampleCount, mp3PayloadSize: $0.mp3PayloadSize) }))
            p.path = job.path
            p.dateModified = now
        }
        if job.replacing != nil, let old = database.track(persistentID: job.id) {
            // The new copy takes over the old one's place, ratings, counts and playlists.
            try database.updateTrack(persistentID: job.id, fill)
            filesToDelete.append(old.path)
            if entries[job.id]?.coverHash != t.cover?.sha256 || !old.hasArtwork { try setCover(t, on: job.id) }
        } else {
            var new = Track(id: 0, persistentID: job.id)
            fill(&new)
            new.dateAdded = now
            database.add(new)
            try setCover(t, on: job.id)
        }
        entries[job.id] = makeEntry(t, job.id, added: entries[job.id]?.added ?? .now)
        report.added += 1
        report.bytesAdded += Int64(audio.size)
        if job.target == .copy { report.copied += 1 } else { report.converted += 1 }
        done += 1
        uncommitted += 1
    }

    // MARK: Covers

    private func setCover(_ t: LibraryTrack, on id: UInt64) throws {
        guard artwork != nil, let track = database.track(persistentID: id) else { return }
        releaseImage(of: track, except: [id])
        var image: (id: UInt32, size: Int) = (0, 0)
        if let cover = t.cover {
            if model.sharesArtwork, let known = imageForCover[cover.sha256], let existing = artwork!.image(id: known) {
                image = (known, max(existing.sourceSize - 1, 1))
                unusedImages.remove(known)
            } else if let picture = render(cover.sha256, of: t) {
                var placed: [(format: ArtworkFormat, location: ThumbnailLocation)] = []
                for f in model.artwork {
                    let place = room!.allocate(f)
                    options.step("pixels \(place.file)")
                    try DurableFiles.write(picture.pixels[f.id]!, to: layout.artwork.appending(path: place.file), at: place.offset)
                    placed.append((f, place))
                }
                image = (artwork!.add(trackID: id, sourceSize: picture.size, thumbnails: placed), picture.size)
                if model.sharesArtwork { imageForCover[cover.sha256] = image.id }
                artworkChanged = true
            } else { report.coversMissing.append(t.path) }
        }
        try database.updateTrack(persistentID: id) { $0.setArtwork(id: image.id, sourceSize: image.size) }
    }

    private func render(_ cover: String, of t: LibraryTrack) -> (size: Int, pixels: [UInt32: [UInt8]])? {
        if let r = rendered, r.cover == cover { return (r.size, r.pixels) }
        guard let data = try? library.coverData(for: t), let pixels = try? Thumbnail.render(data, formats: model.artwork) else { return nil }
        rendered = (cover, data.count, pixels)
        return (data.count, pixels)
    }

    /// Notes that these tracks stop showing their image; if nobody else shows it, it can go.
    private func releaseImage(of track: Track, except ids: Set<UInt64>) {
        let image = track.artworkID
        guard image != 0, artwork != nil else { return }
        if let other = database.tracks.first(where: { $0.artworkID == image && !ids.contains($0.persistentID) }) {
            if artwork!.image(id: image)?.trackID == track.persistentID { artwork!.setTrack(other.persistentID, forImage: image); artworkChanged = true }
        } else { unusedImages.insert(image) }
    }

    // MARK: Committing

    /// Makes everything done so far count. The order matters: audio and pixels, then the artwork database, then
    /// jacket's record, then the music database, and only then the deletions.
    private func commit(force: Bool) throws {
        guard force || uncommitted > 0 else { return }
        setPlaylists()
        try DurableFiles.flushDrive(layout.volume)
        if artworkChanged, let artwork {
            try DurableFiles.replace(layout.artworkDatabase, with: checked(artwork), step: options.step)
            artworkChanged = false
        }

        let bytes = try database.serialized(signedFor: model.signature.signer(guid)), hash = DurableFiles.sha256(bytes)
        guard try model.signature.isValid(on: bytes, for: guid), let again = try? MusicDatabase(parsing: bytes), again.tracks.count == database.tracks.count, again.playlists.map(\.trackIDs) == database.playlists.map(\.trackIDs) else { throw SyncError.internalCheckFailed("music database") }
        record.entries = entries.values.sorted { $0.persistentID < $1.persistentID }
        let file = RecordFile(generations: [.init(databaseHash: databaseHash, record: committedRecord), .init(databaseHash: hash, record: record)])
        try DurableFiles.replace(RecordFile.url(layout), with: file.bytes(), step: options.step)

        if hash != databaseHash {
            guard let present = try? DurableFiles.sha256(of: layout.database) else { throw SyncError.podFailed("the database can't be read") }
            guard present == databaseHash else { throw SyncError.databaseChangedByOthers }
            try DurableFiles.replace(layout.database, with: bytes, step: options.step)
            databaseHash = hash
        }
        committedRecord = record
        uncommitted = 0
        lastCommit = .now
        onEvent(.committed(done: done, total: plan.count))

        // Also when they couldn't be merged: the file counts by position, and the positions have just changed.
        if hasPlayCounts {
            options.step("put play counts aside")
            let old = layout.itunes.appending(path: Self.playCountsAside)
            if rename(layout.playCounts.path, old.path) != 0, errno != ENOENT { throw SyncError.podFailed("Play Counts can't be renamed") }
            hasPlayCounts = false
            if let id = writtenDown { try options.outbox?.confirm(id, of: guid); writtenDown = nil }
        }
        for f in onTheGoFiles { options.step("drop \(f.lastPathComponent)"); try DurableFiles.remove(f) }
        onTheGoFiles = []
        for p in filesToDelete {
            guard let url = layout.file(p) else { continue }
            options.step("delete \(url.lastPathComponent)")
            try DurableFiles.remove(url)
        }
        filesToDelete = []
        if !unusedImages.isEmpty, artwork != nil {
            artwork!.removeImages(ids: unusedImages)
            imageForCover = imageForCover.filter { !unusedImages.contains($0.value) }
            unusedImages = []
            try DurableFiles.replace(layout.artworkDatabase, with: checked(artwork!), step: options.step)
        }
    }

    private func checked(_ artwork: ArtworkDatabase) throws -> [UInt8] {
        let bytes = artwork.serialized()
        guard (try? ArtworkDatabase(parsing: bytes))?.images.count == artwork.images.count else { throw SyncError.internalCheckFailed("artwork database") }
        return bytes
    }
}

/// Hands out short, unused file names, spread over the iPod's folders.
struct FileNames {
    private var used: Set<String>
    private var folders: [String]
    private var turn = Int.random(in: 0..<50)

    init(_ layout: PodLayout, used: [String]) {
        self.used = Set(used.map { $0.lowercased() })
        let names = (try? FileManager.default.contentsOfDirectory(atPath: layout.music.path)) ?? []
        folders = names.filter { $0.wholeMatch(of: /[Ff]\d\d/) != nil }.sorted()
        if folders.isEmpty {
            folders = ["F00"]
            try? FileManager.default.createDirectory(at: layout.music.appending(path: "F00"), withIntermediateDirectories: true)
        }
        for f in folders { for n in (try? FileManager.default.contentsOfDirectory(atPath: layout.music.appending(path: f).path)) ?? [] { self.used.insert("ipod_control/music/\(f)/\(n)".lowercased()) } }
    }

    mutating func next(_ fileExtension: String) -> String {
        turn += 1
        let folder = folders[turn % folders.count], letters = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        while true {
            let path = "iPod_Control/Music/\(folder)/\(String((0..<6).map { _ in letters.randomElement()! })).\(fileExtension)"
            if used.insert(path.lowercased()).inserted { return path }
        }
    }
}
