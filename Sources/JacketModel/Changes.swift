import Foundation
import PodDB
import PodSync

public enum ChangeSection: String, Sendable, Codable, CaseIterable, Identifiable {
    case remove, update, add
    public var id: String { rawValue }
    public var sign: String { switch self { case .add: "+"; case .remove: "\u{2212}"; case .update: "~" } }
    public var spoken: String { switch self { case .add: "Add"; case .remove: "Remove"; case .update: "Update" } }
    /// The order on screen; the work goes remove, update, add.
    public static let shown: [ChangeSection] = [.add, .remove, .update]
}

/// One album in the list of changes.
public struct ChangeRow: Sendable, Identifiable, Hashable {
    public var id: String, section: ChangeSection
    public var artist: String, album: String
    public var why: String, how: String
    public var bytes: Int
    public var changes: [PlannedChange]
    public var title: String { [artist, album].filter { !$0.isEmpty }.joined(separator: ", ") }
    /// The album at home, for its cover. It may be gone.
    public var albumID: String { changes.first?.group ?? "" }
    /// Size of the older copies that this line replaces.
    var replacedBytes: Int { changes.reduce(0) { if case .add(_, _, let old?) = $1.kind { $0 + old.size } else { $0 } } }

    static func rows(_ plan: SyncPlan) -> [ChangeRow] {
        func rows(_ section: ChangeSection, _ list: [PlannedChange]) -> [ChangeRow] {
            var order: [String] = [], groups: [String: [PlannedChange]] = [:]
            for c in list { if groups[c.group] == nil { order.append(c.group) }; groups[c.group, default: []].append(c) }
            return order.map { g in
                let changes = groups[g]!, first = changes[0]
                var reasons: [ChangeReason] = [], counts: [ChangeReason: Int] = [:]
                for c in changes { if counts[c.reason] == nil { reasons.append(c.reason) }; counts[c.reason, default: 0] += 1 }
                let isSingles = (g as NSString).lastPathComponent == "Singles"
                let how = section == .add ? Wording.conversions(changes.compactMap { if case .add(let t, let target, _) = $0.kind { (target, t.format) } else { nil } }) : ""
                return ChangeRow(id: section.rawValue + ":" + g, section: section, artist: first.artist, album: isSingles ? Wording.count(changes.count, "single") : first.album,
                                 why: reasons.map { Wording.reason($0, count: counts[$0]!) }.joined(separator: " "), how: how, bytes: changes.reduce(0) { $0 + $1.bytes }, changes: changes)
            }
        }
        return rows(.add, plan.additions) + rows(.remove, plan.removals) + rows(.update, plan.updates)
    }

    /// "Add 9 albums" and "148 tracks, 4.8 GB".
    public static func heading(_ section: ChangeSection, _ rows: [ChangeRow]) -> (title: String, detail: String) {
        let singles = rows.filter { $0.changes.first.map { ($0.group as NSString).lastPathComponent == "Singles" } ?? false }
        let albums = rows.count - singles.count, loose = singles.reduce(0) { $0 + $1.changes.count }, tracks = rows.reduce(0) { $0 + $1.changes.count }
        let what = [albums > 0 ? Wording.count(albums, "album") : nil, loose > 0 ? Wording.count(loose, "single") : nil].compactMap { $0 }.joined(separator: " and ")
        let replaced = rows.reduce(0) { $0 + $1.replacedBytes }
        return ("\(section.spoken) \(what)", section == .update ? "\(Wording.count(tracks, "track")), tags and covers only, no audio is copied" : "\(Wording.count(tracks, "track")), \(Wording.size(rows.reduce(0) { $0 + $1.bytes }))" + (replaced > 0 ? ", replacing \(Wording.size(replaced)) of older copies" : ""))
    }
}

/// A sync that's going on.
public struct RunningSync: Sendable {
    public enum RowStatus: Sendable, Equatable { case waiting, current(done: Int, of: Int, track: String), done, failed(Int) }

    public let started: Date, total: Int
    public internal(set) var phase = SyncEvent.Phase.backingUp
    public internal(set) var isStopping = false
    public private(set) var finished: Set<String> = [], failures: [String: ChangeFailure] = [:], current: String?
    private var bytes: [String: Int], addingSince: Date?, bytesDone = 0, additionsDone = 0
    private let bytesToAdd: Int, weights: [String: Double], weight: Double
    private var weightDone = 0.0

