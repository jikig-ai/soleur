---
title: Deleting a finished probe deleted the only tests of the library it used
date: 2026-12-24
module: scripts/regenerate-shard-manifest.py
problem_type: test_failure
component: testing_framework
symptoms:
  - "A one-off probe and its suite are deleted, every remaining suite stays green, and two results of a live library function are untested"
  - "A replacement test passes because the program crashed, not because it refused"
  - "Comments still name the deleted probe as a caller"
root_cause: missing_workflow_step
resolution_type: test_fix
severity: medium
tags: [follow-through, deletion, coverage, ci-sharding, ab-measurement, review]
issues: ["#14252", "#14581", "#14615", "#13330"]
synced_to: [plan]
---

# Learning: a probe's suite can be the only test of the library it borrows

## Problem

`scripts/followthroughs/serial-source-ready-14252.sh` was a one-off readiness probe for #14252. It imported
`qualifying_runs` from `scripts/regenerate-shard-manifest.py` instead of copying the rule. Once it had given its
verdict, the plan ordered it and its suite deleted. The deletion list was complete for registrations: the runner, the
affected paths, two shard tables and the workflow census.

It did not ask what the deleted suite was testing. Every remaining suite was green after the deletion, but two results
of `qualifying_runs` had lost their only test: an empty list, and a list shorter than requested. The deleted suite saw
them only through the probe. No gate reports lost coverage, because a deleted test cannot fail.

The search for a replacement showed a second gap. When the shards are repriced with
`--workflow main-health-monitor.yml`, how the command line handles those two results had never been tested in any suite:

- with no qualifying run it must exit 2 and write nothing;
- with a short window it must price the runs that qualify and warn `only 1/2 requested`.

## Solution

Two RM11 rows in `plugins/soleur/test/regenerate-shard-manifest.test.sh` now run the command line with an empty and
with a short window, so they cover both gaps. The first draft of the empty-window row was satisfied by a crash. The
final row requires all three facts:

```bash
[[ "$_rm_rc" -eq 2 ]] \
  && grep -qF 'no qualifying main-health-monitor.yml runs for --group light' "$FRM/m3-err.txt" \
  && [[ "$(cat "$FRM/m3-durations.tsv")" == SENTINEL && ! -e "$FRM/m3-manifest.tsv" ]]
```

Two mutants in a sandbox, one per row, each turned exactly one new row red. The suite's floor also moved from 208 to
239, the number of cases that really run.

## Key Insight

When a consumer is deleted together with its suite, list the shared functions that suite reached, and check that each
branch it drove is driven somewhere else. Do this before deleting: afterwards the evidence is only in git history.
A registration sweep answers "what still names this file?". It cannot answer "what did only this file check?".

## The measurement behind the deletion

The deletion followed a failed attempt to run `test-scripts` two suites at a time (#14581). Two points carry over to
the next attempt:

- **A frozen branch does not freeze `main`.** Series 1 passed all four gates and still could not decide the change:
  `main` came into conflict with the branch, and #14350 had moved 8 suites off one leg. The plan had fixed its
  re-measurement rule before any data existed, so rejecting a passing series was not a judgement call.
- **Fix a known flake before a reliability gate that counts it.** `tests/scripts/scratch-residue` (#13330) was first
  seen red in a serial leg, then went red in two `W=2` runs and failed the gate. The counts are too small to show that
  running two at a time makes it more frequent. (#13330 was fixed before the second attempt, which gave no verdict: ADR-238,
  amendment of 2026-12-25.)

## Session Errors

1. **Series 1 was superseded after 10 runs.** Recovery: both arms were measured again, as the plan required.
   **Prevention:** keep the re-measurement rule in the plan, and start a series soon after merging `main`.
2. **The deletion dropped library coverage.** Recovery: two new rows. **Prevention:** the plan rule added with this
   learning.
3. **The first replacement test passed on a crash.** Recovery: it now checks the exit code, the message and the
   untouched files. **Prevention:** run a mutant against every new refusal test before trusting it.
4. **Comments still said probes import the library, and one hid the live reader of the drift report** (the weekly
   `shard-balance-watch.yml`). Recovery: comments corrected over two review rounds. **Prevention:** search for callers
   of the function, not only for the name of the deleted file.
5. **The ADR paragraph left out series 1 and blurred two balance limits** (a change of 0.15 and a ratio of 1.30).
   Recovery: rewritten. **Prevention:** check a summary line by line against the measurement file it summarizes.
6. **A runbook date was a day early.** Recovery: fixed before the push. **Prevention:** take the date from `date -u`
   when writing it; the session had crossed midnight.
7. **A consumer suite was killed from outside (rc=137) and showed 5 failures.** Recovery: a full re-run passed 32 of
   32. **Prevention:** already covered: a killed run is no verdict.
8. **A `cd` moved the shell into the main checkout, so some checks read the wrong tree.** Recovery: they were re-run in
   the worktree. **Prevention:** absolute paths, and print `pwd` with any result that will be quoted.
9. **Hooks refused a push joined to other commands, and process searches that match their own command line.** Recovery:
   push alone; `list_runs` from `plugins/soleur/scripts/lib/proc.sh`. **Prevention:** already enforced by hooks.
10. **The GitHub hourly API limit was hit once, and reboots cleared `/tmp`.** Recovery: waited, and re-downloaded the
    evidence. **Prevention:** keep evidence in the run folder, not in `/tmp`.
11. **Planning: a noise script ran too long, and the full deepen-plan sweep was skipped.** Recovery: a smaller script,
    three reviewers and two CTO rulings. **Prevention:** none needed beyond recording it, as was done.
12. **The first draft of this learning said a weekly job uses the two paths.** No scheduled job does. The committed text
    then said the deleted suite had tested the command line, which it never ran. Recovery: a search for callers before
    saving, and a fix in review. **Prevention:** run the command that would disprove a claim before writing it.

## Related

- `knowledge-base/project/learnings/2026-12-22-a-census-measured-before-the-last-test-landed-and-a-greedy-pool-placed-in-arrival-order.md`
- `knowledge-base/project/learnings/2026-12-16-ci-parallel-shards-env-allowlist-sigpipe-and-bimodal-leg8.md`
