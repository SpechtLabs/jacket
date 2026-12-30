import Convert
import Foundation
import Library
import Navidrome
import PodDB
import PodDevice
import PodSync

/// Every sentence that depends on data.
public enum Wording {
    /// English words with the person's own number and time formats.
    public static let locale = Locale(identifier: "en_" + (Locale.current.region?.identifier ?? "US"))

    public static func count(_ n: Int, _ one: String, _ many: String? = nil) -> String {
        "\(n.formatted(.number.locale(locale))) \(n == 1 ? one : many ?? one + "s")"
    }

    static let staysHome = "Stays home"

    /// "12 plays and 2 ratings".
    public static func plays(_ n: PlayCountSummary) -> String { [n.plays > 0 ? count(n.plays, "play") : nil, n.ratings > 0 ? count(n.ratings, "rating") : nil].compactMap { $0 }.joined(separator: " and ") }

    /// "music.example.org", "nas:4533/music".
    public static func place(_ address: URL) -> String { (address.host() ?? "") + (address.port.map { ":\($0)" } ?? "") + address.path() }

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
    public static let reducedHelp = "The iPod can't play files above 16 bit or 48 kHz, so jacket makes a copy that fits. The original isn't touched."

    /// The format on the iPod without bit rates.
    static func onPodBriefly(_ t: ConversionTarget, _ f: LibraryFormat) -> String {
        switch t { case .copy: codec(f.codec); case .lossless, .reduced: "Apple Lossless"; case .aac: "AAC" }
    }

    /// One value if all are the same, otherwise "Mixed" with "38 FLAC, 13 MP3" to explain it.
    static func mix(_ values: [String], detailed: [String]? = nil) -> (text: String, help: String) {
        if let detailed, let first = detailed.first, detailed.allSatisfy({ $0 == first }) { return (first, "") }
        let counts = Dictionary(values.map { ($0, 1) }, uniquingKeysWith: +)
        if counts.count < 2 { return (values.first ?? "", "") }
        return ("Mixed", counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { "\($0.value.formatted(.number.locale(locale))) \($0.key)" }.joined(separator: ", "))
    }

    public static let withoutDisk = "Open the iPod in Finder and tick \u{201C}Enable disk use\u{201D}, then plug it in again. If macOS asked whether jacket may use removable volumes, allow it in System Settings, Privacy & Security, Files and Folders."

    public static let finderTitle = "Is the Finder's own syncing off?"
    public static let finder = "It could replace what jacket puts on this iPod, and jacket can't read the setting. In the Finder, select the iPod in the sidebar and open General: \u{201C}Automatically sync when this iPod is connected\u{201D} must not be ticked."
    public static let finderNew = "An iPod that was never set up in the Finder doesn't sync by itself, so that counts as off."
    public static let experimentalTitle = "Try jacket on this iPod?"
    static func experimental(_ model: String?) -> String {
        "jacket was never tried on a real \(model ?? "iPod of this model"). What it writes follows what other projects found out, and it was only checked on disk images. Before the sync it backs up the iPod's databases, but not the songs. If something is wrong, the iPod may show no music until you put the backup back."
    }
    public static let experimentalFact = "Experimental: never tried on this model"
    /// For models that jacket doesn't set up.
    static let blankElsewhere = "This iPod's disk is empty, and jacket can't set up this model yet. The Finder can, by restoring it. That erases everything on the iPod."
    static let blank = "It looks freshly erased or restored: the disk is there, but not the iPod's own folders. jacket can make them and an empty music database. It removes nothing. If the Finder offers to restore the iPod, you don't need that."

