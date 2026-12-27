# Tasks: per-host deploy hostnames (#12868)

Plan: `knowledge-base/project/plans/2026-12-27-infra-per-host-deploy-hostnames-plan.md`
Lane: cross-domain · Threshold: single-user incident · Epic: #9421

Every merge and dispatch waits for the owner's typed go on the exact command.

## PR 0 — records

- [x] 0.1 Correct ADR-327 and ADR-100, and add the Inngest paths to the census
- [x] 0.2 Add the plan and this file
- [x] 0.3 Record the CPO sign-off in the plan (C1 to C6)
- [ ] 0.4 Update #12868, #12869, #12871 and #9421

## Gate before PR 1

- [ ] G1 #13918 item 3 is merged
- [ ] G2 Step 3 re-checks in the plan all pass

## PR 1 — bastion origins and one host list

- [ ] 1.1 Failing tests for Guards 1 and 2
- [ ] 1.2 `web-hosts.lock` and the `deploy` flag
- [ ] 1.3 Workflows read the roster file
- [ ] 1.4 Bastion origins for every deploying host
- [ ] 1.5 Probe start rule, and one or two certificates
- [ ] 1.6 After the merge: replace rehearsal, then the real replace, then the after-read

## Gate before PR 2

- [ ] G3 #12867 is closed
- [ ] G4 The live bastion was built from PR 1's origin list

## PR 2 — hostnames

- [ ] 2.1 Failing tests for Guards 3 and 4
- [ ] 2.2 Access apps and policies, DNS, ingress, `-target` lines
- [ ] 2.3 Access create rule and failover gate update
- [ ] 2.4 Live verification rows, C4 edge, encryption ledger
- [ ] 2.5 After the merge: `host_id` and 403 checks on each hostname

## PR 3 — releases per host

- [ ] 3.1 Failing tests for Guard 5
- [ ] 3.2 Per-host release jobs
- [ ] 3.3 `track.sh` and `key-rotate.sh` (#14362, #14363, #14364)
- [ ] 3.4 After the merge: one release verified on both hosts
