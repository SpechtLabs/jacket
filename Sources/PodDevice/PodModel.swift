import Foundation

/// Which iPod something is, as far as it can be told: generation, case colour and capacity.
///
/// It only says what the thing is. Whether jacket may write to it is decided by ``WriteAccess`` alone.
public struct PodModel: Sendable, Hashable, Codable {
    public enum Generation: String, Sendable, Hashable, Codable, CaseIterable {
        case first, second, third, fourth
        /// The fourth generation with a colour screen, sold as "iPod photo" and "iPod with color display".
        case photo
        /// The fifth generation, also called "video", and its late 2006 revision (5.5).
        case fifth, fifthLate
        case classic2007, classic2008, classic2009
        case mini1, mini2
        case nano1, nano2, nano3, nano4, nano5, nano6, nano7
        case shuffle1, shuffle2, shuffle3, shuffle4
        /// The family is certain, the generation isn't: the USB product number is shared.
        case firstOrSecond, fifthAny, classicAny, miniAny
        /// Not known, or the sources contradict each other.
        case unknown
    }

    public enum Family: String, Sendable, Hashable, Codable, CaseIterable { case iPod, classic, mini, nano, shuffle, unknown }

    public enum Colour: String, Sendable, Hashable, Codable, CaseIterable {
        case white, silver, black, graphite, slate, spaceGray, steel, gold, red, pink, purple, blue, green, yellow, orange
        /// The U2 edition: black with a red wheel.
        case u2
    }

    /// A case colour as it was sold. Some generations got a new range under the same names, so the year can matter.
    public struct Finish: Sendable, Hashable, Codable, CustomStringConvertible {
        public var colour: Colour, year: Int?
        public init(_ colour: Colour, year: Int? = nil) { self.colour = colour; self.year = year }
        /// From a ``description``, "blue" or "blue 2015".
        public init?(description: String) {
            let words = description.split(separator: " ")
            guard (1...2).contains(words.count), let colour = Colour(rawValue: String(words[0])) else { return nil }
            self.init(colour, year: words.count == 2 ? Int(words[1]) : nil)
        }
        public var description: String { colour.rawValue + (year.map { " \($0)" } ?? "") }
    }

    /// Where the answer came from, best first.
    public enum Source: String, Sendable, Hashable, Codable {
        /// The order number the iPod has on file.
        case orderNumber
        /// The end of Apple's serial number.
        case serialNumber
        /// Only the USB product number, which knows no colour.
        case usb
        case none
    }

    public var generation: Generation
    /// Nil if not known. ``Generation/finishes`` has the ones it can be.
    public var finish: Finish?
    /// As sold; 0.5 for 512 MB. The disk may have been swapped since.
    public var gigabytes: Double?
    public var source: Source

    public init(_ generation: Generation, _ finish: Finish? = nil, gigabytes: Double? = nil, source: Source = .none) {
        self.generation = generation; self.finish = finish; self.gigabytes = gigabytes; self.source = source
    }

    public static let unknown = PodModel(.unknown)
    public var family: Family { generation.family }
    public var colour: Colour? { finish?.colour }

    /// "nano4", "nano4 blue" or "nano7 blue 2015": a generation and a colour, for the demo. The colour must have been
    /// sold; without a year it's the first of that name.
    public init?(description: String) {
        let words = description.split(separator: " ", maxSplits: 1).map(String.init)
        guard let generation = words.first.flatMap(Generation.init) else { return nil }
        var finish: Finish?
        if words.count > 1 {
            guard let wanted = Finish(description: words[1]), let sold = generation.finishes.first(where: { $0 == wanted || wanted.year == nil && $0.colour == wanted.colour }) else { return nil }
            finish = sold
        }
        self.init(generation, finish, source: finish == nil ? .usb : .orderNumber)
    }

    // MARK: Telling them apart

