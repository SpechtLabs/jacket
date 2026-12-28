import Foundation

/// FLAC, by its format description (RFC 9639).
enum FLACReader {
    static func read(_ f: FileWindow, wantsPicture: Bool) throws -> ParsedAudio {
        var at = 0
        let head = try f.need(0, 10)
        if head.latin(0, 3) == "ID3" { at = ID3.tagLength(head) }
        guard try f.need(at, 4).latin(0, 4) == "fLaC" else { throw LibraryError(.notAudio, f.path) }
        at += 4
        var info: [UInt8]?, collector = TagCollector(), picture: [UInt8]?, isFrontCover = false
        while true {
            let h = try f.need(at, 4)
            let kind = h[0] & 0x7F, length = h.be24(1)
            guard length <= f.size - at - 4 else { throw f.damaged("metadata runs past the end") }
            switch kind {
            case 0: info = try f.need(at + 4, max(length, 34))
            case 4: VorbisComment.read(try f.need(at + 4, max(length, 1)), into: &collector)
            case 6 where wantsPicture && !isFrontCover && length >= 32:
                if let p = PictureBlock.read(try f.need(at + 4, length)) { picture = p.data; isFrontCover = p.isFront }
            default: break
            }
            at += 4 + length
            if h[0] & 0x80 != 0 { break }
        }
        guard let info else { throw f.damaged("no stream information") }
        let rate = info.be24(10) >> 4, channels = Int(info[12] >> 1 & 7) + 1, bits = (Int(info[12] & 1) << 4 | Int(info[13] >> 4)) + 1
        let samples = Int(info[13] & 15) << 32 | info.be32(14)
        guard rate > 0 else { throw f.damaged("sample rate 0") }
        let bytes = f.size - at
        let format = LibraryFormat(codec: .flac, sampleRate: rate, channels: channels, bitsPerSample: bits, sampleCount: samples,
                                   kilobitsPerSecond: samples > 0 ? Int(Double(bytes) * 8 * Double(rate) / Double(samples) / 1000) : 0)
        let md5 = info[18..<34]
        let id = md5.contains { $0 != 0 } ? "flac:" + md5.map { String(format: "%02x", $0) }.joined() : fingerprint("flac", [samples, bytes], try f.read(at, 8192))
        return ParsedAudio(format: format, tags: collector.tags, picture: picture, audioID: id)
    }
}

enum VorbisComment {
    static func read(_ b: [UInt8], into c: inout TagCollector) {
        var at = 4 + b.le32(0)
        guard at + 4 <= b.count else { return }
        let count = b.le32(at)
        at += 4
        for _ in 0..<count {
            guard at + 4 <= b.count, let entry = b.part(at + 4, b.le32(at)) else { return }
            at += 4 + entry.count
            guard let eq = entry.firstIndex(of: 0x3D) else { continue }
            let name = String(decoding: entry[..<eq], as: UTF8.self).uppercased()
            if name == "METADATA_BLOCK_PICTURE" || name == "COVERART" { continue }
            c.add(name, String(decoding: entry[(eq + 1)...], as: UTF8.self))
        }
    }

    static func picture(_ b: [UInt8]) -> [UInt8]? {
        var at = 4 + b.le32(0)
        guard at + 4 <= b.count else { return nil }
        let count = b.le32(at), key = Array("METADATA_BLOCK_PICTURE=".utf8)
        at += 4
        for _ in 0..<count {
            guard at + 4 <= b.count, let entry = b.part(at + 4, b.le32(at)) else { return nil }
            at += 4 + entry.count
            if entry.count > key.count, String(decoding: entry.prefix(key.count), as: UTF8.self).uppercased() == String(decoding: key, as: UTF8.self),
               let raw = Data(base64Encoded: Data(entry.dropFirst(key.count)), options: .ignoreUnknownCharacters), let p = PictureBlock.read([UInt8](raw)) { return p.data }
        }
        return nil
    }
}

enum PictureBlock {
    static func read(_ b: [UInt8]) -> (data: [UInt8], isFront: Bool)? {
        let mime = b.be32(4)
        guard mime <= b.count else { return nil }
        let text = b.be32(8 + mime)
        guard text <= b.count else { return nil }
        let at = 12 + mime + text + 16
        guard at + 4 <= b.count, let data = b.part(at + 4, b.be32(at)), !data.isEmpty else { return nil }
        return (data, b.be32(0) == 3)
    }
}

/// Opus and Vorbis in Ogg (RFC 3533, RFC 7845).
enum OggReader {
    struct Page { let granule: Int, serial: Int, segments: [UInt8], body: Int, length: Int, isLast: Bool }

