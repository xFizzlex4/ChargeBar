import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Compact Adapter -> System <-> Battery power flow with negotiated USB-PD voltage and current.
struct PowerFlowStrip: View {
    let battery: BatterySnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Power Flow")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                if battery.isPluggedIn, let v = battery.adapterVoltageVolts, let a = battery.adapterCurrentAmps {
                    Text(String(format: "USB-PD %.0f V · %.1f A", v, a))
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 6) {
                flowNode(
                    title: "Adapter",
                    value: battery.isPluggedIn ? String(format: "%.1f W", battery.adapterInputWatts) : "Off",
                    icon: "powerplug.fill",
                    tint: battery.isPluggedIn ? .green : .secondary
                )
                Image(systemName: "arrow.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.tertiary)
                flowNode(
                    title: "System",
                    value: String(format: "%.1f W", battery.systemLoadWatts),
                    icon: "laptopcomputer",
                    tint: .accentColor
                )
                Image(systemName: battery.batteryPowerWatts > 0.05 ? "arrow.right" : "arrow.left")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.tertiary)
                flowNode(
                    title: "Battery",
                    value: String(format: "%+.1f W", battery.batteryPowerWatts),
                    icon: "battery.50percent",
                    tint: battery.batteryPowerWatts > 0.05 ? .green : .orange
                )
            }
            if battery.internalBatteryPresent, let bms = battery.hardwareBMSPercent {
                HStack {
                    Text("Hardware BMS")
                        .foregroundStyle(.secondary)
                    Text(String(format: "%.1f%%", bms))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                    Spacer()
                    Text("macOS")
                        .foregroundStyle(.secondary)
                    Text("\(battery.percentage)%")
                        .fontWeight(.semibold)
                        .monospacedDigit()
                }
                .font(.system(size: 10.5, design: .rounded))
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    private func flowNode(title: String, value: String, icon: String, tint: Color) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
            Text(value)
                .font(.system(size: 11.5, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Long-term health history: capacity % over recorded days, with CSV and JSON export.
struct HealthHistoryCard: View {
    let records: [BatteryHealthRecord]
    @State private var exportMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Health History")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                if let delta = deltaText {
                    Text(delta)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }

            if records.count >= 2 {
                HealthHistoryChart(records: records)
                    .frame(height: 72)
                HStack {
                    Text(records.first!.date, format: .dateTime.month(.abbreviated).day().year())
                    Spacer()
                    Text("\(records.last!.cycleCount) cycles")
                    Spacer()
                    Text(records.last!.date, format: .dateTime.month(.abbreviated).day().year())
                }
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
            } else if let only = records.first {
                Text(String(format: "First snapshot saved: %.1f%% health at %d cycles. The chart fills in as daily snapshots build up.", only.healthPercent, only.cycleCount))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            } else {
                Text("No snapshots yet. ChargeBar saves one health snapshot per day.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button("Export CSV") { export(json: false) }
                Button("Export JSON") { export(json: true) }
                if let exportMessage {
                    Text(exportMessage)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(records.isEmpty)
        }
        .padding(12)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    private var deltaText: String? {
        guard let first = records.first, let last = records.last, records.count >= 2 else { return nil }
        let delta = last.healthPercent - first.healthPercent
        return String(format: "%+.1f%% · %d days", delta, max(1, Calendar.current.dateComponents([.day], from: first.date, to: last.date).day ?? 1))
    }

    private func export(json: Bool) {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = json ? "ChargeBar-Health-History.json" : "ChargeBar-Health-History.csv"
        panel.allowedContentTypes = json ? [.json] : [.commaSeparatedText]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = json ? BatteryHealthHistoryStore.json(records) : Data(BatteryHealthHistoryStore.csv(records).utf8)
            try data.write(to: url, options: .atomic)
            exportMessage = "Saved"
        } catch {
            exportMessage = "Could not save"
        }
    }
}

/// Lightweight Path chart of health % against time.
struct HealthHistoryChart: View {
    let records: [BatteryHealthRecord]

    var body: some View {
        GeometryReader { geo in
            let values = records.map(\.healthPercent)
            let lo = max(0, (values.min() ?? 80) - 2)
            let hi = min(110, (values.max() ?? 100) + 1)
            let span = max(1, hi - lo)
            let t0 = records.first?.date.timeIntervalSinceReferenceDate ?? 0
            let t1 = records.last?.date.timeIntervalSinceReferenceDate ?? 1
            let tSpan = max(1, t1 - t0)
            let points: [CGPoint] = records.map { r in
                let x = records.count == 1 ? 0 : geo.size.width * CGFloat((r.date.timeIntervalSinceReferenceDate - t0) / tSpan)
                let y = geo.size.height * (1 - CGFloat((r.healthPercent - lo) / span))
                return CGPoint(x: x, y: min(geo.size.height - 1, max(1, y)))
            }
            ZStack {
                Path { path in
                    guard let first = points.first, let last = points.last else { return }
                    path.move(to: CGPoint(x: first.x, y: geo.size.height))
                    for p in points { path.addLine(to: p) }
                    path.addLine(to: CGPoint(x: last.x, y: geo.size.height))
                    path.closeSubpath()
                }
                .fill(LinearGradient(colors: [Color.green.opacity(0.28), Color.green.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: first)
                    for p in points.dropFirst() { path.addLine(to: p) }
                }
                .stroke(Color.green, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

/// Mac App Store energy tab: system-wide draw history instead of per-app rankings.
struct SystemPowerHistoryCard: View {
    let series: [Double]
    let battery: BatterySnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("System Power History · 7 days")
                .font(.system(size: 12, weight: .semibold))
            if series.count >= 2 {
                SparklinePath(values: series)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                    .frame(height: 80)
            } else {
                Text("History builds up while ChargeBar runs. One sample every five minutes.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            HStack {
                Text(String(format: "Now %.1f W", battery.systemLoadWatts))
                Spacer()
                Text("Battery \(battery.percentage)%")
            }
            .font(.system(size: 10.5, design: .rounded))
            .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct SparklinePath: Shape {
    let values: [Double]
    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard values.count >= 2 else { return path }
        let maxV = max(0.01, values.max() ?? 1)
        for (i, v) in values.enumerated() {
            let x = rect.width * CGFloat(i) / CGFloat(values.count - 1)
            let y = rect.height * (1 - CGFloat(v / maxV))
            if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        return path
    }
}
