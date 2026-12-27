---
title: "fix(jump): the preflight notices a web-2 replace after the rehearsal"
type: fix
date: 2026-12-27
slug: fix-jump-flip-preflight-web2-replace
branch: feat-one-shot-14586-preflight-web2-replace
issue: 14586
lane: cross-domain
brand_survival_threshold: none
---

# fix(jump): the preflight notices a web-2 replace after the rehearsal

Ref #14586 (comment 8103730702), Ref #12867, Ref #9421. All three stay open; no closing keyword anywhere. PR: #14789.

No spec.md exists for this branch, so `lane:` defaults to cross-domain (fail-closed).

## Enhancement Summary

Deepened 2026-12-27 by three reviews (correctness, simplicity, test design) and a second CTO round. Two of the reviews built the change on scratch copies.

1. A bastion job cancelled inside "Set up job" no longer reads `bad`; only another production replace would have cleared that.
2. An answer without `total_count` is an error in `BR_Q` too.
3. About 26 planned script runs became 10 (rows A to J), and `GD_Q` keeps its shape.
4. Existing row X5 would have lost part of its meaning; it now also checks its evidence text.
5. Limit found and accepted: a replace run that has not finished is not in `_live_load`'s list (Guard 2).

## Overview

The jump-flip preflight compares today's hosts with the ones the last rehearsal ("arm run") dialled. Two cases get past it:

1. **web-2 rebuilt after the arm run.** `staleness_tuple` can read `ok` for a host the arm never dialled. This blocks the next re-flip.
2. **A bastion rebuild cut short after its apply began.** `_live_load` skips it and compares with the destroyed bastion.

This plan closes both, corrects one message and adds one row to the log reader's suite. The script stays read-only.

## Research Insights

**Premises.** #14586, #12867 and #9421 are open. The only open PR naming #14586 is this branch's own. The comment's facts hold, with two details added:

- The step names are right. `bastion_host_replace` is a reusable call, so the API lists the job as `bastion_host_replace / bastion_host_replace`; its step is `Terraform apply (bastion replace)`.
- A real bastion replace is refused on any attempt but the first. "Re-run" on a cancelled one therefore gives a failed attempt 2 with its apply skipped, and today's `filter=latest` read sees only that attempt.

**Measured, read-only: all 112 dispatch runs of the last 90 days, `filter=all`.**

| Question | Answer |
|---|---|
| Are both web-host jobs listed in every run? | In 111 of 112. The other was cancelled at once and lists no jobs at all |
| Which web host was replaced? | `web-2` in 7 of 7 applied replaces; no births |
| Bastion replace jobs | 21: 7 applied, 14 with the apply skipped, none cancelled, none re-run |
| How does GitHub list a cancelled job? (328 in this repo) | 156 have no steps and no runner (never started); 171 have steps, mostly the running one `cancelled` and later ones `skipped`; 1 had a runner and no steps |

**Cancelled during set-up.** Run 52074787298 has five jobs that list one step, `Set up job`, concluded `cancelled`. Another job of that run held a runner for five minutes and lists no steps, so a short list alone proves nothing.

**Prototype.** Both filters below ran over those 112 job lists. `GD_Q` names 7 web-host and 7 git-data applies and errors only on the run without jobs. `BR_Q` picks the 7 applied bastion replaces and passes the other 14. The extended pin finds exactly the four jobs.

**Properties.** P1: `staleness_tuple` is never `ok` when a web host was applied after the arm began, or when that cannot be read. P2: `_live_load` never falls back to an older bastion past a completed replace run that may have applied. P3: the messages say what clears them.

**Cut list.** Reading the web-host key from the job log (P1 holds without it); any change to `_jobs` (shared code, and it writes a cache file `zero_drift` can reuse); pinning the jobs that only target a resource depending on a web host.

**Suite times here.** `bastion-jump-log-read.test.sh` 4 s, 62 assertions, floor 62. `jump-flip-preflight.test.sh` about 10 min on a loaded machine, floor 848.

