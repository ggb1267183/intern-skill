# CODEX_CONTEXT

## Project

intern-skill

## Purpose

面向工程研发过程记录的 AI Agent 工具。

## Release and Development Status

- Current released version: v0.10.0 (2026-07-12)
- Installation and skill discovery are environment-specific states and must be verified separately in each environment; this repository does not assert either state for the current machine.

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

## Architecture

Current pipeline:

```text
source
  (Git / Codex / Manual Notes / local private communication JSONL)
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
- 工具不会自动读取飞书消息或客户端缓存；仅接受用户自行撰写、由用户负责完成脱敏的摘要。模式检查只能降低误泄漏风险，不能证明文本不是聊天原文；不要粘贴聊天原文。Manual Notes 同样必须由用户自行撰写且已脱敏，不得粘贴或导出聊天原文，也不得提交私有笔记。
- 普通飞书聊天总结、读取、搜索或导出请求不在范围内；只有用户明确要求把一条自行撰写且已脱敏的工程沟通摘要写入 intern-skill 本地记录时，才可调用 helper。
- 相对路径检查只识别显式点相对路径，或“目录段 + 带扩展名文件”的形状；`Git/Codex`、`HTTP/2` 等普通斜杠文本不按路径处理。
- 路径、URL、邮箱、凭据、消息 ID 和 mention 的自由文本检测使用显式 ASCII 边界，不依赖会把中文视为单词字符的 Unicode `\b`/`\w`。
- 凭据检查要求合法三段 JWT、显式 `Authorization: Bearer` 后的任意非空值，或 `token`、`password`、`secret`、`api key` 等带可选引号的名称后跟 `:`/`=` 和非空值；孤立术语不按凭据处理。
- `ConfigPath` 与 `recordsDirectory` 共用 Windows DriveType 来源门禁：只允许 `Fixed`、`Removable`、`Ram`；拒绝 `Network`、`Unknown`、`NoRootDirectory`、`CDRom`、经典/正斜杠 UNC、device namespace、mapped network drive 和未展开变量。现存组件按词法从驱动器根到叶依次检查；父级缺失、非目录或为 reparse point 后绝不探测子级。`ConfigPath` 可为普通本地相对或绝对路径，允许普通 `.git` 祖先，但配置文件及任何现存祖先不得是 reparse point 或 HardLink；`recordsDirectory` 仍必须 drive-absolute，并继续拒绝 Git 祖先。
- `ConfigPath` 先完成 root-to-leaf 检查，再以阻止新写入/删除句柄的只读 `FileStream` 打开；持流重复相同检查后，才从同一 stream 读取 strict UTF-8 JSON，禁止按路径名另开读取。
- 既有 daily JSONL 若为 HardLink，collector 在打开前拒绝；打开只读 stream 后还必须持流复核 recordsDirectory、祖先和目标，成功后才允许 `Length`、read、UTF-8 或 JSON parse。二次检查失败以 `misconfigured`、全零计数和零事件失败关闭。writer 在打开前以及获得独占 stream 后、append 前各复核一次，失败时不改 linked/outside 字节。
- 最终 Markdown 使用严格 UTF-8；允许无 BOM 或一个 UTF-8 BOM，不接受 UTF-16/UTF-32。
- 候选 `recordId` 在调用 writer 前只生成一次；writer 在独占锁内检查其唯一性。冲突时 fail closed，不重新生成或重试，且原文件字节不变。

## Constraints

Do not:

- 修改业务仓库
- 上传敏感信息
- 上传真实日志/session
- 引入数据库
- 引入外部服务
- 使用 LLM 生成摘要
- 自动跨来源语义合并
- 飞书 API、CLI、OAuth、机器人或客户端缓存访问
- 自动读取、总结、搜索、导出或导入飞书聊天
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

## Accepted Deferred Risks

- The generator default date follows the machine timezone; pass `-Date` explicitly when needed.
- Private JSONL has no built-in encryption, ACL hardening, cleanup, or retention management.
- Exclusive append is not fully atomic under extreme power loss.
- The Chinese personal-name pattern can miss rare surname or name boundaries.
- Feishu APIs, client caches, and automatic message import remain out of scope.
- Local path metadata cannot reliably identify OneDrive, enterprise sync clients, backup agents, or similar background synchronization. DriveType also cannot attest a SUBST alias destination, physical backing, or sync state; selecting, confirming, and verifying a private non-synchronized local absolute directory remains the user's responsibility.
- The public template uses an explicit non-synchronized local placeholder for `outputDirectory`; replace it only after the user confirms the private absolute directory and its synchronization policy.

## Environment-Specific Installation Checklist

For a separately approved v0.10.0 installation or update, synchronize only this runtime manifest (运行时文件清单):

- `SKILL.md`
- `agents/openai.yaml`
- `references/config.template.json`
- `scripts/New-InternDailyDraft.ps1`
- `scripts/Add-FeishuCommunication.ps1`
- `scripts/FeishuCommunication.Common.ps1`

Preserve the existing private `references/config.local.json`. Do not synchronize tests, docs, examples, README, or CHANGELOG into the runtime skill directory. Installation remains a separate, explicit operation.

The generator's default `-Date` is still based on the machine-local date. When the machine timezone and configured timezone differ, pass `-Date` explicitly. Evaluate a configuration-timezone-based global default date separately in a future change rather than changing Git or Codex date semantics in v0.10.0.

## Validation

Run the offline Windows PowerShell 5.1 test suite with:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests/Test-New-InternDailyDraft.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/Test-Add-FeishuCommunication.ps1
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
