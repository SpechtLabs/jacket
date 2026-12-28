/// An `mhyp`: a playlist, or the master playlist that lists every track and carries the iPod's name.
public struct Playlist: Sendable, Equatable {
    var header: [UInt8]
    var objects: [DataObject]
    var items: [Item]
    var trailing: [UInt8] = []

    /// An `mhip`. Podcast lists also use it for headings, which have the group flag and no track.
    struct Item: Sendable, Equatable {
        var header: [UInt8]
        var objects: [DataObject]
        var trailing: [UInt8] = []
        /// Position objects that very old databases put behind the item instead of inside it.
        var followers: [DataObject] = []

        var trackID: UInt32 { header.u32(0x18) }
        var isHeading: Bool { header.u16(0x10) != 0 }

        init(header: [UInt8], objects: [DataObject]) { self.header = header; self.objects = objects }
        init(trackID: UInt32, position: Int, added: UInt32 = 0) {
            header = .header("mhip", 76)
            header.set32(trackID, at: 0x18)
            header.set32(added, at: 0x1C)
            objects = [.position(position)]
        }
    }

    public var name: String { objects.text(DataObject.Kind.title) }
    public var isMaster: Bool { header.u8(0x14) == 1 }
    public var persistentID: UInt64 { header.u64(0x1C) }
    public var trackIDs: [UInt32] { items.filter { !$0.isHeading }.map(\.trackID) }
    /// Smart playlists carry their rules in objects 50 and 51.
    public var isSmart: Bool { objects.contains { $0.kind == 50 || $0.kind == 51 } }

    init(name: String, persistentID: UInt64, isMaster: Bool, created: PodTime, trackIDs: [UInt32] = []) {
        header = .header("mhyp", 108)
        header.set8(isMaster ? 1 : 0, at: 0x14)
        header.set32(created.seconds, at: 0x18)
        header.set64(persistentID, at: 0x1C)
        header.set16(1, at: 0x28)
        header.set32(1, at: 0x2C)
        objects = [.string(DataObject.Kind.title, name), .raw(DataObject.Kind.playlist, body: Self.columnSettings)]
        items = trackIDs.enumerated().map { Item(trackID: $1, position: $0, added: created.seconds) }
    }

    init(header: [UInt8], objects: [DataObject], items: [Item], trailing: [UInt8]) {
        self.header = header; self.objects = objects; self.items = items; self.trailing = trailing
    }

    /// Column widths for a desktop view of the playlist. The iPod doesn't read them; reference databases always have them.
    private static let columnSettings: [UInt8] = {
        var b = [UInt8](repeating: 0, count: 0x288 - DataObject.headerLength)
        let values: [(Int, UInt32)] = [
            (0x28, 0x10084), (0x2C, 5), (0x30, 9), (0x34, 3), (0x38, 0x12_0001), (0x48, 0xC8_0002), (0x58, 0x3C_000D), (0x68, 0x7D_0004),
            (0x78, 0x7D_0003), (0x88, 0x64_0008), (0x98, 0x64_0017), (0x9C, 1), (0xA8, 0x50_0014), (0xAC, 1), (0xB8, 0x7D_0015), (0xBC, 1),
        ]
        for (offset, value) in values { b.set32(value, at: offset - DataObject.headerLength) }
        return b
    }()

    static func read(_ r: inout ChunkReader) throws -> Playlist {
        var (header, body) = try r.chunk("mhyp", minimumHeader: 0x24)
        let objects = try DataObject.read(&body, count: header.u32(0x0C))
        var items: [Item] = []
        for _ in 0..<Int(header.u32(0x10)) {
            var (h, b) = try body.chunk("mhip", minimumHeader: 0x1C)
            var item = Item(header: h, objects: [])
            while !b.atEnd, b.peekTag() == "mhod" { item.objects.append(try DataObject.read(&b)) }
            item.trailing = b.rest()
            while body.peekTag() == "mhod" { item.followers.append(try DataObject.read(&body)) }
            items.append(item)
        }
        return Playlist(header: header, objects: objects, items: items, trailing: body.rest())
    }

    func write(to out: inout [UInt8]) {
        let start = out.count
        var h = header
        h.set32(UInt32(objects.count), at: 0x0C)
        h.set32(UInt32(items.count), at: 0x10)
        out += h
        for o in objects { out += o.bytes }
        for item in items {
            var ih = item.header
            ih.set32(UInt32(item.header.count + item.objects.reduce(item.trailing.count) { $0 + $1.bytes.count }), at: 8)
            if item.followers.isEmpty { ih.set32(UInt32(item.objects.count), at: 0x0C) }
            out += ih
            for o in item.objects { out += o.bytes }
            out += item.trailing
            for o in item.followers { out += o.bytes }
        }
        out += trailing
        out.set32(UInt32(out.count - start), at: start + 8)
    }
}

/// An `mhia` (album) or, in section 8, an `mhii` (artist): what the tracks' album and artist ids refer to.
public struct TrackGroup: Sendable, Equatable {
    var header: [UInt8]
    var objects: [DataObject]
    var trailing: [UInt8] = []

    var id: UInt32 { header.u32(0x10) }
    var representative: UInt64 { get { header.u64(0x14) } set { header.set64(newValue, at: 0x14) } }

    init(header: [UInt8], objects: [DataObject], trailing: [UInt8]) { self.header = header; self.objects = objects; self.trailing = trailing }

    init(tag: String, length: Int, id: UInt32, representative: UInt64, texts: [(UInt32, String)]) {
        header = .header(tag, length)
        header.set32(id, at: 0x10)
        header.set64(representative, at: 0x14)
        header.set32(2, at: 0x1C)
        objects = texts.filter { !$0.1.isEmpty }.map { .string($0.0, $0.1) }
    }

    static func read(_ tag: String, _ r: inout ChunkReader) throws -> TrackGroup {
        var (header, body) = try r.chunk(tag, minimumHeader: 0x1C)
        let objects = try DataObject.read(&body, count: header.u32(0x0C))
        return TrackGroup(header: header, objects: objects, trailing: body.rest())
    }

    func write(to out: inout [UInt8]) {
        var h = header
        h.set32(UInt32(objects.count), at: 0x0C)
        h.set32(UInt32(header.count + objects.reduce(trailing.count) { $0 + $1.bytes.count }), at: 8)
        out += h
        for o in objects { out += o.bytes }
        out += trailing
    }
}
