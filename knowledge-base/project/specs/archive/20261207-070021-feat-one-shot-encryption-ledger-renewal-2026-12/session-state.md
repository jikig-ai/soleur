# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-06-chore-encryption-ledger-renewal-before-2026-12-31-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)
- cto_spawns=0 (main context; planning subagent ran its own CTO/CLO consults)

### Errors
- Whole-repo `git grep` timed out twice; switched to path-scoped `rg`.
- Runs 40954446982 and 38140050880 return HTTP 404; cited via #11194 comment 6508446609 / marked as such.
- Ruling gate failed twice on row format (owner-label-unscoped, bad-ruling-shape); fixed; passes with 26 rows.
- Plan review removed a false claim that sibling LUKS rows record the baked-token residual.

### Decisions
- Both 2026-12-31 exceptions renew to 2027-03-06 (ADR-140 90-day cap); owner brief's 2027-03-31 recorded as outer bound for the rehearsal row.
- Baked-token-reaches-key residual moves to hcloud_volume.git_data_luks does_not_defend, no expiry, owner acceptance 2026-12-06 (operator legal-risk); disclosed_as cites privacy-policy "Encrypted workspace storage".
- Two new lint guards (disclosure citation resolves in canonical + published doc; no exception > 90 days out), test-first.
- Ledger commit lands first; ships alone if the PR has not merged by 2026-12-17.
- No public legal doc change; dated amendment marker in Article 30 register PA-36.

### Components Invoked
- soleur:plan, soleur:plan-review, soleur:deepen-plan, soleur:engineering:cto, soleur:legal:clo, soleur:engineering:review:test-design-reviewer

## Operator Constraints
- No prod apply, workflow dispatch or credential change without the owner's typed go.
- Never read secrets; never open doppler.json.
