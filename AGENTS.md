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

## Hermes 版本对齐（基准 v0.18.2，核实于 2026-07-15）

**一切以最新版 hermes-agent 官方仓库/文档为准，勿以本机旧版为据。** 已逐条核实本项目对 hermes 的假设：

- **CLI 命令**：`config set/check`、`cron create/edit/pause/resume/run/remove`、`sessions rename/delete --yes/export --session-id`、`tools list/enable/disable --platform`、`doctor --fix`、`profile use/alias`、`chat -q … -Q`、gateway `install/start/stop/restart` —— 均对齐 v0.18.2。
- **⚠️ skills 无脚本化启用/禁用**：hermes **没有** `skills enable/disable <name>`（v0.10/v0.16/v0.18 均无）。单个 skill 的启用/禁用只有交互式 `hermes skills config`。GUI 侧在 Terminal 打开它（`openSkillsConfig`）；`HermesCLIAdapter` 不再提供 `setSkill`。skill 启用状态来自 `.bundled_manifest`（`KnowledgeCatalog` 读取），不是 config 键。
- **文件/进程契约（v0.10→v0.18 稳定，代码向前兼容）**：`gateway_state.json`（Decodable 忽略多余字段）、`state.db` sessions 表列、`auth.json` credential_pool（`CredentialStore` 保留未知字段）、gateway 进程命令行 `hermes_cli.main --profile <p> gateway run`、launchd label `ai.hermes.gateway-<profile>` —— 均已对实际运行实例核实匹配。
- **待上游**：provider 目录（`HermesProviderDescriptor`，本项目 22 个 vs hermes 33+）的漂移对齐等 `hermes providers list --json`（上游 #23359），见 docs/UPSTREAM.md。
- **注意**：本项目 launcher 常指向较旧的 hermes（本机为 v0.10.0），核实命令行为时以最新版为准，不要用 launcher 版的 `--help` 下结论。
