# intern-skill

AI-assisted engineering workflow memory and internship daily log generator.

## Release Status

- Current released version: v0.10.0 (2026-07-12)
- Installation and skill discovery are environment-specific states and must be verified separately in each environment; this repository does not assert either state for the current machine.

## Overview

intern-skill turns local engineering activity into structured daily internship log drafts. It reads short evidence from Codex sessions, Git repository activity, manual notes, and an optional local private communication record, performs exact same-source event deduplication, and produces a concise Markdown report with a deterministic lightweight summary, confidence labels, source statistics, a dedicated communication section, and a human review area.

The tool is designed for local-first workflows. It does not upload private code, read remote services by default, or replace human technical judgment.

## 项目简介

intern-skill 是一个面向工程研发场景的 AI Agent 辅助工具。

它通过采集和整理：

- Codex 开发过程
- Git 代码变化
- 人工补充信息

生成结构化实习日志草稿。

这个工具的定位不是替代工程师写判断结论，而是帮助工程师把每天真实发生的研发过程整理成可检查、可追溯、可修改的日志初稿。AI 负责整理研发证据，人工负责技术判断和最终确认。

## Project Origin / 项目来源

This project is based on:

https://github.com/Orange-master/intern.skill.git

Licensed under the MIT License.

本项目基于 `Orange-master/intern.skill` 进行二次开发。原项目采用 MIT License。

当前版本新增和完善：

- InternEvent 事件模型
- Git commit/workspace 分析
- Codex session 摘要
- confidence/relevance 评分
- artifactType 分类
- 人工介入识别
- eventKey 事件键和 duplicateCount 重复数量
- 同源精确事件去重
- 确定性轻量摘要
- SourceStatus 去重统计
- 工程实习日志生成模板

## Features / 核心功能

- InternEvent architecture
- Git evidence collection
- Git workspace change analysis
- Codex session summarization
- Confidence and relevance scoring
- Artifact classification
- Exact same-source event deduplication
- Deterministic lightweight daily summary
- SourceStatus collection and deduplication counts
- Human review support
- Windows PowerShell workflow
- Disabled-by-default local Feishu communication summary workflow (v0.10.0)
- Dedicated `沟通与协作` routing with privacy-first review handling (v0.10.0)

## v0.9 Behavior

- `eventKey` identifies the same source record without exposing raw local paths or note text in the report.
- `duplicateCount` records how many exact same-source records a canonical event represents.
- Git, Codex, and manual-note events are never automatically merged with each other.
- The lightweight summary selects existing filtered event titles with fixed ordering and count rules. It does not call an LLM or generate new technical conclusions.
- Deduplication conflicts retain all events and move them to human confirmation.

## Installation / 使用方式

v0.10.0 is the current released version. Installation and skill discovery are separate, environment-specific operations; verify both in the target environment instead of inferring them from the repository release state.

For a separately approved v0.10.0 installation or update, synchronize only this runtime manifest (运行时文件清单):

- `SKILL.md`
- `agents/openai.yaml`
- `references/config.template.json`
- `scripts/New-InternDailyDraft.ps1`
- `scripts/Add-FeishuCommunication.ps1`
- `scripts/FeishuCommunication.Common.ps1`

Preserve any existing private `references/config.local.json`. Do not install `tests`, `docs`, `examples`, `README.md`, or `CHANGELOG.md` into the runtime skill directory. Installation is a separate, explicit operation.

## Configuration / 配置

Use the public template only for the initial local setup:

```text
references/config.template.json
```

Initialize a private local config only when it is missing. If it already exists, preserve it and edit it manually:

```powershell
if (Test-Path -LiteralPath "references/config.local.json") {
    Write-Host "references/config.local.json already exists; preserve it and edit it manually."
} else {
    Copy-Item -LiteralPath "references/config.template.json" -Destination "references/config.local.json"
}
```

Before the first run, edit only `references/config.local.json`:

- Replace or remove the `D:\your-project\repository` placeholder in `gitRepositories`.
- Replace `api_edge_spiral` and `your-feature-keyword` with project-specific keywords.
- Set `outputDirectory` to a private, user-confirmed non-synchronized local absolute directory, and set `codex.sessionsDirectory` to its real local directory.
- Keep real paths, repository names, private notes, and all other private values only in `config.local.json`; never add them to the public template.

Then use that same private config for daily generator and helper commands:

```powershell
powershell -ExecutionPolicy Bypass -File scripts/New-InternDailyDraft.ps1 -ConfigPath references/config.local.json
```

Do not commit `references/config.local.json`. It is ignored by the repository `.gitignore` rules.

Both entry points apply one shared local-path identity gate to `ConfigPath`. Environment variables are expanded and ordinary relative paths remain supported; the resulting path must be on a Windows drive reported as `Fixed`, `Removable`, or `Ram`. Classic UNC, forward-slash UNC such as `//server/share`, device namespaces, mapped network drives, unresolved variables, and drives reported as `Network`, `Unknown`, `NoRootDirectory`, or `CDRom` fail before target filesystem access. Existing components are inspected lexically from the drive root toward the leaf; a child is never probed after a missing, non-directory, or reparse-backed parent. The config file and every existing ancestor must not be a reparse point, junction, symbolic link, or HardLink. A normal config file inside a Git worktree is allowed.

