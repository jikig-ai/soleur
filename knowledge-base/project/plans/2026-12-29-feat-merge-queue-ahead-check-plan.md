---
title: "feat(ship): check the merge-queue entries ahead, and make waits survive a stopped session"
date: 2026-12-29
type: feat
slug: feat-merge-queue-ahead-check
branch: feat-one-shot-merge-queue-ahead-check
pr: 14958
lane: cross-domain
brand_survival_threshold: none
---

# feat(ship): check the merge-queue entries ahead, and make waits survive a stopped session

## Overview

A pull request can wait for hours in the merge queue behind another one that changes the same lines, and is removed when that one merges. The ship instructions compare a queued PR with `main` only. This plan adds:

- **(A)** one small read-only script that trial-merges a PR with every queue entry ahead of it and names the conflicting files, plus the instructions that run it directly before arming and once more when the PR enters the queue;
- **(B)** a short reference with four rules for waits that would otherwise need a running session, with the operator's addition that an operator-set merge order wins.

Sources: retrospective proposals 02 (steps 1, 2 and 4) and 04 of the PR 14839 run, both approved by the operator on 2026-12-29 with amendments. They are local, gitignored files, so their content is restated here. There is no tracking issue; PR 14839, 14860, 14870 and 14706 are merged and are cited without a closing keyword.

Spec lacks valid `lane:` — defaulted to cross-domain (TR2 fail-closed). There is no spec.md; the change itself is engineering only.

## Research Insights

**Premise Validation (2026-12-29).** `gh pr view`: 14839, 14860, 14870, 14706 and 14582 are all MERGED. The PR 14839 timeline shows two removals with reason `merge_conflict`: queued 2026-12-28 20:23:41 and removed 2026-12-29 00:03:52 (PR 14860 had merged at 23:22:01); queued 11:23:33 and removed 13:04:41, the second PR 14870 merged. In neither case did GitHub put the PR back by itself; auto-merge was enabled again by hand 10 h and 3 h later. No open issue covers this. No open code-review issue names the touched files.

**Property List.**

1. Before arming, and again on entering the queue, the agent knows which entries ahead conflict with this PR, and in which files.
2. A read that failed is reported as unknown and never as clean.
3. On a conflict the operator learns the expected delay at once, and the agent has a prepared resolution and a rule for waiting or leaving.
4. Nothing is pushed to a queued PR.
5. Each PR in an agreed order has a next step that needs no session, or the operator was told that it has none.

**Cut List.**

- List tests on the combined tree (proposal 02 step 3): out of scope by operator decision.
- A new merge-order mechanism: the existing `## Operator Holds` entry with `Gate: pr-merged <N>` already records and evaluates it.
- A separate `--pair` mode for the replay: the replay runs the real script against a stub `gh`, so no extra mode ships.
- A change to the Phase 7 poll fence: the fence already prints `[ship.phase7.queued]`; the instruction reacts to that line. The fence and its merge-pr mirror stay byte-identical.

**Measured commands (git 2.56.1, run 2026-12-29 in this worktree).**

| Command | Result |
|---|---|
| `git merge-tree --write-tree --name-only --no-messages 69c521ec… 9dbc7f9c…` | rc 1; tree OID, then `apps/web-platform/server/pdf-chapter-router.ts` |
| same, `69c521ec… f08ac9d7…` | rc 1; tree OID, then `tests/scripts/test-argv-bearer-sweep.sh` |
| same, `9dbc7f9c… f08ac9d7…` (PR 14860 x 14870) | **rc 0**; tree OID only: a real clean pair, which the proposal had not tested |
| same, with an object that does not exist | **rc 1 with empty stdout** ("not something we can merge"), the same code as a conflict |
| same, unrelated histories | rc 128 |
| `git -c core.quotePath=true merge-tree …` with a newline, ESC and `é` in the file name | one line, `"we\nird\033[31m\303\251"`: control characters cannot reach the output |
| `gh api graphql` on `pullRequest(number:N){headRefOid mergeQueueEntry{position} mergeQueue{entries(first:100){totalCount pageInfo{hasNextPage} nodes{position state estimatedTimeToMerge pullRequest{number headRefOid}}}}}` | works for a queued PR and for a draft PR that is not queued (`mergeQueueEntry: null`, `mergeQueue` still filled); one query gives everything |
| last 12 successful `pull_request` runs of `ci.yml` | 38 to 75 minutes, one 2-minute outlier |

