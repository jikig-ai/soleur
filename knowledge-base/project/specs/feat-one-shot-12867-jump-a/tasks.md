# Tasks: J-a — jump_holder role map, one pinned ssh_config generator, bastion pin, DR-1, C2, jump dial probe

Plan: `knowledge-base/project/plans/2026-12-07-feat-jump-holder-role-map-and-generator-j-a-plan.md`.
Ref #12867 (never Closes). Draft PR #13684 stays draft; no merge, no dispatch.

## Phase 1: Setup and measurement

- [ ] 1.1 Container rehearsal (holders web-1 and bastion; real action run bodies steps 4-8, teardown twice) recorded in `ja-evidence.md`
- [ ] 1.2 Read each `git-data-cutover.yml` job for doppler CLI install order (R8)
- [ ] 1.3 Enumerate every `terraform apply` of `apps/web-platform/infra` across workflows into `ja-evidence.md` (R4)

## Phase 2: RED (committed mutation rows)

- [ ] 2.1 `jump-holder-role.tftest.hcl` (default, map rows, web-9, `bastion` key, R12 override, pin runs with `command = apply`)
- [ ] 2.2 `write-ssh-config.test.sh` (Guard 1 rows 1-8, harness rows)
- [ ] 2.3 `teardown.test.sh`, `bridge-run-bodies.test.sh` (Guard 6 row 7, Guard 7)
- [ ] 2.4 `test-no-tofu-ssh.sh` second arm, role-field census, teardown sweep; `test-no-tofu-ssh-mutation.sh` rows (Guard 2)
- [ ] 2.5 `test-jump-holder-gate.sh` (Guards 4 and 5, sweeps); `test-bastion-host-replace-gate.sh` R10 rows; `test-bastion-host-replace-workflow.sh` R6 row
- [ ] 2.6 `bastion-ssh-host-key.test.sh`, `capture-bastion-host-key.test.sh`
- [ ] 2.7 `jump-dial-probe.test.sh` (Guard 6 rows 1-6)
- [ ] 2.8 Verifier suites with holder fixtures; `jump-holder.sh` lexer rows (commented default, nested default, two blocks) agreeing with the R12 regex

## Phase 3: GREEN

- [ ] 3.1 F1: `variables.tf`, `tunnel.tf` (locals, ingress, R12 precondition), `main.tf` `>= 1.9`; census edits (`bastion-jump-locals.tftest.hcl`, `web-hosts-generic.test.sh`, `tunnel-origin-relative-ingress.test.sh`)
- [ ] 3.2 Generator `write-ssh-config.sh` (holder table, target table, alias rule, `Host *` deny block)
- [ ] 3.3 Bridge `action.yml` steps 3-8, git-data inputs, exports, header; `teardown.sh`; `scripts/lib/jump-dial.sh`
- [ ] 3.4 Callers: push-apply, vector_redeliver, deploy-pipeline-fix, git-data-cutover (x2), workspaces-luks-cutover (x2), workspaces-luks-verify
- [ ] 3.5 Verifier + `scripts/lib/tunnel-config-read.sh` (T5)
- [ ] 3.6 Pin file header, `bastion.tf` local + precondition + `bastion_pin_path`, capture script
- [ ] 3.7 `jump-holder-gate.sh`; DR-1 and R10 in `bastion-host-replace-gate.sh` and `bastion-host-replace.yml`; C2 before every apply of the root (R4)
- [ ] 3.8 `jump-dial-probe.yml` + `jump-dial-probe.sh`
- [ ] 3.9 Register every new suite in `scripts/test-all.sh`

## Phase 4: Testing (detached, exit-code files)

- [ ] 4.1 `bash scripts/test-all.sh`
- [ ] 4.2 `bash apps/web-platform/infra/run-registered-suites.sh`
- [ ] 4.3 `bash scripts/lint-orphan-test-suites.sh`
- [ ] 4.4 C4 vitest suites, `c4-count-parity.test.sh`, `terraform-target-parity.test.ts`, `registry-render-delta.test.sh`
- [ ] 4.5 Only red: the pin-shape test ("no key line"); fix every other census hit

## Phase 5: Docs and revert rehearsal

- [ ] 5.1 ADR-327 addendum (J-a), ledger `enforced_at` (three rows), C4 edge text, `bastion-host.md` runbook
- [ ] 5.2 Revert rehearsal in a scratch worktree; recipe into `bastion-host.md`

## Phase 6: Rebase check and draft PR

- [ ] 6.1 If J-log #13671 merged first: rebase and re-run the Phase 6 list in the plan
- [ ] 6.2 Update draft PR #13684 body (merge effects incl. registry-host-replace-dispatch, R11 red as capture hold, T7, R2, token-skip note, `Ref #12867`); stays draft
- [ ] 6.3 At ship: file the cross-workflow issue "bridge callers lack a protected `environment:`" (deepen finding); comment on #13116 (DR-1 sweep, R10); note on #12880 that its allowlist must admit the jump holder
