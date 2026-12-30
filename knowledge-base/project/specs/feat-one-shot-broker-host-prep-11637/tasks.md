---
feature: feat-one-shot-broker-host-prep-11637
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-30-feat-broker-host-prep-core-pattern-memory-plan.md
issue: 11637
pr: 14987
---

# Tasks: broker host preparation (core dumps and memory line)

One commit per phase. The plan holds the detail. The broker stays off: no flag, Flagsmith or Doppler change. **Do not merge and do not arm auto-merge:** the merge applies to both live web hosts and needs the owner's typed go.

## 1. The script (tests first)

- [x] 1.1 Add the script's cases to `ci-deploy-broker-probes.test.sh`: the list in AC1 and Guard 1, behind a helper that refuses to run without every override. See them fail
- [x] 1.2 Write `apps/web-platform/infra/core-pattern-harden.sh` in the ruled order
- [x] 1.3 Raise `MIN_CASES`

## 2. Delivery

- [x] 2.1 `terraform_data.core_pattern_harden` and `core_pattern_harden_web2` in `server.tf`, plus the web-2 delivery census comment
- [x] 2.2 Both addresses in the SSH stage's target list
- [x] 2.3 Bake: `host_script_files`, Dockerfile, `.dockerignore`, install loop, count test 76 to 77
- [x] 2.4 Bootstrap call inside `if !`, with an emit on both arms, and the executed check in `fresh-boot-parity.test.sh` (raise `EXPECTED_ASSERTIONS`)
- [x] 2.5 Parity floors, `W2_ALLOWED`, and the literal in the mutation suite
- [x] 2.6 `web1-hostkey-gate.sh` 28/10 to 29/11, with its tests, the workflow label, the evidence runbook and the comment in `scripts/test-all.sh`

## 3. Deploy log (tests first)

- [x] 3.1 `@` and `@@` cases, then the core-dump probe change
- [x] 3.2 Memory probe cases: the four tables in AC5, and the containment test in Guard 2 row 7
- [x] 3.3 `container_memory_probe` and its `( ... ) || true` call after the canary removal
- [x] 3.4 Extend `check_call_sites` and its mutations to the new probe

## 4. Leftovers

- [x] 4.1 Read both environments again and append the reads to `session-state.md`. Stop here if `fr-s2-probe` is not 404
- [x] 4.2 Delete the two target lines and the two census entries
- [x] 4.3 `stripHclComments`: a newline ends a string. Two test files import it and drop their copies
- [x] 4.4 TS-E1 row, seen red without the anchor

## 5. Records

- [ ] 5.1 ADR-325 amendment and two markers
- [ ] 5.2 C4 edge points at `FLOOR_RESOURCES`; regenerate the model
- [ ] 5.3 Tick AC8, AC17 and AC18 in the archived plan with dated notes. Leave AC19
- [ ] 5.4 `BASELINE_DECLARED_PROBES` plus one, read again after the last sync with `main`

## 6. Close out

- [ ] 6.1 Targeted suites from the plan's "Test Scenarios"; CI's required `test` check on the pushed head for the rest
- [ ] 6.2 Review and fixes
- [ ] 6.3 Pull request body: both environment reads, `Ref #11637`, `Ref #13946`, `Closes #14393`, the held act
- [ ] 6.4 Stop. Ask the owner with the text and commands in "Operator Holds"

## 7. After the owner's go

- [ ] 7.1 Run the plan's "Post-merge (agent-run)" steps
