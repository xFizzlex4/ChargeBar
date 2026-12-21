import Foundation
import IOKit

public struct DeviceScanResult: Sendable {
    public var devices: [DeviceBattery]
    public var wirediOSStatus: String
}

public final class DeviceBatteryMonitor: @unchecked Sendable {
    public init() {}

    /// - Parameter includeDetailedScans: when false, skips `system_profiler SPBluetoothDataType`
    ///   and the libimobiledevice tools, leaving only `pmset -g accps` and in-process IOHID reads.
    public func scanDevices(macBattery: BatterySnapshot, includeDetailedScans: Bool = true) async -> DeviceScanResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                var byName: [String: DeviceBattery] = [:]

                // 1. Always include the Mac itself
                let macName = Host.current().localizedName ?? "Mac"
                let macDevice = DeviceBattery(
                    id: "mac-internal",
                    name: macName,
                    category: .mac,
                    percentage: macBattery.percentage,
                    isCharging: macBattery.isCharging,
                    isConnected: true
                )
                byName[macDevice.id] = macDevice

                // 2. Parse pmset -g accps
                let accpsDevices = self.parsePmsetAccps()
                for d in accpsDevices {
                    byName[d.id] = d
                }

                // 3. Parse system_profiler SPBluetoothDataType -json (gets per-bud AirPods L/R/Case)
                let btDevices = includeDetailedScans ? self.parseBluetoothProfiler() : []
                for bt in btDevices {
                    // Merge with any matching accps device by normalized name
                    let normBT = self.normalizeName(bt.name)
                    if let existingKey = byName.keys.first(where: { key in
                        guard let ex = byName[key] else { return false }
                        let normEx = self.normalizeName(ex.name)
                        return normEx == normBT || normEx.hasPrefix(normBT) || normBT.hasPrefix(normEx)
                    }), var existing = byName[existingKey] {
                        existing.subLevels = bt.subLevels ?? existing.subLevels
                        if bt.percentage >= 0 {
                            existing.percentage = bt.percentage
                        }
                        if existing.category == .other {
                            existing.category = bt.category
                        }
                        byName[existingKey] = existing
                    } else {
                        byName[bt.id] = bt
                    }
                }

                // Remove duplicate standalone "... Case" entry if we already merged Case into the AirPods entry
                let airPodsWithCase = byName.values.filter { $0.category == .airPods && $0.subLevels?.chargingCase != nil }
                for ap in airPodsWithCase {
                    let normAP = self.normalizeName(ap.name)
                    for (key, dev) in byName where dev.category == .airPodsCase {
                        if self.normalizeName(dev.name).contains(normAP) {
                            byName.removeValue(forKey: key)
                        }
                    }
                }

                // 4. Parse IOHID AppleDeviceManagementHIDEventService
                let hidDevices = self.parseHIDBatteryDevices()
                for h in hidDevices {
                    if !byName.values.contains(where: { self.normalizeName($0.name) == self.normalizeName(h.name) }) {
                        byName[h.id] = h
                    }
                }

                // 5. Wired iOS devices via libimobiledevice (if installed)
                let (wiredDevices, wiredStatus) = includeDetailedScans
                    ? self.scanWirediOSDevices()
                    : ([], "Plug in over USB and open this tab to read wired iPhone or iPad health")
                for w in wiredDevices {
                    byName[w.id] = w
                }

                // Sort by urgency: lowest reported battery first
                let sorted = byName.values.sorted { lhs, rhs in
                    if lhs.lowestReportedPercentage != rhs.lowestReportedPercentage {
                        return lhs.lowestReportedPercentage < rhs.lowestReportedPercentage
                    }
                    return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
                }

