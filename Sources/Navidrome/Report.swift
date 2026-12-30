import Foundation
import PodDB
import PodSync

/// What a server has been told, and what still waits.
public struct PlayReport: Sendable, Codable, Hashable {
    public var sent = PlayCountSummary()
    public var waiting = PlayCountSummary()
    /// Songs the server doesn't know any more. Nobody can take their plays.
    public var unknown = 0
    public init() {}
}

extension NavidromeClient {
    /// Reports what the outbox holds for this server. What can't be sent now stays there; the error says why.
    ///
    /// The server counts a play every time it hears of one, so asking twice must not count twice. The count from before is
    /// written down first, and after an answer that got lost the difference tells what arrived.
    public func report(_ outbox: PlayOutbox) -> (report: PlayReport, error: NavidromeError?) {
        var out = PlayReport(), failure: NavidromeError?
        for var batch in outbox.waiting(for: account.address.absoluteString) {
            do {
                if failure == nil { try send(&batch, outbox, &out) }
            } catch { failure = error as? NavidromeError ?? .refused("\(error)") }
            for s in batch.open { out.waiting.plays += s.plays; if s.rating != nil { out.waiting.ratings += 1 } }
        }
        return (out, failure)
    }

    private func send(_ batch: inout PlayBatch, _ outbox: PlayOutbox, _ out: inout PlayReport) throws {
        // Many songs' progress is saved at once. Between two saves the counts from before are enough to go on.
        defer { if batch.open.isEmpty { try? outbox.remove(batch) } else { try? outbox.save(batch) } }
        for i in batch.songs.indices where !batch.songs[i].isDone && batch.songs[i].countBefore == nil {
            batch.songs[i].countBefore = try playCount(batch.songs[i].id)
        }
        try outbox.save(batch)
        for i in batch.songs.indices where !batch.songs[i].isDone {
            let s = batch.songs[i]
            guard let before = s.countBefore, let now = try playCount(s.id) else { batch.songs[i].isDone = true; out.unknown += 1; continue }
            let missing = max(0, s.plays - max(0, now - before))
            if missing > 0 {
                let time = String(Int64((s.lastPlayed ?? .now).timeIntervalSince1970 * 1000))
                // One request for each, and none is repeated blindly.
                for _ in 0..<missing { try call("scrobble", [("id", s.id), ("time", time), ("submission", "true")], tries: 1) }
            }
            if let r = s.rating { try call("setRating", [("id", s.id), ("rating", "\(min(max(r, 0), 5))")]) }
            batch.songs[i].isDone = true
            out.sent.plays += s.plays
            if s.rating != nil { out.sent.ratings += 1 }
        }
    }

    /// Nil if the server doesn't know the song.
    private func playCount(_ song: String) throws -> Int? {
        do { return try call("getSong", [("id", song)]).song?.playCount ?? 0 } catch NavidromeError.notFound { return nil }
    }
}
