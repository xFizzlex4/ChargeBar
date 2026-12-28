import Foundation
import AppKit
import Observation
import WidgetKit

/// Isolated fast-ticking wattage state so 1s power-draw updates only redraw
/// tiny wattage text leaves and never trigger SwiftUI diffs across Settings,
/// Alerts, Care, Devices, or the full popover tree.
@MainActor
@Observable
public final class LiveWattageState {
    public var systemLoadWatts: Double = 0
    public var batteryPowerWatts: Double = 0

    public func update(systemLoad: Double, batteryPower: Double) {
        if abs(systemLoad - systemLoadWatts) >= 0.05 {
            systemLoadWatts = systemLoad
        }
        if abs(batteryPower - batteryPowerWatts) >= 0.05 {
            batteryPowerWatts = batteryPower
        }
    }
}

@MainActor
@Observable
public final class AppCoordinator {
    /// Snapshot published to the Battery tab and popover header. Updated only
    /// on full snapshots (10s when Battery tab is visible) or IOKit events —
    /// never on 1s wattage ticks.
    public var battery: BatterySnapshot = .placeholder
    /// Isolated fast-ticking wattage readout for the header pill and Energy tab.
    public let liveWattage = LiveWattageState()
    /// Latest reading used by the menu bar, alerts, and widgets. Not observed by SwiftUI.
    @ObservationIgnored public private(set) var latestBattery: BatterySnapshot = .placeholder
    public var devices: [DeviceBattery] = []
    public var energyApps: [EnergyAppSample] = []
    #if !MAS
    /// Owns paused apps so they are always resumed, including when ChargeBar quits.
    public let processController = AppProcessController()
    #endif
    /// Screenshot renderer only: expands one app row to show its helper processes.
    public var energyPreviewExpandedBundle: String?
    public var wirediOSStatus: String = "Checking iPhone and iPad connection..."
    public var menuBarTheme: MenuBarTheme {
        didSet {
            guard menuBarTheme != oldValue else { return }
            let theme = menuBarTheme
            SettingsStore.shared.update { $0.menuBarTheme = theme }
            onMenuBarNeedsRedraw?()
        }
    }

    public let chargeLimit = ChargeLimitController()
    public let energyMode = EnergyModeController()
    public let alertEngine = AlertEngine()
    public let alertPresenter = DynamicIslandAlertPresenter()

    public var wattageConfig: MenuBarWattageConfig {
        didSet {
            guard wattageConfig != oldValue else { return }
            let cfg = wattageConfig
            SettingsStore.shared.update { $0.wattageConfig = cfg }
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
            let mode = appearanceMode
            SettingsStore.shared.update { $0.appearanceMode = mode }
            onAppearanceChanged?()
        }
    }

