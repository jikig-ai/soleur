---
module: System
date: 2026-12-26
problem_type: test_failure
component: testing_framework
symptoms:
  - "infra-config-verify.test.sh and infra-config-repush-mutation.test.sh go red together, at random, in one CI shard"
  - "only rows #7104 I3 and I3b fail, and a rerun passes"
root_cause: test_isolation
resolution_type: test_fix
severity: medium
issue: 12867
pr: 14729
tags: [race, tmp, shared-state, ci-shard, mutation-testing, defaults]
synced_to: [work, git-history-analyzer]
---

# A suite inherited the script's fixed /tmp default and raced its own copy

## Problem

`infra-config-verify.sh` writes the polled response to a path the caller can override:

```bash
STATUS_RESPONSE="${INFRA_CONFIG_STATUS_RESPONSE:-/tmp/infra-config-status-response.txt}"
```

The fixed default is on purpose: production reads that file. In `infra-config-verify.test.sh`, every drive set a private path except rows I3 and I3b, which inherited the default.

Alone, the suite passed. But `infra-config-repush-mutation.test.sh` runs the same suite again, and `run-registered-suites.sh` can overlap the two in one shard. In Infra Validation run 51852781341 (shard 4/4) the mutation suite ran from 0 to 403 s and the verify suite started at 369 s. Each overwrote the other's file, and both went red on I3. That kept PR #14398 red from 2026-12-25 and looked like a fault in that PR.

## Solution

1. One private default for the whole suite, so a new drive is safe without its author doing anything:

   ```bash
   export INFRA_CONFIG_STATUS_RESPONSE="$I_TMP/status-default.json"
   ```

2. Row I14. The curl stub logs every path it is told to write, and the last row fails unless each one is a file directly in the run's own temp directory. An empty log is its own failure.

The script's default is unchanged.

The race was reproduced before the fix by a loop that truncates the shared file while the suite runs: 54 passed, 2 failed, exactly I3 and I3b. With the fix and the same loop: 57 passed, 0 failed.

## Key Insight

An override with a fixed default is safe in production and shared state in a test. Setting it per row protects only the rows whose author remembered. Set it once for the suite, and let the stub report the path that was really used.

Two suites that fail together on the same row, one of which runs the other, point to a shared file before they point to the change under test.

## Session Errors

1. **A review seat twice reported right merge times as wrong.** It compared them with git's commit dates. For PRs that go through the merge queue, the commit on `main` carries the time the PR was queued: #14398 was queued at 10:09:42Z and merged at 10:53:12Z, and five PRs differed by 40 minutes to 2 hours. Recovery: read `mergedAt` from GitHub. **Prevention:** a bullet in the `git-history-analyzer` agent.
2. **Two ledger rows were rewritten for a state another session reversed within hours.** They described the bastion as the jump holder; #14398 then moved the holder back to web-1. Recovery: the rows were restored to `main`'s text, and the third row was worded to hold for either value. **Prevention:** word a record about a value that can be switched so that it is true for both settings, and re-read the value on `main` before each push.
3. **The first version of I14 stopped the suite instead of failing a row.** `awk` on a missing log exits 2. Recovery: test the log with `-s` first. **Prevention:** drive a new guard row with its input absent, not only with a bad value.
4. **The local affected gate did not pass.** `tests/scripts/scratch-residue` went red because its leaf `sh-ship-unpushed` hit a 240 s limit on a loaded host, and the runner then reached its own 40-minute limit. The leaf was still passing its rows when it was stopped. Recovery: the suite was rerun by itself, with the same result; the leaf run alone then passed, 279 of 279 rows in 145 s. CI is the deciding run. **Prevention:** tracked in #14644.
5. **Commands were refused by the unpushed-commits hook** when their text mentioned merging, although they only read files. Recovery: scan for secrets and push first. **Prevention:** already enforced by the hook; push right after the review trailers are committed.
6. **Review counts were reported wrong once** ("five P2s" when there were six), and one finding was listed both as fixed and as left open. Recovery: a fresh reviewer found it and the records were corrected. **Prevention:** count from the seat reports, not from memory.
7. **A search over the whole session transcript was too slow** and was stopped. **Prevention:** one-off; search by a fixed string and a line range.

## Related

- `knowledge-base/project/learnings/test-failures/2026-06-05-shared-migrations-dir-fixture-race-fix-producer-side-temp-dir.md`: the same class with a repository folder as the shared state.
- `knowledge-base/project/learnings/2026-12-24-a-new-marker-was-red-only-in-a-suite-i-had-not-picked-and-a-reviewer-left-a-file-at-a-fixed-tmp-path.md`: a test that hard-codes a `/tmp` path, broken by a leftover file.
