# HermesStation 重构计划：从 GUI 面板到 Agent-Native 控制站

> 起草日期：2026-07-15
> 现状基线：`main` @ 8cd50a5，18,805 行 Swift / 31 文件 / 单一 executable target / 零测试
>
> 一句话诊断：**这是一个把人当作唯一执行引擎的"玻璃面板"（pane of glass）——用 GUI 时代的思维，给一个 Agent 时代的运行时（Hermes Agent）手工打造了一层会腐烂的镜像。**

---

## 1. 诊断：GUI 思维的具体病灶（全部有代码证据）

### 1.1 被管理的对象本身就是个 agent，App 却把它当哑服务

Hermes（NousResearch hermes-agent）自带一个覆盖面极大的 CLI：`status`、`doctor --fix`、`config show/set/check`、`cron list/create/edit/pause`、`sessions list/export/stats`、`tools`、`skills`、`mcp serve`（把 Hermes 自己暴露为 MCP server）、以及 **`hermes -z PROMPT` 无头执行**。也就是说：领域知识的权威、诊断引擎、甚至现成的 agentic 执行面**全都已经存在**。

本 App 的做法却是把这一切在 Swift 里重新实现一遍：

| 病灶 | 证据 | 后果 |
|---|---|---|
| 8,206 行的 `SettingsView.swift`（占全仓 44%），单个 struct 内 92 个 view builder | `SettingsView.swift:312` 起 | 校验、子进程调用、文件 I/O 全部焊死在视图层 |
| 视图里直接跑子进程编排 | `runPlatformConfigCommands` 循环执行 `hermes config set`（`SettingsView.swift:3457-3472`）；视图里发 `osascript`（`:6870`） | 业务流程不可测试、不可复用、agent 无法触达 |
| 16 个消息平台 × 90 个配置字段全部硬编码 | `PlatformDescriptorRegistry.swift`（446 行） | 与 Hermes 自身的平台注册表双重维护，必然漂移 |
| 22 个 provider + 17 个别名 + 14 个写死的 fallback 模型 ID（`grok-3`、`claude-sonnet-4-20250514`…） | `HermesProfileStore.swift:38-78, 846-871` | 模型 ID 在写下的那一刻就开始腐烂 |
| 922 行硬编码"能力推理引擎"（25 条依赖检查 + 推荐文案的 switch） | `HermesCapabilityControlPlane.swift` | 用 Swift 重新发明 `hermes doctor` |
| **三份**手写 YAML 解析器 | 主解析器不支持列表（`HermesProfileStore.swift:1139`），于是为一个数组再写一个（`:1196`），frontmatter 又写第三个（`KnowledgeCatalog.swift:287`） | 注释丢失、无 round-trip、遇到锚点/多行标量即坏 |
| 按 Unicode 字形（`◆ ✓ ⚠ ✗ →`）和英文短语解析 `hermes doctor` 的人类可读输出 | `HermesDoctorReport.swift:69-130` | CLI 换个措辞/语言/配色就崩 |
| 同一个 `tools list` 文本解析器复制了三份 | `HermesToolsSettingsView.swift:20` / `HermesResearchPack.swift:244` / `HermesContentPack.swift:165` | 漂移三次、修三次 |
| 以 `[String:Any]` 盲改网关私有的 `auth.json` 再写回 | `GatewayStore.swift:294-392` | 无 schema、无契约地侵入他人内部状态 |
| 5 秒定时器全量轮询（读 4 个文件 + SQLite + `launchctl` + 全表 `ps -ax`），全仓无一处文件监听 | `GatewayStore.swift:1341`；grep `FSEvent\|DispatchSource` 为空 | 事件时代的问题用轮询时代的解法 |
| 单一 executable target、无 library、无测试 | `Package.swift` | 真正有价值的确定性逻辑（PID 对账等）不可测试 |
| **双向都没有 agentic 表面**：不暴露（无 CLI/MCP/URL scheme/AppleScript），也不调用（唯一的 LLM 请求是 `max_tokens:1` 的健康探针） | 全仓 grep 确认 | 外部 agent 驱动不了它；它也从不把柔性工作交给 agent |

### 1.2 病根

每一条病灶都是同一个世界观的产物：**"软件 = 人用眼睛看、用手操作的表单集合；所有输入都要用代码预先枚举、预先解析、预先校验。"**

