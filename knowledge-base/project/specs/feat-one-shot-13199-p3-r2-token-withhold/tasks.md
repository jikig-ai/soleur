---
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-06-chore-infra-credentials-withhold-r2-tokens-plan.md
issue: 13199
---

# Tasks — infra-credentials loader withholds the account-wide R2 tokens (#13199 P3 precondition)

Ref #13199, Ref #13201, Ref #13623. Never print a token value. No Doppler write, dispatch, apply or merge by an agent.

## Phase 1 — Setup

- [ ] 1.1 Re-measure `.github/workflows/apply-web-platform-infra.yml` bytes vs 488,000 after rebasing onto main.
- [ ] 1.2 Confirm the three opted-in jobs each have exactly one `infra-credentials` step (apply-web-platform-infra `apply`, apply-deploy-pipeline-fix `apply`, scheduled-terraform-drift `drift-check`).

## Phase 2 — Loader tests (RED first)

- [ ] 2.1 `infra-credentials.test.sh`: add positional argument 9 to `run_loader` (`R2_ACCOUNT_TOKENS_OPT_IN`, default `false`); extend `extract_loader` markers.
- [ ] 2.2 Flip row3: by default all four names' last value is the stand-in.
- [ ] 2.3 Guard 9 rows 9.0 (stand-in matches the `variables.tf` validation and `^[0-9A-Za-z\-_]{40,80}$`, with 39/81-char must-fail companions), 9.1-9.8 (withheld, delivered + masked, second-member refusal both directions, legacy-arm verdict + plant precedence, narrow arm stays stand-in, absent/withheld semantics, `exported=` count, anti-vacuity, input default, refusal message shape).
- [ ] 2.4 Mutants 9.m(a)-(f) (one list; Guard 1 matrix references them).
- [ ] 2.5 Extend dc4 to arm the R2 opt-in (still rc 0, names at the stand-in).
- [ ] 2.6 Raise `MIN_ASSERTIONS` to the measured count (one-clause ledger line).

## Phase 3 — Loader change

- [ ] 3.1 `action.yml`: input `r2-account-tokens` (default `"false"`) + env `R2_ACCOUNT_TOKENS_OPT_IN`.
- [ ] 3.2 Before the arm split: `R2_NAMES`, `R2_STANDIN`, shared `export_pair` helper (GAR + R2), stand-in export of both names; `r2_read` helper for the real values.
- [ ] 3.3 Legacy arm: opt-in -> `r2_account_tokens_legacy_arm` (fix sentence, exit 1, before any legacy read); otherwise notice gains `r2_account_tokens=withheld`.
- [ ] 3.4 Narrow arm: skip `R2_NAMES` in its loop; notice gains `r2_account_tokens=withheld`; no verdict.
- [ ] 3.5 Tier-B arm: skip `R2_NAMES` in the generic loop (`n` unchanged by R2 names); after the anti-vacuity floor and before the git-data-root checks: not opted -> `absent` (both missing) / `withheld`; opted + both -> deliver, `delivered`; opted + missing -> `r2_account_token_absent` naming the missing name(s) + fix, sibling emits first, `r2_account_tokens=refused`, exit 1. Final notice gains `r2_account_tokens=`.
- [ ] 3.6 Run the loader suite GREEN.

## Phase 4 — Census (RED first) and opt-ins

- [ ] 4.1 `test-infra-privileged-tier-census.sh`: G8a exact R2 opt-in set on G6q's walker (shared `R2_OPTIN_EXPECTED`; drift job must carry exactly `${{ matrix.directory == 'apps/web-platform/infra' }}`; fixture `tierb-apply.yml::apply` opts in); mutants: dropped, extra job, literal-`true` drift.
- [ ] 4.2 G8b one loader step per job opted into `r2-account-tokens` or `github-app-runtime-token`; mutant: second loader step (RED); must-PASS: non-opted job with two steps.
- [ ] 4.3 `CENSUS_ROWS` 52 -> 54; raise `MUTANT_FLOOR` / `FLOOR` to measured counts.
- [ ] 4.4 Opt in: `apply-web-platform-infra.yml::apply` (`true`), `apply-deploy-pipeline-fix.yml::apply` (`true`), `scheduled-terraform-drift.yml::drift-check` (F5 expression). Census GREEN.

## Phase 5 — Documentation

- [ ] 5.1 Runbook `infra-credential-tiers-8209.md`: section "R2 account tokens: withheld by default (#13199 P3)" — input, three jobs, stand-in, notice values, verdicts + fixes, symptom map (401 + withheld = missing opt-in; 401 + delivered = expired token), adding a job, `exported=` -2, token retirement, X3 residual / #13623.
- [ ] 5.2 ADR-241 amendment entry (status unchanged): reach, narrowed 2026-10-23 residual, X2, X3, provider-bump re-check (X4/R3), R1 dissent.
- [ ] 5.3 `scripts/encryption-posture-ledger.json`: three `*_soleur` reach sentences; run `scripts/lint-encryption-posture.py`.

## Phase 6 — Verification and tracking

- [ ] 6.1 AC-P1..P8 (loader suite, census, merge-base diff empty for `apps/web-platform`, `infra-validation.yml`, diagrams; workflow size; posture lint; no skip line in any branch commit; runbook titles match fix sentences).
- [ ] 6.2 Comment on #13199: checklist line for the deferred `variables.tf` scope-ledger update (F9).
- [ ] 6.3 Comment on #13201: checklist line — retiring `CF_API_TOKEN_R2` drops it from `R2_NAMES` in the same PR (R2).
- [ ] 6.4 PR body: Ref #13199 / #13201 / #13623 (no closing keyword); half of the P3 precondition; withheld is not revoked; `Operator-authorizes: gh pr merge <N> --squash` (runs the production push-apply). `ship` marks ready and stops; no auto-merge.

## Post-merge (owner's typed go only; agent reads, never dispatches)

- [ ] 7.1 AC-M0: the merge's push-apply shows `r2_account_tokens=delivered` and succeeds.
- [ ] 7.2 AC-M1: first drift run on the merge SHA — web leg `delivered` + plan success; other legs `withheld`/`absent`; posted on #13199.
- [ ] 7.3 AC-M2: next deploy-pipeline-fix `apply` shows `delivered` (or a 14-day note).
