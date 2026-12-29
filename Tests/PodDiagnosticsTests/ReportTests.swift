import Foundation
import PodDevice
@testable import PodDiagnostics
import Testing

enum SampleFacts {
    static let guid = "000A27001A2B3C4D"
    static func make(size: Int64 = 160_041_885_696, sysInfo: Lookup<SysInfo> = .found(SampleInfo.info()), change: (inout Facts) -> Void = { _ in }) -> Facts {
        var counters = DiskRegistry.Counters()
        counters.bytesRead = 1_000_000
        let registry = DiskRegistry(usb: .init(vendorID: 0x05AC, productID: 0x1261, serialNumber: guid, linkSpeed: 480_000_000, available: 500), size: size, sectorSize: 512, scheme: "Apple_partition_scheme",
                                    partitions: [.init(name: "Apple", content: "Apple_partition_map", start: 512, size: 32256), .init(name: "Someone's iPod", content: "Apple_HFS", start: 100_663_296, size: size - 100_663_296)], counters: counters)
        var m = MusicFacts(databaseVersion: 0x30, sections: [1, 3, 2], signature: .valid, songs: 100, bytes: 1_000_000_000, fromJacket: 90, playlists: 2)
        m.withPicture = 95
        var f = Facts(date: Date(timeIntervalSince1970: 1_798_500_000), name: "Someone's iPod", volumePath: "/Volumes/Someone's iPod", fileSystem: "HFS+", capacity: size, free: 5_000_000_000, clusterSize: 4096,
                      guid: guid, order: nil, sysInfo: sysInfo, registry: registry, music: .found(m))
        f.files = [TestFile(path: "iPod_Control/Music/F00/A.m4a", size: 1, position: 1)]
        change(&f)
        return f
    }
    static func result(_ change: (inout ReadTestResult) -> Void) -> ReadTestResult {
        var t = ReadTestResult(kind: .quick, started: .now, bytesPlanned: 100_000_000, musicBytes: 1_000_000_000, fileCount: 100, bins: [], scale: 1, isDiskMap: true)
        t.bytesRead = 100_000_000; t.averageSpeed = 25e6; t.medianSpeed = 25e6; t.seconds = 60; t.jumps = .init(median: 0.02, slowest: 0.05, count: 99)
        change(&t)
        return t
    }
}

@Suite struct ReportTests {
    private func finding(_ id: String, size: Int64 = 160_041_885_696, _ change: (inout Facts) -> Void = { _ in }) -> Finding? { Report(SampleFacts.make(size: size, change: change))[id] }

    @Test func aHealthyIPodHasNothingToComplainAbout() {
        let r = Report(SampleFacts.make())
        #expect(r.attention.isEmpty); #expect(r.name == "iPod classic 160 GB (late 2009), black"); #expect(r.summary == "Nothing stands out in what could be checked")
        #expect(Set(r.findings.map(\.id)).count == r.findings.count); #expect(r.findings.allSatisfy { !$0.source.isEmpty && !$0.meaning.isEmpty })
        // What wasn't checked never counts as fine.
        #expect(r["smart.values"]?.state == .notChecked); #expect(r["battery.usb"]?.state == .notAvailable); #expect(r["disk.read"]?.state == .notChecked)
    }