Config loading follows check-open-recheck-read: after the first root-to-leaf identity check, the tool opens one read-only `FileStream` (文件流) that blocks new write and delete handles, repeats the same safety checks while that stream remains held, and only then reads strict UTF-8 JSON from that same stream. It never performs a safe-path check and then reopens the config separately by pathname. Failures return only generic errors without paths, JSON content, or exception stacks.

Example:

```json
{
  "outputDirectory": "D:\\replace-with-user-confirmed-non-synced-local-directory\\intern-logs",
  "gitRepositories": [
    "D:\\your-project\\repository"
  ],
  "deduplication": {
    "enabled": true
  },
  "summary": {
    "enabled": true,
    "maxItems": 3
  },
  "codex": {
    "sessionsDirectory": "%USERPROFILE%\\.codex\\sessions"
  },
  "feishu": {
    "manualNotesDirectory": "D:\\replace-with-user-confirmed-non-synced-local-directory\\manual-notes"
  },
  "feishuCommunication": {
    "enabled": false,
    "recordsDirectory": ""
  }
}
```

Replace the `outputDirectory` and `manualNotesDirectory` placeholders only after the user confirms that each absolute local directory is private and not synchronized.

Existing v0.8.1 and v0.9.0 configuration structures remain backward compatible. Their actual `ConfigPath` and values must still pass the v0.10.0 allowed-local-drive, strict UTF-8/JSON, root-to-leaf reparse, and ConfigPath HardLink gates. If `deduplication` or `summary` is missing, v0.9.0 defaults to enabling both features and uses `summary.maxItems=3`.

`gitRepositories` 只会读取显式配置的仓库，不会自动扫描本机项目。请不要把包含真实路径、私有仓库地址、飞书内容或本地 session 的配置文件提交到公开仓库。

Manual Notes must be written by the user and already sanitized before the generator reads them. Do not paste or export original chats into Manual Notes, and never commit private note files.

## Local Feishu Communication Workflow (v0.10.0)

This optional workflow is local-only. It has no Feishu API, CLI, OAuth, bot, client-storage, or remote-service path and does not automatically read, summarize, search, export, or import Feishu chats or access client caches. It accepts only a summary that the user authors and responsibly sanitizes before submission. Pattern checks reduce accidental leakage risk, but they cannot prove that text is not copied from an original conversation. Do not paste chat originals.

Its private `*.jsonl` file is local UTF-8 plaintext. Each row stores the user-authored, user-responsibly sanitized summary plus a locally generated record ID, timestamp, counterparty role, communication type, outcome, and scope. The input contract forbids raw Feishu messages.

This feature does not provide encryption, ACL hardening (Access Control List / 访问控制列表加固), automatic cleanup, or retention-policy management. It also cannot reliably detect OneDrive, enterprise sync clients, backup agents, or similar background synchronization on an otherwise local path. DriveType and path metadata also cannot attest where a SUBST alias ultimately points, its physical backing, or its synchronization state. The user is responsible for choosing and explicitly confirming a private non-synchronized local absolute location, verifying its backing and sync policy, protecting it, and cleaning it up.

The feature is disabled unless `feishuCommunication.enabled` is the JSON Boolean `true`. The old `feishu.enabled` setting does not enable it. `recordsDirectory` uses the same drive-type allowlist as `ConfigPath` but must remain drive-absolute. Classic UNC, forward-slash UNC, device namespaces, mapped network drives, DOS reserved device-name segments such as `CON` or `NUL`, relative paths, unresolved environment variables, and unavailable or disallowed drive types are rejected before target filesystem access. The records directory is also rejected when it is inside the current source repository, the installed skill directory, any directory with a `.git` ancestor whether configured or not, or any reparse point or junction. The generator and helper do not create the directory.

One-time local setup:

```powershell
$recordsDirectory = "D:\replace-with-user-confirmed-non-synced-local-directory\feishu-communication"
# Replace the placeholder only after the user confirms this absolute local path is private and not synchronized.
New-Item -ItemType Directory -Path $recordsDirectory
```

Then set the private local config—not the public template—to an absolute directory:

```json
{
  "timezone": "Asia/Shanghai",
  "feishuCommunication": {
    "enabled": true,
    "recordsDirectory": "D:\\replace-with-user-confirmed-non-synced-local-directory\\feishu-communication"
  }
}
```

