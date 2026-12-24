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

    /// Samples running user applications and estimates live energy drain.
    /// - Parameter buildBreakdown: when false, only the persisted per-app history is
    ///   updated and no per-app samples or sparklines are built. Used while the popover
    ///   is closed, where the returned samples are discarded anyway.
    public func sample(systemLoadWatts: Double, limit: Int = 12, buildBreakdown: Bool = true) -> [EnergyAppSample] {
        ensureHistoryLoaded()
        let now = Date()
        let apps = NSWorkspace.shared.runningApplications.filter { app in
            app.processIdentifier > 0 && !app.isTerminated && (app.activationPolicy == .regular || app.activationPolicy == .accessory)
        }

        struct RawDelta {
            let pid: Int32
            let bundleId: String
            let name: String
            let energyWattsDirect: Double
            let cpuPercent: Double
            let wakeupsPerSec: Double
            let rawScore: Double
        }

        var deltas: [RawDelta] = []
        var activePIDs = Set<Int32>()

        for app in apps {
            let pid = app.processIdentifier
            activePIDs.insert(pid)
            guard let cur = readRUsage(pid: pid) else { continue }

            let bundleId = app.bundleIdentifier ?? "pid.\(pid)"
            let name = app.localizedName ?? bundleId

            if let prev = previous[pid] {
                let dt = max(0.2, now.timeIntervalSince(prev.timestamp))
                let dEnergyNJ = cur.energyNJ >= prev.energyNJ ? (cur.energyNJ - prev.energyNJ) : 0
                let dCpuNS = cur.cpuNS >= prev.cpuTimeNS ? (cur.cpuNS - prev.cpuTimeNS) : 0
                let dWakeups = cur.wakeups >= prev.wakeups ? (cur.wakeups - prev.wakeups) : 0

                let energyWattsDirect = (Double(dEnergyNJ) / 1_000_000_000.0) / dt
                let cpuPercent = (Double(dCpuNS) / 1_000_000_000.0) / dt * 100.0
                let wakeupsPerSec = Double(dWakeups) / dt

                // Combined energy impact score (mirrors Activity Monitor style)
                let score = energyWattsDirect > 0.001
                    ? (energyWattsDirect * 12.0 + wakeupsPerSec * 0.02)
                    : (cpuPercent + wakeupsPerSec * 0.05)

                deltas.append(RawDelta(
                    pid: pid,
                    bundleId: bundleId,
                    name: name,
                    energyWattsDirect: energyWattsDirect,
                    cpuPercent: cpuPercent,
                    wakeupsPerSec: wakeupsPerSec,
                    rawScore: score
                ))
            } else {
                // First sample: use cumulative average proxy so --diagnostics returns immediate meaningful ordering
                let cpuSec = Double(cur.cpuNS) / 1_000_000_000.0
                let energyJ = Double(cur.energyNJ) / 1_000_000_000.0
                let score = energyJ > 0 ? log10(1.0 + energyJ) * 5.0 : log10(1.0 + cpuSec) * 4.0
                deltas.append(RawDelta(
                    pid: pid,
                    bundleId: bundleId,
                    name: name,
                    energyWattsDirect: 0,
                    cpuPercent: 0,
                    wakeupsPerSec: 0,
                    rawScore: score
                ))
            }

            previous[pid] = ProcessSampleState(
                energyNJ: cur.energyNJ,
                cpuTimeNS: cur.cpuNS,
                wakeups: cur.wakeups,
                timestamp: now
            )
        }

        // Prune dead PIDs
        previous = previous.filter { activePIDs.contains($0.key) }

        guard buildBreakdown else {
            // Same history bookkeeping as the full path, without allocating results.
            let totalScore = max(0.0001, deltas.reduce(0.0) { $0 + $1.rawScore })
            let allocatableWatts = max(0.5, systemLoadWatts * 0.75)
            for d in deltas where d.rawScore > 0.05 && Self.isPersistableBundleID(d.bundleId) {
                let estWatts = d.energyWattsDirect > 0.01
                    ? min(systemLoadWatts, d.energyWattsDirect)
                    : (d.rawScore / totalScore) * allocatableWatts
                var pts = history[d.bundleId] ?? []
                pts.append(EnergyHistoryPoint(timestamp: now, score: d.rawScore, watts: estWatts))
                history[d.bundleId] = Array(pts.suffix(Self.maxSamplesPerApp))
                historyDirty = true
            }
            if persistHistory(now: now, force: false) {
                history.removeAll()
                historyLoaded = false
            }
            return []
        }

        let totalScore = max(0.0001, deltas.reduce(0.0) { $0 + $1.rawScore })
        let allocatableWatts = max(0.5, systemLoadWatts * 0.75)

        var results: [EnergyAppSample] = []
        for d in deltas {
            let estWatts = d.energyWattsDirect > 0.01
                ? min(systemLoadWatts, d.energyWattsDirect)
                : (d.rawScore / totalScore) * allocatableWatts

            var pts = Self.isPersistableBundleID(d.bundleId) ? (history[d.bundleId] ?? []) : []
            if d.rawScore > 0.05 && Self.isPersistableBundleID(d.bundleId) {
                pts.append(EnergyHistoryPoint(timestamp: now, score: d.rawScore, watts: estWatts))
                history[d.bundleId] = Array(pts.suffix(Self.maxSamplesPerApp))
                historyDirty = true
            }

            let baseline: Double
            if pts.count >= 4 {
                let prior = pts.dropLast()
                baseline = prior.reduce(0.0) { $0 + $1.score } / Double(prior.count)
            } else {
                baseline = max(1.0, d.rawScore)
            }
            let isAnomaly = pts.count >= 4 && d.rawScore > max(8.0, baseline * 2.0)

            let h24 = sparklineSeries(from: pts, window: 24 * 3600, buckets: 16, now: now, fallback: d.rawScore)
            let h7d = sparklineSeries(from: pts, window: 7 * 24 * 3600, buckets: 16, now: now, fallback: d.rawScore)
            let h30d = sparklineSeries(from: pts, window: 30 * 24 * 3600, buckets: 16, now: now, fallback: d.rawScore)

            results.append(EnergyAppSample(
                pid: d.pid,
                bundleId: d.bundleId,
                name: d.name,
                energyScore: d.rawScore,
                estimatedWatts: estWatts,
                cpuPercent: d.cpuPercent,
                wakeupsPerSec: d.wakeupsPerSec,
                isAnomaly: isAnomaly,
                baselineScore: baseline,
                history24h: h24,
                history7d: h7d,
                history30d: h30d
            ))
        }

        persistHistoryIfNeeded(now: now)

        return results
            .sorted { $0.energyScore > $1.energyScore }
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
