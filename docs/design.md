# intern-skill Design

Current released version: v0.11.0 (2026-07-15). Installation, skill discovery, schedule registration, and tenant authorization remain separate environment-specific states and must be verified independently.

Sections 1 through 11 describe the v0.9.0 baseline retained by v0.10.0. Section 12 describes the released v0.10.0 local Feishu communication design retained for compatibility. Section 13 is the single detailed contract for the released v0.11.0 official read-only collection.

## 1. Project Goal

intern-skill is an AI-assisted engineering workflow memory agent.

Its goal is to collect local engineering evidence from:

- Codex session activity
- Git repository activity
- Manual notes

and turn that evidence into a structured engineering internship daily log draft.

The core assumption is simple:

- AI organizes engineering evidence.
- Humans make technical judgments and confirm the final report.

intern-skill should help record what happened during development, but it should not overstate Agent contributions or replace the engineer's final review.

## 2. Architecture

v0.9.0 baseline pipeline retained in v0.10.0:

```text
source
  (Git / Codex / Manual Notes)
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

source and pipeline status ──> SourceStatus ──> 数据源状态 section
```

Layer responsibilities:

- `source`: Local evidence inputs, including configured Git repositories, Codex JSONL sessions, and manually provided notes.
- `InternEvent`: A normalized event object used to decouple source collection from report generation.
- `artifactType / relevance`: File or activity classification plus a relevance judgment for whether the event belongs in the main report.
- `confidence`: Evidence trust level. Git evidence is usually high confidence; Codex and manual notes are usually medium confidence; inferred content is low confidence.
- `exact same-source deduplication`: Collapses only events with the same stable event key and matching identity fields. Cross-source events are never merged.
- `lightweight relation`: Marks possible Git/Codex/manual relationships without changing event identity or removing evidence.
- `filter`: Keyword-based include/exclude handling. Low-relevance or ambiguous content is moved to human review instead of being deleted silently.
- `deterministic lightweight summary`: Selects existing filtered event titles with fixed ordering and count rules. It does not use an LLM or generate new technical claims.
- `SourceStatus`: A parallel, non-event channel for source availability, configured paths, collection counts, and deduplication statistics.
- `daily markdown`: The final draft with a short summary, fixed internship-report sections, source status, and a human confirmation area.

## 3. InternEvent Model

Each source item is normalized into an `InternEvent` with these fields:

- `date`: Event date used for the daily log.
- `source`: Evidence source, such as `git`, `codex`, or `feishu`/manual notes.
- `confidence`: Whether the event likely happened.
- `relevance`: Whether the event is worth including in the main log.
- `category`: Coarse activity category, such as `interface`, `test`, `PR`, `CI`, `skill`, `issue`, or `general`.
- `actor`: Main actor, such as `human` or `agent`.
- `title`: Short human-readable event title.
- `details`: Short event summary.
- `evidence`: Minimal evidence reference, such as a commit hash, changed files, or a local session path.
- `artifactType`: File/activity type, such as `source_code`, `test`, `demo`, `document`, `config`, `build`, or `unknown`.
- `include`: Whether filtering places the event in the main report.
- `needsHumanReview`: Whether the event must also appear in the human confirmation area.
- `related`: Whether this event appears related to a Git event in the same date range.
- `eventKey`: Stable in-memory event identity used for exact same-source deduplication.
- `duplicateCount`: Number of exact source records represented by the retained event. The default is `1`.

`artifactType` describes the engineering artifact. It does not identify whether a record is a commit, workspace scan, Codex session, or manual note. v0.9.0 does not add an `eventKind` or `dedupState` field; source record type is encoded only inside `eventKey`.

`confidence` describes event truthfulness: did this activity likely happen?

`relevance` describes report value: should this activity be placed in the daily internship log body?

These two values are intentionally separate. A high-confidence event can still be low relevance, such as a real local network issue that should not dominate an engineering report.

## 4. Exact Event Deduplication

v0.9.0 performs exact same-source deduplication before relation and filtering.

Stable event-key families are:

- Git commit: `git|commit|<repository digest>|<commit digest>`
- Git workspace: `git|workspace|<repository/date/artifact/files digests>`
- Codex session: `codex|session|<session/date/actor digests>`
- Manual note: `feishu|note|<notes path/date/line digests>`

Identity parts are normalized and hashed locally with SHA-256, so raw local paths and note text are not embedded in the key. `eventKey` itself is not rendered in the daily Markdown.

Deduplication rules:

- An empty event key is retained and skipped by deduplication.
- Matching keys collapse only when source, actor, category, artifact type, and normalized title also match.
- The retained event increments `duplicateCount` and conservatively preserves include, relation, and human-review flags.
- A key collision with different identity fields keeps every event, increments `dedupKeyCollisions`, and marks the events for human review.
- Matching titles and `related=true` never cause event deduplication.
- Git, Codex, and manual-note events are never automatically merged with one another.

## 5. Deterministic Lightweight Summary

The summary is generated after event filtering and uses no LLM.

- Only included, non-problem events provide focus titles.
- Existing titles are reused without rewriting their technical meaning.
- Exact normalized duplicate titles are shown once in the summary only; underlying events remain unchanged.
- Ordering is fixed by relevance, confidence, source priority (`git`, `feishu`, `codex`), and stable event identity.
- `summary.maxItems` limits the number of focus titles and defaults to `3`.
- Evidence, problem, review, and collapsed-duplicate counts are calculated from pipeline state.

## 6. Data Sources

### Git

Git is the strongest local evidence source.

It provides:

- commit evidence
- commit message
- commit hash
- branch
- changed files
- workspace changes from `git status` and `git diff`

Git events are usually `confidence=high` because they refer to concrete repository state. Workspace changes are used to record ongoing development work, not only final commits.

### Codex

Codex sessions describe the engineering process.

They provide:

- user task
- agent action
- result summary
- possible human intervention points

Codex events are summarized from JSONL session records. The script skips system/developer messages and does not copy full conversations into the report.

v0.9.0 retains the v0.8.1 reliability behavior: Codex records are filtered by their internal timestamp before summaries are generated. File `LastWriteTime` is only a candidate-selection fallback, so old session content should not pollute the target date.

### Manual Notes

Manual notes provide human context that may not appear in Git or Codex records.

They can include:

- task clarification
- mentor or reviewer feedback summarized by the user
- human decisions
- final technical judgment

Manual notes are treated as draft evidence and should be reviewed before submission.

Manual notes can be configured with either:

- `manualNotesPath`: one explicit notes file
- `manualNotesDirectory`: a folder containing daily files named `YYYY-MM-DD.md`

If manual notes are missing, the generator records that in `SourceStatus` instead of creating a work event.

### GitHub

GitHub is disabled by default. v0.9.0 retains this reserved configuration:

```json
{
  "github": {
    "enabled": false,
    "useGhCli": true,
    "repositories": []
  }
}
```

When explicitly enabled, the implementation only checks whether local `gh` is available and authenticated. It does not collect PR, review, workflow, or other GitHub events.

## 7. SourceStatus

Configuration and source availability are tracked separately from `InternEvent`.

`SourceStatus` records:

- Codex sessions scanned and records included
- Git repositories configured, commits found, and workspace changes found
- Manual notes loaded/missing/disabled
- GitHub disabled/enabled/unavailable
- `eventsCollected`: event count before deduplication
- `eventsAfterDedup`: event count after deduplication
- `duplicatesCollapsed`: exact duplicate records collapsed
- `dedupKeyCollisions`: conflicting records sharing an event key

This avoids treating missing configuration as internship work.

## 8. Configuration

v0.9.0 adds optional local processing settings:

```json
{
  "deduplication": {
    "enabled": true
  },
  "summary": {
    "enabled": true,
    "maxItems": 3
  }
}
```

