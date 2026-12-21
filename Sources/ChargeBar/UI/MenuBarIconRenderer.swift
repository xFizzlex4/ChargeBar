import AppKit

public final class MenuBarIconRenderer {
    public init() {}

    /// Icon canvas is 18 pt tall for every style; the four Juno styles are drawn
    /// centered inside it. Dot Matrix adds its 4 pt charging bolt slot only while charging.
    public static func iconSize(for theme: MenuBarTheme, isCharging: Bool = false) -> NSSize {
        switch theme {
        case .iPhonePill: return NSSize(width: 34, height: 18)
        case .classic:    return NSSize(width: 44, height: 18)
        case .minimal:    return NSSize(width: 30, height: 18)
        case .ring:       return NSSize(width: 24, height: 18)
        case .nineVolt:   return NSSize(width: 26, height: 18)
        case .arcGauge:   return NSSize(width: 26, height: 18)
        case .segmentedBar: return NSSize(width: 32, height: 18)
        case .compactText: return NSSize(width: 32, height: 18)
        case .verticalCell: return NSSize(width: 11, height: 18)
        case .braunTrack: return NSSize(width: 26, height: 18)
        case .dotMatrix: return NSSize(width: isCharging ? 30 : 26, height: 18)
        case .chamferedIngot: return NSSize(width: 24, height: 18)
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
            size: Self.iconSize(for: theme, isCharging: snapshot.isCharging)
        )
    }

