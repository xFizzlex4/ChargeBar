import AppKit

public final class MenuBarIconRenderer {
    public init() {}

    public func render(
        snapshot: BatterySnapshot,
        theme: MenuBarTheme,
        chargeLimitActive: Bool,
        isDarkMenuBar: Bool
    ) -> NSImage {
        let size: NSSize
        switch theme {
        case .iPhonePill: size = NSSize(width: 34, height: 18)
        case .classic:    size = NSSize(width: 44, height: 18)
        case .minimal:    size = NSSize(width: 30, height: 18)
        case .ring:       size = NSSize(width: 24, height: 18)
        }

        let image = NSImage(size: size, flipped: false) { rect in
            let accent = Self.batteryColor(for: snapshot.percentage, isCharging: snapshot.isCharging, chargeLimitActive: chargeLimitActive)
            let fg: NSColor = isDarkMenuBar ? .white : .black

            switch theme {
            case .iPhonePill:
                self.drawIPhonePill(in: rect, pct: snapshot.percentage, isCharging: snapshot.isCharging, chargeLimitActive: chargeLimitActive, accent: accent, fg: fg)
            case .classic:
                self.drawClassic(in: rect, pct: snapshot.percentage, isCharging: snapshot.isCharging, accent: accent, fg: fg)
            case .minimal:
                self.drawMinimal(in: rect, pct: snapshot.percentage, isCharging: snapshot.isCharging, accent: accent)
            case .ring:
                self.drawRing(in: rect, pct: snapshot.percentage, accent: accent, fg: fg)
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    public static func batteryColor(for pct: Int, isCharging: Bool, chargeLimitActive: Bool) -> NSColor {
        if chargeLimitActive {
            return NSColor(calibratedRed: 0.19, green: 0.82, blue: 0.35, alpha: 1.0)
        }
        if isCharging {
            return NSColor(calibratedRed: 0.19, green: 0.82, blue: 0.35, alpha: 1.0)
        }
        if pct <= 15 {
            return NSColor(calibratedRed: 1.0, green: 0.27, blue: 0.23, alpha: 1.0)
        } else if pct <= 35 {
            return NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.04, alpha: 1.0)
        } else {
            return NSColor(calibratedRed: 0.19, green: 0.82, blue: 0.35, alpha: 1.0)
        }
    }

    private func drawIPhonePill(
        in rect: NSRect,
        pct: Int,
        isCharging: Bool,
        chargeLimitActive: Bool,
        accent: NSColor,
        fg: NSColor
    ) {
        let bodyRect = NSRect(x: 1, y: 2.5, width: rect.width - 5, height: rect.height - 5)
        let bodyPath = NSBezierPath(roundedRect: bodyRect, xRadius: 4.0, yRadius: 4.0)

        // Subtle fill track
        fg.withAlphaComponent(0.18).setFill()
        bodyPath.fill()

        // Smart color fill proportional to percentage
        let fillWidth = max(2.5, (bodyRect.width - 2) * (CGFloat(pct) / 100.0))
        let fillRect = NSRect(x: bodyRect.minX + 1, y: bodyRect.minY + 1, width: fillWidth, height: bodyRect.height - 2)
        let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: 3.0, yRadius: 3.0)
        accent.withAlphaComponent(0.85).setFill()
        fillPath.fill()

        // Crisp border
        fg.withAlphaComponent(0.65).setStroke()
        bodyPath.lineWidth = 1.0
        bodyPath.stroke()

        // Positive terminal nub
        let nubRect = NSRect(x: bodyRect.maxX + 1.0, y: rect.midY - 2.5, width: 2.0, height: 5.0)
        fg.withAlphaComponent(0.65).setFill()
        NSBezierPath(roundedRect: nubRect, xRadius: 1.0, yRadius: 1.0).fill()

        // Percentage inside pill
        let text = "\(pct)"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9.5, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        let strSize = (text as NSString).size(withAttributes: attrs)
        let drawPoint = NSPoint(
            x: bodyRect.midX - strSize.width / 2.0,
            y: bodyRect.midY - strSize.height / 2.0 - 0.3
        )
        // Shadow for readability on yellow/green
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
        shadow.shadowBlurRadius = 1.2
        shadow.shadowOffset = NSSize(width: 0, height: -0.5)
        var shadowed = attrs
        shadowed[.shadow] = shadow
        (text as NSString).draw(at: drawPoint, withAttributes: shadowed)

        // Small charging / limit dot at top-right of nub
        if isCharging || chargeLimitActive {
            let dotRect = NSRect(x: rect.maxX - 4.0, y: rect.maxY - 4.5, width: 3.5, height: 3.5)
            (chargeLimitActive ? NSColor.systemTeal : NSColor.systemYellow).setFill()
            NSBezierPath(ovalIn: dotRect).fill()
        }
    }

    private func drawClassic(in rect: NSRect, pct: Int, isCharging: Bool, accent: NSColor, fg: NSColor) {
        let iconRect = NSRect(x: 1, y: 3.5, width: 18, height: 11)
        let path = NSBezierPath(roundedRect: iconRect, xRadius: 2.5, yRadius: 2.5)
        fg.withAlphaComponent(0.75).setStroke()
        path.lineWidth = 1.0
        path.stroke()

        let innerW = max(1.5, (iconRect.width - 3) * CGFloat(pct) / 100.0)
        accent.setFill()
        NSBezierPath(roundedRect: NSRect(x: iconRect.minX + 1.5, y: iconRect.minY + 1.5, width: innerW, height: iconRect.height - 3), xRadius: 1.5, yRadius: 1.5).fill()

        let label = isCharging ? "\(pct)%⚡" : "\(pct)%"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: fg
        ]
        let sz = (label as NSString).size(withAttributes: attrs)
        (label as NSString).draw(at: NSPoint(x: iconRect.maxX + 3, y: rect.midY - sz.height / 2.0), withAttributes: attrs)
    }

    private func drawMinimal(in rect: NSRect, pct: Int, isCharging: Bool, accent: NSColor) {
        let label = isCharging ? "\(pct)⚡" : "\(pct)%"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .bold),
            .foregroundColor: accent
        ]
        let sz = (label as NSString).size(withAttributes: attrs)
        (label as NSString).draw(at: NSPoint(x: rect.midX - sz.width / 2.0, y: rect.midY - sz.height / 2.0), withAttributes: attrs)
    }

    private func drawRing(in rect: NSRect, pct: Int, accent: NSColor, fg: NSColor) {
        let center = NSPoint(x: rect.midX, y: rect.midY)
        let radius: CGFloat = 6.5

        let bg = NSBezierPath()
        bg.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
        fg.withAlphaComponent(0.25).setStroke()
        bg.lineWidth = 2.0
        bg.stroke()

        let endAngle = 90.0 - (360.0 * CGFloat(pct) / 100.0)
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: radius, startAngle: 90, endAngle: endAngle, clockwise: true)
        accent.setStroke()
        arc.lineWidth = 2.2
        arc.lineCapStyle = .round
        arc.stroke()
    }
}
