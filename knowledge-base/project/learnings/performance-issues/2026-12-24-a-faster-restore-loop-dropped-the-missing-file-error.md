---
title: A faster restore loop dropped the missing-file error
date: 2026-12-24
category: performance-issues
tags: [mutation-testing, bash, cp, per-suite-bound, infra-validation]
symptoms: ["rc=124 at 720 s with no failed assertion", "deploy-script-tests leg 1/4 red on main and on unrelated PRs"]
module: apps/web-platform/infra
component: testing_framework
problem_type: performance_issue
root_cause: per_case_process_and_scan_cost
severity: medium
---

# Learning: a faster restore loop dropped the missing-file error

## Problem

`web-host-provisioner-parity-mutation.test.sh` (#14278) ran out of its 720 s bound on slow runners with
no failed assertion. Normal passes took 423 to 580 s. The bound could not be raised (it ratchets), and
no case could be dropped.

## Solution

Make each case cheaper instead of moving the bound or splitting the matrix:

- The guard's `written_by()` skips a line that contains none of the tokens its arms look for.
- The battery's `restore()` copies its file list with one `cp` instead of one `cp` per file: about 5 ms
  against 189 ms, and it runs twice per case.

First CI run on leg 1/4 (run 51557484823): 269 s, every case kept.

## Key Insight

A loop that runs `cp "$src/$f" "$dst/$f" || exit 2` does two jobs: it copies, and it proves that each named
file exists. The first rewrite, `cp -R "$PRISTINE/." "$SANDBOX/"`, kept only the first job. With a file
missing from the pristine copy it returned 0 and left the previous case's mutation in place, so the next
case would have been judged on the wrong tree. The suite stayed green, because no case removes a pristine
file. Three review seats found it.

`(cd "$PRISTINE" && cp --parents -t "$SANDBOX" -- "${FILES[@]}")` is as fast and still fails on a missing
file, naming it. Batch the processes and keep the list.

The same question applies to the filter line. A speed-only filter in front of several match arms needs one
control per spelling the arms accept. The `${CFG}` spelling had none, so a filter that forgot it would have
passed; `control-E` covers it now.

## Session Errors

1. **The first `restore()` rewrite was silent on a missing file (P2).** Recovery: explicit list with
   `cp --parents`; missing and unreadable files both exit 2 when driven alone. **Prevention:** before
   batching a loop, list what its per-item exit status proved, then drive that failure on the new form.
2. **The first control-E proof printed nothing.** The sandbox had no git repository. Recovery: `git init`
   there, then rerun. **Prevention:** read no output as "did not run"; run the unmutated control first.
3. **Assumed `control-E` counted towards the mutation floor of 98.** Recovery: read the code; green rows
   are not counted. **Prevention:** read a floor's counter before planning to change the floor.
4. **The affected-test gate was started twice and stopped, because the tree changed.** Recovery: started
   again on the final code. **Prevention:** start the gate after the last fix round.
5. **Commands were refused while commits were unpushed.** Recovery: push, then rerun. **Prevention:**
   already hook-enforced; push in its own call.
6. **The review record said 14 raw P3 where the seat files held 13.** Recovery: corrected after the
   verification pass. **Prevention:** sum the seats' own verdict lines instead of counting by hand.

## Related

- `knowledge-base/project/learnings/2026-10-18-a-bound-sized-from-one-contended-sample-was-1-12x-not-1-35x.md`: why the bound was 720 s.
- #13055: the battery's TERM trap resumes after cleanup (separate, still open).
