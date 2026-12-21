import Foundation
import IOKit

// MARK: - Low-Level AppleSMC Bridge (80-byte SMCKeyData_t)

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

private final class AppleSMCController {
    private static let kKernelIndexSMC: UInt32 = 2
    private static let kSMCCmdReadBytes: UInt8 = 5
    private static let kSMCCmdWriteBytes: UInt8 = 6
    private static let kSMCCmdReadKeyInfo: UInt8 = 9

    private var connection: io_connect_t = 0
    private let lock = NSLock()

    var isConnected: Bool { connection != 0 }

    init() {
        open()
    }

    deinit {
        if connection != 0 {
            IOServiceClose(connection)
        }
    }

    private func open() {
        for name in ["AppleSMC", "AppleSMCKeysEndpoint"] {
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

    private func fourCharCode(_ key: String) -> UInt32 {
        var result: UInt32 = 0
        for b in key.utf8.prefix(4) {
            result = (result << 8) | UInt32(b)
        }
        return result
    }

    private func callSMC(_ input: inout SMCKeyData) -> (kern_return_t, SMCKeyData) {
        var output = SMCKeyData()
        let inSize = MemoryLayout<SMCKeyData>.stride
        var outSize = MemoryLayout<SMCKeyData>.stride
        let kr = IOConnectCallStructMethod(connection, Self.kKernelIndexSMC, &input, inSize, &output, &outSize)
        return (kr, output)
    }

    func readKey(_ key: String) -> Result<Data, Error> {
        lock.lock()
        defer { lock.unlock() }
        guard connection != 0 else {
            return .failure(NSError(domain: "ChargeBarHelper", code: 1, userInfo: [NSLocalizedDescriptionKey: "AppleSMC not connected"]))
        }
        let code = fourCharCode(key)
        var infoIn = SMCKeyData()
        infoIn.key = code
        infoIn.data8 = Self.kSMCCmdReadKeyInfo
        let (kr1, infoOut) = callSMC(&infoIn)
        guard kr1 == kIOReturnSuccess, infoOut.keyInfo.dataSize > 0 else {
            return .failure(NSError(domain: "ChargeBarHelper", code: 2, userInfo: [NSLocalizedDescriptionKey: "SMC key \(key) not found"]))
        }

        var readIn = SMCKeyData()
        readIn.key = code
        readIn.keyInfo.dataSize = infoOut.keyInfo.dataSize
        readIn.data8 = Self.kSMCCmdReadBytes
        let (kr2, readOut) = callSMC(&readIn)
        guard kr2 == kIOReturnSuccess else {
            return .failure(NSError(domain: "ChargeBarHelper", code: 3, userInfo: [NSLocalizedDescriptionKey: "SMC read \(key) failed (\(kr2))"]))
        }
        let bytes = withUnsafeBytes(of: readOut.bytes) { Data($0.prefix(Int(infoOut.keyInfo.dataSize))) }
        return .success(bytes)
    }

    func writeKey(_ key: String, bytes: [UInt8]) -> Result<Void, Error> {
        lock.lock()
        defer { lock.unlock() }
        guard connection != 0 else {
            return .failure(NSError(domain: "ChargeBarHelper", code: 1, userInfo: [NSLocalizedDescriptionKey: "AppleSMC not connected"]))
        }
        let code = fourCharCode(key)
        var infoIn = SMCKeyData()
        infoIn.key = code
        infoIn.data8 = Self.kSMCCmdReadKeyInfo
        let (kr1, infoOut) = callSMC(&infoIn)
        guard kr1 == kIOReturnSuccess, infoOut.keyInfo.dataSize > 0 else {
            return .failure(NSError(domain: "ChargeBarHelper", code: 2, userInfo: [NSLocalizedDescriptionKey: "SMC key \(key) unavailable on this Mac"]))
        }

        var writeIn = SMCKeyData()
        writeIn.key = code
        writeIn.keyInfo.dataSize = infoOut.keyInfo.dataSize
        writeIn.data8 = Self.kSMCCmdWriteBytes
        withUnsafeMutableBytes(of: &writeIn.bytes) { dst in
            for i in 0..<min(bytes.count, dst.count) {
                dst[i] = bytes[i]
            }
        }
        let (kr2, _) = callSMC(&writeIn)
        guard kr2 == kIOReturnSuccess else {
            return .failure(NSError(domain: "ChargeBarHelper", code: 4, userInfo: [NSLocalizedDescriptionKey: "SMC write \(key) failed (\(kr2))"]))
        }
        return .success(())
    }

    /// Sets charging enabled/disabled across Apple Silicon (CH0B/CH0C/CHWA) and Intel (BCLM/CH0B).
    func setChargingEnabled(_ enabled: Bool) -> Result<Void, Error> {
        #if arch(arm64)
        let val: UInt8 = enabled ? 0x00 : 0x02
        let r1 = writeKey("CH0B", bytes: [val])
        _ = writeKey("CH0C", bytes: [val])
        return r1
        #else
        if enabled {
            _ = writeKey("CH0B", bytes: [0x00])
            return writeKey("BCLM", bytes: [100])
        } else {
            _ = writeKey("CH0B", bytes: [0x02])
            return writeKey("BCLM", bytes: [80])
        }
        #endif
    }

    /// Forces battery discharge while plugged in (CH0I = 0x01 disconnects adapter input).
    func setAdapterDisabled(_ disabled: Bool) -> Result<Void, Error> {
        return writeKey("CH0I", bytes: [disabled ? 0x01 : 0x00])
    }

    /// Controls MagSafe LED (ACLC: 0 = system, 3 = green, 4 = amber).
    func setMagSafeLED(_ mode: Int) -> Result<Void, Error> {
        let clamped = UInt8(max(0, min(4, mode)))
        return writeKey("ACLC", bytes: [clamped])
    }
}

// MARK: - XPC Daemon Implementation

final class HelperService: NSObject, NSXPCListenerDelegate, ChargeBarHelperProtocol {
    private let smc = AppleSMCController()

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = NSXPCInterface(with: ChargeBarHelperProtocol.self)
        newConnection.exportedObject = self
        newConnection.resume()
        return true
    }

    func getStatus(reply: @escaping (Bool, String) -> Void) {
        let msg = smc.isConnected ? "ChargeBarHelper connected to AppleSMC" : "AppleSMC unavailable"
        reply(smc.isConnected, msg)
    }

    func setChargingEnabled(_ enabled: Bool, reply: @escaping (Bool, String?) -> Void) {
        switch smc.setChargingEnabled(enabled) {
        case .success:
            reply(true, nil)
        case .failure(let err):
            reply(false, err.localizedDescription)
        }
    }

    func setAdapterDisabled(_ disabled: Bool, reply: @escaping (Bool, String?) -> Void) {
        switch smc.setAdapterDisabled(disabled) {
        case .success:
            reply(true, nil)
        case .failure(let err):
            reply(false, err.localizedDescription)
        }
    }

    func setMagSafeLED(_ mode: Int, reply: @escaping (Bool, String?) -> Void) {
        switch smc.setMagSafeLED(mode) {
        case .success:
            reply(true, nil)
        case .failure(let err):
            reply(false, err.localizedDescription)
        }
    }

    func readSMCKey(_ key: String, reply: @escaping (NSData?, String?) -> Void) {
        switch smc.readKey(key) {
        case .success(let data):
            reply(data as NSData, nil)
        case .failure(let err):
            reply(nil, err.localizedDescription)
        }
    }
}

let delegate = HelperService()
let listener = NSXPCListener(machServiceName: kChargeBarHelperMachServiceName)
listener.delegate = delegate
listener.resume()
RunLoop.main.run()
