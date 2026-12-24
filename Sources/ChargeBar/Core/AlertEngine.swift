import Foundation
import AppKit
import ApplicationServices
import Observation

public struct ActiveAlertPayload: Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var title: String
    public var subtitle: String
    public var badgeText: String
    public var sfSymbol: String
    /// Set for device alerts so custom vector icons (Razer Basilisk) render instead of the SF Symbol.
    public var deviceCategory: DeviceCategory? = nil
    public var colorHex: String
    public var position: AlertPosition
    public var glowEnabled: Bool
    public var glowIntensity: Double
    public var persistent: Bool
}

@Observable
public final class AlertEngine {
    public var profiles: [AlertProfile] {
        didSet {
            guard profiles != oldValue else { return }
            persistProfiles()
        }
    }
    public var activeProfileID: UUID {
        didSet {
            guard activeProfileID != oldValue else { return }
            let id = activeProfileID
            SettingsStore.shared.update { $0.activeAlertProfileID = id }
        }
    }
    public var accessibilityTrusted: Bool = AXIsProcessTrusted()

    public var onPresentAlert: ((ActiveAlertPayload) -> Void)?

    private var previousBattery: BatterySnapshot?
    private var previousDevices: [String: DeviceBattery] = [:]
    private var firedRuleIDs: Set<UUID> = []
    /// Rules already satisfied when ChargeBar launched, so they stay quiet until re-armed.
    private var hasEvaluatedOnce = false
    /// Minimum change required before a fired alert can arm again.
    private static let rearmHysteresisPercent = 5
    /// A charger drop must last this long to count as a real unplug, so brief telemetry blips do not re-arm.
    private static let unplugConfirmSeconds: TimeInterval = 3
    private var unpluggedSince: Date?
    private var confirmedUnplugPending = false
    private var firedThermalAlert = false
    private var firedHighChargeAlert = false
    private var firedDeviceLow: Set<String> = []
    private var firedDeviceFull: Set<String> = []


    public static let availableSounds: [String] = [
        "Glass", "Hero", "Funk", "Pop", "Tink", "Purr", "Sosumi", "Basso", "Blow", "Bottle", "Frog", "Morse", "Ping", "Submarine", "None"
    ]

    public var activeProfile: AlertProfile {
        get {
            profiles.first(where: { $0.id == activeProfileID }) ?? profiles[0]
        }
        set {
            if let idx = profiles.firstIndex(where: { $0.id == newValue.id }) {
                profiles[idx] = newValue
            }
        }
    }

    public init() {
        let saved = SettingsStore.shared.load()
        self.profiles = saved.alertProfiles
        self.activeProfileID = saved.activeAlertProfileID
    }

    private func persistProfiles() {
        let updated = profiles
        SettingsStore.shared.update { $0.alertProfiles = updated }
    }

    public func addProfile(name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let profile = AlertProfile(name: clean, rules: activeProfile.rules, lifecycle: activeProfile.lifecycle)
        profiles.append(profile)
        activeProfileID = profile.id
    }

    public func playSound(named name: String) {
        guard name != "None", !name.isEmpty else { return }
        if FileManager.default.fileExists(atPath: name), let sound = NSSound(contentsOfFile: name, byReference: true) {
            sound.play()
        } else if let sound = NSSound(named: NSSound.Name(name)) {
            sound.play()
        }
    }

    public func triggerPreviewAlert() {
        let sample = activeProfile.rules.first ?? AlertRule(name: "Low Battery", thresholdPercent: 15)
        playSound(named: sample.soundName)
        let payload = ActiveAlertPayload(
            title: sample.name,
            subtitle: sample.customMessage ?? "Mac battery crossed \(sample.thresholdPercent)% threshold",
            badgeText: "\(sample.thresholdPercent)%",
            sfSymbol: sample.direction == .droppingBelow ? "battery.25percent" : "battery.100percent.bolt",
            colorHex: sample.colorHex,
            position: sample.position,
            glowEnabled: sample.glowEnabled,
            glowIntensity: sample.glowIntensity,
            persistent: sample.persistent
        )
        onPresentAlert?(payload)
    }

