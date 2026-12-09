# Tasks — `feat-one-shot-13388-13351-web2-serve-prep`

Plan: `knowledge-base/project/plans/2026-12-09-feat-web2-serve-prep-orphan-sweep-reap-predispatch-audit-plan.md`
Decisions: `knowledge-base/project/specs/feat-one-shot-13388-13351-web2-serve-prep/decision-challenges.md`
PR: `#13821` (`Closes #13351`; `Ref #13388`, `Ref #12986`, `Ref #13418`)

## Phase 1 — Failing Tests First (RED)

- [x] **T1.1:** Update Guard 6 in `apps/web-platform/test/workspace-tree-erasure-reconciler.test.ts` (keep Guard 5 untouched): updated import census (reconciler edge allowlist, zero `FS_MUTATORS`/`FORBIDDEN_NAMES`), static chokepoint & strict `WORKSPACE_TREE_ORPHAN_SWEEP_REAP === "true"` check, default `report_only` byte-identical checks (`undefined`, `""`, `"false"`, `"1"`, `"yes"`, `"TRUE"`), and full `mode=reap` behavioral matrix (happy path, cross-root `handledIds` dedup, `#13418` co-member `owner_gone=false`, R4-3 drain flip `true -> false`, `proof_error`, `holdsLease`, R2-4 pause + `flag_unavailable` + held pause, `rootProof` failure + `proof_threw`, young dir `< 1 h`, `.hidden`/non-UUID/symlink, non-`web-N` host key, Sentry `root-unverified` / `tick-failed` hourly throttling).
- [x] **T1.2:** Extend `apps/web-platform/test/sentry-workspace-tree-erasure-kinds-op-contract.test.ts` to scan `server/workspace-tree-orphan-sweep.ts` for `WORKSPACE_TREE_ERASURE_OP` / `WORKSPACE_TREE_ERASURE_KINDS` and R5-11 runbook backticked reason/cause parity.
- [x] **T1.3:** Run targeted vitest (`npx vitest run --maxWorkers=1 test/workspace-tree-erasure-reconciler.test.ts test/sentry-workspace-tree-erasure-kinds-op-contract.test.ts`) and verify RED on new Guard 6 / parity tests while Guard 5 remains GREEN.

## Phase 2 — Reconciler Exports & Orphan-Sweep Reap Arm (GREEN)

- [x] **T2.1:** Edit `apps/web-platform/server/workspace-tree-erasure-reconciler.ts`: export `ReapDeps`, `defaultReapDeps()`, and `readErasurePauseFlag()`; narrow `reapIfOwnerGone` first parameter to `ReapDeps`; reuse both in `defaultReconcilerDeps()` (preserving exact single `reapWorkspaceTenantArtifacts` binding for Guard 5).
- [x] **T2.2:** Edit `apps/web-platform/server/workspace-tree-orphan-sweep.ts`: add `SweepState` + `newSweepState()`, strict `WORKSPACE_TREE_ORPHAN_SWEEP_REAP === "true"` gate (default `false` / `mode=report_only`), `WORKSPACE_TREE_ERASURE_HOST_KEY_RE` host-key check, fail-closed R2-4 pause check, `proveReapRoots`, cross-root `handledIds` dedup in `mode=reap`, single-chokepoint `reapIfOwnerGone`, unique-key `mode=reap` stdout line (`root=<label>` + `root_proof=<ok|unverified|skipped>`), and hourly-throttled Sentry reporting (`root-unverified`, `tick-failed` under `op=workspace-tree-erasure`, 8-hex hash prefixes only).
- [x] **T2.3:** Document `# WORKSPACE_TREE_ORPHAN_SWEEP_REAP=false` in `apps/web-platform/.env.example` alongside `WORKSPACES_ROOT`.
- [x] **T2.4:** Add `## Orphan sweep (#13388)` section to `knowledge-base/engineering/operations/runbooks/workspace-tree-erasure-reconciler.md` (documenting env var, `mode=report_only` vs `mode=reap` stdout lines with `root_proof=`, shared pause flag, Better Stack probe, and backticking every closed reason/cause word including `paused`, `readdir_failed`, `lstat_failed`).
- [x] **T2.5:** Run vitest suites (`workspace-tree-erasure-reconciler.test.ts`, `sentry-workspace-tree-erasure-kinds-op-contract.test.ts`, `workspace-tree-erasure-wiring.test.ts`, `workspace-tree-erasure-sql-ts-parity.test.ts`, `workspace-tenant-artifacts-reap.test.ts`, `repo-wide-containment.test.ts`) and `npx tsc --noEmit` — confirm all GREEN.

