import Foundation

// MARK: - Battery Snapshot

public struct BatterySnapshot: Codable, Equatable, Sendable {
    public var percentage: Int
    public var isCharging: Bool
    public var isPluggedIn: Bool
    public var fullyCharged: Bool
    public var cycleCount: Int
    public var designCycleCount: Int
    public var designCapacityMAh: Int
    public var nominalCapacityMAh: Int
    public var rawMaxCapacityMAh: Int
    public var rawCurrentCapacityMAh: Int
    public var temperatureC: Double?
    public var voltageMV: Int
    public var amperageMA: Int
    public var systemLoadWatts: Double
    public var batteryPowerWatts: Double
    public var adapterWatts: Int
    public var adapterInputWatts: Double
    public var timeRemainingMinutes: Int?
    public var serviceRecommended: Bool
    public var conditionLabel: String
    public var adapterName: String
    public var serialNumber: String?
    public var updatedAt: Date
    /// Negotiated USB-PD adapter output (AdapterDetails AdapterVoltage / Current), 0 when unknown.
    public var adapterVoltageMV: Int?
    public var adapterCurrentMA: Int?
    /// False on desktop Macs (iMac, Mac mini, Mac Studio) that have no internal battery.
    public var hasInternalBattery: Bool?

    /// Apple-style health % (NominalChargeCapacity / DesignCapacity, capped at 100%).
    public var healthPercent: Double {
        guard designCapacityMAh > 0 else { return 100.0 }
        let basis = nominalCapacityMAh > 0 ? nominalCapacityMAh : rawMaxCapacityMAh
        return min(100.0, (Double(basis) / Double(designCapacityMAh)) * 100.0)
    }

    /// Raw health % (AppleRawMaxCapacity / DesignCapacity, uncapped).
    public var rawHealthPercent: Double {
        guard designCapacityMAh > 0, rawMaxCapacityMAh > 0 else { return healthPercent }
        return (Double(rawMaxCapacityMAh) / Double(designCapacityMAh)) * 100.0
    }

    public var cycleProgress: Double {
        guard designCycleCount > 0 else { return 0 }
        return min(1.0, Double(cycleCount) / Double(designCycleCount))
    }

    public var internalBatteryPresent: Bool { hasInternalBattery ?? true }

    /// Hardware BMS state of charge: AppleRawCurrentCapacity / AppleRawMaxCapacity.
    public var hardwareBMSPercent: Double? {
        guard rawMaxCapacityMAh > 0, rawCurrentCapacityMAh > 0 else { return nil }
        return min(100.0, Double(rawCurrentCapacityMAh) / Double(rawMaxCapacityMAh) * 100.0)
    }

    public var adapterVoltageVolts: Double? {
        guard let mv = adapterVoltageMV, mv > 0 else { return nil }
        return Double(mv) / 1000.0
    }

    public var adapterCurrentAmps: Double? {
        guard let ma = adapterCurrentMA, ma > 0 else { return nil }
        return Double(ma) / 1000.0
    }

    public var voltageVolts: Double {
        Double(voltageMV) / 1000.0
    }

    public var amperageAmps: Double {
        Double(amperageMA) / 1000.0
    }

    public var isHot: Bool {
        guard let t = temperatureC else { return false }
        return t >= 38.0
    }

    public var formattedTimeRemaining: String {
        guard let mins = timeRemainingMinutes, mins > 0, mins < 6000 else {
            if fullyCharged { return "Charged" }
            return isPluggedIn ? "Calculating..." : "Estimating..."
        }
        let h = mins / 60
        let m = mins % 60
        if h > 0 {
            return "\(h)h \(m)m"
        }
        return "\(m)m"
    }

    public static let placeholder = BatterySnapshot(
        percentage: 78,
        isCharging: false,
        isPluggedIn: false,
        fullyCharged: false,
        cycleCount: 23,
        designCycleCount: 1000,
        designCapacityMAh: 6249,
        nominalCapacityMAh: 6058,
        rawMaxCapacityMAh: 5906,
        rawCurrentCapacityMAh: 4606,
        temperatureC: 31.4,
        voltageMV: 12180,
        amperageMA: -1120,
        systemLoadWatts: 13.6,
        batteryPowerWatts: -13.6,
        adapterWatts: 0,
        adapterInputWatts: 0,
        timeRemainingMinutes: 245,
        serviceRecommended: false,
        conditionLabel: "Normal",
        adapterName: "Battery",
        serialNumber: nil,
        updatedAt: Date(),
        adapterVoltageMV: nil,
        adapterCurrentMA: nil,
        hasInternalBattery: true
    )
}

