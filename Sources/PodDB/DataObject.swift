/// An `mhod`: a small typed value attached to a track, playlist, album or image. The bytes are kept as they were read.
public struct DataObject: Sendable, Equatable {
    public internal(set) var bytes: [UInt8]

    /// Object types used here. The full list is on the iPodLinux wiki, "ITunesDB", section "String Types".
    public enum Kind {
        public static let title: UInt32 = 1, location: UInt32 = 2, album: UInt32 = 3, artist: UInt32 = 4, genre: UInt32 = 5
        public static let fileType: UInt32 = 6, comment: UInt32 = 8, composer: UInt32 = 12, grouping: UInt32 = 13
        public static let albumArtist: UInt32 = 22, sortArtist: UInt32 = 23, sortTitle: UInt32 = 27, sortAlbum: UInt32 = 28
        public static let sortAlbumArtist: UInt32 = 29, sortComposer: UInt32 = 30
        public static let sortedIndex: UInt32 = 52, jumpTable: UInt32 = 53, playlist: UInt32 = 100
        public static let groupAlbum: UInt32 = 200, groupAlbumArtist: UInt32 = 201, groupArtist: UInt32 = 300
    }

    static let headerLength = 24
    private static let stringStart = 40

    init(bytes: [UInt8]) { self.bytes = bytes }

    public var kind: UInt32 { bytes.u32(0x0C) }

    /// The text of a string object, or nil for the other kinds and for damaged ones.
    public var string: String? {
        let k = kind
        guard (1...14).contains(k) || (18...31).contains(k) || (200...300).contains(k) else { return nil }
        let length = Int(bytes.u32(0x1C))
        guard bytes.has(Self.stringStart, length) else { return nil }
        let text = bytes[Self.stringStart..<Self.stringStart + length]
        if bytes.u32(0x18) == 2 { return String(decoding: text, as: UTF8.self) }
        var units: [UInt16] = []
        units.reserveCapacity(length / 2)
        var i = text.startIndex
        while i + 1 < text.endIndex { units.append(UInt16(text[i]) | UInt16(text[i + 1]) << 8); i += 2 }
        return String(decoding: units, as: UTF16.self)
    }

    static func raw(_ kind: UInt32, body: [UInt8]) -> DataObject {
        var b = [UInt8].header("mhod", headerLength)
        b.set32(UInt32(headerLength + body.count), at: 8)
        b.set32(kind, at: 0x0C)
        return DataObject(bytes: b + body)
    }

    public static func string(_ kind: UInt32, _ text: String) -> DataObject {
        let units = Array(text.utf16.prefix(4096))
        var body = [UInt8](repeating: 0, count: 16)
        body.set32(1, at: 0)
        body.set32(UInt32(units.count * 2), at: 4)
        body.set32(1, at: 8)
        body.reserveCapacity(16 + units.count * 2)
        for u in units { body.append(UInt8(truncatingIfNeeded: u)); body.append(UInt8(truncatingIfNeeded: u >> 8)) }
        return raw(kind, body: body)
    }

    /// The order number that follows every playlist entry.
    static func position(_ n: Int) -> DataObject {
        var body = [UInt8](repeating: 0, count: 20)
        body.set32(UInt32(n), at: 0)
        return raw(Kind.playlist, body: body)
    }

    static func read(_ r: inout ChunkReader) throws -> DataObject {
        let start = r.position
        _ = try r.chunk("mhod", minimumHeader: 16)
        return DataObject(bytes: Array(r.bytes[start..<r.position]))
    }

    static func read(_ r: inout ChunkReader, count: UInt32) throws -> [DataObject] {
        var out: [DataObject] = []
        for _ in 0..<Int(count) { out.append(try read(&r)) }
        return out
    }
}

extension Array where Element == DataObject {
    func text(_ kind: UInt32) -> String { first { $0.kind == kind }?.string ?? "" }

    /// Replaces, adds or (for an empty text) removes a string.
    mutating func setText(_ text: String, _ kind: UInt32) {
        let old = firstIndex { $0.kind == kind }
        if text.isEmpty { if old != nil { removeAll { $0.kind == kind } }; return }
        if let old { if self[old].string != text { self[old] = .string(kind, text) } } else { append(.string(kind, text)) }
    }
}
