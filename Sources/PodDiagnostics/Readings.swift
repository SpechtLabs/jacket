import Foundation

/// Values that someone read off the iPod's own diagnostic mode and typed in.
public struct Reading: Sendable, Codable, Hashable, Identifiable {
    public var id: UUID
    public var date: Date
    public var retracts: Int?, reallocs: Int?, pending: Int?, hours: Int?, startStops: Int?
    /// Degrees Celsius: now, and the lowest and highest the disk remembers.
    public var temperature: Int?, coldest: Int?, hottest: Int?
    public var millivolts: Int?
    /// Hours of music from a full battery until the iPod switched off.
    public var hoursPlayed: Double?

    public init(id: UUID = UUID(), date: Date = .now, retracts: Int? = nil, reallocs: Int? = nil, pending: Int? = nil, hours: Int? = nil, startStops: Int? = nil,
                temperature: Int? = nil, coldest: Int? = nil, hottest: Int? = nil, millivolts: Int? = nil, hoursPlayed: Double? = nil) {
        self.id = id; self.date = date; self.retracts = retracts; self.reallocs = reallocs; self.pending = pending; self.hours = hours; self.startStops = startStops
        self.temperature = temperature; self.coldest = coldest; self.hottest = hottest; self.millivolts = millivolts; self.hoursPlayed = hoursPlayed
    }

    public var isEmpty: Bool { self == Reading(id: id, date: date) }
}

/// Keeps readings on the Mac, one file per iPod, so that a later one shows what changed.
public struct ReadingStore: Sendable {
    public let folder: URL
    public static var standardFolder: URL { URL.applicationSupportDirectory.appending(path: "jacket/Diagnostics", directoryHint: .isDirectory) }
    public init(folder: URL = ReadingStore.standardFolder) { self.folder = folder }

    /// `pod` names the iPod; its GUID does.
    private func file(_ pod: String) -> URL { folder.appending(path: pod.filter { $0.isLetter || $0.isNumber } + ".json") }

    /// Oldest first.
    public func readings(of pod: String) -> [Reading] {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return ((try? d.decode([Reading].self, from: Data(contentsOf: file(pod)))) ?? []).sorted { $0.date < $1.date }
    }

    public func save(_ readings: [Reading], of pod: String) throws {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try e.encode(readings.filter { !$0.isEmpty }).write(to: file(pod), options: .atomic)
    }

    public func add(_ reading: Reading, to pod: String) throws { try save(readings(of: pod) + [reading], of: pod) }
}

/// How to get at the values that never leave the iPod by cable.
public struct ServiceGuide: Sendable {
    public struct Step: Sendable, Hashable, Identifiable { public var id: Int, text: String }

    private static func steps(_ list: [String]) -> [Step] { list.enumerated().map { Step(id: $0.offset + 1, text: $0.element) } }

    /// Into the iPod's diagnostic mode.
    public static let enter = steps([
        "Eject the iPod and unplug it from the Mac. Switch off Hold.",
        "Hold Menu and the centre button for about six seconds, until the Apple logo appears.",
        "Let go of Menu at once and hold the centre button and Previous (⏮) until the logo goes away and the diagnostic screen appears. If it starts normally instead, try again; it often takes a few attempts.",
        "The first screen asks for Manual Test or Auto Test. Press Menu for Manual Test. Don't press Previous here, because it starts all tests one after the other. In the lists that follow, Previous and Next move up and down, the centre button opens an entry, and Menu goes back.",
    ])
    /// To the disk's SMART values.
    public static let smart = steps([
        "Open IO, then HardDrive, then HDSMARTData.",
        "Take a photo of the screen, or write the numbers down.",
    ])
    /// To the battery's voltage.
    public static let battery = steps([
        "Open Power, then A2DTests, then Battery A2D.",
        "Note the number in brackets, in mV. Do it while the iPod isn't plugged in.",
    ])
    public static let leave = "Hold Menu and the centre button until the Apple logo appears. The iPod starts normally."
    public static let runTime = steps([
        "Charge the iPod for four hours.",
        "Unplug it, set Repeat to All, start a long playlist, note the time and switch on Hold.",
        "Look now and then whether it's still playing, and enter how many hours it managed.",
    ])
    public static let warnings = [
        "In HardDrive, leave HDRW alone. It's a write test, and nobody documents where on the disk it writes.",
        "HDScan reads the whole disk. Apple's manual for an older iPod says 30 to 50 minutes, on a charger. Don't start it on a disk that's already failing before you've copied what you need.",
        "Menus look a little different from firmware to firmware. A flash card in place of the disk shows an error or nothing.",
    ]
    /// What the steps are based on. Apple never published a manual for the classic's diagnostic mode.
    public static let sources = [
        "Apple, iPod 5th Generation Testing Procedures (2005): the keys, the menus, Battery A2D",
        "Apple, iPod photo Testing Procedures (2004): HDScan's duration, HDRW",
        "Respond IT, MRG Studio and Save Your iPod: the path to HDSMARTData on the 6th and 7th generation",
        "iFlash support: Power, A2DTests, BatteryA2D on a 7th generation",
    ]
}