    /// Tells the iPod from whatever is known about it.
    ///
    /// - Parameters:
    ///   - usbProduct: the USB product number while its disk is mounted.
    ///   - orderNumber: `ModelNumStr`, such as "MC293LL/A", "xC293" or "C293".
    ///   - serialNumber: Apple's serial number, `SerialNumber` in SysInfoExtended. The USB serial number is something
    ///     else: the FireWire GUID.
    ///
    /// The device itself is believed first. An order number or serial number that belongs to another iPod is ignored,
    /// since those files get copied; if the two contradict each other, only what they agree on is kept.
    public static func identify(usbProduct: Int? = nil, orderNumber: String? = nil, serialNumber: String? = nil) -> PodModel {
        let device = usbProduct.map { products[$0] ?? .unknown }
        if device == .unknown { return .unknown }
        func fits(_ m: PodModel) -> Bool { device.map { $0.covers(m.generation) || m.generation.covers($0) } ?? true }
        let order = orderNumber.flatMap(Self.init(orderNumber:)).flatMap { fits($0) ? $0 : nil }
        let serial = serialNumber.flatMap(Self.init(serialNumber:)).flatMap { fits($0) ? $0 : nil }
        guard var out = order ?? serial else { return device.map { PodModel($0, source: .usb) } ?? .unknown }
        if let order, let serial {
            // The order number usually says more; what the serial number says differently is in doubt.
            if !order.generation.covers(serial.generation), !serial.generation.covers(order.generation) {
                return device.map { PodModel($0, source: .usb) } ?? .unknown
            }
            if order.generation.covers(serial.generation) { out.generation = serial.generation }
            out.finish = order.finish == nil || serial.finish == nil || order.finish == serial.finish ? order.finish ?? serial.finish : nil
            out.gigabytes = order.gigabytes == nil || serial.gigabytes == nil || order.gigabytes == serial.gigabytes ? order.gigabytes ?? serial.gigabytes : nil
        }
        if let device, out.generation.covers(device) { out.generation = device }
        return out
    }

    /// From the order number alone.
    public init?(orderNumber: String) {
        guard let number = Self.shortened(orderNumber: orderNumber), let entry = Self.table.byOrderNumber[number] else { return nil }
        self = entry; source = .orderNumber
    }

    /// From Apple's serial number alone: its last characters say which model it is, three in the 11 characters used
    /// until 2010 and four in the 12 used since.
    public init?(serialNumber: String) {
        let serial = serialNumber.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard serial.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        let found: PodModel? = switch serial.count {
        case 11: Self.table.bySerialEnding[String(serial.suffix(3))]
        // The classic was sold until 2014 but kept its old codes, so a longer number may end in one of those.
        case 12: Self.table.bySerialEnding[String(serial.suffix(4))] ?? Self.table.bySerialEnding[String(serial.suffix(3))].flatMap { $0.family == .classic ? $0 : nil }
        default: nil
        }
        guard let found else { return nil }
        self = found; source = .serialNumber
    }

    /// "C293" from "MC293LL/A" or "xC293". The first letter says how it was sold: M new, P engraved, F refurbished, N replaced.
    static func shortened(orderNumber: String) -> String? {
        var rest = Substring(orderNumber.trimmingCharacters(in: .whitespacesAndNewlines))
        if let first = rest.first, first.isLowercase || "MPFN".contains(first) { rest = rest.dropFirst() }
        let number = rest.prefix(4).uppercased()
        return number.count == 4 && number.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) ? number : nil
    }
}

extension PodModel.Generation {
    public var family: PodModel.Family {
        switch self {
        case .first, .second, .third, .fourth, .photo, .fifth, .fifthLate, .firstOrSecond, .fifthAny: .iPod
        case .classic2007, .classic2008, .classic2009, .classicAny: .classic
        case .mini1, .mini2, .miniAny: .mini
        case .nano1, .nano2, .nano3, .nano4, .nano5, .nano6, .nano7: .nano
        case .shuffle1, .shuffle2, .shuffle3, .shuffle4: .shuffle
        case .unknown: .unknown
        }
    }

    /// The generations it can be: itself, or several if only the family is certain. Empty for an unknown iPod.
    public var candidates: [Self] {
        switch self {
        case .firstOrSecond: [.first, .second]
        case .fifthAny: [.fifth, .fifthLate]
        case .classicAny: [.classic2007, .classic2008, .classic2009]
        case .miniAny: [.mini1, .mini2]
        case .unknown: []
        default: [self]
        }
    }

