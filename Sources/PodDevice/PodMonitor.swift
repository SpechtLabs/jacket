import CoreFoundation
@preconcurrency import DiskArbitration
import Foundation

/// What's plugged in.
public enum PodConnection: Sendable, Equatable {
    case none
    /// An iPod is on the bus but its disk isn't mounted: disk use is off, or it's still starting.
    case attachedWithoutDisk(USBIdentity)
    /// The disk of an iPod is mounted, but it has no `iPod_Control` folder: freshly restored or erased.
    case blank(Pod)
    case connected(Pod)

    init(_ pod: Pod) { self = pod.isBlank ? .blank(pod) : .connected(pod) }
}

/// Watches for iPods. Looks only at USB devices that say they're iPods, so it doesn't touch other volumes.
public enum PodMonitor {
    /// `extraVolumes` are folders or disk images to treat as iPods when nothing real is attached; for development and tests.
    public static func current(extraVolumes: [URL] = []) -> PodConnection {
        for volume in mountedVolumes() {
            if let pod = Pod(at: volume) { return PodConnection(pod) }
        }
        if let usb = USBIdentity.attachedIPods().first { return .attachedWithoutDisk(usb) }
        for volume in extraVolumes { if let pod = Pod(at: volume) { return PodConnection(pod) } }
        return .none
    }

    private static func mountedVolumes() -> [URL] {
        var list: UnsafeMutablePointer<statfs>?
        let n = getmntinfo_r_np(&list, MNT_NOWAIT)
        guard n > 0, let list else { return [] }
        defer { free(list) }
        return (0..<Int(n)).compactMap { i in
            func text<T>(_ field: T) -> String { withUnsafeBytes(of: field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }
            let source = text(list[i].f_mntfromname)
            guard source.hasPrefix("/dev/disk"), USBIdentity.behind(bsdName: String(source.dropFirst(5)))?.isIPod == true else { return nil }
            return URL(filePath: text(list[i].f_mntonname), directoryHint: .isDirectory)
        }
    }

    /// The present state, then every change. Ends when the consumer stops listening.
    public static func changes(extraVolumes: [URL] = []) -> AsyncStream<PodConnection> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let watcher = Watcher { continuation.yield(current(extraVolumes: extraVolumes)) }
            continuation.onTermination = { _ in watcher.stop() }
            watcher.start()
        }
    }

    /// Owns the Disk Arbitration session. All its state is used on its queue only.
    private final class Watcher: @unchecked Sendable {
        private let queue = DispatchQueue(label: "jacket.pod-monitor")
        private var session: DASession?
        private var pending: DispatchWorkItem?
        private let report: @Sendable () -> Void

        init(report: @escaping @Sendable () -> Void) { self.report = report }

        func start() {
            queue.async { [self] in
                guard let session = DASessionCreate(kCFAllocatorDefault) else { return }
                self.session = session
                let context = Unmanaged.passUnretained(self).toOpaque()
                let changed: DADiskAppearedCallback = { _, context in Unmanaged<Watcher>.fromOpaque(context!).takeUnretainedValue().schedule() }
                DARegisterDiskAppearedCallback(session, nil, changed, context)
                DARegisterDiskDisappearedCallback(session, nil, changed, context)
                DARegisterDiskDescriptionChangedCallback(session, nil, kDADiskDescriptionWatchVolumePath.takeUnretainedValue(), { _, _, context in
                    Unmanaged<Watcher>.fromOpaque(context!).takeUnretainedValue().schedule()
                }, context)
                DASessionSetDispatchQueue(session, queue)
                schedule()
            }
        }

        /// Several callbacks arrive per device; one look a moment later is enough.
        private func schedule() {
            pending?.cancel()
            let work = DispatchWorkItem(block: report)
            pending = work
            queue.asyncAfter(deadline: .now() + 0.3, execute: work)
        }

        func stop() {
            queue.async { [self] in
                pending?.cancel()
                if let session { DASessionSetDispatchQueue(session, nil) }
                session = nil
            }
        }
    }
}

/// The volume couldn't be released; usually an app still has a file open on it.
public struct EjectError: Error, Equatable, Sendable {
    public let status: Int
    public let isBusy: Bool
}

extension Pod {
    /// Unmounts every volume of the iPod's disk and ejects it. Never forces.
    public func eject() async throws {
        var fs = statfs()
        guard statfs(layout.volume.path, &fs) == 0 else { throw FileError("statfs", layout.volume.path) }
        guard isMounted(fs) else { throw EjectError(status: 0, isBusy: false) }
        let source = withUnsafeBytes(of: fs.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let queue = DispatchQueue(label: "jacket.eject")
        guard source.hasPrefix("/dev/disk"), let session = DASessionCreate(kCFAllocatorDefault),
              let partition = DADiskCreateFromBSDName(kCFAllocatorDefault, session, source), let disk = DADiskCopyWholeDisk(partition)
        else { throw EjectError(status: 0, isBusy: false) }
        DASessionSetDispatchQueue(session, queue)
        defer { DASessionSetDispatchQueue(session, nil) }
        let box = DiskBox(disk: disk)
        try await box.perform { disk, context in DADiskUnmount(disk, DADiskUnmountOptions(kDADiskUnmountOptionWhole), DiskBox.finished, context) }
        try await box.perform { disk, context in DADiskEject(disk, DADiskEjectOptions(kDADiskEjectOptionDefault), DiskBox.finished, context) }
    }

    /// Whether the iPod is a volume of its own. For a folder laid out like an iPod, `statfs` answers with the disk the
    /// folder is on, which may be the Mac's.
    func isMounted(_ fs: statfs) -> Bool {
        guard let path = realpath(layout.volume.path, nil) else { return false }
        defer { free(path) }
        return withUnsafeBytes(of: fs.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } == String(cString: path)
    }

    private struct DiskBox: @unchecked Sendable {
        let disk: DADisk
        private final class Waiter { let continuation: CheckedContinuation<Void, any Error>; init(_ c: CheckedContinuation<Void, any Error>) { continuation = c } }

        static let finished: @convention(c) (DADisk, DADissenter?, UnsafeMutableRawPointer?) -> Void = { _, dissenter, context in
            let waiter = Unmanaged<Waiter>.fromOpaque(context!).takeRetainedValue()
            if let dissenter {
                let status = Int(DADissenterGetStatus(dissenter))
                // EBUSY wrapped as a Unix error, or Disk Arbitration's own "busy".
                waiter.continuation.resume(throwing: EjectError(status: status, isBusy: status & 0x3FFF == Int(EBUSY) || status == Int(Int32(bitPattern: 0xF8DA_0002))))
            } else { waiter.continuation.resume() }
        }

        func perform(_ start: (DADisk, UnsafeMutableRawPointer) -> Void) async throws {
            try await withCheckedThrowingContinuation { start(disk, Unmanaged.passRetained(Waiter($0)).toOpaque()) }
        }
    }
}