    /// "The next sync adds 60 tracks, 11 of them in place of older copies, removes 12 and updates tags or covers of 12."
    /// The sizes are on the button.
    static func plan(_ p: SyncPlan) -> String {
        let erased = p.erased.count
        let n = { (x: Int) in x.formatted(.number.locale(locale)) }, replaced = p.additions.filter { if case .add(_, _, _?) = $0.kind { true } else { false } }.count
        var parts: [String] = []
        if !p.additions.isEmpty {
            let old = replaced == 0 ? "" : replaced == p.additions.count ? " in place of \(replaced == 1 ? "an older copy" : "older copies")" : ", \(n(replaced)) of them in place of \(replaced == 1 ? "an older copy" : "older copies"),"
            parts.append("adds \(count(p.additions.count, "track"))" + old)
        }
        let gone = p.removals.count - erased
        if gone > 0 { parts.append("removes " + (parts.isEmpty ? count(gone, "track") : n(gone))) }
        let lists = p.playlists.count
        if !p.updates.isEmpty { parts.append("updates tags or covers of " + (parts.isEmpty ? count(p.updates.count, "track") : n(p.updates.count))) }
        if lists > 0 { parts.append("changes \(count(lists, "playlist"))") }
        let list = (parts.count > 1 ? parts.dropLast().joined(separator: ", ") + " and " + parts.last! : parts.first ?? "changes nothing").replacingOccurrences(of: ",,", with: ",")
        if erased > 0 { return "The next sync deletes the \(count(erased, "song")) that \(erased == 1 ? "is" : "are") on it for good" + (parts.isEmpty ? "." : ", then \(list).") + " After that, \(size(max(0, p.space.freeAfter))) are free." }
        return "The next sync \(list). After that, \(size(max(0, p.space.freeAfter))) are free."
    }

    // MARK: Changes

    public static func reason(_ r: ChangeReason, count n: Int) -> String {
        switch r {
        case .ticked: "You ticked it."
        case .inPlaylist(let name): "On the playlist \(name)."
        case .unticked: "You unticked it."
        case .newInLibrary: "New in the library."
        case .noLongerInLibrary: "No longer in the library."
        case .betterCopy(let a, let b): "\(isBetter(a, b) ? "Better" : "Another") copy in the library: \(codec(a)) became \(codec(b))." + (isLossless(a) && isLossless(b) ? " What sounds the same stays on the iPod." : "")
        case .audioChanged: "The audio changed in the library."
        case .smallerEdition(let of): "Smaller edition. Everything on it is on \(of), which stays."
        case .tagsChanged: "\(count(n, "track")) with new tags in the library."
        case .coverChanged: "Cover changed in the library."
        case .tagsAndCoverChanged: "Tags and cover changed in the library."
        case .startingFresh: "Music jacket didn't put there. You chose to start fresh."
        }
    }
    private static func isLossless(_ c: LibraryCodec) -> Bool { c == .flac || c == .appleLossless }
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
        case .sourceDamaged(let at?) where at >= 1: "\(file) is damaged at \(clock(at))."
        // Some decoders notice the damage but can't say where it is.
        case .sourceDamaged: "\(file) is damaged. jacket can't tell where."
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

    // MARK: Models

    static func model(_ model: PodModel, _ finish: PodModel.Finish?) -> String {
        guard model.generation != .unknown else { return model.name }
        return model.name + ", " + (finish.map(\.colour.name) ?? "colour not known")
    }
    /// "Blue", or "Blue, 2015" if the generation came in several blues.
    public static func finish(_ finish: PodModel.Finish, among all: [PodModel.Finish]) -> String {
        let name = finish.colour.name.prefix(1).uppercased() + finish.colour.name.dropFirst(), isAlone = all.filter { $0.colour == finish.colour }.count < 2
        return isAlone ? name : name + (finish.year.map { ", \($0)" } ?? "")
    }

    static func unsupported(_ model: PodModel) -> String {
        (model.generation == .unknown ? "jacket doesn't know this model, so it doesn't write to it." : model.generation.refusal) + " Nothing on it changes, and its songs stay as they are."
    }

    /// "Tea time" and what happens to it: "24 songs", "new", for the list of changes.
    public static func playlist(_ p: PlannedPlaylist) -> String {
        switch p.kind {
        case .add: "New on the iPod."
        case .update: "Its songs, their order or its name changed."
        case .remove: "You unticked it, or it's gone from the library. Its songs are listed on their own."
        }
    }

    // MARK: Problems