So rc 1 alone does not prove a conflict: a conflict is rc 1 **and** a tree OID line **and** at least one file name.

**Byte headroom.** `plugins/soleur/skills/ship/SKILL.md` is 273904 bytes; its ceiling is 273955 (`plugins/soleur/test/skill-body-budget.json`, read from the merge base). `ready-run-wait.md` asks for 50 bytes of headroom, so the net change may be at most +1 byte. `merge-pr/SKILL.md` (55866 bytes) and the references have no ceiling.

**Tests that pin the text of the touched files** (`git grep` over `plugins/soleur/test`, `.claude/hooks`, `scripts`, `tests`, `apps/web-platform/test`). None pins a sentence this plan changes; the ones that could react are:

| File | Tests that read it | What to keep |
|---|---|---|
| `merge-queue-dequeue.md` | `plugins/soleur/test/arm-check-sites.test.sh` | the one arm line, the arm-check link, the fetch line and the sentence "When it is armed, do not re-arm." No new `gh pr merge … --auto` and no text that assigns the arm check's head variable |
| same | `monitor-pr-checks.test.sh`, `sync-pr-behind.test.sh`, `.claude/hooks/pre-merge-rebase.test.sh`, `cron-bot-pr-reaper.test.ts` | they pin the file **name** and the heading "Armed and green but never enqueued" in script output; do not rename either |
| `ship/SKILL.md`, near the edit | `arm-check-sites`, `concurrent-ship`, `ci-head-verdict` (row L2, the ready chain), `pr-merge-poll.test.ts`, `ship-phase-7-poll-fixtures.test.sh` (fence tokens and mirror parity), `workflow-fidelity.test.ts` | leave the ready chain, the lock block and the poll fence untouched. `pr-merge-poll.test.ts` bans "once/after/until the poll … prints" and any "any poll exit" clause without its carve-out in every skill file |
| `ship/SKILL.md`, elsewhere | `admin-merge-ready-wiring`, `changed-path-readers`, `collision-precheck`, `components.test.ts`, `deploy-arm`, `fullsuite-merge-gate.test.ts`, `go-hold-routing`, `net-issue-flow`, `pr-overlap-preflight`, the `ship-*` suites, `token-sweep-registry`, `web-platform-runtime-plugin-trigger.test.ts`, `scripts/followthrough-predicate-parity.test.sh`, `tests/scripts/argv-bearer-sweep/`, `tests/scripts/trio-baseline.tsv` | sections this plan does not touch |
| `merge-pr/SKILL.md` | `admin-merge-ready-wiring`, `arm-check-sites`, `ci-head-verdict` L2, `concurrent-ship`, `pr-merge-poll.test.ts`, `ship-phase-7-poll-fixtures.test.sh` (mirror parity) | the inline ready chain, the lock block, the mirrored fence |
| all three, and new files | `apps/web-platform/test/plugin-root-anchoring.test.ts` (W4a/W4b), `components.test.ts` (references are named by markdown link), the harness-parity suites, `scripts/lint-skill-body-budget.py` | links to `merge-queue-dequeue.md` use `${CLAUDE_PLUGIN_ROOT}/…`; the new reference must not carry that token |

The paragraph moved out of `ship/SKILL.md` ("This complements the PreToolUse hook …", 589 bytes) is pinned by no test.

