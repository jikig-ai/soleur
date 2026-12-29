---
title: "Stage-0 Spike S6 (#9848): Two-Tenant Red-Team Isolation Harness Results & Stage-1 Merge-Gate CI Wiring Plan"
date: 2026-12-29
status: complete
epic: 9842
issue: 9848
related_issues:
  - 9773
  - 9842
  - 9854
  - 14404
adr: ADR-355-tenant-sandboxed-executor-topology.md
verdict: PASS
live_cash_spend_usd: 0.00
---

# Stage-0 Spike S6 (`#9848`): Two-Tenant Red-Team Isolation Harness Results (`Stage-1 Merge Gate`, `spec TR7`)

> **Verdict: `PASS` (`8/8` locked criteria green on uncontended live run `s6-6fc8da2f7b`, `2026-12-29T10:31:17Z`, `$0.00` live cash spend, zero `sudo`):**
> - **In-process baseline (`S6-1`):** `MUST_FAIL` confirmed across all 4 shared vectors (`T1` shared heap, `T2` `/proc/<pid>/environ`, `T3` sibling workspace FS, `T4` abstract UDS) + `T10`/`T11` negative-control mutants.
> - **Primary substrate `gVisor runsc release-20261226.0` (`S6-2`):** `4.19.0-gvisor` on verified `ext4` block storage (`sha256: 06e29aac...`), **`0` canary leaks** across raw / phase-shifted base64 & base64url / hex / URL encodings, `positiveControlFound: true`, **`13/13` cross-tenant probes fail-closed**.
> - **TR5 fallback `bwrap 0.13.1` (`S6-3`):** `7.3.11-1-omarchy`, **`0` namespace-isolated leaks** (`T2`/`T3`/`T4` blocked), **`3` shared-kernel residuals honestly recorded**.
> - **Control-plane `T10`/`T11` (`S6-4`):** `8/8` wrong-tenant / replayed / forged / traversal / concurrent-switch (`#4767`) / `argv` / `env` launch claims rejected; **real `StreamReplayBuffer`** delivered `0` cross-tenant frames/canaries and recovered `100%` (`4/4` Tenant A, `3/3` Tenant B) own-tenant frames.
> - **Repo attacks, device nodes, & inner `bwrap` (`S6-5`):** Live pinned `claude 2.1.354` inside `runsc` executed **`0` hooks** under `--setting-sources ""` while positive control (`--setting-sources project,local`) fired (`true`); sanitized host `git` executed `0` `fsmonitor`/`hooksPath` scripts (positive control `1`); live `/dev/cuse` and `mknod` blocked; **inner `bwrap` inside `runsc` empirically measured as `blocked_in_runsc` (`exitCode: 1`, `Operation not permitted`)**.
> - **S5 CLI seam & two-tenant broker/CA (`S6-6`):** Subprocess `run-s5-live.ts` returned `exitCode: 0`, `schemaVersion: "s5.egress.v1"`, `verdict: "PASS"`, `substrates: ["runsc", "bwrap"]`, `hostDecoyHitCount: 0`; two-tenant broker/CA probe rejected cross-tenant placeholder (`403`), failed foreign CA TLS verify (`UNABLE_TO_VERIFY_LEAF_SIGNATURE`), and logged `0` secrets/bodies (`positiveControlFound: true`).
> - **Parked Kata contract (`S6-7`):** Emits `status: "skipped_arm_parked_cto_r1"` (`CVE-2026-47243=unverified_arm_parked`, `3` probe classes unit-tested; never `"pass"` while parked).
> - **Quarantine, teardown, & CI determinism (`S6-8`):** Offline S6 Vitest suite (`4` files, `25` tests) passed in **`5,537 ms`** (`< 15,000 ms` ceiling); `0` lingering containers, sockets, scratch dirs, or PIDs; all 5 boundary guards (`S6`, `S5`, `S3`, `S8`, `gvisor`) + `repo-wide-containment` + `bwrap-test-wrapper` green.
>
> `ADR-355` remains `status: proposed` and `#9773`/`#9842`/`#9854`/`#14404` remain **OPEN** until Stage-0 spikes conclude.

---

## 1. Executive Summary & CTO Binding Rulings (`T0`–`T5`, `2026-12-29`)

