// Draws the app icon: a record jacket from the front, its sleeve half out, the record in orange.
// Usage: swift icon.swift <folder.iconset>. scripts/icon.sh runs this and packs the result.
import CoreGraphics
import Foundation
import ImageIO

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ hex: Int, _ alpha: Double = 1) -> CGColor {
    CGColor(colorSpace: space, components: [Double(hex >> 16 & 255) / 255, Double(hex >> 8 & 255) / 255, Double(hex & 255) / 255, alpha])!
}

/// All measures are on a canvas of 1024 points, origin at the bottom left.
func draw(_ c: CGContext, pixels: Int) {
    c.scaleBy(x: Double(pixels) / 1024, y: Double(pixels) / 1024)
    let isSmall = pixels <= 64
    func gradient(_ a: CGColor, _ b: CGColor, from: CGPoint, to: CGPoint) {
        c.drawLinearGradient(CGGradient(colorsSpace: space, colors: [a, b] as CFArray, locations: [0, 1])!, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    func shadowed(_ path: CGPath, _ fill: CGColor, blur: Double, x: Double, y: Double, alpha: Double) {
        c.saveGState()
        // Shadows ignore the scale, so they're scaled here.
        let k = Double(pixels) / 1024
        c.setShadow(offset: CGSize(width: x * k, height: y * k), blur: blur * k, color: rgb(0x000000, alpha))
        c.addPath(path); c.setFillColor(fill); c.fillPath()
        c.restoreGState()
    }

    // The tile that every Mac icon sits on.
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    shadowed(tile, rgb(0xF4EFE7), blur: 24, x: 0, y: -10, alpha: 0.3)
    c.addPath(tile); c.clip()
    gradient(rgb(0xFFFDF9), rgb(0xE6DED2), from: CGPoint(x: 512, y: 924), to: CGPoint(x: 512, y: 100))

    // The record, furthest out.
    let middle = CGPoint(x: 666, y: 512), radius = 186.0
    func disc(_ r: Double) -> CGPath { CGPath(ellipseIn: CGRect(x: middle.x - r, y: middle.y - r, width: 2 * r, height: 2 * r), transform: nil) }
    shadowed(disc(radius), rgb(0xD94F00), blur: 26, x: 4, y: -10, alpha: 0.35)
    c.saveGState()
    c.addPath(disc(radius)); c.clip()
    gradient(rgb(0xFF8A47), rgb(0xD94F00), from: CGPoint(x: 700, y: 740), to: CGPoint(x: 700, y: 290))
    if !isSmall {
        c.setStrokeColor(rgb(0x8E3200, 0.4)); c.setLineWidth(3)
        for r in stride(from: 100.0, to: radius - 6, by: 15) { c.addPath(disc(r)); c.strokePath() }
    }
    c.restoreGState()

    // The paper sleeve, open on the right, with a round window.
    let sleeve = CGMutablePath()
    sleeve.addRoundedRect(in: CGRect(x: 366, y: 316, width: 392, height: 392), cornerWidth: 10, cornerHeight: 10)
    let window = CGPath(ellipseIn: CGRect(x: middle.x - 62, y: middle.y - 62, width: 124, height: 124), transform: nil)
    c.saveGState()
    let paper = sleeve.subtracting(window)
    shadowed(paper, rgb(0xFFFFFF), blur: 18, x: 5, y: -6, alpha: 0.35)
    c.addPath(paper); c.clip()
    gradient(rgb(0xFFFFFF), rgb(0xE9E4DB), from: CGPoint(x: 500, y: 708), to: CGPoint(x: 500, y: 316))
    c.restoreGState()
    // The label's middle, seen through the window.
    c.addPath(disc(isSmall ? 20 : 13)); c.setFillColor(rgb(0xFFF6EE)); c.fillPath()

    // The jacket in front.
    let jacket = CGPath(roundedRect: CGRect(x: 172, y: 302, width: 420, height: 420), cornerWidth: 9, cornerHeight: 9, transform: nil)
    shadowed(jacket, rgb(0x2B2724), blur: 28, x: 8, y: -10, alpha: 0.5)
    c.saveGState()
    c.addPath(jacket); c.clip()
    gradient(rgb(0x47403B), rgb(0x211D1A), from: CGPoint(x: 220, y: 722), to: CGPoint(x: 520, y: 302))
    // The printed cover: a low sun over three stripes.
    c.setFillColor(rgb(0xFF8A47))
    c.saveGState()
    c.clip(to: CGRect(x: 172, y: 470, width: 420, height: 252))
    c.fillEllipse(in: CGRect(x: 262, y: 350, width: 240, height: 240))
    c.restoreGState()
    c.setFillColor(rgb(0xF4EFE7, 0.9))
    for (i, h) in (isSmall ? [40.0] : [22.0, 14, 7]).enumerated() { c.fill(CGRect(x: 172, y: 428 - Double(i) * 38, width: 420, height: h)) }
    c.restoreGState()
}

let folder = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = size * scale
        let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.interpolationQuality = .high
        draw(c, pixels: n)
        let file = folder.appending(path: "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png")
        let out = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(out, c.makeImage()!, nil)
        guard CGImageDestinationFinalize(out) else { fatalError("can't write \(file.path)") }
    }
}
