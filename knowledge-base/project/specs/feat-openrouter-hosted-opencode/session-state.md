---
date: 2026-12-18
branch: feat-openrouter-hosted-opencode
issue: 14404
pr: 14403
phase: plan premise validation and research
---

# Session State — OpenRouter hosted OpenCode

## Current Checkpoint

Plan skeleton written and committed at `knowledge-base/project/plans/2026-12-18-feat-openrouter-onboarding-for-hosted-opencode-plan.md`. Premise validation, Property List, Cut List, stack/C4/NFR checks, and community results are in `.soleur/research-insights.md`. Repo, learnings, framework-docs, and best-practices research are in progress; consolidation has not started.

## Components Invoked

`soleur:go`, `soleur:brainstorm`, `soleur:brainstorm-techniques`, `soleur:spec-templates`, `soleur:compound`, `soleur:compound-capture`, `soleur:plan`; CTO, CPO, CLO, COO, and `soleur:product:design:ux-design-lead` assessments.

## Decisions

- Operator selected phased scope: shared OpenCode production enablement + customer BYOK first, then Soleur-paid Model 1.
- Operator approved `mistralai/mistral-5-flash` as the Phase 1 candidate, subject to compatibility, legal, and cost verification. Current catalog presence does not prove v2.5.1 support because the model is absent from its bundled snapshot.
- Operator approved the 11 Solar Forge / dark-gold cost-time-risk-card wireframes.
- Operator skipped definition edits, constitution promotion, and both deviation proposals.
- Consolidation proposals for `components/web-platform.md` and project `README.md` were accepted.
- Learning/spec archival is deferred until after `soleur:ship` Phase 6; do not archive before or during planning.

## Errors

Errors 1–18 from brainstorm/compound are preserved with recovery and prevention in `knowledge-base/project/learnings/workflow-issues/2026-12-18-estimate-scope-double-count-hosted-opencode.md`.

19. **Collision precheck exited 10 for #14404, #13980, and #9773.** Recovery: read every hit; all were the current PR #14403 with `foreign=none`, so this is an expected self-link rather than a duplicate. Prevention: report collision hits explicitly and distinguish the current PR from foreign changes before continuing. Triage: one-off expected self-collision signal.

20. **Additional no-op `true` commands were emitted while waiting for plan research.** Recovery: stopped the no-op calls and switched to meaningful checkpoint reads and research-note updates. Prevention: use background completion notifications or useful work only; never issue no-op shell commands while waiting. Triage: recurring wait-discipline misstep, covered by the same completion rule as error 14.

21. **Refreshed collision precheck found three foreign `test-all.sh` processes in `feat-one-shot-14247-sentry-dataset-errors` (PIDs 4084210, 4084212, 4104984).** Recovery: reported the sibling work rather than killing or modifying it; no duplicate OpenRouter PR exists. Prevention: re-run collision checks before heavy verification and use affected suites plus CI’s required `test` check instead of a competing full battery. Triage: one-off concurrent-host condition.

## Open Questions

- Does pinned OpenCode v2.5.1 resolve the approved `mistralai/mistral-5-flash` candidate after refresh or explicit configuration, or is a binary bump and requalification required? The candidate is absent from the bundled snapshot and its dated slug returned 404.
- Env-shape delivery versus proxy.
- Full #9773 versus CTO-recorded measured equivalent.
- BYOK cap policy and production dispatch/observability wiring.
- BYOK exception approval, external-counsel budget, and Phase 2 timing.
