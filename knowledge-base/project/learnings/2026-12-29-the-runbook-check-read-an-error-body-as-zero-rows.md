---
title: The runbook check read an error body as zero rows
date: 2026-12-29
category: logic-errors
module: bastion replace guard, bastion-host.md
tags: [runbook, jq, fail-open, tunnel-connector, guard]
issue: '#13918'
pr: '#14902'
---

# Learning: The runbook check read an error body as zero rows

## Problem

`bastion-host.md` gained a read-only check that must print `SHOWN` before a person may power the bastion off. It counts Sentry rows and treats zero rows for the
live connector id as proof that no bastion ever sent it. It counted with `.data | length`.

When Sentry answers with an error, the body is JSON without `data` (the offline stub used `{"detail":"rate limited"}`; Sentry's real error body was not read). In
jq, `null | length` is `0`, and `jq -e` exits 0 for `0`. The pipeline had no `pipefail`, so the reader's own failure was lost as well. A failed read printed
`SHOWN` in exactly one case: the read for the live id failed while the reads before it succeeded, so the control count was above zero and the live count was the
error body's zero. When the control read failed too, its count was zero as well and the check printed `NOT SHOWN` (measured 2026-12-29 with a stub that fails one
read at a time, on the current block with the old counting put back). The act it allows can cut `deploy.`, `ssh.` and `registry.` when web-2's connector is not the live one.

The same PR held the class a second time, in the guard: a connector entry with one live and one cut connection kept the cut one's id, so one live connector could
count as two.

## Solution

- `set -o pipefail` is the first line of the block, and both counts use `.data | arrays | length`. On an error body jq then prints nothing and exits non-zero.
- The block was run three ways: live with web-2's id (`SHOWN`), live with the bastion's id (`NOT SHOWN`), and offline with a stub that returns an error body
  (`NOT SHOWN`; the old form printed `SHOWN` on the same stub).
- The guard drops cut connections inside an entry, and rows F8-65 to F8-70 with their mutants hold it.

## Key Insight

A check whose good answer is **zero** must first prove that the thing it counted exists. "No rows" and "no answer" are the same number unless the type is tested.
A command in a runbook that allows a production act is a guard, and it needs the same three runs as a guard: the good case, the bad case and the failed read.
Four seats of the first fix round found this; until then nobody had run the failed read.

## Session Errors

1. **The 90-day check printed `SHOWN` on an error body.** Recovery: type check and `pipefail`. **Prevention:** the bullet in `plan-sharp-edges.md` beside the
   runbook-fence rule.
2. **A cut connection inside a serving entry counted as live.** Recovery: the filter works on connections, not only on entries. **Prevention:** mutants G4-M36 to M39.
3. **Suites with a time limit failed under load, and a selection preview passed its 200 s limit.** Recovery: background runs with an exit-code line in the log.
   **Prevention:** read `/proc/loadavg` first; a missing exit-code line is no verdict.
4. **A hook refused commands while commits were unpushed.** Recovery: the secret scan and the push, each in its own call. **Prevention:** push right after the
   review attestations, before the next phase starts.
5. **A new test row left out two arguments of the guard.** Recovery: the suite failed on it. **Prevention:** run the suite after each batch of rows.
6. **The plan row F8-40a was folded into F8-40b and the plan did not say so.** Recovery: found by comparing the plan's row names with the suite's log.
   **Prevention:** make that comparison before ticking "holds every row".
7. **Copying documents into the sandbox failed; it holds no `knowledge-base/`.** Recovery: only code files are needed there. **Prevention:** copy the files that the
   suite reads.
8. **`run_at` was not read from a live Cloudflare answer.** Recovery: the guard refuses without it and logs it. **Prevention:** the first `plan_only` run must show it.

## Tags

category: logic-errors
module: bastion replace guard
