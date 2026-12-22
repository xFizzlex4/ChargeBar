import Foundation
import IOKit
import IOKit.ps

#if !MAS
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

    private struct CachedKeyInfo {
        var dataSize: UInt32
        var dataType: UInt32
    }
    private static let fltTypeCode: UInt32 = 0x666C7420 // "flt "
    private static let pstrKeyCode: UInt32 = 0x50535452 // "PSTR"
    private var keyInfoCache: [UInt32: CachedKeyInfo] = [:]
    private var cachedPSTRInfo: CachedKeyInfo?

    /// Ultra-fast zero-allocation read of SMC "PSTR" (system total power in watts).
    public func readPSTRWatts() -> Double? {
        guard connection != 0 else { return nil }
        let info: CachedKeyInfo
        if let cached = cachedPSTRInfo {
            info = cached
        } else {
            var infoInput = SMCKeyData()
            infoInput.key = Self.pstrKeyCode
            infoInput.data8 = Self.kSMCCmdReadKeyInfo
            let (kr, infoOut) = callSMC(&infoInput)
            guard kr == kIOReturnSuccess, infoOut.result == 0, infoOut.keyInfo.dataSize >= 4,
                  infoOut.keyInfo.dataType == Self.fltTypeCode else { return nil }
            info = CachedKeyInfo(dataSize: infoOut.keyInfo.dataSize, dataType: infoOut.keyInfo.dataType)
            cachedPSTRInfo = info
        }

        var readInput = SMCKeyData()
        readInput.key = Self.pstrKeyCode
        readInput.keyInfo.dataSize = info.dataSize
        readInput.data8 = Self.kSMCCmdReadBytes
        let (kr2, readOut) = callSMC(&readInput)
        guard kr2 == kIOReturnSuccess, readOut.result == 0 else { return nil }

        let bits = UInt32(readOut.bytes.0)
            | (UInt32(readOut.bytes.1) << 8)
            | (UInt32(readOut.bytes.2) << 16)
            | (UInt32(readOut.bytes.3) << 24)
        let value = Double(Float(bitPattern: bits))
        guard value.isFinite, value > 0, value < 1000 else { return nil }
        return value
    }

    /// Reads a 4-byte "flt " SMC key (for example PSTR, system total power in watts).
    /// Key info is cached so each read costs a single SMC call after the first.
    public func readFloatKey(_ key: String) -> Double? {
        guard connection != 0 else { return nil }
        let code = fourCharCode(key)

        let info: CachedKeyInfo
        if let cached = keyInfoCache[code] {
            info = cached
        } else {
            var infoInput = SMCKeyData()
            infoInput.key = code
            infoInput.data8 = Self.kSMCCmdReadKeyInfo
            let (kr, infoOut) = callSMC(&infoInput)
            guard kr == kIOReturnSuccess, infoOut.result == 0, infoOut.keyInfo.dataSize > 0 else { return nil }
            info = CachedKeyInfo(dataSize: infoOut.keyInfo.dataSize, dataType: infoOut.keyInfo.dataType)
            keyInfoCache[code] = info
        }
        guard info.dataType == Self.fltTypeCode, info.dataSize >= 4 else { return nil }

        var readInput = SMCKeyData()
        readInput.key = code
        readInput.keyInfo.dataSize = info.dataSize
        readInput.data8 = Self.kSMCCmdReadBytes
        let (kr2, readOut) = callSMC(&readInput)
        guard kr2 == kIOReturnSuccess, readOut.result == 0 else { return nil }

        let bits = UInt32(readOut.bytes.0)
            | (UInt32(readOut.bytes.1) << 8)
            | (UInt32(readOut.bytes.2) << 16)
            | (UInt32(readOut.bytes.3) << 24)
        let value = Double(Float(bitPattern: bits))
        guard value.isFinite, value >= 0, value < 1000 else { return nil }
        return value
    }

    public func readBatteryTemperatureCelsius() -> Double? {
        let keys = ["TB0T", "TB1T", "TB2T"]
        let readings = keys.compactMap { readTemperatureCelsius(key: $0) }
        guard !readings.isEmpty else { return nil }
        return readings.reduce(0, +) / Double(readings.count)
    }
}