    /// Fires once per plug-in session when ChargeLimitController reaches and holds the limit.
    public func notifyChargeLimitReached(limit: Int, percentage: Int) {
        guard !FocusFilterState.alertsSilenced else { return }
        let lc = activeProfile.lifecycle
        // Suppress duplicate high-charge lifecycle alert for this plug-in session.
        firedHighChargeAlert = true
        playSound(named: lc.highChargeSound)
        onPresentAlert?(ActiveAlertPayload(
            title: "Charge Limit Reached",
            subtitle: "Holding at \(percentage)% on adapter power (limit \(limit)%)",
            badgeText: "\(percentage)%",
            sfSymbol: "leaf.fill",
            colorHex: "#30D158",
            position: .topCenter,
            glowEnabled: false,
            glowIntensity: 0.0,
            persistent: false
        ))
    }

    public func evaluate(battery: BatterySnapshot, devices: [DeviceBattery]) {
        // Focus Filter: silence every ChargeBar alert while the chosen Focus is on.
        guard !FocusFilterState.alertsSilenced else { return }
        let profile = activeProfile
        defer {
            previousBattery = battery
            previousDevices = Dictionary(uniqueKeysWithValues: devices.map { ($0.id, $0) })
        }

        let isFirstReading = !hasEvaluatedOnce
        hasEvaluatedOnce = true
        let now = Date()
        if battery.isPluggedIn {
            if let since = unpluggedSince, now.timeIntervalSince(since) >= Self.unplugConfirmSeconds {
                confirmedUnplugPending = true
            }
            unpluggedSince = nil
        } else {
            if unpluggedSince == nil {
                unpluggedSince = now
            }
            if let since = unpluggedSince, now.timeIntervalSince(since) >= Self.unplugConfirmSeconds {
                confirmedUnplugPending = true
            }
        }
        let chargerDisconnected = confirmedUnplugPending && battery.isPluggedIn
        if chargerDisconnected {
            confirmedUnplugPending = false
            // New plug-in session: high-charge alerts may fire again when the threshold is crossed.
            for rule in profile.rules where rule.direction == .risingAbove {
                firedRuleIDs.remove(rule.id)
            }
            firedHighChargeAlert = false
        }

        // 1. Custom percentage rules
        for rule in profile.rules where rule.isEnabled {
            switch rule.direction {
            case .droppingBelow:
                if !battery.isCharging && battery.percentage <= rule.thresholdPercent {
                    if !firedRuleIDs.contains(rule.id) {
                        firedRuleIDs.insert(rule.id)
                        playSound(named: rule.soundName)
                        onPresentAlert?(ActiveAlertPayload(
                            title: rule.name,
                            subtitle: rule.customMessage ?? "Battery dropped to \(battery.percentage)% (\(battery.formattedTimeRemaining) left)",
                            badgeText: "\(battery.percentage)%",
                            sfSymbol: "battery.25percent",
                            colorHex: rule.colorHex,
                            position: rule.position,
                            glowEnabled: rule.glowEnabled,
                            glowIntensity: rule.glowIntensity,
                            persistent: rule.persistent
                        ))
                    }
                } else if battery.percentage >= rule.thresholdPercent + Self.rearmHysteresisPercent {
                    // Re-arm only after a real recovery of at least 5%.
                    firedRuleIDs.remove(rule.id)
                }

            case .risingAbove:
                if battery.isPluggedIn && battery.percentage >= rule.thresholdPercent {
                    if isFirstReading {
                        // Launched while already at or above the threshold: treat as already alerted.
                        firedRuleIDs.insert(rule.id)
                    } else if !firedRuleIDs.contains(rule.id) {
                        firedRuleIDs.insert(rule.id)
                        playSound(named: rule.soundName)
                        onPresentAlert?(ActiveAlertPayload(
                            title: rule.name,
                            subtitle: rule.customMessage ?? "Battery reached \(battery.percentage)% and safe to unplug",
                            badgeText: "\(battery.percentage)%",
                            sfSymbol: "bolt.batteryblock.fill",
                            colorHex: rule.colorHex,
                            position: rule.position,
                            glowEnabled: rule.glowEnabled,
                            glowIntensity: rule.glowIntensity,
                            persistent: rule.persistent
                        ))
                    }
                } else if chargerDisconnected {
                    // Stays latched for the entire plug-in session until unplugged and plugged back in.
                    firedRuleIDs.remove(rule.id)
                }
            }
        }

        // 2. Lifecycle alerts (plug / unplug / high charge / thermal)
        let lc = profile.lifecycle
        if let prev = previousBattery {
            if !prev.isPluggedIn && battery.isPluggedIn && lc.notifyOnPlugIn {
                playSound(named: lc.plugInSound)
                onPresentAlert?(ActiveAlertPayload(
                    title: "Charger Connected",
                    subtitle: "\(battery.adapterName) • \(battery.percentage)%",
                    badgeText: "AC",
                    sfSymbol: "bolt.fill",
                    colorHex: "#30D158",
                    position: .topCenter,
                    glowEnabled: true,
                    glowIntensity: 0.35,
                    persistent: false
                ))
            } else if prev.isPluggedIn && !battery.isPluggedIn && lc.notifyOnUnplug {
                playSound(named: lc.unplugSound)
                onPresentAlert?(ActiveAlertPayload(
                    title: "Running on Battery",
                    subtitle: "\(battery.percentage)% • \(battery.formattedTimeRemaining) est.",
                    badgeText: "\(battery.percentage)%",
                    sfSymbol: "battery.75percent",
                    colorHex: "#0A84FF",
                    position: .topCenter,
                    glowEnabled: false,
                    glowIntensity: 0.0,
                    persistent: false
                ))
            }
        }

        if lc.notifyOnHighCharge && battery.isPluggedIn && battery.percentage >= lc.highChargeThreshold {
            if isFirstReading {
                firedHighChargeAlert = true
            } else if !firedHighChargeAlert {
                firedHighChargeAlert = true
                playSound(named: lc.highChargeSound)
                onPresentAlert?(ActiveAlertPayload(
                    title: "Charge Target Reached",
                    subtitle: "Battery hit \(battery.percentage)% (target \(lc.highChargeThreshold)%)",
                    badgeText: "\(battery.percentage)%",
                    sfSymbol: "leaf.fill",
                    colorHex: "#30D158",
                    position: .topCenter,
                    glowEnabled: true,
                    glowIntensity: 0.4,
                    persistent: false
                ))
            }
        } else if chargerDisconnected {
            firedHighChargeAlert = false
        }

        if lc.notifyOnHighTemperature, let temp = battery.temperatureC {
            if temp >= lc.highTemperatureThresholdC {
                if !firedThermalAlert {
                    firedThermalAlert = true
                    playSound(named: "Basso")
                    onPresentAlert?(ActiveAlertPayload(
                        title: "Battery Running Hot",
                        subtitle: String(format: "%.1f°C (consider reducing load or unplugging)", temp),
                        badgeText: String(format: "%.0f°C", temp),
                        sfSymbol: "thermometer.sun.fill",
                        colorHex: "#FF453A",
                        position: .topCenter,
                        glowEnabled: true,
                        glowIntensity: 0.7,
                        persistent: true
                    ))
                }
            } else if temp < lc.highTemperatureThresholdC - 2.0 {
                firedThermalAlert = false
            }
        }

        // 3. Per-device alerts
        for dev in devices where dev.category != .mac {
            let lowest = dev.lowestReportedPercentage
            if let thresh = dev.lowAlertThreshold, !dev.isCharging, lowest <= thresh {
                if !firedDeviceLow.contains(dev.id) {
                    firedDeviceLow.insert(dev.id)
                    playSound(named: "Tink")
                    onPresentAlert?(ActiveAlertPayload(
                        title: "\(dev.name) Low",
                        subtitle: "Down to \(lowest)%",
                        badgeText: "\(lowest)%",
                        sfSymbol: dev.category.sfSymbol,
                        deviceCategory: dev.category,
                        colorHex: "#FF9F0A",
                        position: .topRight,
                        glowEnabled: true,
                        glowIntensity: 0.4,
                        persistent: false
                    ))
                }
            } else if lowest > (dev.lowAlertThreshold ?? 20) + 3 {
                firedDeviceLow.remove(dev.id)
            }

            if dev.notifyWhenFull && dev.percentage >= 100 && dev.isCharging {
                if !firedDeviceFull.contains(dev.id) {
                    firedDeviceFull.insert(dev.id)
                    playSound(named: "Pop")
                    onPresentAlert?(ActiveAlertPayload(
                        title: "\(dev.name) Charged",
                        subtitle: "Reached 100%",
                        badgeText: "100%",
                        sfSymbol: dev.category.sfSymbol,
                        deviceCategory: dev.category,
                        colorHex: "#30D158",
                        position: .topRight,
                        glowEnabled: false,
                        glowIntensity: 0.0,
                        persistent: false
                    ))
                }
            } else if dev.percentage < 98 {
                firedDeviceFull.remove(dev.id)
            }
        }

        // 4. Optional auto-dismiss macOS low-battery banner (only if user opted in + granted Accessibility)
        if lc.autoDismissSystemLowBatteryPopups {
            accessibilityTrusted = AXIsProcessTrusted()
            if accessibilityTrusted {
                dismissSystemLowBatteryNotificationIfPresent()
            }
        }
    }

