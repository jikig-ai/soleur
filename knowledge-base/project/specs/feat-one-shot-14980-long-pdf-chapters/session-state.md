# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-30-fix-concierge-long-pdf-chapters-reach-founders-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14980-long-pdf-chapters-20261230T170127Z
- cto_spawns=2 (the second one ruled T22; further questions go to it as follow-ups)

run_health_dir: .soleur/runs/feat-one-shot-14980-long-pdf-chapters-20261230T170127Z

### Errors

- A first rule for stray table-of-contents entries lost the chapters of one real book. It was replaced and run again on eleven books with a throwaway copy; AC 6 repeats it with the real code.
- The deepen pass was reduced to two targeted reviews. The server image, a live server session and a database were not run.
- Planning spent about $0.55 of the $10 for measurement.

### Decisions

- Chapters are used whenever the text does not fit in 50,000 characters, for files up to 40 MB.
- One part has at most 40 pages of its own and 300,000 characters; at most 150 entries.
- A first message always reaches the agent, with a note when no part was picked or read.
- The chapter pick runs on the founder's key, as the first commit of this PR. Operator, 2026-12-30: "Founder's key, in this PR".
- The measurement is done last, on reviewed code, with a bar of seven points.

### Components Invoked

soleur:plan, soleur:deepen-plan, soleur:engineering:cto, soleur:legal:clo, soleur:product:cpo, soleur:product:spec-flow-analyzer, code-simplicity-reviewer, typescript-reviewer, security-sentinel, test-design-reviewer

## Operator Constraints

- constraint: Scope is issue 14980 only, as its own PR through the normal pipeline. Measure answers and cost per turn on real PDFs, before and after.
- constraint: No prod apply, workflow dispatch, flag flip or credential change without the operator's typed go. Never read secrets, never open doppler.json.
- constraint: Stop before merging anything that carries a migration or new secret, or changes live approval behaviour.
- constraint: Technical questions go to the CTO agent, legal ones to the CLO agent.
- constraint: After merge, post a short dated comment on issue 9601. No public security claim, and never describe in public text how a check could be got around.
- constraint: Do not start issues 9543 or 10196. Issue 14596 stays open.
- ci-is-the-gate: CI is the test gate, keep local runs small.
