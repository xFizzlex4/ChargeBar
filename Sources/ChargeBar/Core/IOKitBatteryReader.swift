import Foundation
import IOKit
import IOKit.ps

// MARK: - Read-only AppleSMC Battery Temperature Reader

private struct SMCKeyDataVers {
    var major: UInt8 = 0
    var minor: UInt8 = 0
    var build: UInt8 = 0
    var reserved: UInt8 = 0
    var release: UInt16 = 0
}

private struct SMCKeyDataPLimitData {
    var version: UInt16 = 0
    var length: UInt16 = 0
    var cpuPLimit: UInt32 = 0
    var gpuPLimit: UInt32 = 0
    var memPLimit: UInt32 = 0
}

private struct SMCKeyDataKeyInfo {
    var dataSize: UInt32 = 0
    var dataType: UInt32 = 0
    var dataAttributes: UInt8 = 0
    var _pad1: UInt8 = 0
    var _pad2: UInt8 = 0
    var _pad3: UInt8 = 0
}

private struct SMCKeyData {
    var key: UInt32 = 0
    var vers = SMCKeyDataVers()
    var pLimitData = SMCKeyDataPLimitData()
    var keyInfo = SMCKeyDataKeyInfo()
    var result: UInt8 = 0
    var status: UInt8 = 0
    var data8: UInt8 = 0
    var data32: UInt32 = 0
    var bytes: (
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
    ) = (
        0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0
    )
}

public final class ReadOnlySMCReader {
    private static let kKernelIndexSMC: UInt32 = 2
    private static let kSMCCmdReadBytes: UInt8 = 5
    private static let kSMCCmdReadKeyInfo: UInt8 = 9

    private var connection: io_connect_t = 0

    public init() {
        openConnection()
    }

    deinit {
        if connection != 0 {
            IOServiceClose(connection)
            connection = 0
        }
    }

    private func openConnection() {
        let candidates = ["AppleSMC", "AppleSMCKeysEndpoint"]
        for name in candidates {
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(name))
            if service != 0 {
                var conn: io_connect_t = 0
                let kr = IOServiceOpen(service, mach_task_self_, 0, &conn)
                IOObjectRelease(service)
                if kr == kIOReturnSuccess && conn != 0 {
                    connection = conn
                    return
                }
            }
        }
    }

    private func fourCharCode(_ string: String) -> UInt32 {
        var result: UInt32 = 0
        for byte in string.utf8.prefix(4) {
            result = (result << 8) | UInt32(byte)
        }
        return result
    }

    private func callSMC(_ input: inout SMCKeyData) -> (kern_return_t, SMCKeyData) {
        var output = SMCKeyData()
        let inputSize = MemoryLayout<SMCKeyData>.stride
        var outputSize = MemoryLayout<SMCKeyData>.stride
        let kr = IOConnectCallStructMethod(
            connection,
            Self.kKernelIndexSMC,
            &input,
            inputSize,
            &output,
            &outputSize
        )
        return (kr, output)
    }

    public func readTemperatureCelsius(key: String) -> Double? {
        guard connection != 0 else { return nil }
        let code = fourCharCode(key)

        var infoInput = SMCKeyData()
        infoInput.key = code
        infoInput.data8 = Self.kSMCCmdReadKeyInfo
        let (kr1, infoOut) = callSMC(&infoInput)
        guard kr1 == kIOReturnSuccess, infoOut.keyInfo.dataSize > 0 else { return nil }

        var readInput = SMCKeyData()
        readInput.key = code
        readInput.keyInfo.dataSize = infoOut.keyInfo.dataSize
        readInput.data8 = Self.kSMCCmdReadBytes
        let (kr2, readOut) = callSMC(&readInput)
        guard kr2 == kIOReturnSuccess else { return nil }

        let bytes = withUnsafeBytes(of: readOut.bytes) { Array($0) }
        let dataType = infoOut.keyInfo.dataType

        let fltType = fourCharCode("flt ")
        let sp78Type = fourCharCode("sp78")

        let value: Double?
        if dataType == fltType && infoOut.keyInfo.dataSize >= 4 {
            let bits = UInt32(bytes[0])
                | (UInt32(bytes[1]) << 8)
                | (UInt32(bytes[2]) << 16)
                | (UInt32(bytes[3]) << 24)
            value = Double(Float(bitPattern: bits))
        } else if dataType == sp78Type && infoOut.keyInfo.dataSize >= 2 {
            let raw = Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
            value = Double(raw) / 256.0
        } else {
            value = nil
        }

        if let v = value, v > 0.0, v < 95.0 {
            return v
        }
        return nil
    }

    public func readBatteryTemperatureCelsius() -> Double? {
        let keys = ["TB0T", "TB1T", "TB2T"]
        let readings = keys.compactMap { readTemperatureCelsius(key: $0) }
        guard !readings.isEmpty else { return nil }
        return readings.reduce(0, +) / Double(readings.count)
    }
}

