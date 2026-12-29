import PodDB

/// What an iPod needs from jacket. Everything in which the models differ is here.
public struct PodCapabilities: Sendable, Hashable {
    public enum Signature: Sendable, Hashable {
        /// The iPod doesn't check.
        case none
        case hash58

        /// Whether a database is signed the way this iPod wants it. Throws if it's signed in another one.
        public func isValid(on database: [UInt8], for guid: FireWireGUID) throws -> Bool {
            switch self {
            case .hash58: return try Hash58.verify(database, guid: guid)
            case .none:
                let scheme = try MusicDatabase.signatureScheme(of: database)
                guard scheme == 0 else { throw PodDBError.unsupportedSignature(scheme: scheme) }
                return true
            }
        }
        /// For ``MusicDatabase/serialized(signedFor:)``.
        public func signer(_ guid: FireWireGUID) -> FireWireGUID? { self == .none ? nil : guid }
    }

    public var signature: Signature
    /// Sizes of the covers. Empty if the iPod shows none.
    public var artwork: [ArtworkFormat]
    /// Whether several songs can point at one picture. The others need a picture for every song.
    public var sharesArtwork: Bool
    /// Worked out from descriptions and compared with libgpod, but never tried on a device.
    public var isExperimental = true

    /// Bytes of cover that every song brings along. 0 if songs share them: then it hardly counts.
    public var artworkBytesPerTrack: Int { sharesArtwork ? 0 : artwork.reduce(0) { $0 + $1.byteCount } }
}

extension PodModel.Generation {
    /// Why jacket can't write to a model.
    public enum Obstacle: Sendable, Hashable {
        /// Only has FireWire, which macOS 26 doesn't support.
        case fireWireOnly
        /// Checks a signature that can't be made from public knowledge alone.
        case closedSignature
        /// There is one report of macOS emptying a shuffle that another program had filled.
        case emptiedByMacOS
    }

    /// Nil if jacket can write to it, or doesn't know which one it is.
    public var obstacle: Obstacle? {
        switch self {
        case .first, .second, .firstOrSecond: .fireWireOnly
        case .nano5, .nano6, .nano7: .closedSignature
        case .shuffle1, .shuffle2, .shuffle3, .shuffle4: .emptiedByMacOS
        default: nil
        }
    }

    /// Says why jacket doesn't write to it.
    public var refusal: String {
        let name = PodModel(self).name
        return switch obstacle {
        case .fireWireOnly: "The \(name) syncs over FireWire only, which macOS no longer supports."
        case .closedSignature: "The \(name) only accepts a music database with a signature that jacket can't make."
        case .emptiedByMacOS: "jacket doesn't write to the \(name) yet. There's a report of macOS removing the songs that another app had put on a shuffle, and nobody has tested how to prevent it."
        case nil: "jacket can't write to the \(name)."
        }
    }

    /// Nil if jacket can't write to it; ``obstacle`` says why. Sources are in docs/reference/ipods.md.
    public var capabilities: PodCapabilities? {
        func size(_ id: UInt32, _ side: Int, _ bytesPerRow: Int? = nil) -> ArtworkFormat { ArtworkFormat(id: id, side: side, bytesPerRow: bytesPerRow) }
        switch self {
        case .classic2007, .classic2008, .classic2009, .classicAny: return PodCapabilities(signature: .hash58, artwork: ArtworkFormat.classic, sharesArtwork: true, isExperimental: false)
        case .third, .fourth, .mini1, .mini2, .miniAny: return PodCapabilities(signature: .none, artwork: [], sharesArtwork: false)
        case .photo: return PodCapabilities(signature: .none, artwork: [size(1016, 140), size(1017, 56)], sharesArtwork: false)
        case .fifth, .fifthLate, .fifthAny: return PodCapabilities(signature: .none, artwork: [size(1028, 100), size(1029, 200)], sharesArtwork: false)
        case .nano1, .nano2: return PodCapabilities(signature: .none, artwork: [size(1027, 100), size(1031, 42)], sharesArtwork: false)
        case .nano3: return PodCapabilities(signature: .hash58, artwork: [size(1055, 128), size(1060, 320), size(1061, 55), size(1068, 128)], sharesArtwork: true)
        case .nano4: return PodCapabilities(signature: .hash58, artwork: [size(1055, 128), size(1068, 128), size(1071, 240), size(1074, 50), size(1078, 80), size(1084, 240)], sharesArtwork: true)
        case .unknown, .first, .second, .firstOrSecond, .nano5, .nano6, .nano7, .shuffle1, .shuffle2, .shuffle3, .shuffle4: return nil
        }
    }
}