    /// Menu bar device pin: "none", "lowest", or a device id.
    public var menuBarPinnedDevice: String {
        didSet {
            guard menuBarPinnedDevice != oldValue else { return }
            let pin = menuBarPinnedDevice
            SettingsStore.shared.update { $0.menuBarPinnedDevice = pin }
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

    private var devicePollTimer: Timer?
    private var energyTabTimer: Timer?

    /// Set by the app delegate when the dropdown opens or closes.
    public private(set) var popoverVisible = false
    private var visibleTabIsEnergy = false
    public var systemPowerSeries: [Double] = []
    private var visibleTabIsDevices = false
    private var visibleTabIsBattery = true
    private var lastTabIsEnergy = false
    private var lastTabIsDevices = false
    private var lastTabIsBattery = true

    private var lastFullSnapshotAt = Date.distantPast
    private var lastEnergySampleAt = Date.distantPast
    private var lastChargeLimitEvalAt = Date.distantPast
    private var lastDevicePollAt = Date.distantPast
    private var lastWidgetSignature: String?
    /// Wattage last written to the widget snapshot, for the 3 W change threshold.
    private var lastWidgetSystemWatts: Double?
    private var lastWidgetAdapterWatts: Double?
    private var lastWidgetBatteryWatts: Double?
    private var widgetReloadTask: Task<Void, Never>?
    private var wattageReloadTask: Task<Void, Never>?
    private var lastWidgetReloadAt = Date.distantPast
    private var deviceScanInFlight = false
    private var lastDeviceScanWasDetailed = false

    private static let idleFullSnapshotInterval: TimeInterval = 120
    private static let visibleFullSnapshotInterval: TimeInterval = 10
    private static let backgroundEnergyInterval: TimeInterval = 300
    private static let visibleEnergyInterval: TimeInterval = 5
    private static let chargeLimitInterval: TimeInterval = 30
    /// Background accessory scan (pmset + in-process HID reads, no system_profiler).
    /// Runs on its own coalesced timer so widgets see connect/disconnect and
    /// accessory battery changes within about a minute.
    private static let devicePollInterval: TimeInterval = 60
    /// Widget reloads are coalesced over this window so bursts of changes cost one reload.
    private static let widgetReloadDebounce: Duration = .milliseconds(1500)
    private static let widgetWattageDelta: Double = 3
    /// System load swings several watts within seconds, so wattage-only widget
    /// reloads are spaced at least this far apart. Real state changes are not delayed.
    private static let widgetWattageReloadSpacing: TimeInterval = 60
    private static let idleNoWattageInterval: TimeInterval = 60

    public init() {
        let saved = SettingsStore.shared.load()
        self.menuBarTheme = saved.menuBarTheme
        self.wattageConfig = saved.wattageConfig
        self.appearanceMode = saved.appearanceMode
        self.menuBarPinnedDevice = saved.menuBarPinnedDevice

        alertEngine.onPresentAlert = { [weak self] payload in
            Task { @MainActor in
                self?.alertPresenter.present(payload)
            }
        }
        chargeLimit.onChargeLimitReached = { [weak self] limit, pct in
            Task { @MainActor in
                self?.alertEngine.notifyChargeLimitReached(limit: limit, percentage: pct)
            }
        }
        chargeLimit.onConfigChanged = { [weak self] in
            MainActor.assumeIsolated {
                self?.reapplyChargeLimit()
            }
        }
    }

    /// Immediately re-evaluates charge care after any charge limit setting
    /// change (Top Up to 100%, enable toggle, limit slider, auto-discharge,
    /// MagSafe LED), then refreshes the menu bar icon and widget snapshot.
    public func reapplyChargeLimit() {
        guard chargeLimit.hasBatteryReading else { return }
        chargeLimit.evaluate(snapshot: latestBattery)
        lastChargeLimitEvalAt = Date()
        onMenuBarNeedsRedraw?()
        publishSnapshot(force: false)
    }

    /// Shared entry point for the Battery tab, Care tab, and right-click menu.
    public func toggleTopUpTo100() {
        chargeLimit.toggleTopUpTo100()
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
                self?.energyMode.refresh()
            }
        }
        energyMode.start()

        scheduleFastTimer()
        scheduleDevicePollTimer()

        GameControllerMonitor.shared.onChange = { [weak self] in
            self?.refreshDevices(detailed: false)
        }
        GameControllerMonitor.shared.start()
        store.start()
    }

    public func stop() {
        chargeLimit.restoreDefaultsOnQuit()
        energyMonitor.flushHistoryOnQuit()
        #if !MAS
        processController.resumeAllPausedProcesses()
        #endif
        GameControllerMonitor.shared.stop()
        batteryReader.stopPowerSourceNotifications()
        energyMode.stop()
        fastTimer?.invalidate()
        devicePollTimer?.invalidate()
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
            ? min(0.35, interval * 0.25)
            : 10.0
        RunLoop.main.add(timer, forMode: .common)
        fastTimer = timer
    }

    private func scheduleDevicePollTimer() {
        let timer = Timer(timeInterval: Self.devicePollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.lastDevicePollAt = Date()
                if !(self.popoverVisible && self.lastTabIsDevices) {
                    self.refreshDevices(detailed: false)
                }
            }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        devicePollTimer = timer
    }

