---
title: "Fix push-gate false blocks (#14127 / 14839-01), enable merge_group fail-fast (14839-03), and add fail-closed targeted-p2 fix rounds (14958-01)"
date: 2027-01-02
slug: fix-14127-push-gate-ci-fail-fast-and-targeted-p2
branch: feat-one-shot-14127-proposals-bundle
issue: 14127
closes: [14127]
lane: engineering
type: fix
priority: p2-medium
domain: engineering
brand_survival_threshold: aggregate pattern
requires_cpo_signoff: false
---

# Plan: Fix `#14127` (`14839-01`), `14839-03`, and `14958-01` in one PR

## Overview

Bundle three operator-approved workflow and hook improvements into one reviewed PR from fresh `origin/main`:

1. **`#14127` / `14839-01` — Push-gate false-block elimination + denial-class accounting (`.claude/hooks/ship-unpushed-commits-gate.sh`)**: Stop blocking non-merge commands (quoted `{...}` in `jq`/`awk`, resolved non-merge `gh pr` subcommands, `[` and arbitrary path globs, substring `gh`/`pr`/`merge` collisions like `priority` or `merge-base`) while keeping every security and fail-closed invariant (`T1`–`T50`, `T-merged-*`), and record the triggering arm in both the refusal text (`[trigger: <arm>]`) and `.claude/.rule-incidents.jsonl` (`.kind = "denial_class:<arm>"`).
2. **`14839-03` — Matrix `fail-fast` on `merge_group` in `.github/workflows/ci.yml` + `ADR-276` amendment**: Set `strategy.fail-fast: ${{ github.event_name == 'merge_group' }}` on all six matrix jobs (`test-webplat`, `test-webplat-mutations`, `test-scripts`, `test-scripts-heavy`, `shard-totality-mutations`, `oracle-index-check`) so failed merge-queue entries stop burning sibling matrix runners immediately while `pull_request`, `push`, and `workflow_dispatch` keep `fail-fast: false`. Note: Part 2 of `14839-03` (stalled checkout fetch bound + retry) already shipped in PR #14920 (`GIT_HTTP_LOW_SPEED_LIMIT: "1000"`, `GIT_HTTP_LOW_SPEED_TIME: "60"`, ADR-270 addendum 2026-12-29) and is cut under Mechanism Minimality.
3. **`14958-01` — Fail-closed single-use `targeted-p2` fix round after a 0-P1 full escalated panel**: Add `--p1-findings <n>` (`Reviewed-Fix-P1: <n>`) and `--mode targeted-p2` to `emit-review-trailer.sh`, add the 4th verdict `fix-round-cap: targeted-p2 ...` (`rc 3`) to `fix-round-cap.sh`, update `risk-tier-and-fix-rounds.md`, `ci-run-diagnosis.md`, `review-tier-parity.test.ts`, and append a dated `ADR-267` addendum.

## Premise Validation & Mechanism Minimality

- **Premise validation (2027-01-02):**
  - Issue `#14127` is OPEN (`gh issue view 14127 --json state`). PR #14957 closed only the lone `}` reserved-word case (`T49`/`T50`); the remaining false-block cases and denial-class telemetry remain open.
  - Proposal `14839-03` Part 2 (checkout stall bound + retry) ALREADY shipped on `origin/main` in PR #14920 (`0e08c2d82a`, `.github/workflows/ci.yml:49-50`, ADR-270 addendum 2026-12-29). **Cut List:** `14839-03` Part 2 → bound stalled checkout fetch → already covered by `GIT_HTTP_LOW_SPEED_LIMIT`/`GIT_HTTP_LOW_SPEED_TIME` at `.github/workflows/ci.yml:49-50` and `probe-merge-group-coverage.sh`.
  - Proposal `14958-01` and `14839-03` were approved by the operator in session (`proposal-queue.sh decide --decision approve`). `14839-01` remains `approved` until `#14127` merges.
  - No open PR overlaps our scope (`pr-overlap-preflight.sh --mode start`: exit 0).
- **Brand-survival threshold (`aggregate pattern`):** `.github/workflows/ci.yml` gates the merge queue and production deploys. Worst user impact if `fail-fast` misbehaves: either a `pull_request` fails fast and hides sibling CI errors, or a `merge_group` matrix fails to roll up `failure` into `test`. Mitigated by pinning all six matrix jobs' `fail-fast` expression across all four events in `ci-concurrency-key.test.sh` and keeping `test`'s aggregator body (`AGG_DIGEST`) byte-identical.

