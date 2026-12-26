---
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-26-fix-infra-config-verify-status-race-plan.md
---

# Tasks: PR #14729

Spec lacks valid `lane:` (no spec.md): defaulted to cross-domain (TR2 fail-closed). Exact text and evidence are in the plan.

## Phase 1: race fix (`apps/web-platform/infra/infra-config-verify.test.sh`)

- [x] 1.1 Export `STUB_PATH_LOG` beside the suite-wide exports; log `$out` in the curl stub right after its argument loop.
- [x] 1.2 Add row I14 after I13. Run the suite: I14 red, naming the fixed `/tmp` path.
- [x] 1.3 Export the suite-wide `INFRA_CONFIG_STATUS_RESPONSE` default. Floor 55 to 57 with its history line.
- [x] 1.4 Run the suite under a concurrent truncating writer: 57 passed, 0 failed.
- [x] 1.5 Run the four matrix rows and two harness rows in scratch copies, judged by exit code and named row.

## Phase 2: ledger (`scripts/encryption-posture-ledger.json`)

- [x] 2.1 Promote the two bastion jump rows to `hybrid-sntrup`; drop `pqc_exception`; new `pqc_evidence`. No IP addresses or dial flags in the text.
- [x] 2.2 `bastion.baked_credentials_on_host`: `tracking_issue` to `#9421`, and the stale client clause.
- [x] 2.3 `python3 scripts/lint-encryption-posture.py` passes; the rehearsal row is unchanged.

## Phase 3: post-mortem

- [x] 3.1 Repeat the Better Stack read once. If it differs, change only the row and say why.
- [x] 3.2 Close the file: frontmatter, Status, end time, duration, Versions of Components, Recovery verification, the #12867 row. Leave the #14110 row open.
- [x] 3.3 Run `ship-pir-action-items-gate.sh` on the file.

## Phase 4: verify

- [ ] 4.1 In parallel: `infra-config-repush-mutation.test.sh` (about 7 minutes in CI) and the suites in AC6.
- [ ] 4.2 The affected gate, then CI's required `test` check on the pushed head.
- [ ] 4.3 PR body: `Ref #12867`, `Ref #14701`, `Ref #9421`, no closing keyword.
- [ ] 4.4 Stop at merge-ready; the merge needs the owner's typed go naming the exact command; it starts the infra push-run and a production release.

The post-merge steps are in the plan and belong to the parent session.
