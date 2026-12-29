import JacketModel
import SwiftUI

/// The iPod: what it is, what the next sync does, and the button.
struct PodView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let page = model.podPage
        GeometryReader { g in
            let isWaiting = [.waiting, .withoutDisk, .mounting].contains(page.kind)
            // Room for the cable below it.
            let isTight = page.kind == .stranger && g.size.width < 860
            let height = min(isWaiting ? 370 : isTight ? 300 : 430, max(250, (g.size.height - 72) / (isWaiting ? 1.18 : 1))), look = PodLook(model.podModel.generation, model.podFinish), scale = look.scale(fitting: height), cable = look.plug == .none ? 0 : 61.8 * scale * 0.265
            ScrollView {
                HStack(alignment: .center, spacing: g.size.width > 860 ? 64 : isTight ? 26 : 36) {
                    VStack(spacing: 16) {
                        PodDrawing(look: look, scale: scale, isOn: !isWaiting) { PodScreen(size: look.canvas) }
                            .accessibilityElement(children: .ignore).accessibilityLabel(model.podDescription).accessibilityAddTraits(.isImage)
                            .contextMenu { if !model.finishChoices.isEmpty { FinishMenu(model: model) } }
                            // Behind the iPod, which hides the part of the plug that's inside.
                            .background(alignment: .bottom) { if isWaiting, look.plug != .none { WaitingCable(width: 61.8 * scale, isIn: page.kind != .waiting, isSmall: look.plug == .lightning).offset(y: cable + (page.kind == .waiting ? 14 : -height * 0.02)) } }
                            .padding(.bottom, isWaiting ? cable : 0)
                        if !isWaiting, model.podFinish == nil, !model.finishChoices.isEmpty {
                            FinishMenu(model: model, title: "Which colour is it?").menuStyle(.button).controlSize(.small).fixedSize()
                                .help("This iPod doesn't say which colour it has")
                        }
                    }
                    .animation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.2), value: isWaiting)
                    Group { if page.kind == .stranger { FirstContactView() } else { PodText(page: page) } }
                        .frame(maxWidth: page.kind == .stranger ? 500 : 400, alignment: .leading)
                        .transition(.opacity)
                        // Orange is for what a sync changes, so the other buttons stay neutral.
                        .tint(.primary)
                }
                .padding(.horizontal, isTight ? 24 : 32).padding(.vertical, 20)
                .frame(maxWidth: .infinity, minHeight: g.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

private struct PodText: View {
    let page: PodPage
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if model.connectedPod != nil {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.podName).font(.title2.weight(.semibold)).lineLimit(2)
                    if model.podState != nil || page.kind == .unsupported { Text(facts).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }.accessibilityElement(children: .combine)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    if page.kind == .done || page.kind == .safeToUnplug || page.kind == .upToDate {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title).symbolEffect(.bounce, options: .nonRepeating, value: reduceMotion ? 0 : model.pastSyncs.count).accessibilityHidden(true)
                    }
                    Text(page.headline).font(.largeTitle.weight(.bold)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                }
                if page.kind == .syncing { SyncingText() } else { Text(page.text).font(.title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).contentTransition(.numericText()) }
            }
            controls
        }
        .animation(reduceMotion ? nil : .smooth, value: page)
    }

    /// "iPod classic 160 GB (late 2009). Last synced 3 days ago."
    private var facts: String {
        let s = model.podState
        return [model.podModel.name, model.podModel.generation.capabilities?.isExperimental == true ? Wording.experimentalFact : nil, s.map { "\(Wording.capacity($0.capacity)) in all, \(Wording.size($0.freeSpace)) free" }, s?.lastSync.map { "Last synced \(Wording.day($0))" }].compactMap { $0 }.joined(separator: "\n")
    }

    @ViewBuilder private var controls: some View {
        switch page.kind {
        case .pending:
            BigButton(title: model.syncButton.title, detail: model.syncButton.detail, symbol: "arrow.triangle.2.circlepath", spoken: model.syncButton.spoken) { model.pressSyncButton() }
                .disabled(!model.syncButton.isEnabled).help(model.syncButton.help)
            HStack(spacing: 10) {
                Button("Review the Changes") { model.show(.changes) }
                Button("Choose Music") { model.show(.selection) }
            }
        case .erasing:
            BigButton(title: model.syncButton.title, detail: model.syncButton.detail, symbol: "arrow.triangle.2.circlepath", spoken: model.syncButton.spoken) { model.pressSyncButton() }
                .disabled(!model.syncButton.isEnabled).help(model.syncButton.help)
            HStack(spacing: 10) {
                Button("Don't Erase") { model.dontErase() }.help("Goes back to the question what should happen to the music on this iPod")
                Button("Review the Changes") { model.show(.changes) }
            }
        case .finderCheck:
            Text(Wording.finderNew).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("It's Off") { model.perform(.finderIsOff) }.buttonStyle(ProminentStyle()).help("jacket won't ask about this iPod again")
                Button("Open the Finder") { Actions.showPod(model) }
            }.controlSize(.large)
        case .experimental:
            Button("Try It") { model.perform(.tryExperimental) }.buttonStyle(ProminentStyle()).controlSize(.large).help("jacket won't ask about this iPod again. Nothing happens before you press Sync.")
        case .syncing:
            Button(model.syncButton.title) { model.stop() }.controlSize(.large).disabled(!model.syncButton.isEnabled)
            Text("Keep the lid open and the Mac on power.").font(.callout.weight(.medium))
            Text("Don't unplug the iPod yet. Stopping is safe: finished tracks stay, and the next sync carries on from there.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .done:
            BigButton(title: "Eject", detail: "Then it's safe to unplug", symbol: "eject.fill", spoken: "Eject \(model.podName)") { model.eject() }.disabled(!model.canEject)
            Button("See What Was Done") { model.show(.pastSyncs) }
        case .upToDate:
            HStack(spacing: 10) {
                Button("Eject", systemImage: "eject") { model.eject() }.controlSize(.large).disabled(!model.canEject)
                Button("Choose Music") { model.show(.selection) }.controlSize(.large)
            }
        case .tooMuch: Button("Choose Music") { model.show(.selection) }.buttonStyle(ProminentStyle()).controlSize(.large)
        case .needsSetup, .blank: BigButton(title: "Set Up This iPod", detail: "backs up first", symbol: "wand.and.sparkles", spoken: "Set up this iPod. Backs up first.") { model.setUpPod() }
        case .unsupported:
            HStack(spacing: 10) {
                Button("Eject", systemImage: "eject") { model.eject() }.disabled(!model.canEject)
                Button("Show iPod in Finder") { Actions.showPod(model) }
            }.controlSize(.large)
        case .unreadable, .refused, .withoutDisk:
            HStack(spacing: 10) {
                Button("Look Again") { model.perform(.checkPod) }.controlSize(.large)
                if page.kind != .withoutDisk { Button("Show iPod in Finder") { Actions.showPod(model) }.controlSize(.large) }
            }
        case .leftAlone: Button("Decide Again\u{2026}") { model.perform(.usePod) }.controlSize(.large)
        case .waiting: if model.library != nil { Button("Choose Music") { model.show(.selection) }.controlSize(.large) }
        case .mounting: ProgressView().controlSize(.small).accessibilityLabel("Waiting for the disk")
        case .safeToUnplug, .withoutLibrary, .stranger: EmptyView()
        }
    }
}

