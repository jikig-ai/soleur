# Tasks: per-host deploy hostnames (#12868)

Plan: `knowledge-base/project/plans/archive/20261227-125544-2026-12-27-infra-per-host-deploy-hostnames-plan.md`
Lane: cross-domain · Threshold: single-user incident · Epic: #9421

Every merge and dispatch waits for the owner's typed go on the exact command.

## PR 0 — records

- [x] 0.1 Correct ADR-327 and ADR-100, and add the Inngest paths to the census
- [x] 0.2 Add the plan and this file
- [x] 0.3 Record the CPO sign-off in the plan (C1 to C6)
- [x] 0.4 Update #12868, #12869, #12871 and #9421

## Gate before PR 1

- [x] G1 #13918 item 3 is merged
- [x] G2 Step 3 re-checks in the plan all pass

## PR 1 — bastion origins and start rule

- [x] 1.1 Failing tests for Guard 2
- [x] 1.2 Bastion origins for every roster host, and `DEPLOY_ORIGIN`
- [x] 1.3 Probe start rule
- [x] 1.4 `tunnel_origin_probe` and `tunnel_connector_degraded` events, the Sentry rule (live on merge) and the runbook
- [x] 1.5 Stricter replace route
- [ ] 1.6a After the merge: replace rehearsal (no record of one was found)
- [x] 1.6b Check that no release or redeploy is running; then the real replace (done 2026-12-30, run 52758581395), then the after-read

## Gate before PR 2

- [ ] G3 #12867 is closed
- [x] G4 The live bastion was built from PR 1's origin list

## PR 2 — hostnames

- [x] 2.1 Failing tests for Guards 3 and 4
- [x] 2.2 Access apps and policies, DNS, ingress, `-target` lines
- [x] 2.3 Access create rule, static binding rows for every per-host pair, and failover gate update
- [x] 2.4 Live verification rows, C4 edge, encryption ledger
  - Access apps on the account, read 2026-12-30 before this PR: 4 of a limit of 500, so two more fit
- [ ] 2.5 After the merge: `host_id` on each hostname, and a refusal that carries Access's own header (a bare 403 is a failure)

## PR 3 — releases per host

Before PR 3 merges (review of PR 2, 2026-12-30):

- [ ] 3.0a A scheduled read of each deploy hostname, one without the service token and one signed. After an apply nothing else asks these hostnames anything, so a failure between applies would first show in a release (OBS-5)
- [ ] 3.0b The ADR-346 rollback branch is cut again for the per-host hostnames (#15029, CTO ruling R5)

- [ ] 3.1 Failing tests for Guards 1 and 5
- [ ] 3.2 `running_version` in `deploy-status`, `web-hosts.lock` with weights, and the shared dispatch helper
- [ ] 3.3 Per-host release jobs and the outcome email
- [ ] 3.4 `track.sh`, `key-rotate.sh` and the two Inngest senders (#14362, #14363, #14364)
- [ ] 3.5 `mode=serve` refuses a version mismatch (C6). No `mode=serve` runs before this merges
- [ ] 3.6 Empty `access_birth_addrs`
- [ ] 3.7 After the merge: one release verified on both hosts
