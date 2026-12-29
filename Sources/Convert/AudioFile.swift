import AudioToolbox
import Foundation

func check(_ status: OSStatus, _ operation: String) throws {
    guard status == noErr else { throw ConversionError.audioToolbox(operation: operation, status: status) }
}

extension AudioStreamBasicDescription {
    static func integers(rate: Double, channels: UInt32, bits: UInt32) -> Self {
        .init(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
              mBytesPerPacket: channels * bits / 8, mFramesPerPacket: 1, mBytesPerFrame: channels * bits / 8, mChannelsPerFrame: channels, mBitsPerChannel: bits, mReserved: 0)
    }
    static func floats(rate: Double, channels: UInt32) -> Self {
        .init(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
              mBytesPerPacket: channels * 4, mFramesPerPacket: 1, mBytesPerFrame: channels * 4, mChannelsPerFrame: channels, mBitsPerChannel: 32, mReserved: 0)
    }
}

/// A block of interleaved samples in memory.
final class SampleBuffer {
    let memory: UnsafeMutableRawPointer
    let bytes: Int
    init(bytes: Int) { self.bytes = bytes; memory = .allocate(byteCount: bytes, alignment: 16) }
    deinit { memory.deallocate() }
    func list(channels: UInt32, bytes: Int) -> AudioBufferList {
        AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: channels, mDataByteSize: UInt32(bytes), mData: memory))
    }
}

/// Decodes any file AudioToolbox knows, including FLAC and Opus in Ogg.
final class AudioReader {
    let format: AudioStreamBasicDescription
    private(set) var client: AudioStreamBasicDescription
    private(set) var position = 0
    private let file: ExtAudioFileRef

    /// `client` turns the file's own format into the one to deliver.
    init(_ url: URL, client make: (AudioStreamBasicDescription) -> AudioStreamBasicDescription) throws {
        var ref: ExtAudioFileRef?
        guard ExtAudioFileOpenURL(url as CFURL, &ref) == noErr, let ref else { throw ConversionError.unreadable(url.lastPathComponent) }
        file = ref
        var f = AudioStreamBasicDescription(), size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = ExtAudioFileGetProperty(ref, kExtAudioFileProperty_FileDataFormat, &size, &f)
        format = f
        client = make(f)
        do {
            try check(status, "read format")
            guard f.mChannelsPerFrame <= 2 else { throw ConversionError.unsupportedChannels(Int(f.mChannelsPerFrame)) }
            let set = ExtAudioFileSetProperty(ref, kExtAudioFileProperty_ClientDataFormat, size, &client)
            // From macOS 27 on this already decodes the first packets, and says "wrong parameter" if they're damaged.
            // The parameter itself is plain PCM in the file's own channels, which every decoder delivers.
            if set == kAudio_ParamError, f.mChannelsPerFrame > 0, f.mSampleRate > 0 { throw ConversionError.damagedSource(seconds: nil) }
            try check(set, "set decoding format")
        } catch { ExtAudioFileDispose(ref); throw error }
    }
    deinit { ExtAudioFileDispose(file) }

    /// Frames put into the buffer; 0 at the end.
    func read(into buffer: SampleBuffer) throws -> Int {
        var frames = UInt32(buffer.bytes) / client.mBytesPerFrame
        var list = buffer.list(channels: client.mChannelsPerFrame, bytes: Int(frames * client.mBytesPerFrame))
        guard ExtAudioFileRead(file, &frames, &list) == noErr else { throw ConversionError.damagedSource(seconds: Double(position) / client.mSampleRate) }
        position += Int(frames)
        return Int(frames)
    }

    /// Encoder delay, padding and real length as stored in the file.
    static func packetTable(_ url: URL) -> AudioFilePacketTableInfo? {
        var id: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &id) == noErr, let id else { return nil }
        defer { AudioFileClose(id) }
        var info = AudioFilePacketTableInfo(), size = UInt32(MemoryLayout<AudioFilePacketTableInfo>.size)
        return AudioFileGetProperty(id, kAudioFilePropertyPacketTableInfo, &size, &info) == noErr ? info : nil
    }
}

/// Encodes into an MPEG-4 file with the system's encoders.
final class AudioWriter {
    enum Encoding { case appleLossless16, aac(bitRate: Int) }
    private var file: ExtAudioFileRef?
    private let client: AudioStreamBasicDescription

