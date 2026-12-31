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
- A scratch prototype of items 1 to 5 without comment cuts was 767 bytes over the ceiling. The full design (marker write, 403 rule, killed-read rule) adds an estimated 700 to 900 more. The fence holds 5,944 bytes of comments, and the "Queue mode" and "Required-check failure exit" paragraphs hold 1,153 and 1,764. About 1.7 kB must come out of those three places.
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
- `detect-changes` is a job name in three workflows (`ci.yml`, `infra-validation.yml`, `tenant-integration.yml`), so a red with that name does not prove that `tenant-integration-required` will fail.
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
- A second bounded wrapper function: `rs_to` already holds the limit and the no-`timeout` fallback (property 4).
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
- **If this leaks, the user's workflow is exposed via:** a crafted check name, file name or feeder row printed into the agent's context. Names are cleaned, lines are cut to a fixed length and feeder file text is never printed.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** the worst single event is one extra CI run or a watch that stops with a named line; no data, credential or money is exposed, so one event does not decide a customer's trust, but the same event on every merge would.

## Design

### D1. One rules read with three answers (item 1)

`rules_read` replaces both `gh api` reads. It is called from one place: inside the loop, after the MERGED/CLOSED/three-errors break and before the failure scan, only while the rules are not answered and the state is `OPEN*`.

- **Read:** `$rs_to gh api 'repos/{owner}/{repo}/rules/branches/main?per_page=100'`, whose `--jq` prints the number of `merge_queue` rules first and then one required name per line.
- **Answered:** rc 0 and a numeric first line. `REQUIRED_CHECKS` takes the rest. `QUEUE_RULE=1` needs the same three conditions as today: count of at least 1, a non-empty required set and a usable sync snapshot.
- **Also answered, as "no rules":** rc not 0 and a stdout body with `"status":"403"` and a message that starts `Upgrade to GitHub ` and ends `to enable this feature.` This is the plan limit on private free repositories (measured). It never changes on a retry.
- **Everything else is not answered:** timeout, 5xx, rate limit, any other 403 or 404, empty output with rc 0, a non-numeric first line. The error body is never used as names.
- Once answered, the rules are not read again in that poll.
- On an answer, one plain line: `queue mode on|off, N required checks`. On the first miss, one plain line that says the rules are not answered yet and syncs are held.

**Hold.** While the rules are not answered, no tick reaches the BEHIND sync arm, armed or not, and also not when the DIRTY block turned the state into BEHIND. The `behind_no_sync` stop (no usable sync script) stays immediate. The cost in a repository without a queue is at most ten ticks.

**DIRTY while not answered.** The DIRTY block still classifies the conflict. A real conflict still exits. A regenerable one is resolved and committed locally as today, and the push waits for the answer. The regen line says "pushing via sync-pr-behind.sh"; its wording changes to "a sync will push it" so that it stays true during a hold.

**Named stop.** Ten consecutive unanswered reads, counted on `OPEN*` ticks only (a fetch-error tick neither counts nor resets), print `[ship.phase7.rules_unread]` and end the poll. The line gives the cause from `gh_err_line`, says that the poll pushed nothing since, that a locally committed merge may be unpushed, and to re-arm after the reset time in `gh api rate_limit`.

### D2. Queue-ahead check inside the poll (item 2)

- One helper handles every `queued` reading: it sets the seen-armed latch, resets the idle count, touches the seen-queued marker (D4) and, on the first queued reading of the poll in queue mode, prints the `[ship.phase7.queued]` line and runs the check. The every-5th-tick read keeps printing a queued line when the position changes. The per-tick read prints only if no queued line has been printed yet, so an unchanged queue position still gives exactly one line.
- The check prints first: `[ship.phase7.queue_ahead] … reading (up to ~125s; this poll is alive)`.
- It runs `bash "$SYNC_ROOT/scripts/queue-ahead-conflicts.sh" "$PR"` under `timeout -k 5 120`, or without a limit where `timeout` is missing (the script has its own limits). The script starts no call after 55 s and limits each to 62 s, so 120 s covers it.
- Its exit code is not an error: rc 1 means conflict. The capture ends in `|| :`.
- It prints up to 20 lines that start with `conflict `, each cut to 300 characters, and the last `queue-ahead: state=…` line. No such line (killed, missing script) prints `state=unknown`. A pointer names "Conflict with an entry ahead" in `merge-queue-dequeue.md`.
- No result stops the poll. The check runs once per poll. The check before arming stays in the skill text.

