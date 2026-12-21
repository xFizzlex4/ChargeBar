import AppKit

public final class MenuBarIconRenderer {
    public init() {}

    public static func iconSize(for theme: MenuBarTheme) -> NSSize {
        switch theme {
        case .iPhonePill: return NSSize(width: 34, height: 18)
        case .classic:    return NSSize(width: 44, height: 18)
        case .minimal:    return NSSize(width: 30, height: 18)
        case .ring:       return NSSize(width: 24, height: 18)
        case .nineVolt:   return NSSize(width: 26, height: 18)
        case .arcGauge:   return NSSize(width: 26, height: 18)
        case .segmentedBar: return NSSize(width: 32, height: 18)
        case .compactText: return NSSize(width: 32, height: 18)
        }
    }

    public func renderIconOnly(
        snapshot: BatterySnapshot,
        theme: MenuBarTheme,
        chargeLimitActive: Bool,
        isDarkMenuBar: Bool
    ) -> NSImage {
        renderIcon(
            snapshot: snapshot,
            theme: theme,
            chargeLimitActive: chargeLimitActive,
            isDarkMenuBar: isDarkMenuBar,
            size: Self.iconSize(for: theme)
        )
    }

    public func render(
        snapshot: BatterySnapshot,
        theme: MenuBarTheme,
        chargeLimitActive: Bool,
        isDarkMenuBar: Bool,
        wattageConfig: MenuBarWattageConfig = MenuBarWattageConfig(showWattageInMenuBar: false, decimalPlaces: 1, updateIntervalSeconds: 3, fixedWidth: false)
    ) -> NSImage {
        let size = Self.iconSize(for: theme)

        guard wattageConfig.showWattageInMenuBar else {
            return renderIcon(snapshot: snapshot, theme: theme, chargeLimitActive: chargeLimitActive, isDarkMenuBar: isDarkMenuBar, size: size)
        }

        let icon = renderIcon(snapshot: snapshot, theme: theme, chargeLimitActive: chargeLimitActive, isDarkMenuBar: isDarkMenuBar, size: size)
        let fg: NSColor = isDarkMenuBar ? .white : .black
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: fg
        ]
        let label = wattageConfig.formattedWatts(for: snapshot) as NSString
        let labelSize = label.size(withAttributes: attrs)
        let templateWidth = (wattageConfig.fixedWidthTemplate as NSString).size(withAttributes: attrs).width
        let slotWidth = wattageConfig.fixedWidth ? max(templateWidth, labelSize.width) : labelSize.width
        let gap: CGFloat = 4
        let trailing: CGFloat = 1
        let total = NSSize(width: ceil(size.width + gap + slotWidth + trailing), height: size.height)

        let image = NSImage(size: total, flipped: false) { rect in
            icon.draw(in: NSRect(x: 0, y: 0, width: size.width, height: size.height),
                      from: .zero, operation: .sourceOver, fraction: 1.0)
            // Fixed width right-aligns the digits inside the reserved slot so the icon never shifts.
            let x = wattageConfig.fixedWidth
                ? size.width + gap + (slotWidth - labelSize.width)
                : size.width + gap
            label.draw(at: NSPoint(x: x, y: rect.midY - labelSize.height / 2.0), withAttributes: attrs)
            return true
        }
        image.isTemplate = false
        return Self.rasterized(image)
    }

    private func renderIcon(
        snapshot: BatterySnapshot,
        theme: MenuBarTheme,
        chargeLimitActive: Bool,
        isDarkMenuBar: Bool,
        size: NSSize
    ) -> NSImage {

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
            case .nineVolt:
                self.drawNineVolt(in: rect, pct: snapshot.percentage, isCharging: snapshot.isCharging, accent: accent, fg: fg)
            case .arcGauge:
                self.drawArcGauge(in: rect, pct: snapshot.percentage, accent: accent, fg: fg)
            case .segmentedBar:
                self.drawSegmentedBar(in: rect, pct: snapshot.percentage, accent: accent, fg: fg)
            case .compactText:
                self.drawCompactText(in: rect, pct: snapshot.percentage, isCharging: snapshot.isCharging, accent: accent, fg: fg)
            }
            return true
        }
        image.isTemplate = false
        return Self.rasterized(image)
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
    /// Flattens a drawing-handler image into a cached bitmap so the menu bar (and its
    /// replicants) can blit it instead of re-running Core Graphics drawing on every display.
    static func rasterized(_ image: NSImage, scale: CGFloat = 2.0) -> NSImage {
        let size = image.size
        let pxW = Int(ceil(size.width * scale))
        let pxH = Int(ceil(size.height * scale))
        guard pxW > 0, pxH > 0,
              let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pxW,
                pixelsHigh: pxH,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
              ) else { return image }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: size)
        out.addRepresentation(rep)
        out.isTemplate = false
        return out
    }

}


// MARK: - Additional styles

