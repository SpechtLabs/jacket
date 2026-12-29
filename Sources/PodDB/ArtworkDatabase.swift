/// Where one rendition of an image lies.
public struct ThumbnailLocation: Sendable, Hashable {
    public var formatID: UInt32
    /// File name inside iPod_Control/Artwork, such as "F1060_1.ithmb".
    public var file: String
    public var offset: Int, length: Int
}

/// The iPod's `ArtworkDB`: which cover belongs to which track, and where its pixels are.
///
/// Like ``MusicDatabase`` it writes back unchanged what it doesn't understand.
public struct ArtworkDatabase: Sendable, Equatable {
    /// An `mhii`.
    public struct Image: Sendable, Equatable {
        var header: [UInt8]
        var objects: [DataObject]
        var trailing: [UInt8] = []

        public var id: UInt32 { header.u32(0x10) }
        /// The persistent id of one track that shows this image.
        public var trackID: UInt64 { header.u64(0x14) }
        public var sourceSize: Int { Int(header.u32(0x30)) }

        public var thumbnails: [ThumbnailLocation] {
            objects.compactMap { o in
                guard o.kind == 2 || o.kind == 5 else { return nil }
                var body = ChunkReader(o.bytes, Int(min(o.bytes.u32(4), UInt32(o.bytes.count))), o.bytes.count)
                guard var (h, inner) = try? body.chunk("mhni", minimumHeader: 0x24) else { return nil }
                var file = ""
                while inner.peekTag() == "mhod", let name = try? DataObject.read(&inner) {
                    let n = Int(name.bytes.u32(0x18))
                    guard name.kind == 3, name.bytes.has(0x24, n) else { continue }
                    let raw = Array(name.bytes[0x24..<0x24 + n])
                    file = name.bytes.u8(0x1C) == 2
                        ? String(decoding: stride(from: 0, to: n - 1, by: 2).map { raw.u16($0) }, as: UTF16.self) : String(decoding: raw, as: UTF8.self)
                }
                if file.hasPrefix(":") { file.removeFirst() }
                h.set32(0, at: 8)
                return ThumbnailLocation(formatID: h.u32(0x10), file: file, offset: Int(h.u32(0x14)), length: Int(h.u32(0x18)))
            }
        }
    }

    private struct Section: Sendable, Equatable {
        var header: [UInt8]
        /// Nil marks the place of the image list.
        var raw: [UInt8]?
        var listHeader: [UInt8] = []
        var trailing: [UInt8] = []
    }

    private var header: [UInt8]
    private var sections: [Section]
    private var trailing: [UInt8] = []
    public private(set) var images: [Image]

    public init() {
        header = .header("mhfd", 132)
        header.set32(2, at: 0x10)
        header.set32(100, at: 0x1C)
        header.set32(2, at: 0x30)
        func section(_ kind: UInt32, _ list: String) -> Section {
            var h = [UInt8].header("mhsd", 96), l = [UInt8].header(list, 92)
            h.set32(kind, at: 0x0C)
            l.set32(0, at: 8)
            return kind == 1 ? Section(header: h, raw: nil, listHeader: l) : Section(header: h, raw: l)
        }
        sections = [section(1, "mhli"), section(2, "mhla"), section(3, "mhlf")]
        images = []
    }

    public init(parsing bytes: [UInt8]) throws {
        var file = ChunkReader(bytes)
        var (h, body) = try file.chunk("mhfd", minimumHeader: 0x20)
        header = h
        sections = []
        var images: [Image]?
        for _ in 0..<Int(h.u32(0x14)) {
            var (sh, content) = try body.chunk("mhsd", minimumHeader: 0x10)
            guard sh.u32(0x0C) == 1, images == nil, content.peekTag() == "mhli" else {
                sections.append(Section(header: sh, raw: content.rest()))
                continue
            }
            let (lh, count) = try content.list("mhli")
            var list: [Image] = []
            for _ in 0..<count {
                var (ih, inner) = try content.chunk("mhii", minimumHeader: 0x34)
                let objects = try DataObject.read(&inner, count: ih.u32(0x0C))
                ih.set32(UInt32(objects.count), at: 0x0C)
                list.append(Image(header: ih, objects: objects, trailing: inner.rest()))
            }
            images = list
            sections.append(Section(header: sh, raw: nil, listHeader: lh, trailing: content.rest()))
        }
        guard let images else { throw PodDBError.notFound("image list") }
        self.images = images
        trailing = body.rest() + file.rest()
    }

    public func image(id: UInt32) -> Image? { images.first { $0.id == id } }