**Learnings applied.** Pin names by reading them from the workflow, never by repeating the literal (`2026-09-13-the-guard-pinned-the-names-the-plan-listed-and-the-readback-read-every-page-unpinned.md`). A jq `select` that matches nothing is silent, so a missing job must be an error (`2026-03-10-jq-generator-silent-data-loss.md`).

## Rulings

By the CTO agent, 2026-12-27: `knowledge-base/project/specs/archive/20261227-122824-feat-one-shot-14586-preflight-web2-replace/decision-challenges.md`. The main one: every web-host apply counts as web-2's. The API does not name the host, a wrong `bad` costs one read-only rehearsal, and it can never cause a wrong `ok`.

## Files to Edit

### `scripts/jump-flip-preflight.sh`

**`GD_Q`.** Only the `map(...)` lines and the count change. The two web step names join the git-data prefix. The filter does not tie a step to its job; the pin counts the steps that match any of the three names and wants exactly one in each of the four jobs.

```bash
  | map(select(.name == "git_data_host_replace" or .name == "git_data_host_create" or .name == "web_host_replace" or .name == "web_host_create")
      | {name, conclusion, ap: [.steps[]? | select(.name | startswith("Terraform apply (git-data")
          or startswith("Terraform apply (web-host replace)") or startswith("Terraform apply (web-host birth)"))]})
  ... (map(.name) | unique | length) == 4 ...
```

**`_gd_apply_since`.** Same loop, new words:

- unfinished run: `... run=$id is $st, let it end, or cancel it while it waits for approval and then record a new arm run`
- unreadable jobs: `run=$id git-data or web-host jobs unreadable, ...`; unreadable runs: `(host replace read)`
- before the `bad` line: `[[ "$j" != web_* ]] || j+=" (host key not read, counted as web-2)"`

The function keeps its name, so the merge with #14706 stays small. In `it_staleness_tuple` the ok evidence says `no host apply since` instead of `no git-data apply since`: evidence is cut at 240 characters and stands at 233 with live ids.

**`_live_load`.** A new filter `BR_Q` above it prints "`<job id> <conclusion>`" for each attempt's bastion job whose apply may have run. A job did not run its apply when it was skipped, when that step is `skipped`, when it has no steps and no runner, or when its only step is `Set up job`, `cancelled`.

> **Superseded in review, 2026-12-27:** the filter below is the first version. The merged one also reads the birth job and shares its check of the whole answer with `GD_Q` (`JOBS_WHOLE`); the script is the source.

```bash
BR_Q='if length > 0 and all(.[]; (.jobs | type) == "array" and (.total_count | type) == "number")
      and ([.[].jobs[]] | length) >= ([.[].total_count] | max) then .[].jobs[] else error("shape") end
  | select(.name == "bastion_host_replace / bastion_host_replace" and .conclusion != "skipped")
  | select([.steps[]? | select(.name == "Terraform apply (bastion replace)") | .conclusion] != ["skipped"]
      and (if (.steps // []) == [] then (.runner_id // 0) != 0
           else ([.steps[] | [.name, .conclusion]] - [["Set up job", "cancelled"]]) != [] end))
  | "\(.id) \(.conclusion)"'
```

In the loop, `_jobs` and the `jid=` lines give way to:

```bash
    jb="$(_api "repos/$REPO/actions/runs/$id/jobs?filter=all&per_page=30" "$BR_Q")" || { LIVE_ST="unv run=$id jobs unreadable"; return; }
    [[ -n "$jb" ]] || continue   # no bastion replace, or its apply never ran (plan_only, a refusal, a cancel before it)
    nov="bad the latest bastion replace run=$id may have applied and has no boot verdict, replace the bastion, then record a new arm run"
    # cancelled, timed out, or two attempts that may both have applied: no verdict
    [[ "$jb" =~ ^([0-9]+)\ (success|failure)$ ]] || { LIVE_ST="$nov"; return; }
    jid="${BASH_REMATCH[1]}"
```

