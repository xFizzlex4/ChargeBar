import AppKit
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

// MARK: - SwiftUI Pill View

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
                Image(systemName: payload.sfSymbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accentColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(payload.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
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
        .frame(width: 336, height: 58)
        .background(
            Capsule()
                .fill(Color.black.opacity(0.92))
                .overlay(
                    Capsule()
                        .strokeBorder(accentColor.opacity(0.7), lineWidth: 1.4)
                )
                .shadow(color: accentColor.opacity(0.35), radius: 16, x: 0, y: 6)
        )
        .scaleEffect(appeared ? 1.0 : 0.72)
        .opacity(appeared ? 1.0 : 0.0)
        .offset(y: appeared ? 0 : -18)
        .onAppear {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.68, blendDuration: 0.1)) {
                appeared = true
            }
        }
    }
}

// MARK: - Screen Glow Overlay View

struct ScreenGlowView: View {
    let color: Color
    let intensity: Double
    let staticActive: Bool
    @State private var pulse: Bool

    init(color: Color, intensity: Double, staticActive: Bool = false) {
        self.color = color
        self.intensity = intensity
        self.staticActive = staticActive
        self._pulse = State(initialValue: staticActive)
    }

    var body: some View {
        let clamped = min(1.0, max(0.05, intensity))
        ZStack {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(color.opacity(pulse ? clamped * 0.85 : clamped * 0.35), lineWidth: pulse ? 14 : 8)
                .blur(radius: pulse ? 18 : 10)
                .ignoresSafeArea()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.clear)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                pulse = true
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

    public init() {}

    public func present(_ payload: ActiveAlertPayload) {
        dismiss()

        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }

        // 1. Optional Screen Glow Overlay
        if payload.glowEnabled && payload.glowIntensity > 0.01 {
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
            glow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            glow.contentView = NSHostingView(rootView: ScreenGlowView(color: Color(hex: payload.colorHex), intensity: payload.glowIntensity))
            glow.orderFrontRegardless()
            self.glowWindow = glow
        }

        // 2. Dynamic Island Floating Pill Panel
        let pillWidth: CGFloat = 356
        let pillHeight: CGFloat = 76
        let frame = targetFrame(for: payload.position, on: screen, size: NSSize(width: pillWidth, height: pillHeight))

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
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = false
        panel.contentView = NSHostingView(rootView: DynamicIslandPillView(payload: payload) { [weak self] in
            self?.dismiss()
        })
        panel.orderFrontRegardless()
        self.pillPanel = panel

        // 3. Auto-dismiss unless persistent
        if !payload.persistent {
            dismissTimer = Timer.scheduledTimer(withTimeInterval: 5.5, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    self?.dismiss()
                }
            }
        }
    }

    public func dismiss() {
        dismissTimer?.invalidate()
        dismissTimer = nil
        pillPanel?.orderOut(nil)
        pillPanel = nil
        glowWindow?.orderOut(nil)
        glowWindow = nil
    }

    private func targetFrame(for position: AlertPosition, on screen: NSScreen, size: NSSize) -> NSRect {
        let vf = screen.visibleFrame
        let margin: CGFloat = 14
        switch position {
        case .topCenter:
            return NSRect(x: vf.midX - size.width / 2, y: vf.maxY - size.height - margin, width: size.width, height: size.height)
        case .topLeft:
            return NSRect(x: vf.minX + margin, y: vf.maxY - size.height - margin, width: size.width, height: size.height)
        case .topRight:
            return NSRect(x: vf.maxX - size.width - margin, y: vf.maxY - size.height - margin, width: size.width, height: size.height)
        case .bottomCenter:
            return NSRect(x: vf.midX - size.width / 2, y: vf.minY + margin, width: size.width, height: size.height)
        }
    }
}
