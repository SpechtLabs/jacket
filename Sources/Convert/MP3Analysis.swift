import Library

/// Counts the frames of an MP3 file, for its true length and its gapless values.
struct MP3Analysis {
    private(set) var sampleRate = 0, sampleCount = 0, kilobitsPerSecond = 0
    private(set) var isVariableRate = false
    private(set) var delay: Int?, padding: Int?
    /// Bytes from the first frame, the information frame included, to the start of the eighth frame from the end.
    private(set) var payloadSize = 0

    init?(_ b: [UInt8]) {
        var at = MP3Layout.audioStart(Array(b.prefix(10)))
        let end = b.count - MP3Layout.tailLength(Array(b.suffix(160)))
        func frame(_ o: Int) -> MPEGFrame? { o + 4 <= end ? MPEGFrame(b[o..<o + 4]) : nil }
        /// A frame counts as found if another follows it, or the file ends.
        func isReal(_ o: Int, _ f: MPEGFrame) -> Bool { let n = o + f.length; return n + 4 > end || frame(n)?.sampleRate == f.sampleRate }
        while at < end { if let f = frame(at), isReal(at, f) { break }; at += 1 }
        guard let first = frame(at) else { return nil }
        let start = at
        sampleRate = first.sampleRate
        let xing = XingHeader(Array(b[start..<min(start + max(first.length, 200), end)]), first)
        if let xing { delay = xing.delay; padding = xing.padding }

        var starts: [Int] = [], samples = 0, bytes = 0, firstRate = 0
        starts.reserveCapacity(20000)
        if xing != nil { starts.append(at); at += first.length }
        while at < end {
            guard let f = frame(at), f.sampleRate == sampleRate else { at += 1; continue } // junk in the middle
            if at + f.length > end + 4 { break } // cut off
            starts.append(at)
            samples += f.samples
            bytes += f.length
            if firstRate == 0 { firstRate = f.kilobitsPerSecond } else if f.kilobitsPerSecond != firstRate { isVariableRate = true }
            at += f.length
        }
        guard samples > 0 else { return nil }
        sampleCount = max(0, samples - (delay ?? 0) - (padding ?? 0))
        kilobitsPerSecond = isVariableRate ? Int((Double(bytes) * 8 * Double(sampleRate) / Double(samples) / 1000).rounded()) : firstRate
        payloadSize = starts.count > 8 ? starts[starts.count - 8] - start : 0
    }
}
