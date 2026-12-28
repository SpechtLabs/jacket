import Foundation
@testable import Convert
@testable import Library
import Testing
import TestSupport

@Suite struct ConvertTests {
    let s = Scratch()
    func track(_ url: URL) throws -> LibraryTrack {
        let p = try LibraryScanner.parse(url, wantsPicture: false)
        return LibraryTrack(path: url.lastPathComponent, size: try Data(contentsOf: url).count, modified: 0, format: p.format, tags: p.tags, cover: nil, audioID: p.audioID)
    }
    func convert(_ url: URL, _ name: String = "out.m4a") throws -> ConvertedAudio {
        let t = try track(url)
        return try Converter().convert(t, at: url, to: s.url.appending(path: name), target: ConversionTarget(for: t.format))
    }

    @Test(arguments: [(44100, 2), (48000, 2), (44100, 1), (22050, 2)]) func sixteenBitFLACIsBitExact(rate: Int, channels: Int) throws {
        let url = s.url.appending(path: "a.flac"), pcm = Synth.pcm(seconds: 1.234, rate: rate, channels: channels)
        Synth.flac(pcm, rate: rate, channels: channels, to: url)
        let out = try convert(url), read = Synth.decode(out.url)
        #expect((read.samples == pcm.map { $0 << 16 }) as Bool)
        #expect(read.rate == rate); #expect(read.channels == channels)
        #expect(out.codec == .appleLossless); #expect(out.sampleCount == pcm.count / channels); #expect(out.milliseconds == 1234)
        let layout = Synth.atoms(out.url)
        #expect(layout.first == "ftyp"); #expect(layout.firstIndex(of: "moov")! < layout.firstIndex(of: "mdat")!)
        #expect(try LibraryScanner.parse(out.url, wantsPicture: false).format.bitsPerSample == 16)
    }

    @Test func twentyFourBitIsDitheredToSixteen() throws {
        // A constant level of a quarter step vanishes when cut off, but survives in the average when dithered.
        let url = s.url.appending(path: "a.flac"), level = [Int32](repeating: 256 * 100 + 64, count: 2 * 44100)
        Synth.flac(level, bits: 24, to: url)
        let out = try convert(url), read = Synth.decode(out.url).samples.map { Double($0 >> 16) }
        let mean = read.reduce(0, +) / Double(read.count), variance = read.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(read.count)
        #expect(abs(mean - 100.25) < 0.02); #expect(Set(read).isSubset(of: [98, 99, 100, 101, 102]))
        // Triangular dither adds noise of a quarter step squared on top of rounding's, whatever the signal.
        #expect(abs(variance - 0.25) < 0.02)
        #expect(read.count == level.count)
        let again = try convert(url, "again.m4a")
        #expect((Synth.decode(again.url).samples.map { Double($0 >> 16) } == read) as Bool)
    }

    @Test func paddedSixteenBitStaysExact() throws {
        let url = s.url.appending(path: "a.flac"), pcm = Synth.pcm(seconds: 1)
        Synth.flac(pcm.map { $0 << 8 }, bits: 24, to: url)
        #expect((Synth.decode(try convert(url).url).samples == pcm.map { $0 << 16 }) as Bool)
    }

    @Test func loudSamplesDontWrapAround() throws {
        let url = s.url.appending(path: "a.flac")
        Synth.flac([Int32](repeating: 8_388_607, count: 20000) + [Int32](repeating: -8_388_608, count: 20000), bits: 24, to: url)
        let read = Synth.decode(try convert(url).url).samples.map { $0 >> 16 }
        #expect(read.prefix(20000).allSatisfy { $0 >= 32766 }); #expect(read.suffix(20000).allSatisfy { $0 <= -32767 })
    }

    @Test(arguments: [(96000, 48000), (88200, 44100), (192000, 48000)]) func highRatesComeDown(from: Int, to: Int) throws {
        let url = s.url.appending(path: "a.flac"), n = from
        // One second of 1 kHz with a click-free start, so that a shift in time would show.
        let pcm = (0..<n).flatMap { i -> [Int32] in let v = Int32(0.5 * 8_388_607 * sin(2 * .pi * 1000 * Double(i) / Double(from))); return [v, v] }
        Synth.flac(pcm, rate: from, bits: 24, to: url)
        let out = try convert(url), read = Synth.decode(out.url)
        #expect(read.rate == to); #expect(out.sampleCount == to); #expect(read.samples.count == 2 * to)
        var worst = 0.0
        for i in 1000..<(to - 1000) { worst = max(worst, abs(Double(read.samples[2 * i]) / Double(Int32.max) - 0.5 * sin(2 * .pi * 1000 * Double(i) / Double(to)))) }
        #expect(worst < 0.0002)
    }

