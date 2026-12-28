import Foundation

/// ID3v2 tags, versions 2.2 to 2.4.
enum ID3 {
    static func syncsafe(_ b: [UInt8], _ o: Int) -> Int { (0..<4).reduce(0) { $0 << 7 | Int(b[o + $1] & 0x7F) } }

    /// Length of the whole tag at the start of a file, from its first ten bytes.
    static func tagLength(_ h: [UInt8]) -> Int { h.count >= 10 && h.latin(0, 3) == "ID3" ? 10 + syncsafe(h, 6) + (h[5] & 0x10 != 0 ? 10 : 0) : 0 }

    private static let names: [String: String] = [
        "TIT2": "TITLE", "TPE1": "ARTIST", "TALB": "ALBUM", "TPE2": "ALBUMARTIST", "TCON": "GENRE", "TCOM": "COMPOSER", "TIT1": "GROUPING", "GRP1": "GROUPING",
        "TRCK": "TRACKNUMBER", "TPOS": "DISCNUMBER", "TDRC": "DATE", "TYER": "YEAR", "TDOR": "ORIGINALDATE", "TORY": "ORIGINALDATE", "TCMP": "COMPILATION",
        "TSOT": "TITLESORT", "TSOP": "ARTISTSORT", "TSOA": "ALBUMSORT", "TSO2": "ALBUMARTISTSORT", "TSOC": "COMPOSERSORT",
        "TT2": "TITLE", "TP1": "ARTIST", "TAL": "ALBUM", "TP2": "ALBUMARTIST", "TCO": "GENRE", "TCM": "COMPOSER", "TT1": "GROUPING", "TRK": "TRACKNUMBER",
        "TPA": "DISCNUMBER", "TYE": "YEAR", "TCP": "COMPILATION", "TST": "TITLESORT", "TSP": "ARTISTSORT", "TSA": "ALBUMSORT", "TS2": "ALBUMARTISTSORT", "TSC": "COMPOSERSORT",
    ]

    static func read(_ tag: [UInt8], into c: inout TagCollector, wantsPicture: Bool) -> [UInt8]? {
        guard tag.count >= 10 else { return nil }
        let version = Int(tag[3]), flags = tag[5]
        var b = Array(tag.dropFirst(10))
        if flags & 0x80 != 0, version < 4 { b = resynchronised(b) }
        var at = 0
        if flags & 0x40 != 0, version >= 3, b.count >= 4 { at = version == 4 ? syncsafe(b, 0) : 4 + b.be32(0) }
        let idLength = version == 2 ? 3 : 4, headerLength = version == 2 ? 6 : 10
        var picture: [UInt8]?, isFrontCover = false
        while at >= 0, at + headerLength <= b.count, b[at] != 0 {
            let id = b.latin(at, idLength)
            var size = version == 2 ? b.be24(at + 3) : version == 4 ? syncsafe(b, at + 4) : b.be32(at + 4)
            // Some programs write plain sizes into version 2.4 tags. Believe the reading after which another frame follows.
            if version == 4, size != b.be32(at + 4), !startsFrame(b, at + 10 + size), startsFrame(b, at + 10 + b.be32(at + 4)) { size = b.be32(at + 4) }
            guard var body = b.part(at + headerLength, size) else { break }
            let frameFlags = version == 2 ? 0 : b[at + 9]
            at += headerLength + size
            if version == 4 {
                if frameFlags & 0x0C != 0 { continue } // compressed or encrypted
                if frameFlags & 0x40 != 0 { body = Array(body.dropFirst()) }
                if frameFlags & 0x01 != 0 { body = Array(body.dropFirst(4)) }
                if frameFlags & 0x02 != 0 { body = resynchronised(body) }
            } else if frameFlags & 0xC0 != 0 { continue }
            guard let encoding = body.first else { continue }

            if let name = names[id] {
                for v in strings(Array(body.dropFirst()), encoding) { c.add(name, name == "GENRE" ? genre(v) : v) }
            } else if id == "TXXX" || id == "TXX" {
                let v = strings(Array(body.dropFirst()), encoding)
                if v.count > 1 {
                    let key = v[0].uppercased()
                    c.add(["MUSICBRAINZ ALBUM ID": "MUSICBRAINZ_ALBUMID", "ALBUM ARTIST": "ALBUMARTIST"][key] ?? key, v[1])
                }
            } else if id == "UFID" {
                let text = String(decoding: body, as: UTF8.self).split(separator: "\0", maxSplits: 1)
                if text.count == 2, text[0] == "http://musicbrainz.org" { c.add("MUSICBRAINZ_TRACKID", String(text[1])) }
            } else if id == "COMM" || id == "COM", body.count > 4 {
                let v = strings(Array(body.dropFirst(4)), encoding)
                if v.count > 1, v[0].isEmpty { c.add("COMMENT", v[1]) }
            } else if wantsPicture, !isFrontCover, id == "APIC" || id == "PIC" {
                var p = 1
                if id == "PIC" { p = 4 } else { while p < body.count, body[p] != 0 { p += 1 }; p += 1 }
                guard p < body.count else { continue }
                let kind = body[p]
                p += 1
                if encoding == 1 || encoding == 2 { while p + 1 < body.count, body[p] != 0 || body[p + 1] != 0 { p += 2 }; p += 2 } else { while p < body.count, body[p] != 0 { p += 1 }; p += 1 }
                if p < body.count { picture = Array(body[p...]); isFrontCover = kind == 3 }
            }
        }
        return picture
    }

