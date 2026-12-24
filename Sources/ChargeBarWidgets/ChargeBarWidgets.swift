import WidgetKit
import AppKit
import SwiftUI
import AppIntents

// MARK: - Configuration enums

enum WidgetAppearanceChoice: String, AppEnum {
    case system = "Match System"
    case light = "Light"
    case dark = "Dark"

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Appearance"
    static var caseDisplayRepresentations: [WidgetAppearanceChoice: DisplayRepresentation] = [
        .system: "Match System",
        .light: "Light",
        .dark: "Dark"
    ]

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum AllBatteriesMediumStyle: String, AppEnum {
    case rings = "Rings"
    case bars = "Bars"

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Medium Style"
    static var caseDisplayRepresentations: [AllBatteriesMediumStyle: DisplayRepresentation] = [
        .rings: "Rings",
        .bars: "Bars"
    ]
}

enum ChargeBarDeviceMode: String, AppEnum {
    case autoLowest = "Auto (Lowest First)"
    case pinned = "Pinned Device"

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Device Selection"
    static var caseDisplayRepresentations: [ChargeBarDeviceMode: DisplayRepresentation] = [
        .autoLowest: "Auto (Lowest First)",
        .pinned: "Pinned Device"
    ]
}


// MARK: - Mac Battery medium device slots

/// A choice for one of the two small device rings on the Mac Battery Medium widget.
/// "auto" picks the lowest connected non-Mac device, "none" hides the slot,
/// any other id is a specific device from the shared snapshot.
struct MacBatterySlotEntity: AppEntity, Hashable {
    static let autoID = "auto"
    static let noneID = "none"

    var id: String
    var name: String

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Device"
    static var defaultQuery = MacBatterySlotQuery()

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }

    static let auto = MacBatterySlotEntity(id: autoID, name: "Auto")
    static let none = MacBatterySlotEntity(id: noneID, name: "None")

    var isAuto: Bool { id == Self.autoID }
    var isNone: Bool { id == Self.noneID }
}

struct MacBatterySlotQuery: EntityQuery {
    func entities(for identifiers: [MacBatterySlotEntity.ID]) async throws -> [MacBatterySlotEntity] {
        let known = Self.choices()
        return identifiers.map { id in
            known.first { $0.id == id } ?? MacBatterySlotEntity(id: id, name: id)
        }
    }

    func suggestedEntities() async throws -> [MacBatterySlotEntity] {
        Self.choices()
    }

    func defaultResult() async -> MacBatterySlotEntity? {
        .auto
    }

    /// Auto, None, then every known non-Mac device (connected first).
    static func choices() -> [MacBatterySlotEntity] {
        let devices = SharedSnapshotStore.shared.load().devices.filter { $0.category != .mac }
        let ordered = devices.sorted {
            if $0.isConnected != $1.isConnected { return $0.isConnected }
            if $0.appleOrder != $1.appleOrder { return $0.appleOrder < $1.appleOrder }
            return $0.name < $1.name
        }
        var seen = Set<String>()
        var out: [MacBatterySlotEntity] = [.auto, .none]
        for d in ordered where !seen.contains(d.id) && d.id != MacBatterySlotEntity.autoID && d.id != MacBatterySlotEntity.noneID {
            seen.insert(d.id)
            out.append(MacBatterySlotEntity(id: d.id, name: d.isConnected ? d.name : "\(d.name) (Not Connected)"))
        }
        return out
    }
}

enum MacSlotPick: Equatable {
    case device(DeviceBattery)
    case empty
}

/// A device worth drawing: actively connected, or nearby/idle with a real battery
/// reading (AirPods sitting in their case still report L/R/Case levels).
func hasShowableBattery(_ d: DeviceBattery) -> Bool {
    d.isConnected || d.percentage > 0 || (d.lowestReportedPercentage > 0)
}

/// Connected devices first, then nearby devices with a reading; lowest battery first within each group.
func sortedConnectedFirst(_ devices: [DeviceBattery]) -> [DeviceBattery] {
    let connected = sortedLowestFirst(devices.filter { $0.isConnected })
    let nearby = sortedLowestFirst(devices.filter { !$0.isConnected && hasShowableBattery($0) })
    return connected + nearby
}

/// Resolves Slot 1 and Slot 2. Auto slots take connected non-Mac devices first
/// (lowest battery first), then fill remaining Auto slots from nearby devices that
/// have a real battery reading, skipping anything a pinned slot already shows and
/// never repeating each other. A pinned slot shows its device even when that device
/// is currently reported as not connected, as long as it is in the snapshot.
func resolveMacSlots(_ slot1: MacBatterySlotEntity?, _ slot2: MacBatterySlotEntity?,
                     devices: [DeviceBattery]) -> [MacSlotPick] {
    let choices = [slot1 ?? .auto, slot2 ?? .auto]
    if choices.allSatisfy({ $0.isNone }) { return [] }

    let external = devices.filter { $0.category != .mac }
    let pinnedIDs = Set(choices.filter { !$0.isAuto && !$0.isNone }.map { $0.id })
    var autoPool = sortedConnectedFirst(external).filter { !pinnedIDs.contains($0.id) }

    var picks: [MacSlotPick] = []
    for choice in choices {
        if choice.isNone { continue }
        if choice.isAuto {
            if autoPool.isEmpty {
                picks.append(.empty)
            } else {
                picks.append(.device(autoPool.removeFirst()))
            }
        } else if let dev = external.first(where: { $0.id == choice.id }) {
            picks.append(.device(dev))
        } else {
            picks.append(.empty)
        }
    }
    return picks
}

// MARK: - Intents

struct MacBatteryWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Mac Battery"
    static var description = IntentDescription("Your Mac's battery, charging status, and health.")

    @Parameter(title: "Appearance", default: .system)
    var appearance: WidgetAppearanceChoice

    @Parameter(title: "Slot 1", default: .auto)
    var slot1: MacBatterySlotEntity?

    @Parameter(title: "Slot 2", default: .auto)
    var slot2: MacBatterySlotEntity?
}