// MARK: - Device Battery

public enum DeviceCategory: String, Codable, CaseIterable, Sendable {
    case mac
    case airPods
    case airPodsCase
    case iPhone
    case iPad
    case mouse
    case keyboard
    case trackpad
    case beats
    case controller
    case watch
    case other
    case playstationController
    case xboxController
    case gameController
    case razerBasilisk
    // Bluetooth Keyboards
    case logitechMXKeysS
    case logitechMXMechanicalMini
    case keychronK2
    case nuphyAir75V3
    case logitechMXKeysMini
    // Bluetooth Mice
    case logitechMXMaster4
    case logitechMXAnywhere3S
    case logitechPebbleMouse2
    case logitechLift
    case keychronM3Mini
    // Bluetooth Gaming Controllers
    case eightBitDoPro3
    case eightBitDoPro2
    case eightBitDoSN30Pro
    case gameSirNovaLite
    case steelSeriesNimbusPlus
    // Apple / Mac Keyboards & Mice
    case appleWirelessKeyboardA1016
    case appleWirelessKeyboardA1255
    case magicKeyboardLightning
    case magicKeyboardNumpad
    case magicKeyboardLock
    case magicKeyboardTouchID
    case magicKeyboardTouchIDNumpad
    case appleMightyMouse

    public var sfSymbol: String {
        switch self {
        case .mac: return "laptopcomputer"
        case .airPods: return "airpodspro"
        case .airPodsCase: return "airpodspro.chargingcase.wireless"
        case .iPhone: return "iphone"
        case .iPad: return "ipad"
        case .mouse, .razerBasilisk,
             .logitechMXMaster4, .logitechMXAnywhere3S, .logitechPebbleMouse2,
             .logitechLift, .keychronM3Mini, .appleMightyMouse:
            return "magicmouse"
        case .keyboard,
             .logitechMXKeysS, .logitechMXMechanicalMini, .keychronK2,
             .nuphyAir75V3, .logitechMXKeysMini,
             .appleWirelessKeyboardA1016, .appleWirelessKeyboardA1255,
             .magicKeyboardLightning, .magicKeyboardNumpad, .magicKeyboardLock,
             .magicKeyboardTouchID, .magicKeyboardTouchIDNumpad:
            return "keyboard"
        case .trackpad: return "trackpad"
        case .beats: return "beats.headphones"
        case .controller, .gameController,
             .eightBitDoPro3, .eightBitDoPro2, .eightBitDoSN30Pro,
             .gameSirNovaLite, .steelSeriesNimbusPlus:
            return "gamecontroller.fill"
        case .playstationController: return "playstation.logo"
        case .xboxController: return "xbox.logo"
        case .watch: return "applewatch"
        case .other: return "bolt.batteryblock"
        }
    }

    /// Unknown raw values (for example from a newer build) decode as .other instead of
    /// failing the whole snapshot.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = DeviceCategory(rawValue: raw) ?? .other
    }
}

public struct DeviceSubLevels: Codable, Equatable, Sendable {
    public var left: Int?
    public var right: Int?
    public var chargingCase: Int?

    public init(left: Int? = nil, right: Int? = nil, chargingCase: Int? = nil) {
        self.left = left
        self.right = right
        self.chargingCase = chargingCase
    }
}

public struct WiredDeviceHealth: Codable, Equatable, Sendable {
    public var cycleCount: Int
    public var healthPercent: Double
    public var temperatureC: Double?
    public var designCapacityMAh: Int
    public var nominalMaxCapacityMAh: Int

    public init(
        cycleCount: Int,
        healthPercent: Double,
        temperatureC: Double?,
        designCapacityMAh: Int,
        nominalMaxCapacityMAh: Int
    ) {
        self.cycleCount = cycleCount
        self.healthPercent = healthPercent
        self.temperatureC = temperatureC
        self.designCapacityMAh = designCapacityMAh
        self.nominalMaxCapacityMAh = nominalMaxCapacityMAh
    }
}

