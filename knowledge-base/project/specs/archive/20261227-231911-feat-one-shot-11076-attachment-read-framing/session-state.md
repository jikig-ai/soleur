# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/archive/20261227-231911-2026-12-27-feat-untrusted-content-attachment-read-framing-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-11076-attachment-read-framing-20261227T203919Z
- cto_spawns=1 in the parent run (planning used one CTO batch in two rounds)

### Errors
None blocking. Review panel at deepen was six seats; registry overlap agents were not run; delivery was probed locally on the pinned SDK, not in a hosted session.

### Decisions
- Static note, no scoring; registered under web egress and the classify flag
- KB reads out; inlined document text unchanged; document-text sites handed to #10194
- ADR-287 addendum; Closes #11076 only after the hand-over comments are posted
- Threshold single-user incident, CPO signed off

### Components Invoked
soleur:plan, soleur:deepen-plan, CTO, CPO, simplicity, typescript, security, test-design, learnings-researcher

## Operator Constraints

- constraint: dark or flag-gated, annotate-only, per ADR-287. Do not start #9543 or #10196.
- constraint: no prod apply, workflow dispatch, flag flip or credential change without my typed go, never read secrets, never open doppler.json.
- constraint: Stop before merging anything that carries a migration or new secret, or changes live approval behaviour.
- constraint: After each merge, post a short dated comment on #9601. No public security claim, and never describe in public text how a check could be got around.
- ci-is-the-gate: CI is the test gate, keep local runs small.

## Review ledger (panel 11d1a93)

- L1 P2 [agent-native AN-1/AN-4, security SEC-1] untrusted-content.ts `UNTRUSTED_PREAMBLES.attachment`: names only "the user's own messages" as authority; a subagent sees only its task, so it could under-act. The github preamble says "The task you were given and the user's own messages".
- L2 P2 [user-impact UI-1] same note, a file sent with no typed text (supported turn) has no user message to authorise acting; not in plan impact section nor in the enablement comparison.
- L3 P3 [agent-native AN-2, security SEC-2, user-impact UI-5] same note: "is a chat attachment" is untrue for a connected repo's own top-level attachments/ folder.
- L4 P2 [observability OBS-1] untrusted-content.ts mirrorOnce: passes an Error, so the logger's own Sentry mirror captures it first and the tagged event is dropped; op read-frame-error is not searchable in Sentry. Helper (pre), shared by all ops of the module.
- L5 P2 [data DI-1, quality CQ-4] ADR addendum item 7: Sentry field list incomplete (workspaceIdHash, plus one ERROR log line).
- L6 P2 [data DI-2, pattern PR-2, quality CQ-1, user-impact UI-4] flag comments in lib/feature-flags/server.ts, .env.example, cc-dispatcher.ts, message in resolve-untrusted-content-flags.ts name WebFetch (and gh) only; no pointer to enablement preconditions.
- L7 P2 [user-impact UI-2, quality CQ-6] closing comment on 11076 ("covered, dark") is in plan prose only, not in AC9 or tasks 4.1.
- L8 P2 [test-design TD-1] positive test rows use one .md path, one conversation, one read per hook.
- L9 P2 [test-design TD-2] "never logs path or content" checks only log.warn and the mirror.
- L10 P3 [test-design TD-3] no negative rows for docs/attachments/ or a dot-dot path that leaves the folder.
- L11 P3 [test-design TD-4, TD-5, TD-8] error arm without ids / non-Error throw; padded path; linked workspace; data-only sentence unpinned.
- L12 P3 (pre) [test-design TD-6, structural F1] one-rewriter test drives three inputs; Skill hooks and the worktree hint never reach their output branch.
- L13 P3 [pattern PR-3, structural] "attachments" folder name is written in attachment-pipeline.ts and in the hook, nothing ties them; a move would silently stop the note.
- L14 P3 [observability OBS-2/OBS-3, pattern PR-4, quality CQ-2/CQ-3] runbook section: error line can come from any Read; annotated does not mean the model saw it; zero lines with the flag on is not an all-clear; default row limit; fields under .message.
- L15 P3 [pattern PR-1] errorClass family list in observability.ts omits the read and gh classes.
- L16 P3 [data DI-3] precondition 1 should ask for the field set, not only the op name.
- L17 P3 [architecture A1, A2; history H-1, H-2; quality CQ-5; user-impact UI-3; performance PERF-1; security SEC-3] ADR/plan wording.
- L18 P3 [typescript TS-1/TS-2, simplicity CS-1..CS-5, pattern PR-5] tool_input cast; duplicate ctx type; duplicate telemetry helper; comment on the two path tests; ADR length.
- L19 P3 (pre) [test-design TD-7, structural] 256 KB timing test can go red under load.
Structural-cause roll-up: L1+L2 = "the note names one authority where the turn can have none"; L6+L15 = "enumerations of the flag's hooks and classes live in many comments".

