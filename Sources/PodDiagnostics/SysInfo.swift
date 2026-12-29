import Foundation

/// The iPod's description of itself, "SysInfoExtended": a property list. This reads it as XML and keeps the plain values
/// of the outermost dictionary, because a property list parser gives nothing at all if the iPod's answer was cut off.
public struct SysInfo: Sendable, Hashable, Codable {
    public var values: [String: String]
    /// The text ended before the list did.
    public var isCutOff: Bool

    public init(values: [String: String], isCutOff: Bool = false) { self.values = values; self.isCutOff = isCutOff }

    /// Nil if nothing in there can be used.
    public init?(parsing data: Data) {
        // Chunks from the device may be filled up with zeros.
        var data = data
        while let last = data.last, last == 0 { data.removeLast() }
        guard !data.isEmpty else { return nil }
        let reader = Reader(), parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        let whole = parser.parse()
        guard !reader.values.isEmpty else { return nil }
        values = reader.values
        isCutOff = !whole
    }

    public subscript(_ key: String) -> String? { values[key].flatMap { $0.isEmpty ? nil : $0 } }
    public func number(_ key: String) -> Int? { self[key].flatMap(Int.init) }
    public func flag(_ key: String) -> Bool? { switch self[key] { case "true": true; case "false": false; default: nil } }

    private final class Reader: NSObject, XMLParserDelegate {
        var values: [String: String] = [:]
        private var depth = 0, key: String?, text = ""
        func parser(_: XMLParser, didStartElement name: String, namespaceURI _: String?, qualifiedName _: String?, attributes _: [String: String]) {
            text = ""
            if name == "dict" || name == "array" { depth += 1; if depth == 2 { key = nil } }
        }
        func parser(_: XMLParser, foundCharacters s: String) { text += s }
        func parser(_: XMLParser, didEndElement name: String, namespaceURI _: String?, qualifiedName _: String?) {
            if name == "dict" || name == "array" { depth -= 1; return }
            guard depth == 1 else { return }
            switch name {
            case "key": key = text.trimmingCharacters(in: .whitespacesAndNewlines)
            case "true", "false": if let key { values[key] = name }; key = nil
            case "string", "integer", "real", "date": if let key { values[key] = text.trimmingCharacters(in: .whitespacesAndNewlines) }; key = nil
            default: key = nil
            }
        }
    }
}

/// Why the iPod's description couldn't be read.
public struct SysInfoFailure: Error, Sendable, Hashable, Codable, CustomStringConvertible {
    public var description: String
    public init(_ text: String) { description = text }
}

/// Puts the description together from the pieces an iPod hands out.
public enum SysInfoPages {
    /// Bytes asked for at a time, as libgpod does. A shorter answer is the last one.
    public static let pageSize = 0x1000
    /// The descriptions of both kinds of classic that have been published are about 18 KB.
    static let mostPages = 64

    public static func collect(_ page: (Int) throws(SysInfoFailure) -> Data) throws(SysInfoFailure) -> SysInfo {
        var all = Data()
        for n in 0..<mostPages {
            let part: Data
            do { part = try page(n) } catch {
                // What came before may still be worth something.
                // It may even be all of it: after an answer that fills its last piece, an iPod can refuse to give more.
                if let sofar = SysInfo(parsing: all) { return sofar }
                throw error
            }
            all += part
            if part.count < pageSize { break }
        }
        guard !all.isEmpty else { throw SysInfoFailure("the iPod answered with nothing") }
        guard let info = SysInfo(parsing: all) else { throw SysInfoFailure("the iPod's answer of \(all.count) bytes isn't the expected list") }
        return info
    }
}

/// The plain text file `SysInfo` of older firmware and other programs.
public func parseSysInfoText(_ text: String) -> [String: String] {
    var out: [String: String] = [:]
    for line in text.split(whereSeparator: \.isNewline) {
        guard let colon = line.firstIndex(of: ":") else { continue }
        out[line[..<colon].trimmingCharacters(in: .whitespaces)] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    }
    return out
}
