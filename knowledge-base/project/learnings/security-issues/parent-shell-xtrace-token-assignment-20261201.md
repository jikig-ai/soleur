---
title: 'Parent-Shell Xtrace Leaks Token Assignments Before Script Guards'
date: 2026-12-01
category: engineering
tags: [security, credentials, xtrace, github-token, documentation]
symptoms: [Copyable probe command expanded GH_TOKEN before the target script could refuse xtrace]
module: CI
component: wallclock-p90-probe
problem_type: security_issue
resolution_type: documentation_fix
root_cause: unsafe_copyable_command
severity: medium
---

# Parent-Shell Xtrace Leaks Token Assignments Before Script Guards

## Problem

The wallclock probe correctly refuses to run under xtrace because it handles a live GitHub token, but the copyable invocation documented in the planning artifacts was:

```bash
GH_TOKEN="$(gh auth token)" bash scripts/watch-wallclock-p90-11774.sh --print-report --dry-run
```

That guard fires too late. If the parent shell already has `set -x` enabled, the parent xtraces the expanded assignment before `bash` starts the probe. The secret can therefore appear in terminal or transcript logs even though the script itself exits 78 under xtrace.

## Solution

Document and use an xtrace-disabling subshell so expansion happens only after tracing is disabled:

```bash
( set +x; GH_TOKEN="$(gh auth token)" bash scripts/watch-wallclock-p90-11774.sh --print-report --dry-run )
```

A dummy-shell check showed the subshell form emits only `+ set +x`, not the token assignment. The PR artifacts and PR body were updated to this form.

## Key Insight

A script-level xtrace refusal protects only the process the script controls. It cannot protect expansion performed by the parent shell before launch. Any copyable command that embeds `TOKEN="$(cmd minting-a-secret)"` must first disable xtrace in the same shell context, or must avoid inline secret expansion entirely.

## Session Errors

1. **The unsafe invocation was inherited from a sibling wallclock reseed artifact.** It matched the archived tenant-bound precedent, but that precedent predated scrutiny of the parent-shell expansion boundary. Recovery: review flagged it and the current artifacts were rewritten. **Prevention:** when copying credential-bearing commands from prior plans, test the exact public command under `set -x` with a dummy secret before committing it.
2. **The first PR-body repair snippet had a Python quoting syntax error, and the shell continued because the command chain did not enable `set -e`.** The failed edit was therefore easy to miss until the verification step ran. Recovery: reran with `set -euo pipefail`, corrected the quoting, and verified the live PR body. **Prevention:** use `set -euo pipefail` for multi-step repair commands and verify the final external state, not just local file content.
3. **Two review seats appeared long-running after the compaction restart, so replacement seats were spawned before the original seats later completed.** Recovery: the originals eventually returned enough coverage; the durable diff file still made the recovery path reproducible. **Prevention:** treat background subagent IDs as volatile across compaction; write the review diff to a durable scratch file before spawning so replacement seats can resume without reconstructing state.
4. **A `ps | grep` diagnostic was denied by the self-matching-pipeline hook.** This was the hook working as designed, not a defect. **Prevention:** use the hook's suggested ownership-aware process helpers or exact argv-slot matching when process inspection is actually needed.
5. **`scripts/test-all.sh --print-selection` did not return while sibling `test-all --affected` runs from other worktrees were active.** Process ownership inspection showed those runs belonged to different feature worktrees, so they were left alone; only this session's print-selection process was stopped. **Prevention:** before treating a test-runner wait as a local hang, inspect the owning worktree of each matching process and do not kill another session's gate.

## Prevention

For credential-bearing copyable commands, prefer either no inline secret expansion or this shape:

```bash
( set +x; SECRET="$(mint-or-read-secret)" command-that-needs-secret )
```

Then test with a dummy secret under `set -x`. A green script-level guard is not evidence that the documented invocation is safe.