extension MenuBarIconRenderer {
    /// Mini vertical 9V cell: two top snap terminals, collar seam, and a bottom-up charge fill.
    fileprivate func drawNineVolt(in rect: NSRect, pct: Int, isCharging: Bool, accent: NSColor, fg: NSColor) {
        let bodyW: CGFloat = 14
        let body = NSRect(x: rect.midX - bodyW / 2, y: 1.0, width: bodyW, height: 13.0)

        // Terminals: smaller + stud on the left, larger fluted minus snap on the right
        fg.withAlphaComponent(0.8).setFill()
        NSBezierPath(ovalIn: NSRect(x: body.minX + 2.2, y: body.maxY - 0.2, width: 3.0, height: 3.0)).fill()
        NSBezierPath(ovalIn: NSRect(x: body.maxX - 6.0, y: body.maxY - 0.2, width: 3.8, height: 3.2)).fill()

        let bodyPath = NSBezierPath(roundedRect: body, xRadius: 2.2, yRadius: 2.2)
        fg.withAlphaComponent(0.16).setFill()
        bodyPath.fill()

        NSGraphicsContext.saveGraphicsState()
        bodyPath.addClip()
        let fillH = max(1.0, body.height * CGFloat(pct) / 100.0)
        accent.withAlphaComponent(0.9).setFill()
        NSRect(x: body.minX, y: body.minY, width: body.width, height: fillH).fill()
        // Collar seam near the top
        fg.withAlphaComponent(0.55).setFill()
        NSRect(x: body.minX, y: body.maxY - 3.4, width: body.width, height: 0.9).fill()
        NSGraphicsContext.restoreGraphicsState()

        fg.withAlphaComponent(0.75).setStroke()
        bodyPath.lineWidth = 1.0
        bodyPath.stroke()

        if isCharging {
            let bolt = "\u{26A1}" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 7, weight: .bold),
                .foregroundColor: NSColor.white
            ]
            let sz = bolt.size(withAttributes: attrs)
            bolt.draw(at: NSPoint(x: body.midX - sz.width / 2, y: body.minY + 1.6), withAttributes: attrs)
        }
    }

    /// Open bottom radial gauge sweeping 240 degrees, with the percentage inside.
    fileprivate func drawArcGauge(in rect: NSRect, pct: Int, accent: NSColor, fg: NSColor) {
        let center = NSPoint(x: rect.midX, y: rect.midY - 1.2)
        let radius: CGFloat = 7.2
        let start: CGFloat = 210
        let sweep: CGFloat = 240

        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: radius, startAngle: start, endAngle: start - sweep, clockwise: true)
        fg.withAlphaComponent(0.22).setStroke()
        track.lineWidth = 2.2
        track.lineCapStyle = .round
        track.stroke()

        if pct > 0 {
            let value = NSBezierPath()
            value.appendArc(withCenter: center, radius: radius, startAngle: start, endAngle: start - sweep * CGFloat(pct) / 100.0, clockwise: true)
            accent.setStroke()
            value.lineWidth = 2.2
            value.lineCapStyle = .round
            value.stroke()
        }

        let text = "\(pct)" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: pct >= 100 ? 6.0 : 7.2, weight: .bold),
            .foregroundColor: fg
        ]
        let sz = text.size(withAttributes: attrs)
        text.draw(at: NSPoint(x: center.x - sz.width / 2, y: center.y - sz.height / 2 + 0.4), withAttributes: attrs)
    }

    /// Five segment hardware LED battery bar inside a thin outline, plus terminal nub.
    fileprivate func drawSegmentedBar(in rect: NSRect, pct: Int, accent: NSColor, fg: NSColor) {
        let body = NSRect(x: 1.0, y: 3.5, width: rect.width - 4.5, height: 11.0)
        let outline = NSBezierPath(roundedRect: body, xRadius: 2.5, yRadius: 2.5)
        fg.withAlphaComponent(0.7).setStroke()
        outline.lineWidth = 1.0
        outline.stroke()

        let nub = NSRect(x: body.maxX + 1.0, y: rect.midY - 2.2, width: 1.8, height: 4.4)
        fg.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: nub, xRadius: 0.8, yRadius: 0.8).fill()

        let segments = 5
        let inset: CGFloat = 1.8
        let gap: CGFloat = 1.0
        let segW = (body.width - inset * 2 - gap * CGFloat(segments - 1)) / CGFloat(segments)
        let lit = pct <= 0 ? 0 : Int(ceil(Double(pct) / (100.0 / Double(segments))))
        for i in 0..<segments {
            let r = NSRect(x: body.minX + inset + CGFloat(i) * (segW + gap), y: body.minY + 1.8, width: segW, height: body.height - 3.6)
            (i < lit ? accent : fg.withAlphaComponent(0.18)).setFill()
            NSBezierPath(roundedRect: r, xRadius: 0.8, yRadius: 0.8).fill()
        }
    }

    /// Status dot or bolt followed by a bold percentage, no box.
    fileprivate func drawCompactText(in rect: NSRect, pct: Int, isCharging: Bool, accent: NSColor, fg: NSColor) {
        let text = "\(pct)%" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold),
            .foregroundColor: fg
        ]
        let sz = text.size(withAttributes: attrs)
        let markerW: CGFloat = 7.0
        let gap: CGFloat = 3.0
        let totalW = markerW + gap + sz.width
        let x0 = rect.midX - totalW / 2

        if isCharging {
            let bolt = "\u{26A1}" as NSString
            let bAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10, weight: .bold),
                .foregroundColor: accent
            ]
            let bsz = bolt.size(withAttributes: bAttrs)
            bolt.draw(at: NSPoint(x: x0 + markerW / 2 - bsz.width / 2, y: rect.midY - bsz.height / 2), withAttributes: bAttrs)
        } else {
            accent.setFill()
            NSBezierPath(ovalIn: NSRect(x: x0 + 0.5, y: rect.midY - 3.0, width: 6.0, height: 6.0)).fill()
        }
        text.draw(at: NSPoint(x: x0 + markerW + gap, y: rect.midY - sz.height / 2), withAttributes: attrs)
    }
}
