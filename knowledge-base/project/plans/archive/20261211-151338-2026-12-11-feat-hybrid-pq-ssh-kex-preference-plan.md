---
title: "feat(pqc): enforce hybrid post-quantum SSH KEX preference (sntrup761x25519) across bastion, git-data, web hosts, git-auth, and CI bridges"
type: feat
date: 2026-12-11
slug: feat-hybrid-pq-ssh-kex-preference
branch: feat-one-shot-13771-hybrid-pq-ssh-kex
issue: 13771
closes: 13771
priority: p2-medium
domain: engineering
brand_survival_threshold: "single-user incident"
requires_cpo_signoff: true
lane: cross-domain
---

# feat(pqc): enforce hybrid post-quantum SSH KEX preference (sntrup761x25519) across bastion, git-data, web hosts, git-auth, and CI bridges

## Enhancement Summary

**Deepened on:** 2026-12-11  
**Review & Verification Passes:** CTO (T1a–T6 binding rulings), CPO (Phase 2.5 `single-user incident` sign-off), CLO + advisory `soleur:gdpr-gate` (Phase 2.5 / 2.7), Terraform IaC Architect (Phase 2.8), SpecFlow Edge-Case Analyzer (Phase 3), Code Simplicity Reviewer (`plan-review`), TypeScript Reviewer (`plan-review`), Architecture Strategist + Security Sentinel + Verify-the-Negative Pass (`deepen-plan` §4.45), and Test-Design + Observability Coverage Reviewer + Network-Outage Deep-Dive (`deepen-plan` §4.5 / §5).

**Key Improvements Folded Into This Deepened Plan:**
1. **Closed banner-replay spoof & ProxyJump misattribution in `scripts/lib/jump-dial.sh` (Security High):** Scoped `JUMP_DIAL_KEX` extraction to a single `LC_ALL=C awk` pass stopping at the **first** exact match of `debug1: Host '<hka>' is known and matches the <ALG> host key.` (blocking forged banner replays), resetting `kex` on prior jump-hop lines when `pj != ""`, and returning `unknown` whenever `found != 1` (eliminating jump-hop KEX leakage onto failed targets).
2. **Closed timestamp race, deploy-wedge bug, and `plan_only=true` / spoofing gaps in `scripts/followthroughs/ssh-pq-kex-13771.sh` (Security High + Simplicity F4):** Checked `web-platform-release.yml` and `bastion_host_replace` independently (`>= SOLEUR_FT_EARLIEST`), required `jump_probe.created_at > max(web2_job.completed_at, gitdata_job.completed_at)` (preventing both mid-replace probe races and routine-deploy `NOT YET` wedges), added client-side `head_branch`/`head_repository`/`event` checks + `"Load the rotated git-data pin (same-version redeploy)"` step check + anchored `^[0-9TZ:.-]+ replace applied: web-2\.` check + `#7797` xtrace prologue before `trap` + strict `gh` PATH-fake argv-selector refusal (`exit 64`).
3. **Corrected Vector-less host observability citations (Observability P1):** Verified `bastion` and `git-data` do **not** run Vector (`cloud-init-git-data.yml:652-655`); scoped `Layer 3 vector` journald CRIT+ to `web-2` only and cited `Layer 6 workflow run log` (`::error::`) + `bastion-heartbeat.sh` + direct HTTPS `bastion-emit`/`git-data-emit` for `bastion` and `git-data`.
4. **Hardened `apps/web-platform/server/git-auth.ts` & `bastion-hostkey-proof.sh` (TypeScript + Security):** Imported `reportSilentFallback` via `./observability`, evaluated `resolveSshKexAlgorithms()` lazily **after** `GIT_DATA_HOST_KEY_PIN_RE` rejection, unified all 3 fallback paths (`probe_threw`, `empty_output`, `no_hybrid_pq`) to mirror once to Sentry and cache on fallback, added `vi.doUnmock("../server/observability")` in `git-auth.test.ts` `afterEach`, tightened `git-data-ssh-connect-bound.test.ts` `sshSites()` exemption with quote backreferences + positive/negative planted tests, and added `LC_ALL=C; export LC_ALL; unset GREP_OPTIONS` + single `awk` `NF == 2` check in `bastion-hostkey-proof.sh`.
5. **Eliminated ~530 LOC of duplicate harness scaffolding (Simplicity F1, F2, F3 + Test-Design P1):** Folded Guard 1's static `01-hardening.conf` contract + mutation matrix into existing `plugins/soleur/test/cloud-init-user-data-size.test.ts` (`MIN_FIRING_SUITES: 79 -> 80`); ran live `ubuntu:24.04` `sshd` hybrid-PQ + classical `curve25519-sha256` handshakes ONLY in `bastion-runcmd-rehearsal.test.sh` via a dedicated `ckex()` helper (`-o LogLevel=DEBUG1`, zero `tgt=1` breakage, lockstep `ROW_CASES[B1]: 43 -> 46`, `ROW_CASES[B1-C]: 18 -> 19`, `MIN_CASES: 238 -> 242`) while keeping `git-data-runcmd-rehearsal.test.sh` Arm S1 cleanly at `sshd -t`/`-T`; flattened `git-data-container-probe.sh` to a 1-line static `-o KexAlgorithms=...` flag (zero `CP_INNER=hang` / restricted-`PATH` traps); and removed ambient host-contention wording from Acceptance Criteria (`cq-ac-must-not-depend-on-concurrent-sessions`).
6. **Added `## Downtime & Cutover` (`deepen-plan` §4.55) & verified all factual citations:** Corrected `cloud-init-inngest.yml` headroom (`21,876 B`, `cloud-init-user-data-size.test.ts:282`; exclusion stands on ForceNew `user_data` + sole-dependency blast radius), `bastion.test.sh:1662,1981`, `next ~16.4.6` / `react ^19.1.0` / ESLint-only toolchain, and honest per-row `ADR-343` C1 evidence boundaries.

---

> **Note:** Spec lacks branch-local `spec.md` `lane:` — defaulted to `cross-domain` (TR2 fail-closed, matching Epic `#13780` brainstorm `lane: cross-domain`).

## Overview

Enforce explicit hybrid-post-quantum-first OpenSSH `KexAlgorithms` configuration across Soleur's in-scope Hetzner fleet `01-hardening.conf` cloud-init templates (`bastion-cloud-init.yml`, `cloud-init-git-data.yml`, `cloud-init.yml`), application SSH transport (`apps/web-platform/server/git-auth.ts` and `apps/web-platform/infra/git-data-container-probe.sh`), and CI SSH bridge (`.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh` + `action.yml` + `scripts/lib/jump-dial.sh` + `apps/web-platform/infra/scripts/jump-dial-probe.sh`), governed by Epic `#13780` (Wave 1.4) and `ADR-343`:

1. **Server `01-hardening.conf` templates (`bastion`, `git-data`, `web`):** Pin the uniform directive `KexAlgorithms sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org,ecdh-sha2-nistp256,ecdh-sha2-nistp384,ecdh-sha2-nistp521` (omitting legacy FFDHE `diffie-hellman-group-*` to shrink attack surface and conserve Hetzner `user_data` bytes, retaining elliptic-curve classical fallback for Terraform `1.10.5` Go `golang.org/x/crypto/ssh` compatibility per `ADR-343` §1/§4), update `HARDENING_TEXT` in `apps/web-platform/infra/lib/bastion-lint.py`, and keep `cloud-init-registry.yml` and `cloud-init-inngest.yml` out of scope (deferred to Wave 3.1 `#13777`, CTO Ruling T1b).
2. **Application & on-container SSH clients (`git-auth.ts` & `git-data-container-probe.sh`):** In `git-auth.ts`, lazily filter `["mlkem768x25519-sha256", "sntrup761x25519-sha512", "sntrup761x25519-sha512@openssh.com", "curve25519-sha256", "curve25519-sha256@libssh.org"]` against module-cached `execFileSync("ssh", ["-Q", "kex"])` (with unified OpenSSH-9.6+-safe fallback mirrored via `reportSilentFallback`) so the Debian 13 Trixie OpenSSH `10.0p2` container advertises `mlkem768x25519-sha256` first while Ubuntu `24.04` OpenSSH `9.6p1` CI runners running real `ssh -G` tests never crash with `Bad SSH2 KexAlgorithms`; in `git-data-container-probe.sh`, pass the static OpenSSH-9.6+-and-10.0p2-compatible `-o KexAlgorithms=sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org` option (CTO Ruling T2, Simplicity F3).
3. **CI SSH bridge & live KEX observability (`write-ssh-config.sh`, `action.yml`, `jump-dial.sh`, `jump-dial-probe.sh`):** Emit `ssh -Q kex`-filtered `KexAlgorithms` (failing closed `kex_pq_unavailable` if zero hybrid-PQ algorithms exist) in both `common()` and `Host *`; extract `JUMP_DIAL_KEX` in a single `LC_ALL=C awk` pass stopping at the **first** exact anchor `debug1: Host '<hka>' is known and matches the <ALG> host key.` (blocking remote `SSH_MSG_USERAUTH_BANNER` replay spoofing and ProxyJump jump-hop leakage); emit observational `kex=<alg>` in `action.yml` Step 7 (before `jump_up_stderr=`) and `SOLEUR_JUMP_DIAL` output (CTO Ruling T3, Security Finding 1).
4. **On-host KEX proofs & multi-caller container rehearsals (`bastion-hostkey-proof.sh`, `cloud-init-git-data.yml`, `bastion-runcmd-rehearsal.test.sh`, `git-data-runcmd-rehearsal.test.sh`, `cloud-init-user-data-size.test.ts`):** Add sibling `bastion_kex_proof` (`kex_not_pq` rc=1, single `LC_ALL=C awk` pass) inside `bastion_proof` while preserving byte-identical `bastion_hostkey_proof` / `git_data_hostkey_proof` parity; add a warning-level `^kexalgorithms ` check against `$_sshd_T_dump` inside `cloud-init-git-data.yml`'s `_sshd_absent` block (zero new fatal emits, preserving Arm S2(f)); prove real `ubuntu:24.04` `sshd` hybrid-PQ negotiation AND classical `curve25519-sha256` compatibility in `bastion-runcmd-rehearsal.test.sh`, real `sshd -t`/`-T` for `git-data` and `web` templates in `git-data-runcmd-rehearsal.test.sh` Arm S1, and static template invariants + mutation matrix inside `plugins/soleur/test/cloud-init-user-data-size.test.ts` (CTO Rulings T4/T5, Simplicity F1/F2).
5. **Honest ADR-343 C1 ledger grading & immutable cattle rollout (`scripts/encryption-posture-ledger.json`, `scripts/followthroughs/ssh-pq-kex-13771.sh`):** Keep all 5 `#13771`-tracked SSH rows at `pqc_kex: "classical-exception"` and `disclosed_as: "not-publicly-claimed"` pre-merge (updating `enforced_at` and `pqc_evidence`, keeping Terraform Go SSH `conn[10]` `vendor-blocked`), sequence immutable cattle replaces (`web-platform-release.yml` → `bastion-host-replace` → `web-host-replace` `web-2` → `git-data-rung2-rehearsal.yml` + evidence PR → `git-data-host-replace` → `jump-dial-probe.yml`, excluding LUKS-pinned `web-1` per Scope #4), and gate the follow-up `hybrid-sntrup` ledger promotion PR on notify-only `scripts/followthroughs/ssh-pq-kex-13771.sh` exiting `5` (`VERIFIED_READY_FOR_LEDGER_FLIP`) (CTO Ruling T6, Security Finding 2, Simplicity F4).

---

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present; `next ~16.4.6`, `react ^19.1.0`, App Router — zero routes/components/Server Functions touched; ESLint-only via `eslint.config.mjs`)

---

## Research Reconciliation — Spec vs. Codebase

Empirical inspection of the live worktree, real OpenSSH CLI behavior, Hetzner cloud-init tests, and CI workflows surfaced six concrete divergences from the `#13771` issue draft:

| Issue `#13771` Assumption | Empirical Codebase Reality (Verified 2026-12-11) | Resolution in This Plan |
|---|---|---|
| Hardcode `mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com` in `git-auth.ts` (`PINNED_HOST_KEY_OPTS`) and `cf-tunnel-ssh-bridge` | Verified with real `ssh -G`: OpenSSH **fatally exits `255`** (`Bad SSH2 KexAlgorithms`) on ANY unknown algorithm name (even with `^` or `+`). Both CI runners (`ubuntu-24.04`, `OpenSSH_9.6p1`) AND all 6 Hetzner hosts lack `mlkem768x25519-sha256`, and `apps/web-platform/test/git-auth.test.ts:854` + `git-data-ssh-connect-bound.test.ts:114` + `write-ssh-config.test.sh` run real `ssh -G` on CI runners. Meanwhile the production container (`node:24-trixie-slim`, OpenSSH `10.0p2`) supports `mlkem768x25519-sha256`. | Filter `["mlkem768x25519-sha256", "sntrup761x25519-sha512", "sntrup761x25519-sha512@openssh.com", "curve25519-sha256", "curve25519-sha256@libssh.org"]` against local `ssh -Q kex` in `git-auth.ts` and `write-ssh-config.sh` (CTO Rulings T2, T3). |
| Verify all callers (bash `ssh`, Terraform Go SSH, container `git-auth.ts`) in `rung2-rehearsal` | `apps/web-platform/infra/rung2-rehearsal/rehearsal.tf:29,133-146` uses a deny-all firewall, zero private network, and zero SSH clients (*"nothing in this route SSHes to the rehearsal host"*). It validates only on-host `cloud-init-git-data.yml` `STAGE=sshd_config` (`sshd -t`/`-T`) on live Hetzner; editing `cloud-init-git-data.yml` changes `RUNG2_TEMPLATE_SHA256` and re-holds `git_data_rung2_rehearsal_gate`. | Use 3-tier verification (CTO Ruling T5, Simplicity F2): (1) real `ubuntu:24.04` `sshd` container rehearsals (`bastion-runcmd-rehearsal.test.sh` live hybrid-PQ + classical `curve25519-sha256` handshakes via `ckex()`, plus `git-data-runcmd-rehearsal.test.sh` Arm S1 real `sshd -t`/`-T` over `git-data` + `web` `01-hardening.conf`); (2) hermetic unit/static guards; (3) post-merge `git-data-rung2-rehearsal.yml` + evidence PR + live `jump-dial-probe.yml`. |
| Add a negotiated-KEX assertion to `bastion-hostkey-proof.sh` | `apps/web-platform/infra/bastion-hostkey-proof.sh` is a local POSIX `dash` `sshd -T` validator (`proof`/`gate`) — it never opens network SSH connections, and `bastion-hostkey-proof-parity.test.sh` pins `bastion_hostkey_proof` byte-for-byte against `git_data_hostkey_proof` in `cloud-init-git-data.yml`. | Keep `bastion_hostkey_proof` / `git_data_hostkey_proof` byte-identical; add sibling `bastion_kex_proof` (`kex_not_pq` rc=1) inside `bastion_proof` (enforced by both `proof` and `gate`), plus a warning check in `cloud-init-git-data.yml`'s `_sshd_absent` block; measure live negotiated KEX in `scripts/lib/jump-dial.sh` / `jump-dial-probe.sh` + `bastion-runcmd-rehearsal.test.sh` (CTO Rulings T3, T4). |
| Only 3 `01-hardening.conf` cloud-init files exist | Five cloud-init templates carry `01-hardening.conf` (`bastion-cloud-init.yml`, `cloud-init-git-data.yml`, `cloud-init.yml`, `cloud-init-inngest.yml`, `cloud-init-registry.yml`). Editing `cloud-init-registry.yml` auto-dispatches an un-gated live `registry-host-replace` on merge (`.github/workflows/registry-host-replace-dispatch.yml:26-37`); `cloud-init-inngest.yml` carries ForceNew `user_data` on the sole scheduler (`inngest-host.tf:507`, `21,876 B` headroom at `cloud-init-user-data-size.test.ts:282`). | Edit only the 3 in-scope templates (`bastion-cloud-init.yml`, `cloud-init-git-data.yml`, `cloud-init.yml`); explicitly exclude `cloud-init-registry.yml` and `cloud-init-inngest.yml` and record both on Wave 3.1 `#13777` (CTO Ruling T1b). |
| Record negotiated hybrid PQ KEX in `scripts/encryption-posture-ledger.json` in this PR | Under `ADR-343` C1 (anti-self-certification, matching `#13769` and `#13770` PR `#13910` → `#13938`), flipping `pqc_kex` from `classical-exception` to `hybrid-sntrup` cannot happen in the same PR before live cattle host replaces and live `jump-dial-probe.yml` proof run on `main`. | Keep all 5 `#13771` rows at `classical-exception` + `disclosed_as: "not-publicly-claimed"` pre-merge (updating `enforced_at` + `pqc_evidence`, keeping `conn[10]` `vendor-blocked`), ship notify-only `scripts/followthroughs/ssh-pq-kex-13771.sh`, and promote to `hybrid-sntrup` in a follow-up PR after exit `5` (`VERIFIED_READY_FOR_LEDGER_FLIP`) (CTO Ruling T6a). |
| Only `server/git-auth.ts` dials `git-data` from inside the app container | `apps/web-platform/infra/git-data-container-probe.sh:135-141` also runs inside the app container (`docker exec -u 1001:1001`) dialing `git-data` with `-F /dev/null` and explicit `-o` flags, and `git-data-cutover-access.test.sh` tests it under restricted `PATH="$CP_NOKG"` (`CPX13..18`) and `CP_INNER=hang` (`CPX4`). | Add a 1-line static `-o KexAlgorithms=sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org` option to `git-data-container-probe.sh` (valid on OpenSSH `9.6p1` and `10.0p2`, zero extra subprocesses) and update `CPX1` anchored regex in `git-data-cutover-access.test.sh:3281` (CTO T2b, Simplicity F3). |

