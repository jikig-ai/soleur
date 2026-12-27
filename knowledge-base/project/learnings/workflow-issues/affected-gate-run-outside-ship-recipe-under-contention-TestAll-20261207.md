---
module: test-all affected gate
date: 2026-12-07
problem_type: workflow_issue
component: testing_framework
symptoms:
  - "scripts/test-all.sh --affected killed by Claude Code's low-memory reaper during scripts/lint-orphan-test-suites"
  - "re-run in a foreground Bash call exceeded the 600s tool timeout and was moved to the background"
root_cause: missing_workflow_step
severity: low
tags: [test-all, capacity, contention, affected-gate, ci-as-gate]
synced_to: [review]
---

# The affected gate was run by hand, outside ship's contention recipe

## Problem

PR #13657 (a markdown-only diff) owed a lead-run `scripts/test-all.sh --affected` before its fix-round
review trailer. The first run was killed by the low-memory reaper. The resume ran it again as a plain
foreground Bash call: it passed the 600 s tool timeout and moved to the background, while
`bash scripts/test-all.sh --capacity` had already printed
`CAPACITY_CONTENDED reason=sibling_runs,sibling_suites measured_runs=3 … memavail_mb=5924`.
The owner stopped it ("rely on CI instead"). The partial log had 1699 passing lines and no failure except the
expected self-test negative controls.

## Solution

Recorded the owner's ruling as a `- ci-is-the-gate: <words>` token under `## Operator Constraints` in the
branch's `session-state.md`, emitted the fix-round trailer, and let CI's full battery at ready carry the test
evidence. The token is what turns contention into a recorded decision: `battery-owed.sh --token-only` reads it
and exits 42, and `plugins/soleur/scripts/gate-or-skip.sh` (the token-aware front door review's lead gate
already calls) then prints `AFFECTED_GATE_SKIPPED reason=operator-ci-is-the-gate` instead of running the gate. The reader looks only at the live `specs/<branch>/session-state.md`; ship's
Phase 6.45 archival moves that file, so after archival the token no longer applies and the gate runs.

`battery-refusal-wait.sh` was the wrong mechanism for this case. It runs only after an rc=4 sibling refusal,
and an `--affected` run is not refused unless it degraded to the full battery (`AFFECTED_FALLBACK`): it
queues on the lock and ends with its own verdict, rc 6 (`AFFECTED_GATE_BUDGET_DEFERRED`, "CI authoritative")
among them. Its own exit 42 means "budget elapsed, sibling still
running", a separate contract from the token reader's 42.

## Key Insight

Running the affected gate outside `soleur:ship` (a resume brief that says "run test-all --affected next")
loses ship's detached handling: the foreground call is bound by the tool timeout and the reaper. Wherever the
gate runs, launch `gate-or-skip.sh` detached with an rc file (`setsid nohup … ; echo $? > "$RCF"`) so it
honours a `ci-is-the-gate` token and a reap or an rc 6 deferral lands in the rc file, not in a lost tool call.

## Session Errors

1. **Markdownlint code-span trailing space in plan/tasks.md (planning phase).** Recovery: fixed before commit. **Prevention:** run markdownlint on plan artifacts before committing them (the pre-commit hook already does).
2. **Affected gate killed by the low-memory reaper (prior session).** Recovery: deferred, then replaced by CI. **Prevention:** launch the gate detached per ship Phase 4's rc-file recipe so a reap is read from the rc file, not lost with the tool call.
3. **Affected gate re-run hit the 600 s Bash timeout under `CAPACITY_CONTENDED`.** Recovery: owner ruled to rely on CI's full battery at ready; recorded in session-state.md. **Prevention:** run the gate through `gate-or-skip.sh` detached; when the owner rules CI the gate, record the `ci-is-the-gate` token so the wrapper skips the run on the record.
4. **Redirect into the session scratchpad failed: the directory did not exist yet.** Recovery: `mkdir -p` first. **Prevention:** create the scratchpad path in the same call that first writes to it.
5. **Monitor hook blocked a self-matching `pgrep -f` watcher.** Recovery: dropped the watcher; already hook-enforced. **Prevention:** wait on an rc file or `plugins/soleur/scripts/lib/proc.sh`, never `pgrep -f`.
6. **Stop hook flagged a closing promise with no stated pause.** Recovery: waited in-turn and ended with a `Paused:` line; already hook-enforced. **Prevention:** end a wait with `Paused: <what>`, never "I'll pick up".

## See also

- `plugins/soleur/scripts/gate-or-skip.sh`
- `plugins/soleur/skills/ship/references/affected-gate-contract.md`
- `plugins/soleur/skills/ship/references/battery-refusal-wait.md` (rc=4 refusals only)
- `plugins/soleur/skills/ship/references/detached-battery-verdict.md`
