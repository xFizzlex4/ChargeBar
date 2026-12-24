import Foundation

/// Versioned, resilient settings model persisted atomically as JSON in
/// Application Support (~/Library/Application Support/ChargeBar/settings.json
/// for Direct builds, and the sandbox container's Application Support for MAS).
public struct ChargeBarSettings: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var menuBarTheme: MenuBarTheme
    public var wattageConfig: MenuBarWattageConfig
    public var appearanceMode: AppAppearanceMode
    public var menuBarPinnedDevice: String
    public var chargeLimitConfig: ChargeLimitConfig
    public var alertProfiles: [AlertProfile]
    public var activeAlertProfileID: UUID

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        menuBarTheme: MenuBarTheme = .iPhonePill,
        wattageConfig: MenuBarWattageConfig = .default,
        appearanceMode: AppAppearanceMode = .system,
        menuBarPinnedDevice: String = MenuBarDevicePin.none,
        chargeLimitConfig: ChargeLimitConfig = ChargeLimitConfig(),
        alertProfiles: [AlertProfile] = AlertProfile.defaultProfiles(),
        activeAlertProfileID: UUID? = nil
    ) {
        let profiles = alertProfiles.isEmpty ? AlertProfile.defaultProfiles() : alertProfiles
        let resolvedActiveID: UUID
        if let activeAlertProfileID, profiles.contains(where: { $0.id == activeAlertProfileID }) {
            resolvedActiveID = activeAlertProfileID
        } else {
            resolvedActiveID = profiles[0].id
        }
        self.schemaVersion = schemaVersion
        self.menuBarTheme = menuBarTheme
        self.wattageConfig = wattageConfig
        self.appearanceMode = appearanceMode
        self.menuBarPinnedDevice = menuBarPinnedDevice
        self.chargeLimitConfig = chargeLimitConfig
        self.alertProfiles = profiles
        self.activeAlertProfileID = resolvedActiveID
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case menuBarTheme
        case wattageConfig
        case appearanceMode
        case menuBarPinnedDevice
        case chargeLimitConfig
        case alertProfiles
        case activeAlertProfileID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let schema = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        let theme = try c.decodeIfPresent(MenuBarTheme.self, forKey: .menuBarTheme) ?? .iPhonePill
        let wattage = try c.decodeIfPresent(MenuBarWattageConfig.self, forKey: .wattageConfig) ?? .default
        let appearance = try c.decodeIfPresent(AppAppearanceMode.self, forKey: .appearanceMode) ?? .system
        let pinned = try c.decodeIfPresent(String.self, forKey: .menuBarPinnedDevice) ?? MenuBarDevicePin.none
        let limit = try c.decodeIfPresent(ChargeLimitConfig.self, forKey: .chargeLimitConfig) ?? ChargeLimitConfig()
        let decodedProfiles = try c.decodeIfPresent([AlertProfile].self, forKey: .alertProfiles) ?? []
        let activeID = try c.decodeIfPresent(UUID.self, forKey: .activeAlertProfileID)

        self.init(
            schemaVersion: max(schema, Self.currentSchemaVersion),
            menuBarTheme: theme,
            wattageConfig: wattage,
            appearanceMode: appearance,
            menuBarPinnedDevice: pinned,
            chargeLimitConfig: limit,
            alertProfiles: decodedProfiles,
            activeAlertProfileID: activeID
        )
    }
}

/// Manages durable JSON persistence for all ChargeBar settings, automatically
/// migrating legacy UserDefaults values on first launch and keeping a .bak
/// copy before every atomic overwrite.
public final class SettingsStore: @unchecked Sendable {
    public static let shared = SettingsStore()

    private let lock = NSLock()
    private let fileURL: URL
    private let backupURL: URL
    private var current: ChargeBarSettings

