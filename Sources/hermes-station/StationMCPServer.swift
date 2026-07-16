import Foundation
import HermesStationKit
import MCP

/// 把 HermesStation 的能力以 MCP tools 暴露给任意 agent（Claude Desktop / Claude Code / …）。
///
/// 设计原则（docs/REFACTOR_PLAN.md §3.4）：
/// - capabilities, not endpoints：5 个高层工具，不做几十个端点镜像；
/// - description 是写给 agent 的微型文档：动词开头、含约束、说明返回格式；
/// - 高危动作（kill）不在 MCP 面上暴露——请人经 GUI/CLI 执行；
/// - 输出是语义化文本（先结论后细节），不是原始数据倾倒。
enum StationMCPServer {
    static func run(profile: String?) async throws {
        let settings = try CLISupport.resolveSettings(profile)

        let server = Server(
            name: "hermes-station",
            version: stationCLIVersion,
            capabilities: .init(tools: .init(listChanged: false))
        )

        await server.withMethodHandler(ListTools.self) { _ in
            .init(tools: Self.toolDefinitions)
        }

        await server.withMethodHandler(CallTool.self) { params in
            await Self.handleCall(params, settings: settings)
        }

        let transport = StdioTransport()
        try await server.start(transport: transport)
        await server.waitUntilCompleted()
    }

    // MARK: - Tool definitions