**New-script obligations.** The token sweep (`scripts/token-sweep-registry.tsv`) selects `changed-path-readers.test.sh` (literal `--name-only`) and `plugin-root-anchoring` for this diff. Its census matches `git diff|log|show` readers, not `merge-tree` (precedent: `resolve-regenerable-conflicts.sh`). A sibling `*.test.sh` in `plugins/soleur/scripts/` is registered by `SUITE_GLOBS`; `scripts/suite-shard-legs.tsv` and `scripts/suite-durations.tsv` take one row each from their own generator.

**Learnings applied.**

- `knowledge-base/project/learnings/2026-12-02-my-queue-read-checked-one-entry-and-called-it-the-queue.md`: say how many entries were listed and how many were checked.
- `knowledge-base/project/learnings/2026-12-04-a-signal-over-a-shared-ledger-must-be-ruled-per-caller-timing.md`: a combined fetch left `main` in `FETCH_HEAD` and compared `main` with itself. The script merges by the SHA from the API and never reads `FETCH_HEAD`.
- `knowledge-base/project/learnings/2026-12-04-a-stacked-branch-after-its-base-squash-merges-needs-the-replay-tree-not-a-merge.md`: a stacked PR can read clean and conflict after the squash.
- `knowledge-base/project/learnings/2026-04-03-git-env-var-leak-resolve-git-root-test.md`: fixtures clear every `GIT_*` variable.
- `knowledge-base/project/learnings/2026-09-23-compressing-prose-to-fit-a-byte-ceiling-dropped-the-conditions-that-made-it-correct.md`: make room by moving a paragraph, not by compressing sentences.

**Research decision.** Local only. Stack detectors answered `stack=none`; the change is bash and Markdown, so no stack skill applies. No external research: the platform facts were read from the live API.

## Research Reconciliation — Brief vs. Codebase

| Brief | Reality | Plan response |
|---|---|---|
| merge-tree rc=1 is a conflict | rc 1 is also returned for a missing object, with empty output | the script needs rc 1 plus an OID line plus a file name; everything else but a clean rc 0 is `unknown` |
| "a pair without a conflict must print nothing" | a fully silent run looks the same as a script that never ran | nothing is printed **for the pair**; each run ends with one summary line of counts (CTO ruling R2) |
| the clean case "is not yet tested" | PR 14860 x 14870 is a real clean pair (rc 0) | it is the third replay row |
| add the text to ship/SKILL.md or a reference | 51 bytes of room | references, plus a pointer paid for by moving one 589-byte paragraph |

## Files to Create

- `plugins/soleur/scripts/queue-ahead-conflicts.sh` — the read-only check (about 100 lines with header).
- `plugins/soleur/scripts/queue-ahead-conflicts.test.sh` — its suite: synthesized git repositories and a stub `gh`.
- `plugins/soleur/skills/ship/references/unattended-waits.md` — part (B), about 3 KB, without the plugin-root token.

## Files to Edit

- `plugins/soleur/skills/ship/references/merge-queue-dequeue.md` — new section "Conflict with an entry ahead", placed before "Queued and projected to conflict with main"; the "Loaded from" sentence names it.
- `plugins/soleur/skills/ship/SKILL.md` — one pointer paragraph in "CI Status Check", a few words at `[ship.phase7.queued]` in the "Queue mode" paragraph, one explanatory paragraph moved out.
- `plugins/soleur/skills/ship/references/queue-mode.md` — receives the moved paragraph beside "Standalone guard".
- `plugins/soleur/skills/merge-pr/SKILL.md` — the same pointer in 5.1 (before "Merge gate") and the same few words at `[ship.phase7.queued]` in 5.2.
- `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv` — generator output for the new suite.

## Open Code-Review Overlap

None. No open `code-review` issue names `ship/SKILL.md`, `merge-pr/SKILL.md` or `merge-queue-dequeue.md`; the other files are new or generated.

## User-Brand Impact

- **If this lands broken, the user experiences:** a wrong line in the agent's status message ("conflicts with an entry ahead" or its absence) while a PR waits; the PR itself is merged or refused by GitHub exactly as today.
- **If this leaks, the user's data is exposed via:** nothing new. The script prints PR numbers and file paths the repository already shows, and sends no data anywhere except the existing `gh` reads.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** none, because the script only reads and the text only changes when an agent reports or waits; no user data, money or credential is involved.

