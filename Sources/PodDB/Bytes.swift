/// Everything the parsers can object to. Offsets are absolute positions in the file.
public enum PodDBError: Error, Equatable, Sendable {
    case truncated(at: Int)
    case unexpectedTag(expected: String, found: String, at: Int)
    case badLength(tag: String, at: Int)
    case missingMasterPlaylist
    case notFound(String)
    case unsupportedSignature(scheme: Int)
}

/// Bounds-checked little-endian access. Reading outside the array gives 0 and writing outside it does nothing:
/// chunk headers have different lengths in different database versions, and a field that a short header doesn't
/// have reads as unset.
extension Array where Element == UInt8 {
    func has(_ offset: Int, _ count: Int) -> Bool { offset >= 0 && count >= 0 && offset <= self.count && count <= self.count - offset }

    func u8(_ o: Int) -> UInt8 { has(o, 1) ? self[o] : 0 }
    func u16(_ o: Int) -> UInt16 { has(o, 2) ? UInt16(self[o]) | UInt16(self[o + 1]) << 8 : 0 }
    func u32(_ o: Int) -> UInt32 {
        guard has(o, 4) else { return 0 }
        return UInt32(self[o]) | UInt32(self[o + 1]) << 8 | UInt32(self[o + 2]) << 16 | UInt32(self[o + 3]) << 24
    }
    func u64(_ o: Int) -> UInt64 { has(o, 8) ? UInt64(u32(o)) | UInt64(u32(o + 4)) << 32 : 0 }

    mutating func set8(_ v: UInt8, at o: Int) { if has(o, 1) { self[o] = v } }
    mutating func set16(_ v: UInt16, at o: Int) {
        guard has(o, 2) else { return }
        self[o] = UInt8(truncatingIfNeeded: v)
        self[o + 1] = UInt8(truncatingIfNeeded: v >> 8)
    }
    mutating func set32(_ v: UInt32, at o: Int) {
        guard has(o, 4) else { return }
        for i in 0..<4 { self[o + i] = UInt8(truncatingIfNeeded: v >> (8 * UInt32(i))) }
    }
    mutating func set64(_ v: UInt64, at o: Int) {
        guard has(o, 8) else { return }
        for i in 0..<8 { self[o + i] = UInt8(truncatingIfNeeded: v >> (8 * UInt64(i))) }
    }

    /// A zeroed chunk header with its tag and length filled in.
    static func header(_ tag: String, _ length: Int) -> [UInt8] {
        var h = [UInt8](repeating: 0, count: length)
        for (i, c) in tag.utf8.prefix(4).enumerated() { h[i] = c }
        h.set32(UInt32(length), at: 4)
        return h
    }

    var hex: String { map { String($0 >> 4, radix: 16) + String($0 & 15, radix: 16) }.joined() }
}

/// Walks a file chunk by chunk and refuses to leave the range it was given.
struct ChunkReader {
    let bytes: [UInt8]
    var position: Int
    let end: Int

    init(_ bytes: [UInt8]) { self.init(bytes, 0, bytes.count) }
    init(_ bytes: [UInt8], _ start: Int, _ end: Int) { self.bytes = bytes; position = start; self.end = end }

    var remaining: Int { end - position }
    var atEnd: Bool { position >= end }

    func peekTag() -> String? {
        guard remaining >= 12 else { return nil }
        return String(decoding: bytes[position..<position + 4], as: UTF8.self)
    }

    /// Header of the chunk at the current position, checked, plus its third word: the total length for ordinary
    /// chunks, the item count for lists. Doesn't move.
    func peek(_ expected: String?, minimumHeader: Int = 12) throws -> (tag: String, header: Int, third: Int) {
        guard let tag = peekTag() else { throw PodDBError.truncated(at: position) }
        if let expected, tag != expected { throw PodDBError.unexpectedTag(expected: expected, found: printable(tag), at: position) }
        let header = Int(bytes.u32(position + 4)), third = Int(bytes.u32(position + 8))
        guard header >= minimumHeader, header <= remaining else { throw PodDBError.badLength(tag: printable(tag), at: position) }
        return (tag, header, third)
    }

    /// Reads a chunk whose third word is its total length; returns its header and a reader over the rest of it.
    mutating func chunk(_ expected: String, minimumHeader: Int = 12) throws -> (header: [UInt8], body: ChunkReader) {
        let (_, header, total) = try peek(expected, minimumHeader: minimumHeader)
        guard total >= header, total <= remaining else { throw PodDBError.badLength(tag: expected, at: position) }
        let start = position
        position += total
        return (Array(bytes[start..<start + header]), ChunkReader(bytes, start + header, start + total))
    }

    /// Reads the header of a list chunk, whose third word is the number of items that follow it.
    mutating func list(_ expected: String) throws -> (header: [UInt8], count: Int) {
        let (_, header, count) = try peek(expected)
        let start = position
        position += header
        return (Array(bytes[start..<start + header]), count)
    }

    mutating func rest() -> [UInt8] {
        defer { position = end }
        return atEnd ? [] : Array(bytes[position..<end])
    }

    private func printable(_ tag: String) -> String { tag.unicodeScalars.allSatisfy { $0.isASCII && $0.value >= 32 } ? tag : "?" }
}
