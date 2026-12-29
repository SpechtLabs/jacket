import Foundation
import PodDB
import PodDevice

public struct CommandFailed: Error { public let command: String, output: String, status: Int32 }

/// Runs a program and returns what it printed.
@discardableResult
public func run(_ program: String, _ arguments: [String], environment: [String: String] = [:], allowFailure: Bool = false) throws -> (output: String, status: Int32) {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(filePath: program)
    p.arguments = arguments
    p.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
    p.standardOutput = pipe
    p.standardError = pipe
    try p.run()
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    p.waitUntilExit()
    let status = p.terminationReason == .uncaughtSignal ? -p.terminationStatus : p.terminationStatus
    if status != 0, !allowFailure { throw CommandFailed(command: ([program] + arguments).joined(separator: " "), output: output, status: status) }
    return (output, status)
}

/// A folder that goes away with the test.
public final class Scratch: Sendable {
    public let url: URL
    public init() {
        url = URL.temporaryDirectory.appending(path: "jacket-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
    public func folder(_ name: String) -> URL {
        let u = url.appending(path: name, directoryHint: .isDirectory)
        try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
}

public enum ImageFormat: String, CaseIterable, Sendable { case hfsPlusJournaled = "HFS+J", fat32 = "MS-DOS FAT32" }

/// A disk image formatted like an iPod's data partition.
public final class DiskImage: @unchecked Sendable {
    public let file: URL
    public private(set) var volume: URL
    private let scratch = Scratch()
    private var attached = false

    public init(_ format: ImageFormat, megabytes: Int = 60) throws {
        file = scratch.url.appending(path: "disk.dmg")
        volume = scratch.url.appending(path: "mount", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: volume, withIntermediateDirectories: true)
        try Self.alone(["create", "-size", "\(megabytes)m", "-fs", format.rawValue, "-volname", "JACKETTEST", "-layout", "NONE", file.path])
        try attach()
    }

    /// Another image with the same content as this one has on disk right now.
    public init(cloning other: DiskImage) throws {
        file = scratch.url.appending(path: "disk.dmg")
        volume = scratch.url.appending(path: "mount", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: volume, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: other.file, to: file)
        try attach()
    }

    /// One disk is made, attached or detached at a time, by all test processes together. macOS 26 mounts FAT32 through its
    /// service fskitd, which can crash when several come and go at once ("no mountable file systems", or a hang).
    private static func alone(_ arguments: [String]) throws {
        let fd = open(URL.temporaryDirectory.appending(path: "jacket-test-hdiutil.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0, flock(fd, LOCK_EX) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        try run("/usr/bin/hdiutil", arguments)
    }

    public func attach(readOnly: Bool = false) throws {
        try Self.alone(["attach", file.path, "-nobrowse", "-mountpoint", volume.path] + (readOnly ? ["-readonly"] : ["-owners", "off"]))
        attached = true
    }
    public func detach(force: Bool = false) throws {
        guard attached else { return }
        var last: CommandFailed?
        for attempt in 0..<20 {
            do { try Self.alone(["detach", volume.path] + (force || attempt > 10 ? ["-force"] : [])); attached = false; return } catch let e as CommandFailed { last = e; Thread.sleep(forTimeInterval: 0.2) }
        }
        throw last!
    }
    /// For after the system ejected it by itself.
    public func forget() { attached = false }
    deinit { try? detach(force: true) }
}

public enum FakePod {
    /// Lays a folder or volume out like an iPod that Finder has set up, with music that jacket didn't put there.
    @discardableResult
    public static func make(at volume: URL, foreignTracks: Int = 3, guid: FireWireGUID = Sample.guid, model: String = "C293", folders: Int = 50) throws -> Pod {
        let layout = PodLayout(volume: volume), files = FileManager.default
        for d in [layout.itunes, layout.artwork, layout.device] + (0..<folders).map({ layout.music.appending(path: $0 < 10 ? "F0\($0)" : "F\($0)") }) {
            try files.createDirectory(at: d, withIntermediateDirectories: true)
        }
        try Data("ModelNumStr: x\(model)\nFirewireGuid: 0x\(guid)\nvisibleBuildID: 0x02058000 (2.0.5)\n".utf8).write(to: layout.device.appending(path: "SysInfo"))
        var db = Sample.database(foreignTracks)
        for t in db.tracks { try Data((Array("foreign \(t.id) ".utf8) + [UInt8](repeating: 7, count: t.fileSize)).prefix(t.fileSize)).write(to: layout.file(t.path)!) }
        let signature = Pod(at: volume)!.model.generation.capabilities?.signature ?? .hash58
        try Data(db.serialized(signedFor: signature.signer(guid))).write(to: layout.database)
        try Data("prefs".utf8).write(to: layout.itunes.appending(path: "iTunesPrefs"))
        return Pod(at: volume)!
    }
}
