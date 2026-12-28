import Foundation
import AppKit
import Darwin

private struct ProcessSampleState {
    var energyNJ: UInt64
    var cpuTimeNS: UInt64
    var wakeups: UInt64
    var timestamp: Date
}

private struct PersistedEnergyHistory: Codable {
    var perBundle: [String: [EnergyHistoryPoint]]
}

public final class EnergyInsightsMonitor: @unchecked Sendable {
    private var previous: [Int32: ProcessSampleState] = [:]
    /// Time-weighted EMA (tau = 60 s) of displayed %/hr. One value + timestamp per active app/process.
    private var smoothedAppPctPerHour: [String: (value: Double, timestamp: Date)] = [:]
    private var smoothedProcPctPerHour: [Int32: (value: Double, timestamp: Date)] = [:]
    private var history: [String: [EnergyHistoryPoint]] = [:]
    private var lastPersistDate = Date.distantPast
    private let timebaseNumer: UInt64
    private let timebaseDenom: UInt64

    public init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        self.timebaseNumer = UInt64(max(1, info.numer))
        self.timebaseDenom = UInt64(max(1, info.denom))
        // History is loaded on the first sample instead of at launch.
    }

    private static let persistInterval: TimeInterval = 1800
    private static let maxSamplesPerApp = 200
    private static let retentionSeconds: TimeInterval = 30 * 24 * 3600

    private var historyLoaded = false
    private var historyDirty = false

    private static func isPersistableBundleID(_ id: String) -> Bool {
        !id.isEmpty && !id.hasPrefix("pid.") && !id.hasPrefix("pid:")
    }

    private func ensureHistoryLoaded() {
        guard !historyLoaded else { return }
        historyLoaded = true
        loadHistory()
    }

    /// Writes pending history and drops the in-memory copy while nothing displays it.
    /// The next sample reloads it from disk, so sparklines and baselines stay identical.
    public func releaseHistoryWhileIdle() {
        guard historyLoaded else { return }
        if persistHistory(now: Date(), force: true) {
            history.removeAll()
            historyLoaded = false
        }
    }

    /// Flushes any pending energy history before the app terminates.
    public func flushHistoryOnQuit() {
        guard historyLoaded else { return }
        _ = persistHistory(now: Date(), force: true)
    }

    private func historyFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("ChargeBar", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("energy-history.json")
    }

    private func compactHistory(now: Date) -> Bool {
        let cutoff = now.addingTimeInterval(-Self.retentionSeconds)
        var compacted: [String: [EnergyHistoryPoint]] = [:]
        var changed = false
        for (bundle, points) in history {
            guard Self.isPersistableBundleID(bundle) else {
                changed = true
                continue
            }
            let recent = points.filter { $0.timestamp >= cutoff }
            if recent.isEmpty {
                changed = true
                continue
            }
            let capped = recent.count > Self.maxSamplesPerApp
                ? Array(recent.suffix(Self.maxSamplesPerApp))
                : recent
            if capped.count != points.count { changed = true }
            compacted[bundle] = capped
        }
        if changed { history = compacted }
        return changed
    }

    private func loadHistory() {
        let url = historyFileURL()
        guard let data = try? Data(contentsOf: url) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let loaded = try? dec.decode(PersistedEnergyHistory.self, from: data) {
            history = loaded.perBundle
            if compactHistory(now: Date()) {
                historyDirty = true
            }
        }
    }

    private func persistHistoryIfNeeded(now: Date) {
        if persistHistory(now: now, force: false) {
            // Persisted cleanly; nothing extra needed.
        }
    }

    /// Returns true when the on-disk history is current (written now or nothing pending).
    @discardableResult
    private func persistHistory(now: Date, force: Bool) -> Bool {
        guard historyDirty else { return true }
        if !force {
            guard now.timeIntervalSince(lastPersistDate) >= Self.persistInterval else { return false }
        }
        _ = compactHistory(now: now)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(PersistedEnergyHistory(perBundle: history)) else { return false }
        do {
            try data.write(to: historyFileURL(), options: .atomic)
            lastPersistDate = now
            historyDirty = false
            return true
        } catch {
            return false
        }
    }

    private func readRUsage(pid: Int32) -> (energyNJ: UInt64, cpuNS: UInt64, wakeups: UInt64)? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { ptr -> Int32 in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rebound)
            }
        }
        guard result == 0 else { return nil }
        let machCPU = info.ri_user_time &+ info.ri_system_time
        let cpuNS = (machCPU / timebaseDenom) &* timebaseNumer
        return (info.ri_billed_energy, cpuNS, info.ri_pkg_idle_wkups)
    }

    // MARK: - Process enumeration (libproc)

    private struct ProcRecord {
        let pid: Int32
        let ppid: Int32
        let uid: uid_t
        let path: String
        let name: String
        let energyNJ: UInt64
        let cpuNS: UInt64
        let wakeups: UInt64
        let startEpoch: TimeInterval
    }

    private struct ProcDelta {
        let record: ProcRecord
        let energyWatts: Double
        let cpuPercent: Double
        let wakeupsPerSec: Double
        let weight: Double
    }

    private static func allPIDs() -> [Int32] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var buffer = [Int32](repeating: 0, count: Int(estimate) + 128)
        let bytes = Int32(buffer.count * MemoryLayout<Int32>.stride)
        let got = proc_listallpids(&buffer, bytes)
        guard got > 0 else { return [] }
        return buffer.prefix(Int(got)).filter { $0 > 0 }
    }

    private static func path(for pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return "" }
        return String(cString: buffer)
    }

    private static func bsdInfo(for pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        let result = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
        return result == size ? info : nil
    }

    /// The outermost ".app" bundle containing an executable, so helpers nested inside
    /// their host (Brave Browser.app/.../Brave Browser Helper (Renderer).app/...) map to the host.
    static func outermostAppBundle(in path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    private func readRecord(pid: Int32) -> ProcRecord? {
        guard let usage = readRUsage(pid: pid), let bsd = Self.bsdInfo(for: pid) else { return nil }
        let path = Self.path(for: pid)
        var name = (path as NSString).lastPathComponent
        if name.isEmpty {
            name = withUnsafeBytes(of: bsd.pbi_name) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
        }
        if name.isEmpty {
            name = withUnsafeBytes(of: bsd.pbi_comm) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
        }
        return ProcRecord(
            pid: pid,
            ppid: Int32(bitPattern: bsd.pbi_ppid),
            uid: bsd.pbi_uid,
            path: path,
            name: name,
            energyNJ: usage.energyNJ,
            cpuNS: usage.cpuNS,
            wakeups: usage.wakeups,
            startEpoch: TimeInterval(bsd.pbi_start_tvsec) + TimeInterval(bsd.pbi_start_tvusec) / 1_000_000
        )
    }

    /// Removes a redundant leading app name: "Brave Browser Helper (GPU)" -> "Helper (GPU)".
    static func shortProcessName(_ name: String, appName: String) -> String {
        guard name != appName, !appName.isEmpty, name.hasPrefix(appName + " ") else { return name }
        let trimmed = String(name.dropFirst(appName.count + 1))
        return trimmed.isEmpty ? name : trimmed
    }

    /// Critical macOS UI and daemons that must never be paused or quit from ChargeBar.
    static let protectedProcessNames: Set<String> = [
        "WindowServer", "Finder", "loginwindow", "Dock", "SystemUIServer", "launchd",
        "kernel_task", "coreaudiod", "bluetoothd", "ControlCenter", "NotificationCenter",
        "WindowManager", "Spotlight", "universalaccessd", "cfprefsd",
        "distnoted", "launchservicesd", "runningboardd", "UserEventAgent", "coreservicesd",
        "ChargeBar", "ChargeBarHelper"
    ]

    static let protectedBundleIDs: Set<String> = [
        "com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver",
        "com.apple.controlcenter", "com.apple.WindowManager", "com.apple.notificationcenterui",
        "app.chargebar.mac", "app.chargebar.mac.mas"
    ]

    // MARK: - Sampling

    /// Samples running user applications and estimates live energy drain.
    /// - Parameter buildBreakdown: when false, only the persisted per-app history is
    ///   updated and no per-app samples or sparklines are built. Used while the popover
    ///   is closed, where the returned samples are discarded anyway.
    /// - Parameter battery: latest battery snapshot, used for the %/hr estimate
    ///   (capacity, voltage, and whether the Mac is on battery or AC).
    public func sample(
        systemLoadWatts: Double,
        battery: BatterySnapshot? = nil,
        limit: Int = 12,
        buildBreakdown: Bool = true
    ) -> [EnergyAppSample] {
        ensureHistoryLoaded()
        let now = Date()
        let currentUID = getuid()

        // Running GUI apps (regular + accessory) are the groups everything rolls up into.
        struct AppGroup {
            let pid: Int32
            let bundleId: String
            let name: String
            let bundlePath: String?
        }
        var groups: [String: AppGroup] = [:]
        var groupKeyByBundlePath: [String: String] = [:]
        var groupKeyByPID: [Int32: String] = [:]
        var groupKeyByAppName: [String: String] = [:]

        for app in NSWorkspace.shared.runningApplications {
            let pid = app.processIdentifier
            guard pid > 0, !app.isTerminated,
                  app.activationPolicy == .regular || app.activationPolicy == .accessory else { continue }
            let bundleId = app.bundleIdentifier ?? "pid.\(pid)"
            let key = bundleId
            let bundlePath = app.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path
            let name = app.localizedName ?? bundleId
            if groups[key] == nil {
                groups[key] = AppGroup(pid: pid, bundleId: bundleId, name: name, bundlePath: bundlePath)
            }
            if let bundlePath { groupKeyByBundlePath[bundlePath] = key }
            if let raw = app.bundleURL?.standardizedFileURL.path { groupKeyByBundlePath[raw] = key }
            groupKeyByPID[pid] = key
            if groupKeyByAppName[name] == nil { groupKeyByAppName[name] = key }
        }

        var records: [Int32: ProcRecord] = [:]
        for pid in Self.allPIDs() {
            if let record = readRecord(pid: pid) { records[pid] = record }
        }

        // Assign each process to an app group.
        var assignment: [Int32: String] = [:]
        for (pid, record) in records {
            if let key = groupKeyByPID[pid] {
                assignment[pid] = key
                continue
            }
            if let bundle = Self.outermostAppBundle(in: record.path) {
                let resolved = URL(fileURLWithPath: bundle).resolvingSymlinksInPath().standardizedFileURL.path
                if let key = groupKeyByBundlePath[resolved] ?? groupKeyByBundlePath[bundle] {
                    assignment[pid] = key
                    continue
                }
            }
            // Name fallback for helpers living outside the host bundle ("Discord Helper (Renderer)").
            if let helperRange = record.name.range(of: " Helper") {
                let prefix = String(record.name[..<helperRange.lowerBound])
                if let key = groupKeyByAppName[prefix] {
                    assignment[pid] = key
                }
            }
        }
        // Parent-chain fallback: an unbundled child of an assigned process joins the same app
        // when it belongs to the same user and is not itself a separate GUI app.
        for (pid, record) in records where assignment[pid] == nil {
            guard Self.outermostAppBundle(in: record.path) == nil else { continue }
            var parent = record.ppid
            var hops = 0
            while parent > 1 && hops < 8 {
                if let key = assignment[parent], records[parent]?.uid == record.uid, groupKeyByPID[pid] == nil {
                    assignment[pid] = key
                    break
                }
                guard let next = records[parent]?.ppid else { break }
                parent = next
                hops += 1
            }
        }

        var deltas: [Int32: ProcDelta] = [:]
        for (pid, record) in records {
            let cpuPercent: Double
            let energyWatts: Double
            let wakeupsPerSec: Double
            if let prev = previous[pid] {
                let dt = max(0.2, now.timeIntervalSince(prev.timestamp))
                let dEnergyNJ = record.energyNJ >= prev.energyNJ ? (record.energyNJ - prev.energyNJ) : 0
                let dCpuNS = record.cpuNS >= prev.cpuTimeNS ? (record.cpuNS - prev.cpuTimeNS) : 0
                let dWakeups = record.wakeups >= prev.wakeups ? (record.wakeups - prev.wakeups) : 0
                energyWatts = (Double(dEnergyNJ) / 1_000_000_000.0) / dt
                cpuPercent = (Double(dCpuNS) / 1_000_000_000.0) / dt * 100.0
                wakeupsPerSec = Double(dWakeups) / dt
            } else {
                // First sighting: lifetime average rate so the first paint is meaningful.
                let lifetime = max(1.0, now.timeIntervalSince1970 - record.startEpoch)
                energyWatts = (Double(record.energyNJ) / 1_000_000_000.0) / lifetime
                cpuPercent = (Double(record.cpuNS) / 1_000_000_000.0) / lifetime * 100.0
                wakeupsPerSec = Double(record.wakeups) / lifetime
            }
            // Activity Monitor style weight: CPU plus a small wakeup cost, with billed
            // energy folded in when the kernel reports it (often near zero on Apple Silicon).
            let weight = cpuPercent + wakeupsPerSec * 0.05 + energyWatts * 12.0
            deltas[pid] = ProcDelta(
                record: record,
                energyWatts: energyWatts,
                cpuPercent: cpuPercent,
                wakeupsPerSec: wakeupsPerSec,
                weight: max(0, weight)
            )
            previous[pid] = ProcessSampleState(
                energyNJ: record.energyNJ,
                cpuTimeNS: record.cpuNS,
                wakeups: record.wakeups,
                timestamp: now
            )
        }
        previous = previous.filter { records[$0.key] != nil }

        struct GroupTotals {
            var weight = 0.0
            var cpu = 0.0
            var wakeups = 0.0
            var energyWatts = 0.0
            var members: [ProcDelta] = []
        }
        var totals: [String: GroupTotals] = [:]
        for key in groups.keys { totals[key] = GroupTotals() }

        var totalWeightAll = 0.0
        var totalCPUAll = 0.0
        for (pid, delta) in deltas {
            totalWeightAll += delta.weight
            totalCPUAll += delta.cpuPercent
            guard let key = assignment[pid], totals[key] != nil else { continue }
            totals[key]!.weight += delta.weight
            totals[key]!.cpu += delta.cpuPercent
            totals[key]!.wakeups += delta.wakeupsPerSec
            totals[key]!.energyWatts += delta.energyWatts
            totals[key]!.members.append(delta)
        }

        // %/hr model.
        //
        // 1. Full battery energy: Wh = maxCapacity_mAh * voltage_V / 1000.
        //    maxCapacity prefers NominalChargeCapacity, then AppleRawMaxCapacity, then
        //    DesignCapacity. If capacity or voltage is missing, fall back to 70 Wh.
        // 2. System draw: on battery, the live discharge watts (|batteryPowerWatts|);
        //    on AC, the live system load (SystemLoad telemetry). If neither is available,
        //    a conservative estimate of 3 W idle plus 0.08 W per percent of CPU.
        // 3. System drain rate: systemPctPerHour = systemWatts / fullWh * 100.
        // 4. Apps only cause part of that draw (display, SSD, Wi-Fi and idle SoC power
        //    belong to no app). The attributable share grows with how busy the CPU is:
        //       busy = totalCPU / (logicalCores * 100)
        //       attributable = min(0.65, busy * 3.0)
        //    and each app receives
        //       appPctPerHour = systemPctPerHour * attributable * (appWeight / totalWeightOfAllProcesses)
        //    Dividing by every process, not just the listed apps, means an idle app never
        //    inherits the share of daemons or of the system floor.
        let fullWh: Double = {
            guard let b = battery else { return 70.0 }
            let capacity: Int
            if b.nominalCapacityMAh > 0 { capacity = b.nominalCapacityMAh }
            else if b.rawMaxCapacityMAh > 0 { capacity = b.rawMaxCapacityMAh }
            else { capacity = b.designCapacityMAh }
            let volts = Double(b.voltageMV) / 1000.0
            let wh = Double(capacity) * volts / 1000.0
            return wh >= 10 ? wh : 70.0
        }()
        let systemWatts: Double = {
            var watts = systemLoadWatts
            if let b = battery {
                if !b.isPluggedIn {
                    let discharge = abs(b.batteryPowerWatts)
                    watts = discharge > 0.05 ? discharge : max(systemLoadWatts, b.systemLoadWatts)
                } else {
                    watts = b.systemLoadWatts > 0.05 ? b.systemLoadWatts : systemLoadWatts
                }
            }
            if watts <= 0.05 {
                watts = 3.0 + 0.08 * totalCPUAll
            }
            return watts
        }()
        let systemPctPerHour = systemWatts / fullWh * 100.0
        let cores = Double(max(1, ProcessInfo.processInfo.activeProcessorCount))
        let busy = min(1.0, totalCPUAll / (cores * 100.0))
        let attributable = min(0.65, busy * 3.0)
        let attributablePct = systemPctPerHour * attributable
        let weightDenominator = max(0.0001, totalWeightAll)

        func pctPerHour(weight: Double) -> Double {
            attributablePct * (weight / weightDenominator)
        }

        // Continuous-time EMA: alpha = 1 - exp(-dt / 60). A single 5 s spike moves the
        // readout by only ~8% of the jump, while a sustained load converges within a few minutes.
        // First observation, or a gap that is non-positive or longer than 5 minutes, seeds with raw.
        func emaStep(raw: Double, previous: (value: Double, timestamp: Date)?) -> Double {
            guard let previous else { return raw }
            let dt = now.timeIntervalSince(previous.timestamp)
            guard dt > 0, dt <= 300 else { return raw }
            let alpha = 1.0 - exp(-dt / 60.0)
            return previous.value + alpha * (raw - previous.value)
        }

        var nextAppSmoothed: [String: (value: Double, timestamp: Date)] = [:]
        var nextProcSmoothed: [Int32: (value: Double, timestamp: Date)] = [:]
        for (key, _) in groups {
            let raw = pctPerHour(weight: (totals[key] ?? GroupTotals()).weight)
            nextAppSmoothed[key] = (emaStep(raw: raw, previous: smoothedAppPctPerHour[key]), now)
        }
        for (pid, delta) in deltas where assignment[pid].map({ groups[$0] != nil }) ?? false {
            let raw = pctPerHour(weight: delta.weight)
            nextProcSmoothed[pid] = (emaStep(raw: raw, previous: smoothedProcPctPerHour[pid]), now)
        }
        // Keep only apps and PIDs that are still alive so memory stays bounded.
        smoothedAppPctPerHour = nextAppSmoothed
        smoothedProcPctPerHour = nextProcSmoothed.filter { records[$0.key] != nil }

        func recordHistory(bundleId: String, score: Double, estWatts: Double) -> [EnergyHistoryPoint] {
            guard Self.isPersistableBundleID(bundleId) else { return [] }
            var pts = history[bundleId] ?? []
            if score > 0.05 {
                pts.append(EnergyHistoryPoint(timestamp: now, score: score, watts: estWatts))
                history[bundleId] = Array(pts.suffix(Self.maxSamplesPerApp))
                historyDirty = true
            }
            return pts
        }

        let allocatableWatts = max(0.5, systemWatts * 0.75)

        guard buildBreakdown else {
            for (key, group) in groups {
                let t = totals[key] ?? GroupTotals()
                let estWatts = t.energyWatts > 0.01
                    ? min(systemWatts, t.energyWatts)
                    : (t.weight / weightDenominator) * allocatableWatts
                _ = recordHistory(bundleId: group.bundleId, score: t.weight, estWatts: estWatts)
            }
            if persistHistory(now: now, force: false) {
                history.removeAll()
                historyLoaded = false
            }
            return []
        }

        var results: [EnergyAppSample] = []
        for (key, group) in groups {
            let t = totals[key] ?? GroupTotals()
            let estWatts = t.energyWatts > 0.01
                ? min(systemWatts, t.energyWatts)
                : (t.weight / weightDenominator) * allocatableWatts
            let pts = recordHistory(bundleId: group.bundleId, score: t.weight, estWatts: estWatts)

            let baseline: Double
            if pts.count >= 4 {
                let prior = pts.dropLast()
                baseline = prior.reduce(0.0) { $0 + $1.score } / Double(prior.count)
            } else {
                baseline = max(1.0, t.weight)
            }
            let isAnomaly = pts.count >= 4 && t.weight > max(8.0, baseline * 2.0)

            let h24 = sparklineSeries(from: pts, window: 24 * 3600, buckets: 16, now: now, fallback: t.weight)
            let h7d = sparklineSeries(from: pts, window: 7 * 24 * 3600, buckets: 16, now: now, fallback: t.weight)
            let h30d = sparklineSeries(from: pts, window: 30 * 24 * 3600, buckets: 16, now: now, fallback: t.weight)

            let members = t.members.sorted {
                let l = smoothedProcPctPerHour[$0.record.pid]?.value ?? pctPerHour(weight: $0.weight)
                let r = smoothedProcPctPerHour[$1.record.pid]?.value ?? pctPerHour(weight: $1.weight)
                return l > r
            }
            let appPct = smoothedAppPctPerHour[key]?.value ?? pctPerHour(weight: t.weight)
            let processes: [EnergyProcessSample] = members.map { m in
                EnergyProcessSample(
                    pid: m.record.pid,
                    name: Self.shortProcessName(m.record.name, appName: group.name),
                    percentPerHour: smoothedProcPctPerHour[m.record.pid]?.value ?? pctPerHour(weight: m.weight),
                    cpuPercent: m.cpuPercent,
                    energyShare: t.weight > 0 ? m.weight / t.weight : 0
                )
            }
            var pids = members.map { $0.record.pid }
            if !pids.contains(group.pid) { pids.append(group.pid) }

            let ownerUID = records[group.pid]?.uid ?? currentUID
            let mainName = records[group.pid]?.name ?? group.name
            let controllable = ownerUID == currentUID
                && group.pid != getpid()
                && !Self.protectedBundleIDs.contains(group.bundleId)
                && !Self.protectedProcessNames.contains(mainName)
                && !Self.protectedProcessNames.contains(group.name)

            results.append(EnergyAppSample(
                pid: group.pid,
                bundleId: group.bundleId,
                name: group.name,
                energyScore: t.weight,
                estimatedWatts: estWatts,
                cpuPercent: t.cpu,
                wakeupsPerSec: t.wakeups,
                isAnomaly: isAnomaly,
                baselineScore: baseline,
                history24h: h24,
                history7d: h7d,
                history30d: h30d,
                percentPerHour: appPct,
                processes: processes,
                processIDs: pids,
                canControl: controllable
            ))
        }

        persistHistoryIfNeeded(now: now)

        return results
            .sorted {
                if $0.percentPerHour != $1.percentPerHour { return $0.percentPerHour > $1.percentPerHour }
                return $0.energyScore > $1.energyScore
            }
            .prefix(limit)
            .map { $0 }
    }

    private func sparklineSeries(
        from points: [EnergyHistoryPoint],
        window: TimeInterval,
        buckets: Int,
        now: Date,
        fallback: Double
    ) -> [Double] {
        let start = now.addingTimeInterval(-window)
        let filtered = points.filter { $0.timestamp >= start }
        guard !filtered.isEmpty else {
            return Array(repeating: max(0.1, fallback), count: buckets)
        }
        let step = window / Double(buckets)
        var series = Array(repeating: 0.0, count: buckets)
        var counts = Array(repeating: 0, count: buckets)
        for p in filtered {
            let idx = min(buckets - 1, max(0, Int(p.timestamp.timeIntervalSince(start) / step)))
            series[idx] += p.score
            counts[idx] += 1
        }
        var lastVal = filtered.first?.score ?? fallback
        for i in 0..<buckets {
            if counts[i] > 0 {
                series[i] /= Double(counts[i])
                lastVal = series[i]
            } else {
                series[i] = lastVal
            }
        }
        return series
    }
}
