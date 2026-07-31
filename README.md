# intern-skill

AI-assisted engineering workflow memory and internship daily log generator.

## Release Status

- Current repository integration candidate: v0.12.0 (2026-07-31)
- Current released version: v0.11.0 (2026-07-15); the v0.12.0 candidate has not been installed, pushed, or published. Each action requires separate authorization.
- The v0.10.0 self-authored, already-sanitized manual communication workflow remains backward compatible.
- Installation, skill discovery, schedule registration, and tenant authorization are environment-specific states and must be verified separately in each environment.

## Overview

intern-skill turns local engineering activity into structured daily internship log drafts. It reads short evidence from Codex sessions, Git repository activity, manual notes, and optional private communication state, retains a safe immutable InternEvent ledger, and produces both a concise Markdown view and an audit JSON sidecar with lineage, unique attribution, source reliability, and cutoff metadata.

The tool is designed for local-first workflows. It does not upload private code, read remote services by default, or replace human technical judgment. The v0.11.0 release adds one tightly scoped, default-off official Feishu read-only path; it is not general permission to read, search, summarize, or export chats.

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
- Default-off, explicitly authorized official Feishu read-only polling with in-memory raw-message handling (v0.11.0)
- Local pre-redaction, prompt-injection isolation, fixed no-tool DeepSeek Chat Completions JSON Object requests, strict local output rejection, DPAPI credentials, HMAC references, private idempotency state, and fixed SourceStatus counters (v0.11.0)
- Independently gated, default-off official Feishu SDK long-connection receiver for `im.message.receive_v1` and `im.message.recalled_v1`, with fast enqueue, HMAC deduplication, recall tombstones, gap/watermark tracking, and coverage only from an established continuous connection (v0.11.0)
- Safe InternEvent ledger that retains canonical, duplicate, collision, excluded, withdrawn, and superseded records in audit (v0.12.0 candidate)
- Workstream reference views plus exactly one primary Attribution for every current event; no title-similarity cross-source merge (v0.12.0 candidate)
- Mutually exclusive `completed`, `progress`, `problem_discovered`, `blocked`, and `evidence_only` outcomes with a hard model-evidence ceiling (v0.12.0 candidate)
- Explicit SourceStatus and CutoffMetadata for disabled, unconfigured, failed, partial, truncated, and unverifiable inputs (v0.12.0 candidate)
- Paired `intern-log-YYYY-MM-DD.md` and `intern-log-YYYY-MM-DD.audit.json` outputs, with Feishu-disabled noise suppressed only in the human view (v0.12.0 candidate)

## v0.9 Behavior

- `eventKey` identifies the same source record without exposing raw local paths or note text in the report.
- `duplicateCount` records how many exact same-source records a canonical event represents.
- Git, Codex, and manual-note events are never automatically merged with each other.
- The lightweight summary selects existing filtered event titles with fixed ordering and count rules. It does not call an LLM or generate new technical conclusions.
- Deduplication conflicts retain all events and move them to human confirmation.

## v0.12 Production Evidence and Persistence Contract

- Outcome upgrades require a supported adapter to emit a structured fact that is linked to the event's compatible evidence reference. Text labels, titles, model output, Agent assertions, and `task_complete` records are not completion proof.
- A Git commit is verified `progress`. A dirty Git workspace is an audit-only snapshot and remains `evidence_only`.
- Codex session tool payloads are retained only as low-trust context. The current session format does not give this skill a versioned, independently verifiable call/result envelope, so self-declared `resultKind`, `call_id`, or `exitCode` fields never establish `completed` or `problem_discovered`.
- Communication records keep the dedicated human-review communication route and remain `evidence_only`. The production CLI currently has no verified structured adapter for blocker, deployment, artifact, acceptance, or general task-result claims, so matching free text cannot produce those outcomes.
- `includeRecentDays=N` expands only the set of Codex session files considered to the target date and prior `N-1` dates. Final records are still filtered to the requested date. The line limit is a rolling tail: the reader scans to EOF, retains the last bounded lines, and reports `truncated` plus cutoff metadata when earlier lines were dropped.
- Same-date reruns strictly validate the existing Markdown/audit pair, merge the permanent event and evidence-fact ledger, append prior current views to `generationHistory`, and create a new generation. A Markdown generation marker and exact UTF-8 file hash bind the pair.
- Events not observed in the new generation stay in audit but are withheld from the current human view, preventing stale source replay. A changed occurrence receives a deterministic revision identity; its prior version is retained as superseded instead of being overwritten.
- Markdown and audit JSON are each written through a same-directory temporary file and atomic replacement. They are not a single cross-file transaction: an interruption between replacements is detectable, and the next run fails closed until an operator explicitly restores or removes the incomplete pair.
- New audit JSON is BOM-free UTF-8 for standard JSON consumers; the same-date reader still accepts the prior BOM form and normalizes the next output. Markdown keeps its established strict UTF-8/BOM contract.
- The human source section separates current-view event count from the current-and-historical audit-ledger total. A disabled or empty current source therefore cannot look like newly collected historical activity.
- A configured Git application name such as `git` is resolved as an application command. An unavailable command is reported as `unavailable/git_executable_unavailable`, not as `not_git_repository`.
- The final persistence boundary rechecks and replaces labelled secrets, Bearer/JWT values, common cloud access-key IDs, provider tokens, private-key material, paths, URLs, email, phone, and external identifiers before contentSafety is asserted.
- `deduplication.enabled=false` does not discard occurrences or render the same primary event twice. Audit retains each occurrence and lineage; the human draft still renders one primary occurrence.

