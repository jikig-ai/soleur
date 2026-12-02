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

- 1.1 Re-verify the migration ordinal (190) and the ADR ordinal (338) against `origin/main`.
- 1.2 Run `bash apps/web-platform/scripts/check-tc-document-sha.sh` once, to locate every SHA pin the legal edits will move.

## 2. Phase 1: merge hooks (#13373)

- 2.1 RED: in both hooks' `.test.sh`, add one fixture row per spelling: `--body-file <p>`, `--body-file=<p>`, `-F <p>`, `-F<p>`, each with and without `--match-head-commit`. Add the Guard 1 and Guard 2 mutation rows and a row-count floor.
- 2.2 In `ship-kb-archive-gate.sh`, route the `_pos_scan`, `--match-head-commit` second-positional and `-R` censuses through `_drop_flag_values`. Keep T43 parity with `pre-merge-rebase.sh`.
- 2.3 `pre-merge-auto-close-scan.sh`:
  - 2.3.1 Always scan the body file and the branch commit bodies.
  - 2.3.2 Recognize the `=` and glued forms.
  - 2.3.3 Fail closed without `origin/main`.
  - 2.3.4 Rewrite the deny text's Fix paragraph (AC-2).

## 3. Phase 2: run ledgers (#13384)

- 3.1 RED: `plugins/soleur/test/worktree-manager-cleanup-merged-run-ledger.test.sh`, covering Guard 3 rows 1–5 plus the must-PASS row.
- 3.2 `cleanup_merged_worktrees()`: before every removal arm, relocate every `.soleur/runs/*` to the shared root, never overwriting. On failure, skip removal.
- 3.3 `completion-floor.sh`: add `--pr`/`--branch` and keep `EXTRA_PR` as a fallback. `pipeline-tally.sh`: refuse when detached without `--branch`. Add test rows.
- 3.4 Update the close-out in `ship/SKILL.md` (body text only), `pipeline-tally-render.md` and `run-health-schema.md`.

## 4. Phase 3: cross-host erasure (#13364)

- 4.1 RED: the migration test (no `REFERENCES`, `search_path` pinned, privileges revoked, `host_key` CHECK).
- 4.2 Migration `190_workspace_tree_erasure_pending.sql` plus `.down.sql`: the `workspace_tree_erasure_requests` and `workspace_tree_erasure_pending` tables (`done_at`), with the `LAWFUL_BASIS:` and `RETENTION:` header lines. Its RPCs: `record_…_request`, `adopt_`, `claim_`, `mark_done_`, `finalize_(roster)`, oldest-age, and `workspace_tree_erasure_owner_gone` (user-gone conditions first).
- 4.3 Export `claudeProjectSlug` from `agent-outer-wrap.ts`. Add `reapWorkspaceTenantArtifacts(id)` in `workspace.ts`, which reaps the trees, the `*.orphaned-*` copies, transcripts and owned `.dsar-export-*` dirs, with UUID, lstat and direct-child checks. Wire `deleteWorkspace` to it.
- 4.4 Work-time check: whether flag-off sessions write per-tenant files under the real `$HOME`. If they do, add them to 4.3.
- 4.5 `workspace-tree-erasure-ledger.ts` and the `account-delete.ts` write path:
  - 4.5.1 Write one request row. Never read the roster.
  - 4.5.2 Best-effort Sentry ops.
  - 4.5.3 No UI change.
- 4.6 `workspace-tree-erasure-reconciler.ts`:
  - 4.6.1 Root proof, then adopt, then claim, then `reapIfOwnerGone`, then mark done, then finalize against the roster.
  - 4.6.2 Skip the tick when the table is absent.
  - 4.6.3 20d/28d escalations.
  - 4.6.4 The report-only sweep behind `sweepReapEnabled()`.
  - 4.6.5 Start and stop the loops in `server/index.ts`.

  RED tests cover Guards 5 and 6.
