import Foundation
import PodDevice

/// Which model each iPod is, as far as its own serial number told. The iPod is only asked when somebody wants a diagnosis,
/// so the answer is kept for everything else that shows the iPod.
public struct ModelStore: Sendable {
    private let file: URL
    /// `home` is jacket's folder.
    public init(home: URL) { file = home.appending(path: "models.json") }

    /// By the iPods' GUIDs.
    public var all: [String: PodModel] { (try? JSONDecoder().decode([String: PodModel].self, from: Data(contentsOf: file))) ?? [:] }

    /// Keeps the model if the iPod itself just gave its serial number and that says the colour.
    public func remember(_ facts: Facts) {
        guard let pod = facts.guid, facts.sysInfo.value?["SerialNumber"] != nil, facts.model.finish != nil else { return }
        var list = all
        if list[pod] == facts.model { return }
        list[pod] = facts.model
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(list).write(to: file, options: .atomic)
    }
}
