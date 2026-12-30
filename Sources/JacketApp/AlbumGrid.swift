import JacketModel
import SwiftUI

/// Albums as covers. Arrow keys move, Space ticks, Return opens the inspector, as in the table.
struct AlbumGrid: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    @Environment(\.undoManager) private var undo
    @FocusState private var isFocused: Bool
    @State private var width = 0.0
    private let side = 148.0, gap = 20.0
    /// As many as the adaptive grid makes, for the arrow keys.
    private var columns: Int { max(1, Int((width - 40 + gap) / (side + 10 + gap))) }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: side + 10, maximum: side + 60), spacing: gap, alignment: .top)], spacing: 24) {
                    ForEach(model.rows) { row in
                        AlbumCard(row: row, side: Int(side), isSelected: model.selectedRows.contains(row.id), isActive: isFocused) { select(row, extending: $0) } tick: { model.setTick(row.paths, $0, name: row.name, undo: undo) }
                            .onTapGesture(count: 2) { model.selectedRows = [row.id]; window.showsInspector = true }
                            .contextMenu { RowMenu(ids: model.selectedRows.contains(row.id) ? model.selectedRows : [row.id]) }
                            .id(row.id)
                    }
                }.padding(20)
            }
            .onAppear { if let id = model.selectedRows.first { reader.scrollTo(id, anchor: .center) } }
            .scrollEdgeEffectStyle(.hard, for: .top)
            .focusable().focused($isFocused).focusEffectDisabled()
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                move(press.key, reader); return .handled
            }
            .onKeyPress(.space) { guard !model.selectedRows.isEmpty else { return .ignored }; model.toggle(model.selectedRows, undo: undo); return .handled }
            .onKeyPress(.return) { guard !model.selectedRows.isEmpty else { return .ignored }; window.showsInspector = true; return .handled }
        }
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
        .overlay { EmptyRows() }
    }

    private func select(_ row: SelectionRow, extending: Bool) {
        isFocused = true
        if !extending { model.selectedRows = [row.id] } else if model.selectedRows.contains(row.id) { model.selectedRows.remove(row.id) } else { model.selectedRows.insert(row.id) }
    }

    private func move(_ key: KeyEquivalent, _ reader: ScrollViewProxy) {
        let rows = model.rows
        guard !rows.isEmpty else { return }
        let step = switch key { case .leftArrow: -1; case .rightArrow: 1; case .upArrow: -columns; default: columns }
        let at = rows.firstIndex { model.selectedRows.contains($0.id) }.map { $0 + step } ?? 0
        guard rows.indices.contains(at) else { return }
        model.selectedRows = [rows[at].id]
        reader.scrollTo(rows[at].id)
    }
}

private struct AlbumCard: View {
    let row: SelectionRow, side: Int, isSelected: Bool, isActive: Bool, select: (Bool) -> Void, tick: (Bool) -> Void
    @Environment(AppModel.self) private var model
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Cover(albumID: row.id, size: side, model: model)
                .opacity(row.staysHome ? 0.4 : 1)
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(isHovered ? 0.35 : 0.1), lineWidth: 1) }
                .overlay(alignment: .topLeading) {
                    TickBox(row: row, model: model, set: tick).padding(.horizontal, 5).padding(.vertical, 4).background(.regularMaterial, in: .rect(cornerRadius: 6)).padding(6)
                }
                .overlay(alignment: .topTrailing) { ChangeMarks(changes: row.changes, words: row.changeWords).padding(3).background(row.changes.isEmpty ? AnyShapeStyle(.clear) : AnyShapeStyle(.regularMaterial), in: .capsule).padding(6) }
                .padding(5)
                .background { if isSelected { RoundedRectangle(cornerRadius: 12).fill(isActive ? AnyShapeStyle(.selection) : AnyShapeStyle(.quaternary)) } }
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name).fontWeight(.medium).lineLimit(1)
                Text(row.artist).foregroundStyle(.secondary).lineLimit(1)
                Text(row.staysHome ? "Stays home" : "\(row.onPod), \(Wording.size(row.size))").font(.caption).foregroundStyle(.secondary).lineLimit(1).help(row.onPodHelp)
            }.padding(.horizontal, 6)
        }
        .frame(width: Double(side) + 10)
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .onTapGesture { select(NSEvent.modifierFlags.contains(.command)) }
        .help(row.note.isEmpty ? "\(row.name), \(row.artist)" : "\(row.name), \(row.artist): \(row.note)")
        .accessibilityElement(children: .contain).accessibilityLabel("\(row.name), \(row.artist)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction { select(false) }
    }
}

/// A row's checkbox, with a dash if only some of it is ticked.
struct TickBox: View {
    let row: SelectionRow, model: AppModel, set: (Bool) -> Void
    var body: some View {
        let on = Binding(get: { row.tick == .on }, set: { set($0) }), sources = row.tick == .mixed ? [Binding.constant(true), .constant(false)] : [on]
        Group {
            if row.tick == .mixed {
                // Two sources that disagree make the box show a dash; the click is caught here.
                Toggle(sources: sources, isOn: \.self) { Text(row.name) }.allowsHitTesting(false).overlay { Color.clear.contentShape(.rect).onTapGesture { if model.canChangeTicks { set(true) } } }
                    .accessibilityAction { if model.canChangeTicks { set(true) } }
            } else { Toggle(isOn: on) { Text(row.name) } }
        }
        .toggleStyle(.checkbox).labelsHidden().disabled(!model.canChangeTicks).help(model.canChangeTicks ? "Goes on the iPod" : AppModel.lockedHelp)
    }
}

/// Context menu of rows in the table and covers in the grid.
struct RowMenu: View {
    let ids: Set<String>
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    @Environment(\.undoManager) private var undo
    var body: some View {
        Button("Tick or Untick") { model.toggle(ids, undo: undo) }.disabled(!model.canChangeTicks || !AppModel.canTick(ids, in: model))
        Button("Show Inspector") { model.selectedRows = ids; window.showsInspector = true }
        if let path = model.firstPath(of: ids) { Button(Actions.showLabel(model)) { Actions.show(path, model) } }
    }
}

/// What to say when the filters leave nothing.
struct EmptyRows: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if model.rows.isEmpty, model.library != nil {
            if !model.search.isEmpty { ContentUnavailableView.search(text: model.search) } else if model.showsOnlyChanges {
                ContentUnavailableView { Label("Nothing here changes", systemImage: "equal.circle") } description: { Text("The next sync leaves all of this as it is.") } actions: { Button("Show Everything") { model.showsOnlyChanges = false } }
            } else if model.showsOnlyTicked {
                ContentUnavailableView { Label("Nothing is ticked", systemImage: "checklist") } actions: { Button("Show Everything") { model.showsOnlyTicked = false } }
            } else { ContentUnavailableView("Nothing here", systemImage: "music.note") }
        }
    }
}
