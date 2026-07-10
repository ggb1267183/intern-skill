# Changelog

## v0.9.0 - 2026-07-10

- Add `eventKey` as a stable in-memory identity for exact same-source events.
- Add `duplicateCount` to record how many exact source records a retained event represents.
- Add exact same-source event deduplication for Git commits, Git workspace events, Codex sessions, and manual-note lines.
- Keep Git, Codex, and manual-note evidence separate; matching titles and relations do not trigger deduplication.
- Keep event-key collisions, mark them for human confirmation, and report collision counts.
- Add a deterministic lightweight daily summary based on filtered event titles and fixed ordering rules.
- Add `eventsCollected`, `eventsAfterDedup`, `duplicatesCollapsed`, and `dedupKeyCollisions` to SourceStatus.
- Add backward-compatible `deduplication` and `summary` configuration with default-enabled behavior.
- Add offline Windows PowerShell 5.1 tests using temporary Manual, Codex, and local Git fixtures without Pester or network access.
- Keep GitHub collection, weekly reports, project status, semantic merging, and LLM-generated summaries out of scope.

## v0.8.1 - 2026-07-09

- Filter Codex JSONL records by internal timestamps, using file `LastWriteTime` only as a candidate fallback.
- Add SourceStatus reporting for source availability and collection counts.
- Add `manualNotesDirectory/YYYY-MM-DD.md` support.
- Mark Git workspace scans with collection time and move historical scan-state mismatches to human review.
- Reserve disabled-by-default GitHub configuration and add local `gh` availability/authentication status checks without event collection.

## v0.8 - 2026-07-09

- Add Git repository analysis.
- Add per-commit InternEvent generation.
- Add workspace change analysis from `git status` and `git diff`.
- Add Codex session JSONL parsing.
- Add relevance scoring.
- Add artifactType classification.
- Add human intervention extraction.
- Improve internship-oriented daily report structure.
- Improve Windows PowerShell compatibility.

## v0.5

- Add InternEvent pipeline.
- Add event filtering.
- Add confidence levels.
- Add fixed daily log sections.
- Add manual confirmation area.

## v0.1

- Initial skill setup.
- Add basic daily internship log draft generation.
- Add manual note support.
- Add basic Codex and Git source placeholders.
