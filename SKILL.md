---
name: intern-skill
description: Draft concise daily internship log drafts on Windows from configured local evidence with deterministic summaries, exact same-source deduplication, SourceStatus, confidence and relevance labels, Agent-versus-human separation, and manual confirmation. Use for ordinary local-first internship journal requests. Use the communication helper only when the user explicitly asks to write a self-authored, already-sanitized engineering communication summary to intern-skill local records. Ordinary requests to summarize, read, search, or export Feishu chats are out of scope; never access Feishu messages, APIs, client caches, or client storage.
---

# Intern Daily Log

Use this skill to prepare a daily internship log draft from local evidence and user-provided notes.

Current released version: v0.10.0 (2026-07-12). Installation and skill discovery are environment-specific states; verify both separately in the active environment.

## Operating Rules

- Work on Windows first. Prefer PowerShell and plain Markdown files.
- Keep ordinary Feishu chat summarization, reading, searching, and export out of scope. The tool does not automatically read Feishu messages or client caches and never accesses Feishu APIs, CLI, OAuth, bots, or client storage for this workflow.
- Run the communication helper only when the user explicitly asks to write a self-authored, already-sanitized engineering communication summary to intern-skill local records.
- Accept only user-authored, user-responsibly sanitized summaries. Pattern checks reduce accidental leakage risk but cannot prove text is not copied from an original conversation. Do not paste chat originals.
- Accept Manual Notes only when they are self-authored and already sanitized. Never paste or export original chats into Manual Notes, and never commit private note files.
- Keep `feishuCommunication` disabled unless the user has prepared a private records directory and explicitly enabled it with a JSON Boolean.
- Apply the shared local-path identity gate to `ConfigPath`: allow ordinary local-relative or local drive-absolute paths only on `Fixed`, `Removable`, or `Ram` drives; reject classic or forward-slash UNC, device namespaces, mapped network drives, unresolved variables, unavailable/disallowed drive types, and any config file or existing ancestor that is a reparse point or HardLink before reading JSON. Inspect existing components lexically from drive root to leaf and never probe a child below a missing, non-directory, or reparse-backed parent. A normal Git-worktree ancestor is allowed for config.
- Open an accepted `ConfigPath` once as a read-only `FileStream` (文件流) that blocks new write/delete handles, repeat the root-to-leaf reparse and HardLink checks while that same stream is held, and read strict UTF-8 JSON only from that stream.
- Require `feishuCommunication.recordsDirectory` to pass the same drive-type gate and remain drive-absolute. Reject UNC/network-share paths, device namespaces, mapped network drives, DOS reserved device-name segments, relative paths, unresolved variables, and reparse points before target filesystem access; inspect components root-to-leaf and do not probe a leaf below an unsafe parent. v0.10.0 has no network-directory opt-in.
- Reject any existing daily communication JSONL reported as `HardLink`; the collector must not read it, and the writer must recheck target safety after obtaining the exclusive stream and before append.
- After the collector opens its read-only stream, recheck the records directory, every ancestor, and the daily target for reparse/HardLink changes before `Length`, read, or parse. A failed second check is `misconfigured` with all communication counts and events at zero.
- Allow an accepted, sanitized communication summary to appear only in the generated draft's event details.
- Never echo a communication summary from helper success output, errors, exceptions, `SourceStatus`, or diagnostics; also never echo record paths, record IDs, fingerprints, sensitive-match fragments, private configuration values, or exception stacks.
- Never place hidden, private, sensitive, or rejected communication content in the generated draft.
- Show configuration changes before applying them.
- Do not modify business code, commit files, push branches, delete files, reset Git state, or rewrite repository history.
- Read from Codex session records and specified Git repositories only when paths are configured or provided by the user.
- When Windows compatibility blocks automation, produce a manual or semi-automatic draft workflow instead of forcing a brittle integration.
- Treat the generated log as a draft. Mark low-confidence or ambiguous items with `[待人工确认]`.

## Workflow

1. Use `references/config.template.json` only as the one-time starting template. Copy it to the private `references/config.local.json` only when that file is missing; otherwise preserve it and ask the user to edit it manually. Replace its `outputDirectory` placeholder only with a private, user-confirmed non-synchronized local absolute directory.
2. Confirm the Git repositories that should be included before editing config.
3. For local Feishu communication summaries, prepare the configured private directory once. Do not create it automatically or place it inside this skill, an installed skill, a Git repository, or a default synced Documents folder. Require the user to confirm a private non-synchronized local absolute location. Confirm its actual backing and that OneDrive, enterprise sync, backup, or similar background synchronization does not cover it; the path gate cannot attest a SUBST alias destination or detect those services reliably.
4. Only after the user explicitly requests the local write and confirms the summary is self-authored and already sanitized, run `scripts/Add-FeishuCommunication.ps1` with only `-ConfigPath`. Keep the confirmation default at No and rewrite or cancel sensitive input.
5. Run `scripts/New-InternDailyDraft.ps1` with the same config path and optional date.
6. Review the dedicated communication section, SourceStatus, and the manual confirmation area. Treat mixed, ambiguous, and completion-claim communication as review-only.
7. Keep the output as a draft unless the user explicitly asks to publish or convert it.
8. For daily local use, pass the same `references/config.local.json` to both the helper and generator with `-ConfigPath`.

