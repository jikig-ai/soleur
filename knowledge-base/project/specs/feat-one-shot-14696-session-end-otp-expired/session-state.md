# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-25-fix-session-end-otp-expired-unsaved-git-data-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14696-session-end-otp-expired-20261225T210817Z

run_health_dir: .soleur/runs/feat-one-shot-14696-session-end-otp-expired-20261225T210817Z

### Errors
- One dev measurement hit the Supabase per-IP verify limit and measured nothing; re-run after a wait gave a clean result.
- Three CTO rulings (marker timing, erasure tombstone, ADR scope) were replaced after reviewers found new code evidence.
- Narrowed steps: deepen-plan ran five focused reviewers, not the whole catalogue; the community functional-overlap search was not run.

### Decisions
- Requests on one server share a single remint when the cached token is stale or denied.
- mintFounderJwt retries once with a fresh link on otp_expired, after 250 to 750 ms.
- The session-end save retries a failed mint after about 1 s and 4 s and pages only on final failure.
- Guards: shutdown fails waiting saves at once, a save stops if its workspace is erased while it runs, the mint checks the token's sub, and a late lease release no longer ends a newer chat's lease.
- Tests use a deterministic one-token fake; no cross-server lock.

### Components Invoked
- soleur:plan, soleur:gdpr-gate, soleur:plan-review, soleur:deepen-plan; CTO, CPO and CLO agents; nine research and review agents.

cto_spawns=0 (main context; the planning subagent's CTO rulings are in decision-challenges.md)

## Operator Constraints

- constraint: Way back 14398 is open and green, merge only on my typed go.
- constraint: Hold 14414.
- constraint: 9051 is still wanted, so its leftover test-database rows stay.
- constraint: One epic step per session, this session is 14696 only.
