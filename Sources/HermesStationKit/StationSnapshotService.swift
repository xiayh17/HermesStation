import Foundation

/// 快照装配器：读取所有本地真相源（gateway_state.json、state.db、launchctl、ps、
/// config/.env/auth.json），经 `GatewayReconciler` 对账后产出一个不可变 `GatewaySnapshot`。
///
/// 这是"铁的层"的心脏：GUI、CLI、MCP server 三个客户端消费同一份快照，
/// 谁也不允许绕过它自己拼真相。
public enum StationSnapshotService {
    nonisolated(unsafe) private static var releaseInfoCache: (key: String, loadedAt: Date, info: HermesReleaseInfo)?
    nonisolated(unsafe) private static var endpointTransparencyCache: (key: String, snapshot: EndpointTransparencySnapshot?)?
    nonisolated(unsafe) private static var aliasScriptsCache: (key: String, aliases: [HermesAliasScript])?

    /// 装配完整快照。`includeReleaseInfo: false` 时跳过 GitHub 网络请求（CLI/MCP 快速路径）。
    public static func makeSnapshot(
        settings: AppSettings,
        previousOutput: String? = nil,
        previousDoctorReport: HermesDoctorReport? = nil,
        includeReleaseInfo: Bool = true,
        performDuplicateCleanup: Bool? = nil
    ) async -> GatewaySnapshot {
        let paths = HermesPaths(settings: settings)
        let plistExists = FileManager.default.fileExists(atPath: paths.launchAgentPlist.path)
        async let launchctlLoaded = readLaunchdLoaded(label: paths.launchAgentLabel)
        async let launchdPID = readLaunchdPID(label: paths.launchAgentLabel)
        async let releaseInfo: HermesReleaseInfo? = {
            includeReleaseInfo ? await loadReleaseInfo(settings: settings) : nil
        }()
        let runtime = readRuntimeStatus(at: paths.gatewayState)
        let pidFilePID = readGatewayPID(at: paths.gatewayPID)
        let endpointTransparency = loadEndpointTransparency(paths: paths)
        let agentSessions = SQLiteSessionStore.loadAgents(from: paths.stateDB, paths: paths)
        let sessionBindings = SessionBindingStore.load(from: paths.sessionBindingsURL)
        let recentAgentActivityCount = computeRecentAgentActivityCount(
            sessions: agentSessions.rows,
            bindings: sessionBindings
        )
        let usage = SQLiteSessionStore.loadUsage(from: paths.stateDB)
        let resolvedLaunchdPID = await launchdPID
        let gatewayProcesses = await readGatewayProcesses(settings: settings, launchdPID: resolvedLaunchdPID)
        let sessions = SessionSummary(
            totalCount: agentSessions.totalCount,
            recent: agentSessions.rows.prefix(5).map {
                SessionRow(id: $0.id, title: $0.title, updatedAt: $0.startedAtText, transcriptURL: $0.transcriptURL)
            }
        )

        let duplicateGatewayPIDs = gatewayProcesses.map(\.id)
        let authoritativeGatewayPID = GatewayReconciler.resolveAuthoritativeGatewayPID(
            launchdPID: resolvedLaunchdPID,
            liveGatewayPIDs: duplicateGatewayPIDs,
            pidFilePID: pidFilePID
        )
        let runtimeStaleReason = GatewayReconciler.computeRuntimeStaleReason(
            runtime: runtime,
            authoritativeGatewayPID: authoritativeGatewayPID
        )
        let runtimeIsStale = runtimeStaleReason != nil

        let enrichedProcesses = gatewayProcesses.map {
            GatewayProcessInfo(
                id: $0.id,
                command: $0.command,
                startTime: $0.startTime,
                isLaunchdManaged: $0.isLaunchdManaged,
                isAuthoritative: $0.id == authoritativeGatewayPID
            )
        }

        let serviceStatus: ServiceStatus
        if enrichedProcesses.count > 1 {
            serviceStatus = .degraded
        } else if authoritativeGatewayPID != nil {
            let states = (runtimeIsStale ? nil : runtime)?.platforms.values.compactMap { $0.state } ?? []
            if states.contains(where: { $0 != "connected" }) {
                serviceStatus = .degraded
            } else {
                serviceStatus = .running
            }
        } else if await launchctlLoaded {
            serviceStatus = .degraded
        } else if plistExists {
            serviceStatus = .stopped
        } else {
            serviceStatus = .unknown
        }

        let shouldCleanup = performDuplicateCleanup ?? settings.autoCleanupDuplicateGateways
        if shouldCleanup,
           enrichedProcesses.count > 1,
           let keptPID = authoritativeGatewayPID {
            let targets = enrichedProcesses.filter { $0.id != keptPID }.map(\.id)
            for pid in targets {
                _ = try? await CommandRunner.run("/bin/kill", ["-9", "\(pid)"])
            }
        }

        let aliases = loadAliasScripts(settings: settings)
        let profileAlignment = loadProfileAlignment(settings: settings, paths: paths)
        let doctorReport = previousDoctorReport?.profileName == settings.profileName ? previousDoctorReport : nil

        return GatewaySnapshot(
            serviceInstalled: plistExists,
            serviceLoaded: await launchctlLoaded,
            serviceStatus: serviceStatus,
            runtime: runtime,
            authoritativeGatewayPID: authoritativeGatewayPID,
            pidFilePID: pidFilePID,
            runtimeIsStale: runtimeIsStale,
            runtimeStaleReason: runtimeStaleReason,
            duplicateGatewayPIDs: enrichedProcesses.map(\.id),
            gatewayProcesses: enrichedProcesses,
            endpointTransparency: endpointTransparency,
            releaseInfo: await releaseInfo,
            aliases: aliases,
            profileAlignment: profileAlignment,
            doctorReport: doctorReport,
            sessions: sessions,
            agentSessions: agentSessions,
            sessionBindings: sessionBindings,
            recentAgentActivityCount: recentAgentActivityCount,
            usage: usage,
            lastCommandOutput: previousOutput
        )
    }

