---
feature: feat-one-shot-13113-bastion-heartbeat
issue: 13113
lane: cross-domain
plan: knowledge-base/project/plans/2026-11-29-feat-bastion-better-stack-heartbeat-plan.md
---

# Tasks: bastion Better Stack heartbeat (#13113)

Derived from the plan; the plan is the source of truth. `Ref #13113`, never a closing keyword. PR #13154 stays draft while the Merge Hold reads held.

## 0. Setup

- [ ] 0.1 File the bastion kernel-marker issue (`Mandated-By:` line, milestone, `domain/engineering`), then `--add-blocked-by 8124`
- [ ] 0.2 Comment on #8124 (third-source trigger) and list the marker on #12867
- [ ] 0.3 Merge main; re-check PR #13155 anchors near the apply job

## 1. Parity resolver (Guard 1, RED first)

- [ ] 1.1 Fixtures for every Guard 1 row
- [ ] 1.2 `hasReplaceRoute`; move existing "row 4" onto it
- [ ] 1.3 Existing dedicated-host rows green

## 2. Beat script (RED first)

- [ ] 2.1 HEARTBEAT section in `bastion.test.sh` (fake curl, real-curl rows, stamp classes, boundaries, Guard 5 mutations, strict argv model)
- [ ] 2.2 `bastion-heartbeat.sh`
- [ ] 2.3 Egress stamp at `/run/bastion-egress.ok` and its rows; ALLOW row appended last

## 3. Render and delivery shape

- [ ] 3.1 `uptime-alerts.tf` resource, `bastion.tf` map keys, bare `-target` line
- [ ] 3.2 `bastion-cloud-init.yml`: b64 files, sandboxed units, `heartbeat_timer` stage, non-fatal first beat
- [ ] 3.3 Manifest row
- [ ] 3.4 `bastion-lint.py` `BASTION_FILES`; `MIN_CASES`; BUDGET re-measured
- [ ] 3.5 Rehearsal harness: `nameConstraints`, own heartbeat stub at `$PFX.22` and leaf, `--add-host` for every row, second-beat wait, 404 row in wave 3, all count literals

## 4. Parity and gates (Guards 2, 3)

- [ ] 4.1 Provider-produced heartbeat entries; both gate suites
- [ ] 4.2 `terraform-target-parity.test.ts` rows, `TEST_FLOOR`; scratch mutations before dropping rows 2, 6, 7

## 5. Exposure reader (Guard 4)

- [ ] 5.1 ROLE_TABLE row, role-row exemption removed, `km_census` re-worded, pinned literals
- [ ] 5.2 Cadence probe `IGNORED_ROLES` and tie test

## 6. Docs and records

- [ ] 6.1 ADR-327 and ADR-103 addenda, C4 model and regenerate
- [ ] 6.2 Runbook, encryption ledger, `component-map.md`
- [ ] 6.3 Stale text (both bastion workflows, replace-gate header, boot-verify, observability test)
- [ ] 6.4 `BASELINE_DECLARED_PROBES` 102 to 103

## 7. Verify

- [ ] 7.1 AC1-AC13
- [ ] 7.2 Leave unqueued and draft until Merge Hold H1 and H2 print

## After merge (owner-gated, not this PR)

- [ ] D1 to D5 in the plan