struct AllBatteriesWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "All Batteries"
    static var description = IntentDescription("Battery levels for your Mac and connected Apple devices.")

    @Parameter(title: "Medium Style", default: .rings)
    var mediumStyle: AllBatteriesMediumStyle

    @Parameter(title: "Device Mode", default: .autoLowest)
    var deviceMode: ChargeBarDeviceMode

    @Parameter(title: "Pinned Device Name", default: "")
    var pinnedDeviceName: String

    @Parameter(title: "Appearance", default: .system)
    var appearance: WidgetAppearanceChoice
}

// MARK: - Timeline

struct MacBatteryEntry: TimelineEntry {
    let date: Date
    let payload: SharedChargeBarPayload
    let configuration: MacBatteryWidgetIntent
}

struct AllBatteriesEntry: TimelineEntry {
    let date: Date
    let payload: SharedChargeBarPayload
    let configuration: AllBatteriesWidgetIntent
}

private func loadPayload(isPreview: Bool) -> SharedChargeBarPayload {
    isPreview ? .widgetPreview : SharedSnapshotStore.shared.load()
}

private func nextRefresh() -> Date {
    Date().addingTimeInterval(5 * 60)
}

struct MacBatteryProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> MacBatteryEntry {
        MacBatteryEntry(date: Date(), payload: .widgetPreview, configuration: MacBatteryWidgetIntent())
    }

    func snapshot(for configuration: MacBatteryWidgetIntent, in context: Context) async -> MacBatteryEntry {
        MacBatteryEntry(date: Date(), payload: loadPayload(isPreview: context.isPreview), configuration: configuration)
    }

    func timeline(for configuration: MacBatteryWidgetIntent, in context: Context) async -> Timeline<MacBatteryEntry> {
        let entry = MacBatteryEntry(date: Date(), payload: SharedSnapshotStore.shared.load(), configuration: configuration)
        return Timeline(entries: [entry], policy: .after(nextRefresh()))
    }
}

struct AllBatteriesProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> AllBatteriesEntry {
        AllBatteriesEntry(date: Date(), payload: .widgetPreview, configuration: AllBatteriesWidgetIntent())
    }

    func snapshot(for configuration: AllBatteriesWidgetIntent, in context: Context) async -> AllBatteriesEntry {
        AllBatteriesEntry(date: Date(), payload: loadPayload(isPreview: context.isPreview), configuration: configuration)
    }

    func timeline(for configuration: AllBatteriesWidgetIntent, in context: Context) async -> Timeline<AllBatteriesEntry> {
        let entry = AllBatteriesEntry(date: Date(), payload: SharedSnapshotStore.shared.load(), configuration: configuration)
        return Timeline(entries: [entry], policy: .after(nextRefresh()))
    }
}

// MARK: - Preview sample (matches the approved design sheet)

extension SharedChargeBarPayload {
    static let widgetPreview = SharedChargeBarPayload(
        battery: BatterySnapshot(
            percentage: 78,
            isCharging: true,
            isPluggedIn: true,
            fullyCharged: false,
            cycleCount: 142,
            designCycleCount: 1000,
            designCapacityMAh: 6249,
            nominalCapacityMAh: 5999,
            rawMaxCapacityMAh: 5999,
            rawCurrentCapacityMAh: 4800,
            temperatureC: 33,
            voltageMV: 12400,
            amperageMA: 3060,
            systemLoadWatts: 29,
            batteryPowerWatts: 38,
            adapterWatts: 67,
            adapterInputWatts: 67,
            timeRemainingMinutes: 42,
            serviceRecommended: false,
            conditionLabel: "Normal",
            adapterName: "67W USB-C",
            serialNumber: nil,
            updatedAt: Date()
        ),
        devices: [
            DeviceBattery(id: "mac", name: "MacBook Pro", category: .mac, percentage: 78, isCharging: true),
            DeviceBattery(id: "airpods", name: "AirPods Pro", category: .airPods, percentage: 88,
                          subLevels: DeviceSubLevels(left: 92, right: 88, chargingCase: 64)),
            DeviceBattery(id: "iphone", name: "iPhone 16 Pro", category: .iPhone, percentage: 34),
            DeviceBattery(id: "trackpad", name: "Magic Trackpad", category: .trackpad, percentage: 18),
            DeviceBattery(id: "keyboard", name: "Magic Keyboard", category: .keyboard, percentage: 94)
        ],
        chargeLimit: ChargeLimitConfig(enabled: true, limitPercent: 80),
        updatedAt: Date()
    )
}

// MARK: - Palette

enum LevelTone {
    case green, amber, red
}

struct WidgetPalette {
    let scheme: ColorScheme
    let accented: Bool

    private var dark: Bool { scheme == .dark }

    var primary: Color { dark ? Color(hex: 0xF5F5F7) : Color(hex: 0x1D1D1F) }
    var secondary: Color { dark ? Color(hex: 0x98989F) : Color(hex: 0x6E6E73) }
    var tertiary: Color { dark ? Color(hex: 0x6E6E76) : Color(hex: 0x8E8E93) }
    var card: Color { accented ? Color.white.opacity(0.10) : (dark ? Color.white.opacity(0.065) : Color.black.opacity(0.04)) }
    var pill: Color { accented ? Color.white.opacity(0.10) : (dark ? Color.white.opacity(0.09) : Color.black.opacity(0.055)) }
    var badge: Color { accented ? Color.white.opacity(0.10) : (dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055)) }
    var hairline: Color { dark || accented ? Color.white.opacity(0.10) : Color.black.opacity(0.09) }
    var tick: Color { dark ? .white : Color(hex: 0x1D1D1F) }
    var canvas: Color { dark ? Color(hex: 0x232326) : .white }
    var trackOpacity: Double { accented ? 0.24 : (dark ? 0.20 : 0.18) }

    func fill(_ tone: LevelTone) -> Color {
        switch tone {
        case .green: return dark ? Color(hex: 0x30D158) : Color(hex: 0x34C759)
        case .amber: return dark ? Color(hex: 0xFFD60A) : Color(hex: 0xFF9F0A)
        case .red: return dark ? Color(hex: 0xFF453A) : Color(hex: 0xFF3B30)
        }
    }

    func text(_ tone: LevelTone) -> Color {
        switch tone {
        case .green: return dark ? Color(hex: 0x30D158) : Color(hex: 0x248A3D)
        case .amber: return dark ? Color(hex: 0xFFD60A) : Color(hex: 0xB25000)
        case .red: return dark ? Color(hex: 0xFF453A) : Color(hex: 0xFF3B30)
        }
    }

    func track(_ tone: LevelTone) -> Color {
        accented ? Color.white.opacity(trackOpacity) : fill(tone).opacity(trackOpacity)
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = WidgetPalette(scheme: .dark, accented: false)
}