    init(_ plan: SyncPlan, now: Date = .now) {
        started = now; total = plan.count
        bytes = Dictionary(plan.additions.map { ($0.id, $0.bytes) }, uniquingKeysWith: { a, _ in a })
        bytesToAdd = plan.additions.reduce(0) { $0 + $1.bytes }
        // Removing and updating take about as long as copying a megabyte.
        let sizes = bytes
        weights = Dictionary((plan.additions + plan.removals + plan.updates).map { ($0.id, 1_000_000 + (sizes[$0.id].map(Double.init) ?? 0)) }, uniquingKeysWith: { a, _ in a })
        weight = max(1, weights.values.reduce(0, +))
    }

    public var done: Int { finished.count + failures.count }
    /// Share of the work that's done, by size, for the progress bar.
    public var fraction: Double { min(1, weightDone / weight) }
    public var headline: String {
        switch phase { case .backingUp: "Backing up first"; case .cleaningUp: "Getting ready"; case .removing: "Making room"; case .updating: "Updating tags and covers"; case .adding: "Copying music"; case .finishing: "Finishing" }
    }

    mutating func apply(_ event: SyncEvent, now: Date = .now) {
        switch event {
        case .phase(let p): phase = p; if p == .adding { addingSince = now }
        case .started(let id): current = id
        case .finished(let id): finished.insert(id); count(id)
        case .failed(let id, let why): failures[id] = why; count(id)
        case .committed: break
        }
    }
    private mutating func count(_ id: String) { weightDone += weights[id] ?? 0; if let b = bytes[id] { bytesDone += b; additionsDone += 1 }; if current == id { current = nil } }

    /// Seconds left, once there's enough to go by.
    public func remaining(now: Date = .now) -> Double? {
        guard let addingSince, additionsDone >= 3, bytesDone > 0, case let elapsed = now.timeIntervalSince(addingSince), elapsed >= 5 else { return nil }
        return Double(bytesToAdd - bytesDone) * elapsed / Double(bytesDone)
    }

    public func status(_ row: ChangeRow) -> RowStatus {
        let done = row.changes.filter { finished.contains($0.id) }.count, failed = row.changes.filter { failures[$0.id] != nil }.count
        if done + failed == row.changes.count { return failed > 0 ? .failed(failed) : .done }
        if let c = row.changes.firstIndex(where: { $0.id == current }) { return .current(done: done + failed + 1, of: row.changes.count, track: row.changes[c].title) }
        return done + failed > 0 ? .current(done: done + failed, of: row.changes.count, track: "") : .waiting
    }

    public var sentence: String {
        if total == 0 { return phase == .backingUp ? "Backing up the iPod's music database." : "Writing the iPod's music database." }
        let left = remaining().map { $0 < 45 ? " Less than a minute left." : " About \(Wording.duration($0)) left." } ?? ""
        switch phase {
        case .backingUp: return "Backing up the iPod's music database."
        case .cleaningUp: return "Getting ready."
        case .finishing: return "\(done) of \(Wording.count(total, "track")). Writing the iPod's music database."
        default: return "\(done.formatted(.number.locale(Wording.locale))) of \(Wording.count(total, "track"))." + left
        }
    }
}

