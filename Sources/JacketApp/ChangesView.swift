import JacketModel
import PodSync
import SwiftUI

struct ChangesView: View {
    @Environment(AppModel.self) private var model
    private var isEmpty: Bool { model.changeRows.isEmpty && model.plan?.playlists.isEmpty != false && model.playsToSend == nil }
    var body: some View {
        if let running = model.running { RunningList(running: running) } else if let latest = model.latest, isEmpty { PastSyncList(sync: latest) } else if isEmpty { Nothing() } else { PlannedList() }
    }
}

private struct Nothing: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if model.podState == nil, model.connectedPod == nil {
            Panel(symbol: "ipod", title: "No iPod connected", text: "Plug it in to sync. You can still choose what goes on, and jacket will show the changes when the iPod is there.") {}
        } else if model.plan == nil {
            ContentUnavailableView("No changes to show", systemImage: "plusminus", description: Text("jacket needs your library and an iPod it may use."))
        } else {
            ContentUnavailableView("The iPod is up to date", systemImage: "checkmark.circle", description: Text("It matches your selection." + (model.podState?.lastSync.map { " Last synced \(Wording.day($0, withTime: true))." } ?? "")))
        }
    }
}

private struct Heading: View {
    let section: ChangeSection, rows: [ChangeRow]
    var body: some View {
        let h = ChangeRow.heading(section, rows)
        HStack(alignment: .firstTextBaseline) { Text(h.title).font(.headline).foregroundStyle(.primary); Text(h.detail).foregroundStyle(.secondary) }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader).alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }
}

private struct PlannedList: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undo
    var body: some View {
        List {
            if let latest = model.latest { Section { Text(latest.sum).font(.headline).monospacedDigit().listRowSeparator(.hidden) } }
            if model.connectedPod == nil { Section { Text("These will happen at the next sync.").foregroundStyle(.secondary).listRowSeparator(.hidden) } }
            if let plays = model.playsToSend {
                Section {
                    PlainLine(symbol: "arrow.up", title: "Tell Navidrome about \(Wording.plays(plays))", detail: "From the iPod, since its last sync.", trailing: "")
                }
            }
            if let lists = model.plan?.playlists, !lists.isEmpty { PlaylistSection(lists: lists, status: nil) }
            ForEach(ChangeSection.shown) { section in
                let rows = model.changeRows.filter { $0.section == section }
                if !rows.isEmpty {
                    Section { ForEach(rows) { row in ChangeLine(row: row, status: nil).contextMenu { menu(row) } } } header: { Heading(section: section, rows: rows) }
                }
            }
        }
        .listStyle(.inset).scrollEdgeEffectStyle(.hard, for: .top)
    }

    @ViewBuilder private func menu(_ row: ChangeRow) -> some View {
        Button(row.section == .remove ? "Keep This on the iPod" : "Leave This Out of the Sync") { model.leaveOut(row, undo: undo) }.disabled(!model.canLeaveOut(row))
        if let path = model.libraryPath(of: row) {
            Button("Show in Selection") { model.search = row.artist; model.show(.selection) }
            Button(Actions.showLabel(model)) { Actions.show(path, model) }
        }
    }
}

/// A line without a cover.
private struct PlainLine: View {
    let symbol: String, title: String, detail: String, trailing: String
    var section: ChangeSection?
    var isDone = false
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Group { if isDone { Image(systemName: "checkmark").foregroundStyle(.green).bold() } else if let section { section.mark(13).foregroundStyle(Color.jacketAccent) } else { Image(systemName: symbol).font(.system(size: 13, weight: .heavy)).foregroundStyle(Color.jacketAccent) } }.frame(width: 18, height: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) { Text(title).fontWeight(.medium); if !detail.isEmpty { Text(detail).font(.callout).foregroundStyle(.secondary) } }.padding(.top, 1)
            Spacer(minLength: 12)
            Text(trailing).monospacedDigit().foregroundStyle(.secondary).padding(.top, 1)
        }.padding(.vertical, 3).accessibilityElement(children: .combine).accessibilityLabel("\(section.map { $0.spoken + " " } ?? "")\(title). \(detail) \(trailing)")
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }
}