extension EnvironmentValues {
    var widgetPalette: WidgetPalette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

/// Applies the per-widget appearance choice and resolves Clear/Tinted rendering.
struct WidgetSurface<Content: View>: View {
    let appearance: WidgetAppearanceChoice
    @ViewBuilder var content: () -> Content

    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let scheme = appearance.colorScheme ?? systemScheme
        let accented = renderingMode != .fullColor
        let palette = WidgetPalette(scheme: scheme, accented: accented)
        let forced = appearance != .system && !accented
        content()
            .environment(\.widgetPalette, palette)
            .environment(\.colorScheme, scheme)
            .containerBackground(for: .widget) {
                if forced {
                    palette.canvas
                } else {
                    Color.clear
                }
            }
    }
}

// MARK: - Model helpers

func tone(percentage: Int, isCharging: Bool) -> LevelTone {
    if isCharging { return .green }
    if percentage <= 10 { return .red }
    if percentage <= 35 { return .amber }
    return .green
}

extension DeviceBattery {
    var tone: LevelTone { ChargeBarWidgets_tone(self) }

    var hasSubLevels: Bool {
        guard let s = subLevels else { return false }
        return s.left != nil || s.right != nil || s.chargingCase != nil
    }

    /// "trackpad" is missing on some macOS releases, so fall back to a plain rounded rectangle.
    var widgetSymbol: String {
        if category == .trackpad { return Self.trackpadSymbol }
        return category.sfSymbol
    }

    private static let trackpadSymbol: String = {
        NSImage(systemSymbolName: "trackpad", accessibilityDescription: nil) != nil ? "trackpad" : "rectangle"
    }()

    var shortName: String {
        switch category {
        case .mac: return "MacBook"
        case .airPods: return name.localizedCaseInsensitiveContains("max") ? "AirPods Max" : "AirPods"
        case .trackpad: return "Trackpad"
        case .keyboard, .appleWirelessKeyboardA1016, .appleWirelessKeyboardA1255,
             .magicKeyboardLightning, .magicKeyboardNumpad, .magicKeyboardLock,
             .magicKeyboardTouchID, .magicKeyboardTouchIDNumpad:
            return "Keyboard"
        case .logitechMXKeysS: return "MX Keys S"
        case .logitechMXMechanicalMini: return "MX Mech Mini"
        case .keychronK2: return "Keychron K2"
        case .nuphyAir75V3: return "Air75 V3"
        case .logitechMXKeysMini: return "MX Keys Mini"
        case .mouse: return "Mouse"
        case .razerBasilisk: return "Basilisk"
        case .logitechMXMaster4: return "MX Master 4"
        case .logitechMXAnywhere3S: return "MX Anywhere 3S"
        case .logitechPebbleMouse2: return "Pebble M350s"
        case .logitechLift: return "Lift"
        case .keychronM3Mini: return "M3 Mini"
        case .appleMightyMouse: return "Mighty Mouse"
        case .iPhone: return "iPhone"
        case .iPad: return "iPad"
        case .watch: return "Watch"
        case .playstationController: return name.localizedCaseInsensitiveContains("edge") ? "DualSense Edge" : (name.localizedCaseInsensitiveContains("dualshock") ? "DualShock 4" : "DualSense")
        case .xboxController: return name.localizedCaseInsensitiveContains("elite") ? "Xbox Elite" : "Xbox"
        case .eightBitDoPro3: return "8BitDo Pro 3"
        case .eightBitDoPro2: return "8BitDo Pro 2"
        case .eightBitDoSN30Pro: return "SN30 Pro"
        case .gameSirNovaLite: return "Nova Lite"
        case .steelSeriesNimbusPlus: return "Nimbus+"
        case .controller, .gameController: return "Controller"
        default:
            let trimmed = name.replacingOccurrences(of: "Magic ", with: "")
            return trimmed
        }
    }

    var appleOrder: Int {
        switch category {
        case .mac: return 0
        case .airPods, .airPodsCase, .beats: return 1
        case .watch: return 2
        case .iPhone: return 3
        case .iPad: return 4
        case .trackpad, .mouse, .keyboard, .razerBasilisk,
             .logitechMXKeysS, .logitechMXMechanicalMini, .keychronK2,
             .nuphyAir75V3, .logitechMXKeysMini,
             .logitechMXMaster4, .logitechMXAnywhere3S, .logitechPebbleMouse2,
             .logitechLift, .keychronM3Mini,
             .appleWirelessKeyboardA1016, .appleWirelessKeyboardA1255,
             .magicKeyboardLightning, .magicKeyboardNumpad, .magicKeyboardLock,
             .magicKeyboardTouchID, .magicKeyboardTouchIDNumpad, .appleMightyMouse:
            return 5
        case .controller, .playstationController, .xboxController, .gameController,
             .eightBitDoPro3, .eightBitDoPro2, .eightBitDoSN30Pro,
             .gameSirNovaLite, .steelSeriesNimbusPlus:
            return 6
        default: return 7
        }
    }
}

private func ChargeBarWidgets_tone(_ d: DeviceBattery) -> LevelTone {
    tone(percentage: d.lowestReportedPercentage, isCharging: d.isCharging)
}

struct MacState {
    let payload: SharedChargeBarPayload
    var battery: BatterySnapshot { payload.battery }
    var limit: ChargeLimitConfig { payload.chargeLimit }

    var limitShown: Bool { limit.enabled && !limit.topUpTo100Active }

