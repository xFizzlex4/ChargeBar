import SwiftUI
import AppKit

public enum PopoverTab: String, CaseIterable, Identifiable {
    case battery = "Battery"
    case care = "Care"
    case devices = "Devices"
    case energy = "Energy"
    case alerts = "Alerts"

    public var id: String { rawValue }
    public var icon: String {
        switch self {
        case .battery: return "battery.75percent"
        case .care: return "leaf.fill"
        case .devices: return "airpodspro"
        case .energy: return "bolt.fill"
        case .alerts: return "bell.badge.fill"
        }
    }
}

public struct DropdownPopoverView: View {
    @Bindable var coordinator: AppCoordinator
    @State private var selectedTab: PopoverTab = .battery
    @State private var showMenuBarSettings = false
    @State private var hoveredTab: PopoverTab?

    public init(coordinator: AppCoordinator, initialTab: PopoverTab = .battery) {
        self.coordinator = coordinator
        self._selectedTab = State(initialValue: initialTab)
    }

    private var preferredScheme: ColorScheme? {
        switch coordinator.appearanceMode {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            PopoverHeaderView(
                coordinator: coordinator,
                showMenuBarSettings: $showMenuBarSettings
            )
            if showMenuBarSettings {
                Divider()
                MenuBarSettingsSection(coordinator: coordinator)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .transition(.opacity)
            }
            Divider()
            tabBar
            Divider()

            ScrollView {
                Group {
                    switch selectedTab {
                    case .battery:
                        BatteryTabView(coordinator: coordinator)
                    case .care:
                        CareTabView(chargeLimit: coordinator.chargeLimit, isPluggedIn: coordinator.battery.isPluggedIn)
                    case .devices:
                        DevicesTabView(coordinator: coordinator)
                    case .energy:
                        EnergyTabView(coordinator: coordinator)
                    case .alerts:
                        AlertsTabView(coordinator: coordinator)
                    }
                }
                .padding(14)
            }

            Divider()
            PopoverFooterView(coordinator: coordinator)
        }
        .frame(width: 390, height: 570)
        .preferredColorScheme(preferredScheme)
        .onAppear { updateVisibleTab(selectedTab) }
        .onChange(of: selectedTab) { _, tab in updateVisibleTab(tab) }
    }

    private func updateVisibleTab(_ tab: PopoverTab) {
        coordinator.setVisibleTab(isEnergy: tab == .energy, isDevices: tab == .devices, isBattery: tab == .battery)
    }