The `boot-verify` line's `|| continue` becomes `|| { LIVE_ST="$nov"; return; }`. In `local`, `jb nov` join and `cr jid log` stay. Keep `run=` in the text: `connector_census` reads the id from it.

**Header, `staleness_tuple`.** Say that a web-host replace or create counts like a git-data one, that every web host counts as web-2 and why, and that a bastion replace which may have applied without a boot verdict is bad. Add the limit: while a bastion replace run is unfinished, `dr2` can read `ok` and `--record-arm` can print a line for the old bastion; `staleness_tuple` and `f7_no_inflight` stop the act then, and a line recorded meanwhile fails afterwards if that replace applied. The "Not read" sentence becomes: a git-data or web-2 reboot, and a host changed outside these runs (`break-glass-apply.sh`, the Hetzner console).

### `scripts/jump-flip-preflight.test.sh`

- **Fixtures.** `GD_X`, the filler in `gd_jobs`, gains the two skipped web-host jobs, and its `total_count` becomes `$# + 3`. Four rows write their own job list and need both jobs too: "two whole jobs pages" goes red without them, and three stay green but prove nothing: "fewer jobs than total_count" (5 stated, 4 listed), "without total_count", and "the attempt that applied is on the second jobs page" (`total_count` 6).
- **`gd_job`** learns the two web step names. `GD_OK`, `GD_JU` and the written-out `run=9909 git-data jobs unreadable` follow the new words.
- **Job lists** of runs 9901, 9902 and 9903 move to `filter=all&per_page=30`, state `total_count` and gain the apply step: `success` on 9901 and 9903, `skipped` on 9902.
- **X5** also checks its evidence, `run=9903 did not report READY`. `_live_load` now has two ways to say `bad`, so the bare word no longer proves the boot-verify read.
- **New rows:** A to J in the two matrices. `gd_want` matches with `grep -E`, so write `\(host key not read, counted as web-2\)`.
- **Changed rows, no new run:** "a replace before the arm, then a failed create after it" uses the web pair, and "a waiting run last updated before the arm" wants the full new sentence.
- **`gd_pin`** reads the four job names and all three step prefixes from `GD_Q`. Beside git-data's set it looks for `hcloud_server\.web(?:\[|["']?\s*(?:\\?$|-[a-z]))`: an instance, or the bare class as a real argument. The bare name inside a message, which `apply-deploy-pipeline-fix.yml` prints, does not count. The control fixture gains a job that targets `hcloud_server.web["..."]`.
- **Bastion pin**, one row and one control. It reads `<caller> / <called>` and the step name from `BR_Q`. The caller in `apply-web-platform-infra.yml` calls `bastion-host-replace.yml`, the called job has exactly one step of that name, and neither job has a `name:`. Control: a copy with the step renamed.
- Raise `MIN_CASES` by the assertions added.

### `scripts/bastion-jump-log-read.test.sh`

One row beside "a start line after --until is not a tail proof": `alive` at T0+3000, `start cursor=resumed` at T0+9000, `--until '2026-12-16 06:00:00'` (now is 05:00). Want the `^WARN .* event=start cursor=resumed$` line. `MIN_CASES` 62 becomes 63.

## Guard Contract

### Guard 1 — a web-host apply after the arm

**Property.** `staleness_tuple` is never `ok` when any web host was applied at or after the arm's `started_at` in this workflow's dispatch runs, or when that cannot be read.

**Assembly.** One chokepoint, `_gd_apply_since`: every `workflow_dispatch` run of `apply-web-platform-infra.yml` in 90 days, every attempt, every job `GD_Q` names. The pin derives the jobs that name a web host from all workflow files.

**Threat model.** Accidental drift. Accepted: a host changed outside these runs, and a future job that reaches web-2 only through a dependent resource (the plan gates of today's push apply and `apply-deploy-pipeline-fix` refuse a host create).

**Mutation matrix.** The arm began 10:00:00Z; the run was updated 10:30.

| Row | Fixture | Want | Edit it catches |
|---|---|---|---|
| A, new | web replace applied 10:20, listed after the git-data jobs | bad, full text with job and run | `web_host_replace` or its step name dropped |
| B, new | neither web job in the run | unverified | the completeness check back to two names |
| changed | web replace applied 09:55, then web create whose apply failed 10:20 | bad, names the create | `web_host_create` or its step dropped; stopping at the first job; using the run's end time |
| existing | "plan_only", "a targeted job without its apply step" | ok; unverified | counting any targeted job; the one-step check dropped |

**Harness rows.** The pin goes red when a workflow copy gains a job that targets a web host. Must pass: the unchanged git-data rows.

**Anchor.** The names are compared with workflow files this change does not edit.

### Guard 2 — a bastion replace without a verdict

**Property.** `_live_load` never passes over a completed bastion replace run whose apply may have run and that has no boot verdict.

**Assembly.** One chokepoint, the newest-first loop in `_live_load`, through `BR_Q`. Its readers are `staleness_tuple`, `dr2`, `connector_census` and `--record-arm`.

**Threat model.** Accidental drift. Accepted: a job cancelled after a good boot, or two attempts of one run that may both have applied, read `bad` until the next bastion replace. A run that has not finished is not in the list (`status=completed`); the act still stops, on `staleness_tuple` and `f7_no_inflight`, and the header says so.

**Mutation matrix.** Each run is newer than the READY run 9901 unless the row says otherwise. Every `bad` row matches `run=9903 may have applied and has no boot verdict`.

| Row | Fixture | Want | Edit it catches |
|---|---|---|---|
| C | attempt 1 cancelled, apply `success`; attempt 2 failed, apply `skipped` | bad | the old select; testing for a `cancelled` apply only; taking the last attempt |
| D | `timed_out`, apply `cancelled` | bad | selecting only `cancelled` jobs; a cancelled apply read as not run |
| E | failure, a runner, no steps, no boot-verify line in the log | bad | the plain `continue`; absence read as "did not run"; the absence rule for cancelled jobs only |
| F | bastion job missing, fewer jobs than `total_count` | unverified | the completeness check dropped |
| G | six runs, newest first: apply `skipped`; no steps with `runner_id` 0; the same with `null`; only `Set up job` `cancelled` with a runner; then READY 9901 with an older run cancelled mid-apply | ok, and the four newer job lists were read | counting every cancelled job; any one "never started" form missed; scanning past the READY run |
| H | cancelled, only `Set up job` `success`, a runner | bad | exempting set-up whatever its conclusion; "has steps, apply absent" read as not run |
| I | no `total_count`, no bastion job | unverified | the `total_count` type check dropped |
| J | attempt 1 `cancelled`, attempt 2 `success` and READY, both with apply `success` | bad | the `^` dropped in the `jb` match |

**Harness rows.** The bastion pin and its control. `filter=latest` turns the base row red. Must pass: row G, and run 9902 (plan_only) in the base fixture.

**Anchor.** As Guard 1.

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
    detection: "result=unverified, evidence names the run"
    alert_route: "verdict=STOP"
  - mode: "a job or its apply step is renamed"
    detection: "the pin rows in scripts/jump-flip-preflight.test.sh"
    alert_route: "red CI test"
logs:
  where: "the calling terminal; the PR that records the evidence quotes the lines"
  retention: "as long as that PR"
discoverability_test:
  command: bash scripts/jump-flip-preflight.sh --print-f7
  expected_output: "jump-dial-probe"
```

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. A false `ok` could let the SSH jump flip go ahead on evidence from a replaced host, which could stop deploys.
- **If this leaks, the user's data is exposed via:** no path. The script prints run ids, job names and times only.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** a read-only check that fails closed, run by hand before an act that needs its own typed go.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "add both jobs to `_gd_apply_since` / GD_Q with their own apply step names" | `GD_Q`, Guard 1 | mapped |
| 2 | "Decide how a replace of another web host is told apart from web-2, failing closed when it cannot be read." | Rulings: every web host counts | mapped |
| 3 | "Read a cancelled job whose bastion replace apply step was not skipped as bad." | `BR_Q`, `_live_load`, Guard 2 | mapped |
| 4 | "verify the real step name in the workflow" | Research Insights; bastion pin | mapped |
| 5 | "say \"let it end, or cancel it while it waits for approval and then record a new arm run\"" | `_gd_apply_since` | mapped |
| 6 | "add the row for a start line newer than every other line with an end past now" | reader suite row | mapped |
| 7 | "Update the script header, which names items 1 and 2 as known limits." | header edits | mapped |
| 8 | "pin the job/step names against the workflow and must be extended" | `gd_pin`, bastion pin | mapped |
| 9 | "keep this diff small and local so the merge is easy" | names kept, `_jobs` untouched | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/jump-flip-preflight.sh` | asks 1 to 5 and 7 | asked |
| `scripts/jump-flip-preflight.test.sh` | ask 8 | asked |
| `scripts/bastion-jump-log-read.test.sh` | ask 6 | asked |
| `_live_load` reads every attempt | — | inferred — justification: otherwise one "Re-run" click hides the cancelled attempt and undoes ask 3 (CTO, 2026-12-27) |
| `BR_Q` rejects a job list shorter than `total_count` | — | inferred — justification: a missing bastion job would be passed over, the same false `ok` as ask 3 (CTO, 2026-12-27) |
| X5 also checks its evidence text | — | inferred — justification: ask 3 gives the row a second way to pass, so it would stop testing the boot-verify read |
| `_live_load` also stops at a failed job that applied without a boot verdict, and at conclusions other than cancelled | — | inferred — justification: the same rule in the same filter; a lost runner ends as `failure`, not `cancelled` (CTO, 2026-12-27) |

### Split Assessment

- Subsystems touched: 1 — `scripts`
- Planned files: 3 | Estimated changed lines: 100
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] New rows that expect a change were seen red before the script edit. Then both suites pass: `bash scripts/jump-flip-preflight.test.sh` and `bash scripts/bastion-jump-log-read.test.sh`, run in parallel. (The reader suite passed on the final code. The full preflight suite passed 905 of 905 before the last review fix; the run on the final code, 931 assertions, and CI are in the PR test plan.)
- [x] Each edit in the two matrices, made once on a scratch copy, turns at least one named row red. For the reader row the edit is dropping `$tail == null or` from `$fresh`.
- [x] `_gd_apply_since`, lifted from the edited script and run read-only on live data, gives `bad` for an arm start of 2026-12-26T09:00:00Z, naming `web_host_replace` and run 51928354527.
- [x] No evidence text is cut at 240 characters with 11-digit run ids.
- [x] `git diff --name-only origin/main...HEAD` lists only the three scripts, `knowledge-base/project/` files, and (ruled in review) one line each in ADR-289 and the runbook `bastion-host.md`.
- [x] A trial `git merge-tree` with #14706's head shows no conflict in the two shared scripts.
- [x] PR body and commits use "Ref #14586" and "Ref #12867" and no closing keyword.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO accepted counting every web host and pinning only the jobs that name one. He widened the cancelled-bastion fix to every attempt and to an apply without a verdict, and limited the set-up exception to a cancelled set-up step. See Rulings.

## Open Code-Review Overlap

None.

## Out of Scope

- `it_jlog_flowing` (stays on #14586), the git-data liveness fix, `scripts/encryption-posture-ledger.json`, any production act, dispatch or host replace, and #14706's changes. `local.jump_holder` stays web-1.
- **For #14586, as a comment when this PR ships:** the push apply plans twice. Its second plan, for the SSH-installed resources, has no host-create check of its own, so it could replace a host if state changed between the two plans.

The change adds no architecture decision, infrastructure, data store, personal-data path or server code, so those sections are omitted.
