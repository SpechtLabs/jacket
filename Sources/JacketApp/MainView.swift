import JacketModel
import PodDevice
import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window

    var body: some View {
        @Bindable var window = window
        content
            .frame(minWidth: 860, minHeight: 520)
            .fileImporter(isPresented: $window.isChoosingLibrary, allowedContentTypes: [.folder]) { if case .success(let url) = $0 { model.chooseLibrary(url) } }
            .fileDialogMessage("Choose the folder that contains the artist folders. jacket only reads it.")
            .sheet(isPresented: $window.isConnecting) { ConnectSheet(connection: window.connection ?? model.connection()) }
            .modifier(Alerts())
    }

    @ViewBuilder private var content: some View {
        // An iPod can be looked at without a library. One place for both, or going to Diagnostics would make a new sidebar, and
        // the keyboard would be gone.
        if hasLibrary || model.screen == .diagnostics { MainSplit() } else { libraryPanel }
    }

    private var hasLibrary: Bool { switch model.libraryState { case .ready, .unreachable: true; default: false } }

    @ViewBuilder private var libraryPanel: some View {
        switch model.libraryState {
        case .unset:
            Panel(symbol: "music.note.house", title: "Where does your music live?", text: "jacket only reads your library and never changes a file in it.", footnote: "You can change this later in Settings.") {
                SourceChoice()
                if model.connectedPod != nil { Button("Check the iPod First") { model.show(.diagnostics) }.help("Shows how the connected iPod is doing. Changes nothing on it.") }
            }
        case .scanning(let done, let total):
            Panel(symbol: "magnifyingglass", title: "Reading your library", text: model.usesServer ? "jacket asks \(model.libraryPlace) for its songs and reads their tags. The next time only takes a moment." : "Tags only. Nothing is copied or changed.") {
                VStack(spacing: 6) {
                    if total > 0 { ProgressView(value: Double(done), total: Double(total)) } else { ProgressView().progressViewStyle(.linear) }
                    Text(total > 0 ? "\(done.formatted(.number.locale(Wording.locale))) of \(Wording.count(total, "track"))" : "Looking for music\u{2026}").monospacedDigit().foregroundStyle(.secondary)
                }.frame(width: 360)
            }
        case .empty:
            if model.usesServer {
                Panel(symbol: "music.note.slash", title: "Navidrome has no music yet", text: "\(model.libraryPlace) answers, but its library is empty.") {
                    Button("Try Again") { model.rescan() }.controlSize(.large)
                    SourceChoice()
                }
            } else {
                Panel(symbol: "music.note.slash", title: "No music found in that folder", text: "Pick the folder that contains the artist folders.") {
                    Button("Choose Another Folder\u{2026}") { window.isChoosingLibrary = true }.buttonStyle(.borderedProminent).controlSize(.large)
                }
            }
        case .ready, .unreachable: EmptyView()
        }
    }
}

/// One centred message.
struct Panel<Controls: View>: View {
    var symbol: String, title: String, text: String, footnote = ""
    @ViewBuilder var controls: Controls
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: symbol).font(.system(size: 44, weight: .light)).foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(spacing: 8) {
                Text(title).font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420).fixedSize(horizontal: false, vertical: true)
            }
            controls
            if !footnote.isEmpty { Text(footnote).font(.callout).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(40)
    }
}

