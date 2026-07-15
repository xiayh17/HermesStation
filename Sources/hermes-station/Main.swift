import Foundation
import HermesStationKit

let stationCLIVersion = "0.2.0"

enum CLIError: LocalizedError {
    case usage(String)
    case noSettings
    case unknownProfile(String)

    var errorDescription: String? {
        switch self {
        case .usage(let message):
            return message
        case .noSettings:
            return "找不到 HermesStation 设置（~/Library/Application Support/HermesStation/settings.json）。先运行一次菜单栏 App 完成配置。"
        case .unknownProfile(let name):
            return "未找到 profile \"\(name)\"。可用 profile 见 `hermes-station profiles`。"
        }
    }
}

enum CLISupport {
    static func resolveSettings(_ profile: String?) throws -> AppSettings {
        guard StationSettingsLoader.loadStoreFile() != nil else {
            throw CLIError.noSettings
        }
        guard let settings = StationSettingsLoader.resolveSettings(profile: profile) else {
            throw CLIError.unknownProfile(profile ?? "(active)")
        }
        return settings
    }

    static func emit(_ text: String) {
        print(text)
    }

    static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("error: \(message)\n".utf8))
        exit(1)
    }
}

@main
struct HermesStationCLI {
    static func main() async {
        var args = Array(CommandLine.arguments.dropFirst())

        var profileOverride: String?
        if let idx = args.firstIndex(of: "--profile"), idx + 1 < args.count {
            profileOverride = args[idx + 1]
            args.removeSubrange(idx ... (idx + 1))
        }

        let command = args.first ?? "help"
        let rest = Array(args.dropFirst())

        do {
            switch command {
            case "status":
                try await runStatus(rest, profile: profileOverride)
            case "control":
                try await runControl(rest, profile: profileOverride)
            case "config":
                try await runConfig(rest, profile: profileOverride)
            case "sessions":
                try await runSessions(rest, profile: profileOverride)
            case "diagnose":
                try await runDiagnose(rest, profile: profileOverride)
            case "profiles":
                runProfiles()
            case "mcp":
                try await StationMCPServer.run(profile: profileOverride)
            case "version", "--version", "-V":
                print("hermes-station \(stationCLIVersion) (snapshot schema v\(GatewaySnapshot.schemaVersion))")
            case "help", "--help", "-h":
                printHelp()
            default:
                FileHandle.standardError.write(Data("unknown command: \(command)\n\n".utf8))
                printHelp()
                exit(2)
            }
        } catch {
            CLISupport.fail(error.localizedDescription)
        }
    }

    // MARK: - status

    static func runStatus(_ args: [String], profile: String?) async throws {
        let settings = try CLISupport.resolveSettings(profile)
        let snapshot = await StationSnapshotService.makeSnapshot(
            settings: settings,
            includeReleaseInfo: false,
            performDuplicateCleanup: false
        )
        let report = StationStatusReport(snapshot: snapshot, profileName: settings.profileName)
        if args.contains("--json") {
            CLISupport.emit(try report.jsonString())
        } else {
            CLISupport.emit(report.renderText())
        }
        if snapshot.serviceStatus == .stopped || snapshot.serviceStatus == .unknown {
            exit(3)
        }
    }

    // MARK: - control

    static func runControl(_ args: [String], profile: String?) async throws {
        let settings = try CLISupport.resolveSettings(profile)
        guard let action = args.first else {
            throw CLIError.usage("usage: hermes-station control <start|stop|restart|install|kill --pid N>")
        }

        switch action {
        case "start", "stop", "restart", "install":
            let result = try await CommandRunner.runGateway(settings, [action])
            CLISupport.emit(result.combinedOutput.isEmpty ? "\(action): done (exit \(result.status))" : result.combinedOutput)
            if result.status != 0 { exit(Int32(truncatingIfNeeded: result.status)) }
        case "kill":
            guard let idx = args.firstIndex(of: "--pid"), idx + 1 < args.count, let pid = Int(args[idx + 1]), pid > 0 else {
                throw CLIError.usage("usage: hermes-station control kill --pid <PID>（高危动作，必须显式指定 PID）")
            }
            let result = try await CommandRunner.run("/bin/kill", ["-9", "\(pid)"])
            CLISupport.emit(result.status == 0 ? "Killed PID \(pid)." : "Failed to kill \(pid): \(result.combinedOutput)")
            if result.status != 0 { exit(1) }
        default:
            throw CLIError.usage("unknown control action: \(action)")
        }
    }

