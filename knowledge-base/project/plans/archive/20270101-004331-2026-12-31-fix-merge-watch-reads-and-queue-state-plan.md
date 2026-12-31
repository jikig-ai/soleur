---
title: "fix: merge watch holds the sync on unread rules, waits quietly for a queued PR, and names feeder checks"
date: 2026-12-31
slug: fix-merge-watch-reads-and-queue-state
branch: feat-one-shot-merge-watch-reads-and-queue-state
issue: 13693
closes: 13693
type: fix
lane: cross-domain
brand_survival_threshold: aggregate pattern
---

## Enhancement Summary

**Deepened on:** 2026-12-31. **Readers:** a trace of Design against the real fence (`architecture-strategist`) and a review of the planned rows against the real suites (`test-design-reviewer`), after the plan review. The full panel of all agents was not run, because the plan covers one shell fence and its tests.

1. A queued wait sets `dq=skip`, and `qlast` changes only when a line is printed; otherwise the poll prints a wrong wait line or loses a position change (D4).
2. An armed read that answers neither `true` nor `false` counts as failed (D4).
3. Guard 4 is stated as a structure, and rows N10 to N12, W7 and W8 cover cells that had no test.
4. Four rows would have passed on today's fence; they now forbid the old texts and pin the tick.
5. The harness needs are listed in full (Phase 1).

## Overview

The merge watch that ship Phase 7 and merge-pr section 5.2 share treats an unread answer as a "no", can hang without a word, announces syncs for queued PRs, leaves the queue-ahead check to memory, and calls some blocking failures harmless. This plan corrects those five behaviours in one change.

