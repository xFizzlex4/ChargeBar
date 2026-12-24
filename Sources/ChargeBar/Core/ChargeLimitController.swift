import Foundation
import ServiceManagement
import Observation

public enum HelperRegistrationStatus: String, Sendable {
    case notRegistered = "Not Installed"
    case enabled = "Active"
    case requiresApproval = "Needs Approval in System Settings"
    case notFound = "Helper Bundle Missing"
    case unknown = "Unknown"
}

public enum ChargeCareState: String, Sendable {
    case inactive = "Standard Charging"
    case chargingToLimit = "Charging to Limit"
    case heldAtLimit = "Held at Limit"
    case dischargingToLimit = "Discharging to Limit"
    case topUpOverride = "Top-Up to 100%"
}

@Observable
public final class ChargeLimitController {
    public var config: ChargeLimitConfig {
        didSet {
            guard config != oldValue else { return }
            persistConfig()
            scheduleConfigChanged()
        }
    }
    public private(set) var helperStatus: HelperRegistrationStatus = .notRegistered
    public internal(set) var careState: ChargeCareState = .inactive
    public private(set) var lastHelperMessage: String = "Helper not registered (read-only mode)"

    /// Fires at most once per plug-in session when the charge limit is reached.
    @ObservationIgnored public var onChargeLimitReached: ((Int, Int) -> Void)?

    /// Fires whenever the user (or the controller itself) changes the charge
    /// limit configuration, so the app can re-evaluate and republish right away
    /// instead of waiting for the next periodic evaluation.
    @ObservationIgnored public var onConfigChanged: (() -> Void)?
    private var configChangeScheduled = false

    /// Silent internal deadband so SMC charging inhibit is not toggled on 1% jitter.
    private static let internalReengageDeadband = 2
    private var holdingAtLimit = false

    /// Native macOS manual charge limit (PowerUI). Used when available, since
    /// macOS 27 firmware no longer exposes the SMC charging keys.
    private let native = NativeChargeLimitClient.shared
    private var lastNativeAction: NativeAction?
    private var lastNativeActionAt = Date.distantPast
    private var nativeTopUpStarted = false
    private var nativeTopUpRequestedAt: Date?
    private static let nativeRetrySeconds: TimeInterval = 120
    /// Raw isMCLCurrentlyEnabled value while the native Charge to Full Now override runs.
    private static let nativeOverrideRaw: UInt64 = 3
    private static let topUpRestoreLimitKey = "chargebar.topUpRestoreNativeLimit"

    private enum NativeAction: Equatable {
        case limit(Int)
        case unlimited
        case topUp
    }
    private var hasEvaluatedOnce = false
    private var hasNotifiedChargeLimitThisPlugSession = false
    private var unpluggedSince: Date?
    private var confirmedUnplugPending = false
    /// Set when a Top Up to 100% completes, so Auto-Discharge does not drain
    /// the battery back down to the limit during the same plug-in session.
    private var suppressAutoDischargeThisPlugSession = false
    private static let unplugConfirmSeconds: TimeInterval = 3

    #if !MAS
    private var xpcConnection: NSXPCConnection?
    private struct SMCCommandState: Equatable {
        var chargingEnabled: Bool
        var adapterDisabled: Bool
        var magSafeMode: Int
    }
    private var lastSentSMC: SMCCommandState?
    private var lastMagSafeMode = 0
    #endif

    public init() {
        self.config = SettingsStore.shared.load().chargeLimitConfig
        #if !MAS
        refreshHelperStatus()
        #endif
    }

