import Foundation

public struct RuntimePlatformState: Decodable, Sendable {
    public let state: String?
    public let errorCode: String?
    public let errorMessage: String?
    public let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case state
        case errorCode = "error_code"
        case errorMessage = "error_message"
        case updatedAt = "updated_at"
    }
}

public struct RuntimeSessionInfo: Decodable, Sendable {
    public let sessionKey: String?
    public let model: String?

    enum CodingKeys: String, CodingKey {
        case sessionKey = "session_key"
        case model
    }
}

public struct RuntimeModelOverrideInfo: Decodable, Sendable {
    public let sessionKey: String?
    public let overrideModel: String?

    enum CodingKeys: String, CodingKey {
        case sessionKey = "session_key"
        case overrideModel = "override_model"
    }
}

public struct RuntimeStatus: Decodable, Sendable {
    public let gatewayState: String?
    public let exitReason: String?
    public let restartRequested: Bool?
    public let activeAgents: Int?
    public let updatedAt: String?
    public let pid: Int?
    public let platforms: [String: RuntimePlatformState]
    public let activeSessions: [String: [RuntimeSessionInfo]]?
    public let modelOverrides: [String: [RuntimeModelOverrideInfo]]?

    enum CodingKeys: String, CodingKey {
        case gatewayState = "gateway_state"
        case exitReason = "exit_reason"
        case restartRequested = "restart_requested"
        case activeAgents = "active_agents"
        case updatedAt = "updated_at"
        case pid
        case platforms
        case activeSessions = "active_sessions"
        case modelOverrides = "model_overrides"
    }
}

public struct HermesReleaseInfo: Sendable {
    public let currentVersion: String?
    public let currentTag: String?
    public let latestVersion: String?
    public let latestTag: String?
    public let releaseURL: URL?
    public let publishedAt: String?
    public let body: String?
    public let isUpdateAvailable: Bool
    public let globalHermesPath: String?
    public let globalHermesTarget: String?
    public let globalHermesVersion: String?
    public let isGlobalHermesMatching: Bool
    public let fetchError: String?

    public init(
        currentVersion: String?,
        currentTag: String?,
        latestVersion: String?,
        latestTag: String?,
        releaseURL: URL?,
        publishedAt: String?,
        body: String?,
        isUpdateAvailable: Bool,
        globalHermesPath: String?,
        globalHermesTarget: String?,
        globalHermesVersion: String?,
        isGlobalHermesMatching: Bool,
        fetchError: String?
    ) {
        self.currentVersion = currentVersion
        self.currentTag = currentTag
        self.latestVersion = latestVersion
        self.latestTag = latestTag
        self.releaseURL = releaseURL
        self.publishedAt = publishedAt
        self.body = body
        self.isUpdateAvailable = isUpdateAvailable
        self.globalHermesPath = globalHermesPath
        self.globalHermesTarget = globalHermesTarget
        self.globalHermesVersion = globalHermesVersion
        self.isGlobalHermesMatching = isGlobalHermesMatching
        self.fetchError = fetchError
    }
}

public struct GitHubRelease: Decodable, Sendable {
    public let tagName: String
    public let name: String?
    public let htmlUrl: String?
    public let publishedAt: String?
    public let body: String?
    public let prerelease: Bool
    public let draft: Bool

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case htmlUrl = "html_url"
        case publishedAt = "published_at"
        case body
        case prerelease
        case draft
    }
}

public struct EndpointSourceSnapshot: Sendable {
    public let label: String
    public let value: String?
    public let detail: String?
    public let isMismatch: Bool

    public init(label: String, value: String?, detail: String?, isMismatch: Bool) {
        self.label = label
        self.value = value
        self.detail = detail
        self.isMismatch = isMismatch
    }
}

public struct CredentialPoolEntrySnapshot: Identifiable, Sendable {
    public let id: String
    public let label: String
    public let source: String?
    public let baseURL: String?
    public let requestCount: Int?

    public init(id: String, label: String, source: String?, baseURL: String?, requestCount: Int?) {
        self.id = id
        self.label = label
        self.source = source
        self.baseURL = baseURL
        self.requestCount = requestCount
    }
}

public struct LatestRequestDumpSnapshot: Sendable {
    public let fileURL: URL
    public let timestamp: String?
    public let reason: String?
    public let method: String?
    public let requestURL: String?
    public let requestBaseURL: String?
    public let model: String?
    public let errorType: String?
    public let errorMessage: String?

