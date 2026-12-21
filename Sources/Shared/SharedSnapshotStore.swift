import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

public final class SharedSnapshotStore: @unchecked Sendable {
    public static let shared = SharedSnapshotStore()

    public static var appGroupIdentifier: String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "ChargeBarAppGroup") as? String,
              !raw.isEmpty,
              !raw.contains("$("),
              !raw.hasPrefix("group.") else {
            return nil
        }
        return raw
    }

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private init() {}

    public func snapshotFileURL() -> URL {
        if let groupID = Self.appGroupIdentifier,
           let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) {
            return container.appendingPathComponent("chargebar-snapshot.json")
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = appSupport.appendingPathComponent("ChargeBar", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("snapshot.json")
    }

    public func save(_ payload: SharedChargeBarPayload, reloadWidgets: Bool = true) {
        let url = snapshotFileURL()
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try encoder.encode(payload)
            try data.write(to: url, options: .atomic)
            if reloadWidgets {
                #if canImport(WidgetKit)
                WidgetCenter.shared.reloadAllTimelines()
                #endif
            }
        } catch {
            // Best-effort local persistence
        }
    }

    public func load() -> SharedChargeBarPayload {
        let url = snapshotFileURL()
        if let data = try? Data(contentsOf: url),
           let decoded = try? decoder.decode(SharedChargeBarPayload.self, from: data) {
            return decoded
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        if let fallback = appSupport?.appendingPathComponent("ChargeBar/snapshot.json"),
           fallback != url,
           let data = try? Data(contentsOf: fallback),
           let decoded = try? decoder.decode(SharedChargeBarPayload.self, from: data) {
            return decoded
        }
        return .placeholder
    }
}
