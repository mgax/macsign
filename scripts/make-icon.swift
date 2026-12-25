// Draws the app icon: swift scripts/make-icon.swift scripts/AppIcon.icns
import AppKit

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
        blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

/// Draws on a 1024-point canvas, with the origin at the bottom left.
func draw(_ c: CGContext) {
    func gradient(_ path: CGPath, _ top: Int, _ bottom: Int) {
        let box = path.boundingBox
        c.saveGState()
        c.addPath(path)
        c.clip()
        let g = CGGradient(colorsSpace: nil, colors: [color(top), color(bottom)] as CFArray, locations: nil)!
        c.drawLinearGradient(
            g, start: CGPoint(x: 0, y: box.maxY), end: CGPoint(x: 0, y: box.minY), options: [])
        c.restoreGState()
    }
    func shadowed(_ path: CGPath, blur: CGFloat, drop: CGFloat, alpha: CGFloat) {
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -drop * c.ctm.a), blur: blur * c.ctm.a, color: color(0, alpha))
        c.addPath(path)
        c.setFillColor(color(0xFFFFFF))
        c.fillPath()
        c.restoreGState()
    }

    // Background, on Apple's icon grid
    let tile = CGPath(
        roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185,
        transform: nil)
    shadowed(tile, blur: 24, drop: 10, alpha: 0.3)
    gradient(tile, 0x4C8DF6, 0x1B3FA8)

    // Page
    let page = CGPath(
        roundedRect: CGRect(x: 282, y: 212, width: 460, height: 600), cornerWidth: 28, cornerHeight: 28,
        transform: nil)
    shadowed(page, blur: 36, drop: 14, alpha: 0.35)
    gradient(page, 0xFFFFFF, 0xEEF2FA)
    c.setLineCap(.round)
    c.setLineJoin(.round)
    c.setStrokeColor(color(0xBCC7DC))
    c.setLineWidth(24)
    for (y, end) in [(736, 560), (676, 676), (616, 676), (556, 610)] as [(CGFloat, CGFloat)] {
        c.move(to: CGPoint(x: 348, y: y))
        c.addLine(to: CGPoint(x: end, y: y))
    }
    c.strokePath()

    // Handwritten signature
    c.setStrokeColor(color(0x14296B))
    c.setLineWidth(20)
    c.move(to: CGPoint(x: 336, y: 352))
    c.addCurve(to: CGPoint(x: 424, y: 474), control1: CGPoint(x: 380, y: 370), control2: CGPoint(x: 446, y: 450))
    c.addCurve(to: CGPoint(x: 412, y: 346), control1: CGPoint(x: 396, y: 500), control2: CGPoint(x: 376, y: 352))
    c.addCurve(to: CGPoint(x: 484, y: 414), control1: CGPoint(x: 446, y: 342), control2: CGPoint(x: 462, y: 414))
    c.addCurve(to: CGPoint(x: 508, y: 356), control1: CGPoint(x: 504, y: 414), control2: CGPoint(x: 480, y: 358))
    c.addCurve(to: CGPoint(x: 566, y: 404), control1: CGPoint(x: 536, y: 354), control2: CGPoint(x: 546, y: 404))
    c.addCurve(to: CGPoint(x: 620, y: 372), control1: CGPoint(x: 584, y: 404), control2: CGPoint(x: 574, y: 362))
    c.strokePath()

    // Seal, overlapping the page's corner
    let center = CGPoint(x: 726, y: 306)
    let seal = CGMutablePath()
    for i in 0..<120 {
        let angle = CGFloat(i) / 120 * 2 * .pi
        let radius = 118 + 9 * cos(angle * 12)
        let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        i == 0 ? seal.move(to: point) : seal.addLine(to: point)
    }
    seal.closeSubpath()
    shadowed(seal, blur: 26, drop: 10, alpha: 0.4)
    gradient(seal, 0x43D17A, 0x159A4C)
    c.setStrokeColor(color(0xFFFFFF))
    c.setLineWidth(30)
    c.move(to: CGPoint(x: 672, y: 306))
    c.addLine(to: CGPoint(x: 710, y: 266))
    c.addLine(to: CGPoint(x: 782, y: 350))
    c.strokePath()
}

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: iconset) }

// No 16 or 32: macOS puts a grey plate behind those, but scales the larger ones down cleanly.
for points in [128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        draw(context)
        let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: iconset.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
    }
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }
