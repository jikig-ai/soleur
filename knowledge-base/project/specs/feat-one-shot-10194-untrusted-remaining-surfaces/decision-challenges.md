# Decisions: feat-one-shot-10194-untrusted-remaining-surfaces

Headless planning on 2026-12-28 for #10194 (epic #9601). Technical forks were ruled by the CTO agent: F1 to F14 while drafting, R1 to R11 after the plan reviews.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| F1 PDF tables of contents and chapter text: live label, flag-gated label, or out | technical | Ruled by CTO agent, 2026-12-28: flag-gated, prompts byte-identical when off - the only option that routes the surface and stays dark; the label goes ahead of the chapter heading and of the table of contents |
| F2 same flag or a new one | technical | Ruled by CTO agent, 2026-12-28: same flag, read only when the document has chapters - a second flag adds a combination nobody will measure |
| F3 how the value reaches the Concierge runner | technical | Ruled by CTO agent, 2026-12-28: `labelAsData` on `DocumentExtractMeta`, set on a new object in the dispatcher and copied at both context sites - that object already reaches the prompt builder and the retry |
| F4 the leader's separate sanitiser | technical | Ruled by CTO agent, 2026-12-28: use the shared sanitiser in the flag-on branch only - an unconditional swap would change live prompt text |
| F5 `gh` note on failed Bash commands | technical | Ruled by CTO agent, 2026-12-28: accept for all read-style commands, as a second entry under the same condition, never reading or logging the error text - narrowing would need the error text |
| F6 failures of `Read` and `WebFetch` | technical | Ruled by CTO agent, 2026-12-28: out, recorded as not covered - the note text and the scorer both need a result; evidence of file or page text in an error reopens it |
| F7 MCP error text and write results | technical | Ruled by CTO agent, 2026-12-28: out, with shape tests - framing here would be live. Corrected for the board write tools by R9; no new shape tests by R5 |
| F8 leader `tool_result` | technical | Ruled by CTO agent, 2026-12-28: out, with a shape test - live, billed to the founder, and it returns ids, URLs, SHAs, a ref and label names; reopen if a read tool is added |
| F9 weekly machinery drain | technical | Ruled by CTO agent, 2026-12-28: label behind a repository variable that is unset, with a parity test - it reads issue text and can write, and an unconditional label would be live |
| F10 stage A and code-review workflows | technical | Ruled by CTO agent, 2026-12-28: out - stage A edits this repository's own code with no write token and its template ships to customers; the review workflow is disabled |
| F11 compound-promote scheduled prompt | technical | Ruled by CTO agent, 2026-12-28: out here, owner #10977 - fencing now would change that issue's baseline, and the input is merge-reviewed text |
| F12 telemetry for the document label | technical | Ruled by CTO agent, 2026-12-28: no new line - the only step that can fail already reports itself; make that message generic |
| F13 addendum or new ADR, and threshold | technical | Ruled by CTO agent, 2026-12-28: dated ADR-287 addendum, status `adopting`; single-user incident with CPO sign-off |
| F14 close #10194 or only reference it | technical | Ruled by CTO agent, 2026-12-28: `Ref` only - #10195 keeps #10194 open until a dev session shows a `subagent=true` classify line, which needs the flag on |
| R1 own text for the PDF routing step | technical | Ruled by CTO agent, 2026-12-28: accept - the router is a different reader with a fixed reply format |
| R2 outside advisor: keep the value off the cached chapter context | technical | Ruled by CTO agent, 2026-12-28: keep F3, now a required boolean on the context - a parked message re-enters the chapter dispatch without dispatch arguments |
| R3 outside advisor: ship the leader's sanitiser change separately or drop it | technical | Ruled by CTO agent, 2026-12-28: keep F4 - ADR-287 decision 7 is about tool output, and an ungated change would be live; the ADR says the flag also selects the sanitiser |
| R4 a new census of workflows that run the action | technical | Ruled by CTO agent, 2026-12-28: none - `claude-pin-lockstep.test.ts` already compares discovered carriers both ways |
| R5 new tests for write-result shapes (amends F7) | technical | Ruled by CTO agent, 2026-12-28: none - three existing suites pin the real shapes, checked for the workflow-run result too |
| R6 where the Concierge flag read goes | technical | Ruled by CTO agent, 2026-12-28: before the turn-start status write, in sequence - parallel would spend a read on refused turns |
| R7 follow-up messages that lose the chapter context | technical | Ruled by CTO agent, 2026-12-28: reproduce and file separately - a fix changes live answers and per-turn cost, so it is not dark |
| R8 workflow templates in `schedule/SKILL.md` | technical | Ruled by CTO agent, 2026-12-28: owner #11077 - they ship with the plugin and run outside this app |
| R9 results of the board write tools (corrects F7) | technical | Ruled by CTO agent, 2026-12-28: flag-gated, the same label as the board list tool, read after the write and outside its error handling - the saved issue comes back with its text, and an ungated label would be live |
| R10 the `flag-unresolved` error event | technical | Ruled by CTO agent, 2026-12-28: pass null and a cause name for this event only - otherwise its tags are lost (#8629); `role-read` already works |
| R11 tool error text (rewords F7) | technical | Ruled by CTO agent, 2026-12-28: out - an API, database or own message; no path was found that returns an issue or pull-request body |
| D1 when the board write tools read the flag (review; amends R9) | technical | Ruled by CTO agent, 2026-12-28: start the read just before the write and await it after - a flag-off write should not wait up to 2 s alone in an outage, and a rare failed write costs one read. R6 stays sequential, its 2 s cap accepted |
| D2 the chapter sanitiser's closing-tag pattern (review; amends F4) | technical | Ruled by CTO agent, 2026-12-28: for `chapter-content` match the tag name only and keep what follows - no length limit and no lost book text. The live `document` pattern stays, recorded as a residual in ADR-287 |
| P1 product sign-off (conditions C1 to C5) | taste | CPO agent, 2026-12-28: yes, with conditions, all in the plan - the routing step keeps its reply format, wording says "built and switched off", the comparison has requests and a consequence |
| L1 records and public wording | technical | Ruled by CLO agent, 2026-12-28: no blocker and no register change in this PR; PA-8(c) must cover the new fields before the flag is turned on; public text says only "built and switched off" |
| O1 turning on `untrusted-content-classify` in any environment | operator (production-mutating) | Not in this change. Asked on #14836; its meaning grows to five things, so that question is updated before merge |
| O2 more sessions for the `gh` and attachment notes | operator (scope) | Not in this change. Asked on #14836 |
| O3 setting `MACHINERY_DRAIN_GH_FRAMING` | operator (production-mutating) | Not in this change. Stays unset; tracked on #10195 |
