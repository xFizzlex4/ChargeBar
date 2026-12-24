import Foundation
import GameController
import IOKit
import IOKit.hid

/// A game controller battery reading from GameController.framework or the HID registry.
public struct GameControllerReading: Sendable, Equatable {
    public var key: String
    public var name: String
    public var category: DeviceCategory
    /// 0...100, or -1 when the controller is connected but has not reported a level yet.
    public var percentage: Int
    public var isCharging: Bool
    public var serial: String?

    public init(key: String, name: String, category: DeviceCategory, percentage: Int, isCharging: Bool, serial: String? = nil) {
        self.key = key
        self.name = name
        self.category = category
        self.percentage = percentage
        self.isCharging = isCharging
        self.serial = serial
    }
}

public enum GameControllerClassifier {
    public static let sonyVendor = 0x054C
    public static let microsoftVendor = 0x045E
    public static let nintendoVendor = 0x057E
    public static let eightBitDoVendor = 0x2DC8
    public static let gameSirVendor = 0x3537
    public static let steelSeriesVendor = 0x1038
    public static let steelSeriesLegacyVendor = 0x0111

    public static let knownVendors: Set<Int> = [
        sonyVendor, microsoftVendor, nintendoVendor,
        eightBitDoVendor, gameSirVendor, steelSeriesVendor, steelSeriesLegacyVendor
    ]

    /// Maps a controller to a device category and a clean model name.
    public static func classify(productCategory: String?, vendorName: String?, vendorID: Int?, productID: Int?) -> (DeviceCategory, String)? {
        let pc = (productCategory ?? "").lowercased()
        let vn = (vendorName ?? "").lowercased()

        // Explicit third-party controllers (VID/PID or unambiguous model name only;
        // never match generic "Wireless Controller" or "Pro Controller" so Sony/Nintendo pads stay exact).
        if (vendorID == eightBitDoVendor && productID == 0x6009) || pc.contains("8bitdo pro 3") || vn.contains("8bitdo pro 3") {
            return (.eightBitDoPro3, "8BitDo Pro 3")
        }
        if (vendorID == eightBitDoVendor && (productID == 0x6003 || productID == 0x6006 || productID == 0x6103)) || pc.contains("8bitdo pro 2") || vn.contains("8bitdo pro 2") {
            return (.eightBitDoPro2, "8BitDo Pro 2")
        }
        if (vendorID == eightBitDoVendor && (productID == 0x6001 || productID == 0x6101)) || pc.contains("sn30 pro") || vn.contains("sn30 pro") {
            return (.eightBitDoSN30Pro, "8BitDo SN30 Pro")
        }
        if (vendorID == gameSirVendor && productID == 0x1041) || pc.contains("nova lite") || vn.contains("nova lite") {
            return (.gameSirNovaLite, "GameSir Nova Lite")
        }
        if ((vendorID == steelSeriesVendor || vendorID == steelSeriesLegacyVendor) && productID == 0x1420) || pc.contains("nimbus+") || vn.contains("nimbus+") || pc.contains("nimbus plus") || vn.contains("nimbus plus") {
            return (.steelSeriesNimbusPlus, "SteelSeries Nimbus+")
        }

        if productID == 0x0DF2 || pc.contains("dualsense edge") || vn.contains("dualsense edge") {
            return (.playstationController, "DualSense Edge")
        }
        if productID == 0x0CE6 || pc.contains("dualsense") || vn.contains("dualsense") {
            return (.playstationController, "DualSense Wireless Controller")
        }
        if productID == 0x05C4 || productID == 0x09CC || pc.contains("dualshock") || vn.contains("dualshock") || vn.contains("wireless controller") && vendorID == sonyVendor {
            return (.playstationController, "DualShock 4 Wireless Controller")
        }
        if vendorID == sonyVendor {
            return (.playstationController, vendorName ?? "PlayStation Controller")
        }

        if pc.contains("xbox") || vn.contains("xbox") || vendorID == microsoftVendor {
            if pc.contains("elite") || vn.contains("elite") {
                return (.xboxController, "Xbox Elite Series 2")
            }
            if let vendorName, !vendorName.isEmpty, vn.contains("xbox") {
                return (.xboxController, vendorName)
            }
            return (.xboxController, "Xbox Wireless Controller")
        }

        if productID == 0x2009 || pc.contains("switch pro") || vn.contains("pro controller") {
            return (.gameController, "Nintendo Switch Pro Controller")
        }
        if productID == 0x2006 || productID == 0x2007 || pc.contains("joy-con") || vn.contains("joy-con") {
            let side = (productID == 0x2006 || vn.contains("(l")) ? " (L)" : ((productID == 0x2007 || vn.contains("(r")) ? " (R)" : "")
            return (.gameController, "Joy-Con" + side)
        }
        if vendorID == nintendoVendor {
            return (.gameController, vendorName ?? "Nintendo Controller")
        }

        if pc.contains("controller") || pc.contains("gamepad") || pc.contains("mfi") || vn.contains("controller") || vn.contains("gamepad") {
            let name = vendorName?.isEmpty == false ? vendorName! : (productCategory ?? "Game Controller")
            return (.gameController, name)
        }
        return nil
    }

