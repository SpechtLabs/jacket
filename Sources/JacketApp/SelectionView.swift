import JacketModel
import SwiftUI

struct SelectionView: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    @Environment(\.undoManager) private var undo
    @State private var expanded: Set<String> = []

    var body: some View {
        @Bindable var model = model
        Table(of: SelectionRow.self, selection: $model.selectedRows) {
            TableColumn("Name") { row in NameCell(row: row, model: model, undo: undo) }.width(min: 160, ideal: 340)
            TableColumn("") { row in
                if let c = row.change { Text(c.sign).bold().foregroundStyle(Color.jacketAccent).accessibilityLabel(c.spoken).help(c.spoken) }
            }.width(16)
            TableColumn("Tracks") { row in Text(row.trackCount, format: .number).monospacedDigit().foregroundStyle(row.tick == .off ? .secondary : .primary) }.width(48).alignment(.trailing)
            TableColumn("In the library") { row in Text(row.atHome).foregroundStyle(row.tick == .off ? .secondary : .primary) }.width(min: 80, ideal: 110)
            TableColumn("On the iPod as") { row in Text(row.onPod).foregroundStyle(row.tick == .off ? .secondary : .primary).help(row.onPodHelp) }.width(min: 90, ideal: 160)
            TableColumn("Size") { row in Text(Wording.size(row.size)).monospacedDigit().foregroundStyle(row.tick == .off ? .secondary : .primary) }.width(64).alignment(.trailing)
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
        .contextMenu(forSelectionType: String.self) { ids in
            Button("Tick or Untick") { model.toggle(ids, undo: undo) }.disabled(!model.canChangeTicks)
            Button("Show Inspector") { model.selectedRows = ids; window.showsInspector = true }
            if let path = paths(ids).first { Button("Show in Finder") { Actions.show(path, model) } }
        } primaryAction: { ids in model.selectedRows = ids; window.showsInspector = true }
        .onKeyPress(.space) { guard !model.selectedRows.isEmpty else { return .ignored }; model.toggle(model.selectedRows, undo: undo); return .handled }
        .onKeyPress(.return) { guard !model.selectedRows.isEmpty else { return .ignored }; window.showsInspector = true; return .handled }
        .overlay {
            if model.rows.isEmpty {
                if !model.search.isEmpty { ContentUnavailableView.search(text: model.search) } else if model.showsOnlyTicked { ContentUnavailableView("Nothing is ticked", systemImage: "checklist") } else if model.library != nil {
                    ContentUnavailableView("Nothing here", systemImage: "music.note")
                }
            }
        }
    }

    private func isExpanded(_ id: String) -> Binding<Bool> {
        // A search shows what it found.
        Binding(get: { expanded.contains(id) || !model.search.isEmpty && id.hasPrefix("artist:") }, set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } })
    }
    private func paths(_ ids: Set<String>) -> [String] {
        func find(_ rows: [SelectionRow]) -> [String] { rows.flatMap { ids.contains($0.id) ? $0.paths : find($0.children) } }
        return find(model.rows)
    }
}

private struct NameCell: View {
    // Table cells don't get the objects in the environment.
    let row: SelectionRow, model: AppModel, undo: UndoManager?

    var body: some View {
        HStack(spacing: 6) {
            // Two sources that disagree make the box show a dash.
            Toggle(sources: row.tick == .mixed ? [true.binding(set), false.binding { _ in }] : [(row.tick == .on).binding(set)], isOn: \.self) { Text(row.name) }
                .toggleStyle(.checkbox).labelsHidden().disabled(!model.canChangeTicks).help(model.canChangeTicks ? "" : AppModel.lockedHelp)
            if row.kind == .album { Cover(albumID: row.id, size: 20, model: model) }
            VStack(alignment: .leading, spacing: 0) {
                Text(row.name).fontWeight(row.kind == .artist ? .semibold : .regular).foregroundStyle(row.tick == .off ? .secondary : .primary).lineLimit(1).truncationMode(.tail).help(row.name)
                if !row.note.isEmpty { Text(row.note).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }.accessibilityElement(children: .combine)
        }
    }
    private func set(_ on: Bool) { model.setTick(row.paths, on, name: row.name, undo: undo) }
}

private extension Bool {
    @MainActor func binding(_ set: @escaping @MainActor @Sendable (Bool) -> Void) -> Binding<Bool> { Binding(get: { self }, set: set) }
}

/// Small versions of covers, kept while the app runs.
@MainActor final class Covers {
    static let shared = Covers()
    private let cache = NSCache<NSString, NSImage>()
    func cached(_ id: String, _ size: Int) -> NSImage? { cache.object(forKey: "\(size):\(id)" as NSString) }
    func load(_ album: Album, _ size: Int, _ model: AppModel) async -> NSImage? {
        if let c = cached(album.id, size) { return c }
        guard let track = album.tracks.first(where: { $0.cover != nil }), let data = await model.cover(track) else { return nil }
        let small = await Task.detached { () -> CGImage? in
            guard let s = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: size * 2] as CFDictionary)
        }.value
        guard let small else { return nil }
        let image = NSImage(cgImage: small, size: NSSize(width: Double(small.width) / 2, height: Double(small.height) / 2))
        cache.setObject(image, forKey: "\(size):\(album.id)" as NSString)
        return image
    }
}

struct Cover: View {
    let albumID: String, size: Int, model: AppModel
    @State private var image: NSImage?
    var body: some View {
        Group {
            if let image = image ?? Covers.shared.cached(albumID, size) { Image(nsImage: image).resizable().scaledToFit() } else {
                Rectangle().fill(.quaternary).overlay { Image(systemName: "music.note").font(.system(size: Double(size) * 0.4)).foregroundStyle(.secondary) }
            }
        }
        .frame(width: Double(size), height: Double(size)).clipShape(.rect(cornerRadius: size > 40 ? 8 : 3)).accessibilityHidden(true)
        .task(id: albumID) { image = nil; if let a = model.catalog.album(albumID) { image = await Covers.shared.load(a, size, model) } }
    }
}

struct AlbumInspector: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let album = model.inspected {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        if !album.isSingles { Cover(albumID: album.id, size: 160, model: model).frame(maxWidth: .infinity) }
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
                    Button("Show in Finder") { if let t = album.tracks.first { Actions.show(t.path, model) } }
                }
            }.formStyle(.grouped)
        } else {
            ContentUnavailableView("No album selected", systemImage: "square.stack", description: Text("Select an album to see its tracks."))
        }
    }
}