    public func promptAccessibilityPermission() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        accessibilityTrusted = AXIsProcessTrustedWithOptions(opts)
    }

    private func dismissSystemLowBatteryNotificationIfPresent() {
        guard let ncApp = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.notificationcenterui" }) else {
            return
        }
        let appElement = AXUIElementCreateApplication(ncApp.processIdentifier)
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement] else {
            return
        }

        for window in windows {
            if elementContainsBatteryWarningText(window) {
                if let closeButton = findButton(in: window, matching: ["Close", "Dismiss", "OK"]) {
                    AXUIElementPerformAction(closeButton, kAXPressAction as CFString)
                }
            }
        }
    }

    private func elementContainsBatteryWarningText(_ element: AXUIElement, depth: Int = 0) -> Bool {
        guard depth < 6 else { return false }
        for attr in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
            var val: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, attr as CFString, &val) == .success,
               let text = val as? String {
                let lower = text.lowercased()
                if lower.contains("low battery") || lower.contains("battery is low") || lower.contains("running on reserve") {
                    return true
                }
            }
        }
        var childrenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
           let children = childrenRef as? [AXUIElement] {
            for child in children {
                if elementContainsBatteryWarningText(child, depth: depth + 1) {
                    return true
                }
            }
        }
        return false
    }

    private func findButton(in element: AXUIElement, matching titles: [String], depth: Int = 0) -> AXUIElement? {
        guard depth < 6 else { return nil }
        var roleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef) == .success,
           let role = roleRef as? String, role == kAXButtonRole as String {
            for attr in [kAXTitleAttribute, kAXDescriptionAttribute] {
                var val: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, attr as CFString, &val) == .success,
                   let text = val as? String,
                   titles.contains(where: { text.localizedCaseInsensitiveContains($0) }) {
                    return element
                }
            }
        }
        var childrenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
           let children = childrenRef as? [AXUIElement] {
            for child in children {
                if let found = findButton(in: child, matching: titles, depth: depth + 1) {
                    return found
                }
            }
        }
        return nil
    }
}
