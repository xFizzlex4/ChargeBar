import AppKit
import GameController
import QuartzCore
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
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private let coordinator = AppCoordinator()
    private let iconRenderer = MenuBarIconRenderer()
    private let wattageFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)

    // Direct Core Animation sublayers avoid AppKit NSButtonCell redraws and
    // redundant NSStatusItem replicant snapshot captures on 1s wattage ticks.
    private let iconLayer = CALayer()
    private let wattageLayer = CATextLayer()
    /// Pinned connected device (or the lowest device on a desktop Mac), drawn after the wattage.
    private let deviceIconLayer = CALayer()
    private let deviceTextLayer = CATextLayer()
    private let deviceFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
    private var lastDeviceSignature: String?
    private var lastPrimarySignature: String?
    private var lastIconSignature: String?
    private var lastWattsTitle: String?
    private var lastLayoutSignature: String?
    private var lastStatusLength: CGFloat = -1
    private var lastAppearanceDark: Bool?
    private var lastBarHeight: CGFloat = -1
    private var lastLayoutConfig: MenuBarWattageConfig?
    private var lastIconPercentage: Int?
    private var lastIconCharging: Bool?
    private var lastIconLimitActive: Bool?
    private var lastIconTheme: MenuBarTheme?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // An in-place update replaces the widget extension on disk while macOS keeps
        // the old extension process alive. Every timeline reload then fails with
        // "Bundle version did not match" until that process exits, so retire it here.
        StaleWidgetExtensionRetirer.retireIfReplaced()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.action = #selector(statusItemClicked(_:))
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.wantsLayer = true
            button.title = ""
            button.image = nil

            let scale = NSScreen.main?.backingScaleFactor ?? 2.0
            let noActions: [String: CAAction] = [
                "contents": NSNull(),
                "string": NSNull(),
                "bounds": NSNull(),
                "position": NSNull(),
                "frame": NSNull(),
                "foregroundColor": NSNull(),
                "hidden": NSNull()
            ]
            iconLayer.contentsScale = scale
            iconLayer.contentsGravity = .resizeAspect
            iconLayer.actions = noActions

            wattageLayer.contentsScale = scale
            wattageLayer.font = wattageFont
            wattageLayer.fontSize = 12
            wattageLayer.truncationMode = .none
            wattageLayer.isWrapped = false
            wattageLayer.actions = noActions

            button.layer?.addSublayer(iconLayer)
            deviceIconLayer.contentsScale = scale
            deviceIconLayer.contentsGravity = .resizeAspect
            deviceIconLayer.actions = noActions
            deviceIconLayer.isHidden = true
            deviceTextLayer.contentsScale = scale
            deviceTextLayer.font = deviceFont
            deviceTextLayer.fontSize = 11
            deviceTextLayer.truncationMode = .none
            deviceTextLayer.isWrapped = false
            deviceTextLayer.actions = noActions
            deviceTextLayer.isHidden = true

            button.layer?.addSublayer(wattageLayer)
            button.layer?.addSublayer(deviceIconLayer)
            button.layer?.addSublayer(deviceTextLayer)
        }

        popover = makePopover()
        // The SwiftUI hosting controller is created on demand when the popover opens
        // and released when it closes, so the closed app never keeps the SwiftUI
        // view hierarchy or its backing surfaces resident.

        coordinator.onMenuBarNeedsRedraw = { [weak self] in
            self?.updateStatusBarIcon()
        }
        coordinator.onAppearanceChanged = { [weak self] in
            self?.applyAppearance()
        }
        coordinator.start()
        updateStatusBarIcon()
    }

    func applicationWillTerminate(_ notification: Notification) {
        #if !MAS
        // Never leave another app frozen if ChargeBar paused it.
        coordinator.processController.resumeAllPausedProcesses()
        #endif
        coordinator.stop()
    }

    /// The device shown in the menu bar: the pinned device, or on a desktop Mac the pinned
    /// or lowest connected device so the item never shows a meaningless 0%.
    private func menuBarDevice() -> DeviceBattery? {
        if let pinned = coordinator.pinnedMenuBarDevice { return pinned }
        if !coordinator.latestBattery.internalBatteryPresent {
            return MenuBarDevicePin.resolve(pin: MenuBarDevicePin.lowest, devices: coordinator.devices)
        }
        return nil
    }

    private func deviceSymbolImage(_ device: DeviceBattery, dark: Bool) -> CGImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [dark ? .white : .black]))
        if device.category.usesCustomGlyph {
            let scale = statusItem.button?.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
            return DeviceCategoryIconImage.customCGImage(for: device.category, side: 13, color: dark ? .white : .black, scale: scale)
        }
        guard let img = NSImage(systemSymbolName: device.category.sfSymbol, accessibilityDescription: device.name)?
            .withSymbolConfiguration(config) else { return nil }
        var r = NSRect(origin: .zero, size: img.size)
        return img.cgImage(forProposedRect: &r, context: nil, hints: nil)
    }

    private func updateStatusBarIcon() {
        guard let button = statusItem.button else { return }
        let isDark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let limitActive = coordinator.chargeLimit.config.enabled && coordinator.chargeLimit.careState == .heldAtLimit
        let cfg = coordinator.wattageConfig
        let b = coordinator.latestBattery
        let theme = coordinator.menuBarTheme
        let desktop = !b.internalBatteryPresent
        let device = menuBarDevice()
        let deviceText = device.map { $0.percentageLabel } ?? ""
        let primarySig = desktop ? "desktop|\(device?.id ?? "")|\(device?.percentage ?? -1)|\(device?.isCharging ?? false)" : "mac"
        // Desktop Macs have no battery percentage, so the wattage readout is the primary text.
        let wattsText = (cfg.showWattageInMenuBar && !desktop) ? cfg.formattedWatts(for: b) : ""
        let barH: CGFloat = max(22, button.bounds.height)

        // Most 1s wattage ticks change nothing on screen once the text is formatted.
        // Skip text measurement, signature rebuilds, and the Core Animation transaction
        // unless the displayed text, icon state, appearance, or bar height changed.
        if wattsText == lastWattsTitle,
           b.percentage == lastIconPercentage,
           b.isCharging == lastIconCharging,
           limitActive == lastIconLimitActive,
           theme == lastIconTheme,
           lastLayoutSignature != nil,
           isDark == lastAppearanceDark,
           barH == lastBarHeight,
           cfg == lastLayoutConfig,
           primarySig == lastPrimarySignature,
           "\(device?.id ?? "")|\(device?.category.rawValue ?? "")|\(deviceText)|\(isDark)" == lastDeviceSignature {
            return
        }
        lastPrimarySignature = primarySig
        lastLayoutConfig = cfg
        lastAppearanceDark = isDark
        lastBarHeight = barH
        let iconSig = "\(b.percentage)|\(b.isCharging)|\(limitActive)|\(theme.rawValue)|\(isDark)"
        lastIconPercentage = b.percentage
        lastIconCharging = b.isCharging
        lastIconLimitActive = limitActive
        lastIconTheme = theme

        let iconSize = MenuBarIconRenderer.iconSize(for: theme, isCharging: b.isCharging)
        let padX: CGFloat = 5
        let gap: CGFloat = 4

        let textWidth: CGFloat
        if cfg.showWattageInMenuBar {
            if cfg.fixedWidth {
                textWidth = ceil((cfg.fixedWidthTemplate as NSString).size(withAttributes: [.font: wattageFont]).width)
            } else {
                textWidth = ceil((wattsText as NSString).size(withAttributes: [.font: wattageFont]).width)
            }
        } else {
            textWidth = 0
        }

        var totalWidth = (cfg.showWattageInMenuBar && !desktop)
            ? ceil(padX + iconSize.width + gap + textWidth + padX)
            : ceil(padX + iconSize.width + padX)
        let deviceSymbolW: CGFloat = 15
        let deviceTextW = device == nil ? 0 : ceil((deviceText as NSString).size(withAttributes: [.font: deviceFont]).width) + 1
        if device != nil {
            totalWidth = ceil((desktop ? padX : totalWidth - padX) + (desktop ? 0 : 6) + deviceSymbolW + 2 + deviceTextW + padX)
        }
        let deviceSig = "\(device?.id ?? "")|\(device?.category.rawValue ?? "")|\(deviceText)|\(isDark)"

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // 1. Update status item width & layer frames ONLY when layout dimensions change.
        let layoutSig = "\(theme.rawValue)|\(cfg.showWattageInMenuBar)|\(cfg.fixedWidth)|\(totalWidth)|\(isDark)|\(desktop)|\(device != nil)|\(b.isCharging)|\(deviceTextW)"
        if layoutSig != lastLayoutSignature {
            lastLayoutSignature = layoutSig
            if totalWidth != lastStatusLength {
                lastStatusLength = totalWidth
                statusItem.length = totalWidth
            }
            let iconY = floor((barH - iconSize.height) / 2.0)
            iconLayer.frame = CGRect(x: padX, y: iconY, width: iconSize.width, height: iconSize.height)
            wattageLayer.isHidden = !(cfg.showWattageInMenuBar && !desktop)
            iconLayer.isHidden = desktop
            deviceIconLayer.isHidden = device == nil
            deviceTextLayer.isHidden = device == nil
            if device != nil {
                let devX = desktop ? padX : totalWidth - padX - deviceTextW - 2 - deviceSymbolW
                deviceIconLayer.frame = CGRect(x: devX, y: floor((barH - 13) / 2.0), width: deviceSymbolW, height: 13)
                deviceTextLayer.alignmentMode = .left
                deviceTextLayer.foregroundColor = (isDark ? NSColor.white : NSColor.black).cgColor
                let dH: CGFloat = 14
                deviceTextLayer.frame = CGRect(x: devX + deviceSymbolW + 2, y: floor((barH - dH) / 2.0) + 1, width: deviceTextW, height: dH)
            }
            wattageLayer.alignmentMode = cfg.fixedWidth ? .right : .left
            wattageLayer.foregroundColor = (isDark ? NSColor.white : NSColor.black).cgColor
            let textH: CGFloat = 15
            let textY = floor((barH - textH) / 2.0) + 1
            wattageLayer.frame = CGRect(x: padX + iconSize.width + gap, y: textY, width: textWidth, height: textH)
        }

        // 2. Re-render the cached battery icon and tooltip ONLY when battery state, theme, or appearance changes.
        if iconSig != lastIconSignature {
            lastIconSignature = iconSig
            let img = iconRenderer.renderIconOnly(
                snapshot: b,
                theme: theme,
                chargeLimitActive: limitActive,
                isDarkMenuBar: isDark
            )
            var rect = NSRect(origin: .zero, size: iconSize)
            iconLayer.contents = img.cgImage(forProposedRect: &rect, context: nil, hints: nil)
            button.toolTip = "ChargeBar • \(b.percentage)% (\(b.conditionLabel))"
        }

        // 3. Update CATextLayer string ONLY when the formatted wattage text changes.
        if wattsText != lastWattsTitle {
            lastWattsTitle = wattsText
            wattageLayer.string = wattsText
        }

        // 4. Pinned device: redraw only when its symbol, percentage, or appearance changes.
        if deviceSig != lastDeviceSignature {
            lastDeviceSignature = deviceSig
            if let device {
                deviceIconLayer.contents = deviceSymbolImage(device, dark: isDark)
                deviceTextLayer.string = deviceText
            }
        }

        CATransaction.commit()
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
        let isControlClick = event?.type == .leftMouseUp && (event?.modifierFlags.contains(.control) ?? false)
        if isRightClick || isControlClick {
            showContextMenu()
            return
        }
        togglePopover(sender)
    }

    private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            showPopover(from: button)
        }
    }


    // MARK: - Right-click menu

    private func showContextMenu() {
        if popover.isShown {
            popover.performClose(nil)
        }
        let menu = buildContextMenu()
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let b = coordinator.latestBattery
        let cfg = coordinator.wattageConfig

        var first = "Battery: \(b.percentage)% · \(cfg.formattedWatts(for: b))"
        if let t = b.temperatureC {
            first += String(format: " · %.1f°C", t)
        }
        let second = String(format: "Health: %.1f%% · %d cycles", b.healthPercent, b.cycleCount)
        for line in [first, second] {
            let item = NSMenuItem(title: line, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        menu.addItem(.separator())

        let showWatts = NSMenuItem(title: "Show Live Wattage", action: #selector(toggleShowWattage(_:)), keyEquivalent: "")
        showWatts.target = self
        showWatts.state = cfg.showWattageInMenuBar ? .on : .off
        menu.addItem(showWatts)

        let decimals = NSMenu()
        for (value, label) in [(0, "0 (12W)"), (1, "1 (12.4W)"), (2, "2 (12.42W)")] {
            let item = NSMenuItem(title: label, action: #selector(setDecimalPlaces(_:)), keyEquivalent: "")
            item.target = self
            item.tag = value
            item.state = cfg.decimalPlaces == value ? .on : .off
            decimals.addItem(item)
        }
        let decimalsItem = NSMenuItem(title: "Decimal Places", action: nil, keyEquivalent: "")
        decimalsItem.submenu = decimals
        menu.addItem(decimalsItem)

        let speeds = NSMenu()
        for (value, label) in [(0.5, "0.5s"), (1.0, "1s"), (3.0, "3s"), (5.0, "5s")] {
            let item = NSMenuItem(title: label, action: #selector(setUpdateSpeed(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = NSNumber(value: value)
            item.state = cfg.updateIntervalSeconds == value ? .on : .off
            speeds.addItem(item)
        }
        let speedsItem = NSMenuItem(title: "Update Speed", action: nil, keyEquivalent: "")
        speedsItem.submenu = speeds
        menu.addItem(speedsItem)

        let widths = NSMenu()
        for (fixed, label) in [(false, "Dynamic"), (true, "Fixed")] {
            let item = NSMenuItem(title: label, action: #selector(setMenuBarWidth(_:)), keyEquivalent: "")
            item.target = self
            item.tag = fixed ? 1 : 0
            item.state = cfg.fixedWidth == fixed ? .on : .off
            widths.addItem(item)
        }
        let widthsItem = NSMenuItem(title: "Menu Bar Width", action: nil, keyEquivalent: "")
        widthsItem.submenu = widths
        menu.addItem(widthsItem)

        let styles = NSMenu()
        for theme in MenuBarTheme.allCases {
            let item = NSMenuItem(title: theme.rawValue, action: #selector(setMenuBarStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = theme.rawValue
            item.state = coordinator.menuBarTheme == theme ? .on : .off
            styles.addItem(item)
        }
        let stylesItem = NSMenuItem(title: "Menu Bar Style", action: nil, keyEquivalent: "")
        stylesItem.submenu = styles
        menu.addItem(stylesItem)

        let appearances = NSMenu()
        for mode in AppAppearanceMode.allCases {
            let item = NSMenuItem(title: mode.rawValue, action: #selector(setAppearanceMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = coordinator.appearanceMode == mode ? .on : .off
            appearances.addItem(item)
        }
        let appearanceItem = NSMenuItem(title: "Appearance", action: nil, keyEquivalent: "")
        appearanceItem.submenu = appearances
        menu.addItem(appearanceItem)

        let pins = NSMenu()
        let pinChoices: [(String, String)] = [(MenuBarDevicePin.none, "None"), (MenuBarDevicePin.lowest, "Lowest Battery Device")]
        for (value, label) in pinChoices {
            let item = NSMenuItem(title: label, action: #selector(setPinnedDevice(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = coordinator.menuBarPinnedDevice == value ? .on : .off
            pins.addItem(item)
        }
        let pinCandidates = coordinator.devices.filter { $0.category != .mac && $0.isConnected }
        if !pinCandidates.isEmpty { pins.addItem(.separator()) }
        for dev in pinCandidates {
            let item = NSMenuItem(title: "\(dev.name)  \(dev.percentageLabel)", action: #selector(setPinnedDevice(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = dev.id
            item.state = coordinator.menuBarPinnedDevice == dev.id ? .on : .off
            if let img = DeviceCategoryIconImage.customTemplateImage(for: dev.category, side: 14)
                ?? NSImage(systemSymbolName: dev.category.sfSymbol, accessibilityDescription: nil) {
                img.size = NSSize(width: 14, height: 14)
                item.image = img
            }
            pins.addItem(item)
        }
        let pinItem = NSMenuItem(title: "Pin Device in Menu Bar", action: nil, keyEquivalent: "")
        pinItem.submenu = pins
        menu.addItem(pinItem)

        menu.addItem(.separator())

        let energy = coordinator.energyMode
        energy.refresh()
        if energy.isAvailable {
            let modes = NSMenu()
            let source = NSMenuItem(title: energy.sourceLabel, action: nil, keyEquivalent: "")
            source.isEnabled = false
            modes.addItem(source)
            modes.addItem(.separator())
            for mode in energy.availableModes {
                let item = NSMenuItem(title: mode.title, action: #selector(setEnergyMode(_:)), keyEquivalent: "")
                item.target = self
                item.tag = mode.rawValue
                item.state = energy.currentMode == mode ? .on : .off
                item.isEnabled = energy.canSwitch && !energy.isSwitching
                modes.addItem(item)
            }
            if let message = energy.statusMessage {
                modes.addItem(.separator())
                let status = NSMenuItem(title: message, action: nil, keyEquivalent: "")
                status.isEnabled = false
                modes.addItem(status)
            }
            let energyItem = NSMenuItem(title: "Energy Mode: \(energy.currentMode.title)", action: nil, keyEquivalent: "")
            energyItem.submenu = modes
            menu.addItem(energyItem)
        }

        #if !MAS
        let topUpActive = coordinator.chargeLimit.config.topUpTo100Active
        let topUp = NSMenuItem(title: topUpActive ? "Cancel Top-Up (100%)" : "Top Up to 100%", action: #selector(toggleTopUp(_:)), keyEquivalent: "")
        topUp.target = self
        topUp.state = topUpActive ? .on : .off
        topUp.isEnabled = topUpActive || coordinator.latestBattery.isPluggedIn
        menu.addItem(topUp)
        #endif

        coordinator.refreshLaunchAtLoginStatus()
        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin(_:)), keyEquivalent: "")
        login.target = self
        login.state = coordinator.launchAtLoginEnabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())

        let open = NSMenuItem(title: "Open ChargeBar", action: #selector(openPopoverFromMenu(_:)), keyEquivalent: "")
        open.target = self
        menu.addItem(open)

        let quit = NSMenuItem(title: "Quit ChargeBar", action: #selector(quitFromMenu(_:)), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        return menu
    }

    @objc private func toggleShowWattage(_ sender: Any?) {
        coordinator.wattageConfig.showWattageInMenuBar.toggle()
    }

    @objc private func setDecimalPlaces(_ sender: NSMenuItem) {
        coordinator.wattageConfig.decimalPlaces = sender.tag
    }

    @objc private func setUpdateSpeed(_ sender: NSMenuItem) {
        guard let n = sender.representedObject as? NSNumber else { return }
        coordinator.wattageConfig.updateIntervalSeconds = n.doubleValue
    }

    @objc private func setMenuBarWidth(_ sender: NSMenuItem) {
        coordinator.wattageConfig.fixedWidth = sender.tag == 1
    }

    @objc private func setMenuBarStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let theme = MenuBarTheme(rawValue: raw) else { return }
        coordinator.menuBarTheme = theme
    }

    @objc private func setAppearanceMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = AppAppearanceMode(rawValue: raw) else { return }
        coordinator.appearanceMode = mode
    }

    /// Applies the appearance override to the popover only. NSApp.appearance is
    /// left alone so the status item keeps the real menu bar appearance.
    private func applyAppearance() {
        let appearance: NSAppearance?
        switch coordinator.appearanceMode {
        case .system: appearance = nil
        case .light: appearance = NSAppearance(named: .aqua)
        case .dark: appearance = NSAppearance(named: .darkAqua)
        }
        popover.appearance = appearance
    }

    @objc private func setEnergyMode(_ sender: NSMenuItem) {
        guard let mode = MacEnergyMode(rawValue: sender.tag) else { return }
        coordinator.energyMode.select(mode)
    }

    @objc private func toggleTopUp(_ sender: Any?) {
        coordinator.toggleTopUpTo100()
    }

    @objc private func setPinnedDevice(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String else { return }
        coordinator.menuBarPinnedDevice = value
    }

    @objc private func toggleLaunchAtLogin(_ sender: Any?) {
        coordinator.setLaunchAtLogin(!coordinator.launchAtLoginEnabled)
    }

    @objc private func openPopoverFromMenu(_ sender: Any?) {
        guard let button = statusItem.button, !popover.isShown else { return }
        showPopover(from: button)
    }

    private func showPopover(from button: NSStatusBarButton) {
        if popover.contentViewController == nil {
            popover.contentViewController = NSHostingController(rootView: DropdownPopoverView(coordinator: coordinator))
        }
        applyAppearance()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    @objc private func quitFromMenu(_ sender: Any?) {
        NSApplication.shared.terminate(nil)
    }

    func popoverDidShow(_ notification: Notification) {
        coordinator.popoverDidOpen()
    }

    private func makePopover() -> NSPopover {
        let p = NSPopover()
        p.contentSize = NSSize(width: 390, height: 570)
        p.behavior = .transient
        p.animates = true
        p.delegate = self
        return p
    }

    func popoverDidClose(_ notification: Notification) {
        coordinator.popoverDidClose()
        // Drop the SwiftUI hierarchy and the popover window so their view graph,
        // layer backing stores, and rendering surfaces are freed while closed.
        // NSPopover keeps its window and the hosting view alive after closing, so
        // drop the whole popover and build a fresh empty one for the next open.
        popover.delegate = nil
        popover.contentViewController = nil
        popover = makePopover()
    }
}

final class DiagnosticsScanBox: @unchecked Sendable {
    var result = DeviceScanResult(devices: [], wirediOSStatus: "")
}

@main
enum ChargeBarMain {
    static func main() {
        #if DEBUG
        if let idx = CommandLine.arguments.firstIndex(of: "--render-screenshots"), idx + 1 < CommandLine.arguments.count {
            let outDir = CommandLine.arguments[idx + 1]
            MainActor.assumeIsolated {
                ScreenshotRenderer.renderAll(to: outDir)
            }
        }
        #endif
        if CommandLine.arguments.contains("--diagnostics") {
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
        _ = energyMonitor.sample(systemLoadWatts: battery.systemLoadWatts, battery: battery, limit: 12)
        // Let GameController.framework deliver already-connected controllers before reading them.
        GCController.shouldMonitorBackgroundEvents = true
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        let topApps = Array(energyMonitor.sample(systemLoadWatts: battery.systemLoadWatts, battery: battery, limit: 5))

        let scanBox = DiagnosticsScanBox()
        MainActor.assumeIsolated {
            let controllers = GameControllerMonitor.shared.currentControllers()
            let sem = DispatchSemaphore(value: 0)
            // Scan on a background queue so waiting here never blocks the work itself.
            DispatchQueue.global(qos: .userInitiated).async {
                Task {
                    scanBox.result = await deviceMonitor.scanDevices(macBattery: battery, controllers: controllers)
                    sem.signal()
                }
            }
            _ = sem.wait(timeout: .now() + 10.0)
        }

        let scanResult = scanBox.result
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

/// Terminates a ChargeBar widget extension process that is still running an older
/// copy of its executable after the app bundle was replaced. macOS relaunches the
/// extension from disk on the next timeline reload. Only processes whose executable
/// lives inside this app bundle are considered, and only when the mapped executable's
/// inode differs from the file now on disk.
enum StaleWidgetExtensionRetirer {
    static func retireIfReplaced() {
        let plugins = Bundle.main.bundleURL.appendingPathComponent("Contents/PlugIns").path + "/"
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        for pid in pids.prefix(Int(max(got, 0))) where pid > 0 {
            var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { continue }
            let path = String(cString: buf)
            guard path.hasPrefix(plugins), path.hasSuffix(".appex/Contents/MacOS/ChargeBarWidgets")
                    || path.hasSuffix(".appex/Contents/MacOS/ChargeBarWidgetsMAS") else { continue }
            var region = proc_regionwithpathinfo()
            let size = proc_pidinfo(pid, PROC_PIDREGIONPATHINFO, 0, &region,
                                    Int32(MemoryLayout<proc_regionwithpathinfo>.size))
            guard size == MemoryLayout<proc_regionwithpathinfo>.size else { continue }
            var disk = stat()
            guard stat(path, &disk) == 0 else { continue }
            let mapped = region.prp_vip.vip_vi.vi_stat
            if mapped.vst_ino != disk.st_ino || mapped.vst_dev != UInt32(bitPattern: disk.st_dev) {
                kill(pid, SIGTERM)
                NSLog("ChargeBar: retired stale widget extension pid \(pid) left over from an earlier install")
            }
        }
    }
}
