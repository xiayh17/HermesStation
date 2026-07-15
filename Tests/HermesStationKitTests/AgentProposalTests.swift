import Testing
import Foundation
@testable import HermesStationKit

@Suite("AgentProposalParser — 从自由文本抽取契约 JSON")
struct AgentProposalParserTests {
    @Test("裸 JSON 对象")
    func bareJSON() {
        let raw = """
        {"summary":"网关正常","actions":[{"kind":"note","title":"无需操作","rationale":"一切正常","risk":"safe"}]}
        """
        let proposal = AgentProposalParser.parse(raw)
        #expect(proposal != nil)
        #expect(proposal?.summary == "网关正常")
        #expect(proposal?.actions.count == 1)
        #expect(proposal?.actions.first?.kind == .note)
        #expect(proposal?.highestRisk == .safe)
    }

    @Test("```json 围栏 + 前后解释文字")
    func fencedWithProse() {
        let raw = """
        我分析了一下当前状态，建议如下：

        ```json
        {
          "summary": "主模型端点疑似失效，建议切到 fallback",
          "actions": [
            {"kind":"configSet","title":"切换 provider","rationale":"当前 provider 探测失败","risk":"medium","configKey":"model.provider","configValue":"anthropic"},
            {"kind":"gatewayControl","title":"重启网关","rationale":"让配置生效","risk":"low","gatewayAction":"restart"}
          ]
        }
        ```

        执行前请你确认。
        """
        let proposal = AgentProposalParser.parse(raw)
        #expect(proposal != nil)
        #expect(proposal?.actions.count == 2)
        #expect(proposal?.actions[0].kind == .configSet)
        #expect(proposal?.actions[0].configKey == "model.provider")
        #expect(proposal?.actions[1].gatewayAction == "restart")
        #expect(proposal?.requiresApproval == true)   // medium 需审批
        #expect(proposal?.highestRisk == .medium)
    }

    @Test("字符串内含花括号不误伤平衡扫描")
    func bracesInStrings() {
        let raw = """
        {"summary":"值里有 {括号}","actions":[{"kind":"note","title":"t","rationale":"r {x}","risk":"safe"}]}
        """
        let proposal = AgentProposalParser.parse(raw)
        #expect(proposal?.summary == "值里有 {括号}")
    }

    @Test("无合法 JSON → nil")
    func noJSON() {
        #expect(AgentProposalParser.parse("完全没有 JSON 的一段话") == nil)
    }
}

@Suite("HermesChatRunner — chat -Q 元数据剥离")
struct ChatMetadataStripTests {
    @Test("剥离 session_id 行与 (empty) 占位")
    func stripsMetadata() {
        #expect(HermesChatRunner.stripChatMetadata("session_id: 20260715_x\n(empty)") == "")
        #expect(HermesChatRunner.stripChatMetadata("session_id: abc\n```json\n{}\n```") == "```json\n{}\n```")
        #expect(HermesChatRunner.stripChatMetadata("  \n\n") == "")
    }

    @Test("保留真实响应文本")
    func keepsRealText() {
        let out = "session_id: 1\n这是助手的回答\n{\"summary\":\"x\",\"actions\":[]}"
        let stripped = HermesChatRunner.stripChatMetadata(out)
        #expect(stripped.contains("这是助手的回答"))
        #expect(stripped.contains("\"summary\""))
        #expect(!stripped.contains("session_id"))
    }
}

@Suite("ActionRisk — 审批门")
struct ActionRiskTests {
    @Test("safe/low 免审批；medium/high 需审批")
    func approvalThreshold() {
        #expect(!ActionRisk.safe.requiresApproval)
        #expect(!ActionRisk.low.requiresApproval)
        #expect(ActionRisk.medium.requiresApproval)
        #expect(ActionRisk.high.requiresApproval)
    }

    @Test("风险可比较，max 取最高")
    func comparable() {
        #expect(ActionRisk.high > ActionRisk.medium)
        #expect(ActionRisk.low > ActionRisk.safe)
        #expect([ActionRisk.safe, .high, .low].max() == .high)
    }

    @Test("命令预览格式")
    func commandPreview() {
        let a = ProposedAction(kind: .configSet, title: "t", rationale: "r", risk: .medium, configKey: "model.provider", configValue: "anthropic")
        #expect(a.commandPreview == "hermes config set model.provider anthropic")
        let b = ProposedAction(kind: .gatewayControl, title: "t", rationale: "r", risk: .low, gatewayAction: "restart")
        #expect(b.commandPreview == "hermes gateway restart")
    }
}
