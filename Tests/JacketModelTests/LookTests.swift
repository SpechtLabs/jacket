import CoreGraphics
import Foundation
import PodDB
@testable import PodDevice
import PodSync
import TestSupport
import Testing
@testable import JacketModel

@Suite @MainActor struct ColourTests {
    func model(_ pod: PodModel?, _ scene: DemoScene = .past) async -> AppModel {
        let m = DemoBackend.model(scene, showing: pod)
        m.start()
        _ = await wait { m.device != .none || scene == .neverPod }
        return m
    }

    @Test func aKnownOrderNumberIsCertain() async {
        let m = await model(PodModel(orderNumber: "MC297"))
        #expect(m.podFinish == .init(.black) && m.finishChoices.isEmpty && m.podDescription == "iPod classic 160 GB (late 2009), black")
        m.choose(finish: .init(.silver))
        #expect(m.podFinish == .init(.black))
    }

    @Test func aGuessCanBeCorrected() async {
        let m = await model(PodModel(serialNumber: "8K123456" + "9ZU"))
        #expect(m.podFinish == .init(.black) && m.finishChoices == [.init(.silver), .init(.black)])
        m.choose(finish: .init(.silver))
        #expect(m.podFinish == .init(.silver) && m.podDescription.hasSuffix(", silver"))
        m.choose(finish: nil)
        #expect(m.podFinish == .init(.black))
    }

    @Test func anUnknownColourIsSaidAndCanBeChosen() async {
        let m = await model(PodModel.identify(usbProduct: USBIdentity.classicProduct))
        #expect(m.podFinish == nil && m.podDescription == "iPod classic, colour not known")
        // It was never sold in blue.
        m.choose(finish: .init(.blue))
        #expect(m.podFinish == nil)
        m.choose(finish: .init(.black))
        #expect(m.podFinish == .init(.black))
        // Still so when the iPod is away.
        m.eject()
        #expect(await wait { m.connectedPod == nil })
        #expect(m.podFinish == .init(.black))
    }

    @Test func thereIsNothingToChooseWithoutAnIPod() async {
        let m = await model(nil, .neverPod)
        #expect(m.finishChoices.isEmpty && m.podFinish == nil && m.podModel == .unknown)
    }

