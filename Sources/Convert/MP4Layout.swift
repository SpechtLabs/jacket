import Foundation

/// The order of things in an MPEG-4 file. The iPod wants the index (`moov`) before the audio (`mdat`).
enum MP4Layout {
    private struct Atom { var kind: String, start: UInt64, size: UInt64, header: Int }

    /// Rewrites the file with the index first, if it isn't there already. The audio stays byte for byte the same.
    static func moveIndexToFront(_ url: URL) throws {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let total = try input.seekToEnd()
        var atoms: [Atom] = [], at: UInt64 = 0
        while at + 8 <= total {
            try input.seek(toOffset: at)
            let h = [UInt8](try input.read(upToCount: 16) ?? Data())
            guard h.count >= 8 else { break }
            var size = UInt64(be32(h, 0)), header = 8
            if size == 1, h.count == 16 { size = UInt64(be32(h, 8)) << 32 | UInt64(be32(h, 12)); header = 16 } else if size == 0 { size = total - at }
            guard size >= UInt64(header), size <= total - at else { throw ConversionError.damagedSource(seconds: nil) }
            atoms.append(Atom(kind: String(decoding: h[4..<8], as: UTF8.self), start: at, size: size, header: header))
            at += size
        }
        guard let index = atoms.firstIndex(where: { $0.kind == "moov" }), let audio = atoms.firstIndex(where: { $0.kind == "mdat" }) else { throw ConversionError.damagedSource(seconds: nil) }
        guard index > audio else { return }

        let moov = atoms[index]
        try input.seek(toOffset: moov.start)
        guard moov.size < 256 << 20, var bytes = try input.read(upToCount: Int(moov.size)).map({ [UInt8]($0) }), bytes.count == Int(moov.size) else { throw ConversionError.damagedSource(seconds: nil) }
        // Everything between the first audio and the old place of the index moves back by its size.
        try shift(&bytes, moov.header, bytes.count, by: moov.size, from: atoms[audio].start, to: moov.start)

        let temporary = url.appendingPathExtension("moved")
        FileManager.default.createFile(atPath: temporary.path, contents: nil)
        let out = try FileHandle(forWritingTo: temporary)
        do {
            func copy(_ a: Atom) throws {
                try input.seek(toOffset: a.start)
                var left = a.size
                while left > 0 {
                    try autoreleasepool {
                        guard let part = try input.read(upToCount: Int(min(left, 1 << 20))), !part.isEmpty else { throw ConversionError.damagedSource(seconds: nil) }
                        try out.write(contentsOf: part)
                        left -= UInt64(part.count)
                    }
                }
            }
            for a in atoms[..<audio] { try copy(a) }
            try out.write(contentsOf: bytes)
            for (i, a) in atoms.enumerated() where i >= audio && i != index { try copy(a) }
            try out.close()
            guard rename(temporary.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        } catch { try? FileManager.default.removeItem(at: temporary); throw error }
    }

    /// Adds to every chunk offset inside the moved range.
    private static func shift(_ b: inout [UInt8], _ start: Int, _ end: Int, by distance: UInt64, from: UInt64, to: UInt64) throws {
        var at = start
        while at + 8 <= end {
            let size = Int(be32(b, at)), kind = String(decoding: b[at + 4..<at + 8], as: UTF8.self)
            guard size >= 8, size <= end - at else { throw ConversionError.damagedSource(seconds: nil) }
            if ["trak", "mdia", "minf", "stbl"].contains(kind) { try shift(&b, at + 8, at + size, by: distance, from: from, to: to) }
            if kind == "stco" || kind == "co64", size >= 16 {
                let width = kind == "stco" ? 4 : 8, count = Int(be32(b, at + 12))
                guard count <= (size - 16) / width else { throw ConversionError.damagedSource(seconds: nil) }
                for i in 0..<count {
                    let o = at + 16 + i * width
                    let old = width == 4 ? UInt64(be32(b, o)) : UInt64(be32(b, o)) << 32 | UInt64(be32(b, o + 4))
                    guard old >= from, old < to else { continue }
                    let new = old + distance
                    guard width == 8 || new <= UInt64(UInt32.max) else { throw ConversionError.unreadable("too large") }
                    for k in 0..<width { b[o + k] = UInt8(truncatingIfNeeded: new >> UInt64(8 * (width - 1 - k))) }
                }
            }
            at += size
        }
    }

    private static func be32(_ b: [UInt8], _ o: Int) -> UInt32 { UInt32(b[o]) << 24 | UInt32(b[o + 1]) << 16 | UInt32(b[o + 2]) << 8 | UInt32(b[o + 3]) }
}