## CTO Binding Rulings (2027-01-02)

All three technical forks were ruled by `soleur:engineering:cto` before work began (full rows in `knowledge-base/project/specs/feat-one-shot-14127-proposals-bundle/decision-challenges.md`):

- **T1 (`14958-01`):** Adopt fail-closed single-use `targeted-p2` relaxation: `--p1-findings <n>` (`Reviewed-Fix-P1: <n>`, `--fix-round --mode escalated` only) + `--mode targeted-p2` (`--fix-round` only, exempt from `full`/`degraded` when `ran >= 1`, never emits `Reviewed-Fix-Panel: escalated` or `Reviewed-Coverage:`) in `emit-review-trailer.sh`; `fix-round-cap.sh` emits `fix-round-cap: targeted-p2 escalations=<n> cap=<c> source=<...> shas=<...> post_cap=<m> p1_sha=<short>` (`rc 3`) ONLY when `1 <= N < CAP`, the newest valid empty non-merge `review-fix-round: ` attestation in `MB..HEAD` is a full seated escalation (`ran == expected && ran >= 1`), and carries exactly one `Reviewed-Fix-P1: 0` trailer; otherwise fails closed to `escalate` (`rc 1`). Seat set: `{reporting seats} ∪ {fix-round-seats.sh path-mapped seats} ∪ {1 fresh verifier}`.
- **T2 (`14839-03`):** Adopt matrix-only `strategy.fail-fast: ${{ github.event_name == 'merge_group' }}` on all six matrix jobs in `.github/workflows/ci.yml`, keeping workflow `permissions: contents: read` and `test` aggregator `AGG_DIGEST` byte-identical. Do NOT add `actions: write` or in-run self-cancellation. Record cross-job residual + out-of-workflow revisit trigger in `ADR-276`.
- **T3 (`#14127` / `14839-01`):** Adopt surgical fixes in `.claude/hooks/ship-unpushed-commits-gate.sh` (keeping `MERGE_LEX_RC == 3` and `2` fail-closed, not modifying `shell-argv.pl`): quote-aware `brace_exp_seen` cross-checked against `$SCAN` so partially-quoted `{g''h,zz}` stays denied while wholly-quoted `'{s:.state}'` passes; scoped `first` glob check via `glob_name_matches` against `gh` + launchers/shells/interpreters; `gh_non_merge` flag for resolved non-merge `gh`/`gh pr` simple commands; word-bounded `merge_evidence` inside `command_merge_lexed`; closed-enum `MERGE_TRIGGER_ARM` emitted as `[trigger: <arm>] ` in `_deny_json` and `denial_class:<arm>` in `emit_incident` slot 6 (`kind`).

## Observability

- **Layer:** Local hook incident telemetry (`.claude/.rule-incidents.jsonl` via `emit_incident` slot 6 `kind="denial_class:<arm>"`) + GitHub Actions check/job run conclusions (`gh run view` on `ci.yml` `merge_group` runs) + git commit trailers (`Reviewed-Fix-P1:` / `Reviewed-Fix-Round: targeted-p2`).
- **Failure modes & coverage:**
  - False-positive hook refusal → logged to `.claude/.rule-incidents.jsonl` with `kind="denial_class:<arm>"` and surfaced inline as `[trigger: <arm>]` in `permissionDecisionReason`.
  - Misconfigured `ci.yml` `fail-fast` expression → caught by `plugins/soleur/test/ci-concurrency-key.test.sh` in CI `test-scripts` and visible via `gh run view --json jobs`.
  - Missing/malformed `Reviewed-Fix-P1:` trailer → `fix-round-cap.sh` fails closed to `fix-round-cap: escalate` (`rc 1`) and `emit-review-trailer.sh` VERIFY block exits 1 if trailer does not parse.
- **Alerting / escalation:** CI required checks (`test`, `guards-ruleset`) block merge on any regression; ADR-267 revisit trigger reverts `targeted-p2` on first escaped P1; ADR-276 revisit trigger tracks cross-job burn via `scripts/ci-demand-census.sh`.
- **Discoverability test:**
  - `command`: `bash plugins/soleur/skills/review/scripts/fix-round-cap.sh --help | grep -q 'targeted-p2'`
  - `expected_output`: exit 0 (read-only, no SSH)
- **Runbooks:** No SSH-based probes; all verification uses `git`, `bash`, and `gh run view`.

## Files to Edit