---

## Research Insights

### Premise Validation (Live Verified 2026-12-11)
- **Cited issues & prior Wave 1 PRs:** `#13771` (OPEN), Epic `#13780` (OPEN), blocker `#13767` (CLOSED by PR `#13766`), `#13769` (CLOSED by PR `#13836`, merged `2026-12-10`, shipping `node:24-trixie-slim` with OpenSSH `10.0p2` + build-time `mlkem768x25519-sha256` floor), `#13770` (CLOSED via PRs `#13910`, `#13934`, `#13938` with `web-2` live-verified `pq_strict`).
- **Collision pre-check:** `collision-precheck.sh 13771` returned only PR `#13965`, which is this branch's own draft PR (`headRefName: feat-one-shot-13771-hybrid-pq-ssh-kex`). Zero foreign collisions.
- **Open code-review overlap:** Queried `gh issue list --label code-review --state open --limit 200` against all target files — zero overlapping open code-review issues.
- **OpenSSH `KexAlgorithms` behavior:** Verified locally on `OpenSSH_10.6p2` (`ssh -G -o KexAlgorithms=fake-kex-999,sntrup761x25519-sha512@openssh.com localhost` and `^fake-kex-999` both exit `255` with `Bad SSH2 KexAlgorithms`; `ssh -G` prints lowercase `kexalgorithms ...`).
- **Baseline checks verified GREEN on clean worktree:**
  - `python3 scripts/lint-encryption-posture.py --repo-sweep`: `26 stores, 26 connections, 0 unledgered, 0 failing checks -> PASS` (`1.48s`).
  - `bash plugins/soleur/test/c4-count-parity.test.sh`: `13 passed, 0 failed`.
  - `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts`: `88 pass, 0 fail`.
  - Recent live `jump-dial-probe.yml` run `48425384220` (`2026-12-09T22:56:02Z`, `main`): `conclusion: success`.

### Property List & Cut List (Phase 0.6b Mechanism Minimality)
- **Property List:**
  1. `bastion`, `git-data`, and `web` cloud-init `01-hardening.conf` drop-ins explicitly prefer `sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com` ahead of elliptic-curve classical fallback (`curve25519-sha256,curve25519-sha256@libssh.org,ecdh-sha2-nistp256,ecdh-sha2-nistp384,ecdh-sha2-nistp521`), pass real Ubuntu `24.04` `sshd -t`/`-T`, and remain within Hetzner `user_data` size budgets.
  2. Container SSH clients (`apps/web-platform/server/git-auth.ts` and `apps/web-platform/infra/git-data-container-probe.sh`) prefer hybrid PQ KEX (`git-auth.ts` preferring `mlkem768x25519-sha256` when supported by local `ssh -Q kex`, then `sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com`, then classical `curve25519-sha256` fallback; `git-data-container-probe.sh` pinning static `sntrup761x25519-sha512,...`), without crashing `ssh -G` on Ubuntu `24.04` CI runners.
  3. CI bridge `ssh_config` (`.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh`) prefers hybrid PQ KEX filtered via `ssh -Q kex` (failing closed `kex_pq_unavailable` if zero hybrid-PQ algorithms are supported) in both `common()` and `Host *`, and `scripts/lib/jump-dial.sh` / `action.yml` / `jump-dial-probe.sh` emit observational negotiated `kex=<alg>` scoped strictly before the first host-key verification anchor (blocking userauth-banner replay spoofing and ProxyJump jump-hop misattribution).
  4. On-host `bastion-hostkey-proof.sh` enforces hybrid-PQ-first `KexAlgorithms` in `sshd -T` (`bastion_kex_proof` → `kex_not_pq` rc=1) without breaking `bastion_hostkey_proof` / `git_data_hostkey_proof` byte parity, and `cloud-init-git-data.yml` warns on shadowed `kexalgorithms` in `_sshd_absent` without adding a 4th fatal emit.
  5. Real `ubuntu:24.04` `sshd` rehearsals prove both hybrid-PQ OpenSSH negotiation and classical (`curve25519-sha256`) fallback compatibility; static/unit guards prevent regression; and `scripts/encryption-posture-ledger.json` + notify-only `scripts/followthroughs/ssh-pq-kex-13771.sh` honor `ADR-343` C1 two-step honest promotion.
- **Cut List (removed pre-design and during plan-review simplification):**
  - **SSH clients inside `rung2-rehearsal/rehearsal.tf`:** Cut — `rehearsal.tf` has deny-all firewall & no private net by design; covered by `bastion-runcmd-rehearsal.test.sh` + `git-data-runcmd-rehearsal.test.sh` Arm S1 + live `jump-dial-probe.yml`.
  - **Separate `03-pqc-kex.conf` drop-in file:** Cut — rejected by `bastion-lint.py:413-417` closed `/etc/ssh/` allowlist and OpenSSH first-match-wins precedence (`2026-03-19` learning); `01-hardening.conf` already owns `sshd` hardening.
  - **Editing `cloud-init-registry.yml` / `cloud-init-inngest.yml`:** Cut (CTO T1b) — un-gated prod registry auto-replace + ForceNew sole-scheduler churn; deferred to W3.1 `#13777`.
  - **New GitHub Actions workflow for live SSH KEX probing:** Cut — `.github/workflows/jump-dial-probe.yml` + `scripts/lib/jump-dial.sh` already run `ssh -v` against `jump`, `web-2`, and `git-data`.
  - **Standalone `plugins/soleur/test/ssh-pq-kex-guard.test.sh` scraper (Simplicity F1):** Cut — every client/bastion file already has a promoted runtime test suite (`bastion-lint.py`, `bastion-hostkey-proof.test.sh`, `git-auth.test.ts`, `write-ssh-config.test.sh`, `git-data-cutover-access.test.sh`); folded Guard 1's static `01-hardening.conf` contract + mutation matrix directly into existing `plugins/soleur/test/cloud-init-user-data-size.test.ts` (saves ~450 LOC).
  - **Ad-hoc `sshd -D` daemon harness inside `git-data-runcmd-rehearsal.test.sh` Arm S1 (Simplicity F2):** Cut — `bastion-runcmd-rehearsal.test.sh` already boots a real listening `ubuntu:24.04` `sshd` and dials it with `ssh`; Arm S1 stays cleanly at `sshd -t`/`-T`.
  - **Dynamic `timeout 2 ssh -Q kex` resolver inside `git-data-container-probe.sh` (Simplicity F3):** Cut — replaced with a 1-line static `-o KexAlgorithms=...` option valid on OpenSSH `9.6p1` and `10.0p2`.

### Key Institutional Learnings Applied
- `2026-11-08-a-merge-that-edits-registry-cloud-init-auto-replaces-the-registry-host...`: never edit `cloud-init-registry.yml` without explicit prod registry replace authorization.
- `2026-07-07-immutable-redeploy.md`: never patch `01-hardening.conf` via SSH; replace cattle hosts via Terraform `-replace` + dependent `-target` attachments after stock preflight.
- `2026-03-19-openssh-first-match-wins-drop-in-precedence.md`: OpenSSH drop-ins are first-match-wins; place `KexAlgorithms` in `01-hardening.conf`, never `99-*.conf`.
- `2026-12-06-my-review-fix-turned-a-loud-failure-into-a-silent-retry.md`: bastion `/etc/ssh/` allowlist is closed (`01-hardening.conf`, `02-jump.conf`, jump ACL) and invalid `sshd` directives cause infinite `activating/auto-restart` loops.
- `2026-08-06-an-observability-plan-can-name-a-sink-the-code-cannot-reach.md`: verify every cited observability sink actually runs on the target host (`bastion` and `git-data` run NO Vector agent).
- `2026-07-30-four-ways-a-green-guard-asserted-nothing-rung2-route.md`: prevent prose-satisfaction, single-shape fixtures, absent/empty confusion, and unpinned caller bindings.
- `2026-12-08-encryption-posture-bind-mount-luks-and-one-hop-fixture-paths.md`: compose synthetic fixture paths via variables (`"$INFRA/..."`) to respect 1-hop KB consumer scanning.
- `2026-12-10-cloudflared-pq-timeout-and-followthrough-api-filters.md`: never place unclosed `<<TAG` literals in test comments (`guard-vacuity-floor`), pass server-side `branch=main&status=completed&created=%3E%3D...` filters in follow-throughs, and run `lint-shell-trace-credential-refusal.py`.

---

## Hypotheses

Network-outage and transport-path verification ordered strictly L3 → L7 before modifying SSH `KexAlgorithms` across Hetzner hosts and CI bridges (`hr-ssh-diagnosis-verify-firewall`; `SOLEUR_RULE_APPLIED rule=hr-ssh-diagnosis-verify-firewall`):

1. **L3 — Firewall allow-list (Hetzner firewalls & bastion nftables):**
   - *Verification (confirmed):* `apps/web-platform/infra/firewall.tf` (`hcloud_firewall.web`) admits TCP/22 only from `var.admin_ips`, while CI reaches `ssh.soleur.ai` via Cloudflare Tunnel (`web-2` connector → `10.0.1.10:22` over Hetzner private net `10.0.1.0/24`) and hops through `local.jump_holder = "web-1"` (`tunnel.tf:41`) to `web-2` and `git-data` (`10.0.1.20:22`). `bastion` (`bastion.tf`) admits TCP/22 strictly from the connector holder's private IP (`bastion-hostkey-proof.sh:74`). Changing `KexAlgorithms` operates entirely above L3/L4 TCP/22 and changes zero firewall rules. Verified live by `.github/workflows/jump-dial-probe.yml` run `48425384220` (`2026-12-09`, `conclusion: success`).
2. **L3 — DNS / routing:**
   - *Verification (confirmed):* `ssh.soleur.ai` resolves via Cloudflare Access TCP (`cloudflared access tcp` in `.github/actions/cf-tunnel-ssh-bridge/action.yml`, live-verified in `#13770` PR `#13910` and `jump-dial-probe.yml` run `48425384220`); internal hops (`10.0.1.10`, `10.0.1.20`, `bastion`, `web-2`) route over static Hetzner private subnet `10.0.1.0/24`. Opt-out of ad-hoc `traceroute`/`dig` is justified by live `jump-dial-probe.yml` run `48425384220` (`conclusion: success`) + `#13770` live `ssh.soleur.ai` TLS `X25519MLKEM768` probe (`2026-12-10`).
3. **L7 — TLS / proxy layer (`cloudflared access tcp` outer transport):**
   - *Verification (confirmed):* `ssh.soleur.ai` outer WebSocket TLS already negotiates `TLSv1.3` + `X25519MLKEM768` (`scripts/encryption-posture-ledger.json` `soleur_endpoints[ssh.soleur.ai]`, verified `2026-12-10` in `#13770`) and `web-2` `cloudflared` runs `PostQuantumStrict` (PR `#13938`, run `48635143036`). Note: `sntrup761x25519-sha512` SSH KEX increases `SSH_MSG_KEX_HYBRID_INIT` (~1.2 KB) over TCP/22 (stream-framed, unaffected by UDP PMTU).
4. **L7 — OpenSSH `sshd` & client KEX negotiation:**
   - *Baseline verification (confirmed — proactive hardening, not an active outage):* Live `.github/workflows/jump-dial-probe.yml` run `48425384220` (`2026-12-09`, `conclusion: success`) confirms live `sshd` accepting OpenSSH handshakes on `web-1`, `web-2`, and `git-data` today, and local `OpenSSH_10.6p2` `ssh -G` probes confirmed OpenSSH KEX syntax/rejection behavior.
   - *Hypothesis:* Setting `KexAlgorithms sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org,ecdh-sha2-nistp256,ecdh-sha2-nistp384,ecdh-sha2-nistp521` in `01-hardening.conf` passes Ubuntu `24.04` `OpenSSH_9.6p1` `sshd -t`/`-T`, negotiates `sntrup761x25519-sha512` (or `@openssh.com`) with `git-auth.ts`, `git-data-container-probe.sh`, and `cf-tunnel-ssh-bridge`, AND continues accepting Terraform `1.10.5` Go `crypto/ssh` classical `curve25519-sha256` / `ecdh-sha2-nistp*` connections on `web-1`/`web-2`.
   - *Verification:* Pre-merge via real `ubuntu:24.04` `sshd` container rehearsals (`bastion-runcmd-rehearsal.test.sh` + `git-data-runcmd-rehearsal.test.sh` Arm S1) and real `ssh -G` tests; post-merge via cattle host replaces + live `jump-dial-probe.yml` + `scripts/followthroughs/ssh-pq-kex-13771.sh`.

### Network-Outage Deep-Dive (§4.5 Summary)
- **L3 Firewall allow-list:** `verified` (`firewall.tf`, `tunnel.tf:41`, `bastion-hostkey-proof.sh:74`, live `jump-dial-probe.yml` run `48425384220`).
- **L3 DNS / routing:** `verified` (live `jump-dial-probe.yml` run `48425384220` + `#13770` live `ssh.soleur.ai` probe + static `10.0.1.0/24`).
- **L7 TLS / proxy:** `verified` (`soleur_endpoints[ssh.soleur.ai]` `X25519MLKEM768` + `web-2` `PostQuantumStrict` run `48635143036`).
- **L7 Application (`sshd` / client KEX):** `verified` baseline (`jump-dial-probe.yml` run `48425384220` + local `OpenSSH_10.6p2` `ssh -G`); target post-edit behavior verified pre-merge in real `ubuntu:24.04` `sshd` rehearsals and post-merge via `jump-dial-probe.yml`.

---

## Proposed Solution

### Binding Technical Rulings (CTO Agent, 2026-12-11)