`threshold: none, reason: a read-only merge-queue check and ship instructions; no user data, credential or production path is touched.`

## The script

`bash "${CLAUDE_PLUGIN_ROOT}/scripts/queue-ahead-conflicts.sh" <pr-number>` runs inside any checkout of the PR's repository.

**Reads, in order.**

1. One `gh api graphql` query (shape in Research Insights) with `--jq`, giving this PR's head, its own position or `-`, `totalCount`, `hasNextPage` and one row per entry. GitHub supplies the base branch's queue through `pullRequest.mergeQueue`, so no branch name is hard-coded.
2. "Ahead" is every entry when this PR is not queued, and only entries with a lower position when it is. This PR's own entry is never compared with itself.
3. `git fetch` of the base branch, and of `refs/pull/<n>/head` for each head that is not present locally, with `--no-tags --no-write-fetch-head`. The trial merge uses the SHA from the API. A head that moved since the read is therefore absent or unchanged, never silently replaced.
4. Per entry: `git -c core.quotePath=true merge-tree --write-tree --name-only --no-messages <entry-head> <pr-head>`.

**Per-entry verdict.**

| Observation | Verdict | Printed |
|---|---|---|
| rc 1, first line is an OID, one or more names | conflict | `conflict ahead=#<n> pos=<p> entry_state=<s> eta_min=<m or unknown> files=<a, b>` |
| rc 0, an OID, and the merge base of the two heads is on the fetched base branch | clean | nothing |
| rc 0, but the merge base is not on the base branch (a stacked PR: clean here can conflict after the squash) | unknown | `unknown ahead=#<n> pos=<p> reason=stacked` |
| object missing after the fetch, or any other rc or output | unknown | `unknown ahead=#<n> pos=<p> reason=<fetch or merge-tree>` |

**Last line, always exactly one:** `queue-ahead: state=<clean|conflict|unknown|no-queue> pr=<n> listed=<L> checked=<C>`, with `reason=<word>` added for a queue read that failed, was paginated (`hasNextPage`, or fewer rows than `totalCount`), or could not be parsed. `listed` counts entries ahead; `checked` counts those with a clean or conflict verdict.

**Exit code:** 0 clean or no queue, 1 at least one conflict, 2 unknown (usage error included). A conflict wins over an unknown in the exit code, and `checked` below `listed` still shows the gap. **The last line is the authority:** a run without it is unknown whatever its exit code, because a crashed or killed script can also exit 1.

**Constraints.** No `set -e` surprises: every rc is captured at the call. `GIT_DIR` and its relatives are unset as in `required-absent-startup-failure.sh`. Every number and SHA from the API is checked against an explicit digit or hex class before it is used or printed. No `timeout`, no `jq` binary, no GNU-only flag: `gh --jq` parses, and a hung call is cut by the caller and reads as unknown, since the last line is missing. An older git without `merge-tree --write-tree` gives a usage error and reads as unknown. The script writes objects and the base's remote-tracking ref only: never a branch, the index, the working tree, `FETCH_HEAD`, GitHub or the PR. `--help` prints the output contract.

## The text

### merge-queue-dequeue.md, new section

