import AppIntents
import Foundation

public struct BatteryStatusEntity: AppEntity, Sendable {
    public static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Mac Battery Status")
    public static let defaultQuery = BatteryStatusQuery()

    public var id: String
    @Property(title: "Percentage") public var percentage: Int
    @Property(title: "Charging State") public var chargingState: String
    @Property(title: "System Watts") public var watts: Double
    @Property(title: "Health Percent") public var healthPercent: Double
    @Property(title: "Cycle Count") public var cycleCount: Int

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(percentage)% · \(chargingState)")
    }

    public init(snapshot: BatterySnapshot) {
        id = "mac"
        percentage = snapshot.percentage
        if snapshot.isCharging {
            chargingState = "Charging"
        } else if snapshot.fullyCharged {
            chargingState = "Charged"
        } else if snapshot.isPluggedIn {
            chargingState = "Plugged In"
        } else {
            chargingState = "On Battery"
        }
        watts = (snapshot.systemLoadWatts * 10).rounded() / 10
        healthPercent = (snapshot.healthPercent * 10).rounded() / 10
        cycleCount = snapshot.cycleCount
    }
}

public struct BatteryStatusQuery: EntityQuery {
    public init() {}
    public func entities(for identifiers: [String]) async throws -> [BatteryStatusEntity] {
        [BatteryStatusEntity(snapshot: SharedSnapshotStore.shared.load().battery)]
    }
}

public struct DeviceBatteryEntity: AppEntity, Sendable {
    public static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Device Battery")
    public static let defaultQuery = DeviceBatteryQuery()

    public var id: String
    @Property(title: "Name") public var name: String
    @Property(title: "Percentage") public var percentage: Int
    @Property(title: "Charging") public var isCharging: Bool

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(percentage < 0 ? "n/a" : "\(percentage)%")")
    }

    public init(device: DeviceBattery) {
        id = device.id
        name = device.name
        percentage = device.percentage
        isCharging = device.isCharging
    }
}

public struct DeviceBatteryQuery: EntityQuery {
    public init() {}
    public func entities(for identifiers: [String]) async throws -> [DeviceBatteryEntity] {
        SharedSnapshotStore.shared.load().devices
            .filter { identifiers.contains($0.id) }
            .map(DeviceBatteryEntity.init)
    }
}

public struct GetBatteryStatusIntent: AppIntent {
    public static let title: LocalizedStringResource = "Get Mac Battery Status"
    public static let description = IntentDescription("Returns the Mac battery percentage, charging state, system wattage, health, and cycle count.")

    public init() {}

    public func perform() async throws -> some IntentResult & ReturnsValue<BatteryStatusEntity> & ProvidesDialog {
        let snap = SharedSnapshotStore.shared.load().battery
        let entity = BatteryStatusEntity(snapshot: snap)
        let dialog = "Mac battery is at \(entity.percentage)%, \(entity.chargingState.lowercased()), drawing \(String(format: "%.1f", entity.watts)) W."
        return .result(value: entity, dialog: IntentDialog(stringLiteral: dialog))
    }
}

public struct GetDeviceBatteriesIntent: AppIntent {
    public static let title: LocalizedStringResource = "Get Device Batteries"
    public static let description = IntentDescription("Returns connected devices and game controllers with their battery percentages.")

    public init() {}

    public func perform() async throws -> some IntentResult & ReturnsValue<[DeviceBatteryEntity]> & ProvidesDialog {
        let devices = SharedSnapshotStore.shared.load().devices.filter { $0.isConnected }
        let entities = devices.map(DeviceBatteryEntity.init)
        let summary = devices.map { "\($0.name) \($0.percentageLabel)" }.joined(separator: ", ")
        return .result(value: entities, dialog: IntentDialog(stringLiteral: summary.isEmpty ? "No devices found." : summary))
    }
}

public struct ChargeBarShortcuts: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: GetBatteryStatusIntent(),
            phrases: ["Get battery status in \(.applicationName)"],
            shortTitle: "Mac Battery Status",
            systemImageName: "battery.75percent"
        )
        AppShortcut(
            intent: GetDeviceBatteriesIntent(),
            phrases: ["Get device batteries in \(.applicationName)"],
            shortTitle: "Device Batteries",
            systemImageName: "airpodspro"
        )
    }
}

public struct ChargeBarFocusFilter: SetFocusFilterIntent {
    public static let title: LocalizedStringResource = "ChargeBar Alerts"
    public static let description = IntentDescription("Silence ChargeBar alerts or hide the screen glow while this Focus is on.")

    @Parameter(title: "Silence Alerts", default: false)
    public var silenceAlerts: Bool

    @Parameter(title: "Suppress Screen Glow", default: false)
    public var suppressGlow: Bool

    public init() {}

    public var displayRepresentation: DisplayRepresentation {
        var parts: [String] = []
        if silenceAlerts { parts.append("Alerts silenced") }
        if suppressGlow { parts.append("Glow hidden") }
        return DisplayRepresentation(title: "\(parts.isEmpty ? "Alerts unchanged" : parts.joined(separator: ", "))")
    }

    public func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(silenceAlerts, forKey: FocusFilterState.silenceAlertsKey)
        UserDefaults.standard.set(suppressGlow, forKey: FocusFilterState.suppressGlowKey)
        return .result()
    }
}