    static func server(_ e: any Error) -> String {
        guard let e = e as? NavidromeError else { return "The sign-in couldn't be saved in your keychain." }
        return switch e {
        case .unreachable(let why): "Nothing answers at this address." + (why.isEmpty ? "" : " " + why)
        case .signInNeeded: "Navidrome wants a sign-in."
        case .signInWrong: "Navidrome doesn't accept this sign-in."
        case .notNavidrome(let what): "Something answers there, but it isn't Navidrome (\(what))." + (what == "a web page" ? " If you sign in on a page in front of it, jacket can't get past that." : "")
        case .notAllowed: "This account isn't allowed to do that."
        case .notFound: "Navidrome doesn't know that any more."
        case .refused(let why): "Navidrome said no: \(why)"
        case .busy: "Navidrome is reading its own library right now. Try again when it's done."
        case .cancelled: "Stopped."
        }
    }

    /// Why the server's library isn't there: title, text, and whether only a new sign-in helps.
    static func away(_ e: NavidromeError?, at place: String) -> (String, String, Bool) {
        switch e {
        case .signInNeeded, .signInWrong: ("Navidrome doesn't let jacket in", "The sign-in for \(place) is missing or no longer right.", true)
        case .busy: ("Navidrome is busy", server(NavidromeError.busy), false)
        case .unreachable(let why)?: ("jacket can't reach Navidrome", "\(place) doesn't answer." + (why.isEmpty ? "" : " " + why), false)
        case let e?: ("jacket can't read your library", server(e), false)
        case nil: ("jacket can't reach Navidrome", "\(place) doesn't answer.", false)
        }
    }

    static func gate(_ e: any Error) -> String {
        switch e {
        case GateError.noGUID: "Its serial number can't be read, and without it the iPod wouldn't accept new music."
        case GateError.unsupportedModel: "jacket can't tell which iPod this is."
        case GateError.unsupportedGeneration(let g): g.refusal
        case GateError.unsupportedSignature: "Its music database is signed in a way that doesn't belong to this model."
        case GateError.needsFinderSetup: "This iPod has no music database, and jacket can't make the first one on this model yet. Its songs may still be there. Restoring it in the Finder would erase them, so copy what you need first."
        case GateError.readOnlyVolume: "Its disk can only be read. It may be formatted for a system this Mac can't write to, or need repair in Disk Utility."
        case GateError.signatureMismatch: "The signature of its music database doesn't belong to this iPod, so jacket can't be sure its own would be accepted."
        case GateError.notReproducible(let at): "Its music database holds something jacket doesn't know (at byte \(at)) and might damage."
        case GateError.unfinishedReplacement: "A save was cut off right before its end. Something else is using the iPod now; jacket finishes the save when that's over."
        case GateError.unreadable: "jacket can't read a part of the iPod's disk, so it can't tell whether there's music on it. Nothing was changed. Unplug the iPod, plug it in and look again. If that doesn't help, the disk may be failing."
        case GateError.notEmpty: "There is music on it already."
        case GateError.changedSinceCheck: "It changed since jacket looked at it. Unplug it, plug it in and try again."
        case SyncError.alreadyRunning: "A sync with this iPod is running, or jacket is testing its disk. Try again when that's over."
        case BackupError.copyDiffers, BackupError.damaged: "Its music database couldn't be backed up without errors, so nothing was changed."
        case BackupError.unreadable: "A part of the iPod's disk can't be read, so its databases couldn't be backed up. Nothing was changed. Unplug the iPod, plug it in and try again. If that doesn't help, the disk may be failing."
        default: "\(e)"
        }
    }

    static func sync(_ e: any Error) -> String {
        switch e {
        case SyncError.needsConsent: "jacket was never tried on this model, and you haven't agreed to it yet."
        case SyncError.planOutdated, GateError.changedSinceCheck: "The iPod changed since jacket looked at it. The list below is up to date now; sync again."
        case SyncError.databaseChangedByOthers: "Another app, probably Finder or Music, changed the iPod's music database. jacket stopped without overwriting it."
        case SyncError.tooMuchSelected(let n): "The selection is \(size(n)) too large."
        case SyncError.internalCheckFailed(let what): "The new \(what) didn't pass jacket's own check, so it wasn't put on the iPod. Nothing was harmed."
        case SyncError.podFailed(let why): "\(why). Everything up to the last save is on the iPod and plays."
        default: gate(e)
        }
    }
}
