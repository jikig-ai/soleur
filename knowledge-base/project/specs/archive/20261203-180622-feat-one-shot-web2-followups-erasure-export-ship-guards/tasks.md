---
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-02-fix-web2-followups-erasure-export-ship-guards-plan.md
pr: 13387
closes: [13373, 13384]
refs: [13364, 13366, 13365, 13351, 12986]
---

# Tasks: web-2 follow-ups (ship guards, cross-host erasure, export source, R5 gate)

Every task is RED first (`cq-write-failing-tests-before`). The guard mutation rows run as RED cases.
No task dispatches, redeploys, flips the sweep, or wipes a volume. `ci-deploy.sh`, `cloud-init.yml`
and the `Dockerfile` are not touched; they belong to #13365.

## 1. Setup

- 1.1 Re-verify the migration ordinal and the ADR ordinal (338) against `origin/main`. The plan said 190; the ledger landed as migration 195, with 196 (retained rows, paging) and 197 (hosts heartbeat, late members) from the review rounds.
- 1.2 Run `bash apps/web-platform/scripts/check-tc-document-sha.sh` once, to locate every SHA pin the legal edits will move.

## 2. Phase 1: merge hooks (#13373)

- 2.1 RED: in both hooks' `.test.sh`, add one fixture row per spelling: `--body-file <p>`, `--body-file=<p>`, `-F <p>`, `-F<p>`, each with and without `--match-head-commit`. Add the Guard 1 and Guard 2 mutation rows and a row-count floor.
- 2.2 `ship-kb-archive-gate.sh`: route the `_pos_scan`, `--match-head-commit` second-positional and `-R` censuses through `_drop_flag_values`, including the glued forms. `pre-merge-rebase.sh` is not touched.
- 2.3 `pre-merge-auto-close-scan.sh`:
  - 2.3.1 Extend `gh pr view` to `--json title,body,commits`.
  - 2.3.2 Always scan the body file and each commit's headline plus body.
  - 2.3.3 Deny when the read fails or `commits` is empty.
  - 2.3.4 Rewrite the deny text's Fix paragraph (AC-2).
- 2.4 Before marking the PR ready, run both hooks on this branch's own merge arm (AC-17b).

## 3. Phase 2: run ledgers (#13384)

- 3.1 RED: `plugins/soleur/test/worktree-manager-cleanup-merged-run-ledger.test.sh` covers Guard 3 rows 1–6, the `-dup-N` collision and the must-PASS row.
- 3.2 `cleanup_merged_worktrees()`:
  - 3.2.1 Before every removal arm, move every `.soleur/runs/*` to `$(_session_state_root)/runs/`.
  - 3.2.2 On a name collision, move it as `-dup-N` with the `lib/tmp-classify.sh` idiom (`mv -n` plus a post-check); never overwrite.
  - 3.2.3 Refuse when the root is the `/tmp` fallback, empty, or `_SS_LIB_MISSING` is set.
  - 3.2.4 On a failed move, skip the worktree with a visible notice.
- 3.3 `completion-floor.sh`: add `--pr`/`--branch`, keeping `EXTRA_PR` as a fallback. `pipeline-tally.sh` is unchanged.
- 3.4 Ship close-out:
  - 3.4.1 At both sites, check `[[ -n "$BRANCH" && "$BRANCH" != HEAD ]]`, falling back to `gh pr view --json headRefName`, and refuse if both fail.
  - 3.4.2 Pass `--pr`/`--branch`.
  - 3.4.3 Select the ledger by the `run_health_dir` recorded in `session-state.md`.
  - 3.4.4 Keep within the SKILL.md byte budget, moving prose to `references/` if needed.
- 3.5 In `run-health-schema.md`, the seal step resolves `RUN_DIR` at the shared root when the worktree copy is gone.

## 4. Phase 3: cross-host erasure (#13364)

- 4.1 RED: the migration tests `test/supabase-migrations/195-workspace-tree-erasure-ledger.test.ts`, `196-workspace-tree-erasure-retained-and-paging.test.ts` and `197-workspace-tree-erasure-hosts-and-late-members.test.ts`, and `rls-fuzz/` rows. They cover:
  - no `REFERENCES`;
  - function grants to service_role only;
  - `search_path` pinned;
  - `host_key` CHECK;
  - finalize semantics;
  - owner-gone FALSE while user rows exist.