All technical forks were delegated to `soleur:engineering:cto` (binding technical-ruling delegation) and persisted in [decision-challenges.md](file:///data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13771-hybrid-pq-ssh-kex/knowledge-base/project/specs/feat-one-shot-13771-hybrid-pq-ssh-kex/decision-challenges.md):

- **T1a — Server `KexAlgorithms` line:** `Ruled by CTO agent, 2026-12-11: Configure the identical directive KexAlgorithms sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org,ecdh-sha2-nistp256,ecdh-sha2-nistp384,ecdh-sha2-nistp521 in /etc/ssh/sshd_config.d/01-hardening.conf across bastion-cloud-init.yml, cloud-init-git-data.yml, and cloud-init.yml (placed immediately before PermitUserEnvironment no in bastion-cloud-init.yml, updating HARDENING_TEXT in apps/web-platform/infra/lib/bastion-lint.py in lockstep); omit legacy FFDHE and retain elliptic-curve classical fallback uniformly during Wave 1.`
- **T1b — Sibling cloud-init exclusion:** `Ruled by CTO agent, 2026-12-11: Explicitly keep both cloud-init-registry.yml and cloud-init-inngest.yml OUT of scope for #13771, deferring their explicit 01-hardening.conf KexAlgorithms pinning to Wave 3.1 (#13777) — avoids un-gated live registry-host-replace auto-dispatch and ForceNew sole-scheduler churn.`
- **T2 — `git-auth.ts` & `git-data-container-probe.sh`:** `Ruled by CTO agent, 2026-12-11: Filter ["mlkem768x25519-sha256", "sntrup761x25519-sha512", "sntrup761x25519-sha512@openssh.com", "curve25519-sha256", "curve25519-sha256@libssh.org"] lazily against module-cached execFileSync("ssh", ["-Q", "kex"]) in apps/web-platform/server/git-auth.ts (unified OpenSSH-9.6+-safe fallback + Sentry reportSilentFallback mirror; exempt ONLY literal ["-Q", "kex"] in git-data-ssh-connect-bound.test.ts with negative & positive planted tests), and pin hybrid-PQ-first KexAlgorithms on apps/web-platform/infra/git-data-container-probe.sh (flattened during plan-review simplification F3 to a 1-line static OpenSSH-9.6+-and-10.0p2-compatible -o KexAlgorithms=... option).`
- **T3 — CI bridge & live KEX logging:** `Ruled by CTO agent, 2026-12-11: Filter KexAlgorithms against ssh -Q kex in .github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh (fail closed die kex_pq_unavailable if zero hybrid-PQ algorithms exist) in both common() and Host *; parse JUMP_DIAL_KEX in scripts/lib/jump-dial.sh via a single LC_ALL=C awk pass stopping at the first exact anchored host-key match (resetting on jump-hop lines for ProxyJump targets, default unknown), emitting observational kex=<alg> in action.yml Step 7 (before jump_up_stderr=) and jump-dial-probe.sh (SOLEUR_JUMP_DIAL).`
- **T4 — `bastion-hostkey-proof.sh` & `cloud-init-git-data.yml` parity:** `Ruled by CTO agent, 2026-12-11: Keep bastion_hostkey_proof and git_data_hostkey_proof byte-identical; add sibling bastion_kex_proof (fail-closed kex_not_pq rc=1 via single LC_ALL=C awk pass requiring count == 1, NF == 2, and leading token sntrup761x25519-sha512, sntrup761x25519-sha512@openssh.com, or mlkem768x25519-sha256) called inside bastion_proof (suppressing duplicate ok stdout and preserving rc=2); on git-data, enforce fail-closed in git-data-runcmd-rehearsal.test.sh Arm S1 and add a single warning-level ^kexalgorithms check against $_sshd_T_dump inside cloud-init-git-data.yml's _sshd_absent block (zero new fatal emits).`
- **T5 — 3-tier verification matrix:** `Ruled by CTO agent, 2026-12-11 (refined by Simplicity F1/F2): Replace #13771's inaccurate rung2-rehearsal multi-caller assumption with (1) real ubuntu:24.04 sshd container rehearsals (bastion-runcmd-rehearsal.test.sh live hybrid-PQ + classical curve25519-sha256 handshakes via ckex(), plus git-data-runcmd-rehearsal.test.sh Arm S1 real sshd -t/-T over git-data + web templates); (2) hermetic unit/static guards including Guard 1 in plugins/soleur/test/cloud-init-user-data-size.test.ts; (3) post-merge git-data-rung2-rehearsal.yml + evidence PR and live jump-dial-probe.yml.`
- **T6 — Honest ledger grading & cattle replace sequencing:** `Ruled by CTO agent, 2026-12-11: Keep all 5 #13771 SSH rows at classical-exception and disclosed_as: "not-publicly-claimed" pre-merge; ship notify-only scripts/followthroughs/ssh-pq-kex-13771.sh (secrets=GH_TOKEN, never exit 0/1, exit 5 on VERIFIED_READY_FOR_LEDGER_FLIP or SSH_PQ_KEX_REGRESSION); sequence cattle replaces web-platform-release.yml -> bastion-host-replace -> web-host-replace (web-2) -> git-data-rung2-rehearsal.yml + evidence PR -> git-data-host-replace -> jump-dial-probe.yml (excluding web-1 per Scope #4), behind explicit operator authorization.`

---

## Technical Approach & Implementation Phases

> **Repo Meta-Guard Constraints (Mandatory Across All Phases):**
> 1. **Literal Ratchets (`apps/web-platform/infra/web-hosts-generic.test.sh`):** Enforces `IP_CEIL=289` (`10.0.1.10`) and `KEY_CEIL=419` (`"web-1"`) across non-markdown tracked files. Never add literal `10.0.1.10` or `"web-1"` in new/edited test fixtures (use `10.0.1.12` / `"web-3"`).
> 2. **`pipefail` SIGPIPE Ban (`.claude/hooks/grep-q-pipe-guard.test.sh`):** Never write `producer | grep -q` in any new or edited `.sh` / `.test.sh` file; use `grep -q ... <<<"$var"` (bash), file operands, `awk` reading to EOF, or `grep -cE ... >/dev/null` (POSIX `dash`).
> 3. **Phantom-Heredoc Trap (`scripts/guard-vacuity-floor.test.sh`):** Never write unclosed `<<TAG` tokens in comments or grep patterns inside `*.test.sh` files.
> 4. **Zero-Slack Deferred Floor (`scripts/guard-vacuity-floor.test.sh`):** `MAX_DEFERRED=47` (shrink-only). The sole new floor-bearing shell suite (`scripts/followthroughs/ssh-pq-kex-13771.test.sh`) lands in `COVERED_DIRS` with a canonical ADR-193 self-test, literal floor, and `PASS + FAIL == CASES` conservation, bumping `MIN_FIRING_SUITES` by `+1` (`79 -> 80`).
> 5. **No-TOFU Ledger & Action Pins (`tests/scripts/test-no-tofu-ssh.sh:185-191`):** Pins `scripts/encryption-posture-ledger.json|1|`, `action.yml|5|`, `jump-dial-probe.sh|1|`, and `git-data-container-probe.sh|1|` against `proxy(jump|command)`, `hostkeyalias[= ]+(web-1|web-2|bastion|git-data)`, and `-W`. Never introduce those literal tokens in edits to those files.
> 6. **Follow-Through Hygiene (`scripts/lint-followthrough-varq-ban.sh`, `lint-shell-trace-credential-refusal.py`, `followthrough-exec-bit`):** Zero `${VAR:?}`/`${VAR?}` on executable lines, zero `SENTRY_AUTH_TOKEN`, `#7797` xtrace refusal FIRST before `trap` (`GH_TOKEN`, `GH_ENTERPRISE_TOKEN`, `GITHUB_TOKEN`), and `chmod 0755` on `scripts/followthroughs/ssh-pq-kex-13771.sh`.
> 7. **One-Hop KB Fixture Paths (`scripts/test-affected-kb-consumers.test.sh`):** Never embed raw production repo paths inside synthetic fixture generators; compose via shell variables.
> 8. **Next.js / TypeScript Verification (`soleur:typescript-node`, `soleur:nextjs-react`):** `apps/web-platform` (`next ~16.4.6`, `react ^19.1.0`, App Router — zero routes/components/Server Functions touched; ESLint-only via `eslint.config.mjs`) must pass `npx next typegen && npx tsc --noEmit`, `vitest`, and `npx --no-install eslint server/git-auth.ts test/git-auth.test.ts test/git-data-ssh-connect-bound.test.ts`.

### Phase 1 — Fleet Server `01-hardening.conf`, On-Host KEX Proofs, Rehearsals & Static Guard
- **Files:** `apps/web-platform/infra/bastion-cloud-init.yml`, `apps/web-platform/infra/cloud-init-git-data.yml`, `apps/web-platform/infra/cloud-init.yml`, `apps/web-platform/infra/lib/bastion-lint.py`, `apps/web-platform/infra/bastion-hostkey-proof.sh`, `apps/web-platform/infra/bastion-hostkey-proof.test.sh`, `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`, `apps/web-platform/infra/git-data-runcmd-rehearsal.test.sh`, `plugins/soleur/test/cloud-init-user-data-size.test.ts`.
- **Implementation:**
  1. Add the exact single line (zero extra prose comments in `cloud-init.yml` to preserve byte budget; do not touch `--log-driver`, `--log-opt`, or `--restart` per PA-8 isolation):
     ```text
     KexAlgorithms sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org,ecdh-sha2-nistp256,ecdh-sha2-nistp384,ecdh-sha2-nistp521
     ```
     - In `bastion-cloud-init.yml`: immediately BEFORE `PermitUserEnvironment no` inside `/etc/ssh/sshd_config.d/01-hardening.conf` (preserving `bastion.test.sh:1662,1981` last-line anchors).
     - In `cloud-init-git-data.yml`: inside `/etc/ssh/sshd_config.d/01-hardening.conf` (keeping `MaxStartups`, `MaxSessions`, `ClientAliveInterval 60`, `AuthorizedKeysFile`, `HostKey`, and `permissions:` intact for `git-data-luks.test.sh` A24 and `git-data-ownership.test.sh` S2).
     - In `cloud-init.yml`: inside `/etc/ssh/sshd_config.d/01-hardening.conf` (keeping `- path:` first for `web-host-provisioner-parity-mutation.test.sh` M32).
  2. Update `HARDENING_TEXT` in `apps/web-platform/infra/lib/bastion-lint.py:377-379` byte-identically to match `bastion-cloud-init.yml`'s `01-hardening.conf`.
  3. In `apps/web-platform/infra/bastion-hostkey-proof.sh`:
     - Add `LC_ALL=C; export LC_ALL; unset GREP_OPTIONS` immediately after `export PATH` (lines 18–19, outside parity-checked `bastion_hostkey_proof()`, neutralizing `EnvironmentFile=-/etc/default/ssh` locale/grep injection).
     - Leave `bastion_hostkey_proof()` (lines 24–33) **byte-identical** (preserving `bastion-hostkey-proof-parity.test.sh`).
     - Add terse POSIX `dash` `bastion_kex_proof()` using a single `LC_ALL=C awk` invocation (zero `| grep -q`, handles `\r`, tabs/multi-space, mixed case, duplicate lines, empty value, and rejects `NF != 2` trailing garbage): require count of `^[[:space:]]*kexalgorithms([[:space:]]|$)` (case-insensitive) `== 1`, `NF == 2`, lowercase `$2`, split on `,`, accept ONLY exact first token `sntrup761x25519-sha512`, `sntrup761x25519-sha512@openssh.com`, or `mlkem768x25519-sha256` (printing `ok`, rc `0`), else print `kex_not_pq` and return `1`.
     - Update `bastion_proof()` so it captures hostkey result first (`_bp_hk=$(bastion_hostkey_proof "$_bp_dump" "$_bp_pin") || { _bp_rc=$?; echo "$_bp_hk"; return "$_bp_rc"; }`) — preserving `rc=2` (`ssh_keygen_absent`) and suppressing `ok` — and then executes `bastion_kex_proof "$_bp_dump"`, guaranteeing **single-word stdout** (`ok` | `hostkey_*` | `ssh_keygen_absent` | `kex_not_pq`) for both `proof` and `gate`.
  4. In `apps/web-platform/infra/bastion-hostkey-proof.test.sh`: update `$W/dump-good` (line 194) to include `kexalgorithms sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256\n`, add dedicated `KEX` + `WRAP` + `GATE` matrix rows (`kex_not_pq` on missing/duplicate/classical-first/prefix-spoof/trailing-garbage, pass on `sntrup761x25519-sha512`, `@openssh.com`, `mlkem768x25519-sha256`, mixed-case, hostkey-fails-before-kex precedence, `bastion_gate` writing single-word `kex_not_pq` to verdict file on refusal AND deleting stale `kex_not_pq` verdict file on subsequent pass), and bump its assertion floor.
  5. In `apps/web-platform/infra/cloud-init-git-data.yml` `STAGE=sshd_config` `_sshd_absent` block (lines 872–883): match against already-lowercased `$_sshd_T_dump` (NOT `$_sshd_T_raw`) using SIGPIPE-safe `printf '%s\n' "$_sshd_T_dump" | grep -cE '^kexalgorithms (sntrup761x25519-sha512(@openssh\.com)?|mlkem768x25519-sha256)(,|$)' >/dev/null || _sshd_absent="$${_sshd_absent}kexalgorithms hybrid-pq-first; "` (Terraform `$$` escaping; zero new fatal emits, preserving Arm S2(f) 3-fatal pin).
  6. In `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`:
     - In `healthy_rk()` (`line 2267`, shared by `assert_B1` and `assert_B1-C`), assert `sshd -T` reports `^kexalgorithms sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org,ecdh-sha2-nistp256,ecdh-sha2-nistp384,ecdh-sha2-nistp521$`.
     - Inside `jf.sh`, add a dedicated `ckex()` helper (NOT `c()`, which hardcodes `-o LogLevel=ERROR` before `"$@"`!) using `-o LogLevel=DEBUG1`, NO `-W`, dialing `soleur-jump@$B true` (zero connections to `tgt.py`, preserving all 9 `tgt=1` & `tgtlog` assertions!), running two probes: (a) default client → assert BOTH `debug1: kex: algorithm: sntrup761x25519-sha512` (or `@openssh.com`) AND `debug1: Authentication succeeded (publickey).`, and (b) classical-only client (`-o KexAlgorithms=curve25519-sha256`) → assert BOTH `debug1: kex: algorithm: curve25519-sha256` AND `debug1: Authentication succeeded (publickey).`.
     - Update coupled counters in lockstep: `ROW_CASES[B1]: 43 -> 46`, `ROW_CASES[B1-C]: 18 -> 19`, and `MIN_CASES: 238 -> 242` (updating line 2518 comment).
  7. In `apps/web-platform/infra/git-data-runcmd-rehearsal.test.sh` Arm S1 (inside the existing `_s1_run "$TMP/sshd-stage.sh"` healthy container, keeping `_r1p_spins -eq 6` and `_SKIP_CALL_SITES == 5` untouched, with ZERO ad-hoc `sshd -D` daemon scaffolding):
     - Assert `sshd -T` reports `^kexalgorithms sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,...` for `cloud-init-git-data.yml`'s `01-hardening.conf` AND validate `cloud-init.yml`'s `01-hardening.conf` via real `ubuntu:24.04` `sshd -t` + `sshd -T` inside the same container.
     - Update all coupled Arm S1 counts by exact `+2` (`did-not-run` `arm_skip`, `harness-defect`, `fixture-defect`, extraction-failed `else`, `_S1_TOTAL: 17 -> 19`, `_S1_SKIPPED` ceiling `7 -> 9`, suite floor `92 -> 94`).
  8. In `plugins/soleur/test/cloud-init-user-data-size.test.ts`:
     - Add Guard 1's `describe("01-hardening.conf hybrid-PQ KexAlgorithms contract (#13771)")` block over the already-loaded `bastion-cloud-init.yml`, `cloud-init-git-data.yml`, and `cloud-init.yml` templates (extracting the `01-hardening.conf` `write_files` content deterministically without raw `yaml.safe_load` tripping on Terraform `%{ if ... }` directives) plus all Guard 1 mutation rows over the parser helper (see `## Guard Contract` Guard 1).
     - Measure rendered sizes via `cloud-init-user-data-size.test.ts`, `bastion.test.sh` (`STORED_N <= 32768`), and `git-data-userdata-budget.sh`; ONLY if `cloud-init.yml` exceeds `WEB_GZIP_BUDGET = 25_400`, re-baseline `WEB_GZIP_BUDGET` modestly (e.g. `25_600`) with a measured comment per `#12008`/`#12167` precedent.

### Phase 2 — Web-Platform SSH Client (`git-auth.ts` & `git-data-container-probe.sh`)
- **Files:** `apps/web-platform/server/git-auth.ts`, `apps/web-platform/test/git-auth.test.ts`, `apps/web-platform/test/git-data-ssh-connect-bound.test.ts`, `apps/web-platform/infra/git-data-container-probe.sh`, `apps/web-platform/infra/git-data-cutover-access.test.sh`.
- **Implementation:**
  1. In `apps/web-platform/server/git-auth.ts`:
     - Import `execFileSync` alongside `execFile` from `"child_process"` (exact same specifier as line 26 so existing `vi.doMock("child_process", ...)` tests continue passing through `...actual`), and import `import { reportSilentFallback } from "./observability";` (relative specifier matching lines 23–32).
     - Define:
       - `PREFERRED_SSH_KEX_ALGORITHMS = ["mlkem768x25519-sha256", "sntrup761x25519-sha512", "sntrup761x25519-sha512@openssh.com", "curve25519-sha256", "curve25519-sha256@libssh.org"] as const`
       - `HYBRID_PQ_SSH_KEX_ALGORITHMS: ReadonlySet<string> = new Set(["mlkem768x25519-sha256", "sntrup761x25519-sha512", "sntrup761x25519-sha512@openssh.com"])`
       - `FALLBACK_SSH_KEX_ALGORITHMS = "sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org"`
       - `let cachedSshKexAlgorithms: string | null = null;`
     - Implement **lazy**, module-cached `resolveSshKexAlgorithms(): string` (invoked inside `gitDataHostKeyTrust()` **after** `GIT_DATA_HOST_KEY_PIN_RE` throws on invalid pins, preserving `NON_PINS` "refuses before any exec"!):
       - Return `cachedSshKexAlgorithms` immediately when non-null.
       - Inside one `try`, call `execFileSync("ssh", ["-Q", "kex"], { encoding: "utf8", timeout: 5_000, stdio: ["ignore", "pipe", "ignore"] })`, normalize `raw.split(/\r?\n/).map((line) => line.trim())` into `new Set<string>()`, filter `PREFERRED_SSH_KEX_ALGORITHMS`, and verify `filtered.length > 0 && HYBRID_PQ_SSH_KEX_ALGORITHMS.has(filtered[0])`.
       - On **every** degraded/fallback path (`probe_threw`, `empty_output`, or `no_hybrid_pq`), mirror once via `reportSilentFallback(errOrNull, { feature: "git-auth", op: "ssh_kex_capability_probe", message: "...", extra: { reason } })` (do NOT double-call `log.error` since `reportSilentFallback` already emits `logger.error`), cache `FALLBACK_SSH_KEX_ALGORITHMS` in `cachedSshKexAlgorithms` (prevents repeated 5s sync blocks and Sentry storms; reset cleanly via `vi.resetModules()` in tests), and return it.
     - Return `sshOpts: [...PINNED_HOST_KEY_OPTS, "-o", \`KexAlgorithms=\${resolveSshKexAlgorithms()}\`]` from `gitDataHostKeyTrust()` (covering both `gitWithPrivateKeyAuth` for DSAR/replication and `sshWithPrivateKeyAuth` for Art. 17 erasure/provisioning), and update `gitDataHostKeyTrust`'s JSDoc.
  2. In `apps/web-platform/test/git-auth.test.ts`:
     - Add `vi.doUnmock("../server/observability");` in `afterEach` (`lines 101-106`) and a `mockObservability()` helper mirroring `mockLogger()` (`lines 82-95`).
     - Add `"KexAlgorithms"` to `TRUST_KEYS` (`lines 788-795`) so single-definition enforcement (`lines 839-846`) covers it.
     - In the real `ssh -G` test (`lines 848-871`), assert `get("kexalgorithms")` equals `optionValues(opts, "KexAlgorithms")[0]`, starts with `mlkem768x25519-sha256` or `sntrup761x25519-sha512[@openssh.com]`, and includes `curve25519-sha256`.
     - Add unit tests covering BOTH `gitWithPrivateKeyAuth` and `sshWithPrivateKeyAuth` (Art. 17 / Art. 20 continuity) for: (a) OpenSSH `10.0p2` (`mlkem768x25519-sha256` first), (b) OpenSSH `9.6p1` (`sntrup761x25519-sha512` first, `mlkem768x25519-sha256` omitted), (c) `execFileSync` throwing → `FALLBACK_SSH_KEX_ALGORITHMS` + `reportSilentFallback` called (`reason: "probe_threw"`), (d) classical-only `ssh -Q kex` → `FALLBACK_SSH_KEX_ALGORITHMS` + `reportSilentFallback` called (`reason: "no_hybrid_pq"`), (e) empty/non-string stdout → `FALLBACK_SSH_KEX_ALGORITHMS` + `reportSilentFallback` called (`reason: "empty_output"`), and (f) module-cache reuse (`expect(execFileSyncMock).toHaveBeenCalledTimes(1)` across two consecutive dials in one module instance).
  3. In `apps/web-platform/test/git-data-ssh-connect-bound.test.ts`:
     - Inside `sshSites()`'s `"spawn of ssh"` loop (`lines 215-217`) **before** `sites.push(...)`, skip ONLY when `set !== null && /^\[\s*(["'`])-Q\1\s*,\s*(["'`])kex\2\s*,?\s*\]$/.test(set)`, preserving `expect(found).toEqual({ [join("server", "git-auth.ts")]: 2 })` (`line 258`).
     - Add negative planted tests (`["-Q", "kex", "host"]`, `["-Q", "cipher"]`, `["-Q", "kex", ...extra]`) to `test.each` (`lines 277-288`) AND a positive planted test asserting `violations("server/zz-ok.ts", 'execFileSync("ssh", ["-Q", "kex"]);')` equals `[]` (`line 290`).
  4. In `apps/web-platform/infra/git-data-container-probe.sh` & `apps/web-platform/infra/git-data-cutover-access.test.sh`:
     - Add the 1-line static option `-o KexAlgorithms=sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org` to the `ssh` dial at `git-data-container-probe.sh:135-141` (valid on OpenSSH `9.6p1` and `10.0p2`, zero extra subprocesses, preserves `CPX4 hang`, `CPX9..11`, `CPX13..18` restricted `PATH="$CP_NOKG"`, and `test-no-tofu-ssh.sh:189` count `1`).
     - Update `CPX1`'s anchored `ssh` argv regex at `git-data-cutover-access.test.sh:3281` to assert `-o KexAlgorithms=sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org`.

### Phase 3 — CI SSH Bridge (`write-ssh-config.sh`, `action.yml`) & Anti-Spoof Live KEX Telemetry (`jump-dial.sh`, `jump-dial-probe.sh`)
- **Files:** `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh`, `.github/actions/cf-tunnel-ssh-bridge/action.yml`, `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.test.sh`, `.github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh`, `scripts/lib/jump-dial.sh`, `apps/web-platform/infra/scripts/jump-dial-probe.sh`, `apps/web-platform/infra/scripts/jump-dial-probe.test.sh`.
- **Implementation:**
  1. In `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh`:
     - After CLI argument/path validation (preserving `--print-jump-port`, `--print-web-targets`, and bad-arg refusals R1–R9), query `"${WRITE_SSH_CONFIG_SSH:-ssh}" -Q kex </dev/null 2>/dev/null` and filter `mlkem768x25519-sha256`, `sntrup761x25519-sha512`, `sntrup761x25519-sha512@openssh.com`, `curve25519-sha256`, `curve25519-sha256@libssh.org`.
     - **Fail closed** (`die kex_pq_unavailable "local ssh supports no hybrid PQ KEX algorithm"`) if none of the three hybrid-PQ algorithms is present — before writing `$out` or `$out.known_hosts`.
     - Emit `KexAlgorithms <filtered>` inside BOTH `common()` and `Host *`.
  2. In `scripts/lib/jump-dial.sh`:
     - Initialize `JUMP_DIAL_KEX=unknown` at the top of `jump_dial_check()` (so early returns never leak a prior host's KEX).
     - Extract `kex` from `<<<"$text"` in a single `LC_ALL=C awk` pass (zero pipes, `set -euo pipefail`-safe):
       - `anchor = "debug1: Host '" hka "' is known and matches the " label " host key."`
       - When `pj != ""`, reset `kex = ""` on any line matching `^debug1: Host '` with `$0 != anchor` OR `^Authenticated to ` (prevents jump-hop KEX from leaking onto ProxyJump target dials!).
       - Record `kex` on lines matching `^debug1: kex: algorithm: [A-Za-z0-9@._-]{1,64}$`.
       - Stop immediately (`found = 1; exit`) on the **FIRST** line equal to `anchor` (defeats `SSH_MSG_USERAUTH_BANNER` replay spoofing of both `kex: algorithm:` and `Host '<hka>' is known...`!).
       - Print `kex` ONLY if `found == 1`, else empty string (leaving `JUMP_DIAL_KEX=unknown` on failed/unverified dials!).
     - Re-validate `LC_ALL=C` `[[ "$kex" =~ ^[A-Za-z0-9@._-]{1,64}$ ]]` before assigning `JUMP_DIAL_KEX="$kex"`.
  3. In `.github/actions/cf-tunnel-ssh-bridge/action.yml` Step 7 (`line 404`):
     - Emit `kex=${JUMP_DIAL_KEX:-unknown}` **before** `jump_up_stderr=` (`jump_up attempt=${n} reason=${verdict} holder=${HOLDER} kex=${JUMP_DIAL_KEX:-unknown} jump_up_stderr=${JUMP_DIAL_STDERR}`), keeping `U5`'s `${l1#*jump_up_stderr=}` strictly scoped to untrusted stderr, keeping `kex=` observational (non-blocking), and keeping `test-no-tofu-ssh.sh:185` count `5`.
  4. In `apps/web-platform/infra/scripts/jump-dial-probe.sh`:
     - Append `kex=${jkex}` (`${JUMP_DIAL_KEX:-unknown}`) on `target=jump` (`line 89`), `kex=skipped` on jump-failed target rows (`line 96`), and `kex=${tkex}` (`${JUMP_DIAL_KEX:-unknown}`) on dialed target rows (`line 112`), leaving the final `verdict=<PASS|FAIL> targets=<n> ok=<n>` summary line unchanged.
  5. Update tests:
     - `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.test.sh`: verify `ssh -G` `kexalgorithms` on every host AND `unlisted.example` (`Host *`), test OpenSSH `10.0p2`, OpenSSH `9.6p1`, classical-only fail-closed (`kex_pq_unavailable`, zero files created), and mutation row verifying omitting `KexAlgorithms` in `Host *` fails.
     - `.github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh`: delegate `if [[ "${1:-}" == -Q ]]; then exec "$REAL_SSH" "$@"; fi` BEFORE logging/popping `$Q` in `$STUB/ssh` (`line 151`); update `jumpok`/`selfok` to emit distinct jump vs target `debug1: kex: algorithm:` lines; update `B4`, `T7`, `U1` for `kex=...`; add negative tests proving (a) post-anchor banner-replay spoof (fake `kex: algorithm:` + fake `Host '<hka>' is known...`) is IGNORED and (b) failed ProxyJump target reports `kex=unknown` even when jump negotiated `sntrup761x25519-sha512@openssh.com`!
     - `apps/web-platform/infra/scripts/jump-dial-probe.test.sh`: emit distinct jump (`curve25519-sha256`) vs target (`sntrup761x25519-sha512@openssh.com`) KEX lines in `$BIN/ssh` proving ProxyJump target attribution, update exact-line assertions to include `kex=...`, and add `kex=skipped`, `kex=unknown` on failed target after PQ jump, and banner-replay spoof rows.

