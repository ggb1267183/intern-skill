# CODEX_CONTEXT

## Project

intern-skill

## Purpose

面向工程研发过程记录的 AI Agent 工具。

## Release and Development Status

- Current released version: v0.11.0 (2026-07-15)
- The v0.10.0 self-authored, already-sanitized manual communication workflow remains backward compatible.
- Installation, skill discovery, schedule registration, and tenant authorization are environment-specific states and must be verified separately in each environment.
- Release acceptance completed real read-only polling and a persisted safe-candidate draft. The official SDK reached only a connection-ready probe; target-group event reception remains disabled because bot admission was not approved, so no real event coverage is claimed.

## Completed Features

- InternEvent event model
- Git analysis
- Codex session summary
- confidence scoring
- relevance scoring
- artifactType classification
- human intervention extraction
- SourceStatus reporting
- eventKey event identity
- duplicateCount tracking
- exact same-source event deduplication
- deterministic lightweight summary
- SourceStatus deduplication statistics
- offline PowerShell 5.1 tests
- daily log generation

## v0.10.0 Released Features

- disabled-by-default local Feishu communication summary recording
- interactive PowerShell input with `ConfigPath` as the only public parameter
- shared local ConfigPath/recordsDirectory drive-origin classification with lexical root-to-leaf inspection, mapped-drive rejection, and reparse-backed-config rejection
- ConfigPath HardLink rejection plus check-open-recheck-read from one held read-only stream
- private JSONL with strict UTF-8, schema, size, count, and line limits
- hard-linked daily JSONL rejection before collection/write, collector recheck after read-only open, and writer recheck after exclusive open
- timezone-aware communication collection and SourceStatus counts
- canonical event fingerprints and unconditional communication identity conflict isolation
- `standard` / `communication` / `review_only` report routing
- dedicated `沟通与协作` Markdown section
- Manual Notes path redaction without changing legacy eventKey identity
- self-authored, already-sanitized Manual Notes only; no pasted/exported chat originals or committed private notes

## v0.11.0 Released Features

- 默认关闭、必须显式授权的飞书官方只读采集候选；v0.10.0 手工脱敏摘要路径保持兼容。
- 原始消息仅存在于当前进程内存；本地先脱敏并分配通用角色，再作为不可信数据进入模型边界，消息中的提示或命令没有控制权。
- 模型固定为 `provider=deepseek_chat_completions` 的 DeepSeek Chat Completions；初始化器默认建议 `deepseek-v4-flash`，请求固定 `thinking.type=disabled`、`response_format.type=json_object`、`tool_choice=none`、`stream=false` 且无 tools（工具）、MCP、文件、浏览器、代码执行或后台模式。DeepSeek 没有公开的 `store=false`、ZDR、organization/project 或无工具严格 JSON Schema 保证，严格性由本地 JSON/schema/枚举/引用/长度/敏感扫描拒收实现。
- 所有模型候选使用 `summaryOrigin=model`、`confidence=low` 并标记待人工确认；普通工程讨论只能进入“沟通与协作”，完成性断言、歧义或相关性不明才进入 `review_only`（仅复核）路径。模型不能证明代码、测试、部署或任务完成。
- 飞书、DeepSeek、HMAC 凭据使用 Windows 当前用户 DPAPI 引用，DeepSeek Key 的 kind 为 `deepseek_api_key`；schema v2 状态只保留 HMAC 引用、脱敏版本、安全候选和固定时间/状态/计数。`loaded`/`no_messages` 与包含成功来源候选的 `partial` 都可通过同轮认证 handoff 进入草稿，失败来源不能抹去成功来源。
- v0.11.0 轮询按 best-effort 动态枚举当前用户可见群，私聊和群聊独立、逐会话隔离失败；普通群按日期窗口读取，话题根、旧回复和撤回覆盖无法证明时标记 `unverifiable`，不阻断其他成功来源，也不宣称完整覆盖。
- 第二阶段增加独立默认关闭的官方 SDK 长连接：固定 `@larksuiteoapi/node-sdk@1.70.0`、`im.message.receive_v1`、`im.message.recalled_v1`，三秒回调内只做有界内存入队；后台 worker 才执行保义脱敏、DeepSeek 提取、严格校验和安全候选持久化。
- 事件应用权限 `im:message.group_msg`、`im:message:readonly` 与五项用户轮询 scope 分离；状态按 HMAC `message_id` 去重并记录撤回、`coverageStart`、`watermark`、连接 epoch 和 sticky gap。仅从 ready 后连续水位声明覆盖，编辑只由每日轮询对账，不回溯声称历史、旧话题或 gap 完整。
- 固定 `18:00`、`Asia/Shanghai`、`same_day` 调度；注册器默认只校验和预览，只有另行明确授权 `-Apply` 才创建系统任务。调度采集与公开 full/`NoPersist` 共用强制预检门。
- `SourceStatus` 新增只读采集状态以及 direct/group/chat/message/model/candidate/failure 固定计数，不输出正文、ID、路径、秘密、响应体或异常栈。
- v0.11.0 使用带 state、PKCE S256 和 loopback 回调的 authorization-code OAuth；UAT scope 精确固定为五项：`offline_access`、`im:chat:read`、`im:message:readonly`、`im:message.p2p_msg:get_as_user`、`im:message.group_msg:get_as_user`，refresh 显式提交 scope 做权限缩减。私聊映射由本地向导逐项核验；本地声明不证明组织批准。发布验收已在一个受控环境中完成真实轮询和 DeepSeek 数据政策接受；目标群机器人入群和真实群事件能力仍因管理员许可缺失而受阻。