## Fix round 1 (range 11d1a93..36f318e, 14 of 14 seats)

0 P1, 1 P2 (reported by three seats), P3s on wording and tests. All panel findings L1 to L18 read as closed or acceptably declined.

- P2: the subagent case was missing from the #10195 comparison lists. Fixed in the ADR and the plan.
- P3, fixed: task clause in the note (V6), Sentry tags and extra data and the debounced ERROR line in the ADR and runbook, plan text drift, mirror shape asserted for every op, exact list of silent hooks, environment clean-up in `afterEach`, `role-read` added to the errorClass comment.
- P3, declined: one hook list instead of two short copies in `server.ts` and `.env.example` (both are read on their own); `toStrictEqual` (CS-4, no property gained).

Next: one verification pass over all fix commits.

## Verification pass (range 36f318e..24253c2, 1 of 1 seat)

0 P1, 0 P2, 3 P3 on record wording, left as they are: V-1 the plan's disposition row has no scope qualifier (the ADR row has it), V-2 this ledger gave no disposition for L19 and half of L6, V-3 plan P2 and AC2 do not name the debounced ERROR line (ADR item 7 does). L19 (an existing timing test, slow under load) is not touched by this change.

## Ship Phase

- 2026-12-27: comments posted, and the two #9601 body lines edited (AC9):
  - <https://github.com/jikig-ai/soleur/issues/10194#issuecomment-8131866315>
  - <https://github.com/jikig-ai/soleur/issues/10195#issuecomment-8131866661>
  - <https://github.com/jikig-ai/soleur/issues/12754#issuecomment-8131866984>
  - <https://github.com/jikig-ai/soleur/issues/9601#issuecomment-8131867291>
  - <https://github.com/jikig-ai/soleur/issues/11076#issuecomment-8131872237>
- Wording change made at archive time, not named in commit 7221410615: the plan's two mentions of the "WebFetch soak" now say "WebFetch trial". ADR-287 keeps the word "soak"; both names mean the same period. It starts when the classify flag is turned on, is tracked on #10195, and is not a criterion of this PR.
- Escalated panel over 11d1a93..8e6ecef (15 of 15 seats): 0 P1, 1 P2, P3s on record wording and one optional test change. It ran because 8e6ecefbb6 registered the wiring suite in `test/repo-wide-suites.ts` after the verification pass. The P2 and the wording P3s are fixed in the two record commits after the panel. No change for two: the plan, the ADR and this file name one evaluation period differently, explained above, and the ADR's "2026-10-25 brainstorm ruling" is row 7 of `knowledge-base/project/brainstorms/archive/20261025-171444-2026-10-25-untrusted-content-remaining-surfaces-brainstorm.md`. Declined: a temporary plugin folder in place of the real skill in the one-rewriter case, and a row for that skill file in the local test selector; the registration is correct, and `test-all.sh` runs the repo-wide project ungated.
- AC11 and task 4.3 stay unticked here: CI runs on the pushed head, after this file is archived. The PR's checks are the record.
- Formatter gate, preflight and the pre-ready guards are recorded in the PR Test plan.
- The advisor consult and the content consult found nothing to change; content decision: skip.
