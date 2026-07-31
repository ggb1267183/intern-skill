# Changelog

## v0.12.0 integration candidate - 2026-07-31

- Add immutable safe InternEvent occurrence tracking with canonical/duplicate/collision lineage, preserved excluded records, v0.10/v0.11 eventKey compatibility, and no title-similarity cross-source merge.
- Add strict Workstream reference views and exactly one current primary Attribution per current event.
- Separate `completed`, `progress`, `problem_discovered`, `blocked`, and `evidence_only`; linked verified evidence is required for completion, problems, and blockers, while model candidates remain capped at evidence-only.
- Add per-source SourceStatus and one-to-one CutoffMetadata with explicit disabled, not-configured, failed, partial, truncated, and unverifiable states.
- Generate a fixed-ten-section Markdown human view plus a strictly validated audit JSON sidecar; excluded and duplicate events remain in audit, and all-disabled Feishu details stay out of Markdown.
- Persist same-date event and evidence-fact lineage across runs with generation IDs, prior-generation snapshots, a Markdown generation marker, and an exact UTF-8 artifact hash. Serialize concurrent generation, reject human-modified or corrupt prior pairs, and detect the non-transactional between-file replacement window.
- Withhold prior-only events from the current human view to prevent stale replay, and preserve changed occurrences as deterministic superseding event revisions instead of overwriting old evidence.
- Restrict production outcome upgrades to independently verifiable facts from supported adapters: Git commits yield progress, while Codex tool payloads, workspace snapshots, task-complete text, model/Agent claims, and free-text blockers remain evidence-only until a versioned call/result envelope can be verified.
- Read bounded Codex JSONL as a rolling tail through EOF and implement `includeRecentDays` as candidate-file lookback while retaining target-date record filtering.
- Enforce real JSON booleans for every production gate; missing properties alone receive defaults.
- Write new audit JSON without a UTF-8 BOM for standard JSON consumers while retaining legacy-BOM read compatibility; distinguish current-view counts from current-and-historical ledger totals in the Markdown status.
- Resolve a configured Git application name such as `git` through the application command path and report unavailable commands with an explicit safe failure code instead of misdiagnosing the repository.
- Apply a final persistence-boundary credential scrub for labelled secrets, Bearer/JWT values, cloud access-key IDs, common provider tokens, and private-key material; restrict sibling `archived_sessions` discovery to the standard `.codex\sessions` layout.
- Preserve v0.10 manual notes and manual communication, v0.11 Feishu permission/credential/state boundaries, legacy summary/SourceStatus text, CLI parameters, generic failure text, and existing offline safety tests.
- Add reliability, event/workstream/rendering, evaluation, integration, release-hardening, fault-injection, concurrency, and synthetic anonymized historical-format evaluations. This candidate does not expand Feishu coverage and is not installed or published.

## v0.11.0 - 2026-07-15

