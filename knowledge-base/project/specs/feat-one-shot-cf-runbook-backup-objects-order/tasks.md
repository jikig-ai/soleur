# Tasks — feat-one-shot-cf-runbook-backup-objects-order

Plan: `knowledge-base/project/plans/2026-12-02-docs-cf-runbook-backup-objects-delete-order-plan.md`
Ref #12931 (stays open). PR #13372 (draft).

## 1. Runbook

- [ ] 1.1 Replace the Phase 5 `Operator-authorizes:` backup-objects bullet with the plan's target text (same position, ~120-column wrap).
- [ ] 1.2 In `## Halt`, add the `--key` fallback clause to the DR-evidence bullet.

## 2. Suite (`tests/scripts/test-cf-account-migration-runbook.sh`)

- [ ] 2.1 Replace the backup entry in `P5_BULLET_TEXTS` with the target text.
- [ ] 2.2 `P5_NEEDLES`: remove the two old backup needles; add the six new ones (`'"'"'` for `P4's`).
- [ ] 2.3 `P5_DENY`: add `deleted LAST of the account objects` and `before only the Pages project`.
- [ ] 2.4 Header comment: History line + P5 property wording.

## 3. Verify

- [ ] 3.1 `bash tests/scripts/test-cf-account-migration-runbook.sh` ends `0 failed` (expected total 146).
- [ ] 3.2 Hand-check matrix row 4: a scratch copy with a second backup bullet carrying the old "LAST" text reds `row_p5_deny`.
- [ ] 3.3 `grep -c NotImplemented <runbook>` prints `1` (Observability probe).
- [ ] 3.4 `git diff --name-only origin/main` lists only the runbook, the suite and plan/spec artifacts.