    @Test func limitsSayWhereTheyComeFrom() {
        for f in [SampleFacts.make { $0.readings = [Reading(reallocs: 400, pending: 5, millivolts: 2000, hoursPlayed: 3)]; $0.readTest = SampleFacts.result { $0.slow = [.init(path: "x", offset: 0, length: 1, place: 0, seconds: 3)]; $0.averageSpeed = 1e6; $0.stalls = 1 } },
                  SampleFacts.make(size: 256_000_000_000)] {
            for x in Report(f).attention where !x.id.hasPrefix("music") && x.id != "disk.read" { #expect(x.basis != nil, "\(x.id) has a limit without a source") }
        }
    }

    @Test func littleAvailableIsExplained() {
        let r = Report(SampleFacts.make(sysInfo: .missing("the iPod didn't accept the request (0xe0004051)")) { $0.registry = nil; $0.guid = nil; $0.music = .missing("there's no music database, as after a restore"); $0.files = [] })
        for id in ["identity.model", "identity.serial", "identity.firmware", "identity.guid", "connection.usb", "disk.size", "music.database"] { #expect(r[id]?.state == .notAvailable, "\(id)") }
        #expect(r["identity.firmware"]!.meaning.contains("0xe0004051")); #expect(r["music.database"]!.meaning.contains("after a restore")); #expect(r.attention.isEmpty)
    }

    @Test func firmware() {
        #expect(finding("identity.firmware")?.state == .fine)
        #expect(finding("identity.firmware") { $0.sysInfo = .found(SampleInfo.info(version: "2.0.3")) }?.state == .fact); #expect(finding("identity.firmware") { $0.sysInfo = .found(SampleInfo.info(version: "2.0.3")) }!.meaning.contains("Never choose Restore"))
        #expect(finding("identity.firmware") { $0.sysInfo = .found(SampleInfo.info(version: "2.0.4", family: 38)) }?.meaning.contains("2.0.5 is the newest") == true)
        #expect(finding("identity.firmware") { $0.sysInfo = .found(SampleInfo.info(version: "1.1.2", family: 24)) }?.state == .fine)
        // Hardware nobody knows: no verdict.
        #expect(finding("identity.firmware") { $0.sysInfo = .found(SampleInfo.info(version: "2.0.4", family: 99)) }?.state == .fact)
        #expect(finding("identity.firmware") { $0.sysInfo = .missing("x"); $0.sysInfoText = ["visibleBuildID": "0x02058000 (2.0.5)"] }?.value == "2.0.5")
    }

    /// Diagnostics says the same about support as the gate does.
    @Test(arguments: PodModel.Generation.allCases) func support(generation: PodModel.Generation) {
        let r = Report(SampleFacts.make { $0.inventedModel = PodModel(generation, source: .usb) }), sync = r["identity.sync"]
        if generation == .unknown { #expect(sync == nil) }
        else if let c = generation.capabilities { #expect(sync?.value == (c.isExperimental ? "experimental" : nil)) }
        else { #expect(sync?.value == "not possible"); #expect(sync?.meaning.hasPrefix(generation.refusal) == true) }
        #expect(sync == nil || sync?.state == .fact)
    }

    @Test func modelAndColour() {
        func report(order: String? = nil, serial: String? = nil, family: String? = nil, product: Int = 0x1261) -> Report {
            var values: [String: String] = [:]
            values["SerialNumber"] = serial; values["UpdaterFamilyID"] = family
            return Report(SampleFacts.make(sysInfo: values.isEmpty ? .missing("no answer") : .found(SysInfo(values: values))) { $0.order = order; $0.registry!.usb!.productID = product })
        }
        // From the end of the serial number, as on most iPods.
        let serial = report(serial: "8K0230ZZ9ZU")
        #expect(serial.name == "iPod classic 160 GB (late 2009), black"); #expect(serial["identity.colour"]?.value == "black"); #expect(serial["identity.colour"]!.source.contains("end of the serial number"))
        let order = report(order: "C293")
        #expect(order["identity.colour"]?.value == "silver"); #expect(order["identity.model"]!.source.contains("order number C293"))
        // They contradict each other: nothing is claimed that only one of them says.
        let both = report(order: "C293", serial: "8K0230ZZ9ZU")
        #expect(both["identity.colour"]?.state == .notAvailable); #expect(both["identity.mismatch"]?.state == .look); #expect(both["identity.model"]?.value == "iPod classic 160 GB (late 2009)")
        // The kind of hardware knows the year, not the colour.
        let family = report(family: "33")
        #expect(family["identity.model"]?.value == "iPod classic (2008)"); #expect(family["identity.colour"]?.state == .notAvailable); #expect(family["identity.model"]!.source.contains("updater family 33"))
        #expect(report().name == "iPod classic, colour not known"); #expect(report()["identity.model"]!.source.contains("0x1261"))
    }

    @Test func otherIPodsAreOnlyLookedAt() {
        for (product, name, flash) in [(0x1209, "iPod (5th generation)", false), (0x1263, "iPod nano (4th generation)", true), (0x1301, "iPod shuffle (2nd generation)", true)] {
            let r = Report(SampleFacts.make(size: 8_000_000_000, sysInfo: .missing("no answer")) { $0.registry!.usb!.productID = product; $0.registry!.usb!.linkSpeed = 12_000_000; $0.readings = [Reading(hoursPlayed: 5)] })
            #expect(r["identity.model"]?.value == name); #expect(r["identity.sync"]?.value == (product == 0x1301 ? "not possible" : "experimental")); #expect(r["identity.made"] == nil)
            // The classic's sizes, speeds and firmware don't count here.
            for id in ["disk.size", "connection.speed", "battery.runtime"] { #expect(r[id]?.state == .fact, "\(name) \(id)") }
            #expect(!r["identity.firmware"]!.meaning.contains("1.1.2")); #expect(r["disk.kind"]?.value == (flash ? "flash memory" : nil)); #expect(r["smart.values"]?.state == (flash ? .notAvailable : .notChecked))
        }
        #expect(Report(SampleFacts.make())["identity.sync"] == nil)
    }

    @Test func connection() {
        #expect(finding("connection.speed") { $0.registry!.usb!.linkSpeed = 12_000_000 }?.state == .problem)
        #expect(finding("connection.hub") { $0.registry!.usb!.hubs = ["USB2.0 Hub"] }?.state == .look)
        #expect(finding("connection.power") { $0.registry!.usb!.available = 100 }?.state == .look)
        #expect(finding("connection.errors") { $0.registry!.counters!.readErrors = 1 }?.state == .problem); #expect(finding("connection.errors") { $0.registry!.counters!.readRetries = 1 }?.state == .look)
    }

    @Test func diskSizeAndKind() {
        #expect(finding("disk.size")?.state == .fine); #expect(finding("disk.size", size: 128_035_676_160)?.state == .look); #expect(finding("disk.size", size: 512_000_000_000)?.state == .look)
        #expect(finding("disk.size", size: 120_034_123_776) { $0.sysInfo = .missing("x") }?.state == .fine)
        #expect(finding("disk.size", size: 120_034_123_776)?.state == .look, "A 160 GB model with a 120 GB disk")
        #expect(finding("disk.kind")?.state == .notChecked)
        #expect(finding("disk.kind") { $0.readTest = SampleFacts.result { $0.jumps!.median = 0.001 } }?.value == "looks like flash memory")
        #expect(finding("disk.kind") { $0.readTest = SampleFacts.result { $0.jumps!.median = 0.001; $0.musicBytes = 900_000_000 } }?.state == .notAvailable)
        #expect(finding("disk.kind") { $0.readTest = SampleFacts.result { _ in } }?.value == "looks like a hard disk"); #expect(finding("disk.kind") { $0.readTest = SampleFacts.result { $0.jumps!.median = 0.005 } }?.value == "can't be told")
    }

    @Test func readTestFindings() {
        let sample = Report(SampleFacts.make { $0.readTest = SampleFacts.result { _ in } })
        #expect(sample["disk.unreadable"]?.state == .fine); #expect(sample["disk.read"]!.meaning.contains("not that it's good")); #expect(sample["disk.read"]?.state == .fact)
        let bad = Report(SampleFacts.make { $0.readTest = SampleFacts.result {
            $0.unreadable = [.init(path: "a", offset: 0, place: 0.1, reason: "Input/output error"), .init(path: "a", offset: 1 << 20, place: 0.1, reason: "Input/output error"), .init(path: "b", offset: 0, place: 0.2, reason: "Input/output error")]
            $0.ending = .noAnswer; $0.stalls = 1; $0.longestStall = 120
        } })
        #expect(bad["disk.unreadable"]?.value == "2 files"); #expect(bad["disk.unreadable"]?.details.count == 2); #expect(bad["disk.read"]?.state == .problem); #expect(bad["disk.stalls"]?.state == .problem)
        #expect(bad["disk.unreadable"]!.meaning.contains("another cable and port")); #expect(!bad["disk.unreadable"]!.meaning.contains("replace"))
        let pulled = Report(SampleFacts.make { $0.readTest = SampleFacts.result { $0.ending = .disconnected; $0.uncertainErrors = 3 } })
        #expect(pulled["disk.unreadable"]?.value == "none"); #expect(pulled["disk.read"]!.meaning.contains("go to sleep")); #expect(pulled["disk.read"]!.meaning.contains("another cable and port")); #expect(pulled["disk.read"]!.meaning.contains("3 errors"))
        // Faster than the cable: that was the Mac's memory, so there's no speed.
        #expect(finding("disk.speed") { $0.readTest = SampleFacts.result { $0.medianSpeed = 900e6 } }?.state == .notAvailable); #expect(finding("disk.speed") { $0.readTest = SampleFacts.result { $0.averageSpeed = 4e6 } }?.state == .look)
    }

    @Test func readingsAndTheirTrend() {
        let first = Date(timeIntervalSince1970: 1_790_000_000), second = Date(timeIntervalSince1970: 1_795_000_000)
        func smart(_ id: String, _ a: Reading?, _ b: Reading) -> Finding? { finding(id) { $0.readings = [a, b].compactMap(\.self) } }
        #expect(smart("smart.reallocs", nil, Reading(date: second, reallocs: 0))?.state == .fine); #expect(smart("smart.reallocs", nil, Reading(date: second, reallocs: 3))?.state == .look)
        #expect(smart("smart.reallocs", nil, Reading(date: second, reallocs: 11))?.state == .problem)
        let same = smart("smart.reallocs", Reading(date: first, reallocs: 3), Reading(date: second, reallocs: 3))!, grown = smart("smart.reallocs", Reading(date: first, reallocs: 3), Reading(date: second, reallocs: 4))!
        #expect(same.state == .look); #expect(same.meaning.contains("Unchanged")); #expect(grown.state == .problem); #expect(grown.meaning.contains("1 more"))
        #expect(smart("smart.pending", nil, Reading(date: second, pending: 2))?.state == .look); #expect(smart("smart.pending", Reading(date: first, pending: 2), Reading(date: second, pending: 9))?.state == .problem)
        // Two readings on the same day show no growth, and the advice is a plan, not an order.
        #expect(smart("smart.reallocs", Reading(date: second.addingTimeInterval(-3600), reallocs: 3), Reading(date: second, reallocs: 4))?.state == .look)
        #expect(grown.meaning.contains("plan to replace")); #expect(grown.basis!.contains("own judgement"))
        // Ages and counts are never judged.
        for id in ["smart.hours", "smart.starts", "smart.retracts"] { #expect(smart(id, nil, Reading(date: second, retracts: 9999, hours: 99999, startStops: 999_999))?.state == .fact) }
        // A reading of the battery alone doesn't hide the disk's values.
        #expect(smart("smart.reallocs", Reading(date: first, reallocs: 3), Reading(date: second, millivolts: 4000))?.value == "3")
        #expect(smart("battery.voltage", nil, Reading(date: second, millivolts: 4000))?.state == .fact); #expect(smart("battery.voltage", nil, Reading(date: second, millivolts: 3000))?.state == .look)
        #expect(smart("battery.runtime", nil, Reading(date: second, hoursPlayed: 18))!.meaning.contains("50 percent")); #expect(smart("battery.runtime", nil, Reading(date: second, hoursPlayed: 30))?.state == .fine)
    }

    @Test func theSharedReportNamesNobody() throws {
        let r = Report(SampleFacts.make { $0.readings = [Reading(reallocs: 1)] }), shared = r.withoutPrivateData()
        for text in [shared.text(), String(decoding: try shared.json(), as: UTF8.self), "\(shared)"] {
            for secret in [SampleFacts.guid, "8K0230ZZ9ZU", "Someone"] { #expect(!text.localizedCaseInsensitiveContains(secret), "\(secret)") }
        }
        #expect(r.text().contains("8K0230ZZ9ZU")); #expect(shared.isAnonymous); #expect(shared["identity.serial"]?.value == "(left out)"); #expect(shared["identity.firmware"] == r["identity.firmware"])
        #expect(!String(decoding: try r.json(), as: UTF8.self).contains("secrets"))
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        #expect(try d.decode(Report.self, from: shared.json()).findings == shared.findings)
    }

    @Test func readingsAreKept() throws {
        let folder = URL.temporaryDirectory.appending(path: "jacket-readings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ReadingStore(folder: folder)
        #expect(store.readings(of: "A").isEmpty)
        try store.add(Reading(date: Date(timeIntervalSince1970: 200), pending: 1), to: "A"); try store.add(Reading(date: Date(timeIntervalSince1970: 100), pending: 0), to: "A"); try store.add(Reading(), to: "A")
        #expect(store.readings(of: "A").map(\.pending) == [0, 1]); #expect(store.readings(of: "B").isEmpty)
    }
}
