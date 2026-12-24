import Foundation
import AppKit
import IOKit
import IOKit.ps
import Observation

/// macOS Energy Mode, matching the Battery menu and System Settings.
/// The raw values are the powermode values reported by pmset.
public enum MacEnergyMode: Int, CaseIterable, Identifiable, Sendable {
    case lowPower = 1
    case automatic = 0
    case highPower = 2

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .lowPower: return "Low Power"
        case .automatic: return "Automatic"
        case .highPower: return "High Power"
        }
    }

    /// Value IOPMSetEnergyModePreference expects for this mode.
    var preferenceName: String {
        switch self {
        case .lowPower: return "LowPowerMode"
        case .automatic: return "Automatic"
        case .highPower: return "HighPowerMode"
        }
    }
}

/// Reads and switches the Energy Mode for the power source the Mac is using
/// right now (Battery or Power Adapter), the same split Apple's Battery menu
/// shows.
///
/// Reading goes through IOPMCopyPMPreferences, where each source dictionary
/// stores the mode under the LowPowerMode key (0 Automatic, 1 Low Power,
/// 2 High Power). Supported modes come from IOPMFeatureIsAvailable.
///
/// Switching first tries IOPMSetEnergyModePreference. On macOS 27 powerd
/// rejects that call from apps without the private
/// com.apple.private.iokit.updatemodepreference entitlement, and it still
/// returns success, so the result is always verified by reading back. When the
/// mode did not change, the privileged helper runs pmset -b/-c powermode N.
///
/// There is no polling. State refreshes on launch, on power source changes, on
/// power management preference change notifications, when Low Power Mode
/// toggles, when the popover or right-click menu opens, and after a switch.
@MainActor
@Observable
public final class EnergyModeController {
    public private(set) var currentMode: MacEnergyMode = .automatic
    /// True when the Mac is drawing from the power adapter.
    public private(set) var onPowerAdapter: Bool = false
    public private(set) var supportsLowPower: Bool = true
    public private(set) var supportsHighPower: Bool = false
    /// False on Macs without Energy Mode settings (most desktops).
    public private(set) var isAvailable: Bool = false
    public private(set) var isSwitching = false
    public private(set) var statusMessage: String?

    public var sourceLabel: String { onPowerAdapter ? "On Power Adapter" : "On Battery" }

    public var availableModes: [MacEnergyMode] {
        var modes: [MacEnergyMode] = []
        if supportsLowPower { modes.append(.lowPower) }
        modes.append(.automatic)
        if supportsHighPower { modes.append(.highPower) }
        return modes
    }

    /// Switching is not offered in the Mac App Store build.
    public var canSwitch: Bool {
        #if MAS
        return false
        #else
        return isAvailable
        #endif
    }

    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var darwinTokens: [String] = []
    @ObservationIgnored private var pendingRefresh: DispatchWorkItem?
    #if !MAS
    @ObservationIgnored private var helperConnection: NSXPCConnection?
    #endif

    public init() {
        refresh()
    }