    /// Plugged in, charge limit on, and no longer taking charge at or near the limit.
    var heldAtLimit: Bool {
        limitShown && battery.isPluggedIn && !battery.isCharging && battery.percentage >= limit.limitPercent - 1
    }

    var percentage: Int { battery.percentage }

    var tone: LevelTone {
        if battery.isCharging { return .green }
        return ChargeBarWidgets_pctTone(battery.percentage)
    }

    private static func time(_ minutes: Int?) -> String? {
        guard let m = minutes, m > 0, m < 6000 else { return nil }
        let h = m / 60
        let r = m % 60
        return h > 0 ? "\(h)h \(r)m" : "\(r)m"
    }

    func statusLine(includeTarget: Bool) -> String {
        if heldAtLimit { return "Held at \(limit.limitPercent)%" }
        if battery.isCharging {
            var s = "Charging"
            if let t = Self.time(battery.timeRemainingMinutes) {
                s += " · \(t)"
                if includeTarget && limitShown && battery.percentage < limit.limitPercent {
                    s += " to \(limit.limitPercent)%"
                }
            }
            return s
        }
        if battery.fullyCharged { return "Charged" }
        if battery.isPluggedIn { return "Plugged In" }
        if let t = Self.time(battery.timeRemainingMinutes) { return "On Battery · \(t)" }
        return "On Battery"
    }

    var batteryWattsText: String {
        let w = battery.batteryPowerWatts
        let r = Int(w.rounded())
        if r > 0 { return "+\(r)W" }
        if r < 0 { return "−\(abs(r))W" }
        return "0W"
    }

    var healthText: String { "\(Int(battery.healthPercent.rounded()))%" }

    var tempText: String {
        guard let t = battery.temperatureC else { return "—" }
        return "\(Int(t.rounded()))°C"
    }

    var tempLabel: String {
        guard let t = battery.temperatureC else { return "Unknown" }
        if t >= 38 { return "Hot" }
        if t >= 35 { return "Warm" }
        return "Cool"
    }

    var adapterInWatts: Int {
        if battery.adapterInputWatts > 0.5 { return Int(battery.adapterInputWatts.rounded()) }
        return battery.adapterWatts
    }

    var powerSub: String {
        if battery.isPluggedIn && adapterInWatts > 0 { return "\(adapterInWatts)W in" }
        return battery.isPluggedIn ? "Plugged in" : "On battery"
    }
}

private func ChargeBarWidgets_pctTone(_ pct: Int) -> LevelTone {
    tone(percentage: pct, isCharging: false)
}

func sortedLowestFirst(_ devices: [DeviceBattery]) -> [DeviceBattery] {
    devices.sorted {
        if $0.percentage != $1.percentage { return $0.percentage < $1.percentage }
        if $0.lowestReportedPercentage != $1.lowestReportedPercentage {
            return $0.lowestReportedPercentage < $1.lowestReportedPercentage
        }
        return $0.appleOrder < $1.appleOrder
    }
}

/// Stable regrouping: connected devices first, Mac always first among them.
func connectedFirst(_ devices: [DeviceBattery]) -> [DeviceBattery] {
    devices.filter { $0.category == .mac } + devices.filter { $0.category != .mac && $0.isConnected }
        + devices.filter { $0.category != .mac && !$0.isConnected }
}

func sortedAppleOrder(_ devices: [DeviceBattery]) -> [DeviceBattery] {
    devices.sorted {
        if $0.appleOrder != $1.appleOrder { return $0.appleOrder < $1.appleOrder }
        return $0.name < $1.name
    }
}

func devicesWithMac(_ payload: SharedChargeBarPayload) -> [DeviceBattery] {
    var list = sortedConnectedFirst(payload.devices.filter { $0.category != .mac })
    list.insert(contentsOf: payload.devices.filter { $0.category == .mac }, at: 0)
    if !list.contains(where: { $0.category == .mac }) {
        list.insert(
            DeviceBattery(
                id: "mac-internal",
                name: "MacBook",
                category: .mac,
                percentage: payload.battery.percentage,
                isCharging: payload.battery.isCharging
            ),
            at: 0
        )
    }
    return list
}

// MARK: - Shared components

struct RingGauge: View {
    let pct: Int
    let diameter: CGFloat
    let stroke: CGFloat
    let tone: LevelTone
    let symbol: String
    var charging = false
    var badgeSize: CGFloat = 15
    /// When set to a category with a custom vector glyph (Razer Basilisk), it replaces the SF Symbol.
    var category: DeviceCategory? = nil

    @Environment(\.widgetPalette) private var p

    var body: some View {
        let path = diameter - stroke
        let clamped = CGFloat(max(0, min(100, pct))) / 100
        ZStack {
            Circle()
                .stroke(p.track(tone), lineWidth: stroke)
                .frame(width: path, height: path)
            Circle()
                .trim(from: 0, to: clamped)
                .stroke(p.fill(tone), style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: path, height: path)
                .widgetAccentable()
            Group {
                if let category, category.usesCustomGlyph {
                    DeviceCategoryIcon(category: category, size: diameter * 0.40)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: diameter * 0.40, weight: .regular))
                }
            }
            .foregroundStyle(p.primary)
            .widgetAccentable()
            if charging {
                ChargingBadge(size: badgeSize)
                    .offset(x: path / 2 * 0.7071, y: path / 2 * 0.7071)
            }
        }
        .frame(width: diameter, height: diameter)
    }
}

struct ChargingBadge: View {
    let size: CGFloat
    @Environment(\.widgetPalette) private var p

    var body: some View {
        ZStack {
            Circle()
                .fill(p.accented ? p.canvas : p.canvas)
                .frame(width: size + 3, height: size + 3)
            Circle()
                .fill(p.accented ? Color.white : p.fill(.green))
                .frame(width: size, height: size)
                .widgetAccentable()
            Image(systemName: "bolt.fill")
                .font(.system(size: size * 0.58, weight: .bold))
                .foregroundStyle(p.accented ? Color.black : p.canvas)
        }
    }
}

