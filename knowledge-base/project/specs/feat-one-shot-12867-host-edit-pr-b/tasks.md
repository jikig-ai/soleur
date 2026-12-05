# Tasks: bastion host-edit PR B — sshd behind the closed ruleset, on-host host-key proof

Plan: `knowledge-base/project/plans/2026-12-02-feat-bastion-host-edit-pr-b-hostkey-proof-plan.md`.
Ref #12867 (never Closes). Draft PR #13428. No dispatch, no host login, no `git stash`; #13376,
#13417 and the grace PR belong to session A.

## Phase 0: Now, outside PR A's files

- [x] 0.0 (partial, 2026-12-03: nft printed form measured on nftables 1.0.9/24.04; the sandboxed read and the
      bootcmd unit need systemd as PID 1 and move to Phase 4 and the rehearsal ORD line) Throwaway spike in a local `ubuntu:24.04` systemd container: the printed connector row,
      `systemctl is-active` and a verdict-file read under the heartbeat's sandbox, the unit that runs
      bootcmd; findings to the PR body
- [x] 0.1 RED: write `bastion-hostkey-proof.suite.sh` and `bastion-hostkey-proof-parity.suite.sh`
      against an absent script; run detached, read the rc files (non-zero, extraction-guard message)
- [x] 0.2 Write `apps/web-platform/infra/bastion-hostkey-proof.sh` (function at column 0,
      `bastion_proof`, `bastion_gate` with path arguments, `$1` dispatch, fixed production paths,
      `install -d /run/soleur`, pinned `PATH`, exact input-hook header line, line-not-substring match)
- [x] 0.3 Mutation suite rows: Guard 1 rows 1-6, `sshd_t_failed`, gate rows (`not_armed`,
      `chain_absent`, `chain_not_drop`, `connector_row_absent`, `gate_env_invalid`, line-not-substring must-FAILs, real nft capture fixture, pass, second-member, verdict written
      with `/run/soleur` absent)
- [x] 0.4 Parity suite rows: Guard 2 rows 1-5, the indent must-PASS
- [x] 0.5 GREEN: both suites exit 0 (detached, rc files); shellcheck clean; `bastion.test.sh` (this
      branch and PR A's head, read-only) and `web-hosts-generic.test.sh` green with the files tracked
- [x] 0.6 Confirm no file in `gh pr view 13376 --json files` is in B's diff (only the discoverability baseline, by design)

## Phase 1: After #13376 and #13414 merge

- [x] 1.1 Rebase onto `origin/main` (done as `git merge origin/main`, fb6da5e709: the branch already carried a pushed merge commit, so a rebase would rewrite pushed history)
- [x] 1.2 `git mv` both suites to `*.test.sh`; `git add`; regenerate the infra shard manifest
- [x] 1.2b `scripts/lib/test-affected-paths.sh`: git-data template → parity suite edge (plus the mutation suite's fixture-directory edge)
- [x] 1.2c (109, at the merge with main at 5caba973cf) Bump `BASELINE_DECLARED_PROBES` (+1 over main after PR A, which bumps the same line) in
      `plugins/soleur/test/preflight-discoverability-test.test.ts`; G1 row green
- [x] 1.3 Corpus weight budget, orphan-suite lint and `run-registered-suites.sh --list` green (2026-12-05, rc 0 each; proof suite 53/53, parity 9/9). The manifest regenerates only after the rename is committed: the enumerator reads tracked files

## Phase 2: Template and Terraform inputs

- [x] 2.1 `bastion.tf` locals and template inputs (jump targets, source address, PermitOpen string, (d69ab0c889; tftest 5/5, the list asserts compare through jsonencode)
      jump set, CI pubkey, raw proof script) and the precondition; `tests/bastion-jump-locals.tftest.hcl`;
      `bastion-jump-inputs.lock`
- [x] 2.2 `bastion-cloud-init.yml`: bootcmd (records ssh.socket state), users, `02-jump.conf`, the (d69ab0c889)
      root-owned jump key with `from=`, ssh drop-in (gate on start and reload, `ExecStopPost` pkill),
      pin file, gate env, baseline input and output rows, stages `ssh_hostkey` and `ssh_listen`,
      `on_err` order (`|| :`, pkill before flush)
- [x] 2.3 `tests/scripts/lib/bastion-resources.txt` note for `tls_private_key.ci_ssh`; `ci-ssh-key.tf` (d69ab0c889)
      rotation note
- [x] 2.4 Measure raw and stored user_data bytes (AB-2) (raw 56,892 B, stored 24,456 B, cap 32,768 B, 8,312 B headroom; size bracket re-based to 25,000/21,500 on the model's 23,488 B)

## Phase 3: Lint, unit suite, rehearsal

- [x] 3.1 `lib/bastion-lint.py` arms (Guards 1, 3, 4) with RED rows in `bastion.test.sh` first (d69ab0c889; bastion.test.sh 362/362 then, 388/388 with phase 4)
- [x] 3.2 Rehearsal rows B1, B1-C, ORD, HK, RL, RB (with egress failing), RB-G, RB-M (one container), F1,
      SL, B2, JF
- [x] 3.3 Re-measure rehearsal wall time and boot budget

## Phase 4: Heartbeat

- [x] 4.1 `bastion-heartbeat.sh` ssh arms (F1, `activating` reports nothing, `ssh_down_<Result>`, (61727431f4; 19 rows, 7 mutants; exit 108 for activating/reloading)
      first-line/regular-file verdict read, `ssh_gate_invalid`) and HEARTBEAT rows

## Phase 5: Budget, ledger, C4

- [ ] 5.1 AB-2 bytes and headroom in the PR body
- [x] 5.2 Ledger row `bastion.baked_credentials_on_host`; `lint-encryption-posture.py` green
- [ ] 5.3 `model.c4` texts, regenerate `model.likec4.json`, C4 tests green

## Phase 6: ADR addendum and runbook

- [x] 6.1 ADR-327 addendum (P1-P6, F1-F4, B-9 amendment, AB-1, residuals)
- [x] 6.2 `bastion-host.md` sshd lines, new not-ready stages, heartbeat reasons

## Before ready

- [ ] 7.1 CPO conditions C2-C4 (erasure-path claim checked, user-impact-reviewer resolved, CLO answer)
- [ ] 7.2 PR body lists open merge preconditions; no auto-merge

## Merge and post-merge (owner's typed go naming each exact command)

- [ ] 8.1 Every `## Operator Holds` precondition true; re-read by verdict line not before
      2026-12-16T01:41:49Z
- [ ] 8.2 Merge `gh pr merge 13428 --squash` (owner's go)
- [ ] 8.3 Replace `plan_only=true`, then real (owner's go each); boot-verify READY within 30 min;
      monitor `paused=false status=up`; record on #12867