private struct PlaylistSection: View {
    let lists: [PlannedPlaylist], status: String?
    var isDone = false
    var body: some View {
        Section {
            ForEach(lists) { p in
                PlainLine(symbol: "", title: p.name, detail: isDone ? "" : Wording.playlist(p), trailing: status ?? Wording.count(p.count, "song"), section: p.kind == .add ? .add : p.kind == .remove ? .remove : .update, isDone: isDone)
            }
        } header: {
            HStack(alignment: .firstTextBaseline) { Text("Playlists").font(.headline).foregroundStyle(.primary); Text("Their songs are only copied once.").foregroundStyle(.secondary) }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader).alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        }
    }
}

/// Mark, cover, album, artist and a sentence: a line in Changes and in Past Syncs.
private struct AlbumLine<Mark: View>: View {
    let albumID: String, title: String, artist: String, detail: String, trailing: String
    var isStrong = false
    let model: AppModel
    @ViewBuilder var mark: Mark
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            mark.frame(width: 18, height: 18).accessibilityHidden(true)
            Cover(albumID: albumID, size: 40, model: model)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(title).fontWeight(isStrong ? .bold : .medium).layoutPriority(1)
                    Text(artist).foregroundStyle(.secondary)
                }.lineLimit(1)
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }.padding(.top, 2)
            Spacer(minLength: 12)
            Text(trailing).monospacedDigit().foregroundStyle(.secondary).contentTransition(.numericText()).padding(.top, 2)
        }.padding(.vertical, 3)
    }
}

private struct ChangeLine: View {
    let row: ChangeRow, status: RunningSync.RowStatus?
    @State private var isOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        DisclosureGroup(isExpanded: $isOpen) {
            ForEach(row.changes) { c in
                HStack { Text(c.title); Spacer(); if c.bytes > 0 { Text(Wording.size(c.bytes)).monospacedDigit().foregroundStyle(.secondary) } }
            }
        } label: {
            AlbumLine(albumID: row.albumID, title: row.album, artist: row.artist, detail: detail, trailing: trailing, isStrong: isCurrent, model: model) { mark }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(row.section.spoken) \(row.title). \(detail) \(trailing)")
        }
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }
    @Environment(AppModel.self) private var model
    private var isCurrent: Bool { if case .current = status { true } else { false } }
    @ViewBuilder private var mark: some View {
        switch status {
        case .done: Image(systemName: "checkmark").foregroundStyle(.green).bold().transition(.scale.combined(with: .opacity))
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
        case .current: Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Color.jacketAccent).symbolEffect(.rotate, options: .repeating, isActive: !reduceMotion)
        default: row.section.mark(13).foregroundStyle(Color.jacketAccent)
        }
    }
    private var detail: String {
        if case .current(let n, let of, let track) = status, !track.isEmpty { return "\(row.why) Track \(n) of \(of), \(track)." }
        return [row.why, row.how].filter { !$0.isEmpty }.joined(separator: " ")
    }
    private var trailing: String {
        switch status {
        case nil: row.bytes > 0 ? Wording.size(row.bytes) : ""
        case .waiting: "waiting"
        case .current(let n, let of, _): "\(n) of \(of)"
        case .done: "done"
        case .failed(let n): "\(n) failed"
        }
    }
}

private struct RunningList: View {
    let running: RunningSync
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// False once someone scrolls by hand.
    @State private var follows = true

    var body: some View {
        let current = model.runningRows.first { if case .current = running.status($0) { true } else { false } }?.id
        ScrollViewReader { reader in
            List {
                ForEach([ChangeSection.remove, .update, .add]) { section in
                    let rows = model.runningRows.filter { $0.section == section }
                    if !rows.isEmpty { Section { ForEach(rows) { ChangeLine(row: $0, status: running.status($0)).id($0.id) } } header: { Heading(section: section, rows: rows) } }
                }
                if !model.runningPlaylists.isEmpty { PlaylistSection(lists: model.runningPlaylists, status: "waiting") }
            }
            .listStyle(.inset).scrollEdgeEffectStyle(.hard, for: .top)
            .onScrollPhaseChange { _, phase in if phase == .interacting { follows = false } }
            .onChange(of: current) { _, id in if follows, let id { withAnimation(reduceMotion ? nil : .default) { reader.scrollTo(id, anchor: .center) } } }
        }
    }
}