### Phase 4 — Honest Ledger Update & Notify-Only Follow-Through Probe (`ADR-343` C1)
- **Files:** `scripts/encryption-posture-ledger.json`, `scripts/followthroughs/ssh-pq-kex-13771.sh` (`chmod 0755`), `scripts/followthroughs/ssh-pq-kex-13771.test.sh`, `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/guard-vacuity-floor.test.sh`, `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv`.
- **Implementation:**
  1. In `scripts/encryption-posture-ledger.json`:
     - Keep all 5 `#13771`-tracked SSH rows (`conn[9]`, `conn[11]`, `conn[12]`, `conn[14]`, `conn[15]`) at `pqc_kex: "classical-exception"`, `disclosed_as: "not-publicly-claimed"`, `expires_on: "2027-03-06"`.
     - Update `enforced_at` (citing repo-relative prod paths & symbol anchors, NEVER line numbers, NEVER introducing `ProxyJump`/`ProxyCommand`/`HostKeyAlias <host>` to preserve `test-no-tofu-ssh.sh:191` count `1`) and `pqc_evidence` (documenting committed hybrid-PQ KEX preference + honest per-row proof boundary awaiting post-merge cattle replaces and live `jump-dial-probe.yml` verification before flipping to `hybrid-sntrup`).
     - Keep `conn[10]` (Terraform Go `crypto/ssh`) at `pqc_kex: "vendor-blocked"` and `disclosed_as: "not-publicly-claimed"`.
     - Zero edits to `docs/legal/`, `plugins/soleur/docs/pages/legal/`, `article-30-register.md`, `compliance-posture.md`, or `art30-reverification-triggers.yml`.
  2. Create `scripts/followthroughs/ssh-pq-kex-13771.sh` (`chmod 0755`, notify-only per `ADR-343` C1; **never exits `0` or `1`**):
     - **Prologue order (strict):** `#7797` xtrace refusal FIRST (before `trap`, checking `${GH_TOKEN:+x}${GH_ENTERPRISE_TOKEN:+x}${GITHUB_TOKEN:+x}` → `exit 78`), then structural `never-0 / never-1` `EXIT` trap preserving `2`, `3`, `5`, `78` (`if [ "$rc" -eq 0 ] || [ "$rc" -eq 1 ]; then exit 3; fi`) + `TMPD` cleanup, then `export LC_ALL=C` + full proxy/TLS/`GH_HOST`/`GH_ENTERPRISE_TOKEN`/`GITHUB_TOKEN` env scrub, then AP-027 strict `SOLEUR_FT_EARLIEST` validation (`exit 3`), plus per-call `timeout` and overall `BUDGET=240`s cap (`secrets=GH_TOKEN` only).
     - **Server-side + client-side filters:** Server-side `branch=main&status=completed&created=%3E%3D${EARLIEST_DATE}` PLUS client-side `jq` requiring `.head_branch == "main"`, `.head_repository.full_name == "jikig-ai/soleur"`, exact `.event` (`workflow_dispatch` for `apply-web-platform-infra.yml` & `jump-dial-probe.yml`; `["push", "workflow_dispatch", "workflow_run"]` for `web-platform-release.yml`), `run_started_at >= $SOLEUR_FT_EARLIEST`, `job.conclusion == "success"`, and `.total_count <= length` pagination-truncation guard (`exit 3`):
       1. `web-platform-release.yml` (independent check `>= $SOLEUR_FT_EARLIEST`, proving updated `git-auth.ts` deployed to `web-1`/`web-2`).
       2. `apply-web-platform-infra.yml` `bastion-host-replace` (independent check `>= $SOLEUR_FT_EARLIEST`): job `(.name == "bastion_host_replace / bastion_host_replace" or .name == "bastion_host_replace")` requiring BOTH `"Terraform apply (bastion replace)"` == `success` AND `"Verify the bastion boot (power off on anything but ready; never a pre-apply server)"` == `success` (defeating `plan_only=true`).
       3. `apply-web-platform-infra.yml` `web-host-replace` (`web-2`): job `"web_host_replace"` requiring `"Terraform apply (web-host replace)"` == `success` AND step log matching timestamp-anchored `^[0-9TZ:.-]+ replace applied: web-2\.` (stripping BOM/`\r` and ANSI-echoed source), capturing `web2_completed_at`.
       4. `apply-web-platform-infra.yml` `git-data-host-replace`: job `"git_data_host_replace"` requiring ALL THREE steps `"Terraform apply (git-data-host -replace) — post-apply backstop"`, `"Poll for the git-data boot-completion signal (replace)"`, AND `"Load the rotated git-data pin (same-version redeploy)"` == `success`, capturing `gitdata_completed_at`.
       5. `jump-dial-probe.yml` with **`jump_probe.created_at > max(web2_completed_at, gitdata_completed_at)`** (UTC epoch seconds; `exit 3` if any timestamp is missing/unparseable — prevents both mid-replace probe races AND routine app-deploy `NOT YET` wedges!): job `"probe"`, step `"Dial every hop through the generated config"` == `success`, fetched via `gh api --allow-escape-sequences "repos/${REPO}/actions/jobs/${job_id}/steps/${step_no}/logs"`, stripping timestamps/BOM/`\r`/ANSI-echoed source, asserting `SOLEUR_JUMP_DIAL v=1 ... verdict=PASS` and validating `kex=` on `target=jump`, `target=web-2`, and `target=git-data`:
          - Any missing prerequisite run -> exit **`2` (`NOT YET: awaiting <missing stage>`)**.
          - Post-replace `jump-dial-probe.yml` shows `hostkey=ok` with classical/non-PQ `kex=` -> exit **`5` (`ACTION REQUIRED: SSH_PQ_KEX_REGRESSION`)**.
          - All targets show `hostkey=ok` + hybrid PQ `kex=` (`sntrup761x25519-sha512`, `sntrup761x25519-sha512@openssh.com`, or `mlkem768x25519-sha256`) + `verdict=PASS` -> exit **`5` (`ACTION REQUIRED: VERIFIED_READY_FOR_LEDGER_FLIP`)**, explicitly printing per-row evidence boundaries per CTO ruling (`conn[9]`/`conn[11]`/`conn[12]`: eligible for `hybrid-sntrup` flip; `conn[14]`/`conn[15]`: stay `classical-exception` with `bastion_kex_proof` evidence recorded and `tracking_issue` retargeted to `#12867` until J-b `local.jump_holder = "bastion"` wire-verifies `holder=bastion`).
          - API/truncation/parse error -> exit **`3` (`CANNOT ESTABLISH`)**.
     - Output containment: emit ONLY validated integer run/job IDs, UTC ISO timestamps, fixed host aliases, allowlisted KEX tokens, and closed-enum reason slugs (never raw stderr or logs).
  3. Create `scripts/followthroughs/ssh-pq-kex-13771.test.sh` (Guard 4 — including strict `gh` PATH-fake argv-selector refusal exiting `64` + empty refusal log check, ADR-193 self-test, literal floor, `PASS + FAIL == CASES` conservation), add explicit `run_suite "scripts/followthroughs/ssh-pq-kex-13771" bash scripts/followthroughs/ssh-pq-kex-13771.test.sh` to `scripts/test-all.sh`, add `AFFECTED_SCRIPTS_FOLLOWTHROUGHS_SSH_PQ_KEX_13771_PATHS` to `scripts/lib/test-affected-paths.sh`, run `python3 scripts/regenerate-shard-manifest.py --incremental --write` (`scripts/suite-shard-legs.tsv` + `scripts/suite-durations.tsv`), and bump `MIN_FIRING_SUITES` (`79 -> 80`) in `scripts/guard-vacuity-floor.test.sh`.

### Phase 5 — Post-Merge Live Rollout & Follow-Up Ledger Flip (Tracked via Follow-Through Issue)
- Record deferred templates `cloud-init-registry.yml` and `cloud-init-inngest.yml` explicitly in a comment on `#13777` (CTO Ruling T1b, CPO Condition 3).
- File follow-through tracking issue with `follow-through` label and directive `<!-- soleur:followthrough script=scripts/followthroughs/ssh-pq-kex-13771.sh earliest=<merge_ts_utc> secrets=GH_TOKEN -->`.
- Execute post-merge sequence gated by GitHub Environment approval (CTO Ruling T6b, CPO Condition 2): `web-platform-release.yml` → `bastion-host-replace` → `web-host-replace` (`web-2`) → `apps/web-platform/infra/web-2-ssh-host-key.pub` pin-refresh PR (precedent: `#13934`) → `git-data-rung2-rehearsal.yml` + evidence PR merge → `git-data-host-replace` (low-activity window) → `jump-dial-probe.yml` → follow-up PR promoting ONLY `conn[9]`, `conn[11]`, and `conn[12]` to `hybrid-sntrup` (retaining `disclosed_as: "not-publicly-claimed"`, keeping `conn[14]`/`conn[15]` at `classical-exception` with `bastion_kex_proof` evidence + `tracking_issue` retargeted to `#12867` until J-b flips `local.jump_holder = "bastion"`, and retiring `ssh-pq-kex-13771.sh`, mirroring `#13938`).

### Files to Edit
1. `apps/web-platform/infra/bastion-cloud-init.yml`
2. `apps/web-platform/infra/cloud-init-git-data.yml`
3. `apps/web-platform/infra/cloud-init.yml`
4. `apps/web-platform/infra/lib/bastion-lint.py`
5. `apps/web-platform/infra/bastion-hostkey-proof.sh`
6. `apps/web-platform/infra/bastion-hostkey-proof.test.sh`
7. `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`
8. `apps/web-platform/infra/git-data-runcmd-rehearsal.test.sh`
9. `apps/web-platform/infra/git-data-container-probe.sh`
10. `apps/web-platform/infra/git-data-cutover-access.test.sh`
11. `apps/web-platform/infra/scripts/jump-dial-probe.sh`
12. `apps/web-platform/infra/scripts/jump-dial-probe.test.sh`
13. `apps/web-platform/server/git-auth.ts`
14. `apps/web-platform/test/git-auth.test.ts`
15. `apps/web-platform/test/git-data-ssh-connect-bound.test.ts`
16. `.github/actions/cf-tunnel-ssh-bridge/action.yml`
17. `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh`
18. `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.test.sh`
19. `.github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh`
20. `scripts/lib/jump-dial.sh`
21. `scripts/encryption-posture-ledger.json`
22. `scripts/test-all.sh`
23. `scripts/lib/test-affected-paths.sh`
24. `scripts/guard-vacuity-floor.test.sh`
25. `scripts/suite-shard-legs.tsv`
26. `scripts/suite-durations.tsv`
27. `plugins/soleur/test/cloud-init-user-data-size.test.ts`

### Files to Create
1. `scripts/followthroughs/ssh-pq-kex-13771.sh`
2. `scripts/followthroughs/ssh-pq-kex-13771.test.sh`

