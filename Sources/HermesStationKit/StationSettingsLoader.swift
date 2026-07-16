import Foundation

/// 无头读取 HermesStation 的 App 设置（settings.json）。
/// GUI 用 SettingsStore（可写、可观察）；CLI/MCP 用这里（只读）。
public enum StationSettingsLoader {
    public static var settingsURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/HermesStation/settings.json")
    }

    /// GUI 侧 SettingsStore 的旧目录（迁移前）；与其保持一致的回退顺序。
    public static var legacySettingsURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/HermesStationMenuBar/settings.json")
    }

    public static func loadStoreFile() -> AppSettingsStoreFile? {
        for url in [settingsURL, legacySettingsURL] {
            if let data = try? Data(contentsOf: url),
               let decoded = try? JSONDecoder().decode(AppSettingsStoreFile.self, from: data) {
                return decoded
            }
        }
        return nil
    }

    /// 解析生效的 profile：
    /// - `profile == nil` → settings.json 里的 activeProfileID；
    /// - 否则按 profileName 或 displayName 匹配（大小写不敏感）。
    public static func resolveSettings(profile: String? = nil) -> AppSettings? {
        guard let store = loadStoreFile(), !store.profiles.isEmpty else { return nil }
        guard let profile, !profile.isEmpty else {
            return store.profiles.first(where: { $0.id == store.activeProfileID }) ?? store.profiles.first
        }
        let needle = profile.lowercased()
        return store.profiles.first {
            $0.profileName.lowercased() == needle || $0.displayName.lowercased() == needle
        }
    }

    public static func availableProfiles() -> [(displayName: String, profileName: String, isActive: Bool)] {
        guard let store = loadStoreFile() else { return [] }
        return store.profiles.map {
            ($0.displayName, $0.profileName, $0.id == store.activeProfileID)
        }
    }
}