> ## Conflict with an entry ahead
>
> The next section compares a queued PR with `main` only. An entry **ahead** that changes the same lines removes this PR when it merges (reason `merge_conflict`), often hours later: PR 14839 lost 3 h 40 min in the queue and then a new CI run to PR 14860, and was removed a second time by PR 14870. So run this read-only check directly before the arm check, and again at the first `[ship.phase7.queued]` line:
>
> ```bash
> N=<pr-number>; bash "${CLAUDE_PLUGIN_ROOT}/scripts/queue-ahead-conflicts.sh" "$N"; echo "rc=$?"
> ```
>
> Read the last line (`queue-ahead: state=…`). No such line means unknown, whatever the exit code.
>
> - `clean` or `no-queue`: continue.
> - `unknown`: never report it as clean. Run it once more; if it stays unknown, say so with its `reason=` in the status message and continue. It never blocks arming and is never a reason to leave the queue.
> - `conflict`: do these in order.
>   1. **Tell the operator at once**: the PR ahead, the files, and the expected delay. The delay is `eta_min` (until the other PR merges and this one is removed) plus one full CI run (38 to 75 minutes when measured on 2026-12-29) plus a new wait from the end of the queue.
>   2. **Prepare the resolution off the PR branch**, in a detached scratch worktree of this PR's head. Push nothing while the PR is queued.
>   3. **Leave only when the fix can be pushed now**: a commit on this PR alone, not a merge or cherry-pick of the other branch, whose trial merge is clean against both the entry's head and `origin/main`. Then dequeue with step 2 of the next section, push, and re-arm through "Recover" step 3 after `soleur:review`; run this check again first. CI has to run again either way, so leaving early only starts it sooner.
>   4. **Otherwise wait.** When the other PR merges, GitHub removes this one; in both measured cases it did not put it back. Redo the resolution against `origin/main`, then follow "Recover". Nothing but a session does this, so say it in the status message (the ship reference on unattended waits, rule 2).
>
> **Before arming, the same choice applies without a dequeue:** push a fix that is clean against both and arm after its review; otherwise arm anyway and report the delay, because an armed PR still merges without a session if the entry ahead drops out. A conflict with `origin/main` itself is the ordinary conflict route, and a standing hold still blocks arming.
>
> A foreseen removal, or leaving for it, uses up the one allowed re-enqueue ("Recover" step 4).
>
> **Not seen by this check:** two entries that conflict only in combination, an entry that joins or moves ahead later, and a break without a text conflict (PR 14582 failed a list test after another PR had added a file).

### ship/SKILL.md pointer (513 bytes with its blank line)

> **Queue-ahead check, directly before the arm check and again at the first `[ship.phase7.queued]`:** `bash "${CLAUDE_PLUGIN_ROOT}/scripts/queue-ahead-conflicts.sh" PR_NUMBER`. If its last line is not `state=clean` or `state=no-queue`: [merge-queue-dequeue.md](${CLAUDE_PLUGIN_ROOT}/skills/ship/references/merge-queue-dequeue.md) ("Conflict with an entry ahead"). Before arming or disarming for a merge order, before promising a watch, and after a restart: [unattended-waits.md](./references/unattended-waits.md).

Place it immediately before "**Arm only through the arm check**". In the "Queue mode (#9710)" paragraph, `[ship.phase7.queued]` gets "; first time: run the queue-ahead check". Budget: the moved paragraph frees 590 bytes with its blank line, so both additions together may use at most 591.

The moved paragraph goes to `queue-mode.md` with two changes: the hook link gets one more `../`, and "this loop" becomes "the Phase 7 poll".

### unattended-waits.md

> # Waits that must not need a running session
>
> Sessions stop: the computer sleeps or restarts, or the session ends. On 2026-12-29 auto-merge on PR 14839 stayed off so that PR 14706 could go first, with the agreement "if it is not queued by 03:00 UTC, I go first". Both sessions stopped at about 01:00 and nothing acted on the limit until 09:49. Read this before arming or disarming for a merge order, before promising a watch, and after a restart.
>
> 1. **Merge order: first come, first merged.** Do not keep or switch auto-merge off for an agreed order while the other PR is not in the queue yet. The later PR redoes its part. An order agreed between sessions, or proposed by an agent, is not an operator's order.
>    **If the operator sets the merge order, that order wins.** Record it under `## Operator Holds` in the plan of the PR that goes second, with `Gate: pr-merged <N>` (format and evaluation: the ship reference on operator holds). Keep auto-merge off until the gate is true, also when N is already queued, because N can still drop out. After N merges, expect a sync and a new CI run. If N closes without merging, the hold never clears: report that.
>    This rule is about order only. Switching auto-merge off to push a fix, or for any other hold, stays as written where that step is described.
> 2. **If auto-merge is off, say in the status message what happens when the session stops**: what the PR waits for, that nothing will move it, and what the operator can type to resume. A time limit agreed with another session is not something that acts.
> 3. **Before promising the operator a watch**, ask for the computer to be kept awake for that period, or put the checks into a scheduled workflow. Without one of the two, do not promise the watch; name the period that will not be watched.
> 4. **After a restart, first read which waits have expired**: agreed limits, promised watches, the queue place, whether auto-merge is on. Report the gap with its start and end times before doing anything else.
>
> **The test:** for each PR in the order, name the next step that needs no session. If there is none, the operator has been told.
>
> **Limit.** These rules would not have merged PR 14839 that night. Its CI run had also failed, twice and for unrelated reasons, and `main` conflicted by the morning.

