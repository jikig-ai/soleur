# Tasks — feat-one-shot-stage0-cloud-init-self-shred (Ref #9844, #9859, #14941)

Plan: `knowledge-base/project/plans/2026-12-30-fix-stage0-cloud-init-self-shred-plan.md`

## Phase 1: TDD RED — Execution Regression Test

- [ ] 1.1 `infra/stage0-cpx32-conformance/main.test.sh` — add the real execution regression harness rendering `cloud-init.sh` into `<tmp>/cloud/instances/i-test/scripts/part-001` alongside `user-data.txt`, `obj.pkl`, and `cloud-config.txt`, overriding `/var/lib/cloud/instances` -> `<tmp>/cloud/instances` and `/var/lib/soleur-stage0` -> `<tmp>/work`, and stubbing `apt-get`, `git`, `node`, `curl`, and `systemctl` on `PATH`:
  - [ ] 1.1.1 Assert happy-path execution runs past startup cleanup to `stage=start`, all 6 stage JSON checkpoints (`baseline`, `arm_a_s2`, `s5_nftables`, `s6_parity`, `arm_b_k3s`, `summary`), `stage=complete`, and `systemctl poweroff`.
  - [ ] 1.1.2 Assert `user-data.txt`, `obj.pkl`, and `cloud-config.txt` are already shredded before `apt-get` runs.
  - [ ] 1.1.3 Assert `scripts/part-001` is shredded on `EXIT` (zero files remain in `<tmp>/cloud/instances/i-test` on both happy path and failure path).
  - [ ] 1.1.4 Assert non-zero `node` exit emits `stage=benchmark` with `status=failed reason=bundled_runner_nonzero` and sanitized `detail=` (`[A-Za-z0-9._:=/- ]`, <= 200 chars) and never echoes the synthetic `BS_TOKEN` (test with a token containing `/` and `+`).
  - [ ] 1.1.5 Update `MIN_CASES` before the `passes + fails != cases` accounting check.
- [ ] 1.2 Run `bash infra/stage0-cpx32-conformance/main.test.sh` against unmodified `cloud-init.sh` and confirm RED failure on the new execution regression cases.

## Phase 2: Core Implementation — Fix `cloud-init.sh`

- [ ] 2.1 `infra/stage0-cpx32-conformance/cloud-init.sh` — parameterize `cleanup()` with mode (`local mode="$${1:-exit}"`), skip `[ "$${_f}" -ef "$0" ]` when `[ "$${mode}" = startup ]`, keep `^[[:space:]]*shred -u ` anchor intact, and register `trap 'cleanup exit' EXIT`.
- [ ] 2.2 `infra/stage0-cpx32-conformance/cloud-init.sh` — wrap the post-validation runtime body in `main() { ... }; main "$@"` (calling `cleanup startup` at the start of `main()` and `cleanup exit` before `systemctl poweroff --no-block`), keeping column-0 anchors (`^case "\$-" in$`, `^readonly BS_URL_PINNED=...`) and `exit 78`, `-K -`, and Terraform `templatefile()` escaping (`$${...}`, `%%{...}`) intact.
- [ ] 2.3 `infra/stage0-cpx32-conformance/cloud-init.sh` — capture `node "$${RUNNER}"` stderr to `"$${WORK_ROOT}/runner.err"` and, on non-zero `RUNNER_RC` or `EMIT_FAILED`, sanitize the tail by stripping any literal `BS_TOKEN` via bash expansion (never child argv), filtering to `[A-Za-z0-9._:=/ -]` (hyphen last for `LC_ALL=C` safety) and <= 200 chars, and emitting `status=failed reason=bundled_runner_nonzero detail=...`.
- [ ] 2.4 Verify `wc -c < infra/stage0-cpx32-conformance/cloud-init.sh` is strictly `< 8192` bytes.

## Phase 3: Verification & Mutation Check

- [ ] 3.1 Run `bash infra/stage0-cpx32-conformance/main.test.sh` and confirm GREEN pass (`passes == cases >= MIN_CASES`).
- [ ] 3.2 Run `bash scripts/stage0-cpx32-conformance-plan-shape.sh --check-root infra/stage0-cpx32-conformance` and confirm `PASS reason=stage0_cpx32_root_verified`.
- [ ] 3.3 Exercise Guard Contract mutation rows (revert `-ef "$0"` skip -> RED; restore -> GREEN) and confirm CI's required `test` check on the pushed head.
- [ ] 3.4 Verify scope: only `infra/stage0-cpx32-conformance/cloud-init.sh`, `infra/stage0-cpx32-conformance/main.test.sh`, and `knowledge-base/project/{plans,specs}/` modified; PR body uses `Ref #9844`, `Ref #9859`, `Ref #14941` (never `Closes`).