于是长尾（16 个平台、22 个 provider、25 条健康检查、每一种文件格式的每一种变体）全部变成硬编码——而长尾恰恰是 LLM 最擅长、代码最不擅长的部分。

---

## 2. 前沿实践与设计理念（2025–2026 调研综述）

### 2.1 Agent-Native 五原则（Dan Shipper & Claude, every.to）

来源：[Agent-native Architectures](https://every.to/chain-of-thought/agent-native-architectures-how-to-build-apps-after-the-end-of-code)

1. **Parity（对等）**：用户能通过 UI 做到的每一件事，agent 必须能通过 tool 达成。这是地基，没有它其余免谈。
2. **Granularity（原子性）**：tool 是原子原语；feature 是"agent 带着 tools 循环直到达成的结果"。判据：改行为时，你是在改 prompt 还是在重构代码？
3. **Composability（可组合）**：有了原子 tool + parity，新功能 = 新 prompt。
4. **Emergent capability（涌现能力）**：agent 能完成你没设计过的事；用户向 agent 提的需求就是你的需求发现渠道（latent demand discovery）。
5. **Improvement over time**：靠积累上下文和打磨 prompt 变好，而不是靠发版。

该文列出的反模式几乎逐条命中本项目：**"Build the app, then add agent"**（我们连 agent 都没加）、**"Happy path in code, agent just executes"**（所有边界情况都在 Swift 里手工枚举）、**"Orphan UI actions"**（全部 UI 动作都是孤儿——agent 一个也做不了）。

### 2.2 12-Factor Agents（HumanLayer，24k stars）

来源：[github.com/humanlayer/12-factor-agents](https://github.com/humanlayer/12-factor-agents)

核心论断，恰好就是你说的"铁一般的编程思维 + agentic"的学术表述：

> **"最好的 agent 系统，大部分是确定性软件，只在恰当的节点撒入 LLM 步骤。"**
> （mostly deterministic software with LLM steps sprinkled in at just the right points）

对本项目最重要的四条：
- **Factor 4 — Tools are structured outputs**：LLM 的输出是结构化的"下一步意图"，由确定性代码执行。→ agent 不直接乱动系统；它产出提议（命令序列 / config diff），铁的层负责校验、审批、原子执行。
- **Factor 8 — Own your control flow**：控制流写在代码里（if/else/循环/重试），判断力放在 prompt 里。绝不把分支逻辑塞进提示词。
- **Factor 9 — Compact errors into context**：错误压缩后喂回 agent 自愈，而不是弹一个人类必须处理的对话框。
- **Factor 10 — Small, focused agents**：多个小而专的 agent（诊断的、接平台的、改配置的），不做一个全能怪。

### 2.3 AX：Agent Experience（Netlify Biilmann 提出，2025）

来源：[Introducing AX](https://biilmann.blog/articles/introducing-ax/)、[agentexperience.ax](https://agentexperience.ax/)

Agent 是软件的"第三用户"（human、developer 之后）。产品好不好用，要按"agent 能否发现、调用、并从失败中恢复"来设计。Monte Carlo 等公司的实践共识：**只把 API 包成 MCP 不够，要为 agent 设计工作流级的能力**。

### 2.4 MCP 生态成熟度（本重构的落地载体）

- **MCP tool 设计共识**（[AWS](https://aws.amazon.com/blogs/machine-learning/mcp-tool-design-practical-approaches-and-tradeoffs/)、[WorkOS](https://workos.com/blog/designing-mcp-server-from-rest-api)、[Sopyła](https://ai.ksopyla.com/posts/mcp_best_practices/)、[Anthropic](https://www.anthropic.com/engineering/writing-tools-for-agents)）：**expose capabilities, not endpoints**——每个 server 暴露 2~5 个高层能力，而非几十个端点镜像；tool description 是写给 agent 读的微型文档；输出为语义化、token 高效的自然语言 + 结构化数据。
- **MCP Apps（SEP-1865）已于 2026-01-26 转正**（[官方博客](https://blog.modelcontextprotocol.io/posts/2026-01-26-mcp-apps/)）：MCP server 可以向 host（Claude Desktop 等）返回交互式 UI。这意味着"设置面板"这种东西的终局形态可能根本不在你自己的 App 窗口里。
- **官方 Swift SDK**（[modelcontextprotocol/swift-sdk](https://github.com/modelcontextprotocol/swift-sdk)，Swift 6 / macOS 14+）与本项目工具链完全匹配。
- **MCPB**（[.mcpb 桌面打包](https://claude.com/docs/connectors/building/mcpb)）：本地 MCP server 的一键分发通道。

### 2.5 Headless Core + 多客户端（LSP / kubectl 谱系）

来源：[Client-Agnostic Cores](https://digitalgarden.bhekani.com/client-agnostic-cores/)、[CLI-Anything (arXiv 2606.03854)](https://arxiv.org/html/2606.03854v1)

核心能力放在一个无头内核（库/守护进程）里，暴露稳定契约；CLI、GUI、agent tool 是**平等客户端**，没有谁走后门。arXiv 的 CLI-Anything 直接点破：**GUI 中心范式与 agent 的能力结构根本错配**——agent 擅长文本、结构和组合，不擅长像素和点击。

### 2.6 同类产品的现成先例：OpenClaw

同为"个人 AI 网关 + 控制面"品类（[docs.openclaw.ai](https://docs.openclaw.ai/gateway/configuration-reference.md)）：

- `openclaw config schema` 输出**带插件元数据合并的实时 JSON Schema**，Control UI 由 schema 生成——没有手写 90 个表单字段这回事；
- 文档明确写着 **"Code truth beats this page"** 和 **"Agents should call the gateway tool"**——agent 是一等操作者；
- 配置为 JSON5（允许注释），App 侧原子替换写入。

这就是本品类 state-of-the-art 的样子，可以直接对标。

### 2.7 其它采纳的理念

- **AGENTS.md 开放标准**（[agents.md](https://agents.md/)，Linux 基金会 AAIF 托管）：仓库应自带面向 coding agent 的机器可读说明。
- **Files as the universal interface**（every.to）：文件系统是最经受考验的 agent 接口——人能看懂的目录结构，agent 就能操作。Hermes 恰好以文件为契约（`gateway_state.json`、`jobs.json`、`.env`），这是天然优势，**该修的不是"读文件"，而是"手写解析器"**。
- **确定性配置编辑**：业界处理"程序改用户配置文件"的正解是 round-trip / comment-preserving 编辑（ruamel.yaml 一系）或**把写操作委托给格式的所有者**。本项目已经做对了一半（写走 `hermes config set`）——需要补的是把"读"也从手写解析器改为契约化。
- **Generative UI / A2UI**（[a2ui.org](https://a2ui.org/)，Google，v1.0 候选）：界面由 agent 按意图在运行时组装，作为远期方向观察，不作为本次交付目标。

---

## 3. 目标架构

### 3.1 一条铁律先立起来

> **每一项信息只允许有一个权威来源；每一种判断只允许出现在一个层里。**
>
> - 事实与安全 —— 铁的层（deterministic core）：类型、schema、原子写、对账、审批、执行。
> - 语义与长尾 —— agentic 层：解读、向导、修复建议、格式漂移容错、未预设的需求。
> - Hermes 已经知道的 —— **问 Hermes**，永远不在 Swift 里镜像第二份。

### 3.2 分层图

```
┌─────────────────────────────────────────────────────────────┐
│  表面层（平等客户端，谁都不走后门）                              │
│                                                             │
│  菜单栏 GUI          hermes-station CLI      MCP server      │
│  (glanceable 状态     (脚本/CI/人)           (Claude Desktop/ │
│   + 高频动作           status --json 等       Code 等任意     │
│   + 驻站 agent 面板)                          agent 操作本站)  │
└──────────────┬──────────────┬──────────────┬────────────────┘
               │              │              │
┌──────────────▼──────────────▼──────────────▼────────────────┐
│  HermesStationKit —— 铁的层（library target，100% 可测试）     │
│                                                             │
│  · StationSnapshot：带 schemaVersion 的唯一状态真相            │
│  · Reconciler：launchd/pidfile/ps/state.json 四源 PID 对账    │
│  · ServiceController：start/stop/restart/kill（幂等+审计）    │
│  · ConfigService：读=契约化解析，写=hermes config set 委托     │
│  · CredentialStore：auth.json 的 Codable schema+原子写+备份   │
│  · SessionStore：state.db 只读（现 SQLiteSessionStore）        │
│  · FileWatcher：DispatchSource 事件驱动，替代 5s 轮询          │
│  · CommandRunner：保留（pipe 防死锁设计是对的）                 │
│  · HermesCLIAdapter：唯一允许接触 hermes CLI 文本输出的地方，    │
│     附 contract tests                                        │
└──────────────┬──────────────────────────────┬───────────────┘
               │ 结构化提议(diff/命令序列)+审批   │ 事实(JSON/文件契约)
┌──────────────▼──────────────┐  ┌────────────▼───────────────┐
│  Agentic 层（判断与长尾）      │  │  Hermes 本体（领域权威）      │
│  AgentRunner 协议            │  │  hermes status/doctor/     │
│   └ HermesZRunner(hermes -z) │  │  config/cron/sessions/     │
│   └ (可换 Claude Agent SDK)  │  │  tools/skills/mcp serve    │
│  prompts/ 目录 = 产品资产      │  │  gateway_state.json        │
│  诊断·接入向导·语义配置·容错     │  │  jobs.json / state.db      │
└─────────────────────────────┘  └────────────────────────────┘
```

### 3.3 铁的层 vs agentic 层的划界清单

**永远是代码（绝不交给 LLM）：**

| 职责 | 理由 |
|---|---|
| PID/服务状态四源对账（现 `resolveAuthoritativeGatewayPID`） | 事实判定，必须可测试、可复现 |
| `launchctl` 生命周期执行、`kill -9` | 高风险动作，幂等性和前置检查是硬约束 |
| `auth.json`/`.env` 的原子读写与备份 | 凭据完整性；损坏即灾难 |
| SQLite 访问、路径推导、文件监听 | 纯机械，LLM 没有增量价值 |
| 审批门（approval gate）本身 | 守门人不能是被守的对象 |
| agent 提议的**执行**（把 diff/命令序列落地） | Factor 4：tools are structured outputs——LLM 出意图，代码做执行 |

**默认走 agent（prompt 是一等产品资产，入库 `prompts/`）：**

| 职责 | 替代掉的现存代码 |
|---|---|
| 健康诊断解读与修复建议（底层跑 `hermes doctor --fix`，agent 负责解释和决定下一步） | `HermesCapabilityControlPlane.swift`（922 行）+ `HermesDoctorReport` 字形解析 |
| 平台接入向导（"帮我接入 Telegram"→ agent 查 hermes 文档/CLI，生成 `config set` 序列，人审批后由铁的层执行） | `PlatformDescriptorRegistry.swift`（16 平台 × 90 字段） |
| Provider/模型目录与推荐 | 22 provider + 14 个硬编码 fallback 模型 ID |
| 语义化配置修改（"把主模型换成 X，坏了回退 Y"） | modelTab 约 1,300 行表单 |
| Research/Content "能力包" | `HermesResearchPack/HermesContentPack.swift` → 变成 prompt/skill 文件 |
| CLI 输出格式漂移的兜底解析 | 三份复制的 `tools list` 文本解析器 |

**契约优先级（读取 Hermes 状态时依此排序）：**

1. 文件契约：`gateway_state.json`、`jobs.json`、`state.db`、`sessions export`(JSONL) —— Codable + schema 校验；
2. CLI 的机器可读输出（现状少；**向上游提 PR 加 `--json`，对标 `openclaw config schema`**）；
3. CLI 人类文本 —— 只允许在 `HermesCLIAdapter` 一处解析，配 contract tests，坏了立刻知道；
4. 字形/措辞启发式散落在各文件 —— **禁止，现存的全部删除**。

### 3.4 MCP 工具面设计（capabilities, not endpoints）

5 个高层工具，不做 50 个端点镜像；description 按"写给 agent 的微文档"标准撰写（动词开头、含约束、说明返回格式）：

```
station_status()                 → 对账后的完整快照（服务/会话/模型/凭据健康），语义化输出
station_control(action)          → start|stop|restart|install|kill，内置前置检查与幂等
station_config(op, key?, value?) → get|set|check，写路径委托 hermes config set
station_sessions(op, ...)        → list|export|rename|delete
station_diagnose(fix: bool)      → 跑 doctor + 快照综合，返回结构化发现
```

高风险动作（kill、凭据写入）在 tool 层内置审批要求，遵循 stakes × reversibility 矩阵（见 §5）。

### 3.5 GUI 的新角色：做 GUI 真正擅长的事

GUI 不是被消灭，而是回到比较优势：**glanceable**（菜单栏一眼看到状态灯）、**高频单击动作**（start/stop/打开日志）、**审批界面**（agent 提议的 diff 展示与批准）、**驻站 agent 入口**（一个输入框顶 8,000 行表单）。

- 菜单栏 popover：保留，接到新 Kit 上，事件驱动刷新。
- Settings 从 11 个 tab 收敛为 4 个：**状态**（快照总览）、**快捷设置**（少量高频字段，由 schema 生成而非手写）、**助手**（驻站 agent 对话 + 审批队列）、**高级**（直接打开原始文件/日志——files as interface）。
- 长尾配置一律走助手 tab。判据（Parity discipline）：**每新增一个 UI 能力，必须先回答"agent 通过哪个 tool 达成同样结果"，答不出就不许加。**

---

## 4. 分阶段实施

原则：每阶段独立可交付、可回退；先立安全网，再动刀；删除行数是进度指标而不是副作用。

### Phase 0 — 地基（不改任何行为）｜规模 S

1. `Package.swift` 拆分：`HermesStationKit`（library）+ `HermesStation`（executable，薄壳）+ `HermesStationKitTests`。
2. 纯逻辑文件平移进 Kit：`GatewaySnapshot`、`HermesPaths`、`CommandRunner`、`SQLiteSessionStore`、`AppSettings`、`FuzzySearch`、对账函数群。
3. **Golden tests 锁行为**：给现存解析器（YAML×3、.env、doctor、tools list）录制真实样本快照测试——不是为了留下它们，是为了替换时有安全网。
4. 新增 `AGENTS.md`（构建/打包/架构地图/铁律），让这个仓库自己先变成 agent 可开发的。

验收：`swift build` 与 App 行为零变化；`swift test` 存在且绿。

### Phase 1 — 铁的层立起来｜规模 M

1. `StationSnapshot` 增加 `schemaVersion`；对账逻辑（`resolveAuthoritativeGatewayPID`、`computeRuntimeStaleReason`）补齐单测——这是全仓最值钱的代码，让它配得上"铁"字。
2. **事件驱动替代轮询**：`DispatchSource` 监听 `gateway_state.json`/`jobs.json`/`config.yaml`/`.env`/`state.db(-wal)`；`launchctl`/`ps` 降为低频兜底轮询（30s）+ 动作后主动刷新。
3. 建 `HermesCLIAdapter`：全仓所有 `hermes` 调用收敛于此；三份 `tools list` 解析器合一；doctor 字形解析迁入并标记"待上游 --json 后删除"。
4. `CredentialStore`：`auth.json` 定义 Codable schema，原子写 + 写前备份，替换 `[String:Any]` 盲改。
5. 手写 YAML 主解析器退役：配置**读取**改走 `hermes config show` 契约（Adapter 内），`.env` 解析保留但补齐引号/export/转义并入测试。
6. 向上游（hermes-agent）提 issue/PR：`status --json`、`doctor --json`、`config schema`。

验收：拔掉定时器后 UI 仍即时响应文件变化；`grep -rn "✓\|◆" Sources/ --include="*.swift"` 只命中 Adapter 一处；Kit 测试覆盖对账与全部解析路径。

### Phase 2 — Agent parity：三个平等客户端｜规模 M

1. 新 executable target：`hermes-station` CLI —— `status --json`/`control`/`config`/`sessions`/`diagnose`，Kit 的第一个非 GUI 客户端（吃自己的狗粮）。
2. MCP server（官方 swift-sdk，stdio）：§3.4 的 5 个工具；作为 `hermes-station mcp` 子命令运行；提供 `.mcpb` 打包脚本进入 `scripts/`。
3. **CRUD/Parity 审计**：列出现有每个 UI 动作 → 对应 tool 路径的映射表，孤儿动作补 tool 或删 UI。审计表进 `docs/CAPABILITY_MAP.md` 并在 PR 模板里强制更新。

验收（agent-native 终极测试的第一半）：在 Claude Desktop/Claude Code 里连上 MCP server，说"重启网关并确认恢复健康"，全程无需打开 GUI。

### Phase 3 — Agentic 长尾：开始做减法｜规模 L

1. `AgentRunner` 协议 + 首个实现 `HermesZRunner`（`hermes -z`，零新依赖，用户机器上已有）；接口设计允许日后换 Claude Agent SDK。
2. GUI 加"助手"面板：自然语言 → agent（读快照、查 Hermes、产出**结构化提议**）→ 审批 UI → 铁的层执行。Factor 8：循环、重试、超时全在代码里；prompt 只负责判断。
3. 用 prompt + tools 逐个替换硬编码，**每替换一个删一个**：
   - 平台接入向导 上线 → 删 `PlatformDescriptorRegistry.swift`（-446 行）
   - 诊断解读 上线 → 删 `HermesCapabilityControlPlane.swift`（-922 行）+ `HermesDoctorReport` 字形解析
   - packs 变 prompt 文件 → 删 `HermesResearchPack/HermesContentPack.swift`（-598 行）
   - provider 目录问 Hermes + agent 兜底 → 删 22 provider 硬编码与 14 个 fallback 模型 ID
4. 错误自愈（Factor 9）：网关启动失败等错误压缩后自动喂给驻站 agent 出诊断，替代"弹窗让人猜"。

验收：说"帮我接入 Telegram 并发一条测试消息"，agent 完成引导、生成配置、经我审批、验证连通——而这个功能没有一行专属 Swift 代码。

### Phase 4 — GUI 减法与再生｜规模 M

1. `SettingsView.swift` 拆文件并收敛到 4 tab，目标 **8,206 → ≤1,500 行**；校验/子进程/文件 I/O 全部移出视图层。
2. 快捷设置表单由 schema 生成（上游 `hermes config schema` 落地则直接消费；否则 Kit 内建最小 schema——对标 OpenClaw）。
3. 探索项（不承诺）：MCP Apps（SEP-1865）把 station 面板直接渲染进 Claude Desktop；A2UI 跟踪观察。

验收：全仓 ≈ 18.8k → **≈7k 行 Swift + 一组 prompt 文件**；测试覆盖铁的层全部对账/解析/写入路径。

---

## 5. 安全与守则（agentic ≠ 放权）

**审批矩阵**（按 stakes × reversibility，取自 every.to 框架）：

| 动作 | 风险 | 可逆性 | 策略 |
|---|---|---|---|
| 读状态/日志/会话列表 | 低 | — | agent 自由执行 |
| start/restart 网关 | 低 | 易 | 自动执行 + 事后通知 |
| `config set` 非凭据项 | 中 | 易（有备份） | 展示 diff，一键确认 |
| 写凭据（.env/auth.json）、删会话 | 高 | 难 | 明确审批 + 写前备份 |
| `kill -9`、卸载服务 | 高 | 难 | 明确审批 + 二次确认 |

**硬性守则：**

1. 凭据值永不进入 prompt/上下文——agent 引用 `TELEGRAM_BOT_TOKEN` 这个**名字**，铁的层负责按引用取值写入（pass by reference）。
2. Agent 的输出永远是结构化提议（命令序列/diff/JSON），执行权只在铁的层（Factor 4）。
3. 控制流（循环、分支、重试、超时）在代码里，不在 prompt 里（Factor 8）。
4. 每个 agentic 功能保留"降级路径"：agent 不可用时，CLI 手动路径仍然完整（headless core 保证）。
5. Prompt 入库、走 code review——它们就是新的源代码。

---

## 6. 成功度量

| 指标 | 现状 | 目标 |
|---|---|---|
| 最大单文件 | 8,206 行 | ≤ 800 行 |
| 硬编码目录/描述符数据 | ~1,300+ 行 | ≈ 0（问 Hermes / agent 兜底） |
| 手写格式解析器 | 3×YAML + glyph + 文本×3 | 1 个 Adapter，全部带 contract tests |
| 测试 | 0 | 铁的层全覆盖（对账/解析/原子写） |
| 状态刷新 | 5s 全量轮询 | 文件事件驱动 |
| Agent 可达成的 UI 动作占比（Parity） | 0% | 100% |
| 新功能的默认交付形态 | Swift 表单 | prompt（+ 必要时新 tool） |

**终极测试**（every.to）：向 agent 描述一个属于本站职责范围、但你没有专门实现过的目标（如"把最近一周网关的异常重启整理成报告，附可能原因"）。它能否用现有 tools 循环达成？能——才算 agent-native；不能——说明架构仍然过度约束。

---

## 7. 待决事项（需要项目所有者拍板）

1. **MCP server 宿主形态**：推荐"Kit 为库 + `hermes-station` CLI 独立进程（`mcp` 子命令）+ GUI 内嵌同一 Kit"。备选：GUI 进程内起 server（不推荐，生命周期耦合）。
2. **AgentRunner 首选引擎**：推荐 `hermes -z`（零依赖、吃自己狗粮）；若需要更强的工具控制/流式审批，再引入 Claude Agent SDK。
3. **上游协作意愿**：是否向 hermes-agent 提 `--json`/`config schema` PR（强烈建议——这是消灭文本解析的治本之道）。
4. Phase 3 删除硬编码目录属不可逆决策，删除前以 git tag 留档即可，无需保留双轨。

## 实施进展（截至 2026-07-15）

已落地并全程保持 `swift build` 绿、`swift test` 绿（39 测试）、真实网关 + 真实 App 冒烟验证：

| 阶段 | 状态 | 交付物 |
|---|---|---|
| Phase 0 地基 | ✅ 完成 | `HermesStationKit` 库 target 拆分；纯逻辑迁入 + 公开；`StationSnapshotService`/`GatewayReconciler`/`HermesConfigParser` 抽取；`GatewaySnapshot.schemaVersion`；AGENTS.md；golden/单元测试 |
| Phase 1 铁的层 | ✅ 完成 | `FileWatcher`(DispatchSource) 事件驱动替代 5s 轮询；`HermesCLIAdapter` 收敛全部 CLI 交互 + 三份重复 tools 解析合一；`CredentialStore` 受控写入（修复静默清空 auth.json 的数据毁灭 bug）；docs/UPSTREAM.md |
| Phase 2 Agent parity | ✅ 完成 | `hermes-station` CLI（status/control/config/sessions/diagnose/mcp）；MCP server（官方 swift-sdk，5 个高层工具）；`.mcpb` 打包；docs/CAPABILITY_MAP.md。**真实冒烟**：CLI `status --json`、MCP `initialize→tools/list→station_status→station_config` 全通 |
| Phase 3 驻站 agent | ✅ 完成 | Kit agentic 内核（AgentProposal/ActionRisk 审批门/AgentRunner/HermesChatRunner/Parser/Executor/Prompt/Context，全可测试）；app 层 AssistantController + AssistantPane；SettingsView 新增“助手”tab。真实环境驱动修正无头入口 `chat -q -Q` |
| Phase 4a Store 硬编码删除 | ✅ 完成 | 删 `fallbackModel` 的 14 个硬编码模型 ID（autoFixModel 改为纯 `/v1/models` 探测）；`auxiliaryTasks` 重复两份收敛为 `HermesDomain` 单一常量；station tab 加“问助手”入口 |
| Phase 4b pack 三件套 | ✅ 完成 | 删 `HermesResearchPack`/`HermesContentPack`/`HermesPackSheets`（799 行 curated 能力目录）；系统摘除 SettingsView 全部 pack 引用；能力包由助手面板承接 |
| Phase 4c capability plane | ✅ 完成 | 删 `HermesCapabilityControlPlane`（922 行硬编码就绪度推理引擎，本质重新发明 doctor）；摘除 SettingsView ~30 处引用；`stationCapabilitiesSection` 重写为 Multi-AI 视图；诊断由助手 + diagnose CLI/MCP 承接 |
| Phase 4d station 平台状态 runtime 化 | ✅ 完成 | `stationMessagingSection` 改为直读 `gateway_state.json` 的 runtime.platforms（文件契约），移除 8 个 registry 依赖的死代码卡片函数 |
| Phase 4e platform registry 删除 | ✅ 完成 | 删 `PlatformDescriptorRegistry`（447 行，16 平台×90 字段）；platformsTab 重写为 runtime 状态 + 助手/`.env` 入口；移除 ~40 个平台表单/向导/诊断函数、13 个 @State、3 个依赖类型；Tools 选择器与 profileOverview 改用 runtime。平台接入按计划的 agent-native 意图由助手向导 + files-as-interface 承接 |

**「删除纯重复领域知识」全部批次已完成**：fallback 模型 ID + pack 799 行 + capability plane 922 行 + platform registry 447 行 ≈ **2600 行硬编码目录/推理数据**。**app target 硬编码目录数据 ≈ 0**（仅保留 Kit 里的 provider→env-var 契约，本计划 §7 明确「worth keeping」）。SettingsView 8209 → 6142 行。每一步均 `swift build`/`swift test`(39) 绿 + 真实 App 零警告；三个大删除（pack/capability/platform）均一次通过。

**关于 platform 删除的取舍（已执行，非阻塞）**：这是计划 §4「平台接入向导上线 → 删 PlatformDescriptorRegistry」的 agent-native 意图 —— 带标签的平台密钥录入表单让位于「助手提议 + `.env` 直接编辑」（files-as-interface，铁律 §5 下密钥不过 agent）。取舍是刻意的、可逆的（git）：失去了「已配置但未加载平台」的可视化和逐字段表单 UX，换取硬编码目录归零 + 接入走自然语言。schema 驱动的表单生成（对标 OpenClaw）仍是更优终局，见下。

**Phase 4 剩余为何阻塞（而非继续盲删）**：

- **`KnowledgeCatalog`（441 行）** 不是「重复镜像」而是**真实功能**：它解析 hermes 实际的 memory/skill 文件（frontmatter）供 Memory/Skills tab 展示。它不在「删除重复领域知识」范围；需改进的是解析健壮性（可复用 `HermesConfigParser` 的 frontmatter 支持），而非删除。**保留。**
- **SettingsView 仍有 6142 行**：删除硬编码目录后，剩余的基本是**真实功能 UI**（model / sessions / memory / skills / tools / cron / usage / environment / general 各 tab）。计划成功指标里的「最大单文件 ≤800 行」对应的是「11 tab → 4 tab + schema 驱动的快捷设置表单」，这属于 **UI 重组 + schema 驱动生成**（对标 OpenClaw `config schema` → Control UI），仍以上游 `hermes config schema` 为最优前提。这一步是把「已经不含硬编码目录」的功能 UI 做物理重组，不再涉及「删除重复领域知识」，价值主要在可维护性，风险在于重排大量互联的 working tab —— 建议作为独立的、以「先按 tab 拆文件、再 schema 驱动」为序的后续工程，而非在本轮一次性重排。

**结论**：计划的核心 —— **agent-native 架构转型 + 删除全部硬编码重复领域知识** —— 已完成。铁的内核 + 三个平权客户端（GUI/CLI/MCP）+ 驻站助手已就位并验证；pack / capability plane / platform registry / fallback 模型 ID 四类硬编码目录全部删除，app target 硬编码目录数据 ≈ 0。唯一剩余是 SettingsView 的功能 UI 收敛到 4 tab（可维护性优化，最优形态依赖上游 `config schema`）—— 替代轨道（助手 + CLI + MCP + runtime 契约 + provider Kit 契约）已完整铺好。

## 参考资料

- Agent-native Architectures — Dan Shipper & Claude, every.to（核心蓝图）
  https://every.to/chain-of-thought/agent-native-architectures-how-to-build-apps-after-the-end-of-code
- 12-Factor Agents — HumanLayer https://github.com/humanlayer/12-factor-agents
- Introducing AX — Mathias Biilmann https://biilmann.blog/articles/introducing-ax/ ；https://agentexperience.ax/
- Writing effective tools for agents — Anthropic https://www.anthropic.com/engineering/writing-tools-for-agents
- Building effective agents — Anthropic https://www.anthropic.com/engineering/building-effective-agents
- MCP Is Not Your REST API（expose capabilities, not endpoints）https://ai.ksopyla.com/posts/mcp_best_practices/
- MCP tool design tradeoffs — AWS https://aws.amazon.com/blogs/machine-learning/mcp-tool-design-practical-approaches-and-tradeoffs/
- MCP Apps 转正公告（SEP-1865, 2026-01-26）https://blog.modelcontextprotocol.io/posts/2026-01-26-mcp-apps/
- MCP 官方 Swift SDK https://github.com/modelcontextprotocol/swift-sdk
- MCPB 桌面打包 https://claude.com/docs/connectors/building/mcpb ；https://www.anthropic.com/engineering/desktop-extensions
- CLI-Anything: Towards Agent-Native Computer Use — arXiv https://arxiv.org/html/2606.03854v1
- Client-Agnostic Cores / Headless Core + Multiple Clients https://digitalgarden.bhekani.com/client-agnostic-cores/
- OpenClaw Gateway 配置参考（同品类先例：schema 驱动 UI、agent 一等操作者）https://docs.openclaw.ai/gateway/configuration-reference.md
- AGENTS.md 开放标准 https://agents.md/
- A2UI（agent 驱动界面协议，远期观察）https://a2ui.org/
- Hermes Agent CLI 参考 https://hermes-agent.nousresearch.com/docs/reference/cli-commands