    private static func startsFrame(_ b: [UInt8], _ at: Int) -> Bool {
        if at == b.count { return true }
        guard at >= 0, at + 4 <= b.count else { return false }
        return b[at] == 0 || b[at..<at + 4].allSatisfy { (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) }
    }

    private static func resynchronised(_ b: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(b.count)
        var afterFF = false
        for x in b { if afterFF, x == 0 { afterFF = false; continue }; out.append(x); afterFF = x == 0xFF }
        return out
    }

    /// Splits a text frame at its zero characters.
    private static func strings(_ b: [UInt8], _ encoding: UInt8) -> [String] {
        switch encoding {
        case 0: return b.split(separator: 0, omittingEmptySubsequences: false).map { String($0.map { Character(UnicodeScalar($0)) }) }
        case 3: return b.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        default:
            var out: [String] = [], units: [UInt16] = [], big = encoding == 2
            for i in stride(from: 0, to: b.count - 1, by: 2) {
                if units.isEmpty, b[i] == 0xFF, b[i + 1] == 0xFE { big = false; continue }
                if units.isEmpty, b[i] == 0xFE, b[i + 1] == 0xFF { big = true; continue }
                let u = big ? UInt16(b[i]) << 8 | UInt16(b[i + 1]) : UInt16(b[i + 1]) << 8 | UInt16(b[i])
                if u == 0 { out.append(String(decoding: units, as: UTF16.self)); units = [] } else { units.append(u) }
            }
            return out + [String(decoding: units, as: UTF16.self)]
        }
    }

    /// "(17)" and "17" are numbers into the ID3v1 list; only the common ones are worth naming.
    private static func genre(_ v: String) -> String {
        guard let m = v.firstMatch(of: /^\(?(\d{1,3})\)?(.*)$/), let n = Int(m.1) else { return v }
        if !m.2.isEmpty { return String(m.2) }
        let list = ["Blues", "Classic Rock", "Country", "Dance", "Disco", "Funk", "Grunge", "Hip-Hop", "Jazz", "Metal", "New Age", "Oldies", "Other", "Pop", "R&B", "Rap",
                    "Reggae", "Rock", "Techno", "Industrial", "Alternative", "Ska", "Death Metal", "Pranks", "Soundtrack", "Euro-Techno", "Ambient", "Trip-Hop", "Vocal",
                    "Jazz+Funk", "Fusion", "Trance", "Classical"]
        return n < list.count ? list[n] : v
    }
}

/// The header of an MPEG audio frame (ISO 11172-3, 13818-3).
public struct MPEGFrame: Sendable, Hashable {
    public let kilobitsPerSecond: Int, sampleRate: Int, channels: Int, samples: Int, length: Int
    /// Bytes between the frame header and the audio data, where Xing's header goes.
    let sideInfo: Int

    /// Layer III only.
    public init?(_ b: some RandomAccessCollection<UInt8>) {
        guard b.count >= 4 else { return nil }
        let h = Array(b.prefix(4))
        guard h[0] == 0xFF, h[1] & 0xE0 == 0xE0 else { return nil }
        let version = h[1] >> 3 & 3, layer = h[1] >> 1 & 3, rateIndex = Int(h[2] >> 4), frequency = Int(h[2] >> 2 & 3)
        guard version != 1, layer == 1, rateIndex != 0, rateIndex != 15, frequency != 3 else { return nil }
        let isV1 = version == 3
        let rates = isV1 ? [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320] : [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
        kilobitsPerSecond = rates[rateIndex]
        sampleRate = [44100, 48000, 32000][frequency] / (isV1 ? 1 : version == 2 ? 2 : 4)
        let isMono = h[3] >> 6 == 3
        channels = isMono ? 1 : 2
        samples = isV1 ? 1152 : 576
        length = samples / 8 * kilobitsPerSecond * 1000 / sampleRate + Int(h[2] >> 1 & 1)
        sideInfo = isV1 ? (isMono ? 17 : 32) : (isMono ? 9 : 17)
    }
}

/// The information frame LAME and others put first.
public struct XingHeader: Sendable, Hashable {
    public var isVariableRate: Bool
    public var frames: Int?, bytes: Int?
    /// Samples the encoder added at both ends.
    public var delay: Int?, padding: Int?

