---
title: A follow-through retirement is a one-row re-price plus a footprint census
date: 2026-12-21
category: workflow-patterns
module: scripts/followthroughs, ADR-242 shard manifest
tags: [follow-through, adr-242, suite-durations, shard-legs, probe-retirement]
issues: ["#13881", "#14159", "#14478", "#14506", "#14342"]
---

# Learning: retiring a satisfied follow-through probe

## Problem

The #13881 probe reported its condition met: `tests/scripts/no-tofu-ssh-mutation` had a merge_group median
of 39252 ms, but `scripts/suite-durations.tsv` still priced it at 337702 ms. The probe printed two remedies.
One was `--runs 5 --write`, a full regeneration, which #14478 blocks while it is open.

## Solution

The PR #14474 shape, a second time (PR #14502):

1. Commit A retires the probe through its whole footprint. That means the `.sh` and `.test.sh` files, the
   `run_suite` line and its `# #N:` comment in `scripts/test-all.sh`, and the probe's rows in both TSVs.
   Remove the rows with `regenerate-shard-manifest.py --incremental --write`, never by hand.
2. Commit B re-prices one row, following the runbook section "Re-price one row from merge_group medians".
   Put the run ids and the generator's step 3 and 4 output (`0 moved`, `already in parity`) in the commit
   message. Do not repack the legs.
3. Run a census: `git grep -n <probe-name> HEAD` must show only dated or archived records.
4. Remove the `follow-through` and `needs-attention` labels before `gh pr ready`. Put `Closes #N` in the body.

## Key Insight

Every consumer of the two TSVs derives its numbers from the live tables, so a one-row re-price breaks no
pinned literal. The code-quality seat checked about 40 consumers. What drifts is the prose around the edit:
the plan quoted a leg range whose upper bound was read before the probe row was removed (PAT-1). A plan's
"do not reuse 39252" also read as a contradiction once the re-measured median came back as the same 39252
(PAT-2). Write down the work-time measurement's result, not only the instruction to take it.

## Session Errors

1. **`plugins/soleur/test/pr-overlap-preflight.test.sh` red on SC2209 under ShellCheck 0.12, in an untouched
   file.** Recovery: confirmed the finding pre-existed via `git log` on the file; filed #14506.
   **Prevention:** when a consumer suite goes red, check `git diff origin/main...HEAD -- <failing file>`
   first. An empty diff means the failure is pre-existing: file it, do not fix it inline.
2. **`scripts/test-all-affected.test.sh` rc=137: its tmp dir vanished under host load.** Recovery: re-ran it
   with its own TMPDIR, 257/257. **Prevention:** a 137 with a missing `failures.log` is an environment kill,
   not a defect. Re-run it in isolation once before triage.
3. **`gh issue create` was refused twice by hooks.** The first refusal was for a `$B` variable used as the
   `--body-file`; the second was for a body with no consequence line or `meta/machinery` label. Recovery:
   wrote the body with the Write tool to an absolute path and added the label. **Prevention:** write the
   issue body to a literal absolute path first, with User-Impact/Fix-Size lines or `meta/machinery`.
4. **The local full battery hit its wall-clock budget (rc=6, `AFFECTED_GATE_BUDGET_EXPIRED` at 2400 s).** It
   had passed 337 suites with 0 failures. A runner-changed diff falls back to selecting all suites.
   Recovery: treated rc=6 as not-a-pass and deferred to CI `test`, per the affected-gate contract.
   **Prevention:** on a `scripts/test-all.sh` diff, expect the full-battery fallback and plan on CI as the
   verdict.
5. **The gate watch expired after 30 minutes with no event.** Its filter matched only completion. Recovery:
   re-armed it with per-failure lines as well. **Prevention:** a long-battery Monitor emits on every
   `rc!=0` line as well as on completion.
6. **The seat-liveness sweep printed `crash` for all 7 seats, though each returned a full report.** Already
   tracked as #14342. **Prevention:** read seat verdicts from the reports, and the sweep line only as a
   liveness hint.
7. **The session reached 10 automatic compactions.** Recovery: carried state through `session-state.md` and
   the scratchpad. **Prevention:** start a fresh session per issue when a `/soleur:go` brief chains two
   one-shots.

## Tags

category: workflow-patterns
module: scripts/followthroughs
