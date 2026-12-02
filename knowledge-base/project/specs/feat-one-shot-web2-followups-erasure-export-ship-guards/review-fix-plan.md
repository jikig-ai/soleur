# Review fix plan — PR #13387 (PANEL_SHA 8e7d372a7d)

Panel: 2 design seats + 14 panel seats + CTO (D1-D4) + CLO (co-member erasure, DSAR co-members).
Rulings are recorded verbatim-summarised in `decision-challenges.md` § Review-phase rulings.
Migration 195 is already applied to shared dev (tenant-integration on this PR), so every schema
change below ships as **migration 196** in this PR, never an in-place edit of 195.

## Unit E — erasure core (apps/web-platform: migration 196, reconciler, ledger, account-delete, sweep, workspace.ts, status script)

- E1 (CLO, P1) account-delete: before step 1.5, read `workspace_members` for `workspace_id=userId AND user_id<>userId`; read failure → refuse deletion before anything is deleted (B-10 pattern). Members remain → skip `reapWorkspaceTenantArtifacts` and `removeGitDataRepo`, drain only the user's own sessions, write the request with terminal `retained_reason='workspace_has_members'`, emit `kind=retained-members-remain` (hash prefix only). Solo → D1. Move the request write (step 3.00) before step 1.5 too (data-integrity P3 / user-impact F4). Fix the false "sole member" comment and the stale "deleteWorkspace did not reap" message.
- E2 (CTO D1) reconciler: delete the `workspace_members` count block; after owner-gone TRUE, `abortAllSessionsForWorkspace(id)` + bounded `drainBeforeReap(waitForWorkspaceSessionsToDeregister)`, then the lease check, then reap. account-delete solo path uses the workspace-keyed drain.
- E3 (CTO D2 + deployment) root proof: real dir + write probe + (≥1 workspace dir OR own `/proc/self/mountinfo` entry whose source is `/dev/mapper/workspaces`, or `/dev/dm-N` whose `/sys/dev/block/<maj:min>/dm/name` is `workspaces`). Reasons `workspaces_root_empty_unmapped`, `workspaces_root_mountinfo_unreadable`. Throttle `root-unverified` hourly per reason. Check mountinfo first; dir scan via `opendirSync` stop-at-first.
- E4 (CTO D3 + migration + perf) mig 196: add `retained_reason text NULL CHECK (retained_reason IN ('workspace_has_members'))` to requests; `record_…request` gains `p_retained_reason` (DROP old signature first); `list_…open(p_host_key, p_limit, p_after_requested_at, p_after_workspace_id)` with owner-gone as inline anti-joins (not the plpgsql fn), excludes retained rows, keyset `(requested_at, workspace_id) > (…)`; DROP old `(text,int)` overload first. Composite index `(requested_at, workspace_id)` replaces the single-column one. `open_ages` excludes retained, orders owner-gone first via anti-joins. `finalize` excludes retained and refuses (finalizes nothing, returns mismatch) when a done row <24h names a host outside `p_roster` (D4). Counts exclude retained. REVOKE/GRANT/COMMENT for every new signature. Verify 196: exactly one pg_proc per RPC name, PK defs for all three tables, the composite index, privileges incl TRUNCATE/REFERENCES/TRIGGER, the new column + CHECK. Down 196 reverses. Reconciler keeps an in-memory cursor, resets on a short page.
- E5 (CTO D4 + security) `idHashPrefix = hashUserId(id).slice(0,8)`; when the pepper is unset, fail loudly (Sentry once) rather than collapsing every id to `pepper_u`. Reap logs use the 8-hex prefix, not the full HMAC (PA-39 claim).
- E6 (security/code-quality P2) `transcriptTargets` also matches `<slug>.orphaned-<digits>` siblings; test with a seeded sibling, two transcript dirs, a symlinked reap root.
- E7 (pattern/code-quality P2) new kind `tick-failed` via `emitAtMostEvery(…, "tick-failed:"+reason, ESCALATION_REPEAT_MS)` with `reason` tag and `extra.cause` (no ids) for `rpc_error`, `service_unavailable`, `reap_failed`, `mark_done_failed`, `proof_error`; ages read in its own try so list/finalize failure never suppresses escalation. `roster-empty` throttled. `identity-unverified` stdout-only when `SOLEUR_HOST_PRIVATE_IP` is empty (deploy canary). Add kinds to `WORKSPACE_TREE_ERASURE_KINDS` + op-contract test.
- E8 sweep: setup failure emits the count line with `errors=1 reason=service_unavailable`.
- E9 (agent-native/test-design P2) `workspace-tree-erasure-status.sh`: per host latest line must be `root=ok paused=0` with no `reasons=`, else `RECONCILER_PAUSED` / `RECONCILER_ROOT_UNVERIFIED` / `RECONCILER_DEGRADED` with distinct exit codes; OK line prints open/failed/max oldest_open_age_s. Fixtures for each.
- E10 tests: parity test SQL↔TS (host-key regex, bucket list, RPC names); ledger unit test (absent-table code map, timeout, attempts); flag wiring test (RUNTIME_FLAGS ↔ flip.sh env map ↔ reconciler paused); DSAR temp reaper start/stop wiring in index.ts; reconciler survivors from test-design (ownerGone filters at escalation/stale-owner, writable-root arms, `transcripts_not_dir`, host-key regex, `mark_done_failed`, roster-mismatch throttle, non-zero finalized).
- E11 down 195/196: `LOCK TABLE … IN ACCESS EXCLUSIVE MODE` before the refusal; refuse while counts has rows unless override; comment.

