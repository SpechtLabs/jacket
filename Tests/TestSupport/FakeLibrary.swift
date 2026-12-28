import Foundation

/// A small music library in the usual layout: two albums, a single, every format.
public enum FakeLibrary {
    public static let red = Sample.png(width: 60, height: 60, red: 1, green: 0, blue: 0)
    public static let blue = Sample.png(width: 60, height: 60, red: 0, green: 0, blue: 1)

    static func tags(_ title: String, _ artist: String, _ album: String, _ number: Int) -> [(String, String)] {
        [("TITLE", title), ("ARTIST", artist), ("ALBUM", album), ("ALBUMARTIST", artist), ("TRACKNUMBER", "\(number)"), ("DATE", "2001")]
    }

    public static func make(at root: URL) throws {
        let files = FileManager.default, a = root.appending(path: "Ünits/First (2001)"), b = root.appending(path: "Ünits/Second (2002)"), s = root.appending(path: "Solo/Singles")
        for d in [a, b, s] { try files.createDirectory(at: d, withIntermediateDirectories: true) }
        for n in 1...3 { Synth.flac(Synth.pcm(seconds: 0.2, seed: UInt64(n)), tags: tags("First \(n)", "Ünits", "First", n), to: a.appending(path: "0\(n) - First \(n).flac")) }
        try red.write(to: a.appending(path: "cover.jpg"))
        for n in 1...4 { Synth.flac(Synth.pcm(seconds: 0.2, bits: 24, seed: UInt64(10 + n)), bits: 24, tags: tags("Second \(n)", "Ünits", "Second", n), to: b.appending(path: "0\(n) - Second \(n).flac")) }
        try blue.write(to: b.appending(path: "cover.jpg"))
        Synth.mp3(frames: 30, gapless: (576, 1000), id3: Synth.id3([("TIT2", "Loose"), ("TPE1", "Solo")], picture: red), to: s.appending(path: "Loose.mp3"))
        Synth.opus(Synth.pcm(seconds: 0.5, rate: 48000, seed: 30), tags: tags("Opus One", "Solo", "Opus", 1), to: s.appending(path: "Opus One.opus"))
    }

    /// A week later: a track gone, one with new tags, one album with another cover, the MP3 as FLAC, and a new album.
    public static func change(at root: URL) throws {
        let files = FileManager.default, a = root.appending(path: "Ünits/First (2001)"), b = root.appending(path: "Ünits/Second (2002)"), s = root.appending(path: "Solo/Singles"), c = root.appending(path: "New/Third (2003)")
        try files.removeItem(at: a.appending(path: "02 - First 2.flac"))
        Synth.flac(Synth.pcm(seconds: 0.2, seed: 3), tags: tags("First 3 (new name)", "Ünits", "First", 3), to: a.appending(path: "03 - First 3.flac"))
        try Sample.png(width: 60, height: 60, red: 0, green: 1, blue: 0).write(to: b.appending(path: "cover.jpg"))
        try files.removeItem(at: s.appending(path: "Loose.mp3"))
        Synth.flac(Synth.pcm(seconds: 0.4, seed: 40), tags: tags("Loose", "Solo", "Loose", 1), picture: red, to: s.appending(path: "Loose.flac"))
        try files.createDirectory(at: c, withIntermediateDirectories: true)
        for n in 1...3 { Synth.flac(Synth.pcm(seconds: 0.2, seed: UInt64(50 + n)), tags: tags("Third \(n)", "New", "Third", n), to: c.appending(path: "0\(n) - Third \(n).flac")) }
        try Sample.png(width: 60, height: 60, red: 1, green: 1, blue: 0).write(to: c.appending(path: "cover.jpg"))
    }
}
