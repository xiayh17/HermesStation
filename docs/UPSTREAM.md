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

| 项 | Issue | PR | 状态 |
|---|---|---|---|
| doctor --json | 未提 | — | 待提交 |
| tools list --json | 未提 | — | 待提交 |
| status --json | 未提 | — | 待提交 |
| config schema | 未提 | — | 待提交 |

> 注：提交前先在 hermes-agent 仓库搜索是否已有相关 issue/实现（CLI 迭代很快）。