    public func render(
        snapshot: BatterySnapshot,
        theme: MenuBarTheme,
        chargeLimitActive: Bool,
        isDarkMenuBar: Bool,
        wattageConfig: MenuBarWattageConfig = MenuBarWattageConfig(showWattageInMenuBar: false, decimalPlaces: 1, updateIntervalSeconds: 3, fixedWidth: false)
    ) -> NSImage {
        let size = Self.iconSize(for: theme, isCharging: snapshot.isCharging)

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
            case .verticalCell, .braunTrack, .dotMatrix, .chamferedIngot:
                self.drawJunoStyle(theme, in: rect, pct: snapshot.percentage, isCharging: snapshot.isCharging, chargeLimitActive: chargeLimitActive, isDark: isDarkMenuBar)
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

// MARK: - Juno styles (Vertical Cell, Braun Linear Track, Dot Matrix, Chamfered Ingot)

extension MenuBarIconRenderer {
    private struct JunoPalette {
        let fg: NSColor
        let status: NSColor

        init(pct: Int, chargeLimitActive: Bool, isDark: Bool) {
            fg = isDark
                ? NSColor(srgbRed: 0xF5 / 255, green: 0xF5 / 255, blue: 0xF7 / 255, alpha: 1)
                : NSColor(srgbRed: 0x1D / 255, green: 0x1D / 255, blue: 0x1F / 255, alpha: 1)
            if chargeLimitActive || pct > 35 {
                status = isDark
                    ? NSColor(srgbRed: 0x34 / 255, green: 0xC7 / 255, blue: 0x59 / 255, alpha: 1)
                    : NSColor(srgbRed: 0x24 / 255, green: 0x8A / 255, blue: 0x3D / 255, alpha: 1)
            } else if pct > 15 {
                status = isDark
                    ? NSColor(srgbRed: 0xFF / 255, green: 0xD6 / 255, blue: 0x0A / 255, alpha: 1)
                    : NSColor(srgbRed: 0xB2 / 255, green: 0x50 / 255, blue: 0x00 / 255, alpha: 1)
            } else {
                status = isDark
                    ? NSColor(srgbRed: 0xFF / 255, green: 0x45 / 255, blue: 0x3A / 255, alpha: 1)
                    : NSColor(srgbRed: 0xD7 / 255, green: 0x00 / 255, blue: 0x15 / 255, alpha: 1)
            }
        }
    }

    /// Micro-bolt in spec coordinates (top-left origin, y down), centered on `center`.
    private static func microBolt(center: CGPoint, height: CGFloat, width: CGFloat? = nil) -> CGPath {
        let unit: [CGPoint] = [
            CGPoint(x: 0.60, y: 0.00), CGPoint(x: 0.10, y: 0.57), CGPoint(x: 0.44, y: 0.57),
            CGPoint(x: 0.36, y: 1.00), CGPoint(x: 0.92, y: 0.41), CGPoint(x: 0.55, y: 0.41)
        ]
        let w = width ?? height * 0.82
        let x0 = center.x - w / 2
        let y0 = center.y - height / 2
        let path = CGMutablePath()
        for (i, u) in unit.enumerated() {
            let pt = CGPoint(x: x0 + u.x * w, y: y0 + u.y * height)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.closeSubpath()
        return path
    }

    private static func octagon(in r: CGRect, cut: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: r.minX + cut, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - cut, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + cut))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - cut))
        p.addLine(to: CGPoint(x: r.maxX - cut, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + cut, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - cut))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + cut))
        p.closeSubpath()
        return p
    }

    private static func circle(center: CGPoint, radius: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2), transform: nil)
    }

    private static func fill(_ ctx: CGContext, _ path: CGPath, _ color: NSColor) {
        ctx.setFillColor(color.cgColor)
        ctx.addPath(path)
        ctx.fillPath()
    }

    /// Punches the shape (optionally expanded by a round stroke) out to transparent,
    /// which shows the menu bar background. Optionally limited to `clip`.
    private static func knockout(_ ctx: CGContext, _ path: CGPath, strokeWidth: CGFloat = 0, clip: CGPath? = nil) {
        ctx.saveGState()
        if let clip {
            ctx.addPath(clip)
            ctx.clip()
        }
        ctx.setBlendMode(.destinationOut)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.setStrokeColor(NSColor.black.cgColor)
        ctx.addPath(path)
        if strokeWidth > 0 {
            ctx.setLineWidth(strokeWidth)
            ctx.setLineJoin(.round)
            ctx.drawPath(using: .fillStroke)
        } else {
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    fileprivate func drawJunoStyle(
        _ theme: MenuBarTheme,
        in rect: NSRect,
        pct: Int,
        isCharging: Bool,
        chargeLimitActive: Bool,
        isDark: Bool
    ) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let palette = JunoPalette(pct: pct, chargeLimitActive: chargeLimitActive, isDark: isDark)
        let p = CGFloat(max(0, min(100, pct))) / 100.0
        let designHeight: CGFloat
        switch theme {
        case .verticalCell: designHeight = 15
        case .dotMatrix: designHeight = 6
        default: designHeight = 12
        }

        // Work in the spec's top-left, y-down coordinate space, vertically centered in the 18 pt canvas.
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.minY + (rect.height + designHeight) / 2)
        ctx.scaleBy(x: 1, y: -1)

        switch theme {
        case .verticalCell:
            drawVerticalCell(ctx, p: p, isCharging: isCharging, palette: palette)
        case .braunTrack:
            drawBraunTrack(ctx, p: p, isCharging: isCharging, palette: palette)
        case .dotMatrix:
            drawDotMatrix(ctx, p: p, isCharging: isCharging, palette: palette)
        case .chamferedIngot:
            drawChamferedIngot(ctx, p: p, isCharging: isCharging, palette: palette)
        default:
            break
        }
        ctx.restoreGState()
    }

    /// 01 Vertical Cell, 11 x 15 pt.
    private func drawVerticalCell(_ ctx: CGContext, p: CGFloat, isCharging: Bool, palette: JunoPalette) {
        let nub = CGMutablePath()
        nub.move(to: CGPoint(x: 3.5, y: 1.5))
        nub.addLine(to: CGPoint(x: 3.5, y: 0.8))
        nub.addArc(tangent1End: CGPoint(x: 3.5, y: 0), tangent2End: CGPoint(x: 4.3, y: 0), radius: 0.8)
        nub.addLine(to: CGPoint(x: 6.7, y: 0))
        nub.addArc(tangent1End: CGPoint(x: 7.5, y: 0), tangent2End: CGPoint(x: 7.5, y: 0.8), radius: 0.8)
        nub.addLine(to: CGPoint(x: 7.5, y: 1.5))
        nub.closeSubpath()
        Self.fill(ctx, nub, palette.fg.withAlphaComponent(0.85))

        let shell = CGPath(roundedRect: CGRect(x: 0, y: 2, width: 11, height: 13), cornerWidth: 2.2, cornerHeight: 2.2, transform: nil)
        let bolt = Self.microBolt(center: CGPoint(x: 5.5, y: 8.5), height: 6.2)

        ctx.saveGState()
        if isCharging {
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        }

        let strokePath = CGPath(roundedRect: CGRect(x: 0.5, y: 2.5, width: 10, height: 12), cornerWidth: 1.7, cornerHeight: 1.7, transform: nil)
        ctx.setStrokeColor(palette.fg.withAlphaComponent(0.9).cgColor)
        ctx.setLineWidth(1.0)
        ctx.addPath(strokePath)
        ctx.strokePath()

        if p > 0 {
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: CGRect(x: 1.5, y: 3.5, width: 8, height: 10), cornerWidth: 0.9, cornerHeight: 0.9, transform: nil))
            ctx.clip()
            ctx.setFillColor(palette.status.cgColor)
            ctx.fill(CGRect(x: 1.5, y: 13.5 - 10 * p, width: 8, height: 10 * p))
            ctx.restoreGState()
        }

        if isCharging {
            Self.knockout(ctx, bolt, strokeWidth: 1.1, clip: shell)
            ctx.endTransparencyLayer()
        }
        ctx.restoreGState()

        if isCharging {
            Self.fill(ctx, bolt, palette.fg)
        }
    }

    /// 02 Braun Linear Track, 26 x 12 pt.
    private func drawBraunTrack(_ ctx: CGContext, p: CGFloat, isCharging: Bool, palette: JunoPalette) {
        let dotCenter = CGPoint(x: 3.0 + 20.0 * p, y: 6)

        Self.fill(ctx, CGPath(roundedRect: CGRect(x: 2.25, y: 4.9, width: 21.5, height: 2.2), cornerWidth: 1.1, cornerHeight: 1.1, transform: nil),
                  palette.fg.withAlphaComponent(0.18))

        if p > 0 {
            let end = max(dotCenter.x, 2.25 + 2.2)
            Self.fill(ctx, CGPath(roundedRect: CGRect(x: 2.25, y: 4.9, width: end - 2.25, height: 2.2), cornerWidth: 1.1, cornerHeight: 1.1, transform: nil),
                      palette.status)
        }

        if isCharging {
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 1.8, color: palette.status.withAlphaComponent(0.75).cgColor)
            Self.fill(ctx, Self.circle(center: dotCenter, radius: 2.85), palette.status.withAlphaComponent(0.75))
            ctx.restoreGState()
        }

        // 0.6 pt gap ring separates the dot from the track.
        Self.knockout(ctx, Self.circle(center: dotCenter, radius: 2.85))
        Self.fill(ctx, Self.circle(center: dotCenter, radius: 2.25), palette.status)

        if isCharging {
            Self.knockout(ctx, Self.microBolt(center: dotCenter, height: 3.1))
        }
    }

    /// 03 Dot Matrix, 26 x 6 pt, plus a 4 pt bolt slot while charging.
    private func drawDotMatrix(_ ctx: CGContext, p: CGFloat, isCharging: Bool, palette: JunoPalette) {
        let k = 5 * p
        for i in 0..<5 {
            let c = CGPoint(x: 1.8 + 5.6 * CGFloat(i), y: 3)
            Self.fill(ctx, Self.circle(center: c, radius: 1.8), palette.fg.withAlphaComponent(0.2))
            let frac = max(0, min(1, k - CGFloat(i)))
            if frac > 0 {
                let r = 1.8 * (0.45 + 0.55 * frac)
                Self.fill(ctx, Self.circle(center: c, radius: r), palette.status.withAlphaComponent(0.35 + 0.65 * frac))
            }
        }
        if isCharging {
            Self.fill(ctx, Self.microBolt(center: CGPoint(x: 28.1, y: 3), height: 5.6, width: 3.4), palette.fg)
        }
    }

    /// 12 Chamfered Ingot, 24 x 12 pt.
    private func drawChamferedIngot(_ ctx: CGContext, p: CGFloat, isCharging: Bool, palette: JunoPalette) {
        let shell = Self.octagon(in: CGRect(x: 0, y: 0, width: 24, height: 12), cut: 2.5)
        let well = Self.octagon(in: CGRect(x: 2.15, y: 2.15, width: 19.7, height: 7.7), cut: 1.55)
        let bolt = Self.microBolt(center: CGPoint(x: 12, y: 6), height: 6.6)

        ctx.saveGState()
        if isCharging {
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        }

        ctx.setStrokeColor(palette.fg.withAlphaComponent(0.9).cgColor)
        ctx.setLineWidth(1.1)
        ctx.setLineJoin(.miter)
        ctx.addPath(Self.octagon(in: CGRect(x: 0.55, y: 0.55, width: 22.9, height: 10.9), cut: 2.5))
        ctx.strokePath()

        Self.fill(ctx, well, palette.fg.withAlphaComponent(0.12))

        if p >= 1 {
            Self.fill(ctx, well, palette.status)
        } else if p > 0 {
            let edge = 2.15 + 19.7 * p
            let fillPath = CGMutablePath()
            fillPath.move(to: CGPoint(x: 0, y: 0))
            fillPath.addLine(to: CGPoint(x: edge + 0.8, y: 0))
            fillPath.addLine(to: CGPoint(x: edge - 0.8, y: 12))
            fillPath.addLine(to: CGPoint(x: 0, y: 12))
            fillPath.closeSubpath()
            ctx.saveGState()
            ctx.addPath(well)
            ctx.clip()
            Self.fill(ctx, fillPath, palette.status)
            ctx.restoreGState()
        }

        if isCharging {
            Self.knockout(ctx, bolt, strokeWidth: 1.1, clip: shell)
            ctx.endTransparencyLayer()
        }
        ctx.restoreGState()

        if isCharging {
            Self.fill(ctx, bolt, palette.fg)
        }
    }
}