## Installation / 使用方式

v0.12.0 is a local integration candidate; v0.11.0 remains the current released version. Installation and skill discovery remain separate, environment-specific operations; verify both in the target environment instead of inferring them from the repository version.

For a separately approved v0.12.0 installation or update, use `references/runtime-manifest.json` as the single source of truth. Its `integration_candidate` status is not installation authorization. It includes the existing collector runtime, the six daily-draft modules, the seven v0.12 schemas including the audit-artifact root schema, `LICENSE`, `package.json`, the generated lockfile, the official SDK event bridge, event settings/state/worker modules, and the event initializer/receiver. Build dependencies only during a separately authorized installation with `npm ci --ignore-scripts --no-audit --no-fund`; the lockfile must continue to match the exact dependency pin and must never be hand-authored or fabricated.

Preserve any existing private `references/config.local.json`. Do not install `tests`, `docs`, `examples`, `README.md`, or `CHANGELOG.md` into the runtime skill directory. Installation remains a separate, explicit operation.

This manifest is documentation, not an installation action. Preserve private config, credential, state, and output files; never synchronize tests, docs, examples, repository metadata, `node_modules`, or private data into the runtime skill directory. The filename `agents/openai.yaml` is retained because it is the Codex agent-metadata convention, not the runtime model provider.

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

When `codex.sessionsDirectory` points to the standard `...\.codex\sessions` directory, the generator also scans its sibling `archived_sessions` directory so same-day archived conversations remain available to the draft. Set `codex.maxSessions` to `0` to scan every matching session for the day; a positive value keeps an explicit cap.

The public template also contains `feishuReadOnlyCollection` with `enabled=false`, the source-defined minimum read-only scope names, `provider=deepseek_chat_completions`, blank credential/model/state/assertion references, blank `dataPolicyMode`, and `dataPolicyAccepted=false`. These names grant nothing and do not prove organization approval. Missing or disabled v0.11.0 configuration leaves all remote, credential, model, lock, and state seams untouched, so existing v0.10.0 private configurations keep the manual workflow and generator behavior without opting into collection.

Its separate strict 13-field `feishuEventReceiver` node is also disabled. Fixed package, version, event, application-scope, queue, coverage, and edit-reconciliation names grant nothing; all four operational acknowledgements remain false until the local initializer verifies the corresponding live console/admin steps.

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

## Official Feishu Read-Only Collection (v0.11.0)

This released path is independent of the v0.10.0 manual-summary helper. It is disabled by default and uses user identity only. Stable user and tenant identifiers are kept only in the DPAPI OAuth credential, not duplicated in configuration. An enabled private config binds the expected app, exact OAuth scopes, `provider=deepseek_chat_completions`, an exact DeepSeek model, every direct chat as an exact `open_id`/`chat_id` mapping, two expiring config-bound local operator assertions, `dataPolicyMode=deepseek_public_data_policy_accepted`, `dataPolicyAccepted=true`, a nonblank `dataPolicyAssertionReference`, and a private local state directory. The initializer recommends `deepseek-v4-flash` by default, but the selected exact model remains explicitly bound. The effective group scope is the intersection of chats visible to the authorized user and chats the app/bot is permitted to read. The public template intentionally contains no real identifiers, models, credential names, paths, or assertions.