## Unit X — DSAR export (dsar-workspace-source.ts, git-data-client.ts, dsar-export.ts)

- X1 (CLO) fetch only `+refs/soleur/worktrees/<subject id>/heads/*`; local path scoped the same; manifest `co_member_worktrees_excluded: <count>`; no raw co-member UUID anywhere in the archive; test that a co-member ref is never fetched/materialized.
- X2 (user-impact P1, data-integrity P3) store answers repo-not-found while there is no lease row and no local dir → named skip (`none` with reason `no_saved_workspace`), completed export; auth/host-key/pin failures stay fail-closed. `ws.error` → store (never none) with a test.
- X3 (perf P2) named `EXPORT_FETCH_TIMEOUT_MS` (raise to 120 s), pass the job AbortSignal into fetch + materialize git calls; named constants for the materialize literals.
- X4 (code-quality/security P2) temp reaper every 15 min, max age 1h45m; test `MAX_AGE + INTERVAL <= 2h`.
- X5 (perf P2, pre-existing) export poller in-flight guard.
- X6 (data-integrity P2, pre-existing widened) before upload and before complete, re-read the job; complete/failed UPDATEs conditional on `status='running'`; if no longer running, remove the uploaded object.
- X7 (test-design P3) mixed-stderr classification row (non-transient wins).
- X8 ADR-068 addendum: fix the `unconfigured` → `store_disabled` claim.

## Unit H — merge hooks (.claude/hooks)

- H1 pre-merge-auto-close-scan: quoted `--body-file`/`-F` values extracted (placeholder technique); relative paths resolved against `$WORK_DIR`; bundled `-sF p`; `--subject`/`-t` value scanned; `(.commits|length) >= 100` → deny `commit_list_truncated` (or local `git log` cross-checked against totalCount); restore the #7516 negation-limitation comment and name the rewrite cost in the deny text; test rows for messageHeadline keyword, `git commit -F x && gh pr merge`, each new shape.
- H2 ship-kb-archive-gate: `-h`/`--help` pass-through reads `_census_args` (flag-value-dropped); test rows `-t -h`, `--subject -h`, `-b -h`; placeholder-residue fallback row.

## Unit S — R5 gate + worktree ledger + completion-floor (shell)

- S1 R5 gate: single-use counts any prior attempt of the same run id (`run_attempt > 1` refuses) and any completed run whose conclusion is not `cancelled`-before-apply (refuse on any completed run for the path); skip table header/separator rows and require the class in the last cell; anchor-mutation rows (`^`/`$` of COUNSEL_LINK_RE, `arm's`, `team member`); `next:` clauses on `unclassified`, `product_blocker_open`, `reused`, `concurrent`.
- S2 worktree-manager `_relocate_run_ledgers`: `mv -n -T`; cross-fs copy to `.<name>.partial-$$` then rename, `rm -rf` partial on failure; refuse when `.soleur` or `.soleur/runs` is a symlink; scope the header comment to cleanup-merged (or call relocation from `cleanup_worktrees` too); refusal-arm test rows (library missing, /tmp orphan fallback, relative root).
- S3 completion-floor: test asserts ship SKILL.md and pipeline-tally-render.md pass `--pr "$PR" --branch "$BRANCH"`; attached-with-different-`--branch` row; `--branch -x` usage row; unify the branch-resolve block form across ship SKILL.md copies.
- S4 run-health-schema resolve-run-dir: guard empty basename / trailing slash.

## Unit D — docs, legal, follow-ups (orchestrator)

- Legal (CLO texts verbatim): PP 4.16 + DPD 10.3(b) + GDPR 3.18 members-remain sentence; PP 4.11 owner sentence; DPD 5.3 + PP 8.1 workspace-files sentence; PA-39 terminal disposition + hash-carrier wording; mirrors; re-pin SHAs.
- Runbook: status probe + pause flag (flag-set-role env default) + Sentry kinds; link from alert-reference.json.
- encryption-posture-ledger `web_host.container_writable_layer` kind; plan 190→195 typo; ADR-338 updates (D1-D4, CLO retained state, mig 196).
- Follow-up issues: CLO F1 (P1, blocks #13388 reap), F2 (CPO dialog), F3 (docs after F1), F4 (joined-workspace export); CTO host registry (trigger: 3rd roster key or #12919); deploy-skew request rows for old-image deletions; R5 DNS/default-weight paths; worktree removal paths beyond cleanup-merged; merge-hook trigger-set parity with archive gate; #13272 overlap note.
- Operator before merge: Flagsmith `workspace-tree-erasure-reconciler-paused` must exist (try automation first).
- WIP commit subject f8748070d3 must not reach main's squash body (set explicit squash body at merge or reword).

## Declined / deferred with reason

- Simplicity P3-2/3/5/6/8/9/10 (dedupe loops, root defaults, dead branches, census): deferred to a cleanup follow-up; not correctness. EXTRA_PR removal: keep per Q6 ruling.
- Perf: disk cap on materialization → mitigated by X1 narrowing; follow-up issue for streaming export.
- Perf: orphan sweep batched RPC → follow-up (reads only, N small today).
- D4(i) requested_at reset: no change (CTO).

## Filed follow-ups (2026-12-02)
#13418 (F1 kept-workspace erasure, blocks #13388 reap) · #13419 (F2 delete dialog) · #13420 (F4 joined-workspace export) · #13421 (host registry) · #13422 (R5 dns/default-weight paths) · #13423 (worktree removal paths) · #13424 (merge-hook trigger parity) · #13425 (deploy-skew request rows) · #13426 (loop/root cleanup) · #13427 (streaming export)
