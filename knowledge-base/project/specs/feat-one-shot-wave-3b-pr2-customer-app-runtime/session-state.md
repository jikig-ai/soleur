# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-wave-3b-pr2-customer-app-runtime/knowledge-base/project/plans/2026-12-17-feat-wave-3b-pr2-customer-app-runtime-split-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-wave-3b-pr2-customer-app-runtime-20261217T134748Z

### Errors
- D1: live bind-route identity gap (email-only callers) — CTO ruled separate hotfix PR off main merged first + draft private advisory.
- Wireframe .pen committed under specs/.../design/; work Phase 0 moves it to knowledge-base/product/design/.
- Suspended-installation lookup semantics undocumented; both readings fail closed.
- Context7 quota error; docs fetched directly.

### Decisions
- D2 session gate at agent-runner entry, cc-dispatcher before warm/cold branch, agent-on-spawn-requested before messages.create.
- Mint gate before tokenCache read; binding lookup on customer JWT; 403/other -> unknown (refused, never cached).
- D4 webhook hardening (shared verifyWebhookSignature, byte-counted cap, equal-secret 500, Sentry fingerprint).
- D3 offboarding: within 10 min per process or at redeploy.
- Census/sentinel fixes; CSRF exempt list; six-slice commit order.

### Components Invoked
- soleur:plan, soleur:deepen-plan, security-sentinel, learnings-researcher, framework-docs-researcher, soleur:engineering:cto (D1-D4)
run_health_dir: .soleur/runs/feat-one-shot-wave-3b-pr2-customer-app-runtime-20261217T134748Z
cto_spawns=1

## Operator Constraints

- constraint: Keep public text neutral; historical binding counts and identifiers stay private.
- constraint: Do not widen DOGFOOD_ACCOUNT_IDS.
- constraint: Operator holds F1b and G2a block PR-ready.

## Work Phase 0 — resumed 2026-12-18

- Rebased onto current `origin/main`; both required hotfix commits are ancestors of HEAD (AC18i precondition).
- Historical installation classification: `account.type = User`, non-dogfood. Disposition is Disconnect per S9; `DOGFOOD_ACCOUNT_IDS` was not widened.
- Customer App event set and bot id match the plan. Live installation and settings preconditions remain open; F1b and G2a are unchanged.
- Dogfood read found no held files or shared-repository conflict. Customer repository coverage remains unconfirmed because the installation precondition is open.
- Design subtask hit the session model-usage limit after writing the `.pen`; its valid edits were retained, checked inline, and the PNG exports and implementation brief were completed inline.

## Work Phase 2 — appKind split, 2026-12-19

- Required `kind` is threaded through the shared credential readers and callers; token cache and slug cache are partitioned, and the slug build arg is removed.
- TypeScript and both lint projects pass. All 53 GitHub App mock suites pass (1,674 tests), including the derived ops/customer source censuses.
- The first affected-gate attempt expired at its wall-clock budget and explicitly produced no evidence. Failed suites were re-run in isolation; terminated suites were re-run separately. The focused G1-HD12 mutation row passes all 494 checks after its anchor was updated for the new kind argument.
- One `git-auth` fixture failure is confirmed pre-existing: `/tmp/x` is a regular file predating this session, and both that test and `host-git.ts` are byte-identical to `origin/main`. It is not counted as a regression from this diff.
