import Foundation

/// Focus Filter choices, written by the ChargeBar Focus Filter and read by the alert engine.
public enum FocusFilterState {
    public static let silenceAlertsKey = "chargebar.focus.silenceAlerts.v1"
    public static let suppressGlowKey = "chargebar.focus.suppressGlow.v1"

    public static var alertsSilenced: Bool {
        UserDefaults.standard.bool(forKey: silenceAlertsKey)
    }

    public static var glowSuppressed: Bool {
        UserDefaults.standard.bool(forKey: suppressGlowKey)
    }
}

/// Menu bar device pinning preference shared by settings and the right-click menu.
public enum MenuBarDevicePin {
    public static let defaultsKey = "chargebar.menuBarPinnedDevice.v1"
    public static let none = "none"
    public static let lowest = "lowest"

    /// "none", "lowest", or a device id.
    public static func load() -> String {
        UserDefaults.standard.string(forKey: defaultsKey) ?? none
    }

    public static func save(_ value: String) {
        UserDefaults.standard.set(value, forKey: defaultsKey)
    }

    public static func resolve(pin: String, devices: [DeviceBattery]) -> DeviceBattery? {
        guard pin != none else { return nil }
        let candidates = devices.filter { $0.category != .mac && $0.isConnected && $0.percentage >= 0 }
        if pin == lowest {
            return candidates.min { $0.lowestReportedPercentage < $1.lowestReportedPercentage }
        }
        return candidates.first { $0.id == pin }
    }
}
