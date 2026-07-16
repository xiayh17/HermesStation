# 上游（NousResearch/hermes-agent）贡献清单

消灭本仓库残余文本解析的治本之道是让 hermes CLI 输出机器可读格式。
以下是相关诉求；每落地一项，就删除本仓库对应的文本解析器。

> **⚠️ 先检索、不要重复提（2026-07-15 已检索 NousResearch/hermes-agent，对照最新版 v0.18.2）**：
> 本清单的核心诉求上游**基本都已有 open issue**，且分析比本文档详尽。**请勿新提重复 issue**，
> 而应到已有 issue 下声援 / 补充 HermesStation 作为具体消费者的用例。逐项映射见文末「上游现有 issue 映射」。
> 最关键的是 **#23359（P2 tracking）** —— 它就是「CLI 缺少可脚本化/机器可读接口」这个总问题。

## 1. `hermes doctor --json`

**动机**：HermesStation（及任何 agent/脚本）目前只能按 Unicode 字形（`◆ ✓ ⚠ ✗ →`）和英文短语解析 doctor 输出（本仓库 `HermesDoctorReport.parse`），任何措辞/本地化/配色改动都会破坏消费者。

**建议输出**：
```json
{
  "profile": "yong",
  "status": "needs_attention",
  "fixed_count": 3,
  "issue_count": 1,
  "checks": [
    {"section": "Gateway", "state": "failure", "title": "gateway service not loaded", "detail": null, "fix_hint": "hermes gateway install"}
  ]
}
```

**落地后删除**：`Sources/HermesStationKit/HermesDoctorReport.swift` 的 parse 部分 + `HermesDoctorReportTests`。

## 2. `hermes tools list --json`

**动机**：同上；当前按 `✓ enabled <name> <label>` 列格式解析（`HermesCLIAdapter.parseToolsList`）。

**建议输出**：`[{"name": "web", "label": "...", "section": "builtin", "enabled": true, "platform": "cli"}]`

**落地后删除**：`HermesCLIAdapter.parseToolsList` + 对应测试。

## 3. `hermes status --json` / `hermes gateway status --json`

**动机**：控制面（GUI/CLI/MCP）需要的一切都在这里：组件健康、网关 PID、平台连接态。目前 HermesStation 通过 `gateway_state.json` + `launchctl` + `ps` 自行对账（`StationSnapshotService`）——文件契约可用，但官方 JSON 状态可以消除 `ps` 文本解析。

## 4. `hermes config schema`

**动机**：对标 OpenClaw 的 `openclaw config schema`（输出合并插件元数据的实时 JSON Schema，直接驱动 Control UI）。有了它：
- HermesStation 的"快捷设置"表单可以由 schema 生成，而不是手写字段；
- 驻站 agent 修改配置前可以先校验 key/取值范围；
- `config set` 的合法键自文档化。

## 上游现有 issue 映射（2026-07-15 检索，对照最新版 v0.18.2）

**结论：本文档 4 个诉求全部已被上游 open issue 覆盖，不要重复提。** 逐项对应：

| 本文档诉求 | 最新版 v0.18.2 现状 | 上游已有 issue | 关系 |
|---|---|---|---|
| status/doctor/tools 机器可读接口 | status `[--all][--deep]`、doctor `[--fix]`，均无 `--json` | **#23359**（P2 tracking）"provider/model inventory has no scriptable surface" | **直接覆盖**：#23359 就是"CLI 缺少非交互/TTY-free 的可脚本化 `--json` 接口"这个总问题，明确点名"解析 doctor 自由文本"是痛点。去这里声援 + 补充 HermesStation 用例。 |
| `hermes chat -q` 结构化输出 | 无（现用 `-Q` + 手工剥离 session_id/`(empty)`） | **#3326**（有 PR #2916）"add --output-format json flag for structured query output" | **直接覆盖**：对标 Codex/Claude Code 的 `--output-format json`（result/session_id/usage/cost）。**落地后本项目 `HermesChatRunner.stripChatMetadata` 启发式可删**，改解析干净 JSON。 |
| `config schema` 校验 | config `{show,edit,set,path,env-path,check,migrate}`，无 schema | **#27342** "Config schema validation: missing Pydantic/schema enforcement" | **部分覆盖**：#27342 是加载时**内部验证**；本文档想要的"**对外暴露** schema 供 Control UI"（对标 OpenClaw）是其延伸——有了 Pydantic model 即可导出 schema。可在 #27342 下补充"暴露 schema 供外部 UI"的用例。 |

**利好先例**：上游已在推进 `--json`，只是尚未覆盖上述命令 —— 最新版**已有** `hermes send --json`、`hermes security audit --json`、`hermes kanban ... --json`。声援 #23359 时可引用这些先例，说明"给 status/doctor/tools 加 `--json` 是扩展既有模式"。

**版本备注**：本项目 launcher 指向 v0.10.0（很旧），本机全局 hermes v0.16.0，均落后于最新 **v0.18.2 (2026.7.7.2)**。**一切以最新版官方文档/仓库为准，勿以本机旧版为据。**（附带发现：本项目管理的实例跑在落后 4 个大版本的 v0.10.0 上，值得单独评估升级。）

**行动建议**：不新提 issue；到 #23359 / #3326 / #27342 下补充 HermesStation 作为消费者的用例并 +1。若确需新提，先再次检索确认无重复。