### merge-pr/SKILL.md

The same pointer before "**Merge gate.**" in 5.1, with `<number>` and full `${CLAUDE_PLUGIN_ROOT}/skills/ship/references/…` links for both files, and "(first time: run the queue-ahead check of 5.1)" at `[ship.phase7.queued]` in 5.2.

The wording above is the target. The implementer may adjust a phrase to satisfy a pin, but not drop a condition.

## Implementation Phases

1. **Test first.** Write `queue-ahead-conflicts.test.sh` with the rows of the Guard Contract and see it fail for the missing script. The stub `gh` holds raw API JSON and runs the script's own `--jq` expression through real `jq`, refuses any other argv shape, and logs refusals; every row asserts an empty refusal log. Fixtures use a local bare "origin" with `refs/pull/<n>/head`, a private `TMPDIR`, and a cleared `GIT_*` environment.
2. **Script.** Implement the contract; run the suite, `bash -n`, and shellcheck through the repository's polite wrapper.
3. **Replay (local, not committed).** With a stub `gh` in the scratch directory that serves the recorded heads, run the real script for the three pairs in the acceptance criteria.
4. **Text.** Edit the references, `ship/SKILL.md` and `merge-pr/SKILL.md`; measure the byte count; `git add` the new suite, then run `python3 scripts/regenerate-shard-manifest.py --incremental --write`.
5. **Ready.** Commit, push, and rely on CI. Locally run only the affected suite, the syntax checks and the pre-ready guards of `ready-run-wait.md` (the repo-wide guards block and the token-sweep block). No other local suite. If `suite-*.tsv` conflicts with `main`, take `main`'s copy and regenerate.
6. **Use it.** Run the new check on PR 14958 itself before arming and at its first `[ship.phase7.queued]`.

## Guard Contract

### Guard 1 — queue-ahead verdict

**Property.** The script reports `state=clean` only when every entry ahead of the PR was read and trial-merged without a conflict.

**Assembly.** One producer: the entry rows of the single GraphQL read, walked by one loop, each through one classify function, whose three counters (conflict, unknown, clean) are the only inputs of the last line. Everything that can shrink the set passes through that read (pagination, a null queue, the position filter) or through that function (fetch, object presence, merge-tree rc and output, merge base).

**Threat model.** Accidental drift: a failed read, a changed API shape, a later edit that treats an odd exit code as clean. Accepted residuals, by name: conflicts only in a combination of entries, entries that arrive after the read, breaks without a text conflict, and a merge driver GitHub does not run.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | treat merge-tree rc 1 with empty output as clean, or as a conflict | RED: the missing-object row wants `unknown … reason=fetch` |
| 2 | drop the `gh` rc check, so a failed read yields zero entries | RED: the failed-read row wants `state=unknown`, rc 2 |
| 3 | stop the loop after the first entry | RED: the row with a clean first and a conflicting second entry |
| 4 | drop the `hasNextPage` / `totalCount` check | RED: the paginated row |
| 5 | drop the position filter for a queued PR | RED: the row whose only conflict is **behind** the PR wants `clean` |
| 6 | drop the merge-base check | RED: the stacked row wants `reason=stacked` |
| 7 | count an unknown entry as checked | RED: the row with one conflict and one unknown wants rc 1 and `listed=2 checked=1` |
| 8 | print a line for a clean pair | RED: the clean row compares the whole stdout with the one summary line |
| 9 | (suite) make the stub `gh` answer any argv | RED: a row calls the stub with a wrong shape and wants a refusal |
| 10 | (suite) neuter `fail()` | RED: the instrument self-test exits non-zero |

