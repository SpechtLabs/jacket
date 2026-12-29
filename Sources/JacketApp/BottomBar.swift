import JacketModel
import SwiftUI

/// Always the same height, so that nothing above it moves when the state changes.
struct BottomBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let running = model.running, model.screen != .pod {
                line {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in Text(running.sentence).monospacedDigit().contentTransition(.numericText()) }
                } trailing: { Text(model.currentTrack?.title ?? "").foregroundStyle(.secondary) }
                ProgressView(value: running.fraction).progressViewStyle(.linear).frame(height: 16).animation(reduceMotion ? nil : .smooth(duration: 0.5), value: running.fraction).accessibilityLabel("Sync")
                Text("Keep the lid open and the Mac on power. Stopping is safe: finished tracks stay.").foregroundStyle(.secondary).lineLimit(1).frame(height: 16)
            } else if let c = model.capacity {
                line { Text(c.trailing).foregroundStyle(c.isOver ? AnyShapeStyle(.red) : AnyShapeStyle(.primary)).fontWeight(c.isOver ? .semibold : .regular).contentTransition(.numericText()) } trailing: { Text(c.leading).foregroundStyle(.secondary) }
                CapacityBar(model: c, isDimmed: model.connectedPod == nil && !model.isSyncing)
                Legend(model: c).frame(height: 16)
            } else {
                line { Text(model.tickedSummary.isEmpty ? "No iPod yet" : model.tickedSummary) } trailing: { EmptyView() }
                RoundedRectangle(cornerRadius: 5).fill(.quaternary.opacity(0.6)).frame(height: 16).accessibilityHidden(true)
                Text(model.connectedPod == nil ? "Connect an iPod to see what fits." : model.connectedPod?.problem == .unsupported ? "jacket can't sync the connected iPod." : "What fits shows up here once jacket can read the iPod.").foregroundStyle(.secondary).frame(height: 16)
            }
        }
        .font(.callout).monospacedDigit()
        .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.18), value: model.capacity)
        .padding(.horizontal, 20).padding(.vertical, 11)
        .background(.background)
        .overlay(alignment: .top) { Divider() }
    }

    private func line(@ViewBuilder leading: () -> some View, @ViewBuilder trailing: () -> some View) -> some View {
        HStack { leading().lineLimit(1); Spacer(minLength: 12); trailing().lineLimit(1) }.frame(height: 16)
    }
}

private struct CapacityBar: View {
    let model: CapacityModel, isDimmed: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { g in
            HStack(spacing: contrast == .increased ? 1 : 0) {
                ForEach(model.segments) { s in
                    Fill(kind: s.kind).frame(width: max(2, g.size.width * s.share - (contrast == .increased ? 1 : 0))).help(s.help)
                        .onTapGesture { if s.kind == .adding || s.kind == .removing { app.show(.changes) } }
                }
            }
            .background(contrast == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(.clear))
            .frame(width: g.size.width, alignment: .leading).clipShape(.rect(cornerRadius: 5, style: .continuous))
        }
        .frame(height: 16).opacity(isDimmed ? 0.5 : 1)
        .accessibilityElement(children: .ignore).accessibilityLabel("Space on the iPod").accessibilityValue(model.spoken)
    }
}

private struct Legend: View {
    let model: CapacityModel
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { ForEach(model.legend, id: \.kind) { entry($0.kind, $0.size, $0.words) } }
            HStack(spacing: 11) { ForEach(model.legend, id: \.kind) { entry($0.kind, $0.size, $0.short) } }
            HStack(spacing: 9) { ForEach(model.legend, id: \.kind) { entry($0.kind, $0.size, "") } }
        }.accessibilityHidden(true)
    }
    private func entry(_ kind: CapacityModel.Kind, _ size: String, _ words: String) -> some View {
        HStack(spacing: 5) {
            Fill(kind: kind).frame(width: 9, height: 9).clipShape(.rect(cornerRadius: 2))
            Text("\(Text(size).bold()) \(words)").contentTransition(.numericText())
        }.lineLimit(1).fixedSize()
    }
}

private struct Fill: View {
    let kind: CapacityModel.Kind
    var body: some View {
        switch kind {
        case .stays: Rectangle().fill(.primary.opacity(0.8))
        case .adding: Rectangle().fill(Color.jacketAccent)
        case .other: Rectangle().fill(.tertiary)
        case .free: Rectangle().fill(.quaternary.opacity(0.6))
        case .removing: Hatch(colour: .primary)
        case .over: Hatch(colour: .red)
        }
    }
}

private struct Hatch: View {
    let colour: Color
    var body: some View {
        Canvas { c, size in
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(colour.opacity(0.12)))
            var p = Path()
            for x in stride(from: -size.height, through: size.width, by: 5) { p.move(to: CGPoint(x: x, y: size.height)); p.addLine(to: CGPoint(x: x + size.height, y: 0)) }
            c.stroke(p, with: .color(colour), lineWidth: 1.8)
        }.contentShape(.rect)
    }
}
