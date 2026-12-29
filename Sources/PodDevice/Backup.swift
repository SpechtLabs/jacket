import Foundation
import PodDB

public enum BackupError: Error, Equatable, Sendable {
    case noGUID
    case copyDiffers(String)
    case damaged(String)
    /// The iPod's disk didn't give out this folder or database, so a copy would be incomplete.
    case unreadable(String)
    /// The backup belongs to another iPod.
    case otherDevice
    case noDatabase
}

/// A copy of an iPod's databases on the Mac.
public struct Backup: Sendable, Codable, Identifiable, Equatable {
    public enum Scope: String, Sendable, Codable {
        /// iPod_Control/iTunes, Artwork, Device and jacket's own folder. What a sync can change, apart from music files.
        case databases
        /// Every file on the volume.
        case everything
    }
    public struct File: Sendable, Codable, Equatable { public var path: String, size: Int, sha256: String }

    public let id: String
    public let guid: FireWireGUID
    public let date: Date
    public let scope: Scope
    public let files: [File]
    /// Paths the system wouldn't let us read, such as the Spotlight index.
    public let skipped: [String]
    public var totalSize: Int { files.reduce(0) { $0 + $1.size } }
}

/// Keeps backups in a folder on the Mac, one subfolder per iPod.
public struct BackupStore: Sendable {
    public let folder: URL
    /// Database backups kept per iPod. The oldest one, from before jacket's first change, always stays.
    public let keep: Int

    public init(folder: URL, keep: Int = 10) { self.folder = folder; self.keep = max(keep, 2) }

    public static var standardFolder: URL { URL.applicationSupportDirectory.appending(path: "jacket/Backups", directoryHint: .isDirectory) }

    private func root(_ guid: FireWireGUID) -> URL { folder.appending(path: guid.description, directoryHint: .isDirectory) }
    public func location(of backup: Backup) -> URL { root(backup.guid).appending(path: backup.id, directoryHint: .isDirectory) }

    /// What jacket writes to, so what a backup of the databases has to hold. Otherwise it may leave out what the system doesn't let it read.
    private static let needed = ["iPod_Control/iTunes", "iPod_Control/Artwork", "iPod_Control/jacket"]

