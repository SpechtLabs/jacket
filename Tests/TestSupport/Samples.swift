import CoreGraphics
import Foundation
import ImageIO
import PodDB
import UniformTypeIdentifiers

public enum Sample {
    public static let guid = FireWireGUID("000A27001A2B3C4D")!
    public static let utc = TimeZone(secondsFromGMT: 0)!
    public static let now = Date(timeIntervalSince1970: 1_700_000_000)

    /// A made-up track with something in every field.
    public static func track(_ n: Int, artist: String = "The Testers", album: String = "Bench") -> Track {
        var t = Track(id: 0, persistentID: 0x1000 + UInt64(n))
        var g = TrackTags(title: "Song \(n)", artist: artist, album: album)
        g.albumArtist = artist; g.genre = "Noise"; g.composer = "Nobody"; g.comment = "c\(n)"; g.trackNumber = n; g.trackTotal = 99
        g.discNumber = 1; g.discTotal = 2; g.year = 1999
        t.tags = g
        t.setAudio(AudioProperties(codec: n % 2 == 0 ? .mp3 : .appleLossless, fileSize: 1000 + n, milliseconds: 2000 + n, kilobitsPerSecond: 192, sampleRate: 44100,
                                   gapless: n % 2 == 0 ? GaplessInfo(encoderDelay: 576, padding: 1000, sampleCount: 88200, mp3PayloadSize: 48000) : nil))
        t.path = "iPod_Control/Music/F\(n % 50 < 10 ? "0" : "")\(n % 50)/T\(n).\(n % 2 == 0 ? "mp3" : "m4a")"
        t.dateAdded = PodTime(now, timeZone: utc)
        return t
    }

    public static func database(_ count: Int) -> MusicDatabase {
        var r = Seeded(7)
        var db = MusicDatabase(named: "Test iPod", timeZone: utc, now: now, random: { r.next() | 1 })
        db.add((1...max(count, 1)).prefix(count).map { track($0, artist: ["The Testers", "Ärger", "99 Problems"][$0 % 3], album: "Album \($0 / 10)") })
        return db
    }

    /// A PNG in one colour, with a second colour in its lower half if given.
    public static func png(width: Int, height: Int, red: Double, green: Double, blue: Double) -> Data {
        let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let out = NSMutableData()
        let d = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, c.makeImage()!, nil)
        CGImageDestinationFinalize(d)
        return out as Data
    }
}
