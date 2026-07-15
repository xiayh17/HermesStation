import Foundation
import AppKit
import Combine
import HermesStationKit

@MainActor
final class GatewayStore: ObservableObject {
    @Published private(set) var snapshot: GatewaySnapshot = .empty
    @Published var isBusy: Bool = false
    @Published var updater: HermesUpdater

    let settingsStore: SettingsStore
    let profileStore: HermesProfileStore

    private var timer: Timer?
    private var refreshTask: Task<Void, Never>?
    private var isRefreshing = false
    private var pendingRefresh = false
    private var settingsCancellable: AnyCancellable?
    private var updaterStateCancellable: AnyCancellable?
    nonisolated(unsafe) private static var lastAutoRestartDate: Date?

    init(settingsStore: SettingsStore, profileStore: HermesProfileStore) {
        self.settingsStore = settingsStore
        self.profileStore = profileStore
        self.updater = HermesUpdater(settings: settingsStore.settings)
        bindUpdater()
        refresh()
        configureTimer()
        settingsCancellable = settingsStore.$settings
            .sink { [weak self] _ in
                self?.updater = HermesUpdater(settings: settingsStore.settings)
                self?.bindUpdater()
                self?.configureTimer()
                self?.refresh()
            }
    }

    private func bindUpdater() {
        updaterStateCancellable?.cancel()
        updaterStateCancellable = updater.$state
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
    }

    func refresh() {
        guard !isRefreshing else {
            pendingRefresh = true
            return
        }

        let previousOutput = snapshot.lastCommandOutput
        let previousDoctorReport = snapshot.doctorReport
        let settings = settingsStore.settings
        let settingsID = settings.id

        isRefreshing = true
        refreshTask = Task(priority: .utility) { [weak self] in
            let snapshot = await StationSnapshotService.makeSnapshot(
                settings: settings,
                previousOutput: previousOutput,
                previousDoctorReport: previousDoctorReport
            )
            await MainActor.run {
                self?.completeRefreshCycle(settingsID: settingsID, snapshot: Task.isCancelled ? nil : snapshot)
            }
        }
    }

    private func completeRefreshCycle(settingsID: UUID, snapshot: GatewaySnapshot?) {
        if let snapshot, settingsStore.settings.id == settingsID {
            self.snapshot = snapshot
            performAutoRestartIfNeeded()
        } else if settingsStore.settings.id != settingsID {
            pendingRefresh = true
        }

        refreshTask = nil
        isRefreshing = false

        if pendingRefresh {
            pendingRefresh = false
            refresh()
        }
    }

    private func performAutoRestartIfNeeded() {
        guard snapshot.runtimeIsStale,
              settingsStore.settings.autoRestartOnStaleRuntime else { return }
        let minInterval: TimeInterval = 60
        if let last = Self.lastAutoRestartDate, Date().timeIntervalSince(last) < minInterval {
            return
        }
        Self.lastAutoRestartDate = Date()
        snapshot.lastCommandOutput = "Runtime stale detected. Auto-restarting gateway..."
        restartService()
    }

    func installService() {
        performGatewayAction(["install"])
    }

    func installOrRepairService() {
        performGatewayAction(["install"])
    }

    func startService() {
        performGatewayAction(["start"])
    }

    func stopService() {
        performGatewayAction(["stop"])
    }

    func restartService() {
        performGatewayAction(["restart"])
    }

    func runDoctorFix() {
        guard !isBusy else { return }
        isBusy = true
        let settings = settingsStore.settings
        Task {
            defer {
                Task { @MainActor in self.isBusy = false }
            }
            do {
                let result = try await CommandRunner.runHermes(settings, ["doctor", "--fix"])
                let report = HermesDoctorReport.parse(
                    output: result.combinedOutput,
                    exitStatus: result.status,
                    profileName: settings.profileName
                )
                await MainActor.run {
                    self.snapshot.lastCommandOutput = result.combinedOutput
                    self.snapshot.doctorReport = report
                    self.refresh()
                }
            } catch {
                await MainActor.run {
                    self.snapshot.lastCommandOutput = error.localizedDescription
                    self.snapshot.doctorReport = HermesDoctorReport.parse(
                        output: error.localizedDescription,
                        exitStatus: 1,
                        profileName: self.settingsStore.settings.profileName
                    )
                    self.refresh()
                }
            }
        }
    }