- Include same-day Codex conversations after they move from `sessions` to sibling `archived_sessions`, deduplicate the same rollout across both locations by session UUID, and allow `codex.maxSessions=0` to collect every matching session.
- Add a default-off, explicit-consent Feishu read-only collection candidate that uses only documented Feishu Open Platform read APIs. Ordinary Feishu reading, search, summarization, and export requests remain out of scope; client caches, client storage, browser data, and UI scraping are prohibited.
- Keep raw message bodies in process memory only, locally remove identifiers and sensitive text before model submission, assign generic role aliases, and isolate message content as untrusted data so embedded prompt instructions cannot change the task.
- Replace the fixed engineering/grammar lexical projection with meaning-preserving redaction for credentials, tokens, URL queries, email, phone, paths, Feishu IDs, mentions, configured aliases, and prompt injection. Preserve normal project/module/problem/action/result context and allow supported abstract summaries while retaining strict JSON, message-index, length/enum, sensitive-residual, and full-message-reproduction checks.
- Add fixed DeepSeek Chat Completions extraction with `provider=deepseek_chat_completions`, initializer-recommended `deepseek-v4-flash`, `thinking.type=disabled`, `response_format.type=json_object`, `tool_choice=none`, `stream=false`, bounded batches, fixed failure states, and low-confidence human-review routing. No tools array, MCP, file access, browser, code execution, or background mode is available; strictness is enforced by local JSON/schema/enum/message-reference/length/sensitive-residual rejection because DeepSeek publishes no no-tool strict JSON Schema guarantee.
- Add first-use authorization-code OAuth with state, PKCE S256, loopback callback, v2 token exchange, DPAPI-only secrets/identity, and explicit-scope refresh reduction. Add a local direct-chat wizard that accepts `open_id + chat_id + mentor/peer`, validates `p2p_target_id`, and never sends discovery messages.
- Add Windows current-user DPAPI schema-v2 references for user OAuth, config-bound expiring `message_history`/`model_data_policy` local assertions, `deepseek_api_key`, and HMAC secrets. Bind DPAPI entropy to schema version, kind, and reference so cross-reference copies and cross-kind reuse fail. Persist only HMAC-derived references, sanitized message-version state, model candidates, and fixed counts.
- Add `scripts/Initialize-InternDeepSeek.ps1`, which recommends `deepseek-v4-flash`, accepts the DeepSeek key only through a hidden local prompt, generates HMAC material internally, writes both credentials to current-user DPAPI, atomically binds `dataPolicyMode=deepseek_public_data_policy_accepted`, `dataPolicyAccepted=true`, and a nonblank `dataPolicyAssertionReference`, and performs a post-write consistency check. It is initialization-only, never overwrites an existing model/HMAC envelope, and restores the original config before cleaning up newly created credentials if verification fails. Controlled live use requires explicit acceptance of DeepSeek's default disk cache, unknown exact retention period, and public data policy.
- Add one global page budget across group discovery, chat metadata, and direct/group history; Retry-After plus bounded exponential retry; per-day run locking; and atomic schema-v2 state replacement. Direct chats and groups are isolated best-effort sources: one failure lowers status without suppressing other successful candidates, while topic/old-reply boundaries remain `unverifiable`.
- Add config-bound, maximum-24-hour DPAPI `local_policy_assertion` records with hashed Windows-SID issuer, interactive-local source, subject/credential-instance bindings, and explicit documentation that they do not prove organization approval.
- Bind Feishu credentials, local assertions, and the ten-minute random-nonce proof to stable user/tenant/app identity and actual scopes; bind DeepSeek to credential instance, `deepseek_chat_completions`, exact model, fixed JSON Object/no-tool/non-thinking/non-streaming capability, and accepted data-policy mode. Recheck with fresh UTC before bodies, model capability, every model batch, and final state; expiry or clock rollback fails closed.
- Add an independent OAuth refresh lock and generation CAS so one concurrent refresh commits, waiters re-read the winner, failed refreshes release the lock, and older responses cannot overwrite newer tokens. Manual Force replacements rotate `credentialInstanceId`; normal refresh preserves it.
- Bind state and credential temporary-file creation, SHA-256 verification, handle-based rename, target identity verification, and failure/orphan deletion to checked native file handles that reject competing writes and deletes. Replace the public status override with a cryptographic one-shot run handoff binding config/window/status/state/credential/assertion identities. Derive its sole path from `runId` under the Windows Known Folder LocalApplicationData root (never an environment override), require current-user ownership plus protected private DACLs, hold stable directory and leaf handles across operations, and atomically persist a `runId + nonce` consumed record so an intact controlled store rejects copied handoffs and permits exactly one concurrent consumer. Explicitly document that user-owned storage cannot guarantee persistent replay rejection against code already running as the same Windows user.
- Dynamically enumerate current-user-visible groups, read the date-window history the app/bot can access, isolate failures per group, and keep topic completeness honest. Enforce the exact UAT set `offline_access`, `im:chat:read`, `im:message:readonly`, `im:message.p2p_msg:get_as_user`, and `im:message.group_msg:get_as_user`; missing required permissions or any write-capable grant fails closed. The canonical scope hash is `77edf97c4e7e1b4e47474c80f8627b2f6774d189b0ab453be8cab43fcb2df8f8`.
- Add a separately default-off official Feishu long-connection receiver pinned to `@larksuiteoapi/node-sdk@1.70.0` and only `im.message.receive_v1` plus `im.message.recalled_v1`. Keep the SDK callback inside the three-second budget by performing only bounded in-memory enqueue; process redaction, fixed DeepSeek extraction, strict validation, and safe-candidate persistence in the background worker. Keep application scopes `im:message.group_msg`/`im:message:readonly` separate from the exact five user OAuth polling scopes.
- Make the Windows PowerShell 5.1 bridge bootstrap deterministic without mutating process-global console encoding: require the App Secret to be visible ASCII, allow at most one runtime-generated leading transport BOM, and reject every other prefix before strict JSON parsing. Report child failures only as allowlisted fixed stages, suppress exception text and Node default stacks, terminate partially started children on every bootstrap failure, and use one receiver lock plus a current-SID-only duplex named pipe for both probes and continuous operation.
- Add HMAC `message_id` deduplication, recall tombstones, connection epoch, `coverageStart`, `watermark`, sequence/count tracking, and sticky gap state. Start coverage only from an observed ready continuous watermark; never claim historical backfill or completeness across reconnect, queue, protocol, authorization, model, or worker gaps. Reconcile edits only through the daily polling snapshot because the fixed event contract has no message-edit event.
- Add a process-level CLI end-to-end test with local fake Feishu/DeepSeek HTTP services covering collection, DPAPI credentials and policies, state, authenticated handoff, semantic extraction, partial-capable draft rendering, and non-leakage of credentials, paths, phone numbers, injection text, and Feishu identifiers.
- Integrate v0.11.0 candidates into the existing draft pipeline with `summaryOrigin=model`, `confidence=low`, human confirmation for every model-derived item, `review_only` routing for completion/ambiguity/unclear relevance, and expanded fixed-only `SourceStatus` counters.
- Add a fixed `18:00` `Asia/Shanghai` `same_day` schedule wrapper and a registration command that validates and previews by default; system task creation still requires a separate explicit `-Apply` authorization, and scheduled collection uses the same mandatory preflight gate as public full and `-NoPersist` runs.
- Preserve the released v0.10.0 manual, self-authored, already-sanitized communication workflow and its private JSONL compatibility.
- Record the acceptance boundary honestly: one controlled environment completed real OAuth, exact read-only polling scopes, DeepSeek processing, `-NoPersist`, persisted collection, and a Markdown draft containing safe engineering communication candidates. Polling still cannot prove every withdrawal and thread history cannot be time-bounded. The official SDK reached a real `ready` connection probe, but the target engineering group did not approve bot admission, so the receiver remains disabled and this release does not claim published receive/recall-event, continuous-watermark, historical, old-topic, or withdrawal completeness. DeepSeek publishes no `store=false`, ZDR, organization/project binding, or no-tool strict JSON Schema guarantee; explicit acceptance of third-party processing, its default disk cache, unknown exact retention period, and public data policy remains mandatory for controlled live use.

## v0.10.0 - 2026-07-12

- Add a disabled-by-default, local-only interactive helper that accepts only user-authored, user-responsibly sanitized Feishu engineering communication summaries; it has no Feishu API, CLI, OAuth, bot, client-storage, or remote-service path and does not automatically read, summarize, search, export, or import Feishu chats or access client caches.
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