    // MARK: - Profile / release / global hermes

    static func loadProfileAlignment(settings: AppSettings, paths: HermesPaths) -> HermesProfileAlignment {
        let stickyURL = paths.hermesRoot.appending(path: "active_profile")
        let stickyProfile = (try? String(contentsOf: stickyURL, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return HermesProfileAlignment(
            expectedProfile: settings.profileName,
            stickyProfile: stickyProfile,
            hermesRootPath: paths.hermesRoot.path,
            profileHomePath: paths.hermesHome.path
        )
    }

    static func loadReleaseInfo(settings: AppSettings) async -> HermesReleaseInfo {
        let cacheKey = releaseInfoCacheKey(settings: settings)
        if let cached = releaseInfoCache,
           cached.key == cacheKey,
           Date().timeIntervalSince(cached.loadedAt) < 300 {
            return cached.info
        }

        let current = await readInstalledHermesVersion(settings: settings)
        let (release, error) = await fetchLatestHermesRelease()
        let global = await resolveGlobalHermes(settings: settings)
        let info: HermesReleaseInfo

        if let release = release {
            let currentTag = extractTag(from: current)
            let latestTag = release.tagName
            let isUpdate: Bool = {
                guard let ct = currentTag else { return false }
                return ct != latestTag
            }()
            info = HermesReleaseInfo(
                currentVersion: current,
                currentTag: currentTag,
                latestVersion: release.name ?? release.tagName,
                latestTag: latestTag,
                releaseURL: release.htmlUrl.flatMap { URL(string: $0) },
                publishedAt: release.publishedAt,
                body: release.body,
                isUpdateAvailable: isUpdate,
                globalHermesPath: global.path,
                globalHermesTarget: global.target,
                globalHermesVersion: global.version,
                isGlobalHermesMatching: global.isMatching,
                fetchError: nil
            )
        } else {
            info = HermesReleaseInfo(
                currentVersion: current,
                currentTag: extractTag(from: current),
                latestVersion: nil,
                latestTag: nil,
                releaseURL: nil,
                publishedAt: nil,
                body: nil,
                isUpdateAvailable: false,
                globalHermesPath: global.path,
                globalHermesTarget: global.target,
                globalHermesVersion: global.version,
                isGlobalHermesMatching: global.isMatching,
                fetchError: error
            )
        }

        releaseInfoCache = (key: cacheKey, loadedAt: Date(), info: info)
        return info
    }

    private static func releaseInfoCacheKey(settings: AppSettings) -> String {
        [
            settings.profileName,
            settings.projectRootPath,
            settings.launcherPath
        ].joined(separator: "|")
    }

    static func resolveGlobalHermes(settings: AppSettings) async -> (path: String?, target: String?, version: String?, isMatching: Bool) {
        let paths = HermesPaths(settings: settings)
        let expected = paths.launcher.path
        let legacyExpected = paths.projectRoot.appending(path: "hermes-agent/venv/bin/hermes").path
        let whichResult = try? await CommandRunner.run("/usr/bin/which", ["hermes"])
        guard whichResult?.status == 0 else {
            return (nil, nil, nil, false)
        }
        let path = whichResult!.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let readlinkResult = try? await CommandRunner.run("/usr/bin/readlink", [path])
        let target = readlinkResult?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? path
        let versionResult = try? await CommandRunner.run(path, ["--version"])
        let version = versionResult?.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let isMatching = target == expected || path == expected
        if !isMatching, target == legacyExpected || path == legacyExpected {
            return (path, target, version, false)
        }
        return (path, target, version, isMatching)
    }

    static func readInstalledHermesVersion(settings: AppSettings) async -> String? {
        guard let result = try? await CommandRunner.runHermes(settings, ["--version"]), result.status == 0 else {
            return nil
        }
        let firstLine = result.stdout.split(separator: "\n").first.map(String.init) ?? result.stdout
        return firstLine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func fetchLatestHermesRelease() async -> (release: GitHubRelease?, error: String?) {
        let url = URL(string: "https://api.github.com/repos/NousResearch/hermes-agent/releases/latest")!
        var request = URLRequest(url: url)
        request.setValue("HermesStation/1.0", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return (nil, "Invalid response from GitHub")
            }
            guard http.statusCode == 200 else {
                return (nil, "GitHub HTTP \(http.statusCode)")
            }
            let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
            return (release, nil)
        } catch let decodingError as DecodingError {
            return (nil, "Decode error: \(decodingError.localizedDescription)")
        } catch {
            return (nil, "Network error: \(error.localizedDescription)")
        }
    }

    static func extractTag(from versionLine: String?) -> String? {
        guard let line = versionLine else { return nil }
        // Match patterns like v2026.4.16 or v0.10.0 from strings like:
        // "Hermes Agent v0.9.0 (2026.4.13)" or "v2026.4.16"
        let pattern = #"v\d+(\.\d+)*"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
              let match = regex.firstMatch(in: line, options: [], range: NSRange(line.startIndex..., in: line)) else {
            return nil
        }
        if let range = Range(match.range, in: line) {
            return String(line[range])
        }
        return nil
    }

    // MARK: - Alias scripts

    public static func loadAliasScripts(settings: AppSettings) -> [HermesAliasScript] {
        let wrapperDir = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin")
        let cacheKey = [
            settings.profileName,
            settings.launcherPath,
            fileSignature(for: wrapperDir)
        ].joined(separator: "|")
        if let cached = aliasScriptsCache, cached.key == cacheKey {
            return cached.aliases
        }
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: wrapperDir.path) else {
            return []
        }
        let profilePattern = "-p \(settings.profileName)"
        let launcherPattern = settings.launcherPath
        let aliases = entries.compactMap { name -> HermesAliasScript? in
            let filePath = wrapperDir.appending(path: name).path
            guard FileManager.default.isExecutableFile(atPath: filePath),
                  let data = FileManager.default.contents(atPath: filePath),
                  let text = String(data: data, encoding: .utf8) else { return nil }
            let refersToProfile = text.contains(profilePattern) || text.contains(launcherPattern)
            guard refersToProfile else { return nil }
            let standard = "#!/bin/sh\nexec hermes -p \(settings.profileName) \"$@\"\n"
            return HermesAliasScript(
                id: name,
                name: name,
                path: filePath,
                content: text,
                isStandard: text.trimmingCharacters(in: .whitespacesAndNewlines) == standard.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        .sorted { $0.name < $1.name }
        aliasScriptsCache = (key: cacheKey, aliases: aliases)
        return aliases
    }

    // MARK: - Endpoint transparency

    static func loadEndpointTransparency(paths: HermesPaths) -> EndpointTransparencySnapshot? {
        let cacheKey = [
            fileSignature(for: paths.configURL),
            fileSignature(for: paths.envURL),
            fileSignature(for: paths.authStore),
            fileSignature(for: paths.latestRequestDumpURL())
        ].joined(separator: "|")
        if let cached = endpointTransparencyCache, cached.key == cacheKey {
            return cached.snapshot
        }

        let configValues = HermesConfigParser.configValues(from: paths.configURL)
        let envValues = HermesConfigParser.envValues(from: paths.envURL)
        let provider = configValues["model.provider"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let model = configValues["model.default"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? configValues["model.model"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? configValues["model.name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? ""
        guard !provider.isEmpty || !model.isEmpty else {
            endpointTransparencyCache = (key: cacheKey, snapshot: nil)
            return nil
        }

        let descriptor = HermesProviderDescriptor.resolve(provider)
        let configBaseURL = normalizedOptionalURL(configValues["model.base_url"])
        let envBaseURLKey = descriptor?.baseURLEnvVar
        let envBaseURL = normalizedOptionalURL(envBaseURLKey.flatMap { envValues[$0] })
        let credentialPoolEntries = loadCredentialPoolEntries(from: paths.authStore, provider: provider)
        let latestRequestDump = loadLatestRequestDump(from: paths.latestRequestDumpURL())
        let isThirdPartyAnthropicRoute = isThirdPartyAnthropicRoute(provider: provider, configBaseURL: configBaseURL)

        let canonical = canonicalSourceURL(
            latestRequestBaseURL: latestRequestDump?.requestBaseURL,
            credentialPoolEntries: credentialPoolEntries,
            envBaseURL: envBaseURL,
            configBaseURL: configBaseURL,
            isThirdPartyAnthropicRoute: isThirdPartyAnthropicRoute
        )

        let sourceRows: [EndpointSourceSnapshot] = [
            EndpointSourceSnapshot(
                label: "config.yaml → model.base_url",
                value: configBaseURL,
                detail: configBaseURL == nil ? "empty" : nil,
                isMismatch: isMismatch(value: configBaseURL, canonical: canonical)
            ),
            EndpointSourceSnapshot(
                label: envBaseURLKey.map { ".env → \($0)" } ?? ".env → provider base URL",
                value: envBaseURL,
                detail: envBaseURL == nil ? "unset" : nil,
                isMismatch: isMismatch(value: envBaseURL, canonical: canonical)
            ),
            EndpointSourceSnapshot(
                label: "auth.json → credential_pool",
                value: normalizedOptionalURL(credentialPoolEntries.first?.baseURL),
                detail: isThirdPartyAnthropicRoute
                    ? "\(credentialPoolEntries.first?.label ?? "no entry") • official Anthropic default, informational only"
                    : credentialPoolEntries.first.map { "\($0.label) • \($0.source ?? "unknown")" } ?? "no entry",
                isMismatch: isThirdPartyAnthropicRoute ? false : isMismatch(value: credentialPoolEntries.first?.baseURL, canonical: canonical)
            ),
            EndpointSourceSnapshot(
                label: "latest request dump",
                value: latestRequestDump?.requestURL,
                detail: latestRequestDump.map {
                    let base = [$0.reason, $0.errorType].compactMap { $0 }.joined(separator: " • ")
                    if isThirdPartyAnthropicRoute,
                       let requestBaseURL = $0.requestBaseURL,
                       let configBaseURL,
                       areEquivalentKimiCodingRoutes(requestBaseURL, configBaseURL) {
                        return "\(base) • previous Kimi route variant"
                    }
                    return base
                },
                isMismatch: isMismatch(value: latestRequestDump?.requestBaseURL, canonical: canonical)
            ),
        ]

        let snapshot = EndpointTransparencySnapshot(
            provider: provider,
            model: model,
            configBaseURL: configBaseURL,
            envBaseURLKey: envBaseURLKey,
            envBaseURL: envBaseURL,
            credentialPoolEntries: credentialPoolEntries,
            latestRequestDump: latestRequestDump,
            sourceRows: sourceRows,
            isThirdPartyAnthropicRoute: isThirdPartyAnthropicRoute
        )
        endpointTransparencyCache = (key: cacheKey, snapshot: snapshot)
        return snapshot
    }

    public static func fileSignature(for url: URL?) -> String {
        guard let url else { return "nil" }
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: url.path) else {
            return "\(url.path)|missing"
        }
        let modifiedAt = (attrs[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        return "\(url.path)|\(modifiedAt)|\(size)"
    }

    static func loadCredentialPoolEntries(from url: URL, provider: String) -> [CredentialPoolEntrySnapshot] {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pool = json["credential_pool"] as? [String: Any] else {
            return []
        }

        let providerKey = provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let entries = pool[providerKey] as? [[String: Any]] else { return [] }

        return entries.compactMap { entry in
            let id = (entry["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = (entry["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let resolvedID = id, let resolvedLabel = label else { return nil }
            return CredentialPoolEntrySnapshot(
                id: resolvedID,
                label: resolvedLabel,
                source: entry["source"] as? String,
                baseURL: normalizedOptionalURL(entry["base_url"] as? String),
                requestCount: entry["request_count"] as? Int
            )
        }
        .sorted { lhs, rhs in
            let lhsCount = lhs.requestCount ?? .max
            let rhsCount = rhs.requestCount ?? .max
            if lhsCount == rhsCount {
                return lhs.label < rhs.label
            }
            return lhsCount < rhsCount
        }
    }

    static func loadLatestRequestDump(from url: URL?) -> LatestRequestDumpSnapshot? {
        guard let url,
              FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let request = json["request"] as? [String: Any]
        let body = request?["body"] as? [String: Any]
        let response = json["response"] as? [String: Any]
        let error = response?["error"] as? [String: Any]

        return LatestRequestDumpSnapshot(
            fileURL: url,
            timestamp: json["timestamp"] as? String,
            reason: json["reason"] as? String,
            method: request?["method"] as? String,
            requestURL: normalizedOptionalURL(request?["url"] as? String),
            requestBaseURL: normalizedRequestBaseURL(request?["url"] as? String),
            model: body?["model"] as? String,
            errorType: error?["type"] as? String,
            errorMessage: error?["message"] as? String
        )
    }

    static func canonicalSourceURL(
        latestRequestBaseURL: String?,
        credentialPoolEntries: [CredentialPoolEntrySnapshot],
        envBaseURL: String?,
        configBaseURL: String?,
        isThirdPartyAnthropicRoute: Bool
    ) -> String? {
        if isThirdPartyAnthropicRoute, let configBaseURL {
            return configBaseURL
        }
        if let latestRequestBaseURL {
            return latestRequestBaseURL
        }
        if let poolURL = credentialPoolEntries.first?.baseURL {
            return poolURL
        }
        if let envBaseURL {
            return envBaseURL
        }
        return configBaseURL
    }

    public static func normalizedOptionalURL(_ value: String?) -> String? {
        guard var trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed.isEmpty ? nil : trimmed
    }

    static func normalizedRequestBaseURL(_ value: String?) -> String? {
        guard var normalized = normalizedOptionalURL(value) else { return nil }
        let knownSuffixes = [
            "/chat/completions",
            "/responses",
            "/v1/messages",
            "/messages",
            "/models",
        ]
        for suffix in knownSuffixes where normalized.hasSuffix(suffix) {
            normalized.removeLast(suffix.count)
            return normalizedOptionalURL(normalized)
        }
        return normalized
    }

    static func isMismatch(value: String?, canonical: String?) -> Bool {
        guard let canonical else { return false }
        guard let normalized = normalizedOptionalURL(value) else { return false }
        if areEquivalentKimiCodingRoutes(normalized, canonical) {
            return false
        }
        return normalized != canonical
    }

    static func isThirdPartyAnthropicRoute(provider: String, configBaseURL: String?) -> Bool {
        let normalizedProvider = HermesProviderDescriptor.resolve(provider)?.id
            ?? provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalizedProvider == "anthropic", let configBaseURL else { return false }
        return !configBaseURL.lowercased().contains("api.anthropic.com")
    }

    static func areEquivalentKimiCodingRoutes(_ lhs: String, _ rhs: String) -> Bool {
        let normalizedLHS = normalizedOptionalURL(lhs)?.lowercased()
        let normalizedRHS = normalizedOptionalURL(rhs)?.lowercased()
        let equivalents = Set([
            "https://api.kimi.com/coding",
            "https://api.kimi.com/coding/v1"
        ])
        guard let normalizedLHS, let normalizedRHS else { return false }
        return equivalents.contains(normalizedLHS) && equivalents.contains(normalizedRHS)
    }

    // MARK: - Raw readers

    public static func readRuntimeStatus(at url: URL) -> RuntimeStatus? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(RuntimeStatus.self, from: data)
    }

    public static func readGatewayPID(at url: URL) -> Int? {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pid = json["pid"] as? Int else {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                return Int(text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return nil
        }
        return pid
    }

    static func readLaunchdLoaded(label: String) async -> Bool {
        if let result = try? await CommandRunner.runLaunchctl(["list", label]) {
            return result.status == 0
        }
        return false
    }

    static func readLaunchdPID(label: String) async -> Int? {
        let uid = getuid()
        guard let result = try? await CommandRunner.runLaunchctl(["print", "gui/\(uid)/\(label)"]), result.status == 0 else {
            return nil
        }

        for rawLine in result.combinedOutput.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("pid = ") else { continue }
            return Int(line.replacingOccurrences(of: "pid = ", with: ""))
        }
        return nil
    }

    static func readGatewayProcesses(settings: AppSettings, launchdPID: Int?) async -> [GatewayProcessInfo] {
        let profileID = settings.profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !profileID.isEmpty else { return [] }
        guard let result = try? await CommandRunner.run("/bin/ps", ["-ax", "-o", "pid=,etimes=,command="]), result.status == 0 else {
            return []
        }

        return result.stdout
            .split(separator: "\n")
            .compactMap { rawLine -> GatewayProcessInfo? in
                let line = String(rawLine)
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return nil }
                let parts = trimmed.split(maxSplits: 2, whereSeparator: \.isWhitespace)
                guard parts.count >= 2 else { return nil }
                guard let pid = Int(parts[0]) else { return nil }
                let etimesStr = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                let command = parts.count > 2 ? String(parts[2]) : ""
                let launchdPattern = "hermes_cli.main --profile \(profileID) gateway run"
                let manualPattern = "bin/hermes -p \(profileID) gateway run"
                guard command.contains(launchdPattern) || command.contains(manualPattern) else { return nil }
                // Exclude rg/grep/zsh shells that happen to contain the pattern in their own arguments
                guard !command.hasPrefix("rg "), !command.hasPrefix("grep "), !command.hasPrefix("/bin/zsh -c ") else { return nil }
                let startTime: Date? = {
                    guard let elapsed = Double(etimesStr), elapsed >= 0 else { return nil }
                    return Date().addingTimeInterval(-elapsed)
                }()
                return GatewayProcessInfo(
                    id: pid,
                    command: command,
                    startTime: startTime,
                    isLaunchdManaged: pid == launchdPID,
                    isAuthoritative: false // resolved later in makeSnapshot
                )
            }
            .sorted { $0.id < $1.id }
    }

    static func computeRecentAgentActivityCount(
        sessions: [AgentSessionRow],
        bindings: [SessionBindingEntry]
    ) -> Int {
        let threshold: TimeInterval = 180
        let now = Date()
        let bindingsBySessionID = Dictionary(uniqueKeysWithValues: bindings.map { ($0.sessionID, $0) })

        return sessions.reduce(into: 0) { count, session in
            guard session.isActive else { return }

            let transcriptMTime = (try? session.transcriptURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? nil
            let bindingUpdatedAt = bindingsBySessionID[session.id]?.updatedAtDate
            let startedAt = Date(timeIntervalSince1970: session.startedAt)
            let latestActivity = [transcriptMTime, bindingUpdatedAt, startedAt].compactMap { $0 }.max() ?? startedAt

            if now.timeIntervalSince(latestActivity) <= threshold {
                count += 1
            }
        }
    }
}
