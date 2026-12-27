# Session state — feat-one-shot-iron-proxy-image-mirror-pr2

run_health_dir: .soleur/runs/feat-one-shot-iron-proxy-image-mirror-pr2-20261201T211507Z

- Pipeline: one-shot (headless), main thread (#13074). Draft PR #13316. `Ref #11637` (not Closes). Epic #9842.
- Plan: knowledge-base/project/plans/archive/20261202-001709-2026-12-01-feat-iron-proxy-image-mirror-digest-pin-plan.md
- Rulings: decision-challenges.md (T1-T10 CTO, L1-L6 CLO, O1 COO, R1-R2 reconciliations). cto_spawns used: 1 of 2.

## Operator Constraints

- Production writes (a registry push to a production registry, any gh workflow run against prod) need the operator's explicit go-ahead: name each as one plain ACTION. Do not do them.
- A-4 holds: no edit to docs/legal, the published legal mirror, web-egress-toggle.tsx copy, DPA Schedule 4 or GDPR Policy section 9.
- NOT in scope: production config referencing the image, session CA, router, mTLS hook, NO_PROXY change, SandboxNetworkAccess allow (PR-3). Broker stays dark.
- CTO owns technical forks, CLO legal; never ask the operator technical questions.
- ci-is-the-gate: operator asked to rely on CI instead of waiting for the local battery, 2026-12-01

## Operator Holds

None recorded.
