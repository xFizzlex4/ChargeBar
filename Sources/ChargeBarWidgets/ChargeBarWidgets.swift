import WidgetKit
import SwiftUI
import AppIntents

// MARK: - AppIntents Configuration

enum ChargeBarWidgetStyle: String, AppEnum {
    case rings = "Rings"
    case list = "Apple List"
    case bars = "Bars"

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Widget Style"
    static var caseDisplayRepresentations: [ChargeBarWidgetStyle: DisplayRepresentation] = [
        .rings: "Rings",
        .list: "Apple List",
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

struct ChargeBarWidgetConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "ChargeBar Battery Widget"
    static var description = IntentDescription("Monitor your Mac and Apple devices right from the Desktop or Notification Center.")

    @Parameter(title: "Style", default: .rings)
    var style: ChargeBarWidgetStyle

    @Parameter(title: "Device Mode", default: .autoLowest)
    var deviceMode: ChargeBarDeviceMode

    @Parameter(title: "Pinned Device Name", default: "")
    var pinnedDeviceName: String
}

// MARK: - Timeline Provider

struct ChargeBarWidgetEntry: TimelineEntry {
    let date: Date
    let payload: SharedChargeBarPayload
    let configuration: ChargeBarWidgetConfigurationIntent
}

struct ChargeBarTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ChargeBarWidgetEntry {
        ChargeBarWidgetEntry(date: Date(), payload: .placeholder, configuration: ChargeBarWidgetConfigurationIntent())
    }

    func snapshot(for configuration: ChargeBarWidgetConfigurationIntent, in context: Context) async -> ChargeBarWidgetEntry {
        let payload = SharedSnapshotStore.shared.load()
        return ChargeBarWidgetEntry(date: Date(), payload: payload, configuration: configuration)
    }

    func timeline(for configuration: ChargeBarWidgetConfigurationIntent, in context: Context) async -> Timeline<ChargeBarWidgetEntry> {
        let payload = SharedSnapshotStore.shared.load()
        let entry = ChargeBarWidgetEntry(date: Date(), payload: payload, configuration: configuration)
        let next = Calendar.current.date(byAdding: .minute, value: 5, to: Date()) ?? Date().addingTimeInterval(300)
        return Timeline(entries: [entry], policy: .after(next))
    }
}

// MARK: - Widget Views

struct ChargeBarWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ChargeBarWidgetEntry

    private var orderedDevices: [DeviceBattery] {
        var list = entry.payload.devices
        if list.isEmpty {
            list = [
                DeviceBattery(
                    id: "mac-fallback",
                    name: "Mac",
                    category: .mac,
                    percentage: entry.payload.battery.percentage,
                    isCharging: entry.payload.battery.isCharging
                )
            ]
        }
        if entry.configuration.deviceMode == .pinned {
            let query = entry.configuration.pinnedDeviceName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !query.isEmpty {
                let matched = list.filter { $0.name.localizedCaseInsensitiveContains(query) }
                if !matched.isEmpty { return matched }
            }
        }
        return list.sorted { $0.lowestReportedPercentage < $1.lowestReportedPercentage }
    }

    private var maxDevicesToShow: Int {
        switch family {
        case .systemSmall: return 1
        case .systemMedium: return 4
        case .systemLarge: return 6
        case .systemExtraLarge: return 8
        default: return 4
        }
    }

    var body: some View {
        let devices = Array(orderedDevices.prefix(maxDevicesToShow))
        Group {
            switch entry.configuration.style {
            case .rings:
                ringsLayout(devices: devices)
            case .list:
                listLayout(devices: devices)
            case .bars:
                barsLayout(devices: devices)
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private func colorFor(_ pct: Int, isCharging: Bool) -> Color {
        if isCharging { return .green }
        if pct <= 15 { return .red }
        if pct <= 35 { return .orange }
        return .green
    }

    @ViewBuilder
    private func ringsLayout(devices: [DeviceBattery]) -> some View {
        if family == .systemSmall, let first = devices.first {
            VStack(spacing: 8) {
                ringCell(device: first, diameter: 74)
                Text(first.name)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
            }
            .padding(10)
        } else {
            let cols = family == .systemExtraLarge ? 4 : (family == .systemLarge ? 3 : min(4, max(2, devices.count)))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: cols), spacing: 12) {
                ForEach(devices) { dev in
                    VStack(spacing: 5) {
                        ringCell(device: dev, diameter: family == .systemMedium ? 54 : 62)
                        Text(dev.name)
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                    }
                }
            }
            .padding(12)
        }
    }

    private func ringCell(device: DeviceBattery, diameter: CGFloat) -> some View {
        let pct = device.lowestReportedPercentage
        let accent = colorFor(pct, isCharging: device.isCharging)
        return ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.12), lineWidth: 6.5)
            Circle()
                .trim(from: 0, to: CGFloat(pct) / 100.0)
                .stroke(accent, style: StrokeStyle(lineWidth: 6.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 1) {
                Image(systemName: device.category.sfSymbol)
                    .font(.system(size: diameter * 0.24, weight: .semibold))
                    .foregroundStyle(accent)
                Text("\(pct)%")
                    .font(.system(size: diameter * 0.2, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
        }
        .frame(width: diameter, height: diameter)
    }

    private func listLayout(devices: [DeviceBattery]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("ChargeBar")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.1f W", entry.payload.battery.systemLoadWatts))
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            ForEach(devices) { dev in
                HStack(spacing: 8) {
                    Image(systemName: dev.category.sfSymbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(colorFor(dev.lowestReportedPercentage, isCharging: dev.isCharging))
                        .frame(width: 18)
                    Text(dev.name)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                    Spacer()
                    Text("\(dev.lowestReportedPercentage)%")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
    }

    private func barsLayout(devices: [DeviceBattery]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(devices) { dev in
                let pct = dev.lowestReportedPercentage
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(dev.name)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                        Spacer()
                        Text("\(pct)%")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .monospacedDigit()
                    }
                    ProgressView(value: Double(pct), total: 100.0)
                        .tint(colorFor(pct, isCharging: dev.isCharging))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
    }
}

// MARK: - Widget Bundle

struct ChargeBarBatteryWidget: Widget {
    let kind = "ChargeBarBatteryWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: ChargeBarWidgetConfigurationIntent.self,
            provider: ChargeBarTimelineProvider()
        ) { entry in
            ChargeBarWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("ChargeBar Battery")
        .description("Live Mac & Apple device battery levels in Rings, List, or Bar styles.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}

@main
struct ChargeBarWidgetsBundle: WidgetBundle {
    var body: some Widget {
        ChargeBarBatteryWidget()
    }
}
