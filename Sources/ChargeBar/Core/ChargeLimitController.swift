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
    case sailing = "Sailing Mode"
    case dischargingToLimit = "Discharging to Limit"
    case topUpOverride = "Top-Up to 100%"
}

@Observable
public final class ChargeLimitController {
    public var config: ChargeLimitConfig {
        didSet { persistConfig() }
    }
    public private(set) var helperStatus: HelperRegistrationStatus = .notRegistered
    public internal(set) var careState: ChargeCareState = .inactive
    public private(set) var lastHelperMessage: String = "Helper not registered (read-only mode)"

    private var sailingPausedCharging = false
    private var xpcConnection: NSXPCConnection?

    private static let configDefaultsKey = "chargebar.chargeLimitConfig.v1"

    public init() {
        if let data = UserDefaults.standard.data(forKey: Self.configDefaultsKey),
           let decoded = try? JSONDecoder().decode(ChargeLimitConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = ChargeLimitConfig()
        }
        #if !MAS
        refreshHelperStatus()
        #endif
    }

    private func persistConfig() {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: Self.configDefaultsKey)
        }
    }

    /// Reads SMAppService daemon status WITHOUT ever registering automatically.
    #if !MAS
    public func refreshHelperStatus() {
        let service = SMAppService.daemon(plistName: kChargeBarHelperDaemonPlistName)
        switch service.status {
        case .notRegistered:
            helperStatus = .notRegistered
        case .enabled:
            helperStatus = .enabled
        case .requiresApproval:
            helperStatus = .requiresApproval
        case .notFound:
            helperStatus = .notFound
        @unknown default:
            helperStatus = .unknown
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
            refreshHelperStatus()
            lastHelperMessage = "Privileged helper unregistered."
        } catch {
            refreshHelperStatus()
            lastHelperMessage = "Helper unregister failed: \(error.localizedDescription)"
        }
    }
    #endif

    public func toggleTopUpTo100() {
        config.topUpTo100Active.toggle()
        if config.topUpTo100Active {
            sailingPausedCharging = false
        }
    }

    /// Evaluates the Charge Care state machine on each battery update.
    public func evaluate(snapshot: BatterySnapshot) {
        // Auto-reset one-tap top-up when unplugged or once 100% is reached
        if config.topUpTo100Active {
            if !snapshot.isPluggedIn || (snapshot.percentage >= 100 && snapshot.fullyCharged) {
                config.topUpTo100Active = false
            }
        }

        guard config.enabled else {
            careState = .inactive
            sailingPausedCharging = false
            #if !MAS
            sendSMCIfActive(chargingEnabled: true, adapterDisabled: false, magSafeMode: 0)
            #endif
            return
        }

        if config.topUpTo100Active {
            careState = .topUpOverride
            sailingPausedCharging = false
            #if !MAS
            sendSMCIfActive(chargingEnabled: true, adapterDisabled: false, magSafeMode: 0)
            #endif
            return
        }

        guard snapshot.isPluggedIn else {
            careState = .inactive
            sailingPausedCharging = false
            return
        }

        let pct = snapshot.percentage
        let limit = config.limitPercent
        let floor = config.sailingFloorPercent

        if pct > limit && config.autoDischargeEnabled {
            careState = .dischargingToLimit
            sailingPausedCharging = true
            #if !MAS
            sendSMCIfActive(chargingEnabled: false, adapterDisabled: true, magSafeMode: 0)
            #endif
        } else if pct >= limit {
            careState = .heldAtLimit
            sailingPausedCharging = true
            // MagSafe LED mode: 3 = green (held at limit), 0 = system default
            #if !MAS
            sendSMCIfActive(chargingEnabled: false, adapterDisabled: false, magSafeMode: config.magSafeLEDEnabled ? 3 : 0)
            #endif
        } else if config.sailingEnabled && sailingPausedCharging && pct > floor {
            careState = .sailing
            #if !MAS
            sendSMCIfActive(chargingEnabled: false, adapterDisabled: false, magSafeMode: config.magSafeLEDEnabled ? 3 : 0)
            #endif
        } else {
            careState = .chargingToLimit
            sailingPausedCharging = false
            #if !MAS
            sendSMCIfActive(chargingEnabled: true, adapterDisabled: false, magSafeMode: 0)
            #endif
        }
    }

    #if !MAS
    private func sendSMCIfActive(chargingEnabled: Bool, adapterDisabled: Bool, magSafeMode: Int) {
        guard helperStatus == .enabled else { return }
        let proxy = getHelperProxy()
        proxy?.setAdapterDisabled(adapterDisabled) { ok, err in
            if !ok, let err {
                DispatchQueue.main.async { self.lastHelperMessage = err }
            }
        }
        proxy?.setChargingEnabled(chargingEnabled) { ok, err in
            if !ok, let err {
                DispatchQueue.main.async { self.lastHelperMessage = err }
            }
        }
        proxy?.setMagSafeLED(magSafeMode) { _, _ in }
    }

    private func getHelperProxy() -> ChargeBarHelperProtocol? {
        if xpcConnection == nil {
            let conn = NSXPCConnection(machServiceName: kChargeBarHelperMachServiceName, options: .privileged)
            conn.remoteObjectInterface = NSXPCInterface(with: ChargeBarHelperProtocol.self)
            conn.invalidationHandler = { [weak self] in
                DispatchQueue.main.async {
                    self?.xpcConnection = nil
                }
            }
            conn.resume()
            xpcConnection = conn
        }
        return xpcConnection?.remoteObjectProxyWithErrorHandler { [weak self] error in
            DispatchQueue.main.async {
                self?.lastHelperMessage = "XPC error: \(error.localizedDescription)"
            }
        } as? ChargeBarHelperProtocol
    }
    #endif
}
