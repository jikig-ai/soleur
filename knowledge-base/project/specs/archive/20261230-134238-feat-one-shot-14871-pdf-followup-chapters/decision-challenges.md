# Decisions: #14871, chapter text on follow-up questions

Rulings by the CTO agent on 2026-12-30, in two rounds: before the plan was written, and after the plan review. The evidence is in the plan.
Where the second round changed a ruling, only the later one is shown.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| How the runner knows that nothing was resolved this turn | technical | Ruled by CTO agent, 2026-12-30: an absent `artifactPath` in the runner, no new field from the ws handler - the resolver sets it for every document it accepts, and a second signal could drift |
| A follow-up for which routing names no chapter, or fails | technical | Ruled by CTO agent, 2026-12-30: pass the founder's message on without chapter text, keep the report and the routing cost, park at the cap - today these messages reach the agent, and the one-condition fix alone would have stopped them |
| A follow-up whose chapter cannot be extracted or read | technical | Ruled by CTO agent, 2026-12-30: deliver it with one fixed note and no chapter label; a deleted file keeps its fixed text - routing has no "none" answer, so an unrelated message could be refused (second round, after the CPO's condition) |
| The same chapter as the last one sent | technical | Ruled by CTO agent, 2026-12-30: do not send it again; remember the last chapter only; forget it on compaction, on a failed turn and when the document changes - a resend costs about $0.09 for a 35-page chapter and fills the session |
| Which chapter label an answer gets when messages overlap | technical | Ruled by CTO agent, 2026-12-30: keep the chapter per message, in send order, and settle messages in that order, in this PR - the fix makes a wrong label reachable in ordinary use; if it proves larger than expected, the settling part goes back to #14878 |
| Closing a Query while a message is being routed | technical | Ruled by CTO agent, 2026-12-30: a message being routed counts as busy, a sent one does not - otherwise the message could be dropped without a word |
| Which reader opens the PDF | technical | Ruled by CTO agent, 2026-12-30: `readKbFile`, in this PR, and no chapter context without a workspace path - the read now happens long after the resolver's, so both follow one rule; the leader's read is tracked separately |
| The cost cap counts too much | technical | Ruled by CTO agent, 2026-12-30: not here, it is #14843 - the right fix covers both runners and the usage rows; the plan states the honest bound |
| The system prompt promises a chapter on every message | technical | Ruled by CTO agent, 2026-12-30: leave the wording and list the risk - it is so today, and a new wording needs the comparison that ADR-287 already asks for |
| A Query that closes between the warm check and the dispatch | technical | Ruled by CTO agent, 2026-12-30: out of scope, own issue - older than this change and not made worse by it |
| Order of two messages sent within seconds | technical | Ruled by CTO agent, 2026-12-30: do not serialise routing, track it on #14878 - both are delivered, and one slow routing call would hold up later messages |
| Where the decision is recorded | technical | Ruled by CTO agent, 2026-12-30: a dated addendum to ADR-287, no new ADR - same module, flag and rule |
| Flag or staged rollout | technical | Ruled by CTO agent, 2026-12-30: neither, a plain revert is enough - all new state is in memory and per Query |
| Review seat: fix the cold start without document fields in this PR | operator (scope) | Not here, #14978 - the operator's brief: "Scope: #14871 only"; the CTO ruling above says the same |
| Review seat: fix the leader's equivalent read in this PR | operator (scope) | Not here, #14979 - the operator's brief: "Scope: #14871 only" |
| Review seat: `unanswered` as a set without stages | taste | Kept as a map - no wrong result either way, and the stage names say what the message waits for |
| #14970 has no live effect until #14980 is fixed: ship, widen or hold | operator (scope) | Operator, 2026-12-30: ship #14970 as it is, then #14980 with its own plan and PR |