// MARK: - IOKit AppleSmartBattery Reader

public final class IOKitBatteryReader {
    private let smcReader = ReadOnlySMCReader()

    public init() {}

    public func readSnapshot() -> BatterySnapshot {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else {
            return .placeholder
        }
        defer { IOObjectRelease(service) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        let kr = IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0)
        guard kr == kIOReturnSuccess, let props = propsRef?.takeRetainedValue() as? [String: Any] else {
            return .placeholder
        }

        let batteryData = props["BatteryData"] as? [String: Any] ?? [:]
        let powerTelemetry = props["PowerTelemetryData"] as? [String: Any] ?? [:]
        let adapterDetails = props["AdapterDetails"] as? [String: Any] ?? [:]

        func intVal(_ dict: [String: Any], _ key: String) -> Int? {
            if let num = dict[key] as? NSNumber {
                return Int(Int64(bitPattern: num.uint64Value))
            }
            return nil
        }

        func boolVal(_ dict: [String: Any], _ key: String) -> Bool {
            if let b = dict[key] as? Bool { return b }
            if let n = dict[key] as? NSNumber { return n.intValue != 0 }
            return false
        }

        let currentCap = intVal(props, "CurrentCapacity") ?? intVal(batteryData, "CurrentCapacity") ?? 0
        let maxCap = max(1, intVal(props, "MaxCapacity") ?? intVal(batteryData, "MaxCapacity") ?? 100)
        let percentage = min(100, max(0, maxCap == 100 ? currentCap : Int((Double(currentCap) / Double(maxCap)) * 100.0)))

        let isCharging = boolVal(props, "IsCharging")
        let isPluggedIn = boolVal(props, "ExternalConnected") || boolVal(props, "AppleRawExternalConnected")
        let fullyCharged = boolVal(props, "FullyCharged")

        let cycleCount = intVal(props, "CycleCount") ?? 0
        let designCycleCount = intVal(props, "DesignCycleCount9C") ?? 1000

        let designCapacity = intVal(props, "DesignCapacity") ?? intVal(batteryData, "DesignCapacity") ?? 0
        let nominalCapacity = intVal(props, "NominalChargeCapacity") ?? intVal(batteryData, "NominalChargeCapacity") ?? 0
        let rawMaxCapacity = intVal(props, "AppleRawMaxCapacity") ?? intVal(batteryData, "AppleRawMaxCapacity") ?? intVal(batteryData, "FullChargeCapacity") ?? nominalCapacity
        let rawCurrentCapacity = intVal(props, "AppleRawCurrentCapacity") ?? intVal(batteryData, "AppleRawCurrentCapacity") ?? intVal(batteryData, "RemainingCapacity") ?? 0

        let voltageMV = intVal(props, "Voltage") ?? 0
        let amperageMA = intVal(props, "InstantAmperage") ?? intVal(props, "Amperage") ?? 0

        // Power telemetry (milliwatts -> watts)
        let systemLoadMW = intVal(powerTelemetry, "SystemLoad")
        let batteryPowerMW = intVal(powerTelemetry, "BatteryPower") ?? intVal(batteryData, "BatteryPower")
        let systemPowerInMW = intVal(powerTelemetry, "SystemPowerIn")

        let computedBatteryWatts = (Double(voltageMV) * Double(amperageMA)) / 1_000_000.0
        let batteryPowerWatts: Double
        if let bp = batteryPowerMW, abs(bp) < 500_000 {
            let w = Double(bp) / 1000.0
            batteryPowerWatts = amperageMA < 0 && w > 0 ? -w : w
        } else {
            batteryPowerWatts = computedBatteryWatts
        }

        let adapterInputWatts = (systemPowerInMW.map { Double(max(0, $0)) / 1000.0 }) ?? 0.0
        let systemLoadWatts: Double
        if let sl = systemLoadMW, sl >= 0, sl < 500_000 {
            systemLoadWatts = Double(sl) / 1000.0
        } else {
            systemLoadWatts = max(0.0, adapterInputWatts - batteryPowerWatts)
        }

        let adapterWatts = intVal(adapterDetails, "Watts") ?? 0
        let adapterName: String
        if isPluggedIn {
            let desc = (adapterDetails["Description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let desc, !desc.isEmpty {
                adapterName = adapterWatts > 0 ? "\(adapterWatts)W \(desc.uppercased())" : desc
            } else {
                adapterName = adapterWatts > 0 ? "\(adapterWatts)W Power Adapter" : "AC Power"
            }
        } else {
            adapterName = "Battery"
        }

        // Time remaining
        let rawTimeRemaining: Int?
        if isCharging {
            let ttf = intVal(props, "AvgTimeToFull") ?? intVal(props, "TimeRemaining")
            rawTimeRemaining = (ttf != nil && ttf! > 0 && ttf! < 65535) ? ttf : nil
        } else if !isPluggedIn {
            let tte = intVal(props, "AvgTimeToEmpty") ?? intVal(props, "TimeRemaining")
            rawTimeRemaining = (tte != nil && tte! > 0 && tte! < 65535) ? tte : nil
        } else {
            rawTimeRemaining = nil
        }

        // Temperature: try AppleSmartBattery first, then AppleSMC TB0T/TB1T/TB2T
        var tempC: Double? = nil
        if let rawTemp = intVal(props, "VirtualTemperature") ?? intVal(props, "Temperature") ?? intVal(batteryData, "Temperature") {
            let asCentiC = Double(rawTemp) / 100.0
            if asCentiC > 0.0 && asCentiC < 95.0 {
                tempC = asCentiC
            } else {
                let asDeciK = (Double(rawTemp) / 10.0) - 273.15
                if asDeciK > 0.0 && asDeciK < 95.0 {
                    tempC = asDeciK
                }
            }
        }
        if tempC == nil {
            tempC = smcReader.readBatteryTemperatureCelsius()
        }

        // Service recommended (Apple criteria)
        let permFail = intVal(props, "PermanentFailureStatus") ?? 0
        let healthBasis = nominalCapacity > 0 ? nominalCapacity : rawMaxCapacity
        let healthPct = designCapacity > 0 ? (Double(healthBasis) / Double(designCapacity)) * 100.0 : 100.0
        let serviceRecommended = (permFail != 0) || (healthPct < 80.0) || (cycleCount >= designCycleCount)
        let conditionLabel = serviceRecommended ? "Service Recommended" : "Normal"

        let serial = props["Serial"] as? String

        return BatterySnapshot(
            percentage: percentage,
            isCharging: isCharging,
            isPluggedIn: isPluggedIn,
            fullyCharged: fullyCharged,
            cycleCount: cycleCount,
            designCycleCount: designCycleCount,
            designCapacityMAh: designCapacity,
            nominalCapacityMAh: nominalCapacity,
            rawMaxCapacityMAh: rawMaxCapacity,
            rawCurrentCapacityMAh: rawCurrentCapacity,
            temperatureC: tempC,
            voltageMV: voltageMV,
            amperageMA: amperageMA,
            systemLoadWatts: systemLoadWatts,
            batteryPowerWatts: batteryPowerWatts,
            adapterWatts: adapterWatts,
            adapterInputWatts: adapterInputWatts,
            timeRemainingMinutes: rawTimeRemaining,
            serviceRecommended: serviceRecommended,
            conditionLabel: conditionLabel,
            adapterName: adapterName,
            serialNumber: serial,
            updatedAt: Date()
        )
    }
}
