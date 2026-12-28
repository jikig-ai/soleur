# Decisions: feat-one-shot-10194-untrusted-remaining-surfaces

Headless planning on 2026-12-28 for #10194 (epic #9601). Technical forks were ruled by the CTO agent (F1 to F14).

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| F1 PDF tables of contents and chapter text: live label, flag-gated label, or out | technical | Ruled by CTO agent, 2026-12-28: flag-gated, prompts byte-identical when off - the only option that routes the surface and stays dark; the label goes ahead of the chapter heading and of the table of contents |
| F2 same flag or a new one | technical | Ruled by CTO agent, 2026-12-28: same flag, read only when the document has chapters - a second flag adds a combination nobody will measure |
| F3 how the value reaches the Concierge runner | technical | Ruled by CTO agent, 2026-12-28: `labelAsData` on `DocumentExtractMeta`, set on a new object in the dispatcher and copied at both context sites - that object already reaches the prompt builder and the retry |
| F4 the leader's separate sanitiser | technical | Ruled by CTO agent, 2026-12-28: use the shared sanitiser in the flag-on branch only - an unconditional swap would change live prompt text |
| F5 `gh` note on failed Bash commands | technical | Ruled by CTO agent, 2026-12-28: accept for all read-style commands, as a second entry under the same condition, never reading or logging the error text - narrowing would need the error text |
| F6 failures of `Read` and `WebFetch` | technical | Ruled by CTO agent, 2026-12-28: out, recorded as not covered - the note text and the scorer both need a result; evidence of file or page text in an error reopens it |
| F7 MCP error text and write results | technical | Ruled by CTO agent, 2026-12-28: out, with shape tests - framing here would be live |
| F8 leader `tool_result` | technical | Ruled by CTO agent, 2026-12-28: out, with a shape test - live, billed to the founder, and it returns ids, URLs, SHAs, a ref and label names; reopen if a read tool is added |
| F9 weekly machinery drain | technical | Ruled by CTO agent, 2026-12-28: label behind a repository variable that is unset, with a parity test - it reads issue text and can write, and an unconditional label would be live |
| F10 stage A and code-review workflows | technical | Ruled by CTO agent, 2026-12-28: out - stage A edits this repository's own code with no write token and its template ships to customers; the review workflow is disabled |
| F11 compound-promote scheduled prompt | technical | Ruled by CTO agent, 2026-12-28: out here, owner #10977 - fencing now would change that issue's baseline, and the input is merge-reviewed text |
| F12 telemetry for the document label | technical | Ruled by CTO agent, 2026-12-28: no new line - the only step that can fail already reports itself; make that message generic |
| F13 addendum or new ADR, and threshold | technical | Ruled by CTO agent, 2026-12-28: dated ADR-287 addendum, status `adopting`; single-user incident with CPO sign-off |
| F14 close #10194 or only reference it | technical | Ruled by CTO agent, 2026-12-28: `Ref` only - #10195 keeps #10194 open until a dev session shows a `subagent=true` classify line, which needs the flag on |
| O1 turning on `untrusted-content-classify` in any environment | operator (production-mutating) | Not in this change. Asked on #14836; its meaning grows to four things, so that question is updated before merge |
| O2 more sessions for the `gh` and attachment notes | operator (scope) | Not in this change. Asked on #14836 |
| O3 setting `MACHINERY_DRAIN_GH_FRAMING` | operator (production-mutating) | Not in this change. Stays unset; tracked on #10195 |