- 4.2 Migration `195_workspace_tree_erasure_ledger.sql` plus `.down.sql` (amended by `196_workspace_tree_erasure_retained_and_paging` and `197_workspace_tree_erasure_hosts_and_late_members`, each with its `.down.sql`; see ADR-338):
  - tables `workspace_tree_erasure_requests` and `workspace_tree_erasure_done`;
  - `LAWFUL_BASIS:` and `RETENTION:` header lines;
  - RPCs `record_…_request` (ON CONFLICT DO NOTHING), `list_…_open`, `mark_done_…`, `finalize_…(roster)`, the age reader, and `workspace_tree_erasure_owner_gone` (user-gone check first).
  - Copied from mig 182: tables revoked from service_role too, an index on `requested_at`, and a `.down.sql` that refuses to drop while a request row is open.
- 4.3 Export `claudeProjectSlug`. Add `reapWorkspaceTenantArtifacts(id)`:
  - it covers trees, `*.orphaned-*` dirs, transcripts and `.dsar-export-<id>-*`;
  - it validates the UUID, uses lstat and checks direct-child paths;
  - `deleteWorkspace` uses it.
- 4.4 Work-time checks:
  - 4.4.1 Do flag-off sessions persist per-tenant `$HOME` files?
  - 4.4.2 Does a promoted co-member keep using the ex-solo tree?
- 4.5 Account-delete write path:
  - 4.5.1 Write one request row **before** `deleteWorkspace`, with 3 attempts. If all fail, the deletion fails closed with "Account deletion failed at workspace-erasure-record. Please try again." (inline in `account-delete.ts`) and emits `kind=ledger-write-failed`. Never read the roster.
  - 4.5.2 Make no UI change, except the new error string (wording per CLO).
- 4.6 Reconciler (`workspace-tree-erasure-reconciler.ts`):
  - 4.6.1 Identity gate (`web-host-key`, with `describeHostIdentity()` in `try/catch`). Pause flag: register it in `RUNTIME_FLAGS` (`lib/feature-flags/server.ts`, via `soleur:flag-create`), and read it with `getRuntimeFlag(name, ANON_IDENTITY)`.
  - 4.6.2 Root proof (workspace-dir check on `WORKSPACES_ROOT` only).
  - 4.6.3 Open list, then `reapIfOwnerGone`, then the live-member guard, then reap, then mark done, then finalize against the roster.
  - 4.6.4 Plain-stdout tick lines carrying `build=<sha>`.
  - 4.6.5 Escalation events (`kind=escalation-20d`, `kind=escalation-28d`), and the stale-owner, roster-empty, roster-mismatch, table-absent and identity-unverified kinds.
  - 4.6.6 Start and stop in `server/index.ts`.

  RED tests cover Guard 5.
- 4.7 Sweep in its own file, `workspace-tree-orphan-sweep.ts`. It is report-only and contains no removal code. Guard 6 is enforced by the import census.
- 4.8 Erasure alerting: an op-contract test asserts that every `kind` reaches `art17_workspace_tree_erasure_incomplete`. No new erasure rule.
- 4.9 `workspace-tree-erasure-status.sh`, a wrapper around `scripts/betterstack-query.sh`, plus its `.test.sh`. Bump `BASELINE_DECLARED_PROBES` in `plugins/soleur/test/preflight-discoverability-test.test.ts`. Expected output `RECONCILER_OK` or `RECONCILER_STALE`.

## 5. Phase 4: export source (#13366)

- 5.1 RED: scenarios (a)–(g), (d2), (d3) and (e2), plus Guard 7 rows 1–5, 4b and 4c.
- 5.2 Add `fetchWorkspaceForExport({ userId, workspaceId, destDir })` in `git-data-client.ts`. `git init` destDir before `assertNoUrlRewrite`, use `--update-shallow`, and return `store_disabled` explicitly:
  - fetch `+refs/soleur/worktrees/*:refs/export/*`, keeping `*/heads/*`, rescue tips included;
  - reuse the existing membership check, host-key pin and URL guard;
  - check that the store is enabled first.
- 5.3 `dsar-workspace-source.ts`:
  - 5.3.1 Use the local copy only when this host holds every live lease.
  - 5.3.2 A store-disabled host reads its local path.
  - 5.3.3 Return `none` only when there is no workspace at all.
  - 5.3.4 Temp dir `.dsar-export-<workspace_id>-<uuid>` (mode 0700).
  - 5.3.5 Dedupe trees and list aliases in the manifest.
  - 5.3.6 Remove the temp dir in `finally`. Logs carry no path.
- 5.4 Store failures:
  - 5.4.1 A transient failure gets 3 retries.
  - 5.4.2 Otherwise the job fails with `failure_reason: workspace_source_unavailable` and no archive. The failure email gets new copy.
  - 5.4.3 Grep every `failure_reason` consumer.
