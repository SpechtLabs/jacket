import AppKit
import JacketModel
import SwiftUI

/// The one colour of the app: what the next sync changes. Picked so that it reads as text on the window (at least
/// 4.5:1) and carries a label of ``onAccent`` as a fill.
extension Color {
    static let jacketAccent = dynamic("JacketAccent", light: 0xC24600, dark: 0xFF8A47, lightContrast: 0x9C3800, darkContrast: 0xFFA870)
    static let onAccent = dynamic("JacketOnAccent", light: 0xFFFFFF, dark: 0x000000, lightContrast: 0xFFFFFF, darkContrast: 0x000000)

    private static func dynamic(_ name: String, light: Int, dark: Int, lightContrast: Int, darkContrast: Int) -> Color {
        Color(nsColor: NSColor(name: name) { appearance in
            let hex = switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .darkAqua: dark
            case .accessibilityHighContrastAqua: lightContrast
            case .accessibilityHighContrastDarkAqua: darkContrast
            default: light
            }
            return NSColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: 1)
        })
    }
}

/// Plus, minus and tilde for what the next sync does. Never colour alone: the sign has a shape and a spoken text.
struct ChangeMarks: View {
    let changes: [ChangeSection], words: String
    var body: some View {
        if !changes.isEmpty {
            HStack(spacing: 3) {
                ForEach(changes) { c in
                    c.mark(9).foregroundStyle(Color.onAccent)
                        .frame(width: 15, height: 15).background(Color.jacketAccent, in: .circle)
                }
            }
            .help(words).accessibilityElement(children: .ignore).accessibilityLabel(words)
        }
    }
}

extension ChangeSection {
    /// The sign as a picture of even weight; there's no symbol for the tilde.
    @ViewBuilder func mark(_ size: Double) -> some View {
        switch self {
        case .add: Image(systemName: "plus").font(.system(size: size, weight: .heavy))
        case .remove: Image(systemName: "minus").font(.system(size: size, weight: .heavy))
        case .update: Text(verbatim: "~").font(.system(size: size * 1.5, weight: .heavy)).fixedSize()
        }
    }
}

/// Small versions of covers, kept while the app runs. Files are read and scaled off the main thread, a few at a time.
@MainActor final class Covers {
    static let shared = Covers()
    private let cache = NSCache<NSString, NSImage>()
    private var isMissing: Set<String> = []
    private var running = 0, waiting: [CheckedContinuation<Void, Never>] = []

    init() { cache.totalCostLimit = 192 << 20 }

    func cached(_ id: String, _ size: Int) -> NSImage? { cache.object(forKey: "\(size):\(id)" as NSString) }

    func load(_ album: Album, _ size: Int, _ model: AppModel) async -> NSImage? {
        let mark = album.tracks.lazy.compactMap(\.cover).first?.sha256 ?? ""
        if let c = cached(album.id + mark, size) { return c }
        guard !mark.isEmpty, !isMissing.contains(album.id + mark), let track = album.tracks.first(where: { $0.cover != nil }) else { return nil }
        if running >= 6 { await withCheckedContinuation { waiting.append($0) } } else { running += 1 }
        defer { if waiting.isEmpty { running -= 1 } else { waiting.removeLast().resume() } }
        // Scrolled past in the meantime.
        if Task.isCancelled { return nil }
        guard let data = await model.cover(track) else { isMissing.insert(album.id + mark); return nil }
        let small = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let s = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                              kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: size * 2] as CFDictionary)
        }.value
        guard let small else { isMissing.insert(album.id + mark); return nil }
        let image = NSImage(cgImage: small, size: NSSize(width: Double(small.width) / 2, height: Double(small.height) / 2))
        cache.setObject(image, forKey: "\(size):\(album.id)\(mark)" as NSString, cost: small.bytesPerRow * small.height)
        return image
    }
}

/// An album's cover. The model is handed over because table cells don't get the objects in the environment.
struct Cover: View {
    let albumID: String, size: Int, model: AppModel
    var corner: Double?
    @State private var image: NSImage?
    @State private var shownID = ""

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image, shownID == albumID { Image(nsImage: image).resizable().scaledToFill() } else {
                Image(systemName: "music.note").font(.system(size: Double(size) * 0.36, weight: .light)).foregroundStyle(.tertiary)
            }
        }
        .frame(width: Double(size), height: Double(size))
        .clipShape(.rect(cornerRadius: corner ?? (size > 100 ? 8 : size > 30 ? 5 : 3)))
        .accessibilityHidden(true)
        .task(id: albumID) {
            guard let album = model.catalog.album(albumID) else { image = nil; shownID = albumID; return }
            let found = await Covers.shared.load(album, size, model)
            if !Task.isCancelled { image = found; shownID = albumID }
        }
    }
}