### Open Code-Review Overlap
None (verified via `gh issue list --label code-review --state open --limit 200` against all 27 target file paths on `2026-12-11`).

---

## Alternative Approaches Considered

| Approach | Why Rejected | Tracking / Follow-Up |
|---|---|---|
| Hardcode `mlkem768x25519-sha256` unconditionally in `01-hardening.conf`, `git-auth.ts`, and `write-ssh-config.sh` | OpenSSH `9.6p1` (Ubuntu `24.04` hosts + CI runners) fatally exits `255` (`Bad SSH2 KexAlgorithms`) on unknown KEX names, wedging `sshd -t` and crashing real `ssh -G` tests. | `mlkem768x25519-sha256` lands host-side in Wave 3.1 `#13777` (Ubuntu 26.04 LTS); client-side uses runtime `ssh -Q kex` filtering today. |
| Drop classical KEX fallback on `bastion` and `git-data` in Wave 1 | Conflicts with `ADR-343` §1/§4 (no dedicated PQ-only SSH ADR), forks the `01-hardening.conf` constant prematurely, and creates recovery lockout risk. | Re-evaluate PQ-only server KEX in Wave 3.1 `#13777` once Ubuntu 26.04 / `mlkem768x25519-sha256` is fleet-wide. |
| Include `cloud-init-registry.yml` and `cloud-init-inngest.yml` in `#13771` | Editing `cloud-init-registry.yml` auto-dispatches an un-gated live `registry-host-replace` on merge (`registry-host-replace-dispatch.yml`); `cloud-init-inngest.yml` carries ForceNew `user_data` on the sole scheduler. | Deferred to Wave 3.1 `#13777` (record both templates explicitly on `#13777`). |
| Promote the 5 SSH rows in `scripts/encryption-posture-ledger.json` to `hybrid-sntrup` inside this PR | Violates `ADR-343` C1 anti-self-certification before cattle hosts are replaced and live `jump-dial-probe.yml` confirms `kex=sntrup761x25519-sha512*`. | Follow-up ledger-flip PR gated by notify-only `scripts/followthroughs/ssh-pq-kex-13771.sh` (exit `5`). |
| Add SSH clients or private network to `apps/web-platform/infra/rung2-rehearsal/rehearsal.tf` | Violates `rehearsal.tf:29-33,138-139` production private-net isolation and `hr-no-ssh-fallback-in-runbooks`. | Real multi-caller verification runs in `bastion-runcmd-rehearsal.test.sh` + `git-data-runcmd-rehearsal.test.sh` Arm S1 + live `jump-dial-probe.yml`. |
| Create standalone `plugins/soleur/test/ssh-pq-kex-guard.test.sh` | Duplicates 7 existing promoted runtime suites; folding static `01-hardening.conf` checks into `cloud-init-user-data-size.test.ts` saves ~450 LOC with zero lost coverage. | N/A — folded into existing suite. |

---

## User-Brand Impact

- **If this lands broken, the user experiences:** Immediate failure of workspace git sync, push, pull, provisioning, DSAR export (Art. 20), or Art. 17 erasure on `app.soleur.ai` (if `git-auth.ts` passes an unsupported KEX algorithm or `git-data` `sshd` fails to start), OR blocked CI deploys/infrastructure recovery (if `cf-tunnel-ssh-bridge` or `bastion`/`web-2` `sshd` wedges on an invalid `KexAlgorithms` line or drops classical fallback required by Terraform `1.10.5` Go `crypto/ssh`), plus a bounded ~5–10 min single-writer git pause during post-merge `git-data-host-replace`.
- **If this leaks, the user's [data / workflow / money] is exposed via:** Harvest-Now-Decrypt-Later (HNDL) interception of user workspace git repository traffic (source code, knowledge bases) and CI deploy/recovery SSH tunnels over internal/tunneled hops, OR premature public "post-quantum SSH" claims contradicting classical/vendor-blocked legs (`conn[10]` Terraform Go SSH, stock `web-1` `sshd`, unpinned `registry`/`inngest`) causing GDPR Art. 5(1)(a)/5(2) and FTC §5 trust loss.
- **Brand-survival threshold:** `single-user incident` (carried forward unconditionally from Epic `#13780` brainstorm & `ADR-343`; `requires_cpo_signoff: true`).
- **Threshold decision (challengeable):** SSH transport carries user workspace git repositories (`git-auth.ts` → `git-data`), Art. 17 erasure commands, DSAR exports, and production deploy credentials; a single broken KEX negotiation or silent downgrade compromises or blocks real user workspaces, so `single-user incident` (requiring CPO plan sign-off and review-time `soleur:engineering:review:user-impact-reviewer`) is the right tier.

> **Sharp Edge:** `soleur:engineering:review:user-impact-reviewer` is mandatory at review time (`plan` Phase 2.6 Step 3), and CPO plan-time sign-off (`APPROVED WITH CONDITIONS`, 2026-12-11) is recorded in `## Domain Review` and `decision-challenges.md`. Any empty or placeholder field in this section halts `deepen-plan` Phase 4.6.

---

## Observability

```yaml
liveness_signal:
  what: "CI static SSH KEX posture & encryption-posture Layer A sweep (scripts/lint-encryption-posture.py + plugins/soleur/test/cloud-init-user-data-size.test.ts), bastion ssh.service ExecStartPre gate (bastion_kex_proof), live jump-dial-probe.yml SOLEUR_JUMP_DIAL kex=<alg> lines, and daily scheduled-followthrough-sweeper.yml running scripts/followthroughs/ssh-pq-kex-13771.sh"
  cadence: "per-PR / per-merge (CI guards), per-boot/reload (bastion_kex_proof), on-dispatch post-replace (jump-dial-probe.yml), daily (scheduled-followthrough-sweeper.yml)"
  alert_target: "GitHub Actions required checks (test / infra-validation), Sentry web-platform & bastion inline _emit / git-data-emit direct-HTTPS boot trails, Better Stack git-data boot logs & bastion heartbeat (/fail), and GitHub follow-through issue escalation on exit 5"
  configured_in: "plugins/soleur/test/cloud-init-user-data-size.test.ts, apps/web-platform/infra/bastion-hostkey-proof.sh, scripts/lib/jump-dial.sh, apps/web-platform/infra/scripts/jump-dial-probe.sh, scripts/followthroughs/ssh-pq-kex-13771.sh"

error_reporting:
  destination: "Sentry web-platform (via SENTRY_DSN and reportSilentFallback in server/git-auth.ts), Sentry direct-HTTPS bastion inline _emit + Sentry/Better Stack git-data-emit boot trails, Better Stack bastion-heartbeat.sh /fail, and GitHub Actions workflow run logs"
  fail_loud: "bastion_kex_proof prints single-word kex_not_pq (rc=1) and writes /run/soleur/ssh-gate.verdict; write-ssh-config.sh dies with kex_pq_unavailable (rc!=0); git-auth.ts calls reportSilentFallback(plainErrOrNull, { feature: 'git-auth', op: 'ssh_kex_capability_probe', message, tags: { reason }, extra: { reason } }); ssh-pq-kex-13771.sh exits 5 (ACTION REQUIRED: SSH_PQ_KEX_REGRESSION or VERIFIED_READY_FOR_LEDGER_FLIP)"

failure_modes:
  - mode: "Server 01-hardening.conf syntax error or unsupported KexAlgorithms token on Ubuntu 24.04 OpenSSH 9.6p1"
    detection: "Layer 6 workflow run log (bastion-runcmd-rehearsal.test.sh and git-data-runcmd-rehearsal.test.sh Arm S1 fail real sshd -t/-T in CI; bastion_boot_verify polls Sentry inline _emit boot trail and git-data-host-replace polls git-data-emit direct-HTTPS boot trail) and Layer 3 vector journald CRIT+ on web-2 only (bastion and git-data run no Vector agent)"
    alert_route: "GitHub Actions infra-validation required check ::error:: annotation; bastion-host-replace auto-power-off + Sentry boot-trail capture"
  - mode: "Shadowing sshd_config.d drop-in puts classical KEX ahead of hybrid PQ on bastion or git-data"
    detection: "Layer 6 workflow run log (bastion-hostkey-proof.sh ExecStartPre refuses ssh.service start with /run/soleur/ssh-gate.verdict == kex_not_pq, failing bastion_boot_verify with ::error::; runtime reload failure pings bastion-heartbeat.sh /fail reason=ssh_gate_kex_not_pq; on git-data, _sshd_absent emits sshd_config_warn via direct HTTPS git-data-emit boot trail — neither host runs Vector)"
    alert_route: "bastion-host-replace workflow run log ::error:: + Better Stack Uptime bastion-heartbeat.sh /fail alert; git-data Sentry git_data_boot_warning alert"
  - mode: "git-auth.ts ssh -Q kex capability probe throws, returns empty output, or reports zero hybrid-PQ algorithms inside web-platform container"
    detection: "Layer 2 pino -> Sentry mirror + reportSilentFallback(plainErrOrNull, { feature: 'git-auth', op: 'ssh_kex_capability_probe', message, tags: { reason }, extra: { reason } }) tagged with Layer 5 Sentry release context (cached once per worker process while falling back cleanly)"
    alert_route: "Sentry web-platform release-tagged issue capture (default Sentry new-issue notification; no separate custom Terraform sentry_alert rule)"
  - mode: "CI cf-tunnel-ssh-bridge runner lacks hybrid PQ KEX or live target downgrades to classical KEX post-replace"
    detection: "Layer 6 workflow run log (write-ssh-config.sh fails closed kex_pq_unavailable; action.yml Step 7 jump_up and jump-dial-probe.yml SOLEUR_JUMP_DIAL emit kex=<alg>; scheduled-followthrough-sweeper.yml invokes ssh-pq-kex-13771.sh exiting 5 SSH_PQ_KEX_REGRESSION)"
    alert_route: "GitHub Actions workflow run log ::error:: and daily follow-through sweeper issue escalation"
  - mode: "Terraform 1.10.5 Go crypto/ssh classical fallback broken on web-1/web-2"
    detection: "Layer 6 workflow run log (bastion-runcmd-rehearsal.test.sh ckex verifies curve25519-sha256 handshake; cloud-init-user-data-size.test.ts pins classical EC fallback tail; apply-web-platform-infra.yml fails loudly on connection reset)"
    alert_route: "GitHub Actions required check ::error:: before merge; apply-web-platform-infra.yml run failure"

logs:
  where: "GitHub Actions workflow run logs (jump_up kex=<alg>, SOLEUR_JUMP_DIAL kex=<alg>, rehearsal logs), Better Stack + Sentry direct-HTTPS boot trails (bastion-emit, git-data-emit), and Sentry web-platform (reportSilentFallback)"
  retention: "GitHub Actions 90 days; Sentry 90 days; Better Stack per configured retention; raw ssh -v dial log stays 0600 on runner tmpfs and is shredded by teardown.sh"

discoverability_test:
  command: python3 scripts/lint-encryption-posture.py --repo-sweep
  expected_output: "PASS"
```

### Follow-Through Enrollment (§2.9.1)
- **Script:** `scripts/followthroughs/ssh-pq-kex-13771.sh` (`chmod 0755`, notify-only — never exits `0` or `1`; exits `2` NOT YET, `3` CANNOT ESTABLISH, `5` ACTION REQUIRED on `VERIFIED_READY_FOR_LEDGER_FLIP` or `SSH_PQ_KEX_REGRESSION`, `78` on xtrace with credentials).
- **Tracker directive (filed at ship time on follow-through issue with `follow-through` label):** `<!-- soleur:followthrough script=scripts/followthroughs/ssh-pq-kex-13771.sh earliest=<merge_ts_utc> secrets=GH_TOKEN -->`.
- **Secrets wiring:** `GH_TOKEN` only (already wired in `.github/workflows/scheduled-followthrough-sweeper.yml` with `actions: read` — zero workflow edits needed).

---

## Infrastructure (IaC)

