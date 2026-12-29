import Foundation

/// One thing the diagnostics looked at.
public struct Finding: Sendable, Codable, Hashable, Identifiable {
    public enum State: String, Sendable, Codable, CaseIterable {
        case problem, look, fine
        /// Something worth knowing that is neither good nor bad.
        case fact
        /// The source has nothing to say, and the text says why.
        case notAvailable
        /// Nobody has looked yet.
        case notChecked
    }

    /// Stays the same between versions, such as "disk.size".
    public var id: String
    public var title: String
    public var value: String?
    /// Where the value comes from.
    public var source: String
    public var state: State
    /// What it means and what to do about it.
    public var meaning: String
    /// Where a limit comes from, if one was applied.
    public var basis: String?
    /// Single items behind the finding, such as files.
    public var details: [String]
    /// Identifies this very iPod; left out of a report that's meant for others.
    public var isPrivate: Bool

    public init(_ id: String, _ title: String, _ value: String? = nil, _ state: State, source: String, _ meaning: String, basis: String? = nil, details: [String] = [], isPrivate: Bool = false) {
        self.id = id; self.title = title; self.value = value; self.state = state; self.source = source
        self.meaning = meaning; self.basis = basis; self.details = details; self.isPrivate = isPrivate
    }
}

/// The result of a diagnosis.
public struct Report: Sendable, Codable, Hashable {
    public struct Group: Sendable, Codable, Hashable, Identifiable {
        public enum Kind: String, Sendable, Codable, CaseIterable { case identity, connection, disk, smart, battery, music }
        public var kind: Kind
        public var findings: [Finding]
        public var id: Kind { kind }
        public var title: String { kind.title }
    }

    public var version = 1
    public var date: Date
    /// The model, as far as it's known.
    public var name: String
    public var groups: [Group]
    public var readTest: ReadTestResult?
    public var readings: [Reading]
    /// Serial numbers and the volume's path, which ``withoutPrivateData()`` removes wherever they appear.
    var secrets: [String] = []
    /// Set once the serial number and GUID are gone.
    public private(set) var isAnonymous = false

    public init(date: Date, name: String, groups: [Group], readTest: ReadTestResult? = nil, readings: [Reading] = [], secrets: [String] = []) {
        self.date = date; self.name = name; self.groups = groups; self.readTest = readTest; self.readings = readings; self.secrets = secrets
    }

    private enum CodingKeys: String, CodingKey { case version, date, name, groups, readTest, readings, isAnonymous }

    public var findings: [Finding] { groups.flatMap(\.findings) }
    public subscript(_ id: String) -> Finding? { findings.first { $0.id == id } }
    /// Problems, then what deserves a look.
    public var attention: [Finding] { findings.filter { $0.state == .problem } + findings.filter { $0.state == .look } }

    /// What was found in one line. Counts, no score.
    public var summary: String {
        let problems = findings.count { $0.state == .problem }, looks = findings.count { $0.state == .look }
        func things(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? "1 \(one)" : "\(n) \(many)" }
        return switch (problems, looks) {
        case (0, 0): "Nothing stands out in what could be checked"
        case (0, _): things(looks, "thing to look at", "things to look at")
        case (_, 0): things(problems, "problem", "problems")
        default: things(problems, "problem", "problems") + " and " + things(looks, "thing to look at", "things to look at")
        }
    }

    /// The same report without the serial number, the GUID and the volume's name, so that it can be posted.
    public func withoutPrivateData() -> Report {
        var out = self
        let words = secrets.filter { $0.count >= 3 }.sorted { $0.count > $1.count }
        func clean(_ s: String) -> String { words.reduce(s) { $0.replacingOccurrences(of: $1, with: "(left out)", options: .caseInsensitive) } }
        out.name = clean(name)
        for g in out.groups.indices {
            for f in out.groups[g].findings.indices {
                var finding = out.groups[g].findings[f]
                if finding.isPrivate, finding.value != nil { finding.value = "(left out)" }
                finding.value = finding.value.map(clean); finding.meaning = clean(finding.meaning); finding.source = clean(finding.source)
                finding.details = finding.details.map(clean)
                out.groups[g].findings[f] = finding
            }
        }
        out.secrets = []
        out.isAnonymous = true
        return out
    }

    public func json() throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try e.encode(self)
    }

    /// The report as plain text.
    public func text() -> String {
        var out = ["iPod diagnostics by jacket, \(date.formatted(.iso8601.year().month().day().dateSeparator(.dash)))", name, summary + "."]
        if isAnonymous { out.append("The serial number, the GUID and the volume's name are left out.") }
        for g in groups {
            out += ["", g.title.uppercased()]
            for f in g.findings {
                out.append("[\(f.state.word)] \(f.title)\(f.value.map { ": " + $0 } ?? "")")
                out.append("    \(f.meaning)")
                for d in f.details { out.append("    - \(d)") }
                if let b = f.basis { out.append("    Limit: \(b)") }
                out.append("    Source: \(f.source)")
            }
        }
        return out.joined(separator: "\n") + "\n"
    }
}

extension Report.Group.Kind {
    public var title: String {
        switch self {
        case .identity: "Identity"
        case .connection: "Connection"
        case .disk: "Hard disk"
        case .smart: "The disk's own record (SMART)"
        case .battery: "Battery"
        case .music: "Music data"
        }
    }
}

extension Finding.State {
    public var word: String {
        switch self {
        case .problem: "Problem"
        case .look: "Look at this"
        case .fine: "Fine"
        case .fact: "For information"
        case .notAvailable: "Not available"
        case .notChecked: "Not checked"
        }
    }
}

/// How values are written in findings.
enum Format {
    static func size(_ bytes: some BinaryInteger) -> String { Int64(bytes).formatted(.byteCount(style: .file).locale(Locale(identifier: "en_US"))) }
    static func number(_ n: some BinaryInteger) -> String { Int64(n).formatted(.number.locale(Locale(identifier: "en_US"))) }
    static func count(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(number(n)) \(n == 1 ? one : many ?? one + "s")" }
    static func speed(_ bytesPerSecond: Double) -> String { String(format: bytesPerSecond < 10e6 ? "%.1f MB/s" : "%.0f MB/s", bytesPerSecond / 1e6) }
    static func milliseconds(_ seconds: Double) -> String { String(format: seconds < 0.01 ? "%.1f ms" : "%.0f ms", seconds * 1000) }
    static func day(_ d: Date) -> String { d.formatted(.dateTime.locale(Locale(identifier: "en_GB")).day().month(.wide).year()) }
    static func duration(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        return seconds < 1 ? "less than a second" : seconds < 90 ? count(Int(seconds.rounded()), "second") : minutes < 90 ? "\(minutes) minutes" : String(format: "%.1f hours", seconds / 3600)
    }
}
