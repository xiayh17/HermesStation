# 上游（NousResearch/hermes-agent）贡献清单

消灭本仓库残余文本解析的治本之道是让 hermes CLI 输出机器可读格式。
以下是建议提交的 issue/PR 草案；每落地一项，就删除本仓库对应的文本解析器。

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

## 提交状态

**核实于 2026-07-15，对照 hermes-agent 最新版 v0.18.2 (2026.7.7.2) 的官方 CLI reference：以下 4 项仍未实现，需求依然有效。**

| 项 | 最新版 v0.18.2 现状 | Issue | 状态 |
|---|---|---|---|
| doctor --json | `hermes doctor [--fix]`，无 --json | 未提 | 待提交 |
| tools list --json | 无 --json | 未提 | 待提交 |
| status --json | `hermes status [--all] [--deep]`，无 --json | 未提 | 待提交 |
| config schema | config 子命令 `{show,edit,set,path,env-path,check,migrate}`，无 schema | 未提 | 待提交 |

**重要先例（利好，提 issue 时引用）**：上游已经在推进 `--json` 机器可读输出，只是尚未覆盖上面 4 个命令 —— 最新版**已有** `hermes send --json`、`hermes security audit --json`、`hermes kanban/boards ... --json`。所以"给 status/doctor/tools 加 --json"是**扩展既有模式**，不是引入新概念，成功率更高；提 issue 时直接引用这些先例。`config schema`（对标 OpenClaw `config schema`）在上游还完全没有，是更大的 feature。

**版本备注**：本项目 launcher 指向 v0.10.0（很旧），本机全局 hermes 为 v0.16.0，均落后于最新 v0.18.2。核实这些需求时以最新版官方文档为准，勿以本机旧版为据。

> 注：提交前先在 hermes-agent 仓库搜索是否已有相关 issue/实现（CLI 迭代很快）。
