---
title: "A new ledger row made four older records false, and my recovery row read a silent probe as a loss"
date: "2026-12-22"
category: workflow-issues
module: scripts/encryption-posture-ledger.json
problem_type: documentation_gap
component: documentation
symptoms:
  - "The plan listed two records; review found four more files stating the superseded facts"
  - "A corrected runbook row could lead an operator to declare total loss of a store that was still open"
root_cause: scope_issue
resolution_type: documentation_update
severity: medium
issues: [14388, 8620]
pr: 14560
tags: [encryption-posture, article-30, runbook, records, supersession]
---

# Learning: a new record can make older records false

## Problem

PR #14560 added one ledger row and one Article 30 leg: the Inngest host's unencrypted system disk caches the passphrase of the encrypted Redis volume. The plan checked the neighbouring ledger row and the public privacy text, and scoped the change to two records.

The new fact contradicted three claims that were repeated elsewhere: "two copies of the passphrase", "the Doppler copy is the only opener the host reads", and "the boot token can write the Doppler copy" (false since the host replace of 2026-11-11, run 43115757996, not because of the new row). Review found them live in `compliance-posture.md`, ADR-282, `inngest-luks-cutover-6894.md` and the C4 model.

The first fix then added a new fault. The runbook row for "both copies lost" said a probe row with `verdict=ok` proves the cached copy, and "without that copy: total loss". It did not say what a missing or `indeterminate` row means, and it did not forbid a reboot. Four seats flagged it independently.

## Solution

- Swept the subject (`INNGEST_REDIS_LUKS_KEY`, `inngest-boot`), not the wording, and marked most stale claims with a dated correction. The two C4 descriptions and two sentences in the LUKS runbook were rewritten in place. Terraform comments with the same claim went to #12158, because editing those files starts an apply on merge.
- Rewrote the recovery row: no replace, reboot or stop; the store stays readable while the volume is open; a missing, stale or `indeterminate` probe row says nothing; total loss only once the volume is closed and no copy opens it.

## Key Insight

1. When a record adds a copy, a reader or a writer, every sentence that counts copies, readers or writers is a suspect. Sweep for the subject while planning; the result decides the file list.
2. A recovery step that uses a probe needs three branches: yes, no, and no answer. If "no answer" is not written down, a reader under pressure takes it as "no".

Both are instances of rules that already exist (the "PROPAGATED" rule in `work/SKILL.md`, and the SUBJECT sweep in `compound/SKILL.md` Phase 0.5), so no rule or skill text is added. The three-branch point has no written rule of its own.

## Session Errors

1. **The plan's sweep stopped at the neighbouring row and the public text.** Recovery: four more files corrected at review and disclosed in the PR body. **Prevention:** run the subject sweep during planning, before the file list is fixed.
2. **A fix introduced a false total-loss path in a runbook.** Recovery: rewritten in the next commit and verified. **Prevention:** for each probe-based step, write the "no answer" branch.
3. **A run number went into ADR-282 before its log was read.** The number came from a run list; that run was a different operation. Recovery: the log check, made before the commit, gave 47267770064. **Prevention:** read the log line first, then cite the run.
4. **The audit text said "the one earlier record".** At least two others existed. Recovery: the CLO supplied the full list and "not presented as complete". **Prevention:** use a universal claim only with the search that supports it.
5. **A background task reported exit 0 while its suite had 5 failures.** The wrapper's exit code was the notification's. Recovery: the suite's own `RC=1` line was in the log and was read. **Prevention:** already covered; keep writing `RC=$?` right after the command.
6. **Those 5 failures measured nothing.** `test-affected-kb-consumers.test.sh` hit the 900 s listing limit of `scripts/test-all.sh` (`_ENUM_DEADLINE_S`, override `SOLEUR_ENUM_DEADLINE_S`) under host load. Recovery: disclosed in the PR; CI runs the suite. **Prevention:** none needed beyond reading the reason before calling it a regression.
7. **Four suites timed out at 270 s when ten ran at once on a loaded host.** Recovery: re-run two at a time with a 1500 s limit; all passed. **Prevention:** set the limit from the suite's measured time in `scripts/suite-durations.tsv`.
8. **One command was blocked because it held a secret scan, a push and a merge dry run while a commit was unpushed.** Recovery: split in the order the hook names. **Prevention:** one-off.
9. **Forwarded from planning:** a lint dry run briefly overwrote the ledger file (restored, no difference), the deepen step ran a reduced agent set (disclosed), and the fact checker could not use `gh` (dates rest on the planner's log reads). One-off.

## Triage

| Item | Recurring? | Disposition |
|---|---|---|
| 1, 2, 3, 4 | yes | Covered by existing rules; recorded here |
| 5, 6, 7 | yes | Covered by existing rules; host load is the trigger |
| 8, 9 | no | One-off |

## Related

- `knowledge-base/project/learnings/2026-11-06-a-ledger-of-readings-went-stale-inside-its-own-review.md`
- `knowledge-base/project/learnings/2026-12-04-a-recorded-read-proved-less-than-my-verification-said.md`
- `knowledge-base/legal/audits/2026-12-counsel-review-14388.md`

## Tags

category: workflow-issues
module: scripts/encryption-posture-ledger.json
