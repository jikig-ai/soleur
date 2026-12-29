# Tasks — J-b2 and J-c (`feat-12867-jump-b2-flip`)

Ref #12867. Ref #9421. Ref #14046.

- [x] 1. Flip `local.jump_holder = "bastion"` in `apps/web-platform/infra/tunnel.tf`, update `tests/jump-holder-role.tftest.hcl`, and update `web-hosts-generic.test.sh` (holder row, web-1 singular `WEB_HOST_PRIVATE_IP` pin, `KEY_CEIL` 430 -> 428).
- [x] 2. Add R11/U7 `jump_holder_committed` freeze row (pinned `bastion-jump-inputs.lock` + `tls_private_key.ci_ssh` hashes) + mutants in `apps/web-platform/infra/bastion.test.sh` and register `jump-drain-keeper.yml` in `bastion-lint.py` `EVERY_PUSH`.
- [x] 3. Add Guard 2 assertions (tunnel config closure + step order/no-`if:` + mutants M1–M5 + anti-vacuity) in `plugins/soleur/test/terraform-target-parity.test.ts` and bump `TEST_FLOOR`.
- [x] 4. Add R13 keeper workflow `.github/workflows/jump-drain-keeper.yml`, `scripts/jump-drain-keeper.sh`, `scripts/jump-drain-keeper.test.sh`, and bump G7f caller count `4 -> 5` in `tests/scripts/test-infra-privileged-tier-census.sh`.
- [x] 5. Append verbatim `JB_ARM_RUN` line (`48910818094`) to `knowledge-base/engineering/operations/jump-flip-evidence.md`.
- [x] 6. Update ADR-220, ADR-114, ADR-327 (incl. J-a `accepted`, CTO #13764 wording, J-b2 addendum), `scripts/encryption-posture-ledger.json`, `model.c4` + regenerate `model.likec4.json`, and `breach-access-log-investigation.md`.
- [x] 7. Run all affected local test suites (`terraform test`, `bastion.test.sh`, `web-hosts-generic.test.sh`, `terraform-target-parity.test.ts`, `jump-drain-keeper.test.sh`, `jump-holder.test.sh`, `test-jump-holder-gate.sh`, `test-infra-privileged-tier-census.sh`, `test-no-tofu-ssh.sh`, `lint-encryption-posture.py`, `c4-count-parity.test.sh`, `c4-model-freshness.test.sh`).
- [x] 8. Create stacked J-c branch (`feat-12867-jump-c-drain`) on J-b2 head, rehearse `git rebase --onto` patch-id parity in scratch worktree, and verify J-c tests pass.
- [x] 9. Run multi-seat code review (`security-sentinel`, `user-impact-reviewer`, architecture compliance) and fix all P1/P2/P3 findings inline.
- [ ] 10. Push J-b2 and stacked J-c branches, open reviewable PRs (J-b2 ready, J-c draft stacked on J-b2; stop before merging/dispatching prod-mutating acts), run read-only `jump-flip-preflight.sh --act jb2-merge`, and hand off exact operator `go` commands.