    private var visibleTabs: [PopoverTab] {
        #if MAS
        PopoverTab.allCases.filter { $0 != .care }
        #else
        PopoverTab.allCases
        #endif
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(visibleTabs) { tab in
                Button {
                    selectedTab = tab
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(tab.rawValue)
                            .font(.system(size: 10, weight: .medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .background(tabBackground(tab), in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(selectedTab == tab ? Color.accentColor : Color.secondary)
                    .onHover { hovering in
                        if hovering {
                            hoveredTab = tab
                        } else if hoveredTab == tab {
                            hoveredTab = nil
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    private func tabBackground(_ tab: PopoverTab) -> Color {
        if selectedTab == tab { return Color.accentColor.opacity(0.18) }
        if hoveredTab == tab { return Color.primary.opacity(0.11) }
        return Color.primary.opacity(0.05)
    }
}

// MARK: - Isolated Header & Footer Views

private struct PopoverHeaderView: View {
    let coordinator: AppCoordinator
    @Binding var showMenuBarSettings: Bool

    private var batteryAccent: Color {
        let pct = coordinator.battery.percentage
        if coordinator.battery.isCharging { return .green }
        if pct <= 15 { return .red }
        if pct <= 35 { return .orange }
        return .green
    }

    var body: some View {
        HStack {
            HStack(spacing: 8) {
                Image(systemName: coordinator.battery.isCharging ? "bolt.circle.fill" : "battery.100percent.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(batteryAccent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("ChargeBar")
                        .font(.system(size: 14, weight: .bold))
                    Text(coordinator.battery.isPluggedIn ? coordinator.battery.adapterName : "On Battery • \(coordinator.battery.formattedTimeRemaining)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            HeaderWattagePill(
                liveWattage: coordinator.liveWattage,
                config: coordinator.wattageConfig,
                showMenuBarSettings: $showMenuBarSettings
            )
            Text("\(coordinator.battery.percentage)%")
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(batteryAccent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// Tiny leaf view that observes LiveWattageState so 1s wattage ticks never
/// invalidate the rest of the header, Settings panel, or active tab.
private struct HeaderWattagePill: View {
    let liveWattage: LiveWattageState
    let config: MenuBarWattageConfig
    @Binding var showMenuBarSettings: Bool

    private var wattsValue: Double {
        liveWattage.systemLoadWatts > 0 ? liveWattage.systemLoadWatts : abs(liveWattage.batteryPowerWatts)
    }

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) { showMenuBarSettings.toggle() }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 9, weight: .bold))
                Text(config.formattedWatts(value: wattsValue))
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .rotationEffect(.degrees(showMenuBarSettings ? 180 : 0))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(showMenuBarSettings ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.07), in: Capsule())
            .contentShape(Capsule())
            .foregroundStyle(showMenuBarSettings ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
        .help("Menu Bar wattage and Launch at Login settings")
    }
}

private struct PopoverFooterView: View {
    let coordinator: AppCoordinator

    var body: some View {
        HStack {
            Text(coordinator.chargeLimit.careState.rawValue)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Refresh") {
                coordinator.refreshFast()
                coordinator.refreshDevices()
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11))
            Text("•").foregroundStyle(.quaternary)
            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

// MARK: - 1. Battery Tab

private struct BatteryTabView: View {
    let coordinator: AppCoordinator

    private var batteryAccent: Color {
        let pct = coordinator.battery.percentage
        if coordinator.battery.isCharging { return .green }
        if pct <= 15 { return .red }
        if pct <= 35 { return .orange }
        return .green
    }

    var body: some View {
        let b = coordinator.battery
        let liveSysWatts = coordinator.liveWattage.systemLoadWatts > 0 ? coordinator.liveWattage.systemLoadWatts : b.systemLoadWatts
        return VStack(spacing: 12) {
            if b.serviceRecommended {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Service Recommended")
                            .font(.system(size: 12, weight: .bold))
                        Text("Battery health or cycle count matches Apple's service criteria.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(10)
                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
            }

            // Hero ring + live power flow
            HStack(spacing: 16) {
                ZStack {
                    Circle()
                        .stroke(Color.primary.opacity(0.1), lineWidth: 10)
                    Circle()
                        .trim(from: 0, to: CGFloat(b.percentage) / 100.0)
                        .stroke(batteryAccent, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 1) {
                        Text(b.internalBatteryPresent ? "\(b.percentage)%" : "AC")
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text(!b.internalBatteryPresent ? "Desktop Mac" : (b.isCharging ? "Charging" : (b.isPluggedIn ? "Plugged In" : "Draining")))
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 88, height: 88)

                VStack(alignment: .leading, spacing: 6) {
                    powerRow(label: "System Load", value: String(format: "%.1f W", liveSysWatts), icon: "cpu")
                    powerRow(label: "Battery Flow", value: String(format: "%+.1f W", b.batteryPowerWatts), icon: "battery.50percent")
                    powerRow(label: "Adapter In", value: b.isPluggedIn ? String(format: "%.1f W", b.adapterInputWatts) : "Unplugged", icon: "powerplug")
                    powerRow(label: b.isCharging ? "Time to Full" : "Time Left", value: b.formattedTimeRemaining, icon: "clock")
                }
                Spacer()
            }
            .padding(12)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))

            // Quick Charge Limit Status Bar
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(coordinator.chargeLimit.config.enabled ? "Charge Limit: \(coordinator.chargeLimit.config.limitPercent)%" : "Charge Limit Off")
                        .font(.system(size: 12, weight: .semibold))
                    Text(coordinator.chargeLimit.careState.rawValue)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(coordinator.chargeLimit.config.topUpTo100Active ? "Cancel Top-Up (100%)" : "Top Up 100%") {
                    coordinator.toggleTopUpTo100()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(coordinator.chargeLimit.config.topUpTo100Active ? .orange : .green)
                .disabled(!coordinator.chargeLimit.config.topUpTo100Active && !coordinator.battery.isPluggedIn)
                .help(!coordinator.chargeLimit.config.topUpTo100Active && !coordinator.battery.isPluggedIn
                      ? "Connect the charger to top up to 100%."
                      : "Charge past the limit to 100% once, until full or unplugged.")
            }
            .padding(10)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

            if b.internalBatteryPresent {
                PowerFlowStrip(battery: b)
            }

            if coordinator.energyMode.isAvailable {
                EnergyModePicker(energyMode: coordinator.energyMode)
            }

            // Health & Cycles Card
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Battery Health")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text(b.conditionLabel)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(b.serviceRecommended ? .orange : .green)
                }

                HStack(spacing: 10) {
                    metricTile(title: "Health (Nominal)", value: String(format: "%.1f%%", b.healthPercent))
                    metricTile(title: "Health (Raw)", value: String(format: "%.1f%%", b.rawHealthPercent))
                    metricTile(
                        title: "Temperature",
                        value: b.temperatureC.map { String(format: "%.1f°C", $0) } ?? "N/A",
                        highlight: b.isHot ? .red : nil
                    )
                }

                // Cycle Count Progress Bar
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Cycle Count")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(b.cycleCount) / \(b.designCycleCount) rated")
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                    }
                    ProgressView(value: b.cycleProgress)
                        .tint(b.cycleProgress > 0.8 ? .orange : .green)
                }
            }
            .padding(12)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))

            if b.internalBatteryPresent {
                HealthHistoryCard(records: coordinator.healthHistory)
            }

            // Electrical & Raw mAh Grid
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                metricTile(title: "Voltage", value: String(format: "%.2f V", b.voltageVolts))
                metricTile(title: "Amperage", value: String(format: "%+.2f A", b.amperageAmps))
                metricTile(title: "Remaining", value: "\(b.rawCurrentCapacityMAh) mAh")
                metricTile(title: "Current Full", value: "\(b.rawMaxCapacityMAh) mAh")
                metricTile(title: "Nominal Full", value: "\(b.nominalCapacityMAh) mAh")
                metricTile(title: "Design Cap", value: "\(b.designCapacityMAh) mAh")
            }
        }
    }

    private func powerRow(label: String, value: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 14)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
    }

    private func metricTile(title: String, value: String, highlight: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 12.5, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(highlight ?? .primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Compact Energy Mode selector for the Battery tab, mirroring the three
/// choices in Apple's Battery menu. High Power only appears on Macs that
/// support it. Redraws only when the controller publishes a change.
private struct EnergyModePicker: View {
    let energyMode: EnergyModeController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Energy Mode")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(energyMode.sourceLabel)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                ForEach(energyMode.availableModes) { mode in
                    pill(mode)
                }
            }
            .padding(3)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
            .opacity(energyMode.canSwitch ? 1 : 0.7)

            if let message = energyMode.statusMessage {
                Text(message)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !energyMode.canSwitch {
                #if MAS
                Text("Change Energy Mode from the Battery menu or System Settings.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                #endif
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }

    private func pill(_ mode: MacEnergyMode) -> some View {
        let selected = energyMode.currentMode == mode
        return Button {
            energyMode.select(mode)
        } label: {
            Text(mode.title)
                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                .frame(maxWidth: .infinity, minHeight: 24)
                .background(selected ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                .foregroundStyle(selected ? Color.white : Color.primary)
                .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .disabled(!energyMode.canSwitch || energyMode.isSwitching)
        .help("Set Energy Mode " + energyMode.sourceLabel.lowercased() + " to " + mode.title)
    }
}

// MARK: - 2. Charge Care Tab

private struct CareTabView: View {
    @Bindable var chargeLimit: ChargeLimitController
    let isPluggedIn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Hard Charge Limit
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Enable Charge Limit", isOn: $chargeLimit.config.enabled)
                    .font(.system(size: 13, weight: .semibold))

                HStack {
                    Text("Target Limit")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(chargeLimit.config.limitPercent)%")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.green)
                }

                Slider(
                    value: Binding(
                        get: { Double(chargeLimit.config.limitPercent) },
                        set: { chargeLimit.config.limitPercent = Int($0.rounded()) }
                    ),
                    in: 50...100,
                    step: 1
                )

                Text("Holds at your target on adapter power and notifies once per plug-in session.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)

                HStack {
                    Button(chargeLimit.config.topUpTo100Active ? "Cancel Top-Up (100%)" : "One-Tap Top Up to 100%") {
                        chargeLimit.toggleTopUpTo100()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(chargeLimit.config.topUpTo100Active ? .orange : .green)
                    .disabled(!chargeLimit.config.topUpTo100Active && !isPluggedIn)
                    Spacer()
                }

                if chargeLimit.config.topUpTo100Active {
                    Text("Top-up active: charging to 100% once. The limit resumes after it reaches full or you unplug.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                } else if !isPluggedIn {
                    Text("Connect the charger to top up to 100%.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))

            // Auto-Discharge & MagSafe LED
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Auto-Discharge down to limit while plugged in", isOn: $chargeLimit.config.autoDischargeEnabled)
                    .font(.system(size: 12, weight: .medium))
                Toggle("Turn MagSafe LED green when held at limit", isOn: $chargeLimit.config.magSafeLEDEnabled)
                    .font(.system(size: 12, weight: .medium))
            }
            .padding(12)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))

            #if !MAS
            // Privileged Helper Status Card
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "lock.shield.fill")
                        .foregroundStyle(chargeLimit.helperStatus == .enabled ? .green : .orange)
                    Text("SMC Privileged Helper")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Text(chargeLimit.helperStatus.rawValue)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(chargeLimit.helperStatus == .enabled ? .green : .secondary)
                }

                Text("Hardware charge limiting writes AppleSMC keys via app.chargebar.mac.helper (SMAppService daemon). Nothing is installed until you explicitly approve it.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)

                Text(chargeLimit.lastHelperMessage)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)

                HStack {
                    if chargeLimit.helperStatus == .enabled {
                        Button("Disable Helper") { chargeLimit.disableHelper() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    } else {
                        Button("Install & Enable Helper") { chargeLimit.enableHelper() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                    Button("Refresh Status") { chargeLimit.refreshHelperStatus() }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11))
                }
            }
            .padding(12)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
            #endif
        }
    }
}

// MARK: - 3. Devices Tab

private struct DevicesTabView: View {
    let coordinator: AppCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Connected & Paired Devices")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Text("Sorted by lowest battery")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            ForEach(coordinator.devices) { dev in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        DeviceCategoryIcon(category: dev.category, size: 14, weight: .semibold)
                            .frame(width: 22)
                            .foregroundStyle(colorForPct(dev.lowestReportedPercentage))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(dev.name)
                                .font(.system(size: 12.5, weight: .semibold))
                            if let subs = dev.subLevels {
                                HStack(spacing: 8) {
                                    if let l = subs.left { Text("L \(l)%") }
                                    if let r = subs.right { Text("R \(r)%") }
                                    if let c = subs.chargingCase { Text("Case \(c)%") }
                                }
                                .font(.system(size: 10.5, design: .rounded))
                                .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        HStack(spacing: 4) {
                            if dev.isCharging {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.green)
                            }
                            Text(dev.percentageLabel)
                                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                        }
                    }

                    ProgressView(value: Double(dev.lowestReportedPercentage), total: 100.0)
                        .tint(colorForPct(dev.lowestReportedPercentage))

                    if let wh = dev.wiredHealth {
                        HStack(spacing: 10) {
                            Text(String(format: "Health %.1f%%", wh.healthPercent))
                            Text("Cycles \(wh.cycleCount)")
                            if let t = wh.temperatureC {
                                Text(String(format: "%.1f°C", t))
                            }
                            Text("\(wh.nominalMaxCapacityMAh)/\(wh.designCapacityMAh) mAh")
                        }
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            }

            #if !MAS
            // iOS status footer (USB or Wi-Fi)
            HStack(spacing: 8) {
                Image(systemName: "iphone")
                    .foregroundStyle(.secondary)
                Text(coordinator.wirediOSStatus)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            #endif
        }
    }

    private func colorForPct(_ pct: Int) -> Color {
        if pct <= 15 { return .red }
        if pct <= 35 { return .orange }
        return .green
    }
}

// MARK: - 4. Energy Insights Tab

private struct EnergyTabView: View {
    let coordinator: AppCoordinator
    @State private var energyTimeframe: EnergyTimeframe = .hours24
    @State private var expandedBundleIDs: Set<String> = []

    private enum EnergyTimeframe: String, CaseIterable {
        case hours24 = "24h"
        case days7 = "7d"
        case days30 = "30d"
    }

    var body: some View {
        #if MAS
        VStack(alignment: .leading, spacing: 10) {
            SystemPowerHistoryCard(series: coordinator.systemPowerSeries, battery: coordinator.battery)
        }
        #else
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Live System Draw")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text(String(format: "%.1f W", coordinator.liveWattage.systemLoadWatts > 0 ? coordinator.liveWattage.systemLoadWatts : coordinator.battery.systemLoadWatts))
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Picker("Range", selection: $energyTimeframe) {
                        ForEach(EnergyTimeframe.allCases, id: \.self) { tf in
                            Text(tf.rawValue).tag(tf)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 140)
                    Text(coordinator.battery.isPluggedIn ? "Est. %/hr on AC" : "Battery %/hr")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(10)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

            if coordinator.energyApps.isEmpty {
                Text("Sampling running apps...")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 20)
            } else {
                ForEach(coordinator.energyApps) { app in
                    EnergyAppRow(
                        app: app,
                        sparkline: sparkline(for: app),
                        isExpanded: expandedBundleIDs.contains(app.bundleId),
                        controller: coordinator.processController,
                        onToggleExpand: {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                if expandedBundleIDs.contains(app.bundleId) {
                                    expandedBundleIDs.remove(app.bundleId)
                                } else {
                                    expandedBundleIDs.insert(app.bundleId)
                                }
                            }
                        }
                    )
                }
            }
        }
        .onAppear {
            if let preview = coordinator.energyPreviewExpandedBundle {
                expandedBundleIDs.insert(preview)
            }
        }
        #endif
    }

    private func sparkline(for app: EnergyAppSample) -> [Double] {
        switch energyTimeframe {
        case .hours24: return app.history24h
        case .days7: return app.history7d
        case .days30: return app.history30d
        }
    }
}

#if !MAS
private struct EnergyAppRow: View {
    let app: EnergyAppSample
    let sparkline: [Double]
    let isExpanded: Bool
    let controller: AppProcessController
    let onToggleExpand: () -> Void

