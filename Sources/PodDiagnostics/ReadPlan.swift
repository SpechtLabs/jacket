import Darwin
import Foundation

/// A music file the read test may read.
public struct TestFile: Sendable, Hashable, Codable {
    /// Relative to the volume.
    public var path: String
    public var size: Int
    /// Where on the disk the file begins, in bytes. Nil if the file system doesn't say.
    public var position: Int64?
    public init(path: String, size: Int, position: Int64?) { self.path = path; self.size = size; self.position = position }
}

/// What a read test is going to read, and in which order.
public struct ReadPlan: Sendable, Hashable {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        /// Samples from all over the disk, for about a minute.
        case quick
        /// Every byte of every song.
        case full
    }
    struct Chunk: Sendable, Hashable { var file: Int, offset: Int, length: Int }

    public let kind: Kind
    public let files: [TestFile]
    let chunks: [Chunk]
    /// Single small reads all over the music, for the time the disk takes to get somewhere.
    let jumps: [Chunk]
    /// Ends the test after this many seconds, wherever it is.
    let budget: Double?
    /// Length of the scale the results are drawn on: the disk if positions are known, otherwise the music itself.
    public let scale: Int64
    public let knowsPositions: Bool
    /// Bytes before each file in reading order, for a scale without positions.
    private let before: [Int64]

    public var bytes: Int64 { chunks.reduce(0) { $0 + Int64($1.length) } }
    public var musicBytes: Int64 { files.reduce(0) { $0 + Int64($1.size) } }

    static let step = 1 << 20
    static let sampleSize = 4 << 20
    /// With less music than this, the places are too close together to tell a hard disk by the time it needs between them.
    static let enoughToTell: Int64 = 1_000_000_000

    /// `diskSize` is only used with files that know their position.
    public init(_ kind: Kind, files list: [TestFile], diskSize: Int64?, seconds: Double = 60, samples: Int = 512, jumps jumpCount: Int = 100) {
        self.kind = kind
        knowsPositions = !list.isEmpty && list.allSatisfy { $0.position != nil } && diskSize != nil
        // In the order of the disk, the way a disk is fastest and the results can be drawn.
        let sorted = knowsPositions ? list.sorted { $0.position! < $1.position! } : list.sorted { $0.path < $1.path }
        files = sorted.filter { $0.size > 0 }
        var sum: Int64 = 0
        before = files.map { f in defer { sum += Int64(f.size) }; return sum }
        let total = sum, starts = before, all = files
        scale = knowsPositions ? max(diskSize!, 1) : max(total, 1)

        /// The chunk at a byte of all music put end to end.
        func chunk(at byte: Int64, length: Int, alignment: Int) -> Chunk {
            var low = 0, high = starts.count - 1
            while low < high { let mid = (low + high + 1) / 2; if starts[mid] <= byte { low = mid } else { high = mid - 1 } }
            let offset = Int(byte - starts[low]) / alignment * alignment
            return Chunk(file: low, offset: offset, length: min(length, all[low].size - offset))
        }

        var jumping: [Chunk] = []
        if total > 0 {
            // Far apart from one to the next: the golden ratio never comes back to the same place.
            for n in 0..<jumpCount { jumping.append(chunk(at: Int64((Double(n + 1) * 0.618_033_988_75).truncatingRemainder(dividingBy: 1) * Double(total - 1)), length: 4096, alignment: 4096)) }
        }
        jumps = jumping

        switch kind {
        case .full:
            budget = nil
            chunks = all.indices.flatMap { f in stride(from: 0, to: all[f].size, by: Self.step).map { Chunk(file: f, offset: $0, length: min(Self.step, all[f].size - $0)) } }
        case .quick:
            budget = seconds
            guard total > Int64(samples * Self.sampleSize) else {
                // Little enough to read it all.
                chunks = all.indices.flatMap { f in stride(from: 0, to: all[f].size, by: Self.step).map { Chunk(file: f, offset: $0, length: min(Self.step, all[f].size - $0)) } }
                return
            }
            // Evenly spread, and in an order that covers the whole disk early, so that running out of time leaves no part out.
            let bits = max(1, Int(log2(Double(samples)).rounded(.up))), slots = 1 << bits
            chunks = (0..<slots).flatMap { n -> [Chunk] in
                var reversed = 0
                for b in 0..<bits where n & (1 << b) != 0 { reversed |= 1 << (bits - 1 - b) }
                let first = chunk(at: Int64((Double(reversed) + 0.5) / Double(slots) * Double(total - 1)), length: Self.step, alignment: Self.step)
                return stride(from: first.offset, to: min(all[first.file].size, first.offset + Self.sampleSize), by: Self.step).map { Chunk(file: first.file, offset: $0, length: min(Self.step, all[first.file].size - $0)) }
            }
        }
    }

    /// Where a chunk belongs on the scale, 0 to 1.
    func place(_ c: Chunk) -> Double {
        let at = (knowsPositions ? files[c.file].position! : before[c.file]) + Int64(c.offset)
        return min(max(Double(at) / Double(scale), 0), 1)
    }

    /// Seconds a full test needs at a speed, for saying so beforehand.
    public func seconds(at bytesPerSecond: Double) -> Double { bytesPerSecond > 0 ? Double(bytes) / bytesPerSecond : 0 }

    /// Finds the music files of an iPod. Reads folders only. Runs for a while with many files, so not on the main thread.
    public static func musicFiles(on volume: URL, volumeStart: Int64) -> [TestFile] {
        let root = volume.appending(path: "iPod_Control/Music", directoryHint: .isDirectory).path
        var fs = statfs()
        guard statfs(root, &fs) == 0 else { return [] }
        let type = withUnsafeBytes(of: fs.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let cluster = Int64(fs.f_bsize)
        var out: [TestFile] = []
        for folder in ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).sorted() {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: root + "/" + folder)) ?? [] where !name.hasPrefix(".") {
                let path = "\(root)/\(folder)/\(name)"
                var s = stat()
                guard lstat(path, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { continue }
                var position: Int64?
                if type == "msdos" {
                    // The number macOS gives a file on a FAT disk is the number of its first cluster; the data begins with cluster 2.
                    // The file allocation tables before it are left out, which moves everything by less than a thousandth of the disk.
                    position = s.st_ino >= 2 ? volumeStart + Int64(s.st_ino - 2) * cluster : nil
                } else if type == "hfs" {
                    position = physicalStart(path).map { volumeStart + $0 }
                }
                out.append(TestFile(path: "iPod_Control/Music/\(folder)/\(name)", size: Int(s.st_size), position: position))
            }
        }
        return out
    }

    /// Asks the file system where a file's first byte lies on its volume.
    private static func physicalStart(_ path: String) -> Int64? {
        let fd = open(path, O_RDONLY | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var l = log2phys()
        l.l2p_contigbytes = 4096
        return withUnsafeMutablePointer(to: &l) { fcntl(fd, F_LOG2PHYS_EXT, $0) } == 0 && l.l2p_devoffset >= 0 ? Int64(l.l2p_devoffset) : nil
    }
}
