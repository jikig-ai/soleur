---
title: "fix: relay-inngest-flip-read-token.sh --stage fails with UNKNOWN_STAGE when called by a relative path"
type: fix
date: 2026-12-18
slug: fix-relay-relative-path-stage-dispatch
branch: feat-one-shot-14383-relay-relative-stage
issue: 14383
closes: 14383
lane: cross-domain
---

# fix: relay-inngest-flip-read-token.sh --stage by a relative path

## Enhancement Summary

**Deepened on:** 2026-12-18
**Sections enhanced:** Research Insights (empirical verification), Guard Contract (measured mutation
outcomes), Acceptance Criteria (AC3/AC4 pre-measured).
**Agents used:** plan-review panel (architecture-strategist, code-simplicity-reviewer, CTO devex),
CTO technical ruling, learnings-researcher. Deepen fan-out was kept minimal per the MINIMAL sizing;
the value here came from running the change, not from more agents.

### Key Improvements

1. The planned row and fix were prototyped in scratch copies of the suite (`git archive` of the
   script, its suite, the operator library, the fixture helpers and the loader; stubs only, no live
   CLI) and run end to end: RED, GREEN and two mutants all behave as the plan predicts (table in
   Research Insights).
2. Plan-review folded in: the absolute-path baseline run was dropped (the printed digest is built
   from the absolute `$SCRIPT_REAL` either way), the unfixed exit code corrected (2, not 64), the
   RED-then-bump order made explicit, and a post-merge #12158 comment added because the fix voids any
   plan digest printed before merge.

### New Considerations Discovered

- `soleur_op_plan_digest` hashes the script's own content, so merging this fix invalidates the digest
  in the latest #12158 seed comment (fail-safe refusal, but confusing): covered by the Post-merge step.
- M4 (a non-failing wrong-field read) reds 19 rows including w.3, so the ledger-keyed assertion in
  w.19 is belt-and-braces with the existing suite, not the only line of defence.

## Overview

`apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh` changes directory into the
web-platform infra root (`main()`, `cd "$INFRA_DIR"`) and only then calls `dispatch_stage`.
`dispatch_stage` reads the script's own `# SOLEUR-STAGE` table through `"${BASH_SOURCE[0]}"`. When
the script is invoked by a path relative to the repo root (the shape PR #14328's body prints for the
owner seed), that relative path no longer resolves after the `cd`, `soleur_op_stage_field` finds no
file, and every stage reports `SOLEUR_BOOTSTRAP_UNKNOWN_STAGE stage=<name>`; the follow-up `soleur_op_list`
read of the same missing file then trips `set -e`, so the run exits 2 with an empty stage list. The failure
is fail-closed (nothing changes), but it blocks the #12158 owner seed run as documented.

The fix points every post-`cd` stage-table read in `dispatch_stage` at `"$SCRIPT_REAL"`, which the
script already computes as an absolute path (`SCRIPT_REAL="$(soleur_approval_realpath "${BASH_SOURCE[0]}")"`,
in the `# --- terminal outcome` block) before the `cd`, and which the plan digest already hashes.
Two regression rows are added to the suite (w.19, and st.5r from review). This plan first named
`$SCRIPT_PATH`; review of PR #14396 amended it (see the review addendum under Acceptance Criteria).

**Detail level:** MINIMAL (one source file, four token swaps; one test row plus its floor bump).

Spec lacks valid lane: - defaulted to cross-domain (TR2 fail-closed).

## Research Insights

**Premise validation (Phase 0.6).**
- #14383 is OPEN; its body names the same cause and the same fix. Held.
- #12158 (the parent relay work) is OPEN. Held.
- Sibling draft PR #14358 (OPEN) edits this script ONLY at `tierb_state()` (adds `--no-fallback` to the
  `doppler secrets download` call) and the test file ONLY at the doppler stub's `secrets download`
  argv match. Neither hunk overlaps `dispatch_stage`, the `[write stage]` section tail, or
  `MIN_CASES`. No conflict expected; whichever lands second rebases trivially.
- Collision pre-check: the only open PR naming #14383 is #14396, which is this branch's own WIP draft
  (`headRefName: feat-one-shot-14383-relay-relative-stage`), not a duplicate. Two foreign
  `test-all.sh` processes belong to other worktrees' pre-push lanes and do not touch this branch.

