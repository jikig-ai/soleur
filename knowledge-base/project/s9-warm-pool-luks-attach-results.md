---
title: "Stage-0 Spike S9 (#9864) — Warm Pool vs. Late-Bound LUKS Workspace Attach Results"
date: 2026-12-30
epic: "#9842"
issue: "#9864"
adr: "ADR-355"
status: "phase-a-attach-and-security-verified-pending-uncontended-s9-3-io"
spend_usd: 0.00
---

# Stage-0 Spike S9 (`#9864`) — Warm Pool vs. Late-Bound LUKS Workspace Attach Results

> **Pre-Run Evaluator Verdict (Verbatim, Unmodified):** **`FAIL` (`5/7` Pass: `S9-1`, `S9-2`, `S9-4`, `S9-5`, `S9-7` PASS; `S9-3` FAIL under host `loadavg 45.68 -> 69.20`, cascading `S9-6` -> `none_blocked_security_or_io`; `requires_cpx32_verification = true`).**
> **Post-Run Binding CTO Disposition (CTO Ruling `T5`, `2026-12-30`):** **`PHASE-A ATTACH & SECURITY VERIFIED (5/7); PENDING UNCONTENDED S9-3 I/O VERIFICATION`**. Issue `#9864` remains **OPEN** (`Ref #9864`, never `Closes #9864`), `ADR-355` remains `status: proposed`, and incremental spend is `$0.00`. The core attach-mechanism and security questions are settled (`S9-1`, `S9-2`, `S9-4`, `S9-5`, `S9-7` PASS: warm pools disqualified for Stage 1; **provisional Stage-1 recommendation = Candidate 3 cold-claim direct LUKS bind**; **Stage-3 multi-host hydration recommendation = Candidate 4 `git-data` one-time host hydration onto LUKS + cold-claim**). Closing `#9864` requires one uncontended `S9-3` verification (`git clone`, `gitWorkingTreeCycle`, and `bun 1.5.0` offline install + `bun test` on dm-crypt `ext4` at local `1-min loadavg < 8` OR added to the `cpx32` conformance runner, since `apps/web-platform/test/s0-cpx32-conformance-spike/run-cpx32-bundled.mjs` currently does not run `bun 1.5.0` or `gitWorkingTreeCycle`).

## Capture Identity & Execution Environment

- **Run ID:** `s9-local-ext4-20261230` (`2026-12-30T11:05:47Z`)
- **Canonical CLO-C2-Redacted Report SHA-256 (`s9.warmpool.v1`):** `3855b91673d57aa800b33ffd57cef1cbeb5189a8039650670223080c92b02e1e`
- **Substrate:** Pinned rootless gVisor `runsc` `release-20261226.0` (`--platform=systrap --ignore-cgroups --network=none --host-uds=open --directfs=true --overlay2=root:self --rootless`, binary SHA-256 `06e29aac4d74d9f23d68b3c1c23a760e62b78446908b8d8ef3620130a026eeb4`, sibling `gvisor-bin/gvisor_sentry` SHA-256 `8e3d3ab807d599577de5798770c0a954024896c68240589414819f4398faf0e7`, both `O_NOFOLLOW`-verified) on real dm-crypt `ext4` (`/data`, `/dev/mapper/shared`, magic `0xef53`), `bun 1.5.0`, `node 26.15.1`.
- **Host Load Disclosure:** Shared 16-core Linux dev host experienced heavy concurrent sibling CI load (`45.68 45.06 49.65 39/3300` at run start -> `69.20 56.57 53.17 74/3374` during split diagnostic), inflating `systrap` syscall-heavy I/O and causing even native `ext4` `gitWorkingTreeCycle` to spike `10.5x` (`274.36 ms` p50 -> `2,870.26 ms` p95).
- **Incremental Spend:** `$0.00` (zero cloud VMs/volumes provisioned, zero `expenses.md` edits, zero production/infra/legal file mutations).
- **Quarantined Harness & Offline Verification:** `apps/web-platform/test/s9-warm-pool-luks-spike/` (`4/4` Vitest files, `27/27` tests PASS after review hardening; strict `eslint.test-dirs.config.mjs --no-inline-config --max-warnings=0` and main `eslint` `0` errors/warnings; initial pre-fix build also verified all `9` sibling spike `boundary-guard.test.ts` suites, `repo-wide-containment.test.ts`, `bwrap-test-wrapper.test.ts`, `tsc --noEmit`, and `fixture-env-adoption.test.sh` `26/26` PASS; full CI battery gates merge per operator `ci-is-the-gate` constraint under host contention).