    /// Deferred to the next main run loop turn on purpose: didSet is not
    /// re-entered for assignments made inside didSet, and evaluate() resets
    /// topUpTo100Active, so notifying synchronously could skip persistence of
    /// that reset. Deferring also coalesces slider drags into one re-evaluation.
    private func scheduleConfigChanged() {
        guard !configChangeScheduled else { return }
        configChangeScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.configChangeScheduled = false
            self.onConfigChanged?()
        }
    }

    private func persistConfig() {
        // Screenshot rendering swaps in demo settings; never write those to disk.
        if CommandLine.arguments.contains("--render-screenshots") { return }
        let updated = config
        SettingsStore.shared.update { $0.chargeLimitConfig = updated }
    }

    private func setCareState(_ next: ChargeCareState) {
        if careState != next {
            careState = next
        }
    }

    /// Reads SMAppService daemon status WITHOUT ever registering automatically.
    #if !MAS
    public func refreshHelperStatus() {
        let service = SMAppService.daemon(plistName: kChargeBarHelperDaemonPlistName)
        let next: HelperRegistrationStatus
        switch service.status {
        case .notRegistered:
            next = .notRegistered
        case .enabled:
            next = .enabled
        case .requiresApproval:
            next = .requiresApproval
        case .notFound:
            next = .notFound
        @unknown default:
            next = .unknown
        }
        if helperStatus != next {
            helperStatus = next
        }
    }
    #endif

    /// Explicit user-triggered helper registration. Never called on launch.
    #if !MAS
    public func enableHelper() {
        let service = SMAppService.daemon(plistName: kChargeBarHelperDaemonPlistName)
        do {
            try service.register()
            refreshHelperStatus()
            lastHelperMessage = helperStatus == .requiresApproval
                ? "Approve ChargeBar Helper in System Settings → Login Items & Extensions."
                : "Privileged helper registered."
        } catch {
            refreshHelperStatus()
            lastHelperMessage = "Helper registration failed: \(error.localizedDescription)"
        }
    }
    #endif

    /// Explicit user-triggered helper unregistration.
    #if !MAS
    public func disableHelper() {
        let service = SMAppService.daemon(plistName: kChargeBarHelperDaemonPlistName)
        do {
            try service.unregister()
            xpcConnection?.invalidate()
            xpcConnection = nil
            lastSentSMC = nil
            refreshHelperStatus()
            lastHelperMessage = "Privileged helper unregistered."
        } catch {
            refreshHelperStatus()
            lastHelperMessage = "Helper unregister failed: \(error.localizedDescription)"
        }
    }
    #endif

    /// Toggles the one-tap top-up override.
    public func toggleTopUpTo100() {
        config.topUpTo100Active.toggle()
        if config.topUpTo100Active {
            holdingAtLimit = false
        }
    }

    /// True once the first real battery reading has been evaluated.
    public var hasBatteryReading: Bool { hasEvaluatedOnce }

    /// Evaluates the Charge Care state machine on each battery update.
    public func evaluate(snapshot: BatterySnapshot) {
        let isFirstReading = !hasEvaluatedOnce
        hasEvaluatedOnce = true

        let now = Date()
        if snapshot.isPluggedIn {
            if let since = unpluggedSince, now.timeIntervalSince(since) >= Self.unplugConfirmSeconds {
                confirmedUnplugPending = true
            }
            unpluggedSince = nil
            if confirmedUnplugPending {
                confirmedUnplugPending = false
                hasNotifiedChargeLimitThisPlugSession = false
                suppressAutoDischargeThisPlugSession = false
            }
        } else {
            if unpluggedSince == nil {
                unpluggedSince = now
            }
            if let since = unpluggedSince, now.timeIntervalSince(since) >= Self.unplugConfirmSeconds {
                confirmedUnplugPending = true
                hasNotifiedChargeLimitThisPlugSession = false
                suppressAutoDischargeThisPlugSession = false
            }
        }

        // Auto-reset one-tap top-up when unplugged or once 100% is reached
        if config.topUpTo100Active {
            if !snapshot.isPluggedIn {
                config.topUpTo100Active = false
                suppressAutoDischargeThisPlugSession = false
            } else if snapshot.percentage >= 100 && snapshot.fullyCharged {
                config.topUpTo100Active = false
                suppressAutoDischargeThisPlugSession = true
                // Completing a Top Up should not pop an "80% limit reached" alert.
                hasNotifiedChargeLimitThisPlugSession = true
            }
        }

        guard config.enabled else {
            setCareState(.inactive)
            holdingAtLimit = false
            applyNative(.unlimited)
            #if !MAS
            sendSMCIfActive(chargingEnabled: true, adapterDisabled: false, magSafeMode: 0)
            #endif
            return
        }

        if config.topUpTo100Active {
            setCareState(.topUpOverride)
            holdingAtLimit = false
            applyNative(.topUp)
            #if !MAS
            sendSMCIfActive(chargingEnabled: true, adapterDisabled: false, magSafeMode: 0)
            #endif
            return
        }

        guard snapshot.isPluggedIn else {
            setCareState(.inactive)
            holdingAtLimit = false
            applyNative(.limit(nativeLimitTarget()))
            return
        }

        let pct = snapshot.percentage
        let limit = config.limitPercent
        let internalFloor = max(45, limit - Self.internalReengageDeadband)

        if pct > limit && config.autoDischargeEnabled && !suppressAutoDischargeThisPlugSession {
            setCareState(.dischargingToLimit)
            holdingAtLimit = true
            applyNative(.limit(nativeLimitTarget()))
            #if !MAS
            sendSMCIfActive(chargingEnabled: false, adapterDisabled: true, magSafeMode: 0)
            #endif
        } else if pct >= limit {
            setCareState(.heldAtLimit)
            holdingAtLimit = true
            applyNative(.limit(nativeLimitTarget()))
            // MagSafe LED mode: 3 = green (held at limit), 0 = system default
            #if !MAS
            sendSMCIfActive(chargingEnabled: false, adapterDisabled: false, magSafeMode: config.magSafeLEDEnabled ? 3 : 0)
            #endif
            if isFirstReading {
                // Launched while already at or above the limit: stay silent for this plug-in session.
                hasNotifiedChargeLimitThisPlugSession = true
            } else if !hasNotifiedChargeLimitThisPlugSession {
                hasNotifiedChargeLimitThisPlugSession = true
                onChargeLimitReached?(limit, pct)
            }
        } else if holdingAtLimit && pct > internalFloor {
            // Silent adapter passthrough deadband: stay held at limit without SMC chatter or re-notifying.
            setCareState(.heldAtLimit)
            applyNative(.limit(nativeLimitTarget()))
            #if !MAS
            sendSMCIfActive(chargingEnabled: false, adapterDisabled: false, magSafeMode: config.magSafeLEDEnabled ? 3 : 0)
            #endif
        } else {
            setCareState(.chargingToLimit)
            holdingAtLimit = false
            applyNative(.limit(nativeLimitTarget()))
            #if !MAS
            sendSMCIfActive(chargingEnabled: true, adapterDisabled: false, magSafeMode: 0)
            #endif
        }
    }

    #if !MAS
    private func sendSMCIfActive(chargingEnabled: Bool, adapterDisabled: Bool, magSafeMode: Int) {
        guard helperStatus == .enabled else { return }
        let desired = SMCCommandState(chargingEnabled: chargingEnabled, adapterDisabled: adapterDisabled, magSafeMode: magSafeMode)
        guard desired != lastSentSMC else { return }
        lastSentSMC = desired

        let proxy = getHelperProxy()
        // When the native macOS charge limit is available it owns the charge
        // limit and Top Up, so the legacy SMC charging keys are not touched and
        // their errors never replace the native status message.
        let nativeInControl = native.isAvailable
        if !nativeInControl {
            proxy?.setChargingEnabled(chargingEnabled) { [weak self] ok, err in
                guard !ok else { return }
                DispatchQueue.main.async {
                    self?.lastSentSMC = nil
                    if let err { self?.lastHelperMessage = err }
                }
            }
        }
        // Auto discharge and the MagSafe LED still go through the helper. The
        // helper probes CHIE, CH0I, and ACLC and reports cleanly when missing.
        proxy?.setAdapterDisabled(adapterDisabled) { [weak self] ok, err in
            guard !ok else { return }
            DispatchQueue.main.async {
                self?.lastSentSMC = nil
                if let err, !nativeInControl { self?.lastHelperMessage = err }
            }
        }
        if config.magSafeLEDEnabled || magSafeMode != 0 || lastMagSafeMode != 0 {
            proxy?.setMagSafeLED(magSafeMode) { _, _ in }
        }
        lastMagSafeMode = magSafeMode
    }

    private func getHelperProxy() -> ChargeBarHelperProtocol? {
        if xpcConnection == nil {
            let conn = NSXPCConnection(machServiceName: kChargeBarHelperMachServiceName, options: .privileged)
            conn.remoteObjectInterface = NSXPCInterface(with: ChargeBarHelperProtocol.self)
            conn.invalidationHandler = { [weak self] in
                DispatchQueue.main.async {
                    self?.xpcConnection = nil
                    self?.lastSentSMC = nil
                }
            }
            conn.resume()
            xpcConnection = conn
        }
        return xpcConnection?.remoteObjectProxyWithErrorHandler { [weak self] error in
            DispatchQueue.main.async {
                self?.lastSentSMC = nil
                self?.lastHelperMessage = "XPC error: \(error.localizedDescription)"
            }
        } as? ChargeBarHelperProtocol
    }
    #endif

    /// Restores safe SMC defaults (charging enabled, adapter enabled, system MagSafe LED)
    /// when quitting so an Intel or older Apple Silicon Mac is never left stranded at a hold.
    public func restoreDefaultsOnQuit() {
        #if !MAS
        guard helperStatus == .enabled, let last = lastSentSMC else { return }
        let restoreCharging = !native.isAvailable && !last.chargingEnabled
        let restoreAdapter = last.adapterDisabled
        let restoreLED = last.magSafeMode != 0 || lastMagSafeMode != 0
        guard restoreCharging || restoreAdapter || restoreLED else { return }

        _ = getHelperProxy()
        let group = DispatchGroup()
        func send(_ call: (ChargeBarHelperProtocol, @escaping () -> Void) -> Void) {
            group.enter()
            let lock = NSLock()
            var finished = false
            let complete = {
                lock.lock()
                let shouldLeave = !finished
                finished = true
                lock.unlock()
                if shouldLeave { group.leave() }
            }
            guard let proxy = xpcConnection?.remoteObjectProxyWithErrorHandler({ _ in complete() }) as? ChargeBarHelperProtocol else {
                complete()
                return
            }
            call(proxy, complete)
        }
        if restoreCharging { send { proxy, done in proxy.setChargingEnabled(true) { _, _ in done() } } }
        if restoreAdapter { send { proxy, done in proxy.setAdapterDisabled(false) { _, _ in done() } } }
        if restoreLED { send { proxy, done in proxy.setMagSafeLED(0) { _, _ in done() } } }
        _ = group.wait(timeout: .now() + 0.5)
        lastSentSMC = nil
        lastMagSafeMode = 0
        #endif
    }

    /// Native limits are 80 to 100 in 5% steps on the System Settings slider.
    /// Snap down to the nearest supported step so the hold never exceeds the chosen limit.
    private func nativeLimitTarget() -> Int {
        let wanted = config.limitPercent
        let available = native.availableLimits().filter { $0 < 100 }.sorted()
        if available.isEmpty { return max(80, min(95, wanted)) }
        if wanted >= 100 { return 100 }
        return available.last(where: { $0 <= wanted }) ?? available[0]
    }

    private func applyNative(_ action: NativeAction) {
        guard native.isAvailable else { return }
        let now = Date()
        let retryDue = now.timeIntervalSince(lastNativeActionAt) >= Self.nativeRetrySeconds
        let state = native.readState()

        switch action {
        case .topUp:
            if !nativeTopUpStarted {
                // Remember the limit to restore if the override ends early.
                if UserDefaults.standard.object(forKey: Self.topUpRestoreLimitKey) == nil {
                    let current = state?.limit ?? 100
                    let restore = (current >= 80 && current < 100) ? current : nativeLimitTarget()
                    UserDefaults.standard.set(restore, forKey: Self.topUpRestoreLimitKey)
                }
                if let state, state.enabledRaw == Self.nativeOverrideRaw {
                    nativeTopUpStarted = true
                } else {
                    let err = native.startChargeToFullOverride()
                    nativeTopUpRequestedAt = now
                    nativeTopUpStarted = err == nil
                    if let err { lastHelperMessage = "Top Up failed: \(err)" }
                    else { lastHelperMessage = "Top Up requested through the macOS charge limit." }
                }
            } else if let state, state.enabledRaw != Self.nativeOverrideRaw,
                      let requested = nativeTopUpRequestedAt, now.timeIntervalSince(requested) >= 90,
                      state.limit < 100 {
                // The override did not stick. Ask once more, then wait for the next retry window.
                let err = native.startChargeToFullOverride()
                nativeTopUpRequestedAt = now
                if let err { lastHelperMessage = "Top Up failed: \(err)" }
            }
            lastNativeAction = .topUp
            lastNativeActionAt = now

        case .limit(let target):
            nativeTopUpStarted = false
            nativeTopUpRequestedAt = nil
            if target >= 100 {
                applyNative(.unlimited)
                return
            }
            let stored = UserDefaults.standard.object(forKey: Self.topUpRestoreLimitKey) as? Int
            let overrideRunning = state?.enabledRaw == Self.nativeOverrideRaw
            let satisfied = state.map { $0.enabledRaw == 1 && $0.limit == target } ?? false
            if satisfied && stored == nil && !overrideRunning {
                lastNativeAction = action
                return
            }
            // Ending a top up early (cancel) or after it finished: restore the saved limit.
            let restore = stored ?? target
            var err: String?
            if overrideRunning || stored != nil {
                _ = native.applyLimit(restore == target ? target : restore)
                if restore != target { err = native.applyLimit(target) } else { err = nil }
            } else {
                err = native.applyLimit(target)
            }
            if let err {
                lastHelperMessage = "Charge limit failed: \(err)"
            } else {
                UserDefaults.standard.removeObject(forKey: Self.topUpRestoreLimitKey)
                lastHelperMessage = "Holding at \(target)% with the macOS charge limit."
            }
            lastNativeAction = action
            lastNativeActionAt = now

        case .unlimited:
            nativeTopUpStarted = false
            nativeTopUpRequestedAt = nil
            let alreadyOff = state.map { $0.enabledRaw == 0 || $0.limit >= 100 } ?? false
            if alreadyOff && lastNativeAction == .unlimited { return }
            if lastNativeAction == .unlimited && !retryDue { return }
            if let err = native.disableLimit() {
                lastHelperMessage = "Could not turn off the charge limit: \(err)"
            }
            UserDefaults.standard.removeObject(forKey: Self.topUpRestoreLimitKey)
            lastNativeAction = .unlimited
            lastNativeActionAt = now
        }
    }
}
