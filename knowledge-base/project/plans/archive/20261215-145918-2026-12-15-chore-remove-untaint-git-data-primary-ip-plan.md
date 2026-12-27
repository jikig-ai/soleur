---
title: "chore(infra): remove temporary pre-plan untaint recovery for hcloud_primary_ip.git_data_v4 after #14198 convergence"
type: refactor
date: 2026-12-15
slug: chore-remove-untaint-git-data-primary-ip
branch: feat-one-shot-14200-remove-untaint-recovery
issue: 14200
closes: 14200
priority: p2-medium
domain: engineering
brand_survival_threshold: aggregate pattern
lane: cross-domain
---

# chore(infra): remove temporary pre-plan untaint recovery for hcloud_primary_ip.git_data_v4 after #14198 convergence

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-15
**Sections enhanced:** 6 (Research Insights, Files to Edit, Implementation Phases, Scope Check, Acceptance Criteria, Dependencies & Risks)
**Research agents used:** Repo & Learnings Researcher (`research`), Deepen-Plan & Sharp-Edges Verifier (`research`)

### Key Improvements

1. **Fixed AC6 self-grep trap (`scripts/guard-vacuity-floor.test.sh:1250`):** Scoped AC6's `git grep` to exclude `scripts/guard-vacuity-floor.test.sh` and paired it with a comment-only assertion (`grep -n 'untaint-git-data-primary-ip' scripts/guard-vacuity-floor.test.sh` matches only the `#`-prefixed retired history comment, zero code lines) so AC4 and AC6 cannot contradict each other.
2. **Fixed Phase 3 verification commands empirically:** Corrected `python3 scripts/lint-workflow-errexit-capture.py --root .` (the script rejects positional file paths via `argparse`) and removed non-existent repo-root `npx tsc --noEmit` / Biome invocations in favor of `bun test plugins/soleur/test/terraform-target-parity.test.ts`.
3. **Eliminated overstated Cut List coverage claim:** Reframed omitting a new negative Guard 7 untaint check honestly as a scope-minimality decision (field-level overlap with `test-infra-privileged-tier-census.sh` / `web-host-escrow-preflight-census.test.ts` is not a ban on new `untaint` steps; `G2b` covers dangling calls to the deleted script).
4. **Pinned exact byte, line, and commit attributions:** Verified exact workflow shrink (`421` B: `478,926` → `478,505` B), exact diff count (`545` lines deleted + `2` lines modified = `547` lines touched), exact permanent `GD7-2` row count (`25` permanent rows + `3` must-PASS controls; `12` untaint rows + `10` untaint scaffolding lines + `59` helper lines + `1` call line = `82` lines deleted), PR `#10966` / issue `#10112` retirement precedent attribution, and fixed 3 Markdown `MD038` double-backtick spans.

### New Considerations Discovered

- Merging deletions under `apps/web-platform/infra/` also triggers `.github/workflows/web-platform-release.yml` (path filter `apps/web-platform/**` at `:15` has no `!apps/web-platform/infra/**` exclusion) in addition to `Apply web-platform infra`.
- Pinned counts (`TEST_FLOOR = 595`, `PROMOTED_FILES` `185 -> 184`, workflow size `478,926 -> 478,505` B) are measured as of 2026-12-15 on current `HEAD` and should be re-verified if `main` advances before merge.

## Overview

Remove all six temporary pre-plan `terraform untaint` recovery artifacts introduced by #14198 (PR #14199, merge commit `261d4781554071a0199c76e191b9f1ee02aa51e8`) now that `Apply web-platform infra` run `49439442935` converged green on `main` (2026-12-15T01:36:48Z), untainting `hcloud_primary_ip.git_data_v4` (`id=170018211`, `5.222.97.125`) and publishing `git_data_primary_ipv4 = "5.222.97.125"`. This executes the mandatory post-convergence cleanup required by CTO Ruling T1 on #14198: eliminating unattended Tier-B `terraform untaint` state-mutation surface and pre-plan `terraform state pull` latency from `.github/workflows/apply-web-platform-infra.yml::apply`, while preserving all permanent #14198 HCL and Guard 7 invariants (`assignee_type` absence and exact `{assignee_id, assignee_type}` `lifecycle.ignore_changes` set) and keeping all test registries and infra shard manifests coherent.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform; note: this chore touches `apps/web-platform/infra/` scripts/manifests only, no Next.js/React code)

## Problem Statement / Motivation

To recover `hcloud_primary_ip.git_data_v4` from `"status": "tainted"` left by run `49387383838` without tripping `lifecycle.prevent_destroy = true`, PR #14199 added a guarded pre-plan step `Untaint git-data primary IP if tainted (#14198)` invoking `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh` inside `.github/workflows/apply-web-platform-infra.yml::apply`, accompanied by a 292-line unit suite, a temporary Guard 7 step-order pin in `plugins/soleur/test/terraform-target-parity.test.ts`, registry promotions in `scripts/guard-vacuity-floor.test.sh` and `apps/web-platform/infra/suite-{durations,shard-legs}.tsv`, and a temporary runbook subsection in `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md`.

Now that run `49439442935` converged green on `main`, retaining those six temporary artifacts permanently:

1. Keeps an unnecessary Tier-B `terraform untaint` state-mutation surface on every unattended per-merge `apply` run.
2. Consumes part of the `apply` job's 39 s timeout-ladder slack (`terraform state pull` + `jq` on every merge) for a one-time recovery that can never legitimately fire again under the fixed HCL.
3. Carries 545 lines of obsolete recovery script, test suite, temporary Guard 7 pins, manifest entries, and runbook prose.

## Research Insights

### Premise Validation (Phase 0.6)