    /// Single coalesced tick. Ordinary ticks execute only a single 80-byte SMC
    /// PSTR read with zero IOKit dictionary serialization and zero SwiftUI
    /// updates outside the isolated LiveWattageState leaf.
    private func fastTick() {
        let now = Date()
        let fullInterval = (popoverVisible && visibleTabIsBattery)
            ? Self.visibleFullSnapshotInterval
            : Self.idleFullSnapshotInterval

        if now.timeIntervalSince(lastFullSnapshotAt) >= fullInterval {
            refreshFull()
        } else if let watts = batteryReader.readSystemPowerWatts() {
            latestBattery.systemLoadWatts = watts
            publishSnapshot(force: false)
            if wattageConfig.showWattageInMenuBar {
                if popoverVisible && (visibleTabIsBattery || visibleTabIsEnergy) {
                    liveWattage.update(systemLoad: watts, batteryPower: latestBattery.batteryPowerWatts)
                }
                onMenuBarNeedsRedraw?()
            }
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
            liveWattage.update(systemLoad: snap.systemLoadWatts, batteryPower: snap.batteryPowerWatts)
            if visibleTabIsBattery || headerSnapshotChanged(from: battery, to: snap) {
                battery = snap
            }
        }
        chargeLimit.evaluate(snapshot: snap)
        lastChargeLimitEvalAt = Date()
        alertEngine.evaluate(battery: snap, devices: devices)
        BatteryHealthHistoryStore.shared.recordIfNeeded(snap)
        onMenuBarNeedsRedraw?()
        publishSnapshot(force: false)
    }

    private func headerSnapshotChanged(from old: BatterySnapshot, to new: BatterySnapshot) -> Bool {
        old.percentage != new.percentage
            || old.isCharging != new.isCharging
            || old.isPluggedIn != new.isPluggedIn
            || old.fullyCharged != new.fullyCharged
            || old.adapterName != new.adapterName
            || old.timeRemainingMinutes != new.timeRemainingMinutes
    }

