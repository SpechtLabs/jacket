/// The "Play Counts" file: what happened on the iPod since the last sync, one row per track in database order.
public struct PlayCounts: Sendable, Equatable {
    public struct Row: Sendable, Equatable {
        public var plays: UInt32 = 0, lastPlayed = PodTime(seconds: 0), bookmark: UInt32 = 0
        /// Nil when the row is too short to have the field.
        public var rating: UInt8?
        public var skips: UInt32 = 0, lastSkipped = PodTime(seconds: 0)
        public init() {}
    }
    public var rows: [Row]

    public init(rows: [Row]) { self.rows = rows }

    public init(parsing bytes: [UInt8]) throws {
        let r = ChunkReader(bytes)
        let (_, header, size) = try r.peek("mhdp", minimumHeader: 16)
        let count = Int(bytes.u32(12))
        guard size >= 12, count <= (bytes.count - header) / size else { throw PodDBError.badLength(tag: "mhdp", at: 0) }
        rows = (0..<count).map { i in
            let b = Array(bytes[header + i * size..<header + (i + 1) * size])
            var row = Row()
            row.plays = b.u32(0); row.lastPlayed = .init(seconds: b.u32(4)); row.bookmark = b.u32(8)
            if size >= 16 { row.rating = b.u8(12) }
            row.skips = b.u32(0x14); row.lastSkipped = .init(seconds: b.u32(0x18))
            return row
        }
    }

    /// The file as firmware with 28-byte rows writes it. Used by tests and simulators.
    public func serialized() -> [UInt8] {
        var out = [UInt8].header("mhdp", 0x60)
        out.set32(0x1C, at: 8)
        out.set32(UInt32(rows.count), at: 12)
        for r in rows {
            var b = [UInt8](repeating: 0, count: 0x1C)
            b.set32(r.plays, at: 0); b.set32(r.lastPlayed.seconds, at: 4); b.set32(r.bookmark, at: 8)
            b.set32(UInt32(r.rating ?? 0), at: 12); b.set32(r.skips, at: 0x14); b.set32(r.lastSkipped.seconds, at: 0x18)
            out += b
        }
        return out
    }
}

/// What merging changed.
public struct PlayCountSummary: Sendable, Equatable, Codable {
    public var plays = 0, skips = 0, ratings = 0
    public init() {}
    public var isEmpty: Bool { self == PlayCountSummary() }
}

extension MusicDatabase {
    /// Adds plays and skips to the tracks and takes over ratings, bookmarks and dates.
    /// The rows belong to tracks by position, so do this before anything else changes the track list.
    @discardableResult
    public mutating func merge(_ counts: PlayCounts) throws -> PlayCountSummary {
        guard counts.rows.count <= tracks.count else { throw PodDBError.badLength(tag: "mhdp", at: 12) }
        var summary = PlayCountSummary()
        updateTracks { i, t in
            guard i < counts.rows.count else { return }
            let r = counts.rows[i]
            if r.plays > 0 {
                t.playCount = t.playCount.addingReportingOverflow(r.plays).partialValue
                summary.plays += Int(r.plays)
            }
            if r.lastPlayed.seconds > t.lastPlayed.seconds { t.lastPlayed = r.lastPlayed }
            if t.bookmark != r.bookmark { t.bookmark = r.bookmark }
            if let rating = r.rating, rating <= 100, rating != t.rating { t.rating = rating; summary.ratings += 1 }
            if r.skips > 0 { t.addSkips(r.skips); summary.skips += Int(r.skips) }
            if r.lastSkipped.seconds > t.lastSkipped.seconds { t.lastSkipped = r.lastSkipped }
        }
        return summary
    }

    /// Track ids of an "OTGPlaylistInfo" file: a playlist put together on the iPod, by track position.
    public func onTheGoTracks(parsing bytes: [UInt8]) throws -> [UInt32] {
        if bytes.isEmpty { return [] }
        let (_, header, _) = try ChunkReader(bytes).peek("mhpo", minimumHeader: 20)
        let count = Int(bytes.u32(12))
        guard count <= (bytes.count - header) / 4 else { throw PodDBError.badLength(tag: "mhpo", at: 12) }
        return (0..<count).compactMap { i in
            let n = Int(bytes.u32(header + 4 * i))
            return tracks.indices.contains(n) ? tracks[n].id : nil
        }
    }
}
