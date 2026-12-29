import Foundation
import PodSync

/// The bar at the bottom: the iPod as it will be after the next sync.
public struct CapacityModel: Sendable, Equatable {
    public enum Kind: Sendable, Hashable { case stays, removing, adding, other, free, over }
    public struct Segment: Sendable, Equatable, Identifiable {
        public var kind: Kind, bytes: Int64
        /// Share of the bar's width.
        public var share: Double
        public var help: String
        public var id: Kind { kind }
    }
    public var segments: [Segment] = []
    public var legend: [(kind: Kind, size: String, words: String, short: String)] = []
    public var trailing = ""
    public var isOver = false
    /// "As of the last sync, 3 days ago", while the iPod is away.
    public var leading = ""

    public static func == (a: Self, b: Self) -> Bool { a.segments == b.segments && a.trailing == b.trailing && a.leading == b.leading }

    init(_ state: PodState, plan: SyncPlan?, isConnected: Bool, now: Date = .now) {
        let ours = state.jacketTracks.reduce(Int64(0)) { $0 + Int64($1.size) }, foreign = state.otherTracks.reduce(Int64(0)) { $0 + Int64($1.size) }
        // Photos, the system and lost blocks: used, but by no track.
        let rest = max(0, state.capacity - state.freeSpace - ours - foreign)
        let space = plan?.space ?? SpaceForecast(capacity: state.capacity, staying: ours, removing: 0, adding: 0, other: foreign, freeAfter: state.freeSpace)
        let other = space.other + rest, over = max(0, -space.freeAfter), free = max(0, space.freeAfter)
        let total = Double(max(1, space.staying + space.adding + other + free))
        func tracks(_ list: [PlannedChange]) -> String { "\(Wording.count(list.count, "track")) in \(Wording.count(Set(list.map(\.group)).count, "album"))" }
        func add(_ kind: Kind, _ bytes: Int64, _ help: String) { if bytes > 0 { segments.append(Segment(kind: kind, bytes: bytes, share: Double(bytes) / total, help: help)) } }

        let pending = !(plan?.isEmpty ?? true)
        add(.stays, space.staying, "\(pending ? "Stays" : "From jacket"): \(Wording.size(space.staying))")
        // Removed music is shown inside the space it frees, so the bar's length stays the iPod's size.
        let removed = min(space.removing, free)
        add(.removing, removed, "Will be removed: \(tracks((plan?.removals ?? []))), \(Wording.size(space.removing))")
        add(.adding, space.adding - over, "Will be added: \(tracks(plan?.additions ?? [])), \(Wording.size(space.adding))")
        add(.over, over, "\(Wording.size(over)) more than fits")
        add(.other, other, "Not from jacket: \(Wording.size(other))")
        let shown = segments.reduce(Int64(0)) { $0 + $1.bytes }
        add(.free, max(0, state.capacity - shown), "Free: \(Wording.size(free))")
        let sum = segments.reduce(0) { $0 + $1.share }
        for i in segments.indices { segments[i].share /= max(sum, 0.000_001) }

        let words: [(Kind, Int64, String)] = [(.stays, space.staying, pending ? "stays" : "from jacket"), (.adding, space.adding, "will be added"), (.removing, space.removing, "will be removed"), (.other, other, "not from jacket")]
        legend = words.filter { $0.1 > 0 }.map { kind, bytes, long in
            let short = switch kind { case .stays: pending ? "stays" : "jacket"; case .adding: "new"; case .removing: "removed"; default: "other" }
            return (kind, Wording.size(bytes), long, short)
        }
        isOver = space.isTooMuch
        let size = Wording.capacity(state.capacity)
        trailing = isOver ? "\(Wording.size(over)) too much. Untick something to sync." : pending ? "After the next sync: \(Wording.size(free)) free of \(size)" : "\(Wording.size(free)) free of \(size)"
        if !isConnected { leading = state.lastSync.map { "As of the last sync, \(Wording.day($0, now: now))" } ?? "As last seen, \(Wording.day(state.readAt, now: now))" }
    }

    /// The whole legend as one sentence, for VoiceOver.
    public var spoken: String { ([leading].filter { !$0.isEmpty } + legend.map { "\($0.size) \($0.words)" } + [trailing]).joined(separator: ", ") }
}
