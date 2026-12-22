import Foundation
import AppKit
import Observation

@MainActor
@Observable
public final class AppCoordinator {
    /// Snapshot published to the popover UI. Only updated while the popover is open,
    /// so background ticks never trigger SwiftUI layout work.
    public var battery: BatterySnapshot = .placeholder
    /// Latest reading used by the menu bar, alerts, and widgets. Not observed by SwiftUI.
    @ObservationIgnored public private(set) var latestBattery: BatterySnapshot = .placeholder
    public var devices: [DeviceBattery] = []
    public var energyApps: [EnergyAppSample] = []
    public var wirediOSStatus: String = "Checking USB iOS tools..."
    public var menuBarTheme: MenuBarTheme {
        didSet {
            UserDefaults.standard.set(menuBarTheme.rawValue, forKey: "chargebar.menuBarTheme.v1")
            onMenuBarNeedsRedraw?()
        }
    }

    public let chargeLimit = ChargeLimitController()
    public let alertEngine = AlertEngine()
    public let alertPresenter = DynamicIslandAlertPresenter()

    public var wattageConfig: MenuBarWattageConfig {
        didSet {
            guard wattageConfig != oldValue else { return }
            wattageConfig.save()
            if wattageConfig.updateIntervalSeconds != oldValue.updateIntervalSeconds
                || wattageConfig.showWattageInMenuBar != oldValue.showWattageInMenuBar {
                scheduleFastTimer()
            }
            onMenuBarNeedsRedraw?()
        }
    }
    public private(set) var launchAtLoginEnabled: Bool = LaunchAtLogin.isEnabled
    public private(set) var launchAtLoginNeedsApproval: Bool = LaunchAtLogin.requiresApproval
    public private(set) var launchAtLoginMessage: String?

    public var appearanceMode: AppAppearanceMode {
        didSet {
            guard appearanceMode != oldValue else { return }
            appearanceMode.save()
            onAppearanceChanged?()
        }
    }

    /// Menu bar device pin: "none", "lowest", or a device id.
    public var menuBarPinnedDevice: String {
        didSet {
            guard menuBarPinnedDevice != oldValue else { return }
            MenuBarDevicePin.save(menuBarPinnedDevice)
            onMenuBarNeedsRedraw?()
        }
    }
    /// Device currently drawn beside the menu bar icon, if any.
    public var pinnedMenuBarDevice: DeviceBattery? {
        MenuBarDevicePin.resolve(pin: menuBarPinnedDevice, devices: devices)
    }
    /// Health history shown in the Battery tab. Loaded only while that tab is visible.
    public var healthHistory: [BatteryHealthRecord] = []
    public let store = StoreManager.shared

    public var onMenuBarNeedsRedraw: (() -> Void)?
    public var onAppearanceChanged: (() -> Void)?

    private let batteryReader = IOKitBatteryReader()
    private let deviceMonitor = DeviceBatteryMonitor()
    private let energyMonitor = EnergyInsightsMonitor()

    private var fastTimer: Timer?
    private var energyTabTimer: Timer?

    /// Set by the app delegate when the dropdown opens or closes.
    public private(set) var popoverVisible = false
    private var visibleTabIsEnergy = false
    public var systemPowerSeries: [Double] = []
    private var visibleTabIsDevices = false
    private var lastTabIsEnergy = false
    private var lastTabIsDevices = false

    private var lastFullSnapshotAt = Date.distantPast
    private var lastEnergySampleAt = Date.distantPast
    private var lastChargeLimitEvalAt = Date.distantPast
    private var lastDevicePollAt = Date.distantPast
    private var lastSnapshotSaveAt = Date.distantPast
    private var lastWidgetReloadAt = Date.distantPast
    private var lastWidgetPercentage: Int?
    private var lastWidgetSignature: String?
    private var deviceScanInFlight = false
    private var lastDeviceScanWasDetailed = false

    private static let idleFullSnapshotInterval: TimeInterval = 120
    private static let visibleFullSnapshotInterval: TimeInterval = 5
    private static let backgroundEnergyInterval: TimeInterval = 300
    private static let visibleEnergyInterval: TimeInterval = 3
    private static let chargeLimitInterval: TimeInterval = 30
    private static let devicePollInterval: TimeInterval = 300
    private static let idleNoWattageInterval: TimeInterval = 60

    public init() {
        if let raw = UserDefaults.standard.string(forKey: "chargebar.menuBarTheme.v1"),
           let saved = MenuBarTheme(rawValue: raw) {
            self.menuBarTheme = saved
        } else {
            self.menuBarTheme = .iPhonePill
        }
        self.wattageConfig = MenuBarWattageConfig.load()
        self.appearanceMode = AppAppearanceMode.load()
        self.menuBarPinnedDevice = MenuBarDevicePin.load()

        alertEngine.onPresentAlert = { [weak self] payload in
            Task { @MainActor in
                self?.alertPresenter.present(payload)
            }
        }
    }