- 5.5 Manifest `workspace_source`, `uncommitted_changes_not_included` and aliases. README and email wording follow CPO C2.
- 5.6 Stale `.dsar-export-*` reaper: 2 h bound, at boot and hourly, with a count line. A test asserts 2 h > `JOB_HARD_TIMEOUT_MS`.
- 5.7 New Sentry rule `dsar_workspace_source_unavailable`:
  - art17 trigger set;
  - a unique `frequency_minutes`;
  - regenerate `alert-reference.json`;
  - an op-contract test.

## 6. Phase 5: R5 serve gate (#13351)

- 6.1 RED: `scripts/cf-lb-predispatch-audit-check.test.sh` covers Guard 4 rows 1–9 and 7b, plus the must-PASS fixture. Fixtures use the stubbed `gh` and `NOW_EPOCH`.
- 6.2 `scripts/cf-lb-predispatch-audit-check.sh` checks:
  - 6.2.1 The path regex with the optional `-r<n>` suffix, the `main` ref, today's date, and `read_utc` no more than 12 h old.
  - 6.2.2 No `unclassified` row, and `external_counsel` when any row is arms-length.
  - 6.2.3 `FINDING_ISSUES` closed, or the findings A/B keys plus `d39_read`.
  - 6.2.4 `NO_BYPASS_ISSUES` closed.
  - 6.2.5 Reuse: list runs `--created` today. Refuse if a run with the same path is queued or in progress, or completed with `conclusion == success`.
- 6.3 `cf-lb-overlay.yml`:
  - 6.3.1 The `predispatch_audit` input and `run-name`.
  - 6.3.2 Job `permissions` (contents, issues and actions read).
  - 6.3.3 Step `GH_TOKEN`, placed before "Load infra credentials".
  - 6.3.4 The `mode` description names the heading.
- 6.4 `tests/scripts/test-cf-lb-overlay-gate.sh` pins, each with a mutation row:
  - the workflow keys;
  - the job keys;
  - row L12;
  - step order;
  - the `if:` literals.
- 6.5 Add `run_suite` to `scripts/test-all.sh`, and run `lint-orphan-test-suites.sh`.

## 7. Phase 6: legal records (CLO L1, L3, L6, L7)

- 7.0 Apply the CLO re-confirmation of L1/L7 wording for the request/done ledger shape (see decision-challenges).
- 7.1 In DPD/PP/GDPR, canonical and mirror:
  - 7.1.1 The L1 ledger sentence.
  - 7.1.2 The L3 present-tense transcript correction (`<T0>` from git log).
  - 7.1.3 The L7 export temp-copy sentence (bound 2 hours).
  - 7.1.4 New "Last Updated" notes and SHA re-pins.

  Remove no December 2 qualification.
- 7.2 Art. 30 PA-39 (c)(d)(f)(g), including the report-only sweep.
- 7.3 The counsel-review addendum, append-only.
- 7.4 One `plaintext-exception` row in the encryption-posture ledger (`#13365`, expires ≤ 2027-03-01). Update `LEGAL_DOC_SHAS` in `lib/legal/legal-doc-shas.ts`. Run `lint-encryption-posture.py --today 2026-12-02` green.
- 7.5 Runbook:
  - 7.5.1 The CLO L6 paragraph (with the `-r<n>` suffix noted), plus the separate #13389 product sentence.
  - 7.5.2 The file-shape keys.
  - 7.5.3 Widened condition (c).

## 8. Phase 7: architecture

- 8.1 ADR-338 (per-host erasure ledger), via `soleur:architecture`. A dated ADR-068 addendum on the DSAR source.
- 8.2 C4 `model.c4`: the reconciler as a component inside the web-platform container, plus the edges. The C4 syntax, render and count-parity tests pass.

## 9. Verification

- 9.1 AC-1 to AC-20: vitest for `apps/web-platform`, `tsc --noEmit`, the bun suites, the shell suites and `terraform validate`.
- 9.2 PR body:
  - 9.2.1 The first line says merging deploys both hosts, applies migrations 195, 196 and 197 and turns on the ledger write.
  - 9.2.2 `Closes #13373`, `Closes #13384`, and `Ref` for #13364, #13366, #13365, #13351 and #12986.
  - 9.2.3 The per-slice revert recipe. The app slice names migrations 195-197 with their down files and verify/195-197. The recipe points at the runbook's Rollback for the shared dev step and the abandoned-deletion rows.
  - 9.2.4 The user-challenge rows: #13389 has no bypass, and ask 17 is deferred.
- 9.3 After merge (read-only, recorded on issues): AC-P1 to AC-P6. AC-P1 needs `RECONCILER_OK` from the status probe on the merge build; AC-P6 reads the hosts-table freshness through `ro_query` (fresh means under 75 minutes: the 1 h refresh window plus two ticks).
