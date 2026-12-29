import JacketModel
import SwiftUI

/// An iPod classic, drawn. All measures are parts of its width; the real one is 61.8 by 103.5 mm.
struct PodDrawing<Screen: View>: View {
    let height: Double, isBlack: Bool
    var isOn = true
    @ViewBuilder var screen: Screen

    private var w: Double { height * 61.8 / 103.5 }
    private func grey(_ v: Double) -> Color { Color(white: v) }

    var body: some View {
        VStack(spacing: 0) {
            screenGlass.padding(.top, w * 0.085)
            Spacer(minLength: 0)
            wheel.padding(.bottom, w * 0.115)
        }
        .frame(width: w, height: height)
        .background {
            RoundedRectangle(cornerRadius: w * 0.075, style: .continuous).fill(isBlack ? grey(0.17) : grey(0.86))
                .overlay { RoundedRectangle(cornerRadius: w * 0.075, style: .continuous).strokeBorder(isBlack ? grey(0.38) : grey(0.98), lineWidth: max(1, w * 0.008)) }
                .overlay { RoundedRectangle(cornerRadius: w * 0.075, style: .continuous).stroke(grey(isBlack ? 0 : 0.55), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.22), radius: w * 0.05, y: w * 0.03)
        }
        .accessibilityHidden(true)
    }

    private var screenGlass: some View {
        ZStack {
            RoundedRectangle(cornerRadius: w * 0.025, style: .continuous).fill(grey(0.04))
            screen
                .frame(width: PodScreen.size.width, height: PodScreen.size.height)
                .background(isOn ? Color.white : grey(0.1))
                .environment(\.colorScheme, .light)
                .clipShape(.rect(cornerRadius: 3))
                .scaleEffect(w * 0.8 / PodScreen.size.width)
                .frame(width: w * 0.8, height: w * 0.6)
        }
        .frame(width: w * 0.85, height: w * 0.65)
    }

    private var wheel: some View {
        let d = w * 0.64, ink = isBlack ? grey(0.85) : grey(0.5)
        return ZStack {
            Circle().fill(isBlack ? grey(0.09) : grey(0.97))
            Circle().strokeBorder(isBlack ? grey(0.24) : grey(0.78), lineWidth: 0.75)
            Circle().fill(isBlack ? grey(0.17) : grey(0.86)).frame(width: d * 0.36)
            Circle().strokeBorder(isBlack ? grey(0.27) : grey(0.74), lineWidth: 0.75).frame(width: d * 0.36)
            Text("MENU").font(.system(size: d * 0.075, weight: .bold)).offset(y: -d * 0.39)
            Image(systemName: "backward.end.alt.fill").font(.system(size: d * 0.065)).offset(x: -d * 0.39)
            Image(systemName: "forward.end.alt.fill").font(.system(size: d * 0.065)).offset(x: d * 0.39)
            Image(systemName: "playpause.fill").font(.system(size: d * 0.065)).offset(y: d * 0.39)
        }
        .foregroundStyle(ink).frame(width: d, height: d)
    }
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
