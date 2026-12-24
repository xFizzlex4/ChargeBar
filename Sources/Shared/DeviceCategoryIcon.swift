import SwiftUI
import AppKit

// MARK: - Razer Basilisk V3 X HyperSpeed glyph (Juno, concept 02 "Solid Fill + Knockout")

/// Exact 24x24 geometry of Juno's 02-solid-fill.svg. One compound path drawn with the
/// even-odd rule, so the scroll wheel pill, diagonal palm seam, thumb wing slot, and DPI
/// notch knock out and stay transparent in Dark, Light, and tinted widget modes.
public struct RazerBasiliskShape: Shape {
    public init() {}

    static let viewBox: CGFloat = 24

    /// Silhouette followed by the four knockout subpaths.
    static let svgPath = """
    M 10.4 2.5
    C 8.2 2.5 6.6 3.3 6.0 4.9
    C 5.5 6.3 5.3 8.2 5.3 10.2
    L 5.3 11.6
    L 2.6 12.5
    C 1.6 12.8 1.0 13.7 1.0 14.8
    L 1.0 17.6
    C 1.0 18.7 1.8 19.4 2.9 19.2
    L 5.8 18.7
    C 6.3 20.1 7.4 21.0 9.0 21.4
    C 11.0 21.9 13.4 21.9 15.3 21.3
    C 17.4 20.6 18.9 19.2 19.6 17.2
    C 20.3 15.2 20.7 13.0 20.8 10.8
    C 20.9 8.6 20.6 6.6 20.1 5.1
    C 19.7 3.8 19.1 2.8 18.1 2.5
    C 16.4 2.1 14.6 2.0 13.0 2.1
    C 12.6 2.1 12.4 2.4 12.4 2.8
    C 12.4 3.2 12.1 3.4 11.6 3.4
    L 11.2 3.4
    C 10.8 3.4 10.5 3.1 10.4 2.5 Z M 10.4 4.7 A 1.7 1.7 0 0 1 13.799999999999999 4.7 L 13.799999999999999 9.100000000000001 A 1.7 1.7 0 0 1 10.4 9.100000000000001 Z M 7.6 17.6 L 19.0 12.4 L 19.0 13.5 L 7.6 18.7 Z M 6.0 13.2 L 6.9 13.2 L 6.9 18.0 L 6.0 18.0 Z M 11.5 11.7 L 12.7 11.7 L 12.7 13.1 L 11.5 13.1 Z
    """

    public func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let scale = side / Self.viewBox
        let dx = rect.minX + (rect.width - side) / 2
        let dy = rect.minY + (rect.height - side) / 2
        let t = CGAffineTransform(translationX: dx, y: dy).scaledBy(x: scale, y: scale)
        return SVGPathParser.path(Self.svgPath).applying(t)
    }
}

/// Minimal SVG path parser for absolute M, L, H, V, C, A, Z commands (enough for icon glyphs).
enum SVGPathParser {
    static func path(_ d: String) -> Path {
        var path = Path()
        let tokens = tokenize(d)
        var i = 0
        var cmd: Character = "M"
        var cur = CGPoint.zero
        var start = CGPoint.zero

        func num() -> CGFloat {
            defer { i += 1 }
            guard i < tokens.count, case .number(let v) = tokens[i] else { return 0 }
            return v
        }
        func pt() -> CGPoint { CGPoint(x: num(), y: num()) }

        while i < tokens.count {
            if case .command(let c) = tokens[i] {
                cmd = c
                i += 1
            }
            switch cmd {
            case "M":
                cur = pt(); start = cur
                path.move(to: cur)
                cmd = "L"
            case "L":
                cur = pt()
                path.addLine(to: cur)
            case "H":
                cur.x = num()
                path.addLine(to: cur)
            case "V":
                cur.y = num()
                path.addLine(to: cur)
            case "C":
                let c1 = pt(), c2 = pt(), end = pt()
                path.addCurve(to: end, control1: c1, control2: c2)
                cur = end
            case "A":
                let rx = num(), ry = num(), rot = num()
                let large = num() != 0, sweep = num() != 0
                let end = pt()
                addArc(&path, from: cur, to: end, rx: rx, ry: ry, rotationDeg: rot, largeArc: large, sweep: sweep)
                cur = end
            case "Z", "z":
                path.closeSubpath()
                cur = start
            default:
                i += 1
            }
        }
        return path
    }

    private enum Token { case command(Character), number(CGFloat) }

    private static func tokenize(_ d: String) -> [Token] {
        var out: [Token] = []
        var buf = ""
        func flush() {
            if !buf.isEmpty, let v = Double(buf) { out.append(.number(CGFloat(v))) }
            buf = ""
        }
        for ch in d {
            if ch.isLetter {
                flush()
                out.append(.command(ch))
            } else if ch == "," || ch.isWhitespace {
                flush()
            } else if ch == "-" {
                if !buf.isEmpty && !buf.hasSuffix("e") { flush() }
                buf.append(ch)
            } else if ch == "." && buf.contains(".") {
                flush()
                buf.append(ch)
            } else {
                buf.append(ch)
            }
        }
        flush()
        return out
    }

