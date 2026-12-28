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

## Enhancement Summary

Deepened on 2026-12-26 with four review agents (test design, architecture, security, simplicity). They changed the plan as follows:

1. **Two lost checks restored.** `worktree-manager-bare` row M1 now runs the suite's real ending, not a copy of the floor block. In `generator`, the secret-scan-only install keeps `gitleaks`.
2. **The patch is smaller:** 20 files, +169/-63. `R2_WORLD`, `RLF_ENUM`, the birth-readiness code move, the rewritten fake-server helpers in `r2-state-move`, and `changed-path-readers` are gone. Every suite the cuts touch was run again and passes.
3. **The regenerate step can no longer acknowledge an unlisted suite.** `--allow-growth` runs only if a check on the saved refusal passes.
4. **Guard rows that could not go red** were removed or given the fixture they need.
5. **The shell-trace lint is unchanged in what it finds:** no difference over about 288,700 mutated scripts and 36 hand-made ones.

## Overview


The committed suite prices are from 2026-12-14. Eleven light suites have since grown past the ADR-312 drift gate, the heavy group is over its total, and a full re-price is refused. So the 12 light legs are packed on wrong prices, and the slowest leg decides how long a merge-queue run takes.

Most of that growth is waste, not coverage. The largest case: `argv-bearer-sweep` really sleeps 240 s per run. This plan makes the grown suites faster, prices the branch's own code from its own dispatch runs, and lands a full regeneration of both groups.

Replaying nine merge-queue runs on the new packing puts the slowest light leg's suite time at a median 1458 s, against 2045 s today. That is about 590 s less, of which about 390 s comes from rebalancing alone. The suite savings in that replay are inferred from local CPU ratios, not measured on a runner, and it used the patch before review trimmed it (under 1% difference in total).

This does not reach the 300 s target of #14345. It is one step.

**Terms.**

- *Price:* a suite's committed time in `scripts/suite-durations*.tsv`. *Floor price:* the 1.7 s given to a suite with no measurement.
- *Light and heavy legs:* the 12 and 3 parallel CI jobs that run the script suites. The *leg spread* is the slowest leg minus the fastest.
- *Drift gate* (ADR-312): refuses a regeneration if a suite is over 1.5x its old price and more than 10 s slower, or if a group's total grows over 10%. `--allow-growth` accepts everything it refused in that write.
- *G2:* `scripts/test-all-corpus-weight-budget.test.sh`; no suite may be priced over 600 s without an exemption row.
- *Fast tier:* the always-on suites, at most 10 s each. *Consumer census:* the suites that read workflow files, at most 450 s together.
- *`--pr-gated`:* a suite that a pull request runs only if it touches that suite's files.
- *S:* the one frozen commit that all pricing runs use.

## Research Insights

**Premise validation (2026-12-25/26).** #14478, #11556, #14345, #11679 and #14252 are open; no PR closes #14478. PR #14682 is an open draft with conflicts; it edits both light tables, `scripts/workflow-consumer-census.tsv` and one line of `tests/scripts/argv-bearer-sweep/05-s4-through-guard2-row12.sh`. The issue's list is stale in three ways:

- 11 light rows are refused, not 6. `lint-orphan-test-suites-mutations-b` is no longer one of them.
- `scripts/test-all-infra-coverage-notice` measures about 194 s, so its 600 s breach is gone.
- Two checks the issue does not name also go red on fresh prices: the fast-tier budget and the consumer census (below).

**Property List.**

- P1. Both groups' committed prices come from serial runs of the code that lands, with no suite at the floor price.
- P2. The drift gate, G2, the fast-tier budget and the consumer census all pass, with no cap, bound, exemption cap or timeout raised.
- P3. Every suite made faster reports the same rows and verdicts as before.
- P4. Each acknowledged growth is real new coverage, on a list committed before the pricing runs.
- P5. The leg spread is recorded in the runbook.

**Cut List.**

