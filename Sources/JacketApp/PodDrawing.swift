import JacketModel
import SwiftUI

/// An iPod, drawn from its ``PodLook``.
struct PodDrawing<Screen: View>: View {
    let look: PodLook
    /// Points per millimetre.
    let scale: Double
    var isOn = true
    @ViewBuilder var screen: Screen

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(look.top, id: \.lowerBound) { r in
                place(RoundedRectangle(cornerRadius: 0.4 * scale).fill(Color(paint: look.front)).overlay { RoundedRectangle(cornerRadius: 0.4 * scale).fill(.black.opacity(0.25)) },
                      CGRect(x: r.lowerBound, y: -0.8, width: r.upperBound - r.lowerBound, height: 1.6))
            }
            casing
            if let window = look.window, let lit = look.screen {
                let glass = RoundedRectangle(cornerRadius: look.windowCorner * scale, style: .continuous)
                place(glass.fill(Color(paint: look.glass)).overlay { glass.stroke(.black.opacity(0.25), lineWidth: 0.5) }, window)
                place(display(lit), lit)
            }
            controls
        }
        .frame(width: look.size.width * scale, height: look.size.height * scale, alignment: .topLeading)
        .compositingGroup()
        .shadow(color: .black.opacity(0.22), radius: 3 * scale, y: 1.8 * scale)
    }

    private func place(_ view: some View, _ r: CGRect) -> some View {
        view.frame(width: r.width * scale, height: r.height * scale).offset(x: r.minX * scale, y: r.minY * scale)
    }

    private var casing: some View {
        let shape = RoundedRectangle(cornerRadius: look.corner * scale, style: .continuous)
        return shape.fill(Color(paint: look.front))
            .overlay {
                switch look.shape {
                case .plate: shape.strokeBorder(Color(paint: look.edge), lineWidth: max(1, 0.5 * scale))
                // Metal that bends away to both sides.
                case .tube: shape.fill(LinearGradient(stops: [.init(color: .black.opacity(0.3), location: 0), .init(color: .white.opacity(0.22), location: 0.05), .init(color: .clear, location: 0.13),
                                                              .init(color: .clear, location: 0.87), .init(color: .white.opacity(0.16), location: 0.95), .init(color: .black.opacity(0.3), location: 1)], startPoint: .leading, endPoint: .trailing))
                    .overlay { shape.strokeBorder(Color(paint: look.edge).opacity(0.4), lineWidth: max(0.75, 0.2 * scale)) }
                }
            }
            .overlay { shape.stroke(Color.black.opacity(0.45), lineWidth: 0.5) }
            .overlay(alignment: .top) { if let seam = look.seam { Rectangle().fill(.black.opacity(0.16)).frame(height: 0.75).offset(y: seam * scale) } }
    }

    private func display(_ r: CGRect) -> some View {
        let canvas = look.canvas, isMonochrome = look.display == .monochrome
        return screen
            .frame(width: canvas.width, height: canvas.height)
            .background(isOn ? Color.white : Color(white: isMonochrome ? 0.6 : 0.1))
            .environment(\.colorScheme, .light)
            .grayscale(isMonochrome ? 1 : 0)
            // The old displays: dark grey on a pale green grey.
            .overlay { if isMonochrome { Color(red: 0.80, green: 0.85, blue: 0.80).blendMode(.multiply) } }
            .clipShape(.rect(cornerRadius: 2))
            .scaleEffect(r.width * scale / canvas.width)
    }

    private let line = Color.black.opacity(0.18)

    private func disc(_ paint: PodLook.Paint) -> some View { Circle().fill(Color(paint: paint)).strokeBorder(line, lineWidth: 0.75) }

    @ViewBuilder private var controls: some View {
        switch look.controls {
        case .clickWheel(let w): place(clickWheel(w), w.frame)
        case .ring(let w, let scroll): place(ring(w, scroll), w.frame)
        case .row(let y, let diameter, let pitch, let w):
            ForEach(Array(["backward.end.alt.fill", "", "playpause.fill", "forward.end.alt.fill"].enumerated()), id: \.offset) { i, name in
                let d = diameter * scale
                place(ZStack {
                    disc(look.wheel)
                    if name.isEmpty { Text("MENU").font(.system(size: d * 0.23, weight: .bold)) } else { Image(systemName: name).font(.system(size: d * 0.28)) }
                }.foregroundStyle(Color(paint: look.sign)), CGRect(x: look.size.width / 2 + (Double(i) - 1.5) * pitch - diameter / 2, y: y - diameter / 2, width: diameter, height: diameter))
            }
            place(ZStack { disc(look.wheel); disc(look.button).frame(width: w.button * scale) }, w.frame)
        case .pad(let w): place(pad(w), w.frame)
        case .home(let w):
            place(ZStack { disc(look.wheel); Circle().strokeBorder(Color(paint: look.sign), lineWidth: 0.4 * scale).frame(width: w.button * scale) }, w.frame)
        case .clip(let r):
            let shape = RoundedRectangle(cornerRadius: 1.6 * scale, style: .continuous)
            place(shape.fill(Color(paint: look.wheel)).overlay { shape.strokeBorder(.white.opacity(0.9), lineWidth: 0.3 * scale) }.overlay { shape.stroke(.black.opacity(0.4), lineWidth: 0.5) }
                .overlay(alignment: .top) { Capsule().fill(Color(paint: look.button)).frame(width: r.width * 0.72 * scale, height: 1.5 * scale).padding(.top, 1.3 * scale) }, r)
        case .none: EmptyView()
        }
    }

    private func signs(_ d: Double, at part: Double, size: Double = 0.065, top: some View, bottom: some View) -> some View {
        ZStack {
            top.offset(y: -d * part)
            Image(systemName: "backward.end.alt.fill").font(.system(size: d * size)).offset(x: -d * part)
            Image(systemName: "forward.end.alt.fill").font(.system(size: d * size)).offset(x: d * part)
            bottom.offset(y: d * part)
        }.foregroundStyle(Color(paint: look.sign))
    }

    private func clickWheel(_ w: PodLook.Wheel) -> some View {
        let d = w.diameter * scale
        return ZStack {
            disc(look.wheel)
            disc(look.button).frame(width: w.button * scale)
            signs(d, at: 0.4, top: Text("MENU").font(.system(size: d * 0.078, weight: .bold)), bottom: Image(systemName: "playpause.fill").font(.system(size: d * 0.065)))
        }
    }

    private func ring(_ w: PodLook.Wheel, _ scroll: Double) -> some View {
        let d = w.diameter * scale
        return ZStack {
            disc(look.wheel)
            // The gaps between the four buttons.
            ForEach([45.0, 135], id: \.self) { Rectangle().fill(line).frame(width: d, height: 0.75).rotationEffect(.degrees($0)) }
            disc(look.button).frame(width: scroll * scale)
            disc(look.wheel).frame(width: w.button * scale)
            signs(d, at: 0.448, size: 0.036, top: Text("menu").font(.system(size: d * 0.046, weight: .semibold)), bottom: Image(systemName: "playpause.fill").font(.system(size: d * 0.036)))
        }
    }

    private func pad(_ w: PodLook.Wheel) -> some View {
        let d = w.diameter * scale, at = (w.diameter + w.button) / 4 / w.diameter
        func bold(_ name: String, _ size: Double) -> some View { Image(systemName: name).font(.system(size: d * size, weight: .bold)) }
        return ZStack {
            disc(look.wheel)
            disc(look.button).frame(width: w.button * scale)
            signs(d, at: at, top: bold("plus", 0.085), bottom: bold("minus", 0.085))
            bold("playpause.fill", 0.13).foregroundStyle(Color(paint: look.playSign))
        }
    }
}