    /// Kept for callers that want an immediate refresh (Refresh button).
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
            battery: latestBattery,
            limit: 12,
            buildBreakdown: popoverVisible && visibleTabIsEnergy
        )
        if popoverVisible && visibleTabIsEnergy {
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

    /// Widgets show whole-watt power flow, so reload only when system or adapter
    /// input wattage moved by at least 3 W since the last published snapshot.
    private var widgetWattageChanged: Bool {
        let b = latestBattery
        if let last = lastWidgetSystemWatts, abs(b.systemLoadWatts - last) < Self.widgetWattageDelta,
           let lastIn = lastWidgetAdapterWatts, abs(b.adapterInputWatts - lastIn) < Self.widgetWattageDelta,
           let lastBatt = lastWidgetBatteryWatts, abs(b.batteryPowerWatts - lastBatt) < Self.widgetWattageDelta {
            return false
        }
        return lastWidgetSystemWatts != nil
    }

    /// Writes the shared widget snapshot and schedules a widget reload only when
    /// something a widget displays changed. Reloads are coalesced for 1.5 s.
    private func publishSnapshot(force: Bool) {
        let now = Date()
        let signature = widgetSignature
        let signatureChanged = signature != lastWidgetSignature
        let wattageChanged = widgetWattageChanged
        guard force || signatureChanged || wattageChanged else { return }
        let payload = SharedChargeBarPayload(
            battery: latestBattery,
            devices: devices,
            chargeLimit: chargeLimit.config,
            updatedAt: now
        )
        SharedSnapshotStore.shared.save(payload, reloadWidgets: false)
        lastWidgetSignature = signature
        lastWidgetSystemWatts = latestBattery.systemLoadWatts
        lastWidgetAdapterWatts = latestBattery.adapterInputWatts
        lastWidgetBatteryWatts = latestBattery.batteryPowerWatts
        if force || signatureChanged {
            scheduleWidgetReload(immediately: force)
        } else {
            scheduleWattageWidgetReload()
        }
    }

    /// Wattage-only change: reload now if the last reload was over 60 s ago,
    /// otherwise once when that spacing has elapsed, using the newest snapshot.
    private func scheduleWattageWidgetReload() {
        guard wattageReloadTask == nil, widgetReloadTask == nil else { return }
        let wait = Self.widgetWattageReloadSpacing - Date().timeIntervalSince(lastWidgetReloadAt)
        if wait <= 0 {
            lastWidgetReloadAt = Date()
            WidgetCenter.shared.reloadAllTimelines()
            return
        }
        wattageReloadTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            self.wattageReloadTask = nil
            self.lastWidgetReloadAt = Date()
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func scheduleWidgetReload(immediately: Bool) {
        widgetReloadTask?.cancel()
        wattageReloadTask?.cancel()
        wattageReloadTask = nil
        if immediately {
            widgetReloadTask = nil
            lastWidgetReloadAt = Date()
            WidgetCenter.shared.reloadAllTimelines()
            return
        }
        widgetReloadTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.widgetReloadDebounce)
            guard !Task.isCancelled, let self else { return }
            self.widgetReloadTask = nil
            self.lastWidgetReloadAt = Date()
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    // MARK: - Popover visibility

    public func popoverDidOpen() {
        popoverVisible = true
        // User-initiated: refresh accessories and push the latest state to widgets now.
        lastDevicePollAt = Date()
        refreshDevices(detailed: false)
        energyMode.refresh()
        battery = latestBattery
        liveWattage.update(systemLoad: latestBattery.systemLoadWatts, batteryPower: latestBattery.batteryPowerWatts)
        refreshFull()
        publishSnapshot(force: true)
        // Only run Energy / detailed Device scans for whichever tab is actually visible.
        setVisibleTab(isEnergy: lastTabIsEnergy, isDevices: lastTabIsDevices, isBattery: lastTabIsBattery)
    }

    public func popoverDidClose() {
        popoverVisible = false
        visibleTabIsEnergy = false
        visibleTabIsDevices = false
        visibleTabIsBattery = false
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
        visibleTabIsBattery = isBattery
        if isBattery && popoverVisible {
            battery = latestBattery
            liveWattage.update(systemLoad: latestBattery.systemLoadWatts, batteryPower: latestBattery.batteryPowerWatts)
            if healthHistory.isEmpty {
                healthHistory = BatteryHealthHistoryStore.shared.loadRecords()
            }
        } else if !healthHistory.isEmpty && !isBattery {
            healthHistory = []
        }
        lastTabIsEnergy = isEnergy
        lastTabIsDevices = isDevices
        lastTabIsBattery = isBattery
        if popoverVisible && isDevices && (!lastDeviceScanWasDetailed || Date().timeIntervalSince(lastDevicePollAt) > 30) {
            lastDevicePollAt = Date()
            refreshDevices(detailed: true)
        }
        energyTabTimer?.invalidate()
        energyTabTimer = nil
        guard popoverVisible && isEnergy else { return }
        liveWattage.update(systemLoad: latestBattery.systemLoadWatts, batteryPower: latestBattery.batteryPowerWatts)
        sampleEnergy()
        let timer = Timer(timeInterval: Self.visibleEnergyInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sampleEnergy()
            }
        }
        timer.tolerance = 1.0
        RunLoop.main.add(timer, forMode: .common)
        energyTabTimer = timer
    }

    // MARK: - Launch at Login

    public func refreshLaunchAtLoginStatus() {
        let enabled = LaunchAtLogin.isEnabled
        let needsApproval = LaunchAtLogin.requiresApproval
        if launchAtLoginEnabled != enabled {
            launchAtLoginEnabled = enabled
        }
        if launchAtLoginNeedsApproval != needsApproval {
            launchAtLoginNeedsApproval = needsApproval
        }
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