    /// Copies, flushes, reads the copy again and compares hashes. The backup appears under its name only when all is well.
    /// `sparing` is a backup that must not make room for the new one, because it's about to be restored.
    public func create(of pod: Pod, scope: Backup.Scope = .databases, sparing: Backup? = nil, now: Date = .now, progress: (@Sendable (_ file: String, _ bytesDone: Int) -> Void)? = nil) throws -> Backup {
        guard let guid = pod.guid else { throw BackupError.noGUID }
        let manager = FileManager.default
        let stamp = now.formatted(Date.ISO8601FormatStyle(dateSeparator: .dash, timeSeparator: .omitted, includingFractionalSeconds: true, timeZone: .gmt)).replacingOccurrences(of: ":", with: "")
        let id = stamp + (scope == .everything ? "-everything" : "")
        let final = root(guid).appending(path: id, directoryHint: .isDirectory)
        let partial = root(guid).appending(path: "." + id + ".partial", directoryHint: .isDirectory)
        try manager.createDirectory(at: partial, withIntermediateDirectories: true)
        do {
            var files: [Backup.File] = [], skipped: [String] = [], done = 0
            let starts: [String] = scope == .everything ? [""] : ["iPod_Control/iTunes", "iPod_Control/Artwork", "iPod_Control/Device", "iPod_Control/jacket"]
            var pending = starts
            while let path = pending.popLast() {
                let source = path.isEmpty ? pod.layout.volume : pod.layout.volume.appending(path: path)
                let found: [String]?
                do { found = try DurableFiles.names(in: source) } catch {
                    if path.isEmpty || scope == .databases && Self.needed.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { throw BackupError.unreadable(path) }
                    skipped.append(path)
                    continue
                }
                guard let names = found else { continue }
                let target = partial.appending(path: "files/" + path)
                try manager.createDirectory(at: target, withIntermediateDirectories: true)
                for name in names.sorted() where !name.hasSuffix(DurableFiles.temporarySuffix) {
                    let child = path.isEmpty ? name : path + "/" + name, from = source.appending(path: name)
                    let kind = try manager.attributesOfItem(atPath: from.path)[.type] as? FileAttributeType
                    if kind == .typeDirectory { pending.append(child); continue }
                    guard kind == .typeRegular else { skipped.append(child); continue }
                    let to = target.appending(path: name)
                    let hash: String
                    do { hash = try DurableFiles.copy(from, to: to, readBack: false) } catch let e as FileError where e.operation == "open" && (e.code == EACCES || e.code == EPERM) {
                        if scope == .databases, child == "iPod_Control/iTunes/iTunesDB" { throw BackupError.unreadable(child) }
                        skipped.append(child)
                        continue
                    }
                    guard try DurableFiles.sha256(of: to, uncached: true) == hash else { throw BackupError.copyDiffers(child) }
                    let size = try manager.attributesOfItem(atPath: to.path)[.size] as? Int ?? 0
                    files.append(.init(path: child, size: size, sha256: hash))
                    done += size
                    progress?(child, done)
                }
            }
            let backup = Backup(id: id, guid: guid, date: Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down)), scope: scope, files: files.sorted { $0.path < $1.path }, skipped: skipped.sorted())
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try DurableFiles.replace(partial.appending(path: "manifest.json"), with: [UInt8](encoder.encode(backup)))
            try manager.moveItem(at: partial, to: final)
            prune(guid, sparing: sparing)
            return backup
        } catch {
            try? manager.removeItem(at: partial)
            throw error
        }
    }

    /// Newest first.
    public func list(for guid: FireWireGUID) -> [Backup] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root(guid).path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.sorted(by: >).compactMap {
            (try? Data(contentsOf: root(guid).appending(path: $0 + "/manifest.json"))).flatMap { try? decoder.decode(Backup.self, from: $0) }
        }
    }

    /// Reads every file of a backup again and compares it with the manifest.
    public func verify(_ backup: Backup) throws {
        for f in backup.files {
            guard (try? DurableFiles.sha256(of: location(of: backup).appending(path: "files/" + f.path))) == f.sha256 else { throw BackupError.damaged(f.path) }
        }
    }

    /// Puts the databases of a backup back. Music files aren't touched; the returned list names the ones the restored
    /// database expects but the iPod no longer has.
    ///
    /// Works even if the iPod's present database is damaged: the backup's own signature has to match the iPod instead.
    @discardableResult
    public func restore(_ backup: Backup, to pod: Pod, step: StepHook = { _ in }) throws -> [String] {
        guard let guid = pod.guid, guid == backup.guid else { throw BackupError.otherDevice }
        let signature = try pod.supportedCapabilities.signature
        try verify(backup)
        let source = location(of: backup).appending(path: "files"), layout = pod.layout
        let databasePath = "iPod_Control/iTunes/iTunesDB"
        guard backup.files.contains(where: { $0.path == databasePath }) else { throw BackupError.noDatabase }
        let bytes = try DurableFiles.contents(source.appending(path: databasePath))
        guard try signature.isValid(on: bytes, for: guid) else { throw GateError.signatureMismatch }
        let database = try MusicDatabase(parsing: bytes)

        // Play counts and On-The-Go lists refer to track positions of the database that goes away.
        let kept = Set(backup.files.map(\.path))
        for name in (try? FileManager.default.contentsOfDirectory(atPath: layout.itunes.path)) ?? []
        where (name == "Play Counts" || name.hasPrefix("OTGPlaylistInfo")) && !kept.contains("iPod_Control/iTunes/" + name) {
            step("drop \(name)")
            try DurableFiles.remove(layout.itunes.appending(path: name))
        }
        // Pixels, then what points at them, the music database last.
        func rank(_ path: String) -> Int { path == databasePath ? 3 : path.hasSuffix("/ArtworkDB") ? 2 : path.hasSuffix(".ithmb") ? 0 : 1 }
        let scope = ["iPod_Control/iTunes/", "iPod_Control/Artwork/", "iPod_Control/jacket/"]
        for file in backup.files.sorted(by: { (rank($0.path), $0.path) < (rank($1.path), $1.path) }) where scope.contains(where: file.path.hasPrefix) {
            let target = layout.volume.appending(path: file.path)
            if (try? DurableFiles.sha256(of: target)) == file.sha256 { continue }
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try DurableFiles.flushDrive(layout.volume)
            try DurableFiles.copy(source.appending(path: file.path), to: target, readBack: true, step: step)
        }
        try DurableFiles.flushDrive(layout.volume)
        return database.tracks.map(\.path).filter { p in layout.file(p).map { !FileManager.default.fileExists(atPath: $0.path) } ?? true }
    }

    private func prune(_ guid: FireWireGUID, sparing: Backup?) {
        let old = list(for: guid).filter { $0.scope == .databases }
        guard old.count > keep else { return }
        for b in old.dropFirst(keep - 1).dropLast() where b.id != sparing?.id { try? FileManager.default.removeItem(at: location(of: b)) }
    }
}