    @Test func twentyFourBitAppleLosslessIsReducedAndSixteenIsCopied() throws {
        let url = s.url.appending(path: "a.m4a"), pcm = Synth.pcm(seconds: 0.5)
        Synth.alac(Synth.pcm(seconds: 0.5, bits: 24), bits: 24, to: url)
        #expect(try convert(url).codec == .appleLossless)
        #expect(try LibraryScanner.parse(s.url.appending(path: "out.m4a"), wantsPicture: false).format.bitsPerSample == 16)
        Synth.alac(pcm, to: url)
        let original = try Data(contentsOf: url)
        #expect(try convert(url).size == original.count)
        #expect(try Data(contentsOf: s.url.appending(path: "out.m4a")) == original)
        // With the index at the end only the order changes.
        Synth.moveIndexToEnd(url)
        #expect(Synth.atoms(url).last == "moov")
        let moved = try convert(url)
        #expect(Synth.atoms(moved.url).firstIndex(of: "moov")! < Synth.atoms(moved.url).firstIndex(of: "mdat")!); #expect((Synth.decode(moved.url).samples == pcm.map { $0 << 16 }) as Bool)
    }

    @Test func opusBecomesAAC() throws {
        let url = s.url.appending(path: "a.opus"), pcm = Synth.pcm(seconds: 30, rate: 48000)
        Synth.opus(pcm, to: url)
        let out = try convert(url)
        #expect(out.codec == .aac); #expect(out.sampleRate == 48000); #expect(out.sampleCount == 1_440_000)
        #expect((230...290).contains(out.kilobitsPerSecond), "\(out.kilobitsPerSecond)")
        let g = try #require(out.gapless)
        #expect(g.encoderDelay == 2112); #expect(g.sampleCount == 1_440_000); #expect((g.encoderDelay + g.padding + g.sampleCount) % 1024 == 0)
        // Same length, and in step with the original: AAC and Opus both shift the audio unless their delay is cut off.
        let a = Synth.decode(url).samples, b = Synth.decode(out.url).samples
        #expect(a.count == b.count)
        func distance(_ x: ArraySlice<Int32>, _ y: ArraySlice<Int32>) -> Double { zip(x, y).reduce(0) { $0 + abs(Double($1.0) - Double($1.1)) } }
        let base = distance(a[96000..<120000], b[96000..<120000])
        for shift in [-960, -312, -4, 4, 312, 2112] { #expect(base < distance(a[96000..<120000], b[(96000 + shift * 2)..<(120000 + shift * 2)])) }
        #expect(Synth.atoms(out.url).firstIndex(of: "moov")! < Synth.atoms(out.url).firstIndex(of: "mdat")!)
    }

    @Test func mp3KeepsItsBytesAndTellsItsGaps() throws {
        let url = s.url.appending(path: "a.mp3"), tag = Synth.id3([("TIT2", "x")])
        Synth.mp3(frames: 100, variable: true, gapless: (576, 1000), id3: tag, tail: Array("TAG".utf8) + [UInt8](repeating: 0, count: 125), to: url)
        let out = try convert(url, "out.mp3")
        #expect(try Data(contentsOf: out.url) == Data(contentsOf: url))
        #expect(out.codec == .mp3VariableRate)
        // Frames 0, 3, 6... are 522 bytes, the others and the information frame 417.
        let upTo = 417 + (0..<92).reduce(0) { $0 + ($1 % 3 == 0 ? 522 : 417) }
        #expect(out.gapless == .init(encoderDelay: 576, padding: 1000, sampleCount: 115_200 - 1576, mp3PayloadSize: upTo))
        Synth.mp3(frames: 40, to: url)
        let plain = try convert(url, "out.mp3")
        #expect(plain.gapless == nil); #expect(plain.codec == .mp3); #expect(plain.sampleCount == 46080); #expect(plain.kilobitsPerSecond == 128)
    }

    @Test func aacKeepsItsGaps() throws {
        let url = s.url.appending(path: "a.m4a")
        Synth.aac(Synth.pcm(seconds: 1), to: url)
        let g = try #require(try convert(url).gapless)
        #expect(g.sampleCount == 44100); #expect(g.encoderDelay == 2112)
    }

    @Test func damageIsNoticed() throws {
        let url = s.url.appending(path: "a.flac")
        Synth.flac(Synth.pcm(seconds: 3), to: url)
        let good = try Data(contentsOf: url)
        var bad = good
        for i in good.count / 2..<good.count / 2 + 400 { bad[i] ^= 0x5A }
        try bad.write(to: url)
        #expect { try convert(url) } throws: { if case ConversionError.damagedSource = $0 { true } else { false } }
        try good.prefix(good.count * 2 / 3).write(to: url)
        #expect { try convert(url) } throws: { if case ConversionError.damagedSource = $0 { true } else { false } }
        #expect(!FileManager.default.fileExists(atPath: s.url.appending(path: "out.m4a").path))
        // Tags claim another checksum than the audio has.
        try good.write(to: url)
        var t = try track(url)
        t.audioID = "flac:" + String(repeating: "0", count: 32)
        #expect(throws: ConversionError.damagedSource(seconds: nil)) { try Converter().convert(t, at: url, to: s.url.appending(path: "o.m4a"), target: .lossless) }
    }

    /// Decoders may end early without an error, so a song that comes out too short has to be noticed on the way to AAC too.
    @Test func damageIsNoticedWhenEncodingAAC() throws {
        func isDamaged(_ url: URL) -> Bool {
            do { _ = try Converter().convert(track(url), at: url, to: s.url.appending(path: "o.m4a"), target: .aac(kilobitsPerSecond: 256)); return false } catch ConversionError.damagedSource { return true } catch { return false }
        }
        let url = s.url.appending(path: "a.flac")
        for rate in [44100, 96000] {
            Synth.flac(Synth.pcm(seconds: 3, rate: rate), rate: rate, to: url)
            #expect(!isDamaged(url))
            let good = try Data(contentsOf: url)
            try good.prefix(good.count / 2).write(to: url)
            #expect(isDamaged(url), "cut in half at \(rate)")
            var bad = good
            for i in good.count / 2..<good.count / 2 + 400 { bad[i] ^= 0x5A }
            try bad.write(to: url)
            #expect(isDamaged(url), "damaged at \(rate)")
        }
        #expect(!FileManager.default.fileExists(atPath: s.url.appending(path: "o.m4a").path))
    }

    /// From macOS 27 on, a short file with a bad start already fails before the first sample is read.
    @Test func damageInAShortFileIsDamageToo() throws {
        let url = s.url.appending(path: "a.flac")
        Synth.flac(Synth.pcm(seconds: 0.2), to: url)
        let good = try Data(contentsOf: url)
        for place in [0.1, 0.25, 0.5, 0.75, 0.9] {
            var bad = good
            let from = Int(Double(good.count) * place)
            for i in from..<min(good.count, from + 200) { bad[i] ^= 0x55 }
            try bad.write(to: url)
            #expect("damaged at \(place)") { try convert(url) } throws: { if case ConversionError.damagedSource = $0 { true } else { false } }
        }
    }

    @Test func canBeStopped() throws {
        let url = s.url.appending(path: "a.flac")
        Synth.flac(Synth.pcm(seconds: 1), to: url)
        #expect(throws: ConversionError.cancelled) { try Converter().convert(track(url), at: url, to: s.url.appending(path: "o.m4a"), target: .lossless, isCancelled: { true }) }
    }

    @Test func choosesTargets() {
        func target(_ c: LibraryCodec, _ rate: Int, _ bits: Int?) -> ConversionTarget { ConversionTarget(for: LibraryFormat(codec: c, sampleRate: rate, channels: 2, bitsPerSample: bits, sampleCount: 1, kilobitsPerSecond: 1)) }
        #expect(target(.flac, 44100, 16) == .lossless); #expect(target(.flac, 44100, 24) == .reduced(sampleRate: 44100)); #expect(target(.flac, 96000, 16) == .reduced(sampleRate: 48000))
        #expect(target(.flac, 176_400, 24) == .reduced(sampleRate: 44100)); #expect(target(.appleLossless, 48000, 16) == .copy); #expect(target(.appleLossless, 48000, 24) == .reduced(sampleRate: 48000))
        #expect(target(.mp3, 44100, nil) == .copy); #expect(target(.aac, 44100, nil) == .copy); #expect(target(.opus, 48000, nil) == .aac(kilobitsPerSecond: 256)); #expect(target(.vorbis, 44100, nil) == .aac(kilobitsPerSecond: 256))
    }
}