- `--rows` split of the registry battery (P2): stubs plus stop at first FAIL already take it to about 300 s.
- `--rows` splits of `argv-bearer-sweep` and `pre-push-ratchet-lane` (P2): not needed. A split adds set-up cost to each part and removes no work; the speed-ups remove the work.
- A new exemption row for `test-all-infra-coverage-notice`: it is under the cap.
- Cut after review, because no check needs them: `R2_WORLD` in `infra-credentials` (no gain over the C YAML loader: 118 against 128 CPU s locally, 342 before), `RLF_ENUM` in the fence, the birth-readiness code move, `changed-path-readers` (2 s), and the `any_needle` and `urllib` rewrites in `r2-state-move`.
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

- *Prototypes.* All are in one patch, `prototypes/speedups.patch` (removed once applied; it is in commit `81204c8f18`) (20 files, +169/-63). It applies to HEAD. Row labels were compared before and after for every suite and are identical, apart from random temp paths and hashes; Phase 1 repeats that for the trimmed patch.

| Suite | Fresh price | Expected in CI | Refused above | What was slow, and the change |
|---|---|---|---|---|
| `registry-gate-mutation-battery` | 1114 s | ~300 s | 600 s cap | Each of 78 mutants reruns a whole suite. Cheaper stubs (2.2-2.6x), and stop at the first FAIL |
| `argv-bearer-sweep` | 476 s | 120-190 s | 340 s | Three real `sleep 60/10/10` runs since #14073. Stub `sleep` and assert the waits; two per-line `grep` forks become bash matches |
| `git-data-birth-readiness-gate` | 243 s | ~170 s | 219 s | Four harness mutants each rerun the suite. Stop at the first FAIL |
| `ready-ratchet-lane-fence` | 192 s | ~106 s | 132 s | 86 s of waiting. Count polls instead of sleeping |
| `pre-push-ratchet-lane` | 185 s | 150-165 s | 162 s | Copy a template repo; fake clock for three 7 s sleeps. May still trip |
| `infra-credentials-loader` | 116 s | 40-80 s | 112 s | C YAML loader |
| `pr-fanout-ledger` | 113 s | ~28 s | 61 s | C YAML loader (128 workflows parsed about 37 times) |
| `r2-state-move` | 95 s | 55-80 s | 42 s | Compile the fake `curl` once per suite, not once per request. Will still trip |
| `git-data-root-token-census` | 61 s | ~12 s | 52 s | C YAML loader |
| `lint-encryption-posture` | 43 s | ~34 s | 36 s | Scan only the file that holds the mutation marker. May still trip |
| `worktree-manager-bare` | 26.5 s | ~9 s | 10 s (always-on) | One row reran the whole suite twice; reuse the counts and run only the real ending |
| `verification-scaffold/generator` | 24 s | ~15 s | 19.7 s | Four setup-only installs skip the `gitleaks` scan |
| `lint-workflow-errexit-capture` | 10.8 s | ~5 s | 10 s (always-on) | C YAML loader |
| `lint-shell-trace-credential-refusal-repo` | 10.3 s | ~6 s | 10 s (always-on) | Three cheap string checks before regexes; same output on the whole tree |
| `git-data-wipe-wedge` | 38 s | ~17 s | census | C YAML loader (98 s to 42 s locally) |
| `lint-workflow-local-action-checkout` | 17 s | ~8 s | census | C YAML loader (43 s to 20 s locally) |

"Expected in CI" is the fresh median scaled by the local CPU or wall ratio. None of it ran on a runner. Modelled totals: light 16,733 s to about 16,000 s (a mean of about 1335 s per leg; the 1458 s in the Overview is the slowest leg), heavy 2068 s to about 1270 s, census about 436 s of 450 s.

- *Registry battery verdicts.* With stubs only, and with stubs plus stop at first FAIL: 74 caught, 0 survived, 4 documented-unreachable of 78, and the per-label verdict lists are identical. One earlier run under load 45-60 scored E07 as caught because the suite hit its 300 s timeout; the faster suite moves that further away.
- *Runner speed is bimodal*, about 1.5-1.9x between runs, so the pricing window is fixed before its numbers are read.
- *A finding outside the ask:* row T-C4 of the `worktree-manager-bare` suite runs the real `cleanup_merged_worktrees` against the developer's `/tmp`. It can delete other sessions' task output files over 1 MB and kill runaway processes. The patch isolates it.

