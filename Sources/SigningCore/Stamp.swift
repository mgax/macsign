import CoreText
import Foundation

/// The visible signature: the signer's name above the signing time.
public struct Stamp {
    public let lines: [String]
    public let size: CGSize

    static let fontSize: CGFloat = 14
    static let margin: CGFloat = 7
    static let baselines: [CGFloat] = [21.6, 6.2]

    public init(name: String, date: Date, timeZone: TimeZone = .current) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "dd/MM/yyyy HH:mm:ss"
        let minutes = timeZone.secondsFromGMT(for: date) / 60
        var offset = String(format: "UTC%@%02d", minutes < 0 ? "-" : "+", abs(minutes) / 60)
        if minutes % 60 != 0 { offset += String(format: ":%02d", abs(minutes) % 60) }

        lines = [name, "\(formatter.string(from: date)) \(offset)"]
        let widest = lines.map { CTLineGetTypographicBounds(Self.line($0), nil, nil, nil) }.max() ?? 0
        size = CGSize(width: max(206, (CGFloat(widest) + 2 * Self.margin).rounded(.up)), height: 40)
    }

    private static func line(_ text: String) -> CTLine {
        let font = CTFontCreateWithName("Arial" as CFString, fontSize, nil)
        let attributes = [kCTFontAttributeName: font] as CFDictionary
        return CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes))
    }

    /// Text as outlines, so that any character (ș, ț, …) works without embedding a font.
    public var path: CGPath {
        let path = CGMutablePath()
        for (text, baseline) in zip(lines, Self.baselines) {
            for run in CTLineGetGlyphRuns(Self.line(text)) as! [CTRun] {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                let font = attributes[kCTFontAttributeName] as! CTFont
                let count = CTRunGetGlyphCount(run)
                var glyphs = [CGGlyph](repeating: 0, count: count)
                var positions = [CGPoint](repeating: .zero, count: count)
                CTRunGetGlyphs(run, CFRange(), &glyphs)
                CTRunGetPositions(run, CFRange(), &positions)
                for (glyph, position) in zip(glyphs, positions) {
                    guard let outline = CTFontCreatePathForGlyph(font, glyph, nil) else { continue }
                    path.addPath(
                        outline,
                        transform: CGAffineTransform(
                            translationX: Self.margin + position.x, y: baseline + position.y))
                }
            }
        }
        return path
    }

    /// The outlines as PDF drawing operators.
    var contentStream: String {
        func f(_ p: CGPoint) -> String {
            String(format: "%.3f %.3f", locale: Locale(identifier: "en_US_POSIX"), p.x, p.y)
        }
        var out = "q 0 g\n"
        var current = CGPoint.zero
        path.applyWithBlock { pointer in
            let element = pointer.pointee
            let p = element.points
            switch element.type {
            case .moveToPoint:
                out += "\(f(p[0])) m\n"
                current = p[0]
            case .addLineToPoint:
                out += "\(f(p[0])) l\n"
                current = p[0]
            case .addQuadCurveToPoint:
                // PDF only has cubic curves.
                let a = CGPoint(x: current.x + 2 / 3 * (p[0].x - current.x), y: current.y + 2 / 3 * (p[0].y - current.y))
                let b = CGPoint(x: p[1].x + 2 / 3 * (p[0].x - p[1].x), y: p[1].y + 2 / 3 * (p[0].y - p[1].y))
                out += "\(f(a)) \(f(b)) \(f(p[1])) c\n"
                current = p[1]
            case .addCurveToPoint:
                out += "\(f(p[0])) \(f(p[1])) \(f(p[2])) c\n"
                current = p[2]
            case .closeSubpath:
                out += "h\n"
            @unknown default:
                break
            }
        }
        return out + "f Q\n"
    }
}
