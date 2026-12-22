---
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-22-fix-factory-runner-guards-apply-wrapper-plan.md
---

# Tasks: factory-runner guards and apply wrapper hardening

The plan's item map is the authority for each item's file and red-on-revert test. Write the failing row first.
No Terraform against real state; no Doppler, Hetzner or Cloudflare calls; no secret reads.

## Phase 1: sandbox fixtures (suite stays green)

- [ ] 1.1 `write_tfvars` takes the enabled flag; Apply 0 commits `false`
- [ ] 1.2 `apply_env` carries every synthetic credential; absent-credential rows remove one by name
- [ ] 1.3 Stub `main.test.sh` committed to the sandbox origin; Terraform stub gains `fmt` and logs verb plus exported names
- [ ] 1.4 Doppler stub accepts the new argument order and refuses any other
- [ ] 1.5 `STAT=/usr/bin/stat` line in the wrapper, rewritten in the sandbox
- [ ] 1.6 Mutants of `runner-apply.sh` run committed in a second sandbox clone; no untracked copies under the app

## Phase 2: the two controls (never leave this PR)

- [ ] 2.1 CV-P2-1: `core::` spellings refused (Guard 4 rows 1 to 3)
- [ ] 2.2 A2a: `tree_check` in `stage_check` and `plan_into`, recorded tree id (Guard 1)
- [ ] 2.3 A2b: `static_window` before plan, mint and apply (Guard 2)
- [ ] 2.4 Preflight runs the tree check before its disposable writes

## Phase 3: scoped credentials

- [ ] 3.1 A1: `set_creds`, verb split, subshell scrub, `--only-secrets`, strict stage parsing (Guard 3)
- [ ] 3.2 Preflight names missing AWS keys and shows the `output` error
- [ ] 3.3 S-03 tmpfs check
- [ ] 3.4 TD-4, PR-09, SA-C2: `DTF_STANDIN` in `lib/runner-http.sh`
- [ ] 3.5 PR-04 exit wording

## Phase 4: revert-worker and diagnostics

- [ ] 4.1 ARC-1: set, `SETS`, headers, DNS and heartbeat rules, `want_sets`, admit and refuse rows
- [ ] 4.2 AN2-1, PE2-3, CQ2-2: revoke branch and rc 78, with rows at rc 0, 2, 3 and 78
- [ ] 4.3 AN2-2: runnable probe command everywhere it is named

## Phase 5: remaining rows

- [ ] 5.1 Static window: CV-P3-1, AN2-3, CV2-1, CV2-2, CV3-1, CV3-3
- [ ] 5.2 `main.test.sh`: CV3-2, CV3-4
- [ ] 5.3 `runner-scripts.test.sh`: ARC-4, CV-P3-2, TD, SC2015, VF-1, VF-2, VF-4
- [ ] 5.4 `apps/factory-runner`: PE2-1, TD-3
- [ ] 5.5 VF-3 in `scripts/lib/test-affected-paths.sh`
- [ ] 5.6 Raise the four floors to measured counts; update the two pins in `pr-plan-inert-tfvars.test.sh`

## Phase 6: records

- [ ] 6.1 ADR-352 addendum dated 2026-12-22 (CV-P2-2, ARC-3, gates, matrix, `revert-worker`)
- [ ] 6.2 Runbook §3.0, §3.1, §5 (ARC-2), §7.3 (VF-5)
- [ ] 6.3 CV2-3 in `model.c4`, then `scripts/regenerate-c4-model.sh`

## Phase 7: verify

- [ ] 7.1 Run the AC4 suites, with independent slow suites as parallel parts of one call
- [ ] 7.2 AC5 to AC12
