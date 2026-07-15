import Foundation

public enum AgentRunnerError: LocalizedError {
    case emptyOutput
    case unparseable(String)
    case executableFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyOutput:
            return "助手没有产生任何输出。"
        case .unparseable(let raw):
            return "无法从助手输出中解析出结构化提议。原始输出：\n\(raw.prefix(500))"
        case .executableFailed(let message):
            return message
        }
    }
}

/// 驻站 agent 的抽象：给定用户请求 + 一段只读的站点上下文，产出结构化提议。
///
/// 设计（docs/REFACTOR_PLAN.md §3.2）：
/// - 控制流（循环/重试/超时）在调用方代码里，不在 prompt 里（Factor 8）；
/// - 输出契约由我们定义（AgentProposal JSON），不是腐烂的 CLI 文本（Factor 4）；
/// - 具体引擎可换：首发 HermesZRunner（`hermes -z`，零新依赖），日后可接 Claude Agent SDK。
public protocol AgentRunner: Sendable {
    func proposeActions(userRequest: String, context: String) async throws -> AgentProposal
}

/// 用被管理的 Hermes 自身（`hermes -z PROMPT`）作为推理引擎——吃自己的狗粮，用户机器上零新依赖。
public struct HermesZRunner: AgentRunner {
    public let settings: AppSettings
    public let timeout: TimeInterval

    public init(settings: AppSettings, timeout: TimeInterval = 120) {
        self.settings = settings
        self.timeout = timeout
    }

    public func proposeActions(userRequest: String, context: String) async throws -> AgentProposal {
        let prompt = StationAgentPrompt.build(userRequest: userRequest, context: context)
        let result = try await CommandRunner.runHermes(settings, ["-z", prompt])
        let output = result.combinedOutput
        guard !output.isEmpty else { throw AgentRunnerError.emptyOutput }
        guard let proposal = AgentProposalParser.parse(output) else {
            throw AgentRunnerError.unparseable(output)
        }
        return proposal
    }
}

/// 从 agent 的自由文本输出中抽取 AgentProposal JSON。
///
/// 容错策略：agent 常在 JSON 前后带解释文字或 ```json 围栏；我们只认第一个能解出
/// AgentProposal 的 {...} 块。这是"解析我们自己定义的契约"，不是解析 CLI 文本——
/// 契约由 prompt 强约束，且有测试锁定。
public enum AgentProposalParser {
    public static func parse(_ raw: String) -> AgentProposal? {
        for candidate in jsonCandidates(in: raw) {
            guard let data = candidate.data(using: .utf8) else { continue }
            if let proposal = try? JSONDecoder().decode(AgentProposal.self, from: data) {
                return proposal
            }
        }
        return nil
    }

    /// 依次尝试：```json 围栏内容 → 每一个平衡的顶层 {...} 块。
    static func jsonCandidates(in raw: String) -> [String] {
        var candidates: [String] = []

        // 1) ```json … ``` 或 ``` … ``` 围栏
        let fencePattern = #"```(?:json)?\s*([\s\S]*?)```"#
        if let regex = try? NSRegularExpression(pattern: fencePattern) {
            let range = NSRange(raw.startIndex..., in: raw)
            for match in regex.matches(in: raw, range: range) {
                if match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: raw) {
                    candidates.append(String(raw[r]).trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }

        // 2) 平衡括号扫描出的每个顶层对象
        candidates.append(contentsOf: balancedObjects(in: raw))

        return candidates
    }

    private static func balancedObjects(in raw: String) -> [String] {
        var objects: [String] = []
        let chars = Array(raw)
        var depth = 0
        var start: Int?
        var inString = false
        var escaped = false

        for (i, ch) in chars.enumerated() {
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
                continue
            }
            switch ch {
            case "\"":
                inString = true
            case "{":
                if depth == 0 { start = i }
                depth += 1
            case "}":
                if depth > 0 {
                    depth -= 1
                    if depth == 0, let s = start {
                        objects.append(String(chars[s...i]))
                        start = nil
                    }
                }
            default:
                break
            }
        }
        return objects
    }
}