    static let toolDefinitions: [Tool] = [
        Tool(
            name: "station_status",
            description: """
            Get the reconciled status of the Hermes gateway: service state (running/stopped/degraded), \
            authoritative PID (reconciled across launchd, pidfile and live processes), runtime staleness, \
            per-platform connection states, active provider/model/endpoint (with mismatch detection), \
            session counts and 24h usage. Read-only and safe to call anytime; call this FIRST before any \
            control action and again AFTER to verify the effect. Returns human-readable text; \
            pass {"format":"json"} for machine-readable JSON.
            """,
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "format": .object([
                        "type": .string("string"),
                        "enum": .array([.string("text"), .string("json")]),
                        "description": .string("Output format. Default text."),
                    ]),
                ]),
            ])
        ),
        Tool(
            name: "station_control",
            description: """
            Control the Hermes gateway service via its launcher. action must be one of \
            "start", "stop", "restart", "install" (install = (re)register the launchd service). \
            stop/restart interrupt in-flight agent sessions — check station_status first and avoid \
            restarting while sessions are active unless the user asked for it. Returns the launcher \
            output; always verify the result with station_status afterwards.
            """,
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "action": .object([
                        "type": .string("string"),
                        "enum": .array([.string("start"), .string("stop"), .string("restart"), .string("install")]),
                        "description": .string("Service action to perform."),
                    ]),
                ]),
                "required": .array([.string("action")]),
            ])
        ),
        Tool(
            name: "station_config",
            description: """
            Read or change Hermes profile configuration. op="get" reads a dotted key (e.g. \
            "model.provider", "smart_model_routing.enabled") from config.yaml; op="set" writes through \
            `hermes config set` (the authoritative, comment-safe writer — never edits YAML directly); \
            op="check" runs Hermes' own config validation. Config changes usually need a gateway restart \
            to take effect — tell the user. Do NOT send secret values (API keys) through this tool in a \
            chat context; ask the user to set secrets via the HermesStation GUI or their terminal instead.
            """,
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "op": .object([
                        "type": .string("string"),
                        "enum": .array([.string("get"), .string("set"), .string("check")]),
                    ]),
                    "key": .object([
                        "type": .string("string"),
                        "description": .string("Dotted config key, required for get/set."),
                    ]),
                    "value": .object([
                        "type": .string("string"),
                        "description": .string("New value, required for set."),
                    ]),
                ]),
                "required": .array([.string("op")]),
            ])
        ),
        Tool(
            name: "station_sessions",
            description: """
            Inspect and manage Hermes agent sessions (backed by state.db, mutations via hermes CLI). \
            op="list" returns recent sessions with id/title/model/status/tokens (limit default 20). \
            op="rename" needs id+title. op="delete" permanently removes a session and needs \
            confirm=true — ask the user before deleting. op="export" writes a JSONL transcript and \
            returns its path.
            """,
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "op": .object([
                        "type": .string("string"),
                        "enum": .array([.string("list"), .string("rename"), .string("delete"), .string("export")]),
                    ]),
                    "id": .object(["type": .string("string"), "description": .string("Session id (rename/delete/export).")]),
                    "title": .object(["type": .string("string"), "description": .string("New title (rename).")]),
                    "limit": .object(["type": .string("integer"), "description": .string("Max rows for list, default 20.")]),
                    "confirm": .object(["type": .string("boolean"), "description": .string("Must be true for delete.")]),
                ]),
                "required": .array([.string("op")]),
            ])
        ),
        Tool(
            name: "station_diagnose",
            description: """
            Run a full health diagnosis: `hermes doctor` (pass fix=true to also apply its auto-fixes) \
            combined with endpoint-transparency checks (config.yaml vs .env vs auth.json vs the last \
            real request) and runtime staleness. Returns findings ranked by severity with suggested \
            next actions. fix=true mutates the Hermes profile — mention what was fixed to the user.
            """,
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "fix": .object([
                        "type": .string("boolean"),
                        "description": .string("Also apply doctor's automatic fixes. Default false."),
                    ]),
                ]),
            ])
        ),
    ]

    // MARK: - Dispatch

    static func handleCall(_ params: CallTool.Parameters, settings: AppSettings) async -> CallTool.Result {
        do {
            switch params.name {
            case "station_status":
                return try await statusTool(params, settings: settings)
            case "station_control":
                return try await controlTool(params, settings: settings)
            case "station_config":
                return try await configTool(params, settings: settings)
            case "station_sessions":
                return try await sessionsTool(params, settings: settings)
            case "station_diagnose":
                return try await diagnoseTool(params, settings: settings)
            default:
                return .init(content: [.text("Unknown tool: \(params.name)")], isError: true)
            }
        } catch {
            return .init(content: [.text("Error: \(error.localizedDescription)")], isError: true)
        }
    }

    private static func statusTool(_ params: CallTool.Parameters, settings: AppSettings) async throws -> CallTool.Result {
        let snapshot = await StationSnapshotService.makeSnapshot(
            settings: settings,
            includeReleaseInfo: false,
            performDuplicateCleanup: false
        )
        let report = StationStatusReport(snapshot: snapshot, profileName: settings.profileName)
        if params.arguments?["format"]?.stringValue == "json" {
            return .init(content: [.text(try report.jsonString())], isError: false)
        }
        return .init(content: [.text(report.renderText())], isError: false)
    }

    private static func controlTool(_ params: CallTool.Parameters, settings: AppSettings) async throws -> CallTool.Result {
        guard let action = params.arguments?["action"]?.stringValue,
              ["start", "stop", "restart", "install"].contains(action) else {
            return .init(content: [.text("action must be one of start|stop|restart|install")], isError: true)
        }
        let result = try await CommandRunner.runGateway(settings, [action])
        let output = result.combinedOutput.isEmpty ? "\(action): done (exit \(result.status))" : result.combinedOutput
        return .init(
            content: [.text(output + "\n\n(verify with station_status)")],
            isError: result.status != 0
        )
    }

    private static func configTool(_ params: CallTool.Parameters, settings: AppSettings) async throws -> CallTool.Result {
        let adapter = HermesCLIAdapter(settings: settings)
        let op = params.arguments?["op"]?.stringValue ?? ""
        switch op {
        case "get":
            guard let key = params.arguments?["key"]?.stringValue, !key.isEmpty else {
                return .init(content: [.text("get requires key")], isError: true)
            }
            let values = HermesConfigParser.configValues(from: HermesPaths(settings: settings).configURL)
            if let value = values[key] {
                return .init(content: [.text("\(key) = \(value)")], isError: false)
            }
            return .init(content: [.text("\(key) is unset")], isError: false)
        case "set":
            guard let key = params.arguments?["key"]?.stringValue, !key.isEmpty,
                  let value = params.arguments?["value"]?.stringValue else {
                return .init(content: [.text("set requires key and value")], isError: true)
            }
            try await adapter.configSet(key, value)
            return .init(
                content: [.text("ok: \(key) = \(value)（已经 hermes config set 写入；通常需要 restart 生效）")],
                isError: false
            )
        case "check":
            let result = try await adapter.run(["config", "check"])
            return .init(content: [.text(result.combinedOutput)], isError: result.status != 0)
        default:
            return .init(content: [.text("op must be get|set|check")], isError: true)
        }
    }

    private static func sessionsTool(_ params: CallTool.Parameters, settings: AppSettings) async throws -> CallTool.Result {
        let paths = HermesPaths(settings: settings)
        let adapter = HermesCLIAdapter(settings: settings)
        let op = params.arguments?["op"]?.stringValue ?? ""
        switch op {
        case "list":
            let limit = params.arguments?["limit"]?.intValue ?? 20
            let summary = SQLiteSessionStore.loadAgents(from: paths.stateDB, paths: paths)
            var lines = ["\(summary.totalCount) sessions (\(summary.activeCount) active); showing \(min(limit, summary.rows.count)):"]
            for row in summary.rows.prefix(max(1, limit)) {
                let marker = row.isActive ? "●" : "○"
                lines.append("\(marker) \(row.id)  \(row.startedAtText)  [\(row.statusText)]  \(row.model)  \(row.title)")
            }
            return .init(content: [.text(lines.joined(separator: "\n"))], isError: false)
        case "rename":
            guard let id = params.arguments?["id"]?.stringValue,
                  let title = params.arguments?["title"]?.stringValue, !title.isEmpty else {
                return .init(content: [.text("rename requires id and title")], isError: true)
            }
            let result = try await adapter.renameSession(id: id, title: title)
            return .init(content: [.text(result.combinedOutput.isEmpty ? "renamed." : result.combinedOutput)], isError: result.status != 0)
        case "delete":
            guard let id = params.arguments?["id"]?.stringValue else {
                return .init(content: [.text("delete requires id")], isError: true)
            }
            guard params.arguments?["confirm"]?.boolValue == true else {
                return .init(content: [.text("删除不可逆。请先向用户确认，再以 confirm=true 重新调用。")], isError: true)
            }
            let result = try await adapter.deleteSession(id: id)
            return .init(content: [.text(result.combinedOutput.isEmpty ? "deleted." : result.combinedOutput)], isError: result.status != 0)
        case "export":
            guard let id = params.arguments?["id"]?.stringValue else {
                return .init(content: [.text("export requires id")], isError: true)
            }
            let out = paths.hermesHome.appending(path: "exports/session-\(id).jsonl")
            try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
            let result = try await adapter.exportSession(id: id, to: out.path)
            let message = result.status == 0 ? "exported to \(out.path)" : result.combinedOutput
            return .init(content: [.text(message)], isError: result.status != 0)
        default:
            return .init(content: [.text("op must be list|rename|delete|export")], isError: true)
        }
    }

    private static func diagnoseTool(_ params: CallTool.Parameters, settings: AppSettings) async throws -> CallTool.Result {
        let adapter = HermesCLIAdapter(settings: settings)
        let fix = params.arguments?["fix"]?.boolValue ?? false
        let report = try await adapter.doctor(fix: fix)
        let snapshot = await StationSnapshotService.makeSnapshot(
            settings: settings,
            includeReleaseInfo: false,
            performDuplicateCleanup: false
        )
        let text = StationDiagnostics.renderReport(report, snapshot: snapshot)
        return .init(content: [.text(text)], isError: report.status == .failed)
    }
}