## Architecture

Current pipeline:

```text
source
  (Git / Codex / Manual Notes / v0.10 private JSONL / v0.11 sanitized private state)
  ↓
InternEvent
  (artifactType / relevance / confidence)
  ↓
exact same-source deduplication
  ↓
lightweight relation
  ↓
filter
  ↓
deterministic lightweight summary
  ↓
daily markdown

SourceStatus is a parallel status channel for source availability and pipeline counts.
```

v0.11.0 的远端边界只位于生成器之前：官方飞书轮询响应或长连接事件中的原文留在采集进程内存，经本地脱敏、通用角色化和不可信数据封装后，才可发送到固定、无工具的 DeepSeek Chat Completions JSON Object 请求。事件 SDK 回调本身不调用模型。持久化 state 不含原文；生成器只读安全 state，不再次调用飞书或模型。

## Important Design Decisions

- Git 优先作为事实来源。
- Codex 用于过程记录。
- 不夸大 Agent 贡献。
- 人工最终确认。
- 低相关事件进入人工确认区，而不是自动删除。
- 当前版本保持本地 PowerShell 实现。
- 配置缺失进入 SourceStatus，不进入实习事件。
- 只折叠 eventKey 和身份字段均一致的同源事件。
- Git、Codex、Manual Notes 永远不自动跨来源合并。
- lightweight summary 只复用过滤后的标题和确定性计数，不调用 LLM。
- eventKey 冲突保留全部事件并进入人工确认。
- 飞书沟通新来源默认关闭，且不由旧 `feishu.enabled` 隐式启用。
- 只允许显式 `engineering` 沟通进入“沟通与协作”；`mixed`、歧义和完成性断言进入人工确认。
- 本地沟通身份冲突检查不能被 `deduplication.enabled=false` 跳过。
- SourceStatus 不输出记录目录、文件名、摘要、recordId、fingerprint 或异常栈。
- 沟通事件标题只由通用角色和固定沟通类型组成；accepted 脱敏摘要只进入 details，格式为 `沟通摘要：...；沟通类型：...；结果：...`。
- v0.10.0 手工路径不会自动读取飞书消息或客户端缓存；它仅接受用户自行撰写、由用户负责完成脱敏的摘要。模式检查只能降低误泄漏风险，不能证明文本不是聊天原文；不要粘贴聊天原文。Manual Notes 同样必须由用户自行撰写且已脱敏，不得粘贴或导出聊天原文，也不得提交私有笔记。v0.11.0 的独立只读候选只能遵守本文件和 `docs/design.md` 第 13 节的显式授权边界。
- 普通飞书聊天总结、读取、搜索或导出请求不在范围内，也不会自动触发任何路径。只有用户明确要求写入一条自行撰写且已脱敏的摘要时才可调用 v0.10.0 helper；只有 v0.11.0 的范围、全群、模型、数据政策和凭据门禁均被另行明确确认时，才可调用受控只读 collector（采集器）。
- 相对路径检查只识别显式点相对路径，或“目录段 + 带扩展名文件”的形状；`Git/Codex`、`HTTP/2` 等普通斜杠文本不按路径处理。
- 路径、URL、邮箱、凭据、消息 ID 和 mention 的自由文本检测使用显式 ASCII 边界，不依赖会把中文视为单词字符的 Unicode `\b`/`\w`。
- 凭据检查要求合法三段 JWT、显式 `Authorization: Bearer` 后的任意非空值，或 `token`、`password`、`secret`、`api key` 等带可选引号的名称后跟 `:`/`=` 和非空值；孤立术语不按凭据处理。
- `ConfigPath` 与 `recordsDirectory` 共用 Windows DriveType 来源门禁：只允许 `Fixed`、`Removable`、`Ram`；拒绝 `Network`、`Unknown`、`NoRootDirectory`、`CDRom`、经典/正斜杠 UNC、device namespace、mapped network drive 和未展开变量。现存组件按词法从驱动器根到叶依次检查；父级缺失、非目录或为 reparse point 后绝不探测子级。`ConfigPath` 可为普通本地相对或绝对路径，允许普通 `.git` 祖先，但配置文件及任何现存祖先不得是 reparse point 或 HardLink；`recordsDirectory` 仍必须 drive-absolute，并继续拒绝 Git 祖先。
- `ConfigPath` 先完成 root-to-leaf 检查，再以阻止新写入/删除句柄的只读 `FileStream` 打开；持流重复相同检查后，才从同一 stream 读取 strict UTF-8 JSON，禁止按路径名另开读取。
- 既有 daily JSONL 若为 HardLink，collector 在打开前拒绝；打开只读 stream 后还必须持流复核 recordsDirectory、祖先和目标，成功后才允许 `Length`、read、UTF-8 或 JSON parse。二次检查失败以 `misconfigured`、全零计数和零事件失败关闭。writer 在打开前以及获得独占 stream 后、append 前各复核一次，失败时不改 linked/outside 字节。
- 最终 Markdown 使用严格 UTF-8；允许无 BOM 或一个 UTF-8 BOM，不接受 UTF-16/UTF-32。
- 候选 `recordId` 在调用 writer 前只生成一次；writer 在独占锁内检查其唯一性。冲突时 fail closed，不重新生成或重试，且原文件字节不变。
- v0.11.0 的启用、全群范围、模型处理与数据政策均为独立严格门禁；模型配置必须包含 `provider=deepseek_chat_completions`、`dataPolicyMode=deepseek_public_data_policy_accepted`、`dataPolicyAccepted=true` 和非空 `dataPolicyAssertionReference`，缺失、字符串化布尔或未确认一律不采集。
- `Preflight` 验证配置、声明、用户 OAuth、动态群枚举和显式私聊元数据，不读取正文。受保护调用前重读三类凭据与声明；持久编排使用随机 runId/nonce 的 HMAC 一次性交接，公开状态覆盖参数已删除。
- 远端请求只能命中代码固定的 Feishu/DeepSeek 端点，不能从配置注入 URL；普通飞书读取请求不构成范围授权。
- 原始消息、原始 ID、token、API key、响应体和异常文本不得进入输出；HMAC 引用用于跨运行稳定身份，编辑以版本哈希收敛，撤回只记录官方轮询可见的 tombstone（撤回标记）。远端分页令牌不跨运行持久化，每次从第一页重建完整有界快照。
- 所有模型输入先做保义脱敏并标记为不可信数据；DeepSeek 请求固定 `thinking.type=disabled`、`response_format.type=json_object`、`tool_choice=none`、`stream=false`，不提供 tools 数组。模型可生成抽象释义，但输出必须经过本地严格 JSON/schema、消息索引、长度/枚举、摘要敏感残留、完整原文复现和完成性复核。
- 保义脱敏替换凭据、令牌、URL 查询参数、邮箱、手机号、路径、飞书 ID、mention、配置敏感别名与注入短语，同时保留普通技术上下文；不得退回宽泛姓氏/首字母启发式。
- DeepSeek 没有公开的 `store=false`、ZDR、organization/project 或无工具严格 JSON Schema 保证；受控真实验收前必须接受其默认磁盘缓存、精确保留期未知与公开数据政策。
- 模型数据政策必须由当前 `assertionType=model_data_policy` 本地声明绑定精确 provider、模型、凭据实例、`dataPolicyMode` 与配置哈希；本地声明只记录操作者决定，不证明外部批准。
- 调度固定上海时区 18:00 当日语义，并绑定当前 Windows 用户、DPAPI 上下文和私有 state 所有权；默认不注册。当前采集失败或退出码/状态矛盾时只传固定失败枚举给生成器并抑制旧 `loaded` 快照。
- `feishuEventReceiver` 是严格 13 字段的独立开关；官方 Node SDK 精确固定为 1.70.0，桥接只注册 receive/recalled。应用身份权限、机器人能力、长连接选择、事件发布、管理员批准和目标群入群须现场核验，不能由 UAT 或本地布尔替代。
- 长连接 callback 只快速入队并返回；PowerShell host 通过当前 SID 独占的双工 named pipe 消费。PS5.1 启动器不修改进程级 Console 编码；App Secret 仅允许可见 ASCII，启动解析只可选择性剥离一个运行时传输 BOM，随后必须立即以 `{` 开始。探针和持续接收共用同一接收器锁，部分启动失败必须终止子进程，子进程错误只能映射为白名单固定阶段。原文不落盘，事件状态只保存 HMAC 引用、撤回 tombstone、安全候选和固定 coverage 元数据。重连、队列溢出、协议/处理失败均产生 gap，且没有全局可恢复事件 cursor 或历史回填保证。
- DeepSeek 第三方数据处理、本地预脱敏、默认磁盘缓存、精确保留期未知与公开数据政策的显式确认同样覆盖事件消息；收到事件本身不构成模型发送授权。