public struct DeviceBattery: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var category: DeviceCategory
    public var percentage: Int
    public var isCharging: Bool
    public var isConnected: Bool
    public var subLevels: DeviceSubLevels?
    public var wiredHealth: WiredDeviceHealth?
    public var lowAlertThreshold: Int?
    public var notifyWhenFull: Bool

    public init(
        id: String,
        name: String,
        category: DeviceCategory,
        percentage: Int,
        isCharging: Bool = false,
        isConnected: Bool = true,
        subLevels: DeviceSubLevels? = nil,
        wiredHealth: WiredDeviceHealth? = nil,
        lowAlertThreshold: Int? = 20,
        notifyWhenFull: Bool = false
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.percentage = percentage
        self.isCharging = isCharging
        self.isConnected = isConnected
        self.subLevels = subLevels
        self.wiredHealth = wiredHealth
        self.lowAlertThreshold = lowAlertThreshold
        self.notifyWhenFull = notifyWhenFull
    }

    public var isGameController: Bool {
        switch category {
        case .controller, .playstationController, .xboxController, .gameController,
             .eightBitDoPro3, .eightBitDoPro2, .eightBitDoSN30Pro,
             .gameSirNovaLite, .steelSeriesNimbusPlus:
            return true
        default: return false
        }
    }

    public var percentageLabel: String {
        percentage < 0 ? "n/a" : "\(percentage)%"
    }

    public var lowestReportedPercentage: Int {
        var values = [percentage]
        if let l = subLevels?.left { values.append(l) }
        if let r = subLevels?.right { values.append(r) }
        if let c = subLevels?.chargingCase { values.append(c) }
        return values.min() ?? percentage
    }
}

// MARK: - Energy Insights

public struct EnergyHistoryPoint: Codable, Equatable, Sendable {
    public var timestamp: Date
    public var score: Double
    public var watts: Double

    public init(timestamp: Date, score: Double, watts: Double) {
        self.timestamp = timestamp
        self.score = score
        self.watts = watts
    }
}

/// One process that belongs to an app (the app itself or one of its helpers).
public struct EnergyProcessSample: Codable, Equatable, Identifiable, Sendable {
    public var id: Int32 { pid }
    public var pid: Int32
    /// Short display name, with a redundant "<App> " prefix removed ("Helper (Renderer)").
    public var name: String
    public var percentPerHour: Double
    public var cpuPercent: Double
    /// Fraction of the parent app's measured activity, 0...1.
    public var energyShare: Double

    public init(pid: Int32, name: String, percentPerHour: Double, cpuPercent: Double, energyShare: Double) {
        self.pid = pid
        self.name = name
        self.percentPerHour = percentPerHour
        self.cpuPercent = cpuPercent
        self.energyShare = energyShare
    }
}

public struct EnergyAppSample: Codable, Equatable, Identifiable, Sendable {
    public var id: String { bundleId }
    public var pid: Int32
    public var bundleId: String
    public var name: String
    public var energyScore: Double
    public var estimatedWatts: Double
    public var cpuPercent: Double
    public var wakeupsPerSec: Double
    public var isAnomaly: Bool
    public var baselineScore: Double
    public var history24h: [Double]
    public var history7d: [Double]
    public var history30d: [Double]

    public init(
        pid: Int32,
        bundleId: String,
        name: String,
        energyScore: Double,
        estimatedWatts: Double,
        cpuPercent: Double,
        wakeupsPerSec: Double,
        isAnomaly: Bool,
        baselineScore: Double,
        history24h: [Double] = [],
        history7d: [Double] = [],
        history30d: [Double] = [],
        percentPerHour: Double = 0,
        processes: [EnergyProcessSample] = [],
        processIDs: [Int32] = [],
        canControl: Bool = false
    ) {
        self.pid = pid
        self.bundleId = bundleId
        self.name = name
        self.energyScore = energyScore
        self.estimatedWatts = estimatedWatts
        self.cpuPercent = cpuPercent
        self.wakeupsPerSec = wakeupsPerSec
        self.isAnomaly = isAnomaly
        self.baselineScore = baselineScore
        self.history24h = history24h
        self.history7d = history7d
        self.history30d = history30d
        self.percentPerHour = percentPerHour
        self.processes = processes
        self.processIDs = processIDs.isEmpty ? [pid] : processIDs
        self.processCount = self.processIDs.count
        self.canControl = canControl
    }

    /// Estimated battery percentage points per hour attributed to this app.
    public var percentPerHour: Double = 0
    /// Processes in this app's group, sorted by drain (the app itself included).
    public var processes: [EnergyProcessSample] = []
    /// Every PID in the group, used by Pause so helpers stop together with the app.
    public var processIDs: [Int32] = []
    public var processCount: Int = 1
    /// True when Pause/Quit may target this app (user-owned, not ChargeBar, not critical system UI).
    public var canControl: Bool = false
}

// MARK: - Alerts & Profiles

public enum AlertDirection: String, Codable, CaseIterable, Sendable {
    case droppingBelow = "Below"
    case risingAbove = "Above"
}

public enum AlertPosition: String, Codable, CaseIterable, Sendable {
    case topCenter = "Top Center"
    case topLeft = "Top Left"
    case topRight = "Top Right"
    case bottomCenter = "Bottom Center"
}