### D3. A limit on every network read (item 3)

- `rs_to` moves above the first read. A plain start line `merge poll: PR N, start` prints before the `resolve-ship-branch` block.
- `$rs_to` goes in front of `st_read`, both `gh pr checks` reads, the `autoMergeRequest` read, the rules read and `git fetch origin main`. Child scripts with their own limits stay as they are.
- A killed state read is a `fetch-error` tick, so the existing three-in-a-row stop applies.
- A killed `gh pr checks` in the failure scan is a no-op tick, as any failed read is today. In the queue wait, rc 124 or 137 leaves the idle count **unchanged**. Other failures count as idle as today (row Q6-settled-error). Without this rule six hung reads would expire the wait and push.
- **Named exception:** the `headRefName` read inside `resolve-ship-branch (#13384)` has no limit. It runs only from a detached HEAD, once, before the loop and after the start line, and its text is pinned across three copies.
- Start, mode and first-miss lines carry no `[ship.phase7.` tag, because Grok's AwaitShell wakes on it, and avoid the words `MERGED`, `CLOSED` and `BEHIND detected`.

### D4. A queued tick is a wait (item 4)

- The queue state is read whenever queue mode is on, GitHub reported BEHIND and the armed read is exactly `false`, also when the PR was never seen armed and also after `queue_wait_expired`.
- `queued`: the tick is a wait through the D2 helper, with no sync text.
- `dequeued`: `dq_stop`, in every case. `--queue-state` deletes the marker when it reports a dequeue, so falling through would lose the report and could push.
- `MERGED` or `CLOSED`: skip the tick.
- `not_queued … armed`: as today.
- Anything else: the `disarmed` stop as today, only when the PR was seen armed and the wait has not expired. Otherwise today's path.
- After expiry, an armed read of `true` goes to the fallback sync as today, and an unreadable armed read also behaves as today. Today the armed read does not happen after expiry; the read is needed there because an expired poll whose PR is then enqueued prints the three lines each minute for the rest of the poll.
- **Marker.** Only the sync script's `--step` writes `<git-dir>/pr-queue-seen-<PR>`, and queued ticks no longer reach it. The helper touches that file on every queued reading, so a removal that leaves no event still reads as `dequeued`.

### D5. Feeder checks (item 5)

- `scripts/required-check-feeders.txt` (repo data, not plugin data): `<job name> TAB <required name> TAB will|may`, sorted, `#` comments. `detect-changes` is `may`; the others are `will`; `continue-on-error` jobs are left out.
- `plugins/soleur/scripts/required-check-feeds.sh <failing name> <required name>…` prints the sentence that follows the name. It reads the data file from the checked-out tree, strips one trailing ` (…)`, matches exactly, and prints a required name only if that name was passed as an argument. It never prints file text. It always exits 0.
- For a feeder: the required check `<name>` will fail (or may fail) when it reports, and a rerun of the failed job is the next step if the cause is known and random.
- For every other name, and with no data file, no match or no usable script: only that the name is not on the required list.
- The sentence "A non-required red does not block a merge-queue merge." is removed from both copies.
- The data lives in the repository because a customer repository can also have a required check called `test`, and a table shipped in the plugin would then make a false claim about it.

## Architecture Decision (ADR/C4)

- **ADR:** amend ADR-270 with `### Addendum 2026-12-31 (#13693): the poll's rules read has three answers`. It records T2, T3, T4 and T6, says that it supersedes "Every unreadable answer falls toward today's sync in the fence" for the rules read only, and lists the unread cases that still fall toward sync (never-armed `autoMergeRequest` error, non-timeout `gh pr checks` failure).
- **C4:** no change. Checked `model.c4`, `views.c4` and `spec.c4` under `knowledge-base/engineering/architecture/diagrams/` for the poll, the merge queue and the rules API. The model carries GitHub as one external system and does not model skill-level polls. This PR adds no actor, system, store or relationship: the same local plugin reads the same GitHub API.

## Files to Edit