    /// SVG endpoint arc to center parameterization, emitted as cubic segments of <= 90 degrees.
    private static func addArc(_ path: inout Path, from p0: CGPoint, to p1: CGPoint,
                               rx rxIn: CGFloat, ry ryIn: CGFloat, rotationDeg: CGFloat,
                               largeArc: Bool, sweep: Bool) {
        var rx = abs(rxIn), ry = abs(ryIn)
        if rx == 0 || ry == 0 || p0 == p1 {
            path.addLine(to: p1)
            return
        }
        let phi = rotationDeg * .pi / 180
        let cosP = cos(phi), sinP = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cosP * dx + sinP * dy
        let y1 = -sinP * dx + cosP * dy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 {
            rx *= sqrt(lambda); ry *= sqrt(lambda)
        }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var coef = den == 0 ? 0 : sqrt(max(0, num / den))
        if largeArc == sweep { coef = -coef }
        let cx1 = coef * rx * y1 / ry
        let cy1 = -coef * ry * x1 / rx
        let cx = cosP * cx1 - sinP * cy1 + (p0.x + p1.x) / 2
        let cy = sinP * cx1 + cosP * cy1 + (p0.y + p1.y) / 2

        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let dot = ux * vx + uy * vy
            let len = sqrt(ux * ux + uy * uy) * sqrt(vx * vx + vy * vy)
            var a = acos(max(-1, min(1, dot / len)))
            if ux * vy - uy * vx < 0 { a = -a }
            return a
        }
        let theta1 = angle(1, 0, (x1 - cx1) / rx, (y1 - cy1) / ry)
        var delta = angle((x1 - cx1) / rx, (y1 - cy1) / ry, (-x1 - cx1) / rx, (-y1 - cy1) / ry)
        if !sweep && delta > 0 { delta -= 2 * .pi }
        if sweep && delta < 0 { delta += 2 * .pi }

        let segments = max(1, Int(ceil(abs(delta) / (.pi / 2) - 1e-9)))
        let step = delta / CGFloat(segments)
        let k = 4 / 3 * tan(step / 4)
        func map(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: cx + rx * x * cosP - ry * y * sinP, y: cy + rx * x * sinP + ry * y * cosP)
        }
        var t = theta1
        for s in 0..<segments {
            let t2 = t + step
            let e1 = map(cos(t) - k * sin(t), sin(t) + k * cos(t))
            let e2 = map(cos(t2) + k * sin(t2), sin(t2) - k * cos(t2))
            let end = s == segments - 1 ? p1 : map(cos(t2), sin(t2))
            path.addCurve(to: end, control1: e1, control2: e2)
            t = t2
        }
    }
}

// MARK: - Device icon view

public extension DeviceCategory {
    /// True when the category draws a custom vector glyph instead of an SF Symbol.
    var usesCustomGlyph: Bool { self == .razerBasilisk }
}

/// Draws a device category icon: the custom Basilisk vector for .razerBasilisk, otherwise the
/// SF Symbol. "size" is the SF Symbol point size; the Basilisk glyph is drawn slightly larger
/// so its optical weight matches neighboring symbols.
public struct DeviceCategoryIcon: View {
    public let category: DeviceCategory
    public var symbol: String?
    public var size: CGFloat
    public var weight: Font.Weight

    public init(category: DeviceCategory, symbol: String? = nil, size: CGFloat, weight: Font.Weight = .regular) {
        self.category = category
        self.symbol = symbol
        self.size = size
        self.weight = weight
    }

    public var body: some View {
        if category.usesCustomGlyph {
            RazerBasiliskShape()
                .fill(style: FillStyle(eoFill: true))
                .frame(width: size * 1.2, height: size * 1.2)
        } else {
            Image(systemName: symbol ?? category.sfSymbol)
                .font(.system(size: size, weight: weight))
        }
    }
}

// MARK: - AppKit template image

public enum DeviceCategoryIconImage {
    /// Template NSImage (isTemplate = true) of the custom glyph, or nil when the category uses an SF Symbol.
    public static func customTemplateImage(for category: DeviceCategory, side: CGFloat) -> NSImage? {
        guard category.usesCustomGlyph else { return nil }
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let path = RazerBasiliskShape().path(in: rect)
            ctx.addPath(path.cgPath)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath(using: .evenOdd)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Razer Basilisk"
        return image
    }

    /// Colored bitmap for layer backed drawing (menu bar pinned device), matching SF Symbol output.
    public static func customCGImage(for category: DeviceCategory, side: CGFloat, color: NSColor, scale: CGFloat) -> CGImage? {
        guard category.usesCustomGlyph else { return nil }
        let px = max(1, Int((side * scale).rounded()))
        guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Flip to SVG's y-down coordinates.
        ctx.translateBy(x: 0, y: CGFloat(px))
        ctx.scaleBy(x: scale, y: -scale)
        let path = RazerBasiliskShape().path(in: CGRect(x: 0, y: 0, width: side, height: side))
        ctx.addPath(path.cgPath)
        ctx.setFillColor(color.usingColorSpace(.deviceRGB)?.cgColor ?? color.cgColor)
        ctx.fillPath(using: .evenOdd)
        return ctx.makeImage()
    }
}