/// A sync that's over, as it's kept in Past Syncs.
public struct PastSync: Sendable, Codable, Identifiable, Hashable {
    public struct Row: Sendable, Codable, Identifiable, Hashable {
        public struct Track: Sendable, Codable, Hashable { public var title: String, status: Status, note: String }
        public enum Status: String, Sendable, Codable { case done, failed, notReached }
        public var id: String, section: ChangeSection, title: String, detail: String, bytes: Int, tracks: [Track]
        public var artist: String?, album: String?
        /// The album at home, for its cover.
        public var albumID: String { id.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).last.map(String.init) ?? "" }
        public var status: Status { tracks.contains { $0.status == .failed } ? .failed : tracks.allSatisfy { $0.status == .done } ? .done : .notReached }
    }
    public var id: UUID, podID: String, podName: String
    public var report: SyncReport
    public var rows: [Row]
    public var playlists: [PlannedPlaylist]?
    /// What the server was told about after this sync.
    public var sent: PlayCountSummary?

    init(_ report: SyncReport, rows: [ChangeRow], playlists: [PlannedPlaylist] = [], run: RunningSync, pod: ConnectedPod) {
        id = UUID(); podID = pod.id; podName = pod.name; self.report = report
        self.playlists = playlists.isEmpty || report.playlists == nil ? nil : playlists
        self.rows = rows.map { r in
            Row(id: r.id, section: r.section, title: r.title, detail: [r.why, r.how].filter { !$0.isEmpty }.joined(separator: " "), bytes: r.bytes, tracks: r.changes.map { c in
                if let f = run.failures[c.id] { return .init(title: c.title, status: .failed, note: Wording.failure(f, file: Self.file(c))) }
                return .init(title: c.title, status: run.finished.contains(c.id) ? .done : .notReached, note: "")
            }, artist: r.artist, album: r.album)
        }
    }

    init(report: SyncReport, rows: [Row], podID: String, podName: String) { id = UUID(); self.report = report; self.rows = rows; self.podID = podID; self.podName = podName }

    static func file(_ c: PlannedChange) -> String { if case .add(let t, _, _) = c.kind { (t.path as NSString).lastPathComponent } else { c.title } }

    public var duration: Double { report.ended.timeIntervalSince(report.started) }

    /// "160 tracks = 147 added + 12 removed + 1 failed". Always adds up.
    public var sum: String {
        let r = report, n = { (x: Int) in x.formatted(.number.locale(Wording.locale)) }
        if r.total == 0, let lists = playlists { return "\(Wording.count(lists.count, "playlist")) changed" }
        let parts = [(r.added, "added"), (r.kept ?? 0, "kept"), (r.removed, "removed"), (r.updated, "updated"), (r.failures.count, "failed"), (r.remaining, "not reached")].filter { $0.0 > 0 }.map { "\(n($0.0)) \($0.1)" }
        return Wording.count(r.total, "track") + (parts.isEmpty ? "" : " = " + parts.joined(separator: " + "))
    }

    /// One line per kind of work: "Added 9 albums", "Removed Salt Year (2009)".
    public var summary: [(section: ChangeSection, title: String, detail: String, size: String)] {
        ChangeSection.shown.compactMap { s in
            let done = rows.filter { $0.section == s && $0.tracks.contains { $0.status == .done } }
            guard !done.isEmpty else { return nil }
            let what = done.count == 1 ? done[0].title : Wording.count(done.count, "album")
            switch s {
            case .add:
                let how = [(report.converted, "converted"), (report.copied, "copied as they are"), (report.kept ?? 0, "kept, same audio")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
                return (s, "\(report.added == 0 && report.kept != nil ? "Checked" : "Added") \(what)", how, Wording.size(report.bytesAdded))
            case .remove: return (s, "Removed \(what)", "", Wording.size(report.bytesRemoved))
            case .update: return (s, "Updated tags and covers on \(what)", "", "")
            }
        }
    }

    /// "Added 59 tracks, removed 12, updated 12."
    var short: String {
        let r = report, parts = [(r.added, "added"), (r.kept ?? 0, "kept"), (r.removed, "removed"), (r.updated, "updated")].filter { $0.0 > 0 }
        let lists = playlists.map { "\(Wording.count($0.count, "playlist")) changed." }
        guard let first = parts.first else { return lists ?? "No music had to change." }
        let text = ["\(first.1.capitalized) \(Wording.count(first.0, "track"))"] + parts.dropFirst().map { "\($0.1) \($0.0.formatted(.number.locale(Wording.locale)))" }
        return text.joined(separator: ", ") + "." + (lists.map { " " + $0 } ?? "") + (r.failures.isEmpty ? "" : " \(Wording.count(r.failures.count, "track")) didn't make it.")
    }

    public var notification: String {
        let r = report
        let parts = [r.added > 0 ? "\(Wording.count(r.added, "track")) added" : nil, (r.kept ?? 0) > 0 ? "\(r.kept!) kept" : nil, r.removed > 0 ? "\(r.removed) removed" : nil, r.updated > 0 ? "\(r.updated) updated" : nil, playlists.map { "\(Wording.count($0.count, "playlist")) changed" }, r.failures.isEmpty ? nil : "\(r.failures.count) failed"].compactMap { $0 }
        return "\(podName) \(r.ending == .complete ? "is synced" : "is partly synced"). " + (parts.isEmpty ? "Nothing changed." : parts.joined(separator: ", ") + ".")
    }
}