    init(_ url: URL, _ encoding: Encoding, client: AudioStreamBasicDescription) throws {
        self.client = client
        var out = AudioStreamBasicDescription()
        out.mSampleRate = client.mSampleRate
        out.mChannelsPerFrame = client.mChannelsPerFrame
        switch encoding {
        case .appleLossless16: out.mFormatID = kAudioFormatAppleLossless; out.mFormatFlags = kAppleLosslessFormatFlag_16BitSourceData; out.mFramesPerPacket = 4096
        case .aac: out.mFormatID = kAudioFormatMPEG4AAC; out.mFramesPerPacket = 1024
        }
        var ref: ExtAudioFileRef?
        try check(ExtAudioFileCreateWithURL(url as CFURL, kAudioFileM4AType, &out, nil, AudioFileFlags.eraseFile.rawValue, &ref), "create file")
        file = ref
        var c = client
        try check(ExtAudioFileSetProperty(ref!, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout.size(ofValue: c)), &c), "set encoding format")
        if case .aac(let rate) = encoding { try setBitRate(rate) }
    }

    private func setBitRate(_ wanted: Int) throws {
        var converter: AudioConverterRef?, size = UInt32(MemoryLayout<AudioConverterRef?>.size)
        try check(ExtAudioFileGetProperty(file!, kExtAudioFileProperty_AudioConverter, &size, &converter), "find encoder")
        guard let converter else { return }
        func set(_ property: UInt32, _ value: UInt32, _ name: String) throws {
            var v = value
            try check(AudioConverterSetProperty(converter, property, 4, &v), name)
        }
        try set(kAudioCodecPropertyBitRateControlMode, kAudioCodecBitRateControlMode_VariableConstrained, "set variable rate")
        try set(kAudioConverterCodecQuality, UInt32(kAudioConverterQuality_Max), "set quality")
        // Mono and low sample rates have a lower ceiling.
        var bytes: UInt32 = 0
        var rate = UInt32(wanted * 1000)
        if AudioConverterGetPropertyInfo(converter, kAudioConverterApplicableEncodeBitRates, &bytes, nil) == noErr, bytes > 0 {
            var ranges = [AudioValueRange](repeating: AudioValueRange(), count: Int(bytes) / MemoryLayout<AudioValueRange>.size)
            if AudioConverterGetProperty(converter, kAudioConverterApplicableEncodeBitRates, &bytes, &ranges) == noErr, let top = ranges.map(\.mMaximum).max(), top > 0 { rate = min(rate, UInt32(top)) }
        }
        try set(kAudioConverterEncodeBitRate, rate, "set bit rate")
        // Makes the file take over the changed encoder settings.
        var none = 0 // a null CFArray
        try check(ExtAudioFileSetProperty(file!, kExtAudioFileProperty_ConverterConfig, UInt32(MemoryLayout<Int>.size), &none), "apply encoder settings")
    }

    func write(_ buffer: SampleBuffer, frames: Int) throws {
        guard frames > 0 else { return }
        var list = buffer.list(channels: client.mChannelsPerFrame, bytes: frames * Int(client.mBytesPerFrame))
        try check(ExtAudioFileWrite(file!, UInt32(frames), &list), "encode")
    }

    /// Finishes the file. Errors here mean the index wasn't written.
    func close() throws {
        guard let f = file else { return }
        file = nil
        try check(ExtAudioFileDispose(f), "finish file")
    }
    deinit { if let file { ExtAudioFileDispose(file) } }
}

/// Changes the sample rate with the best filter AudioToolbox has.
final class Resampler {
    private let converter: AudioConverterRef
    private let input: AudioStreamBasicDescription
    let output: AudioStreamBasicDescription
    private let source: SampleBuffer
    private let pull: (SampleBuffer) throws -> Int
    private var failure: (any Error)?
    private var ended = false

    init(from input: AudioStreamBasicDescription, toRate rate: Double, pull: @escaping (SampleBuffer) throws -> Int) throws {
        var a = input, b = AudioStreamBasicDescription.floats(rate: rate, channels: input.mChannelsPerFrame), ref: AudioConverterRef?
        try check(AudioConverterNew(&a, &b, &ref), "create resampler")
        converter = ref!
        self.input = input
        output = b
        self.pull = pull
        source = SampleBuffer(bytes: 1 << 16)
        var complexity = kAudioConverterSampleRateConverterComplexity_Mastering, quality = UInt32(kAudioConverterQuality_Max)
        try check(AudioConverterSetProperty(converter, kAudioConverterSampleRateConverterComplexity, 4, &complexity), "set resampler")
        try check(AudioConverterSetProperty(converter, kAudioConverterSampleRateConverterQuality, 4, &quality), "set resampler quality")
    }
    deinit { AudioConverterDispose(converter) }

    func read(into buffer: SampleBuffer) throws -> Int {
        var frames = UInt32(buffer.bytes) / output.mBytesPerFrame
        var list = buffer.list(channels: output.mChannelsPerFrame, bytes: Int(frames * output.mBytesPerFrame))
        let status = AudioConverterFillComplexBuffer(converter, { _, packets, data, _, context in
            let me = Unmanaged<Resampler>.fromOpaque(context!).takeUnretainedValue()
            var n = 0
            if !me.ended { do { n = try me.pull(me.source) } catch { me.failure = error } }
            if n == 0 { me.ended = true }
            packets.pointee = UInt32(n)
            data.pointee.mBuffers.mData = me.source.memory
            data.pointee.mBuffers.mDataByteSize = UInt32(n) * me.input.mBytesPerFrame
            data.pointee.mBuffers.mNumberChannels = me.input.mChannelsPerFrame
            return noErr
        }, Unmanaged.passUnretained(self).toOpaque(), &frames, &list, nil)
        if let failure { throw failure }
        try check(status, "resample")
        return Int(frames)
    }
}
