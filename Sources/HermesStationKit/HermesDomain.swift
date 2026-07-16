import Foundation

/// 过渡期的 Hermes 领域词表——**单一来源**，消除散落重复。
///
/// 铁律（docs/REFACTOR_PLAN.md §3.1）：Hermes 已经知道的信息不应在 Swift 里镜像。
/// 这里保留的是 Hermes 尚未通过 CLI/JSON 暴露、但 App 又必须知道的最小词表；
/// 每一项都标注理想来源，一旦上游可查询即应删除（见 docs/UPSTREAM.md）。
public enum HermesDomain {
    /// 侧任务（auxiliary tasks）标识符。理想来源：`hermes` 的任务注册表 JSON（尚未暴露）。
    /// 曾在 HermesProfileStore 里硬编码两次，现收敛于此。
    public static let auxiliaryTasks = [
        "vision",
        "web_extract",
        "compression",
        "approval",
        "session_search",
        "skills_hub",
        "mcp",
        "flush_memories",
    ]
}
