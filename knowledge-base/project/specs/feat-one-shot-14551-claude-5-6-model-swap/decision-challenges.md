# Decision challenges: Claude 5.6 model swap (PR 2 of #14551)

Rulings F1 to F10 and G1 to G8 still apply. They are in `specs/archive/20261222-221819-feat-one-shot-claude-5-6-models/decision-challenges.md`. The rows below cover only what the current tree changed or left open.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| P1 effort on Haiku leader classes (F5 names "the leader loop") | technical | Ruled by CTO agent, 2026-12-28: `high` for the two Sonnet modules only; `effort` is a required key on every module and `null` means not sent - a missing key is how the next default change goes unnoticed. |
| P2 `domain-router.ts` as a fourth schema caller | technical | Ruled by CTO agent, 2026-12-28: unchanged and out of scope - it runs on Haiku, which cannot return the new stop, and complete JSON still routes correctly. |
| P3 history note in `fix-constraints-stage-a.emitted.sha256`, and how the holds expire | technical | Ruled by CTO agent, 2026-12-28: reword the note; five `HELD` entries; the expiry test reads the CLI version of the action pin in use - only the hash field of that file is read. |
| P4 shape of a hold for chat or the leader loop | technical | Ruled by CTO agent, 2026-12-28: split the constant only if the surface fails; a held leader sends `high`; the hold names a tracking issue and expires at the next retarget of its pair - an unused constant is dead code. |
| P5 comparison harness, spend stop and verdict | technical | Ruled by CTO agent, 2026-12-28: approved with larger reservations (per call for the leader, $2.10 per chat run), pricing from `modelUsage`, no subagents, two changed-prompt resume tasks and a "not measured" outcome that holds - $0.10 of headroom does not cover a 128,000-token turn. |
| P6 order inside the PR | technical | Ruled by CTO agent, 2026-12-28: request shape, then comparison, then swap; a later change to the request builders, prompts or tools voids the result - the swap should follow the evidence. |
| P7 leader pin and live effort | technical | Ruled by CTO agent, 2026-12-28: effort and model stay live; turn 1's `prompt_version` and `allowedTools` come from the pin - the vendor's history check excludes model, effort and `max_tokens`. |
| P8 new stop reasons and refusal categories | technical | Ruled by CTO agent, 2026-12-28: add `schema_enforcement_failed`, `server_timeout`, `cryptanalysis` and `reasoning_extraction`; both stops are unusable - the docs treat them as cut output. |
| P9 task 2.9 (review-skill learning) | technical | Ruled by CTO agent, 2026-12-28: keep it in this PR as its own commit - it is small and already assigned here. |
| P10 reporting of unusable stops | technical | Ruled by CTO agent, 2026-12-28: no new op names for schema callers, but each reports the actual stop reason, and the cluster call marks the answer unusable - otherwise the create arm runs after a failed call. |
| P11 file for a held leader constant (changes P4) | technical | Ruled by CTO agent, 2026-12-28: `LEADER_SONNET_MODEL` gets its own file and only that path is held - otherwise the hold also freezes `SONNET_MODEL`, which feeds the crons. |
| P12 leader arm runs and verdict (changes P5) | technical | Ruled by CTO agent, 2026-12-28: 5.5 and 5.6 `high` first, `medium` only if `high` is cut; no reruns; a `max_tokens` stop in the stress case is recorded only - production sends no diff today. |
| P13 reservation for PDF routing, resume accounting and ledger race (changes P5) | technical | Ruled by CTO agent, 2026-12-28: $6.80, task run first, because the mock shows `maxTurns: 1` does not stop the CLI's three retries; other chat runs stay at $2.10, because `maxBudgetUsd` does; append the reservation, re-read, withdraw if over. |
| P14 model ids as arguments, served model checked, free rehearsal first | technical | Ruled by CTO agent, 2026-12-28: confirmed; cache reads priced at $0.20 to cover the fallback model - a literal would be rewritten by `--fix`. |
| P15 CLI refusal fallback and hosted chat reporting | technical | Ruled by CTO agent, 2026-12-28: leave the CLI's fallback as it is and record it in ADR-053; both chat runners report refused, cut and fallback turns in this PR - neither reads the stop reason today. |
| P16 cost line, rollback trigger and 72-hour watch | technical | Set from the CPO's sign-off conditions, 2026-12-28: over 25% more cost needs an explicit CPO decision; more than three founder-visible failures in 72 hours, or one unapproved gated tool, triggers the revert. The CPO confirms both at the second sign-off. |
| P17 pinned tool removed by a deploy (changes P7) | technical | Ruled by CTO agent, 2026-12-28: a tool must be in the pin and in the live module, checked inside the tool step - `executeTool` is shared by all classes. |
| P18 hosted chat turns that end refused, cut or capped (extends P15) | technical | Ruled by CTO agent, 2026-12-28: own copy, no "finished" notice, tagged events and the main model on the cost marker, all in this PR - the rollback trigger reads them. The CPO approves the copy at the second sign-off. |
| P19 leader switch runs, approval signal, cron watch | technical | Ruled by CTO agent, 2026-12-28: two switch runs of one class, a 400 holds; no new event for unapproved tools, state the gap; the cron count runs eight days - 72 hours misses the weekly crons. |
| Comparison spend | operator (money) | Approved by the owner on 2026-12-22 (#14563): at most about $15.30. The plan sets the hard stop at $15.30 and asks for nothing more. |
