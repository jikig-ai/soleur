# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14425-connect-funnel-eligibility/knowledge-base/project/plans/2026-12-22-feat-add-connect-funnel-event-and-pre-redirect-eligibility-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14425-connect-funnel-eligibility-20261222T203452Z

### Errors
None

### Decisions
- Pre-redirect eligibility boundary (CTO T1 & T5): dedicated read-only POST /api/repo/eligibility (CSRF, verifiedUserId, 5/min rate limit, cookie-scoped is_workspace_owner, 5s deadline) backed by getAllowedCustomerAccountSnapshot() and bounded early-exit paginated listAppInstallations("customer") + checkCustomerPreRedirectEligibility; runs on click/resume only, fails open (200 { eligible: true }) on uninstalled allowed Gate-A accounts or degraded checks, routes githubLogin === null to 403 github_identity_required, zero ops fallback.
- Privacy-conscious 4-stage funnel transport & Better Stack drain (CTO T2 & T2b, CLO): 4 prop-free Plausible goals (connect.funnel.apply, connect.funnel.install, connect.funnel.refusal, connect.funnel.abandonment) via POST /api/analytics/track (omitting empty props, keeping ALLOWED_PROP_KEYS = Set(["path"]), registered in CANONICAL_GOALS + provision-plausible-goals.sh) paired with PII-free pino log.warn (level 40) events (connect_funnel throttled at 15/min/IP, connect_eligibility_check).
- Copy-only pre-redirect Frame A reuse (CTO T3, CPO): CONNECT_NOT_ELIGIBLE_CODE reusing committed Frame A layout with 2 truthful pre-redirect steps and hiding GitHub Status Page while keeping INSTALLATION_NOT_BOUND_CODE unchanged.
- Client funnel dedup & ePrivacy compliance (CTO T4, CLO, SpecFlow): strictly in-memory React refs (emittedFunnelStagesRef, suppressAbandonmentRef, installCallbackAttemptedRef) + pagehide/pageshow listeners, zero sessionStorage/localStorage/cookie analytics, eligibility strictly before hardNav.latch().
- Legal & census compliance (CLO + GDPR Gate + Deepen-Plan): docs/legal/*, knowledge-base/legal/*, P-4, DOGFOOD_ACCOUNT_IDS, and cut G1 rebind untouched (0 Critical GDPR-Art-9 findings); CALL_NAMES + CUSTOMER_FILES pinned in github-app-kind-isolation.test.ts.

### Components Invoked
- soleur:plan, soleur:deepen-plan, soleur:typescript-node, soleur:nextjs-react, soleur:gdpr-gate (Phase 2.7), repo-research-analyst, learnings-researcher, cto, cpo, clo, spec-flow-analyzer, code-simplicity-reviewer, typescript-reviewer, architecture-strategist, security-sentinel, observability-coverage-reviewer, performance-oracle, data-integrity-guardian

## Operator Constraints

- constraint: Keep public PRs, issues, and committed files neutral, never write historical binding counts, private binding identifiers, or non-public repo names into public text.
- constraint: Do not widen DOGFOOD_ACCOUNT_IDS.
- constraint: Keep docs legal, knowledge-base legal, and P-4 untouched unless strictly required, and do not implement cut G1 rebind.
