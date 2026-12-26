---
title: "fix(jump): scope the preflight's dr2 to one server and boot, and refuse a git-data replace after the arm run"
type: fix
date: 2026-12-26
slug: fix-jump-flip-preflight-dr2-staleness-scope
branch: feat-one-shot-14586-preflight-dr2-staleness
issue: 14586
lane: cross-domain
brand_survival_threshold: none
---

# fix(jump): preflight dr2 scope and git-data replace check

Ref #14586 (the two items under "Before the next re-flip to the bastion"), Ref #12867. Both issues stay open; no closing keyword anywhere. PR: #14766.

No spec.md exists for this branch, so `lane:` defaults to cross-domain (fail-closed).

## Enhancement Summary

Deepened 2026-12-26 by the CTO agent, the code-simplicity reviewer and the test-design reviewer. The simplicity review reused `_runs_asc`, dropped the em-dash step names from the script and caught the 240-character evidence cut. The test review ran 12 mutants on a scratch copy, found no false `ok`, and fixed rows that would have passed under their own mutation.

## Overview

1. `it_dr2` takes its first start, last end and windows only from the `JB_ARM_RUN` lines with the newest PASS line's `server_id` and `boot_id`.
2. `it_staleness_tuple` also refuses when a git-data host apply in `apply-web-platform-infra.yml` ended at or after the arm run's `started_at`.

## Research Insights

**Premise validation.** #14586 and #12867 are open. The only open PR naming #14586 is this branch's own (#14766). The caller's facts hold. The code adds three:

- `git-data-host-rotate` runs inside `git_data_host_replace`, with the same apply step. `git-data-host-create` is its own job, `git_data_host_create`, with step `Terraform apply (git-data birth)`.
- `_jobs` reads `filter=latest`, so a re-run would hide an apply made in attempt 1. The new read must use `filter=all`.
- `it_f7_no_inflight`, in the same act, already reads any in-flight run of this workflow as `bad`.

**Measured over all 66 dispatch runs since 2026-11-01 (jobs API, `filter=all`).** Both git-data jobs are listed in every run (`skipped`, no steps, when not targeted). `updated_at` is at or after the newest job's `completed_at` in 66 of 66, so it is a safe pre-filter. No run was cancelled or re-run. Run 51029882749 is a real case of apply `success` with job `failure`.

**Prototype.** The function below, run read-only against live data in about 3 s, reads `bad` (run 51995699590) for the newest recorded arm's start, 2026-12-23T10:02:04Z, and `ok` for 2026-12-26T19:23:00Z, which falls after that apply ended and before its run did.

**Properties.** P1: dr2 judges one episode, the newest PASS tuple's server and boot. P2: staleness_tuple never reads ok when the git-data host was applied after the arm began, or when that cannot be read.

**Cut list.** Reading job state for an in-flight run (`f7_no_inflight` covers it); changing `_jobs` (its cache is shared).

## Rulings

Eight rulings by the CTO agent, 2026-12-26: `knowledge-base/project/specs/feat-one-shot-14586-preflight-dr2-staleness/decision-challenges.md`.

## Files to Edit

### `scripts/jump-flip-preflight.sh`

**`it_dr2`.** After the READY checks, before `last=`:

```bash
  scope="$(grep -F " server_id=$LIVE_SERVER boot_id=$LIVE_BOOT " <<< "$ARM_LINES")"   # equal to the PASS line's, checked above; holds at least that line
```

Declare `scope` in the function's `local`, and feed `$scope` instead of `$ARM_LINES` to `last`, `first` and `win`. The outside-window message becomes `jump event(s) outside every recorded arm window of this server and boot:`.

**`_gd_apply_since`**, new, directly above `it_staleness_tuple`:

```bash
# Every attempt's git-data apply that ran: "<job> <end>" per line; a jq error when a run does not show both jobs, or a
# targeted one its single apply step.
GD_Q='if length > 0 and all(.[]; (.jobs | type) == "array") then [.[].jobs[]] else error("shape") end
  | ("git_data_host_replace", "git_data_host_create") as $j | map(select(.name == $j))
  | if length > 0 then .[] else error("jobs") end | select(.conclusion != "skipped")
  | [.steps[]? | select(.name | startswith("Terraform apply (git-data"))]
  | if length == 1 then .[0] else error("step") end | select(.conclusion != "skipped") | "\($j) \(.completed_at // "none")"'
_gd_apply_since() { # <arm started_at>: "ok|bad|unv <evidence>": did a git-data host replace, rotate or create apply end at or after it
  local t0="$1" runs id st up ap j end u=""
  runs="$(_runs_asc apply-web-platform-infra.yml "event=workflow_dispatch&per_page=100&created=>=$(_iso $((NOW - 90 * 86400)))")" && [[ -n "$runs" ]] \
    || { echo "unv apply-web-platform-infra dispatch runs unreadable (git-data replace read)"; return; }
  while IFS=$'\t' read -r id st _ _ _ up; do
    [[ "$st" == completed ]] || { u="${u:-apply-web-platform-infra dispatch run=$id is $st}"; continue; }
    [[ "$up" =~ ^${ISO_RE}$ && "$up" < "$t0" ]] && continue   # ended before the arm; an unreadable time is not skipped
    ap="$(_api "repos/$REPO/actions/runs/$id/jobs?filter=all&per_page=30" "$GD_Q")" \
      || u="${u:-run=$id git-data jobs unreadable; if that stays, a new arm run clears it}"   # an apply printed before the error still counts
    while read -r j end; do
      [[ -n "$j" ]] || continue
      [[ "$end" =~ ^${ISO_RE}$ && "$end" < "$t0" ]] || { echo "bad $j applied after the arm run began: run=$id end=$end; re-dispatch"; return; }
    done <<< "$ap"
  done <<< "$runs"
  if [[ -n "$u" ]]; then echo "unv $u"; else echo "ok"; fi
}
```

**`it_staleness_tuple`.** After the `git_data_fp` comparison, before `_live_load`:

```bash
  gd="$(_gd_apply_since "$(_af started_at "$l")")"; [[ "${gd%% *}" == ok ]] || { _emit3 "$gd"; return; }
```

The ok evidence gains `; no git-data apply since` after `equal`. `emit` cuts evidence at 240 characters; with live-length ids this comes to 233.

**Header (JB-EVIDENCE).**

- `staleness_tuple`: add "no `git_data_host_replace` (replace or rotate) or `git_data_host_create` apply step, in any attempt of an apply-web-platform-infra dispatch run of the last 90 days, ended at or after its started_at (one that ran counts whatever its job concluded; a skipped step does not); an unfinished run, or runs or jobs that cannot be read, is unverified".
- `dr2`: say that the first start, the last end and the windows come from the lines, PASS or FAIL, with the newest PASS line's `server_id` and `boot_id`. Add the way out: "after the bastion has held the jump and been drained, replace or reboot it, then record a new arm run".

### `scripts/jump-flip-preflight.test.sh`

