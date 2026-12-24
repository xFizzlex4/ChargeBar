import Foundation
import IOKit

/// Reads the Mac's own battery straight from IOKit. Used by the widget extension so
/// the Mac battery, charging state, health, cycles, temperature and power stay live
/// even when the shared snapshot is missing or stale (for example right after a
/// reboot, before ChargeBar itself has launched). One read-only AppleSmartBattery
/// IORegistry read per call, which works inside the widget's App Sandbox.
enum WidgetLiveBatteryReader {
    static func read() -> BatterySnapshot? {
        guard let props = smartBatteryProperties() else { return nil }
        if let installed = props["BatteryInstalled"] as? Bool, !installed { return nil }

        let data = props["BatteryData"] as? [String: Any] ?? [:]
        let telemetry = props["PowerTelemetryData"] as? [String: Any] ?? [:]
        let adapter = props["AdapterDetails"] as? [String: Any] ?? [:]

        func intVal(_ dict: [String: Any], _ key: String) -> Int? {
            (dict[key] as? NSNumber).map { Int(Int64(bitPattern: $0.uint64Value)) }
        }
        func boolVal(_ dict: [String: Any], _ key: String) -> Bool {
            if let b = dict[key] as? Bool { return b }
            if let n = dict[key] as? NSNumber { return n.intValue != 0 }
            return false
        }

        let current = intVal(props, "CurrentCapacity") ?? intVal(data, "CurrentCapacity") ?? 0
        let maxCap = max(1, intVal(props, "MaxCapacity") ?? intVal(data, "MaxCapacity") ?? 100)
        let percentage = min(100, max(0, maxCap == 100 ? current : Int(Double(current) / Double(maxCap) * 100)))
        let isCharging = boolVal(props, "IsCharging")
        let isPluggedIn = boolVal(props, "ExternalConnected") || boolVal(props, "AppleRawExternalConnected")

        let fullyCharged = boolVal(props, "FullyCharged") || (isPluggedIn && percentage >= 100)

        let cycleCount = intVal(props, "CycleCount") ?? 0
        let designCycles = intVal(props, "DesignCycleCount9C") ?? 1000
        let design = intVal(props, "DesignCapacity") ?? intVal(data, "DesignCapacity") ?? 0
        let nominal = intVal(props, "NominalChargeCapacity") ?? intVal(data, "NominalChargeCapacity") ?? 0
        let rawMax = intVal(props, "AppleRawMaxCapacity") ?? intVal(data, "AppleRawMaxCapacity") ?? intVal(data, "FullChargeCapacity") ?? nominal
        let rawCurrent = intVal(props, "AppleRawCurrentCapacity") ?? intVal(data, "AppleRawCurrentCapacity") ?? intVal(data, "RemainingCapacity") ?? 0
        let voltage = intVal(props, "Voltage") ?? 0
        let amperage = intVal(props, "InstantAmperage") ?? intVal(props, "Amperage") ?? 0

        let batteryWatts: Double
        if let bp = intVal(telemetry, "BatteryPower") ?? intVal(data, "BatteryPower"), abs(bp) < 500_000 {
            let w = Double(bp) / 1000
            batteryWatts = amperage < 0 && w > 0 ? -w : w
        } else {
            batteryWatts = Double(voltage) * Double(amperage) / 1_000_000
        }
        let adapterIn = intVal(telemetry, "SystemPowerIn").map { Double(max(0, $0)) / 1000 } ?? 0
        let systemLoad: Double
        if let sl = intVal(telemetry, "SystemLoad"), sl >= 0, sl < 500_000 {
            systemLoad = Double(sl) / 1000
        } else {
            systemLoad = max(0, adapterIn - batteryWatts)
        }

        let adapterWatts = intVal(adapter, "Watts") ?? 0
        let adapterName: String
        if isPluggedIn {
            let desc = (adapter["Description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let desc, !desc.isEmpty {
                adapterName = adapterWatts > 0 ? "\(adapterWatts)W \(desc.uppercased())" : desc
            } else {
                adapterName = adapterWatts > 0 ? "\(adapterWatts)W Power Adapter" : "AC Power"
            }
        } else {
            adapterName = "Battery"
        }

        var minutes: Int?
        if isCharging {
            if let t = intVal(props, "AvgTimeToFull") ?? intVal(props, "TimeRemaining"), t > 0, t < 65535 { minutes = t }
        } else if !isPluggedIn {
            if let t = intVal(props, "AvgTimeToEmpty") ?? intVal(props, "TimeRemaining"), t > 0, t < 65535 { minutes = t }
        }

        var temp: Double?
        if let raw = intVal(props, "VirtualTemperature") ?? intVal(props, "Temperature") ?? intVal(data, "Temperature") {
            if raw > 10_000 {
                let centiK = Double(raw) / 100 - 273.15
                if (-20.0...120.0).contains(centiK) { temp = centiK }
            } else {
                let centi = Double(raw) / 100
                let deciK = Double(raw) / 10 - 273.15
                if centi > 0, centi < 95 { temp = centi } else if deciK > 0, deciK < 95 { temp = deciK }
            }
        }

        let basis = nominal > 0 ? nominal : rawMax
        let health = design > 0 ? Double(basis) / Double(design) * 100 : 100
        let service = (intVal(props, "PermanentFailureStatus") ?? 0) != 0 || health < 80 || cycleCount >= designCycles

        return BatterySnapshot(
            percentage: percentage,
            isCharging: isCharging,
            isPluggedIn: isPluggedIn,
            fullyCharged: fullyCharged,
            cycleCount: cycleCount,
            designCycleCount: designCycles,
            designCapacityMAh: design,
            nominalCapacityMAh: nominal,
            rawMaxCapacityMAh: rawMax,
            rawCurrentCapacityMAh: rawCurrent,
            temperatureC: temp,
            voltageMV: voltage,
            amperageMA: amperage,
            systemLoadWatts: systemLoad,
            batteryPowerWatts: batteryWatts,
            adapterWatts: adapterWatts,
            adapterInputWatts: adapterIn,
            timeRemainingMinutes: minutes,
            serviceRecommended: service,
            conditionLabel: service ? "Service Recommended" : "Normal",
            adapterName: adapterName,
            serialNumber: props["Serial"] as? String,
            updatedAt: Date(),
            adapterVoltageMV: isPluggedIn ? intVal(adapter, "AdapterVoltage") : nil,
            adapterCurrentMA: isPluggedIn ? intVal(adapter, "Current") : nil,
            hasInternalBattery: true
        )
    }

    private static func smartBatteryProperties() -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var unmanaged: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = unmanaged?.takeRetainedValue() as? [String: Any] else { return nil }
        return dict
    }
}