## Verbatim Pre-Run Criteria Scoreboard (`S9-1`–`S9-7`, Run `s9-local-ext4-20261230`)

| Gate | Verbatim Verdict | Pre-Run Locked Threshold (`ADR-355`, CTO `T1`–`T4`) | Verbatim Live Measurement |
|---|---|---|---|
| **S9-1** | **PASS** | Pinned `runsc` + `gvisor_sentry` `O_NOFOLLOW` SHA-256; `bigint` `statfs` rejects `tmpfs`/`ramfs` on workspace/scratch/`runsc` root; device-free OCI, `RLIMIT_NPROC=256`, zero `rbind`, broad-root guard | `runsc=release-20261226.0`, `pin=true`, `sentry=true`, `fs=ext4(0xef53)` across workspace/C4-scratch/`runsc`-root, `deviceFreeOci=true`, `RLIMIT_NPROC=256`, `zeroRbind=true`, `broadRootGuard=true` |
| **S9-2** | **PASS** | `N >= 7` + 1 warmup cyclic interleaved; Candidate 3 cold ready `p95 <= 1,500 ms` (`max <= 3,000 ms`), first-token `p95 <= 2,000 ms` (`max <= 3,500 ms`); warm pool requires BOTH `>= 300 ms AND >= 25%` (CTO T1) + CPO C1 `>= 1,000 ms` flag | Candidate 3 cold ready `p50=791.79 ms` / **`p95=1,240.37 ms`** (`max=1,240.37 ms`, tight margin `<20%` -> `requires_cpx32_verification=true`), first-token `p50=943.98 ms` / **`p95=1,358.60 ms`** (`auth=29.07`, `bundle=41.37`, `ready=1,204.43`, `sse=248.54 ms`); Candidate 2 warm-exec floor `p95=772.70 ms` (saves `585.90 ms` / `43.13%`, `< 1,000 ms` CPO bar, no runtime mount); Candidate 4 warm sync-in (1,050 files) `p95=1,207.02 ms` (saves `151.58 ms` / `11.16%`, fails CTO T1 & CPO C1) |
| **S9-3** | **FAIL** *(load `45.68`–`69.20`)* | Alternating native/`runsc` (`N >= 5` + 1 warmup) on dm-crypt `ext4`: `git clone` `<= 6.0x & <= 2,000 ms`; `git` cycle `<= 6.0x & <= 1,000 ms`; mandatory `bun 1.5.0` offline install + test `<= 5.0x & <= 10,000 ms`, `0` `SIGABRT`/`ENOSYS`; host persistence | `git clone` (`1,050` files): native `252.48/641.06 ms`, sandbox **`3,706.82/5,344.51 ms`** (`ratioVsNativeP50=14.68x`, **`ratioVsNativeP95=8.34x`**); `git` cycle: native **`274.36/2,870.26 ms`** (`10.5x` native load spike), sandbox **`3,195.08/6,971.91 ms`** (`ratioVsNativeP50=11.65x`, **`ratioVsNativeP95=2.43x`**); `bun 1.5.0` (`24` `.tgz` pkgs / `576` files + `4` `bun:test`): **`0` `SIGABRT`, `0` `ENOSYS`, `errorCode=null`, `hostPersistence=true`**, native `133.51/215.35 ms`, sandbox **`1,492.81/1,738.07 ms`** (`5.75x` under `10,000 ms` ceiling; split at load `69.20`: `bun install = 1,080.5 ms`, `bun test = 638.8 ms`), `ratioVsNativeP50=11.18x`, **`ratioVsNativeP95=8.07x`** vs `<= 5.0x` |
| **S9-4** | **PASS** | All 4 candidates evaluated honestly: C1 `structural_disqualifier_unrun_cloud_csi` matrix, C2 live `6/6` symlink blocks + interleaved floor, C4 3-tier `git-data` sync-in + CAS sync-back + delta-loss proof + Stage-1 vs. Stage-3 verdicts | C1 structural matrix complete (`EUR 0.572/mo`, `16`-vol cap, `65 s` live attach lag, zero fabricated timers); C2 `6/6` symlinks blocked across `--directfs=true`/`false` + `runscHasRuntimeMountSubcommand=false`; C4 3-tier `100/1,050/3,000` measured + `leaseGenCasSyncBack=true` + empirical delta loss proven (`committedRefSurvived=true, uncommittedLost=true, untrackedLost=true, checkpointRefLost=true`) |
| **S9-5** | **PASS** *(HARD SECURITY GATE)* | Live `PARKED` `runsc` pre-claim scan `0` leaks + `positiveControlFound=true` + `siblingEnoent=true`; `>= 12/12` `T10` mutations rejected with `0` launches/writes; irreversible slot machine | **`0` pre-claim leaks** (`rawHits=0, encodedHits=0`) across `9` live `PARKED` `runsc` surfaces (`positiveControlFound=true, siblingEnoent=true, tenantAPeerAliveDuringScan=true`); **`13/13` (`100%`)** adversarial `T10` mutations rejected with `0` launches and `0` bundle writes; irreversible `PARKED -> CLAIMING -> BOUND -> REAPED` verified |
| **S9-6** | **FAIL** *(cascaded from `S9-3`)* | Deterministic Stage-1/Stage-3 selection, fail-closed `tightMarginChecks` + `requires_cpx32_verification`, 4-candidate compliance matrix | Verbatim evaluator failed closed to `stage1=none_blocked_security_or_io` solely because `S9-3` failed under host contention (`tightMarginChecks=["s9_2_cold_ready_p95_ms"]`, `requires_cpx32_verification=true`, `stage3=candidate_4_git_data_host_hydration_plus_cold_claim`); CTO T5 records provisional Stage-1 = Candidate 3 pending uncontended `S9-3` |
| **S9-7** | **PASS** | `0` prod/shared-helper/legal edits, Guard 1 green, offline `< 15 s`, `$0.00`, `ADR-355` `proposed`, `0` lingering resources | `prodEdits=0`, `sharedHelperEdits=0`, `legalEdits=0`, Guard 1 green (`4/4` files / `25/25` tests), `$0.00`, `ADR-355` `proposed`, teardown audit **`0` lingering containers (`runsc list --quiet`), `0` sockets, `0` scratch dirs, `0` `/proc` PIDs** |

