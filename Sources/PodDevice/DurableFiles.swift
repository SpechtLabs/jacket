import CryptoKit
import Darwin
import Foundation

public struct FileError: Error, Equatable, Sendable, CustomStringConvertible {
    public let operation: String, path: String, code: Int32
    init(_ operation: String, _ path: String, _ code: Int32 = errno) { self.operation = operation; self.path = path; self.code = code }
    public var isOutOfSpace: Bool { code == ENOSPC || code == EDQUOT }
    /// The volume has gone or stopped answering.
    public var isDeviceFailure: Bool { [EIO, ENXIO, ENODEV, EROFS].contains(code) }
    public var description: String { "\(operation) \(path): \(String(cString: strerror(code)))" }
}

/// Called before each step that changes the iPod, with the step's name. Tests use it to stop the writer there.
public typealias StepHook = @Sendable (String) -> Void

/// Writing that survives a pulled cable: nothing gets its final name before its bytes are safely down.
public enum DurableFiles {
    public static let temporarySuffix = ".jacket-tmp"

    /// Asks the drive itself to empty its cache. HFS+ and FAT both support this.
    public static func flushDrive(_ url: URL) throws {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { throw FileError("open", url.path) }
        defer { close(fd) }
        try flush(fd, url.path)
    }

    static func flush(_ fd: Int32, _ path: String) throws {
        if fcntl(fd, F_FULLFSYNC) == 0 { return }
        // Network volumes and some USB bridges don't know how to empty a drive's cache and say so in different ways.
        // A write error is the one answer that must not be passed over.
        let code = errno
        guard code != EIO, fsync(fd) == 0 else { throw FileError("flush", path, code == EIO ? code : errno) }
    }

    static func writeAll(_ fd: Int32, _ bytes: UnsafeRawBufferPointer, _ path: String) throws {
        var done = 0
        while done < bytes.count {
            let n = Darwin.write(fd, bytes.baseAddress! + done, min(bytes.count - done, 1 << 20))
            if n < 0 { if errno == EINTR { continue }; throw FileError("write", path) }
            done += n
        }
    }

    /// Replaces a file in one go. A reader, or a restart, sees either the old content or the new.
    public static func replace(_ url: URL, with bytes: [UInt8], step: StepHook = { _ in }) throws {
        let name = url.lastPathComponent, temporary = url.appendingPathExtension("jacket-tmp")
        step("write \(name)")
        let fd = open(temporary.path, O_CREAT | O_TRUNC | O_WRONLY, 0o644)
        guard fd >= 0 else { throw FileError("create", temporary.path) }
        do {
            defer { close(fd) }
            try bytes.withUnsafeBytes { try writeAll(fd, $0, temporary.path) }
            step("flush \(name)")
            try flush(fd, temporary.path)
        } catch { unlink(temporary.path); throw error }
        step("rename \(name)")
        guard rename(temporary.path, url.path) == 0 else {
            let error = FileError("rename", url.path)
            unlink(temporary.path)
            throw error
        }
        step("settle \(name)")
        try flushDrive(url.deletingLastPathComponent())
    }

    /// Writes at a position in a file, making it if needed, and hands the bytes to the drive. Call ``flushDrive(_:)`` before relying on them.
    public static func write(_ bytes: [UInt8], to url: URL, at offset: Int) throws {
        let fd = open(url.path, O_CREAT | O_WRONLY, 0o644)
        guard fd >= 0 else { throw FileError("open", url.path) }
        defer { close(fd) }
        guard lseek(fd, off_t(offset), SEEK_SET) == off_t(offset) else { throw FileError("seek", url.path) }
        try bytes.withUnsafeBytes { try writeAll(fd, $0, url.path) }
        guard fsync(fd) == 0 else { throw FileError("sync", url.path) }
    }