**Learnings that shaped this** (under `knowledge-base/project/learnings/`): `workflow-patterns/2026-10-31-shard-reprice-checkpoint-mechanics.md` (a full re-price reds the fast tier), `workflow-issues/2026-12-10-shard-rebalance-bimodal-window-and-incremental-merge-sync.md`, `workflow-issues/2026-10-03-a-manifest-priced-from-staged-runs-misses-a-suite-that-landed-after-them.md`, `performance-issues/2026-12-24-a-faster-restore-loop-dropped-the-missing-file-error.md` (keep the precondition error when making a loop faster), `workflow-patterns/2026-11-04-a-live-red-proof-has-no-free-baseline-and-my-record-claimed-evidence-before-it-existed.md` (dispatch runs the full battery).

**Conventions.** Regenerate the tables, never hand-merge them. Never raise a bound. External research, community discovery and functional overlap were skipped: this is an internal CI re-price with a runbook.

## Implementation Phases

### Phase 1: make the suites faster

1. `git fetch origin main && git merge origin/main`.
2. `git apply --index knowledge-base/project/specs/feat-one-shot-14478-full-shard-reprice/prototypes/speedups.patch`, then `git rm` the `prototypes/` directory. The patch holds no file-mode changes; check `git diff --cached --summary` shows none. If a hunk no longer applies, redo that change by hand from the table above.
3. In `scripts/lint-shell-trace-credential-refusal.test.sh`, add the two fixtures Guard 4 needs.
4. Commit the acknowledgement list to the runbook entry: `r2-state-move`, `pre-push-ratchet-lane`, `lint-encryption-posture`. It is fixed from here on.
5. Run each changed suite once, two at a time, and compare its sorted row labels with `origin/main`. Then run `.claude/hooks/grep-q-pipe-guard.test.sh`, `plugins/soleur/test/fixture-relative-assert.test.sh`, `scripts/guard-vacuity-floor.test.sh` and `plugins/soleur/scripts/scan-ancestor-signal-helpers.test.sh` (all four passed on the prototype).
6. Produce the one-off proofs in the Guard Contract and paste them in the PR.

### Phase 2: one trial dispatch

1. Push, then `gh workflow run ci.yml -R jikig-ai/soleur --ref feat-one-shot-14478-full-shard-reprice`.
2. Download its timings and dry-run the generator. This run never enters the pricing window.
3. Confirm the expected prices, and that the runners have the C YAML loader: the fallback is silent, so `pr-fanout-ledger` staying near 113 s means it is missing.
4. If a suite outside the acknowledgement list is still refused, make it faster now and repeat the trial.

**Changed 2026-12-27 (ruling R8).** Trial 3 refused seven unlisted suites mostly because their legs drew slow runners. So eight suites that sit just under their refusal lines are made faster before S, without a fourth trial, and the window in Phase 3 is nine runs instead of five. The reasons and numbers are in `decision-challenges.md` (R8) and `phase-1-checks.md`.

### Phase 3: freeze S and price

1. Merge `origin/main`, finish every suite edit and push. That commit is **S**. Keep the PR a draft with auto-merge off until Phase 4 is pushed. Push nothing else until nine runs have qualified, because `--ref <branch>` runs the branch head and a replacement run must still be S.
2. Write "window = 9" in `phase-1-checks.md` before the first dispatch (it is in the commit that is S or an earlier one). Dispatch nine runs, writing down each run id. Keep one run going per workflow at a time:

