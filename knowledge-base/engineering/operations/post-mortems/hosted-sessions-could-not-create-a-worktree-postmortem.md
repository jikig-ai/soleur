---
title: "Hosted sessions could not create a worktree"
date: 2026-12-24
incident_pr: 14575
incident_window: "2026-12-23T13:16:06Z → 2026-12-24T05:18:58Z"
recovery_at: "2026-12-24T05:18:58Z"
suspected_change: "PR #14575 (#14419), merge commit 8fd0813cb2"
brand_survival_threshold: single-user incident
status: resolved
triggers: []
art_33_triggered: false
art_34_triggered: false
art_33_deadline: "n/a — availability outage, no personal-data breach"
---

## Actor key

- `agent`: Claude Code did this autonomously (no operator ack required).
- `agent-with-ack`: Claude Code did this after the operator confirmed it.
- `human`: the operator did this directly.

# Incident Overview

For 16 hours, a hosted session that started feature work could not create its worktree. The worktree script stopped with an error before it ran the requested command. No data was lost or exposed: it stopped before any step that creates, changes or deletes a worktree, a branch or a user's file, and it printed only an error. That follows from the code; production logs were not read.

## Status

resolved

## Symptom

Every command of `worktree-manager.sh` ended in the hosted sandbox with `line 1098: /dev/fd/63: No such file or directory`. The skills that begin with a worktree (`soleur:go`, `soleur:work`, `soleur:one-shot`) could not start their work there.

## Incident Timeline

- **Start time (first affected release live):** 2026-12-23T13:16:06Z
- **End time (recovered):** 2026-12-24T05:18:58Z
- **Duration (MTTR):** 16h2m

| Actor | Time (UTC) | Action |
|---|---|---|
| agent | 2026-12-23T12:59:25Z | PR #14575 merged. |
| agent | 2026-12-23T13:16:06Z | `web-v0.477.1` live on the first host, on both by 13:16:58Z. |
| agent | 2026-12-23T20:34:36Z | Issue #14608 filed. A test of the CLI upgrade (#14551) had run the script in a copy of the production sandbox. |
| agent | 2026-12-24T04:59:26Z | PR #14610 merged. |
| agent | 2026-12-24T05:18:58Z | `web-v0.478.7` verified on both hosts. |

## Participants and Systems Involved

Operator (single founder), Claude Code. The web platform's hosted sessions and the Soleur plugin they use.

## Detection (+ MTTD)

- **How detected:** manual, by a test for another change.
- **MTTD (mean time to detect):** Unknown (external/manual report). The issue was filed 7h18m after the start.

## Triggered by

system: a release.

## Root-cause hypothesis (triage)

| Hypothesis | Supporting evidence | Disconfirming evidence | Status |
|---|---|---|---|
| The script reads command output through `/dev/fd`, which does not work in the sandbox. | The error names `/dev/fd/63`. The script from before #14575 creates the worktree in the same sandbox. | none found | confirmed |

## Resolution

PR #14610 reads each command's output through a pipe into an array, in all ten places. The cleanup commands now keep everything when they cannot see any process.

## Recovery verification

The released image `web-v0.478.7` was run with the production session options and sandbox. `create` made the worktree. The same image with the previous script stopped at line 1098. Production served the merge commit, and the main CI run was green.

---

# Incident Post-Mortem Analysis

## Root Cause(s) — 5-Whys

1. Why could no worktree be created? The script stopped at its first worktree listing.
2. Why there? It used bash process substitution, which opens `/dev/fd/N`. That path leads to `/proc/self/fd`.
3. Why did that fail? The hosted sandbox has an empty `/proc`, on purpose (#10032).
4. Why did it start with #14575? The script had used process substitution before, but only in its cleanup functions, not on the path that `create` takes. #14575 added a root check that uses it and that every command runs first.
5. Why did no check stop it? The script's suites ran only on machines with a normal `/proc`, and nothing in CI created a worktree in the hosted sandbox.

## Versions of Components

- **Version(s) that triggered the outage:** `web-v0.477.1` (8fd0813cb2, PR #14575)
- **Version(s) that restored the service:** `web-v0.478.7` (6d25d54e53, PR #14610)

## Impact details

### Services Impacted

Feature work in hosted sessions. Chat without a worktree and local use of the plugin were not affected.

### Customer Impact (by role)

- Prospect: none.
- Authenticated app user: could not start feature work in a hosted session. How many tried was not measured, because production logs were not read for this report. There is no follow-up for that: the number would not change the fix or a duty.
- Legal-document signer: none.
- Admin via Access: none.
- Billing customer: none beyond the row for app users.
- OAuth installation owner: none.

### Revenue Impact

Unknown / N/A

### Team Impact

The CLI upgrade (#14551) waited while the fix was made.

## Lessons Learned

### Where we got lucky

- The crash came before the cleanup code. That code took every process for dead in the same sandbox and would have deleted files of live sessions. The first version of the fix would have switched it on; review caught it.

### What went well

- The test that found it used the production options and sandbox, so the cause was measured rather than guessed.
- The fix was proven in the released image, beside a control that still fails.

### What went wrong

- No alert reported the failure. It was found by accident.
- The change was tested only where `/proc` is normal.

## Action Items & Follow-ups

| Issue | Action | Status |
|---|---|---|
| #14611 | Other plugin scripts use the same form and fail in hosted sessions. Fix them, and print a marker when the worktree script stops on an unexpected error. | open |
| #14551 | Run worktree creation in the real sandbox in CI. The test is written and lands with the CLI upgrade. | open |
