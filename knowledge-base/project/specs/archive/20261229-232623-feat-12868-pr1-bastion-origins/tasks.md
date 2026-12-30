# Tasks — #12868 step 4 PR 1 (bastion origins and start rule)

Plan: `knowledge-base/project/plans/archive/20261227-125544-2026-12-27-infra-per-host-deploy-hostnames-plan.md`.
The step's full list is `knowledge-base/project/specs/archive/20261227-125544-feat-12868-per-host-deploy-hostnames/tasks.md`.

## 1. Re-checks before the build

- [x] 1.1 The plan's "Re-check before PR 1 starts" items (G1, G2)

## 2. Bastion

- [x] 2.1 Failing tests for Guard 2
- [x] 2.2 Origins for every web host, and `DEPLOY_ORIGIN`
- [x] 2.3 Start rule, `tunnel_origin_probe` and `tunnel_connector_degraded`
- [x] 2.4 Sentry rule "bastion tunnel connector: start warning" with its contract test
- [x] 2.5 Runbook and ADR-327

## 3. Replace route

- [x] 3.1 Connector check after READY: library function, workflow step, summary, budget row

## 4. Carried items (#13918)

- [x] 4.1 V-1 to V-3: runbook and message texts
- [x] 4.2 V-4: the 90-day question
- [x] 4.3 V-5 to V-7: messages, rows and the runbook check

## 5. Before ready

- [x] 5.1 Touched suites and the full rehearsal pass (CI job `bastion-boot-rehearsal`)
- [ ] 5.3 The ratchet lane passes on the final head (its verdict is in the PR body, because a commit would void it)
- [x] 5.2 Review findings resolved (what the last seat found after the cap is #14960)

## 6. After the merge (each needs the owner's typed go)

- [ ] 6.1 Replace rehearsal (`plan_only=true`)
- [ ] 6.2 No release or redeploy running, then the real replace
- [ ] 6.3 After-read: the census reads two connectors and `tunnel_origin_probe` names every web host's `:9443` as verified