    public init?(_ frame: [UInt8], _ header: MPEGFrame) {
        let at = 4 + header.sideInfo
        let tag = frame.latin(at, 4)
        guard tag == "Xing" || tag == "Info" else {
            guard frame.latin(36, 4) == "VBRI" else { return nil }
            isVariableRate = true
            bytes = frame.be32(46)
            frames = frame.be32(50)
            return
        }
        isVariableRate = tag == "Xing"
        let flags = frame.be32(at + 4)
        var p = at + 8
        if flags & 1 != 0 { frames = frame.be32(p); p += 4 }
        if flags & 2 != 0 { bytes = frame.be32(p); p += 4 }
        if flags & 4 != 0 { p += 100 }
        if flags & 8 != 0 { p += 4 }
        if p + 24 <= frame.count, frame[p] != 0 {
            delay = frame.be24(p + 21) >> 12
            padding = frame.be24(p + 21) & 0xFFF
        }
    }
}

public enum MP3Layout {
    /// Bytes of tags before the audio.
    public static func audioStart(_ firstTen: [UInt8]) -> Int { ID3.tagLength(firstTen) }

    /// Bytes of ID3v1 and APE tags at the end, from the last 160 bytes of the file.
    public static func tailLength(_ tail: [UInt8]) -> Int {
        var n = 0
        if tail.count >= 128, tail.latin(tail.count - 128, 3) == "TAG" { n = 128 }
        let ape = tail.count - n - 32
        if ape >= 0, tail.latin(ape, 8) == "APETAGEX" { n += tail.le32(ape + 12) + (tail.le32(ape + 20) < 0 || tail[ape + 23] & 0x80 != 0 ? 32 : 0) }
        return n
    }
}

enum MP3Reader {
    static func read(_ f: FileWindow, wantsPicture: Bool) throws -> ParsedAudio {
        let head = try f.need(0, 10), tagLength = ID3.tagLength(head)
        var c = TagCollector(), picture: [UInt8]?
        if tagLength > 0 { picture = ID3.read(try f.read(0, tagLength), into: &c, wantsPicture: wantsPicture) }
        // Some files have padding or junk before the first frame; look for two frames in a row.
        let area = try f.read(tagLength, 1 << 16)
        guard let offset = firstFrame(area) else { throw LibraryError(.notAudio, f.path, "no MPEG audio frame") }
        let start = tagLength + offset, frame = MPEGFrame(area[offset...])!
        let first = Array(area[offset..<min(offset + max(frame.length, 256), area.count)])
        let tail = try f.read(f.size - min(f.size, 160), 160)
        let bytes = max(0, f.size - start - MP3Layout.tailLength(tail))
        if tagLength == 0, tail.count >= 128, tail.latin(tail.count - 128, 3) == "TAG" { id3v1(Array(tail.suffix(128)), &c) }

        let xing = XingHeader(first, frame)
        var samples = 0, rate = frame.kilobitsPerSecond
        if let n = xing?.frames, n > 0, n < 100_000_000 {
            samples = max(0, n * frame.samples - (xing?.delay ?? 0) - (xing?.padding ?? 0))
            rate = Int((Double(bytes) * 8 * Double(frame.sampleRate) / Double(n * frame.samples) / 1000).rounded())
        } else { samples = bytes * 8 * frame.sampleRate / (frame.kilobitsPerSecond * 1000) }
        let format = LibraryFormat(codec: .mp3, sampleRate: frame.sampleRate, channels: frame.channels, bitsPerSample: nil, sampleCount: samples, kilobitsPerSecond: rate)
        return ParsedAudio(format: format, tags: c.tags, picture: picture, audioID: fingerprint("mp3", [bytes], Array(area[offset..<min(offset + 8192, area.count)])))
    }

    static func firstFrame(_ b: [UInt8]) -> Int? {
        var i = 0
        while i + 4 <= b.count {
            if b[i] == 0xFF, let h = MPEGFrame(b[i...]) {
                let next = i + h.length
                if next + 4 > b.count { return i }
                if let n = MPEGFrame(b[next...]), n.sampleRate == h.sampleRate { return i }
            }
            i += 1
        }
        return nil
    }

    private static func id3v1(_ t: [UInt8], _ c: inout TagCollector) {
        for (name, at, n) in [("TITLE", 3, 30), ("ARTIST", 33, 30), ("ALBUM", 63, 30), ("YEAR", 93, 4)] { c.add(name, String(t.latin(at, n).prefix { $0 != "\0" })) }
        if t[125] == 0, t[126] != 0 { c.add("TRACKNUMBER", String(t[126])) }
    }
}