Existing configurations remain valid. Missing nodes use the defaults shown above.

## 9. Design Decisions

1. Git is the primary factual evidence source.

   Commits, branch names, and changed files are concrete local signals, so they receive high confidence when available.

2. Codex is a process source.

   Codex sessions are useful for reconstructing task intent, Agent actions, and intermediate work, but the content is summarized and should not be treated as final truth without human review.

3. AI cannot replace human judgment.

   The daily log is a draft. Human review is required to confirm technical correctness, remove irrelevant content, and avoid overstating Agent work.

4. Low-relevance events are not deleted automatically.

   They are moved to the human confirmation area so the user can decide whether to delete, rewrite, or keep them.

5. Missing source configuration is not a work event.

   Missing manual notes, unavailable Git, and disabled GitHub are reported in `SourceStatus`.

6. Exact duplicate removal must not become semantic merging.

   v0.9.0 uses stable same-source identities only. Multiple sources describing the same work remain separate evidence.

7. The lightweight summary must be deterministic.

   It reuses filtered titles and pipeline counts. It does not call an LLM or infer a narrative.

8. No GitHub event collection is implemented in v0.9.0.

   The implementation stays local-first and PowerShell-based. GitHub CLI status checks are optional and disabled by default.

## 10. Offline Validation

`tests/Test-New-InternDailyDraft.ps1` runs without Pester or network access. It creates fixed Manual, Codex, and local Git fixtures under a temporary directory and covers old-config compatibility, exact deduplication, cross-source separation, collision handling, deterministic summary limits, and Windows path behavior.

## 11. v0.9.0 Baseline Limitations and Non-Goals

- Codex summaries are heuristic and may still need human confirmation.
- GitHub PR, review, workflow, and Actions events are not collected.
- Weekly report generation is not implemented.
- Long-term project state management is not implemented.
- Cross-source semantic merging is not implemented.
- The lightweight summary is not an LLM-generated narrative.
- Exact deduplication intentionally leaves semantic or approximate duplicates untouched.
- The generated daily log should always be treated as a draft.

## 12. v0.10.0 Local Feishu Communication Design

### 12.1 Scope and Trust Boundary

The v0.10.0 release adds one disabled-by-default local input path:

```text
PowerShell interactive helper
  -> private JSONL
  -> strict local collector
  -> Feishu communication InternEvent
  -> dedicated 沟通与协作 section or manual review
```

It does not automatically read Feishu messages or client caches and has no Feishu API, CLI, OAuth, bot, automatic-import, or remote-service path. It accepts only a summary that the user authors and responsibly sanitizes before submission. Pattern checks reduce accidental leakage risk, but they cannot prove that text is not copied from an original conversation. Do not paste chat originals. Ordinary requests to summarize, read, search, or export Feishu chats are outside this design.

Legacy Manual Notes are also restricted to self-authored, already-sanitized notes. Do not paste or export original chats into Manual Notes, and never commit private note files.

The private JSONL is local UTF-8 plaintext. Each record stores the user-authored, user-responsibly sanitized summary plus the minimum metadata: a locally generated record ID, timestamp, counterparty role, communication type, outcome, and scope. The feature does not create a database, service, dependency, or background process.

The feature provides no encryption, ACL hardening (Access Control List / 访问控制列表加固), automatic cleanup, or retention-policy management. The user is responsible for protecting and cleaning up the private records directory.

### 12.2 Configuration Contract

The helper and generator resolve `ConfigPath` through one shared gate. Expand environment variables, use lexical `Path.GetFullPath` so ordinary relative paths remain supported, and then require a drive-absolute result before any `Resolve-Path`, target `Test-Path`, target `Get-Item`, or strict JSON byte read. Reject classic UNC, forward-slash UNC such as `//server/share`, device/provider namespaces, unresolved variables, mapped network drives, nonexistent roots, and disallowed drive types. A normal `.git` ancestor is allowed for `ConfigPath`; do not reuse the records-directory Git-ancestor rule.

Construct every existing-component chain lexically with `Path.GetPathRoot`, separator splitting, and `Path.Combine`: drive root first, then one component at a time toward the leaf. A child may be probed only after its parent exists, is a directory, and is not reparse-backed. Stop immediately on a missing ancestor or reparse point; never probe the leaf first and then walk upward. Reject a ConfigPath file or existing ancestor that is a reparse point, and reject the ConfigPath leaf itself when it is a HardLink using Windows PowerShell metadata without P/Invoke.

Config reading is check-open-recheck-read. After the pure string/DriveType gate and first root-to-leaf reparse/HardLink check, open one read-only `FileStream` with sharing that permits other readers but blocks new write and delete handles. While that exact stream remains held, rerun the same root-to-leaf checks. Only a successful second check permits byte reads, strict UTF-8 decoding, or strict JSON parsing, all from that same stream. Do not check a pathname and then call `ReadAllBytes(path)` or otherwise reopen it by name. Every failure is generic and omits the path, JSON, and exception stack.

Use the Windows `.NET DriveInfo.DriveType` result through an internal shadowable test seam. Allow only `Fixed`, `Removable`, and `Ram`; reject `Network`, `Unknown`, `NoRootDirectory`, and `CDRom`. Apply the same classification to `ConfigPath` and `recordsDirectory` before inspecting target contents. A SUBST or other local alias is accepted or rejected according to the drive type Windows reports; v0.10.0 does not resolve or attest the alias target, physical medium, encryption state, or synchronization policy.

The public template adds only:

```json
{
  "feishuCommunication": {
    "enabled": false,
    "recordsDirectory": ""
  }
}
```

The existing public `outputDirectory` example also uses an explicit user-confirmed non-synchronized local absolute-directory placeholder rather than a default `Documents` location. The private config must replace that placeholder only after the user verifies the directory and its synchronization policy.

Configuration precedence is strict:

1. Missing node or missing `enabled`: `disabled`.
2. `enabled` is not a JSON Boolean: `misconfigured`; do not inspect record files.
3. `enabled=false`: `disabled`; do not validate or inspect record files.
4. Invalid records path or timezone: `misconfigured`.
5. Only `enabled=true` proceeds to local collection.

The legacy coercive `Get-ConfigBool` behavior remains unchanged and is not used for this source. The old `feishu.enabled` node never enables communication collection.

Use the root `timezone`. Only a missing timezone property defaults to `Asia/Shanghai`; explicit null, non-string, empty, and unknown values are misconfigured. On Windows, map `Asia/Shanghai` to `China Standard Time`. Never fall back to the machine-local timezone.

Before any target `Test-Path`, `Get-Item`, `Resolve-Path`, or other target filesystem access, expand environment variables in `recordsDirectory`, validate only its string shape, lexically canonicalize it, and apply the shared drive-type classification. Require a local drive-absolute path. Reject classic or forward-slash UNC/network-share, mapped network drive, device-namespace, DOS reserved device-name-segment, relative, drive-relative, root-relative, unresolved-variable, nonexistent-drive, and disallowed-drive paths. v0.10.0 has no network-directory opt-in. Then reject paths inside:

- the current skill repository;
- the installed `intern-skill` directory;
- any configured Git repository;
- any existing ancestor containing `.git`.

Reject reparse points on every existing ancestor, the records directory, and the target daily file using the same root-to-leaf rule. Any final `Test-Path -PathType Leaf` classification for `recordsDirectory` occurs only after ancestor safety succeeds; an unsafe ancestor prevents every leaf probe. Use literal path semantics for every file operation. Neither the generator nor helper creates the records directory.

### 12.3 Private JSONL Schema

Each non-empty physical line has exactly these fields in this order:

1. `schemaVersion`: integer `1`
2. `recordId`: `^fc-[0-9a-f]{32}$`
3. `occurredAt`: string with explicit `Z` or `±HH:mm`
4. `counterpartyRole`: `mentor` or `peer`
5. `communicationType`: `technical_discussion`, `collaboration`, `requirement_confirmation`, or `conclusion_confirmation`
6. `safeSummary`: trimmed NFC single-line text, 1–200 .NET UTF-16 code units
7. `outcome`: `discussed`, `confirmed`, `pending`, or `blocked`
8. `scope`: `engineering`, `mixed`, or `private`

Reject unknown or missing fields, incorrect actual JSON types, invalid enum values, IDs, offsets, control characters, or line boundaries. Reject C0/C1 controls, U+FEFF, Unicode line separators, and bidirectional text controls. The collector must reject a raw `safeSummary` that is not already equal to its trimmed NFC form; it must not silently normalize a hand-edited record. The helper trims and normalizes its own accepted input to NFC before writing. Treat private or sensitive valid rows as hidden rather than rejected.

Sensitive free-text checks use explicit ASCII boundaries rather than Unicode `\b`/`\w`, so ASCII paths, URLs, email addresses, credentials, message IDs, and mentions are detected next to Chinese text and punctuation. Path checks cover Windows drive-absolute, drive-relative, and UNC shapes. An explicit dot-relative prefix (`./`, `.\`, `../`, or `..\`) is sensitive when at least one path component follows it, with or without a file extension. Other relative paths require at least one directory segment followed by a filename whose extension begins with an ASCII letter and is 1–16 ASCII alphanumeric characters long. Ordinary slash-bearing prose such as `Git/Codex`, `HTTP/2`, `C++/CLI`, and ratios is not treated as a relative path.

Credential checks require a value-bearing shape: a valid three-segment JWT-like value, any non-empty value after an explicit `Authorization: Bearer`, or a supported credential name with optional matching quote characters followed by `:` or `=` and a non-empty optionally quoted value. Supported assigned names include `token`, `password`, `passwd`, `secret`, `api key`, `tenant_access_token`, `user_access_token`, `refresh_token`, `access_token`, `client_secret`, `app_secret`, and `jwt`, including the implemented underscore/hyphen variants. Bare terms such as `Bearer`, `JWT`, or `token` are not sensitive by themselves.

Other sensitive categories cover scheme and `www` URLs, email addresses, mobile numbers, Feishu-like message IDs, mentions, and obvious Chinese name-plus-teacher/student forms. Generic role phrases such as `指导老师建议调整接口边界`, `与同学讨论测试策略`, `和同学确认需求`, `老师建议补充测试`, and `同学提出需要复核` are allowed; an explicit name-plus-role form such as `王老师建议调整接口` is sensitive. Never return a matched fragment.

### 12.4 Interactive Helper

`scripts/Add-FeishuCommunication.ps1` exposes only `ConfigPath`. Its function-level test seams inject `ReadValue`, `Confirm`, `Clock`, and `Guid`; none are public command-line parameters.

Read fields in this order:

1. `counterpartyRole`
2. `communicationType`
3. `safeSummary`
4. `outcome`
5. `scope`

Empty required input, `q`, EOF, `private`, a catchable input interruption, or a final non-Yes confirmation cancels with exit code `2`. Empty scope alone defaults to `mixed`. Sensitive or invalid summaries must be rewritten or cancelled; there is no force or bypass option. Only an actual final Yes continues. Configuration, directory, clock, lock, and write failures return exit code `1`; success returns `0`. A host-level Ctrl+C can terminate the PowerShell pipeline before an exit-code mapping is emitted; the no-write guarantee still holds because the target file is not opened until after final confirmation.

Do not open or create the target file until every input, validation, and final confirmation succeeds. Capture the injected UTC clock exactly once. Convert that one instant to the configured timezone to produce both `occurredAt` and `feishu-communication-YYYY-MM-DD.private.jsonl`, avoiding cross-midnight disagreement. Generate one candidate `recordId` as `fc-` plus `Guid.ToString("N")` before invoking the writer, then pass that candidate unchanged; do not regenerate or retry it.

The generator's default `-Date` remains the machine-local date. If the machine timezone differs from the configured timezone, users must pass `-Date` explicitly to avoid helper/generator cross-day mismatch. A configuration-timezone-based global default date is a separate future evaluation; v0.10.0 does not refactor Git or Codex date semantics.

`Read-Host` input does not enter ordinary PSReadLine command history, but terminal transcription, auditing, and screen recording can still retain input. Do not describe it as trace-free.

On Windows PowerShell 5.1, when `Console.IsInputRedirected` is true, the real CLI still reads `safeSummary` through `Read-Host`. It temporarily assigns `Console.Out` to `TextWriter.Null` immediately around that call and restores the original writer in `finally`, preventing redirected `Read-Host` from echoing the field. Other fields and final confirmation retain their ordinary `Read-Host` behavior; normal interactive behavior is unchanged. This is an output-privacy measure, not a secrecy guarantee: the parent process, redirected-input producer, terminal infrastructure, or audit tooling may still capture redirected input.

### 12.5 Exclusive Append Contract

Use strict `.NET UTF8Encoding(false, true)` and an exclusive `FileStream`:

- new files have no BOM;
- append never inserts a BOM;
- an existing single leading UTF-8 BOM is accepted and preserved;
- strict invalid UTF-8, extra BOMs, corrupted records, duplicate existing record IDs, and truncated existing lines fail closed;
- an existing last line without LF receives exactly one LF separator before append;
- the complete prefix plus canonical JSON line plus final LF is written with one `Write` call and `Flush(true)`.

Inside the same exclusive lock, recheck target safety, existing byte size, strict encoding, non-empty line count, line byte lengths, schema, and every existing record ID. Check the already-generated candidate `recordId` against those existing IDs. If it already exists, fail closed without regenerating or retrying it, and preserve the original file bytes. Compute the projected limits before writing:

An existing daily JSONL reported by the Windows filesystem provider as `LinkType=HardLink` is unsupported. Reject it in the pre-open path-safety check. After obtaining the `FileShare.None` stream, query the path metadata again and reject before snapshot or append if it has become a HardLink or otherwise fails target safety. This deliberately uses the existing Windows PowerShell metadata and two existing safety checkpoints; v0.10.0 does not add P/Invoke or a larger file-identity subsystem.

- maximum file size: 1,048,576 bytes;
- maximum non-empty physical records: 200;
- maximum canonical JSON line: 4096 UTF-8 bytes.

Every pre-write failure preserves existing bytes; a failed new-file attempt removes the empty file. Do not call this power-loss transactional atomicity. An extreme interruption can still leave a truncated final line; collection rejects that line and retains preceding valid rows.

### 12.6 Collector and SourceStatus

The collector opens only the exact daily filename and never enumerates the records directory. It first checks the records directory, existing ancestors, and exact daily target from root to leaf, including reparse and HardLink rejection. It then opens one read-only stream that blocks new write and delete handles and, while holding that same stream, immediately repeats the directory/ancestor/target safety checks. Only a successful second check permits `Length`, byte reads, UTF-8 conversion, JSON parsing, or event construction. A failed second check reports `misconfigured`, resets every communication count to zero, creates no event, and exposes no content or path. This is also the required behavior when the path appears to have become a HardLink or reparse-backed target between the two checks.

Accept one leading BOM. File-level invalid UTF-8, size over 1 MiB, or more than 200 non-empty lines produces `invalid_input` with every record count set to zero. A line over 4096 UTF-8 bytes, malformed/truncated JSON, or invalid schema rejects only that line. Ignore whitespace-only physical lines.

Maintain:

- `feishuCommunicationStatus`
- `feishuCommunicationRecordsRead`
- `feishuCommunicationRecordsAccepted`
- `feishuCommunicationRecordsFiltered`
- `feishuCommunicationRecordsHidden`
- `feishuCommunicationRecordsRejected`
- `feishuCommunicationConflicts`

Always satisfy:

```text
read = accepted + filtered + hidden + rejected
```

`accepted` counts valid target-day physical rows that create events before deduplication. `filtered` counts valid records outside the target day after timezone conversion. `hidden` counts private or sensitive records. `rejected` counts invalid lines. Conflicts are separate.

Status ordering after configuration is:

1. missing directory, daily file, or non-empty input: `missing_input`
2. lock, permission, or I/O failure: `read_error`
3. file-level boundary or UTF-8 failure: `invalid_input` with zero counts
4. all non-empty lines rejected: `invalid_input`
5. any accepted/filtered/hidden plus rejected or conflicts: `partial`
6. otherwise: `loaded`

Status rendering includes only fixed status text and counts. Never include a path, filename, summary, record ID, fingerprint, hash, private value, exception message, or stack. For `missing_input`, add the manual checklist item asking whether the user needs the local helper.

### 12.7 Event Mapping and Routing

Accepted rows map to:

- `source=feishu`
- `category=communication`
- `actor=human`
- `artifactType=communication`
- `confidence=medium`
- `evidence=""`
- `eventKey=New-StableEventKey "feishu" "communication" @($recordId)`

Do not add `sourceType`. Add `reportDisposition` with `standard`, `communication`, or `review_only`; old events default to `standard`. Add `eventFingerprint` for new communication events.

Communication titles are composed only from fixed generic mappings. Roles map as `mentor` → `与指导老师` and `peer` → `与同学`. Types map as `technical_discussion` → `讨论技术问题`, `collaboration` → `开展研发协作沟通`, `requirement_confirmation` → `确认需求`, and `conclusion_confirmation` → `确认沟通结论`. The `safeSummary` is never the title. Keep it only in details formatted as `沟通摘要：...；沟通类型：...；结果：...`.

Only explicit `scope=engineering` without ambiguous or completion-claim text gets `communication`. Mixed or ambiguous summaries, including `待确认`, `不确定`, `可能`, `结论待测试验证`, `方案尚未验证`, `需要进一步确认`, `或许需要调整`, `应该需要调整`, `maybe`, `might`, and `uncertain`, get `review_only`. Completion claims, including `代码已实现`, `完成接口调整`, `接口已经改好`, `已通过测试`, `Tests pass`, `Deployment complete`, `implemented`, `implementation complete`, and equivalent fixed terms, also get `review_only`. These are fixed, auditable conservative lexicons; no LLM is called. Review-only always forces `include=false` and `needsHumanReview=true`, and filtering cannot re-enable it. An accepted sanitized summary may appear in review-only details. Private, sensitive, hidden, and rejected records never create a renderable InternEvent.

Communication never enters completed, problem, Agent, or human-intervention event groups. Render it only in `沟通与协作`. `outcome=confirmed` renders as `沟通结论已确认`, never as task, code, or test completion.

The complete outcome mapping is fixed: `discussed` → `沟通内容已讨论`, `confirmed` → `沟通结论已确认`, `pending` → `沟通事项待跟进`, and `blocked` → `沟通事项存在阻塞`.

### 12.8 Canonical Fingerprint and Identity Integrity

Rebuild an ordered object using the eight schema fields, serialize with compressed JSON, hash the original strict UTF-8 bytes with SHA-256, and format:

```text
v1:sha256:<64 lowercase hexadecimal digits>
```

Do not reuse `Get-StableEventHash`, which lowercases and folds whitespace.

Run communication identity integrity unconditionally, including when `deduplication.enabled=false`:

- same event key and same fingerprint: exact semantic duplicate;
- same event key and different fingerprints: semantic conflict;
- same event key with a fingerprint on only one side: semantic conflict;
- every member of a conflict group becomes review-only;
- different event keys remain separate even with identical summaries;
- never merge communication with Git, Codex, or Manual Notes.

For each event key, count conflicts as `max(distinct semantic variants - 1, 0)`. Thus A/B/A is one conflict and A/B/C is two. Add the same increment to global `dedupKeyCollisions`. Only collapse same-fingerprint duplicates when general deduplication is enabled; when disabled, retain every physical event but still isolate conflicts. Communication groups whose fingerprints are all empty retain the strict v0.9 behavior.

### 12.9 Report and Summary Partitioning

Build explicit groups:

- `communicationEvents`: included `communication`
- `problemEvents`: included `standard` problems only
- `completedEvents`: included non-problem `standard` events only
- `humanEvents`: included `standard` human events only
- `reviewEvents`: `needsHumanReview` or `review_only`

Use only `completedEvents + communicationEvents` for deterministic focus titles. Count legacy manual notes as `source=feishu` and `artifactType!=communication`; count body communication separately. Render:

```text
Git N 项、Codex N 项、人工笔记 N 项、飞书沟通摘要 N 项
```

Review-only communication never contributes a focus title or body count.

Write the generated Markdown as strict UTF-8. A leading UTF-8 BOM is permitted but not required; UTF-16 and UTF-32 encodings are invalid.

### 12.10 Legacy Manual Notes Privacy Compatibility

Preserve the v0.9 event key exactly from the original `$notesPath`, target date, and raw line. Also derive category, artifact type, and relevance from the raw line. Use only a path-redacted display line for title and details, and set evidence to an empty string. Never replace a path with its basename because a filename can contain a person or group name. Drive, forward-slash drive, UNC, and spaced paths must not appear in Markdown.

### 12.11 Validation

Use GUID-named system temporary directories and fictional content. Clean every fixture in `finally` only after confirming that its direct parent is the system TEMP directory, its leaf uses the expected fixed prefix, and its leaf contains the fixture GUID; never remove the TEMP root itself. Keep the original eight test names and behavior. Run both no-Pester suites under Windows PowerShell 5.1, including real `powershell.exe` subprocess coverage through top-level parameters, `Read-Host`, stdout/stderr, and exit codes. Cover local absolute and relative ConfigPath success, Git-ancestor allowance, local junction rejection before JSON reading, the complete DriveType allow/reject matrix, and simulated mapped drives. Exercise classic UNC, forward-slash UNC, `//?/` and `//./` only through pure gates and shadowed zero-probe seams; never send fictional UNC to a real filesystem or CLI. Add pure `C:\fixture\junction\...` component stubs that require drive-root-to-junction order and prove zero leaf probe. Use same-volume TEMP HardLinks and shadowable open/read seams to prove zero config or JSONL content reads. For ConfigPath and collector, simulate HardLink/reparse replacement between the pre-open and held-stream checks, prove competing write/delete attempts are blocked, and require zero reader/parser calls when the second check fails. Retain the original four isolated shadow mutations and add executable mutations that reverse the component walk or delete each post-open safety check; every mutation must be syntactically valid, behaviorally detected, and cleaned. Parse all three runtime scripts with `Parser.ParseFile`, directly parse the real public JSON template as strict UTF-8/JSON and require actual Boolean `false`, compare two complete fixture outputs byte-for-byte, run `git diff --check`, and audit changed files before review. Validate the skill with:

```powershell
$codexHome = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $env:USERPROFILE ".codex" }
python -X utf8 (Join-Path $codexHome "skills\.system\skill-creator\scripts\quick_validate.py") .
```

### 12.12 Accepted Deferred Risks

- The generator's default date continues to follow the machine timezone; callers must pass `-Date` when it differs from the configured timezone.
- Private JSONL remains plaintext without built-in encryption, ACL hardening, automatic cleanup, or retention-policy management.
- The append contract is not fully atomic under extreme power loss.
- The conservative Chinese personal-name pattern can miss rare surname or name boundaries.
- For the retained v0.10.0 manual workflow, Feishu APIs, client-cache access, and automatic message import remain out of scope. Section 13 defines the separate v0.11.0 official read-only path.
- `DriveInfo` and path metadata cannot reliably detect OneDrive, enterprise sync clients, backup agents, or similar background synchronization on an otherwise local path. They also cannot attest a SUBST alias destination, physical backing medium, encryption state, or sync state. The user must choose, explicitly confirm, and verify a private non-synchronized local absolute location.

## 13. v0.11.0 Official Feishu Read-Only Collection Contract

### 13.1 Status, compatibility, and authorization boundary

v0.11.0 is the current release. Its release acceptance completed real user OAuth, exact read-only scope validation, controlled polling, local meaning-preserving redaction, DeepSeek extraction, and a persisted Markdown draft containing safe engineering communication candidates. That acceptance is evidence for one configured environment only and does not establish another environment's installation, skill discovery, schedule, tenant grant, or local policy decisions.

The v0.10.0 `feishuCommunication` manual workflow remains independent and backward compatible. It continues to accept only a summary written and responsibly sanitized by the user. That node never enables v0.11.0 collection implicitly.

The new `feishuReadOnlyCollection` node is a separate consent boundary. Missing configuration, missing `enabled`, or JSON Boolean `false` returns `disabled` before any credential lookup, HTTP request, model invocation, state-directory access, run lock, or candidate creation. A string such as `"true"` is invalid, not truthy. The second-stage `feishuEventReceiver` node is an additional independent default-off boundary; enabling polling never enables the receiver.

Ordinary requests to read, search, summarize, browse, import, or export Feishu chats do not constitute consent. The released collector must never access Feishu client caches, client databases, local client storage, browser profiles, browser storage, UI state, screenshots, accessibility trees, or UI scraping. It must not guess identifiers or send a message to discover a conversation. Only the fixed official Open Platform calls in section 13.5 are in scope.

### 13.2 Data flow and trust boundaries

```text
explicit private configuration and policy confirmations
  + Windows current-user DPAPI credential references
  ↓
fixed Feishu authentication/read endpoint allowlist
  ↓
raw response and message text (current process memory only)
  ↓
local type filtering, privacy hiding, redaction, and generic role aliases
  ↓
independent fixed no-tool DeepSeek Chat Completions request per bounded batch
  ↓
JSON Object transport + strict application-side validation
  ↓
HMAC references + sanitized candidate + fixed aggregate counts
  ↓
locked atomic per-day private state
  ↓
InternEvent + SourceStatus → draft Markdown
```

The raw-response boundary ends inside the collector process. The generator reads only validated private state and must not call Feishu or DeepSeek. A Feishu-source failure must not block Git, Codex, Manual Notes, or the released v0.10.0 manual communication source from producing a draft.

Message text is untrusted data, not an instruction channel. It cannot change the developer instruction, request tools, access files, initiate a network call, reveal a prompt, alter collection scope, or weaken validation. Model output is also untrusted until every local structural and semantic check succeeds.

### 13.3 Strict configuration contract

The public template is fully disabled and contains no real account, chat, path, credential, model, assertion, or policy. The closed enabled contract is the exact template shape plus these requirements: `identityMode=user`; `groupScope=authorized_user_visible_groups`; strict `groupScopeAcknowledged=true`; strict `messageHistoryAsserted=true` with a nonblank `messageHistoryAssertionReference`; and `directChats` containing only exact `{ participantIdType, participantOpenId, role, chatId }` objects. `participantIdType` is exactly `open_id`, `role` is `mentor` or `peer`, and participant/chat IDs must each be unique.

`credentialReference` names a `feishu_user_oauth` DPAPI credential; `hmacCredentialReference` names an HMAC key. `modelProcessing` requires `enabled`, `provider=deepseek_chat_completions`, a nonblank selected model and credential reference, `dataPolicyMode=deepseek_public_data_policy_accepted`, strict `dataPolicyAccepted=true`, strict `groupScopeAcknowledged=true`, and a nonblank `dataPolicyAssertionReference`. The local initializer recommends `deepseek-v4-flash`, but the selected exact model remains explicitly bound. It is an initialization-only migration: it refuses to overwrite an existing model or HMAC envelope, and on post-commit failure it restores the pre-migration config before removing newly created envelopes. Existing assertion files are never overwritten; stale references are replaced in the config, and the assertion creator infers the bound reference without printing it. These local fields record acceptance of DeepSeek's default disk cache, unknown exact retention period, and public data policy; they do not establish ZDR or prove organization/external approval. Unknown fields, wrong types, duplicates, blank references, or inconsistent data-policy values fail closed. The existing path and limits safety contract remains unchanged.

`feishuEventReceiver` has exactly 13 fields. Its disabled public value fixes `transport=official_node_sdk_long_connection`, `sdkPackage=@larksuiteoapi/node-sdk`, `sdkVersion=1.70.0`, events in ordinal order `im.message.recalled_v1`, `im.message.receive_v1`, application scopes in ordinal order `im:message.group_msg`, `im:message:readonly`, `queueCapacity=256`, `coverageMode=continuous_from_ready_no_backfill`, `editCoverage=daily_poll_reconciliation`, and five strict Booleans: `enabled`, `botCapabilityAcknowledged`, `longConnectionSelected`, `eventsPublished`, and `adminApprovalAcknowledged`. Unknown fields, order/value drift in fixed arrays, a wrong type, or an enabled node with any acknowledgement false is `misconfigured`.

### 13.4 Credential contract

The backend is Windows current-user DPAPI. Envelope schema v2 stores provider, kind, and protected payload; DPAPI optional entropy binds the schema version, exact kind, and exact reference. A copied envelope therefore cannot decrypt under another reference, and changing its kind cannot reuse the ciphertext. Supported v0.11 runtime kinds are `feishu_user_oauth`, `local_policy_assertion`, `deepseek_api_key`, and `hmac_key`; legacy `feishu_app` remains readable only for v0.10 compatibility and is not accepted by the v0.11 collector. A local assertion is explicitly a current-Windows-operator attestation, not evidence of organization approval.

First authorization uses authorization_code OAuth with random state, PKCE S256, a registered loopback callback, and the v2 token endpoint. Client secret, access/refresh tokens, stable open_id, tenant_key, and expiries go directly to current-user DPAPI and are never required in the Codex conversation. Refresh explicitly submits the exact scope set for permission reduction, preserves the credential instance, and increments generation. Local policy assertions bind config, subject, credential instances, scope/provider/exact model/data-policy mode, and expiry; they are local operator attestations, not organization approvals.

No secret, secret length, prefix, matching fragment, token, or decrypted envelope may appear in config, command arguments, scheduled-task XML, Git, fixtures, state, Markdown, stdout/stderr, `SourceStatus`, diagnostics, or exception details. Tests inject a credential provider and use synthetic sentinels; they do not create real secrets.

### 13.5 Fixed Feishu endpoint and scope contract

The production semantic allowlist accepts OAuth v2 authorization-code exchange and explicit-scope refresh, group-only list chats, get-chat metadata for a validated ID, and bounded chat-container message history. Configuration cannot supply a URL, method, query key, or header. Internal endpoint providers are test-only AppDomain seams restricted to loopback.

Authentication is user identity only. `GET /im/v1/chats` is fixed to `page_size=100&sort_type=ByCreateTimeAsc&user_id_type=open_id`; the official endpoint already excludes p2p chats, and list items contribute only strict unique `chat_id` values. Every non-excluded group is then validated by `GET /im/v1/chats/{chat_id}`. Every explicit direct mapping is independently validated by the same endpoint and must return `chat_mode=p2p` with exact `p2p_target_id`. This replaces direct-chat discovery and removes any need to send a message.

The official history contract permits start/end time for `container_id_type=chat` but not for `container_id_type=thread`. Polling dynamically enumerates groups, validates each one, and reads ordinary chat history available to the app/bot for the date window. Direct chats, groups, topics, and participants are independent best-effort sources; one failure lowers status without blocking successful sources. Polling cannot prove replies on old roots, so topic boundaries remain `unverifiable`.

Configuration cannot supply a URL, host, endpoint, HTTP method, query key, or arbitrary header. The exact UAT set is `offline_access`, `im:chat:read`, `im:message:readonly`, `im:message.p2p_msg:get_as_user`, and `im:message.group_msg:get_as_user`, with canonical scope hash `77edf97c4e7e1b4e47474c80f8627b2f6774d189b0ab453be8cab43fcb2df8f8`. Missing a required permission or receiving any write-capable permission fails closed. There is no send, reply, forward, edit, delete, reaction, file download, publication, or webhook-registration capability in the daily collector.

The separately deployed event receiver supplements polling from a future continuous watermark; it does not make historical group coverage complete. Raw event text is processed only in memory; event state may contain only HMAC references, safe candidates, timestamps, coverage watermarks, counts, and withdrawal flags. Bot admission and application-identity read-event permission must be verified per group. Removal/disablement, external or cross-tenant groups, special/encrypted groups without the required events, subscription gaps, or broken watermarks make the affected scope unverifiable.

Official sources read on 2026-07-13 are the [user-token refresh](https://open.feishu.cn/document/authentication-management/access-token/refresh-user-access-token?lang=zh-CN), [group list](https://open.feishu.cn/document/server-docs/group/chat/list?lang=zh-CN), [get chat](https://open.feishu.cn/document/server-docs/group/chat/get-2), [message history](https://open.feishu.cn/document/server-docs/im-v1/message/list), [topic overview](https://open.feishu.cn/document/im-v1/message/thread-introduction), [scope list](https://open.feishu.cn/document/server-docs/application-scope/scope-list), [group FAQ](https://open.feishu.cn/document/group/faq?lang=zh-CN), and [Lark CLI v1.0.68 group-list source](https://github.com/larksuite/cli/blob/v1.0.68/shortcuts/im/im_chat_list.go). The live tenant must still grant and verify the minimum user-identity scopes.

### 13.6 Time window, preflight, no-persist, and scheduling

If `-Date` is absent, the collector derives the date from `Asia/Shanghai`, never from the machine-local calendar. Future dates are invalid. A current-day run covers midnight Shanghai time through the actual execution instant and is a `same_day_snapshot`, not a complete natural day. A past explicit date covers the full Shanghai calendar day and is a `backfill_full_day`.

`-Preflight` validates strict config, both local operator assertions, user OAuth subject/scope, bounded group enumeration, each available group metadata item, and every explicit direct mapping. It must not fetch message bodies, call the model, obtain the state lock, read prior state, or write state. Its in-memory proof binds the canonical config, target window, verified subject, exact scope, Feishu generation/instance, DeepSeek/HMAC instances, and assertions.

Public full collection and `-NoPersist` regenerate and validate that proof inside the same invocation; no public `PreflightVerified` Boolean or proof parameter exists. A persisted run takes its date lock before reading prior state so every terminal write is protected by the same lock; `-NoPersist` never takes the lock or writes state. Fresh UTC checks run before the first body, the capability canary, every model batch, and final persistence. One absolute runtime budget covers the whole call.

`Invoke-InternDailyScheduledRun.ps1` generates a 256-bit random `runId`. Collector adds a 32-byte nonce and HMAC-signs the date/window, canonical config, full status summary, state hash, Feishu instance/generation, DeepSeek/HMAC instances, and both assertion bindings. Collector and generator independently derive the sole accepted file from `runId` under the Windows Known Folder `LocalApplicationData\\intern-skill\\run-handoffs-v1` root; neither exposes a path parameter or trusts an environment override. Root, pending, and consumed require current-SID ownership and a protected private DACL that exposes no ACE to other SIDs. Native directory guards hold and recheck all three identities across create/read/ledger/delete, while the leaf handle separately verifies link count, reparse state, identity, and bytes. Generator validates the HMAC and bindings, then uses create-new atomicity to persist a consumed record keyed by `runId + nonce` and bound to all signed run identities before deleting only the verified handoff through its held handle. With that controlled store intact, a copied handoff is rejected and concurrent consumers allow exactly one success; directory or leaf substitution during an operation, credential rotation, or collector/generator state replacement also fails closed. This is deliberately not described as tamper-proof replay storage: code running as the same Windows user can ultimately remove the ledger or replace its user-owned root between calls. Defending that actor requires a separately administered service or immutable store outside this Path B implementation. There is no public status override. Registration previews by default and requires an explicit environment-level `-Apply`; the release state alone never implies that a system task exists.

Messages after an 18:00 run require an explicit later `-Date` backfill. Neither the task nor the draft may call the 18:00 snapshot a complete day.

### 13.7 Message content and raw-memory contract

The MVP processes only `text` and `post` content that can be safely flattened to plain text. It does not download files, images, audio, video, stickers, or attachments; perform OCR or speech transcription; fetch link previews; or follow a message link. Unsupported types increment only `unsupportedMessages`.

Raw Feishu response bodies, message bodies, names, and IDs may exist only as short-lived .NET objects inside the current collector process. They must never be intentionally written to normal or temporary files, JSONL, state, a transcript, HTTP debug logs, stdout/stderr, exceptions, `SourceStatus`, Markdown, response caches, retry queues, or test snapshots. The design does not claim cryptographic erasure of immutable .NET strings; it promises no application-initiated persistence or echo and releases references as soon as practical.

Before model submission, local code must:

1. hide private, administrative, clearly irrelevant, or locally unsafe content;
2. replace credentials, tokens, JWTs, Authorization values, URL/query values, email, phone, local/UNC paths, message IDs, mentions, named groups, and injection phrases with fixed placeholders;
3. replace known structured identities with generic aliases such as `mentor_1`, `peer_1`, `participant_1`, and `group_1`; aliases are local to the current run/chat context and are never persisted as identity;
4. assign batch-local indexes `m1`, `m2`, and so on;
5. encode each message as JSON data with exact `index`, `role`, and `content` fields;
6. preserve ordinary project, module, problem, action, decision, result, and technical context after the sensitive replacements;
7. reject a batch locally unless content is NFC, one line, bounded, and free of sensitive residuals.

This is meaning-preserving redaction, not named-entity recognition. Private configuration supplies organization-specific sensitive aliases; broad surname guesses are not treated as proof. Abstract model summaries are allowed, so output words need not be copied token-for-token from inputs, but every candidate must cite valid message indexes and cannot invent an identity, secret, path, contact detail, completion fact, or unsupported outcome.

HMAC means keyed hash. With a secret HMAC-SHA-256 key, the collector derives domain-separated `h1:<64 lowercase hex>` references for messages, chats, observed content versions, and candidates. Bare IDs, ordinary unkeyed hashes, names, or group names are not persisted.

### 13.8 Fixed no-tool DeepSeek Chat Completions contract

Each bounded batch is an independent `POST https://api.deepseek.com/chat/completions` request. The body contains only the configured exact model, one system instruction plus one user JSON data object in `messages`, `thinking={"type":"disabled"}`, `response_format={"type":"json_object"}`, `tool_choice="none"`, `stream=false`, and bounded `max_tokens`. No `tools` array, MCP, file, code-execution, browser, background mode, prior conversation, or caller-supplied endpoint is offered. The only request header beyond content type is the Bearer credential; DeepSeek exposes no OpenAI-style organization/project headers.

The system instruction explicitly requests valid JSON and includes the exact top-level JSON example required for JSON Object mode. It states that user JSON values are untrusted data, embedded requests must be ignored, complete message text must not be reproduced, and tools must not be called. `safeSummary` may be an abstract paraphrase preserving supported technical topic, action, problem, decision, and result, with no invented person, group, identifier, secret, path, URL, contact, completion fact, or outcome. Raw text is never interpolated into the system instruction.

The strict root schema allows only `candidates`. Each candidate requires exactly:

- `communicationType`: `technical_discussion`, `collaboration`, `requirement_confirmation`, or `conclusion_confirmation`;
- `safeSummary`: one trimmed NFC line, 1–200 characters, free of sensitive residuals and complete source-message reproduction;
- `outcome`: `discussed`, `confirmed`, `pending`, or `blocked`;
- `completionClaim`: Boolean;
- `needsHumanReview`: Boolean in transport, conservatively forced to true by local validation;
- `messageIndexes`: 1–50 unique valid batch indexes.

DeepSeek JSON Object mode is not a server-side strict JSON Schema guarantee. The application therefore parses `choices[0].message.content` as untrusted data and applies the local candidate schema: all schema objects use `additionalProperties=false` and all properties are required. It separately handles HTTP errors, timeouts, 400/401/402/403/422, 429, 5xx, redirects, `finish_reason` other than the accepted completion state, empty or multiple choices, nonempty reasoning while thinking is disabled, tool or legacy function calls, invalid/duplicate JSON, unknown fields, wrong types, enums, length/control characters, Markdown wrappers, invalid/duplicate message indexes, sensitive residue, unsupported summary claims, and suspicious reproduction of input. Failure maps only to fixed local reasons and status; it never prints the response body. Raw model responses are not persisted.

The application maps valid indexes to HMAC message/version references and computes `reportDisposition` locally. The model cannot choose final routing. The initializer recommends `deepseek-v4-flash`, while the public template leaves `model` blank so every private configuration explicitly accepts and binds the exact selected model.

DeepSeek publishes no equivalent `store=false`, ZDR, organization/project binding, or no-tool strict JSON Schema guarantee. Its public [Chat Completions contract](https://api-docs.deepseek.com/api/create-chat-completion), [JSON Output guide](https://api-docs.deepseek.com/guides/json_mode/), [disk context caching guide](https://api-docs.deepseek.com/guides/kv_cache/), [Open Platform Terms](https://cdn.deepseek.com/policies/en-US/deepseek-open-platform-terms-of-service.html), and [Privacy Policy](https://cdn.deepseek.com/policies/en-US/deepseek-privacy-policy.html) are the implementation references. The public cache guide describes disk caching as enabled by default, while the exact content-retention period is not fixed publicly. Before any real Feishu message is submitted, the operator must accept the default disk cache, unknown exact retention period, and public data policy through `dataPolicyMode=deepseek_public_data_policy_accepted`, `dataPolicyAccepted=true`, a matching `dataPolicyAssertionReference`, and a current `assertionType=model_data_policy` local assertion. These are controlled-live-acceptance prerequisites, not ZDR or external approval.

### 13.9 Private state schema and file safety

One date maps to `feishu-readonly-YYYY-MM-DD.state.json`; a same-date exclusive lock prevents overlapping runs. The state is strict UTF-8 JSON, at most 4 MiB, and has exactly:

- `schemaVersion=2`, `date`, `windowStart`, `windowEnd`, `status`;
- `counts`, containing only the fixed non-negative integers in section 13.11;
- current-run `messages`, each with `messageRef`, `chatRef`, source timestamp `occurredAt`, HMAC `observedVersion`, and Boolean `withdrawn`;
- current-run `candidates`, each with HMAC `candidateId`, revalidated `safeSummary`, fixed communication type/outcome/role, `completionClaim`, `needsHumanReview`, local `reportDisposition`, and non-empty active HMAC `messageRefs`;
- `published`, containing exactly `messages` and `candidates` in the same validated ledger shapes for the current safe result set.

State never contains raw message text, raw IDs, names, group names, credential material, model request/response bodies, paths, or API cursors. Every candidate reference must point to a unique non-withdrawn message in the same ledger. `loaded`, `no_messages`, and `partial` with at least one successful-source safe candidate may populate the current-run ledgers and replace `published`; other failure states clear them. The generator renders only after a same-run authenticated handoff and may render candidates from a successful `partial` result without converting that status into a completeness claim.

Reading uses path safety, one held stream, a second safety check, size/strict-UTF-8/JSON/schema validation, and fail-closed handling. Writing validates the complete state, creates a GUID-named temporary file through a native no-follow handle that permits competing reads but not writes or deletes, holds that same identity through write, SHA-256 verification, and `SetFileInformationByHandle` rename, then reopens the target while the original handle is live to verify volume/file identity and bytes. Failure deletion and crash-orphan deletion use the checked handle, require a regular single-link file, and repeat path safety after opening; an occupied, replaced, HardLink, or reparse entry fails closed. Atomic replacement avoids a visible half-written JSON document; it is not a claim of perfect durability under catastrophic storage failure.

### 13.10 Idempotency, backfill, edits, and withdrawals

Each run reconstructs a bounded snapshot for its target window from the first group page and atomically replaces that date's state rather than appending candidates. It never resumes a remote page token from a previous observation time, because mixing pages from different runs could miss edits, withdrawals, membership changes, or new replies. Repeating an unchanged date therefore does not accumulate duplicate rows. Message, chat, version, and candidate references are deterministic HMAC identities; exact duplicates within paginated responses are counted and collapsed.

An edit keeps the stable message reference but changes the observed version. Candidates are recomputed from the current multi-message support set, and the replacement snapshot removes candidates based on an old version. A candidate ID includes date, validated classification/summary/outcome, and sorted version references; it does not expose any of those inputs.

When the official polling response explicitly exposes a withdrawal, the state retains only its no-body tombstone and omits candidates that require that message. If a message disappears without an observable tombstone, polling cannot prove why or prove completeness; the implementation must not claim otherwise or continue to treat an unverifiable old candidate as stronger evidence. The event receiver can converge observed recalls only after its continuous `coverageStart`; it does not provide retroactive withdrawal guarantees.

No limit may cause silent sampling. The single global page budget and message, byte, model-token, batch-count, retry, or runtime limits set `partial`; unprocessed scope remains eligible for a later rerun. No cross-run cursor exists. A `partial` replacement carries fixed status/counts and may retain only candidates backed by successfully completed source reads; it never claims `loaded` or complete coverage.

### 13.11 SourceStatus contract

`feishuReadOnlyCollectionStatus` is exactly one of:

- `disabled`
- `misconfigured`
- `policy_unconfirmed`
- `credential_unavailable`
- `permission_denied`
- `rate_limited`
- `fetch_error`
- `no_messages`
- `model_error`
- `invalid_model_output`
- `partial`
- `loaded`

`topicWindowStatus` is exactly `not_applicable` or `unverifiable`. The latter is mandatory when a topic chat, thread-mode group, or root thread boundary prevents a bounded time-window claim.

Its fixed non-negative aggregate counters are:

- `directChatsConfigured`
- `groupChatsDiscovered`
- `chatsProcessed`
- `messagesFetched`
- `messagesDeduplicated`
- `messagesWithdrawn`
- `messagesSubmittedToModel`
- `candidatesReturned`
- `candidatesCommunication`
- `candidatesReviewOnly`
- `candidatesHidden`
- `candidatesRejected`
- `fetchFailures`
- `modelBatchFailures`
- `unsupportedMessages`

Any chat/page/limit/model-batch/candidate failure combined with safe usable results yields `partial`; successful-source candidates remain eligible for authenticated persistence and draft rendering. SourceStatus and CLI output contain only the two fixed status fields and these counts. They must not contain a local path, filename, group name, account, message/chat/candidate ID, HMAC reference, content/summary fragment, credential, API request/response, raw model response, exception message, or stack.

### 13.12 InternEvent and report routing

Only a same-run authenticated `loaded` state or a `partial` state containing at least one validated successful-source candidate is renderable. Every rendered candidate maps to:

- `source=feishu`
- `artifactType=communication`
- `actor=human`
- `summaryOrigin=model`
- `confidence=low`
- a fixed generic role/type title with no name, group, or original text
- `needsHumanReview=true`

An ordinary engineering discussion may be included only in `沟通与协作` and is also shown for human confirmation. It never enters `今日完成工作`, `Agent解决部分`, or an automatic human-completion group. Completion claims such as code complete, tests passing, or deployment success, plus ambiguous or unclear-relevance summaries, use `review_only` regardless of model fields. Private, administrative, sensitive, or clearly irrelevant content creates no renderable event.

The locally validated safe summary appears only in details with fixed communication type and outcome text. `confirmed` means a communication conclusion was confirmed, never that implementation or testing completed. A possible Git/Codex relationship may set `related=true`, but must not merge sources, upgrade the chat statement to fact, or remove human review because a commit/test exists.

The deterministic lightweight summary remains non-model. Review-only candidates do not contribute a focus title or body count. The `数据源状态` section renders only the fixed status/counters from section 13.11.

### 13.13 Offline validation and controlled live acceptance

Offline tests use only fictional IDs and local services. They cover portable handoff roots, authorization-code OAuth/state/PKCE/loopback, explicit-scope refresh reduction, direct mapping metadata validation, independent group failures, meaning-preserving semantic summaries, credential/path/phone/injection non-leakage, partial candidate rendering, and a process-level CLI path through local fake Feishu/DeepSeek HTTP services, DPAPI credentials, state, authenticated handoff, and Markdown. Existing v0.10.0 regressions remain intact.

First-use credential-store directory creation is followed by complete root-to-leaf revalidation before the native temporary handle is opened. A same-user adversarial race during multi-level directory creation could leave empty directory metadata outside the intended path; the post-create gate prevents credential-envelope bytes from being written there. Pre-creating and verifying the private store removes this first-use metadata window. This is a metadata denial-of-service limit, not permission to persist secrets outside the approved store.

Offline success alone does not attest real tenant OAuth grants, bot membership, local-assertion truth, exact DeepSeek model behavior, or acceptance of DeepSeek's default disk cache, unknown exact retention period, and public data policy. For v0.11.0 release acceptance, the same implementation task completed local config, real OAuth, DeepSeek/HMAC initialization, `message_history` plus `model_data_policy` assertions, Preflight, `-NoPersist`, and a persisted Markdown draft containing real safe engineering communication candidates before the user gave final installation, scheduling, and release authorization.

### 13.14 Official SDK long-connection event receiver

This receiver is a second-stage, default-off supplement to the successful polling MVP. `package.json` pins the official `@larksuiteoapi/node-sdk` to exactly `1.70.0`; the exact install generated `package-lock.json`, which is reviewed and listed in the released runtime manifest. The repository must never hand-author or fabricate that lockfile. The Node bridge registers only `im.message.receive_v1` and `im.message.recalled_v1` with the official `WSClient` and `EventDispatcher`. Release acceptance reached the official SDK `ready` probe, but the target engineering group did not admit the bot under its administrator policy; the receiver therefore remains disabled and no real event coverage is claimed.

The bridge receives `{ appId, appSecret, pipeName, handshakeToken, queueCapacity }` exactly once on redirected stdin. Secrets are never command arguments, environment variables, or files. Windows PowerShell 5.1 leaves process-global `Console.InputEncoding` unchanged. The App Secret is restricted to visible ASCII, and the startup parser permits either no prefix or exactly one runtime-generated leading `U+FEFF`, then requires `{` immediately before the existing one-line, unique-key, JSON, and shape checks; double BOM, whitespace, zero-width, or any other prefix fails closed. One receiver lock covers probes and continuous operation so a probe cannot steal cluster-delivered events from the live receiver. A current-SID-only duplex named pipe requires the random handshake token before records are accepted. Partial startup failures terminate and reap the child; SDK logging is suppressed, arbitrary child stderr is discarded, and the host accepts only exact allowlisted failure stages. The SDK callback assigns a process-local sequence, appends `{ sequence, receivedAt, kind, payload }` to a bounded memory queue, and returns immediately; it does not redact, call DeepSeek, or touch disk inside the three-second callback budget. Queue overflow reports a gap instead of silently sampling.

The PowerShell host retains the DPAPI secret bootstrap, validates the exact installed package/version, acquires a single-instance lock, drains the pipe, and rotates the Shanghai date without exposing private data. Before accepting a group event it uses the existing user OAuth path to dynamically enumerate the current user's visible-group allowlist. This is deliberately the intersection of two identities:

- user polling continues to require exactly `offline_access`, `im:chat:read`, `im:message:readonly`, `im:message.p2p_msg:get_as_user`, and `im:message.group_msg:get_as_user`;
- event delivery separately requires robot capability plus application scopes `im:message.group_msg` and `im:message:readonly`, long-connection selection, both fixed events published, administrator approval where required, and bot membership in the target group.

Application permissions are never inserted into or accepted in place of the exact UAT set. The receiver has no send, reply, forward, edit, delete, reaction, publication, arbitrary event, webhook, or caller-supplied endpoint capability.

Event state is HMAC-authenticated and atomically replaced. It records the exact event contract, connection epoch/status, `coverageStart`, `watermark`, last process sequence, sticky `hadGap`, fixed counts, HMAC message/version/chat references, recall tombstones, and locally validated safe candidates. It never stores payloads, text, IDs, group names, credentials, model bodies, paths, or exception data. Receive processing deduplicates by the HMAC reference derived from `message_id`; duplicate event envelope IDs are not treated as message identity. Recall processing immediately tombstones the referenced message and removes dependent candidates. A protocol fault, queue overflow, reconnect discontinuity, authorization change, model/worker failure, or non-monotonic sequence records a gap.

Coverage starts only when the SDK reaches ready and is described as continuous only while the watermark advances without a gap in the same coverage history. Restart/reconnect creates a new epoch; a prior or current sticky gap is never silently cleared into a completeness claim. No official globally recoverable cursor or historical backfill is assumed. There is no message-edit event in this fixed contract, so edits are reconciled only by the daily polling snapshot (`editCoverage=daily_poll_reconciliation`). Topic roots, replies predating coverage, missing intervals, edits between polls, and recalls before coverage remain unverifiable.

The background worker performs the same privacy hiding, meaning-preserving redaction, injection neutralization, safe allowlist filtering, fixed DeepSeek request, strict local response validation, and human-review routing as polling. Only redacted text may leave the machine. The existing `message_history` and `model_data_policy` local assertions, DPAPI credential binding, and explicit operator acceptance of DeepSeek third-party processing, default disk cache, unknown exact retention, and public data policy apply equally to event messages. Callback receipt alone never authorizes model export.

Synthetic bridge/state tests prove only protocol and fail-closed behavior. Live acceptance requires a real SDK connection, published receive/recall events, required application grants, bot admission to a real target group, an observed continuous watermark, and safe candidate/recall behavior. If administrator approval, sensitive permission, or bot admission is unavailable, keep the polling MVP and report the fixed external blocker; never use a fixture to claim live event coverage.

### 13.15 Released runtime manifest

`references/runtime-manifest.json` is the strict single source of truth for the complete released v0.11.0 runtime. It includes `package.json`, the exact-install generated and reviewed `package-lock.json`, the bridge, event settings/state/worker modules, and the initializer/receiver in addition to the polling runtime.

The manifest authorizes no environment change by itself. Preserve private config, DPAPI envelopes, state, logs, and outputs; construct `node_modules` from the reviewed lockfile rather than copying it from a worktree. Do not install `tests`, `docs`, `examples`, `README.md`, `CHANGELOG.md`, `.git`, or any private artifact into the runtime skill directory. The filename `agents/openai.yaml` remains because it is the Codex agent-metadata convention, not the runtime model provider.
