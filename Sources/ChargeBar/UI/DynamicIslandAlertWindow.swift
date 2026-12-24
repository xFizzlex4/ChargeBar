import AppKit
import Observation
import SwiftUI

// MARK: - Color Hex Helper

public extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: Double
        if cleaned.count == 6 {
            r = Double((int >> 16) & 0xFF) / 255.0
            g = Double((int >> 8) & 0xFF) / 255.0
            b = Double(int & 0xFF) / 255.0
        } else {
            r = 1.0; g = 0.27; b = 0.23
        }
        self.init(red: r, green: g, blue: b)
    }
}

// MARK: - Notch Geometry & Shape

/// Side-wing alert geometry. On notched displays the alert is exactly as tall as the
/// hardware notch: [left wing][notch][right wing], with nothing drawn below the notch.
public struct NotchGeometry: Equatable, Sendable {
    public let hasNotch: Bool
    public let notchWidth: CGFloat
    public let notchHeight: CGFloat
    /// Left and right wings are always the same width so the pill stays centered on the notch.
    public let wingWidth: CGFloat

    public static let bottomRadius: CGFloat = 11
    /// Transparent margin under the panel for the soft shadow (non-notched pill only).
    public static let shadowPadding: CGFloat = 12

    static let iconWidth: CGFloat = 15
    static let iconGap: CGFloat = 6
    static let outerPadding: CGFloat = 13
    static let notchPadding: CGFloat = 11
    static let dismissWidth: CGFloat = 12
    static let dismissGap: CGFloat = 7

    public init(hasNotch: Bool, notchWidth: CGFloat, notchHeight: CGFloat, wingWidth: CGFloat = 150) {
        self.hasNotch = hasNotch
        self.notchWidth = notchWidth
        self.notchHeight = notchHeight
        self.wingWidth = wingWidth
    }

    /// Notched: exactly the hardware notch height. Non-notched: a 34pt single-row top pill.
    public var pillHeight: CGFloat {
        hasNotch ? notchHeight : 34
    }

    /// Black bridge hidden behind the camera housing (zero on non-notched displays).
    public var centerBridgeWidth: CGFloat {
        hasNotch ? notchWidth : 0
    }

    public var expandedWidth: CGFloat {
        wingWidth * 2 + centerBridgeWidth
    }

    /// Collapsed state hides inside the notch (notched) or shrinks to a short sliver at the top bezel.
    public var collapsedWidth: CGFloat {
        hasNotch ? notchWidth : 64
    }

    public var bottomPadding: CGFloat {
        hasNotch ? 0 : Self.shadowPadding
    }

    public var panelWidth: CGFloat {
        expandedWidth + Self.shadowPadding * 2
    }

    public var panelHeight: CGFloat {
        pillHeight + bottomPadding
    }

    /// Room for the title inside the left wing.
    public var titleSpace: CGFloat {
        wingWidth - Self.outerPadding - Self.iconWidth - Self.iconGap - Self.notchPadding
    }

    /// Room for the badge inside the right wing, beside the dismiss glyph.
    public var badgeSpace: CGFloat {
        wingWidth - Self.outerPadding - Self.dismissWidth - Self.dismissGap - Self.notchPadding
    }

    public static func detect(for screen: NSScreen, payload: ActiveAlertPayload) -> NotchGeometry {
        let topInset = screen.safeAreaInsets.top
        let base: NotchGeometry
        if topInset > 0 {
            let detectedWidth: CGFloat
            if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
                let gap = screen.frame.width - left.width - right.width
                detectedWidth = min(320, max(80, ceil(gap)))
            } else {
                detectedWidth = 190
            }
            base = NotchGeometry(hasNotch: true, notchWidth: detectedWidth, notchHeight: min(48, max(22, ceil(topInset))))
        } else {
            base = NotchGeometry(hasNotch: false, notchWidth: 0, notchHeight: 0)
        }
        return base.sized(for: payload, screenWidth: screen.frame.width)
    }

    /// Sizes both wings to fit the title and badge on one line, clamped so the pill never
    /// reaches the far menu bar items, and never narrower than the default wing.
    public func sized(for payload: ActiveAlertPayload, screenWidth: CGFloat) -> NotchGeometry {
        let titleFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let badgeFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let titleWidth = ceil((payload.title as NSString).size(withAttributes: [.font: titleFont]).width)
        let badgeWidth = ceil((payload.badgeText as NSString).size(withAttributes: [.font: badgeFont]).width)

        let leftNeeded = titleWidth + Self.outerPadding + Self.iconWidth + Self.iconGap + Self.notchPadding
        let rightNeeded = badgeWidth + Self.outerPadding + Self.dismissWidth + Self.dismissGap + Self.notchPadding
        let maxTotal = min(screenWidth * 0.44, 640)
        let maxWing = max(96, floor((maxTotal - centerBridgeWidth) / 2))
        let minWing = min(maxWing, hasNotch ? 136 : 128)
        let wing = max(minWing, min(maxWing, max(leftNeeded, rightNeeded)))
        return NotchGeometry(hasNotch: hasNotch, notchWidth: notchWidth, notchHeight: notchHeight, wingWidth: wing)
    }
}