- `dr2_fixtures`: add the new list read (`…/runs?event=workflow_dispatch&per_page=100`) with runs 9901 and 9902. Both were last updated before the arm, so no jobs read follows.
- `row` demands STOP, so rows that want ok use `fresh`, the mutation, `act_run`, then `eq "$(res …)" ok`. `fresh` wipes `$FX/only_item`: write it after.
- Put the new rows in one block at the end of "review rows: CTO rulings D1, D2, D5". #14706 has no hunk there. Use the `only_item` seam (`$FX/only_item`) so each row runs one item.
- Raise `MIN_CASES` by the number of assertions added (#14706 does not change that line).

## Guard Contract

### Guard 1 — dr2 episode scope

**Property.** Every end and window dr2 uses comes from a recorded line with the newest PASS line's server and boot, and any jump event of that boot outside those windows reads `bad`, from the boot itself on (amended at review, see `## Review amendments`).

**Assembly.** One chokepoint, `scope`, read by `first` (the `--since`; removed at review), `last` (the one-hour wait) and `win` (the windows). No other read of `ARM_LINES` remains in `it_dr2`.

**Mutation matrix.** Each edit must turn a row red.

| # | Edit | Row that goes red |
|---|---|---|
| 1 | `first` back on `ARM_LINES` | a 2026-12-07 FAIL line of server 4141 with the PASS line's boot is recorded: want ok, `--since` still 08:59:00Z |
| 2 | `last` back on `ARM_LINES` | same fixture, plus a FAIL line of the same server and another boot ending 30 min before now: want ok |
| 3 | `win` back on `ARM_LINES` | an event with `key_fp=$CIFP`, added to the existing 08:59:00Z J-log fixture, inside a window of server 4141 only: want bad |
| 4 | match `server_id` only, or `boot_id` only | rows 1 and 2 use one of each, so either half alone reds one |
| 5 | scope only PASS lines | the existing base fixture (FAIL 9401 then PASS 9311) and its `--since` row |

**Harness rows.** Must pass: the base fixture (two lines in scope). `m_event_outside` stays bad.

### Guard 2 — git-data apply after the arm

**Property.** staleness_tuple is never `ok` when a git-data host apply ended at or after the arm's `started_at`, or when that cannot be established.

**Assembly.** The workflow's `workflow_dispatch` runs, every attempt, the two jobs that apply `hcloud_server.git_data`. A test on the real workflow file pins that set and each job's single apply step.

**Mutation matrix.** The first column is the fixture. Unless stated, the run was created at 09:50 and updated at 10:30, and the arm began at 10:00:00Z.

| # | Fixture | Want | Edit it catches |
|---|---|---|---|
| 1 | replace job success, apply ended 10:20 | bad | the call removed |
| 2 | replace job failure, apply step success; same with step failure | bad | reading the job's conclusion |
| 3 | step skipped with end time 10:20, job success (plan_only); same with job failure | ok | counting any non-skipped job, or any failed one, or a skipped step |
| 4 | apply ended 09:59:59 | ok | using the run's end time |
| 5 | apply ended and run updated exactly 10:00:00; separately, end time null | bad | either `<` turned into `<=`; null read as old |
| 6 | create job applied at 10:20 | bad | the create job dropped |
| 7 | attempt 1 applied, attempt 2 skipped | bad | `filter=latest` (a `filter=latest` fixture with only attempt 2 is written too, so the wrong read gives ok) |
| 8 | a plan_only run created first, a real replace second | bad | stopping at the first run |
| 9 | an unfinished run created first, a real replace second | bad | `unverified` ahead of `bad` |
| 10 | a `waiting` run alone, updated 09:51 | unverified, evidence `is waiting` | the status check dropped |
| 11 | runs read fails; empty runs list | unverified, evidence `dispatch runs unreadable` | a failed or empty read taken as "none" |
| 12 | jobs read fails; replace job absent; create job absent; targeted job with no apply step | unverified, evidence `git-data jobs unreadable` | a renamed job or step read as "none" |
| 13 | attempt 1 applied, attempt 2 cancelled with no steps | bad | dropping an apply printed before the jq error |

The stub drops `created=` from its key, so one more assertion wants the 90-day start (`created=>=2026-09-11T12:00:00Z`) in `$FX/calls`.

**Harness rows.** The pin test parses the real `apply-web-platform-infra.yml` and wants the jobs whose non-comment lines `-target` or `-replace` `hcloud_server.git_data` to equal `{git_data_host_create, git_data_host_replace}`, each with exactly one step whose name starts with `Terraform apply (git-data`. Must pass: rows 3 and 4.

**Anchor.** The names in the script are compared with the workflow file, which this change does not edit.

## Observability

```yaml
liveness_signal:
  what: "one result line per item and one verdict line on stdout"
  cadence: "per run, by hand, before a flip act"
  alert_target: "none: the session that runs the act reads the verdict"
  configured_in: "scripts/jump-flip-preflight.sh"
error_reporting:
  destination: "stdout; no Sentry, the script has no background run"
  fail_loud: "result=bad or result=unverified, verdict=STOP, exit 1"
failure_modes:
  - mode: "GitHub runs or jobs unreadable"
    detection: "staleness_tuple result=unverified, evidence names the run"
    alert_route: "verdict=STOP"
  - mode: "a git-data job or its apply step is renamed"
    detection: "the pin test in scripts/jump-flip-preflight.test.sh; at run time result=unverified"
    alert_route: "red CI test; verdict=STOP"
logs:
  where: "the calling terminal; the PR that records the evidence quotes the lines"
  retention: "as long as that PR"
discoverability_test:
  command: bash scripts/jump-flip-preflight.sh --print-f7
  expected_output: "jump-dial-probe"
```

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. A false `ok` could let the SSH jump flip go ahead on evidence from a replaced git-data host, which could stop deploys and git storage maintenance.
- **If this leaks, the user's data is exposed via:** no path. The script prints run ids, job names and times only.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** a read-only check that fails closed, run by hand before an act that needs its own typed go.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Scope first/last/win to the lines that share the newest PASS line's server_id and boot_id." | `it_dr2`, Guard 1 | mapped |
| 2 | "An event outside the recorded windows inside that scope must still read bad, and a FAIL line of the same server and boot stays in scope." | Guard 1 rows 3 and 5 | mapped |
| 3 | "Also refuse when a git_data_host_replace job of apply-web-platform-infra.yml ran its apply after the arm run started." | `_gd_apply_since`, Guard 2 row 1 | mapped |
| 4 | "A run whose apply step started but whose job then failed must count as a replace." | Guard 2 row 2 | mapped |
| 5 | "Unreadable runs or jobs are unverified, never ok." | Guard 2 rows 10 to 12 | mapped |
| 6 | "Keep the script read-only, and update its header text for both items." | header edits; the suite's existing refused-call check | mapped |
| 7 | "Consider also whether an in-progress git-data replace, and the rotate/create variants [...] must refuse or read unverified." | Rulings; Guard 2 rows 6, 9 and 10 | mapped |
| 8 | "Keep our edits local to the two items, their header text and new rows, so the merge stays trivial." | Files to Edit | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/jump-flip-preflight.sh` | asks 1 to 8 | asked |
| `scripts/jump-flip-preflight.test.sh` | "with tests in scripts/jump-flip-preflight.test.sh" | asked |
| Pin test on the real workflow | — | inferred — justification: a rename would only show up as `unverified` at flip time, and a third job applying the host would go unseen (CTO, 2026-12-26) |

### Split Assessment

- Subsystems touched: 1 — `scripts`
- Planned files: 2 | Estimated changed lines: 130
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] New rows were seen red before the script edit where the old code gives another result, then `bash scripts/jump-flip-preflight.test.sh` passes.
- [x] Each Guard 1 edit, and Guard 2's edits for rows 1, 2, 5, 7 to 10 and 13, was made once by hand on a scratch copy and turned its row red.
- [x] `_gd_apply_since`, lifted from the edited script and run read-only on live data, gives `bad` with run 51995699590 for 2026-12-23T10:02:04Z, and `bad` with run 51029882749 (apply success, job failure) for 2026-12-22T10:10:00Z.
- [x] `git diff --name-only origin/main...HEAD` lists only the two scripts and `knowledge-base/project/` files.
- [x] A trial `git merge-tree` of this branch with #14706's head shows no conflict in the two scripts.
- [ ] PR body and commits use "Ref #14586" and "Ref #12867" and no closing keyword.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO agreed with every proposed fork and added the workflow pin test and the `bad` before `unverified` order. See Rulings.

## Open Code-Review Overlap

None.

## Out of Scope

- The flip, any workflow dispatch or host replace, the git-data liveness fix, the other #14586 items, #13918 item 3.
- **Follow-up, recorded on #14586 rather than fixed here (CTO):** `_arm_load` re-derives every recorded line from its run's logs. The 2026-12-12 run's logs expire about 2027-03-12, after which both items read `unverified` for good. Direction: re-derive only the lines with the newest PASS line's server and boot. Due 2027-03-01.

The change adds no architecture decision, infrastructure, data store, personal-data path or server code, so those sections are omitted.

## Review amendments (2026-12-26)

Where the text above differs, this section and the script win. Rulings are in `decision-challenges.md`.

- **dr2 starts at the boot.** The first version read from 60 s before the first recorded arm run, so a jump between the boot and that arm read `ok`. `--since` is now one second after the live boot's `start` line, and `first` is gone. Measured read-only: boot `d95c20a47c3c` from its start to 2026-12-23T12:00Z reads `jump-use reason=none`, 26 events, all inside its two windows.
- **Before the start line.** `start` is posted by the log's first successful post, so it can come late. `_live_load` keeps this boot's lines up to it: an event there is `bad`, a refused sshd or unknown line `unverified`. A refused kernel line or a gap does not block.
- **`GD_Q` prints every apply first**, then errors on a short answer (`total_count`), a missing job or a job without exactly one apply step, so the order of attempts no longer matters.
- **Messages** of the two items say "record a new arm run" instead of "re-dispatch", and never tell the reader to "re-run" next to a production run id.
- **A reboot in the last hour.** Without `--until` the log reader leaves out a start line newer than every other line, so `_live_load` took the old boot as live. It now passes an end past now.
- **How far the log reaches.** dr2 is `unverified` when the reader's `until=` is before the last arm run's end.
- **The workflow pin** reads every workflow file and the resources that depend on git-data's host.
- **Tests:** 96 assertions in the block (floor 848); 30 more one-edit mutants of the script and 3 of the workflow pin, all caught.
- **Left to #14586, before the next re-flip:** a web-2 replace or create after the arm, and a cancelled bastion replace.
