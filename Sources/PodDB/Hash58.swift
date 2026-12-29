import CryptoKit
import Foundation

/// The iPod's FireWire GUID: eight bytes, also its USB serial number.
public struct FireWireGUID: Sendable, Hashable, Codable, CustomStringConvertible {
    public let bytes: [UInt8]

    /// Accepts exactly 16 hexadecimal digits, with or without "0x". All zeros is refused.
    public init?(_ text: String) {
        var t = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)))
        if t.hasPrefix("0x") || t.hasPrefix("0X") { t = t.dropFirst(2) }
        guard t.utf8.count == 16, t.utf8.allSatisfy({ Character(UnicodeScalar($0)).isHexDigit }), let v = UInt64(t, radix: 16), v != 0 else { return nil }
        bytes = (0..<8).map { UInt8(truncatingIfNeeded: v >> (56 - 8 * UInt64($0))) }
    }

    public var description: String { bytes.hex.uppercased() }

    public init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let guid = FireWireGUID(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a FireWire GUID"))
        }
        self = guid
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }
}

/// The signature the iPod classic and the third and fourth nano want in their database: an HMAC-SHA1 over the file with a key made from the device's GUID.
public enum Hash58 {
    static let scheme: UInt16 = 1
    static let schemeOffset = 0x30, signatureOffset = 0x58, signatureLength = 20
    /// Regions that count as zero while the signature is computed.
    private static let blanked = [0x18..<0x20, 0x32..<0x46, 0x58..<0x6C]

    /// Constant salt in front of the key material.
    private static let salt: [UInt8] = [
        0x67, 0x23, 0xFE, 0x30, 0x45, 0x33, 0xF8, 0x90, 0x99, 0x21, 0x07, 0xC1, 0xD0, 0x12, 0xB2, 0xA1, 0x07, 0x81,
    ]

    /// The AES S-box and its inverse, computed from their definition (FIPS 197, 5.1.1): inversion in GF(2^8) and an affine map.
    static let sBoxes: (forward: [UInt8], inverse: [UInt8]) = {
        func multiply(_ a: UInt8, _ b: UInt8) -> UInt8 {
            var a = a, b = b, product: UInt8 = 0
            while b != 0 {
                if b & 1 != 0 { product ^= a }
                a = a << 1 ^ (a & 0x80 != 0 ? 0x1B : 0)
                b >>= 1
            }
            return product
        }
        var forward = [UInt8](repeating: 0, count: 256), inverse = forward
        for x in 0...255 {
            let x = UInt8(x)
            var reciprocal: UInt8 = x == 0 ? 0 : 1
            if x != 0 { for _ in 0..<254 { reciprocal = multiply(reciprocal, x) } }
            var y: UInt8 = 0x63
            for shift in 0..<5 { y ^= reciprocal << UInt8(shift) | (shift == 0 ? 0 : reciprocal >> UInt8(8 - shift)) }
            forward[Int(x)] = y
            inverse[Int(y)] = x
        }
        return (forward, inverse)
    }()

    static func key(for guid: FireWireGUID) -> SymmetricKey {
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        var material = salt
        for pair in 0..<4 {
            let a = Int(guid.bytes[2 * pair]), b = Int(guid.bytes[2 * pair + 1])
            let multiple = a == 0 || b == 0 ? 1 : a / gcd(a, b) * b
            for half in [multiple >> 8 & 0xFF, multiple & 0xFF] { material += [sBoxes.forward[half], sBoxes.inverse[half]] }
        }
        // HMAC pads a short key with zeros to the 64-byte block by itself.
        return SymmetricKey(data: Data(Insecure.SHA1.hash(data: material)))
    }

    /// The signature the database should carry for this device.
    public static func signature(of database: [UInt8], guid: FireWireGUID) throws -> [UInt8] {
        guard database.count >= 0xF4, database.starts(with: Array("mhbd".utf8)) else { throw PodDBError.truncated(at: 0) }
        var copy = database
        for range in blanked { for i in range { copy[i] = 0 } }
        copy.set16(scheme, at: schemeOffset)
        return Array(HMAC<Insecure.SHA1>.authenticationCode(for: copy, using: key(for: guid)))
    }

    public static func sign(_ database: inout [UInt8], guid: FireWireGUID) throws {
        let s = try signature(of: database, guid: guid)
        database.set16(scheme, at: schemeOffset)
        database.replaceSubrange(signatureOffset..<signatureOffset + signatureLength, with: s)
    }

    /// Whether the database carries this device's signature. Throws if it uses another scheme than the classic's.
    public static func verify(_ database: [UInt8], guid: FireWireGUID) throws -> Bool {
        let s = try signature(of: database, guid: guid)
        let used = database.u16(schemeOffset)
        guard used == scheme else { throw PodDBError.unsupportedSignature(scheme: Int(used)) }
        return Array(database[signatureOffset..<signatureOffset + signatureLength]) == s
    }
}
