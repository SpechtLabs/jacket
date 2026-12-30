import JacketModel
import SwiftUI

/// Connects to a Navidrome server. The fields for the sign-in only show up if the server asks for one.
struct ConnectSheet: View {
    @State var connection: ServerConnection
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focus: Field?
    private enum Field { case address, user, password, apiKey }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Connect to Navidrome").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(connection.needsSignIn ? "Found it. It wants to know who you are." : "Type the address you open it with in the browser.").foregroundStyle(.secondary).contentTransition(.opacity)
            }.padding(.horizontal, 20).padding(.top, 20)
            Form {
                TextField("Address", text: $connection.address, prompt: Text(verbatim: "music.example.org")).focused($focus, equals: .address).autocorrectionDisabled()
                if connection.needsSignIn {
                    Picker("Sign in with", selection: $connection.way) { Text("Password").tag(ServerConnection.Way.password); Text("API key").tag(ServerConnection.Way.apiKey) }.pickerStyle(.segmented)
                    if connection.way == .password {
                        TextField("User", text: $connection.user).focused($focus, equals: .user).textContentType(.username).autocorrectionDisabled()
                        SecureField("Password", text: $connection.password).focused($focus, equals: .password).textContentType(.password)
                    } else { SecureField("API key", text: $connection.apiKey).focused($focus, equals: .apiKey) }
                }
            }.formStyle(.grouped).scrollDisabled(true).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                if let problem = connection.problem { Label { Text(problem) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow) } }
                if connection.isOpenToOthers { Label("This address isn't encrypted. Others in the same network could read the sign-in.", systemImage: "lock.open") }
                if connection.needsSignIn { Text(connection.way == .password ? "jacket keeps a token in your keychain, never the password." : "jacket keeps the key in your keychain.") }
            }.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20).padding(.bottom, 16)
            HStack {
                if connection.isWorking { ProgressView().controlSize(.small).accessibilityLabel("Connecting") }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Connect") { Task { if await connection.connect() { dismiss() } } }.buttonStyle(ProminentStyle()).keyboardShortcut(.defaultAction).disabled(!connection.canConnect)
            }.controlSize(.large).padding(.horizontal, 20).padding(.bottom, 20)
        }
        // Orange is for what a sync changes; the one prominent button brings its own.
        .tint(.primary)
        .frame(width: 440)
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: connection.needsSignIn)
        .onAppear { focus = connection.needsSignIn ? .user : .address }
        .onChange(of: connection.needsSignIn) { _, needs in if needs { focus = connection.way == .password ? .user : .apiKey } }
        .onChange(of: connection.way) { focus = connection.way == .password ? .user : .apiKey }
    }
}

/// The first question: where the music is. The same shape as the question about an iPod with other music.
struct SourceChoice: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    var body: some View {
        VStack(spacing: 0) {
            row("A folder", "On this Mac, or on a NAS that the Finder can open. Pick the one that holds your artists.", "folder") { Button("Choose Folder\u{2026}") { window.isChoosingLibrary = true } }
            Divider().padding(.leading, 40)
            row("Navidrome", "Your favorites and playlists can come along, and jacket can tell it what you played on the iPod.", "server.rack") { Button("Connect\u{2026}") { window.isConnecting = true } }
        }.tint(.primary).frame(maxWidth: 520)
    }
    private func row(_ title: String, _ text: String, _ symbol: String, @ViewBuilder button: () -> some View) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.secondary).frame(width: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.accessibilityElement(children: .combine)
            Spacer(minLength: 12)
            button().controlSize(.large).fixedSize()
        }.padding(.vertical, 14)
    }
}
