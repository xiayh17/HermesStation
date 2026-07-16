import Foundation

public enum ModelCapability: String, Codable, CaseIterable, Identifiable, Sendable {
    case chat
    case coding
    case reasoning
    case tools
    case vision
    case web
    case image
    case audio

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .chat: return "Chat"
        case .coding: return "Coding"
        case .reasoning: return "Reasoning"
        case .tools: return "Tools"
        case .vision: return "Vision"
        case .web: return "Web"
        case .image: return "Image"
        case .audio: return "Audio"
        }
    }
}

public struct SavedModelEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var displayName: String
    public var modelName: String
    public var isEnabled: Bool
    public var capabilities: [ModelCapability]

    public init(id: UUID, displayName: String, modelName: String, isEnabled: Bool, capabilities: [ModelCapability]) {
        self.id = id
        self.displayName = displayName
        self.modelName = modelName
        self.isEnabled = isEnabled
        self.capabilities = capabilities
    }

    public static func blank(name: String = "New Model") -> SavedModelEntry {
        SavedModelEntry(
            id: UUID(),
            displayName: name,
            modelName: "",
            isEnabled: true,
            capabilities: [.chat]
        )
    }
}

public struct SavedProviderConnection: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var displayName: String
    public var providerID: String
    public var baseURL: String
    public var apiKey: String
    public var isEnabled: Bool
    public var models: [SavedModelEntry]

    public init(
        id: UUID,
        displayName: String,
        providerID: String,
        baseURL: String,
        apiKey: String,
        isEnabled: Bool,
        models: [SavedModelEntry]
    ) {
        self.id = id
        self.displayName = displayName
        self.providerID = providerID
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.isEnabled = isEnabled
        self.models = models
    }

    public static func blank(name: String = "New Provider") -> SavedProviderConnection {
        SavedProviderConnection(
            id: UUID(),
            displayName: name,
            providerID: "",
            baseURL: "",
            apiKey: "",
            isEnabled: true,
            models: [SavedModelEntry.blank()]
        )
    }

    private static let kimiCodingBaseURL = "https://api.kimi.com/coding/v1"
    private static let kimiCodingAnthropicBaseURL = "https://api.kimi.com/coding"

    public static func normalizedBaseURL(providerID: String, baseURL: String) -> String {
        let trimmedBaseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBaseURL.isEmpty else { return "" }

        let normalizedProviderID = HermesProviderDescriptor.resolve(providerID)?.id
            ?? providerID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let strippedBaseURL: String
        if trimmedBaseURL.hasSuffix("/") {
            strippedBaseURL = String(trimmedBaseURL.dropLast())
        } else {
            strippedBaseURL = trimmedBaseURL
        }

        if normalizedProviderID == "kimi-coding",
           strippedBaseURL.caseInsensitiveCompare("https://api.kimi.com/coding") == .orderedSame {
            return kimiCodingBaseURL
        }

        if normalizedProviderID == "anthropic",
           strippedBaseURL.caseInsensitiveCompare("https://api.kimi.com/coding/v1") == .orderedSame {
            return kimiCodingAnthropicBaseURL
        }

        return strippedBaseURL
    }

    public static func hasKimiCodingV1Issue(providerID: String, baseURL: String) -> Bool {
        let normalizedProviderID = HermesProviderDescriptor.resolve(providerID)?.id
            ?? providerID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalizedProviderID == "kimi-coding" else { return false }

        let trimmedBaseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBaseURL.isEmpty else { return false }

        let strippedBaseURL: String
        if trimmedBaseURL.hasSuffix("/") {
            strippedBaseURL = String(trimmedBaseURL.dropLast())
        } else {
            strippedBaseURL = trimmedBaseURL
        }

        return strippedBaseURL.caseInsensitiveCompare("https://api.kimi.com/coding") == .orderedSame
    }

    public static func isKimiCodingPlanAnthropicRoute(providerID: String, baseURL: String) -> Bool {
        let normalizedProviderID = HermesProviderDescriptor.resolve(providerID)?.id
            ?? providerID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalizedProviderID == "anthropic" else { return false }

        let trimmedBaseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBaseURL.isEmpty else { return false }

        let strippedBaseURL: String
        if trimmedBaseURL.hasSuffix("/") {
            strippedBaseURL = String(trimmedBaseURL.dropLast())
        } else {
            strippedBaseURL = trimmedBaseURL
        }

        return strippedBaseURL.caseInsensitiveCompare(kimiCodingAnthropicBaseURL) == .orderedSame
    }
}