#endif

// MARK: - IOKit AppleSmartBattery Reader

/// Small, cheap reading used by the fast menu bar timer.
public struct LivePowerReading: Equatable, Sendable {
    public var percentage: Int
    public var isCharging: Bool
    public var isPluggedIn: Bool
    public var fullyCharged: Bool
    public var systemLoadWatts: Double
    public var batteryPowerWatts: Double
}

public final class IOKitBatteryReader {
    #if !MAS
    private let smcReader = ReadOnlySMCReader()
    #endif
    /// AppleSmartBattery registry entry, looked up once and reused for every read.
    private var batteryService: io_service_t = 0
    private var powerSourceRunLoopSource: CFRunLoopSource?
    private var powerSourceCallbackBox: Unmanaged<AnyObject>?

    private final class CallbackBox {
        let handler: () -> Void
        init(_ handler: @escaping () -> Void) { self.handler = handler }
    }

    public init() {}

    deinit {
        stopPowerSourceNotifications()
        if batteryService != 0 {
            IOObjectRelease(batteryService)
        }
    }

    /// Subscribes to macOS IOPS power-source change notifications on the main run loop
    /// so battery percentage, charging, and plug-in transitions update immediately without polling.
    public func startPowerSourceNotifications(onChange: @escaping () -> Void) {
        stopPowerSourceNotifications()
        let box = Unmanaged<AnyObject>.passRetained(CallbackBox(onChange))
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let wrapper = Unmanaged<AnyObject>.fromOpaque(context).takeUnretainedValue() as? CallbackBox
            wrapper?.handler()
        }
        if let source = IOPSNotificationCreateRunLoopSource(callback, box.toOpaque())?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            powerSourceRunLoopSource = source
            powerSourceCallbackBox = box
        } else {
            box.release()
        }
    }

    public func stopPowerSourceNotifications() {
        if let source = powerSourceRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            powerSourceRunLoopSource = nil
        }
        if let box = powerSourceCallbackBox {
            box.release()
            powerSourceCallbackBox = nil
        }
    }

    private func batteryRegistryEntry() -> io_service_t {
        if batteryService == 0 {
            batteryService = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        }
        return batteryService
    }

    /// Live system power draw. Direct builds read the SMC PSTR key, which updates continuously.
    /// Sandboxed MAS builds cannot open AppleSMC, so they read PowerTelemetryData SystemLoad
    /// from the read-only AppleSmartBattery registry entry instead.
    public func readSystemPowerWatts() -> Double? {
        #if MAS
        let service = batteryRegistryEntry()
        guard service != 0, let props = registryProperties(service),
              let telemetry = props["PowerTelemetryData"] as? [String: Any],
              let load = (telemetry["SystemLoad"] as? NSNumber)?.intValue,
              load > 0, load < 500_000 else { return nil }
        return Double(load) / 1000.0
        #else
        smcReader.readPSTRWatts()
        #endif
    }

    private func registryProperties(_ service: io_service_t) -> [String: Any]? {
        var propsRef: Unmanaged<CFMutableDictionary>?
        let kr = IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0)
        if kr == kIOReturnSuccess, let props = propsRef?.takeRetainedValue() as? [String: Any] {
            return props
        }
        return nil
    }

    /// Fast path: one registry property read plus one SMC PSTR read. No subprocesses.
    public func readLivePower() -> LivePowerReading? {
        var service = batteryRegistryEntry()
        guard service != 0 else { return nil }
        var props = registryProperties(service)
        if props == nil {
            // Battery entry may have been re-published; look it up again once.
            IOObjectRelease(service)
            batteryService = 0
            service = batteryRegistryEntry()
            guard service != 0 else { return nil }
            props = registryProperties(service)
        }
        guard let props else { return nil }

        let batteryData = props["BatteryData"] as? [String: Any] ?? [:]
        let powerTelemetry = props["PowerTelemetryData"] as? [String: Any] ?? [:]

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

        let voltageMV = intVal(props, "Voltage") ?? 0
        let amperageMA = intVal(props, "InstantAmperage") ?? intVal(props, "Amperage") ?? 0
        let batteryPowerMW = intVal(powerTelemetry, "BatteryPower") ?? intVal(batteryData, "BatteryPower")
        let batteryPowerWatts: Double
        if let bp = batteryPowerMW, abs(bp) < 500_000 {
            let w = Double(bp) / 1000.0
            batteryPowerWatts = amperageMA < 0 && w > 0 ? -w : w
        } else {
            batteryPowerWatts = (Double(voltageMV) * Double(amperageMA)) / 1_000_000.0
        }

        let watts: Double
        #if !MAS
        if let pstr = readSystemPowerWatts() {
            watts = pstr
        } else if let sl = intVal(powerTelemetry, "SystemLoad"), sl >= 0, sl < 500_000 {
            watts = Double(sl) / 1000.0
        } else {
            watts = abs(batteryPowerWatts)
        }
        #else
        if let sl = intVal(powerTelemetry, "SystemLoad"), sl > 0, sl < 500_000 {
            watts = Double(sl) / 1000.0
        } else {
            watts = abs(batteryPowerWatts)
        }
        #endif

        return LivePowerReading(
            percentage: percentage,
            isCharging: isCharging,
            isPluggedIn: isPluggedIn,
            fullyCharged: fullyCharged,
            systemLoadWatts: watts,
            batteryPowerWatts: batteryPowerWatts
        )
    }

    public func readSnapshot() -> BatterySnapshot {
        var service = batteryRegistryEntry()
        guard service != 0 else { return Self.desktopPlaceholder() }
        var maybeProps = registryProperties(service)
        if maybeProps == nil {
            IOObjectRelease(service)
            batteryService = 0
            service = batteryRegistryEntry()
            guard service != 0 else { return Self.desktopPlaceholder() }
            maybeProps = registryProperties(service)
        }
        guard let props = maybeProps else {
            return Self.desktopPlaceholder()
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
        #if !MAS
        if let pstr = readSystemPowerWatts() {
            systemLoadWatts = pstr
        } else if let sl = systemLoadMW, sl >= 0, sl < 500_000 {
            systemLoadWatts = Double(sl) / 1000.0
        } else {
            systemLoadWatts = max(0.0, adapterInputWatts - batteryPowerWatts)
        }
        #else
        if let sl = systemLoadMW, sl >= 0, sl < 500_000 {
            systemLoadWatts = Double(sl) / 1000.0
        } else {
            systemLoadWatts = max(0.0, adapterInputWatts - batteryPowerWatts)
        }
        #endif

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
        #if !MAS
        if tempC == nil {
            tempC = smcReader.readBatteryTemperatureCelsius()
        }
        #endif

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
            updatedAt: Date(),
            adapterVoltageMV: isPluggedIn ? intVal(adapterDetails, "AdapterVoltage") : nil,
            adapterCurrentMA: isPluggedIn ? intVal(adapterDetails, "Current") : nil,
            hasInternalBattery: props["BatteryInstalled"] == nil ? true : boolVal(props, "BatteryInstalled")
        )
    }

    /// Desktop Macs have no AppleSmartBattery. Report "no internal battery" instead of fake numbers.
    private static func desktopPlaceholder() -> BatterySnapshot {
        var snap = BatterySnapshot.placeholder
        snap.percentage = 0
        snap.designCapacityMAh = 0
        snap.nominalCapacityMAh = 0
        snap.rawMaxCapacityMAh = 0
        snap.rawCurrentCapacityMAh = 0
        snap.temperatureC = nil
        snap.cycleCount = 0
        snap.timeRemainingMinutes = nil
        snap.conditionLabel = "No Internal Battery"
        snap.adapterName = "AC Power"
        snap.isPluggedIn = true
        snap.hasInternalBattery = false
        snap.serialNumber = nil
        return snap
    }
}
