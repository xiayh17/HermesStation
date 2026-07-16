import Foundation

/// 面向机器消费者（CLI --json / MCP tool）的状态报告。
/// 这是 GatewaySnapshot 的稳定投影：字段增删必须递增 `GatewaySnapshot.schemaVersion`。
public struct StationStatusReport: Codable, Sendable {
    public struct ProcessInfo: Codable, Sendable {
        public let pid: Int
        public let isLaunchdManaged: Bool
        public let isAuthoritative: Bool
        public let command: String
    }

    public struct UsageWindow: Codable, Sendable {
        public let sessions: Int
        public let inputTokens: Int
        public let outputTokens: Int
        public let costUSD: Double
    }

    public let schemaVersion: Int
    public let profile: String
    public let serviceStatus: String
    public let serviceInstalled: Bool
    public let serviceLoaded: Bool
    public let gatewayPID: Int?
    public let pidFilePID: Int?
    public let runtimeIsStale: Bool
    public let runtimeStaleReason: String?
    public let processes: [ProcessInfo]
    public let platforms: [String: String]
    public let provider: String?
    public let model: String?
    public let endpointBaseURL: String?
    public let endpointMismatch: Bool
    public let sessionsTotal: Int
    public let sessionsActive: Int
    public let liveAgentCount: Int
    public let usageLast24h: UsageWindow
    public let profileAligned: Bool?
    public let generatedAt: String

    public init(snapshot: GatewaySnapshot, profileName: String) {
        self.schemaVersion = GatewaySnapshot.schemaVersion
        self.profile = profileName
        self.serviceStatus = snapshot.serviceStatus.rawValue
        self.serviceInstalled = snapshot.serviceInstalled
        self.serviceLoaded = snapshot.serviceLoaded
        self.gatewayPID = snapshot.authoritativeGatewayPID
        self.pidFilePID = snapshot.pidFilePID
        self.runtimeIsStale = snapshot.runtimeIsStale
        self.runtimeStaleReason = snapshot.runtimeStaleReason
        self.processes = snapshot.gatewayProcesses.map {
            ProcessInfo(pid: $0.id, isLaunchdManaged: $0.isLaunchdManaged, isAuthoritative: $0.isAuthoritative, command: $0.command)
        }
        self.platforms = (snapshot.trustedRuntime?.platforms ?? [:]).mapValues { $0.state ?? "unknown" }
        self.provider = snapshot.endpointTransparency?.provider
        self.model = snapshot.endpointTransparency?.model
        self.endpointBaseURL = snapshot.endpointTransparency?.configBaseURL
            ?? snapshot.endpointTransparency?.envBaseURL
        self.endpointMismatch = snapshot.endpointTransparency?.hasMismatch ?? false
        self.sessionsTotal = snapshot.agentSessions.totalCount
        self.sessionsActive = snapshot.agentSessions.activeCount
        self.liveAgentCount = snapshot.effectiveLiveAgentCount
        self.usageLast24h = UsageWindow(
            sessions: snapshot.usage.last24Hours.sessionCount,
            inputTokens: snapshot.usage.last24Hours.inputTokens,
            outputTokens: snapshot.usage.last24Hours.outputTokens,
            costUSD: snapshot.usage.last24Hours.totalCostUSD
        )
        self.profileAligned = snapshot.profileAlignment?.isAligned
        self.generatedAt = ISO8601DateFormatter().string(from: Date())
    }

    public func jsonString() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    /// 面向 agent 的语义化文本（MCP tool 输出用）：先结论，后细节。
    public func renderText() -> String {
        var lines: [String] = []
        let statusLabel: String
        switch serviceStatus {
        case "running": statusLabel = "RUNNING"
        case "stopped": statusLabel = "STOPPED"
        case "degraded": statusLabel = "DEGRADED"
        default: statusLabel = "UNKNOWN"
        }
        var headline = "Gateway [\(profile)]: \(statusLabel)"
        if let gatewayPID {
            headline += " (pid \(gatewayPID))"
        }
        lines.append(headline)

        if runtimeIsStale, let runtimeStaleReason {
            lines.append("⚠ runtime state is STALE: \(runtimeStaleReason)")
        }
        if processes.count > 1 {
            lines.append("⚠ \(processes.count) gateway processes alive (duplicates): \(processes.map { String($0.pid) }.joined(separator: ", "))")
        }
        if profileAligned == false {
            lines.append("⚠ hermes sticky profile does not match this profile")
        }
        if !platforms.isEmpty {
            let parts = platforms.sorted(by: { $0.key < $1.key }).map { "\($0.key)=\($0.value)" }
            lines.append("Platforms: \(parts.joined(separator: ", "))")
        }
        if let provider, let model {
            var modelLine = "Model: \(provider)/\(model)"
            if let endpointBaseURL {
                modelLine += " via \(endpointBaseURL)"
            }
            if endpointMismatch {
                modelLine += "  ⚠ endpoint sources disagree (run station_diagnose)"
            }
            lines.append(modelLine)
        }
        lines.append("Sessions: \(sessionsTotal) total, \(sessionsActive) active, \(liveAgentCount) live agents")
        lines.append(String(
            format: "Last 24h: %d sessions, %d in / %d out tokens, $%.4f",
            usageLast24h.sessions, usageLast24h.inputTokens, usageLast24h.outputTokens, usageLast24h.costUSD
        ))
        return lines.joined(separator: "\n")
    }
}
