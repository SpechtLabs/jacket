import Foundation

/// The presorted lists behind the iPod's browse menus (objects 52 and 53 of the master playlist).
enum SortedIndex: UInt32, CaseIterable {
    case title = 3, artist = 5, album = 4, genre = 7, composer = 18

    /// A name as the menus order it: without case and accents, "The Beatles" under B, letters before digits and signs.
    struct Name: Comparable {
        /// First character as the jump table shows it; "0" stands for everything that isn't a letter.
        let letter: UInt16
        private let rank: Int
        private let folded: [UInt16]

        init(_ text: String, sortText: String = "") {
            var t = (sortText.isEmpty ? text : sortText).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
                .trimmingCharacters(in: .whitespaces)
            if sortText.isEmpty, t.hasPrefix("the "), t.utf16.count > 4 { t = String(t.dropFirst(4)) }
            folded = Array(t.utf16)
            if let c = t.unicodeScalars.first, c.properties.isAlphabetic, let u = String(c).uppercased().utf16.first {
                letter = u
                rank = Int(u)
            } else {
                letter = 0x30
                rank = Int.max
            }
        }
        static func < (a: Name, b: Name) -> Bool {
            if a.rank != b.rank { return a.rank < b.rank }
            if a.folded == b.folded { return false }
            return a.folded.lexicographicallyPrecedes(b.folded)
        }
    }

    private struct Keys {
        let title, artist, album, albumOwner, genre, composer: Name
        let albumID: UInt32
        let disc, track: UInt32
        init(_ t: Track) {
            let g = t.tags
            title = Name(g.title, sortText: g.sortTitle)
            artist = Name(g.artist, sortText: g.sortArtist)
            album = Name(g.album, sortText: g.sortAlbum)
            albumOwner = g.albumArtist.isEmpty ? (g.isCompilation ? Name("") : artist) : Name(g.albumArtist, sortText: g.sortAlbumArtist)
            genre = Name(g.genre)
            composer = Name(g.composer, sortText: g.sortComposer)
            albumID = t.albumID
            disc = UInt32(max(g.discNumber, 1)); track = UInt32(g.trackNumber)
        }
    }

    /// All index and jump table objects for these tracks, in the order the master playlist lists them.
    static func objects(for tracks: [Track]) -> [DataObject] {
        guard !tracks.isEmpty else { return [] }
        let keys = tracks.map(Keys.init)
        // Every album stays in one piece in the album list, even when its tracks disagree about sort names:
        // its first track speaks for all. A split album shows up twice on the iPod.
        var speaker: [UInt32: Int] = [:]
        for i in keys.indices {
            guard let s = speaker[keys[i].albumID] else { speaker[keys[i].albumID] = i; continue }
            if (keys[i].disc, keys[i].track) < (keys[s].disc, keys[s].track) { speaker[keys[i].albumID] = i }
        }

        func byAlbum(_ a: Int, _ b: Int) -> Bool? {
            if keys[a].albumID != keys[b].albumID {
                let x = keys[speaker[keys[a].albumID]!], y = keys[speaker[keys[b].albumID]!]
                if x.album != y.album { return x.album < y.album }
                if x.albumOwner != y.albumOwner { return x.albumOwner < y.albumOwner }
                return x.albumID < y.albumID
            }
            if keys[a].disc != keys[b].disc { return keys[a].disc < keys[b].disc }
            if keys[a].track != keys[b].track { return keys[a].track < keys[b].track }
            return nil
        }
        func byName(_ path: KeyPath<Keys, Name>, _ a: Int, _ b: Int) -> Bool? {
            let x = keys[a][keyPath: path], y = keys[b][keyPath: path]
            return x == y ? nil : x < y
        }

        return allCases.flatMap { index -> [DataObject] in
            let main: KeyPath<Keys, Name> = switch index {
            case .title: \.title
            case .artist: \.artist
            case .album: \.album
            case .genre: \.genre
            case .composer: \.composer
            }
            let order = keys.indices.sorted { a, b in
                let decision: Bool? = switch index {
                case .title: byName(\.title, a, b)
                case .composer: byName(\.composer, a, b) ?? byName(\.title, a, b)
                case .album: byAlbum(a, b) ?? byName(\.title, a, b)
                case .artist: byName(\.artist, a, b) ?? byAlbum(a, b) ?? byName(\.title, a, b)
                case .genre: byName(\.genre, a, b) ?? byName(\.artist, a, b) ?? byAlbum(a, b) ?? byName(\.title, a, b)
                }
                return decision ?? (a < b)
            }
            let letters = order.map { index == .album ? keys[speaker[keys[$0].albumID]!].album.letter : keys[$0][keyPath: main].letter }

            var list = [UInt8](repeating: 0, count: 48 + 4 * order.count)
            list.set32(index.rawValue, at: 0)
            list.set32(UInt32(order.count), at: 4)
            for (i, n) in order.enumerated() { list.set32(UInt32(n), at: 48 + 4 * i) }

            var runs: [(letter: UInt16, start: Int, count: Int)] = []
            for (i, l) in letters.enumerated() {
                if runs.last?.letter == l { runs[runs.count - 1].count += 1 } else { runs.append((l, i, 1)) }
            }
            var jumps = [UInt8](repeating: 0, count: 16 + 12 * runs.count)
            jumps.set32(index.rawValue, at: 0)
            jumps.set32(UInt32(runs.count), at: 4)
            for (i, run) in runs.enumerated() {
                jumps.set32(UInt32(run.letter), at: 16 + 12 * i)
                jumps.set32(UInt32(run.start), at: 20 + 12 * i)
                jumps.set32(UInt32(run.count), at: 24 + 12 * i)
            }
            return [.raw(DataObject.Kind.sortedIndex, body: list), .raw(DataObject.Kind.jumpTable, body: jumps)]
        }
    }
}
