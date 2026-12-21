import Foundation

public let kChargeBarHelperMachServiceName = "app.chargebar.mac.helper"
public let kChargeBarHelperDaemonPlistName = "app.chargebar.mac.helper.plist"

@objc public protocol ChargeBarHelperProtocol {
    func getStatus(reply: @escaping (Bool, String) -> Void)
    func setChargingEnabled(_ enabled: Bool, reply: @escaping (Bool, String?) -> Void)
    func setAdapterDisabled(_ disabled: Bool, reply: @escaping (Bool, String?) -> Void)
    func setMagSafeLED(_ mode: Int, reply: @escaping (Bool, String?) -> Void)
    func readSMCKey(_ key: String, reply: @escaping (NSData?, String?) -> Void)
}
