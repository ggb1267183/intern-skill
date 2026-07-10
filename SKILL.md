---
name: intern-skill
description: Draft concise daily internship log drafts on Windows from manual notes, Codex sessions, and specified Git repository activity. Use when Codex needs an enterprise-style internship journal with exact same-source event deduplication, a deterministic lightweight summary, confidence and relevance labels, Agent-versus-human separation, SourceStatus reporting, and manual confirmation, without modifying business code or performing destructive operations.
---

# Intern Daily Log

Use this skill to prepare a daily internship log draft from local evidence and user-provided notes.

Current version: v0.9.0.

## Operating Rules

- Work on Windows first. Prefer PowerShell and plain Markdown files.
- Treat Feishu as a manual authorization and manual publishing surface unless the user explicitly provides an approved integration method.
- Show configuration changes before applying them.
- Do not modify business code, commit files, push branches, delete files, reset Git state, or rewrite repository history.
- Read from Codex session records and specified Git repositories only when paths are configured or provided by the user.
- When Windows compatibility blocks automation, produce a manual or semi-automatic draft workflow instead of forcing a brittle integration.
- Treat the generated log as a draft. Mark low-confidence or ambiguous items with `[待人工确认]`.

## Workflow

1. Locate or ask for the config file. Prefer `references/config.template.json` as the starting template.
2. Confirm the Git repositories that should be included before editing config.
3. If Feishu is needed, ask the user to complete authorization or provide copied notes manually. Do not request secrets in chat.
4. Run `scripts/New-InternDailyDraft.ps1` with a config path and optional date.
5. Review the generated Markdown draft for missing context, especially ambiguous events in the manual confirmation section.
6. Keep the output as a draft unless the user explicitly asks to publish or convert it.
7. For daily local use, copy `references/config.template.json` to `references/config.local.json` and pass that file with `-ConfigPath`.

## Data Flow

The script keeps a lightweight event layer:

```text
source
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

`eventKey` is a stable in-memory event identity. `duplicateCount` records how many exact same-source records the retained event represents.

Deduplicate only events with the same non-empty `eventKey` and matching source identity fields. Never merge Git, Codex, and manual-note events with one another. Do not use matching titles or `related` as deduplication evidence. Keep key collisions, mark them for human review, and report them through `SourceStatus`.

Prefer high-confidence evidence such as Git commits and explicit file changes. Treat Codex session summaries, Feishu notes, and manual notes as medium confidence. Treat model inference as low confidence. v0.9.0 does not collect PR review or CI events.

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
- 遇到的问题
- Agent解决部分
- 人工介入点
- 失败原因
- 明日改进计划
- 数据源状态
- 人工确认区

The human confirmation section should help the user verify whether unrelated content was removed, Git records are accurate, Agent descriptions are not overstated, and human judgment has been added where needed.

## v0.9 Scope

v0.9 does not include a GitHub event collector, weekly reports, project status, cross-source semantic merging, or LLM-generated summaries. The optional GitHub configuration remains a local `gh` availability/authentication status check only.

## Script

Generate a draft with:

```powershell
powershell -ExecutionPolicy Bypass -File scripts/New-InternDailyDraft.ps1 -ConfigPath references/config.template.json
```

Generate for a specific date:

```powershell
powershell -ExecutionPolicy Bypass -File scripts/New-InternDailyDraft.ps1 -ConfigPath references/config.template.json -Date 2026-07-07
```

The script writes a Markdown draft to the configured `outputDirectory`.
