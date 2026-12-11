# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13771-hybrid-pq-ssh-kex/knowledge-base/project/plans/2026-12-11-feat-hybrid-pq-ssh-kex-preference-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13771-hybrid-pq-ssh-kex-20261211T112334Z
- cto_spawns=1

### Errors
None

### Decisions
- Server `KexAlgorithms` & Scope Boundary (CTO T1a/T1b): Pin uniform hybrid-PQ-first + EC classical fallback in `01-hardening.conf` across `bastion-cloud-init.yml`, `cloud-init-git-data.yml`, and `cloud-init.yml` (updating `HARDENING_TEXT` in `bastion-lint.py`); exclude `cloud-init-registry.yml` and `cloud-init-inngest.yml` (deferred to Wave 3.1 `#13777`).
- OpenSSH 9.6p1 vs 10.0p2 Client Compatibility (CTO T2/T3 + F3): Lazily filter `KexAlgorithms` against `ssh -Q kex` in `git-auth.ts` (with unified `reportSilentFallback` Sentry mirroring + module caching and narrow `["-Q", "kex"]` exemption in `git-data-ssh-connect-bound.test.ts`) and `write-ssh-config.sh` (fail-closed `kex_pq_unavailable`); 1-line static hybrid-PQ option in `git-data-container-probe.sh`.
- On-Host KEX Proof & Anti-Spoof Live Telemetry (CTO T3/T4): Preserve byte-identical `bastion_hostkey_proof`/`git_data_hostkey_proof` parity, add sibling `bastion_kex_proof` (`kex_not_pq` rc=1), add warning-level `^kexalgorithms ` check in `cloud-init-git-data.yml`, and extract observational `JUMP_DIAL_KEX` in `scripts/lib/jump-dial.sh` via single `LC_ALL=C awk` pass stopping at first exact host-key anchor.
- 3-Tier Rehearsal Verification (CTO T5 + F1/F2): Real `ubuntu:24.04` `sshd` hybrid-PQ + classical `curve25519-sha256` handshakes in `bastion-runcmd-rehearsal.test.sh` (`ckex()`), real `sshd -t`/`-T` for `git-data` + `web` templates in `git-data-runcmd-rehearsal.test.sh` Arm S1, and Guard 1 static contract + mutation matrix in `plugins/soleur/test/cloud-init-user-data-size.test.ts` (`MIN_FIRING_SUITES: 79 -> 80`).
- Honest ADR-343 C1 Ledger Promotion & Proof Boundary (CTO T6 + Post-Plan CTO Ruling): Keep all 5 `#13771` SSH rows at `classical-exception` and `disclosed_as: "not-publicly-claimed"` pre-merge, ship notify-only `scripts/followthroughs/ssh-pq-kex-13771.sh` (`secrets=GH_TOKEN`), promote only `conn[9]`/`conn[11]`/`conn[12]` to `hybrid-sntrup` post-replace, and keep `conn[14]`/`conn[15]` at `classical-exception` (retargeting `tracking_issue` to `#12867`) until J-b wire-verifies `holder=bastion`.

### Components Invoked
- Skills: `soleur:plan`, `soleur:plan-review`, `soleur:deepen-plan`, `soleur:gdpr-gate`, `soleur:typescript-node`, `soleur:nextjs-react`
- Agents: `Fleet & Infra Researcher`, `SSH Client & Ledger Researcher`, `Learnings Researcher`, `soleur:engineering:cto`, `soleur:product:cpo`, `soleur:legal:clo`, `soleur:engineering:infra:terraform-architect`, `soleur:product:spec-flow-analyzer`, `soleur:engineering:review:code-simplicity-reviewer`, `soleur:engineering:review:typescript-reviewer`, `soleur:engineering:review:architecture-strategist`, `soleur:engineering:review:security-sentinel`, `soleur:engineering:review:test-design-reviewer`, `soleur:engineering:review:observability-coverage-reviewer`

## Operator Constraints

- constraint: Rely on CI for heavy local mutation batteries when the host is contended.
