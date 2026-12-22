import Foundation

public struct BatteryHealthRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: Date { date }
    public var date: Date
    public var healthPercent: Double
    public var designCapacityMAh: Int
    public var maxCapacityMAh: Int
    public var cycleCount: Int
    public var temperatureC: Double?

    public init(date: Date, healthPercent: Double, designCapacityMAh: Int, maxCapacityMAh: Int, cycleCount: Int, temperatureC: Double?) {
        self.date = date
        self.healthPercent = healthPercent
        self.designCapacityMAh = designCapacityMAh
        self.maxCapacityMAh = maxCapacityMAh
        self.cycleCount = cycleCount
        self.temperatureC = temperatureC
    }
}

/// Long-term battery health log. At most one snapshot per day, plus one whenever the
/// cycle count increases. Nothing is read from disk until the first record check,
/// and nothing is written while the values stay the same.
@MainActor
public final class BatteryHealthHistoryStore {
    public static let shared = BatteryHealthHistoryStore()

    private var records: [BatteryHealthRecord]?
    private var lastRecordedDay: Date?
    private var lastRecordedCycles: Int?

    private init() {}

    public static func fileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("ChargeBar", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("health-history.json")
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private func loadIfNeeded() {
        guard records == nil else { return }
        if let data = try? Data(contentsOf: Self.fileURL()),
           let decoded = try? Self.decoder.decode([BatteryHealthRecord].self, from: data) {
            records = decoded
        } else {
            records = []
        }
        if let last = records?.last {
            lastRecordedDay = Calendar.current.startOfDay(for: last.date)
            lastRecordedCycles = last.cycleCount
        }
    }

    /// Records a snapshot when the day changed or the cycle count went up.
    public func recordIfNeeded(_ snap: BatterySnapshot, now: Date = Date()) {
        guard snap.internalBatteryPresent, snap.designCapacityMAh > 0 else { return }
        let today = Calendar.current.startOfDay(for: now)
        if records == nil {
            // Cheap in-memory gate before touching disk: skip if we already know today's state.
            loadIfNeeded()
        }
        if let day = lastRecordedDay, day == today, let cycles = lastRecordedCycles, cycles == snap.cycleCount {
            return
        }
        loadIfNeeded()
        let record = BatteryHealthRecord(
            date: now,
            healthPercent: (snap.healthPercent * 10).rounded() / 10,
            designCapacityMAh: snap.designCapacityMAh,
            maxCapacityMAh: snap.nominalCapacityMAh > 0 ? snap.nominalCapacityMAh : snap.rawMaxCapacityMAh,
            cycleCount: snap.cycleCount,
            temperatureC: snap.temperatureC.map { ($0 * 10).rounded() / 10 }
        )
        var list = records ?? []
        if let day = lastRecordedDay, day == today, !list.isEmpty {
            // Same day but cycle count changed: replace today's entry.
            list[list.count - 1] = record
        } else {
            list.append(record)
        }
        // Keep about ten years of daily records.
        if list.count > 3700 { list.removeFirst(list.count - 3700) }
        records = list
        lastRecordedDay = today
        lastRecordedCycles = snap.cycleCount
        if let data = try? Self.encoder.encode(list) {
            try? data.write(to: Self.fileURL(), options: .atomic)
        }
    }

    public func loadRecords() -> [BatteryHealthRecord] {
        loadIfNeeded()
        return records ?? []
    }

    public static func csv(_ records: [BatteryHealthRecord]) -> String {
        let iso = ISO8601DateFormatter()
        var lines = ["date,health_percent,design_capacity_mah,max_capacity_mah,cycle_count,temperature_c"]
        for r in records {
            let temp = r.temperatureC.map { String(format: "%.1f", $0) } ?? ""
            lines.append("\(iso.string(from: r.date)),\(String(format: "%.1f", r.healthPercent)),\(r.designCapacityMAh),\(r.maxCapacityMAh),\(r.cycleCount),\(temp)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func json(_ records: [BatteryHealthRecord]) -> Data {
        (try? encoder.encode(records)) ?? Data("[]".utf8)
    }
}

// MARK: - System power history (Mac App Store build replaces per-app energy rankings)

public struct SystemPowerPoint: Codable, Equatable, Sendable {
    public var timestamp: Date
    public var watts: Double
    public var percentage: Int
}

/// Compact Mac-wide battery and wattage history: one point every five minutes, 30 days kept.
@MainActor
public final class SystemPowerHistoryStore {
    public static let shared = SystemPowerHistoryStore()
    private var points: [SystemPowerPoint]?
    private var lastPersist = Date.distantPast

    private init() {}

    private func url() -> URL {
        BatteryHealthHistoryStore.fileURL().deletingLastPathComponent().appendingPathComponent("system-power-history.json")
    }

    private func loadIfNeeded() {
        guard points == nil else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: url()), let decoded = try? dec.decode([SystemPowerPoint].self, from: data) {
            points = decoded
        } else {
            points = []
        }
    }

    public func record(watts: Double, percentage: Int, now: Date = Date()) {
        loadIfNeeded()
        points?.append(SystemPowerPoint(timestamp: now, watts: (watts * 10).rounded() / 10, percentage: percentage))
        let cutoff = now.addingTimeInterval(-30 * 24 * 3600)
        points?.removeAll { $0.timestamp < cutoff }
        if now.timeIntervalSince(lastPersist) >= 1800 {
            persist(now: now)
        }
    }

    public func persist(now: Date = Date()) {
        guard let points else { return }
        lastPersist = now
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(points) {
            try? data.write(to: url(), options: .atomic)
        }
    }

    /// Averages points into buckets across the requested window.
    public func series(hours: Double, buckets: Int = 48) -> [Double] {
        loadIfNeeded()
        guard let points, !points.isEmpty else { return [] }
        let now = Date()
        let start = now.addingTimeInterval(-hours * 3600)
        var sums = Array(repeating: 0.0, count: buckets)
        var counts = Array(repeating: 0, count: buckets)
        for p in points where p.timestamp >= start {
            let frac = p.timestamp.timeIntervalSince(start) / (hours * 3600)
            let idx = min(buckets - 1, max(0, Int(frac * Double(buckets))))
            sums[idx] += p.watts
            counts[idx] += 1
        }
        return (0..<buckets).compactMap { counts[$0] > 0 ? sums[$0] / Double(counts[$0]) : nil }
    }
}