    private static let legacyThemeKey = "chargebar.menuBarTheme.v1"
    private static let legacyChargeLimitKey = "chargebar.chargeLimitConfig.v1"
    private static let legacyAlertProfilesKey = "chargebar.alertProfiles.v1"
    private static let legacyActiveProfileKey = "chargebar.activeAlertProfileID.v1"

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        let dir = appSupport.appendingPathComponent("ChargeBar", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        self.fileURL = dir.appendingPathComponent("settings.json")
        self.backupURL = dir.appendingPathComponent("settings.json.bak")

        if let loaded = Self.decodeFile(at: fileURL) {
            self.current = loaded
        } else if let recovered = Self.decodeFile(at: backupURL) {
            self.current = recovered
            Self.writeAtomically(recovered, to: fileURL, backupURL: backupURL)
        } else {
            let migrated = Self.migrateFromUserDefaults()
            self.current = migrated
            Self.writeAtomically(migrated, to: fileURL, backupURL: backupURL)
        }
    }

    public func load() -> ChargeBarSettings {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    public func update(_ mutate: (inout ChargeBarSettings) -> Void) {
        lock.lock()
        var next = current
        mutate(&next)
        next.schemaVersion = ChargeBarSettings.currentSchemaVersion
        guard next != current else {
            lock.unlock()
            return
        }
        current = next
        let snapshot = next
        lock.unlock()

        Self.writeAtomically(snapshot, to: fileURL, backupURL: backupURL)
        Self.mirrorToUserDefaults(snapshot)
    }

    // MARK: - Helpers

    private static func decodeFile(at url: URL) -> ChargeBarSettings? {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        let dec = JSONDecoder()
        return try? dec.decode(ChargeBarSettings.self, from: data)
    }

    private static func migrateFromUserDefaults(defaults: UserDefaults = .standard) -> ChargeBarSettings {
        let theme: MenuBarTheme
        if let raw = defaults.string(forKey: legacyThemeKey),
           let saved = MenuBarTheme(rawValue: raw) {
            theme = saved
        } else {
            theme = .iPhonePill
        }

        let wattage = MenuBarWattageConfig.load(from: defaults)
        let appearance = AppAppearanceMode.load()
        let pinned = MenuBarDevicePin.load()

        let chargeLimit: ChargeLimitConfig
        if let data = defaults.data(forKey: legacyChargeLimitKey),
           let decoded = try? JSONDecoder().decode(ChargeLimitConfig.self, from: data) {
            chargeLimit = decoded
        } else {
            chargeLimit = ChargeLimitConfig()
        }

        let profiles: [AlertProfile]
        if let data = defaults.data(forKey: legacyAlertProfilesKey),
           let decoded = try? JSONDecoder().decode([AlertProfile].self, from: data),
           !decoded.isEmpty {
            profiles = decoded
        } else {
            profiles = AlertProfile.defaultProfiles()
        }

        let activeID: UUID?
        if let str = defaults.string(forKey: legacyActiveProfileKey),
           let uuid = UUID(uuidString: str) {
            activeID = uuid
        } else {
            activeID = nil
        }

        return ChargeBarSettings(
            menuBarTheme: theme,
            wattageConfig: wattage,
            appearanceMode: appearance,
            menuBarPinnedDevice: pinned,
            chargeLimitConfig: chargeLimit,
            alertProfiles: profiles,
            activeAlertProfileID: activeID
        )
    }

    private static func writeAtomically(_ settings: ChargeBarSettings, to url: URL, backupURL: URL) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(settings) else { return }

        if FileManager.default.fileExists(atPath: url.path) {
            if FileManager.default.fileExists(atPath: backupURL.path) {
                try? FileManager.default.removeItem(at: backupURL)
            }
            try? FileManager.default.copyItem(at: url, to: backupURL)
        }

        try? data.write(to: url, options: .atomic)
    }

    private static func mirrorToUserDefaults(_ settings: ChargeBarSettings, defaults: UserDefaults = .standard) {
        defaults.set(settings.menuBarTheme.rawValue, forKey: legacyThemeKey)
        settings.wattageConfig.save(to: defaults)
        settings.appearanceMode.save()
        MenuBarDevicePin.save(settings.menuBarPinnedDevice)
        if let limitData = try? JSONEncoder().encode(settings.chargeLimitConfig) {
            defaults.set(limitData, forKey: legacyChargeLimitKey)
        }
        if let profilesData = try? JSONEncoder().encode(settings.alertProfiles) {
            defaults.set(profilesData, forKey: legacyAlertProfilesKey)
        }
        defaults.set(settings.activeAlertProfileID.uuidString, forKey: legacyActiveProfileKey)
    }
}