```bash
gh workflow run ci.yml -R jikig-ai/soleur --ref feat-one-shot-14478-full-shard-reprice
# second lane, only when no other monitor dry run is running or pending (a third run cancels the pending one, in either workflow):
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

4. The window is the first nine runs that qualify, all of them used. Never drop one for being slow. Do not run the generator or read a suite price until the window is closed. Replace failed runs at most four times in total; if this PR's code caused the failure, fix it and start again with a new S. The window is never extended because of a refusal.
5. Merge main and commit the merge, because the drift gate compares with `git merge-base HEAD origin/main`. Then regenerate in one shell call, refusal first:

```bash
W=<download dir>; DIRS=()
for r in <the qualifying run ids>; do DIRS+=(--timings-dir "$W/r$r"); done
LISTED="'(plugins/soleur/test/r2-state-move\.test\.sh|scripts/pre-push-ratchet-lane|scripts/lint-encryption-posture)':"
undo() { git checkout HEAD -- scripts/suite-durations.tsv scripts/suite-shard-legs.tsv scripts/suite-durations-heavy.tsv scripts/suite-shard-legs-heavy.tsv; exit 1; }
python3 scripts/regenerate-shard-manifest.py --group heavy "${DIRS[@]}" --write || undo
python3 scripts/regenerate-shard-manifest.py "${DIRS[@]}" --write 2>"$W/light-refusal.txt"; rc=$?
cat "$W/light-refusal.txt"
if [ "$rc" -eq 2 ] && grep -q 'weight drift refusal' "$W/light-refusal.txt" &&
   ! grep -E 'per-suite drift|total measured weight' "$W/light-refusal.txt" | grep -qvE "$LISTED"; then
  python3 scripts/regenerate-shard-manifest.py "${DIRS[@]}" --allow-growth --write || undo
elif [ "$rc" -ne 0 ]; then undo
fi
```

The check on the refusal was tried on today's timings: it stops on the eight refused rows and passes on the three listed ones. A refused `--write` left the tables untouched. The heavy write never gets `--allow-growth`; no heavy suite is on the list. An unlisted row, or a total over 10%, means: no extra run, no dropped run and no acknowledgement. Make that suite faster, with any other suite whose cost corrected for leg speed is over 0.85 of its line, and take a new S and a new nine-run window. If a second window is voided too, ask for a new ruling with that data. If main lowered a suite's committed price after S and that alone causes the refusal, ask for a ruling as well. Both summaries must say `0 at floor`, except for suites that landed on main after S, which the commit message names.

6. After S this PR may change only tables, ledgers, census rows, always-on selection with its pins, declared edges and the cases its own list suite needs, and docs (the full rule is ADR-240, "After S"). Any other edit by this PR to a suite or the script it tests voids the window. A suite that main changes after S keeps its price from S: that is accepted, listed in the commit message, and the same lag every re-price has.

**Fallbacks.**

| If | Then |
|---|---|
| The runner pool is busy | One lane, or wait. The window may be closed at five to eight qualifying runs, all used, if that is decided and written down before any price is read |
| Fewer than five runs qualify | Ship Phase 1 with `Ref #14478`, keep the issue and the registry exemption row, re-price later from merge-queue runs |
| #14682 or another table edit lands on main first (common: 41 commits touched the light table since 2026-12-14) | Take main's version of the tables (`git checkout origin/main -- <table>`), `git add` them, `git commit --no-edit`, then rerun step 5 on the same runs. Repeat until merged. #14682's one-line change to `argv-bearer-sweep/05` does not void the window |
| Main adds a suite after S | It is priced at the floor; name it in the commit message. That holds for an `estimate` row from main too. If the suite is known to be slow, take a new S that has it, because the legs are packed with the floor |

### Phase 4: reconcile what reads the tables

1. Delete the `tests/scripts/registry-gate-mutation-battery` row from `scripts/suite-weight-exemptions.tsv` in the commit that carries its new price. G2 also fails on a row that is no longer needed. Leave the two infra rows alone.
2. Fast tier: if `worktree-manager-bare` still prices over 10 s, move it from `ALWAYS_ON_SUITES` to edge-selection, with declared edges for the worktree-manager files and the suite itself, a WITHDRAWN line in `scripts/always-on-justifications.tsv`, and updated count pins. If one of the two lints is still over, make it faster and take a new window.
3. Census: run `bash scripts/workflow-consumer-suites.sh --census-check`. If it is still over 450 s or over the 142 s wall limit, move the heaviest `live-tree` row that is not `--pr-gated` to `exclude` with `cost: <ms> ms, CI runs it`, one at a time. Never move `pr-fanout-ledger.test.sh`: row L1 of `workflow-consumer-suites.test.sh` requires it.
4. Runbook: add a Measured history entry with S, all nine run ids, both totals, per-leg predictions and spread, rows moved, each refused row with its reason, and the ledger changes. For each listed row give both factors, growth in assertions and growth in price, so a reader can see what coverage does not explain. Correct the "Heavy legs" list in Current topology: with the registry battery at about 300 s, `battery-tag-authorship-mutations` probably moves to leg 1.
5. Amend ADR-240 (below).
6. Run the consumers listed in the table above, plus G2, the fast tier, the census, and these further readers of the tables: `scripts/workflow-consumer-suites.test.sh`, `scripts/pre-push-ratchet-lane.test.sh`, `plugins/soleur/test/main-health-monitor-workflow.test.sh`, `scripts/followthroughs/debug-probe-residue-budget-13882.test.sh`, `scripts/followthroughs/registry-clientip-alert-7530.test.sh`, and `plugins/soleur/test/scripts-shard-totality-mutations.sh` (its CI job does not block a merge, so read its result).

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
- `plugins/soleur/test/worktree-manager-bare-in-dotgit-layout.test.sh`
- `plugins/soleur/skills/verification-scaffold/test/generator.test.sh`
- `.github/actions/infra-credentials/infra-credentials.test.sh`
- `scripts/pre-push-ratchet-lane.test.sh`
- `scripts/lint-encryption-posture.test.sh`
- `scripts/lint-shell-trace-credential-refusal.py`, `scripts/lint-shell-trace-credential-refusal.test.sh`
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