public struct AlertRule: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var thresholdPercent: Int
    public var direction: AlertDirection
    public var isEnabled: Bool
    public var colorHex: String
    public var soundName: String
    public var position: AlertPosition
    public var glowEnabled: Bool
    public var glowIntensity: Double
    public var persistent: Bool
    public var customMessage: String?

    public init(
        id: UUID = UUID(),
        name: String,
        thresholdPercent: Int,
        direction: AlertDirection = .droppingBelow,
        isEnabled: Bool = true,
        colorHex: String = "#FF453A",
        soundName: String = "Glass",
        position: AlertPosition = .topCenter,
        glowEnabled: Bool = true,
        glowIntensity: Double = 0.75,
        persistent: Bool = false,
        customMessage: String? = nil
    ) {
        self.id = id
        self.name = name
        self.thresholdPercent = thresholdPercent
        self.direction = direction
        self.isEnabled = isEnabled
        self.colorHex = colorHex
        self.soundName = soundName
        self.position = position
        self.glowEnabled = glowEnabled
        self.glowIntensity = glowIntensity
        self.persistent = persistent
        self.customMessage = customMessage
    }
}

public struct LifecycleAlertsConfig: Codable, Equatable, Sendable {
    public var notifyOnPlugIn: Bool
    public var plugInSound: String
    public var notifyOnUnplug: Bool
    public var unplugSound: String
    public var notifyOnHighCharge: Bool
    public var highChargeThreshold: Int
    public var highChargeSound: String
    public var notifyOnHighTemperature: Bool
    public var highTemperatureThresholdC: Double
    public var autoDismissSystemLowBatteryPopups: Bool

    public init(
        notifyOnPlugIn: Bool = true,
        plugInSound: String = "Pop",
        notifyOnUnplug: Bool = true,
        unplugSound: String = "Tink",
        notifyOnHighCharge: Bool = true,
        highChargeThreshold: Int = 80,
        highChargeSound: String = "Hero",
        notifyOnHighTemperature: Bool = true,
        highTemperatureThresholdC: Double = 38.0,
        autoDismissSystemLowBatteryPopups: Bool = false
    ) {
        self.notifyOnPlugIn = notifyOnPlugIn
        self.plugInSound = plugInSound
        self.notifyOnUnplug = notifyOnUnplug
        self.unplugSound = unplugSound
        self.notifyOnHighCharge = notifyOnHighCharge
        self.highChargeThreshold = highChargeThreshold
        self.highChargeSound = highChargeSound
        self.notifyOnHighTemperature = notifyOnHighTemperature
        self.highTemperatureThresholdC = highTemperatureThresholdC
        self.autoDismissSystemLowBatteryPopups = autoDismissSystemLowBatteryPopups
    }
}

public struct AlertProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var rules: [AlertRule]
    public var lifecycle: LifecycleAlertsConfig

    public init(id: UUID = UUID(), name: String, rules: [AlertRule], lifecycle: LifecycleAlertsConfig = LifecycleAlertsConfig()) {
        self.id = id
        self.name = name
        self.rules = rules
        self.lifecycle = lifecycle
    }

    public static func defaultProfiles() -> [AlertProfile] {
        [
            AlertProfile(
                name: "Default",
                rules: [
                    AlertRule(name: "Low Battery", thresholdPercent: 20, direction: .droppingBelow, colorHex: "#FF9F0A", soundName: "Funk", glowEnabled: true, glowIntensity: 0.55, persistent: false),
                    AlertRule(name: "Critical Battery", thresholdPercent: 10, direction: .droppingBelow, colorHex: "#FF453A", soundName: "Sosumi", glowEnabled: true, glowIntensity: 0.85, persistent: true),
                    AlertRule(name: "Emergency", thresholdPercent: 5, direction: .droppingBelow, colorHex: "#FF2D55", soundName: "Basso", glowEnabled: true, glowIntensity: 1.0, persistent: true),
                    AlertRule(name: "Longevity Cap", thresholdPercent: 80, direction: .risingAbove, colorHex: "#30D158", soundName: "Hero", glowEnabled: true, glowIntensity: 0.45, persistent: false)
                ]
            ),
            AlertProfile(
                name: "Travel / Cafe",
                rules: [
                    AlertRule(name: "Heads Up", thresholdPercent: 30, direction: .droppingBelow, colorHex: "#FFD60A", soundName: "Tink", glowEnabled: false, glowIntensity: 0.3, persistent: false),
                    AlertRule(name: "Find Outlet", thresholdPercent: 15, direction: .droppingBelow, colorHex: "#FF9F0A", soundName: "Glass", glowEnabled: true, glowIntensity: 0.75, persistent: true),
                    AlertRule(name: "Save Work Now", thresholdPercent: 5, direction: .droppingBelow, colorHex: "#FF3B30", soundName: "Sosumi", glowEnabled: true, glowIntensity: 1.0, persistent: true)
                ]
            ),
            AlertProfile(
                name: "Desk",
                rules: [
                    AlertRule(name: "Unplug Reminder", thresholdPercent: 80, direction: .risingAbove, colorHex: "#30D158", soundName: "Purr", glowEnabled: true, glowIntensity: 0.4, persistent: false),
                    AlertRule(name: "Low Reserve", thresholdPercent: 15, direction: .droppingBelow, colorHex: "#FF453A", soundName: "Glass", glowEnabled: true, glowIntensity: 0.7, persistent: false)
                ]
            )
        ]
    }
}

