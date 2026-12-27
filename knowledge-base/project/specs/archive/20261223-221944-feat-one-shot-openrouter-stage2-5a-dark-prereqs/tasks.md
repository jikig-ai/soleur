# Tasks — feat-one-shot-openrouter-stage2-5a-dark-prereqs

Plan: `knowledge-base/project/plans/2026-12-23-feat-openrouter-stage2-5a-dark-prereqs-plan.md`
Ref: `#14404`, `#13980`, `#14416`, `#14417`

## Phase 1: W36 DPA Transition Follow-Through Probe (#14416)
- [x] Write failing mutation & contract suite `scripts/followthroughs/openrouter-dpa-transition-14416.test.sh`
- [x] Implement executable `scripts/followthroughs/openrouter-dpa-transition-14416.sh` (notify-only, never 0/1, Rule A xtrace refusal + EXIT trap remap)
- [x] Register suite in `scripts/test-all.sh` and regenerate shard manifests
- [x] Verify sweeper dry-run parsing locally (post-merge: enroll `#14416` with `follow-through` label + column-0 directive `earliest=2027-01-03T00:00:00Z` + live workflow dry run)

## Phase 2: DPA Schedule 4 TOM 7/4/9 + Article 30 + RLS Posture Lockstep
- [x] Add failing Assertion 17 mutation cases in `scripts/check-tom4-rls-posture.test.sh`
- [x] Update `scripts/check-tom4-rls-posture.sh` Assertion 17 (trigger-replay 25/25 + `guard_*_worm`) & Assertion 21 (`POLICY_CITE`)
- [x] Update `knowledge-base/legal/data-processing-agreement-template.md` (TOM 7 CLO C1, TOM 4 CLO C2, TOM 9 + Custodian metadata CLO C3) and `knowledge-base/legal/article-30-register.md` (Resilience marker CLO C3)
- [x] Verify `check-tom4-rls-posture.sh --verbose`, `check-tom4-rls-posture.test.sh`, and `lint-legal-registers.sh`

## Phase 3: Outbox Remediation (`w17-outbox-v2`) + W10 `--mode=supabase-ebs`
- [x] Add failing TDD tests in `apps/web-platform/test/opencode-production-observability.test.ts` and `apps/web-platform/test/opencode-cap-ledger-capacity.test.ts`
- [x] Update `apps/web-platform/server/opencode-telemetry-outbox.ts` (`w17-outbox-v2`, `512 MiB` default, segment rollover + `pruneDrainedSegments()`, bidirectional op registry sync)
- [x] Wire `--mode=supabase-ebs` and `truncateSync` overflow check in `apps/web-platform/scripts/opencode-capacity-measure.ts`
- [x] Run live `--mode=host-local` (ext4) and `--mode=supabase-ebs` (`soleur-dev`) measurements and write `knowledge-base/engineering/operations/references/opencode-w10-capacity-results.md` + update runbooks

## Phase 4: Live OD-12 Backup-Window Verification Record
- [x] Write `knowledge-base/legal/audits/2026-12-23-od12-backup-window-verification-14404.md` (no `DETERMINATION_PATTERN` tokens, zero secrets/PII)
- [x] Cross-reference in `knowledge-base/legal/compliance-posture.md` (columns 1–5 of `## Vendor DPA Status` untouched)
- [x] Verify `lint-legal-registers.sh`, `lint-encryption-posture.py`, and `lint-subprocessors-parity.py`

## Phase 5: Stage-3 WBS v2.5 Recalibration
- [x] Write `knowledge-base/engineering/operations/references/opencode-stage3-wbs-v2.5.md` with CFO `W27`–`W40` guardrails, zero-summing, locked `W29`/`W45` `UNESTIMATED`, refreshed `expenses.md` headroom, triggered `D7` (`#9773`), standalone `OD-08` (`#14514`), and `§Stage-2.5a` actuals window

## Phase 6: W37 CWV Field RUM Generalization + T47b Auth Unification (#14417)
- [x] Update `scripts/followthroughs/cwv-field-rum-9178.test.sh` (T47b exit-3) and create failing `scripts/followthroughs/openrouter-cwv-field-rum-14417.test.sh`
- [x] Generalize `scripts/followthroughs/cwv-field-rum-9178.sh` with profiles + T47b exit-3 auth + closed classified errors
- [x] Create executable wrapper `scripts/followthroughs/openrouter-cwv-field-rum-14417.sh`
- [x] Update `scripts/sentry-events-dataset-pins.test.sh`, register `openrouter-cwv-field-rum-14417.test.sh` in `scripts/test-all.sh` and shard manifests, and run all follow-through / dataset-pin / argv-bearer suites
