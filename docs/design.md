# intern-skill Design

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
  ↓
artifactType / relevance
  ↓
filter
  ↓
confidence
  ↓
lightweight relation
  ↓
SourceStatus
  ↓
daily markdown
```

Layer responsibilities:

- `source`: Local evidence inputs, including configured Git repositories, Codex JSONL sessions, and manually provided notes.
- `InternEvent`: A normalized event object used to decouple source collection from report generation.
- `artifactType / relevance`: File or activity classification plus a relevance judgment for whether the event belongs in the main report.
- `filter`: Keyword-based include/exclude handling. Low-relevance or ambiguous content is moved to human review instead of being deleted silently.
- `confidence`: Evidence trust level. Git evidence is usually high confidence; Codex and manual notes are usually medium confidence; inferred summaries are low confidence.
- `lightweight relation`: Heuristic linking between Git events and Codex/manual events based on repository names, project keywords, file paths, and activity text.
- `SourceStatus`: Non-event status reporting for source availability, configured paths, and collection counts.
- `daily markdown`: The final draft with fixed internship-report sections and a human confirmation area.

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
- `related`: Whether this event appears related to a Git event in the same date range.

`confidence` describes event truthfulness: did this activity likely happen?

`relevance` describes report value: should this activity be placed in the daily internship log body?

These two values are intentionally separate. A high-confidence event can still be low relevance, such as a real local network issue that should not dominate an engineering report.

## 4. Data Sources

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

v0.8.1 filters Codex records by their internal timestamp before generating summaries. File `LastWriteTime` is only a candidate-selection fallback, so old session content should not pollute the target date.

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

GitHub is disabled by default. v0.8.1 reserves this configuration:

```json
{
  "github": {
    "enabled": false,
    "useGhCli": true,
    "repositories": []
  }
}
```

When enabled, the current implementation only checks whether `gh` is available and authenticated. It does not collect PR review or workflow run events yet.

## SourceStatus

Configuration and source availability are tracked separately from `InternEvent`.

`SourceStatus` records:

- Codex sessions scanned and records included
- Git repositories configured, commits found, and workspace changes found
- Manual notes loaded/missing/disabled
- GitHub disabled/enabled/unavailable

This avoids treating missing configuration as internship work.

## 5. Design Decisions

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

6. No direct GitHub API is used in v0.8.1.

   The implementation stays local-first and PowerShell-based. GitHub CLI checks are optional and disabled by default. It does not automatically read PR review threads, GitHub Actions logs, or remote repository metadata.

## 6. Current Limitations

- Codex summaries are heuristic and may still need human confirmation.
- PR review content is not read automatically.
- GitHub Actions results are not read automatically.
- Long-term project state management is not implemented.
- Event deduplication is limited to lightweight matching.
- The generated daily log should always be treated as a draft.
