import Charts
import JacketModel
import PodDiagnostics
import SwiftUI

/// The read test: its buttons, how it's going, and the speed over the disk.
struct ReadTestView: View {
    let result: ReadTestResult?
    @Environment(AppModel.self) private var model

    var body: some View {
        let d = model.diagnostics, shown = d.isTesting ? d.progress?.result : result
        VStack(alignment: .leading, spacing: 14) {
            if d.isTesting { RunningTest(progress: d.progress, isCancelling: d.isCancelling) } else {
                Text(d.hasMusic ? "The quick test reads samples from all over the disk for about a minute. It can show that a disk is bad, but only the full test shows that every song can be read. \(d.fullEstimate)"
                     : "There are no songs on this iPod, so there's nothing to read.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 760, alignment: .leading)
                if d.isStuck { Label("The disk still hasn't answered the last read. Unplug the iPod and restart it by holding Menu and the centre button.", systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor) }
                HStack(spacing: 10) {
                    Button("Quick Test", systemImage: "gauge.with.dots.needle.33percent") { model.testDisk(.quick) }
                    Button("Full Test", systemImage: "internaldrive") { model.testDisk(.full) }
                }.disabled(!model.canTest || !d.hasMusic)
            }
            if let shown, shown.bytesRead > 0 || !shown.unreadable.isEmpty { SpeedChart(result: shown) }
        }.padding(.vertical, 6).padding(.leading, 28)
    }
}

private struct RunningTest: View {
    let progress: ReadProgress?, isCancelling: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 14) {
                ProgressView(value: progress?.fraction ?? 0).animation(reduceMotion ? nil : .smooth(duration: 0.3), value: progress?.fraction).accessibilityLabel("Read test")
                Button(isCancelling ? "Cancelling\u{2026}" : "Cancel") { model.diagnostics.cancelTest() }.disabled(isCancelling)
            }.frame(maxWidth: 760)
            if let p = progress {
                Text(line(p)).monospacedDigit().contentTransition(.numericText())
                if p.isStalled {
                    Label("The disk hasn't answered for \(Int(p.waiting)) seconds. You can wait or cancel; cancelling works at once.", systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                } else {
                    Text(p.isRepeating ? "Reading the slow places a second time" : "Reading \(p.file ?? "")").font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            } else { Text("Waking the disk\u{2026}").foregroundStyle(.secondary) }
        }
    }

    private func line(_ p: ReadProgress) -> String {
        var parts = ["\(Wording.size(p.result.bytesRead)) read"]
        if p.result.averageSpeed > 0 { parts.append("\(SpeedChart.speed(p.result.averageSpeed)) on average") }
        let bad = p.result.unreadableFiles.count
        if bad > 0 { parts.append("\(Wording.count(bad, "file")) unreadable") }
        if !p.result.slow.isEmpty { parts.append(Wording.count(p.result.slow.count, "slow spot")) }
        if let left = p.remaining { parts.append(left < 60 ? "\(max(1, Int(left))) seconds left" : "about \(Wording.duration(left)) left") }
        return parts.joined(separator: ", ")
    }
}

/// Read speed from the beginning of the disk to its end. One neutral colour; slow and unreadable places have signs of
/// their own shape in a row below the columns.
private struct SpeedChart: View {
    let result: ReadTestResult
    @State private var hovered: Int?

    static func speed(_ s: Double) -> String { (s / 1e6).formatted(.number.precision(.fractionLength(s < 10e6 ? 1 : 0)).locale(Wording.locale)) + " MB/s" }

    private var gigabytes: Double { Double(result.scale) / 1e9 }
    private var width: Double { gigabytes / Double(max(result.bins.count, 1)) }
    private var top: Double { max((result.bins.compactMap(\.speed).max() ?? 0) / 1e6 * 1.08, 1) }
    private func bin(_ place: Double) -> Int { min(Int(place * Double(result.bins.count)), result.bins.count - 1) }

