import JacketModel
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
            .modifier(Alerts())
    }

    @ViewBuilder private var content: some View {
        switch model.libraryState {
        case .unset:
            Panel(symbol: "music.note.house", title: "Where does your music live?", text: "Pick the folder that holds your artists, often Music on your NAS. jacket only reads it and never changes a file there.", footnote: "You can change this later in Settings.") {
                Button("Choose Library Folder\u{2026}") { window.isChoosingLibrary = true }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            }
        case .scanning(let done, let total):
            Panel(symbol: "magnifyingglass", title: "Reading your library", text: "Tags only. Nothing is copied or changed.") {
                VStack(spacing: 6) {
                    if total > 0 { ProgressView(value: Double(done), total: Double(total)) } else { ProgressView().progressViewStyle(.linear) }
                    Text(total > 0 ? "\(done.formatted(.number.locale(Wording.locale))) of \(Wording.count(total, "track"))" : "Looking for music\u{2026}").monospacedDigit().foregroundStyle(.secondary)
                }.frame(width: 360)
            }
        case .empty:
            Panel(symbol: "music.note.slash", title: "No music found in that folder", text: "Pick the folder that contains the artist folders.") {
                Button("Choose Another Folder\u{2026}") { window.isChoosingLibrary = true }.buttonStyle(.borderedProminent).controlSize(.large)
            }
        case .ready, .unreachable: MainSplit()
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

    var body: some View {
        @Bindable var model = model
        @Bindable var window = window
        NavigationSplitView {
            Sidebar().navigationSplitViewColumnWidth(min: 200, ideal: 210, max: 240)
        } detail: {
            VStack(spacing: 0) {
                NoteStack()
                detail.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
                .safeAreaBar(edge: .bottom) { BottomBar() }
                .inspector(isPresented: $window.showsInspector) { AlbumInspector().inspectorColumnWidth(min: 240, ideal: 260, max: 320) }
        }
        .navigationTitle(model.title)
        .navigationSubtitle(model.subtitle)
        .searchable(text: $model.search, placement: .toolbar, prompt: "Search artists and albums")
        .onChange(of: model.search) { if !model.search.isEmpty, !model.isLibraryScreen { model.show(.selection) } }
        .toolbar { toolbar }
    }

    @ViewBuilder private var detail: some View {
        switch model.screen {
        case .changes: ChangesView()
        case .pastSyncs: PastSyncsView()
        default: SelectionView()
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        let button = model.syncButton, isDone = model.connectedPod != nil && !model.isSyncing && model.changeCount == 0 && model.latest != nil
        ToolbarSpacer(.fixed)
        ToolbarItem {
            if isDone { ejectButton.buttonStyle(.glassProminent) } else { ejectButton }
        }
        ToolbarItem {
            let sync = Button { model.pressSyncButton() } label: {
                Label(button.title, systemImage: button.role == .stop ? "stop.circle" : button.title == "Up to date" ? "checkmark" : "arrow.triangle.2.circlepath").labelStyle(.titleAndIcon).monospacedDigit()
            }.disabled(!button.isEnabled).help(button.help)
            if button.role == .sync, button.isEnabled { sync.buttonStyle(.glassProminent) } else { sync }
        }
        ToolbarSpacer(.fixed)
        ToolbarItem {
            Button { window.showsInspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.trailing") }.help(window.showsInspector ? "Hide the inspector" : "Show the inspector")
        }
    }
    private var ejectButton: some View {
        Button { model.eject() } label: { Label("Eject", systemImage: "eject") }.disabled(!model.canEject).help(model.connectedPod == nil ? "No iPod is connected" : "Eject \(model.podName)")
    }
}

private struct Sidebar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        List(selection: Binding(get: { model.screen as Screen? }, set: { if let s = $0 { model.show(s) } })) {
            Section(model.podName) {
                Label("Selection", systemImage: "checklist").tag(Screen.selection)
                Label("Changes", systemImage: "plusminus").tag(Screen.changes).badge(model.changeCount > 0 ? Text(model.changeCount, format: .number.locale(Wording.locale)).foregroundStyle(Color.jacketAccent).bold() : nil)
                    .accessibilityLabel(model.changeCount > 0 ? "Changes, \(model.changeCount) waiting" : "Changes")
                Label("Past Syncs", systemImage: "clock.arrow.circlepath").tag(Screen.pastSyncs)
            }
            Section("Library") {
                Label("Artists", systemImage: "music.microphone").tag(Screen.artists).badge(model.catalog.artists.count)
                Label("Albums", systemImage: "square.stack").tag(Screen.albums).badge(model.catalog.albums.count)
                Label("Singles", systemImage: "music.note").tag(Screen.singles).badge(model.catalog.singles.count)
            }
        }
        .listStyle(.sidebar)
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
                        Text("\(Text(note.title + (note.text.isEmpty ? "" : ". ")).bold())\(note.text)").frame(minWidth: 280, maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                        ForEach(note.actions, id: \.self) { a in Button(a.label) { Actions.perform(a, model, window) }.controlSize(.small).fixedSize() }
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
            case .unknownPod:
                Button("Keep Its Music and Add Mine") { model.decide(use: true) }.keyboardShortcut(.defaultAction)
                Button("Erase It and Start Fresh\u{2026}") { Task { model.askToErase() } }
                Button("Don't Touch This iPod", role: .cancel) { model.decide(use: false) }
            case .erase:
                Button("Erase iPod", role: .destructive) { model.decide(use: true, erase: true) }
                Button("Cancel", role: .cancel) {}
            case .unreadablePod:
                Button("Don't Touch This iPod", role: .cancel) {}
                Button("Show iPod in Finder") { Actions.showPod(model) }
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