The collector uses documented Feishu Open Platform endpoints only. First authorization uses authorization-code OAuth with random `state`, PKCE S256, a registered loopback callback, and the v2 token endpoint; secrets and returned identity fields go directly to current-user DPAPI. Every `feishu_user_oauth` write uses the same reference lock and `credentialInstanceId + generation` CAS. Refresh explicitly sends the exact scope set for permission reduction. The source-defined UAT set is exactly `offline_access`, `im:chat:read`, `im:message:readonly`, `im:message.p2p_msg:get_as_user`, and `im:message.group_msg:get_as_user`. Missing any required grant or receiving write permission fails closed.

The canonical ordinal scope-set hash recorded by message-history assertions is `77edf97c4e7e1b4e47474c80f8627b2f6774d189b0ab453be8cab43fcb2df8f8`. Assertions signed for a former scope set must be recreated rather than migrated.

The poller is best-effort and isolates direct chats, groups, topics, and participants. It dynamically enumerates current-user-visible groups, validates each chat, and reads the ordinary chat history available to the app/bot in the target date window. One failed group or mapping lowers the source status but does not discard successful direct or group candidates. Topic roots, replies to older roots, and withdrawal completeness remain `unverifiable`; successful candidates may therefore be published from a `partial` run without claiming complete coverage. Bot membership or permission failures expose only fixed counts/status, never group names or IDs.

Before model submission, local meaning-preserving redaction replaces credentials, tokens, query-bearing URLs, email, phone numbers, file paths, Feishu IDs, mentions, configured sensitive aliases, and prompt-injection phrases while retaining ordinary project/module/problem/action/result context. Messages remain untrusted data and cannot request tools or networking. Model extraction uses fixed DeepSeek Chat Completions requests with `thinking.type=disabled`, `response_format.type=json_object`, `tool_choice=none`, and `stream=false`; no tools, MCP servers, file access, browser access, code execution, or background mode are offered. DeepSeek publishes no equivalent `store=false`, ZDR, organization/project binding, or no-tool strict JSON Schema guarantee. JSON Object mode is therefore only a transport constraint: every response must still pass local strict JSON, schema, enum, message-reference, length, sensitive-residual, and full-message-reproduction rejection before a candidate is accepted. Abstract paraphrases are allowed only when supported by cited message indexes.

Controlled live acceptance requires the operator to accept DeepSeek's default disk cache, the fact that the exact retention period is not publicly fixed, and the public data policy before any real Feishu message is submitted. `dataPolicyMode=deepseek_public_data_policy_accepted`, `dataPolicyAccepted=true`, and the `model_data_policy` local assertion record that local decision only; they are not ZDR and do not prove external or organization approval.

Feishu user OAuth tokens, both local policy assertions, the DeepSeek API key, and the HMAC key are stored by reference using Windows current-user DPAPI. The model credential uses kind `deepseek_api_key`; Feishu, DeepSeek, and HMAC credentials each carry a random instance ID. A local assertion records a hashed Windows SID issuer, interactive-local source, canonical config hash, bound credential instances/subjects/scopes/model/data-policy mode, issue time, and at most 24 hours of validity. Its integrity is current-user DPAPI, so it is a local operator attestation only; it does not prove organization approval.

Before each protected call, the collector re-reads Feishu, DeepSeek, and HMAC credentials plus both assertions; any generation/instance rotation fails closed. The one-shot wrapper generates a cryptographic `runId`; collector adds a random nonce and HMAC-signs the config/date/window, full status summary, state hash, three credential bindings, and assertion digest. Both processes derive the only accepted handoff name from `runId` below the Windows Known Folder `LocalApplicationData\\intern-skill\\run-handoffs-v1` root; caller-supplied paths and environment-variable overrides are not accepted. The three controlled directories require the current SID as owner, a protected private DACL, and stable native directory handles held across leaf-file operations. The generator atomically creates a consumed record keyed by `runId + nonce` and bound to the signed run fields, so an intact controlled store rejects copied handoffs and allows only one concurrent consumer. Directory or leaf replacement during an operation, substitution, credential rotation, or collector/generator state replacement also fails closed. This is not tamper-proof storage against code already running as the same Windows user: that principal can ultimately delete the ledger or replace its user-owned storage between runs, after which durable replay rejection cannot be guaranteed. The product therefore intentionally makes only the narrower intact-store copy/concurrency claim; system-level replay protection would require a separately administered service or immutable store that is not implemented here. The former public status override no longer exists. The v0.10 manual path remains independent and compatible.

