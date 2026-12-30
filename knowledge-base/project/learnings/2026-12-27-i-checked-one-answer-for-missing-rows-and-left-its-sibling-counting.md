---
title: "I checked one API answer for missing rows and left the reader beside it counting"
date: 2026-12-27
category: logic-errors
module: jump-flip-preflight
tags: [preflight, false-ok, github-api, completeness-check, jq, mutation-testing, review-fix-round]
related_issues: [14586, 12867]
related_prs: [14789]
---

# Learning: I checked one API answer for missing rows and left the reader beside it counting

## Problem

`scripts/jump-flip-preflight.sh` decides whether the ssh jump may move to the bastion. It reads GitHub run lists and
job lists to learn whether a host was replaced after the rehearsal. An answer that is short or malformed looks like
"nothing was replaced", so it can turn into a wrong `ok`.

The review panel found that the bastion read accepted malformed job lists. The fix made that read count different job
ids and want an id and a name per job. The next review round then found the same gap 51 lines further down: the read of
git-data and web-host jobs still counted rows, so one job listed twice hid a missing one. The run list had a third
form of it: a newest run without a date sorts last, so an older healthy run was read instead.

## Solution

One jq definition, `JOBS_WHOLE`, says what a whole job list is, and both reads use it. `RUNS_ALL_Q` does the same for
run lists: every run has a numeric id and a date, and there are as many different runs as `total_count` says.
Twelve rows drive six malformed forms through each of the two run-list reads.

Two older helpers keep their looser checks on purpose (ruled by the CTO agent, to leave shared code alone for #14706):
`_jobs` does not compare with `total_count`, and `_runs_asc` still sorts by a date it does not check. The two host
reads use neither.

## Key Insight

A completeness check belongs to the answer, not to the question that is asked of it. When a fix adds one to a reader,
list every reader of the same kind of answer first, and put the check in one shared definition. The ledger line then
names the class ("every read of a job list"), not the read where the reviewer saw it.

Four forms to test for a list from an API, each with one row:

- a row is missing, and `total_count` says so;
- a row is missing and another one is listed twice (a count of rows passes, a count of ids does not);
- a row lacks the field that the reader sorts or filters by (it sorts last, or drops out without a word);
- `total_count` itself is missing.

## Session Errors

1. **The first fix closed the instance, not the class.** Recovery: `JOBS_WHOLE` and one more review round. Prevention:
   before the fix commit, grep every other reader of the same answer; `review/SKILL.md` already asks for this.
2. **The full suite and the pre-push checks ran into my own time limits** (29 and 9.5 minutes) with the machine at a
   load of 35 to 50 from several sessions. Recovery: both restarted detached, with a longer limit and an exit-code
   file. Prevention: read the load before choosing a limit; a run that was cut off is not a pass and not a failure.
3. **The affected gate ended with its budget used up (rc 6).** Recovery: reported as not a pass, CI decides.
   Prevention: same as 2.
4. **The pre-push ratchet lane ran after the verification pass.** Recovery: none needed so far. Prevention: the fix-round
   reference already asks for it before the verification seat, because a fix after that seat costs a full panel.
5. **The first fix-round record had no seat counts and read `unknown`.** Recovery: a second record with the counts.
   Prevention: pass `--agents-ran` and `--agents-expected` with `--fix-round` too.
6. **A scratch script called `export` with an empty list, which prints the whole environment.** The output stayed on
   the machine. Recovery: the user was told, the script was replaced. Prevention: never build an `export` list from a
   command's output; name the variables.
7. **Two process checks were refused because the pattern matched the command itself.** Recovery: `pgrep <name>` and
   `/proc/<pid>/cwd`. Prevention: the hook already refuses it and names the right form.
8. **A fixture used the same job id for every job**, so the new check could not have been tested with it. Recovery: one
   id per different job. Prevention: give fixture rows the identity the real rows have.
9. **Planning (forwarded):** the baseline suite was stopped by a time limit, the filters were first tested apart, and
   deepen-plan ran with three reviewers. Recovery: all three made good in the work and review phases. Prevention:
   same as 2.

## Related

- `2026-12-26-my-gate-trusted-a-log-reader-without-asking-what-it-leaves-out.md`: the same script, the log side.
- `2026-10-06-total-count-is-a-snapshot-not-a-truncation-proof.md`: what `total_count` can and cannot prove.
