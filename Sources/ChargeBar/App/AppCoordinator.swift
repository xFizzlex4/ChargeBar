import Foundation
import AppKit
import Observation

@MainActor
@Observable
public final class AppCoordinator {
    public var battery: BatterySnapshot = .placeholder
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

    public var onMenuBarNeedsRedraw: (() -> Void)?

    private let batteryReader = IOKitBatteryReader()
    private let deviceMonitor = DeviceBatteryMonitor()
    private let energyMonitor = EnergyInsightsMonitor()

    private var fastTimer: Timer?
    private var slowTimer: Timer?

    public init() {
        if let raw = UserDefaults.standard.string(forKey: "chargebar.menuBarTheme.v1"),
           let saved = MenuBarTheme(rawValue: raw) {
            self.menuBarTheme = saved
        } else {
            self.menuBarTheme = .iPhonePill
        }

        alertEngine.onPresentAlert = { [weak self] payload in
            Task { @MainActor in
                self?.alertPresenter.present(payload)
            }
        }
    }

    public func start() {
        refreshFast()
        refreshDevices()

        fastTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshFast()
            }
        }

        slowTimer = Timer.scheduledTimer(withTimeInterval: 20.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshDevices()
            }
        }
    }

    public func stop() {
        fastTimer?.invalidate()
        slowTimer?.invalidate()
        fastTimer = nil
        slowTimer = nil
    }

    public func refreshFast() {
        let snap = batteryReader.readSnapshot()
        self.battery = snap
        self.chargeLimit.evaluate(snapshot: snap)
        self.energyApps = energyMonitor.sample(systemLoadWatts: snap.systemLoadWatts, limit: 12)
        self.alertEngine.evaluate(battery: snap, devices: devices)
        self.onMenuBarNeedsRedraw?()

        let payload = SharedChargeBarPayload(
            battery: snap,
            devices: devices,
            chargeLimit: chargeLimit.config,
            updatedAt: Date()
        )
        SharedSnapshotStore.shared.save(payload, reloadWidgets: false)
    }

    public func refreshDevices() {
        let currentBattery = self.battery
        Task {
            let result = await deviceMonitor.scanDevices(macBattery: currentBattery)
            await MainActor.run {
                self.devices = result.devices
                self.wirediOSStatus = result.wirediOSStatus
                let payload = SharedChargeBarPayload(
                    battery: self.battery,
                    devices: result.devices,
                    chargeLimit: self.chargeLimit.config,
                    updatedAt: Date()
                )
                SharedSnapshotStore.shared.save(payload, reloadWidgets: true)
            }
        }
    }
}