/// Pure black pill hanging from the top edge: flat top, rounded bottom outer corners.
struct NotchWingShape: Shape {
    var bottomRadius: CGFloat

    var animatableData: CGFloat {
        get { bottomRadius }
        set { bottomRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let br = max(0, min(bottomRadius, rect.width * 0.5, rect.height * 0.5))
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - br))
        p.addArc(center: CGPoint(x: rect.maxX - br, y: rect.maxY - br), radius: br,
                 startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX + br, y: rect.maxY))
        p.addArc(center: CGPoint(x: rect.minX + br, y: rect.maxY - br), radius: br,
                 startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.closeSubpath()
        return p
    }
}

@MainActor
@Observable
final class NotchAlertAnimationState {
    var expanded: Bool
    init(expanded: Bool = false) {
        self.expanded = expanded
    }
}

// MARK: - Side-Wing Notch Alert View

/// [icon Title] [notch] [Badge ×]. Content lives only in the wings beside the notch.
/// The whole pill dismisses on click.
struct NotchWingAlertView: View {
    let payload: ActiveAlertPayload
    let geometry: NotchGeometry
    let animState: NotchAlertAnimationState
    let onDismiss: () -> Void

    @State private var hovering = false

    private var accentColor: Color { Color(hex: payload.colorHex) }

    /// SwiftUI compresses a line-limited Text next to flexible siblings even when it fits,
    /// so titles that fit their wing are fixed to their ideal width; longer ones truncate.
    private var titleFits: Bool {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        return ceil((payload.title as NSString).size(withAttributes: [.font: font]).width) <= geometry.titleSpace
    }