### Terraform changes
- **Zero `.tf` resource, variable, output, module, or lockfile changes.** All infrastructure-adjacent edits in `#13771` live strictly in existing cloud-init templates and helper scripts under `apps/web-platform/infra/`:
  - `bastion-cloud-init.yml`, `cloud-init-git-data.yml`, and `cloud-init.yml` (adding the uniform hybrid-PQ `KexAlgorithms` directive to `/etc/ssh/sshd_config.d/01-hardening.conf` per CTO Ruling T1a, plus the warning-level `^kexalgorithms ` check against `$_sshd_T_dump` in `cloud-init-git-data.yml`'s `_sshd_absent` block per T4).
  - `bastion-hostkey-proof.sh` (`bastion_kex_proof` fail-closed gate per T4), `lib/bastion-lint.py` (`HARDENING_TEXT` lockstep update), and `git-data-container-probe.sh` (static `-o KexAlgorithms=...` option per T2b / Simplicity F3).
- **Per-merge apply impact:** Zero state mutations on merge to `main`. The per-merge `apply` job of `.github/workflows/apply-web-platform-infra.yml` targets no `hcloud_server.*` addresses (`bastion` and `git-data` are in `OPERATOR_APPLIED_EXCLUSIONS`, and `hcloud_server.web` ignores `user_data`).
- **Toolchain & providers (unchanged, from `apps/web-platform/infra/.terraform.lock.hcl`, `main.tf`, and `.github/workflows/apply-web-platform-infra.yml`):**
  - Terraform CLI: `1.10.5` (`TERRAFORM_VERSION: "1.10.5"` in CI; `required_version = ">= 1.7"`).
  - Providers: `hetznercloud/hcloud` `1.63.0` (`~> 1.49`), `cloudflare/cloudflare` `4.52.7` (`~> 4.0`), `dopplerhq/doppler` `1.21.2` (`~> 1.21`), `hashicorp/tls` `4.3.0` (`~> 4.0`), `hashicorp/random` `3.9.0` (`~> 3.0`), `betterstackhq/better-uptime` `0.20.17` (`~> 0.20`), `betterstackhq/logtail` `11.2.0` (`~> 11.2`), `integrations/github` `6.12.1` (`~> 6.0`), `supabase/supabase` `1.11.0` (`~> 1.11`).
  - Backend: Cloudflare R2 (`s3` backend `soleur-terraform-state`, `use_lockfile = false`), serialized solely by GitHub Actions concurrency group `terraform-apply-web-platform-host` (`cancel-in-progress: false`).
- **Secrets / `TF_VAR_*`:** Zero new Terraform variables or Doppler secrets are introduced (`hr-tf-variable-no-operator-mint-default` satisfied).

### Apply path
Per `hr-prod-host-config-change-immutable-redeploy`, `01-hardening.conf` updates on running hosts are delivered exclusively through immutable cattle-replace `workflow_dispatch` targets in `.github/workflows/apply-web-platform-infra.yml` (never in-place edits over SSH), sequenced after `.github/workflows/web-platform-release.yml` finishes green on `main`:

- **Pre-destroy Hetzner DC stock precondition (all three replace paths):** Each replace job executes `stock_preflight_gate tfplan.json` (`tests/scripts/lib/stock-preflight-gate.sh`) against the live Hetzner `/v1/datacenters` `.server_types.available` catalog (never `.supported`) before any destroy occurs, with no `[ack-destroy]` bypass (`cpx12` in `hel1` for `bastion`; `cpx22` in `hel1` for `web-2` and `git-data`).
- **1. `bastion` (`apply_target=bastion-host-replace` → reusable `.github/workflows/bastion-host-replace.yml`):**
  - *Authorization & gates:* Gated by `environment: web-platform-infra-apply` (GitHub Environment reviewer approval + `refs/heads/main` branch policy), prerequisite `bastion-boot-rehearsal` job, two-stage `plan_only=true` (`confirm=REPLACE-bastion`) → `plan_only=false` (`confirm=REPLACE-bastion@<sha>`) with `expected_bastion_server_id=<id>`, TOCTOU server/firewall re-pin, DR-1 `bastion_replace_jump_refusal` (passes while `local.jump_holder = "web-1"` in `tunnel.tf`), C2 `ci_key_rotation_gate`, `bastion_host_replace_gate`, `stock_preflight_gate`, and post-apply `bastion_boot_verify` (auto-powers off unverified replacements).
  - *Exact `-replace` / `-target` attachment safety:* `-replace='hcloud_server.bastion'` with the 5-address target list pinned to `tests/scripts/lib/bastion-resources.txt`: `tls_private_key.bastion_host_ssh` (gated no-op — host key does not rotate), `hcloud_firewall.bastion`, `hcloud_server.bastion`, `hcloud_server_network.bastion`, and `hcloud_firewall_attachment.bastion`.
  - *Downtime / blast radius:* Zero `app.soleur.ai` user downtime and zero CI SSH bridge disruption (`local.jump_holder` remains `"web-1"`).
- **2. `web-2` (`apply_target=web-host-replace`, `web_host_key=web-2`, `confirm=REPLACE-web-2`):**
  - *Authorization & gates:* Gated by `environment: web-platform-infra-apply` (GitHub Environment reviewer approval + `main`-only policy), job concurrency `web-1-swap`, ADR-128 R1 `SENTRY_DSN` check, `web-host-escrow-preflight.sh`, amd64 runner check, off-host `web-1` `/health` digest freeze + `host-image-coherence-preflight.sh`, `ci_key_rotation_gate`, `web_host_replace_gate`, `stock_preflight_gate`, and post-apply `fresh-host-boot-trail.sh`.
  - *Exact `-replace` / `-target` attachment safety:* `-replace='hcloud_server.web["web-2"]'` with 4 `-target` addresses: `hcloud_server.web["web-2"]`, `hcloud_server_network.web["web-2"]`, `hcloud_volume_attachment.workspaces["web-2"]`, and `hcloud_firewall_attachment.web`. Preserved by omission: `hcloud_volume.workspaces["web-2"]`, `hcloud_volume.workspaces_luks`, LUKS passphrase, and `cloudflare_record.app`.
  - *Downtime / blast radius:* Zero `app.soleur.ai` user downtime (`web-1` continues serving apex traffic); brief (~3–6 min) management-plane pause on `deploy.`/`ssh.`/`registry.` Cloudflare Tunnel ingress while `web-2` (`tunnel_connector = true`) recreates and reconnects `cloudflared`.
- **3. `git-data` (`.github/workflows/git-data-rung2-rehearsal.yml` + evidence PR merge → `apply_target=git-data-host-replace`):**
  - *Authorization & gates:* Editing `cloud-init-git-data.yml` invalidates `RUNG2_TEMPLATE_SHA256`, holding `git-data-host-replace` at `git_data_rung2_rehearsal_gate` until `git-data-rung2-rehearsal.yml` succeeds on `main` and its evidence PR is merged. The replace job runs under `environment: infra-privileged` (`main`-only deployment branch policy) via `workflow_dispatch`, job concurrency `git-data-state`, `git_data_rung2_rehearsal_gate`, `git_data_authorization_map_gate`, plaintext-id interlock, `ci_key_rotation_gate`, `git_data_host_replace_gate`, `stock_preflight_gate`, post-apply `git_data_host_post_apply_assert`, and inline `pin_load` same-version redeploy so the web app picks up the rotated `GIT_DATA_SSH_HOST_KEY`.
  - *Exact `-replace` / `-target` attachment safety:* `-replace='hcloud_server.git_data'` and `-replace='tls_private_key.git_data_host_ssh'` with 5 `-target` addresses: `hcloud_server.git_data`, `hcloud_server_network.git_data`, `hcloud_volume_attachment.git_data_luks`, `hcloud_firewall_attachment.git_data`, and `doppler_secret.git_data_ssh_host_key`.
  - *Volume preservation & `blkid` guard:* `hcloud_volume.git_data_luks`, `random_password.git_data_luks`, and `doppler_secret.git_data_luks_key` are preserved by omission. During replacement boot, `cloud-init-git-data.yml` verifies `/dev/disk/by-id/scsi-0HC_Volume_<id>` with both `cryptsetup isLuks` and fail-closed `/usr/sbin/blkid -o value -s TYPE` checks and verifies `/dev/mapper/git-data` with `/usr/sbin/blkid`.
  - *Downtime / blast radius:* Brief (~5–10 min) single-writer maintenance window for bare-repo git push/pull/provision/CAS-fence traffic on `10.0.1.20` (scheduled during a low-activity window per CPO Condition 2); zero HTTP outage on non-git `app.soleur.ai` paths.
- **4. Live KEX verification:** Dispatch `.github/workflows/jump-dial-probe.yml` post-replace to observe `kex=<alg>` across `web-1`, `web-2`, and `git-data` before opening the follow-up `scripts/encryption-posture-ledger.json` flip PR.
- **Explicit exclusions:**
  - **`web-1`:** Excluded per `#13771` Scope #4. `web-host-replace` hard-refuses `web-1` at both input validation and `web_host_replace_gate`. Its container-side `git-auth.ts` updates via `web-platform-release.yml`; host `sshd` stays on stock Ubuntu `24.04` `OpenSSH_9.6p1` defaults (which already prefer `sntrup761x25519-sha512@openssh.com`) until `#6964` retirement.
  - **`registry` (`cloud-init-registry.yml`) & `inngest` (`cloud-init-inngest.yml`):** Excluded per CTO Ruling T1b and deferred to Wave 3.1 (`#13777`).

### Host fan-out
- **Zero new `terraform_data` SSH provisioners are added.** The existing `web-1` and `web-2` SSH provisioners across `server.tf`, `workspaces-luks.tf`, and `ci-ssh-key.tf` remain untouched; `/etc/ssh/sshd_config.d/01-hardening.conf` stays strictly cloud-init-only across all three edited templates.
- **`apps/web-platform/infra/web-host-provisioner-parity-mutation.test.sh` M30 & M32 stay untouched and green:** M30 (`§2 floor` 89 SSH destinations) and M32 (`§0 floor` using `01-hardening.conf` as one of 4 non-SSH-provisioner `write_files` entries) remain invariant.

### Distinctness / drift safeguards
- **`lifecycle.ignore_changes` posture:** `hcloud_server.web` (`server.tf`) retains `ignore_changes = [user_data, ssh_keys, image, placement_group_id]`; `hcloud_server.bastion` (`bastion.tf`) and `hcloud_server.git_data` (`git-data.tf`) deliberately omit `user_data` so template changes surface as ForceNew replacements on their dispatch routes while remaining excluded from per-merge applies.
- **`RUNG2_TEMPLATE_SHA256` gate:** Any edit to `cloud-init-git-data.yml` holds `git_data_rung2_rehearsal_gate` until a fresh `main` run of `git-data-rung2-rehearsal.yml` merges its evidence PR.
- **`apps/web-platform/infra/lib/bastion-lint.py` pin:** Enforces byte-exact `HARDENING_TEXT` and `bastion-hostkey-proof.sh` parity.
- **`user_data` size budgets:** `WEB_GZIP_BUDGET = 25_400`, `GIT_DATA_BUDGET = 31_000`, `BASTION_GZIP_BUDGET = 31_800` (all under Hetzner's `32,768` B hard cap), enforced by `cloud-init-user-data-size.test.ts`, `bastion.test.sh`, and `git-data-userdata-budget.sh`.

### Vendor-tier reality check
- **Hetzner Cloud / Cloudflare / GitHub Actions / Better Stack / Doppler / Sentry:** Zero new servers, volumes, paid add-ons, runner classes, environments, secrets, or monitors; all replaces reuse existing `cpx12`/`cpx22` server types in `hel1` within existing quotas.

---

## Downtime & Cutover

Post-merge delivery of the updated `/etc/ssh/sshd_config.d/01-hardening.conf` to running cattle hosts (`bastion`, `web-2`, `git-data`) uses Terraform `-replace` (destroy-then-create) per `hr-prod-host-config-change-immutable-redeploy`. Zero-downtime evaluation per `deepen-plan` §4.55:

| Target Surface | Offline-Inducing Operation | Zero-Downtime Evaluation & Chosen Cutover Path | Residual Maintenance Window & Rollback |
|---|---|---|---|
| **`app.soleur.ai` / `soleur.ai` (`web-1` + `web-2`)** | `apply_target=web-host-replace` (`web_host_key=web-2`) recreates `hcloud_server.web["web-2"]` | **Zero user-plane downtime (default achieved):** `web-1` stays untouched (`#13771` Scope #4) serving 100% of `app.soleur.ai` apex traffic; `web-2` is weight-0 cattle carrying only the `cloudflared` management-plane tunnel (`deploy.`/`ssh.`/`registry.`). Container-side `git-auth.ts` rolls out via standard zero-downtime `web-platform-release.yml` blue-green container swap. | **0s user downtime**; ~3–6 min management-plane CI bridge pause while `web-2` recreates and `cloudflared` reconnects. Pre-destroy `stock_preflight_gate` verifies `cpx22` stock in `hel1`; rollback via revert commit + `workflow_dispatch` `web-host-replace`. |
| **`bastion` (`hcloud_server.bastion`)** | `apply_target=bastion-host-replace` recreates `hcloud_server.bastion` | **Zero user-plane and CI downtime (default achieved):** `local.jump_holder` remains `"web-1"` (`tunnel.tf:41`), so `bastion` serves zero live CI or user traffic during replace. Prerequisite `bastion-boot-rehearsal` + `stock_preflight_gate` run before destroy; `bastion_boot_verify` auto-powers off an unverified host. | **0s user/CI downtime.** Rollback via revert commit + `workflow_dispatch` `bastion-host-replace`. |
| **`git-data` (`hcloud_server.git_data`, `10.0.1.20`)** | `apply_target=git-data-host-replace` recreates `hcloud_server.git_data` and re-attaches single-writer `hcloud_volume.git_data_luks` | **Zero-downtime blue-green evaluated & ruled out structurally:** `hcloud_volume.git_data_luks` is a single-attach Hetzner block volume backing an ext4 bare-repo store (cannot be mounted read-write on two hosts simultaneously without filesystem corruption). Therefore immutable `-replace` preserving `hcloud_volume.git_data_luks` (gated by fresh `git-data-rung2-rehearsal.yml` + evidence PR + `stock_preflight_gate` + fail-closed `blkid` guard + inline `pin_load` web-app reload) is the safest path, scheduled during a low-activity / zero-active-session window (CPO Condition 2). | **~5–10 min bounded single-writer git push/pull/provision/CAS-fence pause** (zero HTTP downtime on non-git `app.soleur.ai` routes; Art. 17 erasures retry via PA-39 `git_data_erasure_pending`). Gated by `environment: infra-privileged` `workflow_dispatch` approval; if the schedule is deferred, `conn[11]`/`conn[12]` remain `classical-exception` until replaced (CTO T6b dissent). Rollback via revert commit + fresh `git-data-rung2-rehearsal.yml` + `workflow_dispatch` `git-data-host-replace` (volume preserved across every replace). |

---

## Encryption Posture

```yaml
at_rest: [] # No new or modified persistent stores; existing LUKS2 volumes (workspaces_luks, git_data_luks) and R2 state bucket are untouched.
in_transit:
  - connection: "GitHub Actions runner -> web-1 sshd (bash callers of the CF tunnel SSH bridge, via cloudflared access tcp)"
    enforced_at: ".github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh (KexAlgorithms, common(), Host *), scripts/lib/jump-dial.sh (jump_dial_check)"
    tls: "ssh-2 (hybrid-sntrup preferred: sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com; classical EC fallback retained)"
    cert_verification: "on"
    does_not_defend: "Does not defend against compromise of the CI SSH private key, Cloudflare Access service token, or classical downgrade while stock web-1 sshd retains classical fallback for Terraform Go crypto/ssh."
    disclosed_as: "not-publicly-claimed"
  - connection: "GitHub Actions runner -> git-data sshd (direct-tcpip through jump holder, git-data-cutover.yml)"
    enforced_at: ".github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh (KexAlgorithms), apps/web-platform/infra/cloud-init-git-data.yml (01-hardening.conf)"
    tls: "ssh-2 (hybrid-sntrup preferred: sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com; classical EC fallback retained during Wave 1)"
    cert_verification: "on"
    does_not_defend: "Does not defend against compromise of the git-data SSH private key or classical downgrade until PQ-only server enforcement is evaluated in W3.1 (#13777)."
    disclosed_as: "not-publicly-claimed"
  - connection: "web-1/web-2 app container -> git-data sshd (Hetzner private network, 10.0.1.20:22)"
    enforced_at: "apps/web-platform/server/git-auth.ts (resolveSshKexAlgorithms, gitDataHostKeyTrust), apps/web-platform/infra/git-data-container-probe.sh, apps/web-platform/infra/cloud-init-git-data.yml (01-hardening.conf)"
    tls: "ssh-2 (mlkem768x25519-sha256 preferred on OpenSSH 10.0p2 container, sntrup761x25519-sha512 negotiated against Ubuntu 24.04 git-data; classical EC fallback retained)"
    cert_verification: "on"
    does_not_defend: "Does not defend against compromise of container git-data private key, host root compromise, or NIST FIPS 203 ML-KEM negotiation until git-data upgrades to Ubuntu 26.04 in W3.1 (#13777)."
    disclosed_as: "not-publicly-claimed"
  - connection: "jump client -> bastion sshd and bastion soleur-jump forward -> web hosts and git-data tcp/22"
    enforced_at: "apps/web-platform/infra/bastion-cloud-init.yml (01-hardening.conf), apps/web-platform/infra/bastion-hostkey-proof.sh (bastion_kex_proof), apps/web-platform/infra/cloud-init.yml (01-hardening.conf)"
    tls: "ssh-2 (hybrid-sntrup preferred: sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com; classical EC fallback retained)"
    cert_verification: "on"
    does_not_defend: "Does not defend against classical fallback negotiation from non-PQ clients or compromised bastion jump key; live client wire dial to bastion awaits J-b local.jump_holder = bastion flip (ADR-343 C1)."
    disclosed_as: "not-publicly-claimed"
```

---

## Architecture Decision (ADR/C4)

- **ADR:** Governed directly by accepted `ADR-343` (`knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md`, Class B hybrid SSH KEX + C1 anti-self-certification + classical fallback during Waves 1–4). No new ADR or `ADR-343` amendment is required because `#13771` executes `ADR-343` verbatim without changing ownership, trust boundaries, or claimability rules.
- **C4 views (completeness mandate verified against all 3 `.c4` files):** Read `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}` in full and verified `bash plugins/soleur/test/c4-count-parity.test.sh` (`13 passed, 0 failed`):
  - *External human actors:* Operator / founder (already modeled).
  - *External systems:* GitHub Actions (`github`), Cloudflare Tunnel/Access (`platform.infra.tunnel`), Sentry (`sentry`), Better Stack (`betterstack`) — all already modeled.
  - *Containers / data stores:* `platform.infra.hetzner`, `platform.infra.gitDataStore`, `platform.infra.bastion`, `platform.infra.inngest` — all already modeled.
  - *Access relationships:* `github -> tunnel` (`model.c4:893`), `tunnel -> hetzner` (`863`), `claude -> gitDataStore` (`1178`), `api -> gitDataStore` (`1179–1180`), `github -> bastion` (`1140`), `bastion -> sentry` (`1141`), `bastion -> betterstack` (`1142–1143`) — all already modeled, and zero `.c4` descriptions make any claim falsified by adding `KexAlgorithms`.
  - **Verdict:** No C4 diagram edit required.

---

## Guard Contract

### Guard 1 — Cloud-Init `01-hardening.conf` SSH PQ KEX Contract (`plugins/soleur/test/cloud-init-user-data-size.test.ts`)

**Property.** All three in-scope server `/etc/ssh/sshd_config.d/01-hardening.conf` blocks (`bastion-cloud-init.yml`, `cloud-init-git-data.yml`, `cloud-init.yml`) explicitly pin hybrid-PQ-first `KexAlgorithms` (`sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,...`), never list `mlkem768x25519-sha256` on Ubuntu `24.04` server templates, and retain classical elliptic-curve fallback (`curve25519-sha256`) at the tail for Terraform Go `crypto/ssh`.

**Assembly.** Extracted deterministically inside `plugins/soleur/test/cloud-init-user-data-size.test.ts` via a dedicated `extractHardeningKex(templateText)` helper walking the `write_files:` entry for `/etc/ssh/sshd_config.d/01-hardening.conf` across every in-scope cloud-init template loaded by the suite (never bare-token body grep, never tripped by Terraform `%{ if ... }` directives). Companion client & bastion surfaces are independently enforced by their promoted runtime suites (`bastion-lint.py`, `bastion-hostkey-proof.test.sh`, `git-auth.test.ts`, `write-ssh-config.test.sh`, `git-data-cutover-access.test.sh`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `KexAlgorithms` from `cloud-init.yml` `01-hardening.conf` (or put `curve25519-sha256` before `sntrup761x25519-sha512`) while `bastion-cloud-init.yml` stays compliant (second-member check) | RED |
| 2 | Add unsupported `mlkem768x25519-sha256` into `cloud-init-git-data.yml` `01-hardening.conf` (precondition `KexAlgorithms` present holds, Ubuntu `24.04` compatibility property fails) | RED |
| 3 | Strip classical `curve25519-sha256` fallback from `cloud-init.yml` `01-hardening.conf` (Terraform Go SSH regression) | RED |
| 4 | Dispatch vacuity: pass an empty template array (`[]`) to the contract runner — must assert `templates.length === 3` and fail on `0 checked` | RED |
| 5 | Harness mutation: drop `extractHardeningKex`'s anchored `^KexAlgorithms ` check (allowing a comment `# KexAlgorithms ...` to satisfy it) — comment-only fixture must fail | RED |
| 6 | Non-canonical must-PASS input: `01-hardening.conf` with `KexAlgorithms sntrup761x25519-sha512@openssh.com,sntrup761x25519-sha512,curve25519-sha256,ecdh-sha2-nistp256` (valid hybrid-PQ-first + EC fallback differing from canonical) | PASS |

**Anchor.** Runs inside `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts` on every PR touching `apps/web-platform/infra/cloud-init*.yml` or `bastion-cloud-init.yml` (required CI check), backed independently by real `ubuntu:24.04` `sshd -t`/`-T` in `bastion-runcmd-rehearsal.test.sh` and `git-data-runcmd-rehearsal.test.sh` Arm S1.

### Guard 2 — On-Host Bastion KEX Gate (`apps/web-platform/infra/bastion-hostkey-proof.sh` & `bastion-hostkey-proof.test.sh`)

**Property.** `bastion_proof` (called by both `proof` during cloud-init `STAGE=ssh_hostkey` and `gate` on `ssh.service` `ExecStartPre`/`ExecReload`) emits a single verdict word and fails closed with `kex_not_pq` (`rc=1`) unless `sshd -T` emits exactly one `kexalgorithms` line (`NF == 2`) whose first comma-delimited token is `sntrup761x25519-sha512`, `sntrup761x25519-sha512@openssh.com`, or `mlkem768x25519-sha256`, while keeping `bastion_hostkey_proof` byte-identical to `git_data_hostkey_proof` and writing/clearing `/run/soleur/ssh-gate.verdict` accurately.

**Assembly.** Single chokepoint `bastion_proof()` in `apps/web-platform/infra/bastion-hostkey-proof.sh` (with `LC_ALL=C; export LC_ALL; unset GREP_OPTIONS` neutralizing `EnvironmentFile=-/etc/default/ssh`), invoked by `case $1 in proof|gate)` and verified byte-identical to `bastion-cloud-init.yml` by `bastion-lint.py:430-434` and `bastion.tf` lifecycle precondition; `bastion_hostkey_proof` parity independently enforced by `bastion-hostkey-proof-parity.test.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `sshd -T` dump omits `kexalgorithms` line completely (or prints classical-first `kexalgorithms curve25519-sha256,sntrup761x25519-sha512`) | RED (`kex_not_pq`, rc=1, single line; `bastion_gate` writes `kex_not_pq` verdict file) |
| 2 | `sshd -T` dump has a compliant first `kexalgorithms sntrup761x25519-sha512` line AND a second `kexalgorithms curve25519-sha256` line (second-member duplicate check) | RED (`kex_not_pq`, rc=1) |
| 3 | `sshd -T` dump has prefix-spoofed token `kexalgorithms sntrup761x25519-sha512-fake,curve25519-sha256` or trailing garbage (`NF > 2`) | RED (`kex_not_pq`, rc=1) |
| 4 | Dispatch / output-contract mutation: bypass `bastion_kex_proof` call inside `bastion_proof` (or emit two lines `ok\nkex_not_pq`), or fail to delete stale `kex_not_pq` verdict file on subsequent passing `bastion_gate` | RED |
| 5 | Harness mutation: drop `MIN_ASSERTIONS` floor or make `stub-sshd` skip `bastion_gate` verdict file check | RED |
| 6 | Non-canonical must-PASS input: `sshd -T` with `KexAlgorithms mlkem768x25519-sha256` (mixed case, future W3.1 algorithm) and valid hostkey | PASS (`ok`, rc=0, verdict file removed) |

**Anchor.** `bastion-lint.py` + `bastion.tf` precondition pin the deployed script verbatim to the committed repo file; `bastion-hostkey-proof-parity.test.sh` independently pins `bastion_hostkey_proof` to `cloud-init-git-data.yml`.

### Guard 3 — Client & CI Bridge KEX Resolution + Anti-Spoof Telemetry (`git-auth.test.ts`, `git-data-ssh-connect-bound.test.ts`, `git-data-cutover-access.test.sh`, `write-ssh-config.test.sh`, `bridge-run-bodies.test.sh`, `jump-dial-probe.test.sh`)

**Property.** `server/git-auth.ts`, `git-data-container-probe.sh`, and `write-ssh-config.sh` resolve hybrid-PQ-first `KexAlgorithms` compatible with the local `ssh` binary (`write-ssh-config.sh` failing closed `kex_pq_unavailable` before writing any file when no hybrid-PQ algorithm exists, and emitting `KexAlgorithms` in both `common()` and `Host *`), `git-data-ssh-connect-bound.test.ts` continues enforcing exactly 2 SSH dial sites in `server/git-auth.ts`, and `scripts/lib/jump-dial.sh` extracts `JUMP_DIAL_KEX` exclusively from target-hop `debug1: kex: algorithm:` lines strictly preceding the **first** exact host-key verification anchor.

**Assembly.** Every app-side SSH dial flows through `gitDataHostKeyTrust()` in `apps/web-platform/server/git-auth.ts` (enforced by `git-data-ssh-dial-sweep.test.ts`); container cutover probe flows through `apps/web-platform/infra/git-data-container-probe.sh` (`CPX1`); every CI bridge `ssh_config` flows through `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh`; every bridge up-check and live probe flows through `jump_dial_check()` in `scripts/lib/jump-dial.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `write-ssh-config.sh` runs with classical-only `ssh -Q kex` (`curve25519-sha256` only), OR omits `KexAlgorithms` from `Host *` while keeping `common()` | RED (`kex_pq_unavailable` with zero files written; `ssh -G` on `unlisted.example` fails) |
| 2 | Hostile target emits `SSH_MSG_USERAUTH_BANNER` replay containing BOTH `debug1: kex: algorithm: mlkem768x25519-sha256` AND a forged `debug1: Host '<hka>' is known and matches...` AFTER the real host-key match (where true KEX was `curve25519-sha256`), OR a `ProxyJump` target fails (`jump_refused`/`unreachable`) after jump negotiated `sntrup761x25519-sha512@openssh.com` | Banner replay MUST report `curve25519-sha256`; failed ProxyJump target MUST report `unknown` |
| 3 | Add `execFileSync("ssh", ["-Q", "kex", "evil-host"])`, `execFileSync("ssh", ["-Q", "cipher"])`, or `execFileSync("ssh", ["-Q", "kex", ...extra])` in `server/git-auth.ts`, OR drop `-o KexAlgorithms=...` from `git-data-container-probe.sh` | RED (`git-data-ssh-connect-bound.test.ts` / `git-data-cutover-access.test.sh` `CPX1`) |
| 4 | ProxyJump dial where jump hop negotiates `curve25519-sha256` and target hop (second member) negotiates `sntrup761x25519-sha512@openssh.com` | Target line MUST report `kex=sntrup761x25519-sha512@openssh.com` |
| 5 | Harness mutation: drop `-Q` pass-through in `bridge-run-bodies.test.sh` `$STUB/ssh`, omit `vi.doUnmock("../server/observability")` in `git-auth.test.ts`, or skip `ssh -G` loop | RED |
| 6 | Non-canonical must-PASS input: OpenSSH `10.0p2` `ssh -Q kex` advertising `mlkem768x25519-sha256` alongside `sntrup761x25519-sha512` (differing from Ubuntu `24.04` `9.6p1` runner) | PASS (`mlkem768x25519-sha256` placed first; single cached `-Q kex` call) |

**Anchor.** `write-ssh-config.test.sh`, `bridge-run-bodies.test.sh`, `jump-dial-probe.test.sh`, `git-data-cutover-access.test.sh`, and `git-data-ssh-dial-sweep.test.ts` are promoted/always-on CI suites (`PROMOTED_FILES` / `webplat` Vitest shard).

### Guard 4 — Notify-Only Follow-Through Verification (`scripts/followthroughs/ssh-pq-kex-13771.sh` & `ssh-pq-kex-13771.test.sh`)

**Property.** `scripts/followthroughs/ssh-pq-kex-13771.sh` never exits `0` or `1`, refuses xtrace with credentials (`exit 78`) before `trap`, enforces strict `gh` query/branch/repo/event selectors, rejects `plan_only=true` runs and probes started before `max(web2_completed_at, gitdata_completed_at)`, and emits exit `5` (`VERIFIED_READY_FOR_LEDGER_FLIP`) ONLY when post-`SOLEUR_FT_EARLIEST` release + all three cattle replaces (`bastion`, `web-2` with anchored `replace applied: web-2\.`, `git-data` including `Load the rotated git-data pin`) succeeded AND a strictly later `jump-dial-probe.yml` run proved `verdict=PASS` with hybrid PQ `kex=` on every target (or exit `5` `SSH_PQ_KEX_REGRESSION` if any target reports classical KEX).

**Assembly.** Single follow-through entrypoint `scripts/followthroughs/ssh-pq-kex-13771.sh` invoked daily by `.github/workflows/scheduled-followthrough-sweeper.yml` (`secrets=GH_TOKEN`) and validated by `scripts/followthroughs/ssh-pq-kex-13771.test.sh` (registered in `scripts/test-all.sh`, `COVERED_DIRS`, with strict `gh` PATH-fake argv-selector refusal exiting `64` + empty refusal log check).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `bastion-host-replace` or `git-data-host-replace` run succeeded with `plan_only=true` (`Terraform apply` or `Load the rotated git-data pin` step `conclusion == "skipped"`), OR `web_host_replace` step log lacks `replace applied: web-2\.` | Returns `2` (`NOT YET`), NEVER `5` |
| 2 | `jump-dial-probe.yml` `created_at` precedes `git-data-host-replace` `completed_at` (reorder/window race mutation) | Returns `2` (`NOT YET`), NEVER `5` |
| 3 | Second target (`target=git-data`) in `SOLEUR_JUMP_DIAL` reports `kex=curve25519-sha256` after compliant `target=jump` (`sntrup761x25519-sha512@openssh.com`) | Returns `5` (`SSH_PQ_KEX_REGRESSION`), NEVER `VERIFIED_READY_FOR_LEDGER_FLIP` |
| 4 | Dispatch / security invariant: run with `bash -x` + `GH_TOKEN=dummy`, drop `branch=main` or `--allow-escape-sequences` from `gh api` argv, or return `.total_count > length` truncation | `exit 78` (xtrace), PATH-fake `exit 64` + non-empty refusal log, and `exit 3` (`CANNOT ESTABLISH`); never `0` or `1` |
| 5 | Harness mutation: remove ADR-193 self-test or set `MIN_CASES` below executed count | RED (`guard-vacuity-floor.test.sh`) |
| 6 | Non-canonical must-PASS input: `bastion_host_replace / bastion_host_replace` reusable-workflow job name + a later routine `web-platform-release.yml` run after `jump-dial-probe.yml` + `mlkem768x25519-sha256` on `target=git-data` | PASS (`exit 5`, `VERIFIED_READY_FOR_LEDGER_FLIP`) |

**Anchor.** `scripts/followthroughs/ssh-pq-kex-13771.test.sh` runs in `scripts/test-all.sh` (`COVERED_DIRS`, `MIN_FIRING_SUITES` bumped `79 -> 80`), plus `scripts/lint-followthrough-varq-ban.sh` and `scripts/lint-shell-trace-credential-refusal.py` gate the script in CI.

---

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Explicitly configure ordered hybrid-PQ-first `KexAlgorithms` in: `apps/web-platform/infra/bastion-cloud-init.yml` (`01-hardening.conf`), `apps/web-platform/infra/cloud-init-git-data.yml` (`01-hardening.conf`), `apps/web-platform/infra/cloud-init.yml` (`01-hardening.conf`), `apps/web-platform/server/git-auth.ts` (`PINNED_HOST_KEY_OPTS` — prefer `mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com`, keeping fallback during transition), `.github/actions/cf-tunnel-ssh-bridge/action.yml`" `[issue #13771]` | Phase 1 (`01-hardening.conf` × 3 + `bastion-lint.py`), Phase 2 (`git-auth.ts`), Phase 3 (`write-ssh-config.sh` + `action.yml`) | mapped |
| 2 | "Keep classical fallback at the tail of server `KexAlgorithms` until Terraform's Go SSH client supports PQ KEX; verify all callers (bash `ssh`, Terraform Go SSH, container `git-auth.ts`) in `rung2-rehearsal` before rolling out." `[issue #13771]` | Phase 1 (uniform EC classical fallback tail + `bastion-runcmd-rehearsal.test.sh` `ckex()` hybrid-PQ + classical `curve25519-sha256` handshakes + `git-data-runcmd-rehearsal.test.sh` Arm S1 real `sshd -t`/`-T`) + Phase 5 (post-merge `git-data-rung2-rehearsal.yml` + live `jump-dial-probe.yml`; reconciled in Research Reconciliation because `rung2-rehearsal/rehearsal.tf` has zero SSH clients) | mapped |
| 3 | "Add an SSH KEX verification assertion to `bastion-hostkey-proof.sh` / CI bridge tests so negotiated KEX is logged and verified." `[issue #13771]` | Phase 1 (`bastion-hostkey-proof.sh` `bastion_kex_proof` + `bastion-hostkey-proof.test.sh` + Guard 1 in `cloud-init-user-data-size.test.ts`), Phase 3 (`scripts/lib/jump-dial.sh`, `action.yml` Step 7, `jump-dial-probe.sh`, `write-ssh-config.test.sh`, `bridge-run-bodies.test.sh`, `jump-dial-probe.test.sh`) | mapped |
| 4 | "Per scope decision: `web-1` host `sshd` stays on `sntrup761x25519-sha512@openssh.com` inside the CF Tunnel until `web-1` retirement (container outbound SSH to `git-data` gets `mlkem768x25519-sha256` once `git-data` upgrades in W3.1)." `[issue #13771]` | Phase 2 (`git-auth.ts` lazy `-Q kex` prefers `mlkem768x25519-sha256` on Trixie container today, ready for W3.1), Infrastructure Apply Path (`web-1` explicitly excluded from host replace) | mapped |
| 5 | "Negotiated hybrid PQ KEX is observed on OpenSSH client connections and recorded in `scripts/encryption-posture-ledger.json`." `[issue #13771]` | Phase 4 (`scripts/encryption-posture-ledger.json` honest pre-merge update + notify-only `scripts/followthroughs/ssh-pq-kex-13771.sh` gating post-replace `hybrid-sntrup` ledger flip per `ADR-343` C1) + Phase 5 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phase 1: `bastion-cloud-init.yml`, `cloud-init-git-data.yml`, `cloud-init.yml` | Ask 1 (`Explicitly configure ordered hybrid-PQ-first KexAlgorithms in: ...`) | asked |
| Phase 1: `apps/web-platform/infra/lib/bastion-lint.py` | — | inferred — justification: `bastion-lint.py` enforces byte-exact `HARDENING_TEXT` against `bastion-cloud-init.yml`; CI fails without lockstep update. |
| Phase 1: `bastion-hostkey-proof.sh` + `bastion-hostkey-proof.test.sh` | Ask 3 (`Add an SSH KEX verification assertion to bastion-hostkey-proof.sh`) | asked |
| Phase 1: `bastion-runcmd-rehearsal.test.sh`, `git-data-runcmd-rehearsal.test.sh`, `plugins/soleur/test/cloud-init-user-data-size.test.ts` | Ask 2 (`verify all callers ... before rolling out`) & Ask 3 | asked |
| Phase 2: `apps/web-platform/server/git-auth.ts` + `git-auth.test.ts` | Ask 1 (`apps/web-platform/server/git-auth.ts`) & Ask 4 | asked |
| Phase 2: `apps/web-platform/test/git-data-ssh-connect-bound.test.ts` | — | inferred — justification: existing AST sweep asserts exact count `2` of `execFile*("ssh", ...)` calls in `server/git-auth.ts`; must narrowly exempt literal `["-Q", "kex"]` or CI fails. |
| Phase 2: `apps/web-platform/infra/git-data-container-probe.sh` + `git-data-cutover-access.test.sh` | — | inferred — justification: second on-container `-F /dev/null` SSH dialer to `git-data` (`git-data-container-probe.sh:27` exists specifically to mirror `git-auth.ts` pinned options; CTO Ruling T2b prevents probe-vs-app KEX drift via 1-line static option). |
| Phase 3: `.github/actions/cf-tunnel-ssh-bridge/{write-ssh-config.sh,action.yml,write-ssh-config.test.sh,bridge-run-bodies.test.sh}` | Ask 1 (`.github/actions/cf-tunnel-ssh-bridge/action.yml`) & Ask 3 (`CI bridge tests so negotiated KEX is logged and verified`) | asked |
| Phase 3: `scripts/lib/jump-dial.sh`, `apps/web-platform/infra/scripts/jump-dial-probe.{sh,test.sh}` | Ask 3 & Ask 5 (`negotiated KEX is logged and verified` / `observed on OpenSSH client connections`) | asked |
| Phase 4: `scripts/encryption-posture-ledger.json` | Ask 5 (`recorded in scripts/encryption-posture-ledger.json`) | asked |
| Phase 4: `scripts/followthroughs/ssh-pq-kex-13771.{sh,test.sh}` | Ask 5 | inferred — justification: `ADR-343` C1 anti-self-certification and `plan` §2.9.1 forbid flipping ledger rows to `hybrid-sntrup` before post-merge cattle host replaces and live `jump-dial-probe.yml` verification; notify-only follow-through automates closure cleanly (matching `#13769` and `#13770`). |
| Phase 4: `scripts/{test-all.sh,lib/test-affected-paths.sh,guard-vacuity-floor.test.sh,suite-shard-legs.tsv,suite-durations.tsv}` | — | inferred — justification: mandatory CI suite registration, `guard-vacuity-floor` `MIN_FIRING_SUITES` ratchet (`79 -> 80`), and shard manifest parity (`lint-orphan-test-suites.sh`). |

### Split Assessment

- Subsystems touched: 4 — `apps/web-platform`, `.github`, `scripts`, `plugins/soleur`
- Planned files: 29 (27 edited + 2 created) | Estimated changed lines: ~480
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — natural seam if split is desired: PR A (server `01-hardening.conf` × 3 + `bastion-lint.py` + `bastion-hostkey-proof.sh` + rehearsals + `cloud-init-user-data-size.test.ts`) and PR B (`git-auth.ts` + `git-data-container-probe.sh` + `cf-tunnel-ssh-bridge` + `jump-dial` + ledger + follow-through). **Single-PR execution justification:** All 4 subsystem roots and ~480 lines stem directly from `#13771`'s five enumerated surfaces plus mandatory lockstep tests/registrations (~180 net production lines, matching `#13770` PR `#13910`'s 24-file / 4-subsystem atomic shape) with zero invented scope; shipping as one atomic PR keeps the ledger, tests, and follow-through probe coherent for `#13771` closure.

---

## Acceptance Criteria

### Functional Requirements
- [ ] **FR-1 (`apps/web-platform/infra/{bastion-cloud-init.yml,cloud-init-git-data.yml,cloud-init.yml}`, `lib/bastion-lint.py`, `plugins/soleur/test/cloud-init-user-data-size.test.ts`):** All three in-scope `/etc/ssh/sshd_config.d/01-hardening.conf` blocks pin `KexAlgorithms sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org,ecdh-sha2-nistp256,ecdh-sha2-nistp384,ecdh-sha2-nistp521` (before `PermitUserEnvironment no` in `bastion-cloud-init.yml`, mirrored in `HARDENING_TEXT`, enforced by Guard 1 in `cloud-init-user-data-size.test.ts`), with `cloud-init-registry.yml` and `cloud-init-inngest.yml` untouched.
- [ ] **FR-2 (`apps/web-platform/infra/bastion-hostkey-proof.sh`, `cloud-init-git-data.yml`):** `bastion_proof` sets `LC_ALL=C` / unsets `GREP_OPTIONS` and invokes sibling `bastion_kex_proof` (single-word stdout, preserving `rc=2`, fail-closed `kex_not_pq` rc=1 on missing/duplicate/non-PQ/`NF != 2` dumps) while `bastion_hostkey_proof` stays byte-identical to `git_data_hostkey_proof`; `cloud-init-git-data.yml` `_sshd_absent` checks `$_sshd_T_dump` for hybrid-PQ `kexalgorithms` with zero new fatal emits.
- [ ] **FR-3 (`apps/web-platform/server/git-auth.ts`, `apps/web-platform/test/git-auth.test.ts`, `apps/web-platform/test/git-data-ssh-connect-bound.test.ts`, `apps/web-platform/infra/git-data-container-probe.sh`):** `git-auth.ts` lazily filters `mlkem768x25519-sha256,sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org` against module-cached `ssh -Q kex` after pin validation (mirroring all 3 fallback paths via `reportSilentFallback` and caching once per process), verified by deterministic mocked OpenSSH `10.0p2`/`9.6p1`/error/classical-only/empty fixtures + real `ssh -G` against the runner's filtered list, with narrow `["-Q", "kex"]` exemption in `git-data-ssh-connect-bound.test.ts`; `git-data-container-probe.sh` passes static `-o KexAlgorithms=sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org`.
- [ ] **FR-4 (`.github/actions/cf-tunnel-ssh-bridge/{write-ssh-config.sh,action.yml}`, `scripts/lib/jump-dial.sh`, `apps/web-platform/infra/scripts/jump-dial-probe.sh`):** `write-ssh-config.sh` emits `ssh -Q kex`-filtered `KexAlgorithms` in `common()` and `Host *` (failing closed `kex_pq_unavailable` before writing any file if zero hybrid-PQ algorithms exist); `jump_dial_check` extracts `JUMP_DIAL_KEX` in a single `LC_ALL=C awk` pass stopping at the first exact host-key match (resetting on jump-hop lines for ProxyJump targets, returning `unknown` when unverified); `action.yml` Step 7 (before `jump_up_stderr=`) and `SOLEUR_JUMP_DIAL` emit observational `kex=<alg>`.
- [ ] **FR-5 (`apps/web-platform/infra/{bastion-runcmd-rehearsal.test.sh,git-data-runcmd-rehearsal.test.sh}`):** Real `ubuntu:24.04` `sshd` container rehearsals prove `sshd -t`/`-T` validity for all three `01-hardening.conf` templates (`bastion-runcmd-rehearsal.test.sh` + `git-data-runcmd-rehearsal.test.sh` Arm S1), and `bastion-runcmd-rehearsal.test.sh` `ckex()` proves real OpenSSH hybrid-PQ negotiation (`sntrup761x25519-sha512*`) AND real classical `curve25519-sha256` fallback authentication succeed.
- [ ] **FR-6 (`scripts/encryption-posture-ledger.json`, `scripts/followthroughs/ssh-pq-kex-13771.{sh,test.sh}`):** All 5 `#13771` SSH rows stay `classical-exception` and `disclosed_as: "not-publicly-claimed"` pre-merge (`conn[10]` stays `vendor-blocked`, `test-no-tofu-ssh.sh` ledger count stays `1`), and notify-only `ssh-pq-kex-13771.sh` (with strict `gh` PATH-fake argv-selector refusal) gates the post-replace `hybrid-sntrup` promotion PR.

### Non-Functional Requirements
- [ ] **NFR-1 (Size & Ratchets):** `cloud-init-user-data-size.test.ts`, `bastion.test.sh` (`STORED_N <= 32768`), `git-data-userdata-budget.sh`, `web-hosts-generic.test.sh` (`IP_CEIL=289`, `KEY_CEIL=419`), `guard-vacuity-floor.test.sh` (`MIN_FIRING_SUITES=80`, `MAX_DEFERRED=47`), `test-no-tofu-ssh.sh`, `grep-q-pipe-guard.test.sh`, `lint-followthrough-varq-ban.sh`, and `lint-shell-trace-credential-refusal.py` all pass.
- [ ] **NFR-2 (Security & Anti-Overclaim):** Zero edits to `docs/legal/`, `plugins/soleur/docs/pages/legal/`, `article-30-register.md`, `compliance-posture.md`, or `art30-reverification-triggers.yml`; public GHA logs emit only allowlisted KEX tokens (`[A-Za-z0-9@._-]{1,64}`), fixed host aliases, integer IDs, and UTC timestamps.
- [ ] **NFR-3 (TypeScript, ESLint & Next.js):** `apps/web-platform` passes `npx next typegen && npx tsc --noEmit`, `npx --no-install eslint server/git-auth.ts test/git-auth.test.ts test/git-data-ssh-connect-bound.test.ts`, `git-auth.test.ts`, `git-data-ssh-connect-bound.test.ts`, and `git-data-ssh-dial-sweep.test.ts`.

### Quality Gates
- [ ] All four Guards in `## Guard Contract` have passing mutation-verified test suites registered in CI.
- [ ] Review pass includes `soleur:engineering:review:user-impact-reviewer` (mandatory for `single-user incident`) and `soleur:engineering:review:observability-coverage-reviewer`.
- [ ] CI runs `bastion-runcmd-rehearsal.test.sh` and `git-data-runcmd-rehearsal.test.sh` Arm S1 green; local pre-push verification runs the deterministic non-Docker suite list in `### Deterministic Verification Commands`.

---

## Domain Review

**Domains relevant:** Engineering, Legal, Product, Operations, Marketing

### Engineering (CTO)
**Status:** reviewed  
**Assessment:** Ruled on all seven technical forks (T1a, T1b, T2, T3, T4, T5, T6) on `2026-12-11` — pinned uniform elliptic-curve-fallback `KexAlgorithms` across the 3 in-scope templates, excluded `cloud-init-registry.yml` and `cloud-init-inngest.yml` to Wave 3.1 `#13777`, selected runtime `ssh -Q kex` filtering in `git-auth.ts`/`write-ssh-config.sh` + static hybrid-PQ option in `git-data-container-probe.sh`, added fail-closed `bastion_kex_proof` + anti-spoof observational `JUMP_DIAL_KEX`, replaced the inaccurate `rung2-rehearsal` client premise with 3-tier verification, and enforced `ADR-343` C1 honest two-step ledger promotion + cattle replace sequencing.

### Legal (CLO + Advisory `soleur:gdpr-gate`)
**Status:** reviewed  
**Assessment:**
- **Advisory `soleur:gdpr-gate` (Phase 2.7):** `**This is not legal review. Findings are heuristic. Consult soleur:legal:clo + soleur:legal:legal-compliance-auditor before merging.**` Scanned regulated path `apps/web-platform/server/git-auth.ts` (`1 regulated path examined, 1 matched`): **0 Critical, 0 Important, 2 Advisory Guardrails** (enforce strict `[A-Za-z0-9@._-]{1,64}` KEX token sanitization in public GHA logs + `#7797` xtrace refusal; pin Art. 17 erasure & Art. 20 DSAR continuity across OpenSSH `10.0p2` and `9.6p1` in `git-auth.test.ts`).
- **CLO disposition:** **CLEARED TO PROCEED** — zero edits to `docs/legal/`, `plugins/soleur/docs/pages/legal/`, `article-30-register.md`, `compliance-posture.md`, or `art30-reverification-triggers.yml` (PA-8 `--log-driver`/`--log-opt`/`--restart` tokens untouched); keep `disclosed_as: "not-publicly-claimed"` and `pqc_kex: "classical-exception"` pre-merge per `ADR-343` C1; cite code by symbol/file name (never line numbers) in ledger JSON.

### Product (CPO — `single-user incident` Plan Sign-Off)
**Status:** reviewed (`APPROVED WITH CONDITIONS`, 2026-12-11)  
**Assessment:** Pure backend/infra/CI cryptographic hardening with zero UI surface impact (`Pencil available: N/A (no UI surface)`). All 3 CPO conditions are folded into this plan: (1) complete `## User-Brand Impact` + `requires_cpo_signoff: true` + mandatory review-time `user-impact-reviewer`; (2) founder-safe low-activity scheduling + explicit owner authorization for post-merge `git-data-host-replace` (keeping `conn[11]`/`conn[12]` at `classical-exception` if deferred); (3) strict anti-overclaim discipline (`disclosed_as: "not-publicly-claimed"`, zero public/release-note PQC claims until Wave 4 `#13779`, and explicit `#13777` tracking of deferred `registry`/`inngest` templates).

### Operations (COO — Carried Forward from Epic `#13780` Brainstorm)
**Status:** reviewed (brainstorm carry-forward)  
**Assessment:** Honors `ADR-140`/`ADR-141` automated tracking via `scripts/encryption-posture-ledger.json` + daily follow-through sweeper (`$0` new Sentry seats, zero manual spreadsheets), protects sole-dependency `registry` and `inngest` hosts from unscheduled churn, and enforces `stock_preflight_gate` before every cattle host replace.

### Marketing (CMO — Carried Forward from Epic `#13780` Brainstorm)
**Status:** reviewed (brainstorm carry-forward)  
**Assessment:** Zero marketing/public/blog/Trust-page PQC claims permitted from `#13771`; all external messaging remains gated on Wave 4 `#13779` live measurement and CLO/human-principal attestation.

---

## Test Scenarios

### Acceptance Tests (RED phase targets)
1. **`[unit]` Server `01-hardening.conf` & Guard 1:** Given `bastion-cloud-init.yml`, `cloud-init-git-data.yml`, and `cloud-init.yml`, when `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts` runs, then all three parse via `extractHardeningKex()` to `KexAlgorithms sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org,ecdh-sha2-nistp256,ecdh-sha2-nistp384,ecdh-sha2-nistp521`, zero `mlkem768x25519-sha256` appears on Ubuntu `24.04` templates, and all 6 Guard 1 mutation rows pass.
2. **`[unit]` Bastion on-host KEX proof (Guard 2):** Given `apps/web-platform/infra/bastion-hostkey-proof.sh`, when `bash apps/web-platform/infra/bastion-hostkey-proof.test.sh` and `bash apps/web-platform/infra/bastion-hostkey-proof-parity.test.sh` run, then `bastion_proof` and `bastion_gate` emit single-word `ok` for hybrid-PQ-first `sshd -T` dumps (deleting stale verdict files on pass), emit single-word `kex_not_pq` (`rc=1`, writing `kex_not_pq` verdict file) on missing/duplicate/classical-first/prefix-spoofed/`NF != 2` dumps, preserve `rc=2` on `ssh_keygen_absent`, and keep `bastion_hostkey_proof` byte-identical to `git_data_hostkey_proof`.
3. **`[unit]` Web-platform `git-auth.ts` KEX filtering & sweep (Guard 3):** Given mocked `execFileSync("ssh", ["-Q", "kex"])` outputs in `apps/web-platform/test/git-auth.test.ts` (OpenSSH `10.0p2`, OpenSSH `9.6p1`, thrown error, classical-only, empty output) and real `ssh -G`, when `vitest` runs `git-auth.test.ts`, `git-data-ssh-connect-bound.test.ts`, and `git-data-ssh-dial-sweep.test.ts`, then both `gitWithPrivateKeyAuth` and `sshWithPrivateKeyAuth` resolve hybrid-PQ-first `KexAlgorithms` lazily after pin validation, mirror all 3 degraded paths once via `reportSilentFallback` with module caching, and preserve the exact 2-dial-site bound invariant (with positive + negative planted tests).
4. **`[unit]` On-container probe `git-data-container-probe.sh`:** Given `apps/web-platform/infra/git-data-cutover-access.test.sh` (`CPX1`, `CPX4`, `CPX9..11`, `CPX13..18`), when the suite runs, then `git-data-container-probe.sh` passes `-o KexAlgorithms=sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org` with zero extra subprocesses and `test-no-tofu-ssh.sh` count `1`.
5. **`[unit]` CI bridge `write-ssh-config.sh` & anti-spoof `jump-dial.sh` (Guard 3):** Given `.github/actions/cf-tunnel-ssh-bridge/{write-ssh-config.test.sh,bridge-run-bodies.test.sh}` and `apps/web-platform/infra/scripts/jump-dial-probe.test.sh`, when executed, then `write-ssh-config.sh` emits hybrid-PQ `KexAlgorithms` in `common()` and `Host *` (failing closed `kex_pq_unavailable` with zero files written on classical-only `ssh`), `jump_dial_check` attributes ProxyJump target KEX accurately, ignores post-anchor `SSH_MSG_USERAUTH_BANNER` replay lines (fake `kex` + fake `Host '<hka>'`), returns `kex=unknown` on failed ProxyJump targets, and `action.yml` Step 7 emits `kex=<alg>` before `jump_up_stderr=`.
6. **`[integration]` Real `ubuntu:24.04` `sshd` rehearsals (hybrid PQ + classical fallback):** Given `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh` and `apps/web-platform/infra/git-data-runcmd-rehearsal.test.sh` Arm S1 (executed in CI `infra-validation`), when real `ubuntu:24.04` `sshd` validates rendered `01-hardening.conf` for all three templates, then `sshd -t`/`-T` passes cleanly (`ROW_CASES[B1]=46`, `ROW_CASES[B1-C]=19`, `MIN_CASES=242`, `_S1_TOTAL=19`), and `bastion-runcmd-rehearsal.test.sh` `ckex()` confirms real OpenSSH hybrid-PQ negotiation (`sntrup761x25519-sha512*`) AND real classical-only (`-o KexAlgorithms=curve25519-sha256`) publickey authentication succeed.
7. **`[unit]` Follow-through probe & Layer A ledger (Guard 4):** Given `scripts/followthroughs/ssh-pq-kex-13771.test.sh`, `python3 scripts/lint-encryption-posture.py --repo-sweep`, `bash tests/scripts/test-no-tofu-ssh.sh`, and `bash scripts/guard-vacuity-floor.test.sh`, when executed, then `ssh-pq-kex-13771.sh` enforces `never-0/never-1`, `#7797` xtrace `exit 78`, strict `gh` PATH-fake argv-selector refusal (`exit 64`), `plan_only=true` & missing `Load the rotated git-data pin` rejection, anchored `replace applied: web-2\.`, `jump_probe.created_at > max(web2_completed_at, gitdata_completed_at)` (while unaffected by later routine `web-platform-release.yml` runs), `SSH_PQ_KEX_REGRESSION` detection, and `VERIFIED_READY_FOR_LEDGER_FLIP` `exit 5`; Layer A passes with 0 failing checks; `test-no-tofu-ssh.sh` ledger count stays `1`; and `guard-vacuity-floor` passes at `MIN_FIRING_SUITES=80`.

### Deterministic Verification Commands (for `soleur:work` & `soleur:qa`)
```bash
# Fast local pre-push verification (non-Docker; heavy Docker rehearsals run in CI infra-validation)
python3 scripts/lint-encryption-posture.py --repo-sweep
bun test plugins/soleur/test/cloud-init-user-data-size.test.ts
bash apps/web-platform/infra/bastion-hostkey-proof.test.sh
bash apps/web-platform/infra/bastion-hostkey-proof-parity.test.sh
bash .github/actions/cf-tunnel-ssh-bridge/write-ssh-config.test.sh
bash .github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh
bash apps/web-platform/infra/scripts/jump-dial-probe.test.sh
bash scripts/followthroughs/ssh-pq-kex-13771.test.sh
bash tests/scripts/test-no-tofu-ssh.sh
bash .claude/hooks/grep-q-pipe-guard.test.sh
bash scripts/lint-followthrough-varq-ban.sh
python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main
(cd apps/web-platform && npx vitest run test/git-auth.test.ts test/git-data-ssh-connect-bound.test.ts test/git-data-ssh-dial-sweep.test.ts && npx next typegen && npx tsc --noEmit && npx --no-install eslint server/git-auth.ts test/git-auth.test.ts test/git-data-ssh-connect-bound.test.ts)
```

---

## References

- Issue: `#13771` | Parent Epic: `#13780` (Wave 1.4) | Blocker: `#13767` (CLOSED via PR `#13766`)
- Sibling Wave 1 PRs: `#13836` (`#13769` Node 24 Trixie / OpenSSH 10.0p2), `#13910` / `#13934` / `#13938` (`#13770` Cloudflare PQC TLS & tunnel)
- Deferred Wave 3 / Wave 4 trackers: `#13777` (Ubuntu 26.04 LTS fleet OS + `mlkem768x25519-sha256` + `registry`/`inngest` pinning), `#13779` (Wave 4 C1–C6 legal disclosure closure)
- Governing ADR: [ADR-343](file:///data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13771-hybrid-pq-ssh-kex/knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md)
- Brainstorm: [2026-12-08-post-quantum-cryptography-brainstorm.md](file:///data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13771-hybrid-pq-ssh-kex/knowledge-base/project/brainstorms/archive/20261209-011221-2026-12-08-post-quantum-cryptography-brainstorm.md)
- Decision Challenges & Sign-Offs: [decision-challenges.md](file:///data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13771-hybrid-pq-ssh-kex/knowledge-base/project/specs/feat-one-shot-13771-hybrid-pq-ssh-kex/decision-challenges.md)