**Every `BASH_SOURCE[0]` read in the script (the brief asked for this census).**

| Site (content anchor) | Before or after `cd "$INFRA_DIR"`? | Needs the fix? |
|---|---|---|
| `--list` fast path at the top (`grep -a '^# SOLEUR-STAGE ' "${BASH_SOURCE[0]}"`) | before (exits before `main`) | no |
| `SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"` | before | no (this is what makes `SCRIPT_PATH` absolute) |
| arg loop `--list) soleur_op_list "${BASH_SOURCE[0]}"` | before | no |
| `SOLEUR_BOOTSTRAP_STAGE_REQUIRED` branch `soleur_op_list "${BASH_SOURCE[0]}"` | before | no |
| `SCRIPT_PATH=...basename "${BASH_SOURCE[0]}"` and `SCRIPT_REAL="$(soleur_approval_realpath "${BASH_SOURCE[0]}")"` | before | no (both resolve to absolute paths at that point) |
| `dispatch_stage`: `class="$(soleur_op_stage_field "${BASH_SOURCE[0]}" "$stage" 2)"` | **after** | **yes** - the reported failure |
| `dispatch_stage`: unknown-stage branch `soleur_op_list "${BASH_SOURCE[0]}"` | **after** | **yes** - today, on a relative call, this read fails too, `set -e` exits 2 and the stage list is empty; after the fix it lists the stages on a relative call |
| `dispatch_stage`: `impact="$(soleur_op_stage_field "${BASH_SOURCE[0]}" "$stage" 3)"` | **after** | **yes** - write class; under `set -e` a failed read aborts the plan |
| `dispatch_stage`: `rollback="$(soleur_op_stage_field "${BASH_SOURCE[0]}" "$stage" 4)"` | **after** | **yes** - same |

So the brief's "one-line source change" is really four token swaps, all inside `dispatch_stage`. The
library's `soleur_op_plan_emit` re-reads impact/rollback from `$SCRIPT_REAL` (absolute), so the
*printed* digest was never affected; the *ledger* digest that `record_plan_value` writes is computed
from the `dispatch_stage` reads and would be.

**Sibling scripts.** Of the `SOLEUR-GENERATED-OPERATOR-SCRIPT` scripts on `main`, only this relay has
a bare `cd` before dispatch (`g1b-ssh-trio-bootstrap.sh` and `plugins/soleur/skills/operator-bootstrap/template.sh`
have none; the only other hit is an archived spec bootstrap). Other infra scripts with
`cd "$INFRA_DIR"` (`apps/cla-evidence/infra/bootstrap.sh`, `break-glass-apply.sh`,
`verify-tunnel-ingress-origin.sh`) read `BASH_SOURCE[0]` only before their `cd`. No sibling fix is
needed. This matches the issue's own claim.

**Test harness facts (`relay-inngest-flip-read-token.test.sh`).**
- Every case runs in a fixture clone `$D/clone` with strict PATH stubs for `doppler`, `gh`,
  `terraform` (`env -i`, symlink-farm PATH); no real CLI is reachable, so no row can touch
  production.
- `run_relay` runs `bash "$SUT" "$@"`; `plan_only` runs the write stage WITHOUT `--apply` and sets
  the globals `PLAN_RC`, `DIG`. Bash temp-assignment to a function call (`RELAY_NONCE="" run_relay`)
  is an existing precedent, so `SUT="$SUT_REL" plan_only` is in-pattern.
- Row w.1 shows a default-world `plan_only` exits 0 with `no_writes`; w.3 shows the ledger line
  `"event":"plan_value_hash","plan_digest":"<DIG>",` keyed by the printed digest.