    var body: some View {
        let expanded = animState.expanded
        let currentWidth = expanded ? geometry.expandedWidth : geometry.collapsedWidth
        let shape = NotchWingShape(bottomRadius: NotchGeometry.bottomRadius)

        ZStack(alignment: .top) {
            shape
                .fill(Color.black)
                .frame(width: currentWidth, height: geometry.pillHeight)
                .shadow(color: .black.opacity(!geometry.hasNotch && expanded ? 0.35 : 0), radius: 8, x: 0, y: 3)

            HStack(spacing: 0) {
                leftWing
                    .frame(width: geometry.wingWidth, height: geometry.pillHeight)
                Color.clear
                    .frame(width: geometry.centerBridgeWidth, height: geometry.pillHeight)
                rightWing
                    .frame(width: geometry.wingWidth, height: geometry.pillHeight)
            }
            .frame(width: geometry.expandedWidth, height: geometry.pillHeight)
            // Reveal the wings outward from the notch as the black pill widens.
            .mask(alignment: .center) {
                Rectangle().frame(width: currentWidth, height: geometry.pillHeight)
            }
            .opacity(expanded ? 1 : 0)
        }
        .frame(width: geometry.expandedWidth, height: geometry.pillHeight, alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture(perform: onDismiss)
        .onHover { hovering = $0 }
        .help(payload.subtitle.isEmpty ? "Click to dismiss" : payload.subtitle)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(payload.title), \(payload.badgeText). \(payload.subtitle)")
        .accessibilityAddTraits(.isButton)
        .padding(.horizontal, NotchGeometry.shadowPadding)
        .padding(.bottom, geometry.bottomPadding)
        .frame(width: geometry.panelWidth, height: geometry.panelHeight, alignment: .top)
    }

    private var icon: some View {
        Group {
            if let category = payload.deviceCategory, category.usesCustomGlyph {
                DeviceCategoryIcon(category: category, size: 14, weight: .semibold)
            } else {
                Image(systemName: payload.sfSymbol)
                    .font(.system(size: 13.5, weight: .semibold))
            }
        }
        .foregroundStyle(accentColor)
        .frame(width: NotchGeometry.iconWidth)
    }

    /// Icon + title, kept close to the notch so short titles read as part of it.
    private var leftWing: some View {
        HStack(spacing: NotchGeometry.iconGap) {
            icon
            Group {
                if titleFits {
                    Text(payload.title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                } else {
                    Text(payload.title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .foregroundStyle(.white)
        }
        .padding(.leading, NotchGeometry.outerPadding)
        .padding(.trailing, NotchGeometry.notchPadding)
        .frame(width: geometry.wingWidth, height: geometry.pillHeight, alignment: geometry.hasNotch ? .trailing : .leading)
    }

    /// Badge + hover dismiss, kept close to the notch.
    private var rightWing: some View {
        HStack(spacing: NotchGeometry.dismissGap) {
            Text(payload.badgeText)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(accentColor)
                .lineLimit(1)
                .fixedSize()
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white.opacity(0.55))
                .frame(width: NotchGeometry.dismissWidth)
                .opacity(hovering ? 1 : 0)
        }
        .padding(.leading, NotchGeometry.notchPadding)
        .padding(.trailing, NotchGeometry.outerPadding)
        .frame(width: geometry.wingWidth, height: geometry.pillHeight, alignment: geometry.hasNotch ? .leading : .trailing)
    }
}
// MARK: - Compact Pill View (Corner / Bottom Positions & Previews)

struct DynamicIslandPillView: View {
    let payload: ActiveAlertPayload
    let onDismiss: () -> Void
    let initiallyAppeared: Bool
    @State private var appeared: Bool

    init(payload: ActiveAlertPayload, initiallyAppeared: Bool = false, onDismiss: @escaping () -> Void) {
        self.payload = payload
        self.initiallyAppeared = initiallyAppeared
        self._appeared = State(initialValue: initiallyAppeared)
        self.onDismiss = onDismiss
    }

    private var accentColor: Color { Color(hex: payload.colorHex) }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(accentColor.opacity(0.22))
                    .frame(width: 34, height: 34)
                Group {
                    if let category = payload.deviceCategory, category.usesCustomGlyph {
                        DeviceCategoryIcon(category: category, size: 16, weight: .semibold)
                    } else {
                        Image(systemName: payload.sfSymbol)
                            .font(.system(size: 16, weight: .semibold))
                    }
                }
                .foregroundStyle(accentColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(payload.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(payload.badgeText)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(accentColor.opacity(0.28), in: Capsule())
                        .foregroundStyle(accentColor)
                }
                Text(payload.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 4)

            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .buttonStyle(.plain)
            .help("Dismiss Alert")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: 344, height: 58)
        .background(
            Capsule()
                .fill(Color.black)
                .overlay(
                    Capsule()
                        .strokeBorder(accentColor.opacity(0.55), lineWidth: 1.0)
                )
        )
        .scaleEffect(appeared ? 1.0 : 0.85)
        .opacity(appeared ? 1.0 : 0.0)
        .onAppear {
            guard !initiallyAppeared else { return }
            withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                appeared = true
            }
        }
    }
}

// MARK: - Screen Glow Overlay View (Single Fade-In, Zero Continuous GPU Pulse)

struct ScreenGlowView: View {
    let color: Color
    let intensity: Double
    let staticActive: Bool
    @State private var shown: Bool

    init(color: Color, intensity: Double, staticActive: Bool = false) {
        self.color = color
        self.intensity = intensity
        self.staticActive = staticActive
        self._shown = State(initialValue: staticActive)
    }

    var body: some View {
        let clamped = min(1.0, max(0.05, intensity))
        ZStack {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(color.opacity(shown ? clamped * 0.65 : 0.0), lineWidth: 10)
                .blur(radius: 12)
                .ignoresSafeArea()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.clear)
        .onAppear {
            guard !staticActive else { return }
            withAnimation(.easeOut(duration: 0.35)) {
                shown = true
            }
        }
    }
}

// MARK: - Overlay Window Controller

@MainActor
public final class DynamicIslandAlertPresenter {
    private var pillPanel: NSPanel?
    private var glowWindow: NSWindow?
    private var dismissTimer: Timer?
    private var retractWorkItem: DispatchWorkItem?
    private var activeAnimState: NotchAlertAnimationState?

    public init() {}

    public func present(_ payload: ActiveAlertPayload) {
        dismissImmediately()

        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }

        // 1. Optional Screen Glow Overlay (static fade-in, zero continuous animation)
        if payload.glowEnabled && payload.glowIntensity > 0.01 && !FocusFilterState.glowSuppressed {
            let glow = NSWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            glow.isOpaque = false
            glow.backgroundColor = .clear
            glow.hasShadow = false
            glow.ignoresMouseEvents = true
            glow.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
            glow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            glow.contentView = NSHostingView(rootView: ScreenGlowView(color: Color(hex: payload.colorHex), intensity: payload.glowIntensity))
            glow.orderFrontRegardless()
            self.glowWindow = glow
        }

        // 2. Top-center alerts sit in the wings beside the MacBook notch (or a slim top pill on non-notched displays)
        if payload.position == .topCenter {
            presentNotchBlended(payload, on: screen)
        } else {
            presentCornerPill(payload, on: screen)
        }

        // 3. Auto-dismiss unless persistent
        if !payload.persistent {
            dismissTimer = Timer.scheduledTimer(withTimeInterval: 5.5, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    self?.dismiss()
                }
            }
        }
    }

