import Darwin
import Foundation

/// The iPod didn't answer in time. The thread that asked is still waiting and can't be stopped from outside.
public struct NoAnswer: Error, Sendable, Hashable { public var seconds: Double }

/// Runs blocking work on a thread of its own. A read from a dying disk can hang inside the system for minutes, where
/// nothing can cancel it; so whoever waits for it goes on without it, and the thread ends when the disk lets go.
public enum DiskThread {
    /// macOS notes the date when a file is read, which is a change on an HFS+ disk. This turns it off for the calling thread.
    public static func leaveNoAccessDates() { _ = setiopolicy_np(IOPOL_TYPE_VFS_ATIME_UPDATES, IOPOL_SCOPE_THREAD, IOPOL_ATIME_UPDATES_OFF) }
    /// The same for every thread of this program.
    public static func leaveNoAccessDatesAnywhere() { _ = setiopolicy_np(IOPOL_TYPE_VFS_ATIME_UPDATES, IOPOL_SCOPE_PROCESS, IOPOL_ATIME_UPDATES_OFF) }

    static func start(_ name: String, _ body: @escaping @Sendable () -> Void) {
        let t = Thread { leaveNoAccessDates(); body() }
        t.name = name
        t.qualityOfService = .userInitiated
        t.start()
    }

    /// Hands out the result once, to whoever comes first.
    private final class Once<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: CheckedContinuation<T, any Error>?
        private var early: Result<T, any Error>?
        func wait(_ c: CheckedContinuation<T, any Error>) {
            let ready: Result<T, any Error>? = lock.withLock { if early == nil { waiting = c }; return early }
            if let ready { c.resume(with: ready) }
        }
        func finish(_ r: Result<T, any Error>) {
            let c: CheckedContinuation<T, any Error>? = lock.withLock {
                guard early == nil else { return nil }
                early = r
                defer { waiting = nil }
                return waiting
            }
            c?.resume(with: r)
        }
    }

    /// Throws ``NoAnswer`` after `limit` seconds, or `CancellationError` when the task is cancelled, without waiting for the work.
    public static func run<T: Sendable>(limit: Double, _ work: @escaping @Sendable () throws -> T) async throws -> T {
        let once = Once<T>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                once.wait(c)
                start("jacket.diagnostics") { once.finish(Result { try work() }) }
                DispatchQueue.global().asyncAfter(deadline: .now() + limit) { once.finish(.failure(NoAnswer(seconds: limit))) }
            }
        } onCancel: { once.finish(.failure(CancellationError())) }
    }
}