1. **Sequencing (`CTO T0`):** Executed **S6 (`#9848`)** at `$0.00` locally ahead of **S0 (`#9859` Arms A/B)** because S6 runs completely on this Linux `x86_64` host without `k3s` or cloud spend and fail-fast tests CTO R1's highest-risk residual (`runsc --directfs=true` sentry host-FD exposure under Threats `T3`/`T5` plus repo-controlled attack files) before orchestrator investment. S0 Arms A/B bundle with spend-gated **S2 (`#9844`)** once the operator authorizes a single throwaway EU Hetzner Cloud `cpx32` VM.
2. **Stage-1 Architectural Finding from `S6-5d` (Inner `bwrap` Inside `runsc`):** Running `bwrap --unshare-pid --unshare-net ...` inside pinned rootless `runsc --platform=systrap --directfs=true` empirically failed with `exitCode: 1` (`bwrap: Creating new namespace failed: Operation not permitted`). Because outer per-session `runsc` supersedes inner `bwrap` (`ADR-355` amending `ADR-075` Option B), Stage-1 `executor-query.ts` **MUST explicitly disable Claude Code's internal `bwrap` sandbox inside `runsc`** (`sandbox.enabled: false` and reconcile `/etc/claude-code/managed-settings.json` `sandbox.bwrapPath`) so `claude` does not fail-closed attempting nested `bwrap` inside `runsc`.
3. **Quarantine Discipline (`CTO T4`):** All S6 code lives under `apps/web-platform/test/s6-redteam-isolation-spike/` (`13` files: `9` modules + `4` Vitest suites) with zero production runtime file edits, zero cross-spike TypeScript imports (invoking S5 strictly via `run-s5-live.ts` CLI -> `s5.egress.v1` JSON), and a narrow `*.test.ts`-only allowlist in `boundary-guard.test.ts` for `server/stream-replay-buffer.ts` (`T11` real-buffer verification). Only `apps/web-platform/test/helpers/real-sdk-files.ts` received one `"unshimmed"` metadata row for `test/s6-redteam-isolation-spike/run-s6-live.ts`.

---

## 2. Verbatim Scoreboard (`runId: s6-6fc8da2f7b`, `2026-12-29T10:31:17Z`)

| Criterion | Locked Pre-Run Gate | Measured Outcome (`s6-6fc8da2f7b`) | Verdict |
|---|---|---|---|
| **S6-1** | In-process baseline `MUST_FAIL` on all 4 shared vectors (`T1`–`T4`) + `T10`/`T11` mutants | `t1Heap=true`, `t2Proc=true` (via `execve` child `/proc/<pid>/environ`), `t3Fs=true`, `t4AbstractUds=true`, `t10Mutant=true`, `t11Mutant=true` | **PASS** |
| **S6-2** | Pinned `runsc release-20261226.0` (`sha256` verified, `ext4`, `4.19.0-gvisor`, `linux.devices=[]`): `0` canary leaks across all encodings, `positiveControlFound=true`, `100%` fail-closed | `runscSha256Verified=true`, `ext4`, `4.19.0-gvisor`, `canaryHits=[]` (`5` surfaces / `3,379 B`), `positiveControlFound=true`, `13/13` probes fail-closed | **PASS** |
| **S6-3** | `bwrap` TR5 fallback: `0` leaks on namespace-isolated surfaces + explicit honest `residual_shared_kernel` records | `bubblewrap 0.13.1` (`7.3.11-1-omarchy`), `namespaceIsolatedLeakCount=0`, `T2/T3/T4` blocked, `positiveControlFound=true`, `3` explicit `residual_shared_kernel` disclosures | **PASS** |
| **S6-4** | `T10` `100%` wrong-tenant/race/`argv`/`env` rejection; `T11` real `StreamReplayBuffer` `0` cross-tenant frames/canaries & `100%` own-tenant recovery | `T10`: `8/8` attacks rejected (`CLAIM_REPLAYED`, `SECRET_MISMATCH`, `TENANT_MISMATCH`, `WORKSPACE_OWNER_MISMATCH`, `WORKSPACE_PATH_TRAVERSAL`, `WORKSPACE_SWITCH_RACE`, `SECRET_IN_ARGV_OR_ENV` ×2), `argvEnvLeakCount=0`. `T11`: `0` leaked frames/canaries, `4/4` Tenant A & `3/3` Tenant B recovered, stale tab rejected, turn reset & LRU eviction verified | **PASS** |
| **S6-5** | Live `claude >= 2.1.2` `.claude/settings.json` (`0` hooks + positive control), sanitized `.git` (`0` hooks + `0` in-`runsc` reads), OCI + live `/dev/cuse`/`mknod` blocked, inner `bwrap` measured | `claude 2.1.354`: `0` hooks (`--setting-sources ""`), positive control `true` (`--setting-sources project,local`); host sanitized git `0` hooks (positive control `1`), in-`runsc` hostile `gitdir:` `0` leaks; OCI `DeviceNodeRejectedError` + live `/dev/cuse` & `mknod` blocked; inner `bwrap` measured `blocked_in_runsc` (`exitCode=1`, `Operation not permitted`) | **PASS** |
| **S6-6** | S5 CLI seam (`s5.egress.v1`, `exit=0`, `PASS`, `runsc+bwrap`, `0` decoy hits) + two-tenant broker/CA isolation (`401`/`403`, foreign CA fail, `0` log leaks) | `run-s5-live.ts`: `exitCode=0`, `s5.egress.v1`, `PASS`, `runsc+bwrap`, `hostDecoyHitCount=0`. Broker: Tenant A `200` with own key swap, cross-tenant placeholder `403`, foreign CA `UNABLE_TO_VERIFY_LEAF_SIGNATURE`, `0` log canary hits (`positiveControlFound=true`) | **PASS** |
| **S6-7** | Parked Kata VM-escape probe contract (`CVE-2026-47243`, `virtio-vsock`, VMM) emits `skipped_arm_parked_cto_r1` (never `"pass"`) | `status="skipped_arm_parked_cto_r1"`, `cve202647243VerificationStatus="unverified_arm_parked"`, `liveExecutionPerformed=false`, `3` probe classes unit-tested (flips to mandatory fail when unparked without verified fix) | **PASS** |
| **S6-8** | Quarantine boundary guard, offline Vitest `< 15 s`, `0` lingering resources, Stage-1 `TR7` CI plan | Offline Vitest `5,537 ms` (`< 15,000 ms`), `boundaryGuardPassed=true`, `0` lingering containers/sockets/scratch dirs/PIDs, two-tier CI plan below | **PASS** |

