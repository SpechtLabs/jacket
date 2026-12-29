import PodDB

/// The iPods that show up as a disk, by generation.
public enum PodGeneration: String, Sendable, Codable, Hashable, CaseIterable {
    case first, second, third, fourth, photo, video5, video55, classic
    case mini1, mini2
    case nano1, nano2, nano3, nano4, nano5, nano6, nano7
    case shuffle1, shuffle2, shuffle3, shuffle4

    public var name: String {
        switch self {
        case .first: "iPod (1st generation)"
        case .second: "iPod (2nd generation)"
        case .third: "iPod (3rd generation)"
        case .fourth: "iPod (4th generation)"
        case .photo: "iPod photo"
        case .video5: "iPod (5th generation)"
        case .video55: "iPod (5th generation, late 2006)"
        case .classic: "iPod classic"
        case .mini1: "iPod mini"
        case .mini2: "iPod mini (2nd generation)"
        case .nano1: "iPod nano (1st generation)"
        case .nano2: "iPod nano (2nd generation)"
        case .nano3: "iPod nano (3rd generation)"
        case .nano4: "iPod nano (4th generation)"
        case .nano5: "iPod nano (5th generation)"
        case .nano6: "iPod nano (6th generation)"
        case .nano7: "iPod nano (7th generation)"
        case .shuffle1: "iPod shuffle (1st generation)"
        case .shuffle2: "iPod shuffle (2nd generation)"
        case .shuffle3: "iPod shuffle (3rd generation)"
        case .shuffle4: "iPod shuffle (4th generation)"
        }
    }

    // MARK: Recognising it

    /// Order numbers without their first letter.
    private static let modelNumbers: [PodGeneration: String] = [
        .first: "8513 8541 8697 8709",
        .second: "8737 8738 8740 8741",
        .third: "8946 8948 8976 9244 9245 9460",
        .fourth: "9268 9282 9787 E436",
        .photo: "9585 9586 9829 9830 A079 A127 S492",
        .mini1: "9160 9434 9435 9436 9437",
        .mini2: "9800 9801 9802 9803 9804 9805 9806 9807",
        .video5: "A002 A003 A146 A147 A452",
        .video55: "A444 A446 A448 A450 A664",
        .classic: "B029 B145 B147 B150 B562 B565 C293 C297",
        .nano1: "A004 A005 A099 A107 A350 A352",
        .nano2: "A426 A428 A477 A487 A489 A497 A725 A726",
        .nano3: "A978 A980 B249 B253 B257 B261",
        .nano4: "B480 B598 B651 B654 B657 B660 B663 B666 B732 B735 B739 B742 B745 B748 B751 B754 B903 B905 B907 B909 B911 B913 B915 B917 B918",
        .nano5: "C027 C031 C034 C037 C040 C043 C046 C049 C050 C060 C062 C064 C066 C068 C070 C072 C074 C075",
        .nano6: "C525 C526 C688 C689 C690 C691 C692 C693 C694 C695 C696 C697 C698 C699",
        .shuffle1: "9724 9725",
        .shuffle2: "A546 A947 A949 A951 A953 B225 B227 B228 B229 B231 B233 B518 B520 B522 B524 B526 C167",
        .shuffle3: "B867 C164 C303 C306 C307 C323 C328 C331 C381 C384 C387",
        .shuffle4: "C584 C585 C749 C750 C751",
    ]
    private static let byModelNumber = Dictionary(uniqueKeysWithValues: modelNumbers.flatMap { g, list in list.split(separator: " ").map { (String($0), g) } })

    /// Which ones a USB product number can stand for. Those that share a number also need the same from jacket.
    private static let byProduct: [Int: [PodGeneration]] = [
        0x1201: [.third], 0x1203: [.fourth], 0x1204: [.photo], 0x1205: [.mini1, .mini2], 0x1209: [.video5, .video55], 0x120A: [.nano1],
        0x1260: [.nano2], 0x1261: [.classic], 0x1262: [.nano3], 0x1263: [.nano4], 0x1265: [.nano5], 0x1266: [.nano6], 0x1267: [.nano7],
        0x1300: [.shuffle1], 0x1301: [.shuffle2], 0x1302: [.shuffle3], 0x1303: [.shuffle4],
    ]

