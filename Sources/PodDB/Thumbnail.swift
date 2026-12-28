import CoreGraphics
import Foundation
import ImageIO

/// A picture size the iPod keeps in its own `.ithmb` files: raw RGB565, little-endian, no header.
public struct ArtworkFormat: Sendable, Hashable, Codable {
    public let id: UInt32
    public let side: Int
    public let bytesPerRow: Int
    public var byteCount: Int { bytesPerRow * side }

    public init(id: UInt32, side: Int, bytesPerRow: Int? = nil) { self.id = id; self.side = side; self.bytesPerRow = bytesPerRow ?? (side * 2 + 3) / 4 * 4 }

    /// What genuine iTunes output for a 7th generation classic contains. 1061 is 55 pixels wide in rows of 112 bytes.
    public static let classic: [ArtworkFormat] = [
        ArtworkFormat(id: 1055, side: 128), ArtworkFormat(id: 1060, side: 320), ArtworkFormat(id: 1061, side: 55),
    ]
}

public enum ThumbnailError: Error, Equatable, Sendable { case unreadableImage }

public enum Thumbnail {
    /// Renders a cover (JPEG, PNG, anything ImageIO reads) in every format. Covers that aren't square get black bars.
    public static func render(_ image: Data, formats: [ArtworkFormat] = ArtworkFormat.classic) throws -> [UInt32: [UInt8]] {
        guard let source = CGImageSourceCreateWithData(image as CFData, nil), CGImageSourceGetCount(source) > 0 else { throw ThumbnailError.unreadableImage }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: (formats.map(\.side).max() ?? 320) * 2,
        ]
        guard let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw ThumbnailError.unreadableImage }
        var out: [UInt32: [UInt8]] = [:]
        for f in formats { out[f.id] = try render(picture, f) }
        return out
    }

    static func render(_ picture: CGImage, _ format: ArtworkFormat) throws -> [UInt8] {
        let side = format.side
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw ThumbnailError.unreadableImage }
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.interpolationQuality = .high
        let scale = Double(side) / Double(max(picture.width, picture.height))
        let w = (Double(picture.width) * scale).rounded(), h = (Double(picture.height) * scale).rounded()
        context.draw(picture, in: CGRect(x: ((Double(side) - w) / 2).rounded(), y: ((Double(side) - h) / 2).rounded(), width: w, height: h))
        guard let data = context.data else { throw ThumbnailError.unreadableImage }
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        var out = [UInt8](repeating: 0, count: format.byteCount)
        for y in 0..<side {
            for x in 0..<side {
                let p = (y * side + x) * 4
                func scaled(_ v: UInt8, _ top: UInt16) -> UInt16 { (UInt16(v) * top + 127) / 255 }
                let v = scaled(pixels[p], 31) << 11 | scaled(pixels[p + 1], 63) << 5 | scaled(pixels[p + 2], 31)
                out[y * format.bytesPerRow + 2 * x] = UInt8(truncatingIfNeeded: v)
                out[y * format.bytesPerRow + 2 * x + 1] = UInt8(v >> 8)
            }
        }
        return out
    }
}