extension Color {
    init(paint: PodLook.Paint) { self.init(.sRGB, red: Double(paint >> 16 & 255) / 255, green: Double(paint >> 8 & 255) / 255, blue: Double(paint & 255) / 255) }
}

/// What's on the iPod's little screen. It fits itself into wide, square and tall ones.
struct PodScreen: View {
    let size: CGSize
    private var isTall: Bool { size.height > size.width }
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
        case .unreadable, .refused, .unsupported: message("lock", "Not touched", nil)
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
            if model.changeCount == 0, let n = model.playsToSend {
                let count = n.plays > 0 ? n.plays : n.ratings
                big(count.formatted(.number.locale(Wording.locale)), (n.plays > 0 ? "play" : "rating") + (count == 1 ? "" : "s"), nil)
            } else { big(model.changeCount.formatted(.number.locale(Wording.locale)), model.changeCount == 1 ? "change" : "changes", nil) }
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
            let layout = isTall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 14))
            layout {
                if let t = model.currentTrack {
                    Cover(albumID: t.albumID, size: isTall ? 150 : 108, model: model, corner: 3).id(t.albumID).transition(.opacity)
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
    /// As wide as a big iPod would be.
    let width: Double, isIn: Bool
    var isSmall = false
    private var part: Double { isSmall ? 0.42 : 1 }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 1.5).fill(Color(white: 0.62)).frame(width: width * 0.25 * part, height: width * 0.035)
            RoundedRectangle(cornerRadius: width * 0.02).fill(Color(white: 0.96)).stroke(Color(white: 0.6), lineWidth: 0.75).frame(width: width * 0.32 * part, height: width * 0.09)
            Rectangle().fill(Color(white: 0.96)).stroke(Color(white: 0.6), lineWidth: 0.75).frame(width: width * 0.035, height: width * 0.14)
        }
        .phaseAnimator(reduceMotion || isIn ? [0.0] : [0.0, 1.0]) { view, up in view.offset(y: up == 1 ? -width * 0.035 : 0) } animation: { _ in .easeInOut(duration: 1.3) }
        .accessibilityHidden(true)
    }
}