    public func start() {
        refreshFull()
        lastEnergySampleAt = Date()
        lastDevicePollAt = Date()
        refreshDevices(detailed: false)

        // Event-driven IOKit power source notifications handle percentage, charging,
        // and charger plug/unplug transitions immediately without polling.
        batteryReader.startPowerSourceNotifications { [weak self] in
            MainActor.assumeIsolated {
                self?.refreshFull()
            }
        }

        scheduleFastTimer()

        GameControllerMonitor.shared.onChange = { [weak self] in
            self?.refreshDevices(detailed: false)
        }
        GameControllerMonitor.shared.start()
        store.start()
    }

    public func stop() {
        GameControllerMonitor.shared.stop()
        batteryReader.stopPowerSourceNotifications()
        fastTimer?.invalidate()
        energyTabTimer?.invalidate()
        fastTimer = nil
        energyTabTimer = nil
    }

    // MARK: - Timers

    private func scheduleFastTimer() {
        fastTimer?.invalidate()
        let interval = wattageConfig.showWattageInMenuBar
            ? max(0.5, wattageConfig.updateIntervalSeconds)
            : Self.idleNoWattageInterval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.fastTick()
            }
        }
        // Generous tolerance lets macOS coalesce wakeups with system timers.
        timer.tolerance = wattageConfig.showWattageInMenuBar
            ? min(0.25, interval * 0.2)
            : 10.0
        RunLoop.main.add(timer, forMode: .common)
        fastTimer = timer
    }

    /// Single coalesced tick. When the popover is closed and wattage is visible,
    /// ordinary ticks execute only a single 80-byte SMC PSTR read with zero IOKit
    /// dictionary serialization and zero Task allocations.
    private func fastTick() {
        let now = Date()
        let fullInterval = popoverVisible ? Self.visibleFullSnapshotInterval : Self.idleFullSnapshotInterval

        if now.timeIntervalSince(lastFullSnapshotAt) >= fullInterval {
            refreshFull()
        } else if wattageConfig.showWattageInMenuBar, let watts = batteryReader.readSystemPowerWatts() {
            latestBattery.systemLoadWatts = watts
            if popoverVisible {
                var shown = latestBattery
                shown.updatedAt = now
                battery = shown
            }
            onMenuBarNeedsRedraw?()
        }

        if now.timeIntervalSince(lastChargeLimitEvalAt) >= Self.chargeLimitInterval {
            chargeLimit.evaluate(snapshot: latestBattery)
            lastChargeLimitEvalAt = now
        }

        // Coalesced slow housekeeping (no separate maintenance timer).
        if !(popoverVisible && visibleTabIsEnergy)
            && now.timeIntervalSince(lastEnergySampleAt) >= Self.backgroundEnergyInterval {
            sampleEnergy()
        }
        if now.timeIntervalSince(lastDevicePollAt) >= Self.devicePollInterval {
            lastDevicePollAt = now
            if !popoverVisible {
                refreshDevices(detailed: false)
            } else if visibleTabIsDevices && !lastDeviceScanWasDetailed {
                refreshDevices(detailed: true)
            }
        }
    }

    // MARK: - Refreshes

    /// Full IOKit snapshot including health, temperature, adapter, and time remaining.
    public func refreshFull() {
        let snap = batteryReader.readSnapshot()
        lastFullSnapshotAt = Date()
        latestBattery = snap
        if popoverVisible {
            battery = snap
        }
        chargeLimit.evaluate(snapshot: snap)
        lastChargeLimitEvalAt = Date()
        alertEngine.evaluate(battery: snap, devices: devices)
        BatteryHealthHistoryStore.shared.recordIfNeeded(snap)
        onMenuBarNeedsRedraw?()
        publishSnapshot(force: false)
    }

    /// Kept for callers that want an immediate refresh (popover open, Refresh button).
    public func refreshFast() {
        refreshFull()
    }

    private func sampleEnergy() {
        lastEnergySampleAt = Date()
        #if MAS
        SystemPowerHistoryStore.shared.record(watts: latestBattery.systemLoadWatts, percentage: latestBattery.percentage)
        if popoverVisible && visibleTabIsEnergy {
            systemPowerSeries = SystemPowerHistoryStore.shared.series(hours: 24 * 7)
        }
        return
        #else
        // While closed nothing shows per-app samples, so only record history.
        let samples = energyMonitor.sample(
            systemLoadWatts: latestBattery.systemLoadWatts,
            limit: 12,
            buildBreakdown: popoverVisible
        )
        if popoverVisible {
            energyApps = samples
        }
        #endif
    }

    public func refreshDevices() {
        refreshDevices(detailed: true)
    }

    private func refreshDevices(detailed: Bool) {
        guard !deviceScanInFlight else { return }
        deviceScanInFlight = true
        let currentBattery = self.latestBattery
        let controllers = GameControllerMonitor.shared.currentControllers()
        Task {
            let result = await deviceMonitor.scanDevices(macBattery: currentBattery, includeDetailedScans: detailed, controllers: controllers)
            self.deviceScanInFlight = false
            self.lastDeviceScanWasDetailed = detailed
            if result.devices != self.devices {
                self.devices = result.devices
                self.alertEngine.evaluate(battery: self.latestBattery, devices: result.devices)
                self.onMenuBarNeedsRedraw?()
            }
            if detailed {
                self.wirediOSStatus = result.wirediOSStatus
            }
            self.publishSnapshot(force: false)
        }
    }

    /// State the widgets actually draw, excluding live wattage, so 1s wattage
    /// ticks never trigger WidgetKit reloads.
    private var widgetSignature: String {
        let b = latestBattery
        let limit = chargeLimit.config
        var parts = [
            "\(b.percentage)", "\(b.isCharging)", "\(b.isPluggedIn)", "\(b.fullyCharged)",
            "\(b.timeRemainingMinutes ?? -1)", "\(Int(b.healthPercent.rounded()))", "\(b.cycleCount)",
            "\(b.conditionLabel)", "\(Int((b.temperatureC ?? -100).rounded()))",
            "\(limit.enabled)", "\(limit.limitPercent)", "\(limit.topUpTo100Active)"
        ]
        for d in devices {
            parts.append("\(d.id):\(d.percentage):\(d.isCharging):\(d.isConnected):\(d.subLevels?.left ?? -1):\(d.subLevels?.right ?? -1):\(d.subLevels?.chargingCase ?? -1)")
        }
        return parts.joined(separator: "|")
    }

    /// Writes the shared widget snapshot and reloads widgets only when something
    /// a widget displays changed. No periodic rewrites: the widget reads the Mac
    /// battery live from IOKit on each of its own timeline fetches.
    private func publishSnapshot(force: Bool) {
        let now = Date()
        let signature = widgetSignature
        let changed = signature != lastWidgetSignature
        guard force || changed else { return }
        let payload = SharedChargeBarPayload(
            battery: latestBattery,
            devices: devices,
            chargeLimit: chargeLimit.config,
            updatedAt: now
        )
        SharedSnapshotStore.shared.save(payload, reloadWidgets: true)
        lastSnapshotSaveAt = now
        lastWidgetReloadAt = now
        lastWidgetPercentage = latestBattery.percentage
        lastWidgetSignature = signature
    }

    // MARK: - Popover visibility

    public func popoverDidOpen() {
        popoverVisible = true
        battery = latestBattery
        #if MAS
        systemPowerSeries = SystemPowerHistoryStore.shared.series(hours: 24 * 7)
        #else
        energyApps = energyMonitor.sample(systemLoadWatts: latestBattery.systemLoadWatts, limit: 12)
        #endif
        lastEnergySampleAt = Date()
        refreshFull()
        refreshDevices(detailed: true)
        // Restore the sampling mode for whichever tab is showing.
        setVisibleTab(isEnergy: lastTabIsEnergy, isDevices: lastTabIsDevices)
    }

    public func popoverDidClose() {
        popoverVisible = false
        visibleTabIsEnergy = false
        visibleTabIsDevices = false
        // Per-app energy samples are only shown in the popover, so drop them while closed.
        if !energyApps.isEmpty {
            energyApps = []
        }
        energyTabTimer?.invalidate()
        energyTabTimer = nil
        // Energy history is only displayed in the popover. Save it and free it until needed.
        energyMonitor.releaseHistoryWhileIdle()
        if !healthHistory.isEmpty {
            healthHistory = []
        }
        #if MAS
        SystemPowerHistoryStore.shared.persist()
        #endif
    }

    public func setVisibleTab(isEnergy: Bool, isDevices: Bool, isBattery: Bool = false) {
        visibleTabIsEnergy = isEnergy
        visibleTabIsDevices = isDevices
        if isBattery && popoverVisible {
            healthHistory = BatteryHealthHistoryStore.shared.loadRecords()
        } else if !healthHistory.isEmpty && !isBattery {
            healthHistory = []
        }
        lastTabIsEnergy = isEnergy
        lastTabIsDevices = isDevices
        if popoverVisible && isDevices && !lastDeviceScanWasDetailed {
            refreshDevices(detailed: true)
        }
        energyTabTimer?.invalidate()
        energyTabTimer = nil
        guard popoverVisible && isEnergy else { return }
        sampleEnergy()
        let timer = Timer(timeInterval: Self.visibleEnergyInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sampleEnergy()
            }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        energyTabTimer = timer
    }

    // MARK: - Launch at Login

    public func refreshLaunchAtLoginStatus() {
        launchAtLoginEnabled = LaunchAtLogin.isEnabled
        launchAtLoginNeedsApproval = LaunchAtLogin.requiresApproval
        if !launchAtLoginNeedsApproval && launchAtLoginMessage?.contains("approve") == true {
            launchAtLoginMessage = nil
        }
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.setEnabled(enabled)
            launchAtLoginMessage = nil
        } catch {
            launchAtLoginMessage = "Could not update Launch at Login: \(error.localizedDescription)"
        }
        refreshLaunchAtLoginStatus()
        if launchAtLoginNeedsApproval {
            launchAtLoginMessage = "Approve ChargeBar in System Settings, General, Login Items."
        }
    }
}