    // MARK: - config

    static func runConfig(_ args: [String], profile: String?) async throws {
        let settings = try CLISupport.resolveSettings(profile)
        let adapter = HermesCLIAdapter(settings: settings)
        guard let op = args.first else {
            throw CLIError.usage("usage: hermes-station config <get KEY | set KEY VALUE | check>")
        }

        switch op {
        case "get":
            guard args.count >= 2 else { throw CLIError.usage("usage: hermes-station config get <dotted.key>") }
            let paths = HermesPaths(settings: settings)
            let values = HermesConfigParser.configValues(from: paths.configURL)
            if let value = values[args[1]] {
                CLISupport.emit(value)
            } else {
                FileHandle.standardError.write(Data("(unset)\n".utf8))
                exit(4)
            }
        case "set":
            guard args.count >= 3 else { throw CLIError.usage("usage: hermes-station config set <key> <value>") }
            try await adapter.configSet(args[1], args[2])
            CLISupport.emit("ok: \(args[1]) = \(args[2])（经 hermes config set 写入）")
        case "check":
            let result = try await adapter.run(["config", "check"])
            CLISupport.emit(result.combinedOutput)
            if result.status != 0 { exit(Int32(truncatingIfNeeded: result.status)) }
        default:
            throw CLIError.usage("unknown config op: \(op)")
        }
    }

    // MARK: - sessions