- **Issue #14200:** Verified `OPEN` (`chore(infra): remove temporary pre-plan untaint recovery for hcloud_primary_ip.git_data_v4 after #14198 convergence`, labels `chore`, `domain/engineering`, `priority/p2-medium`, milestone `Post-MVP / Later`).
- **Predecessor #14198 / PR #14199:** Verified `#14198` is `CLOSED` by merged PR `#14199` (`mergedAt: 2026-12-15T01:34:34Z`, merge commit `261d4781554071a0199c76e191b9f1ee02aa51e8`, confirmed ancestor of `HEAD`).
- **Convergence trigger:** Verified live via `gh run view 49439442935`: `Apply web-platform infra` on `261d4781554071a0199c76e191b9f1ee02aa51e8` completed with `status: completed`, `conclusion: success` at `2026-12-15T01:36:48Z`. Issue #14200 comment confirms `outcome=ok` and `git_data_primary_ipv4 = "5.222.97.125"`.
- **Collision pre-check:** `bash "${CLAUDE_PLUGIN_ROOT}/scripts/collision-precheck.sh" 14200` reported only PR `#14212` (`WIP: feat-one-shot-14200-remove-untaint-recovery`, draft PR on this exact branch, `foreign=none`). No duplicate PRs or foreign runs exist.
- **Target artifacts on `HEAD`:** All 6 items cited in #14200 exist at their exact paths on `HEAD`, and repo-wide `git grep` over active files confirmed zero hidden references outside the 6 items.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**

1. No `terraform untaint` step or recovery helper script remains in `.github/workflows/apply-web-platform-infra.yml::apply` or under `apps/web-platform/infra/scripts/`.
2. Permanent Guard 7 invariants (`hcloud_primary_ip.git_data_v4` omits `assignee_type =` and `assignee_id =`, keeps exact 2-member `lifecycle.ignore_changes = [assignee_id, assignee_type]`, keeps `prevent_destroy = true`, stays per-merge targeted without pulling `hcloud_server.git_data`) remain strictly enforced and mutation-tested.
3. Repository test registries, vacuity-floor pins, and infra shard manifests remain completely coherent (`guard-vacuity-floor.test.sh`, `lint-orphan-test-suites.sh`, `test-infra-suite-registration.sh`, `suite-durations.tsv`, `suite-shard-legs.tsv`).
4. Runbook `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md` accurately documents steady-state `apply` with no stale temporary-untaint subsection.

**Cut List:**

- **Negative Guard 7 "forbid untaint step in apply" assertion → Cut (scope minimality):** No existing guard bans introducing a new `terraform untaint` step inside `jobs.apply` (`tests/scripts/test-infra-privileged-tier-census.sh` `G2b` at `:1488-1552` catches dangling calls to the deleted script; `SH_WRITE_VERBS` at `:1349` and `web-host-escrow-preflight-census.test.ts:120` classify Tier-B and escrow ordering rather than prohibiting `untaint` in an already-Tier-B job). Omitting a new negative guard is an explicit scope-minimality choice: neither #14200 nor CTO Ruling T1 requested one, and any future `untaint` addition still passes through PR review and the Tier-B census.
- **Touching `apps/web-platform/infra/git-data-primary-ip.tf` or `knowledge-base/project/learnings/2026-12-14-hcloud-primary-ip-deprecated-assignee-type-taints-prevent-destroy-resource.md` → Cut:** `git-data-primary-ip.tf` holds the permanent #14198 HCL fix (and its `:16` comment explains why `assignee_type` is omitted); the learning file and archived #14198 plans/specs are historical records that must remain untouched.

### Local Codebase & Institutional Learnings Findings

- **Exact cleanup scope in `plugins/soleur/test/terraform-target-parity.test.ts` (82 lines deleted):**
  - Remove `isPlainRecord` (`:15188-15190`, zero other callers in the file), `UNTAINT_STEP_CACHE` (`:15191`), `untaintStepViolations` (`:15192-15246`), its call `v.push(...untaintStepViolations(applyJob));` (`:15296`), the 10 `GD7-2` untaint-only scaffolding lines (`:15330-15339`: `applyJobRaw`, `initStepRaw`, `untaintStepRaw`, `planStepRaw`, three `expect(...).toBeGreaterThan(0)` checks, `movedBeforeInitWf`, `movedAfterPlanWf`, `untaintPatch`), and the 12 temporary untaint `GD7-2` mutation rows (`:15362-15373`).
  - **Preserve:** `parseYaml` import (`:62`, used by ~30 other tests), `TEST_FLOOR = 595` (`:197`, unchanged because all `GD7-2` rows live inside one `test(...)` block; `grep -cE '^\s*test\('` remains `595`), `stripHclAllComments`, `gitDataIpBody`, `assignee_type` absence check, exact 2-member `{assignee_id, assignee_type}` `ignore_changes` check, and all 25 permanent `GD7-2` rows (`:15341-15361` and `:15374-15377`) plus 3 must-PASS controls (`:15384-15386`).
- **Workflow step removal & adjacent gate interactions (`.github/workflows/apply-web-platform-infra.yml`):**
  - Delete lines `:394-400` (2-line `# (#14198)` comment + 4-line `Untaint git-data primary IP if tainted (#14198)` step + trailing blank line — exact `421` bytes, `7` lines).
  - Current workflow size is `478,926` B (`6,786` lines); deletion reduces it to **`478,505` B** (`6,779` lines), remaining strictly below the `485,000` B re-arm gate (`workflow-file-size.test.ts:58`) and well above `LIVE_SENTINEL_MIN_BYTES = 200_000` (`:51`).
  - Verified zero unintended interactions with Guard 1 (`bridgelessRangeForJob`), ARM timeout ladder, `web-host-escrow-preflight-census.test.ts`, `test-infra-privileged-tier-census.sh` (`G2b` requires removing the step and deleting the script together), `test-preapply-entrypoint-gate.sh`, `test-destroy-guard-counter-web-platform.sh`, and `.github/scripts/test/test-tf-init-retry.sh`.
