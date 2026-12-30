import JacketModel
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var isChoosing = false
    @State private var isConnecting = false
    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                LabeledContent(model.usesServer ? "Navidrome" : "Folder") { Text(model.hasLibrary ? model.libraryPlace : "None").lineLimit(1).truncationMode(.middle).textSelection(.enabled) }
                if model.usesServer { Toggle("Send plays and ratings to Navidrome", isOn: $model.sendsPlays).disabled(model.isSyncing) }
                HStack {
                    Spacer()
                    Button("Choose Folder\u{2026}") { isChoosing = true }
                    Button("Connect to Navidrome\u{2026}") { isConnecting = true }
                }.tint(.primary).disabled(model.isSyncing)
            } header: { Text("Library") } footer: {
                Text(model.usesServer ? "jacket never changes your music. With plays and ratings on, each sync tells Navidrome what you played and rated on the iPod since the one before. If Navidrome passes plays on to Last.fm or ListenBrainz, these go there too." : "jacket reads this folder and never changes it.")
            }
            Section {
                Picker("Opus becomes", selection: $model.aacBitRate) { Text("AAC 256 kbit/s").tag(256); Text("AAC 192 kbit/s").tag(192) }.disabled(model.isSyncing)
            } header: { Text("Conversion") } footer: { Text("FLAC becomes Apple Lossless with the same audio. MP3 and AAC are copied as they are. Songs already on the iPod keep their quality.") }
            Section {
                Toggle("Leave smaller editions at home", isOn: $model.skipsSmallerEditions).disabled(model.isSyncing)
            } header: { Text("Editions") } footer: { Text("An album is a smaller edition if every recording on it is also on a fuller one.") }
            Section {
                Toggle("Sync when an iPod is connected", isOn: $model.syncsOnConnect)
            } header: { Text("Before a sync") } footer: { Text("Works while jacket is open. The first sync of an iPod is always yours to start, and jacket asks before it removes many songs.") }
            Section("After a sync") {
                Toggle("Eject the iPod when a sync finishes", isOn: $model.ejectsAfterSync)
                Toggle("Show a notification", isOn: $model.notifies)
            }
        }
        .formStyle(.grouped).frame(width: 480).fixedSize(horizontal: false, vertical: true)
        .sheet(isPresented: $isConnecting) { ConnectSheet(connection: model.connection()) }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.folder]) { if case .success(let url) = $0 { model.chooseLibrary(url) } }
    }
}
