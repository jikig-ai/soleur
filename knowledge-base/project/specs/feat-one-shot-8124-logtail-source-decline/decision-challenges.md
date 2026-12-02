# Decision Challenges — feat-one-shot-8124-logtail-source-decline

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| #8124 adopt logtail_source vs decline | technical | Ruled by CTO agent, 2026-12-02: decline; amend ADR-198 - provider token non-Sensitive at v11.5.0, plan text public, regex scrubs fail open, destroy risk; out-of-band mint pattern established |
| ADR-218 pointer clause format: plain clause vs the ADR's own inline `[Status YYYY-MM-DD (PR N): ...]` annotation | taste | Planner default, 2026-12-02 (after plan review): `[Status 2026-12-02 (PR 13338): <brief's clause verbatim>]` - matches ADR-218's existing PR 13218 annotations; CTO, Kieran and simplicity reviews concurred |
| Retire the stale `(v0.20.17)` / `telemetry_logging_source` wording in the inngest.tf IaC-gap comment while correcting it | taste | Planner default, 2026-12-02: yes - the resource name was never real and the version is superseded by the 0.21.14 re-verification in ADR-198's 2026-09-03 addendum; the comment is the edit target already |
| ADR-198 addendum: keep a paragraph on what #13157 still needs (code-simplicity review: cut it; CTO review: keep it, reworded) | technical | Ruled by CTO agent, 2026-12-02 (plan-review devex lens): keep, as "What #13157 still needs" - the ruling itself named the unblock path, and leaving it out lets a reader infer a hand-run mint |
| Where the decline rationale lives: ADR plus three restatements, vs ADR only with pointers from the .tf comment, variable description and deferral issue | taste | Planner default, 2026-12-02 (DHH and code-simplicity reviews concurred): ADR only; the other sites point to the addendum |
| Keep the c4-count-parity run and the AC6 diff-shape check (DHH/simplicity: cut) | technical | Ruled by CTO agent, 2026-12-02: keep both - plan skill Phase 2.10 makes a green c4-count-parity run mandatory behind "no C4 impact" and it costs seconds; AC6 is the only pre-merge proof of plan neutrality (validate accepts any valid HCL, the apply read is post-merge); would flip on a credentialed PR plan showing No changes |
