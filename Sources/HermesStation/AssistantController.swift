import Foundation
import Combine
import HermesStationKit

/// 驻站助手的 GUI 驱动器（app 层）。
///
/// 控制流全在这里的 Swift 代码里（12-factor Factor 8）：拿快照 → 装配上下文 →
/// 调 AgentRunner 产出结构化提议 → 交给审批 UI → 用户批准后经 AgentProposalExecutor 执行。
/// Prompt 只负责判断，循环/超时/执行都是代码。
@MainActor
final class AssistantController: ObservableObject {
    enum Phase: Equatable {
        case idle
        case thinking
        case proposed
        case executing
        case done
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var proposal: AgentProposal?
    @Published private(set) var results: [ActionExecutionResult] = []
    @Published private(set) var errorMessage: String?
    @Published var approvedActionIDs: Set<String> = []
    @Published var lastRequest: String = ""

    private let settingsStore: SettingsStore
    private let gatewayStore: GatewayStore

    init(settingsStore: SettingsStore, gatewayStore: GatewayStore) {
        self.settingsStore = settingsStore
        self.gatewayStore = gatewayStore
    }

    var isBusy: Bool {
        phase == .thinking || phase == .executing
    }

    func submit(_ request: String) {
        let trimmed = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isBusy else { return }

        lastRequest = trimmed
        phase = .thinking
        proposal = nil
        results = []
        errorMessage = nil
        approvedActionIDs = []

        let settings = settingsStore.settings
        let snapshot = gatewayStore.snapshot

        Task {
            do {
                let context = StationAgentContext.build(settings: settings, snapshot: snapshot)
                let runner = HermesChatRunner(settings: settings)
                let proposal = try await runner.proposeActions(userRequest: trimmed, context: context)
                await MainActor.run {
                    self.proposal = proposal
                    // 低风险动作默认预勾选；需审批的留给用户手动勾。
                    self.approvedActionIDs = Set(
                        proposal.actions.filter { !$0.risk.requiresApproval }.map(\.id)
                    )
                    self.phase = .proposed
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    self.phase = .idle
                }
            }
        }
    }

    func toggleApproval(_ actionID: String) {
        if approvedActionIDs.contains(actionID) {
            approvedActionIDs.remove(actionID)
        } else {
            approvedActionIDs.insert(actionID)
        }
    }

    func executeApproved() {
        guard let proposal, !isBusy else { return }
        phase = .executing
        let settings = settingsStore.settings
        let approved = approvedActionIDs

        Task {
            let executor = AgentProposalExecutor(settings: settings)
            let results = await executor.execute(proposal, approvedActionIDs: approved)
            await MainActor.run {
                self.results = results
                self.phase = .done
                self.gatewayStore.refresh()
            }
        }
    }

    func reset() {
        phase = .idle
        proposal = nil
        results = []
        errorMessage = nil
        approvedActionIDs = []
    }

    /// 让助手直接诊断当前问题（错误自愈入口，Factor 9：压缩错误喂回 agent）。
    func diagnoseCurrentState() {
        let staleReason = gatewayStore.snapshot.runtimeStaleReason
        let base = "帮我诊断当前网关的健康状况，如果有问题给出修复建议。"
        let request = staleReason.map { "\(base)（检测到 runtime 异常：\($0)）" } ?? base
        submit(request)
    }
}