struct LevelBar: View {
    let pct: Int
    let height: CGFloat
    let tone: LevelTone
    var width: CGFloat? = nil

    @Environment(\.widgetPalette) private var p

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let fill = max(height, w * CGFloat(max(0, min(100, pct))) / 100)
            ZStack(alignment: .leading) {
                Capsule().fill(p.track(tone))
                Capsule().fill(p.fill(tone)).frame(width: fill).widgetAccentable()
            }
        }
        .frame(width: width, height: height)
    }
}

struct LimitPill: View {
    let text: String
    @Environment(\.widgetPalette) private var p

    var body: some View {
        HStack(spacing: 3.5) {
            Image(systemName: "checkmark.shield")
                .font(.system(size: 10.5, weight: .semibold))
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
        }
        .foregroundStyle(p.secondary)
        .padding(.horizontal, 7)
        .frame(height: 20)
        .background(p.pill, in: Capsule())
    }
}

struct DeviceBadge: View {
    let symbol: String
    let size: CGFloat
    let radius: CGFloat
    var category: DeviceCategory? = nil
    @Environment(\.widgetPalette) private var p

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(p.badge)
            .frame(width: size, height: size)
            .overlay(
                Group {
                    if let category, category.usesCustomGlyph {
                        DeviceCategoryIcon(category: category, size: size * 0.5, weight: .medium)
                    } else {
                        Image(systemName: symbol)
                            .font(.system(size: size * 0.5, weight: .medium))
                    }
                }
                .foregroundStyle(p.primary)
                .widgetAccentable()
            )
    }
}

struct Hairline: View {
    @Environment(\.widgetPalette) private var p
    var body: some View {
        Rectangle().fill(p.hairline).frame(height: 0.5)
    }
}

struct AirPodsCapsule: View {
    let label: String
    let value: Int
    @Environment(\.widgetPalette) private var p

    var body: some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(p.secondary)
            Text("\(value)%")
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(p.primary)
        }
        .padding(.horizontal, 6)
        .frame(height: 17)
        .background(p.pill, in: Capsule())
    }
}

func airPodsInlineText(_ s: DeviceSubLevels) -> String {
    var parts: [String] = []
    if let l = s.left { parts.append("L \(l)") }
    if let r = s.right { parts.append("R \(r)") }
    if let c = s.chargingCase { parts.append("C \(c)") }
    return parts.joined(separator: " · ")
}

// MARK: - Mac Battery layouts

struct MacBatteryWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MacBatteryEntry
    var familyOverride: WidgetFamily? = nil

    var body: some View {
        WidgetSurface(appearance: entry.configuration.appearance) {
            switch familyOverride ?? family {
            case .systemSmall: MacSmallView(state: MacState(payload: entry.payload))
            case .systemLarge, .systemExtraLarge: MacLargeView(state: MacState(payload: entry.payload), devices: entry.payload.devices)
            default: MacMediumView(state: MacState(payload: entry.payload),
                                       slots: resolveMacSlots(entry.configuration.slot1, entry.configuration.slot2,
                                                              devices: entry.payload.devices))
            }
        }
    }
}

private func limitPillText(_ s: MacState, short: Bool) -> String {
    if s.heldAtLimit { return "Held at \(s.limit.limitPercent)%" }
    return short ? "\(s.limit.limitPercent)%" : "\(s.limit.limitPercent)% Limit"
}

struct MacSmallView: View {
    let state: MacState
    @Environment(\.widgetPalette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                RingGauge(pct: state.percentage, diameter: 52, stroke: 5.5, tone: state.tone,
                          symbol: "laptopcomputer", charging: state.battery.isCharging, badgeSize: 15)
                Spacer(minLength: 4)
                if state.limitShown {
                    LimitPill(text: limitPillText(state, short: true))
                }
            }
            Spacer(minLength: 4)
            Text("\(state.percentage)%")
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .tracking(-0.6)
                .monospacedDigit()
                .foregroundStyle(p.primary)
                .widgetAccentable()
            Text(state.statusLine(includeTarget: false))
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(p.secondary)
                .lineLimit(1)
                .padding(.top, 1)
            Hairline().padding(.top, 7)
            HStack {
                Text("\(state.healthText) Health")
                    .foregroundStyle(p.secondary)
                Spacer()
                Text(state.batteryWattsText)
                    .foregroundStyle(state.battery.batteryPowerWatts > 0.5 ? p.text(.green) : p.secondary)
                    .widgetAccentable()
            }
            .font(.system(size: 10.5, weight: .semibold))
            .monospacedDigit()
            .padding(.top, 6)
        }
        .padding(.horizontal, 16)
        .padding(.top, 15)
        .padding(.bottom, 12)
    }
}

struct BentoCard: View {
    let label: String
    let value: String
    let sub: String
    let valueTone: LevelTone?
    let subTone: LevelTone?
    @Environment(\.widgetPalette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(p.secondary)
            Spacer(minLength: 0)
            Text(value)
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(valueTone.map { p.text($0) } ?? p.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .widgetAccentable()
            Text(sub)
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(subTone.map { p.text($0) } ?? p.tertiary)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(p.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct MacMediumView: View {
    let state: MacState
    var slots: [MacSlotPick] = []
    @Environment(\.widgetPalette) private var p

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            leftColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    BentoCard(label: "Health", value: state.healthText, sub: state.battery.conditionLabel,
                              valueTone: nil, subTone: state.battery.serviceRecommended ? .amber : .green)
                    BentoCard(label: "Power", value: state.batteryWattsText, sub: state.powerSub,
                              valueTone: state.battery.batteryPowerWatts > 0.5 ? .green : nil, subTone: nil)
                }
                HStack(spacing: 8) {
                    BentoCard(label: "Temp", value: state.tempText, sub: state.tempLabel, valueTone: nil, subTone: nil)
                    BentoCard(label: "Cycles", value: "\(state.battery.cycleCount)",
                              sub: "of \(state.battery.designCycleCount)", valueTone: nil, subTone: nil)
                }
            }
            .frame(width: 160)
        }
        // macOS adds its own horizontal content margins around widget content, so keep
        // the Medium view's own horizontal inset small to leave room for "100%".
        .padding(.horizontal, 2)
        .padding(.vertical, 12)
    }