- The suite ends with an exact case floor `MIN_CASES=104` ("Raise it in the same edit that adds a
  row"). `scripts/guard-vacuity-floor.test.sh` promotes this file and requires the literal
  `MIN_CASES=<n>` directly above the `if`; the shape is unchanged by a bump.
- Baseline measured 2026-12-18 in this worktree: `bash apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh`
  -> `104 passed, 0 failed`, 63 s wall.

**Empirical verification (deepen-plan, 2026-12-18).** Scratch copies under the session scratchpad,
built from `git archive HEAD` of `apps/web-platform/infra/scripts`, `plugins/soleur/scripts/lib`,
`plugins/soleur/test/lib` and `.github/actions/infra-credentials` (the only repo paths the suite
reads), with the exact w.19 text from Step 1. No live CLI was reachable (the suite's own stub PATH).

| Copy | Script state | `MIN_CASES` | Result |
|---|---|---|---|
| red | unfixed | 104 | `104 passed, 1 failed` - only `FAIL w.19`, output `SOLEUR_BOOTSTRAP_UNKNOWN_STAGE stage=relay-tierb-secret` then an empty stage list |
| green | fixed (4 swaps) | 105 | `105 passed, 0 failed`, rc 0; AC1 range count `0`, AC2 count `6`, probe count `3` |
| m2 | fixed, impact read reverted to `BASH_SOURCE` | 105 | `104 passed, 1 failed` - only `FAIL w.19` (M2 confirmed) |
| m4 | fixed, impact read on field 4 | 105 | `86 passed, 19 failed` - w.19 plus w.3, w.4, w.5, g2.9b, v.* (M4 confirmed; the apply/verify rows red because the ledger key no longer matches) |

**Institutional learnings.**
- `knowledge-base/project/learnings/test-failures/2026-10-11-a-pin-that-reports-through-the-gate-it-pins-is-silenced-by-disarming-the-gate.md`
  item 11 records the same class (a `BASH_SOURCE[0]` read after a `cd`) in a different guard, left
  unfixed with a caller-side mitigation (always pass an absolute path). This issue shows the
  caller-side mitigation fails when the operator copies a printed relative command; the fix belongs
  in the script.
- `knowledge-base/project/learnings/test-failures/2026-07-17-extract-inline-gate-test-must-pin-production-call-site.md`:
  derive the script's own directory absolutely; never re-resolve a relative path after a `cd`.
- `knowledge-base/project/learnings/2026-08-20-my-test-suite-reaped-the-live-box-and-every-gate-was-green.md`
  and `2026-07-21-my-fixture-set-had-a-direction-...md`: case floors drift; recount against the
  enumerated rows and keep the comment from breaking the vacuity gate's walk-back.

**Property List (Phase 0.6b).**
1. P1: every declared stage dispatches when the relay is invoked by a path relative to the repo root,
   exactly as it does by an absolute path.
2. P2: the write stage's plan run by a relative path records the same plan digest (ledger and
   printed) as by an absolute path, so the approval gate an owner runs later is unchanged.
3. P3: a regression that reintroduces a post-`cd` relative self-read reddens the suite.

**Cut List.** None. The issue names one mechanism (read from `$SCRIPT_PATH`); review amended it to
the sibling absolute path `$SCRIPT_REAL` the script already computes (the file the digest hashes;
see the review addendum). No new mechanism is introduced. A
`cd -`/`pushd` restructure of `main()` and a `realpath`-at-top rewrite were not proposed and buy
nothing `$SCRIPT_REAL` does not.

**CLAUDE.md / AGENTS.md conventions applied.** `cq-write-failing-tests-before` (the row is run RED
against the unfixed script first); `cq-test-fixtures-synthesized-only` (the row reuses the suite's
synthesized values); `cq-cite-content-anchor-not-line-number` (this plan cites code by content).

## Files to Edit

- `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh` - inside `dispatch_stage()`
  only, replace `"${BASH_SOURCE[0]}"` with `"$SCRIPT_REAL"` at all four sites (class lookup,
  unknown-stage `soleur_op_list`, impact read, rollback read). Touch nothing else (keeps clear of
  PR #14358's `tierb_state()` hunk).
- `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh` - add row `w.19` at the
  end of the `[write stage]` section (after w.18, before the `awk_failing_on` helper); bump
  `MIN_CASES=104` -> `MIN_CASES=106` (w.19 plus review row st.5r) and update the counts in the `# Measured:` comment above it
  (edit the numbers only; keep the comment's shape so `scripts/guard-vacuity-floor.test.sh` still finds
  the assignment).

## Files to Create

None.

## Implementation

### Step 1 - the test row, written first (RED)

Insert after w.18:

```bash
# #14383: a relative invocation from the repo root. main() cd's into the infra root before
# dispatch_stage, so every stage-table read there must use the absolute $SCRIPT_REAL. The write-stage
# plan (no --apply, stubs only) reaches all four reads: the class lookup and the impact/rollback reads
# whose digest the ledger records. Only the SUT path is relative: $D/out, $LEDGER and $INFRA are absolute.
new_case w-relative; make_clone; assert_fixture_dir "$D"
_cwd="$PWD"
cd "$D/clone" || exit 2
SUT="$SUT_REL" plan_only
cd "$_cwd" || exit 2
r=1
[[ "$PLAN_RC" -eq 0 ]] \
  && ! has 'SOLEUR_BOOTSTRAP_UNKNOWN_STAGE' && ! has 'SOLEUR_BOOTSTRAP_STAGE_FAILED' \
  && has 'SOLEUR_BOOTSTRAP_IMPACT stage=relay-tierb-secret text=Copies the inngest-ci-flip-read' \
  && has 'SOLEUR_BOOTSTRAP_ROLLBACK stage=relay-tierb-secret text=Delete the key' \
  && [[ "$DIG" =~ ^[0-9a-f]{64}$ ]] \
  && [[ "$(grep -cF "\"event\":\"plan_value_hash\",\"plan_digest\":\"${DIG}\"," "$LEDGER")" -eq 1 ]] \
  && no_writes && r=0
check "$r" "w.19 (#14383) the write plan run by a relative path from the repo root dispatches, records the digest it prints, and writes nothing"
```

Notes for the implementer:
- `SUT="$SUT_REL" plan_only` relies on bash's dynamic scope: the temp assignment is visible inside
  `plan_only` -> `run_relay` and restored afterwards (same mechanism as `RELAY_NONCE="" run_relay`).
- Main shell, not a subshell: `run_relay`/`plan_only` set `RC`, `PLAN_RC`, `DIG` as globals.
  Restore to the saved `$_cwd`, not `$SBX` - the suite's top level never changes directory.
- The ledger line keyed by the printed `DIG` (exactly one: one plan run in this clone) proves the
  digest `dispatch_stage` computes from its own impact/rollback reads equals the digest
  `soleur_op_plan_emit` prints (which re-reads them from the absolute `$SCRIPT_REAL`). No
  absolute-path baseline run is needed: the printed digest is built from `$SCRIPT_REAL`, which is the
  same absolute path either way, and rows w.1-w.3 already pin the absolute run.
- RED order: add w.19 with `MIN_CASES` still 104, run the suite against the UNFIXED script, and
  confirm `FAIL w.19` (105 cases ran; output contains `SOLEUR_BOOTSTRAP_UNKNOWN_STAGE
  stage=relay-tierb-secret`). Then bump `MIN_CASES` to 105; the row and the bump land in one commit.

### Step 2 - the fix (GREEN)

In `dispatch_stage()`, four replacements of `"${BASH_SOURCE[0]}"` with `"$SCRIPT_REAL"`. Then re-run
the suite (`106 passed, 0 failed` once st.5r is in) and the static checks in AC1/AC2.

## Guard Contract

### Guard 1 - relative-invocation dispatch row (w.19)

**Property.** Every stage-table read that `dispatch_stage` performs after `main()`'s `cd "$INFRA_DIR"`
resolves the script by an absolute path, so a relative invocation from the repo root dispatches and
digests identically to an absolute one.

**Assembly.** The chokepoint is the body of `dispatch_stage()`: the only code that runs after the
`cd`. Its stage-table reads are the `soleur_op_stage_field` calls (class, impact, rollback) and the
`soleur_op_list` call in the unknown-stage branch. Any new read added to `dispatch_stage` or to a
function it calls after the `cd` belongs to the same assembly. The row exercises the class, impact
and rollback reads; the unknown-stage `soleur_op_list` read is covered by the AC1 static check
(zero `BASH_SOURCE` tokens in the `dispatch_stage` range), not by a row.

**Mutation matrix.**

| # | Mutation (applied to the fixed script) | Expected |
|---|---|---|
| M1 | Revert the class lookup to `"${BASH_SOURCE[0]}"` | w.19 RED (`UNKNOWN_STAGE`, `PLAN_RC` 64 - the list read is fixed, so it reaches `exit 64`) |
| M2 | Revert only the impact read to `"${BASH_SOURCE[0]}"` (class lookup fixed) | w.19 RED (`set -e` aborts, `STAGE_FAILED`, `PLAN_RC` != 0) - measured: only w.19 fails |
| M3 | Revert only the rollback read (second member after a compliant first) | w.19 RED (same as M2) |
| M4 | Make the impact read succeed on the wrong field (`"$SCRIPT_REAL" "$stage" 4`): a non-failing wrong read, so `set -e` does not fire | w.19 RED (ledger lines are keyed by a digest that is not the printed `DIG`, so the count is 0, not 1); w.3 reds too - measured: 19 rows fail |
| M5 | Revert the unknown-stage `soleur_op_list` read | st.5r RED (exit 2, not 64, and an empty list) - measured: only st.5r fails; AC1 static check prints `1` |

**Harness rows.**

- H1 (suite edit): change w.19's `cd "$D/clone"` to `cd "$D"` -> the relative path names no file
  from there, `bash` exits 127, `PLAN_RC` != 0 -> w.19 RED. Proves the row really runs the relative
  path rather than passing vacuously. (Do NOT use "drop the `cd`" as the mutation: the suite is
  often launched from the repo root, where the relative path resolves to the worktree's own script.
  The stub PATH would still block any real CLI, but the run would measure the wrong file.)
- H2 (suite edit): change the assertion target to `SUT="$SUT" plan_only` (absolute) -> w.19 stays
  GREEN even on the unfixed script, which is why the Step 1 RED run against the unfixed script is a
  required step, not optional.
- Must-PASS non-canonical input: the existing absolute-path rows w.1-w.18 must stay green
  unchanged (the fix must not alter the absolute path's behaviour or digest).
- Row st.5r (from review TD-1) runs `--stage all` by the relative path and pins the unknown-stage list read.
- The floor `MIN_CASES=106` reds the suite if w.19 or st.5r vanishes.

**Anchor.** Not a stored-value guard; nothing to anchor.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "dispatch_stage must read the stage table from \"$SCRIPT_PATH\" (already absolute) instead of \"${BASH_SOURCE[0]}\"" [brief + issue #14383] | Files to Edit: relay script, Step 2 | mapped (amended in review to `$SCRIPT_REAL`; see addendum) |
| 2 | "Add one row to relay-inngest-flip-read-token.test.sh that runs a stage by a relative path from the repo root." [brief + issue] | Files to Edit: test file, Step 1 (w.19) | mapped (review TD-1 added a second row, st.5r; see addendum) |
| 3 | "Do NOT run any stage that writes to production (no apply/seed into soleur-infra-privileged/prd); test rows only." [brief] | w.19 runs the plan without `--apply` against strict stubs; no live invocation anywhere in the plan | mapped |
| 4 | "Note in the plan whether any OTHER BASH_SOURCE[0] reads after the `cd \"$INFRA_DIR\"` exist in the script (grep them) and whether they need the same fix." [brief] | Research Insights census table | mapped |
| 5 | "do not touch that area" (PR #14358's `tierb_state` doppler call) [brief] | Files to Edit restricts the source edit to `dispatch_stage()` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Relay script edit (four sites) | asks 1, 4 | asked |
| Test row w.19 | ask 2 | asked |
| `MIN_CASES` 104 -> 106 | - | inferred - justification: the suite's exact floor ("Raise it in the same edit that adds a row") fails the suite otherwise; enforcement contract of `scripts/guard-vacuity-floor.test.sh` |
| AC1 static check | - | inferred - justification: covers the unknown-stage `soleur_op_list` read that w.19 cannot reach; review TD-1 then added st.5r to pin it by test |

### Split Assessment

- Subsystems touched: 1 - `apps/web-platform/infra/scripts/`
- Planned files: 2 | Estimated changed lines: ~30
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Open Code-Review Overlap

None (114 open `code-review` issues checked for both file paths on 2026-12-18).

## User-Brand Impact

- **If this lands broken, the user experiences:** the operator (the only user of this owner-gated
  relay) runs the documented seed command and still gets `SOLEUR_BOOTSTRAP_UNKNOWN_STAGE`; the
  #12158 Tier-B seed stays blocked. A wrong fix that changed the plan digest would make the
  approved `--apply` refuse with a digest mismatch, still fail-closed.
- **If this leaks, the user's data is exposed via:** no new exposure vector - the change swaps which
  absolute path the script reads its own comment table from; no secret value, argv, or output line
  changes. The suite's leak rows (lk.1-lk.3) continue to scan every run, including w.19.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** the failure is fail-closed and operator-only; the fix does
  not change what the relay writes or to whom it hands the key.
- `threshold: none, reason: the diff only changes which absolute path dispatch_stage reads the script's own stage-table comments from; the credential-handling paths (tierb_state, apply, leak guards) are untouched.`

## Observability

```yaml
liveness_signal:
  what: the relay's own stdout contract - SOLEUR_BOOTSTRAP_STAGE_BEGIN/OK/FAILED and SOLEUR_BOOTSTRAP_UNKNOWN_STAGE lines printed per invocation
  cadence: per-run (operator-invoked, one stage per run)
  alert_target: the operator's terminal running the stage, plus the CI required test check running relay-inngest-flip-read-token.test.sh on every PR
  configured_in: apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh (dispatch_stage, on_exit) and apps/web-platform/infra/suite-shard-legs.tsv (suite registration)
error_reporting:
  destination: stdout of the operator run (no Sentry - the relay is an operator-run script, not a service) and the CI test log
  fail_loud: "SOLEUR_BOOTSTRAP_UNKNOWN_STAGE stage=<name> with exit 64, or SOLEUR_BOOTSTRAP_STAGE_FAILED stage=<name> rc=<n>"
failure_modes:
  - mode: a post-cd stage-table read resolves a relative path again (regression)
    detection: suite row w.19 reds in CI on the PR that introduces it
    alert_route: CI required test check on the PR
  - mode: the relative run's ledger digest diverges from the printed digest
    detection: w.19's ledger assertion (exactly one plan_value_hash line keyed by the printed digest)
    alert_route: CI required test check on the PR
logs:
  where: the run ledger apps/web-platform/infra/scripts/bootstrap-runs.jsonl (git-ignored) and the operator's terminal
  retention: ledger persists on the operator's checkout until deleted; CI logs per GitHub Actions retention
discoverability_test:
  command: grep -c 'soleur_op_stage_field "[$]SCRIPT_REAL" "[$]stage"' apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh
  expected_output: "3"
```

The probe counts `3` (class, impact, rollback reads); the fourth site, `soleur_op_list "$SCRIPT_REAL"`,
takes no `"$stage"` argument. (`"$SCRIPT_REAL" "$stage"` alone also matches the digest and gate calls.) The `[$]` bracket keeps a literal `$` out of the command, because preflight Check 10 refuses any `$` followed by a letter as parameter expansion.

## Acceptance Criteria

- [x] AC1: Inside `dispatch_stage()`, `"${BASH_SOURCE[0]}"` appears zero times:
  `awk '/^dispatch_stage\(\) \{/,/^}/' apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh | grep -c BASH_SOURCE`
  prints `0`; the same range contains the 4 reads `soleur_op_stage_field "$SCRIPT_REAL" "$stage" {2,3,4}` and
  `soleur_op_list "$SCRIPT_REAL"` (amended in review; the range holds other `$SCRIPT_REAL` uses too).
- [x] AC2: `grep -c BASH_SOURCE apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh`
  prints `6` (exactly the six pre-`cd` sites in the census table; was `10`), and the merge-base diff
  `git diff origin/main...HEAD -- apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh`
  shows exactly four changed lines, all inside `dispatch_stage()`, with no hunk in `tierb_state()`.
  (Merge-base, not the moving tip: sibling PR #14358 edits this file and may merge first.)
- [x] AC3: Against the UNFIXED script, the new suite reports `FAIL w.19` (RED observed and noted in
  the PR body before the fix commit).
- [x] AC4: With the fix, `bash apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh`
  ends with `relay-inngest-flip-read-token: 106 passed, 0 failed` and exit 0 (amended in review).
- [x] AC5: `MIN_CASES=106` (amended in review) sits directly above the vacuity `if` as today (only the numbers changed);
  `bash scripts/guard-vacuity-floor.test.sh` passes.
- [x] AC6: No step in this PR invokes the relay outside the fixture suite (no live Doppler, gh, or
  Terraform call; no `--apply` anywhere but existing stubbed rows).
- [x] AC7: `shellcheck` on both edited files reports no finding that is absent from the same run on
  the merge-base copies.
- [x] AC8 (measured at ship: the two edited files, this plan, the three spec files, plus compound's learning and its one routed `plan-sharp-edges.md` bullet): The PR's changed-file set is the two edited files plus this feature's pipeline artifacts
  (this plan, `knowledge-base/project/specs/feat-one-shot-14383-relay-relative-stage/{tasks.md,decision-challenges.md,session-state.md}`
  (both archived at ship under `plans/archive/20261218-161106-…` and `specs/archive/20261218-161106-feat-one-shot-14383-relay-relative-stage/`),
  and any generated `knowledge-base/INDEX.md` refresh) - nothing else.

### Addendum - 2026-12-18 (review of PR #14396)

The review panel amended AC1, AC2, AC4 and AC5 as written above; the boxes stay ticked against
these amended forms:

- The four `dispatch_stage()` reads use `"$SCRIPT_REAL"`, not `"$SCRIPT_PATH"`
  (architecture-strategist A1 and security-sentinel SP-1). `$SCRIPT_PATH` resolves its directory
  by text, so `<symlinked-dir>/../<script>` names a different file than the one running; the
  apply fails closed with a digest mismatch, but the stage table then comes from a different
  file than the one the digest hashes. `$SCRIPT_REAL` (`readlink -f`) is that file, and it
  ignores CDPATH on its `readlink -f` branch (SP-2; the helper's no-readlink fallback and
  `SCRIPT_DIR` stay CDPATH-sensitive, tracked separately). AC1 now reads: 0 `BASH_SOURCE` and
  the 4 named `"$SCRIPT_REAL"` reads in the range. AC2: still 6 `BASH_SOURCE`; the diff adds a
  2-line comment above `dispatch_stage()`.
- Row st.5r pins the unknown-stage list read by a relative path (test-design-reviewer TD-1: with
  that one site reverted, the suite stayed 105/0). AC4 and AC5 are now 106 and `MIN_CASES=106`.
  Measured: each of the 4 sites reverted alone reds exactly one row (w.19 for class, impact and
  rollback; st.5r for the list). The unmutated suite passes 106/0.

## Post-merge (agent-run)

- Comment on #12158 (`gh issue comment 12158`): the relative-path workaround is no longer needed; the
  plan digest in the previous seed comment is void because the script's content changed, so re-run
  the `relay-tierb-secret` plan line and use the digest it prints. This is a comment only - no stage
  is run by the agent.

## Non-Goals

- `plugins/soleur/skills/operator-bootstrap/template.sh` uses the same `BASH_SOURCE[0]` reads in its
  `dispatch_stage` but has no `cd` before dispatch, so it is correct today; a generated script that
  adds a `cd` in `main()` would reintroduce this bug. Out of scope for this fix (the brief limits it
  to the relay and one test row). Tracking: `soleur:work`/`soleur:ship` files a GitHub issue
  ("operator-bootstrap template: dispatch_stage should read the stage table from an absolute script
  path") before merge and links it from the PR body.
- The `root_uninitialised` refusal's `cd apps/web-platform/infra && ...` hint only works from the
  repo root; it is correct as written and untouched here.

## Test Scenarios

- Relative-path write-stage plan from the clone root (w.19) - dispatches, prints impact/rollback
  text, digest equals the absolute run's, two ledger lines, no writes.
- All existing rows (st.*, pf.*, g2.*, w.1-w.18, v.*, c.*, lk.*) unchanged and green - the absolute
  path's behaviour and digests are untouched.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected - infrastructure/tooling change (operator-only bash relay and
its fixture suite).

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6. Filled above.
- The `# Measured:` comment above `MIN_CASES`: change only its numbers. A floor comment once broke
  the vacuity gate's walk-back (learning 2026-08-20); `scripts/guard-vacuity-floor.test.sh` (AC5)
  is the check.
- The fix changes the script's bytes, and `soleur_op_plan_digest` hashes the script content
  (`soleur_approval_content_hash`), so any plan digest printed before merge - including the one in
  the latest #12158 seed comment - no longer matches. An apply with it refuses safely. See
  Post-merge below.
- Do not "verify" the fix by running the relay by hand from the repo root: any real invocation
  reaches live Doppler/gh/Terraform. The fixture suite is the only sanctioned runner.
- PR #14358 edits the same two files in different hunks; if it merges first, rebase and re-run the
  suite - the doppler stub's `secrets download` argv changes there, and w.19 goes through that stub.
