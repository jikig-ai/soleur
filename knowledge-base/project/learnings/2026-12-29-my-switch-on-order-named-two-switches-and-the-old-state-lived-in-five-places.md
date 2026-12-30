---
title: My switch-on order named two switches, and the old state lived in five places
date: 2026-12-29
category: logic-errors
module: credential-broker
problem_type: incomplete_procedure
component: feature_flags
severity: high
tags: [feature-flags, rollout-order, review, rulings, seat-brief, verify-sentinel]
issue: 11637
pr: 14924
---

# Learning: my switch-on order named two switches, and the old state lived in five places

## Problem

PR #14924 made a failed flag read ask a database list, so that only enrolled workspaces lose GitHub access. That made the order of switching
matter. The ruling, the ADR, a code comment and a legal memo all said: "list the workspace, then turn its flag on". Every unit test agreed,
because each test sets the state it needs.

The order was wrong in a way that no test could show. The old state also lived in places that neither switch reaches:

1. the list (database);
2. the flag (Flagsmith, cached for 30 seconds in each process);
3. the mirror in Doppler;
4. the mirror **in the running process**, which is the value from its start;
5. a session that is already open, which keeps the token it was given.

With list and flag right and 4 or 5 old, an enrolled workspace would still get the token that the feature exists to remove. Five of the 18 review
seats found a piece of it: architecture (4), user impact and the path map (5), security (a wrong id in 1), code quality (as a question).

## Solution

The order now ends with a release of both web hosts that starts after the switch. One release replaces the process (4) and ends the
sessions (5). It names what proves it (two jobs green, one log line on each host), what to do when a step fails, and what survives anyway: a
token that was already issued, for at most an hour. The memo points to the ADR and no longer repeats the steps.

## Key Insight

**An order of switches is right only when it names every holder of the old state.** Write the holders down first: store, cache,
configuration, running process, open session, issued credential. Then give each one the step that renews it, or the time after which it is
gone. "A before B" for two switches says nothing about the other holders. A test cannot find the gap, because a test starts in one
consistent state.

Two smaller ones from the same review:

- **A ruling on what data a function handles needs its body.** The legal texts listed the three arguments of the check. The query also read
  every member of the workspace. The approval was withdrawn the same day.
- **A sentinel with wildcards pins its ends.** An ordered `LIKE` with a `%` between the conditions matched a body with a condition added in the
  middle, while its header said that no added condition matches. Looking for the whole statement as one literal is shorter and does what it says.

## Session Errors

1. **Review seats could not run `git diff`.** I committed the empty attestation and spawned the fix round before pushing it; a hook refuses
   calls that look like a merge step while a commit is unpushed. Recovery: pushed; the seats used plain reads.
   **Prevention:** push the attestation before the next spawn (bullet added in `risk-tier-and-fix-rounds.md`).
2. **Seven seats and the CTO agent had a read-only search refused** because its text named the flag script; the CTO agent could not write its
   rulings file. Recovery: the lead recorded the rulings itself and ran none of the refused commands.
   **Prevention:** the brief names such files in advance (same bullet).
3. **The switch-on order left out the running process and open sessions.** Recovery: CTO ruling, ADR-325 amended.
   **Prevention:** bullet added in `plan-sharp-edges.md`.
4. **A legal ruling rested on a function's arguments.** Recovery: corrected texts and a new section in the assessment.
   **Prevention:** a ruling request quotes the query, not the signature.
5. **A verify file claimed more than its pattern pinned.** Recovery: one literal fragment, run on Postgres against six bodies.
   **Prevention:** drive one edit in the middle of the pinned text, not only at its end.
6. **A rollback fix named one leftover check file and missed its neighbour.** Recovery: both named.
   **Prevention:** when a text makes a step required, read what that step itself leaves behind.
7. **Two counts typed from memory were wrong** (a test floor of 18 for 17 tests; the ledger totals). Recovery: counted and corrected.
   **Prevention:** print the number in the call that writes it.
8. **The panel was resumed before main was checked,** and main had moved into three conflicts. Recovery: rebased after the seats returned.
   **Prevention:** after a restart, run the conflict check first.
9. **Heavy local runs on a loaded machine** (load up to 74 on 16 cores): scan tests timed out, a battery stopped in its control run, a ratchet
   lane aborted. Recovery: the owner asked to rely on CI.
   **Prevention:** when the load is above the core count, propose CI before starting a battery.
10. **A host restart stopped 17 seats.** Recovery: resumed from their transcripts, none lost.
    **Prevention:** none needed.
11. **Small hook refusals:** a full-command-line process search, a commit path held in a variable, an agent message sent in the same step as
    another call, a shell heredoc whose prose named the process search. Recovery: the form each hook asked for.
    **Prevention:** hook-enforced already.
12. **Forwarded from planning:** one command blocked by an unpushed commit, no product test during planning, six plan reviewers instead of the
    full set. Recovery: pushed; the tests ran in the work phase.
    **Prevention:** none needed.
13. **The legal attestation answered the triggers of this issue's own audits only.** Audits of other issues had triggers that fire on the same
    merge (any commit under `server/approval/`, any edit to the three public documents). A reader of the last commits found it. Recovery: the
    CLO agent swept every audit and answered them in the same file.
    **Prevention:** ask for an attestation with the sweep in the request: every file in `knowledge-base/legal/audits/` that has
    re-evaluation triggers, each held against `git diff --name-only origin/main...HEAD`.

## Related

- [2026-11-01-every-fix-to-the-run-sheet-covered-the-state-i-was-thinking-of-and-the-sheet-had-eight-more.md](2026-11-01-every-fix-to-the-run-sheet-covered-the-state-i-was-thinking-of-and-the-sheet-had-eight-more.md)
- ADR-325, amendment of 2026-12-29, #13946

## Tags

category: logic-errors
module: credential-broker
