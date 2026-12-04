# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-04-docs-legal-scheduler-link-tls-wording-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)
- run_health_dir: unset
- cto_spawns=1

### Errors
- clo-check.py first run timed out (note-stripping slow on the 930 KB Art 30 register); rewritten, now 0.4s.
- First drafts fixed-string-replaced Last Updated/hero dates (would break once #13387 merges); now insert after the marker, regex hero dates, re-apply from origin/main.
- Plan review P1 (Kieran): PA-13 marker claimed a v1.53.0 hop-1 measurement the ledger does not record; CLO re-ruled R1 option (c).
- Deepen Phase 4.7: Observability section was a "Skipped" stub; replaced with the full 5-field section.

### Decisions
- Narrow (not drop) Privacy Policy s11 / DPD 8.1(c) / DPA template wording; append-only Superseded markers in the Art 30 register (CLO 2026-12-04).
- disclosed_as stays not-publicly-claimed on both scheduler rows; the leg-2 does_not_defend sentence is replaced.
- One command (`clo-check.py --date <merge-day> --apply`) applies all spans after rebasing onto origin/main.
- Closes #12742 is gated on a handover comment on #13203 plus a separate dispatch-order preflight issue (CLO Q9, CTO T4).
- #13387 overlap: separate same-day Last Updated entries (R5).

### Components Invoked
soleur:plan, soleur:plan-review, soleur:deepen-plan; agents: legal:clo, engineering:cto, repo-research-analyst, learnings-researcher, functional-discovery, dhh/kieran/simplicity reviewers.

## Operator Constraints

- constraint: Never dispatch inngest-host-replace, inngest-host, cutover-inngest, any op, or any production-mutating workflow without a fresh typed owner go that names the exact command.
- constraint: Do not touch .mcp.json in the bare root.
- ci-is-the-gate: shall we rely on CI instead as the machine is contended