    public init(
        fileURL: URL,
        timestamp: String?,
        reason: String?,
        method: String?,
        requestURL: String?,
        requestBaseURL: String?,
        model: String?,
        errorType: String?,
        errorMessage: String?
    ) {
        self.fileURL = fileURL
        self.timestamp = timestamp
        self.reason = reason
        self.method = method
        self.requestURL = requestURL
        self.requestBaseURL = requestBaseURL
        self.model = model
        self.errorType = errorType
        self.errorMessage = errorMessage
    }
}

public struct EndpointTransparencySnapshot: Sendable {
    public let provider: String
    public let model: String
    public let configBaseURL: String?
    public let envBaseURLKey: String?
    public let envBaseURL: String?
    public let credentialPoolEntries: [CredentialPoolEntrySnapshot]
    public let latestRequestDump: LatestRequestDumpSnapshot?
    public let sourceRows: [EndpointSourceSnapshot]
    public let isThirdPartyAnthropicRoute: Bool

    public init(
        provider: String,
        model: String,
        configBaseURL: String?,
        envBaseURLKey: String?,
        envBaseURL: String?,
        credentialPoolEntries: [CredentialPoolEntrySnapshot],
        latestRequestDump: LatestRequestDumpSnapshot?,
        sourceRows: [EndpointSourceSnapshot],
        isThirdPartyAnthropicRoute: Bool
    ) {
        self.provider = provider
        self.model = model
        self.configBaseURL = configBaseURL
        self.envBaseURLKey = envBaseURLKey
        self.envBaseURL = envBaseURL
        self.credentialPoolEntries = credentialPoolEntries
        self.latestRequestDump = latestRequestDump
        self.sourceRows = sourceRows
        self.isThirdPartyAnthropicRoute = isThirdPartyAnthropicRoute
    }

    public var hasMismatch: Bool {
        sourceRows.contains(where: \.isMismatch)
    }
}

public struct GatewayProcessInfo: Identifiable, Sendable {
    public let id: Int
    public let command: String
    public let startTime: Date?
    public let isLaunchdManaged: Bool
    public let isAuthoritative: Bool

    public init(id: Int, command: String, startTime: Date?, isLaunchdManaged: Bool, isAuthoritative: Bool) {
        self.id = id
        self.command = command
        self.startTime = startTime
        self.isLaunchdManaged = isLaunchdManaged
        self.isAuthoritative = isAuthoritative
    }
}

public struct HermesAliasScript: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let path: String
    public let content: String
    public let isStandard: Bool

    public init(id: String, name: String, path: String, content: String, isStandard: Bool) {
        self.id = id
        self.name = name
        self.path = path
        self.content = content
        self.isStandard = isStandard
    }
}

public struct HermesProfileAlignment: Equatable, Sendable {
    public let expectedProfile: String
    public let stickyProfile: String?
    public let hermesRootPath: String
    public let profileHomePath: String

    public init(expectedProfile: String, stickyProfile: String?, hermesRootPath: String, profileHomePath: String) {
        self.expectedProfile = expectedProfile
        self.stickyProfile = stickyProfile
        self.hermesRootPath = hermesRootPath
        self.profileHomePath = profileHomePath
    }

    public var isAligned: Bool {
        let sticky = stickyProfile?.trimmingCharacters(in: .whitespacesAndNewlines)
        return sticky == expectedProfile || (expectedProfile == "default" && (sticky?.isEmpty ?? true))
    }

    public var stickyDisplayName: String {
        guard let stickyProfile, !stickyProfile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "default"
        }
        return stickyProfile
    }
}

public enum ServiceStatus: String, Sendable {
    case running
    case stopped
    case degraded
    case unknown

    public var symbol: String {
        switch self {
        case .running: return "bolt.circle.fill"
        case .stopped: return "bolt.slash.circle"
        case .degraded: return "exclamationmark.triangle.fill"
        case .unknown: return "questionmark.circle"
        }
    }
}

public struct GatewaySnapshot: Sendable {
    /// 快照契约版本。任何字段语义变化都必须递增，消费者（GUI/CLI/MCP）据此判断兼容性。
    public static let schemaVersion = 1

    public var serviceInstalled: Bool
    public var serviceLoaded: Bool
    public var serviceStatus: ServiceStatus
    public var runtime: RuntimeStatus?
    public var authoritativeGatewayPID: Int?
    public var pidFilePID: Int?
    public var runtimeIsStale: Bool
    public var runtimeStaleReason: String?
    public var duplicateGatewayPIDs: [Int]
    public var gatewayProcesses: [GatewayProcessInfo]
    public var endpointTransparency: EndpointTransparencySnapshot?
    public var releaseInfo: HermesReleaseInfo?
    public var aliases: [HermesAliasScript]
    public var profileAlignment: HermesProfileAlignment?
    public var doctorReport: HermesDoctorReport?
    public var sessions: SessionSummary
    public var agentSessions: AgentSessionSummary
    public var sessionBindings: [SessionBindingEntry]
    public var recentAgentActivityCount: Int
    public var usage: ModelUsageSummary
    public var lastCommandOutput: String?