Amend ADR-240. Today it describes pricing from green main or merge-queue runs. Add: a PR that changes suite cost may price from `workflow_dispatch` runs of one frozen commit of its own branch, a number fixed before the first dispatch (nine here, never fewer than five), under the checks of Phase 3. State that the generator does not enforce the commit or the event, so the commit message must carry S, the run ids and the generator's output. Rejected alternatives: pricing from merge-queue runs (old code), pricing from `pull_request` runs (gated batteries decline), re-pricing in a second PR after merge (the brief asks for one PR, and the legs would stay unbalanced in between).

### C4 views

No C4 impact. Checked in `model.c4`, `views.c4` and `spec.c4`: the people (founder, contributor, public reader, support user, beta contact, email sender), the external systems (including `github`, the only one CI runs on), the containers and data stores, and the access relationships between them. CI shard legs, suite prices and the test runner are not modelled, and this change adds no person, system, store or access path.

## Guard Contract

### Guard 1 — early-stop mutation verdicts

**Property.** A mutation battery that lets a mutant's suite stop early reports the same verdict for every mutant as one that lets it finish.

**Assembly.** Four places stop early. In the registry battery, `run_suite` is the only call that runs a mutant's suite, and `fail()` in `test-registry-pull-path-health.sh` and `test-registry-restore-from-ghcr.sh` is the only stop. In the birth-readiness suite, `mutate_suite` is the only call and `fail()` the only stop, disarmed by `_PROBING` during self-tests. In `apply-delivery-gap-follower.test.sh`, `job.sh` runs the mutants with `ADG_FAIL_FAST=1` and `fail()` is the stop; the pristine controls in `ctl.sh` run under the same flag. In `test-bastion-host-replace-workflow.sh`, `STOP_AT` ends a row at the check it asks for and `SKIP_TO` skips the steps before it.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Make the stop in `fail()` exit 0 instead of 1 | RED: mutants report SURVIVED |
| 2 | Make `run_suite` return without running the suite | RED: every mutant reports SURVIVED |
| 3 | Stop with exit 0 at the first `pass` as well | RED: caught rows report SURVIVED |
| 4 | Remove `_PROBING` around the birth-readiness self-tests | RED: the mutant stops inside a self-test, before its own row |
| 5 | Arm `ADG_FAIL_FAST` before the follower suite's helper controls | RED: the pristine controls stop there too (added after review; without the flag in `ctl.sh` all 27 mutants read as caught) |

Must pass: a mutant that is expected to survive has no FAIL, so its suite runs to the end; read the assertion counts (123 restore, 63 pull-path) from its log. An inherited `REGISTRY_SUITE_STOP_ON_FIRST_FAIL=1` in a normal run of either suite still exits non-zero on a failure. Proof for the PR: the per-label verdict lists with the flag on and off are identical (74/0/4 of 78). Anchor: the dispatch floor and the per-label list from `origin/main`.