    private var heroRow: some View {
        HStack(alignment: .center, spacing: 9) {
            RingGauge(pct: state.percentage, diameter: 42, stroke: 4.5, tone: state.tone,
                      symbol: "laptopcomputer", charging: state.battery.isCharging, badgeSize: 12)
            Text("\(state.percentage)%")
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .tracking(-0.4)
                .monospacedDigit()
                .foregroundStyle(p.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(2)
                .widgetAccentable()
        }
    }

    private var statusRow: some View {
        HStack(alignment: .center, spacing: 5) {
            Text(state.statusLine(includeTarget: false))
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(p.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if state.limitShown {
                LimitPill(text: limitPillText(state, short: true))
                    .scaleEffect(0.85, anchor: .leading)
                    .frame(height: 17)
                    .fixedSize()
            }
        }
    }

    @ViewBuilder private var leftColumn: some View {
        if slots.isEmpty {
            // Both slots set to None: center the hero block.
            VStack(alignment: .leading, spacing: 0) {
                heroRow
                statusRow.padding(.top, 8)
            }
            .frame(maxHeight: .infinity, alignment: .center)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                heroRow
                statusRow.padding(.top, 6)
                Spacer(minLength: 6)
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(slots.enumerated()), id: \.offset) { _, pick in
                        CompactSlotRing(pick: pick)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }
}

/// Small Apple-style ring for a Mac Battery Medium slot: ring + symbol, percentage below.
struct CompactSlotRing: View {
    let pick: MacSlotPick
    var diameter: CGFloat = 32
    @Environment(\.widgetPalette) private var p

    var body: some View {
        VStack(spacing: 3) {
            switch pick {
            case .device(let dev):
                RingGauge(pct: dev.percentage, diameter: diameter, stroke: 3.5,
                          tone: tone(percentage: dev.lowestReportedPercentage, isCharging: dev.isCharging),
                          symbol: dev.widgetSymbol, charging: dev.isCharging, badgeSize: 10, category: dev.category)
                    .opacity(dev.isConnected ? 1 : 0.55)
                Text(dev.percentageLabel)
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(p.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .widgetAccentable()
            case .empty:
                ZStack {
                    Circle()
                        .stroke(p.secondary.opacity(p.accented ? 0.6 : 0.45),
                                style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2.5, 3.5]))
                        .frame(width: diameter - 3.5, height: diameter - 3.5)
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(p.tertiary)
                }
                .frame(width: diameter, height: diameter)
                Text("—")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(p.tertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct TelemetryPill: View {
    let label: String
    let value: String
    var valueTone: LevelTone? = nil
    @Environment(\.widgetPalette) private var p

    var body: some View {
        VStack(spacing: 1) {
            Text(label)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(p.secondary)
            Text(value)
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(valueTone.map { p.text($0) } ?? p.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 34)
        .background(p.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct LimitChargeBar: View {
    let pct: Int
    let limit: Int?
    let tone: LevelTone
    @Environment(\.widgetPalette) private var p

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .topLeading) {
                LevelBar(pct: pct, height: 8, tone: tone)
                    .offset(y: 15)
                if let limit {
                    let x = w * CGFloat(limit) / 100
                    Text("\(limit)%")
                        .font(.system(size: 9, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(p.secondary)
                        .fixedSize()
                        .frame(width: 40)
                        .offset(x: min(max(x - 20, 0), w - 40), y: 0)
                    RoundedRectangle(cornerRadius: 0.75)
                        .fill(p.tick)
                        .frame(width: 1.5, height: 14)
                        .offset(x: min(x, w - 1.5) - 0.75, y: 12)
                }
            }
        }
        .frame(height: 26)
    }
}

struct PowerFlowLine: View {
    let state: MacState
    @Environment(\.widgetPalette) private var p

    var body: some View {
        let b = state.battery
        let sys = Int(b.systemLoadWatts.rounded())
        let batt = state.batteryWattsText
        HStack(spacing: 4) {
            if b.isPluggedIn && state.adapterInWatts > 0 {
                Text("\(state.adapterInWatts)W Adapter").foregroundStyle(p.secondary)
                Text("→").foregroundStyle(p.tertiary)
            }
            Text("\(sys)W System").foregroundStyle(p.secondary)
            Text("·").foregroundStyle(p.tertiary)
            Text("\(batt) Battery")
                .foregroundStyle(b.batteryPowerWatts > 0.5 ? p.text(.green) : p.secondary)
                .widgetAccentable()
        }
        .font(.system(size: 11, weight: .medium))
        .monospacedDigit()
        .lineLimit(1)
    }
}

struct MacLargeView: View {
    let state: MacState
    let devices: [DeviceBattery]
    @Environment(\.widgetPalette) private var p

    private var connected: [DeviceBattery] {
        sortedConnectedFirst(devices.filter { $0.category != .mac })
    }

    var body: some View {
        let others = Array(connected.prefix(3))
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                RingGauge(pct: state.percentage, diameter: 56, stroke: 6, tone: state.tone,
                          symbol: "laptopcomputer", charging: state.battery.isCharging, badgeSize: 16)
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(state.percentage)%")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .tracking(-0.6)
                        .monospacedDigit()
                        .foregroundStyle(p.primary)
                        .widgetAccentable()
                    Text(state.statusLine(includeTarget: true))
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(p.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if state.limitShown {
                    LimitPill(text: limitPillText(state, short: false))
                }
            }

            LimitChargeBar(pct: state.percentage, limit: state.limitShown ? state.limit.limitPercent : nil, tone: state.tone)
                .padding(.top, 2)
            PowerFlowLine(state: state)
                .padding(.top, 3)

            HStack(spacing: 6) {
                TelemetryPill(label: "Health", value: state.healthText)
                TelemetryPill(label: "Cycles", value: "\(state.battery.cycleCount)")
                TelemetryPill(label: "Temp", value: state.tempText)
                TelemetryPill(label: "Condition", value: state.battery.conditionLabel,
                              valueTone: state.battery.serviceRecommended ? .amber : .green)
            }
            .padding(.top, 9)

            Hairline().padding(.top, 12)

            HStack {
                Text("Connected Devices")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(p.primary)
                Spacer()
                Text("\(connected.count)")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(p.secondary)
            }
            .padding(.top, 10)

            if others.isEmpty {
                Spacer(minLength: 0)
                Text("No connected devices")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(p.tertiary)
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            } else {
                ForEach(Array(others.enumerated()), id: \.element.id) { index, dev in
                    if index > 0 { Hairline().padding(.leading, 33) }
                    ConnectedDeviceRow(device: dev)
                        .frame(maxHeight: .infinity)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 8)
    }
}

struct ConnectedDeviceRow: View {
    let device: DeviceBattery
    @Environment(\.widgetPalette) private var p

    var body: some View {
        let pct = device.percentage
        let t = tone(percentage: device.lowestReportedPercentage, isCharging: device.isCharging)
        HStack(spacing: 9) {
            DeviceBadge(symbol: device.widgetSymbol, size: 24, radius: 7, category: device.category)
            if device.category == .airPods || device.hasSubLevels, let subs = device.subLevels, device.hasSubLevels {
                VStack(alignment: .leading, spacing: 4) {
                    Text(device.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(p.primary)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        if let l = subs.left { AirPodsCapsule(label: "L", value: l) }
                        if let r = subs.right { AirPodsCapsule(label: "R", value: r) }
                        if let c = subs.chargingCase { AirPodsCapsule(label: "Case", value: c) }
                    }
                }
                Spacer(minLength: 4)
            } else {
                Text(device.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(p.primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                LevelBar(pct: device.lowestReportedPercentage, height: 5, tone: t, width: 64)
            }
            Text("\(pct)%")
                .font(.system(size: 13, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(p.text(t))
                .widgetAccentable()
                .frame(minWidth: 34, alignment: .trailing)
        }
    }
}

// MARK: - All Batteries layouts

struct AllBatteriesWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: AllBatteriesEntry
    var familyOverride: WidgetFamily? = nil

    private var base: [DeviceBattery] {
        let list = devicesWithMac(entry.payload)
        if entry.configuration.deviceMode == .pinned {
            let q = entry.configuration.pinnedDeviceName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty {
                let matched = list.filter { $0.name.localizedCaseInsensitiveContains(q) }
                if !matched.isEmpty { return matched }
            }
        }
        return list
    }

    var body: some View {
        let devices = base
        let pinned = entry.configuration.deviceMode == .pinned && devices.count < devicesWithMac(entry.payload).count
        WidgetSurface(appearance: entry.configuration.appearance) {
            switch familyOverride ?? family {
            case .systemSmall:
                AllSmallRingsView(devices: connectedFirst(sortedAppleOrder(devices)))
            case .systemLarge, .systemExtraLarge:
                AllLargeListView(devices: connectedFirst(sortedLowestFirst(devices)), payload: entry.payload, pinned: pinned)
            default:
                if entry.configuration.mediumStyle == .bars {
                    AllMediumBarsView(devices: connectedFirst(sortedLowestFirst(devices)), payload: entry.payload)
                } else {
                    AllMediumRingsView(devices: connectedFirst(sortedAppleOrder(devices)))
                }
            }
        }
    }
}

struct RingTile: View {
    let device: DeviceBattery
    let diameter: CGFloat
    let stroke: CGFloat
    let badge: CGFloat
    let pctSize: CGFloat
    var label: String? = nil
    @Environment(\.widgetPalette) private var p

    var body: some View {
        let pct = device.percentage
        VStack(spacing: 0) {
            RingGauge(pct: device.percentage, diameter: diameter, stroke: stroke,
                      tone: tone(percentage: device.lowestReportedPercentage, isCharging: device.isCharging),
                      symbol: device.widgetSymbol, charging: device.isCharging, badgeSize: badge, category: device.category)
            Text("\(pct)%")
                .font(.system(size: pctSize, weight: pctSize > 12 ? .bold : .semibold))
                .monospacedDigit()
                .foregroundStyle(p.primary)
                .widgetAccentable()
                .padding(.top, label == nil ? 3 : 6)
            if let label {
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(p.secondary)
                    .lineLimit(1)
                    .padding(.top, 2)
            }
        }
    }
}

struct AllSmallRingsView: View {
    let devices: [DeviceBattery]

    var body: some View {
        let shown = Array(devices.prefix(4))
        let columns = shown.count == 1 ? 1 : 2
        let rows = stride(from: 0, to: shown.count, by: columns).map { Array(shown[$0..<min($0 + columns, shown.count)]) }
        VStack(spacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 0) {
                    ForEach(row) { dev in
                        RingTile(device: dev, diameter: shown.count == 1 ? 72 : 48, stroke: shown.count == 1 ? 6.5 : 5,
                                 badge: 14, pctSize: shown.count == 1 ? 15 : 11,
                                 label: shown.count == 1 ? dev.shortName : nil)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

struct AllMediumRingsView: View {
    let devices: [DeviceBattery]

    var body: some View {
        let shown = Array(devices.prefix(4))
        HStack(spacing: 0) {
            ForEach(shown) { dev in
                RingTile(device: dev, diameter: 66, stroke: 6.5, badge: 17, pctSize: 15, label: dev.shortName)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

struct AllMediumBarsView: View {
    let devices: [DeviceBattery]
    let payload: SharedChargeBarPayload
    @Environment(\.widgetPalette) private var p

    var body: some View {
        let shown = Array(devices.prefix(4))
        VStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, dev in
                if index > 0 { Hairline().padding(.leading, 30) }
                row(dev).frame(maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func row(_ dev: DeviceBattery) -> some View {
        let low = dev.lowestReportedPercentage
        let t = tone(percentage: low, isCharging: dev.isCharging)
        let subs = dev.hasSubLevels ? dev.subLevels : nil
        return HStack(spacing: 8) {
            DeviceBadge(symbol: dev.widgetSymbol, size: 22, radius: 6.5, category: dev.category)
            HStack(spacing: 3) {
                Text(dev.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(p.primary)
                    .lineLimit(1)
                if dev.isCharging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(p.text(.green))
                        .widgetAccentable()
                }
            }
            Spacer(minLength: 4)
            if let subs {
                Text(airPodsInlineText(subs))
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(p.secondary)
                    .lineLimit(1)
                    .padding(.trailing, 2)
            }
            LevelBar(pct: low, height: 6, tone: t, width: subs == nil ? 110 : 44)
            Text(dev.percentageLabel)
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(p.text(t))
                .widgetAccentable()
                .frame(width: 38, alignment: .trailing)
        }
    }
}

struct AirPodsSubCards: View {
    let subs: DeviceSubLevels
    @Environment(\.widgetPalette) private var p

    var body: some View {
        HStack(spacing: 6) {
            if let l = subs.left { card(label: "Left", value: l, caseIcon: false) }
            if let r = subs.right { card(label: "Right", value: r, caseIcon: false) }
            if let c = subs.chargingCase { card(label: "Case", value: c, caseIcon: true) }
        }
        .padding(.leading, 36)
    }

    private func card(label: String, value: Int, caseIcon: Bool) -> some View {
        let t = tone(percentage: value, isCharging: false)
        return VStack(spacing: 6) {
            HStack(spacing: 3) {
                if caseIcon {
                    Image(systemName: "airpodspro.chargingcase.wireless")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(p.secondary)
                }
                Text(label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(p.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .layoutPriority(1)
                Spacer(minLength: 2)
                Text("\(value)%")
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(p.primary)
                    .widgetAccentable()
            }
            LevelBar(pct: value, height: 3.5, tone: t)
        }
        .padding(.horizontal, 8)
        .frame(height: 51)
        .frame(maxWidth: .infinity)
        .background(p.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct AllLargeListView: View {
    let devices: [DeviceBattery]
    let payload: SharedChargeBarPayload
    let pinned: Bool
    @Environment(\.widgetPalette) private var p

    var body: some View {
        // Up to 5 rows; an AirPods sub-card block takes the space of roughly one extra row.
        let shown = Array(devices.prefix(5))
        let rows = shown
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Batteries")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(p.primary)
                Spacer()
                Text(pinned ? "Pinned" : "Lowest First")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(p.secondary)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(p.pill, in: Capsule())
            }
            .padding(.bottom, 4)

            ForEach(Array(rows.enumerated()), id: \.element.id) { index, dev in
                if index > 0 { Hairline().padding(.leading, 36) }
                VStack(spacing: 0) {
                    listRow(dev).frame(maxHeight: .infinity)
                    if dev.hasSubLevels, let subs = dev.subLevels {
                        AirPodsSubCards(subs: subs).padding(.bottom, 8)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private func statusText(_ dev: DeviceBattery) -> (String, Bool) {
        let low = dev.lowestReportedPercentage
        if dev.category == .mac {
            let s = MacState(payload: payload)
            if dev.isCharging {
                let text = "Charging · \(s.batteryWattsText)"
                if s.limitShown { return ("Charging", true) }
                return (text, true)
            }
            if s.heldAtLimit { return ("Held at \(s.limit.limitPercent)%", false) }
            if low <= 35 { return ("Low Battery", false) }
            return (dev.isConnected ? (payload.battery.isPluggedIn ? "Plugged In" : "On Battery") : "Connected", false)
        }
        if dev.isCharging { return ("Charging", true) }
        if low <= 35 { return ("Low Battery", false) }
        if dev.hasSubLevels { return ("Left · Right · Case", false) }
        return ("Connected", false)
    }

    private func listRow(_ dev: DeviceBattery) -> some View {
        let low = dev.lowestReportedPercentage
        let t = tone(percentage: low, isCharging: dev.isCharging)
        let status = statusText(dev)
        let macLimit = dev.category == .mac && payload.chargeLimit.enabled && !payload.chargeLimit.topUpTo100Active
        return HStack(spacing: 10) {
            DeviceBadge(symbol: dev.widgetSymbol, size: 26, radius: 7.5, category: dev.category)
            VStack(alignment: .leading, spacing: 2) {
                Text(dev.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(p.primary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if status.1 {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(p.text(.green))
                            .widgetAccentable()
                    }
                    Text(status.0)
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(low <= 35 && !dev.isCharging && dev.category != .mac ? p.text(.amber) : p.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .layoutPriority(1)
                    if macLimit {
                        Text("\(payload.chargeLimit.limitPercent)% Limit")
                            .font(.system(size: 9.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(p.secondary)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 5)
                            .frame(height: 15)
                            .background(p.pill, in: Capsule())
                    }
                }
            }
            Spacer(minLength: 4)
            LevelBar(pct: low, height: 6, tone: t, width: 84)
            Text(dev.percentageLabel)
                .font(.system(size: 14, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(p.text(t))
                .widgetAccentable()
                .frame(width: 40, alignment: .trailing)
        }
    }
}

// MARK: - Widgets

struct ChargeBarMacBatteryWidget: Widget {
    let kind = "ChargeBarMacBatteryWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: MacBatteryWidgetIntent.self, provider: MacBatteryProvider()) { entry in
            MacBatteryWidgetView(entry: entry)
        }
        .configurationDisplayName("Mac Battery")
        .description("Your Mac's battery, charging status, charge limit, and health.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct ChargeBarAllBatteriesWidget: Widget {
    // Keeps the original kind so widgets already placed on the desktop update in place.
    let kind = "ChargeBarBatteryWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: AllBatteriesWidgetIntent.self, provider: AllBatteriesProvider()) { entry in
            AllBatteriesWidgetView(entry: entry)
        }
        .configurationDisplayName("All Batteries")
        .description("Battery levels for your Mac and connected Apple devices, as rings or bars.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

#if !WIDGET_PREVIEW
@main
#endif
struct ChargeBarWidgetsBundle: WidgetBundle {
    var body: some Widget {
        ChargeBarMacBatteryWidget()
        ChargeBarAllBatteriesWidget()
    }
}