Must-PASS rows that are not the canonical case: a PR that is not queued (all entries count), a repository without a merge queue (`no-queue`, rc 0), an empty queue (`listed=0`, clean), a null estimate (`eta_min=unknown`), and an entry head that exists only on the remote and is fetched. One row records refs, `HEAD`, index, working tree and `FETCH_HEAD` before and after and wants them equal, the base's remote-tracking ref excepted.

## Observability

```yaml
liveness_signal:
  what: "the script's last stdout line, queue-ahead: state=..., quoted in the ship status message"
  cadence: "twice per PR: before arming and at the first [ship.phase7.queued]"
  alert_target: "the operator, through the session's status message"
  configured_in: "plugins/soleur/skills/ship/SKILL.md, CI Status Check"
error_reporting:
  destination: "stdout of the session that runs it; the script runs on the operator's machine and has no server side"
  fail_loud: "state=unknown with reason=, exit 2; a missing last line is defined as unknown"
failure_modes:
  - mode: "queue read fails, is paginated or changes shape"
    detection: "state=unknown reason=<word>"
    alert_route: "status message"
  - mode: "one entry cannot be fetched or merged"
    detection: "an unknown line for that entry, checked below listed"
    alert_route: "status message"
  - mode: "the instruction is skipped"
    detection: "no queue-ahead line in the session before the arm; a later merge_conflict removal shows in the PR timeline"
    alert_route: "session retrospective"
logs:
  where: "session transcript"
  retention: "as long as the transcript is kept on the operator's machine"
discoverability_test:
  command: bash plugins/soleur/scripts/queue-ahead-conflicts.sh --help
  expected_output: "queue-ahead:"
```

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "list the queue entries ahead" | script, reads 1 and 2 | mapped |
| 2 | "trial-merge each entry's PR head with this PR's head using git merge-tree; name the conflicting files" | script, read 4 and verdict table | mapped |
| 3 | "run directly before arming auto-merge and once more when the PR enters the queue" | pointers in ship and merge-pr | mapped |
| 4 | "on a hit, report the expected delay at once, prepare the resolution, choose between waiting and leaving the queue; never push while queued" | dequeue section, steps 1 to 4 | mapped |
| 5 | "A failed read is unknown, never clean." | verdict table, Guard 1 | mapped |
| 6 | "Proposal 04, all four rules as text in plugins/soleur/skills/ship/SKILL.md or a reference it loads" | unattended-waits.md rules 1 to 4 | mapped |
| 7 | "if the operator sets the merge order, that order wins over the first-come default" | unattended-waits.md rule 1 | mapped |
| 8 | "State the honest limit: this would not have merged the example PR that night, because its CI had also failed." | unattended-waits.md, Limit | mapped |
| 9 | "Check which tests pin the text of ship/SKILL.md, merge-pr/SKILL.md … and merge-queue-dequeue.md, and list them in the plan." | Research Insights, pin table | mapped |
| 10 | "replay the head pairs" | Phase 3, AC 2 | mapped |
| 11 | "Committed tests use synthesized fixtures, never these heads." | Phase 1, AC 3 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `queue-ahead-conflicts.sh` and its suite | "if you judge it better than inline prose, one small read-only script with a test" | asked |
| `merge-queue-dequeue.md` section; pointers in ship and merge-pr | "target plugins/soleur/skills/ship/references/merge-queue-dequeue.md, plus its callers in ship and merge-pr where needed" | asked |
| `unattended-waits.md` | "prefer a reference file" | asked |
| moving one paragraph to `queue-mode.md` | "measure the headroom before prescribing text there and prefer a reference file" | asked |
| `suite-shard-legs.tsv`, `suite-durations.tsv` rows | — | inferred — justification: the shard tables are generated from the registered suites; recent PRs that add a suite carry these rows |
| stacked-PR verdict | — | inferred — justification: without it a stacked pair reads clean and conflicts after the squash, which breaks ask 5 |