| File | Change |
|---|---|
| `plugins/soleur/skills/ship/SKILL.md` | fence D1 to D5; "Queue mode", "Required-check failure exit" and "Queue-ahead check" paragraphs; `rules_unread` reaction; net size within the ceiling |
| `plugins/soleur/skills/merge-pr/SKILL.md` | the same fence change; the prose after it (queued, shard_red, rules_unread) and its "Queue-ahead check" sentence |
| `plugins/soleur/skills/ship/references/monitor-hygiene.md` | one rule: start line before the first network read, limit on each network read in the loop, a killed read is a failed read, fallback without `timeout`; it names the unlimited `git fetch`/`git push` in `sync-pr-behind.sh` |
| `plugins/soleur/skills/ship/references/queue-mode.md` | three answers, hold and stop; queued tick is a wait; what to do after `rules_unread`; the "falls toward sync" and #13693 sentences |
| `plugins/soleur/skills/ship/references/merge-queue-dequeue.md` | the poll now runs the check at the first queued reading, once per poll; replace "once per arm, not once per re-armed Monitor window" and the "rules read failed" residual |
| `plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh` | rows and harness changes below |
| `knowledge-base/engineering/architecture/decisions/ADR-270-merge-queue-with-advisory-codeql-and-post-merge-alert-gate.md` | addendum |
| `scripts/lib/test-affected-paths.sh` | entry for the new suite: its script, data file, `scripts/required-checks.txt`, `.github/workflows/` |
| `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv` | rows for the new suite, only if their guards ask for them |

## Files to Create

| File | Why |
|---|---|
| `plugins/soleur/scripts/required-check-feeds.sh` | lookup and sentence for D5; keeps about 300 bytes out of each fence copy |
| `scripts/required-check-feeders.txt` | the feeder table |
| `plugins/soleur/test/required-check-feeds.test.sh` | derives the feeders from `needs:` and tests the lookup; separate from the fixture suite so that a workflow-only PR runs a one-second suite, not a three-minute one |

## Implementation Phases

### Phase 1. Harness and failing rows

1. Harness `timeout` function in the shared mocks: for `gh` and `git` it drops the limit and calls the mock in the same shell; for every other command it runs the real binary, so V31 and R2b still see `timeout -k 5 60 bash …`. A few rows use a real 1 s limit through the PATH shim, which stays a bash script.
2. Tripwire: a `gh` file first in PATH that records the call and fails the row, so a read that skips the function mock cannot reach GitHub.
3. Rules mocks answer in the new form. The error mock prints a JSON error body on stdout and exits 1, as the real CLI does. The bare `"api "*) : ;;` mocks in older rows answer `0`.
4. Write the rows from Test Scenarios. Run the suite once and record which rows are red before the fence changes.

### Phase 2. Feeder table (D5)

5. Write the suite, then the data file and the script. The test derives feeders with a transitive walk over `needs:` in every workflow that owns a required check, minus `continue-on-error` jobs.

### Phase 3. The ship fence

6. Cut fence comments first and record the free bytes, so that each later edit has a known budget. Cut history and rationale that `queue-mode.md`, ADR-270 or a script header already hold. Keep comments that state a constraint on the next line.
7. D3 (`rs_to` up, limits, start line), D1, D4, D2, D5 in that order, with the suite's ship half after each.
8. Run `python3 scripts/lint-skill-body-budget.py --base origin/main`.

### Phase 4. The mirror

9. Apply the same change to merge-pr section 5.2. Diff the two copies: only the differences that exist today may remain.

### Phase 5. Text and record

10. Skill prose, the three reference files and the ADR addendum.
11. Search both skills, `references/`, `lib/` and ADR-270 for "read once at loop entry", "falls toward today's sync", "fail-open is deliberate", "does not block a merge-queue merge" and "first `[ship.phase7.queued]`". Every hit is changed or is history.
12. File two issues after a duplicate search: moving the loop into a script the fence calls (T1), and limits for `git fetch` and `git push` in `sync-pr-behind.sh`.

## Guard Contract

### Guard 1 - the poll never pushes on unread rules

**Property.** No tick runs `sync-pr-behind.sh --step` while the rules read has not been answered.

