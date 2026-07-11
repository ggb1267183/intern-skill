# intern-skill Design

Current released version: v0.10.0 (2026-07-12). Installation and skill discovery are environment-specific states and must be verified separately in each environment; this repository does not assert either state for the current machine.

Sections 1 through 11 describe the v0.9.0 baseline retained by v0.10.0. Section 12 describes the released v0.10.0 local Feishu communication design.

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
- Feishu APIs, client-cache access, and automatic message import remain out of scope.
- `DriveInfo` and path metadata cannot reliably detect OneDrive, enterprise sync clients, backup agents, or similar background synchronization on an otherwise local path. They also cannot attest a SUBST alias destination, physical backing medium, encryption state, or sync state. The user must choose, explicitly confirm, and verify a private non-synchronized local absolute location.
