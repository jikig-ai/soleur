---
title: "ci: land a full shard re-price by making the grown suites faster"
type: chore
date: 2026-12-25
slug: ci-full-shard-reprice
branch: feat-one-shot-14478-full-shard-reprice
issue: 14478
closes: 14478
priority: high
domain: engineering
lane: cross-domain
brand_survival_threshold: none
---

# ci: land a full shard re-price by making the grown suites faster

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

## Overview

The committed suite prices are from 2026-12-14. Eleven light suites have since grown past the ADR-312 drift gate, the heavy group is over its total, and a full re-price is refused. So the 12 light legs are packed on wrong prices, and the slowest leg decides how long a merge-queue run takes.

Most of that growth is waste, not coverage. The largest case: `argv-bearer-sweep` really sleeps 240 s per run. This plan makes the grown suites faster, prices the branch's own code from its own dispatch runs, and lands a full regeneration of both groups.

Replaying nine merge-queue runs on the new packing puts the slowest light leg's suite time at a median 1458 s, against 2045 s today. That is about 590 s less, of which about 390 s comes from rebalancing alone. The suite savings in that replay are inferred from local CPU ratios, not measured on a runner.

This does not reach the 300 s target of #14345. It is one step.

## Research Insights

**Premise validation (2026-12-25/26).** #14478, #11556, #14345, #11679 and #14252 are open; no PR closes #14478. PR #14682 is an open draft with conflicts; it edits both light tables, `scripts/workflow-consumer-census.tsv` and one line of `tests/scripts/argv-bearer-sweep/05-s4-through-guard2-row12.sh`. The issue's list is stale in three ways:

- 11 light rows are refused, not 6. `lint-orphan-test-suites-mutations-b` is no longer one of them.
- `scripts/test-all-infra-coverage-notice` measures about 194 s, so its 600 s breach is gone.
- Two checks the issue does not name also go red on fresh prices: the fast-tier budget and the consumer census (below).

**Property List.**

- P1. Both groups' committed prices come from serial runs of the code that lands, with no suite at the floor price.
- P2. The drift gate, G2, the fast-tier budget and the consumer census all pass, with no cap, bound, exemption cap or timeout raised.
- P3. Every suite made faster reports the same rows and verdicts as before.
- P4. Each acknowledged growth is real new coverage, named before the numbers were seen.
- P5. The leg spread is recorded in the runbook.

**Cut List.**

- `--rows` split of the registry battery (P2): stubs plus stop at first FAIL already take it to about 300 s.
- `--rows` splits of `argv-bearer-sweep` and `pre-push-ratchet-lane` (P2): the first is not needed; a split does not help the 10% total check, only a speed-up does.
- A new exemption row for `test-all-infra-coverage-notice`: it is under the cap.
- A generator option that checks the event and commit of a `--timings-dir`: the checks run by hand in this PR and are written into ADR-240.

**What was measured.**

- *Branch dispatch runs are accepted.* Three existing dispatch runs on branches, fed to the generator with `--timings-dir`: every file `jobs=1`, 892/892 light and 4/4 heavy suites measured, 0 at floor. A `pull_request` run is not enough: 15 `--pr-gated` batteries decline unless touched, and draft pushes can skip the shards.
- *Consumers of the tables, run against fresh prices in a scratch clone:*

