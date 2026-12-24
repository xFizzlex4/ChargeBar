import Foundation
import IOKit
import Security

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


    /// Size of an SMC key on this Mac, or nil when the key is missing, unreadable,
    /// or a zero size placeholder (as CH0B/CH0C/CHTE/CH0I are on newer firmware).
    func keySize(_ key: String) -> UInt32? {
        lock.lock()
        defer { lock.unlock() }
        guard connection != 0 else { return nil }
        var infoIn = SMCKeyData()
        infoIn.key = fourCharCode(key)
        infoIn.data8 = Self.kSMCCmdReadKeyInfo
        let (kr, infoOut) = callSMC(&infoIn)
        guard kr == kIOReturnSuccess, infoOut.result == 0, infoOut.keyInfo.dataSize > 0 else { return nil }
        return infoOut.keyInfo.dataSize
    }

    func keyExists(_ key: String, size: UInt32) -> Bool {
        keySize(key) == size
    }

    private func error(_ message: String) -> Error {
        NSError(domain: "ChargeBarHelper", code: 5, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private func describe(_ result: Result<Void, Error>) -> String {
        if case .failure(let e) = result { return e.localizedDescription }
        return "ok"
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
        guard kr1 == kIOReturnSuccess, infoOut.result == 0, infoOut.keyInfo.dataSize > 0 else {
            return .failure(NSError(domain: "ChargeBarHelper", code: 2, userInfo: [NSLocalizedDescriptionKey: "SMC key \(key) not found"]))
        }

        var readIn = SMCKeyData()
        readIn.key = code
        readIn.keyInfo.dataSize = infoOut.keyInfo.dataSize
        readIn.data8 = Self.kSMCCmdReadBytes
        let (kr2, readOut) = callSMC(&readIn)
        guard kr2 == kIOReturnSuccess, readOut.result == 0 else {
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
        guard kr1 == kIOReturnSuccess, infoOut.result == 0, infoOut.keyInfo.dataSize > 0 else {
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
        let (kr2, writeOut) = callSMC(&writeIn)
        guard kr2 == kIOReturnSuccess, writeOut.result == 0 else {
            return .failure(NSError(domain: "ChargeBarHelper", code: 4, userInfo: [NSLocalizedDescriptionKey: "SMC write \(key) failed (\(kr2))"]))
        }
        return .success(())
    }

    /// Sets charging enabled/disabled using whichever SMC charging keys this Mac has.
    /// Newer Apple Silicon: CHTE (4 bytes). M1 to M3 Apple Silicon: CH0B / CH0C (1 byte).
    /// Intel: BCLM (1 byte) when no charging inhibit key exists.
    func setChargingEnabled(_ enabled: Bool) -> Result<Void, Error> {
        var attempted: [String] = []
        var failures: [String] = []

        if keyExists("CHTE", size: 4) {
            attempted.append("CHTE")
            let r = writeKey("CHTE", bytes: enabled ? [0x00, 0x00, 0x00, 0x00] : [0x01, 0x00, 0x00, 0x00])
            if case .failure = r { failures.append("CHTE: \(describe(r))") }
        }

        let inhibit: UInt8 = enabled ? 0x00 : 0x02
        for key in ["CH0B", "CH0C"] where keyExists(key, size: 1) {
            attempted.append(key)
            let r = writeKey(key, bytes: [inhibit])
            if case .failure = r { failures.append("\(key): \(describe(r))") }
        }

        if attempted.isEmpty, keyExists("BCLM", size: 1) {
            // BCLM is a charge ceiling: 100 lets it charge fully, 1 stops charging
            // once the battery is above 1%, which it always is when the limit is reached.
            attempted.append("BCLM")
            let r = writeKey("BCLM", bytes: [enabled ? 100 : 1])
            if case .failure = r { failures.append("BCLM: \(describe(r))") }
        }

        if attempted.isEmpty {
            return .failure(error("No writable SMC charging keys on this Mac"))
        }
        if failures.count == attempted.count {
            return .failure(error(failures.joined(separator: "; ")))
        }
        return .success(())
    }

    /// Forces battery discharge while plugged in by cutting adapter input.
    /// Newer Apple Silicon: CHIE (0x08). Older Apple Silicon / Intel: CH0I (0x01).
    func setAdapterDisabled(_ disabled: Bool) -> Result<Void, Error> {
        if keyExists("CHIE", size: 1) {
            return writeKey("CHIE", bytes: [disabled ? 0x08 : 0x00])
        }
        if keyExists("CH0I", size: 1) {
            return writeKey("CH0I", bytes: [disabled ? 0x01 : 0x00])
        }
        return .failure(error("Adapter control is not available on this Mac"))
    }

    /// Controls MagSafe LED (ACLC: 0 = system, 3 = green, 4 = amber).
    func setMagSafeLED(_ mode: Int) -> Result<Void, Error> {
        guard keyExists("ACLC", size: 1) else {
            // No MagSafe LED on this Mac. Nothing to do, so report success.
            return .success(())
        }
        let clamped = UInt8(max(0, min(4, mode)))
        return writeKey("ACLC", bytes: [clamped])
    }
}

// MARK: - XPC Daemon Implementation

final class HelperService: NSObject, NSXPCListenerDelegate, ChargeBarHelperProtocol {
    private let smc = AppleSMCController()
    private let callerRequirement: String = HelperService.buildCallerRequirement()

    /// Builds an XPC code signing requirement from this helper's own signing identity
    /// so only the matching ChargeBar app bundle (and Team ID when signed) can connect.
    private static func buildCallerRequirement() -> String {
        var selfCode: SecCode?
        guard SecCodeCopySelf([], &selfCode) == errSecSuccess, let code = selfCode else {
            return #"identifier "app.chargebar.mac""#
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let sCode = staticCode else {
            return #"identifier "app.chargebar.mac""#
        }
        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(sCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any],
              let teamID = info[kSecCodeInfoTeamIdentifier as String] as? String,
              !teamID.isEmpty else {
            return #"identifier "app.chargebar.mac""#
        }
        return #"identifier "app.chargebar.mac" and certificate leaf[subject.OU] = "\(teamID)""#
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.setCodeSigningRequirement(callerRequirement)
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

    /// Energy Mode writes need root (pmset refuses unprivileged callers, and
    /// powerd requires a private entitlement for IOPMSetEnergyModePreference),
    /// so the root helper runs pmset with fixed arguments only.
    private func runPmset(_ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return (-1, "Could not run pmset: \(error.localizedDescription)")
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (process.terminationStatus, output)
    }

    func setPowerMode(_ mode: Int, onAC: Bool, reply: @escaping (Bool, String?) -> Void) {
        guard (0...2).contains(mode) else {
            reply(false, "Unknown Energy Mode")
            return
        }
        let scope = onAC ? "-c" : "-b"
        let primary = runPmset([scope, "powermode", String(mode)])
        if primary.status == 0 {
            reply(true, nil)
            return
        }
        // Intel and older macOS builds expose lowpowermode (0/1) instead of powermode.
        if mode == 0 || mode == 1 {
            let fallback = runPmset([scope, "lowpowermode", String(mode)])
            if fallback.status == 0 {
                reply(true, nil)
                return
            }
            let msg = fallback.output.isEmpty ? "pmset failed (\(fallback.status))" : fallback.output
            reply(false, msg)
            return
        }
        let msg = primary.output.isEmpty ? "pmset failed (\(primary.status))" : primary.output
        reply(false, msg)
    }
}

let delegate = HelperService()
let listener = NSXPCListener(machServiceName: kChargeBarHelperMachServiceName)
listener.delegate = delegate
listener.resume()
RunLoop.main.run()
