# Changelog

## Unreleased - v0.10.0 development

- Add a disabled-by-default, local-only interactive helper that accepts only user-authored, user-responsibly sanitized Feishu engineering communication summaries and does not automatically read Feishu messages or client caches.
- Add strict private JSONL validation, Windows PowerShell 5.1-safe UTF-8 append behavior, exclusive locking, bounded input, and record identity checks.
- Harden local communication input against U+FEFF, non-canonical NFC, Unicode-adjacent ASCII paths/URLs/emails/IDs/mentions, quoted and unquoted credential assignments, explicit personal names, and expanded completion or ambiguity claims; document that pattern checks reduce risk but cannot prove input is not copied chat text, and explicitly forbid pasting chat originals.
- Add a Feishu communication collector with timezone-aware daily filtering, privacy hiding, detailed SourceStatus counts, canonical fingerprints, and conflict isolation independent of the general deduplication switch.
- Add `reportDisposition` routing and a dedicated `沟通与协作` section while keeping mixed, ambiguous, sensitive, private, and completion-claim records out of the main body.
- Keep legacy Manual Notes event keys compatible while removing real Manual Notes paths and filenames from generated Markdown.
- Add offline coverage for strict configuration, schema and UTF-8 boundaries, identity conflicts, deterministic output, cancellation, real CLI write failures, BOM/LF append behavior, Markdown encoding, outcome mapping, mutation detection, and zero-write privacy cases.
- Strengthen offline validation with ordinal and type-aware assertions, true byte-by-byte comparisons, real PowerShell CLI subprocess coverage, end-to-end conflict routing, and writer-boundary fixtures.
- Generate one candidate record ID before invoking the writer, then verify uniqueness inside the exclusive lock and fail closed without regeneration or retry.
- Add one shared `ConfigPath` and `recordsDirectory` drive-origin gate: allow `Fixed`, `Removable`, and `Ram`; reject classic and forward-slash UNC, device namespaces, mapped network drives, unavailable/disallowed drive types, unresolved variables, and reparse-backed paths before target I/O. Inspect existing components lexically from drive root to leaf and never probe below an unsafe parent. `ConfigPath` retains normal local-relative support while `recordsDirectory` remains local drive-absolute.
- Reject reparse-backed or hard-linked ConfigPath files, open one read-only stream, repeat root-to-leaf identity checks while it is held, and read strict UTF-8 JSON only from that same stream.
- Reject hard-linked daily JSONL targets before collector reads or writer opens; recheck collector safety while its read stream is held before `Length`/read/parse, and recheck writer safety while the exclusive stream is held. A failed collector recheck is `misconfigured` with zero counts/events, and linked/outside bytes remain unchanged.
- Restrict Manual Notes to self-authored, already-sanitized content; forbid pasted/exported chat originals and committed private notes.
- Add offline coverage for ConfigPath Git-ancestor/junction boundaries, root-to-leaf pure stubs, the DriveType seam, slash-form UNC zero-probe cases, real TEMP HardLinks, held-stream ConfigPath/collector rechecks, post-open writer rechecks, and executable shadow mutations that catch reversed traversal or deleted second checks. Document that local path checks cannot reliably detect OneDrive or other background synchronization or attest SUBST backing, so directory choice and verification remain the user's responsibility; public output and private-input examples now use explicit user-confirmed non-synchronized local placeholders instead of default `Documents` locations.

v0.9.0 remains the latest released and installed version. v0.10.0 remains an Unreleased candidate; it is not tagged, released, or installed.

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