    func useCurrentHermesProfile() {
        performHermesAction(["profile", "use", settingsStore.settings.profileName])
    }

    func installPythonPackage(packageName: String, label: String, restartGatewayAfterInstall: Bool) {
        guard !isBusy else { return }
        isBusy = true
        let settings = settingsStore.settings
        Task {
            do {
                let paths = HermesPaths(settings: settings)
                guard FileManager.default.isExecutableFile(atPath: paths.pythonExecutable.path) else {
                    throw NSError(
                        domain: "HermesStation",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Hermes Python executable not found at \(paths.pythonExecutable.path)"]
                    )
                }

                let result = try await CommandRunner.run(paths.pythonExecutable.path, ["-m", "pip", "install", packageName])
                await MainActor.run {
                    self.isBusy = false
                    if result.status == 0 {
                        let detail = result.combinedOutput.isEmpty ? "" : "\n\(result.combinedOutput)"
                        self.snapshot.lastCommandOutput = "Installed \(label).\(detail)"
                        self.refresh()
                        if restartGatewayAfterInstall {
                            self.restartService()
                        }
                    } else {
                        self.snapshot.lastCommandOutput = "Failed to install \(label): \(result.combinedOutput)"
                        self.refresh()
                    }
                }
            } catch {
                await MainActor.run {
                    self.isBusy = false
                    self.snapshot.lastCommandOutput = "Failed to install \(label): \(error.localizedDescription)"
                    self.refresh()
                }
            }
        }
    }

    func openLogs() {
        Task { _ = try? await CommandRunner.openPath(paths.logsDir) }
    }

    func openTranscript(for session: SessionRow) {
        Task {
            guard FileManager.default.fileExists(atPath: session.transcriptURL.path) else {
                await MainActor.run {
                    self.snapshot.lastCommandOutput = "Transcript not found for session \(session.id)"
                }
                return
            }
            _ = try? await CommandRunner.openPath(session.transcriptURL)
        }
    }

    func openTranscript(for session: AgentSessionRow) {
        let row = SessionRow(id: session.id, title: session.title, updatedAt: session.startedAtText, transcriptURL: session.transcriptURL)
        openTranscript(for: row)
    }

    func openLogExcerpt(for session: SessionRow) {
        Task {
            do {
                let fileURL = try createLogExcerpt(for: session.id)
                _ = try await CommandRunner.openPath(fileURL)
            } catch {
                await MainActor.run {
                    self.snapshot.lastCommandOutput = "Failed to prepare logs for \(session.id): \(error.localizedDescription)"
                }
            }
        }
    }

    func openLogExcerpt(for session: AgentSessionRow) {
        let row = SessionRow(id: session.id, title: session.title, updatedAt: session.startedAtText, transcriptURL: session.transcriptURL)
        openLogExcerpt(for: row)
    }