    private static let maxChildRows = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button(action: onToggleExpand) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 12, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(app.processCount > 1 ? 1 : 0)
                .disabled(app.processCount <= 1)
                .help(app.processCount > 1 ? "Show processes" : "")

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(app.name)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        if app.isAnomaly {
                            Text("SPIKE")
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.red.opacity(0.2), in: Capsule())
                                .foregroundStyle(.red)
                        }
                    }
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                SparklineView(
                    values: sparkline,
                    color: app.isAnomaly ? .red : .accentColor
                )
                .frame(width: 44, height: 20)

                Text(Self.formatPercentPerHour(app.percentPerHour))
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .frame(width: 58, alignment: .trailing)

                if app.canControl {
                    pauseButton
                    Button {
                        controller.quit(pid: app.pid)
                    } label: {
                        Image(systemName: "xmark.circle")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Quit \(app.name)")
                }
            }

            if isExpanded {
                processList
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(9)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
    }

    private var subtitle: String {
        let cpu = String(format: "CPU %.1f%%", app.cpuPercent)
        if app.processCount > 1 {
            return "\(app.processCount) processes • \(cpu)"
        }
        return cpu
    }

    @ViewBuilder
    private var pauseButton: some View {
        let paused = controller.isPaused(app.bundleId)
        Button {
            controller.togglePause(bundleId: app.bundleId, pids: app.processIDs)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: paused ? "play.fill" : "pause.fill")
                    .font(.system(size: 10, weight: .semibold))
                if paused {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text("\(controller.remainingSeconds(app.bundleId, now: context.date))s")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                    }
                }
            }
            .foregroundStyle(paused ? Color.orange : Color.secondary)
            .padding(.horizontal, paused ? 5 : 2)
            .frame(height: 18)
            .background(paused ? Color.orange.opacity(0.16) : Color.clear, in: Capsule())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(paused ? "Resume \(app.name)" : "Pause \(app.name) for 60 seconds")
    }

    private var processList: some View {
        let shown = Array(app.processes.prefix(Self.maxChildRows))
        let hidden = max(0, app.processes.count - shown.count)
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(shown) { process in
                HStack(spacing: 6) {
                    Text(process.name)
                        .font(.system(size: 10.5))
                        .lineLimit(1)
                    Text("pid \(process.pid)")
                        .font(.system(size: 9.5, design: .rounded))
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                    Spacer(minLength: 4)
                    Text(String(format: "CPU %.1f%%", process.cpuPercent))
                        .font(.system(size: 9.5, design: .rounded))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Text(Self.formatPercentPerHour(process.percentPerHour))
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .frame(width: 58, alignment: .trailing)
                }
            }
            if hidden > 0 {
                Text("+\(hidden) more")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.leading, 20)
        .padding(.top, 2)
    }

    static func formatPercentPerHour(_ value: Double) -> String {
        if value > 0 && value < 0.1 { return "<0.1%/hr" }
        return String(format: "%.1f%%/hr", max(0, value))
    }
}
#endif

private struct SparklineView: View {
    let values: [Double]
    let color: Color

    var body: some View {
        GeometryReader { geo in
            let maxVal = max(0.01, values.max() ?? 1.0)
            let minVal = values.min() ?? 0.0
            let span = max(0.01, maxVal - minVal)

            Path { path in
                guard values.count >= 2 else { return }
                for (idx, val) in values.enumerated() {
                    let x = geo.size.width * CGFloat(idx) / CGFloat(values.count - 1)
                    let norm = (val - minVal) / span
                    let y = geo.size.height * (1.0 - CGFloat(norm))
                    if idx == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
    }
}
