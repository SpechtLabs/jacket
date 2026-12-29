import Foundation
@testable import PodDiagnostics
import Testing

enum SampleInfo {
    /// Made up, in the shape iPods use: keys inside an array and a nested BuildID.
    static func text(version: String = "2.0.4", family: Int = 35, extra: String = "") -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple Computer//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        <key>AudioCodecs</key>
        <dict><key>MP3</key><dict><key>Stereo</key><true/></dict><key>BuildID</key><string>inner</string></dict>
        <key>BuildID</key>
        <string>9.0.4</string>
        <key>FireWireGUID</key>
        <string>000A27001A2B3C4D</string>
        <key>AlbumArt</key>
        <array>
        <key>1055</key>
        <dict><key>FormatId</key><integer>1055</integer></dict>
        <key>1061</key>
        <dict><key>FormatId</key><integer>1061</integer></dict>
        </array>
        <key>SerialNumber</key>
        <string>8K0230ZZ9ZU</string>
        <key>UpdaterFamilyID</key>
        <integer>\(family)</integer>
        <key>VisibleBuildID</key>
        <string>\(version)</string>
        <key>RAM</key>
        <integer>64</integer>
        <key>MaxTracks</key>
        <integer>65534</integer>
        <key>CorruptDataPartition</key>
        <false/>
        <key>BatteryPollInterval</key>
        <integer>30</integer>
        \(extra)
        </dict>
        </plist>
        """
    }
    static func info(version: String = "2.0.4", family: Int = 35) -> SysInfo { SysInfo(parsing: Data(text(version: version, family: family).utf8))! }
}

@Suite struct SysInfoTests {
    @Test func keepsPlainValuesOfTheOuterList() throws {
        // Where nothing is missing, it agrees with macOS.
        let list = try #require(try PropertyListSerialization.propertyList(from: Data(SampleInfo.text().utf8), format: nil) as? [String: Any])
        let i = SampleInfo.info()
        #expect(i["VisibleBuildID"] == "2.0.4"); #expect(i["BuildID"] == "9.0.4"); #expect(i.number("UpdaterFamilyID") == 35)
        #expect(i.flag("CorruptDataPartition") == false); #expect(i["SerialNumber"] == "8K0230ZZ9ZU"); #expect(i["FormatId"] == nil); #expect(!i.isCutOff)
        for (key, value) in list { if let text = value as? String { #expect(i[key] == text) } }
    }

    @Test func malformedInputNeverCrashes() {
        #expect(SysInfo(parsing: Data()) == nil); #expect(SysInfo(parsing: Data(count: 4096)) == nil)
        #expect(SysInfo(parsing: Data("hello".utf8)) == nil); #expect(SysInfo(parsing: Data([0xFF, 0xFE, 0x00, 0x3C])) == nil)
        let whole = Data(SampleInfo.text().utf8)
        for n in stride(from: 0, to: whole.count, by: 7) { if let i = SysInfo(parsing: whole.prefix(n)) { #expect(i.isCutOff); #expect(i["BuildID"] != "inner") } }
        // Zeros at the end, as in a buffer that wasn't filled.
        #expect(SysInfo(parsing: whole + Data(count: 100))?.isCutOff == false)
        #expect(SysInfo(parsing: Data("<plist><dict><string>no key</string><key>A</key><array/><string>b</string></dict></plist>".utf8)) == nil)
    }

    private func serve(_ all: Data, failAt: Int? = nil) -> (Int) throws(SysInfoFailure) -> Data {
        { n throws(SysInfoFailure) in
            if n == failAt { throw SysInfoFailure("broken pipe") }
            return Data(all.dropFirst(n * SysInfoPages.pageSize).prefix(SysInfoPages.pageSize))
        }
    }

    @Test func piecesAreJoined() throws {
        let long = Data(SampleInfo.text(extra: String(repeating: "<key>Filler</key><string>abcdefgh</string>\n", count: 400) + "<key>Last</key><string>yes</string>").utf8)
        #expect(long.count > 3 * SysInfoPages.pageSize)
        let i = try SysInfoPages.collect(serve(long))
        #expect(i["Last"] == "yes"); #expect(!i.isCutOff)
        // A length that is an exact number of pages ends with an empty one.
        let padded = long + Data(repeating: 0x0A, count: SysInfoPages.pageSize - long.count % SysInfoPages.pageSize)
        #expect(try SysInfoPages.collect(serve(padded))["Last"] == "yes")
        // An error halfway keeps what's there and says so.
        let half = try SysInfoPages.collect(serve(long, failAt: 2))
        #expect(half["VisibleBuildID"] == "2.0.4"); #expect(half.isCutOff)
    }

    @Test func failuresAreExplained() {
        #expect(throws: SysInfoFailure("broken pipe")) { try SysInfoPages.collect(serve(Data(), failAt: 0)) }
        #expect(throws: SysInfoFailure("the iPod answered with nothing")) { try SysInfoPages.collect(serve(Data())) }
        #expect(throws: SysInfoFailure.self) { try SysInfoPages.collect(serve(Data("garbage".utf8))) }
        // A device that never stops answering.
        #expect(throws: SysInfoFailure.self) { try SysInfoPages.collect { _ in Data(repeating: 0x41, count: SysInfoPages.pageSize) } }
    }

    /// An answer that fills its last piece looks unfinished, and the iPod may refuse to give more.
    @Test func anAnswerThatFillsItsLastPiece() throws {
        for pages in 1...3 {
            var text = SampleInfo.text()
            text = text.replacing("</plist>", with: "<!--" + String(repeating: "x", count: pages * SysInfoPages.pageSize - text.utf8.count - 7) + "--></plist>")
            let all = Data(text.utf8)
            try #require(all.count == pages * SysInfoPages.pageSize)
            for info in [try SysInfoPages.collect(serve(all)), try SysInfoPages.collect(serve(all, failAt: pages))] { #expect(!info.isCutOff); #expect(info["SerialNumber"] == "8K0230ZZ9ZU") }
        }
    }

    @Test func plainTextFile() {
        let t = parseSysInfoText("BoardHwName: iPod X\r\nvisibleBuildID: 0x02058000 (2.0.5)\n\nnonsense\npszSerialNumber:\n")
        #expect(t["BoardHwName"] == "iPod X"); #expect(t["visibleBuildID"] == "0x02058000 (2.0.5)"); #expect(t["pszSerialNumber"] == ""); #expect(t.count == 3)
    }

    @Test func serialNumbers() {
        #expect(Classic.made(serial: "8K0230ZZ9ZU").map { [$0.year, $0.week] } == [2010, 23]); #expect(Classic.made(serial: "8K747000YMX").map { [$0.year, $0.week] } == [2007, 47])
        #expect(Classic.made(serial: "8K099000YMX") == nil); #expect(Classic.made(serial: "8K547000YMX") == nil); #expect(Classic.made(serial: nil) == nil)
        #expect(ClassicFirmware.isOlder("2.0.4", than: "2.0.10")); #expect(!ClassicFirmware.isOlder("2.0.4", than: "2.0.4"))
    }
}