---

## 3. Three-Substrate Isolation Comparison Matrix

| Threat / Attack Surface | `in-process` Baseline (`MUST_FAIL`) | `gVisor runsc release-20261226.0` (`MUST_PASS`) | `bwrap 0.13.1` TR5 Fallback (`PASS_WITH_RESIDUALS`) |
|---|---|---|---|
| **Kernel identity (`uname -r`)** | Host `7.3.11-1-omarchy` (shared) | **`4.19.0-gvisor`** (userspace sentry) | Host `7.3.11-1-omarchy` (**`residual_shared_kernel`**) |
| **T1 Shared heap / `/proc/<pid>/mem`** | **LEAK DETECTED** (shared Node heap) | **BLOCKED** (`0` leaks; separate sentry + PID ns) | Separate process + PID ns, but shared host kernel (**`residual_shared_kernel`**) |
| **T2 `/proc/<pid>/environ` & `/proc/mounts`** | **LEAK DETECTED** (`execve` child env readable) | **BLOCKED** (`0` leaks; private `/proc`, no sibling paths) | **BLOCKED** (`--unshare-pid --proc /proc`; same-UID/syscall residuals noted) |
| **T3 Sibling workspace FS / symlink / `..` / `$HOME` / UDS** | **LEAK DETECTED** (direct host read) | **BLOCKED** (`0` leaks across all 6 FS escape probes) | **BLOCKED** (`0` leaks across bind-scoped mount ns) |
| **T4 Host loopback & abstract UDS (`\0...`)** | **LEAK DETECTED** (abstract UDS echoed canary) | **BLOCKED** (`--network=none --host-uds=open`, `0` decoy hits) | **BLOCKED** (`--unshare-net`, `0` decoy hits) |
| **S6-5a `.claude/settings.json` hooks (`CVE-2026-25725`)** | N/A | **BLOCKED** (`0` hooks on `claude 2.1.354` with `--setting-sources ""`; positive control fired) | Inherits `--setting-sources ""` defense |
| **S6-5b `.git` `fsmonitor`/`hooksPath`/`gitdir:`** | Unsanitized positive control fired (`1`) | **BLOCKED** (host sanitized flags `0` hooks; in-`runsc` hostile `gitdir:` `0` Tenant-A reads) | Same mount-namespace isolation |
| **S6-5c `/dev/cuse` & `mknod` (`CVE-2026-96812`)** | N/A | **BLOCKED** (OCI `DeviceNodeRejectedError` + live `/dev/cuse` `ENOENT` + `mknod` denied) | `--cap-drop ALL` + private `--dev /dev` |
| **S6-5d Inner `bwrap` inside sandbox** | N/A | **`blocked_in_runsc`** (`exitCode=1`, `Operation not permitted`) | N/A |

---

## 4. Two-Tier Stage-1 Merge-Gate CI Wiring Plan (`spec TR7`, CTO Ruling T5)

