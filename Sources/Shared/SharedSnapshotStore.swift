import Foundation
import Security
#if canImport(WidgetKit)
import WidgetKit
#endif

public final class SharedSnapshotStore: @unchecked Sendable {
    public static let shared = SharedSnapshotStore()

    /// The App Group both the app and the widget extension are entitled to.
    /// Prefers the expanded ChargeBarAppGroup from Info.plist, then falls back to
    /// the Team ID from the running code signature, so it resolves for any team.
    public static var appGroupIdentifier: String? {
        if let raw = Bundle.main.object(forInfoDictionaryKey: "ChargeBarAppGroup") as? String,
           !raw.isEmpty, !raw.contains("$("), !raw.hasPrefix("group.") {
            return raw
        }
        if let team = codeSignatureTeamIdentifier() {
            return team + ".group.app.chargebar.mac"
        }
        return nil
    }

    private static func codeSignatureTeamIdentifier() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any],
              let team = dict[kSecCodeInfoTeamIdentifier as String] as? String, !team.isEmpty else { return nil }
        return team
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

    /// App Group container file, or nil when this process cannot reach the group.
    public func groupSnapshotFileURL() -> URL? {
        guard let groupID = Self.appGroupIdentifier,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) else {
            return nil
        }
        return container.appendingPathComponent("chargebar-snapshot.json")
    }

    private var legacySnapshotFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport.appendingPathComponent("ChargeBar", isDirectory: true).appendingPathComponent("snapshot.json")
    }

    public func snapshotFileURL() -> URL {
        groupSnapshotFileURL() ?? legacySnapshotFileURL
    }

    public func save(_ payload: SharedChargeBarPayload, reloadWidgets: Bool = true) {
        guard let data = try? encoder.encode(payload) else { return }
        var wrote = false
        if let group = groupSnapshotFileURL() {
            do {
                try FileManager.default.createDirectory(at: group.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: group, options: .atomic)
                wrote = true
            } catch {
                NSLog("ChargeBar: could not write widget snapshot to App Group: \(error.localizedDescription)")
            }
        }
        // Legacy Application Support path only if the App Group is unreachable.
        if !wrote {
            let legacy = legacySnapshotFileURL
            try? FileManager.default.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? data.write(to: legacy, options: .atomic)) != nil { wrote = true }
        }
        if wrote && reloadWidgets {
            #if canImport(WidgetKit)
            WidgetCenter.shared.reloadAllTimelines()
            #endif
        }
    }

    /// Stored snapshot only (no live overlay). Nil when nothing has been saved yet.
    public func loadStored() -> SharedChargeBarPayload? {
        var candidates: [URL] = []
        if let g = groupSnapshotFileURL() { candidates.append(g) }
        candidates.append(legacySnapshotFileURL)
        var best: (SharedChargeBarPayload, Date)?
        for url in candidates {
            guard let data = try? Data(contentsOf: url),
                  let decoded = try? decoder.decode(SharedChargeBarPayload.self, from: data) else { continue }
            if best == nil || decoded.updatedAt > best!.1 { best = (decoded, decoded.updatedAt) }
        }
        return best?.0
    }

    /// Snapshot for display. In the widget extension the Mac battery is always
    /// replaced with a fresh IOKit reading, so Mac stats stay live even if the
    /// snapshot is stale or ChargeBar is not running. Connected devices come from
    /// the snapshot the app writes.
    public func load() -> SharedChargeBarPayload {
        var payload: SharedChargeBarPayload
        if let stored = loadStored() {
            payload = stored
        } else {
            payload = .placeholder
            payload.devices = []
        }
        // Only the widget extension overlays live IOKit data; the app and Shortcuts read what the app saved.
        if Bundle.main.bundlePath.hasSuffix(".appex"), let live = WidgetLiveBatteryReader.read() {
            payload.battery = live
            for i in payload.devices.indices where payload.devices[i].category == .mac {
                payload.devices[i].percentage = live.percentage
                payload.devices[i].isCharging = live.isCharging
            }
        }
        return payload
    }
}
