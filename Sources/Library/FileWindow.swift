import Darwin
import Foundation

public struct LibraryError: Error, Equatable, Sendable, CustomStringConvertible {
    public enum Reason: String, Sendable, Codable { case unreachable, unreadable, notAudio, damaged, changed }
    public let reason: Reason, path: String, detail: String
    public init(_ reason: Reason, _ path: String, _ detail: String = "") { self.reason = reason; self.path = path; self.detail = detail }
    public var description: String { "\(reason.rawValue): \(path)\(detail.isEmpty ? "" : " (\(detail))")" }
}

/// Reads parts of a file, never past its end, in as few requests as possible: every request costs a round trip to the NAS.
/// The file may also be on a server; then `fetch` gets the parts.
final class FileWindow {
    let path: String
    let size: Int
    private let fd: Int32
    private let fetch: ((_ offset: Int, _ count: Int) throws -> [UInt8])?
    private var start = 0
    private var window: [UInt8] = []
    private(set) var requests = 0

    init(path: String, size: Int, fetch: @escaping (_ offset: Int, _ count: Int) throws -> [UInt8]) {
        self.path = path; self.size = size; self.fetch = fetch; fd = -1
    }

    init(_ url: URL) throws {
        path = url.path
        fetch = nil
        fd = open(path, O_RDONLY)
        guard fd >= 0 else { throw LibraryError(.unreadable, path, String(cString: strerror(errno))) }
        var s = stat()
        guard fstat(fd, &s) == 0 else { close(fd); throw LibraryError(.unreadable, path, String(cString: strerror(errno))) }
        size = Int(s.st_size)
        // Only the parts asked for: no reading ahead over the network.
        _ = fcntl(fd, F_RDAHEAD, 0)
    }
    deinit { if fd >= 0 { close(fd) } }

    /// Up to `count` bytes; fewer only at the end of the file. Fetches at least `ahead` bytes when it has to ask.
    func read(_ offset: Int, _ count: Int, ahead: Int = 1 << 16) throws -> [UInt8] {
        guard offset >= 0, count > 0, offset < size else { return [] }
        let count = min(count, size - offset)
        if offset < start || offset + count > start + window.count {
            let want = min(max(count, ahead), size - offset)
            var buffer = try fetch?(offset, want) ?? [UInt8](repeating: 0, count: want)
            var got = fetch == nil ? 0 : min(buffer.count, want)
            while fetch == nil, got < want {
                let n = buffer.withUnsafeMutableBytes { pread(fd, $0.baseAddress! + got, want - got, off_t(offset + got)) }
                if n < 0 { if errno == EINTR { continue }; throw LibraryError(.unreadable, path, String(cString: strerror(errno))) }
                if n == 0 { break }
                got += n
            }
            requests += 1
            if buffer.count > got { buffer.removeLast(buffer.count - got) }
            window = buffer
            start = offset
        }
        let from = offset - start, to = min(from + count, window.count)
        return from < to ? Array(window[from..<to]) : []
    }

    /// Exactly `count` bytes or an error.
    func need(_ offset: Int, _ count: Int) throws -> [UInt8] {
        let b = try read(offset, count)
        guard b.count == count else { throw damaged("ends early") }
        return b
    }

    func damaged(_ detail: String) -> LibraryError { LibraryError(.damaged, path, detail) }
}

extension Array where Element == UInt8 {
    func be16(_ o: Int) -> Int { o >= 0 && o + 2 <= count ? Int(self[o]) << 8 | Int(self[o + 1]) : 0 }
    func be24(_ o: Int) -> Int { o >= 0 && o + 3 <= count ? Int(self[o]) << 16 | Int(self[o + 1]) << 8 | Int(self[o + 2]) : 0 }
    func be32(_ o: Int) -> Int { o >= 0 && o + 4 <= count ? Int(self[o]) << 24 | Int(self[o + 1]) << 16 | Int(self[o + 2]) << 8 | Int(self[o + 3]) : 0 }
    func be64(_ o: Int) -> Int { let hi = be32(o); return hi > 0x7FFF_FFFF ? .max : hi << 32 | be32(o + 4) }
    func le16(_ o: Int) -> Int { o >= 0 && o + 2 <= count ? Int(self[o]) | Int(self[o + 1]) << 8 : 0 }
    func le32(_ o: Int) -> Int { o >= 0 && o + 4 <= count ? Int(self[o]) | Int(self[o + 1]) << 8 | Int(self[o + 2]) << 16 | Int(self[o + 3]) << 24 : 0 }
    func le64(_ o: Int) -> Int { let hi = le32(o + 4); return hi > 0x7FFF_FFFF ? -1 : hi << 32 | le32(o) }
    func latin(_ o: Int, _ n: Int) -> String { o >= 0 && n >= 0 && o + n <= count ? String(self[o..<o + n].map { Character(UnicodeScalar($0)) }) : "" }
    func part(_ o: Int, _ n: Int) -> [UInt8]? { o >= 0 && n >= 0 && o <= count && n <= count - o ? Array(self[o..<o + n]) : nil }
}