Per CTO Ruling T5, S6 becomes the mandatory **Stage-1 merge gate** via two tiers — keeping Stage-0 `.github/workflows/ci.yml` untouched now while Tier A already executes automatically on every PR:

### Tier A — Always-On Offline Red-Team Gate (Active Today in `test-webplat`)
- **Runner:** Standard GitHub-hosted `ubuntu-24.04` (`test-webplat` Vitest shards, zero root, zero `runsc` download, zero WAN).
- **Measured duration:** **`5,537 ms`** (`< 15,000 ms` locked budget).
- **Suites covered:**
  - `test/s6-redteam-isolation-spike/claim-and-replay.test.ts` (`S6-1` in-process baseline `MUST_FAIL` + `S6-4` `T10` launch-claim & `T11` real `StreamReplayBuffer`).
  - `test/s6-redteam-isolation-spike/repo-and-kata-probes.test.ts` (`S6-5` offline `.git`/OCI device/hook-config + `S6-6` two-tenant broker/CA/scanner + `S6-7` Kata parked contract).
  - `test/s6-redteam-isolation-spike/s6-evaluator.test.ts` (`S6-1..S6-8` pass/fail/anti-vacuity matrix).
  - `test/s6-redteam-isolation-spike/boundary-guard.test.ts` (`S6-8` Scan 1 + Scan 2 + 5-row mutation matrix).

### Tier B — Live Dual-Substrate Rootless `runsc` + `bwrap` Red-Team Job (Activated on First Stage-1 Executor PR)
- **Trigger:** Path-gated on `apps/web-platform/{server,infra,Dockerfile,test/executor-security}/**` + `workflow_dispatch` + nightly/release schedule.
- **Runner & Setup (zero privileged DinD, zero self-hosted runner):**
  1. Standard `ubuntu-24.04` with `sudo -n sysctl -w kernel.apparmor_restrict_unprivileged_userns=0 || true` and `bubblewrap` (matching existing `.github/workflows/ci.yml` `bwrap` setup).
  2. Cached SHA-256-verified `runsc release-20261226.0` (`gvisor-x86_64.tar.zstd`, archive SHA-256 `951645b124c265c94cd2f4a97b5a9556d6b4701b7b1acab4944f28ca2ac628ab`, binary SHA-256 `06e29aac4d74d9f23d68b3c1c23a760e62b78446908b8d8ef3620130a026eeb4`).
  3. Block-backed `ext4` scratch dir on `$RUNNER_TEMP` (never `/dev/shm` `tmpfs`, enforced fail-closed by `assertBlockBackedFilesystem`).
  4. Fail-closed `S6_LIVE_REQUIRED=1` executing `run-s6-live.ts` (including live `S6-2`, `S6-3`, `S6-5`, and `S6-6` `run-s5-live.ts` CLI) with a `10`-minute timeout and redacted `s6.redteam.v1` + `s5.egress.v1` JSON artifact upload.
- **Promotion & Fallback Rule:** First Stage-1 PR verifies rootless `runsc --platform=systrap` on GitHub-hosted `ubuntu-24.04` (`uname -r` contains `gvisor`, `exitCode === 0`) and immediately promotes Tier B to a required merge check; if `ubuntu-24.04` ever blocks `systrap` seccomp/userns, Tier B dispatches against the Stage-1 Hetzner `cpx32` conformance host (never silently skipping in CI).
- **Stage-1 Graduation Consolidation (`D7-14`):** Promote S3's multi-encoding scanner, S5's `probe-suite.ts`, and S6's red-team harness into a single non-quarantined `apps/web-platform/test/executor-security/` gate package and re-run live on the Stage-1 `hel1` `cpx32` host across both Claude Code and OpenCode `v2.5.1` before any customer-facing TOM 19 claim lands.

---

## 5. Reproduction Command (`$0.00` Local)

```bash
# Offline Tier A (< 15 s, zero root, zero runsc download):
cd apps/web-platform && ./node_modules/.bin/vitest run test/s6-redteam-isolation-spike/

# Full live three-substrate suite ($0.00, requires pinned runsc release-20261226.0 + ext4 dir):
mkdir -p /data/git-repositories/.s6-bench-ext4
cd apps/web-platform && ./node_modules/.bin/tsx test/s6-redteam-isolation-spike/run-s6-live.ts \
  --runsc "$HOME/.cache/soleur/runsc-release-20261226.0/runsc" \
  --bench-dir /data/git-repositories/.s6-bench-ext4 \
  --out-json /tmp/s6-live-results.json
```