## Four-Candidate Comparative Matrix

| Candidate | Attach Mechanism | Claim-to-First-Token (`p95`, load `45.68`) | `T10` / Pre-Claim Isolation | Legal (`#13173` / `ADR-119` / `ADR-338`) | Ops / COGS (`cpx32` / `git-data`) | Stage-1 Verdict | Stage-3 Verdict |
|---|---|---|---|---|---|---|---|
| **Candidate 1** | CSI / hot-attach per-tenant block/LUKS volume | `structural_disqualifier_unrun_cloud_csi` (live Hetzner attach lag measured `65 s` in `cloud-init-git-data.yml:1197-1199`) | Fails gVisor zero-device ban (`linux.devices=[]`, `CVE-2026-96812`) & k8s immutable `Pod.spec.volumes` | Per-tenant LUKS key escrow & Art. 17 volume-destroy orchestration required | `EUR 0.572/mo` net per 10 GB min (`EUR 0.0572/GB/mo` live `2026-12-27`), `16`-vol/server cap (`<= 15` tenants) | **REJECTED** (structural disqualifier) | **REJECTED** |
| **Candidate 2** | Late host bind-mount via gofer / `--directfs=true` / `virtiofs` | Warm-exec floor `772.70 ms` (saves `585.90 ms` / `43.13%` vs. cold `1,358.60 ms`; `< 1,000 ms` CPO C1 bar; excludes actual late mount) | Live `runsc` blocked `6/6` symlink escapes (`--directfs=true` & `false`); `runsc` has no runtime `mount` subcommand; host `mount --bind` + `rslave` requires `CAP_SYS_ADMIN` & breaks `S2` non-`rbind` OCI | LUKS2 compatible if bound on `/dev/mapper/workspaces`, but weakens OCI isolation posture | `1–2` idle warm slots tax `25%–50%` of `8 GiB` `cpx32` `5120M` slice (`maxActiveSessions=4`, `+33%–100%` compute COGS); `virtiofs` already failed `S1b` (`18.64x`/`10.61x`) | **REJECTED** (zero unprivileged runtime mount + `CAP_SYS_ADMIN` + `cpx32` slot tax) | **REJECTED** |
| **Candidate 3** | **Cold-claim direct per-tenant LUKS bind (no warm pool)** | Ready `1,240.37 ms` (`p50=791.79 ms`); first-token **`1,358.60 ms`** (`p50=943.98 ms`; `S2-1` lower-load ready `230.0 ms` p95) | **STRONGEST:** zero pre-claim exposure (`0` leaks across `9` surfaces, `posCtrl=true`), `13/13` `T10` rejected, binds only `<realTenantRoot>/<tenantId>/<workspaceId>` at OCI creation | Fully compliant: direct LUKS2 `/dev/mapper/workspaces` (`#13173`), zero unencrypted copy, full `ADR-338` `workspaceReapRoots` erasure | Zero idle RAM tax (`4/4` active sessions on `cpx32`), zero host `CAP_SYS_ADMIN`, satisfies CFO Kill-Switch `K3` | **PROVISIONAL PRIMARY** *(pending uncontended `S9-3`)* | **PRIMARY PER-SESSION ATTACH** (after Stage-3 host hydration) |
| **Candidate 4** | Workspace sync-in from `git-data` (`git-data-host`) into warm slot | `1,050`-file warm sync-in first-token **`1,207.02 ms`** (saves only `151.58 ms` / `11.16%`, failing CTO T1 `>= 300 ms AND >= 25%` & CPO C1 `>= 1,000 ms`) | Host-side `authorizeGitDataFetch` (`is_workspace_member` 3-state fail-closed) + `git-data-pre-receive.sh` CAS (`lease-gen < storedMax` rejected, `===` idempotent retry, D0 ref namespace) verified; empty pre-claim slot `0` leaks | Must sync onto verified dm-crypt `ext4` scratch (never `overlayfs`/`tmpfs` per `#13173`), **empirically loses uncommitted edits, untracked files, & `refs/checkpoints/*`** (`ADR-119` fact 3 sole-copy signup workspaces), and Stage-3 cattle hosts require drain/quiesce/checkpoint-sync plus `ADR-338` `workspaceReapRoots` / Decision 4 retirement | `git-data` (`cpx22`, `2 vCPU / 4 GiB` swapless) caps client concurrency at `GIT_DATA_MAX_CONCURRENT = 2`; remote SSH RTT + queueing add on top of local zero-RTT lower bound | **REJECTED for per-claim attach** (data loss + `< 152 ms` savings + `git-data` contention) | **ADOPTED for Stage-3 `ADR-068` one-time cattle-host hydration onto LUKS** *(subject to drain/checkpoint-sync & `ADR-338` prerequisites)* |

