import Foundation

/// Apple's serial numbers of the connected iPods, asked for once per connection. Whoever waits for one gives up soon;
/// an answer that comes later is there for the next one who asks.
final class SerialNumbers: @unchecked Sendable {
    static let shared = SerialNumbers()
    private enum Answer { case pending, done(String?) }
    private let condition = NSCondition()
    /// By connection.
    private var answers: [UInt64: Answer] = [:]

    /// Blocks for at most `limit` seconds. Nil if there's no answer by then, or none at all.
    func number(of connection: UInt64, limit: Double, ask: @escaping @Sendable () -> String?) -> String? {
        let end = Date.now.addingTimeInterval(limit)
        condition.lock()
        defer { condition.unlock() }
        if answers[connection] == nil {
            answers[connection] = .pending
            DiskThread.start("jacket.serialnumber") { self.keep(ask(), for: connection) }
        }
        while case .pending? = answers[connection] { if !condition.wait(until: end) { break } }
        if case .done(let s)? = answers[connection] { return s }
        return nil
    }

    func keep(_ serial: String?, for connection: UInt64) {
        condition.lock()
        answers[connection] = .done(serial)
        condition.broadcast()
        condition.unlock()
    }
}
