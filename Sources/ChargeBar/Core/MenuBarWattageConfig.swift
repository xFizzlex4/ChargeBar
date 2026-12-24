import Foundation
import ServiceManagement

/// Display options for the live wattage readout in the menu bar.
public struct MenuBarWattageConfig: Codable, Equatable, Sendable {
    public var showWattageInMenuBar: Bool
    /// 0, 1, or 2.
    public var decimalPlaces: Int
    /// 0.5, 1, 3, or 5 seconds. Drives the battery and wattage poll timer.
    public var updateIntervalSeconds: Double
    /// false grows and shrinks with the number, true keeps a steady width with tabular digits.
    public var fixedWidth: Bool

    public static let allowedDecimalPlaces = [0, 1, 2]
    public static let allowedIntervals: [Double] = [0.5, 1, 3, 5]

    public static let `default` = MenuBarWattageConfig(
        showWattageInMenuBar: true,
        decimalPlaces: 1,
        updateIntervalSeconds: 3,
        fixedWidth: false
    )

    private enum Key {
        static let show = "chargebar.menuBarWattage.show.v1"
        static let decimals = "chargebar.menuBarWattage.decimalPlaces.v1"
        static let interval = "chargebar.menuBarWattage.updateIntervalSeconds.v1"
        static let fixed = "chargebar.menuBarWattage.fixedWidth.v1"
    }

    public init(showWattageInMenuBar: Bool, decimalPlaces: Int, updateIntervalSeconds: Double, fixedWidth: Bool) {
        self.showWattageInMenuBar = showWattageInMenuBar
        self.decimalPlaces = Self.allowedDecimalPlaces.contains(decimalPlaces) ? decimalPlaces : 1
        self.updateIntervalSeconds = Self.allowedIntervals.contains(updateIntervalSeconds) ? updateIntervalSeconds : 3
        self.fixedWidth = fixedWidth
    }

    private enum CodingKeys: String, CodingKey {
        case showWattageInMenuBar, decimalPlaces, updateIntervalSeconds, fixedWidth
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MenuBarWattageConfig.default
        let show = try c.decodeIfPresent(Bool.self, forKey: .showWattageInMenuBar) ?? d.showWattageInMenuBar
        let dec = try c.decodeIfPresent(Int.self, forKey: .decimalPlaces) ?? d.decimalPlaces
        let interval = try c.decodeIfPresent(Double.self, forKey: .updateIntervalSeconds) ?? d.updateIntervalSeconds
        let fixed = try c.decodeIfPresent(Bool.self, forKey: .fixedWidth) ?? d.fixedWidth
        self.init(showWattageInMenuBar: show, decimalPlaces: dec, updateIntervalSeconds: interval, fixedWidth: fixed)
    }

    public static func load(from defaults: UserDefaults = .standard) -> MenuBarWattageConfig {
        let d = MenuBarWattageConfig.default
        return MenuBarWattageConfig(
            showWattageInMenuBar: defaults.object(forKey: Key.show) as? Bool ?? d.showWattageInMenuBar,
            decimalPlaces: defaults.object(forKey: Key.decimals) as? Int ?? d.decimalPlaces,
            updateIntervalSeconds: (defaults.object(forKey: Key.interval) as? NSNumber)?.doubleValue ?? d.updateIntervalSeconds,
            fixedWidth: defaults.object(forKey: Key.fixed) as? Bool ?? d.fixedWidth
        )
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(showWattageInMenuBar, forKey: Key.show)
        defaults.set(decimalPlaces, forKey: Key.decimals)
        defaults.set(updateIntervalSeconds, forKey: Key.interval)
        defaults.set(fixedWidth, forKey: Key.fixed)
    }

    /// System power draw, falling back to battery draw when the system load reading is missing.
    public static func watts(for snapshot: BatterySnapshot) -> Double {
        snapshot.systemLoadWatts > 0 ? snapshot.systemLoadWatts : abs(snapshot.batteryPowerWatts)
    }

    public func formattedWatts(for snapshot: BatterySnapshot) -> String {
        String(format: "%.*fW", decimalPlaces, Self.watts(for: snapshot))
    }

    public func formattedWatts(value: Double) -> String {
        String(format: "%.*fW", decimalPlaces, max(0, value))
    }

    /// Static example readout for Settings so the settings view never subscribes to live ticks.
    public var formattedPreview: String {
        String(format: "%.*fW", decimalPlaces, 12.42)
    }

    /// Widest string the fixed layout reserves room for, per decimal setting.
    public var fixedWidthTemplate: String {
        switch decimalPlaces {
        case 0: return "000W"
        case 2: return "000.00W"
        default: return "000.0W"
        }
    }
}

/// Launch at Login through SMAppService for the main app bundle.
@MainActor
public enum LaunchAtLogin {
    public static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    public static var requiresApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    public static func setEnabled(_ enabled: Bool) throws {
        let service = SMAppService.mainApp
        if enabled {
            if service.status != .enabled {
                try service.register()
            }
        } else if service.status == .enabled || service.status == .requiresApproval {
            try service.unregister()
        }
    }

    public static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
