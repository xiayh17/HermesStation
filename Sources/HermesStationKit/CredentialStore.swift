import Foundation

public struct CredentialSyncOutcome: Equatable, Sendable {
    public let changed: Bool
    public let message: String
    public let backupPath: String?

    public init(changed: Bool, message: String, backupPath: String?) {
        self.changed = changed
        self.message = message
        self.backupPath = backupPath
    }
}

public enum CredentialStoreError: LocalizedError {
    case unreadable(String)
    case corrupted(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let path):
            return "无法读取 \(path)"
        case .corrupted(let path):
            return "\(path) 已存在但不是合法的 JSON 对象。为避免破坏网关凭据，拒绝写入；请先人工检查该文件。"
        }
    }
}

/// `auth.json`（Hermes 网关的凭据池）的受控写入器。
///
/// 铁律（docs/REFACTOR_PLAN.md §3.3 / §5）：
/// - 这是网关私有状态文件，本 App 只在"同步 base_url/补建凭据条目"这一个场景写它；
/// - 写前校验：现存文件解析失败时**拒绝写入**（旧实现会静默用空对象覆盖——数据毁灭级 bug）；
/// - 写前备份到 HermesStation 自己的备份目录（保留最近 5 份），写入本身原子；
/// - 未知字段原样保留（内部用 JSON 字典而非 Codable，避免丢掉 Hermes 新增的键）。
public struct CredentialStore: Sendable {
    public let authStoreURL: URL
    public let backupDirectory: URL

    public init(authStoreURL: URL, backupDirectory: URL) {
        self.authStoreURL = authStoreURL
        self.backupDirectory = backupDirectory
    }

    public func syncCredentialPoolBaseURL(
        providerID: String,
        desiredBaseURL: String,
        apiKey: String,
        descriptor: HermesProviderDescriptor?
    ) throws -> CredentialSyncOutcome {
        let trimmedProviderID = providerID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmedBaseURL = desiredBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAPIKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        precondition(!trimmedProviderID.isEmpty && !trimmedBaseURL.isEmpty, "caller must validate provider/baseURL")

        var root: [String: Any] = [:]
        let fileExists = FileManager.default.fileExists(atPath: authStoreURL.path)
        if fileExists {
            guard let data = try? Data(contentsOf: authStoreURL) else {
                throw CredentialStoreError.unreadable(authStoreURL.path)
            }
            guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                throw CredentialStoreError.corrupted(authStoreURL.path)
            }
            root = json
        }

        var credentialPool = root["credential_pool"] as? [String: Any] ?? [:]
        var entries = credentialPool[trimmedProviderID] as? [[String: Any]] ?? []
        let envVarCandidates = Set(descriptor?.apiKeyEnvVars ?? [])
        let sourceCandidates = Set(envVarCandidates.map { "env:\($0)" })

        var updated = false
        var matchedEntry = false

        for index in entries.indices {
            let source = (entries[index]["source"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let label = (entries[index]["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let shouldUpdate = sourceCandidates.contains(source) || envVarCandidates.contains(label)
            guard shouldUpdate else { continue }
            matchedEntry = true

            let currentBaseURL = (entries[index]["base_url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if currentBaseURL != trimmedBaseURL {
                entries[index]["base_url"] = trimmedBaseURL
                updated = true
            }
            if let primaryEnvVar = descriptor?.primaryAPIKeyEnvVar {
                if label.isEmpty {
                    entries[index]["label"] = primaryEnvVar
                    updated = true
                }
                if source.isEmpty {
                    entries[index]["source"] = "env:\(primaryEnvVar)"
                    updated = true
                }
            }
            if !trimmedAPIKey.isEmpty && (entries[index]["access_token"] as? String ?? "").isEmpty {
                entries[index]["access_token"] = trimmedAPIKey
                updated = true
            }
        }

        if !matchedEntry, let primaryEnvVar = descriptor?.primaryAPIKeyEnvVar, !trimmedAPIKey.isEmpty {
            let nextPriority = entries.compactMap { $0["priority"] as? Int }.max().map { $0 + 1 } ?? 0
            entries.append([
                "id": String(UUID().uuidString.prefix(6)).lowercased(),
                "label": primaryEnvVar,
                "auth_type": "api_key",
                "priority": nextPriority,
                "source": "env:\(primaryEnvVar)",
                "access_token": trimmedAPIKey,
                "base_url": trimmedBaseURL,
                "request_count": 0,
            ])
            updated = true
        }

        guard updated else {
            return CredentialSyncOutcome(
                changed: false,
                message: "Auth pool already matches \(trimmedBaseURL).",
                backupPath: nil
            )
        }

        credentialPool[trimmedProviderID] = entries
        root["version"] = root["version"] ?? 1
        root["credential_pool"] = credentialPool
        root["updated_at"] = ISO8601DateFormatter().string(from: Date())

        let backupPath = fileExists ? try makeBackup() : nil

        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: authStoreURL, options: .atomic)

        return CredentialSyncOutcome(
            changed: true,
            message: "Synced auth.json credential_pool[\(trimmedProviderID)] -> \(trimmedBaseURL).",
            backupPath: backupPath
        )
    }

    // MARK: - Backups

    private static let backupPrefix = "auth-"

    private func makeBackup() throws -> String {
        let fm = FileManager.default
        try fm.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let name = "\(Self.backupPrefix)\(formatter.string(from: Date())).json"
        let target = backupDirectory.appending(path: name)
        if fm.fileExists(atPath: target.path) {
            try? fm.removeItem(at: target)
        }
        try fm.copyItem(at: authStoreURL, to: target)
        pruneBackups(keeping: 5)
        return target.path
    }

    private func pruneBackups(keeping keepCount: Int) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: backupDirectory.path) else { return }
        let backups = names
            .filter { $0.hasPrefix(Self.backupPrefix) && $0.hasSuffix(".json") }
            .sorted(by: >)
        guard backups.count > keepCount else { return }
        for name in backups.dropFirst(keepCount) {
            try? fm.removeItem(at: backupDirectory.appending(path: name))
        }
    }
}
