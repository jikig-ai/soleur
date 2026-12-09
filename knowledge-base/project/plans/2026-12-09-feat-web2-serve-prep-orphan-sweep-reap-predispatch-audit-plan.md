---
title: "feat: web-2 serve prep — orphan-sweep reap mode (#13388) and CLO pre-dispatch audit (#13351)"
type: feat
date: 2026-12-09
slug: feat-web2-serve-prep-orphan-sweep-reap-predispatch-audit
branch: feat-one-shot-13388-13351-web2-serve-prep
issue: 13388
closes: [13351]
refs: [13388, 12986, 13418, 13350, 13173]
priority: p1-high
domain: cross-domain
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat: web-2 serve prep — orphan-sweep reap mode (#13388) and CLO pre-dispatch audit (#13351)

## Enhancement Summary

**Deepened on:** 2026-12-09
**Sections enhanced:** 8 (Technical Approach, Guard Contract, Observability, GDPR & Legal-Gate Checklist, Architecture Decision, Scope Check, Test Scenarios, Risks & Mitigations)
**Research & ruling agents used:** `soleur:engineering:cto` (TF-1 through TF-5), `soleur:legal:clo` (LF-1 through LF-5), `soleur:product:cpo` (CPO-C1 through CPO-C4), Repo & Learnings Researcher (`research` subagent), plus live read-only GitHub issue/PR verification and mechanical gate checks (`lint-guard-contract.py`, `lint-infra-no-human-steps.py`, `c4-count-parity.test.sh`).

### Key Improvements

1. **Single-chokepoint `defaultReapDeps()` extraction (TF-1 / TF-2):** Exporting `ReapDeps`, `defaultReapDeps()`, and `readErasurePauseFlag()` from `apps/web-platform/server/workspace-tree-erasure-reconciler.ts` lets `workspace-tree-orphan-sweep.ts` reuse `reapIfOwnerGone` without importing `reapWorkspaceTenantArtifacts` directly — keeping Guard 5 row 2 and row 2b (importer census) 100% unchanged and green.
2. **Cross-root deduplication & stdout key uniqueness (TF-1):** Added a per-pass `handledIds` set (lowercased) in `mode=reap` because `reapWorkspaceTenantArtifacts(id)` sweeps both `WORKSPACES_ROOT` and `WORKTREE_ROOT` in one call, and named the proof field `root_proof=<ok|unverified|skipped>` so `mode=reap` stdout lines never emit duplicate `root=` keys alongside `root=<workspaces|worktree>`.
3. **Two CI legal-gate traps closed at design time (LF-1 + Repo Research):**
   - `scripts/cf-lb-predispatch-audit-check.sh` scans **every** Markdown pipe row (`|...`) case-insensitively for `unclassified` (refuses) and `arm'?s[-[:space:]]+length` (flips `has_arms=1`) — so `2026-12-09-clo-predispatch-12986.md` keeps only the 3-column 23-row account table and puts all counts, provenance, and triggers in prose/bullets.
   - `scripts/lint-legal-registers.sh` assertion `(c)` fails if any file under `knowledge-base/legal/audits/` contains `4(12)`, `33(5)`, `Art. 33`, `Article 33`, or `Article 4(12)` without a `breach-register.md` index or `NOT_TRANSCRIBED` waiver — so `2026-12-09-clo-predispatch-12986.md` omits those tokens completely.
4. **PM-class follow-through probe (TF-3 / `wg-pm-class-followthrough-for-operator-dogfood`):** Prescribes `scripts/followthroughs/orphan-sweep-reap-13388.sh` + `.test.sh` (registered in `scripts/test-all.sh`), using Better Stack secrets already wired in `scheduled-followthrough-sweeper.yml` (`BETTERSTACK_QUERY_HOST`, `BETTERSTACK_QUERY_USERNAME`, `BETTERSTACK_QUERY_PASSWORD`), enrolled on a dedicated PM follow-through issue (`Ref #13388`) at `soleur:ship` Phase 7 Step 3.5 so `#13388` does not auto-close before Step 3's CLO destruction note.
5. **Architecture & register lockstep (TF-5 / LF-2 / LF-3):** Includes `ADR-338` item 32 amendment, `model.c4` + regenerated `model.likec4.json`, `workspace-tree-erasure-reconciler.md` runbook update (satisfying R5-11 backticked-word parity), `compliance-posture.md` header comment + Active Items row, and append-only `article-30-register.md` PA-39 `(c)` & `(g)` markers, while keeping `docs/legal/` and `2026-12-counsel-review-13173.md` strictly untouched.

### New Considerations Discovered

- **12-hour / same-UTC-day shelf life (CPO-C4 / LF-1):** `scripts/cf-lb-predispatch-audit-check.sh` checks both `file_day == today` (UTC `2026-12-09`) and `now - read_epoch <= 43200` (12 h from `2026-12-09T11:14:47Z`, expiring `2026-12-09T23:14:47Z`), and marks any path named by a serve run as single-use (`spent`). If PR `#13821` merges or `#12986` `mode=serve` dispatches after `2026-12-09T23:14:47Z` UTC (or after a failed serve attempt), a fresh classification read and a `-r1` or new-date audit file on `main` are required.
- **`apps/web-platform/.service-role-allowlist`:** `apps/web-platform/server/workspace-tree-orphan-sweep.ts` is already listed at line 451 (CODEOWNERS-pinned), so no edit to `.service-role-allowlist` is needed.

---

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present)

---

## Overview

Bundle the remaining pre-dispatch engineering and legal-audit deliverables required before dispatching `.github/workflows/cf-lb-overlay.yml` `arm=ga-pool-update mode=serve` for `web-2` (`#12986`) into PR `#13821`:

1. **Workspace-tree orphan-sweep reap mode (`Ref #13388`, `Ref #13418`):** Implement the reap execution arm in `apps/web-platform/server/workspace-tree-orphan-sweep.ts`, strictly gated behind `WORKSPACE_TREE_ORPHAN_SWEEP_REAP === "true"` (default `false` / `mode=report_only`). Reuse `reapIfOwnerGone` (via `ReapDeps` / `defaultReapDeps()`), `proveReapRoots`, and the shared Flagsmith kill switch `workspace-tree-erasure-reconciler-paused` (with R2-4 held-pause semantics) from `apps/web-platform/server/workspace-tree-erasure-reconciler.ts`, preserving migration 197's `workspace_members` exclusion (`#13418` item 2). Update Guard 6 and tests in `apps/web-platform/test/workspace-tree-erasure-reconciler.test.ts`, extend `apps/web-platform/test/sentry-workspace-tree-erasure-kinds-op-contract.test.ts`, add `scripts/followthroughs/orphan-sweep-reap-13388.sh` + `.test.sh`, document the env var in `apps/web-platform/.env.example`, and update `ADR-338`, `model.c4` + `model.likec4.json`, `workspace-tree-erasure-reconciler.md`, and `article-30-register.md` PA-39. Production activation (`WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true` in Doppler + redeploy + Step 3 CLO destruction note) remains gated on `#13388`.
2. **Same-day CLO pre-dispatch audit (`Closes #13351`, `Ref #12986`):** File `knowledge-base/legal/audits/2026-12-09-clo-predispatch-12986.md` and update `knowledge-base/legal/compliance-posture.md` (header comment + Active Compliance Items row) satisfying `knowledge-base/engineering/operations/runbooks/cf-lb-a-record-gaplessness-verify.md` ("Legal condition for every web-2 weight>0 dispatch (#13173)") and `scripts/cf-lb-predispatch-audit-check.sh`. Post-merge `cf-lb-overlay.yml mode=serve` dispatch and AC13 live chat turn stay on `#12986`.

---

## Research Insights

### Premise Validation (Phase 0.6)

Verified live against GitHub API and worktree `HEAD` on `2026-12-09`:

- **Cited open issues:** `#13388` (`OPEN`, PR `#13821` is the sole open PR naming it), `#13351` (`OPEN`, PR `#13821` is the sole open PR naming it), `#12986` (`OPEN`), `#13418` (`OPEN`), `#13350` (`OPEN`).
- **Cited closed blockers:** `#13173` (`CLOSED`, PR `#13348`), `#13364` (`CLOSED`, PR `#13664`), `#13365` (`CLOSED`, PR `#13704`), `#13389` (`CLOSED`, PR `#13755`), `#12933` (`CLOSED`).
- **Collision precheck (`collision-precheck.sh`):** Only our own draft PR `#13821` references `#13388`/`#13351`; foreign `test-all.sh` PIDs belong to unrelated sibling worktrees (`feat-one-shot-13626-13623b-r2-token-read-path`, `feat-one-shot-r13707-retro-proposals`, `feat-one-shot-13305-preexisting-flakes`).
- **Code & ADR corpus:** `apps/web-platform/server/workspace-tree-orphan-sweep.ts`, `workspace-tree-erasure-reconciler.ts`, `workspace-tree-erasure-ledger.ts`, `test/workspace-tree-erasure-reconciler.test.ts`, `test/sentry-workspace-tree-erasure-kinds-op-contract.test.ts`, `scripts/cf-lb-predispatch-audit-check.sh`, `ADR-338`, `model.c4`, `compliance-posture.md`, `article-30-register.md`, and `workspace-tree-erasure-reconciler.md` all exist and match the brief's premises. ADR-338 item 5 explicitly anticipated `#13388` as a separate reviewed PR; no ADR rejects this mechanism.
- **Stack skill detectors:** `soleur:typescript-node` matched (`tsconfig.json` / `package.json`); `soleur:nextjs-react` matched (`stack=nextjs`, `app_dirs=apps/web-platform`, `next_bundled_docs=present`); `soleur:mastra` (`stack=none`) and `soleur:ai-elements` (`AI_CHAT_SCREEN=no`) did not match.
- **Functional Overlap Check (Phase 1.5b):** No community skill overlaps Soleur's internal `workspace-tree-orphan-sweep` erasure loop or Jikigai's CLO pre-dispatch legal audit.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**
1. When `WORKSPACE_TREE_ORPHAN_SWEEP_REAP` is unset or anything other than exact `"true"`, `workspace-tree-orphan-sweep.ts` mutates zero filesystem entries and preserves its `mode=report_only` stdout contract.
2. When `WORKSPACE_TREE_ORPHAN_SWEEP_REAP === "true"`, the sweep deletes only UUID directories older than `ORPHAN_MIN_AGE_MS` on verified `^web-[0-9]+$` hosts after root proof (`proveReapRoots`), fail-closed Flagsmith pause check (R2-4), pre- and post-drain `workspace_tree_erasure_owner_gone` proof (excluding any workspace with `workspace_members` per `#13418` item 2), and live-lease check, at most once per UUID per pass.
3. Reap failures and root-proof failures page through existing Sentry alert `art17_workspace_tree_erasure_incomplete` (`op=workspace-tree-erasure`) and print structured plain stdout lines carrying 8-hex peppered hash prefixes only.
4. Guard 5 (`reapWorkspaceTenantArtifacts` single-chokepoint importer census) stays unchanged and Guard 6 mechanically enforces every gate of the orphan-sweep reap arm.
5. `scripts/cf-lb-predispatch-audit-check.sh` passes (`predispatch_audit_ok ... findings=closed`) against committed `knowledge-base/legal/audits/2026-12-09-clo-predispatch-12986.md` with all 23 prd accounts classified, 0 unclassified, 0 arms-length, and `#13351` legal/posture records complete.
6. Adding the `process.env.WORKSPACE_TREE_ORPHAN_SWEEP_REAP` read without a same-PR Doppler write is backed by a committed follow-through probe (`wg-pm-class-followthrough-for-operator-dogfood`).