## Phase 3 — PM Follow-Through Probe, ADR-338, and C4 Model

- [x] **T3.1:** Create executable `scripts/followthroughs/orphan-sweep-reap-13388.sh` (xtrace `#7797` refusal `exit 78` first, `RETIREMENT:` header, no `${VAR:?}`, web-container jq filter matching `workspace-tree-erasure-status.sh`, exit codes `0/1/2/3/5/78`) and `scripts/followthroughs/orphan-sweep-reap-13388.test.sh` (all exit codes, spoofing rejection, mutation controls with drained stub inputs).
- [x] **T3.2:** Register `scripts/followthroughs/orphan-sweep-reap-13388.test.sh` in `scripts/test-all.sh` (and update `scripts/suite-shard-legs.tsv` if required) and run `bash scripts/followthroughs/orphan-sweep-reap-13388.test.sh` + `bash scripts/lint-followthrough-varq-ban.sh`.
- [x] **T3.3:** Append item 32 (`#13388` reap arm, 2026-12-09) to `knowledge-base/engineering/architecture/decisions/ADR-338-per-host-workspace-tree-erasure-ledger.md`.
- [x] **T3.4:** Update `platform.webapp.erasureReconciler` in `knowledge-base/engineering/architecture/diagrams/model.c4`, run `bash scripts/regenerate-c4-model.sh` to refresh `model.likec4.json`, and verify `bash plugins/soleur/test/c4-model-freshness.test.sh` + `bash plugins/soleur/test/c4-count-parity.test.sh`.

## Phase 4 — Same-Day CLO Pre-Dispatch Audit & Legal Registers

- [x] **T4.1:** Create `knowledge-base/legal/audits/2026-12-09-clo-predispatch-12986.md` per CLO LF-1 (`read_utc: 2026-12-09T11:14:47Z`, `external_counsel: declined-by-owner 2026-12-02` with D31 scope qualifier, omit `finding_a`/`finding_b`/`d39_read`, 23-row account table, verbatim owner quotes, exact minimised query + peppered-HMAC hashing, `#13418` disposition, CLO attestation, zero pipe-row trap words, zero `DETERMINATION_PATTERN` tokens).
- [x] **T4.2:** Update `knowledge-base/legal/compliance-posture.md` per CLO LF-2 (`last_updated: 2026-12-09`, top HTML header comment, new Active Compliance Items row for `#13350`/`#13351`/`#12986`).
- [x] **T4.3:** Append dated in-cell markers on `knowledge-base/legal/article-30-register.md` PA-39 `(g)` and `(c)` per CLO LF-3 (enumerating all sweep filters accurately; zero edits to `docs/legal/*` or `2026-12-counsel-review-13173.md`).
- [x] **T4.4:** Run full verification:
  - `bash scripts/lint-legal-registers.sh`
  - `bash scripts/cf-lb-predispatch-audit-check.test.sh`
  - Dry-run `scripts/cf-lb-predispatch-audit-check.sh` against `knowledge-base/legal/audits/2026-12-09-clo-predispatch-12986.md` (assert `predispatch_audit_ok ... findings=closed`)
  - `python3 scripts/lint-infra-no-human-steps.py --changed`
  - `soleur:gdpr-gate` inline at work Phase 2 exit (`wg-plan-prescribed-skills-must-run-inline`).

## Ship-Time Reminders (Not Executed in Work Phase)

- Enroll `scripts/followthroughs/orphan-sweep-reap-13388.sh` via `soleur:ship` Phase 7 Step 3.5 on a dedicated PM follow-through tracker (`Ref #13388`, `follow-through` label, `secrets=BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD`), and dry-run `scheduled-followthrough-sweeper.yml --ref feat-one-shot-13388-13351-web2-serve-prep -f dry_run=true`.
- PR `#13821` body carries `Closes #13351` (standalone line, conditioned on merge `<= 2026-12-09T23:14:47Z`) and `Ref #13388`, `Ref #12986`, `Ref #13418`.
- Post a merge-time comment on `#13418` noting item 2 is satisfied by PR `#13821` while items 1 & 3 remain open.
