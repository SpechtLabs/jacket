import Foundation
import PodDevice

/// What Apple promised for each iPod classic, and what its serial number gives away besides the model.
enum Classic {
    /// Sizes of its disk as sold, in GB. Nil for iPods that aren't a classic.
    static func sizes(_ m: PodModel) -> [Int]? {
        guard m.family == .classic else { return nil }
        if let g = m.gigabytes { return [Int(g)] }
        return switch m.generation { case .classic2007: [80, 160]; case .classic2008: [120]; case .classic2009: [160]; default: [80, 120, 160] }
    }

    /// "Up to" hours of music, from Apple's technical specifications. Nil if the exact model isn't known.
    static func hoursOfMusic(_ m: PodModel) -> Int? {
        switch (m.generation, m.gigabytes) {
        case (.classic2007, 80): 30
        case (.classic2007, 160): 40
        case (.classic2008, _), (.classic2009, _): 36
        default: nil
        }
    }

    /// When a serial number says a classic was made. The third character is the last digit of the year, the next two the week.
    static func made(serial: String?) -> (year: Int, week: Int)? {
        guard let serial, serial.count == 11 else { return nil }
        let c = Array(serial)
        guard let digit = c[2].wholeNumberValue, let week = Int(String(c[3...4])), (1...53).contains(week) else { return nil }
        // Sold from September 2007 to September 2014.
        let year = digit >= 7 ? 2000 + digit : 2010 + digit
        return (2007...2014).contains(year) ? (year, week) : nil
    }
}

/// The newest firmware for each kind of classic. Apple's own list, which iTunes and Finder read, says it by "updater family".
enum ClassicFirmware {
    static let listAddress = "s.mzstatic.com/version"
    static let checked = "29 December 2026"
    static let newest: [Int: String] = [24: "1.1.2", 33: "2.0.1", 35: "2.0.4", 38: "2.0.5"]
    /// The model an updater family belongs to.
    static let generations: [Int: PodModel.Generation] = [24: .classic2007, 33: .classic2008, 35: .classic2009, 38: .classic2009]

    /// Compares "2.0.4" with "2.0.10" the way people do.
    static func isOlder(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedAscending }
}