Accepted change: a birth-readiness mutant that records one failure and then aborts used to fail its row for lack of a summary line; it now passes. The follower suite has the same change: such a mutant was ERROR and is now CAUGHT.

### Guard 2 — tunnel verification waits

**Property.** `verify-tunnel-ingress-origin.sh` waits 60 s, then 10 s twice, on its success path.

**Assembly.** `argv-bearer-sweep` runs this script in its `vt_run` rows. Every wait goes through the `sleep` command, which the suite's stub directory shadows for all of them. `v1-ok` reads the recorded list.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Change the script's `sleep 60` to `sleep 6` (done in the prototype) | RED on `v1-ok` |
| 2 | Skip the wait after the second read as well (`-eq 3` to `-ge 2`) | RED on `v1-ok` |
| 3 | Add a fourth `sleep` after the first three | RED on `v1-ok` |
| 4 | Delete the stub's write to `sleeps`, so nothing is recorded | RED on `v1-ok`: the list is empty |

Must pass: a comment in the script that mentions another number of seconds. Before this change nothing checked the waits.

### Guard 3 — mutants that do less work

**Property.** A mutant row that skips repeated work still goes red for the defect it names, and green on the unmutated code.

**Assembly.** Four sites: the `sleep` stub in `ready-ratchet-lane-fence.test.sh`, row M1 in `worktree-manager-bare-in-dotgit-layout.test.sh`, `_make_mutated_overlay` in `lint-encryption-posture.test.sh`, and `run_gen_setup` in `generator.test.sh`. There is no shared chokepoint, so each has its own row. Mutant rows also do less work in the parts of `cloudflare-readonly`, the bastion `SKIP_TO`, the `image-cve-verdict` batch, `_slim_copy` in `no-tofu-ssh-mutation`, the early return for a met reason in `operator-agent-runnable`, and `a27_clock` in `pre-push-ratchet-lane`; each row is protected by a control under the same reduction or by naming the row that must fail (the `cloudflare-readonly` parts use the second). Results are also reused: the caches (`cf-account-migration-scope`, `test_lint_ratchet.py`) key on every input they read, `trio-baseline-census` runs only its unedited scanner from bytecode built in the same run, and the shared fixture templates are checksummed at the end of their suite, as `phase-1-checks.md` lists.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the poll cap in the fence's wait loop | RED on row GU15: the stub kills the loop after 60 calls, and the count is wrong |
| 2 | Wrap the assertion floor of the worktree suite in `if false` | RED on M1 (done in the prototype; by reading, the version before review would have passed) |
| 3 | Move the Case 23 counter lines so its count is 0 | RED: M1 requires a count above 0 |
| 4 | Really delete Case 23 from the worktree suite, once, and paste the output | RED: the assertion floor trips |
| 5 | Rename an encryption-posture mutation marker so no file matches | RED: the overlay reports no matched file |
| 6 | Make the secret-scan hook need a file that only another guard writes | RED on `neverci`, which installs secret-scan alone and keeps `gitleaks` |

Must pass: the fence's unmutated wait records exactly 29 polls, and an install with and without `gitleaks` on the path writes identical files.

### Guard 4 — shell-trace credential lint

**Property.** The lint reports the same findings as before the added early exits.

**Assembly.** `scripts/lint-shell-trace-credential-refusal.py`: `strip_trailing_comment`, `_curl_commands` and `_heredoc_body_lines` each gain one cheap string test before an existing regex. Each tests for text the regex cannot match without.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Test for `"curl "` with a space instead of `"curl"` | RED on a new fixture: `curl` followed by a tab |
| 2 | Test for `"<<-"` instead of `"<<"` | RED on a new fixture: a plain `<<EOF` heredoc whose body holds the text of a finding |
| 3 | Test for `" #"` instead of `"#"` | RED on an existing or new fixture: a comment after a tab |
| 4 | Make `main` scan no files | RED: the suite's file-count floor |

Must pass: a file whose only `curl` is inside a comment. No fixture covers rows 1 and 2 today, so both are added. Proof for the PR: the lint's output on the whole tree is byte-identical before and after.

## Observability

No running service changes. The signal is the predicted and measured leg time.