- 4.7 `infra/sentry/issue-alerts.tf`: two alert rules, each with a unique `frequency_minutes`.
- 4.8 `apps/web-platform/scripts/workspace-tree-erasure-status.sh`, the Better Stack discoverability probe.

## 5. Phase 4: export source (#13366)

- 5.1 RED: scenarios (a)–(g), (d2) and (d3), plus the Guard 7 rows.
- 5.2 `dsar-workspace-source.ts`:
  - 5.2.1 Pick the source by the live lease.
  - 5.2.2 Store fetch into `<WORKTREE_ROOT>/.dsar-export-<uuid>` (mode 0700, `.owner` marker), deduped by tree.
  - 5.2.3 Remove the temp dir in `finally`. Logs carry no path.
- 5.3 Retry a transient store failure 3 times. Otherwise the job fails with `failure_reason: workspace_source_unavailable` and no archive. An unconfigured store completes with the `store_disabled` skip. Grep every `failure_reason` consumer, and add copy to the failure email.
- 5.4 Add `workspace_source` and `uncommitted_changes_not_included` to the manifest. README wording follows CPO C2.
- 5.5 Stale `.dsar-export-*` reaper: 2 h, at boot and hourly, with a count line. A test asserts 2 h > `JOB_HARD_TIMEOUT_MS`.

## 6. Phase 5: R5 serve gate (#13351)

- 6.1 RED: `scripts/cf-lb-predispatch-audit-check.test.sh`, covering Guard 4 rows 1–9 plus the must-PASS fixture and the stubbed `gh`.
- 6.2 `scripts/cf-lb-predispatch-audit-check.sh` checks:
  - 6.2.1 Path regex, `main` ref, today's date, `read_utc` no more than 12 h old.
  - 6.2.2 No `unclassified` row; `external_counsel` present when any row is arms-length.
  - 6.2.3 #13364 and #13365 closed, or the findings A/B keys plus `d39_read`.
  - 6.2.4 #13389 closed, with no bypass.
  - 6.2.5 No path reuse.
- 6.3 `cf-lb-overlay.yml`:
  - 6.3.1 A `predispatch_audit` input and a `run-name`.
  - 6.3.2 The gate as the first serve-only step, with `issues: read`.
  - 6.3.3 The `mode` description names the heading.

  Pin the step order in `tests/scripts/test-cf-lb-overlay-gate.sh`.

## 7. Phase 6: legal records (CLO L1, L3, L6, L7)

- 7.1 In DPD/PP/GDPR, canonical and mirror:
  - 7.1.1 The L1 ledger sentence.
  - 7.1.2 The L3 present-tense transcript correction (`<T0>` from git log).
  - 7.1.3 The L7 export temp-copy sentence (bound 2 hours).
  - 7.1.4 New "Last Updated" notes and SHA re-pins.

  Remove no December 2 qualification.
- 7.2 Art. 30 PA-39 (c)(d)(f)(g), including the report-only sweep.
- 7.3 The counsel-review addendum, append-only.
- 7.4 One `plaintext-exception` row in the encryption-posture ledger (`#13365`, expires ≤ 2027-03-01). Run `lint-encryption-posture.py` green.
- 7.5 Runbook:
  - 7.5.1 The CLO L6 paragraph, plus the separate #13389 product sentence.
  - 7.5.2 The file-shape keys.
  - 7.5.3 Widened condition (c).

## 8. Phase 7: architecture

- 8.1 ADR-338 (per-host erasure ledger), via `soleur:architecture`. A dated ADR-068 addendum on the DSAR source.
- 8.2 C4 `model.c4` edits. The C4 syntax, render and count-parity tests pass.

## 9. Verification

- 9.1 AC-1 to AC-20: vitest for `apps/web-platform`, `tsc --noEmit`, the bun suites, the shell suites and `terraform validate`.
- 9.2 PR body: `Closes #13373`, `Closes #13384`, and `Ref` for #13364, #13366, #13365, #13351 and #12986.
- 9.3 After merge (read-only, recorded on issues): AC-P1 to AC-P5.
