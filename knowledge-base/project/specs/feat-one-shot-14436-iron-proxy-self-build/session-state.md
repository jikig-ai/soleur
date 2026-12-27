# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-27-feat-iron-proxy-self-build-and-repin-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)
- run_health_dir: .soleur/runs/feat-one-shot-14436-iron-proxy-self-build-20261227T082033Z

run_health_dir: .soleur/runs/feat-one-shot-14436-iron-proxy-self-build-20261227T082033Z

### Errors
- None blocking. The first two prototype builds gave different digests because of file times; the recipe fixes them.
- Not run: the functional-overlap search and the separate advisor consult. Deepen-plan ran two targeted reviews.

### Decisions
- Build unmodified upstream commit aa1d2c01 with Go 1.27.5 on distroless; tag v0.65.0-soleur.1.
- PR 1 adds the build and publish path; PR 2 moves the pin after the owner-approved run; PR 3 routes the alert.
- cto_spawns=1 after planning (flag-off threshold ruled).

### Components Invoked
- soleur:plan, soleur:plan-review, soleur:deepen-plan

## Operator Constraints

- constraint: Read the latest comment on 14436 first.
- constraint: Ask me before the mirror run.
- constraint: The broker flag stays off.
- constraint: Use Ref, not Closes, for 14436, 11637 and 13946.
- constraint: Build our own version first and then propose it to the iron-proxy project instead of a public request.