    static func page(_ f: FileWindow, _ at: Int) throws -> Page {
        let h = try f.need(at, 27)
        guard h.latin(0, 4) == "OggS" else { throw f.damaged("no Ogg page at \(at)") }
        let segments = try f.need(at + 27, Int(h[26])), length = segments.reduce(0) { $0 + Int($1) }
        return Page(granule: h.le64(6), serial: h.le32(14), segments: segments, body: at + 27 + segments.count, length: length, isLast: h[5] & 4 != 0)
    }

    /// Samples at 48 kHz in the Opus packets that end on a page, from their first bytes (RFC 6716, 3.1).
    static func duration(_ page: Page, _ body: [UInt8]) -> Int {
        var total = 0, start = 0, at = 0
        for s in page.segments {
            at += Int(s)
            guard s < 255 else { continue }
            if start < at, at <= body.count {
                let mode = Int(body[start] >> 3), code = body[start] & 3
                let frame = mode < 12 ? [480, 960, 1920, 2880][mode % 4] : mode < 16 ? [480, 960][mode % 2] : [120, 240, 480, 960][mode % 4]
                total += frame * (code == 0 ? 1 : code < 3 ? 2 : start + 1 < at ? Int(body[start + 1] & 0x3F) : 0)
            }
            start = at
        }
        return total
    }

    static func read(_ f: FileWindow, wantsPicture: Bool) throws -> ParsedAudio {
        guard try f.read(0, 4).latin(0, 4) == "OggS" else { throw LibraryError(.notAudio, f.path) }
        let first = try page(f, 0)
        let head = try f.need(first.body, max(first.length, 1))
        let isOpus = head.latin(0, 8) == "OpusHead", isVorbis = head.first == 1 && head.latin(1, 6) == "vorbis"
        guard isOpus || isVorbis, head.count >= 19 else { throw LibraryError(.notAudio, f.path, "Ogg without Opus or Vorbis") }

        // The second packet holds the tags. It can stretch over many pages when a cover is in it.
        var comment: [UInt8] = [], at = first.body + first.length, finished = false
        while !finished {
            let p = try page(f, at)
            if p.serial == first.serial {
                let packetPart = p.segments.firstIndex { $0 < 255 }.map { p.segments[...$0].reduce(0) { $0 + Int($1) } }
                comment += try f.read(p.body, packetPart ?? p.length, ahead: 1 << 18)
                finished = packetPart != nil
            }
            at = p.body + p.length
            guard comment.count < 64 << 20 else { throw f.damaged("tags too long") }
        }
        let skip = isOpus ? 8 : 7
        guard comment.latin(isOpus ? 0 : 1, isOpus ? 8 : 6) == (isOpus ? "OpusTags" : "vorbis") else { throw f.damaged("no tags") }
        let block = Array(comment.dropFirst(skip))
        var c = TagCollector()
        VorbisComment.read(block, into: &c)

        var audio = try page(f, at)
        while audio.granule == 0 || audio.serial != first.serial, !audio.isLast { at = audio.body + audio.length; audio = try page(f, at) }
        let sample = try f.read(audio.body, min(audio.length, 8192))

        // The last page's position is the length.
        let tailLength = min(f.size, 1 << 16), tail = try f.read(f.size - tailLength, tailLength)
        var end = 0
        for i in stride(from: tail.count - 27, through: 0, by: -1) where tail[i] == 0x4F && tail.latin(i, 4) == "OggS" && tail.le32(i + 14) == first.serial {
            let g = tail.le64(i + 6)
            if g > 0 { end = g; break }
        }
        let rate = isOpus ? 48000 : head.le32(12), channels = Int(isOpus ? head[9] : head[11])
        guard rate > 0, rate < 1_000_000, channels > 0 else { throw f.damaged("impossible format") }
        // A stream may start counting above zero: the first page's position minus what's in it.
        let begin = isOpus && !audio.isLast ? max(0, audio.granule - duration(audio, try f.read(audio.body, max(audio.length, 1)))) : 0
        let samples = max(0, end - begin - (isOpus ? head.le16(10) : 0))
        let format = LibraryFormat(codec: isOpus ? .opus : .vorbis, sampleRate: rate, channels: channels, bitsPerSample: nil, sampleCount: samples,
                                   kilobitsPerSecond: samples > 0 ? Int(Double(f.size - at) * 8 * Double(rate) / Double(samples) / 1000) : 0)
        return ParsedAudio(format: format, tags: c.tags, picture: wantsPicture ? VorbisComment.picture(block) : nil,
                           audioID: fingerprint(isOpus ? "opus" : "vorbis", [end], sample))
    }
}
