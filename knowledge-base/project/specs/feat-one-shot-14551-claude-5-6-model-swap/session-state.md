# Session State

run_health_dir: .soleur/runs/feat-one-shot-14551-claude-5-6-model-swap-20261227T225004Z

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-27-feat-claude-5-6-model-swap-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14551-claude-5-6-model-swap-20261227T225004Z
- cto_spawns=2 (row P16, before work; the last three technical rows, in review)

### Errors
- A review agent ran a Python lint with bash; no .tf file, state or .terraform directory was found afterwards.
- The plan is about 6,900 words; deepen-plan ran five reviewers that plan review had not used.

### Decisions
- Request shape first, then review and a free rehearsal, then the paid comparison, then the swap.
- Comparison capped at 15.30 USD by a committed ledger (leader 3.30, chat 12.00); only `pass` moves a surface.
- Hosted chat refusals and cut answers get their own copy, no "finished" notice and a Sentry event.

### Components Invoked
soleur:plan, soleur:deepen-plan, claude-api, soleur:engineering:cto, soleur:product:cpo, plan-review and deepen-plan agents

## Operator Constraints
- constraint: Do not touch the primary checkout or its uncommitted files; use this worktree's plugin copy.
- constraint: No cleanup-merged, and no removal of worktrees, branches, images or temporary directories during this run.
- constraint: Comparison spend: hard stop at 15.30 USD.
- ci-is-the-gate: shall we rely on CI given the machine is contended?

## Review Phase

- Escalation 2 (last full panel) over `f6451370ea..e476efb7d5`: 14 of 14 seats, no P1.
- fix-round-cap: capped escalations=2 cap=2 source=tally shas=c5cabd92dc,1edf6d5324 post_cap=0
- class=which-turn-ends-a-conversation round=4 class-fix=landed run-time-binding=yes — the SDK result names the messages it answered (`user_message_uuids`)

| Cause | Seats that named it | Grade | Outcome |
|---|---|---|---|
| Leader document path is checked before its control characters are stripped, and read after | semgrep-sast | P2, security exposure, so P1 under the cap rule; before this PR | fixed here, with a test that fails without the check |
| "Which chapter?" and three replies like it share the bubble of a running answer | user-impact, pattern-recognition, nextjs-react | P2 by the seats; raised to P1 by the CTO, data loss | fixed here; the smaller parts are in the hosted chat issue |
| A turn whose status write throws stays in the list of running turns | git-history, typescript, data-integrity | P2 by one seat, P3 by two | issue (leader chat) |
| Messages keep the order of asking, not of sending | architecture, performance, security, typescript, code-quality, data-integrity, agent-native, pattern-recognition | P3 | issue (hosted chat) |
| A status held back for a running answer is never written | security, user-impact, architecture, code-quality, data-integrity, test-design | P3 | issue (hosted chat) |
| Other single findings on turn ends, a silent hang and missing tests | several | P3 | the two chat issues |
| A leader run whose only label call failed says "Done." | agent-native | P3, before this PR | issue (leader run) |

Correction, 2026-12-28: the lead had filed the second row as "not data loss". The CTO overruled that: a saved answer is lost, and it needs no chapter question, only a second message. It is fixed here (row D3 of `decision-challenges.md`).

- fix-round-cap: capped escalations=2 cap=2 source=tally shas=c5cabd92dc,1edf6d5324 post_cap=1
- First capped seat, over `2df3ea29a4`: one P1. The first fix of the document path could still be passed; the second one strips the path before it is joined, so one path is checked, read and shown.
- Second capped seat, over `c96335ffab`: no P1, three P3, added to #14878. 2000 random runs of messages, texts, results and chapter choices through the real dispatcher, runner and client lost no text.
