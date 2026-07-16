import Foundation

public struct ActionExecutionResult: Identifiable, Sendable {
    public let id: String
    public let action: ProposedAction
    public let success: Bool
    public let output: String

    public init(id: String, action: ProposedAction, success: Bool, output: String) {
        self.id = id
        self.action = action
        self.success = success
        self.output = output
    }
}

/// 执行**已获批准**的提议动作。铁的层（REFACTOR_PLAN §3.3 / §5）：
/// - 只执行传入的动作，从不自行决定做什么；
/// - configSet 走 HermesCLIAdapter（=`hermes config set`），从不手写 YAML；
/// - 高危动作（risk >= medium）必须由调用方在 UI 层拿到审批后才传进来——
///   本执行器不是审批门，审批门在 GUI；这里做最后一道防线：拒绝执行未标记 approved 的高危动作。
public struct AgentProposalExecutor: Sendable {
    public let settings: AppSettings

    public init(settings: AppSettings) {
        self.settings = settings
    }

    /// 执行一批动作。`approvedActionIDs` 是用户在 UI 勾选批准的动作 id 集合。
    /// 未批准的高危/中危动作会被跳过并记录；safe/low 动作默认可执行。
    public func execute(_ proposal: AgentProposal, approvedActionIDs: Set<String>) async -> [ActionExecutionResult] {
        let adapter = HermesCLIAdapter(settings: settings)
        var results: [ActionExecutionResult] = []

        for action in proposal.actions {
            if action.risk.requiresApproval && !approvedActionIDs.contains(action.id) {
                results.append(ActionExecutionResult(
                    id: action.id,
                    action: action,
                    success: false,
                    output: "已跳过（\(action.risk.label)动作未获批准）"
                ))
                continue
            }

            switch action.kind {
            case .note:
                results.append(ActionExecutionResult(id: action.id, action: action, success: true, output: "（说明）"))

            case .configSet:
                guard let key = action.configKey, let value = action.configValue else {
                    results.append(ActionExecutionResult(id: action.id, action: action, success: false, output: "configSet 缺少 key/value"))
                    continue
                }
                do {
                    try await adapter.configSet(key, value)
                    results.append(ActionExecutionResult(id: action.id, action: action, success: true, output: "已写入 \(key)=\(value)"))
                } catch {
                    results.append(ActionExecutionResult(id: action.id, action: action, success: false, output: error.localizedDescription))
                }

            case .gatewayControl:
                guard let gatewayAction = action.gatewayAction,
                      ["start", "stop", "restart", "install"].contains(gatewayAction) else {
                    results.append(ActionExecutionResult(id: action.id, action: action, success: false, output: "非法的 gateway 动作"))
                    continue
                }
                do {
                    let result = try await CommandRunner.runGateway(settings, [gatewayAction])
                    results.append(ActionExecutionResult(
                        id: action.id, action: action,
                        success: result.status == 0,
                        output: result.combinedOutput.isEmpty ? "\(gatewayAction) 完成" : result.combinedOutput
                    ))
                } catch {
                    results.append(ActionExecutionResult(id: action.id, action: action, success: false, output: error.localizedDescription))
                }

            case .runHermes:
                let args = action.hermesArgs ?? []
                guard !args.isEmpty else {
                    results.append(ActionExecutionResult(id: action.id, action: action, success: false, output: "runHermes 缺少参数"))
                    continue
                }
                do {
                    let result = try await adapter.run(args)
                    results.append(ActionExecutionResult(
                        id: action.id, action: action,
                        success: result.status == 0,
                        output: result.combinedOutput.isEmpty ? "完成（exit \(result.status)）" : result.combinedOutput
                    ))
                } catch {
                    results.append(ActionExecutionResult(id: action.id, action: action, success: false, output: error.localizedDescription))
                }
            }
        }

        return results
    }
}