    static func runSessions(_ args: [String], profile: String?) async throws {
        let settings = try CLISupport.resolveSettings(profile)
        let paths = HermesPaths(settings: settings)
        let adapter = HermesCLIAdapter(settings: settings)
        guard let op = args.first else {
            throw CLIError.usage("usage: hermes-station sessions <list [--json] [--limit N] | rename ID TITLE | delete ID --yes | export ID [--out PATH]>")
        }

        switch op {
        case "list":
            var limit = 20
            if let idx = args.firstIndex(of: "--limit"), idx + 1 < args.count, let parsed = Int(args[idx + 1]) {
                limit = max(1, parsed)
            }
            let summary = SQLiteSessionStore.loadAgents(from: paths.stateDB, paths: paths)
            let rows = Array(summary.rows.prefix(limit))
            if args.contains("--json") {
                let payload: [[String: Any]] = rows.map {
                    [
                        "id": $0.id,
                        "title": $0.title,
                        "source": $0.source,
                        "model": $0.model,
                        "started_at": $0.startedAtText,
                        "status": $0.statusText,
                        "messages": $0.messageCount,
                        "input_tokens": $0.inputTokens,
                        "output_tokens": $0.outputTokens,
                        "active": $0.isActive,
                    ]
                }
                let data = try JSONSerialization.data(
                    withJSONObject: ["total": summary.totalCount, "active": summary.activeCount, "sessions": payload],
                    options: [.prettyPrinted, .sortedKeys]
                )
                CLISupport.emit(String(data: data, encoding: .utf8) ?? "{}")
            } else {
                CLISupport.emit("\(summary.totalCount) sessions (\(summary.activeCount) active); showing \(rows.count):")
                for row in rows {
                    let marker = row.isActive ? "●" : "○"
                    CLISupport.emit("\(marker) \(row.id)  \(row.startedAtText)  [\(row.statusText)]  \(row.title)")
                }
            }
        case "rename":
            guard args.count >= 3 else { throw CLIError.usage("usage: hermes-station sessions rename <id> <title>") }
            let result = try await adapter.renameSession(id: args[1], title: args[2])
            CLISupport.emit(result.combinedOutput.isEmpty ? "renamed." : result.combinedOutput)
        case "delete":
            guard args.count >= 2 else { throw CLIError.usage("usage: hermes-station sessions delete <id> --yes") }
            guard args.contains("--yes") else {
                throw CLIError.usage("删除会话不可逆：请追加 --yes 显式确认。")
            }
            let result = try await adapter.deleteSession(id: args[1])
            CLISupport.emit(result.combinedOutput.isEmpty ? "deleted." : result.combinedOutput)
        case "export":
            guard args.count >= 2 else { throw CLIError.usage("usage: hermes-station sessions export <id> [--out PATH]") }
            let id = args[1]
            var out = paths.hermesHome.appending(path: "exports/session-\(id).jsonl").path
            if let idx = args.firstIndex(of: "--out"), idx + 1 < args.count {
                out = args[idx + 1]
            }
            try FileManager.default.createDirectory(
                at: URL(fileURLWithPath: out).deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let result = try await adapter.exportSession(id: id, to: out)
            CLISupport.emit(result.combinedOutput.isEmpty ? "exported to \(out)" : result.combinedOutput)
        default:
            throw CLIError.usage("unknown sessions op: \(op)")
        }
    }

    // MARK: - diagnose

    static func runDiagnose(_ args: [String], profile: String?) async throws {
        let settings = try CLISupport.resolveSettings(profile)
        let adapter = HermesCLIAdapter(settings: settings)
        let fix = args.contains("--fix")
        let report = try await adapter.doctor(fix: fix)
        let snapshot = await StationSnapshotService.makeSnapshot(
            settings: settings,
            includeReleaseInfo: false,
            performDuplicateCleanup: false
        )

        if args.contains("--json") {
            var payload: [String: Any] = [
                "status": report.status.rawValue,
                "summary": report.summary,
                "fixed_count": report.fixedCount,
                "issue_count": report.issueCount,
                "checks": report.checks.map {
                    ["section": $0.section, "state": $0.state.rawValue, "title": $0.title, "detail": $0.detail ?? ""]
                },
            ]
            payload["endpoint_mismatch"] = snapshot.endpointTransparency?.hasMismatch ?? false
            payload["runtime_stale_reason"] = snapshot.runtimeStaleReason ?? ""
            let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
            CLISupport.emit(String(data: data, encoding: .utf8) ?? "{}")
        } else {
            CLISupport.emit(StationDiagnostics.renderReport(report, snapshot: snapshot))
        }
        if report.status == .needsAttention || report.status == .failed {
            exit(5)
        }
    }

    // MARK: - profiles / help

    static func runProfiles() {
        let profiles = StationSettingsLoader.availableProfiles()
        guard !profiles.isEmpty else {
            CLISupport.fail(CLIError.noSettings.localizedDescription)
        }
        for profile in profiles {
            let marker = profile.isActive ? "*" : " "
            CLISupport.emit("\(marker) \(profile.profileName)  (\(profile.displayName))")
        }
    }

    static func printHelp() {
        print("""
        hermes-station \(stationCLIVersion) — HermesStation 的无头控制面（GUI 与 agent 的平权入口）

        USAGE: hermes-station [--profile NAME] <command>

        COMMANDS:
          status [--json]                     对账后的网关状态（服务/PID/平台/模型/用量）
          control <start|stop|restart|install>  网关服务控制（经 launcher 脚本）
          control kill --pid N                强杀指定网关进程（高危，需显式 PID）
          config get KEY | set KEY VALUE | check
                                              读走 config.yaml 契约；写走 hermes config set
          sessions list [--json] [--limit N]  会话列表（读 state.db）
          sessions rename|delete|export ...   会话管理（经 hermes CLI）
          diagnose [--fix] [--json]           hermes doctor + 端点透明度综合诊断
          profiles                            列出 HermesStation profiles
          mcp                                 以 MCP server（stdio）方式暴露以上能力
          version | help

        EXIT CODES: 0 正常；3 服务未运行(status)；4 键未设置(config get)；5 需要人工处理(diagnose)
        """)
    }
}

enum StationDiagnostics {
    static func renderReport(_ report: HermesDoctorReport, snapshot: GatewaySnapshot) -> String {
        var lines: [String] = []
        lines.append("doctor: \(report.status.rawValue)  (fixed \(report.fixedCount), open issues \(report.issueCount))")
        lines.append(report.summary)
        for check in report.keyChecks {
            lines.append("  [\(check.state.rawValue)] \(check.section): \(check.title)\(check.detail.map { " \($0)" } ?? "")")
        }
        if let reason = snapshot.runtimeStaleReason {
            lines.append("runtime: STALE — \(reason)")
        }
        if let endpoint = snapshot.endpointTransparency, endpoint.hasMismatch {
            lines.append("endpoint: 来源不一致：")
            for row in endpoint.sourceRows where row.isMismatch {
                lines.append("  ✗ \(row.label): \(row.value ?? "-")")
            }
        }
        return lines.joined(separator: "\n")
    }
}
