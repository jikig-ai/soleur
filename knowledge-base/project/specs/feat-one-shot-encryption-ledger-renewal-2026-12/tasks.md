# Tasks: encryption-posture ledger renewal before 2026-12-31

Plan: `knowledge-base/project/plans/2026-12-06-chore-encryption-ledger-renewal-before-2026-12-31-plan.md`
Lane: cross-domain (spec lacks valid lane: — defaulted, TR2 fail-closed).
Tracking: Ref #8620, Ref #6897. Draft PR #13621.

Constraints: no prod apply, no workflow dispatch, no credential change; never read secrets or open
doppler.json. No `docs/legal/*`, `plugins/soleur/docs/pages/legal/*`, `apps/` or `.github/` edit.

## Phase 1: Setup

- [ ] 1.1 Re-run the baseline from the worktree root: `python3 scripts/lint-encryption-posture.py --repo-sweep`
  (expect PASS) and `bash scripts/lint-encryption-posture.test.sh` (expect `PASS=139 FAIL=0`).
- [ ] 1.2 Check whether this PR can merge before 2026-12-17. If not, apply the split rule (plan Phase 0):
  the 2a-2c ledger commit ships alone as its own PR.

## Phase 2: Ledger edit (commit FIRST, passes the current lint)

- [ ] 2.1 `hcloud_volume.git_data_luks` (plan 2a): append the joint-seizure / root-on-host residual to
  `does_not_defend` (no "permanent"; no sibling-rows claim); `disclosed_as` → `docs/legal/privacy-policy.md:Encrypted workspace storage`;
  SUPERSEDED host-birth note in `live_verification`. No `exception` key.
  - [ ] 2.1.1 Check the 2026-10-11 and 2026-10-29 records before writing "volume preserved"; omit it otherwise.
- [ ] 2.2 `git_data.baked_credentials_on_host` (plan 2b): `defends_against` wording (no repeated #7772);
  SUPERSEDED markers in `does_not_defend`, `live_verification`, `exception.justification`; new
  `reevaluate_when` (no duplicate Doppler-token tail); `expires_on` → `2027-03-06`.
- [ ] 2.3 `hcloud_volume.rehearsal` (plan 2c): SUPERSEDED marker after "mirrors the PROD plaintext store BY DESIGN.";
  new `reevaluate_when` (#11433, non-synthetic data, cutover flip run 42042079868, outer limit 2027-03-31);
  `expires_on` → `2027-03-06`.
- [ ] 2.4 Edit cells in place (1-space indent; never `json.dump` the whole file). No `betterstack-query.sh`,
  `SELECT` or Inngest probe marker in new prose.
- [ ] 2.5 Validate JSON; `--repo-sweep` PASS with no warning; `--today 2027-01-01` PASS. Commit.

## Phase 3: Core Implementation (lint arms, test-first)

- [ ] 3.1 Fixture-date migration: TS-6, TS-7, TS-17 and the MB-1 decoy `2099-01-01` → `2026-09-01`;
  TS-7b `--today 2098-12-25` → `2026-08-25`. `grep -c '2099-01-01'` → 0.
- [ ] 3.2 WC-30 `--today` derived from the real ledger's earliest `expires_on`; fall back to `$TODAY` on an
  empty list; date in the case label; comment that warnings are expected there.
- [ ] 3.3 Add `run_mutation_sed <mb> <sed-program> <repo> <ledger>` sharing `run_mutation`'s three checks,
  plus a `cmp -s` check that the mutant differs from `$SUT`. Add `mk_connection_ledger` (schema-valid
  connection rows) and its must-PASS baseline (H2c).
- [ ] 3.3a Before the refactor: add the cert-off cases (Guard 1 row 11), green on the current lint.
- [ ] 3.4 Write Guard 1 cases (matrix 1-5, 7, 8, 10; H1b, H2, H2b, H2c) and Guard 2 cases (matrix 1-4, 6, 7;
  H2); every row asserts `1 failing checks` with a label-bearing needle; boundary dates computed from
  `$TODAY`; every case passes `--today`. Run the suite and see the new cases RED. Run the one-time
  harness edits (Guard 1 H1, Guard 2 H1) once and note them for the PR body.
- [ ] 3.5 Guard 1: `check_disclosed_as_resolves` at the top of `check_at_rest` and `check_connection`;
  canonical + published-mirror resolution (normalise the path before the `docs/legal/` prefix test);
  remove the duplicate unresolved FAILs; MB-14 (canonical) and MB-16 (mirror) markers inside the helper,
  early return outside them; re-scope MB-11 to the content-regex FAIL only (it holds the unresolved
  FAIL today) and confirm MB-11 still regresses TS-17; TS-18 emits exactly one `does not resolve`.
- [ ] 3.6 Guard 2: `EXCEPTION_MAX_DAYS = 90` in `check_exception_block`, FAIL text with "horizon" and the
  latest allowed date; MB-15 inside MB-9's span; docstring notes the UTC runner date.
- [ ] 3.7 Update the module docstring (items d/e) and the schema `exception` description to name the arm.
- [ ] 3.8 `scripts/lib/test-affected-paths.sh`: add the DPD path and both published-mirror paths; refresh the comment.
- [ ] 3.9 `knowledge-base/legal/article-30-register.md` PA-36 (g): one `**[2026-12-06 AMENDMENT (#8620): …]**`
  marker, located by content anchor, matching the register's marker spelling.

## Phase 4: Testing and verification

- [ ] 4.1 `bash scripts/lint-encryption-posture.test.sh`: `FAIL=0`, TOTAL > 139, MB-1/4/11/14/15/16 green.
- [ ] 4.2 Sweeps (`TZ=UTC`): real date PASS no warning; `--today 2026-12-20` no rehearsal/baked warning;
  `--today 2027-01-01` PASS; `--today 2027-01-20` PASS with exactly the two zot warnings.
- [ ] 4.3 Sibling suites: `bash scripts/lib/inngest-probe-row.test.sh`, `bash scripts/lint-betterstack-emitter-read.test.sh`.
- [ ] 4.4 Legal lints: `bash scripts/lint-legal-registers.sh` (+ `.test.sh`), `bash scripts/lint-art30-reverification.sh`.
- [ ] 4.5 `bash scripts/test-affected-derive.test.sh`, `bash scripts/test-affected-derive-cache.test.sh`,
  `bash scripts/lint-orphan-test-suites.sh`.
- [ ] 4.6 Anchor counts: `Encrypted workspace storage` and `Encryption in transit` each 1 in `docs/legal/privacy-policy.md`.
- [ ] 4.7 Re-read citations before ship (`gh run view 41180737686`, `gh run view 42042079868`, #11194 comment 6508446609).
- [ ] 4.8 AC11 path check on `git diff --name-only origin/main...HEAD`.
- [ ] 4.9 PR body (AC14): cite #8620 comments 7455177067 / 7455216936 and #6897 with `Ref`; note #8626 and
  #13428; note the DPD anchor duplication and that runs 40954446982 / 38140050880 answer HTTP 404; record
  the one-time harness results; post the `hcloud_volume.workspaces_luks` comment on #8620.
