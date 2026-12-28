import Foundation
import Library

/// What a library track becomes on the iPod.
public enum ConversionTarget: Sendable, Hashable, Codable {
    /// The file as it is.
    case copy
    /// Apple Lossless with exactly the same samples.
    case lossless
    /// Apple Lossless in 16 bit, at this rate, because the iPod can't play the original.
    case reduced(sampleRate: Int)
    /// AAC at this many kbit/s.
    case aac(kilobitsPerSecond: Int)

    /// The iPod classic's limits.
    public static let maximumSampleRate = 48000, maximumBits = 16

    public init(for format: LibraryFormat, aacBitRate: Int = 256) {
        // Rates that divide evenly keep their family: 96 to 48 kHz, 88.2 to 44.1 kHz.
        let rate = format.sampleRate <= Self.maximumSampleRate ? format.sampleRate : format.sampleRate % 44100 == 0 ? 44100 : 48000
        let fits = (format.bitsPerSample ?? 16) <= Self.maximumBits && rate == format.sampleRate
        switch format.codec {
        case .mp3: self = .copy
        case .aac: self = rate == format.sampleRate ? .copy : .aac(kilobitsPerSecond: aacBitRate)
        case .opus, .vorbis: self = .aac(kilobitsPerSecond: aacBitRate)
        case .flac: self = fits ? .lossless : .reduced(sampleRate: rate)
        case .appleLossless: self = fits ? .copy : .reduced(sampleRate: rate)
        }
    }

    public func fileExtension(for format: LibraryFormat) -> String { self == .copy && format.codec == .mp3 ? "mp3" : "m4a" }

    /// Expected size on the iPod in bytes, for the capacity bar. The real size is known after converting.
    public func estimatedSize(of track: LibraryTrack) -> Int {
        let f = track.format, container = 4096 + f.sampleCount / 4096 * 4
        switch self {
        case .copy: return track.size
        case .lossless: return Int(Double(f.kilobitsPerSecond) * 125 * f.seconds * 1.015) + container
        case .aac(let rate): return Int(Double(rate) * 125 * f.seconds * 1.02) + container
        case .reduced(let rate):
            // The bits below the 16th are mostly noise that no encoder can shrink, so they come off in full.
            let perSample = f.sampleCount > 0 ? Double(f.kilobitsPerSecond) * 1000 / Double(f.sampleRate * f.channels) : 16
            // A stream too small for that is 16-bit audio in a 24-bit coat.
            let extra = Double((f.bitsPerSample ?? 16) - 16), isPadded = perSample < 5 + extra
            let kept = min((isPadded ? perSample : perSample - extra) + 0.3, 16)
            return Int(kept * Double(rate * f.channels) / 8 * f.seconds) + container
        }
    }
}

public enum ConversionError: Error, Equatable, Sendable {
    case unreadable(String)
    /// Decoding stopped or gave something else than what was encoded. `seconds` is the position, if it's known.
    case damagedSource(seconds: Double?)
    case unsupportedChannels(Int)
    /// The finished file didn't decode to what was put in.
    case verificationFailed
    case cancelled
    case audioToolbox(operation: String, status: Int32)
}

/// A file ready for the iPod.
public struct ConvertedAudio: Sendable, Hashable {
    public enum Codec: String, Sendable { case appleLossless, aac, mp3, mp3VariableRate }
    public struct Gapless: Sendable, Hashable { public var encoderDelay: Int, padding: Int, sampleCount: Int, mp3PayloadSize: Int }
    public var url: URL
    public var codec: Codec
    public var size: Int, sampleRate: Int, sampleCount: Int, kilobitsPerSecond: Int
    public var gapless: Gapless?
    public var milliseconds: Int { sampleRate > 0 ? Int((Double(sampleCount) * 1000 / Double(sampleRate)).rounded()) : 0 }
}