**Assembly.** The one dispatch line `bash "$SYNC_SNAP" "$PR" --step --fence` in each of the two fence copies, reached through one `elif` chain. Every path into the chain passes the hold: GitHub's BEHIND, BEHIND from the DIRTY block (clean merge-tree and regen), after `queue_wait_expired`, and armed, disarmed or unread `autoMergeRequest`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Map "not answered" to `QUEUE_RULE=0` and answered | RED |
| 2 | Delete the hold from the chain | RED |
| 3 | Hold only on `real_behind == 1` (DIRTY path open) | RED |
| 4 | Accept rc 0 with an empty or non-numeric first line | RED |
| 5 | Use the JSON error body as required names | RED |
| 6 | Match any 403 as "no rules" | RED |
| 7 | Remove the stop, or reset the miss count on a fetch-error tick | RED |
| 8 | Hold forever: ignore an answered `0` | RED |
| 9 | Harness: the error mock prints nothing on stdout | RED (the row asserts the body was printed) |
| 10 | Apply mutation 2 to the merge-pr copy only | RED |

**Anchor.** Row Q2 (answered without a queue) must still sync on the same tick, in the same run that shows the unread rows with no `--step` call.

**Threat model.** Accident, not attack: API outage, rate limit, plan limit, an edit that folds three answers into two. A person who edits the fence to push is out of scope.

### Guard 2 - every network read in the fence is limited

**Property.** Every `gh` or network `git` call in the fence text has `$rs_to` directly in front, except the pinned `headRefName` read.

**Assembly.** A static census over the extracted text of both copies, with comments and quoted advice removed: `gh`, `git fetch`, `git pull`, `git push`, `git ls-remote`, at any position (start of line, after `$(`, `<(`, `&&`, `|`). Child scripts are listed by name with where their own limit is.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `$rs_to` from `st_read` | RED |
| 2 | Remove it from one of the two `gh pr checks` reads | RED |
| 3 | Remove it from `git fetch origin main` | RED |
| 4 | Add a new bare `gh run list` | RED |
| 5 | Define `rs_to` after the first read | RED |
| 6 | Harness: the extraction returns an empty text | RED (exact read count per copy) |
| 7 | Must pass: a `gh pr merge` command inside an echoed sentence | GREEN |

**Anchor.** A behaviour row with a really hanging `gh` and a 1 s limit reaches the three-in-a-row stop.

**Threat model.** A later edit that adds a read and forgets the limit. A read hidden in a new child script is out of reach; the census lists the known children, so a new `bash "$SYNC_ROOT/…"` call turns it red.

### Guard 3 - the feeder table matches the workflows

**Property.** The set of `(job name, required name)` rows equals the set derived from `needs:`.

**Assembly.** Every workflow file whose job name is in the required set (`scripts/required-checks.txt` plus `cla-check` and `cla-evidence`, which that file does not list), and the transitive `needs:` of those jobs.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete one row | RED |
| 2 | Add a row for a job that no required check needs | RED |
| 3 | Add a job to the `needs:` of `test` in a workflow copy | RED |
| 4 | Add an indirect dependency (a needs b, b needs c) in a copy | RED |
| 5 | Drop `continue-on-error` from `push-dedupe` in a copy | RED |
| 6 | Write `detect-changes` as `will` | RED |
| 7 | A required job is missing from all workflows (renamed) | RED |
| 8 | Harness: no workflow files found | RED (floor on required jobs found) |
| 9 | Must pass: `needs:` written as a string instead of a list | GREEN |

**Anchor.** The derived set is printed on failure as a ready-to-paste table, computed from the workflows and never from the table.

**Threat model.** Drift through ordinary workflow edits. A job that is not in `needs:` but influences a required check another way is out of scope.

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
  command: bash plugins/soleur/scripts/required-check-feeds.sh test-scripts test
  expected_output: "required check 'test' will fail"
