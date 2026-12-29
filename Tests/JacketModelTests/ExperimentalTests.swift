import Foundation
@testable import JacketModel
@testable import PodDevice
import PodDiagnostics
import PodSync
import Testing
import TestSupport

@Suite @MainActor struct ExperimentalTests {
    let scratch = Scratch()

    func model(_ number: String, _ preferences: Preferences = Preferences(inMemory: ())) async throws -> AppModel {
        let home = scratch.folder("home"), music = scratch.folder("music"), volume = scratch.folder("ipod")
        if !FileManager.default.fileExists(atPath: volume.appending(path: "iPod_Control").path) { try FakePod.make(at: volume, foreignTracks: 0, model: number); try FakeLibrary.make(at: music) }
        let m = AppModel(backend: LiveBackend(home: home, onlyVolume: volume), preferences: preferences, home: home)
        m.start()
        m.chooseLibrary(music)
        _ = await wait { m.libraryState == .ready && m.device != .none }
        return m
    }

    @Test func asksOnceBeforeTheFirstSync() async throws {
        let preferences = Preferences(inMemory: ()), m = try await model("A002", preferences)
        #expect(await wait { m.podPage.kind == .experimental })
        #expect(m.podPage.text.contains("never tried on a real iPod 30 GB (5th generation)") && !m.syncButton.isEnabled)
        #expect(m.podPage.text.hasSuffix("until you put the backup back."))
        m.sync()
        #expect(!m.isSyncing)
        m.show(.changes)
        #expect(m.note("experimental")?.actions == [.tryExperimental])
        m.perform(.tryExperimental)
        #expect(m.note("experimental") == nil && m.podPage.kind == .pending && m.syncButton.isEnabled)
        m.sync()
        try #require(await wait { m.latest != nil })
        #expect(m.latest?.report.ending == .complete && m.note("sync") == nil)
        // Not again, not even on a Mac that doesn't remember the answer.
        #expect(!m.needsConsent)
        #expect(try await !model("A002").needsConsent)
    }

    @Test func theClassicIsNeverAsked() async throws {
        let m = try await model("C293")
        #expect(await wait { m.podPage.kind == .pending })
        #expect(!m.needsConsent && m.note("experimental") == nil)
    }

    @Test(arguments: [("C031", "signature that jacket can't make"), ("A947", "removing the songs"), ("8541", "FireWire")]) func saysWhyNot(_ number: String, _ why: String) async throws {
        let m = try await model(number)
        #expect(await wait { m.podPage.kind == .unsupported })
        #expect(m.podPage.text.contains(why) && !m.syncButton.isEnabled)
    }

    @Test func anExperimentalOneWithoutDatabaseIsSetUpElsewhere() async throws {
        let volume = scratch.folder("ipod")
        let pod = try FakePod.make(at: volume, model: "B261")
        try FakeLibrary.make(at: scratch.folder("music"))
        try FileManager.default.removeItem(at: pod.layout.database)
        let m = try await model("B261")
        #expect(await wait { m.podPage.kind == .refused })
        #expect(m.podPage.text.contains("Its songs may still be there.") && m.podPage.text.contains("copy what you need first"))
    }

    @Test nonisolated func anEmptyExperimentalOneSaysWhatRestoringCosts() throws {
        let image = try DiskImage(.hfsPlusJournaled), scratch = Scratch()
        func look(_ product: Int) throws -> ConnectedPod? {
            let pod = try #require(Pod(at: image.volume) { _ in USBIdentity(vendorID: USBIdentity.apple, productID: product, serialNumber: Sample.guid.description) })
            guard case .pod(let found) = LiveBackend(home: scratch.folder("home"), onlyVolume: image.volume).device(PodConnection(pod)) else { return nil }
            return found
        }
        #expect(try look(0x1260)?.problem == .refused(Wording.blankElsewhere))
        #expect(Wording.blankElsewhere.contains("by restoring it. That erases everything"))
        // The classic is still set up by jacket.
        #expect(try look(USBIdentity.classicProduct)?.problem == .blank)
    }

    /// The page, the demo and Diagnostics all say what the gate goes by.
    @Test(arguments: [DemoScene.experimental, .unsupported, .selection]) func everyPartSaysTheSame(scene: DemoScene) async throws {
        let backend = DemoBackend(scene), m = DemoBackend.model(scene)
        m.start()
        try #require(await wait { m.libraryState == .ready && m.connectedPod != nil })
        let pod = try #require(m.connectedPod), sync = Report(try await backend.gather(pod) { _ in })["identity.sync"]
        switch scene {
        case .experimental: #expect(m.podPage.kind == .experimental && sync?.value == "experimental")
        case .unsupported: #expect(m.podPage.kind == .unsupported && sync?.value == "not possible"); #expect(m.podPage.text.hasPrefix(pod.model.generation.refusal) && sync?.meaning.hasPrefix(pod.model.generation.refusal) == true)
        default: #expect(m.podPage.kind == .pending && sync == nil)
        }
        #expect(m.podPage.kind == .unsupported || pod.model.generation.capabilities != nil)
    }
}
