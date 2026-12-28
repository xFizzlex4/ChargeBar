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
    public func scanDevices(macBattery: BatterySnapshot, includeDetailedScans: Bool = true, controllers: [GameControllerReading] = []) async -> DeviceScanResult {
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
                    // normalizeName strips " case", so the separate accps "... Case" entry
                    // matches too. Prefer the earbuds entry, and never let dictionary order
                    // decide which one absorbs the per-bud levels.
                    let matches = byName.keys.filter { key in
                        guard let ex = byName[key] else { return false }
                        let normEx = self.normalizeName(ex.name)
                        return normEx == normBT || normEx.hasPrefix(normBT) || normBT.hasPrefix(normEx)
                    }.sorted { a, b in
                        let aCase = byName[a]?.category == .airPodsCase
                        let bCase = byName[b]?.category == .airPodsCase
                        if aCase != bCase { return !aCase }
                        return a < b
                    }
                    if let existingKey = matches.first, var existing = byName[existingKey] {
                        existing.subLevels = bt.subLevels ?? existing.subLevels
                        if bt.percentage >= 0 {
                            existing.percentage = bt.percentage
                        }
                        if self.isMoreSpecific(bt.category, than: existing.category) {
                            existing.category = bt.category
                        }
                        // pmset only lists accessories that are present, so a merged accps
                        // entry keeps isConnected = true even when system_profiler files the
                        // AirPods under device_not_connected while they sit idle in the case.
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
                    let normH = self.normalizeName(h.name)
                    if let key = byName.first(where: { $0.key != "mac-internal" && self.normalizeName($0.value.name) == normH })?.key {
                        // Keep the existing entry, but upgrade to a more specific peripheral
                        // category and fill in a missing battery reading from the HID service.
                        var existing = byName[key]!
                        if self.isMoreSpecific(h.category, than: existing.category) { existing.category = h.category }
                        if existing.percentage <= 0 && h.percentage > 0 { existing.percentage = h.percentage }
                        byName[key] = existing
                    } else {
                        byName[h.id] = h
                    }
                }

                // 4b. Game controllers (GameController.framework + HID registry fallback)
                for c in controllers {
                    let normC = self.normalizeName(c.name)
                    for (key, dev) in byName where key != "mac-internal" {
                        let n = self.normalizeName(dev.name)
                        let sameFamily = dev.isGameController || dev.category == .other
                        if sameFamily && (n == normC || n.contains(normC) || normC.contains(n) || (c.category != .gameController && dev.isGameController && self.familyMatches(n, c.category))) {
                            byName.removeValue(forKey: key)
                        }
                    }
                    let id = "controller-" + normC
                    byName[id] = DeviceBattery(
                        id: id,
                        name: c.name,
                        category: c.category,
                        percentage: c.percentage,
                        isCharging: c.isCharging,
                        isConnected: true
                    )
                }

                // 4c. Background scans skip system_profiler, so fold a standalone pmset
                // "... Case" entry into its AirPods entry here. Pure in-memory, no extra I/O.
                for (caseKey, caseDev) in byName where caseDev.category == .airPodsCase {
                    let normCase = self.normalizeName(caseDev.name)
                    guard let apKey = byName.first(where: { $0.value.category == .airPods && self.normalizeName($0.value.name) == normCase })?.key,
                          var ap = byName[apKey] else { continue }
                    if ap.subLevels?.chargingCase == nil {
                        var sub = ap.subLevels ?? DeviceSubLevels(left: nil, right: nil, chargingCase: nil)
                        sub.chargingCase = caseDev.percentage
                        ap.subLevels = sub
                        byName[apKey] = ap
                    }
                    byName.removeValue(forKey: caseKey)
                }

                // 5. Wired iOS devices via libimobiledevice (if installed)
                #if MAS
                let (wiredDevices, wiredStatus): ([DeviceBattery], String) = ([], "")
                #else
                let (wiredDevices, wiredStatus) = self.cachedOrFreshiOSDevices(fresh: includeDetailedScans)
                #endif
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
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return nil
        }

        // Drain stdout concurrently so outputs >64KB (e.g. system_profiler JSON) never deadlock the pipe buffer.
        final class DataBox: @unchecked Sendable { var data = Data() }
        let box = DataBox()
        let readDone = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            box.data = pipe.fileHandleForReading.readDataToEndOfFile()
            readDone.signal()
        }

        let deadline = Date().addingTimeInterval(timeout)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning {
            proc.terminate()
            _ = readDone.wait(timeout: .now() + 0.5)
            return nil
        }
        _ = readDone.wait(timeout: .now() + 1.0)
        // pmset writes curly apostrophes in device names as Mac Roman 0xD5,
        // which is not valid UTF-8. Fall back so accessory lines are not silently dropped.
        return String(data: box.data, encoding: .utf8) ?? String(data: box.data, encoding: .macOSRoman)
    }

    /// Parses "0x068E" style ID strings from system_profiler.
    private static func hexID(_ value: Any?) -> Int? {
        guard var s = (value as? String)?.lowercased() else { return (value as? NSNumber)?.intValue }
        if s.hasPrefix("0x") { s.removeFirst(2) }
        return Int(s, radix: 16)
    }

    private func isMoreSpecific(_ candidate: DeviceCategory, than current: DeviceCategory) -> Bool {
        if current == .other && candidate != .other { return true }
        if candidate.usesCustomGlyph && !current.usesCustomGlyph { return true }
        return false
    }

    private func categorize(_ name: String, vendorID: Int? = nil, productID: Int? = nil) -> DeviceCategory {
        let lower = name.lowercased()

        // 1. Exact VID/PID classification first (works even when the user renamed the device).
        if let vid = vendorID, let pid = productID {
            switch (vid, pid) {
            case (0x068E, 0x00BA): return .razerBasilisk
            // Logitech Bluetooth Keyboards
            case (0x046D, 0xB378), (0x046D, 0xB380), (0x046D, 0xB37C): return .logitechMXKeysS
            case (0x046D, 0xB367), (0x046D, 0xB36D): return .logitechMXMechanicalMini
            case (0x046D, 0xB369), (0x046D, 0xB36A), (0x046D, 0xB36E): return .logitechMXKeysMini
            // Logitech Bluetooth Mice
            case (0x046D, 0xB042), (0x046D, 0xB048): return .logitechMXMaster4
            case (0x046D, 0xB037), (0x046D, 0xB038): return .logitechMXAnywhere3S
            case (0x046D, 0xB036): return .logitechPebbleMouse2
            case (0x046D, 0xB031), (0x046D, 0xB033): return .logitechLift
            // NuPhy & Keychron
            case (0x19F5, 0x1028), (0x19F5, 0x102A), (0x19F5, 0x3245): return .nuphyAir75V3
            case (0x3434, 0xD036): return .keychronM3Mini
            // Third-party Bluetooth Gaming Controllers
            case (0x2DC8, 0x6009): return .eightBitDoPro3
            case (0x2DC8, 0x6003), (0x2DC8, 0x6006), (0x2DC8, 0x6103): return .eightBitDoPro2
            case (0x2DC8, 0x6001), (0x2DC8, 0x6101): return .eightBitDoSN30Pro
            case (0x3537, 0x1041): return .gameSirNovaLite
            case (0x1038, 0x1420), (0x0111, 0x1420): return .steelSeriesNimbusPlus
            // Apple / Mac Keyboards & Mice (BT SIG 0x004C and USB-IF 0x05AC)
            case (0x05AC, 0x022C), (0x05AC, 0x022D), (0x05AC, 0x022E),
                 (0x05AC, 0x0239), (0x05AC, 0x023A), (0x05AC, 0x023B),
                 (0x05AC, 0x0255), (0x05AC, 0x0256), (0x05AC, 0x0257):
                return .appleWirelessKeyboardA1255
            case (0x004C, 0x0267), (0x05AC, 0x0267): return .magicKeyboardLightning
            case (0x004C, 0x026C), (0x05AC, 0x026C): return .magicKeyboardNumpad
            case (0x004C, 0x029C), (0x004C, 0x0320), (0x05AC, 0x029C), (0x05AC, 0x0320):
                return .magicKeyboardLock
            case (0x004C, 0x029A), (0x004C, 0x0321), (0x05AC, 0x029A), (0x05AC, 0x0321):
                return .magicKeyboardTouchID
            case (0x004C, 0x029F), (0x004C, 0x0322), (0x05AC, 0x029F), (0x05AC, 0x0322):
                return .magicKeyboardTouchIDNumpad
            case (0x05AC, 0x030C): return .appleMightyMouse
            case (0x05AC, 0x030D), (0x004C, 0x0269), (0x004C, 0x0323): return .mouse
            default: break
            }
        }

        // 2. Name-based specific peripheral matches
        if lower.contains("airpods") && lower.contains("case") { return .airPodsCase }
        if lower.contains("airpods") { return .airPods }
        if lower.contains("beats") { return .beats }
        if lower.contains("iphone") { return .iPhone }
        if lower.contains("ipad") { return .iPad }

        // Mice
        // macOS reports the Basilisk V3 X HyperSpeed over Bluetooth LE as "BSK V3 X HS".
        if lower.contains("basilisk") || lower.contains("bsk v3") || lower.hasPrefix("bsk ") { return .razerBasilisk }
        if lower.contains("mx master 4") { return .logitechMXMaster4 }
        if lower.contains("mx anywhere 3s") { return .logitechMXAnywhere3S }
        if lower.contains("m350s") || lower.contains("pebble mouse 2") { return .logitechPebbleMouse2 }
        if (vendorID == 0x046D && lower.contains("lift")) || lower == "lift" || lower.hasPrefix("lift ") || lower.hasSuffix(" lift") || lower.contains(" lift ") {
            return .logitechLift
        }
        if lower.contains("m3 mini") { return .keychronM3Mini }
        if lower.contains("mighty mouse") { return .appleMightyMouse }

        // Keyboards
        if lower.contains("mx keys s") { return .logitechMXKeysS }
        if lower.contains("mx mechanical mini") { return .logitechMXMechanicalMini }
        if lower.contains("keychron k2") { return .keychronK2 }
        if lower.contains("air75") { return .nuphyAir75V3 }
        if lower.contains("mx keys mini") { return .logitechMXKeysMini }
        if lower == "apple wireless keyboard" || lower.contains("apple wireless keyboard") { return .appleWirelessKeyboardA1016 }

        // Gaming controllers (explicit model names only so mode-spoofed pads never misclassify Sony/Nintendo)
        if lower.contains("8bitdo pro 3") { return .eightBitDoPro3 }
        if lower.contains("8bitdo pro 2") { return .eightBitDoPro2 }
        if lower.contains("sn30 pro") { return .eightBitDoSN30Pro }
        if lower.contains("nova lite") { return .gameSirNovaLite }
        if lower.contains("nimbus+") || lower.contains("nimbus plus") { return .steelSeriesNimbusPlus }
        if lower.contains("dualsense") || lower.contains("dualshock") { return .playstationController }
        if lower.contains("xbox") { return .xboxController }
        if lower.contains("controller") || lower.contains("joy-con") || lower.contains("gamepad") { return .gameController }

        // Generic fallbacks
        if lower.contains("mouse") { return .mouse }
        if lower.contains("keyboard") { return .keyboard }
        if lower.contains("trackpad") { return .trackpad }
        if lower.contains("watch") { return .watch }
        return .other
    }

    private func familyMatches(_ normalizedName: String, _ category: DeviceCategory) -> Bool {
        switch category {
        case .playstationController:
            return normalizedName.contains("dualsense") || normalizedName.contains("dualshock") || normalizedName.contains("wireless controller")
        case .xboxController:
            return normalizedName.contains("xbox")
        default:
            return false
        }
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
            let lowerAfter = afterName.lowercased()
            let isCharging = lowerAfter.contains("charging") && !lowerAfter.contains("discharging") && !lowerAfter.contains("not charging")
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
                        let vid = Self.hexID(props["device_vendorID"])
                        let pid = Self.hexID(props["device_productID"])
                        let cat = categorize(deviceName, vendorID: vid, productID: pid)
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

            // Bluetooth LE HID accessories (Magic devices, Razer mice over Bluetooth, gamepads)
            // publish their level as BatteryPercent on this service. Some stacks only mirror it
            // as BatteryPercentSingle, so accept that as a fallback.
            guard let pctNum = (props["BatteryPercent"] as? NSNumber) ?? (props["BatteryPercentSingle"] as? NSNumber) else { continue }
            let pct = pctNum.intValue
            let name = (props["Product"] as? String) ?? "HID Device"
            let vid = (props["VendorID"] as? NSNumber)?.intValue
            let pid = (props["ProductID"] as? NSNumber)?.intValue
            let cat = categorize(name, vendorID: vid, productID: pid)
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

    #if !MAS
    private struct iOSScanCache {
        var devices: [DeviceBattery] = []
        var status: String = ""
        var scannedAt: Date?
        /// Last successful reading per UDID, kept briefly when a listed device stops answering.
        var lastGood: [String: (device: DeviceBattery, udid: String, at: Date)] = [:]
    }

    private let iosCacheLock = NSLock()
    private var iosCache = iOSScanCache()
    /// Background widget refreshes re-scan iOS devices at most this often.
    private static let iosBackgroundRefreshInterval: TimeInterval = 300
    private static let iosStaleReadingTTL: TimeInterval = 15 * 60
    private static let iosCommandTimeout: TimeInterval = 2.8
    private static let iosSetupHint = "Plug in over USB, or enable \"Show this iPhone when on Wi-Fi\" in Finder once for wireless battery & health."

    /// Detailed scans (Devices tab open, manual refresh) always query USB and Wi-Fi fresh.
    /// Background scans reuse the cached result until it is 5 minutes old, so the
    /// 60-second widget refresh does not wake a Wi-Fi iPhone every minute.
    private func cachedOrFreshiOSDevices(fresh: Bool) -> ([DeviceBattery], String) {
        iosCacheLock.lock()
        let cached = iosCache
        iosCacheLock.unlock()

        if !fresh, let at = cached.scannedAt,
           Date().timeIntervalSince(at) < Self.iosBackgroundRefreshInterval {
            return (cached.devices, cached.status)
        }

        let result = scanWirediOSDevices(previous: cached)
        iosCacheLock.lock()
        iosCache = result
        iosCacheLock.unlock()
        return (result.devices, result.status)
    }

    private static func parseUDIDs(_ output: String?) -> [String] {
        guard let output else { return [] }
        var seen = Set<String>()
        var ids: [String] = []
        for line in output.components(separatedBy: .newlines) {
            let id = line.trimmingCharacters(in: .whitespaces)
            // UDIDs are hex plus dashes; skip stray log lines.
            guard id.count >= 8, id.allSatisfy({ $0.isHexDigit || $0 == "-" }), !seen.contains(id) else { continue }
            seen.insert(id)
            ids.append(id)
        }
        return ids
    }

    private func scanWirediOSDevices(previous: iOSScanCache) -> iOSScanCache {
        let now = Date()
        let idPaths = ["/opt/homebrew/bin/idevice_id", "/usr/local/bin/idevice_id"]
        let infoPaths = ["/opt/homebrew/bin/ideviceinfo", "/usr/local/bin/ideviceinfo"]
        let diagPaths = ["/opt/homebrew/bin/idevicediagnostics", "/usr/local/bin/idevicediagnostics"]
        guard let infoBin = infoPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return iOSScanCache(devices: [], status: "Install libimobiledevice (brew install libimobiledevice) for iPhone and iPad battery health over USB or Wi-Fi.", scannedAt: now)
        }
        let diagBin = diagPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
        let idBin = idPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) })

        // (udid, isNetwork). USB wins when the same device shows up on both.
        var targets: [(udid: String?, network: Bool)] = []
        if let idBin {
            let usbOut = runProcess(idBin, arguments: ["-l"], timeout: Self.iosCommandTimeout)
            let netOut = runProcess(idBin, arguments: ["-n"], timeout: Self.iosCommandTimeout)
            if usbOut == nil && netOut == nil {
                // Discovery itself failed or timed out. Keep the previous result briefly.
                if let at = previous.scannedAt, now.timeIntervalSince(at) < Self.iosStaleReadingTTL {
                    var kept = previous
                    kept.scannedAt = now
                    return kept
                }
                return iOSScanCache(devices: [], status: Self.iosSetupHint, scannedAt: now)
            }
            let usb = Self.parseUDIDs(usbOut)
            let net = Self.parseUDIDs(netOut).filter { !usb.contains($0) }
            targets = usb.map { ($0, false) } + net.map { ($0, true) }
        } else {
            // No idevice_id: fall back to the first USB device, as before.
            targets = [(nil, false)]
        }

        func extract(_ text: String, key: String) -> String? {
            for line in text.components(separatedBy: .newlines) {
                if line.hasPrefix("\(key):") {
                    return line.dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces)
                }
            }
            return nil
        }

        var devices: [DeviceBattery] = []
        var labels: [String] = []
        var lastGood: [String: (device: DeviceBattery, udid: String, at: Date)] = [:]
        var usedIDs = Set<String>()

        for target in targets {
            var base: [String] = []
            if target.network { base.append("-n") }
            if let udid = target.udid { base += ["-u", udid] }
            let cacheKey = target.udid ?? "usb-default"

            let basicOut = runProcess(infoBin, arguments: base, timeout: Self.iosCommandTimeout) ?? ""
            let battOut = basicOut.isEmpty ? "" : (runProcess(infoBin, arguments: base + ["-q", "com.apple.mobile.battery"], timeout: Self.iosCommandTimeout) ?? "")
            guard !basicOut.isEmpty, let pct = Int(extract(battOut, key: "BatteryCurrentCapacity") ?? "") else {
                // Listed (often from the Bonjour cache) but asleep, locked, or out of range.
                if let old = previous.lastGood[cacheKey], now.timeIntervalSince(old.at) < Self.iosStaleReadingTTL,
                   !usedIDs.contains(old.device.id) {
                    usedIDs.insert(old.device.id)
                    devices.append(old.device)
                    lastGood[cacheKey] = old
                    labels.append("\(old.device.name) (\(target.network ? "Wi-Fi" : "USB"), last reading)")
                }
                continue
            }

            let name = extract(basicOut, key: "DeviceName") ?? "iOS Device"
            let productType = extract(basicOut, key: "ProductType") ?? ""
            let cat: DeviceCategory = productType.lowercased().contains("ipad") ? .iPad : .iPhone
            let isCharging = (extract(battOut, key: "BatteryIsCharging") ?? "").lowercased() == "true"

            var health: WiredDeviceHealth? = nil
            if let diagBin,
               let xmlOut = runProcess(diagBin, arguments: base + ["ioregentry", "AppleSmartBattery"], timeout: Self.iosCommandTimeout),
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
            if health == nil, let old = previous.lastGood[cacheKey]?.device.wiredHealth {
                health = old
            }

            var id = "wired-ios-\(normalizeName(name))"
            if usedIDs.contains(id), let udid = target.udid { id += "-\(udid.suffix(6).lowercased())" }
            usedIDs.insert(id)
            let dev = DeviceBattery(
                id: id,
                name: name,
                category: cat,
                percentage: pct,
                isCharging: isCharging,
                isConnected: true,
                wiredHealth: health
            )
            devices.append(dev)
            lastGood[cacheKey] = (dev, cacheKey, now)
            labels.append("\(name) (\(target.network ? "Wi-Fi" : "USB"))")
        }

        let status = labels.isEmpty ? Self.iosSetupHint : "Connected: " + labels.joined(separator: ", ")
        return iOSScanCache(devices: devices, status: status, scannedAt: now, lastGood: lastGood)
    }
    #endif
}
