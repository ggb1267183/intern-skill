# intern-skill Design

Current version: v0.9.0.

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

Current pipeline:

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

## 11. Current Limitations and Non-Goals

- Codex summaries are heuristic and may still need human confirmation.
- GitHub PR, review, workflow, and Actions events are not collected.
- Weekly report generation is not implemented.
- Long-term project state management is not implemented.
- Cross-source semantic merging is not implemented.
- The lightweight summary is not an LLM-generated narrative.
- Exact deduplication intentionally leaves semantic or approximate duplicates untouched.
- The generated daily log should always be treated as a draft.
