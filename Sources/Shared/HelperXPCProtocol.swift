import Foundation

public let kChargeBarHelperMachServiceName = "app.chargebar.mac.helper"
public let kChargeBarHelperDaemonPlistName = "app.chargebar.mac.helper.plist"

@objc public protocol ChargeBarHelperProtocol {
    func getStatus(reply: @escaping (Bool, String) -> Void)
    func setChargingEnabled(_ enabled: Bool, reply: @escaping (Bool, String?) -> Void)
    func setAdapterDisabled(_ disabled: Bool, reply: @escaping (Bool, String?) -> Void)
    func setMagSafeLED(_ mode: Int, reply: @escaping (Bool, String?) -> Void)
    /// Sets the Energy Mode (0 Automatic, 1 Low Power, 2 High Power) for AC or Battery.
    func setPowerMode(_ mode: Int, onAC: Bool, reply: @escaping (Bool, String?) -> Void)
}