- **Vacuity-floor retirement convention (`scripts/guard-vacuity-floor.test.sh`):**
  - Remove `|apps/web-platform/infra/scripts/untaint-git-data-primary-ip\.test\.sh` from `PROMOTED_FILES` (`:1260`, shrinking `185 -> 184` entries), preserving the single-site pin (`:1261` and ARM 11 `:1999-2065`, exact count `1`).
  - Follow the PR `#10966` / issue `#10112` `inngest-luks-cutover.test.sh` retirement precedent (`:575-576`, commit `205e86108298d42929bea1b15ce0e3c9b09e5f95`, confirmed ancestor of `HEAD`): retain the grounds history paragraph (`:1250-1254`) in place and annotate `:1250` inline with `(RETIRED with the untaint recovery step, #14200: the file is deleted and its PROMOTED_FILES entry with it; the history below stays)`.
  - Do NOT lower `MIN_FIRING_SUITES=80` (`:1590`), `MAX_DEFERRED=47` (`:1664`), or `MIN_CONSERVING=34` (`:1871`): `PROMOTED_FILES` retains 184 entries (plus `COVERED_DIRS`, ~355+ total firing suites vs floor 80), `n_deferred` is unchanged, and `n_conserving` stays ~107 vs floor 34.
- **Load-bearing commit-before-regenerate ordering for infra shard manifests:**
  - `apps/web-platform/infra/run-registered-suites.sh:360-361` enumerates infra suites via `git ls-tree -r --name-only HEAD -- apps/web-platform/infra | grep -E '\.test\.sh$'` (**committed `HEAD`**, not the working tree or index). `.github/scripts/test/test-infra-suite-registration.sh:377-378` does the same.
  - Therefore, the deletion of `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh` MUST be committed to `HEAD` BEFORE running `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write`.
  - Once `HEAD` no longer contains the deleted test file, `--group infra --incremental --write` drops row `:180` from `apps/web-platform/infra/suite-durations.tsv` and row `:182` from `apps/web-platform/infra/suite-shard-legs.tsv` with zero drift (`src=floor` row is excluded from measured drift checks), keeping all retained rows and header timestamps byte-identical (`-1` line per TSV).
  - Verified CLI invocation: `python3 scripts/regenerate-shard-manifest.py --help` confirms `--group infra`, `--incremental`, and `--write` flags exist with exact documented semantics.
