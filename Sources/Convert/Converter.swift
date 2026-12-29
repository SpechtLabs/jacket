import AudioToolbox
import CryptoKit
import Foundation
import Library

/// Makes iPod versions of library files. Only reads the library; writes to the place it's given.
public struct Converter: Sendable {
    public init() {}

    /// Writes the iPod version of `track` to `output`. Blocks; call it from a thread that may.
    /// `isCancelled` is asked now and then.
    public func convert(_ track: LibraryTrack, at source: URL, to output: URL, target: ConversionTarget, isCancelled: @escaping @Sendable () -> Bool = { false }) throws -> ConvertedAudio {
        do {
            switch target {
            case .copy:
                try copy(source, output, isCancelled)
                return track.format.codec == .mp3 ? try describeMP3(output) : try describeMP4(output, track.format)
            case .lossless, .reduced:
                return try encodeLossless(track, source, output, target, isCancelled)
            case .aac(let rate):
                return try encodeAAC(track, source, output, rate, isCancelled)
            }
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
    }

    // MARK: Comparing

    /// Whether two Apple Lossless files hold the same samples. Anything that can't be read or isn't 16 bit counts as different.
    public static func haveSameSamples(_ a: URL, _ b: URL) -> Bool {
        func open(_ url: URL) -> AudioReader? { try? AudioReader(url) { .integers(rate: $0.mSampleRate, channels: $0.mChannelsPerFrame, bits: 16) } }
        guard let x = open(a), let y = open(b), [x, y].allSatisfy({ $0.format.mFormatID == kAudioFormatAppleLossless && $0.format.mFormatFlags == kAppleLosslessFormatFlag_16BitSourceData }),
              x.format.mSampleRate == y.format.mSampleRate, x.format.mChannelsPerFrame == y.format.mChannelsPerFrame else { return false }
        let p = SampleBuffer(bytes: 1 << 17), q = SampleBuffer(bytes: 1 << 17), frame = Int(x.client.mBytesPerFrame)
        while true {
            guard let n = try? x.read(into: p), let m = try? y.read(into: q), n == m, memcmp(p.memory, q.memory, n * frame) == 0 else { return false }
            if n == 0 { return x.position > 0 }
        }
    }

    // MARK: Lossless

    private func encodeLossless(_ track: LibraryTrack, _ source: URL, _ output: URL, _ target: ConversionTarget, _ isCancelled: @escaping @Sendable () -> Bool) throws -> ConvertedAudio {
        let bits = track.format.bitsPerSample ?? 16
        let decodeBits: UInt32 = bits == 16 ? 16 : 32
        let reader = try AudioReader(source) { .integers(rate: $0.mSampleRate, channels: $0.mChannelsPerFrame, bits: decodeBits) }
        let channels = Int(reader.client.mChannelsPerFrame)
        var checksum = SourceChecksum(audioID: track.audioID, bits: bits)
        let rate: Double = if case .reduced(let r) = target { Double(r) } else { reader.client.mSampleRate }

        func decode(_ buffer: SampleBuffer) throws -> Int {
            if isCancelled() { throw ConversionError.cancelled }
            let n = try reader.read(into: buffer)
            checksum.update(buffer, samples: n * channels)
            return n
        }

        let writer = try AudioWriter(output, .appleLossless16, client: .integers(rate: rate, channels: UInt32(channels), bits: 16))
        let pcm = SampleBuffer(bytes: 1 << 17)
        var written = SHA256(), frames = 0
        func put(_ n: Int) throws {
            written.update(bufferPointer: UnsafeRawBufferPointer(start: pcm.memory, count: n * channels * 2))
            try writer.write(pcm, frames: n)
            frames += n
        }

        if rate != reader.client.mSampleRate {
            let resampler = try Resampler(from: reader.client, toRate: rate, pull: decode)
            let wide = SampleBuffer(bytes: pcm.bytes * 2)
            var dither = Dither()
            // The filter's tail may add a few samples; keep the length exact.
            let expected = track.format.sampleCount > 0 ? Int((Double(track.format.sampleCount) * rate / Double(track.format.sampleRate)).rounded(.up)) : Int.max
            while true {
                let n = min(try resampler.read(into: wide), expected - frames)
                if n <= 0 { break }
                dither.reduce(wide.memory.assumingMemoryBound(to: Float.self), to: pcm.memory.assumingMemoryBound(to: Int16.self), count: n * channels)
                try put(n)
            }
            // Take in what's left, so that the checksum covers the whole file.
            while try decode(wide) > 0 {}
        } else if bits == 16 {
            while case let n = try decode(pcm), n > 0 { try put(n) }
        } else {
            let wide = SampleBuffer(bytes: pcm.bytes * 2)
            var dither = Dither()
            let isExact = try bits < 16 || isPadded(source, pcm, isCancelled)
            while case let n = try decode(wide), n > 0 {
                let from = wide.memory.assumingMemoryBound(to: Int32.self), to = pcm.memory.assumingMemoryBound(to: Int16.self)
                if isExact { for i in 0..<n * channels { to[i] = Int16(from[i] >> 16) } } else { dither.reduce(from, to: to, count: n * channels) }
                try put(n)
            }
        }
        try writer.close()
        guard checksum.matches else { throw ConversionError.damagedSource(seconds: nil) }
        // A stream that ends early without an error is damaged as well.
        if track.format.sampleCount > 0, reader.position != track.format.sampleCount { throw ConversionError.damagedSource(seconds: Double(reader.position) / reader.client.mSampleRate) }

        // Decode what was written and compare every sample.
        let again = try AudioReader(output) { .integers(rate: $0.mSampleRate, channels: $0.mChannelsPerFrame, bits: 16) }
        var read = SHA256()
        while case let n = try again.read(into: pcm), n > 0 {
            if isCancelled() { throw ConversionError.cancelled }
            read.update(bufferPointer: UnsafeRawBufferPointer(start: pcm.memory, count: n * channels * 2))
        }
        guard again.position == frames, read.finalize() == written.finalize() else { throw ConversionError.verificationFailed }

        try MP4Layout.moveIndexToFront(output)
        let size = try fileSize(output)
        return ConvertedAudio(url: output, codec: .appleLossless, size: size, sampleRate: Int(rate), sampleCount: frames, kilobitsPerSecond: bitRate(size, frames, rate),
                              gapless: .init(encoderDelay: 0, padding: 0, sampleCount: frames, mp3PayloadSize: 0))
    }

    /// Whether a file that claims more than 16 bits only ever uses the upper 16, as many "24 bit" releases do.
    /// Those lose nothing, and dither would only add noise. Files that use all bits show it within the first samples.
    private func isPadded(_ source: URL, _ buffer: SampleBuffer, _ isCancelled: () -> Bool) throws -> Bool {
        let reader = try AudioReader(source) { .integers(rate: $0.mSampleRate, channels: $0.mChannelsPerFrame, bits: 32) }
        let samples = buffer.memory.assumingMemoryBound(to: UInt32.self)
        while case let n = try reader.read(into: buffer), n > 0 {
            if isCancelled() { throw ConversionError.cancelled }
            var low: UInt32 = 0
            for i in 0..<n * Int(reader.client.mChannelsPerFrame) { low |= samples[i] & 0xFFFF }
            if low != 0 { return false }
        }
        return true
    }

    // MARK: AAC

    private func encodeAAC(_ track: LibraryTrack, _ source: URL, _ output: URL, _ kilobits: Int, _ isCancelled: @escaping @Sendable () -> Bool) throws -> ConvertedAudio {
        let reader = try AudioReader(source) {
            let rate = Int($0.mSampleRate)
            return .floats(rate: rate <= 48000 ? Double(rate) : rate % 44100 == 0 ? 44100 : 48000, channels: $0.mChannelsPerFrame)
        }
        let writer = try AudioWriter(output, .aac(bitRate: kilobits), client: reader.client), buffer = SampleBuffer(bytes: 1 << 17)
        while case let n = try reader.read(into: buffer), n > 0 {
            if isCancelled() { throw ConversionError.cancelled }
            try writer.write(buffer, frames: n)
        }
        // Decoders may skip damage or end early without an error. The headers of lossy files and a changed sample rate
        // leave the exact length open, so a twentieth of a second may be missing.
        let decoded = Double(reader.position) / reader.client.mSampleRate
        guard reader.position > 0, decoded > track.format.seconds - 0.05 else { throw ConversionError.damagedSource(seconds: decoded) }
        try writer.close()
        try MP4Layout.moveIndexToFront(output)
        guard let table = AudioReader.packetTable(output), Int(table.mNumberValidFrames) == reader.position else { throw ConversionError.verificationFailed }
        let size = try fileSize(output)
        return ConvertedAudio(url: output, codec: .aac, size: size, sampleRate: Int(reader.client.mSampleRate), sampleCount: reader.position,
                              kilobitsPerSecond: bitRate(size, reader.position, reader.client.mSampleRate),
                              gapless: .init(encoderDelay: Int(table.mPrimingFrames), padding: Int(table.mRemainderFrames), sampleCount: Int(table.mNumberValidFrames), mp3PayloadSize: 0))
    }

    // MARK: Files that stay as they are

    private func copy(_ source: URL, _ output: URL, _ isCancelled: @escaping @Sendable () -> Bool) throws {
        guard let input = try? FileHandle(forReadingFrom: source) else { throw ConversionError.unreadable(source.lastPathComponent) }
        defer { try? input.close() }
        guard FileManager.default.createFile(atPath: output.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let out = try FileHandle(forWritingTo: output)
        defer { try? out.close() }
        while true {
            if isCancelled() { throw ConversionError.cancelled }
            let isEnd = try autoreleasepool {
                let part: Data?
                do { part = try input.read(upToCount: 1 << 20) } catch { throw ConversionError.unreadable(source.lastPathComponent) }
                guard let part, !part.isEmpty else { return true }
                try out.write(contentsOf: part)
                return false
            }
            if isEnd { break }
        }
    }

    private func describeMP3(_ url: URL) throws -> ConvertedAudio {
        guard let a = MP3Analysis([UInt8](try Data(contentsOf: url))) else { throw ConversionError.damagedSource(seconds: 0) }
        let g = a.delay.map { ConvertedAudio.Gapless(encoderDelay: $0, padding: a.padding ?? 0, sampleCount: a.sampleCount, mp3PayloadSize: a.payloadSize) }
        return ConvertedAudio(url: url, codec: a.isVariableRate ? .mp3VariableRate : .mp3, size: try fileSize(url), sampleRate: a.sampleRate, sampleCount: a.sampleCount,
                              kilobitsPerSecond: a.kilobitsPerSecond, gapless: g)
    }

    private func describeMP4(_ url: URL, _ format: LibraryFormat) throws -> ConvertedAudio {
        try MP4Layout.moveIndexToFront(url)
        let table = AudioReader.packetTable(url), isLossless = format.codec == .appleLossless
        let frames = table.map { Int($0.mNumberValidFrames) }.flatMap { $0 > 0 ? $0 : nil } ?? format.sampleCount
        var gapless: ConvertedAudio.Gapless?
        if isLossless { gapless = .init(encoderDelay: 0, padding: 0, sampleCount: frames, mp3PayloadSize: 0) }
        // Without a stored delay there's nothing to cut, and a guess would clip music.
        else if let table, table.mPrimingFrames > 0 { gapless = .init(encoderDelay: Int(table.mPrimingFrames), padding: Int(table.mRemainderFrames), sampleCount: frames, mp3PayloadSize: 0) }
        return ConvertedAudio(url: url, codec: isLossless ? .appleLossless : .aac, size: try fileSize(url), sampleRate: format.sampleRate, sampleCount: frames,
                              kilobitsPerSecond: format.kilobitsPerSecond, gapless: gapless)
    }

    private func fileSize(_ url: URL) throws -> Int { try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0 }
    private func bitRate(_ size: Int, _ frames: Int, _ rate: Double) -> Int { frames > 0 ? Int((Double(size) * 8 * rate / Double(frames) / 1000).rounded()) : 0 }
}

/// Compares decoded samples with the MD5 that FLAC files carry of their own audio.
private struct SourceChecksum {
    private let expected: String?
    private let bits: Int
    private var hash = Insecure.MD5()

    init(audioID: String, bits: Int) {
        let p = audioID.split(separator: ":")
        expected = p.count == 2 && p[0] == "flac" ? String(p[1]) : nil
        self.bits = bits
    }

    mutating func update(_ buffer: SampleBuffer, samples: Int) {
        guard expected != nil, samples > 0 else { return }
        if bits == 16 { hash.update(bufferPointer: UnsafeRawBufferPointer(start: buffer.memory, count: samples * 2)); return }
        // Samples sit at the top of 32 bits; FLAC hashes them in as few whole bytes as they need.
        let width = (bits + 7) / 8, shift = Int32(32 - bits), from = buffer.memory.assumingMemoryBound(to: Int32.self)
        let packed = [UInt8](unsafeUninitializedCapacity: samples * width) { out, count in
            var o = 0
            for i in 0..<samples { var v = from[i] >> shift; for _ in 0..<width { out[o] = UInt8(truncatingIfNeeded: v); v >>= 8; o += 1 } }
            count = o
        }
        hash.update(data: packed)
    }

    var matches: Bool { expected == nil || hash.finalize().map { String(format: "%02x", $0) }.joined() == expected }
}

/// Reduces to 16 bit with triangular noise of one step either way, which turns rounding errors into a faint, even hiss.
/// The noise is the same every time, so converting a file twice gives the same result.
struct Dither {
    private var state: UInt64 = 0x9E37_79B9_7F4A_7C15

    /// Two independent values in 0..<65536; their difference is the triangular noise, in 1/65536 of a 16-bit step.
    private mutating func noise() -> Int64 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return Int64(state >> 48) - Int64(state >> 32 & 0xFFFF)
    }
    private static func clamp(_ v: Int64) -> Int16 { Int16(max(-32768, min(32767, v))) }

    mutating func reduce(_ from: UnsafePointer<Int32>, to: UnsafeMutablePointer<Int16>, count: Int) {
        for i in 0..<count { to[i] = Self.clamp((Int64(from[i]) + noise() + 0x8000) >> 16) }
    }
    mutating func reduce(_ from: UnsafePointer<Float>, to: UnsafeMutablePointer<Int16>, count: Int) {
        for i in 0..<count {
            let v = Double(from[i]) * 32768 * 65536
            to[i] = Self.clamp((Int64(max(-3e9, min(3e9, v))) + noise() + 0x8000) >> 16)
        }
    }
}
