import SwiftUI

/// Compact Menu Bar quick settings: wattage readout options and Launch at Login.
public struct MenuBarSettingsSection: View {
    @Bindable var coordinator: AppCoordinator
    var showsHeader: Bool = true

    public init(coordinator: AppCoordinator, showsHeader: Bool = true) {
        self.coordinator = coordinator
        self.showsHeader = showsHeader
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsHeader {
                HStack {
                    Text("Menu Bar")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text(coordinator.wattageConfig.formattedWatts(for: coordinator.battery))
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            Toggle("Show wattage next to icon", isOn: $coordinator.wattageConfig.showWattageInMenuBar)
                .font(.system(size: 11.5))
                .toggleStyle(.switch)
                .controlSize(.mini)

            settingRow("Decimal Places") {
                Picker("Decimal Places", selection: $coordinator.wattageConfig.decimalPlaces) {
                    Text("0").tag(0)
                    Text("1").tag(1)
                    Text("2").tag(2)
                }
            }

            settingRow("Update Speed") {
                Picker("Update Speed", selection: $coordinator.wattageConfig.updateIntervalSeconds) {
                    Text("0.5s").tag(0.5)
                    Text("1s").tag(1.0)
                    Text("3s").tag(3.0)
                    Text("5s").tag(5.0)
                }
            }

            settingRow("Width") {
                Picker("Width", selection: $coordinator.wattageConfig.fixedWidth) {
                    Text("Dynamic").tag(false)
                    Text("Fixed").tag(true)
                }
            }

            settingRow("Appearance") {
                Picker("Appearance", selection: $coordinator.appearanceMode) {
                    ForEach(AppAppearanceMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
            }

            HStack {
                Text("Pin Device")
                    .font(.system(size: 11.5))
                Spacer()
                Picker("Pin Device", selection: $coordinator.menuBarPinnedDevice) {
                    Text("None").tag(MenuBarDevicePin.none)
                    Text("Lowest Battery").tag(MenuBarDevicePin.lowest)
                    ForEach(coordinator.devices.filter { $0.category != .mac && $0.isConnected }) { dev in
                        Text(dev.name).tag(dev.id)
                    }
                    if ![MenuBarDevicePin.none, MenuBarDevicePin.lowest].contains(coordinator.menuBarPinnedDevice),
                       !coordinator.devices.contains(where: { $0.id == coordinator.menuBarPinnedDevice && $0.isConnected }) {
                        Text("Pinned device (offline)").tag(coordinator.menuBarPinnedDevice)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 170)
            }

            Divider()

            Toggle("Launch at Login", isOn: Binding(
                get: { coordinator.launchAtLoginEnabled },
                set: { coordinator.setLaunchAtLogin($0) }
            ))
            .font(.system(size: 11.5))
            .toggleStyle(.switch)
            .controlSize(.mini)

            if let message = coordinator.launchAtLoginMessage {
                HStack(spacing: 6) {
                    Text(message)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    if coordinator.launchAtLoginNeedsApproval {
                        Button("Open Login Items") { LaunchAtLogin.openSystemSettings() }
                            .buttonStyle(.borderless)
                            .font(.system(size: 10))
                    }
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        .onAppear { coordinator.refreshLaunchAtLoginStatus() }
    }

    private func settingRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11.5))
            Spacer()
            content()
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 170)
        }
    }
}