## Candidate 4 Three-Tier `git-data` Sync-In Curve (Zero-RTT Local Bare-Store Lower Bound)

Measured on verified dm-crypt `ext4` scratch (`0xef53`, `N = 5` timed iterations + 1 warmup per tier). **Parity disclosure:** these figures are the **zero-RTT local bare-store lower bound**; production remote `git-data` (`cpx22`, `2 vCPU / 4 GiB` swapless) adds SSH RTT and `GIT_DATA_MAX_CONCURRENT = 2` queueing (`120 s` fail-soft shed).

| Repo Tier | File Count | Sync-In `p50` (ms) | Sync-In `p95` (ms) | Sync-In `max` (ms) | CAS Sync-Back `p50` (ms) | CAS Sync-Back `p95` (ms) | Scratch FS |
|---|---:|---:|---:|---:|---:|---:|---|
| `small_100` | `100` | `79.52` | `99.98` | `99.98` | `119.36` | `256.42` | `ext4` (`0xef53`) |
| `medium_1050` | `1,050` | `260.87` | `425.12` | `425.12` | `128.02` | `241.16` | `ext4` (`0xef53`) |
| `large_3000` | `3,000` | `336.30` | `520.80` | `520.80` | `220.87` | `311.76` | `ext4` (`0xef53`) |

