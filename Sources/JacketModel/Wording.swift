import Convert
import Foundation
import Library
import PodDevice
import PodSync

/// Every sentence that depends on data.
public enum Wording {
    /// English words with the person's own number and time formats.
    public static let locale = Locale(identifier: "en_" + (Locale.current.region?.identifier ?? "US"))

    public static func count(_ n: Int, _ one: String, _ many: String? = nil) -> String {
        "\(n.formatted(.number.locale(locale))) \(n == 1 ? one : many ?? one + "s")"
    }

    /// "58.3 GB", "412 MB", "0 MB".
    public static func size(_ bytes: some BinaryInteger) -> String {
        let b = Double(bytes)
        if b >= 999_500_000 { return (b / 1e9).formatted(.number.precision(.fractionLength(1)).locale(locale)) + " GB" }
        return max(b / 1e6, b > 0 ? 1 : 0).formatted(.number.precision(.fractionLength(0)).locale(locale)) + " MB"
    }
    public static func capacity(_ bytes: Int64) -> String { bytes >= 20_000_000_000 ? (Double(bytes) / 1e9).formatted(.number.precision(.fractionLength(0)).locale(locale)) + " GB" : size(bytes) }

    public static func codec(_ c: LibraryCodec) -> String {
        switch c { case .flac: "FLAC"; case .mp3: "MP3"; case .opus: "Opus"; case .vorbis: "Vorbis"; case .aac: "AAC"; case .appleLossless: "Apple Lossless" }
    }

    public static func atHome(_ f: LibraryFormat) -> String { f.bitsPerSample.map { "\(codec(f.codec)), \($0) bit" } ?? codec(f.codec) }

    public static func onPod(_ t: ConversionTarget, _ f: LibraryFormat) -> String {
        switch t {
        case .copy: "\(codec(f.codec)), as it is"
        case .lossless: "Apple Lossless"
        case .reduced(let rate): "Apple Lossless, 16 bit" + (rate == f.sampleRate ? "" : ", \(kilohertz(rate))")
        case .aac(let rate): "AAC, \(rate) kbit/s"
        }
    }
    static func kilohertz(_ rate: Int) -> String { (Double(rate) / 1000).formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + " kHz" }
    public static let reducedHelp = "The iPod classic can't play files above 16 bit or 48 kHz, so jacket makes a copy that fits. The original isn't touched."

