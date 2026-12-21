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
            if wattageConfig.updateIntervalSeconds != oldValue.updateIntervalSeconds {
                scheduleFastTimer()
            }
            onMenuBarNeedsRedraw?()
        }
    }
    public private(set) var launchAtLoginEnabled: Bool = LaunchAtLogin.isEnabled
    public private(set) var launchAtLoginNeedsApproval: Bool = LaunchAtLogin.requiresApproval
    public private(set) var launchAtLoginMessage: String?

    public var onMenuBarNeedsRedraw: (() -> Void)?

    private let batteryReader = IOKitBatteryReader()
    private let deviceMonitor = DeviceBatteryMonitor()
    private let energyMonitor = EnergyInsightsMonitor()

    private var fastTimer: Timer?
    private var maintenanceTimer: Timer?
    private var energyTabTimer: Timer?

    /// Set by the app delegate when the dropdown opens or closes.
    public private(set) var popoverVisible = false
    private var visibleTabIsEnergy = false
    private var visibleTabIsDevices = false
    private var lastTabIsEnergy = false
    private var lastTabIsDevices = false

    private var lastFullSnapshotAt = Date.distantPast
    private var lastEnergySampleAt = Date.distantPast
    private var lastChargeLimitEvalAt = Date.distantPast
    private var lastSnapshotSaveAt = Date.distantPast
    private var lastWidgetReloadAt = Date.distantPast
    private var lastWidgetPercentage: Int?
    private var deviceScanInFlight = false
    private var lastDeviceScanWasDetailed = false

    private static let fullSnapshotInterval: TimeInterval = 30
    private static let backgroundEnergyInterval: TimeInterval = 20
    private static let visibleEnergyInterval: TimeInterval = 3
    private static let chargeLimitInterval: TimeInterval = 15
    private static let widgetReloadInterval: TimeInterval = 300
    private static let devicePollInterval: TimeInterval = 60

    public init() {
        if let raw = UserDefaults.standard.string(forKey: "chargebar.menuBarTheme.v1"),
           let saved = MenuBarTheme(rawValue: raw) {
            self.menuBarTheme = saved
        } else {
            self.menuBarTheme = .iPhonePill
        }
        self.wattageConfig = MenuBarWattageConfig.load()

        alertEngine.onPresentAlert = { [weak self] payload in
            Task { @MainActor in
                self?.alertPresenter.present(payload)
            }
        }
    }

    public func start() {
        refreshFull()
        refreshDevices(detailed: false)
        scheduleFastTimer()

        // Slow housekeeping: device poll cadence, full snapshot refresh, background energy sampling.
        let maintenance = Timer(timeInterval: Self.devicePollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.maintenanceTick()
            }
        }
        maintenance.tolerance = 10
        RunLoop.main.add(maintenance, forMode: .common)
        maintenanceTimer = maintenance
    }

    public func stop() {
        fastTimer?.invalidate()
        maintenanceTimer?.invalidate()
        energyTabTimer?.invalidate()
        fastTimer = nil
        maintenanceTimer = nil
        energyTabTimer = nil
    }

    // MARK: - Timers

    private func scheduleFastTimer() {
        fastTimer?.invalidate()
        let interval = max(0.5, wattageConfig.updateIntervalSeconds)
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.fastTick()
            }
        }
        // Small tolerance lets macOS coalesce wakeups with other timers.
        timer.tolerance = min(0.25, interval * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        fastTimer = timer
    }

    /// Fast path: live wattage and battery percentage only, fully in process.
    private func fastTick() {
        let now = Date()
        if now.timeIntervalSince(lastFullSnapshotAt) >= Self.fullSnapshotInterval {
            refreshFull()
            return
        }
        guard let live = batteryReader.readLivePower() else { return }

        var snap = latestBattery
        snap.percentage = live.percentage
        snap.isCharging = live.isCharging
        snap.isPluggedIn = live.isPluggedIn
        snap.fullyCharged = live.fullyCharged
        snap.systemLoadWatts = live.systemLoadWatts
        snap.batteryPowerWatts = live.batteryPowerWatts

        let stateChanged = snap.percentage != latestBattery.percentage
            || snap.isCharging != latestBattery.isCharging
            || snap.isPluggedIn != latestBattery.isPluggedIn
            || snap.fullyCharged != latestBattery.fullyCharged

        latestBattery = snap
        if popoverVisible {
            // The popover shows live numbers, so publish every tick while it is open.
            var shown = snap
            shown.updatedAt = now
            battery = shown
        }

        if stateChanged {
            chargeLimit.evaluate(snapshot: snap)
            lastChargeLimitEvalAt = now
            alertEngine.evaluate(battery: snap, devices: devices)
            publishSnapshot(force: true)
        } else if now.timeIntervalSince(lastChargeLimitEvalAt) >= Self.chargeLimitInterval {
            chargeLimit.evaluate(snapshot: snap)
            lastChargeLimitEvalAt = now
        }

        onMenuBarNeedsRedraw?()

    }

    private func maintenanceTick() {
        let now = Date()
        if now.timeIntervalSince(lastFullSnapshotAt) >= Self.fullSnapshotInterval {
            refreshFull()
        }
        if !(popoverVisible && visibleTabIsEnergy)
            && now.timeIntervalSince(lastEnergySampleAt) >= Self.backgroundEnergyInterval {
            sampleEnergy()
        }
        // Background device poll: lightweight pmset + IOHID only, never system_profiler.
        if !popoverVisible {
            refreshDevices(detailed: false)
        } else if visibleTabIsDevices && !lastDeviceScanWasDetailed {
            refreshDevices(detailed: true)
        }
        publishSnapshot(force: false)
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
        onMenuBarNeedsRedraw?()
        publishSnapshot(force: false)
    }

    /// Kept for callers that want an immediate refresh (popover open, Refresh button).
    public func refreshFast() {
        refreshFull()
    }

    private func sampleEnergy() {
        lastEnergySampleAt = Date()
        let samples = energyMonitor.sample(systemLoadWatts: latestBattery.systemLoadWatts, limit: 12)
        if popoverVisible {
            energyApps = samples
        }
    }

    public func refreshDevices() {
        refreshDevices(detailed: true)
    }

    private func refreshDevices(detailed: Bool) {
        guard !deviceScanInFlight else { return }
        deviceScanInFlight = true
        let currentBattery = self.latestBattery
        Task {
            let result = await deviceMonitor.scanDevices(macBattery: currentBattery, includeDetailedScans: detailed)
            self.deviceScanInFlight = false
            self.lastDeviceScanWasDetailed = detailed
            if result.devices != self.devices {
                self.devices = result.devices
                self.alertEngine.evaluate(battery: self.latestBattery, devices: result.devices)
            }
            if detailed {
                self.wirediOSStatus = result.wirediOSStatus
            }
            self.publishSnapshot(force: false)
        }
    }

    /// Writes the shared widget snapshot sparingly and reloads widgets only when the
    /// battery percentage changes or every five minutes.
    private func publishSnapshot(force: Bool) {
        let now = Date()
        let pctChanged = lastWidgetPercentage != latestBattery.percentage
        guard force || pctChanged || now.timeIntervalSince(lastSnapshotSaveAt) >= Self.widgetReloadInterval else { return }
        let reload = pctChanged || now.timeIntervalSince(lastWidgetReloadAt) >= Self.widgetReloadInterval
        let payload = SharedChargeBarPayload(
            battery: latestBattery,
            devices: devices,
            chargeLimit: chargeLimit.config,
            updatedAt: now
        )
        SharedSnapshotStore.shared.save(payload, reloadWidgets: reload)
        lastSnapshotSaveAt = now
        if reload {
            lastWidgetReloadAt = now
            lastWidgetPercentage = battery.percentage
        }
    }

    // MARK: - Popover visibility

    public func popoverDidOpen() {
        popoverVisible = true
        battery = latestBattery
        energyApps = energyMonitor.sample(systemLoadWatts: latestBattery.systemLoadWatts, limit: 12)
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
        energyTabTimer?.invalidate()
        energyTabTimer = nil
    }

    public func setVisibleTab(isEnergy: Bool, isDevices: Bool) {
        visibleTabIsEnergy = isEnergy
        visibleTabIsDevices = isDevices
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
            Task { @MainActor in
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
