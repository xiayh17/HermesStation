import Foundation

/// `hermes tools list` 输出中的一个 toolset 条目。
public struct HermesToolsetEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let label: String
    public let sectionTitle: String
    public let isEnabled: Bool

    public init(id: String, name: String, label: String, sectionTitle: String, isEnabled: Bool) {
        self.id = id
        self.name = name
        self.label = label
        self.sectionTitle = sectionTitle
        self.isEnabled = isEnabled
    }

    public var detail: String {
        label.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 与 `hermes` CLI 交互的唯一入口。
///
/// 契约规则（docs/REFACTOR_PLAN.md §3.3）：
/// - 全仓所有 `hermes` 子命令调用收敛到这里，方便审计与替换；
/// - 需要解析 CLI **人类可读文本** 的方法必须集中在本文件（当前仅 tools list；
///   doctor 解析在 `HermesDoctorReport`），并有 golden tests 锁定；
/// - 一旦上游提供 `--json`（见 docs/UPSTREAM.md），对应文本解析应整体删除。
public struct HermesCLIAdapter: Sendable {
    public let settings: AppSettings

    public init(settings: AppSettings) {
        self.settings = settings
    }

    // MARK: - Raw escape hatch

    @discardableResult
    public func run(_ args: [String]) async throws -> CommandResult {
        try await CommandRunner.runHermes(settings, args)
    }

    /// 执行并要求 exit 0，否则抛出带输出的错误。
    @discardableResult
    public func runChecked(_ args: [String]) async throws -> CommandResult {
        let result = try await CommandRunner.runHermes(settings, args)
        guard result.status == 0 else {
            let message = result.combinedOutput.isEmpty
                ? "Command failed: hermes \(args.joined(separator: " "))"
                : result.combinedOutput
            throw NSError(domain: "HermesCLIAdapter", code: Int(result.status), userInfo: [NSLocalizedDescriptionKey: message])
        }
        return result
    }

    // MARK: - Config

    public func configSet(_ key: String, _ value: String) async throws {
        try await runChecked(["config", "set", key, value])
    }

    public func configSet(_ pairs: [(String, String)]) async throws {
        for (key, value) in pairs {
            try await configSet(key, value)
        }
    }

    // MARK: - Toolsets

    public func toolsList(platform: String = "cli") async throws -> [HermesToolsetEntry] {
        let result = try await runChecked(["tools", "list", "--platform", platform])
        return Self.parseToolsList(result.combinedOutput)
    }

    /// name → isEnabled 的压缩视图（packs / readiness 检查用）。
    public func toolStates(platform: String = "cli") async -> [String: Bool] {
        guard let entries = try? await toolsList(platform: platform) else { return [:] }
        return Dictionary(uniqueKeysWithValues: entries.map { ($0.name, $0.isEnabled) })
    }

    @discardableResult
    public func setToolset(_ name: String, enabled: Bool, platform: String = "cli") async throws -> CommandResult {
        try await run(["tools", enabled ? "enable" : "disable", "--platform", platform, name])
    }

    // 注：hermes **没有** `skills enable/disable <name>` 脚本化子命令（v0.10/v0.16/v0.18 均无）。
    // 单个 skill 的启用/禁用只能通过交互式 `hermes skills config`（GUI 侧在 Terminal 打开它）。
    // 之前的 setSkill 调用了不存在的命令，已随对齐移除。

    // MARK: - Doctor

    public func doctor(fix: Bool) async throws -> HermesDoctorReport {
        let result = try await run(fix ? ["doctor", "--fix"] : ["doctor"])
        return HermesDoctorReport.parse(
            output: result.combinedOutput,
            exitStatus: result.status,
            profileName: settings.profileName
        )
    }

    // MARK: - Sessions

    @discardableResult
    public func renameSession(id: String, title: String) async throws -> CommandResult {
        try await run(["sessions", "rename", id, title])
    }

    @discardableResult
    public func deleteSession(id: String) async throws -> CommandResult {
        try await run(["sessions", "delete", "--yes", id])
    }

    @discardableResult
    public func exportSession(id: String, to path: String) async throws -> CommandResult {
        try await run(["sessions", "export", "--session-id", id, path])
    }

    // MARK: - Cron

    @discardableResult
    public func cron(_ action: String, jobID: String) async throws -> CommandResult {
        try await run(["cron", action, jobID])
    }

    // MARK: - Text parsing (golden-tested; delete when upstream ships --json)

    /// 解析 `hermes tools list` 文本：
    /// 段落标题以 ":" 结尾；条目形如 `✓ enabled <name> <label…>` / `✗ disabled <name> <label…>`。
    public static func parseToolsList(_ output: String) -> [HermesToolsetEntry] {
        var entries: [HermesToolsetEntry] = []
        var currentSection = "Built-in toolsets"

        for rawLine in output.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            if line.hasSuffix(":") {
                currentSection = String(line.dropLast())
                continue
            }

            let pieces = line.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard pieces.count == 4 else { continue }

            let state = String(pieces[1]).lowercased()
            let name = String(pieces[2])
            let label = String(pieces[3])

            guard state == "enabled" || state == "disabled" else { continue }

            entries.append(
                HermesToolsetEntry(
                    id: name,
                    name: name,
                    label: label,
                    sectionTitle: currentSection,
                    isEnabled: state == "enabled"
                )
            )
        }

        return entries
    }
}
