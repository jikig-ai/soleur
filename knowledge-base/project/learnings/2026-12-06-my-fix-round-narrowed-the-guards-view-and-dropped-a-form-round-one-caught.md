---
title: My fix round narrowed the guard's view and dropped a form round one caught
date: 2026-12-06
category: workflow-issues
module: registry-proxy-image-mirror
tags: [review, guard-test, mutation, signing, cosign, zot, ci]
issue: 11637
pr: 13625
---

# Learning: my fix round narrowed the guard's view and dropped a form round one caught

`<proxy>` stands for the registry proxy image.

## Problem

PR-3a0 of #11637 adds keyless cosign signing to the `<proxy>` image mirror and a guard test that pins
everything the signature depends on. Three review rounds ran: a 12-seat panel, an 11-seat targeted fix
round, and one verification pass.

1. **Round 2 reopened a hole that round 1 had closed.** To stop `local ref="${1:?}@${DIGEST}"` reading
   as a write to `DIGEST`, round 2 judged `local`/`read`/`mapfile` on an `unexpanded()` view, which
   strips quoted strings and `${...}`. That view also strips a QUOTED NAME, so `read -r "DIGEST"` and
   `local "X"` stopped counting as writers. Round 1's raw `read` pattern had caught them. The local
   battery could not see this, because no mutant spelled the name quoted. The read-only verification
   pass found it by reading the new view against the old one.
2. **"Merge writes nothing to production" was false.** The brief, CTO ruling F22 and the PR body all
   said it. The guard test lives under `apps/web-platform/`, and `web-platform-release.yml` has no
   exclusion for test files, so the merge runs a patch release and redeploys the unchanged app.
   PR-2 (#13316) did the same. Only the architecture seat checked the claim against the release
   workflow.
3. **A signature with no image verifies.** On zot v2.1.22, a copied `sha256-<hex>` signature tag with
   no image beside it answers `cosign verify` with exit 0, and survives gc and retention passes. A
   signature probe therefore never proves the image is present. The engine is safe only because
   `verify_target` reads the image before every probe, and the guard pins that order.
4. **Batteries on a contended machine.** Four of the round-2 mutation rows ended in exit 137/124
   (SIGKILL or timeout). Those are not kills, and the operator then stopped local tests.

## Solution

- `writersOf` judges declaration and read forms on two views: `unexpanded(l)`, and the dequoted line
  with only `${...}` removed. The write table gained `read -r "${n}"` and `local "${n}"` rows. Closed
  write forms (`unset`, `declare`, namerefs including `local -rn`, `printf -v`, `read -a`, `mapfile`,
  `eval`, and `read` into a runtime name) are refused anywhere in the engine.
- F22 is corrected in the record: the merge runs no infra apply and no mirror, but it does fire the
  routine web-platform release.
- The engine comment and the F49 row (PR-3b's build-time verify) state the signature-with-no-image
  fact.
- In this PR's battery output, rows that exited 137/124 are reported as "lost to load", never as
  killed.

## Key Insight

A fix that changes how a guard SEES text (a normalisation, a stripped view) is a new guard, not a
patch. Re-drive the previous round's whole write-form table against the new view, not only the
forms that motivated the change. The rows most at risk are the ones the change was not about.

## Session Errors

1. **Two fix-round seats stalled on the stream watchdog (600 s without progress).** Recovery: resumed
   the SAST seat; respawned the structural seat read-only, with an incremental report file.
   **Prevention:** brief long-running seats to write findings to a file as they go and to cap sandbox
   runs at about a minute.
2. **Inherited framing: "merge writes nothing to production".** It was copied from the brief into
   F22 and the PR body without being checked against `web-platform-release.yml`. Recovery: F22
   corrected; PR body to be reworded. **Prevention:** plan-sharp-edges bullet (route-to-definition,
   this PR); ship's post-merge step already verifies triggered release workflows.
3. **The round-2 fix dropped quoted-name writers.** Recovery: verification pass, then a two-view
   `writersOf` with new table rows. **Prevention:** the review skill's "a fix commit is the
   least-audited surface" rule already covers this, and it is what caught it. Add to it in practice:
   when a fix changes a guard's view, re-run the prior round's write table.
4. **Battery under contention.** Rows ended in exit 137/124, and the operator asked for no local test
   runs. Recovery: stopped the battery, removed the sandbox, relied on CI. **Prevention:** check load
   before a local battery; on a contended machine, use CI or a read-only verification seat.
5. **The C4 renderer timed out under load.** Recovery: reverted the one-word edge edit and carried it
   to PR-3a's tasks. **Prevention:** when a generated-artifact edit cannot be regenerated, leave the
   source unchanged rather than commit a drifted pair.
6. **The rehearse job failed on a GHCR `docker` pull EOF.** Recovery: re-ran the failed job.
   **Prevention:** bounded `docker pull` retry in the rehearse zot step (this PR).
7. **Stale assertion after a message change.** The 404 remedy text changed and one test still
   asserted the old text. Recovery: assertion updated. **Prevention:** grep the test file for the old
   message string in the same edit that changes a `fail` message.
8. **Hook blocks.** One diagnostic command accidentally included a stash listing, and a heredoc
   quoting the full-command-line process-match flag tripped the process-match guard. Recovery: re-ran
   without the stash call, and wrote the file with the Write tool. **Prevention:** none needed; the
   guards worked as designed.
9. **Pipe status read as the command's verdict.** `shellcheck ... | sed ...; echo sc=$?` reported
   `sed`'s status. Recovery: re-ran shellcheck unpiped. **Prevention:** already a work-skill rule
   (never pipe a command whose exit code is the result).
10. **The draft `test` aggregate failed by design** ("full battery owed at ready"). Recovery: read the
    aggregate log before acting. **Prevention:** none; read the aggregate's verdict line first.
11. **Forwarded from the pre-compaction session (session-state and summary):**
    - a CTO spawn failed on an account switch;
    - the masked copy gave a shellcheck false positive (`<proxy>` read as a redirect);
    - SC2015 on `A && B || C`;
    - Guard 3 timed out under load;
    - the export test matched "re-export" in fail messages;
    - a battery was launched before its control was green;
    - battery anchors matched twice;
    - a sandbox allocation ran outside the repo cwd;
    - `run.sh` truncated earlier results;
    - the probe misread another signer as infra;
    - hook blocks on process matching and `git -C $VAR commit`;
    - F50's measured-false premise.

    Each was recovered in-session, as recorded in session-state.md. **Prevention:** the control-first
    and unique-anchor battery rules already exist in the work skill.

## Tags

category: workflow-issues
module: registry-proxy-image-mirror