    /// Sources read these differently, so only the number on the disk helps.
    private static let disputedProducts: Set<Int> = [0x1202, 0x1206, 0x1207, 0x1208]

    init?(modelNumber: String) {
        guard let g = Self.byModelNumber[modelNumber] else { return nil }
        self = g
    }

    /// Nil if the device and the number on its disk contradict each other, or say too little.
    init?(product: Int, modelNumber: String?) {
        let written = modelNumber.flatMap(Self.init(modelNumber:))
        guard let possible = Self.byProduct[product] else {
            guard Self.disputedProducts.contains(product), let written else { return nil }
            self = written
            return
        }
        // Every classic has this product number and nothing else does. Its disk may well hold a copied file.
        if possible == [.classic] { self = .classic; return }
        guard let written else { self = possible[0]; return }
        guard possible.contains(written) else { return nil }
        self = written
    }
}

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

extension PodGeneration {
    /// Why jacket can't write to a model.
    public enum Obstacle: Sendable, Hashable {
        /// Only has FireWire, which macOS 26 doesn't support.
        case fireWireOnly
        /// Checks a signature that can't be made from public knowledge alone.
        case closedSignature
        /// macOS was seen emptying one that another program had filled.
        case emptiedByMacOS
    }

    /// Nil if jacket can write to it.
    public var obstacle: Obstacle? {
        switch self {
        case .first, .second: .fireWireOnly
        case .nano5, .nano6, .nano7: .closedSignature
        case .shuffle1, .shuffle2, .shuffle3, .shuffle4: .emptiedByMacOS
        default: nil
        }
    }

    /// Says why jacket doesn't write to it.
    public var refusal: String {
        switch obstacle {
        case .fireWireOnly: "The \(name) syncs over FireWire only, which macOS no longer supports."
        case .closedSignature: "The \(name) only accepts a music database with a signature that jacket can't make."
        case .emptiedByMacOS: "jacket doesn't fill the \(name). macOS was seen deleting every song from a shuffle that another app had filled, and jacket can't prevent that."
        case nil: "jacket can't write to the \(name)."
        }
    }

    /// Nil if jacket can't write to it; ``obstacle`` says why. Sources are in docs/reference/ipods.md.
    public var capabilities: PodCapabilities? {
        func size(_ id: UInt32, _ side: Int, _ bytesPerRow: Int? = nil) -> ArtworkFormat { ArtworkFormat(id: id, side: side, bytesPerRow: bytesPerRow) }
        switch self {
        case .classic: return PodCapabilities(signature: .hash58, artwork: ArtworkFormat.classic, sharesArtwork: true, isExperimental: false)
        case .third, .fourth, .mini1, .mini2: return PodCapabilities(signature: .none, artwork: [], sharesArtwork: false)
        case .photo: return PodCapabilities(signature: .none, artwork: [size(1016, 140), size(1017, 56)], sharesArtwork: false)
        case .video5, .video55: return PodCapabilities(signature: .none, artwork: [size(1028, 100), size(1029, 200)], sharesArtwork: false)
        case .nano1, .nano2: return PodCapabilities(signature: .none, artwork: [size(1027, 100), size(1031, 42)], sharesArtwork: false)
        case .nano3: return PodCapabilities(signature: .hash58, artwork: [size(1055, 128), size(1060, 320), size(1061, 55), size(1068, 128)], sharesArtwork: true)
        case .nano4: return PodCapabilities(signature: .hash58, artwork: [size(1055, 128), size(1068, 128), size(1071, 240), size(1074, 50), size(1078, 80), size(1084, 240)], sharesArtwork: true)
        case .first, .second, .nano5, .nano6, .nano7, .shuffle1, .shuffle2, .shuffle3, .shuffle4: return nil
        }
    }
}
