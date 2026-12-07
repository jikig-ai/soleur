---
plan: knowledge-base/project/plans/2026-12-07-feat-bastion-jump-holder-dialer-pr-plan.md
branch: feat-feat-12867-jump-pr
issue: 12867
lane: cross-domain
---

# Tasks — J-log (bastion off-host jump login log), first of the jump PR series

## 1. Measure (Phase 1)

- [x] 1.1 Capture sshd accept / failed / invalid-user / preauth-close / forward-refusal strings from an ubuntu:24.04 openssh-server container (shape fixtures, synthesized values).
- [x] 1.2 Run the `journalctl _SYSTEMD_UNIT=ssh.service + _TRANSPORT=kernel --after-cursor … -o export` read on the same image; record the export shape and `__CURSOR`.
- [x] 1.3 `nft -c -f` the planned log-only row before the jump accept row.
- [x] 1.4 Record all of it in `knowledge-base/project/specs/feat-feat-12867-jump-pr/jlog-evidence.md`.

## 2. RED (Phase 2)

- [x] 2.1 `apps/web-platform/infra/bastion-jump-log.test.sh`: grammar per event, cursor-after-2xx, refused, gap, 429/stall/reset, time cap, seam inert, post-block parity with `bastion-kernel-marker.sh`.
- [x] 2.2 `bastion.test.sh`: allowlist, exact chain (log row then accept row), stage, BUDGET.
- [x] 2.3 `lib/bastion-lint.py` rows: log-row pin, non-accept log refusal, STAGE_ORDER, egresswhy, two Logs consumers.
- [x] 2.4 `bastion-runcmd-rehearsal.test.sh`: kmpost per writer, start post required, render map, scripts_raw, B1 sha, units 6 (one new timer; the plan's 7 counted the oneshot service, which is not active-enabled).

## 3. GREEN (Phase 3)

- [x] 3.1 `bastion-jump-log.sh`, service, timer (StateDirectory, TimeoutStartSec=55).
- [x] 3.2 `bastion-cloud-init.yml` write_files, log row, runcmd `jump_log_timer` + warn-only `jump_log_first_post`.
- [x] 3.3 `bastion.tf` templatefile input and raw-script map; `bastion-egress.sh` comment.
- [x] 3.4 `scripts/bastion-jump-log-read.sh` (three-outcome verdict); run once read-only against the live source.
- [x] 3.5 `terraform-target-parity.test.ts`, `host-state.sh` + test fixture.

## 4. Census (Phase 4)

- [x] 4.1 `run-registered-suites.sh` in full, detached; read the exit-code file. — local run stopped (host load ~68, timeouts only); CI deploy-script-tests 4/4 green on d2a8caa047 is the record.

## 5. Docs (Phase 5)

- [x] 5.1 ADR-327 two-writer amendment (:389, :477-479).
- [x] 5.2 Breach runbook trigger + three outcomes (#13598); read the CLO answer first.
- [x] 5.3 Ledger bastion Logs row text, C4 edge text, `betterstack-log-query.md:755`; C4 tests + c4-count-parity.

## 6. Draft PR (Phase 6)

- [x] 6.1 Draft PR, first body line on the push-apply/release triggers, `Ref #12867`, `Ref #13598`; not ready, no auto-merge.

## 7. Review of #13671

- [x] 7.1 Design-validity pass (simplicity, architecture); CTO rulings D1-D7 recorded in the plan's "Amendments from the review of #13671".
- [x] 7.2 Reader places lines by `ts`, tail proof, fresh-start, row cap (D3); emitter: cut read, cursor-lookup failure exits 75 (D4), jump-set parse removed (D2), journald suppression notice as gap (D7), alive only after a complete read.
- [x] 7.3 Full panel on the fixed code (13 seats); fixes in e0e78a9ef5; Review-Evidence comment.

## Later PRs (own branches)

- [ ] J-a: role map, generator, pin file + precondition, verifier, DR-1, CI-key guard, jump-dial-probe.yml.
- [ ] J-b: the flip; J-c: the drain stacked on J-b.