| Check | Result on fresh prices |
|---|---|
| `scripts-shard-manifest`, `test-all-weight-drift`, `regenerate-shard-manifest`, `scripts-shard-totality`, `ci-shard-totality-skip`, `test-pyramid-fixtures`, `ci-leg-balance-9232`, `pr-battery-gate-saving-9323`, `ci-oracle-lane`, `test-all-pr-battery-gate` | pass |
| `test-all-corpus-weight-budget` (G2) | red: registry battery 1114 s over its 961 s exemption cap |
| `test-all-fast-tier-budget` | red: three always-on labels over 10 s: `worktree-manager-bare` 26.5 s, `lint-workflow-errexit-capture` 10.8 s, `lint-shell-trace-credential-refusal-repo` 10.3 s |
| `workflow-consumer-suites --census-check` | red: 603 s over the 450 s budget (444 s on today's table) |

- *Prototypes.* All are in one patch, [speedups.patch](../specs/feat-one-shot-14478-full-shard-reprice/prototypes/speedups.patch) (21 files, +292/-139). It applies to HEAD. Row labels were compared before and after for every suite and are identical, apart from random temp paths.

| Suite | Fresh price | Expected in CI | Refused above | What was slow, and the change |
|---|---|---|---|---|
| `registry-gate-mutation-battery` | 1114 s | ~300 s | 600 s cap | Each of 78 mutants reruns a whole suite. Cheaper stubs (2.2-2.6x), and stop at the first FAIL |
| `argv-bearer-sweep` | 476 s | 120-190 s | 340 s | Three real `sleep 60/10/10` runs since #14073. Stub `sleep` and assert the waits; two per-line `grep` forks become bash matches |
| `git-data-birth-readiness-gate` | 243 s | ~115 s | 219 s | Four harness mutants each rerun the suite. Stop at the failure count the row requires |
| `ready-ratchet-lane-fence` | 192 s | ~105 s | 132 s | 86 s of waiting. Count polls instead of sleeping; share one enumeration |
| `pre-push-ratchet-lane` | 185 s | 150-165 s | 162 s | Copy a template repo; fake clock for three 7 s sleeps. May still trip |
| `infra-credentials-loader` | 116 s | ~78 s | 112 s | C YAML loader; 11 mutants name the one case that catches them |
| `pr-fanout-ledger` | 113 s | ~28 s | 61 s | C YAML loader (128 workflows parsed about 37 times) |
| `r2-state-move` | 95 s | ~78 s | 42 s | Precompile the fake `curl`; one `grep` per check. Will still trip |
| `git-data-root-token-census` | 61 s | ~12 s | 52 s | C YAML loader |
| `lint-encryption-posture` | 43 s | ~34 s | 36 s | Scan only the file that holds the mutation marker. May still trip |
| `worktree-manager-bare` | 26.5 s | ~9 s | 10 s (always-on) | One row reran the whole suite twice; reuse the counts |
| `verification-scaffold/generator` | 24 s | ~13 s | 19.7 s | Five setup-only installs skip the `gitleaks` scan |
| `lint-workflow-errexit-capture` | 10.8 s | ~5 s | 10 s (always-on) | C YAML loader |
| `lint-shell-trace-credential-refusal` | 10.3 s | ~6 s | 10 s (always-on) | Cheap string checks before regexes; 470 raw findings identical over 2,489 files |
| `git-data-wipe-wedge` | 38 s | ~17 s | census | C YAML loader (98 s to 42 s locally) |
| `lint-workflow-local-action-checkout` | 17 s | ~8 s | census | C YAML loader (43 s to 20 s locally) |
| `changed-path-readers` | 26 s | ~24 s | census | C YAML loader, small gain |

"Expected in CI" is the fresh median scaled by the local CPU or wall ratio. None of it ran on a runner. Modelled totals: light 16,733 s to about 15,950 s (about 1330 s per leg), heavy 2068 s to about 1270 s, census about 434 s of 450 s.

- *Registry battery verdicts.* With stubs only, and with stubs plus stop at first FAIL: 74 caught, 0 survived, 4 documented-unreachable of 78, and the per-label verdict lists are identical. One earlier run under load 45-60 scored E07 as caught because the suite hit its 300 s timeout; the faster suite moves that further away.
- *Runner speed is bimodal*, about 1.5-1.9x between runs, so the pricing window is fixed before its numbers are read.
- *A finding outside the ask:* row T-C4 of the `worktree-manager-bare` suite runs the real `cleanup_merged_worktrees` against the developer's `/tmp`. It can delete other sessions' task output files over 1 MB and kill runaway processes. The patch isolates it.

**Learnings that shaped this** (under `knowledge-base/project/learnings/`): `workflow-patterns/2026-10-31-shard-reprice-checkpoint-mechanics.md` (a full re-price reds the fast tier), `workflow-issues/2026-12-10-shard-rebalance-bimodal-window-and-incremental-merge-sync.md`, `workflow-issues/2026-10-03-a-manifest-priced-from-staged-runs-misses-a-suite-that-landed-after-them.md`, `performance-issues/2026-12-24-a-faster-restore-loop-dropped-the-missing-file-error.md` (keep the precondition error when making a loop faster), `workflow-patterns/2026-11-04-a-live-red-proof-has-no-free-baseline-and-my-record-claimed-evidence-before-it-existed.md` (dispatch runs the full battery).

**Conventions.** Regenerate the tables, never hand-merge them. Never raise a bound. External research, community discovery and functional overlap were skipped: this is an internal CI re-price with a runbook.

## Implementation Phases

### Phase 1: make the suites faster

1. `git fetch origin main && git merge origin/main`.
2. `git apply --index knowledge-base/project/specs/feat-one-shot-14478-full-shard-reprice/prototypes/speedups.patch`, then `git rm` the `prototypes/` directory. The patch holds no file-mode changes; check `git diff --cached --summary` shows none. If a hunk no longer applies, redo that change by hand from the table above.
3. Apply the review conditions the patch does not yet meet:
   - `infra-credentials.test.sh`: `unset R2_WORLD` at suite start, so the baseline runs every world.
   - `ready-ratchet-lane-fence.test.sh`: clear an inherited `RLF_ENUM` at the start of the driver, not in its mutant children.
   - `generator.test.sh`: the comment must cite `verification-scaffold/test/bite-proof.test.sh` as the owner of the secret-scan proof.
   - Tests for the tunnel waits already require `60 10 10`; keep that row.
4. Aim for a predicted CI price of 8.8 s or less for `worktree-manager-bare`. Its remaining cost is `git` start-up spread over 141 rows.
5. Run each changed suite once, two at a time, and compare its sorted row labels with `origin/main`. Then run `.claude/hooks/grep-q-pipe-guard.test.sh`, `plugins/soleur/test/fixture-relative-assert.test.sh`, `scripts/guard-vacuity-floor.test.sh` and `plugins/soleur/scripts/scan-ancestor-signal-helpers.test.sh` (all four passed on the prototype).
6. Produce the one-off proofs in the Guard Contract and paste them in the PR.

### Phase 2: one trial dispatch

1. Push, then `gh workflow run ci.yml -R jikig-ai/soleur --ref feat-one-shot-14478-full-shard-reprice`.
2. Download its timings and dry-run the generator. This run never enters the pricing window.
3. Confirm the expected prices, and that the runners have the C YAML loader: the fallback is silent, so `pr-fanout-ledger` staying near 113 s means it is missing.
4. If a suite outside the acknowledgement list is still refused, make it faster now and repeat the trial.

### Phase 3: freeze S and price

1. Merge `origin/main`, finish every suite edit, and commit the acknowledgement list to the runbook entry: `r2-state-move`, `pre-push-ratchet-lane`, `lint-encryption-posture`. Push. That commit is **S**. Push nothing else until the fifth run is dispatched, because `--ref <branch>` runs the branch head.
2. Dispatch five runs, writing down each run id. Keep one run going per workflow at a time:

```bash
gh workflow run ci.yml -R jikig-ai/soleur --ref feat-one-shot-14478-full-shard-reprice
# second lane, only when no other monitor dry run is running or pending (a third one cancels the pending one):
gh run list -R jikig-ai/soleur --workflow main-health-monitor.yml -L 5 --json databaseId,status,headBranch
gh workflow run main-health-monitor.yml -R jikig-ai/soleur --ref feat-one-shot-14478-full-shard-reprice -f dry_run=true
```

3. Check each run before looking at its prices. Head commit S, event `workflow_dispatch`, all 12 light and 3 heavy legs `success`, 15 timing artifacts:

```bash
gh api repos/jikig-ai/soleur/actions/runs/$RUN -q '[.head_sha,.event]|@tsv'
gh api "repos/jikig-ai/soleur/actions/runs/$RUN/jobs?per_page=100" --paginate \
  -q '.jobs[]|select(.name|test("^test-scripts"))|[.name,.conclusion]|@tsv'
gh run download $RUN -R jikig-ai/soleur -p 'suite-timings-scripts-*' -D "$W/r$RUN"
find "$W/r$RUN" -name suite-timings.tsv | wc -l     # 15
```

4. The window is the first five runs that qualify. Never drop one for being slow. Replace a failed run at most twice; if this PR's code caused the failure, fix it and start again with a new S.
5. `git fetch origin main && git merge origin/main`, then regenerate, refusal first:

```bash
DIRS=(--timings-dir "$W/r$R1" --timings-dir "$W/r$R2" --timings-dir "$W/r$R3" --timings-dir "$W/r$R4" --timings-dir "$W/r$R5")
python3 scripts/regenerate-shard-manifest.py --group heavy "${DIRS[@]}" --write
python3 scripts/regenerate-shard-manifest.py "${DIRS[@]}" --write      # save the refusal
python3 scripts/regenerate-shard-manifest.py "${DIRS[@]}" --allow-growth --write
```

Use `--allow-growth` only if every refused row is on the list of three. It acknowledges everything in the write, so one unlisted row, or a total over 10%, means: make that suite faster and take a new window. Both summaries must say `0 at floor`, except for suites that landed on main after S, which the commit message names.

6. After S this PR may change only tables, ledgers, census rows, always-on selection with its pins, and docs. Any other edit to a suite or the script it tests voids the window.

**Fallbacks.**

| If | Then |
|---|---|
| The runner pool is busy | One lane, or wait. Three qualifying runs is the minimum |
| Fewer than three runs qualify | Ship Phase 1 with `Ref #14478`, keep the issue and the registry exemption row, re-price later from merge-queue runs |
| #14682 or another table edit lands on main first | Take main's version of the tables (`git checkout origin/main -- <table>`), then rerun step 5 on the same runs. #14682's one-line change to `argv-bearer-sweep/05` does not void the window |
| Main adds a suite after S | It is priced at the floor; name it in the commit message |

### Phase 4: reconcile what reads the tables

1. Delete the `tests/scripts/registry-gate-mutation-battery` row from `scripts/suite-weight-exemptions.tsv` in the commit that carries its new price. G2 also fails on a row that is no longer needed. Leave the two infra rows alone.
2. Fast tier: if `worktree-manager-bare` still prices over 10 s, move it from `ALWAYS_ON_SUITES` to edge-selection, with declared edges for the worktree-manager files and the suite itself, a WITHDRAWN line in `scripts/always-on-justifications.tsv`, and updated count pins. If one of the two lints is still over, make it faster and take a new window.
3. Census: run `bash scripts/workflow-consumer-suites.sh --census-check`. If it is still over 450 s or over the 142 s wall limit, move the heaviest `live-tree` row that is not `--pr-gated` to `exclude` with `cost: <ms> ms, CI runs it`, one at a time. Update the old 147806 ms cost of `test-git-data-birth-readiness-gate.sh`. Return `lint-shell-trace-credential-refusal` to `census` if it fits.
4. Record `test-all-infra-coverage-notice`'s new price; nothing to fix.
5. Runbook: add a Measured history entry with S, the five run ids, both totals, per-leg predictions and spread, rows moved, each refused row with its reason, and the ledger changes. Correct the registry leg's time in Current topology.
6. Amend ADR-240 (below).
7. Run the consumers listed in the table above, plus G2, the fast tier and the census.

## Files to Edit

- `tests/scripts/test-registry-gate-mutation-battery.sh`
- `tests/scripts/test-registry-restore-from-ghcr.sh`
- `tests/scripts/test-registry-pull-path-health.sh`
- `tests/scripts/argv-bearer-sweep/01-controls-stages-2-4-s2a-backup.sh`
- `tests/scripts/argv-bearer-sweep/02-s2a-hmac.sh`
- `tests/scripts/argv-bearer-sweep/04-s3-workflow.sh`
- `tests/scripts/test-git-data-birth-readiness-gate.sh`
- `tests/scripts/test-git-data-root-token-census.sh`
- `tests/scripts/test-git-data-wipe-wedge.sh`
- `plugins/soleur/test/pr-fanout-ledger.test.sh`
- `plugins/soleur/test/r2-state-move.test.sh`
- `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`
- `plugins/soleur/test/changed-path-readers.test.sh`
- `plugins/soleur/test/worktree-manager-bare-in-dotgit-layout.test.sh`
- `plugins/soleur/skills/verification-scaffold/test/generator.test.sh`
- `.github/actions/infra-credentials/infra-credentials.test.sh`
- `scripts/pre-push-ratchet-lane.test.sh`
- `scripts/lint-encryption-posture.test.sh`
- `scripts/lint-shell-trace-credential-refusal.py`
- `scripts/lint-workflow-errexit-capture.py`
- `scripts/lint-workflow-local-action-checkout.py`
- `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, `scripts/suite-durations-heavy.tsv`, `scripts/suite-shard-legs-heavy.tsv` (generated)
- `scripts/suite-weight-exemptions.tsv`
- `scripts/workflow-consumer-census.tsv`
- `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`
- `knowledge-base/engineering/architecture/decisions/ADR-240-shard-assignment-is-checked-in-derived-data.md`
- Only if `worktree-manager-bare` is demoted: `scripts/lib/test-affected-paths.sh`, `scripts/always-on-justifications.tsv`, `scripts/test-all-affected.test.sh`, `scripts/test-affected-kb-consumers.baseline.txt`

## Files to Create

None. `prototypes/speedups.patch` is deleted in Phase 1.

## Open Code-Review Overlap

- #14169 (pin the PII allowlist at the `jq` call site in `r2-state-move.test.sh`). **Acknowledge:** a coverage change to a suite whose growth is being priced here; mixing the two would blur the row comparison.
- #14543 (deferred P3 findings on the serial pricing guard and its probe). **Acknowledge:** no generator code changes here.
- #8881 (closed-out notes of an older rebalance). **Acknowledge:** nothing to fold in.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-240. Today it describes pricing from green main or merge-queue runs. Add: a PR that changes suite cost may price from `workflow_dispatch` runs of one frozen commit of its own branch, at least three and normally five, under the checks of Phase 3. State that the generator does not enforce the commit or the event, so the commit message must carry S, the run ids and the generator's output. Rejected alternatives: pricing from merge-queue runs (old code), pricing from `pull_request` runs (gated batteries decline), re-pricing in a second PR after merge (the brief asks for one PR, and the legs would stay unbalanced in between).

### C4 views

No C4 impact. Checked in `model.c4`, `views.c4` and `spec.c4`: the people (founder, contributor, public reader, support user, beta contact, email sender), the external systems (including `github`, the only one CI runs on), the containers and data stores, and the access relationships between them. CI shard legs, suite prices and the test runner are not modelled, and this change adds no person, system, store or access path.

## Guard Contract

### Guard 1 — early-stop mutation verdicts

**Property.** A mutation battery that lets a mutant's suite stop early reports the same verdict for every mutant as one that lets it finish.

**Assembly.** Two places stop early. In the registry battery, `run_suite` is the only call that runs a mutant's suite, and `fail()` in `test-registry-pull-path-health.sh` and `test-registry-restore-from-ghcr.sh` is the only stop. In the birth-readiness suite, `mutate_suite` is the only call and `fail()` the only stop, disarmed by `_PROBING` during self-tests.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Make the stop in `fail()` exit 0 instead of 1 | RED: mutants report SURVIVED |
| 2 | Make `run_suite` return without running the suite | RED: every mutant survives, or the dispatch floor of 78 trips |
| 3 | Stop at the first `pass` as well as the first `fail` | RED: caught rows report SURVIVED |
| 4 | Drop the second of two failures a birth-readiness row requires (`SOLEUR_RUNG2_MUTANT_STOP_AT` fixed at 1) | RED: the row's required count is not reached |
| 5 | Remove `_PROBING` around the birth-readiness self-tests | RED: the mutant stops inside a self-test |

Must pass: an `expect_survive` mutant, which has no FAIL, still runs all 123 or 63 assertions. Harness row: an inherited `REGISTRY_SUITE_STOP_ON_FIRST_FAIL=1` in a normal run of either suite still exits non-zero on a failure. Proof for the PR: the per-label verdict lists with the flag on and off are identical (74/0/4 of 78). Anchor: the dispatch floor and the per-label list from `origin/main`.

### Guard 2 — tunnel verification waits

**Property.** `verify-tunnel-ingress-origin.sh` waits 60 s, then 10 s twice, on its success path.

**Assembly.** Every wait goes through the `sleep` command, which the suite's stub directory shadows for all `vt_run` rows. `v1-ok` reads the recorded list.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Change the script's `sleep 60` to `sleep 6` (done in the prototype) | RED on `v1-ok` |
| 2 | Delete the second `sleep 10` | RED on `v1-ok` |
| 3 | Add a fourth `sleep` after the first three | RED on `v1-ok` |
| 4 | Delete the stub's write to `sleeps`, so nothing is recorded | RED on `v1-ok`: the list is empty |

Must pass: a comment in the script that mentions another number of seconds. Before this change nothing checked the waits.

### Guard 3 — mutants that do less work

**Property.** A mutant row that skips repeated work still goes red for the defect it names, and green on the unmutated code.

**Assembly.** Four sites: `R2_WORLD` in `infra-credentials.test.sh`, `RLF_ENUM` and the `sleep` stub in `ready-ratchet-lane-fence.test.sh`, row M1 in `worktree-manager-bare-in-dotgit-layout.test.sh`, and `_make_mutated_overlay` in `lint-encryption-posture.test.sh`. There is no shared chokepoint, so each has its own row.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Misspell one row's `R2_WORLD` | RED: scored SURVIVED |
| 2 | Export `R2_WORLD=absent` before the suite starts | no effect: the baseline still runs every world |
| 3 | Remove the poll cap in the fence's wait loop (GU15) | RED: the stub kills the loop after 60 calls, and the count is wrong |
| 4 | Export a stale `RLF_ENUM` before the suite starts | no effect: the driver enumerates again |
| 5 | Really delete Case 23 from the worktree suite, once, and paste the output | RED: the assertion floor trips |
| 6 | Move the Case 23 counter lines so its count is 0 | RED: M1 requires a count above 0 |
| 7 | Rename an encryption-posture mutation marker so no file matches | RED: the overlay reports no matched file |

Must pass: the fence's unmutated wait records exactly 29 polls. Condition: `RLF_ENUM` is safe only while no fence mutant edits `test-all.sh`; say so in its comment.

### Guard 4 — shell-trace credential lint

**Property.** The lint reports the same findings as before the added early exits.

**Assembly.** `scripts/lint-shell-trace-credential-refusal.py`: `strip_comment`, `strip_trailing_comment`, `_curl_commands`, `check_rule_d` and `_heredoc_body_lines` each gain one cheap test before an existing regex.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Test for `"curl "` with a space instead of `"curl"` | RED in the lint's own suite |
| 2 | Test for `"<<-"` instead of `"<<"` | RED in the lint's own suite |
| 3 | Return early from `check_rule_d` after its first variable | RED: a second unpinned variable is missed |
| 4 | Make `main` scan no files | RED: the suite's file-count floor |

Must pass: a file whose only `curl` is inside a comment. If the suite does not already go red on rows 1 to 3, add the missing fixture. Proof for the PR: raw findings before and after are identical over the tracked tree (470 findings, 2,489 files in the prototype).

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. A wrong price makes one CI leg slow; a weakened test could later let a defect through.
- **If this leaks, the user's data is exposed via:** no path. No secret, customer data or production system is read or written.
- **Brand-survival threshold:** `none`
- `threshold: none, reason: the diff changes test suites, three repo-local lints and generated CI price tables; no shipped or deployed code path changes.`
- **Threshold decision (challengeable):** `none` rather than `aggregate pattern`, because every changed check keeps its rows and verdicts, proven before and after.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "a full regen (--write) of BOTH light and heavy lands" | Phase 3 | mapped |
| 2 | "G2 (scripts/test-all-corpus-weight-budget.test.sh) green" | Phase 4 step 7 | mapped |
| 3 | "#11679's exemption row reconciled" | Phase 4 step 1 | mapped |
| 4 | "the leg spread recorded in the runbook" | Phase 4 step 5 | mapped |
| 5 | "make suites faster or split them; --allow-growth only for growth that is real new coverage, each one recorded with its reason" | Phase 1, Phase 3 steps 1 and 5 | mapped |
| 6 | "Work out how one PR can land a correct full regen of both groups" | Phase 3 | mapped |
| 7 | "Plan for regenerate-never-hand-merge if it lands first" | Phase 3 fallbacks | mapped |
| 8 | "Every speed-up must keep each suite's coverage: same rows/assertions, with a count or tiling proof" | Phase 1 step 5, Guard Contract | mapped |
| 9 | "`test-all-infra-coverage-notice` is under 600 s" [issue #14478] | Phase 4 step 4 | mapped |
| 10 | "comment before and after numbers on #11556 using the commands in #14345" | Post-merge | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phases 1, 3 and 4 | asks 1-9 | asked |
| Phase 2 trial dispatch | — | inferred — justification: no speed-up has run on a CI runner, and a miss found after S costs a whole window |
| Fast-tier lints and `worktree-manager-bare` | — | inferred — justification: the fast-tier budget goes red on the re-priced tables, so ask 1 cannot land without it |
| Census rows, `git-data-wipe-wedge`, `changed-path-readers`, `lint-workflow-local-action-checkout` | — | inferred — justification: the census budget goes red on the re-priced tables |
| T-C4 isolation | — | inferred — justification: safety; the suite being edited deletes other sessions' files when run locally |
| ADR-240 amendment | — | inferred — justification: the ADR names the allowed price sources, and this PR uses a new one |

### Split Assessment

- Subsystems touched: 5 — `.github`, `knowledge-base`, `plugins/soleur`, `scripts`, `tests`
- Planned files: 29 (33 with the demotion) | Estimated changed lines: about 430 by hand, plus generated tables
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — speed-ups first, re-price second. Declined by the brief: "One PR for this issue only".

## Acceptance Criteria

### Pre-merge (PR)

- [ ] AC1. `python3 scripts/regenerate-shard-manifest.py` with the five recorded `--timings-dir` inputs and `--write` was run for both groups; both table headers name those runs, and both summaries say `0 at floor` apart from suites named in the commit message.
- [ ] AC2. Each pricing run has head commit S, event `workflow_dispatch`, 15 of 15 shard legs successful and `jobs=1` in every file. The PR body lists S and the run ids.
- [ ] AC3. `bash scripts/test-all-corpus-weight-budget.test.sh` passes, and `grep -c '^tests/scripts/registry-gate-mutation-battery' scripts/suite-weight-exemptions.tsv` prints 0.
- [ ] AC4. The saved refusal output names only rows among `r2-state-move`, `pre-push-ratchet-lane` and `lint-encryption-posture`, and the runbook gives each one's reason.
- [ ] AC5. `bash scripts/test-all-fast-tier-budget.test.sh` and `bash scripts/workflow-consumer-suites.sh --census-check` pass.
- [ ] AC6. `git diff origin/main` raises no cap, bound, timeout or exemption cap: `CORPUS_SUITE_CAP_MS`, `LOCAL_FAST_CAP_MS`, `LOCAL_FAST_TOTAL_CAP_MS`, `CENSUS_BUDGET_MS`, `CENSUS_WALL_MS`, `_suite_budget_ms`, `timeout 300`.
- [ ] AC7. For every suite in the table, the sorted row labels before and after are identical apart from temp paths, and no floor or expected count was lowered. The counts are in the PR body.
- [ ] AC8. Registry battery: 74 caught, 0 survived, 4 documented-unreachable, 78 dispatched, with per-label verdicts identical with the flag on and off.
- [ ] AC9. The one-off proofs in Guards 1 to 4 are in the PR body: the real deletion of Case 23, identical files installed with and without `gitleaks`, and identical raw findings from the shell-trace lint.
- [ ] AC10. `test-all-infra-coverage-notice` prices under 600000 ms with no exemption row.
- [ ] AC11. The runbook entry records per-leg predictions and the spread for both groups; ADR-240 carries the amendment; `prototypes/` is gone.
- [ ] AC12. The PR body has `Closes #14478`, `Ref #11556`, `Ref #14345`, `Ref #11679`, and the PR's own required checks are green.

### Post-merge

All of these run from the command line, by the agent that ships the PR.

- [ ] AC13. Comment on #11556 with before and after numbers from the two commands in #14345. Before: merge-queue `ci.yml`, 53 successful runs since 2026-12-23, p50 2427 s, p90 2978 s. After: at least five merge-queue runs that started after the merge, with the count stated. Tick an epic box only if that lever is fully done.
- [ ] AC14. `python3 scripts/regenerate-shard-manifest.py --drift-report` on the first five merge-queue runs. A price that misses is a new finding, not a reason to edit a row by hand.
- [ ] AC15. File the follow-up for 13 light and 2 heavy legs, with `Ref #11556`: same 15 runners, about 100 s less per light leg by the model (1362 s to 1257 s on the fresh table).

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled on seven questions on 2026-12-26: pricing source, registry battery, acknowledgement list, fast tier, census, coverage equivalence, and leg counts. The rulings and conditions are folded into the phases and the Guard Contract, and recorded in [decision-challenges.md](../specs/feat-one-shot-14478-full-shard-reprice/decision-challenges.md). No UI file is touched, so there is no Product/UX gate. No other domain is affected.

## Test Scenarios

- The generator refuses a window that includes a `jobs=2` file. Existing behaviour, covered by `regenerate-shard-manifest.test.sh`.
- The exemption row is kept after the battery drops under 600 s: G2 fails.
- PR #14682 lands between S and the regen: the tables are taken from main and regenerated, and its removed `fr-s2-probe` rows do not come back.

## Risks and Sharp Edges

- **The CI figures are inferred.** The trial dispatch in Phase 2 is there to find a miss before five runs are spent.
- **Time.** Each run takes 40 to 50 minutes. Five take about 2 to 2.5 hours on two lanes, about 4 on one, and they share the runner pool with the merge queue.
- **Two rows sit close to the line.** `pre-push-ratchet-lane` (150-165 s against 162) and `lint-encryption-posture` (34 s against 36) are on the list because their coverage grew: assertion floors 304 to 386 and 394 to 468. `r2-state-move` went from 1343 to 2893 in `b6a9003d69`. Check all three counts with `git log` before writing the reasons.
- **The shell-trace lint is a live security control.** Review that file as security code.
- **`cleanup_runaway_processes` is not covered by any test.** That gap was there before; note it in the PR.
- **Running the old `worktree-manager-bare` suite locally** deletes files outside its sandbox. Run it only after Phase 1 step 2.
- **A full `/tmp`** broke several runs during planning. Check `df -h /tmp` before running suites in parallel.
- **File modes.** Some prototype files lost their executable bit in scratch. The committed patch has no mode lines; keep it that way.
- A plan whose `## User-Brand Impact` section is empty or has no threshold fails `deepen-plan` Phase 4.6.
