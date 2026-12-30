---
title: "I pinned the comparison and left the clock read open, and each closed pattern had a sibling shape"
date: 2026-12-27
category: test-failures
module: bastion-host-replace-gate
tags: [guard-tests, stand-in, argv, clock, systemd, fix-round, review, contention]
related_issues: [13918, 9421, 12868, 14127, 14586]
related_prs: [14800, 14789]
---

# Learning: I pinned the comparison and left the clock read open

## Problem

The bastion replace guard orders two readings: the clock, read before a census of tunnel connectors, and the time at which the
bastion last sent its connector id. An id sent at or after the clock reading must be refused. The shipped code was right in every
round. Its tests were not, and each review round found the same hole one step further back:

1. Round 1: `bt > t0` or `bt >= t0 + 600` in the comparison stayed green. I pinned the clock and added a same-second row.
2. Round 2: the same margin moved to the read, `t0="$(date -d '10 minutes' +%s)"`, stayed green. The `date` stand-in answered the
   pinned number whatever it was asked, and the plan-form row printed only `epoch=read`, not the number.

The checks on the systemd unit went the same way. A pattern for the enable line refused an appended command, then accepted
`--runtime`. An exemption for harmless state reads accepted the one form that ends the boot script under `set -e`, and refused the
safe form ending in `|| :`.

## Solution

- The `date` stand-in answers `+%s` and nothing else, and the plan-form row checks the number handed to the judge.
- The enable line is a closed form: unit names only, no option, no command substitution, at least 10 seconds.
- A state read must end in `|| :`.
- Each has a mutant row that goes red for its own reason.

## Key Insight

For a guard that compares two readings, the value has a path: the read, the hand-over, the comparison. A test that pins one of the
three moves the hole to the next one. Write one mutant per step before the first review. For a text pattern, list what the
accepted characters also allow (options, substitutions, continuations) before calling it closed, and run the exemption's own unsafe form.

## Session Errors

1. **The unpushed-commits merge gate refused commands that contain no merge** (three times: twice in planning, once when I combined a
   reset with two attestation calls). **Recovery:** plain, separate commands. **Prevention:** already tracked in #14127 and #13456;
   until then run one simple command per call while commits are unpushed.
2. **An attestation said "review: no findings" for a review whose 68 findings had been fixed**, because I passed the number still
   open. **Recovery:** both commits were unpushed and empty, so I dropped and re-emitted them. **Prevention:** `--findings` is the
   number raised, not the number left.
3. **I edited a library while a suite that reads it was running**, so that run had no usable verdict. **Recovery:** stopped it and
   left it to CI. **Prevention:** list a running suite's inputs before editing.
4. **A long local suite hit my own 900 s limit** on a busy machine (rc 124, not a failure). **Recovery:** CI, as the owner
   suggested. **Prevention:** on a contended host, run only what CI skips on a draft.
5. **`gate-or-skip.sh` returned rc 4, `runner-refused`.** Nothing ran, and it was not counted as a pass. **Prevention:** none needed;
   the refusal is by design.
6. **A hook misread a command that pipes a script into `bash -s` and also contains the word "commit".** **Recovery:** separate
   calls. **Prevention:** same as 1.
7. **`cleanup-merged` at session start was cut by a timeout** and not rerun. **Prevention:** none needed; the next session start runs it again.
8. **Planning ran two reviewers and one CTO batch, not the full fan-out** (host limits), and ran no suites. **Recovery:** twelve review seats
   and two fix rounds on the code. **Prevention:** none needed; disclosed in `session-state.md`.
9. **The planned issue comment said two things that were not true** (which refusals an alert names, and what must wait for a bastion
   replace). **Recovery:** corrected before posting. **Prevention:** review a comment that will be posted as if it were code.

## Triage

| Item | Recurring? | Disposition |
|---|---|---|
| Merge gate refuses unreadable non-merge commands | yes | already tracked: #14127, #13456 |
| Stand-in that ignores its arguments | yes | already a rule in `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` ("must make the fake refuse every argv"); I did not apply it to a shell function |
| The rest | no | noted above |

No rule, skill or constitution edit: the lesson is covered by the bullet named above, and this PR's file list is closed.

## Related

- [A fake that ignores argv proves only the last read](test-failures/2026-11-30-a-fake-that-ignores-argv-and-a-clock-compared-with-a-log-line.md)
- [Each review round found a reversal my text pins let through](2026-12-03-each-review-round-found-a-reversal-my-text-pins-let-through.md)
