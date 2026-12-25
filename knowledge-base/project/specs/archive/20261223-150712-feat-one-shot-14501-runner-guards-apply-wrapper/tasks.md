---
lane: cross-domain
plan: knowledge-base/project/plans/archive/20261223-150712-2026-12-22-fix-factory-runner-guards-apply-wrapper-plan.md
---

# Tasks: factory-runner guards and apply wrapper hardening

The plan's item map is the authority for each item's file and red-on-revert test. Write the failing row first.
No Terraform against real state; no Doppler, Hetzner or Cloudflare calls; no secret reads.

## Phase 0: measurement (D5's condition)

- [x] 0.1 Loopback provider: a saved plan applies with its token variable unset, on 1.10.5 and 1.17.3; record in the PR body. If it fails, `apply` keeps `plan`'s credentials

## Phase 1: sandbox fixtures (suite stays green)

- [x] 1.1 `write_tfvars` takes the enabled flag; Apply 0 commits `false`
- [x] 1.2 `apply_env` carries every synthetic credential; absent-credential rows remove one by name
- [x] 1.3 Commit the real `infra/.gitignore` and a stub `main.test.sh` (`--guard-only` only) to the sandbox origin
- [x] 1.4 Terraform stub: `fmt`, verb and exported names logged, `variables` in its `show` fixtures
- [x] 1.5 Doppler stub: requires `--no-fallback`, exports only the listed secrets, canary when `--only-secrets` is missing
- [x] 1.6 `git` shim that fails one subcommand; `STAT=/usr/bin/stat` line rewritten in the sandbox
- [x] 1.7 Wrapper mutants in the sandbox's `infra/.terraform/`; `bp_run` extracts the command constants under `set -u`
- [x] 1.8 Exit-1-only rows match their own message

## Phase 2: the two controls (never leave this PR)

- [x] 2.1 CV-P2-1: `core::` spellings refused by the call rule (Guard 4)
- [x] 2.2 A2a: `tree_check` in `stage_check`, around `terraform plan`, and before the host change and `apply`; tree id in the plan directory name; `errored.tfstate` refusal (Guard 1)
- [x] 2.3 A2b: `static_window`, fmt and window under `env -i`, before plan, mint and apply (Guard 2)
- [x] 2.2a D6: id validated as 40 hex before `mktemp`, whole-path match, symlinks refused, one creation helper; rows for old id, old format, empty id, renamed to a non-id
- [x] 2.2b D7: rows for an edit during `plan` and during the `--apply` `show`; every state row asserts its own message; control row for the doppler canary
- [x] 2.4 Preflight runs the tree check before its disposable writes

## Phase 3: scoped credentials

- [x] 3.1 A1: `set_creds` for `plan`; AWS pair only for `apply`, `show`, `output`; scrub, `--only-secrets`, `--no-fallback`, strict stage parsing (Guard 3)
- [x] 3.2 Credential check on the plan about to be applied, before the pause; static ban on ephemeral and `*_wo`
- [x] 3.3 `--apply` requires the Better Stack credentials by name up front, for the sets that use them
- [x] 3.4 Preflight names missing AWS keys and shows the `output` error
- [x] 3.5 S-03 tmpfs check
- [x] 3.6 TD-4, PR-09, SA-C2: `DTF_STANDIN` in `lib/runner-http.sh`; mint and decommission source it before comparing; census row updated
- [x] 3.7 PR-04 exit wording; apply-failure message and wider grep

## Phase 4: revert-worker and diagnostics

- [x] 4.1 ARC-1: set, `SETS`, headers, DNS and heartbeat rules, `want_sets`, admit and refuse rows
- [x] 4.2 AN2-1, PE2-3, CQ2-2: revoke branch and rc 78, with rows at rc 0, 2, 3 and 78
- [x] 4.3 AN2-2: full-form constants for the probe, mint and apply commands, on every line that prints one

## Phase 5: remaining rows

- [x] 5.1 Static window: AN2-3, CV2-1, CV2-2, CV3-1, CV3-3
- [x] 5.2 `main.test.sh`: CV3-2, CV3-4, CV-P3-1 row
- [x] 5.3 `runner-scripts.test.sh`: ARC-4, CV-P3-2, TD, VF-1, VF-2, VF-4
- [x] 5.4 `apps/factory-runner`: PE2-1, TD-3
- [x] 5.5 VF-3 in `scripts/lib/test-affected-paths.sh`
- [x] 5.6 SC2015: brace the 12 lines in five scripts
- [x] 5.7 Raise the four floors to measured counts; update the two pins in `pr-plan-inert-tfvars.test.sh`

## Phase 6: records

- [x] 6.1 ADR-352 addendum dated 2026-12-22 (CV-P2-2, ARC-3, gates, matrix, `revert-worker`)
- [x] 6.2 Runbook §3.0 (init, partial apply, `errored.tfstate`, helper), §3.1, §3.3, §3.4, §5 (ARC-2), §7.3 (VF-5)
- [x] 6.3 `apps/factory-orchestrator/README.md` provenance section; DNS alias comment in `main.tf`
- [x] 6.4 CV2-3 in `model.c4`, then `scripts/regenerate-c4-model.sh`

## Phase 7: verify

- [x] 7.1 Run the AC4 suites, with independent slow suites as parallel parts of one call
- [x] 7.2 Run the code mutants once and the real window twice (AC2); list both in the PR body
- [x] 7.3 AC5 to AC12
