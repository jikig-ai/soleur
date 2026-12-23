# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14374-14377-14373-repo-connect-hardening/knowledge-base/project/plans/2026-12-23-fix-repo-connect-hardening-followups-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14374-14377-14373-repo-connect-hardening-20261223T135655Z

### Errors
None

### Decisions
- T1 (#14373): Keep HTTP 502 with Retry-After 30 on POST /api/repo/install for verifyInstallationOwnership upstream faults (Ruled by CTO agent, CPO Condition 4).
- T2 (#14373): Add cross-route per-user refusal SlidingWindowCounter (10 refusals / 15 min keyed on userId) alongside existing 5 req/min burst limiter, with non-consuming isLimited/record/retryAfterSeconds and hashed userId logging (Ruled by CTO agent, CLO L1-L2).
- T3 (#14374): Extract BINDING_AUTHORITY_DEADLINE_MS, resolveMembershipInstallationIdsDetailed, and checkBindingAuthority into server/reachable-installations.ts across all four call sites, share one deadline per request, and drop setup/route.ts redundant 400 pre-check (Ruled by CTO agent).
- T4 (#14377): Route detect-installation and repos through resolveGithubLoginForUser (500 on degraded identity read), return 503 Retry-After 30 with neutral copy on detect verification 502 faults, and route >=500/429/network errors in connect-repo/page.tsx and use-reconnect.ts to retryable recovery instead of github_redirect (Ruled by CTO agent, CPO Conditions 1-3, 5).

### Components Invoked
- soleur:plan
- soleur:deepen-plan
- soleur:gdpr-gate
- soleur:engineering:cto
- soleur:product:cpo
- soleur:legal:clo

## Operator Constraints

- constraint: Keep public PRs, issues, and committed files strictly neutral, never write historical binding counts, private binding identifiers, or non-public repo names into public text.
- constraint: Do not widen DOGFOOD_ACCOUNT_IDS, keep docs/legal, knowledge-base/legal, and P-4 untouched, zero cross-App credential fallback.
- constraint: Re-check live GitHub issue and PR status via gh before asserting state or starting work.
