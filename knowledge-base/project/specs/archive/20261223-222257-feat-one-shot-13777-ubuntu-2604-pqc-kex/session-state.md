# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13777-ubuntu-2604-pqc-kex/knowledge-base/project/plans/2026-12-23-feat-13777-ubuntu-2604-pqc-kex-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13777-ubuntu-2604-pqc-kex-20261223T150753Z

### Errors
None (initial jq typo on encryption-posture-ledger.json corrected immediately; hcloud and dig absent in planning sandbox and documented as not verified under Hypotheses).

### Decisions
- Two-PR Split isolating registry-host-replace-dispatch.yml (CTO T1): PR 1 leaves zot-registry.tf and cloud-init-registry.yml untouched so merge executes zero live host replaces and zero cloud spend; PR 2 lands registry and ledger promotion only after live rehearsals and explicit per-command operator go-ahead.
- Mechanical web-1 protection (CPO Condition 1): Added image = optional(string, "ubuntu-26.04") to var.web_hosts with web-1 pinned to ubuntu-24.04 and web-2 to ubuntu-26.04.
- Canonical Ubuntu 26.04 ML-KEM-first SSH KEX and guards (CTO T2): Prepended mlkem768x25519-sha256 ahead of sntrup761x25519-sha512@openssh.com and classical EC fallback across all 5 PR-1 cattle templates, updated bastion-lint.py and git-data-container-probe.sh, and tightened bastion_kex_proof.
- ADR-343 C1 live-measurement ledger discipline (CTO T3): Kept scripts/encryption-posture-ledger.json untouched in PR 1.
- Atomic ubuntu:26.04 rehearsal harness and resolute pins (CTO T4-T5): Bumped UBUNTU_BASE across all 9 files and rule-audit.yml, pinned literal resolute, and added Guard 3 image parity in git-data-rung2-rehearsal.test.sh.

### Components Invoked
- soleur:plan
- soleur:deepen-plan
- soleur:gdpr-gate
- cto subagent (T1-T5)
- research subagent (COO, CLO, CPO, SpecFlow)
- Mechanical gates (collision-precheck, c4-count-parity, lint-infra-no-human-steps, lint-guard-contract, lint-credential-path-literals, technical-ruling-gate, hold-gate-eval, probe-verb-gate)

## Operator Constraints

- constraint: Requiring explicit per-command operator go-ahead for any host replace or prod write.
- constraint: Set PU_TIERB=0 for every local test run (the Tier B container in cloud-init-inngest-provision-unit.test.sh kills the operator's desktop).

## Work Phase
- Status: complete
- cto_spawns=1 (T7: Ubuntu 26.04 OpenSSH 10.2p1 AcceptEnv COLORTERM NO_COLOR allowlist)
- Additional fixture fixes discovered empirically on ubuntu:26.04:
  - `git-data-runcmd-rehearsal.test.sh`: `rm -rf /run/sshd` after `apt install` (26.04 postinst pre-creates `/run/sshd`), plus `--no-install-recommends openssh-server` (18 pkgs vs 101 pkgs; apt budget 215s/420s across 12 attempts).
  - `bastion-runcmd-rehearsal.test.sh`: `systemd-networkd-wait-online.service` `ExecStart=/bin/true` drop-in in `post.sh` (`cloud-init 26.2` `NetworkdActivator.wait_for_network()` otherwise blocks 120s in Docker where eth0 is Docker-configured).
  - `cloud-init-inngest-provision-unit.test.sh`: pre-boot `systemctl mask` of getty + host-kernel units before `docker commit` (`mask-getty-v2`, also submitted straight to `main` via PR #14606).
- Verification: `bastion-runcmd-rehearsal.test.sh` 250/250 PASS; `git-data-runcmd-rehearsal.test.sh` 110/110 PASS (0 skipped); `git-data-cutover-access.test.sh` 826/826 PASS; `inngest.test.sh` 680/680 PASS; `bastion.test.sh` 477/477 PASS; `bastion-hostkey-proof.test.sh` 99/99 PASS; `git-data-rung2-rehearsal.test.sh` 171/171 PASS; `git-data-luks.test.sh` 173/173 PASS; `git-data-store-device-census.test.sh` 86/86 PASS; `web-hosts-generic.test.sh` 87/87 PASS; `inngest-redis-luks.test.sh` 102/102 PASS; `cloud-init-user-data-size.test.ts` 102/102 PASS; `apt-bounded.test.sh` 42/42 PASS; `git-data-ownership.test.sh` 39/39 PASS; `htpasswd-stdin.test.sh` 38/38 PASS; `PU_TIERB=0 cloud-init-inngest-provision-unit.test.sh` 176 C0 + 91/91 guard rows PASS; `inngest-userdata-budget.sh` 32196/32768 B (572 B headroom); `git-data-userdata-budget.sh --min-headroom 512` 32168/32768 B (600 B headroom); `fixture-relative-assert` 63/63 PASS; `fixture-dir-operand-assert` 71/71 PASS; `guard-vacuity-floor` 32/32 PASS.