private struct MainSplit: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var width = 0.0
    /// Sidebar, list and inspector don't fit next to each other, so the sidebar steps aside while the inspector is open.
    private var isCrowded: Bool { width > 0 && width < 1040 && window.showsInspector && model.isLibraryScreen }

    var body: some View {
        @Bindable var model = model
        @Bindable var window = window
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar().navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 240)
        } detail: {
            // The page gets its size from the window and never the other way round. A text whose height depends on its width
            // otherwise makes macOS 27 lay out the split view until it gives up and quits the app.
            GeometryReader { g in
                VStack(spacing: 0) {
                    NoteStack()
                    if model.isLibraryScreen { SelectionButtons() }
                    detail.frame(maxWidth: .infinity, maxHeight: .infinity)
                }.frame(width: g.size.width, height: g.size.height)
            }
                .safeAreaBar(edge: .bottom) { BottomBar() }
                .inspector(isPresented: showsInspector) { AlbumInspector().inspectorColumnWidth(min: 230, ideal: 260, max: 320) }
                // SwiftUI on macOS 27 quits the app when a list goes away while the sidebar or the inspector slides. Not animating only
                // the inspector, the change of pages or the list isn't enough, so pages don't animate there. Tried with 27.0.1.
                .transaction { if #available(macOS 27, *) { $0.disablesAnimations = true; $0.animation = nil } }
        }
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
        .onChange(of: isCrowded, initial: true) { _, crowded in withAnimation { columns = crowded ? .detailOnly : .all } }
        .navigationTitle(model.title)
        .navigationSubtitle(model.subtitle)
        .searchable(text: $model.search, placement: .sidebar, prompt: "Search")
        .onChange(of: model.search) { if !model.search.isEmpty, !model.isLibraryScreen { model.show(.selection) } }
        .toolbar { toolbar }
    }

    /// The inspector is about albums, so it's only there where albums are chosen.
    private var showsInspector: Binding<Bool> {
        Binding(get: { window.showsInspector && model.isLibraryScreen }, set: { if model.isLibraryScreen { window.showsInspector = $0 } })
    }

    @ViewBuilder private var detail: some View {
        switch model.screen {
        case .pod: PodView()
        case .albums: if model.showsAlbumsAsGrid { AlbumGrid() } else { SelectionView() }
        case .changes: ChangesView()
        case .pastSyncs: PastSyncsView()
        case .diagnostics: DiagnosticsView()
        default: SelectionView()
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        @Bindable var model = model
        if model.screen == .albums {
            ToolbarItem {
                Picker("View", selection: $model.showsAlbumsAsGrid) {
                    Label("Covers", systemImage: "square.grid.2x2").tag(true)
                    Label("List", systemImage: "list.bullet").tag(false)
                }.pickerStyle(.segmented).help("Show albums as covers or as a list")
            }
        }
        if model.isLibraryScreen {
            ToolbarItem {
                Toggle(isOn: $model.showsOnlyChanges) { Label("Only Changes", systemImage: "line.3.horizontal.decrease") }
                    .help(model.showsOnlyChanges ? "Show everything" : "Show only what the next sync changes").disabled(model.plan == nil && !model.showsOnlyChanges)
            }
        }
        ToolbarSpacer(.fixed)
        ToolbarItem {
            Button { model.eject() } label: { Label("Eject", systemImage: "eject") }.disabled(!model.canEject).help(model.connectedPod == nil ? "No iPod is connected" : "Eject \(model.podName)")
        }
        // The iPod's page has its own, larger button.
        if model.screen != .pod { syncItem }
        if model.isLibraryScreen {
            ToolbarSpacer(.fixed)
            ToolbarItem {
                Button { window.showsInspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.trailing") }.help(window.showsInspector ? "Hide the inspector" : "Show the inspector")
            }
        }
    }

    @ToolbarContentBuilder private var syncItem: some ToolbarContent {
        let button = model.syncButton, isMain = button.role == .sync && button.isEnabled
        let sync = Button { model.pressSyncButton() } label: {
            Label(button.title, systemImage: button.role == .stop ? "stop.circle" : button.title == "Up to date" ? "checkmark" : "arrow.triangle.2.circlepath").labelStyle(.titleAndIcon).monospacedDigit()
        }.disabled(!button.isEnabled).help(button.help).accessibilityLabel(button.spoken.isEmpty ? button.title : button.spoken)
        if isMain {
            ToolbarItem { sync.buttonStyle(ProminentStyle(isGlass: true)) }
        } else { ToolbarItem { sync } }
    }
}

private struct Sidebar: View {
    private static func symbol(_ generation: PodModel.Generation) -> String {
        switch generation { case .shuffle1: "ipod.shuffle.gen1"; case .shuffle2: "ipod.shuffle.gen2"; case .shuffle3: "ipod.shuffle.gen3"; case .shuffle4: "ipod.shuffle.gen4"; default: "ipod" }
    }
    @Environment(AppModel.self) private var model
    var body: some View {
        // Each tag comes last: behind a badge the list doesn't find it, and the row can't be clicked.
        List(selection: Binding(get: { model.screen as Screen? }, set: { if let s = $0 { model.show(s) } })) {
            Section {
                Label(model.podName, systemImage: Self.symbol(model.podModel.generation)).tag(Screen.pod)
                Label("Selection", systemImage: "checklist").tag(Screen.selection)
                Label("Changes", systemImage: "plusminus").badge(model.changeCount > 0 ? Text(model.changeCount, format: .number.locale(Wording.locale)).foregroundStyle(Color.jacketAccent).bold() : nil)
                    .accessibilityLabel(model.changeCount > 0 ? "Changes, \(model.changeCount) waiting" : "Changes")
                    .tag(Screen.changes)
                Label("Past Syncs", systemImage: "clock.arrow.circlepath").tag(Screen.pastSyncs)
                Label("Diagnostics", systemImage: "stethoscope").tag(Screen.diagnostics)
            }
            Section("Library") {
                Label("Artists", systemImage: "music.microphone").badge(model.catalog.artists.count).tag(Screen.artists)
                Label("Albums", systemImage: "square.stack").badge(model.catalog.albums.count).tag(Screen.albums)
                Label("Singles", systemImage: "music.note").badge(model.catalog.singles.count).tag(Screen.singles)
                if model.usesServer { Label("Playlists", systemImage: "music.note.list").badge(model.library?.playlists.count ?? 0).tag(Screen.playlists) }
            }
        }
        .listStyle(.sidebar)
    }
}

/// How much is ticked, and the buttons for all of it at once.
private struct SelectionButtons: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undo
    var body: some View {
        let bar = model.selectionBar
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(bar.text).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                Spacer(minLength: 8)
                Button(bar.all) { model.setShown(true, undo: undo) }.disabled(!bar.canSelectAll)
                Button(bar.none) { model.setShown(false, undo: undo) }.disabled(!bar.canSelectNone)
            }
            .controlSize(.small).tint(.primary).fixedSize(horizontal: false, vertical: true)
            .help(model.canChangeTicks ? "" : AppModel.lockedHelp)
            .padding(.horizontal, 16).padding(.vertical, 7)
            Divider()
        }
    }
}