1. `.claude/hooks/ship-unpushed-commits-gate.sh`
2. `.claude/hooks/ship-unpushed-commits-gate.test.sh`
3. `.github/workflows/ci.yml`
4. `plugins/soleur/test/ci-concurrency-key.test.sh`
5. `knowledge-base/engineering/architecture/decisions/ADR-276-demand-first-hosted-runner-budget-merge-group-is-the-full-battery-authority.md`
6. `plugins/soleur/skills/review/scripts/emit-review-trailer.sh`
7. `plugins/soleur/skills/review/test/emit-review-trailer.test.sh`
8. `plugins/soleur/skills/review/scripts/fix-round-cap.sh`
9. `plugins/soleur/skills/review/test/fix-round-cap.test.sh`
10. `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`
11. `plugins/soleur/skills/ship/references/ci-run-diagnosis.md`
12. `plugins/soleur/test/review-tier-parity.test.ts`
13. `knowledge-base/engineering/architecture/decisions/ADR-267-review-panel-scales-to-risk-tier-targeted-fix-rounds.md`

## Test Scenarios & Acceptance Criteria

- **AC1 (`#14127` / `14839-01`):**
  - Non-merge commands (`gh pr view 1 --json state --jq '{s:.state}'`, `gh pr checks 5 | awk '{print $1}'; git merge-tree a b`, `gh issue view 14127 --jq '{s:.state}'` with `priority` elsewhere, `git merge-base --is-ancestor A B`, `gh pr checks 5 | grep merge`, `[ -f "${X:-1}" ]`, `ls foo/* && git merge-base a b`, long heredoc/printf mentioning `gh pr merge`) PASS with unpushed commits.
  - All existing deny rows (`T1`–`T50`, including `T47` `exec {g''h,zz} pr merge 149`, `"/usr/bin/"g[h] pr merge 149`, `env -S 'gh\_pr\_merge\_149'`, `T48` depth-bound `g''h pr m''erge`, `T50` brace-group merges, and `T-merged-*`) remain DENIED/verified.
  - Every refusal carries `[trigger: <arm>] ` prefix in `permissionDecisionReason` and writes `kind: "denial_class:<arm>"` in `.claude/.rule-incidents.jsonl` without altering `rule_text_prefix` (`T12` passes).
- **AC2 (`14839-03`):**
  - All six matrix jobs in `.github/workflows/ci.yml` carry `fail-fast: ${{ github.event_name == 'merge_group' }}`.
  - `plugins/soleur/test/ci-concurrency-key.test.sh` evaluates every matrix job's `fail-fast` expression across `merge_group` (true) and `pull_request`/`push`/`workflow_dispatch` (false), with mutations proving a hardcoded `false`, hardcoded `true`, or missing `fail-fast` fails the test.
  - Workflow `permissions:` remains `contents: read` and `test` aggregator `AGG_DIGEST` is unchanged.
  - `ADR-276` carries a dated 2027-01-02 amendment documenting matrix `fail-fast`, the already-shipped `#14920` checkout stall bound, the accepted cross-job residual, and the out-of-workflow revisit trigger.
- **AC3 (`14958-01`):**
  - `emit-review-trailer.sh` accepts `--p1-findings <n>` (only with `--fix-round --mode escalated`, emits `Reviewed-Fix-P1: <n>` when seated) and `--mode targeted-p2` (only with `--fix-round`, emits `Reviewed-Fix-Round: targeted-p2 <r>/<e> agents` when `r >= 1`, `inline-fallback` when `r == 0`, no `Reviewed-Fix-Panel:`, no `Reviewed-Coverage:`).
  - `fix-round-cap.sh` emits `fix-round-cap: targeted-p2 ... p1_sha=<short>` (`rc 3`) iff `1 <= N < CAP`, newest valid empty non-merge `review-fix-round: ` attestation in `MB..HEAD` is a full seated escalation (`ran == expected >= 1`) with exact single `Reviewed-Fix-P1: 0`; fails closed to `escalate` (`rc 1`) on missing/non-zero/duplicate/malformed `Reviewed-Fix-P1:`, degraded escalation, or any newer `review-fix-round:` attestation (single-use).
  - `risk-tier-and-fix-rounds.md`, `ci-run-diagnosis.md`, `review-tier-parity.test.ts`, and `ADR-267` addendum are updated and consistent.
- **AC4 (CI & Proposal Queue):**
  - Required CI checks (`test`, `guards-ruleset`, `e2e`, `oracle-review-required`) pass on the PR and `merge_group`.
  - After merge and postmerge verification, `proposal-queue.sh apply` records `14839-01`, `14839-03`, and `14958-01` against this PR.
