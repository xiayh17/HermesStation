import SwiftUI
import HermesStationKit

/// 驻站助手面板：自然语言 → 结构化提议 → 审批 → 执行。
/// 一个输入框替代过去数千行硬编码表单——用户描述目标，助手给方案，人审批。
struct AssistantPane: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var gatewayStore: GatewayStore
    @StateObject private var controller: AssistantController

    @State private var draft: String = ""

    init(settingsStore: SettingsStore, gatewayStore: GatewayStore) {
        _controller = StateObject(wrappedValue: AssistantController(settingsStore: settingsStore, gatewayStore: gatewayStore))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                inputRow
                suggestionChips

                if let error = controller.errorMessage {
                    banner(error, isError: true)
                }

                switch controller.phase {
                case .idle:
                    if controller.errorMessage == nil { placeholder }
                case .thinking:
                    thinkingView
                case .proposed, .executing, .done:
                    if let proposal = controller.proposal {
                        proposalView(proposal)
                    }
                }

                if !controller.results.isEmpty {
                    resultsView
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("助手")
                .font(.system(size: 20, weight: .semibold))
            Text("用自然语言描述你想做的事。助手会读取当前网关状态、给出结构化提议，执行前你先审批。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var inputRow: some View {
        HStack(alignment: .top, spacing: 8) {
            TextField("例如：帮我把主模型换成 anthropic 并重启网关", text: $draft, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
                .onSubmit(submit)
                .disabled(controller.isBusy)

            Button {
                submit()
            } label: {
                if controller.phase == .thinking {
                    ProgressView().scaleEffect(0.7).frame(width: 40)
                } else {
                    Text("发送")
                }
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(controller.isBusy || draft.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private var suggestionChips: some View {
        HStack(spacing: 8) {
            chip("诊断当前问题") { controller.diagnoseCurrentState() }
            chip("网关不健康怎么办") { draft = "网关现在状态不对，帮我看看怎么修"; submit() }
            chip("接入一个新平台") { draft = "我想接入 Telegram，需要怎么配置？" }
        }
    }

    private func chip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.accentColor.opacity(0.10))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(controller.isBusy)
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("助手能做什么", systemImage: "sparkles")
                .font(.system(size: 13, weight: .medium))
            Text("· 诊断网关/模型/端点问题并给修复方案\n· 修改配置（换模型、配 fallback、路由侧任务）\n· 引导平台接入\n所有会改动系统的动作都会先展示命令、由你勾选批准后才执行。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var thinkingView: some View {
        HStack(spacing: 10) {
            ProgressView().scaleEffect(0.8)
            Text("助手正在读取状态并思考…（经 hermes -z 本地执行）")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(14)
    }

    private func proposalView(_ proposal: AgentProposal) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !proposal.summary.isEmpty {
                Text(proposal.summary)
                    .font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.accentColor.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            if proposal.actions.isEmpty {
                Text("助手没有提出任何动作。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                Text("提议的动作")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                ForEach(proposal.actions) { action in
                    actionCard(action)
                }

                if controller.phase == .proposed {
                    HStack {
                        Button("执行已勾选的动作") {
                            controller.executeApproved()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(controller.approvedActionIDs.isEmpty)

                        Button("放弃") { controller.reset() }
                            .buttonStyle(.bordered)

                        Spacer()

                        Text("\(controller.approvedActionIDs.count)/\(proposal.actions.count) 已勾选")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                } else if controller.phase == .executing {
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.7)
                        Text("执行中…").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func actionCard(_ action: ProposedAction) -> some View {
        let executed = controller.results.first(where: { $0.id == action.id })
        return HStack(alignment: .top, spacing: 10) {
            if action.risk.requiresApproval && controller.phase == .proposed {
                Toggle("", isOn: Binding(
                    get: { controller.approvedActionIDs.contains(action.id) },
                    set: { _ in controller.toggleApproval(action.id) }
                ))
                .labelsHidden()
                .toggleStyle(.checkbox)
            } else if !action.risk.requiresApproval {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Image(systemName: "circle")
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(action.title)
                        .font(.system(size: 13, weight: .medium))
                    riskBadge(action.risk)
                    Spacer(minLength: 0)
                    if let executed {
                        Image(systemName: executed.success ? "checkmark.seal.fill" : "xmark.seal.fill")
                            .foregroundStyle(executed.success ? .green : .red)
                    }
                }
                Text(action.rationale)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if action.kind != .note {
                    Text(action.commandPreview)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(nsColor: .textBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .textSelection(.enabled)
                }
                if let executed, !executed.output.isEmpty {
                    Text(executed.output)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func riskBadge(_ risk: ActionRisk) -> some View {
        let tint: Color = {
            switch risk {
            case .safe: return .secondary
            case .low: return .blue
            case .medium: return .orange
            case .high: return .red
            }
        }()
        return Text(risk.label)
            .font(.system(size: 9, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.15))
            .foregroundStyle(tint)
            .clipShape(Capsule())
    }

    private var resultsView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack {
                Text("执行结果")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("清空") { controller.reset() }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
            }
            let ok = controller.results.filter(\.success).count
            Text("\(ok)/\(controller.results.count) 个动作成功执行。状态已刷新。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private func banner(_ message: String, isError: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? .red : .green)
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background((isError ? Color.red : Color.green).opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func submit() {
        let request = draft
        controller.submit(request)
        draft = ""
    }
}
