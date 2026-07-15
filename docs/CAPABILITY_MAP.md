# 能力映射表（Parity 审计）

> 铁律 §5：GUI 新增任何能力前，必须先回答"agent 通过哪条路径达成同样结果"。
> 本表是审计工具：**GUI 列有、agent 列缺 = 孤儿能力，禁止长期存在。**
> 修改 GUI/CLI/MCP 能力时必须同步更新本表（PR 检查项）。

图例：✅ 已有 ｜ ⚡ 经驻站助手（Phase 3 起）｜ `hermes …` = 直接用 Hermes 自己的 CLI（agent 本来就能跑）

| 能力 | GUI | hermes-station CLI | MCP tool | 备注 |
|---|---|---|---|---|
| 查看对账后网关状态 | ✅ popover/状态页 | `status [--json]` | `station_status` | 单一来源：StationSnapshotService |
| 启动/停止/重启/安装服务 | ✅ | `control start\|stop\|restart\|install` | `station_control` | 均经 launcher 脚本 |
| 强杀网关进程 | ✅（确认弹窗） | `control kill --pid N` | ❌（刻意不暴露） | 高危：MCP 面不提供，引导人工执行 |
| 清理重复网关进程 | ✅ 自动/手动 | `status` 展示 + `control kill` | `station_status` 展示 | 自动清理是 GUI 设置项 |
| 读取配置项 | ✅ 各设置页 | `config get KEY` | `station_config{op:get}` | 读 config.yaml 契约 |
| 修改配置项 | ✅ 表单 | `config set KEY VALUE` | `station_config{op:set}` | 写路径统一走 `hermes config set` |
| 配置体检 | — | `config check` | `station_config{op:check}` | hermes 自带 |
| 健康诊断（doctor±fix） | ✅ | `diagnose [--fix]` | `station_diagnose` | 附端点透明度综合 |
| 会话列表 | ✅ | `sessions list [--json]` | `station_sessions{op:list}` | 读 state.db |
| 会话重命名/删除/导出 | ✅ | `sessions rename\|delete\|export` | `station_sessions` | 删除需 --yes / confirm=true |
| 打开会话 transcript/日志摘录 | ✅ | `sessions export` 后自行查看 | `station_sessions{op:export}` | agent 读导出文件即可 |
| 模型/provider 切换 | ✅ 模型页 | `config set model.provider` 等 | `station_config{op:set}` | Phase 3 起推荐经助手语义化操作 |
| fallback / auxiliary / smart routing | ✅ | `config set fallback_model.*` 等 | `station_config{op:set}` | 键名见 REFACTOR_PLAN §3.3 |
| 平台接入向导（16 平台） | ✅ 硬编码表单（Phase 3 删除） | ⚡ 助手生成 config set 序列 | ⚡ | Hermes 文档/CLI 为权威 |
| Cron 任务查看 | ✅ | 读 `cron/jobs.json`（文件契约） | ⚡ / `hermes cron list` | Phase 4 状态页保留只读列表 |
| Cron 启停/立跑 | ✅ | `hermes cron pause\|resume\|run` | ⚡ | hermes 自带能力，不再包一层 |
| Toolsets/Skills 开关 | ✅ | `hermes tools/skills enable\|disable` | ⚡ | Adapter 已统一解析 |
| 用量统计 | ✅ | `status --json`(24h) / `hermes insights` | `station_status` | 深度分析交给 hermes insights |
| Hermes 升级 | ✅ | `hermes update` | ⚡ | |
| 凭据池 base_url 同步 | ✅ | —（CredentialStore 仅 GUI 触发） | ❌（凭据不过 agent 面） | 铁律 §5：凭据 pass-by-reference |
| 打开配置/日志/目录 | ✅ | 路径都在 `status --json` | agent 直接读文件 | files as interface |

## 已知孤儿能力（待 Phase 3/4 消除）

- Research/Content「能力包」一键配置（GUI 专属）→ 变成 prompt 交给助手执行
- 平台接入向导表单（GUI 专属硬编码）→ 助手 + `hermes config set` 序列 + 人审批
- Kimi Coding Plan 专项修复按钮 → 助手诊断分支之一
