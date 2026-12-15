# Tasks — #13199 P4: shared Terraform state to the Soleur-account R2 bucket

<!-- iac-routing-ack: plan-phase-2-8-reviewed -->

Plan: `knowledge-base/project/plans/2026-12-14-infra-r2-p4-shared-state-move-plan.md`.
Rulings: `knowledge-base/project/specs/feat-one-shot-13199-p4-shared-state/decision-challenges.md`.
Lane: cross-domain. Every production act is an owner hold (plan `## Operator Holds`); nothing below runs one
without the owner's typed go naming the exact command. The IaC gate review (terraform-architect, 2026-12-14)
found no step that belongs in Terraform: the backend bucket cannot live in its own state, and the R2 tokens
are operator-minted (ADR-130).

## 1. Setup

- [x] 1.1 Re-read the #12931 Phase 5 precondition and the `GIT_DATA_ROOT_STATE_MIGRATED` latch (plan Class R rows 1-2).
- [x] 1.2 Re-read the P3 runbook `## The shared model` and the P3 learning (leak-free mint, `grep -vF '36;1m'`, measured `Expected:` lines).

## 2. Core implementation (tests first)

- [x] 2.1 Wrapper `--group` (plan Phase A, Guard 2)
  - [x] 2.1.1 Write G1-G26 and H0-H7 in `plugins/soleur/test/r2-state-move.test.sh`; confirm each new row RED against the unchanged wrapper.
  - [x] 2.1.2 Implement `--group privileged|shared`, the shared constants, `inventory`, `--pair tier-a` (probe-legacy, inventory, key-prefixes), the `tenant-present` refusal (no tenant copy, CTO P4-20), the in-process `pii index=<n> count=<c>` scan in `inventory` (CTO P4-24), the privileged-bucket scope probe (CTO P4-23), the copy loop, the manifest, `verify --receipt-manifest`, `state-meta --object`, the group `delete-destination`, and the `say` additions in `scripts/r2-state-move.sh`.
  - [x] 2.1.3 Re-run every P3 row under `--group privileged` (H7).
- [x] 2.2 Guard 3 wire rows W2, W3, W5-W9 and WH1-WH2 in the same suite (backends incl. `*.tf.json`, `terraform_remote_state.sentry`, copy set).
- [x] 2.3 Mint receiver (Guard 4, CTO P4-17)
  - [x] 2.3.1 Write `plugins/soleur/test/r2-mint-receive.test.sh` rows M1-M10 and MH1-MH3, RED first.
  - [x] 2.3.2 Implement `scripts/r2-mint-receive.py` (stdlib, 127.0.0.1, nonce, one POST, one stdin-only Doppler write per name, length readback, `-I` required).
- [x] 2.3a Fence script (Guard 6, CTO P4-18)
  - [x] 2.3a.1 Write `plugins/soleur/test/r2-p4-fence.test.sh` rows F1-F9 and FH1-FH4 (runbook parity included), RED first.
  - [x] 2.3a.2 Implement `scripts/r2-p4-fence.sh`: `copy`, `probe-revoked`, `verify`, `overwrite-prd`, `probe-cross`, `teardown-config`, `enable-staged`, `redispatch <workflow-file>...` (main HEAD only, CTO P4-25), each with `--print`; no merge arming; refuses xtrace; stops at the first unexpected line.
- [x] 2.4 Raise the suite floor `print_results <N>` and `R2SM_FLOOR_MIN`.
- [x] 2.5 Runbook `## P4: the shared state group` (per hold: the one-line command, `Expected:` lines, failure branches and a pointer to `--print`; never the expanded commands; regex list, receipt template with the T+30 date fill and read-back, group rollback, the operator-checkout `rm -rf .terraform` note naming every attended runner incl. `doppler-read.sh tfapply` and `bootstrap-live-verify.sh`; every `Expected:` marked measured or unmeasured).
- [x] 2.6 Flips (plan Phase B)
  - [x] 2.6.1 Nine backends plus `data "terraform_remote_state" "sentry"` in `apps/web-platform/infra/main.tf` to the Soleur host (B1).
  - [x] 2.6.2 keyward: `STATE_ENDPOINT`; `main.test.sh` `BACKEND_PINNED` and mutation 80; `account-census.test.js` strip-then-scan with five RED rows, `LEGACY_R2_ACCOUNT` removed, dated header note (B2, CTO P4-19).
  - [x] 2.6.3 The three provision generators (B3).
  - [x] 2.6.4 Empty `LIVE.roots` and `LIVE.generators` in `r2-legacy-endpoint-shrink.test.ts`; reword its stale comments; point the coverage assertion at `P1_BASELINE.roots` (B4).
  - [x] 2.6.5 The six checklist comments (B5), worded per CTO P4-12.
