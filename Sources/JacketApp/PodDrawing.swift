import JacketModel
import SwiftUI

/// An iPod, drawn from its ``PodLook``.
struct PodDrawing<Screen: View>: View {
    let look: PodLook
    /// Points per millimetre.
    let scale: Double
    var isOn = true
    @ViewBuilder var screen: Screen

    private var size: CGSize { CGSize(width: look.size.width * scale, height: look.size.height * scale) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            casing
            if let window = look.window, let lit = look.screen {
                place(RoundedRectangle(cornerRadius: 1.4 * scale, style: .continuous).fill(Color(paint: 0x0A0A0A)), window)
                place(display(lit), lit)
            }
            controls
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .compositingGroup()
        .shadow(color: .black.opacity(0.22), radius: 3 * scale, y: 1.8 * scale)
    }

    private func place(_ view: some View, _ r: CGRect) -> some View {
        view.frame(width: r.width * scale, height: r.height * scale).offset(x: r.minX * scale, y: r.minY * scale)
    }

    private var casing: some View {
        let shape = RoundedRectangle(cornerRadius: look.corner * scale, style: .continuous)
        return shape.fill(Color(paint: look.front))
            .overlay { shape.strokeBorder(Color(paint: look.edge), lineWidth: max(1, 0.5 * scale)) }
            .overlay { shape.stroke(Color.black.opacity(0.45), lineWidth: 0.5) }
    }

    private func display(_ r: CGRect) -> some View {
        screen
            .frame(width: PodScreen.size.width, height: PodScreen.size.height)
            .background(isOn ? Color.white : Color(white: 0.1))
            .environment(\.colorScheme, .light)
            .clipShape(.rect(cornerRadius: 2))
            .scaleEffect(r.width * scale / PodScreen.size.width)
    }

    @ViewBuilder private var controls: some View {
        switch look.controls {
        case .clickWheel(let w): place(clickWheel(w), w.frame)
        }
    }

    private func clickWheel(_ w: PodLook.Wheel) -> some View {
        let d = w.diameter * scale, button = w.button * scale, line = Color.black.opacity(0.18)
        return ZStack {
            Circle().fill(Color(paint: look.wheel)).strokeBorder(line, lineWidth: 0.75)
            Circle().fill(Color(paint: look.button)).strokeBorder(line, lineWidth: 0.75).frame(width: button)
            Text("MENU").font(.system(size: d * 0.078, weight: .bold)).offset(y: -d * 0.4)
            Image(systemName: "backward.end.alt.fill").font(.system(size: d * 0.065)).offset(x: -d * 0.4)
            Image(systemName: "forward.end.alt.fill").font(.system(size: d * 0.065)).offset(x: d * 0.4)
            Image(systemName: "playpause.fill").font(.system(size: d * 0.065)).offset(y: d * 0.4)
        }
        .foregroundStyle(Color(paint: look.sign))
    }
}

extension Color {
    init(paint: PodLook.Paint) { self.init(.sRGB, red: Double(paint >> 16 & 255) / 255, green: Double(paint >> 8 & 255) / 255, blue: Double(paint & 255) / 255) }
}

/// The iPod's little screen, 320 by 240 like the real one.
struct PodScreen: View {
    static let size = CGSize(width: 320, height: 240)
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let page = model.podPage
        VStack(spacing: 0) {
            if page.kind != .waiting, page.kind != .mounting, page.kind != .withoutDisk { bar }
            content(page).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(.black)
        .animation(reduceMotion ? nil : .smooth, value: page.kind)
    }

    private var bar: some View {
        HStack {
            Text(model.podName).lineLimit(1)
            Spacer()
            Image(systemName: model.isSyncing ? "arrow.triangle.2.circlepath" : "battery.100").foregroundStyle(Color(white: 0.35))
        }
        .font(.system(size: 17, weight: .semibold)).padding(.horizontal, 12).frame(height: 32).background(Color(white: 0.9))
        .overlay(alignment: .bottom) { Rectangle().fill(Color(white: 0.72)).frame(height: 1) }
    }

    /// The light accent, whatever the Mac's appearance: this screen is always lit.
    private let orange = Color(red: 0xC2 / 255, green: 0x46 / 255, blue: 0)
    private let soft = Color(white: 0.38)

