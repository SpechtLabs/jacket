import Foundation
import PodDB

/// Why jacket won't write to an iPod.
public enum GateError: Error, Equatable, Sendable {
    /// The device didn't give a usable FireWire GUID.
    case noGUID
    /// A USB iPod that isn't a classic.
    case unsupportedModel
    case readOnlyVolume
    /// There's no database. An empty iPod has to be set up on purpose, see ``WriteAccess/initializing(_:named:)``.
    case noDatabase
    /// The power went while the database was being replaced. The new one is complete and only needs its name.
    case unfinishedReplacement
    case unreadableDatabase(String)
    /// The database is signed in a way only other models use.
    case unsupportedSignature(Int)
    /// The database's signature doesn't belong to this GUID, so ours wouldn't be accepted either.
    case signatureMismatch
    /// Writing back what was read doesn't give the same bytes: there's something in there we don't understand.
    case notReproducible(offset: Int)
    /// Setting up was asked for, but there is music on the iPod.
    case notEmpty
    /// The iPod or its database changed since the check.
    case changedSinceCheck
}

/// Proof that an iPod may be written to. Everything that writes music asks for one, and only the checks here make one.
public struct WriteAccess: Sendable {
    public let pod: Pod
    public let guid: FireWireGUID
    /// SHA-256 of the database that passed.
    public let databaseHash: String

    private init(pod: Pod, guid: FireWireGUID, databaseHash: String) { self.pod = pod; self.guid = guid; self.databaseHash = databaseHash }

    /// The gate. Signs the iPod's own database in memory with the GUID found and compares; also makes sure that
    /// reading and writing the database loses nothing. Changes nothing on the iPod.
    ///
    /// With `finishing` it first finishes a replacement which a power cut stopped halfway. That's a change, so only pass it
    /// while holding the iPod's lock; `checking(_:lockingIn:)` in PodSync does.
    public static func checking(_ pod: Pod, finishing: Bool = false) throws -> WriteAccess {
        let (guid, bytes) = try check(pod, finishing: finishing)
        return WriteAccess(pod: pod, guid: guid, databaseHash: DurableFiles.sha256(bytes))
    }

    private static func check(_ pod: Pod, finishing: Bool = false) throws -> (FireWireGUID, [UInt8]) {
        let guid = try checkDevice(pod)
        if !FileManager.default.fileExists(atPath: pod.layout.database.path) { try finishReplacement(pod, guid, isAllowed: finishing) }
        let bytes = try DurableFiles.contents(pod.layout.database)
        do {
            var database = try MusicDatabase(parsing: bytes)
            guard try Hash58.verify(bytes, guid: guid) else { throw GateError.signatureMismatch }
            let again = try database.serialized(signedFor: guid)
            if again != bytes { throw GateError.notReproducible(offset: zip(again, bytes).enumerated().first { $1.0 != $1.1 }?.offset ?? min(again.count, bytes.count)) }
        } catch PodDBError.unsupportedSignature(let scheme) {
            throw GateError.unsupportedSignature(scheme)
        } catch let error as PodDBError {
            throw GateError.unreadableDatabase("\(error)")
        }
        return (guid, bytes)
    }

    /// FAT has no atomic rename. If the power goes in between, the old database is gone and the new one, complete and
    /// flushed, still has its temporary name.
    private static func finishReplacement(_ pod: Pod, _ guid: FireWireGUID, isAllowed: Bool) throws {
        let database = pod.layout.database, waiting = database.appendingPathExtension("jacket-tmp")
        guard let bytes = try? DurableFiles.contents(waiting), (try? MusicDatabase(parsing: bytes)) != nil,
              (try? Hash58.verify(bytes, guid: guid)) == true else { throw GateError.noDatabase }
        guard isAllowed else { throw GateError.unfinishedReplacement }
        guard rename(waiting.path, database.path) == 0 else { throw FileError("rename", database.path) }
        try DurableFiles.flushDrive(database.deletingLastPathComponent())
    }

    private static func checkDevice(_ pod: Pod) throws -> FireWireGUID {
        if let usb = pod.usb, !usb.isClassic { throw GateError.unsupportedModel }
        guard let guid = pod.guid else { throw GateError.noGUID }
        guard !pod.isReadOnly else { throw GateError.readOnlyVolume }
        return guid
    }

    /// Sets up an iPod that has no music: makes the folders and a signed, empty database. Refuses if there is any
    /// track in a database or any file in the music folder.
    public static func initializing(_ pod: Pod, named name: String) throws -> WriteAccess {
        let guid = try checkDevice(pod)
        let files = FileManager.default, layout = pod.layout
        if files.fileExists(atPath: layout.database.path) {
            let bytes = try DurableFiles.contents(layout.database)
            if !bytes.isEmpty {
                guard let old = try? MusicDatabase(parsing: bytes) else { throw GateError.unreadableDatabase("an existing database can't be read") }
                guard old.tracks.isEmpty else { throw GateError.notEmpty }
            }
        }
        if let walk = files.enumerator(at: layout.music, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let url as URL in walk where !url.lastPathComponent.hasPrefix(".") {
                if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { throw GateError.notEmpty }
            }
        }
        for folder in [layout.itunes, layout.artwork, layout.device, layout.jacket] + (0..<50).map({ layout.music.appending(path: $0 < 10 ? "F0\($0)" : "F\($0)") }) {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        var database = MusicDatabase(named: name)
        try DurableFiles.replace(layout.database, with: database.serialized(signedFor: guid))
        return try checking(pod)
    }

    /// Checks again that the same iPod is there with the same database.
    public func confirm() throws {
        guard let now = Pod(at: pod.layout.volume), now.guid == guid else { throw GateError.changedSinceCheck }
        let (_, bytes) = try Self.check(now)
        guard DurableFiles.sha256(bytes) == databaseHash else { throw GateError.changedSinceCheck }
    }

    /// Access to the same iPod after its database was replaced; runs all checks again.
    public func renewed() throws -> WriteAccess {
        guard let now = Pod(at: pod.layout.volume), now.guid == guid else { throw GateError.changedSinceCheck }
        return try Self.checking(now)
    }
}
