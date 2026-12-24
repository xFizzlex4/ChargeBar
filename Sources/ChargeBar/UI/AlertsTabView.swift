import SwiftUI

public struct AlertsTabView: View {
    @Bindable var coordinator: AppCoordinator
    @State private var showingAddRule = false
    @State private var editingRule: AlertRule?
    @State private var newProfileName = ""
    @State private var showingNewProfile = false

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    private var activeProfileBinding: Binding<AlertProfile> {
        Binding(
            get: { coordinator.alertEngine.activeProfile },
            set: { coordinator.alertEngine.activeProfile = $0 }
        )
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Profile & Preview Row
            HStack {
                Picker("Profile", selection: Binding(
                    get: { coordinator.alertEngine.activeProfileID },
                    set: { coordinator.alertEngine.activeProfileID = $0 }
                )) {
                    ForEach(coordinator.alertEngine.profiles) { p in
                        Text(p.name).tag(p.id)
                    }
                }
                .labelsHidden()

                Button("+") { showingNewProfile = true }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("New Alert Profile")

                Spacer()

                Button("Preview Pill + Glow") {
                    coordinator.alertEngine.triggerPreviewAlert()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            if showingNewProfile {
                HStack {
                    TextField("Profile name", text: $newProfileName)
                        .textFieldStyle(.roundedBorder)
                    Button("Add") {
                        coordinator.alertEngine.addProfile(name: newProfileName)
                        newProfileName = ""
                        showingNewProfile = false
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    Button("Cancel") { showingNewProfile = false }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                }
            }

            // Custom Percentage Rules
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Custom Percentage Alerts")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Button("+ Add Alert") {
                        editingRule = AlertRule(name: "Custom Alert", thresholdPercent: 15)
                        showingAddRule = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                // Inline editor: SwiftUI sheets collapse to a tiny window inside an NSPopover,
                // so the new-alert editor expands in place inside the popover instead.
                if showingAddRule, let rule = editingRule {
                    AddAlertRuleEditor(rule: rule) { saved in
                        var profile = coordinator.alertEngine.activeProfile
                        profile.rules.append(saved)
                        coordinator.alertEngine.activeProfile = profile
                        showingAddRule = false
                        editingRule = nil
                    } onCancel: {
                        showingAddRule = false
                        editingRule = nil
                    }
                    .transition(.opacity)
                }

                ForEach(activeProfileBinding.rules) { $rule in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color(hex: rule.colorHex))
                            .frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(rule.name) • \(rule.direction.rawValue) \(rule.thresholdPercent)%")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("\(rule.soundName) • \(rule.position.rawValue)\(rule.persistent ? " • Persistent" : "")")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $rule.isEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                        Button {
                            var p = coordinator.alertEngine.activeProfile
                            p.rules.removeAll { $0.id == rule.id }
                            coordinator.alertEngine.activeProfile = p
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(8)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                }
            }

            // Lifecycle Alerts
            VStack(alignment: .leading, spacing: 8) {
                Text("Lifecycle Alerts")
                    .font(.system(size: 12, weight: .semibold))

                Toggle("Charger Plugged In (\(activeProfileBinding.wrappedValue.lifecycle.plugInSound))", isOn: activeProfileBinding.lifecycle.notifyOnPlugIn)
                    .font(.system(size: 11.5))
                Toggle("Charger Unplugged (\(activeProfileBinding.wrappedValue.lifecycle.unplugSound))", isOn: activeProfileBinding.lifecycle.notifyOnUnplug)
                    .font(.system(size: 11.5))
                Toggle("High Charge Unplug Reminder (\(activeProfileBinding.wrappedValue.lifecycle.highChargeThreshold)%)", isOn: activeProfileBinding.lifecycle.notifyOnHighCharge)
                    .font(.system(size: 11.5))
                Toggle("Thermal Warning (>38°C)", isOn: activeProfileBinding.lifecycle.notifyOnHighTemperature)
                    .font(.system(size: 11.5))
                Divider()
                Toggle("Auto-dismiss macOS low-battery popups", isOn: activeProfileBinding.lifecycle.autoDismissSystemLowBatteryPopups)
                    .font(.system(size: 11.5))
                if activeProfileBinding.wrappedValue.lifecycle.autoDismissSystemLowBatteryPopups && !coordinator.alertEngine.accessibilityTrusted {
                    Button("Grant Accessibility Permission") {
                        coordinator.alertEngine.promptAccessibilityPermission()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(10)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

            // Menu Bar wattage readout and Launch at Login
            VStack(alignment: .leading, spacing: 6) {
                Text("Menu Bar and Startup")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 10)
                MenuBarSettingsSection(coordinator: coordinator, showsHeader: false)
            }

            // Menu Bar Icon Theme
            VStack(alignment: .leading, spacing: 6) {
                Text("Menu Bar Icon Style")
                    .font(.system(size: 12, weight: .semibold))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                    ForEach(MenuBarTheme.allCases, id: \.self) { theme in
                        MenuBarThemeButton(
                            theme: theme,
                            isSelected: coordinator.menuBarTheme == theme,
                            percentage: coordinator.battery.percentage,
                            isCharging: coordinator.battery.isCharging,
                            chargeLimitActive: coordinator.chargeLimit.config.enabled && coordinator.chargeLimit.careState == .heldAtLimit
                        ) {
                            coordinator.menuBarTheme = theme
                        }
                    }
                }
            }
            .padding(10)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

private struct AddAlertRuleEditor: View {
    @State var rule: AlertRule
    let onSave: (AlertRule) -> Void
    let onCancel: () -> Void

    private let palette = ["#FF453A", "#FF9F0A", "#FFD60A", "#30D158", "#0A84FF", "#BF5AF2", "#FF2D55"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Battery Alert")
                .font(.system(size: 12.5, weight: .semibold))

            TextField("Alert Name", text: $rule.name)
                .textFieldStyle(.roundedBorder)

            HStack {
                Picker("When", selection: $rule.direction) {
                    ForEach(AlertDirection.allCases, id: \.self) { d in
                        Text(d.rawValue).tag(d)
                    }
                }
                Stepper("\(rule.thresholdPercent)%", value: $rule.thresholdPercent, in: 1...100)
            }

            HStack {
                Text("Color")
                Spacer()
                ForEach(palette, id: \.self) { hex in
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 18, height: 18)
                        .overlay(Circle().stroke(Color.primary, lineWidth: rule.colorHex == hex ? 2 : 0))
                        .onTapGesture { rule.colorHex = hex }
                }
            }

            Picker("Sound", selection: $rule.soundName) {
                ForEach(AlertEngine.availableSounds, id: \.self) { s in
                    Text(s).tag(s)
                }
            }

            Picker("Position", selection: $rule.position) {
                ForEach(AlertPosition.allCases, id: \.self) { p in
                    Text(p.rawValue).tag(p)
                }
            }

            Toggle("Screen Glow Effect", isOn: $rule.glowEnabled)
            if rule.glowEnabled {
                Slider(value: $rule.glowIntensity, in: 0.1...1.0)
            }
            Toggle("Persistent until dismissed", isOn: $rule.persistent)

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                Button("Save Alert") { onSave(rule) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1))
    }
}

private struct MenuBarThemeButton: View {
    let theme: MenuBarTheme
    let isSelected: Bool
    let percentage: Int
    let isCharging: Bool
    let chargeLimitActive: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme

    @MainActor private static let previewRenderer = MenuBarIconRenderer()
    @MainActor private static var iconCache: [String: NSImage] = [:]

    @MainActor
    private func cachedPreviewImage(isDark: Bool) -> NSImage {
        let key = "\(theme.rawValue)|\(percentage)|\(isCharging)|\(chargeLimitActive)|\(isDark)"
        if let cached = Self.iconCache[key] {
            return cached
        }
        var snap = BatterySnapshot.placeholder
        snap.percentage = percentage
        snap.isCharging = isCharging
        let img = Self.previewRenderer.renderIconOnly(
            snapshot: snap,
            theme: theme,
            chargeLimitActive: chargeLimitActive,
            isDarkMenuBar: isDark
        )
        if Self.iconCache.count > 96 {
            Self.iconCache.removeAll(keepingCapacity: true)
        }
        Self.iconCache[key] = img
        return img
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(nsImage: cachedPreviewImage(isDark: colorScheme == .dark))
                .frame(height: 18)
                Text(theme.rawValue)
                    .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.75)
                    .frame(height: 24)
            }
            .padding(.horizontal, 3)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity)
            .background(
                isSelected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(hovering ? 0.11 : 0.05),
                in: RoundedRectangle(cornerRadius: 7)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(isSelected ? Color.accentColor.opacity(0.7) : Color.clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7))
            .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(theme.rawValue)
    }
}