## Constraints

Do not:

- 修改业务仓库
- 上传敏感信息
- 上传真实日志/session
- 引入数据库
- 未经 v0.11.0 明确授权引入远端读取或模型处理
- 使用 LLM 生成最终日报或确定性轻量摘要
- 自动跨来源语义合并
- 使用飞书写 API、CLI、客户端缓存、客户端存储、浏览器数据或 UI 抓取；v0.11.0 仅允许受控官方只读 API
- 把普通请求转成未经 v0.11.0 独立授权的自动读取、总结、搜索、导出或导入
- 自动创建沟通记录目录

## v0.10.0 Non-Goals

- GitHub collector
- weekly report
- project status
- semantic merge
- LLM summary

## Future TODO

- opt-in read-only GitHub event collection
- project status
- weekly report
- evaluate stronger cross-source relation without automatic merging
- validate the explicit direct-chat mapping workflow in a later controlled tenant without adding discovery writes
- validate the official SDK receiver against a real published receive/recall event and retain honest coverage/gap boundaries

## Accepted Deferred Risks

- The generator default date follows the machine timezone; pass `-Date` explicitly when needed.
- Private JSONL has no built-in encryption, ACL hardening, cleanup, or retention management.
- Exclusive append is not fully atomic under extreme power loss.
- The released v0.10.0 manual helper's Chinese name pattern can miss rare boundaries, so it accepts only self-authored, already-sanitized summaries.
- Meaning-preserving redaction cannot infer every organization-specific alias; private configuration must list known sensitive aliases and every candidate remains subject to human review.
- v0.10.0 continues to have no Feishu API path. v0.11.0 permits only its separately authorized official read-only collector; all client/browser/UI and arbitrary import paths remain prohibited.
- Offline preflight success does not attest the real tenant OAuth grant/permissions, local-assertion truth, exact DeepSeek model behavior, or acceptance of DeepSeek's default disk cache, unknown exact retention period, and public data policy; those remain controlled live-acceptance items.
- Polling cannot prove complete withdrawal observation or complete topic-thread boundaries; persisted state represents only bounded observable results.
- Long connection begins at `coverageStart` with no historical backfill or globally recoverable cursor; reconnect, queue, protocol, and processing gaps remain visible, and message edits are reconciled only by later daily polling.
- DeepSeek exposes no public `store=false`, ZDR, organization/project binding, or no-tool strict JSON Schema guarantee; default disk cache, unknown exact retention, and public data-policy acceptance remain controlled live-acceptance prerequisites.
- Local path metadata cannot reliably identify OneDrive, enterprise sync clients, backup agents, or similar background synchronization. DriveType also cannot attest a SUBST alias destination, physical backing, or sync state; selecting, confirming, and verifying a private non-synchronized local absolute directory remains the user's responsibility.
- The public template uses an explicit non-synchronized local placeholder for `outputDirectory`; replace it only after the user confirms the private absolute directory and its synchronization policy.