    var body: some View {
        let slow = Set(result.slow.map { bin($0.place) }).sorted(), bad = Set(result.unreadable.map { bin($0.place) }).sorted(), hasSigns = !slow.isEmpty || !bad.isEmpty
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(result.isDiskMap ? "Read speed from the beginning of the disk to its end, in MB/s" : "Read speed over the music, file by file, in MB/s").font(.callout.weight(.medium))
                Spacer(minLength: 12)
                Text(hovered.map(readout) ?? " ").font(.callout).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            }
            Chart {
                ForEach(Array(result.bins.enumerated()), id: \.offset) { i, b in
                    if let s = b.speed {
                        RectangleMark(xStart: .value("From", (Double(i) + 0.14) * width), xEnd: .value("To", (Double(i) + 0.86) * width), yStart: .value("Zero", 0.0), yEnd: .value("Speed", s / 1e6))
                            .foregroundStyle(Color.primary.opacity(hovered == nil || hovered == i ? 0.8 : 0.45)).cornerRadius(1)
                            .accessibilityLabel(range(i)).accessibilityValue(readout(i))
                    }
                }
                ForEach(slow, id: \.self) { i in sign(i, row: 0, "exclamationmark.triangle.fill", .yellow, "Slow spot") }
                ForEach(bad, id: \.self) { i in sign(i, row: slow.isEmpty ? 0 : 1, "xmark.octagon.fill", .red, "Unreadable") }
            }
            .chartXScale(domain: 0...gigabytes)
            .chartYScale(domain: (hasSigns ? -top * (slow.isEmpty || bad.isEmpty ? 0.16 : 0.3) : 0)...top)
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 8)) { v in AxisTick(); AxisValueLabel { if let g = v.as(Double.self) { Text("\(g.formatted(.number.locale(Wording.locale))) GB") } } } }
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in if let s = v.as(Double.self), s >= 0 { AxisGridLine().foregroundStyle(.quaternary); AxisValueLabel() } } }
            .chartOverlay { proxy in
                GeometryReader { g in
                    Rectangle().fill(.clear).contentShape(.rect).onContinuousHover { phase in
                        guard case .active(let at) = phase, let frame = proxy.plotFrame, let x: Double = proxy.value(atX: at.x - g[frame].minX), x >= 0, x < gigabytes else { hovered = nil; return }
                        hovered = bin(x / gigabytes)
                    }
                }
            }
            .frame(height: hasSigns ? 190 : 165)
            HStack(spacing: 16) {
                key("rectangle.portrait.fill", .primary.opacity(0.8), "read speed")
                if !slow.isEmpty { key(Finding.State.look.symbol, .yellow, Wording.count(result.slow.count, "slow spot")) }
                if !bad.isEmpty { key(Finding.State.problem.symbol, .red, Wording.count(result.unreadableFiles.count, "unreadable file")) }
                Text("Gaps weren't read: free space, or not part of the sample.").foregroundStyle(.secondary).lineLimit(1)
            }.font(.callout)
        }
        .frame(maxWidth: 1000)
    }

    private func sign(_ i: Int, row: Int, _ symbol: String, _ colour: Color, _ words: String) -> some ChartContent {
        PointMark(x: .value("Place", (Double(i) + 0.5) * width), y: .value("Sign", -top * (0.09 + 0.13 * Double(row))))
            .symbol { Image(systemName: symbol).font(.system(size: 10)).foregroundStyle(colour) }
            .accessibilityLabel("\(words), \(range(i))")
    }

    private func key(_ symbol: String, _ colour: Color, _ words: String) -> some View {
        HStack(spacing: 5) { Image(systemName: symbol).font(.system(size: 10)).foregroundStyle(colour).accessibilityHidden(true); Text(words) }.fixedSize()
    }

    private func range(_ i: Int) -> String {
        let f = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1)).locale(Wording.locale)
        return "\((Double(i) * width).formatted(f)) to \((Double(i + 1) * width).formatted(f)) GB"
    }
    private func readout(_ i: Int) -> String {
        guard result.bins.indices.contains(i) else { return " " }
        let b = result.bins[i]
        guard let s = b.speed else { return "\(range(i)): \(b.failures > 0 ? "unreadable" : "not read")" }
        return "\(range(i)): \(Self.speed(s)), slowest read \(Int(b.slowest * 1000)) ms" + (b.failures > 0 ? ", \(Wording.count(b.failures, "failed read"))" : "")
    }
}