    /// One value if all are the same, otherwise the most common with "and others".
    static func summary(_ values: [String]) -> String {
        let counts = Dictionary(values.map { ($0, 1) }, uniquingKeysWith: +)
        guard let top = counts.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) else { return "" }
        return counts.count == 1 ? top.key : top.key + " and others"
    }

    // MARK: Changes

    public static func reason(_ r: ChangeReason, count n: Int) -> String {
        switch r {
        case .ticked: "You ticked it."
        case .unticked: "You unticked it."
        case .newInLibrary: "New in the library."
        case .noLongerInLibrary: "No longer in the library."
        case .betterCopy(let a, let b): "\(isBetter(a, b) ? "Better" : "Another") copy in the library: \(codec(a)) became \(codec(b))."
        case .audioChanged: "The audio changed in the library."
        case .smallerEdition(let of): "Smaller edition. Everything on it is on \(of), which stays."
        case .tagsChanged: "\(count(n, "track")) with new tags in the library."
        case .coverChanged: "Cover changed in the library."
        case .tagsAndCoverChanged: "Tags and cover changed in the library."
        case .startingFresh: "Music jacket didn't put there. You chose to start fresh."
        }
    }
    private static func isBetter(_ a: LibraryCodec, _ b: LibraryCodec) -> Bool {
        func rank(_ c: LibraryCodec) -> Int { switch c { case .flac, .appleLossless: 2; case .opus, .aac, .vorbis: 1; case .mp3: 0 } }
        return rank(b) > rank(a)
    }

    /// "11 tracks become Apple Lossless. 12 MP3s copied as they are."
    static func conversions(_ list: [(ConversionTarget, LibraryFormat)]) -> String {
        var counts: [String: Int] = [:], order: [String] = []
        for (t, f) in list {
            let key = t == .copy ? "=" + codec(f.codec) : onPod(t, f)
            if counts[key] == nil { order.append(key) }
            counts[key, default: 0] += 1
        }
        return order.map { k in
            let n = counts[k]!
            if k.hasPrefix("=") { return "\(count(n, String(k.dropFirst()) + (k == "=MP3" ? "" : " file"))) copied as \(n == 1 ? "it is" : "they are")." }
            return "\(count(n, "track")) \(n == 1 ? "becomes" : "become") \(k)."
        }.joined(separator: " ")
    }

    public static func failure(_ f: ChangeFailure, file: String) -> String {
        switch f {
        case .sourceUnreadable: "\(file) couldn't be read from the library."
        case .sourceDamaged(let at): "\(file) has a fault\(at.map { " at \(clock($0))" } ?? "")."
        case .sourceChanged: "\(file) changed in the library in the meantime."
        case .notSupported(let why): "\(file) can't be converted (\(why))."
        }
    }

    // MARK: Times

    public static func clock(_ seconds: Double) -> String {
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
    public static func duration(_ seconds: Double) -> String {
        let m = Int((seconds / 60).rounded())
        if m < 1 { return "less than a minute" }
        if m < 90 { return count(m, "minute") }
        let h = (seconds / 3600 * 2).rounded() / 2
        return "\(h.formatted(.number.precision(.fractionLength(0...1)).locale(locale))) hours"
    }
    public static func time(_ d: Date) -> String { d.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale)) }

    /// "today at 21:19", "3 days ago", "on 12 March 2026".
    public static func day(_ d: Date, now: Date = .now, withTime: Bool = false) -> String {
        let calendar = Calendar.current, days = calendar.dateComponents([.day], from: calendar.startOfDay(for: d), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return "today at \(time(d))"
        case 1: return withTime ? "yesterday at \(time(d))" : "yesterday"
        case 2...30: return "\(days) days ago"
        default: return "on " + d.formatted(Date.FormatStyle(locale: locale).day().month(.wide).year())
        }
    }

    // MARK: Problems

    static func gate(_ e: any Error) -> String {
        switch e {
        case GateError.noGUID: "Its serial number can't be read, and without it the iPod wouldn't accept new music."
        case GateError.unsupportedModel, GateError.unsupportedSignature: "Only the iPod classic is supported."
        case GateError.readOnlyVolume: "Its disk can only be read. It may be formatted for a system this Mac can't write to, or need repair in Disk Utility."
        case GateError.signatureMismatch: "The signature of its music database doesn't belong to this iPod, so jacket can't be sure its own would be accepted."
        case GateError.notReproducible(let at): "Its music database holds something jacket doesn't know (at byte \(at)) and might damage."
        case GateError.notEmpty: "There is music on it already."
        case GateError.changedSinceCheck: "It changed since jacket looked at it. Unplug it, plug it in and try again."
        case BackupError.copyDiffers, BackupError.damaged: "Its music database couldn't be backed up without errors, so nothing was changed."
        default: "\(e)"
        }
    }

    static func sync(_ e: any Error) -> String {
        switch e {
        case SyncError.alreadyRunning: "Another sync with this iPod is running."
        case SyncError.planOutdated, GateError.changedSinceCheck: "The iPod changed since jacket looked at it. The list below is up to date now; sync again."
        case SyncError.databaseChangedByOthers: "Another app, probably Finder or Music, changed the iPod's music database. jacket stopped without overwriting it."
        case SyncError.tooMuchSelected(let n): "The selection is \(size(n)) too large."
        case SyncError.internalCheckFailed(let what): "The new \(what) didn't pass jacket's own check, so it wasn't put on the iPod. Nothing was harmed."
        case SyncError.podFailed(let why): "\(why). Everything up to the last save is on the iPod and plays."
        default: gate(e)
        }
    }
}