- [x] 2.7 Records
  - [x] 2.7.1 ADR-006 amendment; dated notes in ADR-329, ADR-341, ADR-241 (B6).
  - [x] 2.7.2 `model.c4` cloudflare description, `github -> cloudflare` edge and the workspaces header edge line; regenerate `model.likec4.json` (B6).
  - [x] 2.7.3 `scripts/encryption-posture-ledger.json` `r2.terraform_state_backend` (B7).
  - [x] 2.7.4 `compliance-posture.md` and `article-30-register.md` per CLO L2, conditioned wording (B8).
  - [x] 2.7.5 `infra-credential-tiers-8209.md` pointer (B9).
- [x] 2.8 GitHub records (B10), including the durable-LUKS-guard follow-up (CTO P4-22): T+30 deletion issue (P4-14 gate, CLO L5 register step, the owner's leak-vs-durability decision line); #14104 register step; P6 follow-up for `cla_evidence_state_write`; Art. 30(1)(c) follow-up. Each with a milestone.
- [x] 2.9 A branch commit body and the PR body carry `[skip-web-platform-apply]`, `[skip-sentry-apply]`, `[skip-github-apply]`, `[skip-rundevoo-apply]`, each on its own line (B11).

## 3. Testing and readiness

- [x] 3.1 The affected gates: `r2-state-move.test.sh`, `r2-mint-receive.test.sh`, `r2-p4-fence.test.sh`, `r2-legacy-endpoint-shrink.test.ts`, `git-data-root-key-state-account.test.sh`, `r2-soleur-account.test.sh`, keyward `main.test.sh`, `infra-parity.test.js`, `account-census.test.js`; `terraform fmt -check` and `terraform init -backend=false -input=false && terraform validate` per edited root; CI's required `test` check on the pushed head.
- [x] 3.2 Review (soleur:review), with `soleur:engineering:review:user-impact-reviewer` (single-user incident). Done 2026-12-14: full 12/12, 0 P1, P2s fixed (trailer at 7f66346, evidence comment 7693613777); QA skipped (prose scenarios, suites green).

## 4. Cutover (plan Phase C; holds and Class R only)

- [x] 4.1 P0-P3: precondition and latch, pre-create GET, bootstrap (hold), readback and posture reads, P2 reads and pins, T+30 issue.
- [ ] 4.2 Archive the plan and the spec dir `feat-one-shot-13199-p4-shared-state/` in the PR (one pure-move commit) and freeze the branch; at the step 9.1 arm soleur:ship reads the archived plan (`hold-gate-eval.sh --plan <archived path>`) and the archived decision-challenges.md, and Phase 6.45 must find nothing to move; from here `Checked:` results go to progress comments and the PR body only. P5: ready (no arming), required checks green except the two named Tier-A checks.
- [ ] 4.3 Fence day steps 0-10 per `### Cutover sequence`, with a progress comment after each step (regex fields only).
- [ ] 4.3a Before the arm hold: the release-rollback read (CTO P4-26); the Soleur token-row quotes and the step 6 scope probe (CTO P4-23); the LUKS Doppler metadata reads at P2 and step 0 and the never-apply LUKS rule on every plan output (CTO P4-22).
- [ ] 4.4 Receipt on #13199; fill the T+30 issue date and read it back (the date literal once, `grep -c '<receipt'` prints 0); re-dispatch census (workflow names at main HEAD); re-run listed dispatchers. (Rebase notes on the step-0 PR list go out at step 9.7, after `enable-staged`.)