/// Current track, counts and time left. The bar for all of it is on the iPod and at the bottom of the window.
private struct SyncingText: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        if let running = model.running {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.currentTrack?.title ?? " ").font(.title3.weight(.medium)).lineLimit(1)
                    Text(model.currentTrack.map { "\($0.artist), \($0.album)" } ?? " ").foregroundStyle(.secondary).lineLimit(1)
                }.accessibilityElement(children: .combine)
                ProgressView(value: running.fraction).tint(.jacketAccent).animation(reduceMotion ? nil : .smooth(duration: 0.5), value: running.fraction).accessibilityLabel("Sync")
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(running.sentence).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText()).animation(reduceMotion ? nil : .default, value: running.done)
                }
            }
        }
    }
}

/// Someone else's music on it: three choices, the harmless one first, the destructive one last and asked twice.
private struct FirstContactView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let c = model.firstContact {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.podPage.headline).font(.largeTitle.weight(.bold)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Text("\(model.podName) holds \(Wording.count(c.contents.songs, "song")) on \(Wording.count(c.contents.albums, "album")), \(Wording.size(c.contents.bytes)). \(c.contents.sentence)")
                        .font(.title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 0) {
                    choice("Keep its music and add mine", c.keeping, "plus.circle") { Button("Keep and Add") { model.decide(use: true) }.buttonStyle(ProminentStyle()) }
                    Divider().padding(.leading, 38)
                    choice("Leave this iPod alone", c.leaving, "hand.raised") { Button("Leave Alone") { model.decide(use: false) } }
                    Divider().padding(.leading, 38)
                    choice("Erase it and start fresh", c.erasing, "trash") { Button("Erase\u{2026}") { model.askToErase() } }
                }
                Label { Text(FirstContact.backup).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "externaldrive.badge.checkmark") }.font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func choice(_ title: String, _ text: String, _ symbol: String, @ViewBuilder button: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.secondary).frame(width: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            button().controlSize(.large).fixedSize()
        }.padding(.vertical, 10)
    }
}

/// The system's prominent button with a label that reads on the accent colour.
struct ProminentStyle: PrimitiveButtonStyle {
    var isGlass = false
    @Environment(\.isEnabled) private var isEnabled
    // Behind other windows the system draws the button in grey.
    @Environment(\.appearsActive) private var isActive
    func makeBody(configuration: Configuration) -> some View {
        let button = Button(role: configuration.role, action: configuration.trigger) { if isEnabled, isActive { configuration.label.foregroundStyle(Color.onAccent) } else { configuration.label } }.tint(.jacketAccent)
        if isGlass { button.buttonStyle(.glassProminent) } else { button.buttonStyle(.borderedProminent) }
    }
}

private struct BigButton: View {
    let title: String, detail: String, symbol: String, spoken: String, action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title2.weight(.semibold))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.title3.weight(.semibold)).monospacedDigit().contentTransition(.numericText())
                    if !detail.isEmpty { Text(detail).font(.callout) }
                }
            }.padding(.horizontal, 10).padding(.vertical, 7)
        }
        .buttonStyle(ProminentStyle()).controlSize(.extraLarge).keyboardShortcut(.defaultAction)
        .accessibilityLabel(spoken)
    }
}