    func covers(_ other: Self) -> Bool { other != .unknown && Set(candidates).isSuperset(of: other.candidates) }

    /// The colours it was sold in, in the order they came out.
    public var finishes: [PodModel.Finish] {
        var out: [PodModel.Finish] = []
        for entry in PodModel.table.entries where candidates.contains(entry.generation) {
            if let finish = entry.finish, !out.contains(finish) { out.append(finish) }
        }
        return out
    }
}

// MARK: - Names

extension PodModel {
    /// "iPod classic 160 GB (late 2009)", "iPod nano 8 GB (4th generation)", and so on, as far as it's known.
    public var name: String {
        let size = gigabytes.map { $0 < 1 ? " \(Int($0 * 1024)) MB" : " \(Int($0)) GB" } ?? ""
        func generation(_ n: String) -> String { " (\(n) generation)" }
        return switch self.generation {
        case .first: "iPod\(size)\(generation("1st"))"
        case .second: "iPod\(size)\(generation("2nd"))"
        case .firstOrSecond: "iPod\(size) (1st or 2nd generation)"
        case .third: "iPod\(size)\(generation("3rd"))"
        case .fourth: "iPod\(size)\(generation("4th"))"
        case .photo: "iPod photo\(size)"
        case .fifth, .fifthAny: "iPod\(size)\(generation("5th"))"
        case .fifthLate: "iPod\(size) (5th generation, late 2006)"
        case .classic2007: "iPod classic\(size) (2007)"
        case .classic2008: "iPod classic\(size) (2008)"
        case .classic2009: "iPod classic\(size) (late 2009)"
        case .classicAny: "iPod classic\(size)"
        case .mini1: "iPod mini\(size)\(generation("1st"))"
        case .mini2: "iPod mini\(size)\(generation("2nd"))"
        case .miniAny: "iPod mini\(size)"
        case .nano1: "iPod nano\(size)\(generation("1st"))"
        case .nano2: "iPod nano\(size)\(generation("2nd"))"
        case .nano3: "iPod nano\(size)\(generation("3rd"))"
        case .nano4: "iPod nano\(size)\(generation("4th"))"
        case .nano5: "iPod nano\(size)\(generation("5th"))"
        case .nano6: "iPod nano\(size)\(generation("6th"))"
        case .nano7: "iPod nano\(size)\(generation("7th"))"
        case .shuffle1: "iPod shuffle\(size)\(generation("1st"))"
        case .shuffle2: "iPod shuffle\(size)\(generation("2nd"))"
        case .shuffle3: "iPod shuffle\(size)\(generation("3rd"))"
        case .shuffle4: "iPod shuffle\(size)\(generation("4th"))"
        case .unknown: "iPod"
        }
    }
}

extension PodModel.Colour {
    /// As in "a black iPod".
    public var name: String {
        switch self {
        case .spaceGray: "space gray"
        case .steel: "stainless steel"
        case .u2: "black and red, U2 edition"
        default: rawValue
        }
    }
}

// MARK: - The tables

/* Where the facts are from, all read on 29 December 2026:

   USB product numbers: The Apple Wiki, "USB Product IDs", and usb.ids of the Linux USB project. The two say different
   things about 1202 ("1st and 2nd generation" and "2G"), so it stays open. 1302 and 1303 aren't in the wiki; they're
   from usb.ids and podkit's list of devices. 1206 to 1208 have only nicknames in usb.ids and are left out. The numbers
   an iPod has while it restores aren't here, since it has no disk then.

   Order numbers, colours and capacities: The Apple Wiki, "Models/iPod", compared with the specification pages of
   EveryMac.com, which also gave MA899. The U2 edition of 2004 has 20 GB there and in Wikipedia, 25 GB in the wiki.

   Serial number endings: The Apple Wiki, whose list comes from iTunes, compared with endings that owners reported in the
   J. River forum (topic 36033), with Apple's page 103823 for the nano and shuffle, and with several open source tools.
   Where they give one ending to different models, only what they have in common is here:
     WEE: a black 30 GB one of 2005 or of late 2006.   YX7, YX8, YX9: a second shuffle, colour open.
     V9V: a U2 edition of 2004 or of 2006, so it's left out. */
