import Foundation

/// 动作风险级别 —— 对应 docs/REFACTOR_PLAN.md §5 的 stakes × reversibility 审批矩阵。
public enum ActionRisk: String, Codable, Sendable, Comparable {
    case safe        // 只读/无副作用（note）
    case low         // 低风险易恢复：start/restart
    case medium      // 中风险有备份：config set 非凭据项
    case high        // 高风险难恢复：凭据写入、删除、kill、卸载

    public static func < (lhs: ActionRisk, rhs: ActionRisk) -> Bool {
        order(lhs) < order(rhs)
    }

    private static func order(_ r: ActionRisk) -> Int {
        switch r {
        case .safe: return 0
        case .low: return 1
        case .medium: return 2
        case .high: return 3
        }
    }

    /// 是否需要用户显式审批后才允许执行。
    public var requiresApproval: Bool {
        self >= .medium
    }

    public var label: String {
        switch self {
        case .safe: return "安全"
        case .low: return "低风险"
        case .medium: return "需确认"
        case .high: return "高危"
        }
    }
}

/// 驻站 agent 产出的**单个**结构化动作（12-factor Factor 4：tools are structured outputs）。
/// agent 只产出意图；执行权在铁的层（AgentProposalExecutor）。
public struct ProposedAction: Codable, Identifiable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case note              // 纯说明，无副作用
        case configSet         // hermes config set <key> <value>
        case gatewayControl    // start | stop | restart | install
        case runHermes         // 其它 hermes 子命令（只读优先）
    }

    public let id: String
    public let kind: Kind
    public let title: String
    public let rationale: String
    public let risk: ActionRisk

    // kind-specific 载荷
    public let configKey: String?
    public let configValue: String?
    public let gatewayAction: String?
    public let hermesArgs: [String]?

    public init(
        id: String = UUID().uuidString,
        kind: Kind,
        title: String,
        rationale: String,
        risk: ActionRisk,
        configKey: String? = nil,
        configValue: String? = nil,
        gatewayAction: String? = nil,
        hermesArgs: [String]? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.rationale = rationale
        self.risk = risk
        self.configKey = configKey
        self.configValue = configValue
        self.gatewayAction = gatewayAction
        self.hermesArgs = hermesArgs
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, title, rationale, risk, configKey, configValue, gatewayAction, hermesArgs
    }

    // agent 产出的 JSON 通常不含 id（也不该要求它编）；缺失时本地生成。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        kind = try c.decode(Kind.self, forKey: .kind)
        title = try c.decode(String.self, forKey: .title)
        rationale = try c.decodeIfPresent(String.self, forKey: .rationale) ?? ""
        risk = try c.decode(ActionRisk.self, forKey: .risk)
        configKey = try c.decodeIfPresent(String.self, forKey: .configKey)
        configValue = try c.decodeIfPresent(String.self, forKey: .configValue)
        gatewayAction = try c.decodeIfPresent(String.self, forKey: .gatewayAction)
        hermesArgs = try c.decodeIfPresent([String].self, forKey: .hermesArgs)
    }

    /// 该动作将要执行的命令的人类可读预览（用于审批 UI 展示 diff）。
    public var commandPreview: String {
        switch kind {
        case .note:
            return "（说明，无命令）"
        case .configSet:
            return "hermes config set \(configKey ?? "?") \(configValue ?? "?")"
        case .gatewayControl:
            return "hermes gateway \(gatewayAction ?? "?")"
        case .runHermes:
            return "hermes \((hermesArgs ?? []).joined(separator: " "))"
        }
    }
}

/// agent 对一次请求的完整回应：一段面向人的总结 + 一组待执行动作。
public struct AgentProposal: Codable, Sendable, Equatable {
    public let summary: String
    public let actions: [ProposedAction]

    public init(summary: String, actions: [ProposedAction]) {
        self.summary = summary
        self.actions = actions
    }

    public static let empty = AgentProposal(summary: "", actions: [])

    public var highestRisk: ActionRisk {
        actions.map(\.risk).max() ?? .safe
    }

    public var requiresApproval: Bool {
        actions.contains { $0.risk.requiresApproval }
    }
}