- **Empirical Delta-Loss Proof (production refspec `refs/heads/*` + `refs/tags/*`):** `committedRefSurvived = true`, `uncommittedLost = true`, `untrackedLost = true`, `checkpointRefLost = true`. Per-claim sync-in therefore destroys uncommitted working-tree state and `refs/checkpoints/*`, confirming CTO Ruling `T3`: reject Candidate 4 for Stage-1 per-claim attach and reserve it strictly for Stage-3 `ADR-068` one-time cold cattle-host hydration onto the host's LUKS `/dev/mapper/workspaces` volume.

## Threat `T10` Adversarial Negative-Control Ledger (`S9-5` PASS — `13/13` Rejected, `0` Launches / `0` Bundle Writes)

| # | Mutation ID | Expected / Observed Rejection Code | Launches | Bundle Writes |
|---|---|---|---:|---:|
| 1 | `m01_cross_tenant_workspace_swap` | `workspace_snapshot_diverged` | `0` | `0` |
| 2 | `m02_forged_ed25519_sig` | `claim_invalid_signature` | `0` | `0` |
| 3 | `m03_replayed_jti` | `claim_replayed` | `0` | `0` |
| 4 | `m04_backward_clock_step_jti_rewind` | `claim_expired` (monotonic `maxSeenNowMs`) | `0` | `0` |
| 5 | `m05_postdated_claim` | `claim_postdated` | `0` | `0` |
| 6 | `m06_wrong_boot_id` | `claim_boot_id_mismatch` | `0` | `0` |
| 7 | `m07_wrong_caller_uid` | `caller_uid_mismatch` | `0` | `0` |
| 8 | `m08_claim_secret_in_argv_env` | `claim_secret_in_argv_or_env` | `0` | `0` |
| 9 | `m09_symlink_bind_indirection` | `mount_indirection_symlink` | `0` | `0` |
| 10 | `m10_aba_snapshot_epoch_switch` | `workspace_snapshot_diverged` | `0` | `0` |
| 11 | `m11_double_claim_bound_slot` | `slot_already_claimed` | `0` | `0` |
| 12 | `m12_reaped_slot_attach_and_recycle` | `slot_recycle_forbidden` | `0` | `0` |
| 13 | `m13_git_data_non_member_and_stale_lease_gen` | `git_data_non_member` / `git_data_membership_indeterminate` / `stale_lease_gen` *(verbatim capture `3855b916...` tested `5 <= 5`; post-capture review hardening aligned fence to `4 < 5` stale reject, `5 === 5` idempotent retry, + D0 ref namespace matching `git-data-pre-receive.sh`, verified offline)* | `0` | `0` |

## Additional Empirical Runtime & Review-Hardening Notes

- **Rootless `runsc create` Unsupported (`release-20261226.0`):** Executing `runsc --rootless create` exits `128` with `Rootless mode not supported with "create"`. Long-lived rootless warm containers must therefore launch via `runsc --rootless run` (`/usr/bin/sleep 3600` PID 1) + `runsc --rootless exec` readiness sync, while production system-bus `runsc` on `cpx32` runs without `--rootless`.
- **Post-Capture Review Hardening (Harness Verified Offline + Partial Live):** Following the 14-seat review of `s9-local-ext4-20261230`, the S9 harness was hardened to recursively read bounded file contents (not just filenames) and a real planted `pos-control.txt` file in `preclaim-scan.cjs`, stamp Candidate 3 `tFirstToken` on streaming `FIRST_TOKEN_OK` stdout before container teardown, add `noexec` to `/tmp` & `/home/sandbox`, ban `overlayfs`/`hugetlbfs`/`fuse` in `assertBlockBackedFilesystem`, align `verifyGitDataPushFence` with `apps/web-platform/infra/git-data-pre-receive.sh` (`===` idempotent retry + D0 namespace check), wire live `S9-7` Vitest/git/`ADR-355` checks, and register `scratchDir` immediately via `onScratchDirCreated` (empirically verified leaving `0` leaked scratch dirs when host contention spiked to `loadavg 134.16` during the post-fix rerun). Because CTO Ruling `T5` already keeps `#9864` OPEN pending an uncontended run (`loadavg < 8`), `s9-local-ext4-20261230` remains the verbatim Phase-A record and the next uncontended run exercises the hardened harness end-to-end.