extension PodModel {
    /// Product numbers in disk mode. The iPod touch isn't a disk and isn't here.
    static let products: [Int: Generation] = [
        0x1202: .firstOrSecond, 0x1201: .third, 0x1203: .fourth, 0x1204: .photo, 0x1209: .fifthAny, 0x1261: .classicAny,
        0x1205: .miniAny,
        0x120A: .nano1, 0x1260: .nano2, 0x1262: .nano3, 0x1263: .nano4, 0x1265: .nano5, 0x1266: .nano6, 0x1267: .nano7,
        0x1300: .shuffle1, 0x1301: .shuffle2, 0x1302: .shuffle3, 0x1303: .shuffle4,
    ]

    struct Table {
        var entries: [PodModel] = [], byOrderNumber: [String: PodModel] = [:], bySerialEnding: [String: PodModel] = [:]
        /// Lines or codes that don't make sense; the tests want none.
        var mistakes: [String] = []

        init(_ text: String) {
            for line in text.split(separator: "\n") {
                let words = line.split(separator: " ").map(String.init)
                guard words.count >= 4, let generation = Generation(rawValue: words[0]) else { mistakes.append(String(line)); continue }
                let colour = words[1].split(separator: ":").map(String.init)
                let finish = Colour(rawValue: colour[0]).map { Finish($0, year: colour.count > 1 ? Int(colour[1]) : nil) }
                if (finish == nil) != (words[1] == "-") || (Double(words[2]) == nil) != (words[2] == "-") { mistakes.append(String(line)) }
                let entry = PodModel(generation, finish, gigabytes: Double(words[2]))
                entries.append(entry)
                if words[3] != "-", byOrderNumber.updateValue(entry, forKey: words[3]) != nil { mistakes.append(words[3]) }
                for ending in words.dropFirst(4) where bySerialEnding.updateValue(entry, forKey: ending) != nil { mistakes.append(ending) }
            }
        }
    }