                continuation.resume(returning: DeviceScanResult(devices: sorted, wirediOSStatus: wiredStatus))
            }
        }
    }

    private func normalizeName(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: " case", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func runProcess(_ executable: String, arguments: [String], timeout: TimeInterval = 5.0) -> String? {
        guard FileManager.default.isExecutableFile(atPath: executable) else { return nil }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
        } catch {
            return nil
        }

        let deadline = Date().addingTimeInterval(timeout)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning {
            proc.terminate()
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)
    }

    private func categorize(_ name: String) -> DeviceCategory {
        let lower = name.lowercased()
        if lower.contains("airpods") && lower.contains("case") { return .airPodsCase }
        if lower.contains("airpods") { return .airPods }
        if lower.contains("beats") { return .beats }
        if lower.contains("iphone") { return .iPhone }
        if lower.contains("ipad") { return .iPad }
        if lower.contains("mouse") { return .mouse }
        if lower.contains("keyboard") { return .keyboard }
        if lower.contains("trackpad") { return .trackpad }
        if lower.contains("dualsense") || lower.contains("controller") || lower.contains("xbox") { return .controller }
        if lower.contains("watch") { return .watch }
        return .other
    }

    private func parsePmsetAccps() -> [DeviceBattery] {
        guard let out = runProcess("/usr/bin/pmset", arguments: ["-g", "accps"]) else { return [] }
        var result: [DeviceBattery] = []
        for line in out.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("-"), !trimmed.contains("InternalBattery") else { continue }
            // Example: -AirPods Pro (id=12345678)	80%; charging; 0:00 remaining present: true
            guard let idRange = trimmed.range(of: " (id=") else { continue }
            let rawName = String(trimmed[trimmed.index(after: trimmed.startIndex)..<idRange.lowerBound])
                .trimmingCharacters(in: .whitespaces)
            let afterName = String(trimmed[idRange.upperBound...])
            guard let pctMatch = afterName.range(of: #"\d+%"#, options: .regularExpression) else { continue }
            let pctStr = afterName[pctMatch].dropLast()
            guard let pct = Int(pctStr) else { continue }
            let isCharging = afterName.lowercased().contains("charging") && !afterName.lowercased().contains("discharging")
            let cat = categorize(rawName)
            let id = "accps-\(normalizeName(rawName))-\(cat.rawValue)"
            result.append(DeviceBattery(
                id: id,
                name: rawName,
                category: cat,
                percentage: pct,
                isCharging: isCharging,
                isConnected: true
            ))
        }
        return result
    }

    private func parseBluetoothProfiler() -> [DeviceBattery] {
        guard let out = runProcess("/usr/sbin/system_profiler", arguments: ["SPBluetoothDataType", "-json"], timeout: 8.0),
              let data = out.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let btList = json["SPBluetoothDataType"] as? [[String: Any]] else {
            return []
        }

        var devices: [DeviceBattery] = []
        for controller in btList {
            for sectionKey in ["device_connected", "device_not_connected"] {
                let connected = (sectionKey == "device_connected")
                guard let entries = controller[sectionKey] as? [[String: Any]] else { continue }
                for entry in entries {
                    for (deviceName, value) in entry {
                        guard let props = value as? [String: Any] else { continue }

                        func parsePct(_ key: String) -> Int? {
                            if let s = props[key] as? String {
                                let digits = s.filter(\.isNumber)
                                return Int(digits)
                            }
                            if let n = props[key] as? Int { return n }
                            return nil
                        }

                        let mainPct = parsePct("device_batteryLevelMain")
                        let leftPct = parsePct("device_batteryLevelLeft")
                        let rightPct = parsePct("device_batteryLevelRight")
                        let casePct = parsePct("device_batteryLevelCase")

                        guard mainPct != nil || leftPct != nil || rightPct != nil || casePct != nil else {
                            continue
                        }

                        let subLevels: DeviceSubLevels?
                        if leftPct != nil || rightPct != nil || casePct != nil {
                            subLevels = DeviceSubLevels(left: leftPct, right: rightPct, chargingCase: casePct)
                        } else {
                            subLevels = nil
                        }

                        let primaryPct = mainPct ?? [leftPct, rightPct, casePct].compactMap { $0 }.min() ?? 0
                        let cat = categorize(deviceName)
                        devices.append(DeviceBattery(
                            id: "bt-\(normalizeName(deviceName))",
                            name: deviceName,
                            category: cat,
                            percentage: primaryPct,
                            isCharging: false,
                            isConnected: connected,
                            subLevels: subLevels
                        ))
                    }
                }
            }
        }
        return devices
    }

    private func parseHIDBatteryDevices() -> [DeviceBattery] {
        var iterator: io_iterator_t = 0
        let kr = IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("AppleDeviceManagementHIDEventService"),
            &iterator
        )
        guard kr == kIOReturnSuccess else { return [] }
        defer { IOObjectRelease(iterator) }

        var devices: [DeviceBattery] = []
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            defer {
                IOObjectRelease(entry)
                entry = IOIteratorNext(iterator)
            }
            var propsRef: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(entry, &propsRef, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                  let props = propsRef?.takeRetainedValue() as? [String: Any] else { continue }

            guard let pctNum = props["BatteryPercent"] as? NSNumber else { continue }
            let pct = pctNum.intValue
            let name = (props["Product"] as? String) ?? "HID Device"
            let cat = categorize(name)
            devices.append(DeviceBattery(
                id: "hid-\(normalizeName(name))",
                name: name,
                category: cat,
                percentage: pct,
                isCharging: false,
                isConnected: true
            ))
        }
        return devices
    }

    private func scanWirediOSDevices() -> ([DeviceBattery], String) {
        let infoPaths = ["/opt/homebrew/bin/ideviceinfo", "/usr/local/bin/ideviceinfo"]
        let diagPaths = ["/opt/homebrew/bin/idevicediagnostics", "/usr/local/bin/idevicediagnostics"]
        guard let infoBin = infoPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return ([], "Install libimobiledevice (brew install libimobiledevice) for wired iPhone/iPad battery health.")
        }
        let diagBin = diagPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) })

        guard let basicOut = runProcess(infoBin, arguments: [], timeout: 4.0), !basicOut.isEmpty else {
            return ([], "No wired iPhone or iPad detected over USB.")
        }

        func extract(_ text: String, key: String) -> String? {
            for line in text.components(separatedBy: .newlines) {
                if line.hasPrefix("\(key):") {
                    return line.dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces)
                }
            }
            return nil
        }

        let name = extract(basicOut, key: "DeviceName") ?? "iOS Device"
        let productType = extract(basicOut, key: "ProductType") ?? ""
        let cat: DeviceCategory = productType.lowercased().contains("ipad") ? .iPad : .iPhone

        let battOut = runProcess(infoBin, arguments: ["-q", "com.apple.mobile.battery"], timeout: 4.0) ?? ""
        let pct = Int(extract(battOut, key: "BatteryCurrentCapacity") ?? "") ?? 0
        let isCharging = (extract(battOut, key: "BatteryIsCharging") ?? "").lowercased() == "true"

        var health: WiredDeviceHealth? = nil
        if let diagBin,
           let xmlOut = runProcess(diagBin, arguments: ["ioregentry", "AppleSmartBattery"], timeout: 5.0),
           let data = xmlOut.data(using: .utf8),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let ioReg = plist["IORegistry"] as? [String: Any] {
            let cycles = (ioReg["CycleCount"] as? NSNumber)?.intValue ?? 0
            let design = (ioReg["DesignCapacity"] as? NSNumber)?.intValue ?? 0
            let nomMax = (ioReg["NominalChargeCapacity"] as? NSNumber)?.intValue ?? 0
            let rawTemp = (ioReg["Temperature"] as? NSNumber)?.intValue
            let tempC = rawTemp.map { Double($0) / 100.0 }
            let healthPct = design > 0 ? min(100.0, (Double(nomMax) / Double(design)) * 100.0) : 100.0
            health = WiredDeviceHealth(
                cycleCount: cycles,
                healthPercent: healthPct,
                temperatureC: tempC,
                designCapacityMAh: design,
                nominalMaxCapacityMAh: nomMax
            )
        }

        let dev = DeviceBattery(
            id: "wired-ios-\(normalizeName(name))",
            name: name,
            category: cat,
            percentage: pct,
            isCharging: isCharging,
            isConnected: true,
            wiredHealth: health
        )
        return ([dev], "Connected via USB: \(name)")
    }
}