## Data Flow

The script keeps a lightweight event layer:

```text
source
  -> optional private communication JSONL
  -> InternEvent
  -> exact same-source deduplication
  -> lightweight relation
  -> filter
  -> deterministic lightweight summary
  -> daily markdown

SourceStatus runs in parallel and reports source availability plus collection and deduplication counts.
```

Each event has:

- date
- source
- confidence
- relevance
- category
- artifactType
- actor
- title
- details
- evidence
- include
- needsHumanReview
- related
- eventKey
- duplicateCount
- eventFingerprint
- reportDisposition

`eventKey` is a stable in-memory event identity. `duplicateCount` records how many exact same-source records the retained event represents.

Deduplicate only events with the same non-empty `eventKey` and matching source identity fields. Never merge Git, Codex, and manual-note events with one another. Do not use matching titles or `related` as deduplication evidence. Keep key collisions, mark them for human review, and report them through `SourceStatus`.

Prefer high-confidence evidence such as Git commits and explicit file changes. Treat Codex session summaries, Feishu notes, and manual notes as medium confidence. Treat model inference as low confidence. v0.10.0 does not collect PR review or CI events.

For accepted communication events, compose the title only from the generic role (`与指导老师` or `与同学`) and fixed communication action (`讨论技术问题`, `开展研发协作沟通`, `确认需求`, or `确认沟通结论`). Keep the sanitized summary only in details formatted as `沟通摘要：...；沟通类型：...；结果：...`. Review-only events may show an accepted sanitized summary in their details; hidden, private, sensitive, and rejected content has no draft representation.

Use `relevance` separately from `confidence`: high-confidence events can still be low relevance and should move to human confirmation instead of the main log.

For Git repositories, prefer one event per commit with the commit message, hash, branch, changed files, repository, and commit time in the event details/evidence. Also record meaningful working-tree changes from `git status` and `git diff --name-only`, while skipping build directories, caches, temporary files, and generated artifacts.

For Codex sessions, read only local JSONL files in the configured date range. Skip developer/system messages. Do not copy full chat content into the draft. Extract only short summaries of the user task, Agent actions, and result status, then keep the session path as evidence.

Report source availability separately as `SourceStatus`. Missing manual notes, missing Git repositories, unavailable Git, or disabled GitHub should not become work events.

Generate the lightweight summary only from filtered events. Reuse existing event titles, apply fixed relevance/confidence/source ordering, enforce `summary.maxItems`, and report deterministic counts. Do not call an LLM or infer new technical conclusions for this summary.

`SourceStatus` includes `eventsCollected`, `eventsAfterDedup`, `duplicatesCollapsed`, and `dedupKeyCollisions` in addition to source-specific status.

## Draft Sections

Use these sections unless the user asks for a different format:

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

The human confirmation section should help the user verify whether unrelated content was removed, Git records are accurate, Agent descriptions are not overstated, and human judgment has been added where needed.

## Scope

The current v0.10.0 release does not include a GitHub event collector, weekly reports, project status, cross-source semantic merging, or LLM-generated summaries. The optional GitHub configuration remains a local `gh` availability/authentication status check only. Its local communication workflow accepts only local user-authored, user-responsibly sanitized communication summaries; it does not automatically read Feishu messages or client caches, and it does not summarize, read, search, export, import, or publish Feishu chats.

Accepted deferred limits include the machine-timezone default date, plaintext JSONL without encryption/ACL/cleanup/retention management, inability to reliably detect OneDrive or other background synchronization on a local path, inability to attest a SUBST alias destination or backing medium, lack of full atomicity under extreme power loss, rare Chinese personal-name boundary misses, and no Feishu API/cache/automatic-import path. Directory choice, actual backing, and sync-policy verification remain the user's responsibility.

## Script

Generate a draft with:

```powershell
powershell -ExecutionPolicy Bypass -File scripts/New-InternDailyDraft.ps1 -ConfigPath references/config.local.json
```

Generate for a specific date:

```powershell
powershell -ExecutionPolicy Bypass -File scripts/New-InternDailyDraft.ps1 -ConfigPath references/config.local.json -Date 2026-07-07
```

The script writes a Markdown draft to the configured `outputDirectory`.

Record a local communication summary before generation when explicitly enabled:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Add-FeishuCommunication.ps1 -ConfigPath references/config.local.json
```