public struct AppSettings: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var displayName: String
    public var profileName: String
    public var projectRootPath: String
    public var workspaceRootPath: String
    public var launcherPath: String
    public var refreshIntervalSeconds: Double
    public var autoCleanupDuplicateGateways: Bool
    public var autoRestartOnStaleRuntime: Bool
    public var modelProviders: [SavedProviderConnection]

    public init(
        id: UUID,
        displayName: String,
        profileName: String,
        projectRootPath: String,
        workspaceRootPath: String,
        launcherPath: String,
        refreshIntervalSeconds: Double,
        autoCleanupDuplicateGateways: Bool = true,
        autoRestartOnStaleRuntime: Bool = true,
        modelProviders: [SavedProviderConnection] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.profileName = profileName
        self.projectRootPath = projectRootPath
        self.workspaceRootPath = workspaceRootPath
        self.launcherPath = launcherPath
        self.refreshIntervalSeconds = refreshIntervalSeconds
        self.autoCleanupDuplicateGateways = autoCleanupDuplicateGateways
        self.autoRestartOnStaleRuntime = autoRestartOnStaleRuntime
        self.modelProviders = modelProviders
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        displayName = try container.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        profileName = try container.decodeIfPresent(String.self, forKey: .profileName) ?? ""
        projectRootPath = try container.decodeIfPresent(String.self, forKey: .projectRootPath) ?? ""
        workspaceRootPath = try container.decodeIfPresent(String.self, forKey: .workspaceRootPath) ?? ""
        launcherPath = try container.decodeIfPresent(String.self, forKey: .launcherPath) ?? ""
        refreshIntervalSeconds = try container.decodeIfPresent(Double.self, forKey: .refreshIntervalSeconds) ?? 5
        autoCleanupDuplicateGateways = try container.decodeIfPresent(Bool.self, forKey: .autoCleanupDuplicateGateways) ?? true
        autoRestartOnStaleRuntime = try container.decodeIfPresent(Bool.self, forKey: .autoRestartOnStaleRuntime) ?? true
        modelProviders = try container.decodeIfPresent([SavedProviderConnection].self, forKey: .modelProviders) ?? []
    }

    public static let `default` = AppSettings(
        id: UUID(),
        displayName: "yong",
        profileName: "yong",
        projectRootPath: "/Users/xiayh/Projects/install_hermers",
        workspaceRootPath: "/Users/xiayh/Documents/hermers_workspace",
        launcherPath: "/Users/xiayh/Projects/install_hermers/run-hermes-local.sh",
        refreshIntervalSeconds: 5,
        autoCleanupDuplicateGateways: true,
        autoRestartOnStaleRuntime: true,
        modelProviders: []
    )

    public static func blank(name: String = "New Profile") -> AppSettings {
        AppSettings(
            id: UUID(),
            displayName: name,
            profileName: "",
            projectRootPath: "",
            workspaceRootPath: "",
            launcherPath: "",
            refreshIntervalSeconds: 5,
            autoCleanupDuplicateGateways: true,
            autoRestartOnStaleRuntime: true,
            modelProviders: []
        )
    }
}

public struct AppSettingsStoreFile: Codable, Equatable, Sendable {
    public var activeProfileID: UUID
    public var profiles: [AppSettings]

    public init(activeProfileID: UUID, profiles: [AppSettings]) {
        self.activeProfileID = activeProfileID
        self.profiles = profiles
    }

    public static let `default` = AppSettingsStoreFile(
        activeProfileID: AppSettings.default.id,
        profiles: [.default]
    )
}
