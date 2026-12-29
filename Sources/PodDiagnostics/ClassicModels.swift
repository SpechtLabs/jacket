import Foundation

/// What Apple sold as "iPod classic".
public struct ClassicModel: Sendable, Hashable {
    /// Order number without its first letter.
    public var order: String
    public var year: Int, gigabytes: Int, isBlack: Bool
    /// "Up to" hours of music, from Apple's technical specifications.
    public var hoursOfMusic: Int

    public var name: String { "iPod classic \(gigabytes) GB (\(year == 2009 ? "late 2009" : String(year)))" }

    public static let all: [ClassicModel] = [
        .init(order: "B029", year: 2007, gigabytes: 80, isBlack: false, hoursOfMusic: 30),
        .init(order: "B147", year: 2007, gigabytes: 80, isBlack: true, hoursOfMusic: 30),
        .init(order: "B145", year: 2007, gigabytes: 160, isBlack: false, hoursOfMusic: 40),
        .init(order: "B150", year: 2007, gigabytes: 160, isBlack: true, hoursOfMusic: 40),
        .init(order: "B562", year: 2008, gigabytes: 120, isBlack: false, hoursOfMusic: 36),
        .init(order: "B565", year: 2008, gigabytes: 120, isBlack: true, hoursOfMusic: 36),
        .init(order: "C293", year: 2009, gigabytes: 160, isBlack: false, hoursOfMusic: 36),
        .init(order: "C297", year: 2009, gigabytes: 160, isBlack: true, hoursOfMusic: 36),
    ]

    public static func with(order: String?) -> ClassicModel? { all.first { $0.order == order } }

    /// The last three characters of an 11-character serial number stand for the model.
    public static func with(serial: String?) -> ClassicModel? {
        guard let serial, serial.count == 11 else { return nil }
        let codes = ["Y5N": "B029", "YMV": "B147", "YMU": "B145", "YMX": "B150", "2C5": "B562", "2C7": "B565", "9ZS": "C293", "9ZU": "C297"]
        return with(order: codes[String(serial.suffix(3)).uppercased()])
    }

    /// When a serial number says the iPod was made. The third character is the last digit of the year, the next two the week.
    public static func made(serial: String?) -> (year: Int, week: Int)? {
        guard let serial, serial.count == 11 else { return nil }
        let c = Array(serial)
        guard let digit = c[2].wholeNumberValue, let week = Int(String(c[3...4])), (1...53).contains(week) else { return nil }
        // Sold from September 2007 to September 2014.
        let year = digit >= 7 ? 2000 + digit : 2010 + digit
        return (2007...2014).contains(year) ? (year, week) : nil
    }
}

/// The newest firmware for each kind of classic. Apple's own list, which iTunes and Finder read, says it by "updater family".
public enum ClassicFirmware {
    public static let listAddress = "s.mzstatic.com/version"
    public static let checked = "29 December 2026"
    static let newest: [Int: String] = [24: "1.1.2", 33: "2.0.1", 35: "2.0.4", 38: "2.0.5"]
    /// The model year an updater family belongs to.
    static let years: [Int: Int] = [24: 2007, 33: 2008, 35: 2009, 38: 2009]

    /// Compares "2.0.4" with "2.0.10" the way people do.
    static func isOlder(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedAscending }
}