    public static func normalize(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Event-driven controller tracker. Connect and disconnect arrive as notifications,
/// so there is no polling loop. Battery levels are re-read when a device scan runs.
@MainActor
public final class GameControllerMonitor {
    public static let shared = GameControllerMonitor()

    public var onChange: (() -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var started = false
    /// Last known level per controller key, kept across scans so a transient -1 does not drop the reading.
    private var lastLevels: [String: Int] = [:]

    private init() {}

    public func start() {
        guard !started else { return }
        started = true
        GCController.shouldMonitorBackgroundEvents = true
        let center = NotificationCenter.default
        for name in [Notification.Name.GCControllerDidConnect, Notification.Name.GCControllerDidDisconnect] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.onChange?()
                }
            }
            observers.append(token)
        }
        // Controllers already connected at launch may register just after startup.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            self?.onChange?()
        }
    }

    public func stop() {
        for token in observers {
            NotificationCenter.default.removeObserver(token)
        }
        observers.removeAll()
        started = false
    }

    /// GameController.framework readings merged with the IORegistry HID fallback.
    public func currentControllers() -> [GameControllerReading] {
        var readings: [GameControllerReading] = []

        for controller in GCController.controllers() {
            guard let (category, model) = GameControllerClassifier.classify(
                productCategory: controller.productCategory,
                vendorName: controller.vendorName,
                vendorID: nil,
                productID: nil
            ) else { continue }
            let name = model
            let key = "gc-" + GameControllerClassifier.normalize(controller.vendorName ?? name)
            var pct = -1
            var charging = false
            if let battery = controller.battery {
                if battery.batteryLevel >= 0 {
                    pct = Int((battery.batteryLevel * 100).rounded())
                }
                charging = battery.batteryState == .charging || battery.batteryState == .full
            }
            if pct >= 0 {
                lastLevels[key] = pct
            } else if let cached = lastLevels[key] {
                pct = cached
            }
            readings.append(GameControllerReading(key: key, name: name, category: category, percentage: pct, isCharging: charging))
        }

        for hid in Self.readHIDControllers() {
            let normHID = GameControllerClassifier.normalize(hid.name)
            if let idx = readings.firstIndex(where: { existing in
                let n = GameControllerClassifier.normalize(existing.name)
                return existing.category == hid.category && (n == normHID || n.hasPrefix(normHID) || normHID.hasPrefix(n) || existing.category != .gameController)
            }) {
                if readings[idx].percentage < 0 && hid.percentage >= 0 {
                    readings[idx].percentage = hid.percentage
                }
                if readings[idx].serial == nil {
                    readings[idx].serial = hid.serial
                }
            } else {
                readings.append(hid)
            }
        }
        return readings
    }

    /// Lightweight registry scan of HID gamepads. Reads properties only; no device open.
    nonisolated static func readHIDControllers() -> [GameControllerReading] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"), &iterator) == kIOReturnSuccess else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        var out: [GameControllerReading] = []
        var seen = Set<String>()
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            defer {
                IOObjectRelease(entry)
                entry = IOIteratorNext(iterator)
            }
            var propsRef: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(entry, &propsRef, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                  let props = propsRef?.takeRetainedValue() as? [String: Any] else { continue }
            let vid = (props["VendorID"] as? NSNumber)?.intValue
            let pid = (props["ProductID"] as? NSNumber)?.intValue
            let product = props["Product"] as? String
            guard let vid, GameControllerClassifier.knownVendors.contains(vid)
                    || (product ?? "").lowercased().contains("controller") else { continue }
            // Only trust entries backed by Apple's Game Controller driver. Virtual gamepads
            // (for example "GamePad-1" created by game launchers) share Microsoft's vendor ID
            // but have no driver child and no battery.
            var childIterator: io_iterator_t = 0
            var drivenByGameController = false
            if IORegistryEntryGetChildIterator(entry, kIOServicePlane, &childIterator) == kIOReturnSuccess {
                var child = IOIteratorNext(childIterator)
                while child != 0 {
                    var grandchildIterator: io_iterator_t = 0
                    if IORegistryEntryGetChildIterator(child, kIOServicePlane, &grandchildIterator) == kIOReturnSuccess {
                        var grandchild = IOIteratorNext(grandchildIterator)
                        while grandchild != 0 {
                            if let cls = IOObjectCopyClass(grandchild)?.takeRetainedValue() as String?, cls.contains("GCHID") {
                                drivenByGameController = true
                            }
                            IOObjectRelease(grandchild)
                            grandchild = IOIteratorNext(grandchildIterator)
                        }
                        IOObjectRelease(grandchildIterator)
                    }
                    IOObjectRelease(child)
                    child = IOIteratorNext(childIterator)
                }
                IOObjectRelease(childIterator)
            }
            guard drivenByGameController || (props["BatteryPercent"] as? NSNumber) != nil else { continue }
            guard let (category, model) = GameControllerClassifier.classify(productCategory: nil, vendorName: product, vendorID: vid, productID: pid) else { continue }
            let serial = props["SerialNumber"] as? String
            let dedupe = serial ?? "\(vid)-\(pid ?? 0)-\(model)"
            guard !seen.contains(dedupe) else { continue }
            seen.insert(dedupe)
            let pct = (props["BatteryPercent"] as? NSNumber)?.intValue ?? -1
            out.append(GameControllerReading(
                key: "hid-" + dedupe,
                name: model,
                category: category,
                percentage: pct >= 0 && pct <= 100 ? pct : -1,
                isCharging: false,
                serial: serial
            ))
        }

        // AppleDeviceManagementHIDEventService sometimes carries BatteryPercent for Bluetooth pads.
        var it2: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &it2) == kIOReturnSuccess {
            defer { IOObjectRelease(it2) }
            var e = IOIteratorNext(it2)
            while e != 0 {
                defer {
                    IOObjectRelease(e)
                    e = IOIteratorNext(it2)
                }
                var ref: Unmanaged<CFMutableDictionary>?
                guard IORegistryEntryCreateCFProperties(e, &ref, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                      let props = ref?.takeRetainedValue() as? [String: Any] else { continue }
                let vid = (props["VendorID"] as? NSNumber)?.intValue
                let pid = (props["ProductID"] as? NSNumber)?.intValue
                guard let vid, GameControllerClassifier.knownVendors.contains(vid) else { continue }
                guard let pct = (props["BatteryPercent"] as? NSNumber)?.intValue else { continue }
                let product = props["Product"] as? String
                guard let (category, model) = GameControllerClassifier.classify(productCategory: nil, vendorName: product, vendorID: vid, productID: pid) else { continue }
                if let idx = out.firstIndex(where: { $0.category == category && $0.name == model }) {
                    if out[idx].percentage < 0 { out[idx].percentage = pct }
                } else {
                    out.append(GameControllerReading(key: "hidmgmt-\(vid)-\(pid ?? 0)", name: model, category: category, percentage: pct, isCharging: false))
                }
            }
        }
        return out
    }
}
