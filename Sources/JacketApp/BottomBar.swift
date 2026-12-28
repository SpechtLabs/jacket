import JacketModel
import SwiftUI

struct BottomBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Group {
            if let running = model.running {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(running.done), total: Double(max(running.total, 1))).accessibilityLabel("Sync")
                    HStack(alignment: .firstTextBaseline) {
                        TimelineView(.periodic(from: .now, by: 1)) { _ in Text(running.sentence).monospacedDigit() }
                        Spacer()
                        Text("Stopping is safe: finished tracks stay, and the next sync carries on from here. Your Mac stays awake until this is done.").foregroundStyle(.secondary).multilineTextAlignment(.trailing).frame(maxWidth: 380)
                    }.font(.callout)
                }
            } else if let capacity = model.capacity { CapacityBar(model: capacity, isDimmed: model.connectedPod == nil) } else {
                Text(model.tickedSummary + (model.connectedPod == nil ? ". Connect an iPod to see what fits." : ".")).font(.callout).monospacedDigit().foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.background)
        .overlay(alignment: .top) { Divider() }
    }
}

struct CapacityBar: View {
    let model: CapacityModel, isDimmed: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            GeometryReader { g in
                HStack(spacing: contrast == .increased ? 1 : 0) {
                    ForEach(model.segments) { s in
                        Fill(kind: s.kind).frame(width: max(2, g.size.width * s.share - (contrast == .increased ? 1 : 0))).help(s.help)
                            .onTapGesture { if s.kind == .adding || s.kind == .removing { app.show(.changes) } }
                    }
                }
                .background(contrast == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(.clear))
                .frame(width: g.size.width, alignment: .leading).clipShape(.rect(cornerRadius: 5, style: .continuous))
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: model.segments)
            }
            .frame(height: 16).opacity(isDimmed ? 0.5 : 1)
            if !model.leading.isEmpty { Text(model.leading).font(.callout).foregroundStyle(.secondary) }
            // Narrow windows and an open inspector don't leave room for one line.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 11) { ForEach(model.legend, id: \.kind) { entry($0) }; Spacer(minLength: 0); trailing }
                VStack(alignment: .leading, spacing: 4) { HStack(spacing: 14) { ForEach(model.legend, id: \.kind) { entry($0) } }; trailing }
                VStack(alignment: .leading, spacing: 4) { ForEach(model.legend, id: \.kind) { entry($0) }; trailing }
            }.font(.callout).monospacedDigit()
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Space on the iPod").accessibilityValue(model.spoken)
    }

    private func entry(_ item: (kind: CapacityModel.Kind, size: String, words: String)) -> some View {
        HStack(spacing: 5) { Fill(kind: item.kind).frame(width: 9, height: 9).clipShape(.rect(cornerRadius: 2)); Text("\(Text(item.size).bold()) \(item.words)") }.lineLimit(1).fixedSize()
    }
    private var trailing: some View {
        Text(model.trailing).foregroundStyle(model.isOver ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary)).fontWeight(model.isOver ? .semibold : .regular).lineLimit(1).fixedSize()
    }

    struct Fill: View {
        let kind: CapacityModel.Kind
        var body: some View {
            switch kind {
            case .stays: Rectangle().fill(.primary.opacity(0.85))
            case .adding: Rectangle().fill(Color.jacketAccent)
            case .other: Rectangle().fill(.tertiary)
            case .free: Rectangle().fill(.quaternary.opacity(0.6))
            case .removing: Hatch(colour: .primary)
            case .over: Hatch(colour: .red)
            }
        }
    }

    struct Hatch: View {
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
}