**Cut List:**
- *New Flagsmith flag for orphan-sweep reap* → Property 2 (live kill switch) → **Cut**: already covered by existing `workspace-tree-erasure-reconciler-paused` (`WORKSPACE_TREE_ERASURE_PAUSE_FLAG`).
- *Direct `workspace_members` query inside `workspace-tree-orphan-sweep.ts`* → Property 2 (`#13418` item 2 exclusion) → **Cut**: already covered by migration 197 `workspace_tree_erasure_owner_gone` inside `reapIfOwnerGone`.
- *New Sentry issue alert rule or new `WORKSPACE_TREE_ERASURE_KINDS` entry* → Property 3 (failure paging) → **Cut**: already covered by op-only `sentry_alert.art17_workspace_tree_erasure_incomplete` with existing kinds `root-unverified` and `tick-failed`.
- *Edits to `docs/legal/*`, Eleventy mirrors, `LEGAL_DOC_SHAS`, `2026-12-counsel-review-13173.md`, or `.service-role-allowlist`* → Property 5 → **Cut**: already accurate/prohibited/registered (CLO LF-3; `.service-role-allowlist:451` already lists `workspace-tree-orphan-sweep.ts`).

### Institutional Learnings Applied

- `2026-12-03-eight-review-rounds-and-the-loop-had-no-total-cap.md`: Serialize vitest via `--maxWorkers=1`; keep review bounded (`unresolved-P1-P2=0`); do not add runbook steps for unplanned PRs.
- `2026-12-07-legal-disclosure-sweep-exclusions-and-audit-symbol-verification.md`: Enumerate all orphan-sweep filters accurately (roots, UUID regex, non-symlink dir, `ORPHAN_MIN_AGE_MS = 1 h`, excluded `~/.claude/projects` / non-UUID top-level entries during scan, while `reapWorkspaceTenantArtifacts` cleans transcripts + `.orphaned-*` + `.dsar-export-*` for each reaped UUID); `git grep` every backticked symbol before review.
- `2026-12-02-the-volume-monitor-proved-the-volume-not-where-the-data-lived.md`: Never infer account class from email-domain heuristics; only owner-typed classifications count.
- `2026-06-29-c4-source-edit-requires-regenerate-model-json-orphan-suite.md` & `2026-10-21-one-regen-gap-three-committed-state-reds.md`: Always run `bash scripts/regenerate-c4-model.sh` after editing `model.c4` and verify `plugins/soleur/test/c4-model-freshness.test.sh` + `scripts/suite-shard-legs.tsv` if adding a `.test.sh`.
- `2026-12-01-a-reversible-follow-through-probe-got-a-full-guard-review.md` & `followthrough-convention.md`: Keep follow-through probe exit semantics clean, include `#7797` `set -x` refusal (`exit 78`) and `RETIREMENT:` header, avoid `${VAR:?}` (`lint-followthrough-varq-ban.sh`), and dry-run `scheduled-followthrough-sweeper.yml --ref <branch> -f dry_run=true`.

### Advisory `gdpr-gate` Check (Plan Phase 2.7)

> **This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

- **`GDPR-Art-6` / `GDPR-Art-5e` / `GDPR-Art-17` / `GDPR-Art-17-caller` / `GDPR-Chapter-V` / `GDPR-Art-9`:** Zero new database tables, columns, migrations, API routes, or external processors. No Art. 9 special-category fields. Art. 17 erasure path is strengthened for pre-ledger orphans (`#13388`), gated OFF by default, reusing the migration-197 `workspace_members`-safe `reapIfOwnerGone` chokepoint (`#13418` item 2). Pre-dispatch audit records only 8-hex peppered hash prefixes + `YYYY-MM` creation months (zero raw IDs, emails, or names). All legal posture decisions were formally ruled by `soleur:legal:clo` (LF-1 through LF-5). **0 Critical findings; 0 Important findings.**

---

## Open Code-Review Overlap

None — queried `gh issue list --label code-review --state open --limit 200` on `2026-12-09` for every planned file (`workspace-tree-orphan-sweep`, `workspace-tree-erasure-reconciler`, `compliance-posture`, `cf-lb-predispatch`, `model.c4`, `.env.example`, `article-30-register`); zero open code-review issues matched.

---

## Problem Statement & Motivation

All prior engineering and legal blockers to serving `web-2` at Cloudflare Load Balancer weight `> 0` (`#13364`, `#13365`, `#13389`, `#12933`) are now `CLOSED` and verified live on both `soleur-web-platform` (`web-1`) and `soleur-web-2` (`web-2`). Two final pre-dispatch items remain in code/repo before the operator can authorize production activation (`#13388`) and the `cf-lb-overlay.yml mode=serve` dispatch (`#12986`):

1. **`#13388` (Orphan-sweep reap mode):** `apps/web-platform/server/workspace-tree-orphan-sweep.ts` currently runs strictly report-only with no reap execution path (`ADR-338` item 5). Switching it to reap mode requires a reviewed PR gated behind `WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true` (default `false`) that reuses the reconciler's safety chokepoint (`reapIfOwnerGone`, `proveReapRoots`, `workspace-tree-erasure-reconciler-paused`) so `#13418` item 2 (`workspace_members` exclusion) holds.
2. **`#13351` (Same-day CLO pre-dispatch audit):** `cf-lb-overlay.yml mode=serve` runs `scripts/cf-lb-predispatch-audit-check.sh` fail-closed before credentials and plan, refusing unless a same-UTC-day audit file on `main` (`knowledge-base/legal/audits/2026-12-09-clo-predispatch-12986.md`) passes every mechanical and legal check.

---

## Proposed Solution

Deliver both items cleanly in PR `#13821`:

- **Part A — Orphan-sweep reap mode (`Ref #13388`, `Ref #13418`):**
  - Export `ReapDeps`, `defaultReapDeps()`, and `readErasurePauseFlag()` from `apps/web-platform/server/workspace-tree-erasure-reconciler.ts` (narrowing `reapIfOwnerGone`'s first parameter to `ReapDeps` without changing its body or Guard 5).
  - Implement gated `mode=reap` inside `apps/web-platform/server/workspace-tree-orphan-sweep.ts` behind `WORKSPACE_TREE_ORPHAN_SWEEP_REAP === "true"` (default `false` / `mode=report_only`), reusing `reapIfOwnerGone`, `proveReapRoots`, `readErasurePauseFlag` (R2-4 held-pause `SweepState`), `WORKSPACE_TREE_ERASURE_HOST_KEY_RE`, cross-root `handledIds` deduplication, `root_proof=` field on `mode=reap` stdout lines, and hourly-throttled Sentry reporting under `op=workspace-tree-erasure` (`root-unverified`, `tick-failed`).
  - Evolve Guard 6 in `apps/web-platform/test/workspace-tree-erasure-reconciler.test.ts` (keeping Guard 5 100% unchanged), extend `apps/web-platform/test/sentry-workspace-tree-erasure-kinds-op-contract.test.ts` to cover `workspace-tree-orphan-sweep.ts`, document `WORKSPACE_TREE_ORPHAN_SWEEP_REAP` in `apps/web-platform/.env.example`, commit `scripts/followthroughs/orphan-sweep-reap-13388.sh` + `.test.sh` (registered in `scripts/test-all.sh`), and update `ADR-338`, `model.c4` + `model.likec4.json`, `workspace-tree-erasure-reconciler.md`, and `article-30-register.md` PA-39.
- **Part B — Same-day CLO pre-dispatch audit (`Closes #13351`, `Ref #12986`):**
  - Commit `knowledge-base/legal/audits/2026-12-09-clo-predispatch-12986.md` recording the verified `2026-12-09T11:14:47Z` minimised read of all 23 non-deleted prd `auth.users` rows (3 `owner`, 16 `owner's alias` including the 15 owner-confirmed test accounts, 4 `team member`; 0 `arms-length`, 0 `unclassified`), `external_counsel: declined-by-owner 2026-12-02` with D31 scope qualifier, route `(c)(1)` discharge (`#13364`, `#13365` CLOSED; `#13389` CLOSED), `#13418` re-evaluation disposition, and CLO attestation.
  - Update `knowledge-base/legal/compliance-posture.md` (`last_updated: 2026-12-09`, top HTML header comment, and Active Compliance Items row for `#13350`/`#13351`/`#12986`).

---

## Files to Create

1. `knowledge-base/legal/audits/2026-12-09-clo-predispatch-12986.md` — Same-day CLO pre-dispatch audit satisfying `cf-lb-a-record-gaplessness-verify.md` and `scripts/cf-lb-predispatch-audit-check.sh` (LF-1).
2. `scripts/followthroughs/orphan-sweep-reap-13388.sh` — PM-class Better Stack follow-through probe verifying post-flip `mode=reap` liveness and `owner_gone=0 errors=0` on `web-1` and `web-2` (TF-3 / `wg-pm-class-followthrough-for-operator-dogfood`).
3. `scripts/followthroughs/orphan-sweep-reap-13388.test.sh` — Mutation- and fixture-tested harness for `orphan-sweep-reap-13388.sh` (TF-3).

## Files to Edit

1. `apps/web-platform/server/workspace-tree-erasure-reconciler.ts` — Export `ReapDeps`, `defaultReapDeps()`, and `readErasurePauseFlag()`; narrow `reapIfOwnerGone` parameter to `ReapDeps`; spread `...defaultReapDeps()` in `defaultReconcilerDeps()` (TF-1).
2. `apps/web-platform/server/workspace-tree-orphan-sweep.ts` — Add gated `mode=reap` behind `WORKSPACE_TREE_ORPHAN_SWEEP_REAP === "true"` (default `false` / `report_only`), `SweepState` + `newSweepState()` (R2-4 held pause + hourly throttle), `WORKSPACE_TREE_ERASURE_HOST_KEY_RE` gate, `proveReapRoots`, `reapIfOwnerGone`, cross-root `handledIds` dedup, `root_proof=` stdout field, and `op=workspace-tree-erasure` Sentry reporting (`root-unverified`, `tick-failed`) (TF-1).
3. `apps/web-platform/test/workspace-tree-erasure-reconciler.test.ts` — Evolve Guard 6 (import census, static chokepoint/gating checks, behavioral matrix for default `report_only` + `mode=reap` happy path & all refusal arms including `#13418` co-member / R4-3 drain flip & cross-root dedup), leaving Guard 5 untouched (TF-2 / TF-4 / LF-4).
4. `apps/web-platform/test/sentry-workspace-tree-erasure-kinds-op-contract.test.ts` — Extend emitter scan & R5-11 closed-word parity checks to include `server/workspace-tree-orphan-sweep.ts` (TF-1 / TF-5).
5. `apps/web-platform/.env.example` — Document `# WORKSPACE_TREE_ORPHAN_SWEEP_REAP=false` alongside `WORKSPACES_ROOT` (TF-3).
6. `scripts/test-all.sh` — Register `scripts/followthroughs/orphan-sweep-reap-13388.test.sh` explicitly in the followthroughs test section (and update `scripts/suite-shard-legs.tsv` if required by shard parity check) (TF-3).
7. `knowledge-base/engineering/architecture/decisions/ADR-338-per-host-workspace-tree-erasure-ledger.md` — Append item 32 (`#13388` reap arm, 2026-12-09) superseding item 5's report-only-only note (TF-5).
8. `knowledge-base/engineering/architecture/diagrams/model.c4` — Update `platform.webapp.erasureReconciler` `technology` and `description` to reflect default `report_only` / opt-in `WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true` reap arm (TF-5).
9. `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — Regenerated cleanly via `bash scripts/regenerate-c4-model.sh` (TF-5).
10. `knowledge-base/engineering/operations/runbooks/workspace-tree-erasure-reconciler.md` — Add `## Orphan sweep (#13388)` section documenting `WORKSPACE_TREE_ORPHAN_SWEEP_REAP`, `mode=report_only` vs `mode=reap` stdout lines (`root_proof=`), shared emergency stop, Better Stack verification query, and all backticked reason/cause words (`paused`, `readdir_failed`, `lstat_failed`, etc.) for R5-11 parity (TF-5).
11. `knowledge-base/legal/compliance-posture.md` — Update `last_updated: 2026-12-09`, add top-of-file HTML header comment, and append the Active Compliance Items row for `#13350` / `#13351` / `#12986` (LF-2).
12. `knowledge-base/legal/article-30-register.md` — Append dated in-cell markers on PA-39 `(g)` and `(c)` for `#13388` default-off reap arm (LF-3).

**Explicitly untouched (verified non-edits):** `docs/legal/*`, `plugins/soleur/docs/pages/legal/*`, `apps/web-platform/lib/legal/legal-doc-shas.ts`, `knowledge-base/legal/audits/2026-12-counsel-review-13173.md`, `apps/web-platform/.service-role-allowlist`, `apps/web-platform/server/index.ts`, `.github/workflows/scheduled-followthrough-sweeper.yml`, and `apps/web-platform/supabase/migrations/*`.

---

## Technical Approach

### 1. Reconciler Helper Exports (`apps/web-platform/server/workspace-tree-erasure-reconciler.ts`)

- Export `export type ReapDeps = Pick<ReconcilerDeps, "reap" | "abortSessions" | "drainSessions" | "holdsLease">;`.
- Export `export function defaultReapDeps(): ReapDeps`:
  ```ts
  export function defaultReapDeps(): ReapDeps {
    return {
      reap: (id) => reapWorkspaceTenantArtifacts(id),
      abortSessions: (id) => abortAllSessionsForWorkspace(id),
      drainSessions: (id) =>
        drainBeforeReap(() => waitForWorkspaceSessionsToDeregister(id), log, { workspaceIdHashPrefix: idHashPrefix(id) }),
      holdsLease: (id) => holdsWorktreeLeaseFor(id),
    };
  }
  ```
- Export `export async function readErasurePauseFlag(): Promise<PauseRead>`:
  ```ts
  export async function readErasurePauseFlag(): Promise<PauseRead> {
    const r = await readRuntimeFlagDetailed(WORKSPACE_TREE_ERASURE_PAUSE_FLAG, ANON_IDENTITY);
    return { value: r.value, answered: !r.fellBack };
  }
  ```
- In `defaultReconcilerDeps(env)`, spread `...defaultReapDeps()` and bind `paused: readErasurePauseFlag`.
- Narrow `reapIfOwnerGone(deps: ReapDeps, service: Rpc, id: string): Promise<ReapOutcome>` (body unchanged).
- **Guard 5 invariant verification:** `reapWorkspaceTenantArtifacts(` still appears **exactly once** as `reap: (id) => reapWorkspaceTenantArtifacts(id),`; `deps.reap(` still appears **exactly once** inside `reapIfOwnerGone`; `readRuntimeFlagDetailed(WORKSPACE_TREE_ERASURE_PAUSE_FLAG, ANON_IDENTITY)` still appears in `workspace-tree-erasure-reconciler.ts` (pinned by `workspace-tree-erasure-reconciler.test.ts` R2-4 and `workspace-tree-erasure-wiring.test.ts`); zero mention of `workspace_tree_orphan_sweep` or `runOrphanSweep` in `workspace-tree-erasure-reconciler.ts` (Guard 6 row 3).

### 2. Orphan-Sweep Reap Arm (`apps/web-platform/server/workspace-tree-orphan-sweep.ts`)

- **Imports:** Import `WORKSPACE_TREE_ERASURE_HOST_KEY_RE`, `idHashPrefix`, `workspaceTreeErasureOwnerGone`, `type Rpc` from `./workspace-tree-erasure-ledger`; import `causeOf`, `defaultReapDeps`, `ESCALATION_REPEAT_MS`, `proveReapRoots`, `readErasurePauseFlag`, `reapIfOwnerGone`, `WORKSPACE_TREE_ERASURE_RECONCILER_OP`, `type PauseRead`, `type ReapDeps`, `type RootProof` from `./workspace-tree-erasure-reconciler`; import `reportSilentFallback` from `./observability`. Zero `fs` mutators (`rm`, `rmSync`, `unlink`, `unlinkSync`, `writeFile`, `writeFileSync`, `rename`, `rmdir`) and zero `workspace.ts` imports in this file.
- **State (`SweepState`):**
  ```ts
  export interface SweepState {
    pausedLastKnown?: boolean;
    lastAt: Map<string, number>;
  }
  export function newSweepState(): SweepState {
    return { lastAt: new Map() };
  }
  ```
  Held once per process inside `startWorkspaceTreeOrphanSweep(deps = defaultSweepDeps())` and defaulted in `runOrphanSweep(deps: SweepDeps, st: SweepState = newSweepState())`.
- **Deps (`SweepDeps`):** Extend `SweepDeps` with:
  - `reapEnabled: boolean` (default in `defaultSweepDeps(env = process.env)`: `env.WORKSPACE_TREE_ORPHAN_SWEEP_REAP === "true"` — strict equality, never truthy coercion)
  - `paused?: () => Promise<PauseRead>` (default `readErasurePauseFlag`)
  - `rootProof?: () => RootProof` (default `() => proveReapRoots()`)
  - `reapDeps?: ReapDeps` (default `defaultReapDeps()`)
  - `report?: typeof reportSilentFallback` (default `reportSilentFallback`)
  *(Making `paused`/`rootProof`/`reapDeps`/`report` optional when `reapEnabled: false` preserves source compatibility with existing report-only test helpers while `defaultSweepDeps()` always wires all four; when `reapEnabled: true`, missing `paused`/`rootProof`/`reapDeps` fail closed rather than reaping.)*
- **Identity gate (both modes):** Reject unless `ident.source === "web-host-key" && WORKSPACE_TREE_ERASURE_HOST_KEY_RE.test(ident.id)` (returns `[]`).
- **Report-only branch (`deps.reapEnabled !== true`):** Strictly unchanged behavior — never calls `paused`, `rootProof`, `reapIfOwnerGone`, or `report`; emits exact `workspace_tree_orphan_sweep host=${host} root=${label} build=${deps.build} scanned=${scanned} owner_gone=${ownerGone} errors=${errors}${reason ? ` reason=${reason}` : ""} mode=report_only hash_prefixes=${hashes.join(",")}` with per-root counting (no cross-root dedup).
- **Reap branch (`deps.reapEnabled === true`):**
  1. **Pause check (R2-4, fail-closed):** Call `deps.paused()`. If `read?.answered`, update `st.pausedLastKnown = read.value === true`. Compute `pausedNow = read?.answered ? read.value === true : st.pausedLastKnown`. If `pausedNow !== false`: emit per-root line with `root_proof=skipped paused=1 reason=${pausedNow === undefined ? "flag_unavailable" : "paused"} mode=reap hash_prefixes=` and return (no Sentry event, matching reconciler R2-4; no `rootProof`, no scan, no reap).
  2. **Service client:** If `deps.service()` throws, emit per-root line with `errors=1 root_proof=skipped paused=0 reason=service_unavailable mode=reap hash_prefixes=` and hourly-throttled Sentry `tick-failed` (`tags: { kind: "tick-failed", host, reason: "service_unavailable" }`, `extra: { cause: causeOf(err) }`), then return.
  3. **Root proof (`proveReapRoots`):** Wrap `deps.rootProof()` in `try/catch` (`proof_threw` on throw). If `!proof.ok`: emit per-root line with `root_proof=unverified paused=0 reason=${proof.reason} mode=reap hash_prefixes=` and hourly-throttled Sentry `root-unverified` (`tags: { kind: "root-unverified", host, reason: proof.reason }`), then return (zero directory scanning, zero reaps).
  4. **Scan & single-chokepoint reap:** Create `const handledIds = new Set<string>()`. For each `{ label, root }` of `deps.roots()`:
     - `readdirSync(root)` (non-ENOENT error → `errors += 1`, record `reap_failed` with closed cause `readdir_failed`).
     - Filter: skip `.`-prefixed, non-`UUID_RE`, non-directory or symlink (`lstatSync` error → `errors += 1`, record `reap_failed` with closed cause `lstat_failed`), or `deps.now() - st.mtimeMs < ORPHAN_MIN_AGE_MS`.
     - Cross-root dedup: `const normId = name.toLowerCase(); if (handledIds.has(normId)) continue; handledIds.add(normId);`.
     - Increment `scanned += 1`.
     - Call `const out = await reapIfOwnerGone(reapDeps, service, normId)`:
       - `"not_gone"` → `notGone += 1`
       - `"proof_error"` → `errors += 1`; record hourly-throttled Sentry `tick-failed` (`reason: "proof_error"`, `cause: out.cause`)
       - `"reaped"` → `ownerGone += 1; reaped += 1; pushHash(normId)`
       - `"live"` → `ownerGone += 1; skippedLive += 1; pushHash(normId)`
       - `"reap_failed"` → `ownerGone += 1; reapFailed += 1; errors += 1; pushHash(normId)`; record hourly-throttled Sentry `tick-failed` (`reason: "reap_failed"`, `cause: out.cause`)
     - Emit plain stdout line (unique `key=value` keys — `root=` for label, `root_proof=` for proof status):
       ```text
       workspace_tree_orphan_sweep host=<host> root=<label> build=<build> scanned=<n> owner_gone=<n> reaped=<n> skipped_live=<n> not_gone=<n> reap_failed=<n> errors=<n> root_proof=ok paused=0[ reason=<reason>] mode=reap hash_prefixes=<csv>
       ```
       and Sentry breadcrumb (`category: "workspace-tree-orphan-sweep"`, `mode: "reap"`, counts only, no raw UUID/path).
  5. **Sentry emit helper:** Calls `deps.report(null, { feature: "workspace-tree-orphan-sweep", op: WORKSPACE_TREE_ERASURE_RECONCILER_OP, message: ..., tags: { kind, host, reason }, extra })`, throttled by `ESCALATION_REPEAT_MS` (`st.lastAt.get(key)`). Never throws; never includes raw UUID or filesystem path.

### 3. Sentry & Runbook Parity (`apps/web-platform/test/sentry-workspace-tree-erasure-kinds-op-contract.test.ts` + `workspace-tree-erasure-reconciler.md`)

- Extend `sentry-workspace-tree-erasure-kinds-op-contract.test.ts` to also read `server/workspace-tree-orphan-sweep.ts`:
  - Assert every Sentry `kind` emitted by `workspace-tree-orphan-sweep.ts` (`root-unverified`, `tick-failed`) is in `WORKSPACE_TREE_ERASURE_KINDS` and emitted under `WORKSPACE_TREE_ERASURE_RECONCILER_OP` (= `WORKSPACE_TREE_ERASURE_OP`).
  - Assert every closed `reason=` word (`paused`, `flag_unavailable`, `service_unavailable`, `proof_threw`, `proof_error`, `reap_failed`) and closed `cause` (`readdir_failed`, `lstat_failed`) emitted by `workspace-tree-orphan-sweep.ts` appears backticked in `knowledge-base/engineering/operations/runbooks/workspace-tree-erasure-reconciler.md` (extending R5-11).
- Update `knowledge-base/engineering/operations/runbooks/workspace-tree-erasure-reconciler.md` with an `## Orphan sweep (#13388)` section documenting:
  - `WORKSPACE_TREE_ORPHAN_SWEEP_REAP` (`false` default / `true` opt-in), shared pause flag `workspace-tree-erasure-reconciler-paused`, `mode=report_only` vs `mode=reap` stdout line schemas (`root_proof=ok|unverified|skipped`), Better Stack read-only verification command (`scripts/followthroughs/orphan-sweep-reap-13388.sh` / `scripts/betterstack-query.sh`), and backticked words (`paused`, `readdir_failed`, `lstat_failed`, `mode=report_only`, `mode=reap`, `root_proof`).
  - Keep every existing backticked word and R8-10 guarded `DELETE` intact.

### 4. PM-Class Follow-Through Probe (`scripts/followthroughs/orphan-sweep-reap-13388.sh` + `.test.sh`)

- Satisfies `wg-pm-class-followthrough-for-operator-dogfood` (new `process.env.WORKSPACE_TREE_ORPHAN_SWEEP_REAP` read without same-PR Doppler write).
- Prologue: `#7797` `set -x` credential refusal (`exit 78`) FIRST; `RETIREMENT:` header naming `scripts/test-all.sh`, `scripts/suite-shard-legs.tsv`, and the runbook; credential posture naming `BETTERSTACK_QUERY_HOST`, `BETTERSTACK_QUERY_USERNAME`, `BETTERSTACK_QUERY_PASSWORD` (already bound in `.github/workflows/scheduled-followthrough-sweeper.yml`).
- Never uses `: "${VAR:?}"` (passes `scripts/lint-followthrough-varq-ban.sh`).
- Queries `scripts/betterstack-query.sh --since 24h --grep 'workspace_tree_orphan_sweep host=' --limit 400`, filters strictly to web-container stdout rows (`CONTAINER_NAME == "soleur-web-platform"`, `_SYSTEMD_UNIT == "docker.service"`, `PRIORITY == "6"`, first line only), evaluates latest line per `(host in {web-1, web-2}) x (root in {workspaces, worktree})`:
  - `exit 0` (`PASS`): all 4 `(host, root)` pairs report `mode=reap`, `root_proof=ok`, `paused=0`, `owner_gone=0`, `reap_failed=0`, `errors=0`.
  - `exit 5` (`ACTION REQUIRED`): all observed hosts report `mode=report_only` (awaiting Doppler flip `WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true` + redeploy on `#13388`).
  - `exit 2` (`NOT YET`): `mode=reap` seen on at least one pair (or `reaped>0` on pass 1 awaiting next pass `owner_gone=0`) with `errors=0`, `reap_failed=0`, `root_proof=ok`, `paused=0`.
  - `exit 1` (`FAIL`): any `mode=reap` pair has `errors>0`, `reap_failed>0`, `root_proof=unverified`, or `paused=1`.
  - `exit 3` (`CANNOT ESTABLISH`): missing credentials, Better Stack query failure, malformed JSON, or zero web-container rows.
  - `exit 78` (`REFUSED`): xtrace enabled with live credentials.
- Accompanying `scripts/followthroughs/orphan-sweep-reap-13388.test.sh` (registered in `scripts/test-all.sh`) tests every exit branch (`0, 1, 2, 3, 5, 78`), non-web-container spoofing rejection, malformed JSON, and mutation controls (with drained stub inputs for SIGPIPE safety).

### 5. Same-Day CLO Pre-Dispatch Audit & Legal Records

- **`knowledge-base/legal/audits/2026-12-09-clo-predispatch-12986.md`** (LF-1):
  - Frontmatter (each key at most once):
    - `title: "CLO pre-dispatch re-evaluation — web-2 weight>0 serve (#12986, #13351)"`
    - `type: clo-predispatch`
    - `date: 2026-12-09`
    - `issue: 12986`
    - `pr: 13821`
    - `read_utc: 2026-12-09T11:14:47Z`
    - `external_counsel: declined-by-owner 2026-12-02`
    - `status: "SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1; conditioned on merge of PR #13821; single-use)"`
    - `signed_off_by: "soleur:legal:clo agent"`
    - `brand_survival_threshold: single-user incident`
    - **Omitted:** `finding_a`, `finding_b`, `d39_read` (both `#13364` and `#13365` are `CLOSED`).
  - Body:
    1. Minimised read timestamp (`2026-12-09T11:14:47Z`, 12-hour gate window ends `2026-12-09T23:14:47Z`), read-only SQL query text + local HMAC-SHA256(`SENTRY_USERID_PEPPER`, `lower(id)`)[:8] hashing note (zero raw IDs, emails, or names printed, logged, or committed), and summary counts in prose (23 non-deleted `auth.users` rows on prd, 0 new accounts since 2026-11: 3 `owner`, 16 `owner's alias`, 4 `team member`; zero external customers, zero pending classifications).
    2. Single 3-column pipe table (`| hash prefix | created | class |`) with all 23 rows:
       - 8 prior rows (`ed86d6d6`, `0b53517b`, `133b3805` = `owner`; `511fee92` = `owner's alias`; `aaedd895`, `27bb07d9`, `7bfce131`, `45323ff5` = `team member`).
       - 15 owner-confirmed test-account rows (`6b6b143b`, `44c8d3b5`, `bc16a825`, `7f59f4f2`, `75bb1f9f`, `0f3d645b`, `6d8711eb`, `9d26ead2`, `c356cdfa`, `3df924ba`, `3ecd8445`, `648425c2`, `64f3cb2f`, `055315ee`, `b4058095` = `owner's alias`).
       - **Hard gate constraints verified:** ZERO pipe rows anywhere in the file contain `unclassified`, `arms-length`, or `arm's length`; ZERO lines anywhere in the file contain `4(12)`, `33(5)`, `Art. 33`, `Article 33`, or `Article 4(12)` (`lint-legal-registers.sh` assertion `(c)`).
    3. Provenance prose citing `2026-12-counsel-review-13173.md` §2 & `#12983` `issuecomment-7342716040` for the 8 prior rows, quoting verbatim the owner's 2026-12-09 typed words `"each of those are tests accounts and can be either deleted or are from the owner itself"` for the 15 test accounts (noting why `owner's alias` is the honest `CLASS_RE` value), and quoting verbatim `#13351` `issuecomment-7359691100` (`"We can skip counsel to serve traffic from web-2"`) with the explicit D31 scope qualifier (counsel is not advised now because zero external/customer accounts exist; this 2026-12-02 decline does not waive D31 prospectively for any future dispatch with an external account).
    4. Condition `(c)` route `(c)(1)` discharge (`#13364` CLOSED via PR `#13664`; `#13365` CLOSED via PR `#13704`; `#13366`/`#13390` CLOSED via PR `#13678`), product blocker `#13389` CLOSED via PR `#13755`, `#12933` CLOSED, live serve preconditions verified on `2026-12-09` (`web2-luks-live-6931.sh` PASS 9 distinct green days; `relay_probe` listening on both hosts; `relay_peer_probe result=ok` both directions; `host_key` resolved on both hosts; orphan sweep `owner_gone=0` on both hosts), and `#13418` trigger limb 1 re-evaluation disposition (item 2 satisfied via `reapIfOwnerGone`, reap default OFF, items 1 & 3 remain open on `#13418`).
    5. Standing re-evaluation triggers (bullet list, no pipe table) + CLO attestation block (conditioned on merge of PR `#13821`, single-use path rule, expiry `2026-12-09T23:14:47Z`, draft-material / not-legal-advice notice).
- **`knowledge-base/legal/compliance-posture.md`** (LF-2):
  - Set `last_updated: 2026-12-09`, prepend HTML header comment (conditioned on merge of PR `#13821`), and append one Active Compliance Items row (`#13350` / `#13351` / `#12986`, `OPEN`, recording standing D31 external-counsel trigger, per-dispatch serve gate, and the 2026-12-02 owner counsel decline for `#12986` traceability).
- **`knowledge-base/legal/article-30-register.md`** (LF-3):
  - Append dated in-cell markers on PA-39 `(g)` and `(c)` (conditioned on merge of PR `#13821`, enumerating all orphan-sweep filters accurately per learning `2026-12-07-legal-disclosure-sweep-exclusions-and-audit-symbol-verification.md` and noting `WORKSPACE_TREE_ORPHAN_SWEEP_REAP` defaults to `false` / `mode=report_only` in production until `#13388` activation).

---

## Implementation Phases

### Phase 1: Failing Tests First (RED — `cq-write-failing-tests-before`)

1. Update `apps/web-platform/test/workspace-tree-erasure-reconciler.test.ts` Guard 6 with the new import-census contract, static chokepoint/strict-equality checks, default `report_only` byte-identical checks, and `mode=reap` behavioral matrix (happy path, cross-root dedup, co-member `owner_gone=false`, R4-3 drain flip, `proof_error`, `holdsLease`, R2-4 pause / `flag_unavailable`, `rootProof` failure, young dir `< 1 h`, non-UUID/symlink/hidden, non-`web-N` host key, Sentry `root-unverified` / `tick-failed` throttling).
2. Extend `apps/web-platform/test/sentry-workspace-tree-erasure-kinds-op-contract.test.ts` to scan `server/workspace-tree-orphan-sweep.ts` for op/kind and R5-11 runbook parity.
3. Run targeted vitest (`npx vitest run --maxWorkers=1 test/workspace-tree-erasure-reconciler.test.ts test/sentry-workspace-tree-erasure-kinds-op-contract.test.ts`) and confirm RED on the new Guard 6 and parity assertions while Guard 5 stays GREEN.

### Phase 2: Reconciler Exports & Orphan-Sweep Reap Arm (GREEN)

1. Edit `apps/web-platform/server/workspace-tree-erasure-reconciler.ts` to export `ReapDeps`, `defaultReapDeps()`, and `readErasurePauseFlag()`, narrow `reapIfOwnerGone` to `ReapDeps`, and wire `defaultReconcilerDeps()`.
2. Edit `apps/web-platform/server/workspace-tree-orphan-sweep.ts` to implement `SweepState`, `newSweepState()`, strict `WORKSPACE_TREE_ORPHAN_SWEEP_REAP === "true"` gating, `WORKSPACE_TREE_ERASURE_HOST_KEY_RE` check, R2-4 fail-closed pause, `proveReapRoots`, cross-root `handledIds` dedup, single-chokepoint `reapIfOwnerGone`, `root_proof=` stdout lines, and throttled `op=workspace-tree-erasure` Sentry reporting.
3. Document `# WORKSPACE_TREE_ORPHAN_SWEEP_REAP=false` in `apps/web-platform/.env.example`.
4. Update `knowledge-base/engineering/operations/runbooks/workspace-tree-erasure-reconciler.md` with `## Orphan sweep (#13388)` and every backticked reason/cause word.
5. Run vitest (`workspace-tree-erasure-reconciler.test.ts`, `sentry-workspace-tree-erasure-kinds-op-contract.test.ts`, `workspace-tree-erasure-wiring.test.ts`, `workspace-tree-erasure-sql-ts-parity.test.ts`, `workspace-tenant-artifacts-reap.test.ts`, `repo-wide-containment.test.ts`) and confirm all GREEN.

### Phase 3: PM Follow-Through Probe, ADR-338, and C4 Model

1. Create `scripts/followthroughs/orphan-sweep-reap-13388.sh` (`chmod +x`) and `scripts/followthroughs/orphan-sweep-reap-13388.test.sh` (`chmod +x`), and register the test in `scripts/test-all.sh` (plus `scripts/suite-shard-legs.tsv` if required).
2. Run `bash scripts/followthroughs/orphan-sweep-reap-13388.test.sh` and `bash scripts/lint-followthrough-varq-ban.sh` — confirm GREEN.
3. Amend `knowledge-base/engineering/architecture/decisions/ADR-338-per-host-workspace-tree-erasure-ledger.md` (item 32).
4. Update `knowledge-base/engineering/architecture/diagrams/model.c4` (`erasureReconciler`), run `bash scripts/regenerate-c4-model.sh` to update `model.likec4.json`, and run `bash plugins/soleur/test/c4-model-freshness.test.sh` + `bash plugins/soleur/test/c4-count-parity.test.sh`.

### Phase 4: Same-Day CLO Pre-Dispatch Audit & Legal Registers

1. Create `knowledge-base/legal/audits/2026-12-09-clo-predispatch-12986.md` per CLO LF-1 (verifying zero `unclassified` / `arms-length` / `arm's length` in any pipe row, and zero `4(12)` / `33(5)` / `Art. 33` / `Article 33` / `Article 4(12)` tokens anywhere in the file).
2. Update `knowledge-base/legal/compliance-posture.md` per CLO LF-2 (`last_updated: 2026-12-09`, header comment, Active Compliance Items row).
3. Update `knowledge-base/legal/article-30-register.md` PA-39 `(g)` and `(c)` per CLO LF-3.
4. Run `bash scripts/lint-legal-registers.sh`, `bash scripts/cf-lb-predispatch-audit-check.test.sh`, a stubbed dry-run of `scripts/cf-lb-predispatch-audit-check.sh` against the committed `2026-12-09-clo-predispatch-12986.md` (asserting `predispatch_audit_ok ... findings=closed`), `python3 scripts/lint-infra-no-human-steps.py`, and `soleur:gdpr-gate` at work Phase 2 exit (`wg-plan-prescribed-skills-must-run-inline`).

---

## Architecture Decision (ADR/C4)

Per `wg-architecture-decision-is-a-plan-deliverable` (plan Phase 2.10):

### ADR

Amend `knowledge-base/engineering/architecture/decisions/ADR-338-per-host-workspace-tree-erasure-ledger.md` (append item 32, dated `2026-12-09`, Ref `#13388`, `#13418`, `#13821`) superseding item 5's report-only-only boundary: records the opt-in `WORKSPACE_TREE_ORPHAN_SWEEP_REAP === "true"` reap arm (default `false`), reuse of `reapIfOwnerGone` / `proveReapRoots` / `workspace-tree-erasure-reconciler-paused`, cross-root `handledIds` deduplication, `op=workspace-tree-erasure` Sentry reuse, and the scoped AP-009 / AP-024 alignment note.

### C4 views

Read all three canonical files (`knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `spec.c4`) and verified `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS):

- **External human actors:** `founder` (existing, unchanged — no new human role or access surface).
- **External systems / vendors:** `hetzner`, `supabase`, `sentry`, `betterstack`, `flagsmith`, `doppler` (all existing, unchanged — zero new vendors or egress edges).
- **Containers / components / data stores touched:** `platform.webapp.erasureReconciler` in `model.c4:182-185` currently states `"report-only orphan sweep (server/workspace-tree-orphan-sweep.ts)"` and `"The orphan sweep reports counts and 8-hex hash prefixes only and removes nothing until #13388"`. That description is falsified once PR `#13821` lands the opt-in reap arm.
- **In-scope C4 edit:** Update `platform.webapp.erasureReconciler`'s `technology` and `description` in `model.c4` to state that `workspace-tree-orphan-sweep.ts` defaults to `report_only` and supports opt-in reap mode behind `WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true` through `reapIfOwnerGone` and the shared pause flag, then regenerate `model.likec4.json` via `bash scripts/regenerate-c4-model.sh`. `views.c4` and `spec.c4` need no edits (`erasureReconciler` intentionally stays unincluded in views per `model.c4:180`, matching `egressForwarder`).

### Sequencing

The ADR amendment and C4 update land in PR `#13821` alongside the code (describing the shipped opt-in capability while honestly noting production remains `report_only` until `#13388` activation).

---

## User-Brand Impact

*(Target-User Impact framing per `hr-weigh-every-decision-against-target-user-impact`)*

- **If this lands broken, the user experiences:**
  - *False-positive orphan reap:* Irreversible deletion of a live founder's or surviving team co-member's workspace tree, uncommitted working copy, and Claude session transcripts on a serving web host.
  - *Silent kill-switch bypass:* Continued background deletion during an incident when Flagsmith is unreachable if the sweep fell back to `paused=false`.
  - *Silent non-reap / Art. 17 drift:* Deleted users' pre-ledger workspace directories survive on disk after `#13388` activation with no alert or observable count line.
  - *Malformed pre-dispatch audit:* Serve gate refuses `cf-lb-overlay.yml mode=serve` (`#12986`) or spends the single-use audit path unnecessarily.
- **If this leaks, the user's data is exposed via:**
  - Raw workspace UUIDs or filesystem paths emitted in Better Stack stdout lines or Sentry events (mitigated: 8-hex peppered `idHashPrefix` only, never raw UUIDs/paths).
  - Raw account IDs, emails, or names committed to the public repository inside `knowledge-base/legal/audits/2026-12-09-clo-predispatch-12986.md` (mitigated: 8-hex peppered hash prefixes and `YYYY-MM` creation months only).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** A false-positive deletion of one founder's or team co-member's live workspace tree is irreversible single-user data loss, and leaking a single account identifier or email into a public repo audit file is a reportable privacy incident at `n = 1` user.
- **CPO plan-time sign-off (`requires_cpo_signoff: true`):** `APPROVED WITH CONDITIONS` (`soleur:product:cpo`, 2026-12-09 — conditions CPO-C1 through CPO-C4 folded into Technical Approach, Guard Contract, and Acceptance Criteria). `soleur:engineering:review:user-impact-reviewer` is required at review time.

---

## Observability

```yaml
liveness_signal:
  what: "Per-host plain stdout line `workspace_tree_orphan_sweep host=<web-N> root=<workspaces|worktree> build=<sha> ... mode=<report_only|reap>` shipped by Vector journald to Better Stack Logs, plus Sentry breadcrumb `category=workspace-tree-orphan-sweep`"
  cadence: "First pass 10 min after web-platform boot (`ORPHAN_SWEEP_FIRST_DELAY_MS`), then every 6 h (`ORPHAN_SWEEP_INTERVAL_MS`)"
  alert_target: "Sentry issue alert `art17_workspace_tree_erasure_incomplete` (email on any `op=workspace-tree-erasure` event); Better Stack follow-through probe `scripts/followthroughs/orphan-sweep-reap-13388.sh`"
  configured_in: "apps/web-platform/server/workspace-tree-orphan-sweep.ts (startWorkspaceTreeOrphanSweep) + apps/web-platform/infra/sentry/issue-alerts.tf (art17_workspace_tree_erasure_incomplete) + scripts/followthroughs/orphan-sweep-reap-13388.sh"

error_reporting:
  destination: "Sentry web-platform via `SENTRY_DSN` through `reportSilentFallback` (`feature=workspace-tree-orphan-sweep`, `op=workspace-tree-erasure`, tags `kind=root-unverified` or `kind=tick-failed`, hourly throttled per key, 8-hex hash prefixes only)"
  fail_loud: "Non-zero `errors=` / `reap_failed=` or `root_proof=unverified` / `paused=1` / `reason=<word>` on plain stdout `workspace_tree_orphan_sweep` lines; `::error::predispatch_audit_refused reason=<word>` in `cf-lb-overlay.yml` workflow run log"

failure_modes:
  - mode: "Volume mount missing or root unwritable during `mode=reap` (`proveReapRoots` fails)"
    detection: "Layer 1 (`sentry-correlation`): `reportSilentFallback` emits `op=workspace-tree-erasure` `kind=root-unverified` with `reason=<proof.reason>` (hourly); Layer 3 (`vector`): plain stdout `workspace_tree_orphan_sweep ... root_proof=unverified reason=<proof.reason> mode=reap`"
    alert_route: "Sentry `art17_workspace_tree_erasure_incomplete` email (`sentry-correlation`) + `orphan-sweep-reap-13388.sh` exit 1 FAIL"
  - mode: "Supabase service client unavailable, `workspace_tree_erasure_owner_gone` RPC error (`proof_error`), `readdir`/`lstat` fault, or `reapWorkspaceTenantArtifacts` failure (`reap_failed`) in `mode=reap`"
    detection: "Layer 1 (`sentry-correlation`): `reportSilentFallback` emits `op=workspace-tree-erasure` `kind=tick-failed` with closed `reason` and id-free `extra.cause` (hourly); Layer 3 (`vector`): plain stdout `workspace_tree_orphan_sweep ... errors>=1 [reap_failed>=1] reason=<word> mode=reap`"
    alert_route: "Sentry `art17_workspace_tree_erasure_incomplete` email (`sentry-correlation`) + `orphan-sweep-reap-13388.sh` exit 1 FAIL"
  - mode: "Emergency pause flag ON or Flagsmith unreachable on first `mode=reap` pass (`flag_unavailable`)"
    detection: "Layer 3 (`vector`): plain stdout `workspace_tree_orphan_sweep ... root_proof=skipped paused=1 reason=<paused|flag_unavailable> mode=reap` (fail-closed, zero reaps); Layer 1 (`sentry-correlation`): `feature-flags` reader fallback warning"
    alert_route: "`orphan-sweep-reap-13388.sh` exit 1 FAIL when `paused=1` in `mode=reap`; existing `workspace-tree-erasure-status.sh` `RECONCILER_PAUSED`"
  - mode: "Live lease or co-member / live owner blocks reap of a candidate directory"
    detection: "Layer 3 (`vector`): plain stdout `workspace_tree_orphan_sweep ... skipped_live=<n> not_gone=<n> mode=reap` (expected safety refusal; no Sentry page)"
    alert_route: "Better Stack log inspection (`vector`); if `owner_gone>0` persists across passes, `orphan-sweep-reap-13388.sh` stays exit 2 NOT YET"
  - mode: "Orphan-sweep reap env var not yet enabled on production hosts after merge"
    detection: "Layer 3 (`vector`): plain stdout lines continue emitting `mode=report_only` on `web-1` and `web-2`"
    alert_route: "Daily `scheduled-followthrough-sweeper.yml` (`workflow run log`) executes `orphan-sweep-reap-13388.sh` -> exit 5 ACTION REQUIRED"
  - mode: "Pre-dispatch audit file stale (>12 h / wrong UTC date), malformed, reused, or missing required classification rows at `cf-lb-overlay.yml mode=serve`"
    detection: "Layer 6 (`workflow run log` + `::error::`): `scripts/cf-lb-predispatch-audit-check.sh` exits 1 BEFORE credentials and plan with `::error::predispatch_audit_refused reason=<word>`"
    alert_route: "GitHub Actions step summary and failed `cf-lb-overlay.yml` workflow run (`workflow run log`)"

logs:
  where: "Docker journald stdout (`CONTAINER_NAME=soleur-web-platform`, `_SYSTEMD_UNIT=docker.service`, `PRIORITY=6`) shipped by Vector to Better Stack Logs; GitHub Actions `cf-lb-overlay.yml` and `scheduled-followthrough-sweeper.yml` run logs"
  retention: "Better Stack Logs 90 days (PA-8); Sentry events 90 days; GitHub Actions logs 90 days"

discoverability_test:
  command: "bash scripts/followthroughs/orphan-sweep-reap-13388.sh"
  expected_output: "PASS or ACTION REQUIRED or NOT YET"
  credentials_required: "BETTERSTACK_QUERY_HOST, BETTERSTACK_QUERY_USERNAME, BETTERSTACK_QUERY_PASSWORD (Doppler prd_terraform / sweeper repo secrets) — live per-host `workspace_tree_orphan_sweep` stdout lines exist only in Better Stack Logs and have no unauthenticated substitute"
```

---

## Guard Contract

### Guard 1 — Guard 6: Orphan-sweep default-off and single-chokepoint reap contract

**Property.** `apps/web-platform/server/workspace-tree-orphan-sweep.ts` never mutates the filesystem unless `WORKSPACE_TREE_ORPHAN_SWEEP_REAP === "true"`, and in reap mode reaches deletion solely through `reapIfOwnerGone` behind verified `^web-[0-9]+$` host identity, fail-closed R2-4 pause check, `proveReapRoots`, `ORPHAN_MIN_AGE_MS`, and per-pass cross-root deduplication.

**Assembly.** Structural enforcement across three surfaces in `apps/web-platform/test/workspace-tree-erasure-reconciler.test.ts` (alongside unchanged Guard 5 rows 2 & 2b): (1) the import-graph walker `importCensus` traversing `server/workspace-tree-orphan-sweep.ts` and every reachable local module outside the Guard-5-governed `server/workspace-tree-erasure-reconciler.ts` edge (allowlisting only the reconciler chokepoint exports on that edge); (2) comment-stripped static checks on `server/workspace-tree-orphan-sweep.ts` asserting exactly one `reapIfOwnerGone(` call site ordered after `WORKSPACE_TREE_ORPHAN_SWEEP_REAP === "true"`, `WORKSPACE_TREE_ERASURE_HOST_KEY_RE.test(`, pause gate, `proof.ok`, `ORPHAN_MIN_AGE_MS`, and `handledIds`; (3) behavioral filesystem + injected-RPC tests driving `runOrphanSweep` and `defaultSweepDeps` across report-only default and every reap refusal arm.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Import `reapWorkspaceTenantArtifacts`, `removeWorkspaceDir`, or `rmSync` directly in `server/workspace-tree-orphan-sweep.ts` | RED |
| 2 | Relax `env.WORKSPACE_TREE_ORPHAN_SWEEP_REAP === "true"` to truthy coercion (`Boolean(...)`) or default `true` | RED |
| 3 | Bypass the R2-4 pause / `flag_unavailable` check before `reapIfOwnerGone` in `mode=reap` | RED |
| 4 | Bypass `proveReapRoots` (`proof.ok`) before scanning/reaping in `mode=reap` | RED |
| 5 | Remove `handledIds` cross-root deduplication when the same UUID exists under both `workspaces` and `worktree` | RED |

### Guard 2 — Orphan-sweep Sentry op/kind and runbook closed-word parity

**Property.** Every Sentry event `kind` emitted by `apps/web-platform/server/workspace-tree-orphan-sweep.ts` belongs to `WORKSPACE_TREE_ERASURE_KINDS` under `WORKSPACE_TREE_ERASURE_OP`, and every closed `reason=` / `cause` word it emits is backticked in `knowledge-base/engineering/operations/runbooks/workspace-tree-erasure-reconciler.md`.

**Assembly.** Source-derived regex extractors in `apps/web-platform/test/sentry-workspace-tree-erasure-kinds-op-contract.test.ts` scanning `server/workspace-tree-orphan-sweep.ts` alongside `server/workspace-tree-erasure-reconciler.ts`, `server/account-delete.ts`, and `server/workspace-tree-erasure-ledger.ts`, compared against `WORKSPACE_TREE_ERASURE_KINDS`, `infra/sentry/issue-alerts.tf` (`art17_workspace_tree_erasure_incomplete`), and the runbook markdown text.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Emit a Sentry `kind` in `workspace-tree-orphan-sweep.ts` outside `WORKSPACE_TREE_ERASURE_KINDS` or under another `op` | RED |
| 2 | Remove a backticked reason or cause word (e.g. `` `readdir_failed` ``) from `workspace-tree-erasure-reconciler.md` | RED |
| 3 | Add a second undocumented closed `cause` word in `workspace-tree-orphan-sweep.ts` after a documented first one | RED |

### Guard 3 — Follow-through probe fail-closed and xtrace contract

**Property.** `scripts/followthroughs/orphan-sweep-reap-13388.sh` exits `0` only when live web-container Better Stack rows prove all four `(web-1|web-2) x (workspaces|worktree)` pairs are in `mode=reap` with `root_proof=ok`, `paused=0`, `owner_gone=0`, `reap_failed=0`, and `errors=0`, refuses xtrace with live credentials (`exit 78`), and ignores spoofed non-web-container rows.

**Assembly.** `scripts/followthroughs/orphan-sweep-reap-13388.test.sh` (registered in `scripts/test-all.sh`) driving the real probe script with a stubbed `BETTERSTACK_QUERY_SH` (draining stdin under ignored SIGPIPE) across all 6 exit codes (`0, 1, 2, 3, 5, 78`), plus `scripts/lint-followthrough-varq-ban.sh` enforcing no `${VAR:?}` and no banned Sentry token name.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the `CONTAINER_NAME == "soleur-web-platform"` / `_SYSTEMD_UNIT == "docker.service"` / `PRIORITY == "6"` jq filter so a spoofed non-web-container row produces `exit 0` | RED |
| 2 | Remove the prologue `set -x` credential refusal (`exit 78`) | RED |
| 3 | Report `exit 0` when `web-1` is `mode=reap` clean and `web-2` is still `mode=report_only` or has `errors=1` | RED |

---

## GDPR & Legal-Gate Checklist

- [ ] **LF-1 (`2026-12-09-clo-predispatch-12986.md`):** Exact path `knowledge-base/legal/audits/2026-12-09-clo-predispatch-12986.md`; `read_utc: 2026-12-09T11:14:47Z`; `external_counsel: declined-by-owner 2026-12-02` with explicit D31 zero-external-account scope qualifier; `finding_a` / `finding_b` / `d39_read` omitted (`#13364` & `#13365` CLOSED); 23-row account table (3 `owner`, 16 `owner's alias`, 4 `team member`); verbatim owner quotes for both the 15 test accounts (`2026-12-09`) and the counsel decline (`2026-12-02`); exact minimised query + peppered-HMAC hashing documented; zero PII/emails/raw IDs/names.
- [ ] **LF-1 Gate Trap 1 (`cf-lb-predispatch-audit-check.sh`):** Zero Markdown pipe rows (`|...`) anywhere in `2026-12-09-clo-predispatch-12986.md` contain `unclassified`, `arms-length`, or `arm's length` (case-insensitive).
- [ ] **LF-1 Gate Trap 2 (`lint-legal-registers.sh`):** Zero occurrences of `4(12)`, `33(5)`, `Art. 33`, `Article 33`, or `Article 4(12)` anywhere in `2026-12-09-clo-predispatch-12986.md`.
- [ ] **LF-2 (`compliance-posture.md`):** `last_updated: 2026-12-09`, top HTML header comment (conditioned on merge of PR `#13821`), and new Active Compliance Items row (`#13350` / `#13351` / `#12986`, `OPEN`).
- [ ] **LF-3 (`article-30-register.md` PA-39 & non-edits):** Append-only dated in-cell markers on PA-39 `(g)` and `(c)` enumerating all sweep filters accurately; zero edits to `docs/legal/*`, Eleventy mirrors, `LEGAL_DOC_SHAS`, `TC_VERSION`, or `knowledge-base/legal/audits/2026-12-counsel-review-13173.md`.
- [ ] **LF-4 (`#13418` trigger limb 1):** Reap arm routes strictly through `reapIfOwnerGone` → `workspace_tree_erasure_owner_gone` (migration 197 `workspace_members` exclusion) with a unit test for `owner_gone=false`, defaults OFF, and records `#13418` re-evaluation disposition in the audit, `compliance-posture.md` header comment, and PR body (`Ref #13418`, stays OPEN).
- [ ] **LF-5 (`Closes #13351`):** Standalone `Closes #13351` line in PR `#13821` body (valid while PR merges on `2026-12-09` UTC `<= 2026-12-09T23:14:47Z`); `Ref #13388`, `Ref #12986`, `Ref #13418` only (never auto-close).
- [ ] **Work Phase 2 exit (`hr-gdpr-gate-on-regulated-data-surfaces`, `wg-plan-prescribed-skills-must-run-inline`):** Run `soleur:gdpr-gate` inline before review/ship.

---

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief / #13388] Implement reap mode for apps/web-platform/server/workspace-tree-orphan-sweep.ts (gated behind WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true, default false/report_only; reusing proveReapRoots, pause flag workspace-tree-erasure-reconciler-paused, and reapIfOwnerGone so #13418 item 2 workspace_members exclusion holds; updating Guard 6 and tests in apps/web-platform/test/workspace-tree-erasure-reconciler.test.ts; also check #13418 re-evaluation trigger)." | Phase 1–2 (`workspace-tree-erasure-reconciler.ts`, `workspace-tree-orphan-sweep.ts`, `workspace-tree-erasure-reconciler.test.ts`, `sentry-workspace-tree-erasure-kinds-op-contract.test.ts`, `.env.example`) | mapped |
| 2 | "[brief / #13388] Post-merge Doppler flip (WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true) stays Operator-authorizes on #13388 (Ref #13388, do NOT auto-close #13388)." | `Ref #13388` only; post-merge flip & Step 3 destruction note preserved on `#13388` (CPO-C3 / TF-3) | mapped |
| 3 | "[brief / #13351] File the same-day CLO pre-dispatch audit knowledge-base/legal/audits/2026-12-09-clo-predispatch-12986.md (plus compliance-posture.md Active Items row if required) satisfying cf-lb-a-record-gaplessness-verify.md (\"Legal condition for every web-2 weight>0 dispatch (#13173)\") and scripts/cf-lb-predispatch-audit-check.sh." | Phase 4 (`2026-12-09-clo-predispatch-12986.md`, `compliance-posture.md` header comment + Active Items row, `Closes #13351`) | mapped |
| 4 | "[brief / #12986] Ref #12986 ONLY (never auto-close). Explicit per-command go-ahead for cf-lb-overlay.yml mode=serve dispatch and AC13 live chat turn stay operator-gated post-merge." | `Ref #12986` only; no workflow dispatch or live chat turn in this PR (CPO-C3 / decision-challenges.md) | mapped |
| 5 | "[brief] Check `wg-pm-class-followthrough-for-operator-dogfood`: adding a new `process.env.WORKSPACE_TREE_ORPHAN_SWEEP_REAP` read without a same-PR Doppler write! Note that in the plan!" | Phase 3 (`scripts/followthroughs/orphan-sweep-reap-13388.sh` + `.test.sh`, registered in `scripts/test-all.sh`, enrolled at ship Phase 7 Step 3.5) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/server/workspace-tree-orphan-sweep.ts` | asks 1–2 ("Implement reap mode for apps/web-platform/server/workspace-tree-orphan-sweep.ts (gated behind WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true, default false/report_only; reusing proveReapRoots, pause flag workspace-tree-erasure-reconciler-paused, and reapIfOwnerGone...)") | asked |
| `apps/web-platform/server/workspace-tree-erasure-reconciler.ts` (`ReapDeps`, `defaultReapDeps()`, `readErasurePauseFlag()`) | ask 1 ("reusing proveReapRoots, pause flag workspace-tree-erasure-reconciler-paused, and reapIfOwnerGone") | asked |
| `apps/web-platform/test/workspace-tree-erasure-reconciler.test.ts` (Guard 6 + reap tests) | ask 1 ("updating Guard 6 and tests in apps/web-platform/test/workspace-tree-erasure-reconciler.test.ts") | asked |
| `apps/web-platform/test/sentry-workspace-tree-erasure-kinds-op-contract.test.ts` | — | inferred — justification: CTO ruling TF-1/TF-5 + `cq-silent-fallback-must-mirror-to-sentry` require routing orphan-sweep reap faults through `op=workspace-tree-erasure` (`root-unverified`, `tick-failed`) and extending the existing contract test + R5-11 runbook parity check so undocumented kinds/reasons cannot drift |
| `apps/web-platform/.env.example` | ask 1 & brief ("`.env.example` (if WORKSPACE_TREE_ORPHAN_SWEEP_REAP needs documenting or PM followthrough check!)") | asked |
| `scripts/followthroughs/orphan-sweep-reap-13388.sh` + `.test.sh` + `scripts/test-all.sh` | ask 5 ("Check `wg-pm-class-followthrough-for-operator-dogfood`: adding a new `process.env.WORKSPACE_TREE_ORPHAN_SWEEP_REAP` read without a same-PR Doppler write") | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-338-per-host-workspace-tree-erasure-ledger.md` | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable` (plan Phase 2.10) + CTO TF-5 require amending ADR-338 item 5 in the same PR so recorded architecture does not claim the orphan sweep has no reap code or flag |
| `knowledge-base/engineering/architecture/diagrams/model.c4` + `model.likec4.json` | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable` C4 completeness mandate + CTO TF-5 (`model.c4:183-184` explicitly says "report-only orphan sweep ... removes nothing until #13388"; `c4-model-freshness.test.sh` fails CI if `model.likec4.json` is not regenerated alongside `model.c4`) |
| `knowledge-base/engineering/operations/runbooks/workspace-tree-erasure-reconciler.md` | — | inferred — justification: R5-11 parity test in `sentry-workspace-tree-erasure-kinds-op-contract.test.ts` requires every closed reason/cause word emitted under `op=workspace-tree-erasure` to appear backticked in this runbook (CTO TF-5) |
| `knowledge-base/legal/audits/2026-12-09-clo-predispatch-12986.md` | ask 3 ("File the same-day CLO pre-dispatch audit knowledge-base/legal/audits/2026-12-09-clo-predispatch-12986.md") | asked |
| `knowledge-base/legal/compliance-posture.md` | ask 3 ("plus compliance-posture.md Active Items row if required") | asked |
| `knowledge-base/legal/article-30-register.md` (PA-39 `(c)` & `(g)` markers) | — | inferred — justification: CLO ruling LF-3 — PA-39 `(g)` currently states the orphan sweep "removes nothing" and has no flag; an append-only dated marker is required for Art. 30 record accuracy when the default-off reap arm lands on `main` |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `scripts`, `knowledge-base`
- Planned files: 15 (3 created, 12 edited) | Estimated changed lines: ~650 (excluding generated `model.likec4.json` canonical JSON refresh)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — all 15 files serve one tightly coupled web-2 pre-dispatch bundle (`#13388` code + `#13351` same-day audit) below every split threshold.

---

## Acceptance Criteria

### Functional Requirements

- [ ] **AC1 (Default-off `report_only`):** With `WORKSPACE_TREE_ORPHAN_SWEEP_REAP` unset, empty, `"false"`, `"1"`, `"yes"`, or `"TRUE"`, `defaultSweepDeps(env).reapEnabled` is `false`; `runOrphanSweep` never calls `paused`, `rootProof`, or `reapIfOwnerGone`, leaves filesystem fixtures byte-identical even when `owner_gone=true`, and emits the exact `mode=report_only` line format per root.
- [ ] **AC2 (Single-chokepoint `mode=reap`):** With `WORKSPACE_TREE_ORPHAN_SWEEP_REAP === "true"`, `runOrphanSweep` gates on verified `ident.source === "web-host-key" && WORKSPACE_TREE_ERASURE_HOST_KEY_RE.test(ident.id)`, R2-4 fail-closed pause (`workspace-tree-erasure-reconciler-paused`), `proveReapRoots`, `ORPHAN_MIN_AGE_MS`, cross-root `handledIds` deduplication, and deletes solely via `reapIfOwnerGone` (preserving migration 197's `workspace_members` exclusion for `#13418` item 2, session abort/drain, post-drain owner-gone re-check, and `holdsWorktreeLeaseFor`).
- [ ] **AC3 (Unique-key `mode=reap` stdout & Sentry reporting):** In `mode=reap`, stdout lines carry `root=<workspaces|worktree>` and `root_proof=<ok|unverified|skipped>` (no duplicate `root=` key), counts (`scanned`, `owner_gone`, `reaped`, `skipped_live`, `not_gone`, `reap_failed`, `errors`), `paused=<0|1>`, optional `reason=<word>`, `mode=reap`, and `hash_prefixes=<8-hex csv>` (never raw UUIDs or paths). Failures (`root-unverified`, `service_unavailable`, `proof_error`, `reap_failed`) emit hourly-throttled Sentry events under `op=workspace-tree-erasure` (`WORKSPACE_TREE_ERASURE_OP`) with closed `extra.cause`.
- [ ] **AC4 (Guard 5 unchanged & Guard 6 evolved):** Guard 5 rows 1–5 (including row 2 and row 2b importer census) in `apps/web-platform/test/workspace-tree-erasure-reconciler.test.ts` pass untouched; Guard 6 passes with updated import census, static chokepoint/gating checks, and full behavioral matrix (including `#13418` co-member `owner_gone=false`, R4-3 drain flip, R2-4 pause/unanswered, and cross-root dedup).
- [ ] **AC5 (Sentry & Runbook parity):** `apps/web-platform/test/sentry-workspace-tree-erasure-kinds-op-contract.test.ts` scans `workspace-tree-orphan-sweep.ts` and passes, and `knowledge-base/engineering/operations/runbooks/workspace-tree-erasure-reconciler.md` documents `## Orphan sweep (#13388)` with every closed reason/cause word backticked.
- [ ] **AC6 (PM follow-through probe):** `scripts/followthroughs/orphan-sweep-reap-13388.sh` and `scripts/followthroughs/orphan-sweep-reap-13388.test.sh` (registered in `scripts/test-all.sh`) pass locally, pass `scripts/lint-followthrough-varq-ban.sh`, and `apps/web-platform/.env.example` documents `# WORKSPACE_TREE_ORPHAN_SWEEP_REAP=false`.
- [ ] **AC7 (ADR-338 & C4 lockstep):** `ADR-338` carries item 32; `model.c4` + regenerated `model.likec4.json` pass `plugins/soleur/test/c4-model-freshness.test.sh` and `plugins/soleur/test/c4-count-parity.test.sh`.
- [ ] **AC8 (Same-day CLO pre-dispatch audit & gate PASS):** `knowledge-base/legal/audits/2026-12-09-clo-predispatch-12986.md` satisfies LF-1 (23 classified rows, 0 unclassified, 0 arms-length, `read_utc: 2026-12-09T11:14:47Z`, `external_counsel: declined-by-owner 2026-12-02` with D31 scope qualifier, no `finding_a`/`finding_b`/`d39_read`, zero pipe-row trap words, zero `DETERMINATION_PATTERN` tokens), and a dry-run of `scripts/cf-lb-predispatch-audit-check.sh` against the committed file (with stubbed `gh` reporting `#13364`/`#13365`/`#13389` CLOSED) exits `0` printing `predispatch_audit_ok path=knowledge-base/legal/audits/2026-12-09-clo-predispatch-12986.md read_utc=2026-12-09T11:14:47Z findings=closed`.
- [ ] **AC9 (Legal registers & non-edits):** `knowledge-base/legal/compliance-posture.md` (`last_updated: 2026-12-09`, header comment + Active Items row) and `knowledge-base/legal/article-30-register.md` (PA-39 `(c)` & `(g)` markers) pass `bash scripts/lint-legal-registers.sh`; `git diff origin/main -- docs/legal/ plugins/soleur/docs/pages/legal/ apps/web-platform/lib/legal/legal-doc-shas.ts knowledge-base/legal/audits/2026-12-counsel-review-13173.md` is empty.
- [ ] **AC10 (Issue closure hygiene):** PR `#13821` body carries `Closes #13351` on its own line (conditioned on merging `2026-12-09` UTC `<= 2026-12-09T23:14:47Z`) and `Ref #13388`, `Ref #12986`, `Ref #13418` only (no auto-close keywords on `#13388`, `#12986`, or `#13418` per `wg-use-closes-n-in-pr-body-not-title-to`).

### Non-Functional & Quality Gates

- [ ] **NFR check:** Improves NFR-040 (Data Retention / Art. 17 backfill readiness) and maintains NFR-001/NFR-003 (Better Stack + Sentry `op=workspace-tree-erasure` with 8-hex hash prefixes only) and NFR-027 (LUKS roots verified by `proveReapRoots`).
- [ ] **Lint & test suites green:**
  - `cd apps/web-platform && npx vitest run --maxWorkers=1 test/workspace-tree-erasure-reconciler.test.ts test/sentry-workspace-tree-erasure-kinds-op-contract.test.ts test/workspace-tree-erasure-wiring.test.ts test/workspace-tree-erasure-sql-ts-parity.test.ts test/workspace-tenant-artifacts-reap.test.ts test/repo-wide-containment.test.ts`
  - `cd apps/web-platform && npx tsc --noEmit`
  - `bash scripts/cf-lb-predispatch-audit-check.test.sh`
  - `bash scripts/lint-legal-registers.sh`
  - `bash scripts/followthroughs/orphan-sweep-reap-13388.test.sh`
  - `bash scripts/lint-followthrough-varq-ban.sh`
  - `bash plugins/soleur/test/c4-model-freshness.test.sh && bash plugins/soleur/test/c4-count-parity.test.sh`
  - `python3 scripts/lint-infra-no-human-steps.py --changed`
  - `soleur:gdpr-gate` run inline at work Phase 2 exit (`wg-plan-prescribed-skills-must-run-inline`).

---

## Domain Review

**Domains relevant:** Engineering, Legal, Product (brand-survival sign-off only; UI tier `NONE`).

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Ruled on TF-1 through TF-5 (`decision-challenges.md`): reuse `reapIfOwnerGone` via exported `ReapDeps`/`defaultReapDeps()` + `readErasurePauseFlag()`, preserve Guard 5 untouched, evolve Guard 6, add cross-root `handledIds` dedup + unique `root_proof=` stdout field, emit `mode=reap` faults under `op=workspace-tree-erasure` (`root-unverified`, `tick-failed`), add PM follow-through probe `orphan-sweep-reap-13388.sh` + `.test.sh`, and update ADR-338, `model.c4`/`model.likec4.json`, and `workspace-tree-erasure-reconciler.md`. Confirmed `#13418` item 2 satisfied and `#13351` engineering conditions met.

### Legal (CLO)

**Status:** reviewed
**Assessment:** Ruled on LF-1 through LF-5 (`decision-challenges.md`): confirmed exact shape of `2026-12-09-clo-predispatch-12986.md` (`read_utc: 2026-12-09T11:14:47Z`, `external_counsel: declined-by-owner 2026-12-02` with D31 scope qualifier, omit `finding_a`/`finding_b`/`d39_read`, 23 rows with 15 owner-confirmed test accounts classed as `owner's alias` quoting verbatim, pipe-row and `DETERMINATION_PATTERN` traps avoided), `compliance-posture.md` header comment + Active Items row, append-only PA-39 `(c)` & `(g)` markers, zero `docs/legal/` edits, `2026-12-counsel-review-13173.md` untouched, `#13418` trigger limb 1 discharged for merge while `#13418` stays OPEN, and `Closes #13351` (conditioned on same-day merge `<= 2026-12-09T23:14:47Z`).

### Product (CPO)

**Status:** reviewed — `APPROVED WITH CONDITIONS` (CPO-C1 through CPO-C4, all incorporated).
**Product/UX Gate:** Tier `NONE` (zero UI pages, components, or user-facing copy modified; mechanical UI-surface override checked against `Files to Create` + `Files to Edit` — zero matches). `#13389` (CPO C1(a) session continuity) verified `CLOSED` (`PR #13755`).

---

## Test Scenarios

### Acceptance Tests (RED phase targets)

- **[unit]** Given `WORKSPACE_TREE_ORPHAN_SWEEP_REAP` is unset, `""`, `"false"`, `"1"`, `"yes"`, or `"TRUE"`, when `defaultSweepDeps(env)` and `runOrphanSweep` execute against a real `mkdtemp` fixture with `owner_gone=true`, then `reapEnabled` is `false`, `paused`/`rootProof`/`reap` are never called, all files remain byte-identical, and per-root `mode=report_only` lines are emitted.
- **[unit]** Given `reapEnabled: true` and an old (`> 1 h`) UUID directory `A` present in BOTH `workspaces` and `worktree` with `owner_gone=true`, `paused=false`, `rootProof={ok:true}`, and `holdsLease=false`, when `runOrphanSweep` runs, then `reapIfOwnerGone` is invoked exactly once for `A` (cross-root `handledIds` dedup), `workspaces` line prints `reaped=1 errors=0 root_proof=ok paused=0 mode=reap`, `worktree` line prints `scanned=0 reaped=0`, and neither line contains raw UUID `A`.
- **[unit]** Given `reapEnabled: true` and an old UUID directory `A` whose owner user rows are gone while a `workspace_members` row exists (`owner_gone` returns `false`, `#13418` item 2), when `runOrphanSweep` runs, then `reap` is NOT called, `not_gone=1 reaped=0` is emitted, and the fixture remains intact.
- **[unit]** Given `reapEnabled: true` and `owner_gone` returns `true` pre-drain then `false` post-drain (R4-3 late-joining member), when `runOrphanSweep` runs, then `reap` is NOT called and `not_gone=1 reaped=0` is emitted.
- **[unit]** Given `reapEnabled: true` and `paused` returns `{ value: true, answered: true }` OR `{ value: false, answered: false }` on first pass (R2-4 unanswered) OR `{ value: false, answered: false }` after a prior `{ value: true, answered: true }` (R2-4 held pause), when `runOrphanSweep` runs, then `rootProof` and `reap` are NOT called, zero Sentry events are emitted, and lines print `root_proof=skipped paused=1 reason=paused|flag_unavailable mode=reap`.
- **[unit]** Given `reapEnabled: true` and `rootProof` returns `{ ok: false, reason: "workspaces_root_empty_unmapped" }` (or throws), when `runOrphanSweep` runs, then zero directories are scanned or reaped, lines print `root_proof=unverified paused=0 reason=workspaces_root_empty_unmapped mode=reap`, and Sentry receives hourly-throttled `op=workspace-tree-erasure` `kind=root-unverified`.
- **[unit]** Given `reapEnabled: true` and `reap` throws `WorkspaceReapError` OR `owner_gone` throws (`proof_error`) OR `service()` throws (`service_unavailable`), when `runOrphanSweep` runs, then `errors=1` (and `reap_failed=1` for reap errors) is printed and Sentry receives hourly-throttled `op=workspace-tree-erasure` `kind=tick-failed` with closed `extra.cause` and zero raw UUIDs.
- **[unit]** Given `reapEnabled: true` and `holdsLease` returns `true`, when `runOrphanSweep` runs, then `reap` is NOT called and `skipped_live=1 owner_gone=1 reaped=0` is emitted.
- **[unit]** Given `identity()` returns `{ id: "hetzner-3", source: "web-host-key" }` (non-`^web-[0-9]+$`), when `runOrphanSweep` runs in either mode, then it returns `[]` and touches nothing.
- **[unit]** Given `reapEnabled: true`, when `runOrphanSweep` encounters a directory younger than `ORPHAN_MIN_AGE_MS`, a `.hidden` directory, a non-UUID directory, or a symlink named as a UUID, then none is scanned or reaped.

### Regression & Contract Tests

- **[unit]** Guard 5 rows 1–5 (`apps/web-platform/test/workspace-tree-erasure-reconciler.test.ts`) pass without modification, proving `reapWorkspaceTenantArtifacts` is still imported ONLY by `account-delete.ts`, `workspace-tree-erasure-reconciler.ts`, and `workspace.ts`.
- **[unit]** Guard 6 import census + static chokepoint check proves `workspace-tree-orphan-sweep.ts` imports zero `FS_MUTATORS` and zero `FORBIDDEN_NAMES`, calls `reapIfOwnerGone` at exactly one site behind all five guards, and `workspace-tree-erasure-reconciler.ts` defines neither `runOrphanSweep` nor `workspace_tree_orphan_sweep`.
- **[unit]** `apps/web-platform/test/sentry-workspace-tree-erasure-kinds-op-contract.test.ts` passes with `server/workspace-tree-orphan-sweep.ts` included in emitter and R5-11 runbook parity scans.
- **[integration]** `bash scripts/followthroughs/orphan-sweep-reap-13388.test.sh` passes all exit-code fixtures (`0, 1, 2, 3, 5, 78`), spoofing rejections, and mutation controls; `bash scripts/lint-followthrough-varq-ban.sh` exits `0`.
- **[integration]** `bash scripts/cf-lb-predispatch-audit-check.test.sh` exits `0`, and running `scripts/cf-lb-predispatch-audit-check.sh` against the committed `knowledge-base/legal/audits/2026-12-09-clo-predispatch-12986.md` with stubbed `gh` (`13364=CLOSED`, `13365=CLOSED`, `13389=CLOSED`, `NOW_EPOCH` = `2026-12-09T12:00:00Z`) exits `0` printing `predispatch_audit_ok path=knowledge-base/legal/audits/2026-12-09-clo-predispatch-12986.md read_utc=2026-12-09T11:14:47Z findings=closed`.
- **[integration]** `bash scripts/lint-legal-registers.sh`, `bash plugins/soleur/test/c4-model-freshness.test.sh`, `bash plugins/soleur/test/c4-count-parity.test.sh`, and `python3 scripts/lint-infra-no-human-steps.py --changed` all exit `0`.

### Integration Verification (for `soleur:qa`)

- **Pre-dispatch gate dry-run against real file:** Run `scripts/cf-lb-predispatch-audit-check.sh` with `PREDISPATCH_AUDIT=knowledge-base/legal/audits/2026-12-09-clo-predispatch-12986.md`, `GITHUB_REF=refs/heads/main`, `NOW_EPOCH=$(date -u -d 2026-12-09T12:00:00Z +%s)`, and stubbed `gh` returning `CLOSED` for `13364`/`13365`/`13389` and matching `runs.json`; expect exit `0` and `predispatch_audit_ok ... findings=closed`.
- **Follow-through probe live dry-run (read-only Better Stack):** `doppler run -p soleur -c prd_terraform -- bash scripts/followthroughs/orphan-sweep-reap-13388.sh` expects exit `5` (`ACTION REQUIRED`, both hosts currently in `mode=report_only` before `#13388` Doppler flip).
- **Sweeper dry-run on branch before ship:** `gh workflow run scheduled-followthrough-sweeper.yml --ref feat-one-shot-13388-13351-web2-serve-prep -f dry_run=true` (read-only).

---

## Risks & Mitigations

### Precedent-Diff against `workspace-tree-erasure-reconciler.ts`

| Invariant | Precedent (`workspace-tree-erasure-reconciler.ts`) | Orphan-sweep reap arm (`workspace-tree-orphan-sweep.ts`) | Delta / Risk |
|---|---|---|---|
| Host identity gate | `ident.source === "web-host-key" && WORKSPACE_TREE_ERASURE_HOST_KEY_RE.test(ident.id)` | Identical check added to `runOrphanSweep` | Closes prior regex omission on orphan sweep |
| Emergency pause (R2-4) | `readRuntimeFlagDetailed(WORKSPACE_TREE_ERASURE_PAUSE_FLAG, ANON_IDENTITY)` + `st.pausedLastKnown` | Reuses exported `readErasurePauseFlag()` + `st.pausedLastKnown` | Zero drift; one Flagsmith flag halts both loops |
| Root proof (CTO D2) | `proveReapRoots()` before any work; hourly `root-unverified` on failure | Reuses `proveReapRoots()`; hourly `root-unverified` on failure | Identical protection against unattached volume |
| Deletion chokepoint (Guard 5) | `reapIfOwnerGone`: owner-gone → abort/drain → owner-gone → lease → `reapWorkspaceTenantArtifacts` | Calls the exact same `reapIfOwnerGone(defaultReapDeps(), service, normId)` | Zero dual-reap drift; Guard 5 row 2b unchanged |
| Stdout field uniqueness | `root=<ok\|unverified\|skipped>` (reconciler has no root-label field) | `root=<workspaces\|worktree>` + `root_proof=<ok\|unverified\|skipped>` | Distinct keys avoid parser collision on one line |

### Operational Risks

- **12-hour / UTC-day audit window expiry (`2026-12-09T23:14:47Z`):** If PR `#13821` merges or `#12986` `mode=serve` dispatches after `2026-12-09T23:14:47Z` UTC (or if an earlier serve attempt spends the path), `cf-lb-predispatch-audit-check.sh` will refuse fail-closed. Mitigation: clearly record the expiry timestamp in the audit file, PR body, and ship handoff; if expired, take a fresh minimised read and commit a `-r1` or new-date audit PR on `main`.
- **PM-class follow-through enrollment (`wg-pm-class-followthrough-for-operator-dogfood`):** `soleur:ship` Phase 7 Step 3.5 must enroll `scripts/followthroughs/orphan-sweep-reap-13388.sh` on a dedicated PM follow-through issue (`Ref #13388`, label `follow-through`, `secrets=BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD`), NOT directly on `#13388`, so `#13388` remains open until the CLO destruction note is appended after post-flip verification.
- **Post-merge production writes stay strictly gated (`hr-menu-option-ack-not-prod-write-auth`):** Neither the Doppler `WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true` flip (`#13388`) nor the `cf-lb-overlay.yml mode=serve` dispatch / AC13 chat turn (`#12986`) runs inside PR `#13821`.

---

## Sharp Edges

- **User-Brand Impact gate:** A plan whose `## User-Brand Impact` section is empty, placeholder-only, or omits the threshold fails `deepen-plan` Phase 4.6.
- **No duplicate `root=` key on `mode=reap` lines:** Keep `root=<workspaces|worktree>` for the root label and `root_proof=<ok|unverified|skipped>` for the root proof status; `orphan-sweep-reap-13388.sh` parses `root=` and `root_proof=` separately.
- **Gate Trap 1 (`cf-lb-predispatch-audit-check.sh` pipe-row scan):** Never put `unclassified`, `arms-length`, or `arm's length` inside any Markdown table row (`|...`) in `2026-12-09-clo-predispatch-12986.md` — even in a summary or legend table.
- **Gate Trap 2 (`lint-legal-registers.sh` assertion `(c)`):** Never write `4(12)`, `33(5)`, `Art. 33`, `Article 33`, or `Article 4(12)` anywhere in `2026-12-09-clo-predispatch-12986.md` — doing so triggers the breach-register index/waiver check and fails CI.
- **Vitest memory serialization:** Run vitest with `--maxWorkers=1` to avoid OOM when sibling worktrees are active (`2026-12-03-eight-review-rounds-and-the-loop-had-no-total-cap.md`).
- **C4 freshness CI gate:** Always run `bash scripts/regenerate-c4-model.sh` after editing `model.c4` and commit `model.likec4.json` in the same commit.
- **KB archival before merge (`wg-kb-artifacts-archived-in-pr`):** `soleur:ship` Phase 6.45 archives this plan and spec directory under `archive/` before `gh pr merge`.

---

## References

- Related issues: `#13388` (Ref), `#13351` (Closes), `#12986` (Ref), `#13418` (Ref), `#13350` (Ref), `#13173` (Closed), `#13364` (Closed), `#13365` (Closed), `#13389` (Closed), `#12933` (Closed)
- Decisions: `knowledge-base/project/specs/feat-one-shot-13388-13351-web2-serve-prep/decision-challenges.md`
- ADR: `knowledge-base/engineering/architecture/decisions/ADR-338-per-host-workspace-tree-erasure-ledger.md`
- Runbooks: `knowledge-base/engineering/operations/runbooks/workspace-tree-erasure-reconciler.md`, `knowledge-base/engineering/operations/runbooks/cf-lb-a-record-gaplessness-verify.md`, `knowledge-base/engineering/operations/runbooks/followthrough-convention.md`
- Counsel review: `knowledge-base/legal/audits/2026-12-counsel-review-13173.md`
