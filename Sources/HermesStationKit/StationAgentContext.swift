import Foundation

/// 为驻站助手装配一段**只读**的站点上下文（注入 prompt）。
/// 遵循 every.to 的 context injection / "no context starvation"：把 agent 需要知道的
/// 现状（服务状态、模型、平台、最近诊断、可改的配置键）一次性喂给它。
public enum StationAgentContext {
    public static func build(settings: AppSettings, snapshot: GatewaySnapshot) -> String {
        let report = StationStatusReport(snapshot: snapshot, profileName: settings.profileName)
        var lines: [String] = []
        lines.append("Profile: \(settings.profileName)")
        lines.append(report.renderText())

        if let doctor = snapshot.doctorReport {
            lines.append("")
            lines.append("最近一次 doctor: \(doctor.status.rawValue)（fixed \(doctor.fixedCount) / issues \(doctor.issueCount)）")
            for check in doctor.keyChecks.prefix(8) {
                lines.append("  [\(check.state.rawValue)] \(check.section): \(check.title)")
            }
        }

        if let endpoint = snapshot.endpointTransparency, endpoint.hasMismatch {
            lines.append("")
            lines.append("端点来源不一致（可能是路由问题）：")
            for row in endpoint.sourceRows where row.isMismatch {
                lines.append("  ✗ \(row.label): \(row.value ?? "-")")
            }
        }

        lines.append("")
        lines.append("你可以通过 configSet 修改的常见键（示例，非穷举）：")
        lines.append("  model.provider, model.default, model.base_url")
        lines.append("  fallback_model.provider, fallback_model.model")
        lines.append("  smart_model_routing.enabled, smart_model_routing.cheap_model.provider/model")
        lines.append("  auxiliary.<task>.provider（task: vision/web_extract/compression/approval/session_search/skills_hub/mcp/flush_memories）")
        lines.append("凭据类（*_API_KEY / *_TOKEN）不要通过 configValue 写入——用 note 让用户去 GUI/终端设置。")

        return lines.joined(separator: "\n")
    }
}