- **Runbook heading bijection & markdownlint (`knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md`):**
  - `workflow-file-size.test.ts:212-224` bijects only level-2 `^## (.+)$` headings against `# Rationale: ... §(.+)` pointers. Removing lines `:1436-1439` (level-3 ``### Temporary pre-plan untaint for `hcloud_primary_ip.git_data_v4` (#14198, CTO ruling T1)`` subsection) leaves `### keyward B-2: ...` (`:1432-1434`), one blank line, and `## registry-host scoped -replace` (`:1440`), passing both bijection and markdownlint (`MD001`, `MD022`).
- **Applicable institutional learnings:**
  - `2026-12-14-hcloud-primary-ip-deprecated-assignee-type-taints-prevent-destroy-resource.md` (Session Error #5: `run-registered-suites.sh` reads `git ls-tree HEAD`, so commit deletions before regenerating shard manifests).
  - `2026-12-02-a-cleanup-pr-deletes-the-only-check-for-states-nobody-listed.md` (audit every deleted guard row so permanent invariants survive; commit deletions before running registration parity).
  - `2026-12-13-dead-code-cleanup-disarms-gates-that-read-the-deleted-selector.md` (remove dead helper locals `isPlainRecord` and `GD7-2` lines `:15330-15339` cleanly).
  - `2026-10-03-a-manifest-priced-from-staged-runs-misses-a-suite-that-landed-after-them.md` (never hand-edit shard TSVs; always use `scripts/regenerate-shard-manifest.py`).

## Proposed Solution

Execute the 6-item retirement cleanly in two ordered commits on branch `feat-one-shot-14200-remove-untaint-recovery`:

1. **Remove script, test, workflow step, temporary Guard 7 pin, vacuity-floor promotion entry, and runbook subsection:**
   - `git rm apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`
   - Delete lines `394-400` in `.github/workflows/apply-web-platform-infra.yml` so `Terraform init` flows directly into `Terraform plan (allow-list, non-SSH resources only)`.
   - Remove `isPlainRecord`, `UNTAINT_STEP_CACHE`, `untaintStepViolations`, its call in `gitDataPrimaryIpViolations`, the 10 `GD7-2` untaint-only helper lines (`:15330-15339`), and the 12 temporary untaint `GD7-2` rows (`:15362-15373`) in `plugins/soleur/test/terraform-target-parity.test.ts` — keeping all permanent Guard 7 HCL checks (`assignee_type` absence, exact `{assignee_id, assignee_type}` `ignore_changes` set, `stripHclAllComments`, `gitDataIpBody`, `public_net`, summary output) and `TEST_FLOOR = 595`.
   - Remove `|apps/web-platform/infra/scripts/untaint-git-data-primary-ip\.test\.sh` from `PROMOTED_FILES` (`:1260`) in `scripts/guard-vacuity-floor.test.sh` and annotate the grounds comment (`:1250`) as retired per PR `#10966` / `#10112` precedent.
   - Delete subsection ``### Temporary pre-plan untaint for `hcloud_primary_ip.git_data_v4` (#14198, CTO ruling T1)`` (`:1436-1439`) from `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md`.
   - Commit these removals so `HEAD` no longer contains `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`.
2. **Regenerate infra shard manifests from the committed `HEAD`:**
   - Run `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write`.
   - Verify `git diff apps/web-platform/infra/suite-durations.tsv apps/web-platform/infra/suite-shard-legs.tsv` removes only the single `untaint-git-data-primary-ip.test.sh` row in each TSV.
   - Commit the regenerated manifests.
3. **Run full affected local verification suite** (Guard 7 parity, workflow file size, escrow census, privileged tier census, preapply gate, destroy-guard counter, suite registration, orphan test lint, vacuity floor, workflow/runbook lints, residual grep check).

## Files to Edit

- `.github/workflows/apply-web-platform-infra.yml` — remove lines `394-400` (`# (#14198)` comment + `Untaint git-data primary IP if tainted (#14198)` step + blank line; `7` lines / `421` B removed).
- `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh` — **delete** (`158` lines).
- `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh` — **delete** (`292` lines).
- `plugins/soleur/test/terraform-target-parity.test.ts` — remove `isPlainRecord` (`:15188-15190`), `UNTAINT_STEP_CACHE` (`:15191`), `untaintStepViolations` (`:15192-15246`), its call in `gitDataPrimaryIpViolations` (`:15296`), `GD7-2` untaint scaffolding (`:15330-15339`), and 12 temporary untaint mutation rows (`:15362-15373`); `82` lines deleted; retain all permanent Guard 7 checks and `TEST_FLOOR = 595`.
- `scripts/guard-vacuity-floor.test.sh` — remove `|apps/web-platform/infra/scripts/untaint-git-data-primary-ip\.test\.sh` from `PROMOTED_FILES` (`:1260`) and add inline `(RETIRED ...)` annotation to the grounds history comment (`:1250`); `2` lines modified.
- `apps/web-platform/infra/suite-durations.tsv` — regenerate via `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write` (drops line `180`, `1` line deleted).
- `apps/web-platform/infra/suite-shard-legs.tsv` — regenerate via `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write` (drops line `182`, `1` line deleted).
- `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md` — remove ``### Temporary pre-plan untaint for `hcloud_primary_ip.git_data_v4` (#14198, CTO ruling T1)`` subsection (`:1436-1439`, `4` lines deleted).

## Files to Create

None.

## Open Code-Review Overlap

1 open `code-review` issue references a file in `## Files to Edit`:

- **#13854** (*Pin every graded apply line and workflow-level keys for host-creating jobs in other workflows (#13826 verification P3s)* — touches `plugins/soleur/test/terraform-target-parity.test.ts`): **Acknowledge** — unrelated verification scope for host-creating jobs in other workflows (#13826); `#14200` is strictly scoped to removing the temporary `#14198` untaint recovery artifacts and leaves host-creating job guards untouched.

## Implementation Phases

### Phase 1: Remove Temporary Recovery Artifacts & Update Guard 7 / Registry / Runbook

1. Delete `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh` and `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh` via `git rm`.
2. Edit `.github/workflows/apply-web-platform-infra.yml` to remove lines `394-400` (`Untaint git-data primary IP if tainted (#14198)` and its 2-line comment) without modifying `Terraform init` or `Terraform plan (allow-list, non-SSH resources only)`.
3. Edit `plugins/soleur/test/terraform-target-parity.test.ts` to remove `isPlainRecord`, `UNTAINT_STEP_CACHE`, `untaintStepViolations`, the `v.push(...untaintStepViolations(applyJob));` call, the 10 untaint-only helper lines inside `GD7-2` (`:15330-15339`), and the 12 temporary untaint `GD7-2` rows (`:15362-15373`). Confirm permanent Guard 7 checks (`assignee_type` absence, exact `{assignee_id, assignee_type}` `ignore_changes` set, `prevent_destroy`, `public_net`, summary output), all 25 permanent `GD7-2` rows + 3 must-PASS controls, and `TEST_FLOOR = 595` remain intact.
4. Edit `scripts/guard-vacuity-floor.test.sh` to remove `|apps/web-platform/infra/scripts/untaint-git-data-primary-ip\.test\.sh` from `PROMOTED_FILES` (`:1260`) and annotate `:1250` inline as retired per PR `#10966` / `#10112` precedent (`:575-576`). Verify `PROMOTED_FILES` single-site pin count remains `1`.
5. Edit `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md` to remove lines `1436-1439` (``### Temporary pre-plan untaint for `hcloud_primary_ip.git_data_v4` (#14198, CTO ruling T1)``).
6. Commit Phase 1 removals on branch `feat-one-shot-14200-remove-untaint-recovery` so `HEAD` no longer contains `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`.

### Phase 2: Regenerate Infra Shard Manifests

1. Run `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write` from the worktree root.
2. Inspect `git diff apps/web-platform/infra/suite-durations.tsv apps/web-platform/infra/suite-shard-legs.tsv` and confirm each file drops exactly one row (`apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`) with zero other line or header changes.
3. Commit the regenerated `suite-durations.tsv` and `suite-shard-legs.tsv`.

### Phase 3: Affected Verification & Lint Gates

1. Run Bun TypeScript parity, workflow-size, census, and discoverability tests:
   - `bun test plugins/soleur/test/terraform-target-parity.test.ts`
   - `bun test plugins/soleur/test/workflow-file-size.test.ts`
   - `bun test plugins/soleur/test/web-host-escrow-preflight-census.test.ts`
   - `bun test plugins/soleur/test/preflight-discoverability-test.test.ts`
2. Run infra / workflow / registry shell guards:
   - `bash tests/scripts/test-infra-privileged-tier-census.sh`
   - `bash tests/scripts/test-destroy-guard-counter-web-platform.sh`
   - `bash tests/scripts/test-preapply-entrypoint-gate.sh`
   - `bash tests/scripts/test-git-data-host-replace-gate.sh`
   - `bash tests/scripts/test-jump-holder-gate.sh`
   - `bash .github/scripts/test/test-infra-suite-registration.sh`
   - `bash .github/scripts/test/test-tf-init-retry.sh`
   - `bash scripts/guard-vacuity-floor.test.sh`
   - `bash scripts/lint-orphan-test-suites.sh`
   - `bash scripts/workflow-consumer-suites.sh --census-check`
3. Run static linters & residual sweep (every CLI verified against its script's `argparse` / `sys.argv`):
   - `python3 scripts/lint-workflow-errexit-capture.py --root .`
   - `python3 scripts/lint-workflow-run-body-syntax.py .github/workflows/apply-web-platform-infra.yml`
   - `python3 scripts/lint-workflow-step-env-refs.py .github/workflows/apply-web-platform-infra.yml`
   - `python3 scripts/lint-infra-no-human-steps.py knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md`
   - Verify residual grep (AC6): zero active matches outside archives, learnings, this branch's planning artifacts, and the `#`-prefixed retired comment in `scripts/guard-vacuity-floor.test.sh`.
4. Post-merge verification on `main`: verify `Apply web-platform infra` completes green without any untaint step and prints `**git-data primary IPv4:** 5.222.97.125` in its step summary (note: `Web Platform Release` also triggers on `apps/web-platform/**` pushes — verify it stays unaffected/green as well).

## User-Brand Impact

- **If this lands broken, the user experiences:** `Apply web-platform infra` fails on `main` (e.g., broken YAML syntax or accidental edit to `Terraform init` / `Terraform plan`), halting automated web-platform infrastructure deliveries (monitoring alerts, Cloudflare rulesets, Doppler syncs); or an accidental deletion of permanent Guard 7 checks allows deprecated `assignee_type = "server"` or incomplete `ignore_changes` to regress into future `git-data-primary-ip.tf` edits.
- **If this leaks, the user's workflow/infrastructure metadata is exposed via:** No new credential, secret, or data path is introduced (net reduction in Tier-B state-mutation surface by deleting `untaint-git-data-primary-ip.sh` and its workflow step); residual exposure remains governed by existing Tier-B masking in `.github/workflows/apply-web-platform-infra.yml`.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** Consistent with CTO Ruling T3 on #14198 (2026-12-14): this PR edits `.github/workflows/apply-web-platform-infra.yml` and deletes files under `apps/web-platform/infra/` (both matching `SENSITIVE_PATH_RE`), affecting platform-wide infra apply convergence without introducing any user-PII, customer-credential, or live-serving-host single-user breach path.

## Observability

```yaml
liveness_signal:
  what: "Apply web-platform infra push-run status on main and Post-apply summary git-data primary IPv4 line (running Terraform init directly into Terraform plan with no untaint step)"
  cadence: "per-merge to main touching apps/web-platform/infra/** or .github/workflows/apply-web-platform-infra.yml"
  alert_target: "ops email + GitHub Actions workflow failure channel (notify-apply-failure job)"
  configured_in: ".github/workflows/apply-web-platform-infra.yml (jobs.apply Post-apply summary & jobs.notify-apply-failure)"

error_reporting:
  destination: "GitHub Actions job annotations (::error::) and notify-apply-failure email/alert job"
  fail_loud: "Any broken workflow YAML, missing script, or Terraform plan/apply failure fails jobs.apply non-zero and triggers jobs.notify-apply-failure"

failure_modes:
  - mode: "apply-web-platform-infra.yml fails YAML validation or step execution after untaint step removal"
    detection: "layer 6: GitHub Actions run conclusion != success on Apply web-platform infra (caught pre-merge by lint-workflow-* and terraform-target-parity.test.ts)"
    alert_route: "notify-apply-failure job in .github/workflows/apply-web-platform-infra.yml"
  - mode: "Permanent Guard 7 HCL check accidentally dropped during cleanup"
    detection: "layer 6: CI bun test plugins/soleur/test/terraform-target-parity.test.ts GD7-1/GD7-2 mutation rows fail on PR"
    alert_route: "GitHub PR required check (test / terraform-target-parity)"
  - mode: "Stale registry or shard manifest row left after deleting untaint-git-data-primary-ip.test.sh"
    detection: "layer 6: CI guard-vacuity-floor.test.sh per-file PROMOTED_FILES pin, test-infra-suite-registration.sh, and lint-orphan-test-suites.sh fail non-zero on PR"
    alert_route: "GitHub PR required check (guards / infra-validation)"

logs:
  where: "GitHub Actions workflow run log and $GITHUB_STEP_SUMMARY for Apply web-platform infra"
  retention: "GitHub Actions default 90 days"

discoverability_test:
  command: "curl -fsS --max-time 10 -H 'Accept: application/vnd.github+json' 'https://api.github.com/repos/jikig-ai/soleur/actions/workflows/apply-web-platform-infra.yml/runs?per_page=1'"
  expected_output: "workflow_runs"
```

## Guard Contract

### Guard 1 — Git-Data Primary IPv4 Permanent HCL & Target Parity (`plugins/soleur/test/terraform-target-parity.test.ts` Guard 7)

**Property.** After removing the temporary `#14198` untaint-step pin, `hcloud_primary_ip.git_data_v4` remains declared without `assignee_id` or `assignee_type`, carries `prevent_destroy = true` and a single `lifecycle.ignore_changes` list assignment equal to the exact 2-member set `{assignee_id, assignee_type}`, reaches zero `hcloud_server.*` resources in its reference closure, and is targeted by per-merge `apply` without targeting `hcloud_server.git_data`.

**Assembly.** Structural chokepoint is `gitDataPrimaryIpViolations(tree)` in `plugins/soleur/test/terraform-target-parity.test.ts`, which inspects the comment-stripped HCL block (`stripHclAllComments` -> `hclBlankText`) of `resource "hcloud_primary_ip" "git_data_v4"` in `apps/web-platform/infra/git-data-primary-ip.tf`, `public_net` of `hcloud_server.git_data` in `apps/web-platform/infra/git-data.tf`, per-merge `-target=` flags and `Post-apply summary` in `.github/workflows/apply-web-platform-infra.yml`, `OPERATOR_APPLIED_EXCLUSIONS`, and `refClosure([GIT_DATA_IP])` across all `apps/web-platform/infra/*.tf`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Re-introduce `assignee_type = "server"` (plain or preceded by block comment `/* note */`) inside `resource "hcloud_primary_ip" "git_data_v4"` | RED |
| 2 | Dispatch / vacuity check: rename `resource "hcloud_primary_ip" "git_data_v4"` to `"git_data_v6"` or drop `-target=hcloud_primary_ip.git_data_v4` (guard must report a violation, never "0 checked" PASS) | RED |
| 3 | Second-member check: append a second `ignore_changes = all` line after the compliant `ignore_changes = [assignee_id, assignee_type]` line, or add a third attribute `[assignee_id, assignee_type, location]` / duplicate `[assignee_id, assignee_id]` | RED |
| 4 | Must-PASS non-canonical controls: reordered `[assignee_type, assignee_id]`, multi-line trailing-comma `ignore_changes`, and inline/header comments before `lifecycle {` | PASS |

### Guard 2 — Promoted Floor-Bearing Suite Membership & Single-Site Pin (`scripts/guard-vacuity-floor.test.sh`)

**Property.** Every suite named in `PROMOTED_FILES` exists as a tracked floor-bearing suite that scores `FIRES` under neutered assertion machinery, `PROMOTED_FILES` is declared at exactly one assignment-shaped site, and retiring `untaint-git-data-primary-ip.test.sh` removes its regex member while leaving all aggregate ratchets (`MIN_FIRING_SUITES=80`, `MAX_DEFERRED=47`, `MIN_CONSERVING=34`) unweakened.

**Assembly.** Structural chokepoint is the single `PROMOTED_FILES='...'` regex declaration (`scripts/guard-vacuity-floor.test.sh:1260`) enforced by the inline single-site count pin (`:1261`), the per-file membership loop (`:1575-1588`) over `git ls-files '*.test.sh'`, and ARM 3 / ARM 4 / ARM 5 / ARM 5b / ARM 5c / ARM 10 / ARM 11 in `scripts/guard-vacuity-floor.test.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh` while leaving its entry inside `PROMOTED_FILES` | RED |
| 2 | Dispatch / vacuity check: remove `untaint-git-data-primary-ip.test.sh` from `PROMOTED_FILES` while keeping the file on disk in deferred dir `apps/web-platform/infra/` (ARM 5c `MAX_DEFERRED` grows `47 -> 48`) | RED |
| 3 | Second-member check: add a second `PROMOTED_FILES=` or `PROMOTED_FILES+=` assignment site anywhere in `scripts/guard-vacuity-floor.test.sh` (single-site pin `:1261` and ARM 11 must fire) | RED |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #14200] 1. `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh`" | Phase 1.1 / `Files to Edit` (delete) | mapped |
| 2 | "[issue #14200] 2. `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`" | Phase 1.1 / `Files to Edit` (delete) | mapped |
| 3 | "[issue #14200] 3. Step `Untaint git-data primary IP if tainted (#14198)` in `.github/workflows/apply-web-platform-infra.yml`" | Phase 1.2 / `Files to Edit` (`.github/workflows/apply-web-platform-infra.yml`) | mapped |
| 4 | "[issue #14200] 4. Temporary untaint-step ordering pin and its GD7-2 mutation rows (`untaint step deleted`, `untaint step moved after Terraform plan`) in `plugins/soleur/test/terraform-target-parity.test.ts` (keep the `assignee_type` absence check and `{assignee_id, assignee_type}` `ignore_changes` set check!)" | Phase 1.3 / `Files to Edit` (`plugins/soleur/test/terraform-target-parity.test.ts`) | mapped |
| 5 | "[issue #14200] 5. `PROMOTED_FILES` entry in `scripts/guard-vacuity-floor.test.sh` and regenerated shard manifest entries (`apps/web-platform/infra/suite-durations.tsv`, `apps/web-platform/infra/suite-shard-legs.tsv` via `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write`)" | Phase 1.4 & Phase 2.1–2.3 / `Files to Edit` | mapped |
| 6 | "[issue #14200] 6. Temporary `### Temporary pre-plan untaint for hcloud_primary_ip.git_data_v4 (#14198, CTO ruling T1)` subsection in `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md`" | Phase 1.5 / `Files to Edit` (`apply-web-platform-infra-job-rationale.md`) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Delete `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh` | Ask 1 ("1. `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh`") | asked |
| Delete `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh` | Ask 2 ("2. `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh`") | asked |
| Edit `.github/workflows/apply-web-platform-infra.yml` (remove step + 2-line comment) | Ask 3 ("3. Step `Untaint git-data primary IP if tainted (#14198)` in `.github/workflows/apply-web-platform-infra.yml`") | asked |
| Edit `plugins/soleur/test/terraform-target-parity.test.ts` (remove `untaintStepViolations`, `UNTAINT_STEP_CACHE`, `isPlainRecord`, `GD7-2` untaint helpers & 12 untaint rows) | Ask 4 ("4. Temporary untaint-step ordering pin and its GD7-2 mutation rows ... in `plugins/soleur/test/terraform-target-parity.test.ts` (keep the `assignee_type` absence check and `{assignee_id, assignee_type}` `ignore_changes` set check!)") | asked |
| Edit `scripts/guard-vacuity-floor.test.sh` (remove `PROMOTED_FILES` entry + PR `#10966`/`#10112` retirement note) | Ask 5 ("5. `PROMOTED_FILES` entry in `scripts/guard-vacuity-floor.test.sh`") | asked |
| Regenerate `apps/web-platform/infra/suite-durations.tsv` and `apps/web-platform/infra/suite-shard-legs.tsv` | Ask 5 ("regenerated shard manifest entries (`apps/web-platform/infra/suite-durations.tsv`, `apps/web-platform/infra/suite-shard-legs.tsv` via `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write`)") | asked |
| Edit `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md` | Ask 6 ("6. Temporary `### Temporary pre-plan untaint for hcloud_primary_ip.git_data_v4 (#14198, CTO ruling T1)` subsection in `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md`") | asked |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform`, `.github`, `plugins/soleur`, `scripts`, `knowledge-base`
- Planned files: 8 (2 deleted, 6 edited) | Estimated changed lines: 547 (545 deleted, 2 modified)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — advisory threshold triggered by 5 subsystem roots, but MUST stay a single PR because items 1–5 are mechanically coupled by required CI gates (deleting the script without removing the workflow step fails `G2b` in `test-infra-privileged-tier-census.sh`; removing the workflow step without removing Guard 7's `untaintStepViolations` fails `GD7-1`/`GD7-2`; deleting the `.test.sh` without updating `PROMOTED_FILES` and regenerating the shard TSVs fails `guard-vacuity-floor.test.sh` and `test-infra-suite-registration.sh`), and item 6 is a 4-line deletion directly coupled to item 3.

## Acceptance Criteria

### Functional Requirements

- [ ] **AC1 (Temporary helper & test deleted):** Neither `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh` nor `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh` exists in the working tree or git index.
- [ ] **AC2 (Workflow step removed cleanly):** `.github/workflows/apply-web-platform-infra.yml` contains zero occurrences of `Untaint git-data primary IP` or `untaint-git-data-primary-ip`; inside `jobs.apply`, `Terraform init` flows directly into `Terraform plan (allow-list, non-SSH resources only)` with zero changes to either step's commands or `-target=` allow-list.
- [ ] **AC3 (Guard 7 trimmed without weakening permanent invariants):** `plugins/soleur/test/terraform-target-parity.test.ts` contains zero occurrences of `untaintStepViolations`, `UNTAINT_STEP_CACHE`, `isPlainRecord`, or `Untaint git-data primary IP`; permanent Guard 7 checks (`assignee_type` absence, exact 2-member `{assignee_id, assignee_type}` `ignore_changes` set, `stripHclAllComments`, `gitDataIpBody`, `prevent_destroy`, `public_net`, summary output), all 25 permanent `GD7-2` rows + 3 must-PASS controls, and `TEST_FLOOR = 595` remain intact, and `bun test plugins/soleur/test/terraform-target-parity.test.ts` exits 0.
- [ ] **AC4 (Vacuity floor & shard manifests coherent):** `scripts/guard-vacuity-floor.test.sh` no longer lists `untaint-git-data-primary-ip\.test\.sh` in `PROMOTED_FILES` (while preserving the single-site pin, `#`-prefixed retired grounds history comment per PR `#10966`/`#10112`, and unchanged `MIN_FIRING_SUITES=80` / `MAX_DEFERRED=47` / `MIN_CONSERVING=34`); `apps/web-platform/infra/suite-durations.tsv` and `apps/web-platform/infra/suite-shard-legs.tsv` are regenerated via `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write` (after committing the `.test.sh` deletion) with zero occurrences of `untaint-git-data-primary-ip.test.sh`; `bash scripts/guard-vacuity-floor.test.sh`, `bash .github/scripts/test/test-infra-suite-registration.sh`, and `bash scripts/lint-orphan-test-suites.sh` all exit 0.
- [ ] **AC5 (Runbook subsection removed):** `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md` no longer contains the `### Temporary pre-plan untaint` subsection or `untaint-git-data-primary-ip`; `bun test plugins/soleur/test/workflow-file-size.test.ts` and `python3 scripts/lint-infra-no-human-steps.py knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md` exit 0.
- [ ] **AC6 (Zero residual active references):** `git grep -E 'untaint-git-data-primary-ip|Untaint git-data primary IP|untaintStepViolations|UNTAINT_STEP_CACHE' -- ':!knowledge-base/project/plans/' ':!knowledge-base/project/specs/' ':!knowledge-base/project/learnings/' ':!scripts/guard-vacuity-floor.test.sh'` returns 0 matches, AND `grep -n 'untaint-git-data-primary-ip' scripts/guard-vacuity-floor.test.sh | grep -vE '^[0-9]+:#'` returns 0 matches (only the `#`-prefixed retired grounds history comment remains).
- [ ] **AC7 (Permanent HCL untouched):** `apps/web-platform/infra/git-data-primary-ip.tf` has zero diff against `main`.

### Non-Functional Requirements

- [ ] **Workflow byte budget (ADR-231):** `.github/workflows/apply-web-platform-infra.yml` shrinks by `421` B (`478,926` B → `478,505` B as of 2026-12-15) and stays strictly below `485,000` B (`bun test plugins/soleur/test/workflow-file-size.test.ts` passes).
- [ ] **Tier-B & workflow lint gates:** `bash tests/scripts/test-infra-privileged-tier-census.sh`, `bash tests/scripts/test-destroy-guard-counter-web-platform.sh`, `bash tests/scripts/test-preapply-entrypoint-gate.sh`, `bash tests/scripts/test-git-data-host-replace-gate.sh`, `bash tests/scripts/test-jump-holder-gate.sh`, `bash .github/scripts/test/test-tf-init-retry.sh`, `bash scripts/workflow-consumer-suites.sh --census-check`, `bun test plugins/soleur/test/web-host-escrow-preflight-census.test.ts`, `bun test plugins/soleur/test/preflight-discoverability-test.test.ts`, `python3 scripts/lint-workflow-errexit-capture.py --root .`, `python3 scripts/lint-workflow-run-body-syntax.py .github/workflows/apply-web-platform-infra.yml`, and `python3 scripts/lint-workflow-step-env-refs.py .github/workflows/apply-web-platform-infra.yml` all exit 0.

### Quality Gates

- [ ] All affected local test suites listed in Phase 3 pass with 0 failures.
- [ ] CI required checks on the PR head pass before merge.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** This cleanup executes CTO Ruling T1 from #14198 (2026-12-14, persisted in `knowledge-base/project/specs/archive/20261214-232102-feat-one-shot-14198-git-data-primary-ip-assignee-type/decision-challenges.md`), which mandated removing the temporary pre-plan `terraform untaint` step, helper script, unit suite, Guard 7 step pin, registry entries, and runbook subsection immediately after `Apply web-platform infra` converged green on `main` (verified: run `49439442935`). CTO Ruling T2's permanent Guard 7 invariants (`assignee_type` absence and exact `{assignee_id, assignee_type}` `ignore_changes` set) and CTO Ruling T3's `aggregate pattern` threshold are carried forward unchanged. Zero new technical forks exist.

### Other Domains Assessed

- **Product / UX:** NONE — backend CI/Terraform test & workflow cleanup; zero UI-surface files touched (`ui-surface-terms.md`).
- **Operations / Finance / Legal / Marketing / Sales / Support:** Not implicated — no vendor change, no spend change, no regulated/PII data surface, no external copy or support workflow impact.

## Test Scenarios

### Acceptance & Regression Tests

- **[unit] Permanent Guard 7 HCL & target invariants hold after untaint-pin removal (`plugins/soleur/test/terraform-target-parity.test.ts`):** Given `.github/workflows/apply-web-platform-infra.yml` without the untaint step and `plugins/soleur/test/terraform-target-parity.test.ts` with `untaintStepViolations` / `UNTAINT_STEP_CACHE` / `isPlainRecord` and the 12 untaint rows removed, when `bun test plugins/soleur/test/terraform-target-parity.test.ts` runs, then `GD7-1` passes on the live tree, all 25 permanent `GD7-2` mutation rows (including `assignee_type = "server"`, `/* note */ assignee_type = "server"`, single-attribute/extra/duplicate/empty `ignore_changes`, second `ignore_changes = all`, and renamed block) fire RED, all 3 must-PASS controls pass, and `declared >= TEST_FLOOR` (`595`) passes.
- **[unit] Guard vacuity floor passes after promoted suite retirement (`scripts/guard-vacuity-floor.test.sh`):** Given `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh` deleted and removed from `PROMOTED_FILES` (with PR `#10966`/`#10112`-style retired comment retained), when `bash scripts/guard-vacuity-floor.test.sh` runs, then the single-site pin (`:1261`), per-file membership pin (`:1575-1588`), ARM 3 (`n_fires >= 80`), ARM 4/5/5b, ARM 5c (`n_deferred <= 47`), ARM 10 (`n_conserving >= 34`), and ARM 11 all pass.
- **[integration] Infra shard manifest and orphan-suite parity after committed deletion:** Given Phase 1 deletion committed to `HEAD` and `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write` executed and committed, when `bash .github/scripts/test/test-infra-suite-registration.sh` and `bash scripts/lint-orphan-test-suites.sh` run, then both exit 0 with `untaint-git-data-primary-ip.test.sh` absent from `--enumerate`, `suite-durations.tsv`, and `suite-shard-legs.tsv`.
- **[integration] Workflow size, bijection, census, and Tier-B gates:** Given `.github/workflows/apply-web-platform-infra.yml` and `apply-web-platform-infra-job-rationale.md` edited, when `bun test plugins/soleur/test/workflow-file-size.test.ts`, `bun test plugins/soleur/test/web-host-escrow-preflight-census.test.ts`, `bash tests/scripts/test-infra-privileged-tier-census.sh`, `bash tests/scripts/test-destroy-guard-counter-web-platform.sh`, `bash tests/scripts/test-preapply-entrypoint-gate.sh`, `bash tests/scripts/test-git-data-host-replace-gate.sh`, `bash tests/scripts/test-jump-holder-gate.sh`, `bash .github/scripts/test/test-tf-init-retry.sh`, `bash scripts/workflow-consumer-suites.sh --census-check`, and all three `scripts/lint-workflow-*.py` scripts run, then every suite exits 0.

### Edge Cases

- **[integration] Regeneration before commit (ordering trap):** Given `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh` deleted only in the working tree/index (uncommitted), `run-registered-suites.sh --enumerate` still reads `git ls-tree -r --name-only HEAD` and emits the deleted path, leaving `suite-durations.tsv` and `suite-shard-legs.tsv` stale. Phase 1 commit strictly precedes Phase 2 regeneration to prevent this.
- **[unit] Dead helper cleanup in `terraform-target-parity.test.ts`:** Given `untaintStepViolations` deleted, `isPlainRecord` (`:15188-15190`) and `GD7-2` locals (`:15330-15339`) have zero remaining callers; removing them in the same edit prevents dead code from surviving cleanup.

## Dependencies & Risks

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| Running `regenerate-shard-manifest.py` before committing the `.test.sh` deletion leaves stale TSV rows | Medium | Medium (CI `test-infra-suite-registration.sh` fails) | Explicit Phase 1 commit boundary before Phase 2 regeneration; verified by `git diff` + `test-infra-suite-registration.sh`. |
| Accidentally deleting permanent Guard 7 checks (`assignee_type` absence or `{assignee_id, assignee_type}` `ignore_changes`) while trimming `GD7-2` | Low | High (silent regression protection loss) | Exact line boundaries specified (`:15188-15246`, `:15296`, `:15330-15339`, `:15362-15373`); verified by `GD7-1` + all 25 permanent `GD7-2` mutation rows + 3 must-PASS controls. |
| Leaving unused `isPlainRecord` or `GD7-2` locals (`applyJobRaw`, `initStepRaw`, etc.) | Medium | Low (dead test code) | Explicitly listed in Phase 1.3 and AC3. |
| Editing `PROMOTED_FILES` creates a second assignment-shaped line or breaks single-site pin | Low | Medium (`guard-vacuity-floor.test.sh` ARM 11 fails) | Edit line `:1260` in place and keep `#` prefix on retired comment `:1250-1254`; verified by `bash scripts/guard-vacuity-floor.test.sh`. |
| Post-merge push under `apps/web-platform/infra/` also triggers `Web Platform Release` (`.github/workflows/web-platform-release.yml:15`) | High | Low (no-op release workflow run alongside `Apply web-platform infra`) | Expected behavior under `paths: ['apps/web-platform/**']`; verify both runs finish green post-merge. |

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6.
- `apps/web-platform/infra/run-registered-suites.sh --enumerate` reads committed `HEAD` (`git ls-tree -r --name-only HEAD`), NOT the working tree or staged index — commit the `git rm` of `untaint-git-data-primary-ip.test.sh` BEFORE running `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write`.
- Do NOT hand-edit `apps/web-platform/infra/suite-durations.tsv` or `apps/web-platform/infra/suite-shard-legs.tsv` — always regenerate via `scripts/regenerate-shard-manifest.py --group infra --incremental --write`.
- Do NOT lower `MIN_FIRING_SUITES=80` in `scripts/guard-vacuity-floor.test.sh` or `TEST_FLOOR = 595` in `plugins/soleur/test/terraform-target-parity.test.ts`.
- Do NOT pass a positional file path to `scripts/lint-workflow-errexit-capture.py` (use `--root .`).
- Do NOT touch `apps/web-platform/infra/git-data-primary-ip.tf`, `knowledge-base/project/learnings/2026-12-14-hcloud-primary-ip-deprecated-assignee-type-taints-prevent-destroy-resource.md`, or archived `#14198` plans/specs.

## References & Research

- Tracking issue: #14200
- Preceding recovery issue & PR: #14198, #14199 (`261d4781554071a0199c76e191b9f1ee02aa51e8`)
- Convergence run: `Apply web-platform infra` run `49439442935` (`conclusion: success`, 2026-12-15T01:36:48Z)
- Related keyward B-2 issues: #14129, #14171
- Institutional learning: `knowledge-base/project/learnings/2026-12-14-hcloud-primary-ip-deprecated-assignee-type-taints-prevent-destroy-resource.md`
- Retirement precedent (`PROMOTED_FILES`): PR `#10966` / issue `#10112`, commit `205e86108298d42929bea1b15ce0e3c9b09e5f95` (`scripts/guard-vacuity-floor.test.sh:575-576`)