The helper deliberately does not create the directory. Prepare it once, keep the local config and `*.private.jsonl` files outside version control, and use only `ConfigPath` in the daily command:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Add-FeishuCommunication.ps1 -ConfigPath references/config.local.json
```

The helper asks for role, communication type, a sanitized single-line summary, outcome, and scope. Empty scope defaults to `mixed`; only an explicit `engineering` scope can enter the `沟通与协作` body. `private` cancels the record, while mixed, ambiguous, or completion-claim summaries remain review-only. Final confirmation defaults to No.

Privacy checks use explicit ASCII boundaries rather than Unicode `\b`/`\w`, so paths, URLs, email addresses, mentions, message IDs, and credentials remain sensitive when adjacent to Chinese text or punctuation. They treat explicit `./`, `.\`, `../`, and `..\` paths as sensitive and also detect multi-segment relative paths that end in a filename extension; ordinary expressions such as `Git/Codex`, `HTTP/2`, `C++/CLI`, and ratios remain allowed. Bare terms such as `JWT`, `Bearer`, `token`, `password`, and `API key` remain valid for technical discussion. A three-segment JWT, any non-empty explicit `Authorization: Bearer` value, and supported quoted or unquoted credential assignments using `:` or `=` are blocked.

Accepted communication events use fixed role-and-type titles such as `与指导老师讨论技术问题` or `与同学确认需求`. The sanitized summary appears only in event details together with communication type and outcome; it is never used directly as the title. Hidden, private, sensitive, and rejected content never enters the draft.

`Read-Host` input does not enter ordinary PSReadLine command history, but terminal transcription, auditing, or screen recording may still capture input. Do not paste chat originals, message text, personal data, credentials, URLs, paths, message IDs, or mentions into the summary.

For an automated CLI run whose standard input is redirected on Windows PowerShell 5.1, the helper still reads `safeSummary` through `Read-Host`, but temporarily assigns `Console.Out` to `TextWriter.Null` and restores it in `finally` so that field is not echoed. All other fields and final confirmation retain their ordinary `Read-Host` behavior, and normal interactive behavior is unchanged. This controls helper-side echo only: the parent process, redirected-input producer, terminal infrastructure, or audit tooling can still capture the input.

The helper generates one candidate record ID before it calls the writer. The writer uses strict UTF-8 and an exclusive file lock, then checks that candidate against existing IDs while holding the lock. It fails closed without regenerating or retrying a collision. An existing daily JSONL must not be a HardLink: the collector checks the records directory, ancestors, and target from root to leaf before opening, opens one read-only stream, repeats the reparse/HardLink checks while that same stream is held, and only then permits `Length`, read, UTF-8 decoding, or JSON parsing. A failed collector recheck reports `misconfigured`, keeps every communication count at zero, and creates no event. The writer likewise checks before opening and again while the exclusive stream is held before appending. Pre-write validation failures leave existing and outside-link bytes unchanged. This is not a power-loss transaction: an extreme interruption can leave a truncated final line, which the collector rejects while retaining earlier valid records.

## Generate Daily Log

```powershell
powershell -ExecutionPolicy Bypass -File scripts/New-InternDailyDraft.ps1 -ConfigPath references/config.local.json -Date 2026-07-08
```

生成结果是 Markdown 草稿，提交前应由人工确认。

Generated Markdown is encoded as strict UTF-8. A leading UTF-8 BOM is permitted but not required; UTF-16 and UTF-32 output are invalid.

The generator's default `-Date` still comes from the machine-local date. If the machine timezone differs from the configured timezone, pass `-Date` explicitly so the helper record date and generated report date do not cross a day boundary. A configuration-timezone-based global default date remains a separate future evaluation.

## Output

The generated daily log uses these sections:

- 今日摘要
- 今日完成工作
- 沟通与协作
- 遇到的问题
- Agent解决部分
- 人工介入点
- 失败原因
- 明日改进计划
- 数据源状态
- 人工确认区

## Offline Test

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests/Test-New-InternDailyDraft.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/Test-Add-FeishuCommunication.ps1
$codexHome = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $env:USERPROFILE ".codex" }
python -X utf8 (Join-Path $codexHome "skills\.system\skill-creator\scripts\quick_validate.py") .
```

The test suite uses temporary local fixtures and does not require Pester or network access.

## Limitations

- v0.10.0 does not implement a GitHub collector. The optional GitHub configuration only checks local `gh` availability and authentication state when explicitly enabled.
- Does not collect PR, review, workflow, or GitHub Actions events.
- Does not generate weekly reports or maintain long-term project status.
- Does not perform cross-source semantic merging.
- Does not use an LLM to generate the lightweight summary.
- Codex summaries are heuristic and require human confirmation.
- Final internship logs should always be reviewed before submission.
- The generator's default date follows the machine timezone; pass `-Date` explicitly when it differs from the configured timezone.
- Private JSONL remains plaintext without built-in encryption, ACL hardening, cleanup, or retention management.
- Exclusive append is not fully atomic under extreme power loss.
- The conservative Chinese personal-name check can still miss rare surname or name boundaries.
- Feishu API access, client-cache reading, and automatic message import remain out of scope.
- UNC (including forward-slash UNC), device, mapped-network-drive, unavailable-drive, reparse-backed config, and hard-linked daily JSONL paths are deliberately unsupported in v0.10.0; `recordsDirectory` must remain on an allowed local drive and drive-absolute.
- Local drive classification cannot prove that OneDrive, another sync client, or a backup agent is absent. It also cannot attest a SUBST alias destination, physical backing, or sync state; users must select, confirm, and verify a private non-synchronized local location.
