import JacketModel
import SwiftUI

struct SelectionView: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    @Environment(\.undoManager) private var undo
    @State private var expanded: Set<String> = []
    @State private var columns = Columns.all
    /// The table that has the keyboard, named by its columns.
    @FocusState private var focused: Columns?
    /// The keyboard belongs to the table, but the current one doesn't have it yet.
    @State private var owesFocus = false

    /// What matters least goes first when the window gets narrow.
    private enum Columns {
        case all, withoutLibrary, fewest
        init(width: Double) { self = width > 660 ? .all : width > 560 ? .withoutLibrary : .fewest }
    }

    var body: some View {
        ScrollViewReader { reader in
            table
                // A new table for other columns. Taking one out of a table on the screen crashes AppKit if it happens to be
                // working out its size at that moment, which it often is when scroll bars always show.
                .focused($focused, equals: columns)
                .id(columns)
                .onGeometryChange(for: Columns.self) { Columns(width: $0.size.width) } action: { now in
                    guard now != columns else { return }
                    if focused != nil { owesFocus = true }
                    columns = now
                    // The new table goes on where the old one was.
                    Task { if let id = model.selectedRows.first { reader.scrollTo(id, anchor: .center) } }
                }
        }
        // While the inspector slides in, the width goes back and forth and one table follows another. The keyboard can reach
        // one that's on its way out, so only the current one counts, and it's asked until it has it.
        .task(id: columns) {
            for _ in 0..<40 where owesFocus {
                focused = columns
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            }
            owesFocus = false
        }
        .onChange(of: focused) { if focused == columns { owesFocus = false } }
        .overlay { EmptyRows() }
    }

    private var table: some View {
        @Bindable var model = model
        return Table(of: SelectionRow.self, selection: $model.selectedRows) {
            TableColumn("Name") { row in NameCell(row: row, model: model, undo: undo).modifier(Tint(row: row)) }.width(min: 150, ideal: 330)
            if columns != .fewest { TableColumn("Tracks") { row in cell(row, Text(row.trackCount, format: .number).monospacedDigit(), .trailing) }.width(46).alignment(.trailing) }
            if columns == .all { TableColumn("In the library") { row in cell(row, Text(row.atHome)).help(row.atHomeHelp) }.width(min: 90, ideal: 105) }
            TableColumn("On the iPod as") { row in cell(row, Text(row.onPod)).help(row.onPodHelp) }.width(min: 96, ideal: 165)
            TableColumn("Size") { row in cell(row, Text(row.staysHome || row.size == 0 ? "" : Wording.size(row.size)).monospacedDigit(), .trailing) }.width(60).alignment(.trailing)
        } rows: {
            ForEach(model.rows) { row in
                if row.children.isEmpty { TableRow(row) } else {
                    DisclosureTableRow(row, isExpanded: isExpanded(row.id)) {
                        ForEach(row.children) { child in
                            if child.children.isEmpty { TableRow(child) } else {
                                DisclosureTableRow(child, isExpanded: isExpanded(child.id)) { ForEach(child.children) { TableRow($0) } }
                            }
                        }
                    }
                }
            }
        }
        .alternatingRowBackgrounds(.disabled)
        .contextMenu(forSelectionType: String.self) { RowMenu(ids: $0) } primaryAction: { ids in model.selectedRows = ids; window.showsInspector = true }
        .onKeyPress(.space) { guard !model.selectedRows.isEmpty else { return .ignored }; model.toggle(model.selectedRows, undo: undo); return .handled }
        .onKeyPress(.return) { guard !model.selectedRows.isEmpty else { return .ignored }; window.showsInspector = true; return .handled }
    }

    private func cell(_ row: SelectionRow, _ text: Text, _ alignment: Alignment = .leading) -> some View {
        text.foregroundStyle(row.staysHome ? .secondary : .primary).lineLimit(1).frame(maxWidth: .infinity, alignment: alignment).modifier(Tint(row: row))
    }

    private func isExpanded(_ id: String) -> Binding<Bool> {
        // A search and the filter for changes show what they found.
        Binding(get: { expanded.contains(id) || (!model.search.isEmpty || model.showsOnlyChanges) && id.hasPrefix("artist:") || !model.search.isEmpty && id.hasPrefix("playlist:") }, set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } })
    }
}

/// A light tint behind rows that the next sync changes. It fills the gaps between the cells.
private struct Tint: ViewModifier {
    let row: SelectionRow
    func body(content: Content) -> some View {
        // All cells of a row get the same height, so that the tint has no steps.
        content.frame(height: row.isTall ? 32 : 24)
            .background { if !row.changes.isEmpty { Color.jacketAccent.opacity(0.09).padding(.horizontal, -8.5).padding(.vertical, -2) } }
    }
}

private extension SelectionRow {
    var secondLine: String { [artist, note].filter { !$0.isEmpty }.joined(separator: ", ") }
    var isTall: Bool { !artist.isEmpty || !note.isEmpty }
}

private struct NameCell: View {
    let row: SelectionRow, model: AppModel, undo: UndoManager?

    var body: some View {
        HStack(spacing: 6) {
            if row.canTick { TickBox(row: row, model: model) { model.setTick(row, $0, undo: undo) } }
            if row.kind == .playlist { Image(systemName: row.playlistID == "favorites" ? "star" : "music.note.list").foregroundStyle(.secondary).frame(width: 24).accessibilityHidden(true) }
            if row.kind == .album || row.kind == .entry { Cover(albumID: row.albumID ?? row.id, size: 24, model: model) }
            VStack(alignment: .leading, spacing: 0) {
                Text(row.name).fontWeight(row.kind == .artist || row.kind == .playlist ? .semibold : .regular).foregroundStyle(row.staysHome ? .secondary : .primary).lineLimit(1)
                if row.isTall { Text(row.secondLine).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }.help(row.name).accessibilityElement(children: .combine).layoutPriority(1)
            ChangeMarks(changes: row.changes, words: row.changeWords).fixedSize()
            Spacer(minLength: 0)
        }
    }
}

struct AlbumInspector: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let album = model.inspected {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        if !album.isSingles { Cover(albumID: album.id, size: 200, model: model).frame(maxWidth: .infinity).padding(.bottom, 4) }
                        Text(album.name).font(.headline)
                        Text(model.catalog.artist(ofAlbum: album.id)?.name ?? "").foregroundStyle(.secondary)
                        Text(model.whereabouts(album)).font(.callout)
                    }
                }
                Section(Wording.count(album.tracks.count, "track")) {
                    ForEach(album.tracks) { t in
                        LabeledContent {
                            Text(Wording.clock(t.format.seconds)).monospacedDigit()
                        } label: {
                            Text(t.tags.title).foregroundStyle(model.isTicked(t) ? .primary : .secondary)
                            Text("\(Wording.atHome(t.format)), \(Wording.size(t.size))").font(.caption)
                        }
                    }
                }
                Section("In the library") {
                    Text(album.id).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    Button(Actions.showLabel(model)) { if let t = album.tracks.first { Actions.show(t.path, model) } }
                }
            }.formStyle(.grouped)
        } else {
            ContentUnavailableView("No album selected", systemImage: "square.stack", description: Text("Select an album to see its tracks."))
        }
    }
}
