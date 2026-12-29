import JacketModel
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var isChoosing = false
    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                LabeledContent("Folder") {
                    HStack { Text(model.libraryFolder?.path ?? "None").lineLimit(1).truncationMode(.middle).textSelection(.enabled); Button("Choose\u{2026}") { isChoosing = true }.disabled(model.isSyncing) }
                }
            } header: { Text("Library") } footer: { Text("jacket reads this folder and never changes it.") }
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
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.folder]) { if case .success(let url) = $0 { model.chooseLibrary(url) } }
    }
}