```

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** the CTO agent ruled nine forks on 2026-12-31 (`knowledge-base/project/specs/feat-one-shot-merge-watch-reads-and-queue-state/decision-challenges.md`) and named three further risks, all in the design: the lost marker writer (D4), the error body on stdout (D1) and the unlimited `git fetch` (D3).

No user interface, legal, marketing, finance, sales, support or operations effect. Product was not flagged and no UI file is touched.

## Open Code-Review Overlap

None. The open `code-review` issues were searched for each planned file name.

## Test Scenarios

Every behaviour row runs against both copies.

| Row | Scenario | Expected |
|---|---|---|
| U1 | rules read fails once, then answers with a queue; armed, BEHIND | no `--step`; first-miss line once; `queue mode on, 1 required checks`; `queue_wait` |
| U2 | rules read always fails, armed BEHIND | `[ship.phase7.rules_unread]` at the 10th miss; no `--step` |
| U3 | rules read always fails, PR not BEHIND | the same stop |
| U4 | rules read always fails, disarmed BEHIND | the same stop, no `--step` |
| U5 | rules read fails, DIRTY with a clean merge-tree | no `--step` until answered |
| U6 | answered without a queue (Q2 family) | sync on tick 1 as today |
| U7 | required names missing from the answer (rc 0, no numeric line) | not answered; no `--step` |
| U8 | plan-limit 403 body | answered as no rules; syncs |
| U9 | rate-limit 403 body | not answered; no JSON in any later line |
| U10 | a fetch-error tick between misses | the count continues; stop at the 10th miss |
| U11 | no usable sync script, rules unread, BEHIND | `behind_no_sync` at once |
| W1 | state read hangs on every tick, 1 s limit | start line first, `fetch-error` three times, stop |
| W2 | state read hangs on one tick | goes on to MERGED |
| W3 | queue-wait `gh pr checks` killed on seven ticks | no `queue_wait_expired`, no `--step` |
| W4 | no `timeout` binary (R14 family) | reads run without a limit; the poll works |
| N1 | queue on, armed `false`, BEHIND, `queued`, merged at tick 12 | exactly one `[ship.phase7.queued]`, MERGED; none of `auto-sync attempt`, `kind=queued`, `sync_noop` |
| N2 | N1, then a removal | `[ship.phase7.dequeued]` |
| N3 | N1, then `not_queued` with `removal=none` (real sync script) | `[ship.phase7.dequeued]` through the marker |
| N4 | never seen armed, `dequeued` | `[ship.phase7.dequeued]`, no `--step` |
| N5 | after `queue_wait_expired` the PR becomes queued | no further `auto-sync attempt` |
| N6 | after `queue_wait_expired`, armed `true` | the fallback sync runs as today |
| A1 | queued, stub answers `conflict` with file lines, rc 1, under errexit | marker and names once; the poll goes on to MERGED |
| A2 | queued, stub answers `clean` | one result line |
| A3 | queued, stub hangs (short limit) | `state=unknown`; MERGED reached |
| A4 | never queued | the stub is never called |
| A5 | queued, script missing or 40 conflict lines of 2,000 characters | `state=unknown`; at most 20 lines of 300 characters |
| F1 | red `test-scripts (3/12)`, `test` required | "required check 'test' will fail"; old sentence absent |
| F2 | red `detect-changes`, `tenant-integration-required` required | "may fail" |
| F3 | red `lint`, or no data file, or no usable root | only "not on the required list" |
| F4 | red `test-scripts`, `test` not required in this repository | only "not on the required list" |

Rows that change because the behaviour changes on purpose: Q3 and Q3b (a rules error synced as today), Q14k (expected `sync_noop`), S1 and the `X_SHARD_SHAPE` pattern, the parity token lists and the verb census. All other rows keep their expectations. A row that turns red without being on this list is a regression, not a fixture to update.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "three states for the merge-queue rule read (yes, no, not answered)" | D1 | mapped |
| 2 | "Not answered never counts as \"no\" and never leads to a sync push" | D1 hold, Guard 1 | mapped |
| 3 | "re-read each tick, named stop after a fixed number of misses, print the state once at the start" | D1 | mapped |
| 4 | "A repository that answers \"no rule\" keeps today's sync" | D1, U6, U8 | mapped |
| 5 | "The same holds for the required-checks read" | D1 (one read serves both) | mapped |
| 6 | "at the first queued reading of a poll the block runs queue-ahead-conflicts.sh itself, once, with a time limit; unknown or timeout is printed and never stops the poll" | D2 | mapped |
| 7 | "a start line before the first network read, a time limit on every network read, a read that hits the limit counts as a failed read" | D3 | mapped |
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
| `queue-mode.md`, `merge-queue-dequeue.md` | — | inferred — justification: both state the replaced rules as current; an agent that reads them would act on the old behaviour |
| ADR-270 addendum | — | inferred — justification: the ADR records the opposite decision; leaving it makes the record false |
| `test-affected-paths.sh` and the two suite tables | — | inferred — justification: without the entry a workflow-only PR does not run the derivation test |
| `git-dir` marker touch (D4) | — | inferred — justification: item 4 removes the marker's only writer, and "the dequeue and disarm exits stay as they are" needs it |
| Queue read after `queue_wait_expired` (D4) | asks 9 | asked |
| Two follow-up issues | — | inferred — justification: known gaps that this PR leaves open need a tracked record |

### Split Assessment

- Subsystems touched: 3 — `plugins/soleur`, `scripts`, `knowledge-base`
- Planned files: 13 | Estimated changed lines: 750
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. The operator asked for one PR, and five PRs on one fence would conflict with each other.

## Sharp Edges

- **The harness can hide a missing limit.** The in-shell `timeout` function makes `gh` with and without `$rs_to` look the same, so Guard 2's static census is the only check of the prefix. Do not drop it.
- **A real `timeout gh` skips the function mocks** and would call GitHub from a test. The tripwire in Phase 1 step 2 exists for that.
- **`gh pr checks` exits non-zero for pending and failed checks.** Only 124 and 137 mean killed. A test on `rc != 0` would freeze the idle count for ever.
- **`"api "*) : ;;` mocks answer empty with rc 0**, which is now "not answered". They must answer `0`, or the older rows stop at tick 10 with the wrong reason.
- **A marker left by an earlier poll** can make a re-armed PR read `dequeued` once. The recipe's first step runs `--queue-state`, which consumes the marker. This exists today; it can now happen a little more often.
- **Bytes.** Do not raise the ceiling. Do not save bytes by shortening a line that a row or `pr-merge-poll.test.ts` pins.
- **Ticks are not minutes under an outage.** With every read limited to 65 s, a fully hung API ends in the three-in-a-row stop after about 6 minutes.

## Acceptance Criteria

- [ ] AC1. With the rules read unanswered, no fixture row for either copy records a `--step` call, and the tenth consecutive miss prints `[ship.phase7.rules_unread]` and ends the poll (U1 to U5, U7, U9, U10).
- [ ] AC2. An answer of "no queue", or the plan-limit 403, syncs on the first BEHIND tick as today (U6, U8).
- [ ] AC3. The poll prints its start line before the first network read, and the mode with the number of required checks once.
- [ ] AC4. The first queued reading of a poll runs `queue-ahead-conflicts.sh` exactly once. `conflict`, `clean`, killed and missing all continue to MERGED (A1 to A5).
- [ ] AC5. The static census finds `$rs_to` in front of every `gh` and network `git` call in both copies, with the `headRefName` read as the one exception, and W1 to W4 pass.
- [ ] AC6. A queued PR that is BEHIND prints exactly one `[ship.phase7.queued]` line per queue position and none of `auto-sync attempt`, `kind=queued`, `sync_noop`. A removal still ends with `[ship.phase7.dequeued]` (N1 to N5).
- [ ] AC7. `git grep -n "does not block a merge-queue merge" -- plugins/soleur/skills` returns nothing, and F1 to F4 pass.
- [ ] AC8. `required-check-feeds.test.sh` derives the feeders from `needs:`, fails on a missing and on a stale row, and runs for a change under `.github/workflows/`.
- [ ] AC9. Each mutation in the Guard Contract was applied once to a scratch copy and gave the listed result; the PR body lists them.
- [ ] AC10. `python3 scripts/lint-skill-body-budget.py --base origin/main` passes with no ceiling change.
- [ ] AC11. ADR-270 has the addendum, and no current text in the two skills or `ship/references/` still says that an unread rule falls toward the sync.
- [ ] AC12. Locally only the affected suites ran: `ship-phase-7-poll-fixtures.test.sh`, `required-check-feeds.test.sh`, `pr-merge-poll.test.ts`, `components.test.ts`, `completion-floor.test.sh`, the type check and the pre-ready guards. The full run is CI's required `test` check on the pushed head.
- [ ] AC13. The PR body has `Closes #13693` and names the two follow-up issues.
