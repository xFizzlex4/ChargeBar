import AppKit
import SwiftUI

private struct DiagnosticsReport: Codable {
    var battery: BatterySnapshot
    var devices: [DeviceBattery]
    var wirediOSStatus: String
    var topEnergyApps: [EnergyAppSample]
    var helperStatus: String
    var timestamp: Date
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private let coordinator = AppCoordinator()
    private let iconRenderer = MenuBarIconRenderer()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.action = #selector(togglePopover(_:))
            button.target = self
        }

        popover = NSPopover()
        popover.contentSize = NSSize(width: 390, height: 570)
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSHostingController(rootView: DropdownPopoverView(coordinator: coordinator))

        coordinator.onMenuBarNeedsRedraw = { [weak self] in
            self?.updateStatusBarIcon()
        }
        coordinator.start()
        updateStatusBarIcon()
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.stop()
    }

    private func updateStatusBarIcon() {
        guard let button = statusItem.button else { return }
        let isDark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let limitActive = coordinator.chargeLimit.config.enabled && (
            coordinator.chargeLimit.careState == .heldAtLimit || coordinator.chargeLimit.careState == .sailing
        )
        let img = iconRenderer.render(
            snapshot: coordinator.battery,
            theme: coordinator.menuBarTheme,
            chargeLimitActive: limitActive,
            isDarkMenuBar: isDark
        )
        button.image = img
        button.toolTip = "ChargeBar • \(coordinator.battery.percentage)% (\(coordinator.battery.conditionLabel))"
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            coordinator.refreshFast()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}

@main
enum ChargeBarMain {
    static func main() {
        if let idx = CommandLine.arguments.firstIndex(of: "--render-screenshots"), idx + 1 < CommandLine.arguments.count {
            let outDir = CommandLine.arguments[idx + 1]
            MainActor.assumeIsolated {
                ScreenshotRenderer.renderAll(to: outDir)
            }
        } else if CommandLine.arguments.contains("--diagnostics") {
            runDiagnosticsAndExit()
        } else {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            let delegate = AppDelegate()
            app.delegate = delegate
            app.run()
        }
    }

    private static func runDiagnosticsAndExit() -> Never {
        let batteryReader = IOKitBatteryReader()
        let deviceMonitor = DeviceBatteryMonitor()
        let energyMonitor = EnergyInsightsMonitor()
        let chargeController = ChargeLimitController()

        let battery = batteryReader.readSnapshot()
        // Take two quick energy samples 0.4s apart so delta CPU/energy is real
        _ = energyMonitor.sample(systemLoadWatts: battery.systemLoadWatts, limit: 12)
        Thread.sleep(forTimeInterval: 0.4)
        let topApps = Array(energyMonitor.sample(systemLoadWatts: battery.systemLoadWatts, limit: 5))

        let sem = DispatchSemaphore(value: 0)
        var scanResult = DeviceScanResult(devices: [], wirediOSStatus: "")
        Task {
            scanResult = await deviceMonitor.scanDevices(macBattery: battery)
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 10.0)

        let report = DiagnosticsReport(
            battery: battery,
            devices: scanResult.devices,
            wirediOSStatus: scanResult.wirediOSStatus,
            topEnergyApps: topApps,
            helperStatus: chargeController.helperStatus.rawValue,
            timestamp: Date()
        )

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(report), let str = String(data: data, encoding: .utf8) {
            print(str)
            exit(0)
        } else {
            fputs("Failed to encode diagnostics report\n", stderr)
            exit(1)
        }
    }
}
