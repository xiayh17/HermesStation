# AGENTS.md — HermesStation

macOS 菜单栏应用 + 无头内核，用于监控/控制一个 Hermes gateway（NousResearch hermes-agent）实例。
本仓库正按 `docs/REFACTOR_PLAN.md` 从「GUI 面板」重构为「agent-native 控制站」——改动代码前先读该计划的 §3（目标架构与铁律）。

## Build / Test / Run

```bash
swift build                        # debug 构建（所有 target）
swift test                        # HermesStationKit 单元测试（必须保持全绿）
./scripts/package-app.sh           # release 构建 + 打包 dist/HermesStation.app
pkill -f HermesStation && open dist/HermesStation.app   # 重启 GUI
```

无 Xcode 工程；Swift 6.2 / macOS 14+；链接系统 `libsqlite3`。

## Targets

| Target | 角色 |
|---|---|
| `HermesStationKit` (library) | 铁的层：快照装配、PID 对账、路径推导、config/.env 解析、SQLite 只读、子进程执行。**禁止 import SwiftUI/AppKit；所有新逻辑必须带测试。** |
| `HermesStation` (executable) | 菜单栏 GUI，Kit 的客户端之一 |
| `HermesStationKitTests` | swift-testing（`import Testing`）单测 + golden tests |

## 铁律（改代码前必读）

1. **单一权威**：Hermes 已经知道的信息（平台字段、provider 目录、健康检查逻辑）不允许在 Swift 里硬编码镜像——运行时问 `hermes` CLI / 状态文件，或交给驻站 agent。
2. **读写分离契约**：config.yaml/.env 只读解析集中在 `HermesConfigParser`（有 golden tests）；**写**一律走 `hermes config set`，永远不要手写 YAML 序列化。
3. **CLI 文本解析只许出现一处**：任何解析 `hermes` 人类可读输出的代码必须放在 Kit 并配 contract test（现存：`HermesDoctorReport`，待上游 `--json` 后删除）。
4. **对账逻辑是纯函数**：`GatewayReconciler` 决定权威 PID 与 runtime 是否可信；改它必须先加测试。
5. **Parity**：给 GUI 新增任何能力前，先回答"agent 通过哪个 tool/CLI 路径达成同样结果"；答不出就先补 Kit/CLI/MCP 面，再补 UI。
6. **高危动作**（kill、凭据写入、删除会话）必须走确认/审批路径，agent 只产出结构化提议。

## 数据契约（读取真相的优先级）

1. 文件契约：`gateway_state.json`、`cron/jobs.json`、`state.db`（只读）、`sessions/sessions.json`
2. `hermes` CLI 机器可读输出（缺 `--json` 的项见 docs/UPSTREAM.md，欢迎向上游提 PR）
3. CLI 人类文本 —— 仅限 Kit 内单点解析 + 测试
4. 散落的字形/措辞启发式 —— 禁止

## 持久化位置

| 数据 | 位置 |
|---|---|
| App 设置 | `~/Library/Application Support/HermesStation/settings.json` |
| Hermes 配置/密钥 | `{hermesHome}/config.yaml`、`{hermesHome}/.env`（hermesHome = `{projectRoot}/.hermes-home/profiles/{profile}`） |
| 会话库 | `{hermesHome}/state.db`（SQLite，只读访问） |
| 网关状态 | `{hermesHome}/gateway_state.json`、`gateway.pid` |