```yaml
liveness_signal:
  what: "the weekly ci-shard-balance-watch and wallclock-p90-watch reports on merge-queue legs"
  cadence: weekly
  alert_target: "GitHub issue opened by the watch workflow"
  configured_in: scripts/watch-shard-balance-11564.sh, scripts/watch-wallclock-p90-11774.sh
error_reporting:
  destination: "the CI job log; G2, the fast-tier budget and the consumer census fail the required test check"
  fail_loud: "regenerate-shard-manifest.py exits 2 and names each refused row"
failure_modes:
  - mode: "a suite grows again past 1.5x its price"
    detection: "drift gate on the next regeneration, and the weekly balance watch"
    alert_route: "watch issue"
  - mode: "a sped-up suite is slower on runners than predicted"
    detection: "--drift-report on the first five merge-queue runs (AC14)"
    alert_route: "comment on #11556"
logs:
  where: "suite-timings-scripts-* artifacts of each ci.yml run"
  retention: "the repository's artifact retention"
discoverability_test:
  command: python3 scripts/regenerate-shard-manifest.py --durations scripts/suite-durations.tsv
  expected_output: "spread:"
```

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
| 2 | "G2 (scripts/test-all-corpus-weight-budget.test.sh) green" | Phase 4 step 6 | mapped |
| 3 | "#11679's exemption row reconciled" | Phase 4 step 1 | mapped |
| 4 | "the leg spread recorded in the runbook" | Phase 4 step 4 | mapped |
| 5 | "make suites faster or split them; --allow-growth only for growth that is real new coverage, each one recorded with its reason" | Phase 1, Phase 3 step 5 | mapped |
| 6 | "Work out how one PR can land a correct full regen of both groups" | Phase 3 | mapped |
| 7 | "Plan for regenerate-never-hand-merge if it lands first" | Phase 3 fallbacks | mapped |
| 8 | "Every speed-up must keep each suite's coverage: same rows/assertions, with a count or tiling proof" | Phase 1 step 5, Guard Contract | mapped |
| 9 | "`test-all-infra-coverage-notice` is under 600 s" [issue #14478] | AC10 | mapped |
| 10 | "comment before and after numbers on #11556 using the commands in #14345" | Post-merge | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phases 1, 3 and 4 | asks 1-9 | asked |
| Phase 2 trial dispatch | — | inferred — justification: no speed-up has run on a CI runner, and a miss found after S costs a whole window |
| Fast-tier lints and `worktree-manager-bare` | — | inferred — justification: the fast-tier budget goes red on the re-priced tables, so ask 1 cannot land without it |
| Census rows, `git-data-wipe-wedge`, `lint-workflow-local-action-checkout` | — | inferred — justification: the census budget goes red on the re-priced tables |
| T-C4 isolation | — | inferred — justification: safety; the suite being edited deletes other sessions' files when run locally |
| ADR-240 amendment | — | inferred — justification: the ADR names the allowed price sources, and this PR uses a new one |

### Split Assessment

- Subsystems touched: 5 — `.github`, `knowledge-base`, `plugins/soleur`, `scripts`, `tests`
- Planned files: 29 (33 with the demotion) | Estimated changed lines: about 250 by hand, plus generated tables
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — speed-ups first, re-price second. Declined by the brief: "One PR for this issue only".

## Acceptance Criteria

### Pre-merge (PR)

- [x] AC1. `python3 scripts/regenerate-shard-manifest.py` with the qualifying runs as `--timings-dir` inputs (nine; at least five) and `--write` was run for both groups; both table headers name those runs, and both summaries say `0 at floor` apart from suites named in the commit message.
- [x] AC2. Each pricing run has head commit S, event `workflow_dispatch`, 15 of 15 shard legs successful and `jobs=1` in every file. The PR body lists S and the run ids.
- [x] AC3. `bash scripts/test-all-corpus-weight-budget.test.sh` passes, and `grep -c '^tests/scripts/registry-gate-mutation-battery' scripts/suite-weight-exemptions.tsv` prints 0.
- [x] AC4. The saved refusal output, pasted in the PR body, names only rows among `r2-state-move`, `pre-push-ratchet-lane` and `lint-encryption-posture`, and the runbook gives each one's reason.
- [x] AC5. `bash scripts/test-all-fast-tier-budget.test.sh` and `bash scripts/workflow-consumer-suites.sh --census-check` pass.
- [x] AC6. `git diff origin/main` raises no cap, bound, timeout or exemption cap: `CORPUS_SUITE_CAP_MS`, `LOCAL_FAST_CAP_MS`, `LOCAL_FAST_TOTAL_CAP_MS`, `CENSUS_BUDGET_MS`, `CENSUS_WALL_MS`, `_suite_budget_ms`, `timeout 300`.
- [x] AC7. For every suite in the table, the sorted row labels before and after are identical apart from temp paths, and no floor or expected count was lowered. The counts are in the PR body.
- [x] AC8. Registry battery: 74 caught, 0 survived, 4 documented-unreachable, 78 dispatched, with per-label verdicts identical with the flag on and off.
- [x] AC9. The one-off proofs in Guards 1 to 4 are in the PR body: the real deletion of Case 23, the same files installed with and without `gitleaks`, and byte-identical output from the shell-trace lint.
- [x] AC10. `test-all-infra-coverage-notice` prices under 600000 ms with no exemption row.
- [x] AC11. The runbook entry records per-leg predictions and the spread for both groups; ADR-240 carries the amendment; `prototypes/` is gone.
- [ ] AC12. The PR body has `Closes #14478`, `Ref #11556`, `Ref #14345`, `Ref #11679`, and the PR's own required checks are green.

### Post-merge

All of these run from the command line, by the agent that ships the PR.

- [ ] AC13. Comment on #11556 with before and after numbers from the two commands in #14345. Before: merge-queue `ci.yml`, 53 successful runs since 2026-12-23, p50 2427 s, p90 2978 s. After: at least five merge-queue runs that started after the merge, with the count stated. Tick an epic box only if that lever is fully done.
- [ ] AC14. `python3 scripts/regenerate-shard-manifest.py --drift-report` on the first five merge-queue runs. A price that misses is a new finding, not a reason to edit a row by hand.
- [ ] AC15. File the follow-up for 13 light and 2 heavy legs, with `Ref #11556`: same 15 runners, about 100 s less per light leg by the model (a mean of 1335 s to 1230 s).

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled on seven questions on 2026-12-26: pricing source, registry battery, acknowledgement list, fast tier, census, coverage equivalence, and leg counts. The rulings and conditions are folded into the phases and the Guard Contract, and recorded in [decision-challenges.md](../specs/feat-one-shot-14478-full-shard-reprice/decision-challenges.md). No UI file is touched, so there is no Product/UX gate. No other domain is affected.

## Test Scenarios

The Guard Contract holds the scenarios for the changed suites. The generator's own behaviour is covered by `plugins/soleur/test/regenerate-shard-manifest.test.sh`, which passes on fresh tables (239 of 239).

## Risks and Sharp Edges

- **Time.** Each run takes 40 to 50 minutes. Five take about 2 to 2.5 hours on two lanes, about 4 on one, and they share the runner pool with the merge queue.
- **Two rows sit close to the line.** `pre-push-ratchet-lane` (150-165 s against 162) and `lint-encryption-posture` (34 s against 36) are on the list because their coverage grew: assertion floors 304 to 386 and 394 to 468. The floor of `r2-state-move` went from 1343 to 2893 in `b6a9003d69`. All three were checked in git. They explain 1.27x, 1.19x and 2.15x of growth, less than the 1.7x, 1.8x and 3.4x in price; the speed-ups are meant to remove the rest.
- **The shell-trace lint is a live security control.** Review that file as security code. The security review found nothing it stops catching.
- **The C YAML loader differs in rare cases.** It accepts a tab after a colon, reads an empty `!` tag as an empty string, and rejects `{a:}`. All 142 YAML files under `.github` load the same in both. Mention it in the PR.
- **T-C4 was the only test that ran `cleanup_claude_tmp` and `cleanup_runaway_processes`**, by accident and against the real machine. After the isolation nothing runs them. Note it in the PR.
- **Running the old `worktree-manager-bare` suite locally** deletes files outside its sandbox. Run it only after Phase 1 step 2.
- **A full `/tmp`** broke several runs during planning. Check `df -h /tmp` before running suites in parallel.