private struct NoteStack: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    var body: some View {
        let notes = model.notes
        if !notes.isEmpty {
            VStack(spacing: 0) {
                ForEach(notes) { note in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: note.style == .warning ? "exclamationmark.triangle.fill" : note.style == .success ? "checkmark.circle.fill" : "info.circle")
                            .foregroundStyle(note.style == .warning ? AnyShapeStyle(.yellow) : AnyShapeStyle(.secondary)).accessibilityLabel(note.style == .warning ? "Warning" : "Note")
                        Text("\(Text(note.title + (note.text.isEmpty ? "" : note.title.hasSuffix("?") ? " " : ". ")).bold())\(note.text)").frame(minWidth: 220, maxWidth: .infinity, alignment: .leading)
                        ForEach(note.actions, id: \.self) { a in Button(a.label) { Actions.perform(a, model, window) }.controlSize(.small).tint(.primary).fixedSize() }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .accessibilityElement(children: .contain)
                    Divider()
                }
            }.background(.background.secondary)
        }
    }
}

private struct Alerts: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    func body(content: Content) -> some View {
        let shown = Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })
        content.alert(model.alert?.title ?? "", isPresented: shown, presenting: model.alert) { alert in
            switch alert {
            case .erase:
                Button("Erase iPod", role: .destructive) { model.decide(use: true, erase: true) }
                Button("Cancel", role: .cancel) {}
            case .quitDuringSync:
                Button("Finish Track and Quit") { model.finishTrackAndQuit() }.keyboardShortcut(.defaultAction)
                Button("Keep Syncing", role: .cancel) {}
            case .forget:
                Button("Forget", role: .destructive) { model.forgetPod() }
                Button("Cancel", role: .cancel) {}
            }
        } message: { Text($0.text) }
    }
}

