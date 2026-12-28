#if !MAS
import Foundation
import AppKit
import Darwin
import Observation

/// Pauses (SIGSTOP) and gracefully quits user apps from the Energy tab.
///
/// Safety: every PID stopped here is tracked with its start time. It is continued
/// (SIGCONT) when the user resumes it, automatically after 60 seconds, and whenever
/// ChargeBar quits (resumeAllPausedProcesses is called from applicationWillTerminate and stop()).
/// The start-time check means a recycled PID is never signaled by mistake.
@MainActor
@Observable
public final class AppProcessController {
    public static let pauseDuration: TimeInterval = 60

    /// Bundle id -> time when the automatic resume fires. Observed by the Energy tab.
    public private(set) var pausedUntil: [String: Date] = [:]

    private struct PausedPID {
        let pid: Int32
        let startSec: UInt64
        let startUsec: UInt64
    }

    @ObservationIgnored private var paused: [String: [PausedPID]] = [:]
    @ObservationIgnored private var resumeTimers: [String: Timer] = [:]

    public init() {}

    public func isPaused(_ bundleId: String) -> Bool {
        pausedUntil[bundleId] != nil
    }

    public func remainingSeconds(_ bundleId: String, now: Date = Date()) -> Int {
        guard let until = pausedUntil[bundleId] else { return 0 }
        return max(0, Int(until.timeIntervalSince(now).rounded(.up)))
    }

    public func togglePause(bundleId: String, pids: [Int32]) {
        if isPaused(bundleId) {
            resume(bundleId: bundleId)
        } else {
            pause(bundleId: bundleId, pids: pids)
        }
    }

    public func pause(bundleId: String, pids: [Int32]) {
        guard !isPaused(bundleId) else { return }
        var stopped: [PausedPID] = []
        for pid in Set(pids) {
            guard let identity = Self.controllableIdentity(pid: pid) else { continue }
            if kill(pid, SIGSTOP) == 0 {
                stopped.append(identity)
            }
        }
        guard !stopped.isEmpty else { return }
        paused[bundleId] = stopped
        pausedUntil[bundleId] = Date().addingTimeInterval(Self.pauseDuration)

        let timer = Timer(timeInterval: Self.pauseDuration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.resume(bundleId: bundleId)
            }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        resumeTimers[bundleId] = timer
    }

    public func resume(bundleId: String) {
        resumeTimers[bundleId]?.invalidate()
        resumeTimers[bundleId] = nil
        let entries = paused.removeValue(forKey: bundleId) ?? []
        for entry in entries {
            Self.continueIfSameProcess(entry)
        }
        if pausedUntil[bundleId] != nil {
            pausedUntil[bundleId] = nil
        }
    }

    /// Continues every process ChargeBar paused. Safe to call when nothing is paused.
    public func resumeAllPausedProcesses() {
        for bundleId in Array(paused.keys) {
            resume(bundleId: bundleId)
        }
        for timer in resumeTimers.values { timer.invalidate() }
        resumeTimers.removeAll()
        if !pausedUntil.isEmpty { pausedUntil = [:] }
    }

    /// Graceful quit through AppKit (equivalent to Cmd-Q). Never SIGKILL.
    @discardableResult
    public func quit(pid: Int32) -> Bool {
        guard Self.controllableIdentity(pid: pid) != nil,
              let app = NSRunningApplication(processIdentifier: pid) else { return false }
        return app.terminate()
    }

    // MARK: - Guards

    private static func bsdInfo(_ pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    private static func processName(_ pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 {
            return (String(cString: buffer) as NSString).lastPathComponent
        }
        return ""
    }

    /// Returns the identity of a PID only if ChargeBar is allowed to signal it:
    /// alive, owned by the current user, not ChargeBar itself, and not a critical system process.
    private static func controllableIdentity(pid: Int32) -> PausedPID? {
        guard pid > 1, pid != getpid(), let info = bsdInfo(pid) else { return nil }
        guard info.pbi_uid == getuid() else { return nil }
        let name = processName(pid)
        if EnergyInsightsMonitor.protectedProcessNames.contains(name) { return nil }
        if let app = NSRunningApplication(processIdentifier: pid),
           let bundle = app.bundleIdentifier,
           EnergyInsightsMonitor.protectedBundleIDs.contains(bundle) {
            return nil
        }
        if let bundle = Bundle.main.bundleIdentifier,
           NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == bundle {
            return nil
        }
        return PausedPID(pid: pid, startSec: info.pbi_start_tvsec, startUsec: info.pbi_start_tvusec)
    }

    private static func continueIfSameProcess(_ entry: PausedPID) {
        guard let info = bsdInfo(entry.pid),
              info.pbi_start_tvsec == entry.startSec,
              info.pbi_start_tvusec == entry.startUsec else { return }
        kill(entry.pid, SIGCONT)
    }
}
#endif
