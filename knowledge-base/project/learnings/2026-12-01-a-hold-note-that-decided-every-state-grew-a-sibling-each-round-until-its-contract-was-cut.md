---
title: A hold note that tried to decide every state grew a sibling finding each round until its contract was cut
date: 2026-12-01
category: workflow-issues
module: knowledge-base/engineering/operations/runbooks
tags: [review, fix-round, runbook, state-machine, contract, residuals, markdownlint]
issue: 11710
pr: 13255
---

# Learning: cut the contract of a hold note, do not add branches to it

## Problem

A dated "do not dispatch" note on `key-rotation.md` had one exception. Review found states it left open, so each round added a branch.
The panel, the targeted round, the verification seat, a second panel and one more seat each found a sibling of the last finding: a dev
leak whose apply failed, a red `verify-peer-deploy`, a guard refusal that also skips `apply`, a leak rotate dispatched after the hold
ends, a re-run refusal whose first attempt may have written. The last branch I wrote sent the reader to a command that prints a live
secret, and a sentence I added ("if it ends red, the old value is not revoked") was false for one key.

## Solution

The CTO ruled the contract instead of another branch: the note decides only runs dispatched while the hold is on, plus one paragraph
after an absent-copy rotate. Every later run belongs to the tables that were already on the page. Any state not named stops and gets a
ruling. The residuals are written in the decision row. The next fresh seat found no P1 and no P2.

## Key Insight

A temporary note sits on top of a page that already has a state machine. Its job is to say which part of that machine it suspends, for
how long, and to hand everything else back. The second round whose finding is a sibling of the first is the signal to rule the contract
and state the residuals, not the fifth. Related: [each fix round found the next sibling until the test stated its
residuals](2026-11-11-each-fix-round-found-the-next-sibling-until-the-test-stated-its-residuals.md) and [a runbook routing table is a
state machine the code never sees](2026-11-27-a-runbook-routing-table-is-a-state-machine-the-code-never-sees.md).

## Session Errors

1. **Five rounds on one note before its contract was ruled.** Recovery: CTO ruling Q2-r3. **Prevention:** at the second sibling round on
   prose that prescribes actions, ask the ruling agent for the contract and its residuals before writing more text.
2. **`quality-guards` (a required check) went red on MD032 and stayed red for two fix rounds.** Recovery: `scripts/markdown-lint.sh` on
   the changed files. **Prevention:** on a Markdown diff run `bash scripts/markdown-lint.sh $(git diff --name-only origin/main...HEAD)`
   before every push; the infra prose linter does not replace it.
3. **A fix sent the reader to a bare `doppler secrets get` in a state where the value may be live.** Recovery: the instruction was
   deleted. **Prevention:** before a runbook line names a read, ask what it prints in the state that sends the reader there.
4. **An egress verdict was cited without the later record that corrected it (#11711).** Recovery: the Doppler reading is named and scoped
   to that run. **Prevention:** before citing a run's verdict, read the tracker's later comments for that run id.
5. **"Next read" and "the one overlap" were written from two runs without listing the runs between them.** Recovery: the claims were cut
   to what was proven. **Prevention:** a "next", "only" or "one" claim needs the full run list for the window.
6. **The local affected gate was started four times on heads a pending review then replaced.** Recovery: stopped each time, nothing
   measured. **Prevention:** start the gate after the last seat of a round has reported, not beside it.
7. **I said I would write the CI override token, then read its contract ("when in doubt, no") and did not.** The operator's message was
   a question. Recovery: no token; ship reads CI evidence instead. **Prevention:** read the writer contract of an override before
   announcing it.
8. **The review completion check failed with the coverage trailer one commit below the head.** Recovery: the owed session-state commit
   carries an `Attestation:` line. **Prevention:** already tracked in #13202; until then emit the coverage trailer last.
9. **Two agent spawns got no verdict from the auto-mode classifier; one brief was blocked by the commit-scan hook; a suite watcher
   reported "failed" because `grep -c` exits 1 on zero.** Recovery: re-issued alone, written with the Write tool, rc read directly.
   **Prevention:** one Agent call per response after a file change; never take a verdict from a watcher's exit code.

## Tags

category: workflow-issues
module: knowledge-base/engineering/operations/runbooks