/// A finished sync: right after it ended, and later in Past Syncs.
struct PastSyncList: View {
    let sync: PastSync
    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(sync.sum).font(.title3.weight(.semibold)).monospacedDigit()
                    Text("Synced \(Wording.day(sync.report.ended, withTime: true)), in \(Wording.duration(sync.duration)).").foregroundStyle(.secondary)
                }.padding(.vertical, 4)
                if let sent = sync.sent { PlainLine(symbol: "", title: "Told Navidrome about \(Wording.plays(sent))", detail: "", trailing: "", isDone: true) }
                ForEach(sync.summary, id: \.section) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "checkmark").bold().foregroundStyle(.green).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) { Text(line.title); if !line.detail.isEmpty { Text(line.detail).font(.callout).foregroundStyle(.secondary) } }
                        Spacer()
                        Text(line.size).monospacedDigit().foregroundStyle(.secondary)
                    }.accessibilityElement(children: .combine).alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                }
            }
            if let lists = sync.playlists { PlaylistSection(lists: lists, status: nil, isDone: true) }
            ForEach(ChangeSection.shown) { section in
                let rows = sync.rows.filter { $0.section == section }
                if !rows.isEmpty { Section { ForEach(rows) { PastLine(row: $0) } } header: { Text(section.spoken).font(.headline).foregroundStyle(.primary) } }
            }
        }.listStyle(.inset).scrollEdgeEffectStyle(.hard, for: .top)
    }
}

private struct PastLine: View {
    let row: PastSync.Row
    @Environment(AppModel.self) private var model
    @State private var isOpen: Bool
    init(row: PastSync.Row) { self.row = row; _isOpen = State(initialValue: row.status == .failed) }
    var body: some View {
        DisclosureGroup(isExpanded: $isOpen) {
            ForEach(Array(row.tracks.enumerated()), id: \.offset) { _, t in
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: symbol(t.status)).foregroundStyle(colour(t.status)).frame(width: 16).accessibilityLabel(words(t.status))
                    Text(t.title)
                    if !t.note.isEmpty { Text(t.note).foregroundStyle(.secondary) }
                }
            }
        } label: {
            AlbumLine(albumID: row.albumID, title: row.album ?? row.title, artist: row.artist ?? "", detail: row.detail, trailing: row.bytes > 0 ? Wording.size(row.bytes) : "", model: model) {
                Image(systemName: symbol(row.status)).foregroundStyle(colour(row.status)).bold()
            }.accessibilityElement(children: .combine).accessibilityLabel("\(row.title), \(words(row.status)). \(row.detail)")
        }.alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }
    private func symbol(_ s: PastSync.Row.Status) -> String { switch s { case .done: "checkmark"; case .failed: "exclamationmark.triangle.fill"; case .notReached: "minus" } }
    private func colour(_ s: PastSync.Row.Status) -> Color { switch s { case .done: .green; case .failed: .yellow; case .notReached: .secondary } }
    private func words(_ s: PastSync.Row.Status) -> String { switch s { case .done: "done"; case .failed: "failed"; case .notReached: "not reached" } }
}

struct PastSyncsView: View {
    @Environment(AppModel.self) private var model
    @State private var picked: PastSync.ID?
    var body: some View {
        if model.pastSyncs.isEmpty {
            ContentUnavailableView("No syncs yet", systemImage: "clock.arrow.circlepath", description: Text("The first one will be listed here."))
        } else {
            let shown = picked ?? model.pastSyncs.first?.id
            VSplitView {
                Table(model.pastSyncs, selection: Binding(get: { shown }, set: { picked = $0 })) {
                    TableColumn("Date") { Text($0.report.started.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Wording.locale))) }.width(min: 165, ideal: 185)
                    TableColumn("iPod") { Text($0.podName) }.width(min: 80, ideal: 130)
                    TableColumn("Duration") { Text(Wording.duration($0.duration)) }.width(min: 76, ideal: 90)
                    TableColumn("Added") { Text($0.report.added, format: .number).monospacedDigit() }.width(56).alignment(.trailing)
                    TableColumn("Removed") { Text($0.report.removed, format: .number).monospacedDigit() }.width(60).alignment(.trailing)
                    TableColumn("Updated") { Text($0.report.updated, format: .number).monospacedDigit() }.width(56).alignment(.trailing)
                    TableColumn("Failed") { Text($0.report.failures.count, format: .number).monospacedDigit() }.width(48).alignment(.trailing)
                }.frame(minHeight: 120, idealHeight: 180)
                if let sync = model.pastSyncs.first(where: { $0.id == shown }) { PastSyncList(sync: sync).frame(minHeight: 160).id(sync.id) } else {
                    ContentUnavailableView("Select a sync to see its list", systemImage: "list.bullet").frame(minHeight: 160)
                }
            }
        }
    }
}
