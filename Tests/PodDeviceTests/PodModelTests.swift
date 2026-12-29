import Foundation
import PodDB
@testable import PodDevice
import Testing
import TestSupport

@Suite struct PodModelTests {
    /// A serial number that ends in the given characters.
    private func serial(_ ending: String) -> String { ending.count == 4 ? "C1234567" + ending : "8K123456" + ending }

    @Test func theTableIsPlausible() {
        let table = PodModel.table
        #expect(table.mistakes.isEmpty); #expect(table.entries.count == 210)
        let sizes: [PodModel.Family: Set<Double>] = [.iPod: [5, 10, 15, 20, 30, 40, 60, 80], .classic: [80, 120, 160], .mini: [4, 6], .nano: [1, 2, 4, 8, 16], .shuffle: [0.5, 1, 2, 4]]
        for entry in table.entries {
            #expect(entry.family != .unknown)
            if let size = entry.gigabytes { #expect(sizes[entry.family]!.contains(size), "\(entry)") }
            #expect(entry.finish?.year.map { (2006...2015).contains($0) } ?? true)
        }
        for number in table.byOrderNumber.keys { #expect(number.count == 4 && PodModel.shortened(orderNumber: number) == number && PodModel.shortened(orderNumber: "M\(number)LL/A") == number, "\(number)") }
        for (ending, entry) in table.bySerialEnding {
            // Four characters came with the serial numbers of 2010.
            let isLate = [.nano6, .nano7, .shuffle4].contains(entry.generation)
            #expect(ending.count == (isLate ? 4 : 3), "\(ending)")
            #expect(PodModel(serialNumber: serial(ending))?.generation == entry.generation, "\(ending)")
        }
    }

    @Test func everyGenerationHasItsColours() {
        func colours(_ g: PodModel.Generation) -> Set<PodModel.Colour> { Set(g.finishes.map(\.colour)) }
        for g in PodModel.Generation.allCases { #expect(g.finishes.isEmpty == (g == .unknown), "\(g)"); #expect(g.finishes.count == Set(g.finishes).count) }
        for g in [PodModel.Generation.classic2007, .classic2008, .classic2009, .classicAny] { #expect(colours(g) == [.silver, .black]) }
        #expect(colours(.third) == [.white]); #expect(colours(.fourth) == [.white, .u2]); #expect(colours(.fifthAny) == [.white, .black, .u2])
        #expect(colours(.mini1) == [.silver, .green, .pink, .blue, .gold]); #expect(colours(.mini2) == [.silver, .blue, .pink, .green])
        // The numbers of colours Apple's page 103823 gives.
        #expect(colours(.nano1).count == 2); #expect(colours(.nano4).count == 9); #expect(colours(.nano5).count == 9); #expect(colours(.nano6).count == 7)
        #expect(Set(PodModel.Generation.nano7.finishes.filter { $0.year == 2015 }).count == 6)
        #expect(colours(.shuffle1) == [.white]); #expect(colours(.shuffle3) == [.silver, .black, .green, .blue, .pink, .steel])
    }

    @Test func knowsEveryProductNumber() {
        #expect(Set(PodModel.products.values.flatMap(\.candidates)) == Set(PodModel.Generation.allCases.filter { $0.candidates == [$0] }))
        for (product, generation) in PodModel.products {
            #expect(USBIdentity(vendorID: USBIdentity.apple, productID: product, serialNumber: nil).isIPod)
            #expect(PodModel.identify(usbProduct: product) == PodModel(generation, source: .usb))
            #expect((generation.family == .classic) == (product == USBIdentity.classicProduct))
        }
        #expect(PodModel.identify() == .unknown); #expect(PodModel.identify(usbProduct: 0x1207, orderNumber: "MC297") == .unknown)
    }

    /// The two ways to a colour, for each classic.
    @Test(arguments: [("MB029LL/A", "Y5N", PodModel.Generation.classic2007, PodModel.Colour.silver, 80.0), ("MB147", "YMV", .classic2007, .black, 80), ("MB145", "YMU", .classic2007, .silver, 160), ("MB150ZD/A", "YMX", .classic2007, .black, 160),
                      ("MB562", "2C5", .classic2008, .silver, 120), ("xB565", "2C7", .classic2008, .black, 120), ("PC293", "9ZS", .classic2009, .silver, 160), ("FC297LL/A", "9ZU", .classic2009, .black, 160)])
    func tellsTheClassics(order: String, ending: String, generation: PodModel.Generation, colour: PodModel.Colour, size: Double) {
        let wanted = PodModel(generation, .init(colour), gigabytes: size, source: .orderNumber)
        #expect(PodModel.identify(usbProduct: 0x1261, orderNumber: order) == wanted)
        #expect(PodModel.identify(usbProduct: 0x1261, orderNumber: order, serialNumber: serial(ending)) == wanted)
        var bySerial = wanted; bySerial.source = .serialNumber
        #expect(PodModel.identify(usbProduct: 0x1261, serialNumber: serial(ending)) == bySerial)
        #expect(PodModel.identify(usbProduct: 0x1261, serialNumber: "C1" + serial(ending).dropFirst().lowercased()) == bySerial)
    }

    @Test func doubtLeadsToLess() {
        // A copied SysInfo from a black classic on a silver one, and on a nano.
        #expect(PodModel.identify(usbProduct: 0x1261, orderNumber: "MC297", serialNumber: serial("9ZS")) == PodModel(.classic2009, gigabytes: 160, source: .orderNumber))
        #expect(PodModel.identify(usbProduct: 0x1261, orderNumber: "MB147", serialNumber: serial("9ZS")) == PodModel(.classicAny, source: .usb))
        #expect(PodModel.identify(usbProduct: 0x1262, orderNumber: "MC297") == PodModel(.nano3, source: .usb))
        #expect(PodModel.identify(usbProduct: 0x1262, orderNumber: "MC297", serialNumber: serial("YXX")).source == .serialNumber)
        #expect(PodModel.identify(orderNumber: "MC297", serialNumber: serial("YXX")) == .unknown)
        // Endings that stand for several models.
        #expect(PodModel.identify(usbProduct: 0x1209, serialNumber: serial("WEE")) == PodModel(.fifthAny, .init(.black), gigabytes: 30, source: .serialNumber))
        #expect(PodModel.identify(usbProduct: 0x1209, orderNumber: "MA446", serialNumber: serial("WEE")) == PodModel(.fifthLate, .init(.black), gigabytes: 30, source: .orderNumber))
        #expect(PodModel.identify(usbProduct: 0x1209, serialNumber: serial("X3N")) == PodModel(.fifthLate, source: .serialNumber))
        #expect(PodModel(serialNumber: serial("YX8")) == PodModel(.shuffle2, gigabytes: 1, source: .serialNumber))
        #expect(PodModel(serialNumber: serial("V9V")) == nil)
    }

    @Test(arguments: ["", "9ZU", "XX9ZU", "000A27001122334455", "8K12345 9ZU", "8K1234569Z\u{DC}", "8K123456QQQ", "C1234567QQQQ", "C12345671YXX", "ÄÖÜ"]) func ignoresOddSerialNumbers(text: String) {
        #expect(PodModel(serialNumber: text) == nil)
        #expect(PodModel.identify(usbProduct: 0x1261, serialNumber: text) == PodModel(.classicAny, source: .usb))
    }
    @Test(arguments: ["", "M", "MC29", "C2", "M 293", "ZZZZ", "MZ999LL/A", "\u{1F3B5}C293"]) func ignoresOddOrderNumbers(text: String) { #expect(PodModel(orderNumber: text) == nil) }

    @Test func namesThem() {
        #expect(PodModel(orderNumber: "MC297")?.name == "iPod classic 160 GB (late 2009)"); #expect(PodModel(.classicAny).name == "iPod classic")
        #expect(PodModel(orderNumber: "M9724")?.name == "iPod shuffle 512 MB (1st generation)"); #expect(PodModel(orderNumber: "MA446")?.name == "iPod 30 GB (5th generation, late 2006)")
        #expect(PodModel(.nano6).name == "iPod nano (6th generation)"); #expect(PodModel.unknown.name == "iPod")
    }

    @Test func readsTheSerialNumberFromTheIPod() throws {
        let s = Scratch()
        try FakePod.make(at: s.url)
        let device = PodLayout(volume: s.url).device
        try Data().write(to: device.appending(path: "SysInfo"))
        #expect(try #require(Pod(at: s.url)).model == .unknown)
        try Data("<plist><dict><key>SerialNumber</key><string>\(serial("9ZU"))</string></dict></plist>".utf8).write(to: device.appending(path: "SysInfoExtended"))
        let pod = try #require(Pod(at: s.url))
        #expect(pod.model == PodModel(.classic2009, .init(.black), gigabytes: 160, source: .serialNumber)); #expect(pod.modelNumber == nil)
    }
}