    /// Generation, colour and the year of its range, gigabytes, order number without its first letter, serial number endings.
    static let table = Table("""
    first white 5 8513 LG6
    first white 5 8541 NAM
    first white 5 8697 MJ2
    first white 10 8709 ML1 MME
    second white 10 8737 MMB
    second white 10 8740 NGE NGH
    second white 20 8738 MMC
    second white 20 8741 MMF
    third white 10 8976 NRH
    third white 15 8946 NLW
    third white 30 8948 NLY NM7
    third white 20 9244 PQ5 PNT
    third white 40 9245 PNU
    third white 15 9460 QQF
    fourth white 20 9282 PS9 Q8U
    fourth white 40 9268 PQ7
    fourth u2 20 9787 S2X
    photo white 40 9585 R5Q
    photo white 60 9586 R5R R5T
    photo white 30 9829 SAY
    photo white 60 9830 SAZ SB1
    photo white 20 A079 TDS TDU
    photo u2 20 A127 TM2
    photo white 20 A215 U5H
    fifth white 30 A002 SZ9 WEC WED WEG WEH WEL
    fifth white 60 A003 SZA SZU
    fifth black 30 A146 TXK TXM WEF WEJ WEK
    fifth black 60 A147 TXL TXN
    fifth u2 30 A452
    fifthAny black 30 - WEE
    fifthLate white 30 A444 V9K V9L WU9
    fifthLate white 80 A448 V9P V9Q
    fifthLate black 30 A446 VQM V9M V9N
    fifthLate black 80 A450 V9R V9S V95 V96 WUC
    fifthLate u2 30 A664 W9G WEM
    fifthLate - - - WUA WUB X3N
    classic2007 silver 80 B029 Y5N
    classic2007 silver 160 B145 YMU
    classic2007 black 80 B147 YMV
    classic2007 black 160 B150 YMX
    classic2008 silver 120 B562 2C5
    classic2008 black 120 B565 2C7
    classic2009 silver 160 C293 9ZS
    classic2009 black 160 C297 9ZU
    mini1 silver 4 9160 PFW PRC
    mini1 green 4 9434 QKJ QKN
    mini1 pink 4 9435 QKK QKP
    mini1 blue 4 9436 QKL QKQ
    mini1 gold 4 9437 QKM QKR
    mini2 silver 4 9800 S41 S4C
    mini2 silver 6 9801 S42
    mini2 blue 4 9802 S43
    mini2 blue 6 9803 S44
    mini2 pink 4 9804 S45
    mini2 pink 6 9805 S4G S4H
    mini2 green 4 9806 S47 S4J
    mini2 green 6 9807 S48
    nano1 white 2 A004 SZB SZV SZW
    nano1 white 4 A005 SZC SZT
    nano1 black 2 A099 TJT TJU
    nano1 black 4 A107 TK2 TK3
    nano1 white 1 A350 UNA UNB
    nano1 black 1 A352 UPR UPS
    nano2 silver 2 A477 VQ5 VQ6
    nano2 silver 4 A426 V8T V8U
    nano2 blue 4 A428 V8W V8X
    nano2 green 4 A487 VQH VQJ
    nano2 pink 4 A489 VQK VKL
    nano2 black 8 A497 VQT VQU
    nano2 red 4 A725 WL2 WL3
    nano2 red 8 A726 X9A X9B
    nano2 red - A899
    nano3 silver 4 A978 Y0P
    nano3 silver 8 A980 Y0R
    nano3 blue 8 B249 YXR
    nano3 green 8 B253 YXT
    nano3 red 8 B257 YXV
    nano3 black 8 B261 YXX
    nano3 pink 8 B453 13F
    nano4 silver 4 B480 1P1
    nano4 silver 8 B598 2ME
    nano4 silver 16 B903 5B7
    nano4 blue 4 B651 37G
    nano4 blue 8 B732 3QS
    nano4 blue 16 B905 5B8
    nano4 pink 4 B654 37H
    nano4 pink 8 B735 3QT
    nano4 pink 16 B907 5B9
    nano4 purple 4 B657 37K
    nano4 purple 8 B739 3QU
    nano4 purple 16 B909 5BA
    nano4 orange 4 B660 37L
    nano4 orange 8 B742 3QW
    nano4 orange 16 B911 5BB
    nano4 green 4 B663 37P
    nano4 green 8 B745 3QX
    nano4 green 16 B913 5BC
    nano4 yellow 4 B666 37Q
    nano4 yellow 8 B748 3QY
    nano4 yellow 16 B915 5BD
    nano4 red 8 B751 3QZ
    nano4 red 16 B917 5BE
    nano4 black 8 B754 3R0
    nano4 black 16 B918 5BF
    nano5 silver 8 C027 71V
    nano5 silver 16 C060 72Q
    nano5 black 8 C031 71Y
    nano5 black 16 C062 72R
    nano5 purple 8 C034 721
    nano5 purple 16 C064 72S
    nano5 blue 8 C037 726
    nano5 blue 16 C066 72X
    nano5 green 8 C040 72A
    nano5 green 16 C068 734
    nano5 yellow 8 C043 72D
    nano5 yellow 16 C070 738
    nano5 orange 8 C046 72F
    nano5 orange 16 C072 739
    nano5 red 8 C049 72K
    nano5 red 16 C074 73A
    nano5 pink 8 C050 72L
    nano5 pink 16 C075 73B
    nano6 silver 8 C525 DCMN
    nano6 silver 16 C526 DCMP
    nano6 graphite 8 C688 DDVX
    nano6 graphite 16 C694 DDW4
    nano6 blue 8 C689 DDVY
    nano6 blue 16 C695 DDW5
    nano6 green 8 C690 DDW0
    nano6 green 16 C696 DDW6
    nano6 orange 8 C691 DDW1
    nano6 orange 16 C697 DDW7
    nano6 pink 8 C692 DDW2
    nano6 pink 16 C698 DDW8
    nano6 red 8 C693 DDW3
    nano6 red 16 C699 DDW9
    nano7 pink:2012 16 D475 F0GD F0GM
    nano7 yellow:2012 16 D476 F0GF F0GN
    nano7 blue:2012 16 D477 F0GG F0GP
    nano7 green:2012 16 D478 F0GH F0GQ
    nano7 purple:2012 16 D479 F0GJ F0GR
    nano7 silver:2012 16 D480 F0GK F0GT
    nano7 slate:2012 16 D481 F0GL F0GV
    nano7 red:2012 16 D744 F4LN F4LP
    nano7 spaceGray:2012 16 E971 FJQ1
    nano7 pink:2015 16 KMV2 GK60
    nano7 gold:2015 16 KMX2 GK61
    nano7 blue:2015 16 KN02 GK62
    nano7 silver:2015 16 KN22 GK63
    nano7 spaceGray:2015 16 KN52 GK64
    nano7 red:2015 16 KN72 GK65
    shuffle1 white 0.5 9724 RS9 QGV TSX PFV R80
    shuffle1 white 1 9725 RSA TSY C60
    shuffle2 silver:2006 1 A564 VTE VTF
    shuffle2 pink:2006 1 A947 XQ5 XQS
    shuffle2 blue:2006 1 A949 XQV XQX
    shuffle2 green:2006 1 A951 XQY
    shuffle2 orange:2006 1 A953 XR1
    shuffle2 silver:2007 1 B225 YX6
    shuffle2 silver:2007 2 B518 1ZH
    shuffle2 blue:2007 1 B227 YXH
    shuffle2 blue:2007 1 B228
    shuffle2 blue:2007 2 B520 1ZK
    shuffle2 green:2007 1 B229 YXJ
    shuffle2 green:2007 2 B522 1ZM
    shuffle2 red:2007 1 B231 YXK
    shuffle2 red:2007 2 B524 1ZP
    shuffle2 purple:2007 1 B233 YXA YXL
    shuffle2 purple:2007 2 B526 1ZR
    shuffle2 pink:2008 1 B811 436
    shuffle2 pink:2008 2 B681 3FK
    shuffle2 blue:2008 1 B813 437
    shuffle2 blue:2008 2 B683 3FL
    shuffle2 green:2008 1 B815 438
    shuffle2 green:2008 2 B685 3FM
    shuffle2 red:2008 1 B817 439
    shuffle2 red:2008 2 B779 3W6
    shuffle2 gold:2008 1 C167 8CQ
    shuffle2 - 1 - YX7 YX8 YX9
    shuffle3 silver 2 C306 A1S
    shuffle3 silver 4 B867 4NZ
    shuffle3 black 2 C323 A78
    shuffle3 black 4 C164 891
    shuffle3 green 2 C381 ALB
    shuffle3 green 4 C307 A1U
    shuffle3 blue 2 C384 ALD
    shuffle3 blue 4 C328 A7B
    shuffle3 pink 2 C387 ALG
    shuffle3 pink 4 C331 A7D
    shuffle3 steel 4 C303 A1L
    shuffle4 silver:2010 2 C584 DCMJ
    shuffle4 pink:2010 2 C585 DCMK
    shuffle4 orange:2010 2 C749 DFDM
    shuffle4 green:2010 2 C750 DFDN
    shuffle4 blue:2010 2 C751 DFDP
    shuffle4 pink:2012 2 D773 F4RT
    shuffle4 yellow:2012 2 D774 F4RV
    shuffle4 blue:2012 2 D775 F4RW
    shuffle4 green:2012 2 D776 F4RY
    shuffle4 purple:2012 2 D777 F4T0
    shuffle4 silver:2012 2 D778 F4T1
    shuffle4 slate:2012 2 D779 F4VF
    shuffle4 red:2012 2 D780 F4VG
    shuffle4 spaceGray:2012 2 E949 FJDH
    shuffle4 pink:2015 2 KM72 GK67
    shuffle4 gold:2015 2 KM92 GK68
    shuffle4 blue:2015 2 KME2 GK69
    shuffle4 silver:2015 2 KMG2 GK6C
    shuffle4 spaceGray:2015 2 KMJ2 GK6D
    shuffle4 red:2015 2 KML2 GK6F
    """)
}
