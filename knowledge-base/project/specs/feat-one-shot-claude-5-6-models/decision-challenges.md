# Decision challenges: Claude Opus 5.6 and Sonnet 5.6

Evidence for every row is in the plan's `## Research Insights`.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| F1 delivery shape | technical | Ruled by CTO agent, 2026-12-22: two PRs; this branch carries PR 1 (pins, shim enforcement, guard replacement, ids still 5.5), PR 2 carries the id swap plus F5, F6, F8 - a sandbox change and a model change must be revertable separately. |
| F2 pin version | technical | Ruled by CTO agent, 2026-12-22: claude-code 2.1.354 / agent-sdk 0.3.354 - every measurement was taken on it; moving to .355 means repeating the probes. |
| F3 bwrap shim | technical | Ruled by CTO agent, 2026-12-22: bake a root-owned `/etc/claude-code/managed-settings.json` with only `sandbox.bwrapPath`, refuse production agent sessions when it is missing or wrong, and prove the shim ran with evidence from inside the call - the only route measured to work. |
| F4 binary guards | technical | Ruled by CTO agent, 2026-12-22: one shared mock-API probe replaces Guards 4, 5, 6 and `[2b]`; a behavioural argv capture replaces the static argv pins - the new bundle is bytecode, so text matching is blind. |
| F5 effort | technical | Ruled by CTO agent, 2026-12-22: `high` for the leader loop, the compound-promote cluster call and `scripts/compound-promote.sh`; `medium` for the digest, the draft edit and the create arm; credit probe unset; no `max_tokens` change; `AUDIT_EFFORT` stays `high`. |
| F6 schema failure | technical | Ruled by CTO agent, 2026-12-22: fail visibly, no retry - each caller already has a fallback or a next run; a recurring observed rate flips this to one bounded retry. |
| F7 server-side fallback | technical | Ruled by CTO agent, 2026-12-22: not adopted - a beta that could bill a founder's key for a model our ledger does not record. |
| F8 leader prompt drift | technical | Ruled by CTO agent, 2026-12-22: pin `systemPrompt`, `tools` and `promptVersion` in one memoized step at run start - the 400 is terminal for the run. |
| F9 CI workflows | technical | Ruled by CTO agent, 2026-12-22: the four workflows stay on Sonnet 5.5, tracked in #12589, until an action release bundles CLI 2.1.354 or later. |
| F10 resumed sessions ignore updated context | technical | Ruled by CTO agent, 2026-12-22: separate issue; the fix is to move per-turn lines into the newest user turn, never `snapshot: false`. |
| The model swap ships in PR 2, not in this branch's PR | operator (scope) | Default taken: both PRs are planned here and PR 2 starts as soon as PR 1 is live. Nothing the operator asked for is dropped. |
| npm 3-day release-age floor | operator (schedule) | Default taken: no waiver. PR 1 cannot merge before 2026-12-24 18:19 UTC. |
| PR 2 live effort comparison on the leader loop | operator (money) | Needs authorization before it runs: 10 synthetic runs, at most about $3.30 (10 x the $0.33 worst case in `leader-prompts/constants.ts`). |