    /// Copies a file under a temporary name, optionally reads it back from the drive, then gives it its name.
    /// Returns the SHA-256 of the content.
    @discardableResult
    public static func copy(_ source: URL, to target: URL, readBack: Bool, step: StepHook = { _ in }) throws -> String {
        let temporary = target.appendingPathExtension("jacket-tmp")
        let input = open(source.path, O_RDONLY)
        guard input >= 0 else { throw FileError("open", source.path) }
        defer { close(input) }
        step("copy \(target.lastPathComponent)")
        let output = open(temporary.path, O_CREAT | O_TRUNC | O_WRONLY, 0o644)
        guard output >= 0 else { throw FileError("create", temporary.path) }
        var hash = SHA256()
        do {
            defer { close(output) }
            _ = fcntl(output, F_NOCACHE, 1)
            let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 1 << 20, alignment: 16384)
            defer { buffer.deallocate() }
            var first = true
            while true {
                let n = Darwin.read(input, buffer.baseAddress!, buffer.count)
                if n < 0 { if errno == EINTR { continue }; throw FileError("read", source.path) }
                if n == 0 { break }
                let part = UnsafeRawBufferPointer(rebasing: buffer[..<n])
                hash.update(bufferPointer: part)
                try writeAll(output, part, temporary.path)
                if first { step("halfway \(target.lastPathComponent)"); first = false }
            }
            guard fsync(output) == 0 else { throw FileError("sync", temporary.path) }
        } catch { unlink(temporary.path); throw error }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        if readBack {
            step("check \(target.lastPathComponent)")
            guard try sha256(of: temporary, uncached: true) == digest else { unlink(temporary.path); throw FileError("verify", target.path, EIO) }
        }
        step("name \(target.lastPathComponent)")
        guard rename(temporary.path, target.path) == 0 else { let e = FileError("rename", target.path); unlink(temporary.path); throw e }
        return digest
    }

    public static func sha256(of url: URL, uncached: Bool = false) throws -> String {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { throw FileError("open", url.path) }
        defer { close(fd) }
        if uncached { _ = fcntl(fd, F_NOCACHE, 1) }
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 1 << 20, alignment: 16384)
        defer { buffer.deallocate() }
        var hash = SHA256()
        while true {
            let n = Darwin.read(fd, buffer.baseAddress!, buffer.count)
            if n < 0 { if errno == EINTR { continue }; throw FileError("read", url.path) }
            if n == 0 { break }
            hash.update(bufferPointer: UnsafeRawBufferPointer(rebasing: buffer[..<n]))
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256(_ bytes: [UInt8]) -> String { SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() }

    /// Removes a file; one that isn't there is fine.
    public static func remove(_ url: URL) throws {
        if unlink(url.path) != 0, errno != ENOENT { throw FileError("remove", url.path) }
        // FAT volumes keep extended attributes in a second file.
        unlink(url.deletingLastPathComponent().appendingPathComponent("._" + url.lastPathComponent).path)
    }

    /// Whether something is there. "No" only if the system says so: a disk that fails to answer throws.
    public static func exists(_ url: URL) throws -> Bool {
        var s = stat()
        if stat(url.path, &s) == 0 { return true }
        guard errno == ENOENT || errno == ENOTDIR else { throw FileError("look at", url.path) }
        return false
    }

    /// What's in a folder, or nil if there's no such folder. Throws if it can't be read to its end.
    public static func names(in url: URL) throws -> [String]? {
        guard let folder = opendir(url.path) else {
            if errno == ENOENT || errno == ENOTDIR { return nil }
            throw FileError("list", url.path)
        }
        defer { closedir(folder) }
        var names: [String] = []
        while true {
            errno = 0
            guard let entry = readdir(folder) else { if errno != 0 { throw FileError("list", url.path) }; return names }
            let name = withUnsafeBytes(of: entry.pointee.d_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if name != ".", name != ".." { names.append(name) }
        }
    }

    public static func contents(_ url: URL) throws -> [UInt8] {
        do { return [UInt8](try Data(contentsOf: url)) } catch {
            let code = ((error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError)?.code ?? Int(EIO)
            throw FileError("read", url.path, Int32(code))
        }
    }
}
