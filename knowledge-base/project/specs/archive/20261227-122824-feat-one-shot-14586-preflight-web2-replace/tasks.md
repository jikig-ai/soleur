---
lane: cross-domain
branch: feat-one-shot-14586-preflight-web2-replace
plan: knowledge-base/project/plans/archive/20261227-122824-2026-12-27-fix-jump-flip-preflight-web2-replace-plan.md
---

# Tasks: the preflight notices a web-2 replace after the rehearsal

Ref #14586, Ref #12867. No closing keyword. The plan holds the code, the row tables and the reasons.

## 1. Tests first

- [x] 1.1 `scripts/jump-flip-preflight.test.sh` fixtures: filler, `gd_job`, the four hand-written job lists, the job lists of runs 9901 to 9903.
- [x] 1.2 Rows A and B, the two changed rows, and the new words in `GD_OK`, `GD_JU` and the `run=9909` text.
- [x] 1.3 Rows C to J, and the evidence check on X5.
- [x] 1.4 `gd_pin` with its control; the bastion pin with its control.
- [x] 1.5 `scripts/bastion-jump-log-read.test.sh`: the start-line row, `MIN_CASES` 63. It passes at once, because the reader does not change.
- [x] 1.6 See the rows that expect a change go red on the unedited script.

## 2. Script

- [x] 2.1 `GD_Q` and `_gd_apply_since`: two jobs, two step names, new words, the "counted as web-2" note.
- [x] 2.2 `it_staleness_tuple`: "no host apply since".
- [x] 2.3 `BR_Q` and the `_live_load` loop. `_jobs` stays as it is.
- [x] 2.4 Header: what counts now, the unfinished-run limit, the new "Not read" sentence.

## 3. Verify

- [x] 3.1 Raise `MIN_CASES` in the preflight suite by the assertions added.
- [x] 3.2 Run both suites in parallel: `bash scripts/jump-flip-preflight.test.sh` (about 10 minutes, so in the background with no shorter time limit) and `bash scripts/bastion-jump-log-read.test.sh` (4 s). Both ran and passed before the last review fix; for the full preflight suite on the final code see the plan's first acceptance criterion.
- [x] 3.3 Make each edit named in the two matrices once on a scratch copy; at least one named row goes red. Run the copies in parallel.
- [x] 3.4 The read-only live check, the 240-character check, the changed-file list and the trial merge with #14706, as in the acceptance criteria.

## 4. Ship

- [ ] 4.1 Comment on #14586: items done, `it_jlog_flowing` still open, and the push apply's second plan has no host-create check of its own.  Posted once the PR has landed, with the four wording points V1 to V4 of `session-state.md`.