// MARK: - Charge Limit & Menu Bar Theme

public struct ChargeLimitConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var limitPercent: Int
    public var autoDischargeEnabled: Bool
    public var topUpTo100Active: Bool
    public var magSafeLEDEnabled: Bool

    public init(
        enabled: Bool = false,
        limitPercent: Int = 80,
        autoDischargeEnabled: Bool = false,
        topUpTo100Active: Bool = false,
        magSafeLEDEnabled: Bool = true
    ) {
        self.enabled = enabled
        self.limitPercent = min(100, max(50, limitPercent))
        self.autoDischargeEnabled = autoDischargeEnabled
        self.topUpTo100Active = topUpTo100Active
        self.magSafeLEDEnabled = magSafeLEDEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, limitPercent, autoDischargeEnabled, topUpTo100Active, magSafeLEDEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        let rawLimit = try c.decodeIfPresent(Int.self, forKey: .limitPercent) ?? 80
        self.limitPercent = min(100, max(50, rawLimit))
        self.autoDischargeEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoDischargeEnabled) ?? false
        self.topUpTo100Active = try c.decodeIfPresent(Bool.self, forKey: .topUpTo100Active) ?? false
        self.magSafeLEDEnabled = try c.decodeIfPresent(Bool.self, forKey: .magSafeLEDEnabled) ?? true
    }
}

public enum MenuBarTheme: String, Codable, CaseIterable, Sendable {
    case iPhonePill = "iPhone Pill"
    case minimal = "Minimal"
    case classic = "Classic"
    case ring = "Ring"
    case nineVolt = "9V"
    case arcGauge = "Arc Gauge"
    case segmentedBar = "Segments"
    case compactText = "Compact"
    case verticalCell = "Vertical Cell"
    case braunTrack = "Braun Linear Track"
    case dotMatrix = "Dot Matrix"
    case chamferedIngot = "Chamfered Ingot"
}

// MARK: - Shared Widget Payload

public struct SharedChargeBarPayload: Codable, Equatable, Sendable {
    public var battery: BatterySnapshot
    public var devices: [DeviceBattery]
    public var chargeLimit: ChargeLimitConfig
    public var updatedAt: Date

    public init(
        battery: BatterySnapshot,
        devices: [DeviceBattery],
        chargeLimit: ChargeLimitConfig,
        updatedAt: Date = Date()
    ) {
        self.battery = battery
        self.devices = devices
        self.chargeLimit = chargeLimit
        self.updatedAt = updatedAt
    }

    public static let placeholder = SharedChargeBarPayload(
        battery: .placeholder,
        devices: [
            DeviceBattery(id: "mac", name: "MacBook Pro", category: .mac, percentage: 78, isCharging: false),
            DeviceBattery(
                id: "airpods",
                name: "AirPods Pro",
                category: .airPods,
                percentage: 68,
                isCharging: false,
                subLevels: DeviceSubLevels(left: 81, right: 80, chargingCase: 68)
            )
        ],
        chargeLimit: ChargeLimitConfig(),
        updatedAt: Date()
    )
}

// MARK: - App Appearance

/// Appearance override for the ChargeBar popover. The menu bar icon always
/// follows the real menu bar appearance so it stays legible.
public enum AppAppearanceMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    public var id: String { rawValue }

    public static let defaultsKey = "chargebar.appearanceMode.v1"

    public static func load() -> AppAppearanceMode {
        guard let raw = UserDefaults.standard.string(forKey: defaultsKey),
              let mode = AppAppearanceMode(rawValue: raw) else { return .system }
        return mode
    }

    public func save() {
        UserDefaults.standard.set(rawValue, forKey: Self.defaultsKey)
    }
}
