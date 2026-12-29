import Foundation
import PodDevice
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

/// Looking at an iPod never sends it a request. DiagnosticsTests has the other half.
@Suite struct SerialNumberTests {
    @Test func lookingDoesntAsk() async throws {
        let s = Scratch()
        try FakePod.make(at: s.url)
        let backend = LiveBackend(home: s.url, onlyVolume: s.url) { _ in Issue.record("asked without being told to"); return .missing("") }
        guard case .pod(let pod) = await backend.currentDevice() else { Issue.record("no iPod"); return }
        #expect(pod.model == PodModel(orderNumber: "MC293") && pod.state?.model == pod.model)
    }
}