    private func presentNotchBlended(_ payload: ActiveAlertPayload, on screen: NSScreen) {
        let geom = NotchGeometry.detect(for: screen, payload: payload)
        let pad = NotchGeometry.shadowPadding
        // Pill top is flush with the very top edge of the display (screen.frame.maxY);
        // the panel adds transparent padding on the sides (and below, non-notched only).
        let frame = NSRect(
            x: round(screen.frame.midX - geom.panelWidth / 2),
            y: screen.frame.maxY - geom.panelHeight,
            width: geom.panelWidth,
            height: geom.panelHeight
        )

        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isMovableByWindowBackground = false

        let animState = NotchAlertAnimationState(expanded: false)
        self.activeAnimState = animState

        let view = NotchWingAlertView(payload: payload, geometry: geom, animState: animState) { [weak self] in
            self?.dismiss()
        }
        let hostingView = AlertPillHostingView(rootView: view)
        // Only the visible black pill takes clicks; transparent padding passes through.
        // Hosting view coordinates are bottom-left origin, so the pill starts above the bottom padding.
        hostingView.interactiveRect = NSRect(
            x: pad,
            y: geom.bottomPadding,
            width: geom.expandedWidth,
            height: geom.pillHeight
        )
        hostingView.sizingOptions = []
        panel.contentView = hostingView
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
        self.pillPanel = panel

        DispatchQueue.main.async {
            withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                animState.expanded = true
            }
        }
    }

    private func presentCornerPill(_ payload: ActiveAlertPayload, on screen: NSScreen) {
        let pillSize = NSSize(width: 344, height: 58)
        let vf = screen.visibleFrame
        let margin: CGFloat = 14
        let frame: NSRect
        switch payload.position {
        case .topLeft:
            frame = NSRect(x: vf.minX + margin, y: vf.maxY - pillSize.height - margin, width: pillSize.width, height: pillSize.height)
        case .topRight:
            frame = NSRect(x: vf.maxX - pillSize.width - margin, y: vf.maxY - pillSize.height - margin, width: pillSize.width, height: pillSize.height)
        case .bottomCenter, .topCenter:
            frame = NSRect(x: vf.midX - pillSize.width / 2, y: vf.minY + margin, width: pillSize.width, height: pillSize.height)
        }

        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isMovableByWindowBackground = false

        let hostingView = AlertPillHostingView(rootView: DynamicIslandPillView(payload: payload) { [weak self] in
            self?.dismiss()
        })
        hostingView.interactiveRect = NSRect(origin: .zero, size: pillSize)
        hostingView.sizingOptions = []
        panel.contentView = hostingView
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
        self.pillPanel = panel
    }

    public func dismiss() {
        dismissTimer?.invalidate()
        dismissTimer = nil
        retractWorkItem?.cancel()
        retractWorkItem = nil

        if let animState = activeAnimState, pillPanel != nil {
            withAnimation(.easeIn(duration: 0.18)) {
                animState.expanded = false
            }
            let work = DispatchWorkItem { [weak self] in
                Task { @MainActor in
                    self?.dismissImmediately()
                }
            }
            retractWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.20, execute: work)
        } else {
            dismissImmediately()
        }
    }

    private func dismissImmediately() {
        dismissTimer?.invalidate()
        dismissTimer = nil
        retractWorkItem?.cancel()
        retractWorkItem = nil
        activeAnimState = nil
        pillPanel?.orderOut(nil)
        pillPanel = nil
        glowWindow?.orderOut(nil)
        glowWindow = nil
    }
}

// Hosting view for the alert panel that only accepts clicks inside the visible body.
final class AlertPillHostingView<Content: View>: NSHostingView<Content> {
    var interactiveRect: NSRect = .zero

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard interactiveRect.contains(local) else { return nil }
        return super.hitTest(point)
    }
}
