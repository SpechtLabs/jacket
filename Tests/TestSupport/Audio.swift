import AudioToolbox
import CryptoKit
import Foundation

/// Audio files made from nothing, in every format the library can hold.
public enum Synth {
    /// Interleaved samples at the given depth: two tones and some noise, different for every seed.
    public static func pcm(seconds: Double, rate: Int = 44100, channels: Int = 2, bits: Int = 16, seed: UInt64 = 1) -> [Int32] {
        var random = Seeded(seed)
        let top = Double(1 << (bits - 1)) - 1, f = 200 + Double(seed % 40) * 25
        return (0..<Int(seconds * Double(rate)) * channels).map { i in
            let t = Double(i / channels) / Double(rate), noise = Double(Int64(truncatingIfNeeded: random.next()) >> 40) / Double(1 << 23)
            return Int32((0.4 * sin(2 * .pi * f * t) + 0.2 * sin(2 * .pi * f * 2.5 * t + Double(i % channels)) + 0.01 * noise) * top)
        }
    }

    static func ok(_ s: OSStatus) { precondition(s == noErr, "AudioToolbox \(s)") }

    /// FLAC or Apple Lossless through the system's encoder.
    static func write(_ samples: [Int32], rate: Int, channels: Int, bits: Int, format: AudioFormatID, type: AudioFileTypeID, to url: URL) {
        var out = AudioStreamBasicDescription()
        out.mSampleRate = Double(rate); out.mFormatID = format; out.mChannelsPerFrame = UInt32(channels)
        out.mFormatFlags = format == kAudioFormatMPEG4AAC ? 0 : bits == 16 ? 1 : bits == 20 ? 2 : 3
        var client = AudioStreamBasicDescription(mSampleRate: Double(rate), mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                                                 mBytesPerPacket: UInt32(4 * channels), mFramesPerPacket: 1, mBytesPerFrame: UInt32(4 * channels), mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
        var file: ExtAudioFileRef?
        ok(ExtAudioFileCreateWithURL(url as CFURL, type, &out, nil, AudioFileFlags.eraseFile.rawValue, &file))
        ok(ExtAudioFileSetProperty(file!, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout.size(ofValue: client)), &client))
        var shifted = samples.map { $0 << Int32(32 - bits) }
        let count = UInt32(samples.count / channels)
        shifted.withUnsafeMutableBytes { b in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(b.count), mData: b.baseAddress))
            ok(ExtAudioFileWrite(file!, count, &list))
        }
        ok(ExtAudioFileDispose(file!))
    }

    public static func alac(_ samples: [Int32], rate: Int = 44100, channels: Int = 2, bits: Int = 16, to url: URL) {
        write(samples, rate: rate, channels: channels, bits: bits, format: kAudioFormatAppleLossless, type: kAudioFileM4AType, to: url)
    }
    public static func aac(_ samples: [Int32], rate: Int = 44100, channels: Int = 2, to url: URL) {
        write(samples, rate: rate, channels: channels, bits: 16, format: kAudioFormatMPEG4AAC, type: kAudioFileM4AType, to: url)
    }

    static func be(_ n: Int, _ width: Int) -> [UInt8] { (0..<width).map { UInt8(truncatingIfNeeded: n >> (8 * (width - 1 - $0))) } }
    static func le(_ n: Int, _ width: Int) -> [UInt8] { be(n, width).reversed() }

    public static func vorbisComment(_ tags: [(String, String)]) -> [UInt8] {
        let vendor = Array("jacket tests".utf8)
        return le(vendor.count, 4) + vendor + le(tags.count, 4) + tags.flatMap { let t = Array("\($0.0)=\($0.1)".utf8); return le(t.count, 4) + t }
    }
    public static func pictureBlock(_ data: Data) -> [UInt8] {
        let mime = Array("image/png".utf8)
        return be(3, 4) + be(mime.count, 4) + mime + be(0, 4) + be(0, 16) + be(data.count, 4) + [UInt8](data)
    }

    /// FLAC with tags and, if wanted, a picture inside.
    public static func flac(_ samples: [Int32], rate: Int = 44100, channels: Int = 2, bits: Int = 16, tags: [(String, String)] = [], picture: Data? = nil, to url: URL) {
        write(samples, rate: rate, channels: channels, bits: bits, format: kAudioFormatFLAC, type: kAudioFileFLACType, to: url)
        let b = [UInt8](try! Data(contentsOf: url))
        var at = 4, info: [UInt8] = []
        while true {
            let n = Int(b[at + 1]) << 16 | Int(b[at + 2]) << 8 | Int(b[at + 3]), last = b[at] & 0x80 != 0
            if b[at] & 0x7F == 0 { info = Array(b[at + 4..<at + 4 + n]) }
            at += 4 + n
            if last { break }
        }
        var out = Array("fLaC".utf8) + [0] + be(info.count, 3) + info
        let comment = vorbisComment(tags)
        out += [4] + be(comment.count, 3) + comment
        if let picture { let p = pictureBlock(picture); out += [6] + be(p.count, 3) + p }
        out += [0x81] + be(100, 3) + [UInt8](repeating: 0, count: 100) + b[at...]
        try! Data(out).write(to: url)
    }

    // MARK: MP3

    public static func id3(_ frames: [(String, String)], picture: Data? = nil) -> [UInt8] {
        var body: [UInt8] = []
        for (id, text) in frames { let t = [3] + Array(text.utf8); body += Array(id.utf8) + be(t.count, 4) + [0, 0] + t }
        if let picture { let p = [0] + Array("image/png".utf8) + [0, 3, 0] + [UInt8](picture); body += Array("APIC".utf8) + be(p.count, 4) + [0, 0] + p }
        let n = body.count
        return Array("ID3".utf8) + [3, 0, 0] + [n >> 21, n >> 14, n >> 7, n].map { UInt8($0 & 0x7F) } + body
    }

    /// Silent MPEG-1 Layer III frames (a frame with empty side information decodes to silence), with a LAME header if wanted.
    public static func mp3(frames: Int, variable: Bool = false, gapless: (delay: Int, padding: Int)? = nil, id3: [UInt8] = [], tail: [UInt8] = [], to url: URL) {
        // 44.1 kHz, joint stereo; 128 kbit/s is 417 bytes, 160 is 522.
        func frame(_ big: Bool) -> [UInt8] { [0xFF, 0xFB, big ? 0xA0 : 0x90, 0x40] + [UInt8](repeating: 0, count: (big ? 522 : 417) - 4) }
        var audio: [UInt8] = []
        for i in 0..<frames { audio += frame(variable && i % 3 == 0) }
        var out = id3
        if let gapless {
            var h = frame(false)
            var x = Array((variable ? "Xing" : "Info").utf8) + be(15, 4) + be(frames, 4) + be(audio.count + h.count, 4) + [UInt8](repeating: 0, count: 100) + be(0, 4)
            x += Array("LAME3.100".utf8) + [UInt8](repeating: 0, count: 12) + be(gapless.delay << 12 | gapless.padding, 3)
            h.replaceSubrange(36..<36 + x.count, with: x)
            out += h
        }
        try! Data(out + audio + tail).write(to: url)
    }

    // MARK: Opus

    /// Opus packets from the system's encoder in an Ogg stream made here.
    public static func opus(_ samples: [Int32], startingAt offset: Int = 0, tags: [(String, String)] = [], picture: Data? = nil, to url: URL) {
        var input = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var output = AudioStreamBasicDescription()
        output.mSampleRate = 48000; output.mFormatID = kAudioFormatOpus; output.mChannelsPerFrame = 2; output.mFramesPerPacket = 960
        var c: AudioConverterRef?
        ok(AudioConverterNew(&input, &output, &c))
        var rate: UInt32 = 128000
        ok(AudioConverterSetProperty(c!, kAudioConverterEncodeBitRate, 4, &rate))
        var prime = AudioConverterPrimeInfo(), size = UInt32(MemoryLayout<AudioConverterPrimeInfo>.size)
        ok(AudioConverterGetProperty(c!, kAudioConverterPrimeInfo, &size, &prime))
        let preSkip = Int(prime.leadingFrames), frames = samples.count / 2

        final class Feed { var at = 0; let data: UnsafeMutableBufferPointer<Float>; init(_ s: [Float]) { data = .allocate(capacity: s.count); _ = data.initialize(from: s) }; deinit { data.deallocate() } }
        let feed = Feed(samples.map { Float($0) / 32768 })
        var packets: [[UInt8]] = []
        while packets.count * 960 < frames + preSkip {
            var buffer = [UInt8](repeating: 0, count: 4000), n: UInt32 = 1, description = AudioStreamPacketDescription()
            let status = buffer.withUnsafeMutableBytes { b in
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 4000, mData: b.baseAddress))
                return AudioConverterFillComplexBuffer(c!, { _, count, list, _, context in
                    let f = Unmanaged<Feed>.fromOpaque(context!).takeUnretainedValue(), n = min(Int(count.pointee), (f.data.count - f.at) / 2)
                    list.pointee.mBuffers.mData = UnsafeMutableRawPointer(f.data.baseAddress! + f.at)
                    list.pointee.mBuffers.mDataByteSize = UInt32(n * 8)
                    count.pointee = UInt32(n)
                    f.at += n * 2
                    return noErr
                }, Unmanaged.passUnretained(feed).toOpaque(), &n, &list, &description)
            }
            ok(status)
            if n == 0 { break }
            packets.append(Array(buffer[Int(description.mStartOffset)..<Int(description.mStartOffset) + Int(description.mDataByteSize)]))
        }
        AudioConverterDispose(c!)

        var tags = tags
        if let picture { tags.append(("METADATA_BLOCK_PICTURE", Data(pictureBlock(picture)).base64EncodedString())) }
        var out: [UInt8] = [], sequence = 0
        func page(_ segments: [UInt8], _ body: [UInt8], flags: UInt8, granule: Int) {
            var p = Array("OggS".utf8) + [0, flags] + le(granule, 8) + le(4711, 4) + le(sequence, 4) + le(0, 4) + [UInt8(segments.count)] + segments + body
            var crc: UInt32 = 0
            for b in p { crc ^= UInt32(b) << 24; for _ in 0..<8 { crc = crc & 0x8000_0000 != 0 ? crc << 1 ^ 0x04C1_1DB7 : crc << 1 } }
            p.replaceSubrange(22..<26, with: le(Int(crc), 4))
            out += p
            sequence += 1
        }
        func lacing(_ n: Int) -> [UInt8] { [UInt8](repeating: 255, count: n / 255) + [UInt8(n % 255)] }
        let head = Array("OpusHead".utf8) + [1, 2] + le(preSkip, 2) + le(48000, 4) + [0, 0, 0]
        page(lacing(head.count), head, flags: 2, granule: 0)
        let comment = Array("OpusTags".utf8) + vorbisComment(tags), all = lacing(comment.count)
        var from = 0
        for s in stride(from: 0, to: all.count, by: 255) {
            let part = Array(all[s..<min(s + 255, all.count)]), n = part.reduce(0) { $0 + Int($1) }
            page(part, Array(comment[from..<from + n]), flags: s == 0 ? 0 : 1, granule: s + 255 < all.count ? -1 : 0)
            from += n
        }
        var i = 0
        while i < packets.count {
            var segments: [UInt8] = [], body: [UInt8] = []
            while i < packets.count, segments.count + packets[i].count / 255 + 1 <= 255, body.count < 8000 { segments += lacing(packets[i].count); body += packets[i]; i += 1 }
            let isLast = i == packets.count
            page(segments, body, flags: isLast ? 4 : 0, granule: offset + (isLast ? preSkip + frames : i * 960))
        }
        try! Data(out).write(to: url)
    }

    // MARK: Reading back

    /// Decodes to 32-bit integers with the system's decoder.
    public static func decode(_ url: URL) -> (samples: [Int32], rate: Int, channels: Int) {
        var file: ExtAudioFileRef?
        ok(ExtAudioFileOpenURL(url as CFURL, &file))
        defer { ExtAudioFileDispose(file!) }
        var f = AudioStreamBasicDescription(), size = UInt32(MemoryLayout.size(ofValue: f))
        ok(ExtAudioFileGetProperty(file!, kExtAudioFileProperty_FileDataFormat, &size, &f))
        let ch = f.mChannelsPerFrame
        var client = AudioStreamBasicDescription(mSampleRate: f.mSampleRate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 4 * ch, mFramesPerPacket: 1, mBytesPerFrame: 4 * ch, mChannelsPerFrame: ch, mBitsPerChannel: 32, mReserved: 0)
        ok(ExtAudioFileSetProperty(file!, kExtAudioFileProperty_ClientDataFormat, size, &client))
        var out: [Int32] = [], buffer = [Int32](repeating: 0, count: 65536)
        while true {
            var n = UInt32(buffer.count) / ch
            buffer.withUnsafeMutableBytes { b in
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: ch, mDataByteSize: UInt32(b.count), mData: b.baseAddress))
                ok(ExtAudioFileRead(file!, &n, &list))
            }
            if n == 0 { break }
            out += buffer[..<Int(n * ch)]
        }
        return (out, Int(f.mSampleRate), Int(ch))
    }

    /// Kinds of the top-level atoms of an MPEG-4 file, in order.
    public static func atoms(_ url: URL) -> [String] {
        let b = [UInt8](try! Data(contentsOf: url))
        var at = 0, out: [String] = []
        while at + 8 <= b.count { let n = b[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }; out.append(String(decoding: b[at + 4..<at + 8], as: UTF8.self)); if n < 8 { break }; at += n }
        return out
    }

    /// The same file with its index at the end, as many encoders leave it.
    public static func moveIndexToEnd(_ url: URL) {
        let b = [UInt8](try! Data(contentsOf: url))
        func be32(_ o: Int) -> Int { b[o..<o + 4].reduce(0) { $0 << 8 | Int($1) } }
        var at = 0, moov: [UInt8] = [], rest: [UInt8] = []
        while at + 8 <= b.count { let n = be32(at); if b[at + 4..<at + 8].elementsEqual("moov".utf8) { moov = Array(b[at..<at + n]) } else { rest += b[at..<at + n] }; at += n }
        let k = moov.indices.first { moov[$0...].starts(with: Array("stco".utf8)) }!
        let count = moov[k + 8..<k + 12].reduce(0) { $0 << 8 | Int($1) }
        for i in 0..<count { let o = k + 12 + 4 * i; let v = moov[o..<o + 4].reduce(0) { $0 << 8 | Int($1) } - moov.count; moov.replaceSubrange(o..<o + 4, with: be(v, 4)) }
        try! Data(rest + moov).write(to: url)
    }
}
