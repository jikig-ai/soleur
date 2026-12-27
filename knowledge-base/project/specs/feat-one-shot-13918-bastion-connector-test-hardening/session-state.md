# Session State

run_health_dir: .soleur/runs/feat-one-shot-13918-bastion-connector-test-hardening-20261227T112556Z

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-27-test-bastion-connector-test-hardening-plan.md
- Status: complete
- cto_spawns=1

### Errors
- The unpushed-commits merge gate blocked two read-only commands its parser could not read; rerun in a simpler form.
- deepen-plan ran two reviewers plus one CTO batch, not the full fan-out (host limits). No plan-review panel, no external research.
- No suites were run during planning; key rows were prototyped on scratch copies.
- cloudflared metric labels were read from its master source, not the pinned version.

### Decisions
- Item 3: the probe row runs the real probe on the real render; C1 becomes an exact match built from the lock.
- Item 4 and new sandbox directives (6b) are deferred to a #13918 comment: they change live bastion bytes.
- Item 7: only F8-24 is folded; F8-23 is the only killer of guard mutation G4-M2.
- Item 8: the replace guard reads get a bounded retry.
- Item 9: the caller list has four files.
- Merging redeploys the web app and runs the routine infra apply, so the merge waits for the owner's typed go.

### Components Invoked
- soleur:plan, soleur:deepen-plan, soleur:engineering:cto (one batch, seven rulings), test-design-reviewer, code-simplicity-reviewer

## Operator Constraints

- constraint: Item 3 is required before step 4 12868, do the other items in the same PR where they fit, and leave a comment on 13918 for any that do not.
- constraint: Build from origin main, the local main checkout is weeks old.
- constraint: Leave PRs 14789, 14796 and 14788 alone, and do not touch scripts jump-flip-preflight.sh or scripts encryption-posture-ledger.json.
- constraint: No production act, workflow dispatch or host replace. If an item changes what a live bastion would run, say so in the PR and do not replace the host.
- constraint: Technical forks go to the CTO agent.
- constraint: Every production act needs my typed go naming the exact command.
