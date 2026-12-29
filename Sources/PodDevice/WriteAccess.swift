import Foundation
import PodDB

/// Why jacket won't write to an iPod.
public enum GateError: Error, Equatable, Sendable {
    /// The device didn't give a usable FireWire GUID.
    case noGUID
    /// A USB iPod that jacket can't place.
    case unsupportedModel
    /// A known model that jacket can't write to; ``PodModel/Generation/obstacle`` says why.
    case unsupportedGeneration(PodModel.Generation)
    case readOnlyVolume
    /// There's no database. An empty iPod has to be set up on purpose, see ``WriteAccess/initializing(_:named:)``.
    case noDatabase
    /// The power went while the database was being replaced. The new one is complete and only needs its name.
    case unfinishedReplacement
    /// There's no database, and on this model jacket doesn't make the first one: it could compare it with nothing.
    case needsFinderSetup
    case unreadableDatabase(String)
    /// The disk didn't say what's at this path. That's not the same as nothing being there.
    case unreadable(String)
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

extension Pod {
    /// What the gate goes by. Throws if jacket can't write to this model.
    public var supportedCapabilities: PodCapabilities {
        get throws {
            // A folder or disk image that doesn't say what it is counts as a classic; its signature has to prove that.
            let generation = usb == nil && model.generation == .unknown ? .classicAny : model.generation
            guard generation != .unknown else { throw GateError.unsupportedModel }
            guard let c = generation.capabilities else { throw GateError.unsupportedGeneration(generation) }
            return c
        }
    }
}

/// Proof that an iPod may be written to. Everything that writes music asks for one, and only the checks here make one.
public struct WriteAccess: Sendable {
    public let pod: Pod
    public let guid: FireWireGUID
    /// What this model needs.
    public let capabilities: PodCapabilities
    /// SHA-256 of the database that passed.
    public let databaseHash: String

    private init(pod: Pod, guid: FireWireGUID, capabilities: PodCapabilities, databaseHash: String) {
        self.pod = pod; self.guid = guid; self.capabilities = capabilities; self.databaseHash = databaseHash
    }

    /// The gate. Signs the iPod's own database in memory with the GUID found and compares; also makes sure that
    /// reading and writing the database loses nothing. Changes nothing on the iPod.
    ///
    /// With `finishing` it first finishes a replacement which a power cut stopped halfway. That's a change, so only pass it
    /// while holding the iPod's lock; `checking(_:lockingIn:)` in PodSync does.
    public static func checking(_ pod: Pod, finishing: Bool = false) throws -> WriteAccess {
        let (guid, capabilities, bytes) = try check(pod, finishing: finishing)
        return WriteAccess(pod: pod, guid: guid, capabilities: capabilities, databaseHash: DurableFiles.sha256(bytes))
    }

    private static func check(_ pod: Pod, finishing: Bool = false) throws -> (FireWireGUID, PodCapabilities, [UInt8]) {
        let (guid, capabilities) = try checkDevice(pod), signature = capabilities.signature
        if try !answer({ try DurableFiles.exists(pod.layout.database) }) {
            do { try finishReplacement(pod, guid, signature, isAllowed: finishing) } catch GateError.noDatabase where capabilities.isExperimental { throw GateError.needsFinderSetup }
        }
        let bytes = try DurableFiles.contents(pod.layout.database)
        do {
            var database = try MusicDatabase(parsing: bytes)
            guard try signature.isValid(on: bytes, for: guid) else { throw GateError.signatureMismatch }
            let again = try database.serialized(signedFor: signature.signer(guid))
            if again != bytes { throw GateError.notReproducible(offset: zip(again, bytes).enumerated().first { $1.0 != $1.1 }?.offset ?? min(again.count, bytes.count)) }
        } catch PodDBError.unsupportedSignature(let scheme) {
            throw GateError.unsupportedSignature(scheme)
        } catch let error as PodDBError {
            throw GateError.unreadableDatabase("\(error)")
        }
        return (guid, capabilities, bytes)
    }