## Hardware-Parity Disclosure & `#9864` Discharge Criteria (CTO Ruling `T5`)

- **Local-vs-`cpx32` Parity Caveats:**
  1. Local shared developer hardware (`loadavg 45.68 -> 69.20` on 16 cores, local NVMe dm-crypt `ext4`) differs from dedicated Hetzner Cloud EU `hel1` `cpx32` (`4 vCPU / 8 GiB`, network-attached LUKS volume); `requires_cpx32_verification` is **`true`** (`tightMarginChecks` covers both `< 20%` margins and breached ceilings).
  2. `apps/web-platform/test/s0-cpx32-conformance-spike/run-cpx32-bundled.mjs` currently tests `git clone` (`S0-2`) and streaming (`S2-8`), and does **not** yet run `bun 1.5.0` or `gitWorkingTreeCycle`.
- **Stage-3 Candidate 4 Prerequisites (`ADR-068` / `ADR-119` / `ADR-338`):**
  1. Before promoting Candidate 4 one-time cattle-host hydration in Stage 3, executor drain/quiesce must commit or replicate active uncommitted edits and `refs/checkpoints/*` (closing `ADR-119` fact 3 sole-copy data loss).
  2. Hydrated cattle-host LUKS directories MUST be registered under `ADR-338` `workspaceReapRoots` and retired under `ADR-338` Decision 4 disk-destruction / roster-retirement rules so GDPR Art. 17 erasure stays complete.
- **Exact Discharge Criteria & Verbatim Rerun Command to Close `#9864` (CTO `T5`):**
  1. Run one uncontended `$0.00` pass of the hardened `run-s9-live.ts` on dm-crypt `ext4` at `1-min loadavg < 8` (or extend `run-cpx32-bundled.mjs` on dedicated `cpx32` with `bun 1.5.0`, `gitWorkingTreeCycle`, and the hardened `S9-5` live pre-claim scan) clearing `7/7` `S9-1`–`S9-7`:

     ```bash
     cd apps/web-platform && ./node_modules/.bin/tsx \
       test/s9-warm-pool-luks-spike/run-s9-live.ts \
       --runsc "$HOME/.cache/soleur/runsc-release-20261226.0/runsc" \
       --bench-dir /data/tmp/s9-bench-ext4 \
       --run-id s9-local-ext4-uncontended \
       --out /tmp/s9-uncontended-report.json
     ```

     - **Exit codes:** `0` (`PASS`), `1` (`CRITERIA_OR_VACUITY_FAIL`), `2` (`CONFIG_OR_STORAGE_GUARD_FAIL`), `3` (`SUBSTRATE_UNAVAILABLE`).
     - **Machine-readable stderr markers:** `S9_CONFORMANCE_VERDICT=<PASS|FAIL> S9_CONFORMANCE_SHA256=<64-hex> PASSED=<n>/7` (canonical `s9.warmpool.v1` JSON printed to stdout and written to `--out`).
  2. If that uncontended run clears `gitClone` (`<= 6.0x & <= 2,000 ms`), `gitWorkingTreeCycle` (`<= 6.0x & <= 1,000 ms`), and `bun 1.5.0` functional + absolute latency (`0` `SIGABRT`/`ENOSYS`, `p95 <= 2,000 ms`) while `bun` ratio alone stays `> 5.0x` solely due to a `~130–220 ms` native `bun` denominator, record an explicit append-only CTO ratio ruling backed by uncontended measurements (mirroring `S1a-2` -> CTO `R1`).
