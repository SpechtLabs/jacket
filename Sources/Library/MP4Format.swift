import Foundation

/// AAC and Apple Lossless in MPEG-4 files (ISO 14496-12 and Apple's metadata atoms).
enum MP4Reader {
    struct Atom { let kind: String, body: Int, end: Int }

    /// The atoms between two positions of a buffer.
    static func atoms(_ b: [UInt8], _ start: Int, _ end: Int) -> [Atom] {
        var out: [Atom] = [], at = start
        while at + 8 <= end {
            var n = b.be32(at), h = 8
            if n == 1 { n = b.be64(at + 8); h = 16 } else if n == 0 { n = end - at }
            guard n >= h, n <= end - at else { break }
            out.append(Atom(kind: b.latin(at + 4, 4), body: at + h, end: at + n))
            at += n
        }
        return out
    }

    static func read(_ f: FileWindow, wantsPicture: Bool) throws -> ParsedAudio {
        var at = 0, moov: [UInt8]?, mediaBytes = 0
        while at + 8 <= f.size {
            let h = try f.read(at, 16)
            var n = h.be32(0)
            let kind = h.latin(4, 4)
            if at == 0, kind != "ftyp" { throw LibraryError(.notAudio, f.path) }
            if n == 1 { n = h.be64(8) } else if n == 0 { n = f.size - at }
            guard n >= 8, n <= f.size - at else { throw f.damaged("an atom runs past the end") }
            if kind == "moov" { guard n < 128 << 20 else { throw f.damaged("index too large") }; moov = try f.need(at + 8, max(n - 8, 1)) }
            if kind == "mdat" { mediaBytes += n }
            at += n
        }
        guard let b = moov else { throw f.damaged("no index") }
        let top = atoms(b, 0, b.count)
        func child(_ a: Atom, _ kind: String, skip: Int = 0) -> Atom? { atoms(b, a.body + skip, a.end).first { $0.kind == kind } }

        var format: LibraryFormat?, sizes: [UInt8] = []
        for trak in top where trak.kind == "trak" {
            guard let mdia = child(trak, "mdia"), let hdlr = child(mdia, "hdlr"), b.latin(hdlr.body + 8, 4) == "soun", let mdhd = child(mdia, "mdhd"),
                  let minf = child(mdia, "minf"), let stbl = child(minf, "stbl"), let stsd = child(stbl, "stsd") else { continue }
            let isLong = b.be32(mdhd.body) >> 24 == 1
            let scale = b.be32(mdhd.body + (isLong ? 20 : 12)), length = isLong ? b.be64(mdhd.body + 24) : b.be32(mdhd.body + 16)
            guard let entry = atoms(b, stsd.body + 8, stsd.end).first, scale > 0, length < 1 << 40 else { continue }
            var channels = b.be16(entry.body + 16), bits: Int?, rate = b.be32(entry.body + 24) >> 16
            let codec: LibraryCodec
            switch entry.kind {
            case "alac":
                codec = .appleLossless
                guard let cookie = child(entry, "alac", skip: 28) else { continue }
                bits = cookie.body + 9 < b.count ? Int(b[cookie.body + 9]) : nil
                channels = cookie.body + 13 < b.count ? Int(b[cookie.body + 13]) : channels
                rate = b.be32(cookie.body + 24)
            case "mp4a": codec = .aac
            default: throw LibraryError(.notAudio, f.path, "\(entry.kind) audio")
            }
            if rate == 0 { rate = scale }
            var bytes = mediaBytes
            if let stsz = child(stbl, "stsz") {
                sizes = b.part(stsz.body, stsz.end - stsz.body) ?? []
                let same = sizes.be32(4), count = min(sizes.be32(8), 1 << 28)
                bytes = same > 0 ? same * count : stride(from: 12, to: min(sizes.count - 3, 12 + 4 * count), by: 4).reduce(0) { $0 + sizes.be32($1) }
            }
            let samples = Int(Double(length) * Double(rate) / Double(scale))
            format = LibraryFormat(codec: codec, sampleRate: rate, channels: max(channels, 1), bitsPerSample: bits, sampleCount: samples,
                                   kilobitsPerSecond: samples > 0 ? Int((Double(bytes) * 8 * Double(rate) / Double(samples) / 1000).rounded()) : 0)
            break
        }
        guard var format else { throw LibraryError(.notAudio, f.path, "no audio track") }

        var c = TagCollector(), picture: [UInt8]?
        if let udta = top.first(where: { $0.kind == "udta" }), let meta = child(udta, "meta"), let ilst = child(meta, "ilst", skip: 4) {
            for item in atoms(b, ilst.body, ilst.end) {
                guard let data = child(item, "data"), let value = b.part(data.body + 8, data.end - data.body - 8) else { continue }
                func text() -> String { String(decoding: value, as: UTF8.self) }
                switch item.kind {
                case "©nam": c.add("TITLE", text())
                case "©ART": c.add("ARTIST", text())
                case "©alb": c.add("ALBUM", text())
                case "aART": c.add("ALBUMARTIST", text())
                case "©gen": c.add("GENRE", text())
                case "©wrt": c.add("COMPOSER", text())
                case "©cmt": c.add("COMMENT", text())
                case "©grp": c.add("GROUPING", text())
                case "©day": c.add("DATE", text())
                case "sonm": c.add("TITLESORT", text())
                case "soar": c.add("ARTISTSORT", text())
                case "soal": c.add("ALBUMSORT", text())
                case "soaa": c.add("ALBUMARTISTSORT", text())
                case "soco": c.add("COMPOSERSORT", text())
                case "trkn": c.add("TRACKNUMBER", "\(value.be16(2))/\(value.be16(4))")
                case "disk": c.add("DISCNUMBER", "\(value.be16(2))/\(value.be16(4))")
                case "cpil": c.add("COMPILATION", value.last == 1 ? "1" : "0")
                case "covr": if wantsPicture { picture = value }
                case "----":
                    guard let name = child(item, "name"), let key = b.part(name.body + 4, name.end - name.body - 4) else { continue }
                    switch String(decoding: key, as: UTF8.self).uppercased() {
                    case "MUSICBRAINZ TRACK ID": c.add("MUSICBRAINZ_TRACKID", text())
                    case "MUSICBRAINZ ALBUM ID": c.add("MUSICBRAINZ_ALBUMID", text())
                    case "ITUNSMPB":
                        // Hexadecimal: zero, delay, padding, samples.
                        let p = text().split(separator: " ").compactMap { Int($0, radix: 16) }
                        if p.count >= 4, p[3] > 0, p[3] <= format.sampleCount + 1 << 16 { format.sampleCount = p[3] }
                    default: break
                    }
                default: break
                }
            }
        }
        return ParsedAudio(format: format, tags: c.tags, picture: picture, audioID: fingerprint("m4a", [mediaBytes], sizes))
    }
}
