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

public struct NotchGeometry: Equatable, Sendable {
    public let hasNotch: Bool
    public let notchWidth: CGFloat
    public let notchHeight: CGFloat

    public static let shoulderRadius: CGFloat = 8
    public static let bottomRadius: CGFloat = 16
    /// Transparent margin around the panel so the soft bottom shadow is not clipped.
    public static let shadowPadding: CGFloat = 20

    /// Height of the single content row that drops below the notch (notched) or below the top bezel.
    public var contentHeight: CGFloat {
        hasNotch ? 36 : 40
    }

    /// Visible black body width when expanded: hugs the physical notch, growing only for the text.
    public var expandedBodyWidth: CGFloat {
        max(250, ceil(notchWidth + 76))
    }

    public var expandedShapeWidth: CGFloat {
        expandedBodyWidth + Self.shoulderRadius * 2
    }

    public var expandedShapeHeight: CGFloat {
        notchHeight + contentHeight
    }

    /// Collapsed state hides inside the notch (notched) or shrinks to a sliver at the top bezel.
    public var collapsedShapeWidth: CGFloat {
        hasNotch ? notchWidth : 120
    }

    public var collapsedShapeHeight: CGFloat {
        hasNotch ? notchHeight : 4
    }

    public var panelWidth: CGFloat {
        expandedShapeWidth + Self.shadowPadding * 2
    }

    public var panelHeight: CGFloat {
        expandedShapeHeight + Self.shadowPadding
    }

    public static func detect(for screen: NSScreen) -> NotchGeometry {
        let topInset = screen.safeAreaInsets.top
        guard topInset > 0 else {
            return NotchGeometry(hasNotch: false, notchWidth: 184, notchHeight: 0)
        }
        let detectedWidth: CGFloat
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let gap = screen.frame.width - left.width - right.width
            detectedWidth = min(260, max(160, ceil(gap)))
        } else {
            detectedWidth = 190
        }
        return NotchGeometry(hasNotch: true, notchWidth: detectedWidth, notchHeight: ceil(topInset))
    }
}

/// Pure black top-bezel silhouette with a flat top edge, concave top shoulder
/// ears that blend into the MacBook notch, and rounded bottom corners.
struct NotchDropDownShape: Shape {
    var shoulderRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(shoulderRadius, bottomRadius) }
        set {
            shoulderRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let sr = max(0, min(shoulderRadius, rect.width * 0.25, rect.height * 0.45))
        let innerWidth = max(0, rect.width - sr * 2)
        let br = max(0, min(bottomRadius, innerWidth * 0.5, rect.height - sr))

        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        if sr > 0 {
            p.addArc(center: CGPoint(x: rect.minX, y: rect.minY + sr), radius: sr,
                     startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        }
        p.addLine(to: CGPoint(x: rect.minX + sr, y: rect.maxY - br))
        p.addArc(center: CGPoint(x: rect.minX + sr + br, y: rect.maxY - br), radius: br,
                 startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true)
        p.addLine(to: CGPoint(x: rect.maxX - sr - br, y: rect.maxY))
        p.addArc(center: CGPoint(x: rect.maxX - sr - br, y: rect.maxY - br), radius: br,
                 startAngle: .degrees(90), endAngle: .degrees(0), clockwise: true)
        p.addLine(to: CGPoint(x: rect.maxX - sr, y: rect.minY + sr))
        if sr > 0 {
            p.addArc(center: CGPoint(x: rect.maxX, y: rect.minY + sr), radius: sr,
                     startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        }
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

// MARK: - Compact Notch-Blended Alert View

/// One clean row tucked under the notch: [icon] Title ... Badge. The whole shape dismisses on click.
struct NotchBlendedAlertView: View {
    let payload: ActiveAlertPayload
    let geometry: NotchGeometry
    let animState: NotchAlertAnimationState
    let onDismiss: () -> Void

    private var accentColor: Color { Color(hex: payload.colorHex) }

    var body: some View {
        let expanded = animState.expanded
        let shapeWidth = expanded ? geometry.expandedShapeWidth : geometry.collapsedShapeWidth
        let shapeHeight = expanded ? geometry.expandedShapeHeight : geometry.collapsedShapeHeight
        let shape = NotchDropDownShape(
            shoulderRadius: expanded ? NotchGeometry.shoulderRadius : 0,
            bottomRadius: expanded ? NotchGeometry.bottomRadius : 4
        )

        ZStack(alignment: .top) {
            shape
                .fill(Color.black)
                .frame(width: shapeWidth, height: shapeHeight)
                .shadow(color: .black.opacity(expanded ? 0.35 : 0), radius: 10, x: 0, y: 4)

            HStack(spacing: 7) {
                Group {
                    if let category = payload.deviceCategory, category.usesCustomGlyph {
                        DeviceCategoryIcon(category: category, size: 14, weight: .semibold)
                    } else {
                        Image(systemName: payload.sfSymbol)
                            .font(.system(size: 14, weight: .semibold))
                    }
                }
                .foregroundStyle(accentColor)
                    .frame(width: 18)

                Text(payload.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 6)

                Text(payload.badgeText)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accentColor)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 14)
            .frame(width: geometry.expandedBodyWidth, height: geometry.contentHeight)
            .padding(.top, geometry.notchHeight)
            .opacity(expanded ? 1 : 0)
        }
        .frame(width: geometry.expandedShapeWidth, height: geometry.expandedShapeHeight, alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture(perform: onDismiss)
        .help(payload.subtitle.isEmpty ? "Click to dismiss" : payload.subtitle)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(payload.title), \(payload.badgeText). \(payload.subtitle)")
        .accessibilityAddTraits(.isButton)
        .padding(.horizontal, NotchGeometry.shadowPadding)
        .padding(.bottom, NotchGeometry.shadowPadding)
        .frame(width: geometry.panelWidth, height: geometry.panelHeight, alignment: .top)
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

        // 2. Top-center alerts blend directly into the MacBook notch (or flush top bezel on non-notched displays)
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
        let geom = NotchGeometry.detect(for: screen)
        let pad = NotchGeometry.shadowPadding
        // Shape top is flush with the very top edge of the display (screen.frame.maxY);
        // the panel adds transparent shadow padding on the sides and bottom only.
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

        let view = NotchBlendedAlertView(payload: payload, geometry: geom, animState: animState) { [weak self] in
            self?.dismiss()
        }
        let hostingView = AlertPillHostingView(rootView: view)
        // Only the visible black body (plus shoulders) takes clicks; shadow padding passes through.
        hostingView.interactiveRect = NSRect(
            x: pad,
            y: pad,
            width: geom.expandedShapeWidth,
            height: geom.expandedShapeHeight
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
