# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-03-fix-pull-request-target-actions-policy-plan.md
- Status: complete
- cto_spawns=1 (pre-plan ruling from the parent session; the planning subagent's own CTO consults are recorded in decision-challenges.md)

### Errors
- iac-plan-write-guard flagged "out-of-band" wording; reworded, no opt-out.
- plan-sharp-edges.md (275 KB) read by heading index plus the relevant entries only.
- R8 misfiled as technical, then reclassified as taste.
- markdownlint MD022/MD032 fixed; an ERR-trap gap (set -u) replaced by an EXIT trap plus a completion flag.

### Decisions
- The static guard (scripts/lint-actions-event-policy.py) is the sole control, because any event policy lifts GitHub's default block repo-wide (measured 2026-12-03: dev-ledger-reconcile started while only the CLA policy existed).
- The canonical JSON matches live policies 20687 and 20709 exactly; --apply uses PUT with the full body.
- Policy drift files its own issue, Sentry reports error on any probe non-success, and the token is passed via a mode-0600 file.
- Cut: --dry-run, the C4 edit, and most of the ADR addendum. Kept: CODEOWNERS rows (R10) and a separate issue title (R11).

### Components Invoked
soleur:plan, soleur:plan-review, soleur:deepen-plan; CTO, terraform-architect, spec-flow-analyzer, repo-research, learnings, functional-discovery, framework-docs, security-sentinel, observability, test-design, DHH/Kieran/simplicity reviewers.

## Live state (operator-authorized 2026-12-03)
- Policy 20687 allow-pull_request_target-cla and policy 20709 allow-pull_request_target-dev-ledger-reconcile were created around 10:00Z; CLA checks verified green.

### Work phase (2026-12-03)

- Implemented via 3 parallel subagents; commits e0153448c1 (docs), 2c9eb06c16 (CI wiring), 2ba4eaf5be (scripts + tests).
- Verified by lead: lint OK (3 declare pull_request_target, 2 policies), no-arg exit 64, live read-only `--check` verdict=clean, CODEOWNERS count 4, orphan lint rc 0.
- Local affected gate: REFUSED rc=4 (apps/web-platform node_modules absent; `npm ci` OOM-killed, rc 137). Operator directed: rely on CI instead of local tests. Local runs stopped.
- Deviation: the policy-drift issue body points to the README for rollback instead of printing `gh api -X DELETE` (ADR-282 rule enforced by token-drift-workflow-causes.test.sh).