    /// FAT has no atomic rename. If the power goes in between, the old database is gone and the new one, complete and
    /// flushed, still has its temporary name.
    private static func finishReplacement(_ pod: Pod, _ guid: FireWireGUID, _ signature: PodCapabilities.Signature, isAllowed: Bool) throws {
        let database = pod.layout.database, waiting = database.appendingPathExtension("jacket-tmp")
        guard try answer({ try DurableFiles.exists(waiting) }) else { throw GateError.noDatabase }
        let bytes = try answer { try DurableFiles.contents(waiting) }
        guard (try? MusicDatabase(parsing: bytes)) != nil,
              (try? signature.isValid(on: bytes, for: guid)) == true else { throw GateError.noDatabase }
        guard isAllowed else { throw GateError.unfinishedReplacement }
        guard rename(waiting.path, database.path) == 0 else { throw FileError("rename", database.path) }
        try DurableFiles.flushDrive(database.deletingLastPathComponent())
    }

    /// Turns a disk's failure to answer into a refusal.
    private static func answer<T>(_ look: () throws -> T) throws -> T {
        do { return try look() } catch let e as FileError { throw GateError.unreadable(e.path) }
    }

    /// Whether there's a file in this folder or below. One that can't be read may well hold songs, so that throws.
    private static func hasFiles(_ folder: URL) throws -> Bool {
        var pending = [folder]
        while let folder = pending.popLast() {
            for name in try DurableFiles.names(in: folder) ?? [] {
                let url = folder.appending(path: name)
                var s = stat()
                guard lstat(url.path, &s) == 0 else { throw FileError("look at", url.path) }
                if s.st_mode & S_IFMT == S_IFDIR { pending.append(url) } else if s.st_mode & S_IFMT == S_IFREG, !name.hasPrefix(".") { return true }
            }
        }
        return false
    }

    private static func checkDevice(_ pod: Pod) throws -> (FireWireGUID, PodCapabilities) {
        let capabilities = try pod.supportedCapabilities
        guard let guid = pod.guid else { throw GateError.noGUID }
        guard !pod.isReadOnly else { throw GateError.readOnlyVolume }
        return (guid, capabilities)
    }

    /// Throws what `initializing` would refuse this iPod for, whatever is on its disk: its model, no GUID, a read-only volume.
    public static func checkSettingUp(_ pod: Pod) throws { _ = try deviceToSetUp(pod) }

    private static func deviceToSetUp(_ pod: Pod) throws -> FireWireGUID {
        let (guid, capabilities) = try checkDevice(pod)
        guard !capabilities.isExperimental else { throw GateError.needsFinderSetup }
        return guid
    }

    /// Sets up an iPod that has no music: makes the folders and a signed, empty database. Refuses if there is any
    /// track in a database or any file in the music folder, if it can't tell because the disk
    /// doesn't answer, and on every model but the classic. Call it while holding the iPod's lock.
    public static func initializing(_ pod: Pod, named name: String) throws -> WriteAccess {
        let guid = try deviceToSetUp(pod), files = FileManager.default, layout = pod.layout
        if try answer({ try DurableFiles.exists(layout.database) }) {
            let bytes = try answer { try DurableFiles.contents(layout.database) }
            if !bytes.isEmpty {
                guard let old = try? MusicDatabase(parsing: bytes) else { throw GateError.unreadableDatabase("an existing database can't be read") }
                guard old.tracks.isEmpty else { throw GateError.notEmpty }
            }
        }
        if try answer({ try hasFiles(layout.music) }) { throw GateError.notEmpty }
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
        let (_, _, bytes) = try Self.check(now)
        guard DurableFiles.sha256(bytes) == databaseHash else { throw GateError.changedSinceCheck }
    }

    /// Access to the same iPod after its database was replaced; runs all checks again.
    public func renewed() throws -> WriteAccess {
        guard let now = Pod(at: pod.layout.volume), now.guid == guid else { throw GateError.changedSinceCheck }
        return try Self.checking(now)
    }
}