    public init(
        serviceInstalled: Bool,
        serviceLoaded: Bool,
        serviceStatus: ServiceStatus,
        runtime: RuntimeStatus?,
        authoritativeGatewayPID: Int?,
        pidFilePID: Int?,
        runtimeIsStale: Bool,
        runtimeStaleReason: String?,
        duplicateGatewayPIDs: [Int],
        gatewayProcesses: [GatewayProcessInfo],
        endpointTransparency: EndpointTransparencySnapshot?,
        releaseInfo: HermesReleaseInfo?,
        aliases: [HermesAliasScript],
        profileAlignment: HermesProfileAlignment?,
        doctorReport: HermesDoctorReport?,
        sessions: SessionSummary,
        agentSessions: AgentSessionSummary,
        sessionBindings: [SessionBindingEntry],
        recentAgentActivityCount: Int,
        usage: ModelUsageSummary,
        lastCommandOutput: String?
    ) {
        self.serviceInstalled = serviceInstalled
        self.serviceLoaded = serviceLoaded
        self.serviceStatus = serviceStatus
        self.runtime = runtime
        self.authoritativeGatewayPID = authoritativeGatewayPID
        self.pidFilePID = pidFilePID
        self.runtimeIsStale = runtimeIsStale
        self.runtimeStaleReason = runtimeStaleReason
        self.duplicateGatewayPIDs = duplicateGatewayPIDs
        self.gatewayProcesses = gatewayProcesses
        self.endpointTransparency = endpointTransparency
        self.releaseInfo = releaseInfo
        self.aliases = aliases
        self.profileAlignment = profileAlignment
        self.doctorReport = doctorReport
        self.sessions = sessions
        self.agentSessions = agentSessions
        self.sessionBindings = sessionBindings
        self.recentAgentActivityCount = recentAgentActivityCount
        self.usage = usage
        self.lastCommandOutput = lastCommandOutput
    }

    public static let empty = GatewaySnapshot(
        serviceInstalled: false,
        serviceLoaded: false,
        serviceStatus: .unknown,
        runtime: nil,
        authoritativeGatewayPID: nil,
        pidFilePID: nil,
        runtimeIsStale: false,
        runtimeStaleReason: nil,
        duplicateGatewayPIDs: [],
        gatewayProcesses: [],
        endpointTransparency: nil,
        releaseInfo: nil,
        aliases: [],
        profileAlignment: nil,
        doctorReport: nil,
        sessions: SessionSummary(totalCount: 0, recent: []),
        agentSessions: .empty,
        sessionBindings: [],
        recentAgentActivityCount: 0,
        usage: .empty,
        lastCommandOutput: nil
    )

    public var hasDuplicateGatewayProcesses: Bool {
        gatewayProcesses.count > 1
    }

    public var trustedRuntime: RuntimeStatus? {
        runtimeIsStale ? nil : runtime
    }

    public var liveAgentCount: Int {
        trustedRuntime?.activeAgents ?? 0
    }

    public var effectiveLiveAgentCount: Int {
        max(liveAgentCount, recentAgentActivityCount)
    }

    public var liveAgentCountIsEstimated: Bool {
        liveAgentCount == 0 && recentAgentActivityCount > 0
    }

    public var liveAgentCountDisplay: String {
        liveAgentCountIsEstimated ? "~\(effectiveLiveAgentCount)" : "\(effectiveLiveAgentCount)"
    }

    public var boundSessionCount: Int {
        sessionBindings.count
    }

    public var liveBindingKeys: Set<String> {
        Set(
            trustedRuntime?.activeSessions?.values
                .flatMap { $0 }
                .compactMap(\.sessionKey) ?? []
        )
    }

    public func bindingEntry(for sessionID: String) -> SessionBindingEntry? {
        sessionBindings.first { $0.sessionID == sessionID }
    }

    public func bindingEntries(for platformID: String) -> [SessionBindingEntry] {
        sessionBindings.filter { $0.resolvedPlatformID == platformID }
    }

    public func isBindingLive(_ binding: SessionBindingEntry) -> Bool {
        liveBindingKeys.contains(binding.sessionKey)
    }

    public var displayPlatforms: [String: RuntimePlatformState]? {
        runtime?.platforms
    }

    public var menuBarSymbol: String {
        serviceStatus.symbol
    }
}