    @ViewBuilder private func content(_ page: PodPage) -> some View {
        switch page.kind {
        case .waiting: Image(systemName: "cable.connector").font(.system(size: 64, weight: .light)).foregroundStyle(Color(white: 0.55))
        case .mounting: Image(systemName: "ellipsis").font(.system(size: 56, weight: .bold)).foregroundStyle(Color(white: 0.6)).symbolEffect(.variableColor.iterative, options: .repeating, isActive: !reduceMotion)
        case .withoutDisk: Image(systemName: "externaldrive.badge.questionmark").font(.system(size: 60, weight: .light)).foregroundStyle(Color(white: 0.6))
        case .safeToUnplug: message("checkmark", "Safe to unplug", nil)
        case .needsSetup, .blank: message("music.note", "No music yet", nil)
        case .unreadable, .refused: message("lock", "Not touched", nil)
        case .stranger, .leftAlone:
            let songs = model.connectedPod?.state?.otherTracks.count ?? 0
            big(songs.formatted(.number.locale(Wording.locale)), "songs from elsewhere", nil)
        case .withoutLibrary, .upToDate: free("free")
        case .tooMuch: big("+" + Wording.size(-(model.plan?.space.freeAfter ?? 0)), "too much", nil)
        case .pending, .finderCheck, .experimental: changes
        case .erasing: big((model.plan?.erased.count ?? 0).formatted(.number.locale(Wording.locale)), "songs will be erased", nil)
        case .syncing: syncing
        case .done: message("checkmark", "Done", Wording.size(model.podState?.freeSpace ?? 0) + " free")
        }
    }

    private func message(_ symbol: String, _ title: String, _ detail: String?) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 66, weight: .semibold)).foregroundStyle(symbol == "checkmark" ? orange : soft)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
            Text(title).font(.system(size: 27, weight: .semibold))
            if let detail { Text(detail).font(.system(size: 19)).foregroundStyle(soft) }
        }
    }

    private func big(_ number: String, _ words: String, _ detail: String?) -> some View {
        VStack(spacing: 2) {
            Text(number).font(.system(size: 62, weight: .bold)).monospacedDigit().contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.5)
            Text(words).font(.system(size: 23, weight: .medium))
            if let detail { Text(detail).font(.system(size: 19)).foregroundStyle(soft).padding(.top, 8) }
        }.padding(.horizontal, 14)
    }
    private func free(_ words: String) -> some View { big(Wording.size(model.podState?.freeSpace ?? 0), words, "of \(Wording.capacity(model.podState?.capacity ?? 0))") }

    private var changes: some View {
        VStack(spacing: 14) {
            big(model.changeCount.formatted(.number.locale(Wording.locale)), model.changeCount == 1 ? "change" : "changes", nil)
            HStack(spacing: 18) {
                ForEach(ChangeSection.shown) { s in
                    let n = model.changeRows.filter { $0.section == s }.reduce(0) { $0 + $1.changes.count }
                    if n > 0 {
                        HStack(spacing: 5) { Text(s.sign).fontWeight(.heavy); Text(n, format: .number.locale(Wording.locale)).contentTransition(.numericText()) }
                    }
                }
            }.font(.system(size: 22, weight: .semibold)).foregroundStyle(orange).monospacedDigit()
        }
    }

    private var syncing: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                if let t = model.currentTrack {
                    Cover(albumID: t.albumID, size: 108, model: model, corner: 3).id(t.albumID).transition(.opacity)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t.title).font(.system(size: 21, weight: .semibold)).lineLimit(2)
                        Text(t.artist).font(.system(size: 17)).lineLimit(1)
                        Text(t.album).font(.system(size: 17)).foregroundStyle(soft).lineLimit(1)
                    }
                } else { Text(model.running?.headline ?? "").font(.system(size: 24, weight: .semibold)).frame(maxWidth: .infinity) }
            }.frame(maxWidth: .infinity, minHeight: 108, alignment: .leading)
            VStack(spacing: 5) {
                Capsule().fill(Color(white: 0.85)).frame(height: 12).overlay(alignment: .leading) {
                    GeometryReader { g in Capsule().fill(orange).frame(width: max(12, g.size.width * (model.running?.fraction ?? 0))) }
                }.animation(reduceMotion ? nil : .smooth(duration: 0.5), value: model.running?.fraction)
                HStack { Text("\(model.running?.done ?? 0) of \(model.running?.total ?? 0)"); Spacer() }.font(.system(size: 16)).foregroundStyle(soft).monospacedDigit()
            }
        }.padding(.horizontal, 14).animation(reduceMotion ? nil : .smooth, value: model.currentTrack?.albumID)
    }
}

/// The plug that waits below an iPod that isn't there.
struct WaitingCable: View {
    let width: Double, isIn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 1.5).fill(Color(white: 0.62)).frame(width: width * 0.25, height: width * 0.035)
            RoundedRectangle(cornerRadius: width * 0.02).fill(Color(white: 0.96)).stroke(Color(white: 0.6), lineWidth: 0.75).frame(width: width * 0.32, height: width * 0.09)
            Rectangle().fill(Color(white: 0.96)).stroke(Color(white: 0.6), lineWidth: 0.75).frame(width: width * 0.035, height: width * 0.14)
        }
        .phaseAnimator(reduceMotion || isIn ? [0.0] : [0.0, 1.0]) { view, up in view.offset(y: up == 1 ? -width * 0.035 : 0) } animation: { _ in .easeInOut(duration: 1.3) }
        .accessibilityHidden(true)
    }
}