    /// Adds an image and returns its id.
    public mutating func add(trackID: UInt64, sourceSize: Int, thumbnails: [(format: ArtworkFormat, location: ThumbnailLocation)]) -> UInt32 {
        let id = max(99, images.map(\.id).max() ?? 0) + 1
        var h = [UInt8].header("mhii", 152)
        h.set32(id, at: 0x10)
        h.set64(trackID, at: 0x14)
        h.set32(UInt32(clamping: sourceSize + 1), at: 0x30) // one more than the track's own field, as in the reference database
        let objects = thumbnails.map { format, place -> DataObject in
            var name: [UInt8] = []
            for u in (":" + place.file).utf16 { name += [UInt8(truncatingIfNeeded: u), UInt8(truncatingIfNeeded: u >> 8)] }
            var text = [UInt8](repeating: 0, count: 12)
            text.set32(UInt32(name.count), at: 0)
            text.set8(2, at: 4) // UTF-16
            text += name
            let padding = (4 - text.count % 4) % 4
            text += [UInt8](repeating: 0, count: padding)
            var file = DataObject.raw(3, body: text)
            file.bytes.set8(UInt8(padding), at: 0x0F)
            var n = [UInt8].header("mhni", 76)
            n.set32(UInt32(76 + file.bytes.count), at: 8)
            n.set32(1, at: 0x0C)
            n.set32(format.id, at: 0x10)
            n.set32(UInt32(place.offset), at: 0x14)
            n.set32(UInt32(place.length), at: 0x18)
            n.set16(UInt16(format.side), at: 0x20)
            n.set16(UInt16(format.side), at: 0x22)
            n.set32(UInt32(place.length), at: 0x28)
            return .raw(2, body: n + file.bytes)
        }
        images.append(Image(header: h, objects: objects))
        header.set32(max(header.u32(0x1C), id + 1), at: 0x1C)
        for t in thumbnails { registerFormat(t.format) }
        return id
    }

    public mutating func removeImages(ids: Set<UInt32>) { images.removeAll { ids.contains($0.id) } }

    /// Names another track as the image's owner, for when the first one leaves the iPod.
    public mutating func setTrack(_ trackID: UInt64, forImage id: UInt32) {
        if let i = images.firstIndex(where: { $0.id == id }) { images[i].header.set64(trackID, at: 0x14) }
    }

    /// Makes sure the list of formats has an entry for this one.
    private mutating func registerFormat(_ format: ArtworkFormat) {
        guard let s = sections.firstIndex(where: { $0.header.u32(0x0C) == 3 }), var raw = sections[s].raw,
              let list = try? ChunkReader(raw).peek("mhlf") else { return }
        var r = ChunkReader(raw, list.header, raw.count)
        for _ in 0..<list.third { guard let c = try? r.chunk("mhif", minimumHeader: 0x18) else { return }; if c.header.u32(0x10) == format.id { return } }
        var entry = [UInt8].header("mhif", 124)
        entry.set32(124, at: 8)
        entry.set32(format.id, at: 0x10)
        entry.set32(UInt32(format.byteCount), at: 0x14)
        raw.insert(contentsOf: entry, at: r.position)
        raw.set32(UInt32(list.third + 1), at: 8)
        sections[s].raw = raw
    }

    public func serialized() -> [UInt8] {
        var out = header
        out.set32(UInt32(sections.count), at: 0x14)
        for s in sections {
            let start = out.count
            out += s.header
            if let raw = s.raw { out += raw } else {
                var l = s.listHeader
                l.set32(UInt32(images.count), at: 8)
                out += l
                for image in images {
                    var h = image.header
                    h.set32(UInt32(image.objects.count), at: 0x0C)
                    h.set32(UInt32(h.count + image.objects.reduce(image.trailing.count) { $0 + $1.bytes.count }), at: 8)
                    out += h
                    for o in image.objects { out += o.bytes }
                    out += image.trailing
                }
            }
            out += s.trailing
            out.set32(UInt32(out.count - start), at: start + 8)
        }
        out += trailing
        out.set32(UInt32(out.count), at: 8)
        return out
    }
}

/// Finds room for pixels in the `.ithmb` files without touching any that a database on the iPod still refers to.
public struct ThumbnailAllocator: Sendable {
    private struct File { var used: Set<Int>; var slots: Int; var usable: Bool }
    private var files: [String: File] = [:]
    /// Files stay below this size, as desktop software keeps them.
    static let fileLimit = 256_000_000

    /// `sizes` holds the current size of every file in the Artwork folder.
    public init(database: ArtworkDatabase, sizes: [String: Int], formats: [ArtworkFormat] = ArtworkFormat.classic) {
        for f in formats {
            for (name, size) in sizes where name.hasPrefix("F\(f.id)_") { files[name] = File(used: [], slots: size / f.byteCount, usable: true) }
        }
        let byID = Dictionary(uniqueKeysWithValues: formats.map { ($0.id, $0) })
        for image in database.images {
            for t in image.thumbnails {
                guard let f = byID[t.formatID] else { files[t.file]?.usable = false; continue }
                // A file laid out in other steps than ours is left alone.
                if t.length != f.byteCount || t.offset % f.byteCount != 0 { files[t.file, default: File(used: [], slots: 0, usable: false)].usable = false }
                files[t.file]?.used.insert(t.offset / f.byteCount)
            }
        }
    }

    public mutating func allocate(_ format: ArtworkFormat) -> ThumbnailLocation {
        var n = 1
        while true {
            let name = "F\(format.id)_\(n).ithmb"
            var file = files[name] ?? File(used: [], slots: 0, usable: true)
            let limit = Self.fileLimit / format.byteCount
            if file.usable, file.used.count < limit, let slot = (0..<limit).first(where: { !file.used.contains($0) }) {
                file.used.insert(slot)
                files[name] = file
                return ThumbnailLocation(formatID: format.id, file: name, offset: slot * format.byteCount, length: format.byteCount)
            }
            n += 1
        }
    }
}