    /// The colour survives the way into the preferences.
    @Test func everyFinishCanBeWrittenDown() {
        for g in PodModel.Generation.allCases { for f in g.finishes { #expect(PodModel.Finish(description: f.description) == f); #expect(PodModel(description: "\(g.rawValue) \(f)")?.finish == f) } }
        #expect(PodModel.Finish(description: "") == nil && PodModel.Finish(description: "mauve") == nil && PodModel(description: "classic2009 blue") == nil && PodModel(description: "nano8") == nil)
    }
}

/// The colour of a real iPod whose files say nothing, over the serial number it's asked for.
@Suite struct SerialNumberTests {
    @Test func aFolderIsNeverAsked() async throws {
        let s = Scratch()
        try FakePod.make(at: s.url)
        let backend = LiveBackend(home: s.url, onlyVolume: s.url) { _ in Issue.record("asked a folder"); return nil }
        guard case .pod(let pod) = await backend.currentDevice() else { Issue.record("no iPod"); return }
        #expect(pod.model == PodModel(orderNumber: "MC293") && pod.state?.model == pod.model)
    }
}

@Suite struct LookTests {
    private static let generations = PodModel.Generation.allCases

    @Test(arguments: generations) func everythingIsWhereItCanBe(generation: PodModel.Generation) throws {
        let look = PodLook(generation), whole = CGRect(origin: .zero, size: look.size)
        #expect((look.window == nil) == (look.screen == nil))
        if let window = look.window, let screen = look.screen {
            #expect(whole.contains(window) && window.contains(screen))
            // The screens' real shapes, as width to height.
            let shape: Double = switch generation {
            case .first, .second, .firstOrSecond, .third, .fourth, .photo, .mini1, .mini2, .miniAny: 5.0 / 4
            case .nano4: 3.0 / 4
            case .nano5: 240.0 / 376
            case .nano6: 1
            case .nano7: 240.0 / 432
            default: 4.0 / 3
            }
            #expect(abs(screen.width / screen.height / shape - 1) < 0.02)
            #expect(abs(look.canvas.width / look.canvas.height / shape - 1) < 0.02)
        }
        #expect((generation.family == .shuffle) == (look.screen == nil))
        var frames: [CGRect] = []
        switch look.controls {
        case .clickWheel(let w), .pad(let w): frames = [w.frame]; #expect(w.button < w.diameter / 1.4)
        case .home(let w): #expect(look.window!.contains(w.frame) && !look.screen!.intersects(w.frame))
        case .ring(let w, let scroll): frames = [w.frame]; #expect(w.button < scroll && scroll < w.diameter)
        case .row(let y, let d, let pitch, let w): frames = [w.frame, CGRect(x: look.size.width / 2 - 1.5 * pitch - d / 2, y: y - d / 2, width: 3 * pitch + d, height: d)]; #expect(d < pitch && !frames[0].intersects(frames[1]))
        case .clip(let r): frames = [r]
        case .none: #expect(generation == .nano6)
        }
        for f in frames { #expect(whole.contains(f) && look.window.map { !$0.intersects(f) } ?? true) }
        for r in look.top { #expect(r.lowerBound > 0 && r.upperBound < look.size.width) }
        // It fits next to the text, and small ones don't disappear.
        let scale = look.scale(fitting: 430)
        #expect(look.size.height * scale <= 432 && look.size.width * scale <= 290 && look.size.height * scale > 150)
    }

    @Test func differentIPodsLookDifferent() {
        let plain = Dictionary(grouping: Self.generations.filter { $0.candidates == [$0] }, by: { "\(PodLook($0))" }).values.filter { $0.count > 1 }.map(Set.init)
        // These really look the same from the front.
        #expect(Set(plain) == [[.first, .second], [.fifth, .fifthLate], [.classic2007, .classic2008, .classic2009], [.mini1, .mini2]])
        #expect(PodLook(.classic2007, .init(.black)) != PodLook(.classic2009, .init(.black)))
        #expect(PodLook(.classicAny) == PodLook(.classic2009, .init(.silver)) && PodLook(.unknown) == PodLook(.classicAny))
        for g in Self.generations {
            // Every colour has one of its own, within a year.
            for year in Set(g.finishes.map(\.year)) {
                let all = g.finishes.filter { $0.year == year }, looks = all.map { PodLook(g, $0) }
                for i in looks.indices { for j in 0..<i { #expect(looks[i] != looks[j], "\(g) \(all[i]) \(all[j])") } }
            }
        }
    }
}

/// iPods that jacket recognises and doesn't write to.
@Suite @MainActor struct UnsupportedTests {
    @Test func offersNothingThatWrites() async throws {
        let m = DemoBackend.model(.selection, showing: PodModel(.nano4, source: .usb))
        m.start()
        try #require(await wait { m.libraryState == .ready && m.connectedPod != nil })
        for generation in PodModel.Generation.allCases where generation.family != .classic {
            m.received(.pod(ConnectedPod(id: "\(generation)", name: "Other", volume: URL(filePath: "/x"), state: nil, model: PodModel(generation, source: .usb), problem: .unsupported)))
            check(m, generation)
        }
        m.eject()
        #expect(await wait { m.wasEjected })
        #expect(m.podPage.headline == "Other is safe to unplug")
    }

    private func check(_ m: AppModel, _ generation: PodModel.Generation) {
        #expect(m.podPage.kind == .unsupported && m.podModel.generation == generation)
        #expect(m.podState == nil && m.plan == nil && m.changeRows.isEmpty && m.firstContact == nil)
        #expect(!m.syncButton.isEnabled && !m.canForget && !m.isErasing && m.canEject)
        for screen in Screen.allCases {
            m.show(screen)
            for note in m.notes where note.id == "unsupported" { #expect(note.actions.isEmpty) }
            #expect(!m.notes.flatMap(\.actions).contains { [.setUpPod, .usePod].contains($0) })
        }
        m.sync(); m.setUpPod(); m.forgetPod(); m.pressSyncButton()
        #expect(!m.isSyncing && m.podPage.kind == .unsupported)
    }

    /// A real disk that says it's a nano, even with a database jacket could read and sign.
    @Test(arguments: [0x1201, 0x1209, 0x120A, 0x1262, 0x1303]) func theRealBackendOnlyNamesIt(product: Int) async throws {
        let image = try DiskImage(.hfsPlusJournaled), scratch = Scratch()
        try FakePod.make(at: image.volume)
        let pod = try #require(Pod(at: image.volume) { _ in USBIdentity(vendorID: USBIdentity.apple, productID: product, serialNumber: Sample.guid.description) }), before = content(image.volume)
        let backend = LiveBackend(home: scratch.url, onlyVolume: image.volume)
        guard case .pod(let found) = backend.device(PodConnection(pod)) else { Issue.record("not found"); return }
        #expect(found.problem == .unsupported && found.state == nil && !found.finderMaySync)
        // The order number in the files is a classic's; the device itself is believed.
        #expect(found.model == PodModel(PodModel.products[product]!, source: .usb))
        #expect(throws: GateError.unsupportedModel) { try WriteAccess.checking(pod) }
        #expect(content(image.volume) == before)
    }

    @Test func asksARealIPodForItsSerialNumber() async throws {
        let image = try DiskImage(.hfsPlusJournaled), scratch = Scratch()
        try FakePod.make(at: image.volume)
        try Data().write(to: PodLayout(volume: image.volume).device.appending(path: "SysInfo"))
        let pod = try #require(Pod(at: image.volume) { _ in USBIdentity(vendorID: USBIdentity.apple, productID: USBIdentity.classicProduct, serialNumber: Sample.guid.description) })
        #expect(pod.model == PodModel(.classicAny, source: .usb))
        let backend = LiveBackend(home: scratch.url) { $0.path == image.volume.path ? "8K1234569ZU" : nil }
        guard case .pod(let found) = backend.device(PodConnection(pod)) else { Issue.record("not found"); return }
        #expect(found.problem == nil && found.model.finish == .init(.black) && found.state?.model == found.model && found.state?.modelName == "iPod classic 160 GB (late 2009)")
    }

    /// The nano on the cable is drawn, not the classic that was here last, and that one is back afterwards.
    @Test func anotherIPodDoesntHideTheLastOne() async throws {
        let m = DemoBackend.model(.noPod)
        m.start()
        try #require(await wait { m.libraryState == .ready })
        let classic = m.podModel
        #expect(classic.family == .classic)
        m.received(.withoutDisk(AttachedPod(id: "x", model: PodModel(.nano3, source: .usb))))
        #expect(m.podModel.generation == .nano3 && m.podPage.kind == .mounting)
        m.received(.pod(ConnectedPod(id: "x", name: "Nano", volume: URL(filePath: "/x"), state: nil, model: PodModel(.nano3, source: .usb), problem: .unsupported)))
        #expect(m.podPage.kind == .unsupported)
        m.choose(finish: .init(.blue))
        #expect(m.podFinish == .init(.blue))
        m.received(.none)
        #expect(m.podModel == classic && m.podFinish == classic.finish && m.podName == "Marlow's iPod")
    }
}