### Split Assessment

- Subsystems touched: 2 — plugins/soleur, scripts
- Planned files: 9 | Estimated changed lines: 550
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

1. `bash plugins/soleur/scripts/queue-ahead-conflicts.test.sh` exits 0 with every Guard Contract row and must-PASS row present, and CI's required `test` check is green on the pushed head.
2. Replay of the real script with a stub `gh`, output pasted in the PR body:
   - PR head `69c521ecb28bdc24fd96ecffc3be346d40a7efbe`, entry `9dbc7f9cf19b694c50814e1fd731f2e2dddcd0e2`: a conflict line naming `apps/web-platform/server/pdf-chapter-router.ts`, rc 1.
   - same PR head, entry `f08ac9d77579af7f7f0b886edccfcdc8d6fffa87`: a conflict line naming `tests/scripts/test-argv-bearer-sweep.sh`, rc 1.
   - PR head `f08ac9d7…`, entry `9dbc7f9c…`: no line for the pair, last line `state=clean … listed=1 checked=1`, rc 0.
3. `git grep -nE '69c521ec|9dbc7f9c|f08ac9d7' -- plugins scripts tests` prints nothing.
4. `ship/SKILL.md` is at most 273905 bytes, and `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"` exits 0.
5. `ship/SKILL.md` and `merge-pr/SKILL.md` each name `queue-ahead-conflicts.sh` before their arm step and again at `[ship.phase7.queued]`, and each links `unattended-waits.md`.
6. `unattended-waits.md` holds the four rules, the operator-order sentence and the limit; every condition of the moved paragraph is still present in `queue-mode.md`.
7. The two poll fences are unchanged: `git diff origin/main...HEAD` shows no change inside them.
8. The PR body cites PR 14839, 14860, 14870 and 14706 as merged, without a closing keyword.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO ruled on seven technical points on 2026-12-29; they are recorded in `knowledge-base/project/specs/feat-one-shot-merge-queue-ahead-check/decision-challenges.md` and built into this plan. No user-facing surface, no regulated data, no infrastructure, no architectural decision: a reader of the existing ADRs on the merge queue is not misled, because queue behaviour does not change. The GDPR, IaC, ADR, encryption and task-design gates do not apply.

## Test Scenarios

The Guard Contract rows are the scenarios. For the text, one read-through: two PRs, one agreed order, both sessions stop. Each PR must have a next step that needs no session, or the status message must have said that it has none.

## Risks and Mitigations

- **A hit that is really the entry's own conflict with `main`.** A head that is far behind can conflict for that reason. The other PR is then removed instead of this one. The line prints `entry_state=`, and waiting is the default, so nothing is lost.
- **Added time.** One API call plus one fetch per missing head, twice per PR. If the caller cuts it off, the answer is unknown and arming continues.
- **Shard-table conflicts.** This PR adds rows to tables that other PRs also change (PR 14839 and 14706 conflict in `scripts/suite-durations.tsv`). Regenerate instead of resolving by hand.
- **Precedent.** The merge-tree call follows `resolve-regenerable-conflicts.sh`, and the read-only probe with one authoritative line follows `required-absent-startup-failure.sh`. Two differences are deliberate: quoted names instead of `-z`, since names are only printed, and exit codes that carry the verdict, since no poll fence consumes them.

## Non-Goals

- List tests on the combined tree (proposal 02 step 3) wait for a separate decision on proposal 06. Proposal 05 is a separate later PR.
- `drain-prs` and `product-roadmap` also arm PRs; the operator named ship and merge-pr as the callers.
- Changing the poll fences, the ruleset or the queue settings.
