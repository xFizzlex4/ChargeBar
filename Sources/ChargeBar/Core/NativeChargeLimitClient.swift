import Foundation
import ObjectiveC

/// Bridge to the private PowerUI framework's PowerUISmartChargeClient, the same
/// path System Settings and the battery menu use for the built in charge limit
/// and "Charge to Full Now". On macOS 27 firmware the legacy SMC charging keys
/// (CH0B, CH0C, CHTE, CH0I) are zero size placeholders, so the native manual
/// charge limit is the only way to hold and release charging.
///
/// The framework is loaded at runtime and called through the Objective C
/// runtime, so nothing links against private headers.
final class NativeChargeLimitClient {
    struct State: Equatable {
        var enabledRaw: UInt64
        var limit: Int
    }

    static let shared = NativeChargeLimitClient()

    private typealias InitFn = @convention(c) (AnyObject, Selector, NSString) -> AnyObject
    private typealias BoolFn = @convention(c) (AnyObject, Selector) -> Bool
    private typealias BoolErrFn = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> Bool
    private typealias BoolUCharErrFn = @convention(c) (AnyObject, Selector, UInt8, UnsafeMutablePointer<NSError?>?) -> Bool
    private typealias UCharErrFn = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> UInt8
    private typealias ULLErrFn = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> UInt64
    private typealias IdErrFn = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> AnyObject?

    private var client: AnyObject?
    private var probed = false

    private init() {}

    private func responds(_ obj: AnyObject, _ name: String) -> Bool {
        obj.responds(to: NSSelectorFromString(name))
    }

    private func connect() -> AnyObject? {
        if probed { return client }
        probed = true
        guard dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/Versions/A/PowerUI", RTLD_NOW) != nil,
              let cls = NSClassFromString("PowerUISmartChargeClient") as? NSObject.Type else { return nil }
        let allocated: AnyObject = cls.init()
        let initSel = NSSelectorFromString("initWithClientName:")
        guard allocated.responds(to: initSel) else { return nil }
        let instance = unsafeBitCast((allocated as! NSObject).method(for: initSel), to: InitFn.self)(allocated, initSel, "ChargeBar")
        for required in ["isMCLSupported", "getMCLLimitWithError:", "isMCLCurrentlyEnabled:", "setMCLLimit:error:", "enableMCL:", "disableMCL:"] {
            guard responds(instance, required) else { return nil }
        }
        let supported = unsafeBitCast((instance as! NSObject).method(for: NSSelectorFromString("isMCLSupported")), to: BoolFn.self)
        guard supported(instance, NSSelectorFromString("isMCLSupported")) else { return nil }
        client = instance
        return instance
    }

    /// True when this Mac exposes the native manual charge limit.
    var isAvailable: Bool { connect() != nil }

    private func callBoolErr(_ c: AnyObject, _ name: String) -> (Bool, String?) {
        var err: NSError?
        let sel = NSSelectorFromString(name)
        let ok = unsafeBitCast((c as! NSObject).method(for: sel), to: BoolErrFn.self)(c, sel, &err)
        return (ok && err == nil, err?.localizedDescription)
    }

    func readState() -> State? {
        guard let c = connect() else { return nil }
        var err: NSError?
        let limitSel = NSSelectorFromString("getMCLLimitWithError:")
        let limit = unsafeBitCast((c as! NSObject).method(for: limitSel), to: UCharErrFn.self)(c, limitSel, &err)
        if err != nil { return nil }
        err = nil
        let enSel = NSSelectorFromString("isMCLCurrentlyEnabled:")
        let raw = unsafeBitCast((c as! NSObject).method(for: enSel), to: ULLErrFn.self)(c, enSel, &err)
        if err != nil { return nil }
        return State(enabledRaw: raw, limit: Int(limit))
    }

    /// Limits the native slider accepts on this Mac (typically 80, 85, 90, 95, 100).
    func availableLimits() -> [Int] {
        guard let c = connect(), responds(c, "availableChargeLimitsWithError:") else { return [] }
        var err: NSError?
        let sel = NSSelectorFromString("availableChargeLimitsWithError:")
        guard let result = unsafeBitCast((c as! NSObject).method(for: sel), to: IdErrFn.self)(c, sel, &err) as? [NSNumber] else { return [] }
        return result.map { $0.intValue }
    }

    /// Enables the native manual charge limit at the given percentage.
    func applyLimit(_ limit: Int) -> String? {
        guard let c = connect() else { return "Native charge limit unavailable" }
        let (enabled, enableErr) = callBoolErr(c, "enableMCL:")
        if !enabled { return enableErr ?? "enableMCL failed" }
        var err: NSError?
        let sel = NSSelectorFromString("setMCLLimit:error:")
        let ok = unsafeBitCast((c as! NSObject).method(for: sel), to: BoolUCharErrFn.self)(c, sel, UInt8(max(1, min(100, limit))), &err)
        if !ok || err != nil { return err?.localizedDescription ?? "setMCLLimit failed" }
        return nil
    }

    /// Turns the native manual charge limit off so charging continues to 100%.
    func disableLimit() -> String? {
        guard let c = connect() else { return "Native charge limit unavailable" }
        let (ok, err) = callBoolErr(c, "disableMCL:")
        return ok ? nil : (err ?? "disableMCL failed")
    }

    /// Starts the native "Charge to Full Now" override. Charging resumes within
    /// about a minute and the override ends by itself at full charge or unplug.
    func startChargeToFullOverride() -> String? {
        guard let c = connect(), responds(c, "temporarilyDisableMCL:") else { return "Charge to Full Now unavailable" }
        let (ok, err) = callBoolErr(c, "temporarilyDisableMCL:")
        return ok ? nil : (err ?? "temporarilyDisableMCL failed")
    }
}