    public func start() {
        refresh()
        observers.append(NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRefresh() }
        })
        for name in ["com.apple.system.powermanagement.prefschange",
                     "com.apple.system.lowpowermode",
                     "com.apple.system.highpowermode"] {
            CFNotificationCenterAddObserver(
                CFNotificationCenterGetDarwinNotifyCenter(),
                Unmanaged.passUnretained(self).toOpaque(),
                { _, observer, _, _, _ in
                    guard let observer else { return }
                    let controller = Unmanaged<EnergyModeController>.fromOpaque(observer).takeUnretainedValue()
                    MainActor.assumeIsolated { controller.scheduleRefresh() }
                },
                name as CFString, nil, .deliverImmediately)
            darwinTokens.append(name)
        }
    }

    public func stop() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        if !darwinTokens.isEmpty {
            CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                                    Unmanaged.passUnretained(self).toOpaque())
        }
        darwinTokens.removeAll()
    }

    /// Coalesces bursts of notifications (a source change can post several).
    fileprivate func scheduleRefresh() {
        pendingRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    /// Called when the power source changes (AC <-> Battery) or the UI opens.
    public func refresh() {
        let state = EnergyModeSystemReader.read()
        if onPowerAdapter != state.onPowerAdapter { onPowerAdapter = state.onPowerAdapter }
        if let mode = state.mode, currentMode != mode { currentMode = mode }
        if supportsLowPower != state.supportsLowPower { supportsLowPower = state.supportsLowPower }
        if supportsHighPower != state.supportsHighPower { supportsHighPower = state.supportsHighPower }
        let available = state.mode != nil && (state.supportsLowPower || state.supportsHighPower)
        if isAvailable != available { isAvailable = available }
    }

    public func select(_ mode: MacEnergyMode) {
        guard canSwitch, !isSwitching else { return }
        refresh()
        guard mode != currentMode else { statusMessage = nil; return }
        if mode == .highPower && !supportsHighPower { return }
        if mode == .lowPower && !supportsLowPower { return }
        isSwitching = true
        statusMessage = nil
        let onAC = onPowerAdapter

        DispatchQueue.global(qos: .userInitiated).async {
            _ = EnergyModeSystemReader.setNative(mode, onAC: onAC)
            usleep(250_000)
            let applied = EnergyModeSystemReader.read().mode(forAC: onAC) == mode
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if applied {
                        self.finishSwitch(mode: mode, onAC: onAC, ok: true, message: nil)
                    } else {
                        self.switchViaHelper(mode: mode, onAC: onAC)
                    }
                }
            }
        }
    }

    private func switchViaHelper(mode: MacEnergyMode, onAC: Bool) {
        #if MAS
        finishSwitch(mode: mode, onAC: onAC, ok: false, message: "Change Energy Mode in System Settings.")
        #else
        let fail: @MainActor () -> Void = { [weak self] in
            guard let self, self.isSwitching else { return }
            self.finishSwitch(mode: mode, onAC: onAC, ok: false,
                              message: "Couldn't change Energy Mode. The ChargeBar helper may need an update.")
        }
        guard let proxy = helperProxy(onFailure: fail) else {
            fail()
            return
        }
        proxy.setPowerMode(mode.rawValue, onAC: onAC) { ok, message in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.finishSwitch(mode: mode, onAC: onAC, ok: ok, message: message)
                }
            }
        }
        #endif
    }

    private func finishSwitch(mode: MacEnergyMode, onAC: Bool, ok: Bool, message: String?) {
        // powerd applies the preference asynchronously, so confirm shortly after.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            MainActor.assumeIsolated {
                guard self.isSwitching else { return }
                self.refresh()
                self.isSwitching = false
                let applied = EnergyModeSystemReader.read().mode(forAC: onAC) == mode
                if applied {
                    self.statusMessage = nil
                } else if let message, !message.isEmpty {
                    self.statusMessage = message
                } else {
                    self.statusMessage = "macOS didn't apply the Energy Mode change."
                }
            }
        }
    }

    #if !MAS
    private func helperProxy(onFailure: @escaping @MainActor () -> Void) -> ChargeBarHelperProtocol? {
        if helperConnection == nil {
            let conn = NSXPCConnection(machServiceName: kChargeBarHelperMachServiceName, options: .privileged)
            conn.remoteObjectInterface = NSXPCInterface(with: ChargeBarHelperProtocol.self)
            conn.invalidationHandler = { [weak self] in
                DispatchQueue.main.async { self?.helperConnection = nil }
            }
            conn.resume()
            helperConnection = conn
        }
        return helperConnection?.remoteObjectProxyWithErrorHandler { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { onFailure() } }
        } as? ChargeBarHelperProtocol
    }
    #endif
}

/// Thin dlsym bridge to IOKit power management preference calls.
enum EnergyModeSystemReader {
    struct State {
        var onPowerAdapter: Bool
        var batteryMode: MacEnergyMode?
        var acMode: MacEnergyMode?
        var supportsLowPower: Bool
        var supportsHighPower: Bool

        var mode: MacEnergyMode? { onPowerAdapter ? acMode : batteryMode }
        func mode(forAC ac: Bool) -> MacEnergyMode? { ac ? acMode : batteryMode }
    }

    private typealias CopyPrefsFn = @convention(c) () -> Unmanaged<CFDictionary>?
    private typealias FeatureFn = @convention(c) (CFString, CFString?) -> Bool
    private typealias SetEnergyFn = @convention(c) (CFString, CFString) -> Int32

    private static let handle: UnsafeMutableRawPointer? =
        dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let h = handle, let p = dlsym(h, name) else { return nil }
        return unsafeBitCast(p, to: T.self)
    }

    static func isOnPowerAdapter() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else { return true }
        return type == (kIOPSACPowerValue as String)
    }

    static func read() -> State {
        let onAC = isOnPowerAdapter()
        var battery: MacEnergyMode?
        var ac: MacEnergyMode?
        if let copy = symbol("IOPMCopyPMPreferences", as: CopyPrefsFn.self),
           let prefs = copy()?.takeRetainedValue() as? [String: Any] {
            battery = mode(in: prefs["Battery Power"])
            ac = mode(in: prefs["AC Power"])
        }
        let source = onAC ? "AC Power" : "Battery Power"
        var low = battery != nil || ac != nil
        var high = false
        if let feature = symbol("IOPMFeatureIsAvailable", as: FeatureFn.self) {
            low = feature("LowPowerMode" as CFString, source as CFString)
            high = feature("HighPowerMode" as CFString, source as CFString)
        }
        return State(onPowerAdapter: onAC, batteryMode: battery, acMode: ac,
                     supportsLowPower: low, supportsHighPower: high)
    }

    private static func mode(in dict: Any?) -> MacEnergyMode? {
        guard let d = dict as? [String: Any] else { return nil }
        // powermode is stored under LowPowerMode; HighPowerMode is kept as a fallback.
        if let n = d["LowPowerMode"] as? Int, let m = MacEnergyMode(rawValue: n) { return m }
        if let n = d["HighPowerMode"] as? Int, n == 1 { return .highPower }
        return nil
    }

    /// Returns the IOReturn from IOPMSetEnergyModePreference, or nil if missing.
    static func setNative(_ mode: MacEnergyMode, onAC: Bool) -> Int32? {
        guard let set = symbol("IOPMSetEnergyModePreference", as: SetEnergyFn.self) else { return nil }
        return set(mode.preferenceName as CFString, (onAC ? "AC Power" : "Battery Power") as CFString)
    }
}