The exact live permission set must be reviewed in the target tenant; synthetic tests do not prove authorization. A bot must be explicitly admitted to each covered group and granted the required read-only event capability. Bot removal/disablement, tenant-policy changes, external or cross-tenant groups, encrypted or otherwise special groups without the required events, subscription downtime, and index-watermark gaps all make that scope unverifiable. No send, reply, forward, edit, delete, reaction, or publication permission is in scope. Official references read through 2026-07-14: [refresh user access token](https://open.feishu.cn/document/authentication-management/access-token/refresh-user-access-token?lang=zh-CN), [group list](https://open.feishu.cn/document/server-docs/group/chat/list?lang=zh-CN), [get chat](https://open.feishu.cn/document/server-docs/group/chat/get-2), [message history](https://open.feishu.cn/document/server-docs/im-v1/message/list), [topic/thread behavior](https://open.feishu.cn/document/im-v1/message/thread-introduction), [scope list](https://open.feishu.cn/document/server-docs/application-scope/scope-list), [long-connection event setup](https://open.feishu.cn/document/server-docs/event-subscription-guide/event-subscription-configure-/request-url-configuration-case?lang=zh-CN), [message receive event](https://open.feishu.cn/document/server-docs/im-v1/message/events/receive?lang=zh-CN), [message recall event](https://open.feishu.cn/document/uAjLw4CM/ukTMukTMukTM/reference/im-v1/message/events/recalled), and the [official Node SDK](https://github.com/larksuite/node-sdk).

### Official long-connection event receiver

The second-stage receiver is independently default-off under the strict 13-field `feishuEventReceiver` node. It pins `@larksuiteoapi/node-sdk` to `1.70.0` and subscribes only to `im.message.receive_v1` and `im.message.recalled_v1`. The bridge callback only appends a bounded in-memory queue record and returns; redaction, DeepSeek extraction, validation, and safe-candidate persistence run in the PowerShell worker outside the three-second callback budget. Raw event payloads are never written to state, logs, Markdown, or exception text.

On Windows PowerShell 5.1, the host leaves process-global console encoding unchanged. The strict startup decoder accepts either no prefix or exactly one runtime-generated leading transport BOM, then requires `{` immediately; double BOM, whitespace, zero-width, and other prefixes fail closed. The App Secret is restricted to visible ASCII so the redirected writer is deterministic across supported Windows encodings. The App ID and App Secret cross only that redirected stream. One receiver lock covers probes and continuous operation, the current-SID-only pipe is duplex for Node compatibility, partial startup failures terminate the child, and only exact allowlisted stage codes are accepted; arbitrary stderr, exception text, identifiers, secrets, and paths are never forwarded.

Do not confuse its application-identity setup with the five exact user OAuth polling scopes. The event receiver requires the application scopes `im:message.group_msg` and `im:message:readonly`, robot capability, long-connection mode, published events, required administrator approval, and bot membership in each target group. Those application grants are recorded only as local acknowledgements; they are not added to or substituted for the exact UAT set. The worker further restricts event handling to the current user's dynamically enumerated visible-group allowlist.

The receiver deduplicates by HMAC-derived `message_id`, applies recall tombstones, records connection epochs, `coverageStart`, `watermark`, sequence counts, and sticky gap state, and persists only validated safe candidates. Coverage begins only after the SDK reports ready and remains continuous only while no queue overflow, reconnect discontinuity, protocol fault, or processing failure creates a gap. It never backfills or claims coverage before `coverageStart`. Feishu does not provide a message-edit event in this contract, so edits are reconciled only by the daily poller (`editCoverage=daily_poll_reconciliation`); neither the receiver nor poller claims complete historical topics, old replies, edits, or withdrawals.

The same DeepSeek policy gate applies to event messages: the operator must explicitly authorize sending locally redacted Feishu engineering text to DeepSeek and accept the applicable third-party processing, default disk cache, unknown exact retention, and public data-policy risk. No event callback can bypass the local assertions, credential binding, meaning-preserving redaction, strict response validation, or human-review routing.

Preflight validates the two local assertions, bound user OAuth identity and scopes, bounded group enumeration, and each selected chat's metadata without reading message bodies, calling the model, reading prior state, taking the state lock, or writing state. Public full collection and `-NoPersist` regenerate the short-lived proof in the same call. Before any body read, a no-private-data canary must prove the exact selected model accepts the fixed DeepSeek Chat Completions JSON Object contract, with thinking disabled, `tool_choice=none`, no tools, and streaming disabled; returned JSON and the exact model must pass local validation. The release acceptance completed this flow against one controlled polling environment; every other environment must pass its own authorization and policy gates.

After preparing a private local config and DPAPI credential references in an approved environment, the intended command order is:

```powershell
# First authorization opens the browser and receives a loopback callback. Enter the App Secret only in the local hidden prompt.
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Initialize-FeishuOAuth.ps1 -ConfigPath references/config.local.json

# Enter each direct open_id/chat_id/role locally. The wizard verifies p2p_target_id and never sends a discovery message.
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Initialize-FeishuDirectChats.ps1 -ConfigPath references/config.local.json

# Enter the DeepSeek key only in the hidden local prompt. The initializer recommends deepseek-v4-flash,
# records explicit public-data-policy/default-disk-cache acceptance, generates HMAC material, and binds the private config.
# It is initialization-only: existing model/HMAC envelopes are never overwritten, and a failed post-check rolls this run back.
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Initialize-InternDeepSeek.ps1 -ConfigPath references/config.local.json

# These are local operator assertions, not proof of organization approval.
# No organization-approval importer is exposed without a verifiable signed or equivalently trusted external source.
# Each assertion reference is inferred from the validated private config and is not printed or supplied on the command line.
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/New-InternLocalPolicyAssertion.ps1 -ConfigPath references/config.local.json -AssertionType message_history
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/New-InternLocalPolicyAssertion.ps1 -ConfigPath references/config.local.json -AssertionType model_data_policy

# Re-run Preflight after creating both assertions. It checks config-bound local assertions, UAT identity/scope, bounded group discovery, and chat metadata.
# It must not fetch message bodies, invoke the model, read prior state, acquire the state lock, or write state.
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Collect-FeishuDailyCommunication.ps1 -ConfigPath references/config.local.json -Preflight

# -NoPersist regenerates and validates the in-memory proof but never writes state.
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Collect-FeishuDailyCommunication.ps1 -ConfigPath references/config.local.json -Date 2026-07-12 -NoPersist

# Persisted collection must use the same one-shot wrapper as scheduling so the current collector status is safely passed to the generator.
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Invoke-InternDailyScheduledRun.ps1 -ConfigPath references/config.local.json -Date 2026-07-12
```

After the live polling draft succeeds, prepare the long-connection receiver locally. Generate and review `package-lock.json` from the exact `package.json` pin before live use; `node_modules` remains private and Git-ignored:

```powershell
npm ci --ignore-scripts --no-audit --no-fund

# First keep this probe running while selecting long connection and publishing both events in the Feishu console.
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Start-FeishuEventReceiver.ps1 -ConfigPath references/config.local.json -ConnectionProbe

# After robot capability, application scopes, event publication, approval, and group admission are true, enable the strict node.
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Initialize-FeishuEventReceiver.ps1 -ConfigPath references/config.local.json

# Recreate both config-bound policies, then start the receiver. Omit DurationSeconds for continuous operation.
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Start-FeishuEventReceiver.ps1 -ConfigPath references/config.local.json -DurationSeconds 300
```

Scheduling is fixed to `18:00`, `Asia/Shanghai`, and `same_day`. The registration function returns the validated definition to its caller, while the script CLI emits only a fixed preview-success message by default. Neither path creates a Windows task unless the user separately authorizes `-Apply` after confirming the current Windows user, complete v0.11 config, and private state-directory ownership. A scheduled run uses the same mandatory short-lived proof gate:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Register-InternDailySchedule.ps1 -ConfigPath references/config.local.json
```

The runtime authorization, endpoint, scope, topic, model, and state contract is in `references/feishu-read-only.md`.

## Generate Daily Log

```powershell
powershell -ExecutionPolicy Bypass -File scripts/New-InternDailyDraft.ps1 -ConfigPath references/config.local.json -Date 2026-07-08
```

生成结果是 Markdown 草稿，提交前应由人工确认。

Generated Markdown is strict UTF-8 and keeps the existing leading-BOM contract. The paired audit JSON is newly written as BOM-free strict UTF-8 so ordinary `JSON.parse(readFileSync(path, "utf8"))` works; the generator can still read a legacy BOM audit during a same-date rerun. UTF-16 and UTF-32 output are invalid.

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

The test suite uses temporary local fixtures and does not require Pester or network access.

## Limitations

- v0.10.0 does not implement a GitHub collector. The optional GitHub configuration only checks local `gh` availability and authentication state when explicitly enabled.
- Does not collect PR, review, workflow, or GitHub Actions events.
- Does not generate weekly reports or maintain long-term project status.
- Does not perform cross-source semantic merging.
- The current CLI does not infer Workstreams from title similarity; without explicit stable relations, events remain safely unassigned.
- The repository contains a synthetic anonymous historical-format evaluation corpus, not real business history or real Feishu validation.
- The current CLI enforces one primary rendered occurrence even when a legacy config sets `deduplication.enabled=false`; every exact duplicate remains separately traceable in audit.
- Markdown and audit JSON are fully validated in memory and individually replaced atomically, but they are not a single cross-file transaction. A failure between replacements can leave a detectable mismatched pair; subsequent generation fails closed until explicit recovery restores or removes the incomplete pair.
- Cross-run history is durable within each validated same-date audit chain. It is local file lineage, not an immutable or externally administered audit service; deleting or replacing the pair outside the generator can remove that history.
- Does not use an LLM to generate the lightweight summary.
- Codex summaries are heuristic and require human confirmation.
- Final internship logs should always be reviewed before submission.
- The generator's default date follows the machine timezone; pass `-Date` explicitly when it differs from the configured timezone.
- Private JSONL remains plaintext without built-in encryption, ACL hardening, cleanup, or retention management.
- Exclusive append is not fully atomic under extreme power loss.
- The released v0.10.0 manual-summary helper's conservative Chinese personal-name check can still miss rare surname or name boundaries; users must submit only self-authored, already-sanitized summaries.
- v0.11.0 meaning-preserving redaction cannot prove that every organization-specific alias is sensitive; list known aliases in private `sensitiveAliases` and review every candidate.
- v0.10.0 has no Feishu API path. The v0.11.0 release exposes only a separately authorized official read-only collector; arbitrary Feishu reading/search/export, write APIs, client-cache/client-storage/browser access, and UI scraping remain out of scope.
- Release acceptance included one controlled real polling run whose persisted Markdown contained safe engineering communication candidates. That result does not attest another tenant's OAuth grant, message permissions, local-assertion truth, exact DeepSeek model behavior, or data-policy decision.
- Polling cannot prove complete withdrawal observation. Thread history has no start/end-time parameters, so production does not fetch full thread history; topic/thread boundaries yield `partial` and `topicWindowStatus=unverifiable`.
- The long connection has no historical backfill or globally recoverable sequence guarantee. Coverage starts only at a ready continuous watermark; reconnect, queue, protocol, or processing gaps remain visible and permanently prevent a completeness claim for the affected interval. Message edits are observed only by later daily polling reconciliation. The release acceptance machine reached only the official SDK `ready` probe; the target engineering group did not admit the bot under its administrator policy, so real receive/recall events were not accepted and the receiver remains disabled.
- DeepSeek exposes no public `store=false`, ZDR, organization/project binding, or no-tool strict JSON Schema guarantee. Its default disk cache, unknown exact retention period, and public data policy must be accepted before controlled live use; local flags and assertions record only the operator's decision and do not prove external approval.
- First-use credential-store directory creation is followed by root-to-leaf revalidation before any envelope write. A same-user adversarial race could still leave empty directory metadata outside the intended path, but cannot pass the post-create gate or persist credential bytes there; pre-create and verify the private store to remove this first-use metadata window.
- UNC (including forward-slash UNC), device, mapped-network-drive, unavailable-drive, reparse-backed config, and hard-linked daily JSONL paths are deliberately unsupported in v0.10.0; `recordsDirectory` must remain on an allowed local drive and drive-absolute.
- Local drive classification cannot prove that OneDrive, another sync client, or a backup agent is absent. It also cannot attest a SUBST alias destination, physical backing, or sync state; users must select, confirm, and verify a private non-synchronized local location.