The operator approved five retrospective proposals on 2026-12-31. They all edit the `phase-7-poll-block` fence, so they ship as one PR (draft PR 15081, Closes #13693).

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Research Insights

### What the fence does today

All anchors are in `plugins/soleur/skills/ship/SKILL.md` between `phase-7-poll-block:start` and `:end`; the mirror is in `plugins/soleur/skills/merge-pr/SKILL.md` section 5.2.

| Item | Current code (content anchor) | Effect |
|---|---|---|
| 1 | `QUEUE_RULE=0`, then `gh api … select(.type == "merge_queue") … \|\| true`, read once before the loop | A failed read is the same as "no queue": the poll pushes to an armed PR (measured 2026-12-31 01:10 UTC, #13693) |
| 1 | `mapfile -t REQUIRED_CHECKS < <(gh api … \|\| true)` | A failed `gh api --jq` prints the JSON error body on **stdout** (measured by the CTO agent), so the array holds lines of JSON, not nothing |
| 2 | the `[ship.phase7.queued]` echo | The queue-ahead check is a sentence in the skill text; it was missed at three of three points in the measured run |
| 3 | `st_read`, both `gh pr checks` reads, the `autoMergeRequest` read, `git fetch origin main` in the DIRTY block | No time limit; one hung read silences the poll |
| 4 | `queued*\|"not_queued "*" armed "*) ;;` in the disarm case | GitHub clears `autoMergeRequest` on enqueue, so a queued PR falls through to the BEHIND branch, which prints three lines each minute |
| 5 | the `[ship.phase7.shard_red]` echo | "A non-required red does not block a merge-queue merge." is false for a check that a required check `needs` |

The `gh pr checks` reads do **not** merge stderr (`2>/dev/null` on both), so that planning question needs no change.

### Limits and ratchets

- `ship/SKILL.md` is 273,851 bytes with a ceiling of 273,955 read at the merge base: **104 bytes free**. `merge-pr/SKILL.md` has no ceiling row.
- The fence holds 5,944 bytes of comments; the "Queue mode" and "Required-check failure exit" paragraphs hold 1,153 and 1,764. The byte ledger is at the end of Design.
- Measured on the fence with the `nt` helper (D3): `pre-merge-rebase.sh` (row T-SH31), `guardrails.sh`, `monitor-supersede-guard.sh`, `prod-write-defer-gate.sh` and `ship-kb-archive-gate.sh` give the same answer as for today's fence.
- Measured for `nt` alone: an exported mock is reached, arguments with spaces and `$` survive, rc 8 passes through, a hang gives 124, and it works with an empty `rs_to`.
- The fixture suite extracts and runs both copies of the fence, and pins tokens, a verb census and exact lines. Rows that pin replaced text change with it.
- `scripts/lib/test-affected-paths.sh` lists the files each suite reads. A test that reads the workflows must list `.github/workflows/`, or a workflow-only PR does not run it.
- `completion-floor.test.sh` compares every copy of the `resolve-ship-branch (#13384)` block byte for byte. Its text must not change.
- `pre-merge-rebase.test.sh` row T-SH31 extracts both fences and needs the literal `gh pr merge <PR> --squash --admin --match-head-commit <sha>`.
- `pr-merge-poll.test.ts` extracts `gh_err_line` from the fence and checks every "any poll exit" sentence under `lib/` and `skills/`.

### Feeder derivation (measured from the workflows, 14 live required checks)

- `test` needs, directly or through another job: `test-webplat`, `test-webplat-mutations`, `test-bun`, `test-scripts`, `test-scripts-heavy`, `web-platform-build`, `encryption-posture`, `oracle-index-check`. It also needs `push-dedupe`, `draft-light` and `oracle-selection`, which are `continue-on-error: true` and cannot fail it.
- `tenant-integration-required` needs `detect-changes` and `tenant-integration`.
- `e2e` needs only `push-dedupe` (`continue-on-error: true`).
- `guards-ruleset`, `quality-guards` and `secret-guards` have no `needs:`. Their members are steps of one job and have no check name of their own, so no failing name can belong to them.
- `detect-changes` is a job name in three PR workflows (`ci.yml`, `infra-validation.yml`, `tenant-integration.yml`), so a red with that name does not prove that `tenant-integration-required` will fail. Other shared names, such as `test-bun`, occur again only in `main-health-monitor.yml`, which has no PR or queue trigger.
- `scripts/required-checks.txt` holds all 14 names, `cla-check` and `cla-evidence` included.
- Matrix legs appear as `test-scripts (3/12)`.

### Learnings that apply

Under `knowledge-base/project/learnings/`:

- `2026-08-17-an-empty-read-is-three-states-and-my-guard-shipped-two-fail-opens.md`: an empty read is yes, no or not answered.
- `2026-11-09-a-fix-round-closes-the-instance-the-reviewer-named-and-leaves-its-sibling-arms.md` (item 12): a `#!/bin/sh` `timeout` shim dropped the `export -f` mocks and the real `gh` ran.
- `2026-09-24-my-test-stub-was-bypassed-by-env-and-my-harness-verified-the-first-definition.md`: a wrapper that execs the real binary skips a function stub.
- `2026-12-20-a-hand-listed-anchor-set-claimed-every-file-the-job-runs-and-missed-three.md`: derive a hand list from its source.
- `2026-08-10-a-guard-that-cannot-be-driven-red-is-vacuous-four-rounds-four-instances.md`: every guard needs a mutant that turns it red.
- `2026-05-29-agents-byte-budget-trim-from-rationale-not-directive.md`: trim rationale, not instructions.
- `2026-09-25-the-errexit-model-must-be-judged-at-the-commands-position-and-every-text-channel-is-an-fp-vector.md`: an `rc=$?` after a command that already ended the shell is dead.

### Premise Validation

- #13693 is open and describes the present code. Items 2 to 5 were checked against the present fence and hold.
- `collision-precheck.sh 13693` found no open PR on the issue. Its other hits are test runs in unrelated worktrees.
- ADR-270 ("Addendum 2026-10-07 (#9710)" and its later reference) records "Every unreadable answer falls toward today's sync in the fence". Item 1 reverses that for the rules read, so an ADR addendum is part of this PR.

### Property List

1. A rules read that got no answer never leads to a push, and the poll says so.
2. A repository whose rules read answers "no queue" syncs as it does today.
3. The queue-ahead result for a queued PR is in the poll output without anyone remembering to ask.
4. No network read in the loop can silence the poll for longer than its limit.
5. A queued PR that is behind `main` produces no sync text.
6. The poll never calls a red harmless when a required check depends on it.
7. The feeder list cannot fall behind the workflows unnoticed.

### Cut List

- Moving the whole loop into a script: buys none of the seven properties; ruled out for this PR (T1), tracked in an issue.
- A fake `timeout` and a `gh` tripwire in the harness: `bash -c` reaches the exported mocks (property 4).
- A second hold next to the #14680 hold: `vstate=error` already stops DIRTY work and the sync arm (property 1).
- A new queue-ahead comparison: `queue-ahead-conflicts.sh` exists (property 3).
- A separate rules cache file: the poll re-reads until answered and then stops reading (property 1).
- Feeder rows for guard-group members: those members have no check name (property 6).

### Related open issues on the same block (note only)

| Issue | Does this PR resolve it? |
|---|---|
| #7472 (silent on non-required reds) | No. The existing `shard_red` line already covers it; it looks closable on its own evidence |
| #12984 (stderr hint folded into the state) | No. The fence already sends stderr to `GH_ERR`; it looks closable on its own evidence |
| #13493 item 3 (failed armed read syncs when never seen armed) | No. Row Q4-error keeps that behaviour |
| #13362 (stale cancelled `test`) | No |
| #13583 (`MAX_POLL_MIN` against the 30-minute watch) | No |

## User-Brand Impact

- **If this lands broken, the user experiences:** a merge watch that pushes to their armed PR and restarts all CI, or that stops on a healthy PR and leaves it unwatched.
- **By founder (added in review):**
  - A token that can never read the rules: no sync by the poll and a stop after ten ticks on every merge, then one re-arm and a report. On `main` before this change the poll synced and watched to the merge. T17 accepts this; a way to give the poll a proven "no queue" belongs in #15086.
  - A Mac shell (zsh, or bash 3.2): the limit helper needs no word splitting and the lists need no `mapfile`, so queue mode and the required checks work there too. Without `timeout` and `gtimeout` the reads still have no limit. The required-set read needs `timeout` itself and is skipped without it.
  - Classic branch protection: its required checks are not in the rules answer. The mode line says "rulesets" and does not claim that nothing is required.
  - No queue, the free plan and auto-merge off: as before.
- **If this leaks, the user's workflow is exposed via:** a crafted check name, file name or feeder row printed into the agent's context. Names are cleaned, lines are cut to a fixed length and feeder file text is never printed.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** the worst single event is one extra CI run or a watch that stops with a named line; no data, credential or money is exposed, so one event does not decide a customer's trust, but the same event on every merge would.

## Design

Rulings T1 to T17 are in `knowledge-base/project/specs/feat-one-shot-merge-watch-reads-and-queue-state/decision-challenges.md`.

### D1. One rules read with three answers (item 1)

`rules_read` replaces both `gh api` reads. One call site: inside the loop, directly after the MERGED/CLOSED/three-errors break and **before** the every-5th-tick queue block, only on `OPEN*` ticks and only until answered.

- **Read:** `nt gh api 'repos/{owner}/{repo}/rules/branches/main?per_page=100'`. The `--jq` prints the number of `merge_queue` rules first, then one required name per line. `qw_rules_eval` in `sync-pr-behind.sh` uses the same form; do not copy its `unique`, which sorts the names and breaks two exact-argument rows.
- **Answered:** rc 0 and a numeric first line. `QUEUE_RULE=1` keeps today's three conditions: a count of at least 1, a non-empty required set, a usable sync snapshot.
- **Also answered, as "no rules":** rc not 0, and stdout has `"status":"403"` and a message that starts `Upgrade to GitHub ` and ends `to enable this feature.`
- **Not answered:** everything else (killed, 5xx, rate limit, other 403 or 404, empty or non-numeric output). The error body never becomes a name.
- **On the answer:** one line, `queue mode on|off, N required checks (merge_queue rules: M)`, so that "off" cannot be read as "no queue" when M is 1.
- **On the first miss:** one line that says the rules are not answered yet, that no sync runs until they are, and that no action is needed.

**Hold.** After the failure scan, `vstate=error` while the rules are unread and the sync script is usable. This is the existing #14680 hold: the tick neither classifies DIRTY, nor regenerates, nor syncs. `behind_no_sync` needs an unusable script and stays immediate. The cost: during a GitHub failure a real conflict is reported when the rules answer, or at the named stop.

**Named stop.** Ten consecutive unanswered reads end the poll with `[ship.phase7.rules_unread]`. The test for it sits after the 5th-tick queue block, so that a dequeue read on the same tick is reported first (without fetch errors the tenth miss always falls on such a tick). The line prints the PR state, the cause, that required checks were not watched, and that nobody should sync, update-branch or merge by hand.

**After the stop** (text in `queue-mode.md`, one pointer in each skill):

1. Run `gh pr checks` and `--queue-state` once, because a red or a dequeue may have been missed.
2. Rate limit, which means `resources.core.remaining` is 0 in `gh api rate_limit`: arm a Monitor that waits until the reset, then re-arm the poll. Say that the PR is unwatched until then.
3. Any other cause: re-arm once.
4. A second `rules_unread` that is not a rate limit: stop and report. A hand sync is allowed only after GraphQL `repository{mergeQueue(branch:"main"){id}}` answers rc 0 and null. An error is not an answer.
5. All re-arms stay on the first arm's 90-minute clock.

### D2. Queue-ahead check inside the poll (item 2)

- One helper handles a `queued` reading: it sets the seen-armed latch, resets the idle count and, on the first queued reading of the poll in queue mode, prints the `[ship.phase7.queued]` line and runs the check. The once-only flag is set there and nowhere else, so a queued reading while the rules are unread does not use it up.
- The 5th-tick read keeps printing a queued line when the position changes. The per-tick reads print none after the first.
- First line: `[ship.phase7.queue_ahead] … (up to ~125s; the watch goes on)`. Then `queue-ahead-conflicts.sh` runs from the same plugin root under `timeout -k 5 120`, or without a limit where `timeout` is missing (the script has its own limits).
- The capture ends in `|| :`, because rc 1 means conflict.
- Output: up to 20 lines that start with `conflict `, `unknown ` or `blocked `, each cut to 300 characters, then the result line, last and tagged `[ship.phase7.queue_ahead]`, with a pointer to "Conflict with an entry ahead". Without a final `queue-ahead:` line it says `state=unknown (no answer)`.
- No result stops the poll. The check before arming stays in the skill text.

### D3. A limit on every network read (item 3)

- `rs_to` moves above the first read, and one helper applies it: `nt() { $rs_to bash -c '"$@"' nt "$@"; }`. A direct `timeout gh` starts the real `gh` and skips an exported test mock; `sync-pr-behind.sh` already uses `bash -c` for that reason. Without `timeout`, `rs_to` is empty and the same helper runs without a limit.
- `nt` goes in front of `st_read`, both `gh pr checks` reads, the `autoMergeRequest` read, the rules read and `git fetch origin main`. `rs_to` stays for the `bash <script>` calls.
- A plain start line prints before the `resolve-ship-branch` block.
- **Killed reads (rc 124 or 137):**

| Read | Effect of a killed read |
|---|---|
| state | `fetch-error` tick; the existing three-in-a-row stop applies |
| rules | not answered (D1) |
| `gh pr checks`, failure scan | the scan finds nothing, as with any failed read today; the rest of the tick runs, sync arm included (T7) |
| `gh pr checks`, queue wait | idle count unchanged; the verdict questions still run |
| `autoMergeRequest` | before expiry the tick is skipped, also when the PR was never seen armed; after expiry the fallback sync runs; other failures keep today's path |
| `git fetch origin main` | the existing `kind=fetch` line and a retry on the next tick |

- The queue-wait and `autoMergeRequest` rows matter because the limit turns a hang, which never pushed, into a failed read, which today can lead to a push.
- **Precedent:** `sync-pr-behind.sh` wraps its `gh` reads the same way (`${to[@]+"${to[@]}"} bash -c 'gh api …'`, `case "$rc" in 124|137|143)`), with 10 s and `-k 2`. The fence keeps its existing `rs_to` value (60 s, `-k 5`), which a test pins, and has no `gtimeout` arm today; it stays that way.
- **`sync_step`:** its `git fetch` gets `timeout -k 5 120` through `bash -c`, with that script's `gtimeout` and no-`timeout` fallbacks. The existing `kind=fetch`, exit 5 path handles a kill.
- **Named exceptions:** the `headRefName` read inside `resolve-ship-branch (#13384)` in the ship copy (once, before the loop, detached HEAD only, text pinned across copies), and `git push` in `sync_step`, whose result after a kill is unknown. The push goes to the follow-up issue.
- New plain lines have no `[ship.phase7.` tag (Grok's AwaitShell wakes on it), do not start with `[i/90] PR N ` (the row pattern `X_STATE_SHAPE` reads that as a state line) and avoid the words that existing rows forbid: `MERGED`, `CLOSED`, `BEHIND detected`, `auto-sync`, `removed`, `precondition`, `this poll is alive` and `Stopping the poll`.

### D4. A queued tick is a wait (item 4)

In queue mode, on a BEHIND that GitHub reported, the armed flag is read on every such tick, also after `queue_wait_expired`:

| Armed read | Queue read | Before expiry | After expiry |
|---|---|---|---|
| `true` | none | wait, as today | fallback sync, as today |
| `false` | `queued` | wait | wait |
| `false` | `dequeued` | `dq_stop` | `dq_stop` |
| `false` | `MERGED` or `CLOSED` | skip | skip |
| `false` | `not_queued … armed` | sync arm, as today | sync arm, as today |
| `false` | disarmed or unreadable, seen armed | `[ship.phase7.disarmed]`, as today | sync arm, as today |
| `false` | disarmed or unreadable, never seen armed | sync arm, as today | sync arm, as today |
| failed, or rc 0 with neither `true` nor `false` | none | skip if seen armed, else sync arm, as today for a failure | sync arm, as today |
| killed | none | skip | sync arm |

How it maps to the fence:

- A queued wait sets `dq=skip`, never `qwait=1`. The `qwait` arm would print `[ship.phase7.queue_wait] … waiting for GitHub to enqueue it` for a PR that is already in the queue.
- `qlast` is written only when a queued line is printed. A silent per-tick read that wrote it would swallow the position change that the next 5th-tick read has to print.
- Because the armed flag is now read after expiry too, the `amr == true` wait and the skip and disarm arms need `qwait_expired == 0`.

`dequeued` always stops, because `--queue-state` consumes the marker when it reports one. The sync arm is safe on an unreadable queue: `--step` reads the queue again itself and stops when it cannot.

**DIRTY.** In queue mode a DIRTY tick reads the queue state before `git fetch`:

- `queued` and a clean local merge-tree: wait, with no sync text. The block leaves `s` as DIRTY; it cannot use `dq`, which is reset further down.
- `queued` and a real conflict: no regeneration attempt (its push would be refused). The poll exits as today, and the line points to "Queued and projected to conflict with main" in place of "Resolve locally: git merge origin/main".
- `queued` and a failed fetch: the existing `kind=fetch` line each tick; accepted.
- `dequeued`: `dq_stop`. Anything else: as today.

**Marker.** `<git-dir>/pr-queue-seen-<PR>` was written only by `--step`, which queued ticks no longer reach. The fence writes it on exactly those ticks: the per-tick read on a BEHIND tick and the DIRTY wait with a clean merge-tree. The 5th-tick read never writes it, because a PR that is merging would then read as dequeued (row Q13c).

### D5. Feeder checks (item 5)

- `scripts/required-check-feeders.txt` is repository data: `<check name> TAB <required name> TAB will|may`, sorted, `#` comments. A check name is the job's `name:`, or its id when it has none. `may` marks a name that occurs in more than one workflow triggered by `pull_request`, `pull_request_target` or `merge_group`; today that is `detect-changes`. `continue-on-error` jobs are left out.
- `plugins/soleur/scripts/required-check-feeds.sh <failing name> <required name>…` prints the sentence. It reads the file from the checked-out tree, strips one trailing ` (…)`, matches exactly, prints a required name only if it was passed as an argument, never prints file text, and always exits 0.
- Feeder: the required check `<name>` will fail (or may fail) when it reports; if the cause is known and random, rerun the failed job once its workflow run has ended.
- Every other case (no match, no file, no usable script): only that the name is not on the required list.
- "A non-required red does not block a merge-queue merge." leaves both copies.
- `red-on-main-quarantine.md` calls a check advisory when `gh pr checks --required` does not list it, and forbids a rerun. One sentence there sends a feeder to the "required" column.

### Byte ledger (ship/SKILL.md)

A complete draft of all five fixes was written on a scratch copy and passes `bash -n`.

| Part | Bytes |
|---|---|
| D3 | +327 |
| D1 | +422 |
| D4 | +656 |
| D2 | +563 |
| D5 | +51 |
| Total | +2,019 against 104 free |

About 2.1 kB has to come out, prose changes included. The sources hold 8.8 kB: 5.9 kB of fence comments and 2.9 kB in the two paragraphs. Order if it does not fit: more comments, then prose, then rationale that `queue-mode.md` already holds. Never a behaviour, a pinned line or the ceiling.

## Architecture Decision (ADR/C4)

- **ADR:** amend ADR-270 with `### Addendum 2026-12-31 (#13693): the poll's rules read has three answers`. It records T2, T3, T4, T6, T12 and T17, says that it supersedes "Every unreadable answer falls toward today's sync in the fence" for the rules read, corrects residual (2) about the marker, and lists the unread cases that still fall toward sync (a failed, not killed, `autoMergeRequest` read of a PR never seen armed; any failed or killed `autoMergeRequest` read after expiry; a failed or killed failure scan; a failed, not killed, queue-wait `gh pr checks` read).
- **C4:** no change. Checked `model.c4`, `views.c4` and `spec.c4` under `knowledge-base/engineering/architecture/diagrams/` for the poll, the merge queue and the rules API. The model carries GitHub as one external system and does not model skill-level polls. This PR adds no actor, system, store or relationship: the same local plugin reads the same GitHub API.

## Files to Edit

| File | Change |
|---|---|
| `plugins/soleur/skills/ship/SKILL.md` | fence D1 to D5; "Queue mode", "Required-check failure exit" and "Queue-ahead check" paragraphs; pointer for `rules_unread`; within the ceiling |
| `plugins/soleur/skills/merge-pr/SKILL.md` | the same fence change; the prose around it, with both "fail-open required-check fetch" mentions |
| `plugins/soleur/scripts/sync-pr-behind.sh` | limit on the `git fetch` in `sync_step`; the comment that says only `--step` writes the marker |
| `plugins/soleur/skills/ship/references/monitor-hygiene.md` | one rule: start line before the first network read, limit on each network read in the loop, a killed read is a failed read and never an answer, fallback without `timeout`; it names the unlimited `git push` |
| `plugins/soleur/skills/ship/references/queue-mode.md` | "Rules read" section (three answers, hold, stop, what to do after it); queued tick; marker writers; the sentences on a failed rules read, on ticks after expiry, on the `QUEUE_RULE=0` residual and on #13693; one new residual: while the rules are unread only the 5th-tick read can set the seen-armed latch, so a PR armed and then disarmed in that time counts as never seen armed |
| `plugins/soleur/skills/ship/references/merge-queue-dequeue.md` | the poll runs the check at the first queued reading, once per watch; the same `ahead=` numbers after a re-arm are not news; `removal=none` on the first queue read after your own push or re-arm is a stale marker: re-invoke once and do not count it as the one re-enqueue |
| `plugins/soleur/skills/ship/references/red-on-main-quarantine.md` | a feeder uses the "required" column; "fetches the required set once at entry" |
| `plugins/soleur/scripts/queue-ahead-conflicts.sh` | header comment: who runs the check |
| `plugins/soleur/scripts/required-absent-startup-failure.sh` | header comment: when the required set is read |
| `plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh` | harness and rows below |
| `plugins/soleur/test/sync-pr-behind.test.sh` | one row: a hanging fetch gives `kind=fetch` and exit 5 |
| `knowledge-base/engineering/architecture/decisions/ADR-270-merge-queue-with-advisory-codeql-and-post-merge-alert-gate.md` | addendum |
| `scripts/lib/test-affected-paths.sh` | array for the new suite (Phase 2 step 9) |

`plugins/soleur/lib/harness.ts` and `plugins/soleur/lib/pr-merge-poll.ts` allow a hand sync after "any poll exit except `[ship.phase7.disarmed]`". They stay as they are: the stop line itself, the last thing the agent reads, forbids the hand sync, and the standalone script already refuses an armed PR when it cannot read the rules.

## Files to Create

| File | Why |
|---|---|
| `plugins/soleur/scripts/required-check-feeds.sh` | lookup and sentence for D5, outside both fence copies |
| `scripts/required-check-feeders.txt` | the feeder table |
| `plugins/soleur/test/required-check-feeds.test.sh` | derives the table from the workflows and tests the lookup; separate from the fixture suite so that a workflow-only PR runs a short suite, not a three-minute one |

## Implementation Phases

### Phase 1. Harness and failing rows

1. **Child shell.** The mocks now run in a child, where an unexported variable is empty. Add `export i` for `run_scenario` and `_relaunch_pass`, and `export tmp` for scenario 10, whose `gh` reads it. Check each mock line that reads `i` for a changed answer in the `--step` child, which sees `i` unset today.
2. **Queue-ahead stub** in the default plugin copy: logs its calls, and takes a body, an exit code and a hang per row. Expected calls: 0 unless declared, as for the existing call counters. Q8, Q9, Q13, Q13b, Q13c, Q14k and H3 declare 1. QA4 uses a plugin copy without the script.
3. **Rules mocks** answer count first. The bare `"api "*) : ;;` mocks answer `0`; the two that print bare names (scenarios 2 and 5) print `0` first. New modes: rc 0 without a numeric line, the plan-limit 403 body, the rate-limit 403 body, and "fails until tick N". The error modes print a JSON body on stdout, exit 1 and log that body. Rules reads are counted: Q2 one, U1 two.
4. **Other knobs:** an exit code for the queue-wait `gh pr checks` read only (not the failure scan) and for the armed read; armed `false` from tick N on; the queue position by tick, because `MOCK_QPOS_SEQ` counts calls; a resolver stub that logs its calls.
5. **Short limits** (W1, QA3): run on `sed` copies of both fences with a 1 s limit and a check that the text changed, as `q_both_a` does. The hanging mock calls `sleep` with a small number.
6. **Lookup script:** it finds the tree with `git rev-parse --show-toplevel`, so `GIT_BASE_MOCK` gets that arm, and rows that need a match place their own data file.
7. Write the rows from Test Scenarios, pinned in their own row set, and raise `MIN_VERDICTS`. Run the suite once and record which rows are red before the fence changes.

### Phase 2. Feeder table (D5)

8. Write the suite, then the data file and the script. The test walks `needs:` transitively in every workflow that owns a required check. If it has a minimum-count check, that check exits directly and does not go through `fail` (`scripts/guard-vacuity-floor.test.sh`).
9. Add `AFFECTED_PLUGINS_SOLEUR_TEST_REQUIRED_CHECK_FEEDS_TEST_SH_PATHS` to `scripts/lib/test-affected-paths.sh`: the suite, its script, the data file, `scripts/required-checks.txt`, `.github/workflows/` (with the slash), `scripts/lib/test-affected-paths.sh`, and what the suite sources. Add the data file to the fixture suite's own array if a row reads the real one.

### Phase 3. The ship fence

10. Cut comments first and record the free bytes. Cut history and rationale that `queue-mode.md`, ADR-270 or a script header already hold. Keep a comment that states a constraint on the next line.
11. Apply D3, D1, D4, D2, D5 in that order, with the ship half of the suite after each.
12. Limit the fetch in `sync_step`, with its row. That suite runs real git, so the row puts a `git` on PATH that hangs on `fetch` and shortens the limit in the copied script; its fixed `$PASS -eq 301` goes up.
13. Run `python3 scripts/lint-skill-body-budget.py --base origin/main`.

### Phase 4. The mirror

14. Apply the same change to merge-pr section 5.2 and diff the two copies: only the differences that exist today may remain.

### Phase 5. Text and record

15. Skill prose, reference files, script headers, ADR addendum.
16. Search `plugins/soleur/skills/`, `plugins/soleur/lib/`, `plugins/soleur/scripts/` and ADR-270 for: "once at loop entry", "once at entry", "falls toward today's sync", "fail-open", "does not block a merge-queue merge", "first `[ship.phase7.queued]`", "only written by", "all sync as before", "leaves queue mode off". Every hit is changed or is history.
17. File two issues after a duplicate search: moving the loop into a script the fence calls (T1), and limits for `git push` in `sync_step` and the fetch in the standalone loop's DIRTY block (T16).

## Guard Contract

### Guard 1 - the poll never pushes on unread rules

**Property.** No tick runs `sync-pr-behind.sh --step` while the rules read has not been answered.

**Assembly.** The one dispatch line `bash "$SYNC_SNAP" "$PR" --step --fence` in each fence copy. Every path to it runs through the `elif` chain that `vstate=error` closes: GitHub's BEHIND and BEHIND derived from DIRTY (clean merge-tree or regeneration), whatever the armed read says. The suite's existing count of exactly one `--step` call per copy keeps it the only dispatch.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Map "not answered" to answered with `QUEUE_RULE=0` | RED (U1, U4) |
| 2 | Delete the hold | RED (U4, U5) |
| 3 | Set the hold only when GitHub itself said BEHIND | RED (U5, U5r) |
| 4 | Accept rc 0 with an empty or non-numeric first line | RED (U7) |
| 5 | Use the JSON error body as required names | RED (U9: a red check then prints `shard_red`) |
| 6 | Take any 403 for "no rules" | RED (U9) |
| 7 | Remove the stop | RED (U3) |
| 8 | Put the stop before the 5th-tick queue block | RED (U12) |
| 9 | Add a second `--step` call outside the chain | RED (existing call count) |
| 10 | Harness: the error mock prints nothing on stdout | RED (the mock logs the body it printed; U9 asserts the log) |

**Anchor.** Row Q2, answered without a queue, still syncs on its first BEHIND tick in the same run.

**Threat model.** Accident, not attack: a GitHub failure, a rate limit, a plan limit, or an edit that folds three answers into two. A person who edits the fence to push is out of scope.

### Guard 2 - every network read in the fence is limited

**Property.** Every `gh` or network `git` call in the fence has `nt` directly in front, except the pinned `headRefName` read in the ship copy.

**Assembly.** The existing `[H-ship]` and `[H-merge-pr]` census over the extracted text of each copy, extended: comments and echoed advice removed, then `gh`, `git fetch`, `git pull`, `git push` and `git ls-remote` at any command position. The scripts that the fence starts are counted by name, so a new one shows.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `nt` from `st_read` | RED |
| 2 | Remove it from `git fetch origin main` | RED |
| 3 | Add a bare `gh run list` | RED |
| 4 | Start a new `bash "$SYNC_ROOT/scripts/…"` | RED |
| 5 | Move the `rs_to=` assignment, or the start line, below the first `gh` line | RED (order check) |
| 6 | Harness: the extraction returns an empty text | RED (exact counts per copy) |
| 7 | Must pass: a merge command quoted inside an echoed sentence | GREEN |

**Anchor.** Row W1: a mock that really hangs, with a 1 s limit, reaches the three-in-a-row stop.

**Threat model.** A later edit that adds a read and forgets the limit. A read hidden inside an existing child script is out of reach; `[W-*]` checks that the children without a limit of their own are started under one.

### Guard 3 - the feeder table matches the workflows

**Property.** The rows `(check name, required name, will|may)` equal the rows derived from the workflows.

**Assembly.** Every workflow that has a job named in `scripts/required-checks.txt`, the transitive `needs:` of that job, and for the third column every workflow with a `pull_request`, `pull_request_target` or `merge_group` trigger.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete one row | RED |
| 2 | Add a row for a job that no required check needs | RED |
| 3 | Add a job to the `needs:` of `test` in a workflow copy | RED |
| 4 | Add an indirect dependency in a copy | RED |
| 5 | Drop `continue-on-error` from `push-dedupe` in a copy | RED |
| 6 | Write `detect-changes` as `will` | RED |
| 7 | Rename a required job in all copies | RED (every name in `required-checks.txt` must be found) |
| 8 | Harness: no workflow files found | RED (the same check) |
| 9 | Must pass: `needs:` written as a string instead of a list | GREEN |

**Anchor.** On failure the test prints the derived table, computed from the workflows and never from the file.

**Threat model.** Drift through ordinary workflow edits. A job that influences a required check without `needs:` is out of scope.

### Guard 4 - a killed read or a queued PR never becomes a push or a false stop

**Property.** In queue mode, no tick on which the D3 table says "skip" or "unchanged", or the D4 section says "wait", "skip" or "stop", reaches the sync arm. No killed read counts as an idle tick.

**Assembly.** The `elif` chain in front of the one dispatch line: every such cell must set the state that closes it (`dq=skip`, `vstate=error`, a DIRTY that stays DIRTY, or a break). The idle count has one increment line.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Count rc 124 as an idle tick | RED (W3) |
| 2 | Treat a killed armed read like a failed one | RED (W5) |
| 3 | Drop the marker write on BEHIND, then on DIRTY | RED (N3, N10) |
| 4 | Write the marker on the 5th-tick read | RED (Q13c) |
| 5 | Fall through on `dequeued` when never seen armed | RED (N4) |
| 6 | Read the queue state only before expiry | RED (N5) |
| 7 | Apply the `disarmed` stop after expiry | RED (Q14g) |
| 8 | Skip the queue read on DIRTY | RED (N7) |
| 9 | Let a silent read write `qlast` | RED (N11) |
| 10 | Must pass: `gh pr checks` exits 8 with rows on stdout | GREEN (W7) |

**Anchor.** Rows Q1 and Q6, the plain wait and the plain expiry, keep their expectations.

**Threat model.** A hung or slow GitHub API and later edits of the case arms. Wrong answers from GitHub itself are out of scope.

## Observability

```yaml
liveness_signal:
  what: "the poll's own output: a start line before the first network read, then a heartbeat (every 3rd tick, every 15th in queue mode)"
  cadence: "60 s ticks"
  alert_target: "the agent session that armed the Monitor"
  configured_in: "plugins/soleur/skills/ship/SKILL.md (phase-7-poll-block)"
error_reporting:
  destination: "layer 7, the customer's own CLI: named stdout lines in the Monitor stream; no Sentry, because the plugin sends no telemetry from this loop"
  fail_loud: "[ship.phase7.rules_unread], fetch-error (3 in a row: poll stops), [ship.phase7.queue_ahead] state=unknown"
failure_modes:
  - mode: "rules read not answered"
    detection: "one plain line at the first miss, the named stop at the tenth"
    alert_route: "Monitor event to the agent"
  - mode: "a network read hangs"
    detection: "killed at 60 s and printed as fetch-error when it is the state read"
    alert_route: "Monitor event to the agent"
  - mode: "queue-ahead script missing, killed or unreadable"
    detection: "state=unknown under [ship.phase7.queue_ahead]"
    alert_route: "Monitor event to the agent"
  - mode: "feeder table out of date"
    detection: "required-check-feeds.test.sh in the required check test"
    alert_route: "red CI on the PR that edits the workflow"
logs:
  where: "the session transcript of the agent that armed the Monitor"
  retention: "as long as the local transcript"
discoverability_test:
  command: bash plugins/soleur/scripts/required-check-feeds.sh detect-changes tenant-integration-required
  expected_output: "tenant-integration-required"
```

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** the CTO agent ruled seventeen forks on 2026-12-31 in two batches, the second after the plan review (`knowledge-base/project/specs/feat-one-shot-merge-watch-reads-and-queue-state/decision-challenges.md`).

No user interface, legal, marketing, finance, sales, support or operations effect. Product was not flagged and no UI file is touched.

## Open Code-Review Overlap

None. The open `code-review` issues were searched for each planned file name.

## Test Scenarios

Every behaviour row runs against both copies, except where noted.

| Row | Scenario | Expected |
|---|---|---|
| U1 | rules read fails once, then answers with a queue; armed, BEHIND | no `--step`; first-miss line once; `queue mode on, 1 required checks`; `queue_wait` |
| U3 | rules read always fails, PR not BEHIND, one failed state read in between | `[ship.phase7.rules_unread]` on tick 11: that tick neither counts nor resets |
| U4 | rules read always fails, BEHIND, never seen armed | the same stop, no `--step` |
| U5 | rules read fails, DIRTY with a clean merge-tree | no `--step` until answered |
| U5r | the same with the regeneration stub | the resolver is not called until answered |
| U7 | rc 0 without a numeric first line | first-miss line; no `--step` |
| U8 | plan-limit 403 body | `queue mode off, 0 required checks`, sync on tick 1, no first-miss line |
| U9 | rate-limit 403 body and a red non-required check | not answered; no `shard_red`, no JSON in later lines |
| U11 (stays green) | no usable sync script, rules unread, BEHIND | `behind_no_sync` at once |
| U12 | tenth miss on the tick that reads `dequeued`, PR not BEHIND | first-miss line, then `[ship.phase7.dequeued]`, not `rules_unread` |
| U13 | queued at tick 5 while unread, answered at tick 6 | the queue-ahead check still runs once |
| W1 | state read hangs on every tick, 1 s limit | `fetch-error: rc=124` three times, stop |
| W3 | queue-wait `gh pr checks` ends with 124, then 137, on seven ticks | no `queue_wait_expired`, no `--step` |
| W5 | armed read killed, never seen armed, BEHIND | no `--step` on that tick |
| W7 (stays green) | queue-wait `gh pr checks` exits 8 with idle rows on seven ticks | `queue_wait_expired`, as today |
| W8 (stays green) | `git fetch` in the DIRTY block killed | `kind=fetch`, retry on the next tick, no `--step` |
| W6 | `sync_step` fetch hangs (in `sync-pr-behind.test.sh`) | `kind=fetch rc=124`, exit 5, HEAD and the remote branch unmoved, within a time bound |
| N1 | queue on, armed `false`, BEHIND, `queued`, merged at tick 12 | exactly one `[ship.phase7.queued]`, MERGED; none of `auto-sync attempt`, `kind=queued`, `sync_noop`, `[ship.phase7.queue_wait]` |
| N2 | N1, then a removal event | `[ship.phase7.dequeued]` |
| N3 | N1, then `not_queued` with `removal=none` | `[ship.phase7.dequeued]` through the marker |
| N4 | never seen armed, `dequeued` | `[ship.phase7.dequeued]`, no `--step` |
| N5 | after `queue_wait_expired` the PR becomes queued | no further `auto-sync attempt` |
| N7 | queued, DIRTY with a clean merge-tree, merged later | a wait; no sync text; MERGED |
| N8 | queued, DIRTY with a real conflict that could be regenerated | the resolver is not called; the exit line names the queued recipe and not "Resolve locally" |
| N9 (stays green) | after expiry the armed read fails, then is killed | the fallback sync runs as today |
| N10 | N7, then `not_queued` with `removal=none` | `[ship.phase7.dequeued]` through the marker |
| N11 | BEHIND, armed `false`, position changes at tick 7 | the first queued line at tick 1, the second at tick 10 |
| N12 | after expiry the queue read says `dequeued` | `[ship.phase7.dequeued]` |
| QA1 | queued, stub answers `conflict` lines and rc 1, under errexit | names once, result line last; goes on to MERGED |
| QA2 | queued, stub answers `clean` | one result line |
| QA3 | queued, stub hangs (short limit) | one call, `state=unknown`; MERGED reached |
| QA4 | queued, script missing | no call, `state=unknown`; MERGED reached |
| QA5 | queued, 40 conflict lines of 2,000 characters | at most 20 lines of 300 characters |
| FD1 | red `test-scripts (3/12)`, `test` required | "required check 'test' will fail"; old sentence absent |
| FD2 | red `detect-changes`, `tenant-integration-required` required | "may fail" |
| FD3 | red `lint`; no data file; no usable root | only "not on the required list" |
| FD4 | red `test-scripts`, `test` not required here | only "not on the required list" |

N2, N3, N10 and N12 also forbid N1's texts, and their dequeue falls on a tick that is not a multiple of 5 and is pinned; today's fence reaches `dequeued` too, so without that they would pass before the change. Rows with a removal event use the mock mode `removed`: the mode called `dequeued` needs the marker. Rows marked "stays green" pass today and guard against a regression. Order and length checks (QA1, QA5) use `X_POST`.

"Not queued" for the queue-ahead check needs no row of its own: every other row expects 0 calls of the stub. Existing rows already cover an answer without a queue (Q2), recovery after one failed state read (H4f), a host without `timeout` (R14) and an armed PR after expiry (Q6b).

**Rows that change on purpose:** Q3 and Q3b (a rules error synced as today), Q14k (expected `sync_noop`), Q14g (one more queue read, so the pinned count goes from 4 to 5; the row is renamed), S1 and the `X_SHARD_SHAPE` pattern, the parity token lists, the verb census, the state-read grep, the `GH_ERR` redirect count (1 to 2), the `WANTQ` list, and the message in `19f-rearmed-after-dequeue-report` that names `--step` as the only marker writer. S2, `V16-full-decided`, `V16-n/a` and V23 print `shard_red` and now start the lookup script, so they need the `git` arm from Phase 1 step 6. Every other row keeps its expectation, Q13c, Q7, Q4-error and Q6-settled-error included. A row that turns red without being on this list is a regression, not a fixture to update.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "three states for the merge-queue rule read (yes, no, not answered)" | D1 | mapped |
| 2 | "Not answered never counts as \"no\" and never leads to a sync push" | D1 hold, Guard 1 | mapped |
| 3 | "re-read each tick, named stop after a fixed number of misses, print the state once at the start" | D1 | mapped |
| 4 | "A repository that answers \"no rule\" keeps today's sync" | D1, Q2, U8 | mapped |
| 5 | "The same holds for the required-checks read" | D1 (one read serves both) | mapped |
| 6 | "at the first queued reading of a poll the block runs queue-ahead-conflicts.sh itself, once, with a time limit; unknown or timeout is printed and never stops the poll" | D2 | mapped |
| 7 | "a start line before the first network read, a time limit on every network read, a read that hits the limit counts as a failed read" | D3 and `sync_step`; one named exception, the pinned `headRefName` read before the loop | mapped |
| 8 | "one rule in plugins/soleur/skills/ship/references/monitor-hygiene.md; keep the fallback for a machine without timeout" | D3, Files to Edit | mapped |
| 9 | "a tick whose queue read says queued is a wait; skip the BEHIND branch and print nothing new; the dequeue and disarm exits stay as they are" | D4 | mapped |
| 10 | "stop printing \"A non-required red does not block a merge-queue merge\" for a check that feeds a required one" | D5 | mapped |
| 11 | "feeder table with a test that derives the feeders from the workflows' needs lines; for all others say only that the name is not on the required list" | D5, Guard 3 | mapped |
| 12 | "Closes #13693" | frontmatter, PR body | mapped |
| 13 | "Rely on CI, not local test suites" | Acceptance Criteria | mapped |
| 14 | "Every other retrospective proposal is out of scope" | nothing else is planned | mapped |
| 15 | "note only whether this PR incidentally resolves one, do not widen scope" | Related open issues | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| D1 to D5, both fences, monitor-hygiene.md, the fixture suite | asks 1–11 | asked |
| `required-check-feeders.txt`, `required-check-feeds.sh`, `required-check-feeds.test.sh` | "feeder table with a test that derives the feeders" and "consider moving logic into a script the fence calls" | asked |
| `queue-mode.md`, `merge-queue-dequeue.md`, `red-on-main-quarantine.md`, two script headers | — | inferred — justification: they state the replaced rules as current; an agent that reads them would act on the old behaviour |
| Fetch limit in `sync-pr-behind.sh` and its test row | "a time limit on every network read" | asked |
| Queue read on a DIRTY tick (D4) | "a tick whose queue read says queued is a wait" | asked |
| ADR-270 addendum | — | inferred — justification: the ADR records the opposite decision; leaving it makes the record false |
| `test-affected-paths.sh` | — | inferred — justification: without the entry a workflow-only PR does not run the derivation test |
| `git-dir` marker touch (D4) | — | inferred — justification: item 4 removes the marker's only writer, and "the dequeue and disarm exits stay as they are" needs it |
| Queue read after `queue_wait_expired` (D4) | asks 9 | asked |
| Two follow-up issues | — | inferred — justification: known gaps that this PR leaves open need a tracked record |

### Split Assessment

- Subsystems touched: 3 — `plugins/soleur`, `scripts`, `knowledge-base`
- Planned files: 16 | Estimated changed lines: 900
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — the only clean seam is D5 (feeder table, script, suite, one sentence in the fence). Not taken: the operator asked for "ONE PR, because they all change the same phase-7-poll-block fence".

## Sharp Edges

- **`mapfile < <(…)` hides the exit code.** Use `crc=0; out="$(nt gh pr checks …)" || crc=$?`, then `[[ -z "$out" ]] || mapfile -t rows <<<"$out"`. An empty here-string makes one empty element, which would print a false `shard_red check=''`.
- **`(( cond )) && amr=$(…) || amr=ERR` sets ERR when `cond` is false.** The scratch draft made this mistake. Use an `if`.
- **`gh pr checks` exits non-zero for pending and failed checks.** Only 124 and 137 mean killed. A test on `rc != 0` would freeze the idle count for ever.
- **`"api "*) : ;;` mocks answer empty with rc 0**, which now means "not answered". They must answer `0`, or old rows stop at tick 10 with the wrong reason.
- **The real `queue-ahead-conflicts.sh` calls `timeout gh` directly**, so without the stub in the plugin copy it would reach the real `gh` from a test.
- **Row names A1 to A5, F2 and F3 are taken** in `WANTA` and `WANTR`; that is why the new ones are QA and FD.
- **The marker path** must come from `git rev-parse --git-dir` in exactly that form; the mocks have no other arm.
- **Bytes.** Do not raise the ceiling, and do not shorten a line that a row or `pr-merge-poll.test.ts` pins.
- **Ticks are not minutes when GitHub does not answer.** A fully hung API ends in the three-in-a-row stop after about 6 minutes; ten killed rules reads take about 21 minutes, inside one 30-minute watch.
- An empty or placeholder `## User-Brand Impact` section fails `deepen-plan` Phase 4.6.

## Changed in review (2026-12-31)

Where this section and the text above differ, this section holds.

- **Shells.** The block also runs in zsh and bash 3.2. `$rs_to` no longer holds a command with its options, because zsh does not split it and every read then failed. `lim <seconds>` applies the limit, with `gtimeout` as a second choice. No `mapfile`: bash 3.2 lost the required names there and took the queue for absent. Run in real zsh 5.9, bash 3.2 and bash 5 with stand-ins: the old block failed in the first two. The new one gave the same lines in all three, in seven states for each copy, up to the 90-tick timeout.
- **An unreadable queue read** after this poll saw the PR queued in queue mode counts as queued, also after the expiry and on a DIRTY tick. It no longer ends the poll as `disarmed`. A failed or killed armed read of such a PR is a wait after the expiry too.
- **Armed read `false`, queue read `armed`:** the two disagree, so the tick is skipped before the expiry. It used to sync.
- **The fetch of the DIRTY block** has 120 s, like `sync_step`.
- **Outside text.** The conflict lines are cleaned, at most 20 of 300 characters, and labelled as untrusted. The feeder lookup gets the uncleaned check name, so a lookalike is not taken for the feeder.
- **The feeder test** also asks whether the required job runs after a failure and reads the result. `needs:` alone does not make a check fail.
- **Changed lines.** The mode line is `queue mode on|off; rulesets: N required checks, M merge_queue`. The feeder line says that a rerun is possible, and the fix steps decide. The lookup script prints nothing for a name without a row; the block prints its own sentence.
- **Siblings.** `monitor-pr-checks.sh` and `loop_read` in `sync-pr-behind.sh` got the same limit. Older reads without one are listed on #15087.

## Acceptance Criteria

- [x] AC1. While the rules read is unanswered, no fixture row for either copy records a `--step` call or a regeneration, and the tenth consecutive miss prints `[ship.phase7.rules_unread]` and ends the poll (U1 to U13).
- [x] AC2. An answer of "no queue", or the plan-limit 403, syncs on the first BEHIND tick as today (Q2, U8).
- [x] AC3. The poll prints its start line before the first network read, and the mode with the number of required checks once.
- [x] AC4. The first queued reading of a poll runs `queue-ahead-conflicts.sh` exactly once. `conflict`, `clean`, killed and missing all go on to MERGED (QA1 to QA5).
- [x] AC5. The census finds `nt` in front of every `gh` and network `git` call in both copies, with the `headRefName` read in the ship copy as the one exception. The fetch in `sync_step` has a limit (W1 to W8).
- [x] AC6. A queued PR that is BEHIND, or DIRTY with a clean merge-tree, prints none of `auto-sync attempt`, `kind=queued`, `sync_noop`, and `[ship.phase7.queued]` once per position. A removal still ends with `[ship.phase7.dequeued]` (N1 to N12).
- [x] AC7. `git grep -n "does not block a merge-queue merge" -- plugins/soleur/skills` returns nothing, and FD1 to FD4 pass (FD2 to FD4 in `required-check-feeds.test.sh`).
- [x] AC8. `required-check-feeds.test.sh` derives all three columns, fails on a missing and on a stale row, and is selected for a change under `.github/workflows/`.
- [x] AC9. Each mutation in the Guard Contract was applied once to a scratch copy and gave the listed result; the PR body has one result line per guard.
- [x] AC10. `python3 scripts/lint-skill-body-budget.py --base origin/main` passes with no ceiling change.
- [x] AC11. ADR-270 has the addendum, and every hit of the Phase 5 step 16 search is changed or is history.
- [x] AC12. Locally only the affected suites ran: `ship-phase-7-poll-fixtures.test.sh`, `required-check-feeds.test.sh`, both `sync-pr-behind.test.sh` suites (`plugins/soleur/test/` and `plugins/soleur/scripts/`), `.claude/hooks/pre-merge-rebase.test.sh` (its row T-SH31 reads both fences and is not selected for a change of the skill files), `pr-merge-poll.test.ts`, `components.test.ts`, `completion-floor.test.sh`, two rows of `monitor-pr-checks.test.sh`, the type check and the pre-ready guards. The full run is CI's required `test` check on the pushed head.
- [x] AC13. The PR body has `Closes #13693` and names the two follow-up issues.