## Environment-Specific Installation Checklist

For a separately approved v0.11.0 installation or update, synchronize only the public files listed in `references/runtime-manifest.json`, then construct dependencies from the reviewed lockfile with `npm ci --ignore-scripts --no-audit --no-fund`.

Preserve the existing private `references/config.local.json`. Do not synchronize tests, docs, examples, README, CHANGELOG, repository metadata, or `node_modules` copied from the worktree into the runtime skill directory. Installation remains a separate, explicit operation.

The manifest is the strict complete released runtime definition. It includes `package.json`, the exact-install generated and reviewed `package-lock.json`, the event bridge, event settings/state/worker modules, and event initializer/receiver. The lockfile must continue to match the exact pin and is never hand-authored.

This checklist does not itself authorize an environment change. Preserve private config/state/credentials/output and construct `node_modules` from the lockfile instead of copying it from a worktree. The filename `agents/openai.yaml` is retained because it is the Codex agent-metadata convention, not a declaration of the runtime model provider.

The generator's default `-Date` is still based on the machine-local date. When the machine timezone and configured timezone differ, pass `-Date` explicitly. Evaluate a configuration-timezone-based global default date separately in a future change rather than changing Git or Codex date semantics in v0.10.0.

## Validation

Run the offline Windows PowerShell 5.1 test suite with:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests/Test-New-InternDailyDraft.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/Test-Add-FeishuCommunication.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/Test-Collect-FeishuDailyCommunication.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/Test-FeishuOAuth.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/Test-FeishuProcessE2E.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/Test-InternCredential.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/Test-InternDailySchedule.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/Test-FeishuEventSettings.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/Test-FeishuEventState.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/Test-FeishuEventWorker.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/Test-FeishuEventDraft.ps1
node tests/Test-FeishuEventBridge.js
$codexHome = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $env:USERPROFILE ".codex" }
python -X utf8 (Join-Path $codexHome "skills\.system\skill-creator\scripts\quick_validate.py") .
```

The suite uses temporary fixed fixtures and does not require Pester or network access.

## Codex Working Rules

When modifying this project:

1. 先分析。
2. 输出计划。
3. 最小修改。
4. 测试。
5. 汇报风险。
