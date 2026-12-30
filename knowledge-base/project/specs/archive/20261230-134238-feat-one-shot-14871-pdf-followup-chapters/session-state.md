# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/archive/20261230-134238-2026-12-30-fix-concierge-long-pdf-followup-chapters-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14871-pdf-followup-chapters-20261229T234541Z

run_health_dir: .soleur/runs/feat-one-shot-14871-pdf-followup-chapters-20261229T234541Z

### Errors

None blocking. The deepen pass was kept small on purpose. How overlapping messages behave was read in the code, not run; tests F4 and F5 are the first run of it.

### Decisions

- The runner reads a missing artifactPath as "nothing was resolved this turn" and keeps the cached chapters.
- A follow-up reaches the agent also when routing names no chapter or fails.
- The chapter sent last is not sent again.
- The chapter label belongs to its message, and a message being routed keeps the Query open.
- 13 rulings by the CTO agent are in decision-challenges.md. cto_spawns=2

### Components Invoked

soleur:plan, soleur:deepen-plan, soleur:engineering:cto, soleur:product:cpo, typescript-reviewer, architecture-strategist, code-simplicity-reviewer, spec-flow-analyzer

## Operator Constraints

- constraint: Scope is issue 14871 only. It changes live Concierge answers and the cost of each turn, so measure both.
- constraint: No prod apply, workflow dispatch, flag flip or credential change without my typed go. Never read secrets, never open doppler.json.
- constraint: Stop before merging anything that carries a migration or new secret, or changes live approval behaviour.
- constraint: Technical questions go to the CTO agent, legal ones to the CLO agent.
- constraint: After each merge, post a short dated comment on issue 9601. No public security claim, and never describe in public text how a check could be got around.
- constraint: Do not start issues 9543 or 10196. Issue 14596 stays open.
- ci-is-the-gate: CI is the test gate, keep local runs small.

## Review Phase (2026-12-30)

- 13 of 13 seats returned, no P1. Fixes in 528b7e7e6b. Coverage consult done: it found #14980 (chapters are never produced on a real PDF), checked with the unmocked resolver.
- Filed: #14978, #14979, #14980. The operator chose on 2026-12-30: ship #14970 as it is, then #14980 as its own plan and PR.
- Remaining: fix round over 0ea1053174..HEAD (12 mapped seats), qa, compound, ship.

## Fix round 1 (2026-12-30)

- 12 of 12 seats returned, no P1. All findings fixed with tests, except three that only matter once #14980 is fixed; those are noted there.
- One dissent, on the plan's accepted risk "a PDF replaced under the same name": the seat's fix was taken, so no ruling is open.
- Remaining: attest the round, one verification pass, qa, compound, ship.

## Verification pass (2026-12-30)

- One seat, no P1, one P2, four P3. All fixed or, for the status of a held message, taken back to today's behaviour and noted on #14843.
- `fix-round-cap: escalate escalations=0 cap=2 source=tally shas= post_cap=0`: a fix after the verification pass, so the full panel reads the whole fix diff.

## Escalated panel 1 (2026-12-30)

- 13 of 13 seats, no P1. Attested over `0ea1053174..8151d0ef6e`.
- Fixed: the notes for a missing or replaced PDF now carry the rule on the chapter label; a PDF that was gone before the first read is no longer asked for again by the agent;
  the replaced check is asked again after the pick; only a real chapter label is taken off an answer; "continuing" is said only when an answer follows; three rules got tests.
- Left: the founder's text "please re-attach it to continue" in that same case (CTO ruling of 2026-12-30 keeps it; a hash from the resolver, #14980, makes it true).
- Pre-existing, filed: a held message that is lost when the founder leaves, and answers saved with an expired token.

## Escalated panel 2 (2026-12-30)

- 13 of 13 seats, no P1, no P2. Attested over `0ea1053174..675679e5ae`. The P3 that are left are on #14980 (issuecomment-8220041951).
- `fix-round-cap: capped escalations=2 cap=2 source=tally shas=09c9798510,0ba8af58bf post_cap=0`: from here a fix gets one seat, and only a P1 is fixed in this PR.
- Review is complete. Next: qa, compound, ship.