    func renameAgentSession(id: String, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            snapshot.lastCommandOutput = "Title cannot be empty."
            return
        }
        performHermesAction(["sessions", "rename", id, trimmed])
    }

    func deleteAgentSession(id: String) {
        performHermesAction(["sessions", "delete", "--yes", id])
    }

    func exportAgentSession(id: String) {
        Task {
            do {
                let exportDir = paths.hermesHome.appending(path: "exports", directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
                let out = exportDir.appending(path: "session-\(id).jsonl")
                let result = try await CommandRunner.runHermes(settingsStore.settings, ["sessions", "export", "--session-id", id, out.path])
                await MainActor.run {
                    self.snapshot.lastCommandOutput = result.combinedOutput.isEmpty ? "Exported \(id) to \(out.path)" : result.combinedOutput
                }
                _ = try? await CommandRunner.openPath(out)
                await MainActor.run {
                    self.refresh()
                }
            } catch {
                await MainActor.run {
                    self.snapshot.lastCommandOutput = error.localizedDescription
                }
            }
        }
    }

    func openGatewayLog() {
        Task { _ = try? await CommandRunner.openPath(paths.logsDir.appending(path: "gateway.log")) }
    }

    func openGatewayErrorLog() {
        Task { _ = try? await CommandRunner.openPath(paths.logsDir.appending(path: "gateway.error.log")) }
    }

    func openAuthStore() {
        Task { _ = try? await CommandRunner.openPath(paths.authStore) }
    }

    func openLatestRequestDump() {
        guard let url = paths.latestRequestDumpURL() else {
            snapshot.lastCommandOutput = "No request_dump JSON found in \(paths.sessionsDir.path)"
            return
        }
        Task { _ = try? await CommandRunner.openPath(url) }
    }

    func syncCredentialPoolBaseURL(
        providerID: String,
        desiredBaseURL: String,
        apiKey: String,
        restartAfter: Bool = false
    ) {
        let trimmedProviderID = providerID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmedBaseURL = desiredBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAPIKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedProviderID.isEmpty, !trimmedBaseURL.isEmpty else {
            snapshot.lastCommandOutput = "Missing provider or target base URL for auth pool sync."
            return
        }

        do {
            var root: [String: Any] = [:]
            if FileManager.default.fileExists(atPath: paths.authStore.path),
               let data = try? Data(contentsOf: paths.authStore),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                root = json
            }

            var credentialPool = root["credential_pool"] as? [String: Any] ?? [:]
            var entries = credentialPool[trimmedProviderID] as? [[String: Any]] ?? []
            let descriptor = HermesProviderDescriptor.resolve(trimmedProviderID)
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

            if !updated {
                snapshot.lastCommandOutput = "Auth pool already matches \(trimmedBaseURL)."
                if restartAfter {
                    restartService()
                }
                refresh()
                return
            }

            credentialPool[trimmedProviderID] = entries
            root["version"] = root["version"] ?? 1
            root["credential_pool"] = credentialPool
            root["updated_at"] = ISO8601DateFormatter().string(from: Date())

            let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: paths.authStore, options: .atomic)
            snapshot.lastCommandOutput = "Synced auth.json credential_pool[\(trimmedProviderID)] -> \(trimmedBaseURL)."
            refresh()
            if restartAfter {
                restartService()
            }
        } catch {
            snapshot.lastCommandOutput = "Failed to sync auth.json: \(error.localizedDescription)"
        }
    }

    func openWorkspace() {
        let workspaceURL = profileStore.snapshot.workspaceURL ?? paths.workspaceRoot
        Task { _ = try? await CommandRunner.openPath(workspaceURL) }
    }

    func openHermesHome() {
        Task { _ = try? await CommandRunner.openPath(paths.hermesHome) }
    }

    func openHermesRoot() {
        Task { _ = try? await CommandRunner.openPath(paths.hermesRoot) }
    }

    func openLatestReleasePage() {
        guard let url = snapshot.releaseInfo?.releaseURL else {
            snapshot.lastCommandOutput = "No release URL available."
            return
        }
        Task { _ = try? await CommandRunner.openPath(url) }
    }

    func runHermesUpdate() {
        guard !isBusy else { return }
        isBusy = true
        Task {
            defer {
                Task { @MainActor in self.isBusy = false }
            }
            do {
                let result = try await CommandRunner.runHermes(settingsStore.settings, ["update"])
                await MainActor.run {
                    self.snapshot.lastCommandOutput = result.combinedOutput.isEmpty ? "Hermes update completed." : result.combinedOutput
                    self.refresh()
                }
            } catch {
                await MainActor.run {
                    self.snapshot.lastCommandOutput = "Update failed: \(error.localizedDescription)"
                }
            }
        }
    }

    func applyPreparedUpdate() {
        guard !isBusy else { return }
        isBusy = true
        Task {
            defer {
                Task { @MainActor in self.isBusy = false }
            }
            let error = await updater.applyUpdate()
            await MainActor.run {
                if let error {
                    self.snapshot.lastCommandOutput = error
                } else {
                    self.snapshot.lastCommandOutput = "Update applied and gateway restarted."
                }
                self.refresh()
            }
        }
    }

    func killGateway(pid: Int) {
        guard pid > 0 else { return }
        Task {
            do {
                let result = try await CommandRunner.run("/bin/kill", ["-9", "\(pid)"])
                await MainActor.run {
                    if result.status == 0 {
                        self.snapshot.lastCommandOutput = "Killed gateway PID \(pid)."
                    } else {
                        self.snapshot.lastCommandOutput = "Failed to kill PID \(pid): \(result.combinedOutput)"
                    }
                    self.refresh()
                }
            } catch {
                await MainActor.run {
                    self.snapshot.lastCommandOutput = "Failed to kill PID \(pid): \(error.localizedDescription)"
                    self.refresh()
                }
            }
        }
    }

    func promoteToAuthoritative(pid: Int) {
        guard pid > 0 else { return }
        let url = paths.gatewayPID
        do {
            var json: [String: Any] = ["pid": pid, "kind": "hermes-gateway"]
            if FileManager.default.fileExists(atPath: url.path),
               let data = try? Data(contentsOf: url),
               let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                json = existing
                json["pid"] = pid
            }
            let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url, options: .atomic)
            snapshot.lastCommandOutput = "Promoted PID \(pid) to authoritative gateway."
            refresh()
        } catch {
            snapshot.lastCommandOutput = "Failed to promote PID \(pid): \(error.localizedDescription)"
        }
    }

    func killDuplicateGateways() {
        let processes = snapshot.gatewayProcesses
        guard processes.count > 1 else { return }
        let keptPID = snapshot.authoritativeGatewayPID
        let targets = processes.filter { $0.id != keptPID }.map(\.id)
        guard !targets.isEmpty else { return }

        Task {
            var killed: [Int] = []
            var failed: [Int] = []
            for pid in targets {
                do {
                    let result = try await CommandRunner.run("/bin/kill", ["-9", "\(pid)"])
                    if result.status == 0 {
                        killed.append(pid)
                    } else {
                        failed.append(pid)
                    }
                } catch {
                    failed.append(pid)
                }
            }
            await MainActor.run {
                var parts: [String] = []
                if !killed.isEmpty {
                    parts.append("Killed rogue gateway PIDs: \(killed.map(String.init).joined(separator: ", "))")
                }
                if !failed.isEmpty {
                    parts.append("Failed to kill PIDs: \(failed.map(String.init).joined(separator: ", "))")
                }
                self.snapshot.lastCommandOutput = parts.joined(separator: "\n")
                self.refresh()
            }
        }
    }

    func submitPendingAction(type: String, sessionKey: String) {
        let action: [String: Any] = [
            "type": type,
            "session_key": sessionKey,
        ]
        let url = paths.gatewayActions
        do {
            var existing: [String: Any] = ["actions": []]
            if FileManager.default.fileExists(atPath: url.path),
               let data = try? Data(contentsOf: url),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                existing = json
            }
            var actions = existing["actions"] as? [[String: Any]] ?? []
            actions.append(action)
            existing["actions"] = actions
            let data = try JSONSerialization.data(withJSONObject: existing, options: [.prettyPrinted])
            try data.write(to: url, options: .atomic)
            snapshot.lastCommandOutput = "Submitted \(type) for \(sessionKey). Gateway will process it within ~30s."
        } catch {
            snapshot.lastCommandOutput = "Failed to submit action: \(error.localizedDescription)"
        }
    }

    private func performGatewayAction(_ args: [String]) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            defer {
                Task { @MainActor in self.isBusy = false }
            }
            do {
                let result = try await CommandRunner.runGateway(settingsStore.settings, args)
                await MainActor.run {
                    self.snapshot.lastCommandOutput = result.combinedOutput
                    self.refresh()
                }
            } catch {
                await MainActor.run {
                    self.snapshot.lastCommandOutput = error.localizedDescription
                    self.refresh()
                }
            }
        }
    }

    private func performHermesAction(_ args: [String]) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            defer {
                Task { @MainActor in self.isBusy = false }
            }
            do {
                let result = try await CommandRunner.runHermes(settingsStore.settings, args)
                await MainActor.run {
                    self.snapshot.lastCommandOutput = result.combinedOutput
                    self.refresh()
                }
            } catch {
                await MainActor.run {
                    self.snapshot.lastCommandOutput = error.localizedDescription
                    self.refresh()
                }
            }
        }
    }

    func createAlias(name: String) {
        guard !name.isEmpty else {
            snapshot.lastCommandOutput = "Alias name cannot be empty."
            return
        }
        guard !isBusy else { return }
        isBusy = true
        Task {
            defer { Task { @MainActor in self.isBusy = false } }
            let args: [String] = ["profile", "alias", settingsStore.settings.profileName, "--name", name]
            do {
                let result = try await CommandRunner.runHermes(settingsStore.settings, args)
                await MainActor.run {
                    self.snapshot.lastCommandOutput = result.combinedOutput.isEmpty ? "Created alias '\(name)'." : result.combinedOutput
                    self.refresh()
                }
            } catch {
                await MainActor.run {
                    self.snapshot.lastCommandOutput = "Failed to create alias: \(error.localizedDescription)"
                }
            }
        }
    }

    func removeAlias(name: String) {
        guard !name.isEmpty else { return }
        guard !isBusy else { return }
        isBusy = true
        Task {
            defer { Task { @MainActor in self.isBusy = false } }
            let args: [String] = ["profile", "alias", settingsStore.settings.profileName, "--remove", "--name", name]
            do {
                let result = try await CommandRunner.runHermes(settingsStore.settings, args)
                await MainActor.run {
                    self.snapshot.lastCommandOutput = result.combinedOutput.isEmpty ? "Removed alias '\(name)'." : result.combinedOutput
                    self.refresh()
                }
            } catch {
                await MainActor.run {
                    self.snapshot.lastCommandOutput = "Failed to remove alias: \(error.localizedDescription)"
                }
            }
        }
    }

    private func createLogExcerpt(for sessionID: String) throws -> URL {
        let fm = FileManager.default
        let excerptDir = paths.hermesHome.appending(path: "excerpts", directoryHint: .isDirectory)
        try fm.createDirectory(at: excerptDir, withIntermediateDirectories: true)

        let logFiles = [
            paths.logsDir.appending(path: "gateway.log"),
            paths.logsDir.appending(path: "agent.log"),
            paths.logsDir.appending(path: "errors.log"),
            paths.logsDir.appending(path: "gateway.error.log"),
        ]

        var chunks: [String] = []
        for file in logFiles where fm.fileExists(atPath: file.path) {
            let content = try String(contentsOf: file, encoding: .utf8)
            let matches = content
                .split(separator: "\n", omittingEmptySubsequences: false)
                .filter { $0.localizedCaseInsensitiveContains(sessionID) }
                .map(String.init)
            if !matches.isEmpty {
                chunks.append("# \(file.lastPathComponent)\n" + matches.joined(separator: "\n"))
            }
        }

        if chunks.isEmpty {
            chunks.append("No matching log lines found for session \(sessionID).")
        }

        let out = excerptDir.appending(path: "session-\(sessionID)-logs.md")
        try chunks.joined(separator: "\n\n").write(to: out, atomically: true, encoding: .utf8)
        return out
    }

    private var paths: HermesPaths {
        HermesPaths(settings: settingsStore.settings)
    }

    private func configureTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: settingsStore.settings.refreshIntervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }
}
