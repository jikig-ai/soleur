---
lane: cross-domain
---

# Tasks: factory runner on cpx12 (Ref #14503)

Plan: `knowledge-base/project/plans/2026-12-31-chore-factory-runner-cpx12-server-type-plan.md`. "File N" is its
`## Files to Edit` list, which holds the exact text.

## 1. Red

- [x] 1.1 `host.test.sh`: `size=512m` literal, the two new rows, floor 349, count comment (File 6). Run it: three rows fail.
- [x] 1.2 `runner-stages.tftest.hcl` and row `R1m21`: cx23 to cpx12 (Files 2, 3). Run the filtered stage test with
      Terraform 1.10.5 after `init -backend=false`: `stage_host` fails.

## 2. Green

- [x] 2.1 `factory-runner.service`: 1g, 1g, 512m, one header line (File 4).
- [x] 2.2 `bootstrap.sh`: work directory in `/var/tmp` (File 5). Written as `${TMPDIR:-/var/tmp}`, because the
  tempfile lint in CI refuses a literal `/var/tmp`; cloud-init starts the script with `env -i`, so the path is the same.
- [x] 2.3 `runner.auto.tfvars`: `cpx12`, that line only (File 1).
- [x] 2.4 Run `host.test.sh` (last measured 16 s) and `infra/main.test.sh` (last measured 107 s).

## 3. Statements

- [x] 3.1 `ADMISSION_CAP` comment (File 7), then `build-worker.ts --check`.
- [x] 3.2 ADR-352 addendum and five pointers (File 8).
- [x] 3.3 `model.c4` in two places, then `bash scripts/regenerate-c4-model.sh` (Files 9, 10).
- [x] 3.4 Runbook: the type sentence in 2.2 and the pin sentence in 3.3. Leave the lines #15061 rewrites (File 11).
- [x] 3.5 Expenses row and `cost-model.md` figure (Files 12, 13).
- [x] 3.6 Article 30 marker, exact CLO text, one line (File 14).

## 4. Verify

- [x] 4.1 Every Acceptance Criterion in the plan.
- [ ] 4.2 The affected gate, and CI's required `test` check on the pushed head. `runner-scripts.test.sh` was measured on
      2026-12-31 with cpx12 committed: 535 passed (under 10 minutes on the loaded machine); leave it to CI.
- [x] 4.3 PR body: `Ref #14503`, the note to #15061, and no `Closes`.

## Holds

No `terraform apply`, no plan against real state, no Hetzner resource, no Doppler secret read. The preflight after the
merge needs the owner's go for its exact command.
