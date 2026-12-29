---
title: "feat(infra): add zero-SSH spend-capped Stage-0 cpx32 conformance & S0/S2 comparison IaC, workflow, and offline harness (Ref #9844, #9859)"
type: feat
date: 2026-12-29
slug: feat-stage0-cpx32-s2-s0-conformance
branch: feat-one-shot-9844-9859-s2-s0-cpx32
issue: 9844
refs: [9844, 9859, 9842, 9854, 9773, 14404, 14941]
priority: p1-high
domain: engineering
lane: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: false
---

# Add Zero-SSH Spend-Capped Stage-0 `cpx32` Conformance & S0/S2 Comparison IaC, AP-024 Workflow, and Offline Harness (Ref `#9844`, `#9859`, `#14941`)

## Overview

Per binding CTO Engineering Rulings `T1`–`T4` (`2026-12-29`) and in-session operator spend authorization `"approve bundled"` (`2026-12-29T20:06:31Z`, hard `$5.00` USD NTE cap, Ref `#14941`), this strictly non-mutating ("build it, test offline, do not fire live") PR (`#14954`) ships the complete zero-SSH, spend-capped disposable Hetzner Cloud EU `hel1` `cpx32` (`4 vCPU / 8 GiB`, `ubuntu-26.04`) Terraform root, manual AP-024 GitHub Actions workflow, fail-closed plan-shape guard, locked pre-run `S0-1..S0-6` criteria in `ADR-355`, `expenses.md` `approved-not-billing` row, and offline-tested bundled conformance harness covering:

1. **S2 Phase B (`#9844` — `S2-7` + `S2-8`):** Real `ubuntu-26.04` system-bus `ADR-161` transient scopes (`BindsTo=soleur-runsc-supervisor.service`, `MemoryHigh=infinity` / `MemoryMax=1024M` / `MemorySwapMax=0` / `TasksMax=256` / `OOMPolicy=stop`), dual `TasksMax`/`RLIMIT_NPROC` fork-bomb proof, fast `256M` OOM kill, `BindsTo=` kill-all cascade, `S0-OC` `MemoryMax=1024M` sizing parity (`460.2 MiB` peak / `309.4 MiB` steady RSS), uncontended `ext4` `directfs=true` `git clone` (`p50`+`p95`, `N=7`), `N=4` concurrent completion, AND mandatory CTO `T5` `S3-2` streaming-tail re-measurement (`socat` vs. pure-JS `.cjs` `node:http` persistent UDS bridge inside `runsc --network=none --host-uds=open`, `p50 <= 5 ms`, `0` drops, broker incremental `p95 <= 15 ms`, total `brokeredP95 <= 50 ms`, real `CUT_SHORT` TCP `RST` fidelity).
2. **S0 (`#9859` — Arm A vs. Arm B on ONE VM):** Sequential measurement of **Arm A** (bespoke supervisor + pinned `runsc` `release-20261226.0 --platform=systrap --directfs=true`) cleanly **BEFORE** `k3s` is installed, followed by **Arm B** (pinned `k3s` + `containerd-shim-runsc-v1` + pinned `kubernetes-sigs/agent-sandbox` + gVisor `RuntimeClass`) on the same throwaway `cpx32` VM, graded against locked pre-run numeric criteria `S0-1..S0-6` and a deterministic 12-month TCO decision formula.
3. **Carried-Forward `cpx32` Hardware Parity Checks (Pre-`k3s` on the Same VM):**
   - **S5 (`#9847`):** Host `inet` `OUTPUT` nftables belt-and-braces probe (`table inet soleur_stage0_egress_out`, UID-scoped, blocking `169.254.169.254`, RFC1918, CGNAT, and IPv6 ULA/link-local/v4-mapped while preserving allowlisted host `OUTPUT`, flushed cleanly before Stage 4/5).
   - **S6 (`#9848`):** Pre-LUKS `cpx32` `D7-14` two-tenant isolation parity confirmation (`T1`–`T4`, `0` canary leaks, positive control found, `/dev/cuse`+`mknod` blocked, `.git` traversal blocked, inner `bwrap` explicitly disabled inside `runsc`).

**Locked Non-Mutation Guarantees for PR `#14954`:**
- **$0.00 live spend & zero live cloud VM provisioning during this PR** (live run occurs only via post-merge `main`-only `workflow_dispatch` under reviewer-gated `environment: web-platform-infra-apply`).
- Zero edits to production runtime (`apps/web-platform/server/`, `apps/web-platform/lib/`), `apps/web-platform/infra/**`, `.github/workflows/apply-web-platform-infra.yml`, frozen Stage-3 legal files (`TC_VERSION = "2.6.2"`), or `opencode-stage3-wbs-v2.5.md`.
- Feature flags remain `FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`, `FLAG_CREDENTIAL_BROKER=0`.
- `ADR-355` stays `status: proposed`; issues `#9773`, `#9842`, `#9844`, `#9854`, `#9859`, `#14404`, `#14941` stay **OPEN** (`Ref` only, NEVER `Closes`).
- 100% file-disjoint from open sibling PR `#14923` (`apps/web-platform/test/s2-runsc-supervisor-spike/` untouched).

---

## Research Insights

### Premise Validation (Plan Phase 0.6)

All external premises and cited repo capabilities were verified live on `2026-12-29`:
- **GitHub issue/PR state (`gh issue view` / `gh pr view`):** `#9844` (OPEN), `#9859` (OPEN), `#14941` (OPEN), `#9842` (OPEN), `#9854` (OPEN), `#9773` (OPEN), `#14404` (OPEN). Sibling PR `#14923` (OPEN, `MERGEABLE`, `BLOCKED`, 22 files under `apps/web-platform/test/s2-runsc-supervisor-spike/` + `ADR-355` S2 section). Draft PR `#14954` (OPEN, draft).
- **Collision precheck (`collision-precheck.sh`):** Flagged open PRs `#14954` (this PR) and `#14923` (live sibling S2 Phase A PR — kept 100% file-disjoint per CTO Ruling `T4`).
- **Precedent root (`infra/web1-luks-rehearsal/`):** Verified `main.tf:1-82`, `rehearsal.tf:1-175`, `variables.tf:1-142`, `outputs.tf:1-42`, `main.test.sh:1-138`, `.pr-plan-skip`, `tests/rehearsal-guardrails.tftest.hcl`, `cloud-init-seed.sh:1-175`, `.github/workflows/web1-luks-rehearsal.yml:1-817`, `scripts/web1-luks-rehearsal-plan-shape.sh:1-308`, `tests/scripts/test-web1-luks-rehearsal-workflow.sh:1-375`, and `tests/scripts/lib/web1-luks-rehearsal-gate.sh:1-209`.
- **Hetzner live catalog & OS image:** `knowledge-base/operations/expenses.md:122` confirms `hel1` `cpx32` net `EUR 0.0481/hr`, Primary IPv4 `EUR 0.50/mo`; `apps/web-platform/infra/{bastion.tf,git-data.tf,inngest-host.tf,variables.tf}` confirm `ubuntu-26.04` is live across prod Hetzner hosts.
- **Public repo visibility:** `gh repo view --json visibility` confirms `jikig-ai/soleur` is `PUBLIC`, enabling commit-SHA-pinned `git fetch` in `cloud-init.sh` with zero GitHub tokens/PATs.
- **C4 parity:** `bash plugins/soleur/test/c4-count-parity.test.sh` passes cleanly on HEAD; `model.c4`, `views.c4`, `spec.c4` read in full (ADR-355 is explicitly noted at `model.c4` header as `proposed` and unmodeled until runtime topology changes).
- **Encryption-posture ledger (`scripts/lint-encryption-posture.py`):** `STORE_CLASS_KIND_ENUM = {"guest-luks-volume", "provider-bucket", "provider-db"}`. Because `infra/stage0-cpx32-conformance/` creates zero `hcloud_volume` and reuses the already-ledgered `soleur-terraform-state` R2 bucket, no new `encryption-posture-ledger.json` row is needed (verified by running `python3 scripts/lint-encryption-posture.py` during work).

### Property List & Cut List (Plan Phase 0.6b — Mechanism Minimality Gate)

**Property List:**
1. A disposable `hel1` `cpx32` (`ubuntu-26.04`) VM can be provisioned and unconditionally destroyed zero-SSH via Terraform + R2 remote state, provably isolated from prod network/Doppler/volumes and hard-capped at `<= $5.00` USD (`<= 4h`).
2. Every Terraform apply/destroy plan is gated fail-closed against a closed 4-resource + 1-data-source allowlist before execution.
3. On a single VM boot, S2 Phase B (`S2-7`/`S2-8`), S0 Arm A, S5 host `inet OUTPUT` nftables, and S6 pre-LUKS `cpx32` two-tenant isolation run cleanly BEFORE `k3s` is installed, followed by S0 Arm B (`k3s` + `agent-sandbox` + gVisor) with SHA-256-verified upstream binaries and secret-free Better Stack Logs readback.
4. Pre-run numeric criteria `S0-1..S0-6` and a deterministic Arm A vs. Arm B TCO decision formula are locked in `ADR-355` and unit-tested offline before any live run.
5. Zero live spend or cloud mutation happens during PR `#14954`, `expenses.md` accurately tracks `$0.00 | approved-not-billing`, and PR `#14954` stays 100% file-disjoint from open sibling PR `#14923`.
6. All 11 repo-wide CI registration surfaces (`infra-validation.yml`, `.pr-plan-skip` census, `SHARED_NATIVE_KEYS`, `r2-p4-fence`, `lint-betterstack-emitter-read`, `lint-orphan-consumed-workflows`, `lint-orphan-test-suites`, `guard-vacuity-floor`, `test-jump-holder-gate`, `test-all.sh` + affected/shard manifests) stay green.

**Cut List (mechanisms rejected before research/design):**
- Separate `hcloud_volume` / LUKS volume in `infra/stage0-cpx32-conformance/` -> unnecessary -> `cpx32` 160 GB NVMe local `ext4` already provides block-backed `ext4` parity and `infra/web1-luks-rehearsal/` already proves LUKS attach/detach.
- Inlining full benchmark scripts inside `cloud-init.sh` -> breaks 32 KiB `user_data` cap and CI testability -> `cloud-init.sh` clones exact pinned `repo_commit_sha` from public `jikig-ai/soleur` and executes the offline-tested committed harness.
- Importing TypeScript modules across `apps/web-platform/test/s2-runsc-supervisor-spike/` -> violates zero-cross-spike-import quarantine and deadlocks on PR `#14923` -> self-contained `apps/web-platform/test/s0-cpx32-conformance-spike/`.
- Creating a new GitHub environment -> unnecessary -> reuses proven AP-024 split (`web-platform-infra-apply` for `run`/`teardown_only`, unattended main-only `infra-privileged` for automatic `if: always()` `teardown`).
- Running `curl | sh` for `k3s` or `agent-sandbox` -> violates `ADR-355` T12 supply-chain pin -> direct release URL download + fail-closed `sha256sum -c` pre-exec.

### Key Institutional Learnings Applied

- **Disjoint root & R2 backend (`2026-12-23-cf-sandbox-trial-subroot-guard-surface-and-cloudflare-egress-adapter.md`, `2026-12-25-cf-sandbox-trial-live-probes-and-direct-rest-teardown.md`):** Never mention legacy R2 account ID even in comments (`r2-legacy-endpoint-shrink.test.ts`); use literal `working-directory` on `terraform destroy` steps (`terraform-target-parity.test.ts` G2); never run `terraform plan` under `-backend=false` in `preview` (`fmt`/`validate`/`test` only); active R2 state RW keys load via `./.github/actions/infra-credentials` (`soleur-infra-privileged/prd`).
- **AP-024 `if: always()` & concurrency (`2026-12-14-provider-skills-v2-fix-round-catches-mawk-merge-base-and-gha-always.md`, `2026-12-17-process-sub-exit-swallowing-symlink-trailing-slash-and-always-concurrency-lock.md`):** Use `cancel-in-progress: false` on workflow-level state concurrency; gate `teardown` on `always() && inputs.mode == 'run' && github.ref == 'refs/heads/main' && github.run_attempt == 1 && inputs.confirm == 'RUN-STAGE0-CPX32' && needs.run.outputs.validated == 'true'`.
- **Plan-shape JSON & shell safety (`2026-12-23-web1-mgmt-failover-plan-gate-and-manifest-kind-pins.md`, `2026-12-16-break-glass-wrapper-doppler-tfapply-delegation-and-jq-traps.md`):** Handle Terraform 1.10 empty `after_unknown` container skeletons; avoid `jq` `// null` false-coalescing; use Python strict JSON checks with `parse_constant` rejecting `NaN`/`Infinity`.
- **Better Stack query & emitter-read (`2026-12-09-node24-trixie-bwrap-stderr-and-betterstack-mode1-stub-blindspot.md`):** Pass single positional SQL starting with `SELECT` and ending with `FORMAT JSONEachRow`; validate ClickHouse JSONEachRow rows strictly (do not trust `rc == 0` alone); register workflow in `scripts/lint-betterstack-emitter-read.sh` `ALLOW` map citing field-scoped `JSONExtractString(raw, 'host_name')` + anchored message prefix.
- **Guard ratchets (`2026-10-06-a-new-anti-vacuity-floor-joins-the-meta-guard-and-a-fix-pass-must-be-audited-in-every-run.md`, `2026-12-15-subprocessors-parity-guard-and-shard-registration.md`):** Every new `*.test.sh` with a floor uses a literal integer `MIN_CASES`, independent call-site `cases=$((cases + 1))`, conservation check `passes + fails != cases`, direct `printf` + `exit 1` (never via `fail()`), positive control, and registers in the last `PROMOTED_FILES` assignment in `scripts/guard-vacuity-floor.test.sh`; update `DOUBLE_COVERED_ACK` in `scripts/lint-orphan-test-suites.sh`, `LINT_ORPHAN_BATTERY_PATHS`, `scripts/lint-orphan-consumed-workflows.txt`, and `suite-durations.tsv`/`suite-shard-legs.tsv` (or `scripts/regenerate-shard-manifest.py`).
- **Stage-0 gVisor / `ADR-161` / Ubuntu 26.04 traps (`2026-12-26-s1a-*`, `2026-12-27-s0-opencode-*`, `2026-12-27-s3-*`, `2026-12-27-s5-*`, `2026-12-29-s6-*`, `2026-08-03-the-verification-i-shipped-*`, `2026-12-23-ubuntu-2604-*`):**
  - Omit `MemoryHigh` (`MemoryHigh=infinity` / `memory.high=max`) with `MemorySwapMax=0` to prevent Linux cgroup v2 zero-swap reclaim livelock; read back `systemctl show` + cgroup v2 files; attach-before-allocate.
  - Non-double-counted `runsc` RSS formula via `/proc/<pid>/status`: `sum(RssAnon) + sum(max RssFile per exe) + max(RssShmem)`.
  - Separate streaming latency (`sampleMemory: false`) from memory sampling turns; run benchmarks uncontended.
  - Disable inner `bwrap` inside `runsc` (`sandbox.enabled: false`); never pass `--bare` on OAuth sessions.
  - Avoid copying/renaming Ubuntu 26.04 `uutils` multicall coreutils binaries (use shell wrappers if custom `comm` is needed).
  - `expenses.md` must have at most ONE `<!-- estimate verify_by=... -->` marker per row (`expenses-verify-by-check.sh`).
  - Never put literal `".."` traversal strings in imported TS helpers (`repo-wide-containment.test.ts` — construct dynamically) and never use literal `"web-1"` / `10.0.1.10` in new test fixtures (`web-hosts-generic.test.sh`).

---

## Open Code-Review Overlap

Checked `gh issue list --label code-review --state open --limit 200` against all candidate edited/created paths:
- `#14543` (`ci: deferred P3 review findings from #14513`) — **Acknowledge:** unrelated serial pricing guard / lane derivation concern; does not touch `stage0-cpx32-conformance`. Remains open.
- `#14354` (`infra runner: an early exit 0 in a suite skips its rows and its anti-vacuity floor`) — **Acknowledge:** concerns `apps/web-platform/infra/run-registered-suites.sh`, not our standalone root; our new `infra/stage0-cpx32-conformance/main.test.sh` and `tests/scripts/` suites include explicit `EXIT` traps / accounting conservation checks so they do not exhibit the defect. Remains open.
- `#14169` (`test(r2-state-move): pin the PII allowlist at the jq call site`) — **Acknowledge:** separate P3 refactor inside `plugins/soleur/test/r2-state-move.test.sh`; our PR only appends `"stage0-cpx32-conformance/terraform.tfstate"` to `S_NATIVE` matching `SHARED_NATIVE_KEYS`. Remains open.
- `#7942` (`Two mutation batteries in plugins/soleur/test/ are named *.mutation.sh and run in no gate`) — **Acknowledge:** pre-existing legacy file naming outside our scope. Remains open.

---

## Stack Skills

- `soleur:typescript-node`
- `soleur:architecture`
- `soleur:preflight`

---

## Technical Approach

### Architecture

```mermaid
flowchart TB
  subgraph CI["GitHub Actions: stage0-cpx32-conformance.yml (workflow_dispatch ONLY)"]
    Preview["preview job (AP-024: ZERO env, ZERO secrets)<br/>fmt + init -backend=false + validate + tf test + main.test.sh + budget check"]
    Run["run job (environment: web-platform-infra-apply)<br/>refs/heads/main + run_attempt==1 + confirm==RUN-STAGE0-CPX32<br/>plan -> plan-shape.sh apply -> apply -> poll Better Stack -> upload evidence"]
    Teardown["teardown job (if: always() && validated=='true')<br/>environment: infra-privileged (unattended main-only)<br/>plan -destroy -> plan-shape.sh destroy -> apply -> 6-endpoint Hetzner 0-orphan check"]
    Recover["teardown_only job (environment: web-platform-infra-apply)<br/>recovery destroy + 6-endpoint Hetzner 0-orphan check"]
    Run --> Teardown
  end

  subgraph TF["infra/stage0-cpx32-conformance/ (R2 key: stage0-cpx32-conformance/terraform.tfstate)"]
    Resources["Closed 4 managed + 1 data:<br/>tls_private_key, hcloud_ssh_key, hcloud_firewall (deny-all in),<br/>hcloud_server (cpx32/hel1/ubuntu-26.04, ipv4 only), data.hcloud_server_type"]
  end

  subgraph VM["Single Disposable Hetzner hel1 cpx32 (4 vCPU / 8 GiB, ubuntu-26.04, ZERO SSH)"]
    Boot["cloud-init.sh (< 8 KiB): clone pinned repo_commit_sha + SHA-256 verify upstream bins"]
    S1["Stage 1: Preflight & Native Baseline (ext4, AppArmor, git clone N=7, stream baseline)"]
    S2["Stage 2 (PRE-k3s): S2-7 cgroups/BindsTo + S0-OC 1024M sizing + S2-8 socat vs UDS-native + S0 Arm A"]
    S3["Stage 3 (PRE-k3s): S5 host inet OUTPUT nftables probe (UID-scoped, flushed cleanly)"]
    S4["Stage 4 (PRE-k3s): S6 pre-LUKS cpx32 two-tenant runsc isolation (inner bwrap disabled)"]
    S5["Stage 5 (POST-Arm-A): S0 Arm B (pinned k3s + containerd-shim-runsc-v1 + agent-sandbox + gVisor)"]
    Boot --> S1 --> S2 --> S3 --> S4 --> S5
  end

  Run -->|Terraform apply| Resources
  Resources -->|cloud-init user_data| Boot
  VM -->|curl -K - stdin HTTPS| BS["Better Stack Logs (s2457081, direct-POST JSON)"]
  Run -->|betterstack-query.sh --preserve-env| BS
```

### Bundled 5-Stage Sequential Execution Order on the Single `cpx32` VM (CTO Ruling `T3`)

All benchmark/conformance runner code lives under `apps/web-platform/test/s0-cpx32-conformance-spike/` so it is unit-tested offline in Vitest and checked out verbatim at exact `repo_commit_sha` during `cloud-init.sh`:

1. **Bootstrap (`infra/stage0-cpx32-conformance/cloud-init.sh`, `< 8 KiB`):**
   - `case "$-" in *x*) exit 78 ;; esac`, `umask 077`, unset proxy/SSLKEYLOG/curl override env vars, pin `BS_URL_PINNED="https://s2457081.eu-fsn-3.betterstackdata.com/"`, validate `HOST_LABEL` (`^soleur-stage0-cpx32-[0-9]+$`), `RUN_ID` (digits), `REPO_COMMIT_SHA` (40 lowercase hex), and Better Stack ingest credential shape.
   - `EXIT` trap shreds temporary credential/cloud-init user-data files (`/var/lib/cloud/instances/*/user-data*`, `/var/lib/cloud/instances/*/scripts/*`).
   - Install base OS packages (`git`, `curl`, `jq`, `zstd`, `socat`, `nftables`, `ca-certificates`, `uidmap`, `python3`, `nodejs` / Node 24/26 tarball or pinned Node binary + SHA-256 verification).
   - Clone `https://github.com/jikig-ai/soleur.git` (`--filter=blob:none --no-checkout`), `git fetch --depth 1 origin "${REPO_COMMIT_SHA}"`, `git checkout --detach "${REPO_COMMIT_SHA}"`, and assert `[[ "$(git rev-parse HEAD)" == "${REPO_COMMIT_SHA}" ]]` fail-closed.
   - Download & `sha256sum -c` verify pinned upstream binaries BEFORE execution (zero `curl | sh`):
     - `runsc` `release-20261226.0` (`06e29aac4d74d9f23d68b3c1c23a760e62b78446908b8d8ef3620130a026eeb4`) and sibling `gvisor_sentry` + `containerd-shim-runsc-v1` (pinned `release-20261226.0` SHA-256 fetched & verified during work phase and committed as non-placeholder 64-hex constant).
     - Pinned `k3s` `x86_64` release binary + SHA-256 (verified against upstream `sha256sum-amd64.txt` during work phase and committed).
     - Pinned `kubernetes-sigs/agent-sandbox` release manifest YAML + SHA-256 (verified during work phase and committed).
   - Execute `run-cpx32-bundled.mjs` (or `.sh` + `tsx`/Node runner), emitting compact secret-redacted `SOLEUR_STAGE0_CPX32` JSON checkpoints (`<= 16 KiB` each) to Better Stack Logs after each stage and a final `stage=complete` summary carrying a SHA-256 digest of the full report, then power off (`systemctl poweroff --no-block`).

2. **Stage 1 — Preflight & Native Baseline (Pre-`k3s`):**
   - Verify `ubuntu-26.04`, kernel version (`uname -r`), `sysctl kernel.apparmor_restrict_unprivileged_userns`, cgroup v2 (`memory`, `pids`, `cpu`), and `ext4` block storage (`statfs` rejecting `TMPFS_MAGIC`/`RAMFS_MAGIC`).
   - Run uncontended bare native `git clone --no-hardlinks` (`1,050` files, `1` warmup + `N=7` timed) and direct streaming baseline.

3. **Stage 2 — S2 Phase B (`S2-7` + `S2-8`) + S0 Arm A + S0-OC Sizing Parity (Pre-`k3s`):**
   - Install transient system-bus `soleur-sandboxes.slice` (`MemoryHigh=infinity`, `MemoryMax=5120M`, `MemorySwapMax=0`, `TasksMax=1024`) and a minimal ephemeral `soleur-runsc-supervisor.service` on the system bus.
   - Launch per-sandbox scopes (`BindsTo=soleur-runsc-supervisor.service`, `MemoryHigh=infinity`, `MemoryMax=1024M`, `MemorySwapMax=0`, `TasksMax=256`, `OOMPolicy=stop`, `CPUWeight=100`, no `CPUQuota`), verifying direct cgroup v2 readback (`memory.high == "max"`, `memory.max == 1073741824`, `memory.swap.max == 0`, `pids.max == 256`).
   - Prove dual fork-bomb containment (guest `RLIMIT_NPROC=256` + host `pids.max`), fast `256M` OOM kill (`Result=oom-kill`, `swap=0`, `0` watchdog timeouts), and `BindsTo=` supervisor kill-all cascade (`0` surviving PIDs + `0` stale `runsc` state dirs).
   - Measure **S0-OC `MemoryMax=1024M` sizing parity**: exercise `460.2 MiB` peak / `309.4 MiB` steady RSS allocation inside a `1024M` `MemorySwapMax=0` `runsc` scope and verify clean completion with `>= 500 MiB` headroom and `0` OOM/swap events (explicitly recording `"envelope_mode": "synthetic_s0_oc_rss_envelope"` or `"pinned_opencode_binary"` per `AP-021`).
   - Measure **S0 Arm A** cold start (`N=7`, 1 warmup), `ext4` `directfs=true` `git clone` (`N=7`, `p50` + `p95` vs native), `N=4` concurrent completion (`4/4`, `0` OOMs/leaks, `<= 2.5x`), and idle supervisor + steady/peak per-sandbox RSS (`/proc/<pid>/status` non-double-counted formula).
   - Measure **S2-8 (mandatory CTO T5 `S3-2` streaming-tail re-measure)**: inside `runsc --network=none --host-uds=open` with `/run/soleur-broker` mounted `ro,nodev,nosuid,noexec`, run `1` warmup + `>= 5` interleaved turns × `>= 50` paced `content_block_delta` SSE chunks (`>= 250` deltas, `sampleMemory: false`) comparing `socat` vs. pure-JS `.cjs` persistent `node:http` UDS bridge (`direct.sock` vs `model.sock`) plus real `CUT_SHORT` TCP `RST` fidelity.
   - Emit `stage=arm_a_s2_complete` checkpoint to Better Stack Logs.

4. **Stage 3 — Carried-Forward S5 (`#9847`) Host `inet OUTPUT` nftables Probe (Pre-`k3s`):**
   - Create dedicated unprivileged probe user `soleur-s5-probe` and load disposable `table inet soleur_stage0_egress_out` (`hook output priority 0`) matching `meta skuid soleur-s5-probe` and dropping `169.254.169.254/32`, `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, `100.64.0.0/10`, `fc00::/7`, `fe80::/10`, `::ffff:0:0/96`.
   - Prove probe-UID dials to blocked targets (`169.254.169.254:80`, `10.0.1.20:22`, `10.0.1.40:8288`, `[fe80::1]:443`) fail closed (`EPERM`/`ENETUNREACH`) while host allowlisted `OUTPUT` (Better Stack ingest HTTPS + loopback positive control) remains unaffected.
   - Flush `nft delete table inet soleur_stage0_egress_out` cleanly before Stage 4/5 so Arm B is unaffected.
   - Emit `stage=s5_nftables_complete` checkpoint.

5. **Stage 4 — Carried-Forward S6 (`#9848`) Pre-LUKS `cpx32` Two-Tenant Isolation Parity (Pre-`k3s`):**
   - Launch concurrent Tenant A & Tenant B `runsc` (`release-20261226.0`, `--platform=systrap --directfs=true --network=none --host-uds=open`, inner `bwrap` explicitly disabled) sandboxes inside real `ubuntu-26.04` system-bus cgroup scopes.
   - Verify `0` canary leaks across `T1`–`T4` (raw/base64/hex/URL encodings), `positiveControlFound === true`, `/dev/cuse` + `mknod` blocked, `.git` `gitdir:`/`commondir` blocked, and `0` lingering containers/scopes.
   - Label output explicitly `stage0_pre_luks_cpx32_parity: true` (honestly noting it does NOT prematurely discharge Stage-1 post-LUKS dual-engine `D7-14`).
   - Emit `stage=s6_parity_complete` checkpoint.

6. **Stage 5 — S0 Arm B (`k3s` + `kubernetes-sigs/agent-sandbox` + gVisor `RuntimeClass`, Post-Arm-A):**
   - Install pinned `k3s` binary (single-node server, `--disable=traefik`, `--write-kubeconfig-mode=0600`), install SHA-256-verified `containerd-shim-runsc-v1` configured in `containerd` `config.toml.tmpl` with `directfs = true`, register `RuntimeClass` `gvisor`, and apply SHA-256-verified `kubernetes-sigs/agent-sandbox` CRDs + controller manifest.
   - Record single-boot bringup duration (`<= 300 s`), idle control-plane RSS (`k3s` + `containerd` + `agent-sandbox` controller, gated `<= 2,048 MiB`), cold `SandboxClaim` latency (`N=7`, 1 warmup), `WarmPool` `SandboxClaim` latency (`N=7`, 1 warmup, gated `p95 <= 1,500 ms`, `max <= 3,000 ms`), `git clone` (`N=7`, `<= 6.0x & <= 2,000 ms`), UDS/in-pod streaming latency (`p50 <= 5 ms`, `0` drops, `incP95 <= 15 ms`, `brokeredP95 <= 50 ms`, `CUT_SHORT` `RST`), `N=4` concurrent completion (`4/4`, `0` OOMs, `<= 2.5x`), and ops/LUKS compatibility rubric.
   - Compute deterministic `S0-6` Arm A vs. Arm B verdict (reporting both 8 GiB `cpx32` and projected 32 GiB Stage-2 density).
   - Emit `stage=arm_b_k3s_complete` and final `stage=complete` summary checkpoint (with `report_sha256`), shred temp files, and power off cleanly.

### Complete 11-Surface CI Registry Checklist (Verified Against `infra/web1-luks-rehearsal/`)

Every registry below was verified by `git grep` against `infra/web1-luks-rehearsal` and MUST be updated in the same PR so CI stays 100% green:

1. **`.github/workflows/infra-validation.yml`** (`pull_request.paths`): add `.github/workflows/stage0-cpx32-conformance.yml`, `scripts/stage0-cpx32-conformance-plan-shape.sh`, `tests/scripts/lib/stage0-cpx32-conformance-gate.sh`, `tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh`, `tests/scripts/test-stage0-cpx32-conformance-workflow.sh`.
2. **`infra/stage0-cpx32-conformance/.pr-plan-skip` + `plugins/soleur/test/infra-validation-detect.test.sh`:** add non-empty regular `.pr-plan-skip` sentinel and add `infra/stage0-cpx32-conformance/.pr-plan-skip` to TS13b `SENTINEL_SET` (sorted), citing CTO Ruling `T1` (`2026-12-29`).
3. **`scripts/r2-state-move.sh` + `plugins/soleur/test/r2-state-move.test.sh`:** add `"stage0-cpx32-conformance/terraform.tfstate"` to `SHARED_NATIVE_KEYS` and `S_NATIVE` in parity.
4. **`plugins/soleur/test/r2-p4-fence.test.sh`:** add `.github/workflows/stage0-cpx32-conformance.yml|excluded|Soleur-native disposable Stage-0 cpx32 conformance root (SHARED_NATIVE_KEYS, infra/stage0-cpx32-conformance), workflow_dispatch-only under environment web-platform-infra-apply (Ref #9844, #9859)` to the CZ.* workflow census.
5. **`scripts/lint-betterstack-emitter-read.sh`:** add `ALLOW[".github/workflows/stage0-cpx32-conformance.yml"]` documenting field-scoped direct-POST JSON (`JSONExtractString(raw,'host_name') = 'soleur-stage0-cpx32-<run_id>'` + anchored `SOLEUR_STAGE0_CPX32 run_id=<run_id> ` prefix).
6. **`scripts/lint-orphan-consumed-workflows.txt` + `scripts/lib/test-relevance-paths.sh`:** add `.github/workflows/stage0-cpx32-conformance.yml` in exact `LC_ALL=C` sorted order to BOTH files (strict equality enforced by `lint-orphan-test-suites.sh`).
7. **`scripts/lint-orphan-test-suites.sh`:** add `infra/stage0-cpx32-conformance/main.test.sh` to `DOUBLE_COVERED_ACK` (covered by both `infra-validation.yml` per-root `main.test.sh` hook AND `stage0-cpx32-conformance.yml` `preview` job).
8. **`scripts/guard-vacuity-floor.test.sh`:** append `infra/stage0-cpx32-conformance/main\.test\.sh` to the last `PROMOTED_FILES` regex (ADR-193 literal `MIN_CASES` floor + call-site `cases` counter + conservation check + `printf` + `exit 1`).
9. **`tests/scripts/test-jump-holder-gate.sh`:** add `"infra/stage0-cpx32-conformance"` to `OTHER_ROOTS` (sorted) and update `G2-mustpass` anchor if it references the final element.
10. **`scripts/test-all.sh` + `scripts/lib/test-affected-paths.sh` + `scripts/suite-durations.tsv` + `scripts/suite-shard-legs.tsv`:** register `tests/scripts/stage0-cpx32-conformance-plan-shape` and `tests/scripts/stage0-cpx32-conformance-workflow` with exact affected-path arrays and shard manifest entries (via `scripts/regenerate-shard-manifest.py` or exact sorted TSV rows).
11. **`apps/web-platform/test/helpers/real-sdk-files.ts`** (conditional): add a `"no session"` / `"unshimmed"` metadata row ONLY if `test/sdk-query-sites.test.ts` discovers any new file in `apps/web-platform/test/s0-cpx32-conformance-spike/`.

### Implementation Phases

#### Phase 1: Pre-Run Governance & Budget Ledger (`ADR-355` + `expenses.md`)
- Add `#### Spike S0 (#9859) — Locked Pre-Run Criteria (Ruled by CTO Agent, 2026-12-29, Items T1–T4)` to `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`S0-1..S0-6` + deterministic TCO rule; keep `status: proposed`, do NOT touch PR `#14923`'s S2 rows or flip any status).
- Add one `One-Time` row to `knowledge-base/operations/expenses.md`: `Hetzner CPX32 (Stage-0 S2/S0 bundled conformance, #9844/#9859)` | `Hetzner` | `hosting` | `0.00` | `approved-not-billing` | `2026-12-29` with single `<!-- estimate verify_by=2027-02-28 owner=cfo source="..." -->` marker.

#### Phase 2: Standalone Disposable Terraform Root (`infra/stage0-cpx32-conformance/`)
- Author `main.tf`, `conformance.tf`, `variables.tf`, `outputs.tf`, `cloud-init.sh`, `.pr-plan-skip`, `.gitignore`, `.terraform.lock.hcl` (copying exact `hetznercloud/hcloud` `1.63.0` stanza from `apps/web-platform/infra/.terraform.lock.hcl` plus `hashicorp/tls` matching `infra/web1-luks-rehearsal/.terraform.lock.hcl`).
- Author offline Terraform guardrail tests `infra/stage0-cpx32-conformance/tests/conformance-guardrails.tftest.hcl` (mock providers: default plan pass, 4h worst-case `$0.28 <= $5.00`, reject non-`cpx32`, reject non-`hel1`, reject `max_hours > 4` / `0`, reject non-40-hex `repo_commit_sha`, reject non-digit `conformance_run_id`, reject unpinned Better Stack URL, reject unsafe token chars).
- Author `infra/stage0-cpx32-conformance/main.test.sh` (ADR-193 positive control + `MIN_CASES` + `cases` accounting + verbatim `hcloud` `1.63.0` lockfile parity + zero prod/volume/network/Doppler/Cloudflare/inbound-rule assertions + `cloud-init.sh` size `< 8192` bytes & `curl -K -` stdin & `shred -u` & xtrace-refusal assertions).

#### Phase 3: Fail-Closed Plan-Shape Guard, Evidence Grader, & AP-024 Workflow
- Author `scripts/stage0-cpx32-conformance-plan-shape.sh` (`<plan.json> <apply|destroy>` + fast `--check-root <dir>` structural self-check for `discoverability_test`).
- Author `tests/scripts/lib/stage0-cpx32-conformance-gate.sh` (fail-closed JSON evidence grader for `soleur.stage0_cpx32_evidence.v1`, validating all 5 stages, spend ceiling, `teardown.destroy_ok === true`, `surviving_resources === 0`, and `AP-021` honesty fields).
- Author `.github/workflows/stage0-cpx32-conformance.yml` (`preview` credential-free, `run` under `web-platform-infra-apply`, `teardown` `if: always()` under `infra-privileged` with 6-endpoint paginated Hetzner zero-orphan readback, `teardown_only` under `web-platform-infra-apply`).
- Author `tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh` and `tests/scripts/test-stage0-cpx32-conformance-workflow.sh` (structural + `cmp`-verified mutations + `bash -n` + `py_compile` + real extracted step executions).

#### Phase 4: Quarantined Offline-Tested Bundled Harness & Evaluator (`apps/web-platform/test/s0-cpx32-conformance-spike/`)
- Author pinned upstream artifact manifest (`upstream-pins.ts` with verified 64-hex SHA-256 digests for `runsc` `release-20261226.0`, `containerd-shim-runsc-v1` `release-20261226.0`, pinned `k3s`, and pinned `kubernetes-sigs/agent-sandbox` manifest YAML — zero `curl | sh`, zero placeholder digests).
- Author strict `zod/v4` report schema + deterministic `S2-7`/`S2-8`/`S0-1..S0-6`/S5/S6 evaluator & 12-month TCO decision engine (`conformance-evaluator.ts`, reporting both 8 GiB `cpx32` and projected 32 GiB Stage-2 density).
- Author pure-JS `.cjs` persistent `node:http` UDS bridge (`uds-bridge.cjs`) and bundled 5-stage `cpx32` orchestrator (`run-cpx32-bundled.mjs` + `s5-nftables-probe.sh` + `arm-b-k3s-setup.sh`) with dry-run / mockable command seams.
- Author offline Vitest suites (`boundary-guard.test.ts`, `conformance-evaluator.test.ts`, `upstream-pins-and-scripts.test.ts`) passing in `< 10 s` with zero root/WAN and enforcing zero production imports & zero cross-spike TS imports.

#### Phase 5: Complete 11-Surface CI Registry Wiring & Full Offline Verification
- Wire all 11 verified CI registries from the checklist above.
- Run offline verification: `terraform fmt -check`, `terraform init -backend=false -lockfile=readonly`, `terraform validate`, `terraform test`, `infra/stage0-cpx32-conformance/main.test.sh`, `tests/scripts/test-stage0-cpx32-conformance-{plan-shape,workflow}.sh`, Vitest `test/s0-cpx32-conformance-spike/`, ESLint, `scripts/lint-betterstack-emitter-read.sh`, `scripts/lint-orphan-test-suites.sh`, `scripts/guard-vacuity-floor.test.sh`, `plugins/soleur/test/infra-validation-detect.test.sh`, `plugins/soleur/test/r2-state-move.test.sh`, `plugins/soleur/test/r2-p4-fence.test.sh`, `tests/scripts/test-jump-holder-gate.sh`, `tests/scripts/test-infra-privileged-tier-census.sh`, `python3 scripts/lint-encryption-posture.py`, `scripts/expenses-verify-by-check.sh`, and `python3 scripts/lint-infra-no-human-steps.py`.

---

## Infrastructure (IaC)

### Terraform changes
- **New standalone root:** `infra/stage0-cpx32-conformance/` (`main.tf`, `conformance.tf`, `variables.tf`, `outputs.tf`, `cloud-init.sh`, `.pr-plan-skip`, `.terraform.lock.hcl`, `tests/conformance-guardrails.tftest.hcl`, `main.test.sh`).
- **R2 backend:** `bucket = "soleur-terraform-state"`, `key = "stage0-cpx32-conformance/terraform.tfstate"`, `endpoints = { s3 = "https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com" }`, `use_lockfile = false` (registered in `SHARED_NATIVE_KEYS`).
- **Providers & pins:** `required_version = ">= 1.10"`; `hetznercloud/hcloud` `~> 1.49` (lockfile-pinned `1.63.0` matching `apps/web-platform/infra/.terraform.lock.hcl` verbatim); `hashicorp/tls` `~> 4.0`.
- **Closed resource set (4 managed + 1 data):** `tls_private_key.conformance` (ED25519 throwaway, solely to suppress Hetzner root-password email — zero SSH), `hcloud_ssh_key.conformance`, `hcloud_firewall.conformance` (deny-all inbound, outbound TCP 443/80 + UDP/TCP 53 only), `hcloud_server.conformance` (`cpx32`, `hel1`, `ubuntu-26.04`, `ipv4_enabled = true`, `ipv6_enabled = false`, zero private network, zero placement group, zero volumes), `data.hcloud_server_type.conformance`.
- **Sensitive inputs:** `hcloud_token` (passed via `TF_VAR_hcloud_token` from `./.github/actions/infra-credentials` in `run`/`teardown`/`teardown_only` only), `betterstack_logs_token` (passed via `TF_VAR_betterstack_logs_token` from Doppler `soleur/prd_terraform` `BETTERSTACK_LOGS_TOKEN` in `run` only). Zero sensitive values in `outputs.tf`; zero GitHub PATs or tokens.

### Apply path
- **Chosen path:** `(a) cloud-init-only` on a brand-new disposable throwaway VM (never touches any running production host; **zero production downtime, zero production blast radius**).
- **Zero live apply in PR `#14954`:** PR CI runs only credential-free `terraform fmt -check`, `terraform init -backend=false -lockfile=readonly`, `terraform validate`, `terraform test`, and `main.test.sh` (`.pr-plan-skip` excludes the root from Tier-A PR `terraform plan`).
- **Post-merge live execution:** Only via `main`-only `workflow_dispatch` (`mode=run`, `confirm=RUN-STAGE0-CPX32`) under reviewer-gated `environment: web-platform-infra-apply`, followed unconditionally by `teardown` (`if: always()`) under unattended main-only `environment: infra-privileged`.

### Host fan-out
- Not applicable (`0` `terraform_data` SSH provisioners and `0` files under `apps/web-platform/infra/`).

### Distinctness / drift safeguards
- `infra/stage0-cpx32-conformance/` is physically disjoint from `apps/web-platform/infra/**` and uses a disjoint R2 state key (`stage0-cpx32-conformance/terraform.tfstate`).
- Every Hetzner resource carries the trailing-hyphen prefix `soleur-stage0-cpx32-` and label `app = "soleur-stage0-cpx32-conformance"`.
- Terraform `validation`, `check "spend_ceiling"`, and `hcloud_server.conformance` `lifecycle.precondition` enforce `server_type == "cpx32"`, `location == "hel1"`, `architecture == "x86"`, `1 <= max_hours <= 4`, and `worst_case_vat_incl_usd <= 5.00` (using live `hel1` net catalog rates `EUR 0.0481/hr` + `EUR 0.50/730h` × `1.20` VAT × `1.20` conservative EUR→USD FX = `$0.28 USD` at `4h`).
- Sensitive values (`hcloud_token`, `betterstack_logs_token`) exist only in runner memory / disposable state during the `<= 2h` run window; `cloud-init.sh` shreds user-data files on host exit, and `teardown` destroys state and shreds `RUNNER_TEMP` plan files.

### Vendor-tier reality check
- Uses existing Hetzner Cloud account (6/10 live servers on `2026-12-27` per `expenses.md`, leaving 4 free slots; +1 disposable server for `<= 2h`), existing Cloudflare R2 bucket `soleur-terraform-state`, and existing Better Stack Logs shared source `2457081` (`<= 10` small JSON checkpoint rows per run, negligible quota impact). Zero new vendors or paid tiers.

---

## Architecture Decision (ADR/C4)

### ADR
- **Amend `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`status: proposed` preserved):** Add `#### Spike S0 (#9859) — Locked Pre-Run Criteria (Ruled by CTO Agent, 2026-12-29, Items T1–T4)` locking `S0-1..S0-6` and the deterministic Arm A vs. Arm B 12-month TCO decision rule prior to live `cpx32` measurement, and update the S0 status row in the Stage-0 table to reference the locked criteria (`pending live cpx32 dispatch`) while keeping `ADR-355` at `status: proposed` and `#9842`/`#9854`/`#9844`/`#9859`/`#9773`/`#14404`/`#14941` OPEN.

### C4 views
- **Checked all three C4 source files in full (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) plus `bash plugins/soleur/test/c4-count-parity.test.sh` (PASS):**
  - *(a) External human actors checked:* `founder`, `emailSender`, `publicReader`, `supportUser`, `betaContact`, `contributor` — no new human actor is introduced (single-operator CI dispatch only).
  - *(b) External systems/vendors checked:* `hetzner`, `cloudflare` (R2 `soleur-terraform-state`), `betterstack` (source `2457081`), `github` — all already modeled; zero new vendors or sub-processors.
  - *(c) Containers/data stores touched:* zero production containers (`platform.webapp.*`, `platform.engine.*`, `platform.infra.*`) or persistent prod data stores are modified. `model.c4` header explicitly records: `ADR-355 (tenant sandboxed executor) is proposed with no runtime change, so it is deliberately not modelled.`
  - *(d) Actor↔surface access relationships:* unchanged; zero prod runtime topology changes and zero `c4-count-parity` cardinalities change (no new Sentry monitors, Better Stack heartbeats, or skills/agents).
- **Conclusion:** No `.c4` edit required for this Stage-0 proposed-ADR / disposable-test-root PR; `plugins/soleur/test/c4-count-parity.test.sh` will be re-run in work verification to confirm green parity.

### Sequencing
- Pre-run criteria (`S0-1..S0-6`) lock in `ADR-355` in PR `#14954` BEFORE any live `cpx32` execution; verbatim measurements, Arm A vs. Arm B recommendation, and `expenses.md` retirement land in the subsequent post-run results PR after live dispatch completes.

---

## User-Brand Impact

- **If this lands broken, the user experiences:** A misconfigured disposable Terraform root or CI workflow could attach to the production private network (`10.0.1.0/24`), touch production `apps/web-platform/infra/` resources, leak production Doppler credentials, leave an orphaned paying Hetzner VM running past the `$5.00` cap, or produce invalid Stage-0 latency/isolation measurements that cause Stage-1 tenant sandboxes to ship with OOM/streaming regressions.
- **If this leaks, the user's data / workflow / money is exposed via:** Production Doppler secret exposure or unintended prod infrastructure mutation if Terraform/workflow isolation failed, or unauthorized cloud spend exceeding the `$5.00` NTE cap if teardown failed to destroy throwaway resources.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Chosen `single-user incident` (matching `infra/web1-luks-rehearsal/` precedent) because although PR `#14954` ships zero live cloud mutations and zero prod runtime edits, it authors a Tier-B Terraform root and workflow that will eventually hold `HCLOUD_TOKEN` and `TF_STATE_AWS_*` on `main` — a credential-scope or prod-address isolation failure would put live user infrastructure at risk.

---

## Observability

```yaml
liveness_signal:
  what: "Offline root/plan-shape structural check (stage0-cpx32-conformance-plan-shape.sh --check-root), offline CI guardrail suites (infra/stage0-cpx32-conformance/main.test.sh, terraform test, Vitest s0-cpx32-conformance-spike), and on authorized live dispatch: structured off-box Better Stack Logs SOLEUR_STAGE0_CPX32 stage checkpoints + finalized JSON evidence artifact + 6-endpoint paginated Hetzner zero-orphan readback"
  cadence: "per-PR (offline CI gates); per-stage during authorized manual workflow_dispatch run"
  alert_target: "GitHub PR required check (infra-validation / test-scripts / test-webplat) and workflow run log ::error:: failure notification on manual dispatch"
  configured_in: ".github/workflows/infra-validation.yml, .github/workflows/stage0-cpx32-conformance.yml, scripts/test-all.sh"

error_reporting:
  destination: "GitHub Actions workflow run log (::error:: annotations + job failure status) and Better Stack Logs source 2457081 (SOLEUR_STAGE0_CPX32 level=fatal markers during live dispatch)"
  fail_loud: "Non-zero exit with explicit ::error:: reason on plan-shape breach, spend-cap exceedance, ClickHouse poll timeout/fatal stage, or surviving Hetzner resource > 0"

failure_modes:
  - mode: "Terraform root drifts to reference prod network, Doppler, volumes, or exceeds $5.00 USD / 4h cap"
    detection: "Layer 6 (workflow run log / ::error::): caught synchronously by infra-validation.yml (main.test.sh + terraform test) and stage0-cpx32-conformance.yml preview + plan-shape.sh pre-apply gate"
    alert_route: "PR check failure in GitHub Actions workflow run log (blocks merge)"
  - mode: "Cloud-init bootstrap or Stage 1-5 benchmark fails or stalls on live cpx32 VM"
    detection: "Layer 6 (workflow run log / ::error::) + Better Stack direct-POST SOLEUR_STAGE0_CPX32 status=failed/timeout readback polled by betterstack-query.sh --preserve-env"
    alert_route: "Workflow run log ::error:: fails run job and immediately triggers automatic teardown job (if: always())"
  - mode: "Automatic teardown fails or leaves orphaned Hetzner server, IP, firewall, SSH key, volume, or snapshot"
    detection: "Layer 6 (workflow run log / ::error::): 6-endpoint paginated Hetzner API zero-orphan readback in teardown job asserts surviving_resources == 0"
    alert_route: "Workflow run log ::error:: marks teardown red and directs recovery via workflow_dispatch mode=teardown_only"
  - mode: "Upstream binary pin mismatch (runsc, containerd-shim-runsc-v1, k3s, agent-sandbox) or quarantined spike imports prod/sibling code"
    detection: "Layer 6 (workflow run log / ::error::): offline Vitest boundary-guard.test.ts + upstream-pins-and-scripts.test.ts fail in CI; cloud-init sha256sum -c fails closed before exec"
    alert_route: "PR check failure in GitHub Actions workflow run log (blocks merge)"
  - mode: "Registry drift across 11 CI guard surfaces (.pr-plan-skip, SHARED_NATIVE_KEYS, r2-p4-fence, betterstack-emitter-read, orphan-suites, guard-vacuity-floor, jump-holder-gate)"
    detection: "Layer 6 (workflow run log / ::error::): existing repo-wide CI census suites fail synchronously on PR"
    alert_route: "PR check failure in GitHub Actions workflow run log (blocks merge)"

logs:
  where: "GitHub Actions workflow run logs (offline CI and live dispatch) + Better Stack Logs shared EU source 2457081 (s2457081.eu-fsn-3.betterstackdata.com, direct-POST JSON keyed by host_name=soleur-stage0-cpx32-<run_id>)"
  retention: "GitHub Actions logs & redacted JSON evidence artifacts 30 days; Better Stack Logs 90 days"

discoverability_test:
  command: "bash scripts/stage0-cpx32-conformance-plan-shape.sh --check-root infra/stage0-cpx32-conformance"
  expected_output: "PASS"
```

---

## Encryption Posture

```yaml
at_rest:
  - store: "cloudflare_r2_bucket.soleur-terraform-state (key: stage0-cpx32-conformance/terraform.tfstate)"
    mechanism: "provider-managed:Cloudflare R2 SSE-256 (AES-256-GCM)"
    evidence: "Cloudflare R2 Data Security / Encryption at Rest docs (https://developers.cloudflare.com/r2/reference/data-security/, retrieved_on 2026-12-29); backend declared at infra/stage0-cpx32-conformance/main.tf:backend \"s3\""
    defends_against: "physical disk theft or raw storage media access at Cloudflare R2 facilities"
    does_not_defend: "compromised R2 API credentials (TF_STATE_AWS_*) or an authorized Terraform state reader reading state contents during the <= 2h live run window"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:Cloudflare R2 SSE-256 is an always-on provider property with no per-object toggle API"
  - store: "hcloud_server.conformance ephemeral local NVMe ext4 root disk (synthetic Stage-0 test VM only)"
    mechanism: "plaintext-exception"
    evidence: "infra/stage0-cpx32-conformance/conformance.tf:resource \"hcloud_server\" \"conformance\" (ephemeral cloud-init VM; cloud-init.sh shreds temporary files on exit and workflow teardown destroys server unconditionally within <= 4h)"
    defends_against: "post-teardown data persistence (server destroyed unconditionally by teardown job and verified absent via Hetzner API readback)"
    does_not_defend: "host-level physical disk inspection by Hetzner during the <= 4h synthetic benchmark window; zero customer or personal data ever touches this VM"
    disclosed_as: "not-publicly-claimed"
    live_verification: "available"

in_transit:
  - connection: "cpx32 cloud-init.sh -> Better Stack Logs (s2457081.eu-fsn-3.betterstackdata.com)"
    enforced_at: "infra/stage0-cpx32-conformance/cloud-init.sh:curl --disable --noproxy '*' --proto =https --proto-redir =https"
    tls: "HTTPS TLS 1.2+"
    cert_verification: "on"
    does_not_defend: "compromise of Better Stack Logs source token on the host during boot or compromise of Better Stack's ingest infrastructure"
    disclosed_as: "not-publicly-claimed"
  - connection: "cpx32 cloud-init.sh -> GitHub / gVisor / k3s release downloads"
    enforced_at: "infra/stage0-cpx32-conformance/cloud-init.sh:curl --proto =https + sha256sum -c + git rev-parse HEAD pin"
    tls: "HTTPS TLS 1.2+ plus pre-exec SHA-256 / Git commit SHA verification"
    cert_verification: "on"
    does_not_defend: "upstream source compromise before the pinned commit/release digest was audited"
    disclosed_as: "not-publicly-claimed"
  - connection: "GitHub Actions runner -> Hetzner Cloud API & Cloudflare R2"
    enforced_at: ".github/workflows/stage0-cpx32-conformance.yml (Terraform hcloud/s3 providers + urllib HTTPS)"
    tls: "HTTPS TLS 1.2+"
    cert_verification: "on"
    does_not_defend: "compromise of GitHub Actions runner environment or leaked Tier-B credentials"
    disclosed_as: "not-publicly-claimed"

exception:
  justification: "Disposable throwaway Stage-0 cpx32 benchmark VM processes strictly synthetic non-PII fixtures (zero tenant data, zero prod secrets, zero persistent volume), shreds boot userdata, and is destroyed unconditionally by workflow teardown within <= 4h."
  tracking_issue: "#9844"
  reevaluate_when: "If the root is ever promoted beyond synthetic Stage-0 benchmarking or handles any non-synthetic data"
  expires_on: "2027-03-29"
```

---

## Task Design

```yaml
tasks:
  - task: stage0-cpx32-conformance
    trigger: "manual workflow_dispatch only (mode: preview | run | teardown_only; zero push, pull_request, or schedule triggers)"
    services: "Reads Cloudflare R2 soleur-terraform-state (stage0-cpx32-conformance/terraform.tfstate), Hetzner Cloud API (servers/volumes/primary_ips/firewalls/ssh_keys/images), Doppler soleur-infra-privileged/prd (via infra-credentials) & soleur/prd_terraform (BETTERSTACK_LOGS_TOKEN + ClickHouse read), Better Stack Logs source 2457081; writes disposable soleur-stage0-cpx32-* Hetzner resources during mode=run and destroys them in teardown"
    next: "nothing (uploads redacted JSON evidence artifact for offline review and subsequent manual results PR; never auto-commits or auto-closes issues)"
    human_reentry: "Re-dispatch mode=teardown_only with confirm=RUN-STAGE0-CPX32 on refs/heads/main to force-destroy any surviving state and re-verify 0 orphans via 6-endpoint Hetzner API readback, or cancel the run in GitHub Actions (automatic teardown still runs via if: always())"
    dedupe: "Three-layer dedupe beyond workflow concurrency: (1) github.run_attempt == 1 refuses automatic re-runs of a prior run job; (2) unique github.run_id binds every resource name (soleur-stage0-cpx32-<run_id>); (3) fail-closed plan-shape.sh apply mode refuses any update/replace/import if prior state still holds a server, forcing teardown_only first"
    source_dedupe: "not a ticket source"
```

---

## Guard Contract

### Guard 1 — Fail-Closed Terraform Plan-Shape & Root Isolation Gate (`scripts/stage0-cpx32-conformance-plan-shape.sh` + `infra/stage0-cpx32-conformance/main.test.sh`)

**Property.** No Terraform plan for `infra/stage0-cpx32-conformance/` can apply or destroy any resource outside the closed 4-managed + 1-data allowlist, import existing objects, attach to any private network/volume/placement group, open any inbound firewall rule, or exceed the `cpx32` / `hel1` / `ubuntu-26.04` / `$5.00` USD / `4h` contract.

**Assembly.** Every live Terraform `apply` and `destroy` step in `.github/workflows/stage0-cpx32-conformance.yml` saves a binary plan (`-out`), renders JSON (`terraform show -json`), and invokes `scripts/stage0-cpx32-conformance-plan-shape.sh <plan.json> <apply|destroy>` immediately before `terraform apply`; offline CI verifies the root HCL, lockfile parity (`apps/web-platform/infra/.terraform.lock.hcl`), and `cloud-init.sh` through `infra/stage0-cpx32-conformance/main.test.sh` (dispatched by `infra-validation.yml` + `preview`) and `tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh` (dispatched by `scripts/test-all.sh`).

**Threat model.** Accidental drift and deliberate evasion (misconfigured resource address, sneaky `import` block, second non-compliant resource after a compliant one, vacuous empty plan or neutered assertion counter). Residual accepted: `plan-shape.sh` inspects Terraform JSON attributes and cannot inspect remote Hetzner API state outside the plan (compensated by the 6-endpoint post-teardown Hetzner API readback).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add an unlisted `hcloud_server_network` or `hcloud_volume` resource AFTER the 4 compliant managed resources in `resource_changes` (second-member check) | RED |
| 2 | Add an `importing` block on `hcloud_server.conformance` or change `server_type` to `cx33` / `location` to `fsn1` / `image` to `ubuntu-24.04` | RED |
| 3 | Feed an empty `resource_changes: []` plan to `apply` mode, or neuter `pass()`/`fail()` in `main.test.sh` (dispatch/vacuity check — `MIN_CASES` + accounting conservation must exit 1) | RED |
| 4 | Add a firewall rule with `direction = "in"` or `apply_to` block, or pass a valid non-canonical `max_hours = 4` + Terraform 1.10 empty `after_unknown: {"public_net":[{}]}` skeleton (must-PASS control) | RED (inbound) / PASS (non-canonical valid) |

### Guard 2 — AP-024 Manual Workflow & Spend-Cap Structural/Mutation Gate (`tests/scripts/test-stage0-cpx32-conformance-workflow.sh`)

**Property.** `.github/workflows/stage0-cpx32-conformance.yml` enforces `workflow_dispatch`-only triggers, credential-free `preview`, reviewer-gated `web-platform-infra-apply` on `run`/`teardown_only`, unattended `if: always()` `infra-privileged` `teardown` with paginated zero-orphan Hetzner readback, `--preserve-env` on every `doppler run`, plan-shape gating before every `terraform apply`, and `<= $5.00` USD / `<= 4h` budget validation.

**Assembly.** `tests/scripts/test-stage0-cpx32-conformance-workflow.sh` parses the live YAML of `.github/workflows/stage0-cpx32-conformance.yml`, syntax-checks every `run:` block (`bash -n`) and inline `python3` heredoc (`py_compile`), executes extracted `validate` and `finalize_evidence` step bodies directly against `GITHUB_OUTPUT` and `stage0_cpx32_grade_evidence`, and runs a `cmp`-verified mutation battery (dispatched by `scripts/test-all.sh` and path-triggered by `infra-validation.yml`).

**Threat model.** Accidental drift and workflow-hardening regressions (adding `push:` trigger, leaking secrets into `preview`, moving `teardown` to reviewer-gated env where cleanup stalls, dropping `plan-shape.sh` or `always()`). Residual accepted: offline suite mocks no live Hetzner/Better Stack network calls (verified structurally + via real extracted step execution).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Inject `push: branches: [main]` trigger or change `mode` default from `preview` to `run` | RED |
| 2 | Add `environment:` or `secrets.DOPPLER_TOKEN` reference into `preview`, or move `teardown` from `infra-privileged` to `web-platform-infra-apply` | RED |
| 3 | Drop `always()` from `teardown` `if:`, or drop `stage0-cpx32-conformance-plan-shape.sh` ahead of a single `terraform apply` step, or drop `--preserve-env` from `doppler run` | RED |
| 4 | Execute real extracted `validate` step with `max_hours=5` (must RED) and non-canonical valid `max_hours=4` + `confirm=RUN-STAGE0-CPX32` (must PASS); verify `cmp` fails any no-op mutant (harness row) | RED / PASS |

### Guard 3 — Quarantined Harness Boundary & Offline Evaluator Gate (`apps/web-platform/test/s0-cpx32-conformance-spike/boundary-guard.test.ts` + `conformance-evaluator.test.ts`)

**Property.** No production file imports `apps/web-platform/test/s0-cpx32-conformance-spike/`, no file inside `s0-cpx32-conformance-spike/` imports production runtime (`server/`, `lib/`) or sibling spike directories (`s2-*`, `s3-*`, `s5-*`, `s6-*`, `s8-*`, `remote-query-spike`, `kata-canary-spike`), every upstream binary pin carries a verified 64-hex SHA-256 digest with zero `curl | sh`, and the evaluator fails closed on any `S2-7`/`S2-8`/`S0-1..S0-6`/S5/S6 threshold breach.

**Assembly.** `boundary-guard.test.ts` walks every tracked file under `apps/web-platform/{server,lib,app,components}/` (Scan 1, with `MIN_PROD_FILES_FLOOR >= 50`) and every file under `apps/web-platform/test/s0-cpx32-conformance-spike/` (Scan 2, with `MIN_SPIKE_FILES_FLOOR >= 5`) using TypeScript AST import scanning, plus `upstream-pins-and-scripts.test.ts` and `conformance-evaluator.test.ts` (all executed automatically by `vitest` in `test-webplat`).

**Threat model.** Accidental drift (production code coupling to spike code, cross-spike import breaking sibling PR `#14923` isolation, placeholder SHA-256 pin surviving to merge, or evaluator passing on a failing `S2-8` / `S0-4` metric). Residual accepted: AST scan covers static/dynamic ES/CJS imports and script string checks; live runtime execution happens post-merge on `cpx32`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Inject synthetic prod-file import of `../test/s0-cpx32-conformance-spike/conformance-evaluator` into Scan 1 | RED |
| 2 | Inject synthetic import of `../s2-runsc-supervisor-spike/s2-evaluator` or `../../server/cc-dispatcher` into a second spike file after a compliant first file (second-member check) | RED |
| 3 | Lower scanned file count below `MIN_PROD_FILES_FLOOR` / `MIN_SPIKE_FILES_FLOOR` (dispatch/vacuity floor) or replace a pinned upstream SHA-256 with a placeholder / inject `curl ... \| sh` | RED |
| 4 | Feed compliant Arm A + failing Arm B (`idleControlPlaneRssMib: 2500 > 2048`) to evaluator -> must select Arm A cleanly (must-PASS decision control) vs. failing `S2-8` `incP95Ms: 16` -> must fail `S2-8` (RED) | PASS / RED |

---

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Build and ship the zero-SSH, spend-capped (hard USD $5.00 NTE cap, operator-approved in-session \"approve bundled\" on 2026-12-29T20:06:31Z, Ref #14941) bundled Stage-0 conformance & comparison IaC + CI workflow + offline-tested harness" | Phases 2, 3, 4; `infra/stage0-cpx32-conformance/`, `.github/workflows/stage0-cpx32-conformance.yml`, `apps/web-platform/test/s0-cpx32-conformance-spike/` | mapped |
| 2 | "S2 Phase B (#9844 — S2-7 cpx32 system-bus ADR-161 transient scopes with BindsTo=soleur-runsc-supervisor.service, MemoryHigh=infinity / MemoryMax=1024M / MemorySwapMax=0 / TasksMax=256, S0-OC MemoryMax sizing parity 460.2 MiB peak / 309.4 MiB steady RSS, uncontended ext4 directfs=true p50+p95 parity; AND S2-8 mandatory CTO T5 S3-2 streaming-tail re-measure on cpx32: socat vs. pure-JS node:http UDS bridge inside runsc --network=none --host-uds=open, p50 <= 5 ms, 0 drops, broker incremental p95 <= 15 ms, real CUT_SHORT TCP RST fidelity)." | Stage 2 of bundled harness (`run-cpx32-bundled.mjs`, `uds-bridge.cjs`, `conformance-evaluator.ts`) | mapped |
| 3 | "S0 (#9859 — Arm A bespoke supervisor + pinned runsc systrap --directfs=true vs. Arm B k3s + kubernetes-sigs/agent-sandbox + gVisor RuntimeClass) sequentially on the SAME single throwaway EU Hetzner Cloud hel1 cpx32 (4 vCPU / 8 GiB, ubuntu-26.04) VM (Arm A measured cleanly BEFORE k3s is installed so k3s never perturbs Arm A)." | Phase 1 (`ADR-355` `S0-1..S0-6`), Phase 2 (`cpx32`/`hel1`/`ubuntu-26.04`), Stage 2 (Arm A pre-`k3s`) & Stage 5 (Arm B post-Arm-A) | mapped |
| 4 | "Carried-forward cpx32 hardware parity checks on the same single VM: S5 (#9847) host OUTPUT / soleur-egress-gw nftables belt-and-braces probe, and S6 (#9848) D7-14 two-tenant isolation parity confirmation (with inner bwrap disabled inside runsc)." | Stage 3 (`s5-nftables-probe.sh`) and Stage 4 (S6 pre-LUKS `cpx32` two-tenant parity with inner `bwrap` disabled) | mapped |
| 5 | "Zero live cloud VM provisioning or live spend during this PR (this PR builds, tests offline, validates CI, and ships the zero-SSH Terraform root + workflow + offline harness + pre-run locked ADR-355 criteria + expenses.md approved-not-billing row; live execution happens via main-only workflow_dispatch after merge)." | Phase 1 (`ADR-355` + `expenses.md`), Phase 2 (`.pr-plan-skip`), Phase 3 (`workflow_dispatch` only, `preview` credential-free) | mapped |
| 6 | "Zero SSH, zero remote-exec, zero manual hcloud commands (all infra via Terraform + R2 remote state bucket soleur-terraform-state, Better Stack ingest via curl -q -K - stdin, unconditional if: always() teardown under environment: infra-privileged + 4-collection Hetzner zero-orphan check)." | Phase 2 (`main.tf`, `conformance.tf`, `cloud-init.sh`), Phase 3 (`stage0-cpx32-conformance.yml` `teardown` with 6-endpoint paginated check — strict superset of 4-collection) | mapped |
| 7 | "Keep ADR-355 at status: proposed ... Keep #9773, #9842, #9844, #9854, #9859, #14404, #14941 OPEN (Ref only, NEVER Closes). Zero edits to production runtime ... Do NOT touch sibling worktree .worktrees/feat-one-shot-9844-s2-runsc-supervisor" | Phase 1 (`ADR-355` additive S0 section, `status: proposed`), Phase 4 (`s0-cpx32-conformance-spike/` quarantine + `boundary-guard.test.ts`), PR metadata (`Ref` only) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `infra/stage0-cpx32-conformance/*` (`main.tf`, `conformance.tf`, `variables.tf`, `outputs.tf`, `cloud-init.sh`, `.pr-plan-skip`, `.terraform.lock.hcl`, `tests/conformance-guardrails.tftest.hcl`, `main.test.sh`) | Asks 1, 3, 5, 6: "zero-SSH Terraform root ... keep Terraform root disjoint following the proven infra/web1-luks-rehearsal/ pattern ... all infra via Terraform + R2 remote state bucket soleur-terraform-state, Better Stack ingest via curl -q -K - stdin" | asked |
| `.github/workflows/stage0-cpx32-conformance.yml` + `scripts/stage0-cpx32-conformance-plan-shape.sh` + `tests/scripts/lib/stage0-cpx32-conformance-gate.sh` + `tests/scripts/test-stage0-cpx32-conformance-{plan-shape,workflow}.sh` | Asks 1, 5, 6: "CI workflow + offline-tested harness ... unconditional if: always() teardown under environment: infra-privileged + 4-collection Hetzner zero-orphan check" | asked |
| `apps/web-platform/test/s0-cpx32-conformance-spike/*` (`upstream-pins.ts`, `conformance-evaluator.ts`, `uds-bridge.cjs`, `run-cpx32-bundled.mjs`, `s5-nftables-probe.sh`, `arm-b-k3s-setup.sh`, 3 Vitest suites) | Asks 1, 2, 3, 4, 7: "offline-tested harness for: 1. S2 Phase B ... 2. S0 ... 3. Carried-forward cpx32 hardware parity checks ... S5 ... S6" | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (additive S0-1..S0-6 section) | Asks 5, 7: "pre-run locked ADR-355 criteria ... Keep ADR-355 at status: proposed" | asked |
| `knowledge-base/operations/expenses.md` (`approved-not-billing` row) | Ask 5: "expenses.md approved-not-billing row" | asked |
| 11 repo-wide CI registry updates (`infra-validation.yml`, `infra-validation-detect.test.sh`, `r2-state-move.sh`, `r2-state-move.test.sh`, `r2-p4-fence.test.sh`, `lint-betterstack-emitter-read.sh`, `lint-orphan-consumed-workflows.txt`, `test-relevance-paths.sh`, `lint-orphan-test-suites.sh`, `guard-vacuity-floor.test.sh`, `test-jump-holder-gate.sh`, `test-all.sh`, `test-affected-paths.sh`, `suite-durations.tsv`, `suite-shard-legs.tsv`) | — | inferred — justification: mandatory repo-wide CI registration invariants that fail PR checks whenever a new standalone Terraform root, `.pr-plan-skip` sentinel, R2 state key, Better Stack-polling workflow, or `*.test.sh` / `tests/scripts/test-*.sh` suite is added (verified against `infra/web1-luks-rehearsal/`). |

### Split Assessment

- Subsystems touched: `6` — `infra/`, `.github/`, `scripts/`, `tests/`, `apps/web-platform` (quarantined `test/` only), `plugins/soleur` (test registry pins only), `knowledge-base/`
- Planned files: `~37` (`~22` new files + `~15` minimal 1-to-5-line CI registry & doc edits) | Estimated changed lines: `~2,400`
- Thresholds: `>= 4` subsystem roots OR `> 25` planned files OR `> 800` estimated lines
- Recommendation: **single PR** — kept atomic as one PR (mirroring `infra/web1-luks-rehearsal/` PR #14851) because Terraform root, `.pr-plan-skip`, R2 `SHARED_NATIVE_KEYS`, workflow, plan-shape guard, Better Stack allowlist, orphan-suite registration, and offline harness form a single atomic CI-passing unit: splitting the root from the CI registries would make PR 1 fail repo-wide CI census guards, and splitting the harness from `cloud-init.sh` would leave `cloud-init.sh` pointing at uncommitted scripts.

---

## Acceptance Criteria

### Functional Requirements
- [ ] `infra/stage0-cpx32-conformance/` defines the standalone disposable Hetzner `hel1` `cpx32` (`ubuntu-26.04`) Terraform root with disjoint R2 key `stage0-cpx32-conformance/terraform.tfstate`, `.pr-plan-skip`, lockfile-pinned `hetznercloud/hcloud` `1.63.0` matching `apps/web-platform/infra/.terraform.lock.hcl` verbatim, closed 4-managed + 1-data resource set (zero volumes, zero private network, zero Doppler/Cloudflare, deny-all inbound firewall), hard `$5.00` USD NTE / `<= 4h` preconditions, and `< 8 KiB` zero-SSH `cloud-init.sh` with `curl -K -` stdin auth and `shred -u` cleanup.
- [ ] `scripts/stage0-cpx32-conformance-plan-shape.sh` enforces fail-closed `apply`, `destroy`, and `--check-root` validation refusing unlisted resources, imports, non-`cpx32`/non-`hel1`/non-`ubuntu-26.04` hosts, inbound firewall rules, private networks, volumes, and delete-protected deletes.
- [ ] `.github/workflows/stage0-cpx32-conformance.yml` implements AP-024 `workflow_dispatch`-only jobs: credential-free `preview`, reviewer-gated `run` (`environment: web-platform-infra-apply`, `refs/heads/main`, `run_attempt == 1`, `confirm == "RUN-STAGE0-CPX32"`, `timeout-minutes <= 120`), unattended `teardown` (`if: always() && ... && needs.run.outputs.validated == 'true'`, `environment: infra-privileged`, guarded `plan -destroy`, 6-endpoint paginated zero-orphan Hetzner API readback, evidence finalization & grading), and `teardown_only` recovery arm.
- [ ] `apps/web-platform/test/s0-cpx32-conformance-spike/` implements the quarantined offline-tested 5-stage bundled harness (`run-cpx32-bundled.mjs`, `uds-bridge.cjs`, `s5-nftables-probe.sh`, `arm-b-k3s-setup.sh`), verified 64-hex SHA-256 `upstream-pins.ts` (zero `curl | sh`), and strict `zod/v4` `conformance-evaluator.ts` covering `S2-7`, `S2-8`, `S0-1..S0-6` (with deterministic 12-month TCO decision rule + 8 GiB & 32 GiB density output), S5 host `inet OUTPUT` nftables, and S6 pre-LUKS `cpx32` two-tenant isolation parity (inner `bwrap` disabled).
- [ ] `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` locks pre-run `S0-1..S0-6` criteria and TCO decision rule while staying `status: proposed` and leaving PR `#14923`'s S2 rows untouched.
- [ ] `knowledge-base/operations/expenses.md` adds ONE `One-Time` row (`0.00 | approved-not-billing | 2026-12-29`) documenting the `2026-12-29T20:06:31Z` `"approve bundled"` authorization (`Ref #14941`, hard `$5.00` USD NTE cap, est. `~$0.28`, single `verify_by` marker).
- [ ] Zero live cloud VM provisioning or spend occurs; zero production runtime (`server/`/`lib/`), `apps/web-platform/infra/**`, legal, or sibling-worktree files are modified; `#9773`, `#9842`, `#9844`, `#9854`, `#9859`, `#14404`, `#14941` stay OPEN (`Ref` only).

### Non-Functional Requirements & Quality Gates
- [ ] All 11 CI registries are updated and pass offline: `terraform fmt -check`, `terraform init -backend=false -lockfile=readonly`, `terraform validate`, `terraform test`, `infra/stage0-cpx32-conformance/main.test.sh`, `tests/scripts/test-stage0-cpx32-conformance-{plan-shape,workflow}.sh`, Vitest `test/s0-cpx32-conformance-spike/` (`< 10 s`), ESLint (`0` errors/`0` warnings), `lint-betterstack-emitter-read.sh`, `lint-orphan-test-suites.sh`, `guard-vacuity-floor.test.sh`, `infra-validation-detect.test.sh`, `r2-state-move.test.sh`, `r2-p4-fence.test.sh`, `test-jump-holder-gate.sh`, `test-infra-privileged-tier-census.sh`, `lint-encryption-posture.py`, `expenses-verify-by-check.sh`, `c4-count-parity.test.sh`, and `lint-infra-no-human-steps.py`.
- [ ] NFR register (`knowledge-base/engineering/architecture/nfr-register.md`) assessment: zero production NFR changes status in Stage 0; disposable root satisfies `NFR-001`/`NFR-033` (secret-free Better Stack structured markers), `NFR-024`/`NFR-038` (zero SSH, deny-all inbound, SHA-256 binary pins, zero prod credentials), and `NFR-026` (HTTPS TLS 1.2+ with cert verification ON).

---

## Domain Review

**Domains relevant:** engineering (CTO), finance (`expenses.md` `approved-not-billing` row)

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Binding CTO Engineering Rulings `T1`–`T4` issued `2026-12-29` and persisted in `knowledge-base/project/specs/feat-one-shot-9844-9859-s2-s0-cpx32/decision-challenges.md` (standalone `infra/stage0-cpx32-conformance/`, locked `S0-1..S0-6` + deterministic TCO rule in `ADR-355`, 5-stage sequential pre-`k3s` -> post-Arm-A boot order with fail-closed SHA-256 pins, zero-conflict quarantine from PR `#14923`, and `$0.00` PR build vs. post-merge dispatch boundary).

### Finance

**Status:** reviewed (via operator `"approve bundled"` authorization `2026-12-29T20:06:31Z`, Ref `#14941`, and live `2026-12-27` Hetzner `hel1` net rates in `expenses.md:122`)
**Assessment:** Worst-case 4h `cpx32` + IPv4 draw is `$0.28` USD incl. 20% VAT (`< 6%` of approved `$5.00` USD hard cap); PR `#14954` books `0.00 | approved-not-billing` in `expenses.md` One-Time table and flips to `retired` with measured hours/cost only after live teardown completes.

### Product/UX Gate

**Tier:** none — zero UI-surface files in `## Files to Create` or `## Files to Edit`; zero user-facing copy or interactive surfaces.

---

## Test Scenarios

### Unit Tests (Pyramid Layer: `unit`)
1. **Terraform guardrail tests (`infra/stage0-cpx32-conformance/tests/conformance-guardrails.tftest.hcl`, `unit`):**
   - Given default variables (`cpx32`, `hel1`, `max_hours=2`), when `terraform test` runs with `mock_provider`, then plan succeeds with `worst_case_vat_incl_usd <= 5.00`, `hcloud_firewall` rules all `direction == "out"`, and `host_name` prefixed `soleur-stage0-cpx32-`.
   - Given `max_hours=4`, when `terraform test` runs, then `worst_case_vat_incl_usd` is in `(0.25, 0.32]` (`<= 5.00`).
   - Given invalid inputs (`server_type="cx33"`, `location="fsn1"`, `max_hours=5`, `max_hours=0`, `repo_commit_sha="not-hex"`, `conformance_run_id="prod"`, unpinned `betterstack_ingest_url`, unsafe `betterstack_logs_token`), when `terraform test` runs, then each run fails on the exact expected variable validation block.
2. **Plan-shape guard & evidence grader (`tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh`, `unit`):**
   - Given valid `apply` (including Terraform 1.10 empty `after_unknown` skeleton) and `destroy` plans, when `stage0-cpx32-conformance-plan-shape.sh` runs, then it exits `0` with `PASS`.
   - Given plans with unlisted resources, `importing`, `hcloud_volume`, `hcloud_server_network`, inbound firewall rule, wrong `server_type`/`location`/`image`, empty `apply` plan, or `delete_protection=true` on destroy, then it exits `1` naming the violation.
   - Given valid vs. tampered `soleur.stage0_cpx32_evidence.v1` JSON (missing stage, `surviving_resources: 1`, `destroy_ok: false`, `NaN`, spend `> 5.00`), when `stage0_cpx32_grade_evidence` runs, then valid returns `0` (`PASS`) and every mutant returns `1` (`HOLD`).
3. **Workflow structural & mutation suite (`tests/scripts/test-stage0-cpx32-conformance-workflow.sh`, `unit`):**
   - Given `.github/workflows/stage0-cpx32-conformance.yml`, when structural check, `bash -n`, `py_compile`, and `>= 14` `cmp`-verified mutations run, then real workflow passes and 100% of mutants are killed.
   - Given real extracted `validate` and `finalize_evidence` step bodies, when executed against valid and invalid env vars, then valid inputs emit `validated=true` + expected USD cap and invalid inputs (`non-main`, `run_attempt=2`, wrong confirm, `max_hours=5`, blank reason) exit `1`.
4. **Quarantined harness, pins, & evaluator suites (`apps/web-platform/test/s0-cpx32-conformance-spike/*.test.ts`, `unit`):**
   - Given `boundary-guard.test.ts`, when Scan 1 + Scan 2 + mutation rows run, then `0` prod leaks and `0` cross-spike imports pass while all synthetic violation mutants fail.
   - Given `upstream-pins-and-scripts.test.ts`, when inspecting `upstream-pins.ts`, `cloud-init.sh`, `s5-nftables-probe.sh`, and `arm-b-k3s-setup.sh`, then all 4 upstream artifacts carry non-placeholder 64-hex SHA-256 digests, zero `curl | sh` exists, and `cloud-init.sh` stays `< 8 KiB`.
   - Given `conformance-evaluator.test.ts`, when evaluating synthetic passing/failing `S2-7`, `S2-8`, `S0-1..S0-6` (Arm A wins vs. Arm B wins vs. Arm B > `2,048 MiB` idle RSS fails density), S5 nftables, and S6 parity payloads + `uds-bridge.cjs` loopback UDS streaming with real `CUT_SHORT` TCP `RST`, then every pass/fail and TCO branch matches the locked `ADR-355` criteria.

### Integration Verification (Pyramid Layer: `integration`, Offline Local & CI — Zero Cloud Provisioning)
- `bash infra/stage0-cpx32-conformance/main.test.sh` -> exits `0` (`PASS`).
- `terraform -chdir=infra/stage0-cpx32-conformance fmt -check -recursive . && terraform -chdir=infra/stage0-cpx32-conformance init -backend=false -input=false -lockfile=readonly && terraform -chdir=infra/stage0-cpx32-conformance validate && terraform -chdir=infra/stage0-cpx32-conformance test` -> exits `0`.
- `bash scripts/stage0-cpx32-conformance-plan-shape.sh --check-root infra/stage0-cpx32-conformance` -> prints `PASS` and exits `0` (`< 1 s`).
- `cd apps/web-platform && ./node_modules/.bin/vitest run test/s0-cpx32-conformance-spike/` -> passes `< 10 s`.
- Repo-wide CI census suites (`lint-betterstack-emitter-read.sh`, `lint-orphan-test-suites.sh`, `guard-vacuity-floor.test.sh`, `infra-validation-detect.test.sh`, `r2-state-move.test.sh`, `r2-p4-fence.test.sh`, `test-jump-holder-gate.sh`, `test-infra-privileged-tier-census.sh`, `lint-encryption-posture.py`, `expenses-verify-by-check.sh`, `c4-count-parity.test.sh`) -> all exit `0`.

---

## Files to Create

- `infra/stage0-cpx32-conformance/main.tf`
- `infra/stage0-cpx32-conformance/conformance.tf`
- `infra/stage0-cpx32-conformance/variables.tf`
- `infra/stage0-cpx32-conformance/outputs.tf`
- `infra/stage0-cpx32-conformance/cloud-init.sh`
- `infra/stage0-cpx32-conformance/.pr-plan-skip`
- `infra/stage0-cpx32-conformance/.gitignore`
- `infra/stage0-cpx32-conformance/.terraform.lock.hcl`
- `infra/stage0-cpx32-conformance/main.test.sh`
- `infra/stage0-cpx32-conformance/tests/conformance-guardrails.tftest.hcl`
- `.github/workflows/stage0-cpx32-conformance.yml`
- `scripts/stage0-cpx32-conformance-plan-shape.sh`
- `tests/scripts/lib/stage0-cpx32-conformance-gate.sh`
- `tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh`
- `tests/scripts/test-stage0-cpx32-conformance-workflow.sh`
- `apps/web-platform/test/s0-cpx32-conformance-spike/upstream-pins.ts`
- `apps/web-platform/test/s0-cpx32-conformance-spike/conformance-evaluator.ts`
- `apps/web-platform/test/s0-cpx32-conformance-spike/uds-bridge.cjs`
- `apps/web-platform/test/s0-cpx32-conformance-spike/run-cpx32-bundled.mjs`
- `apps/web-platform/test/s0-cpx32-conformance-spike/s5-nftables-probe.sh`
- `apps/web-platform/test/s0-cpx32-conformance-spike/arm-b-k3s-setup.sh`
- `apps/web-platform/test/s0-cpx32-conformance-spike/boundary-guard.test.ts`
- `apps/web-platform/test/s0-cpx32-conformance-spike/conformance-evaluator.test.ts`
- `apps/web-platform/test/s0-cpx32-conformance-spike/upstream-pins-and-scripts.test.ts`

## Files to Edit

- `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (additive `S0-1..S0-6` pre-run criteria & TCO rule; keep `status: proposed`)
- `knowledge-base/operations/expenses.md` (one `One-Time` `0.00 | approved-not-billing | 2026-12-29` row)
- `.github/workflows/infra-validation.yml` (`pull_request.paths`)
- `plugins/soleur/test/infra-validation-detect.test.sh` (TS13b `SENTINEL_SET`)
- `scripts/r2-state-move.sh` (`SHARED_NATIVE_KEYS`)
- `plugins/soleur/test/r2-state-move.test.sh` (`S_NATIVE`)
- `plugins/soleur/test/r2-p4-fence.test.sh` (CZ.* workflow census)
- `scripts/lint-betterstack-emitter-read.sh` (`ALLOW` map)
- `scripts/lint-orphan-consumed-workflows.txt` (sorted workflow list)
- `scripts/lib/test-relevance-paths.sh` (`LINT_ORPHAN_BATTERY_PATHS` sorted workflow block)
- `scripts/lint-orphan-test-suites.sh` (`DOUBLE_COVERED_ACK`)
- `scripts/guard-vacuity-floor.test.sh` (last `PROMOTED_FILES` regex)
- `tests/scripts/test-jump-holder-gate.sh` (`OTHER_ROOTS` + `G2-mustpass`)
- `scripts/test-all.sh` (`run_suite` for the 2 new `tests/scripts/test-stage0-cpx32-conformance-*.sh` suites)
- `scripts/lib/test-affected-paths.sh` (affected-path arrays for the 2 new suites)
- `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` (shard manifest entries for the 2 new suites)

---

## Risks & Mitigations

### Precedent-Diff vs. `infra/web1-luks-rehearsal/` (Deepen-Plan §4.4)

| Dimension | `infra/web1-luks-rehearsal/` Precedent | `infra/stage0-cpx32-conformance/` (This Plan) | Rationale |
|---|---|---|---|
| Resource count | 8 managed + 1 data (includes `hcloud_volume`, `hcloud_volume_attachment`, `random_password`, `random_id`) | **4 managed + 1 data** (drops volume/attachment/random) | `cpx32` local NVMe ext4 satisfies block-backed ext4; avoids unnecessary volume spend & LUKS ledger coupling |
| OS image | `ubuntu-24.04` | **`ubuntu-26.04`** | Matches prod `web-2`/`bastion`/`git-data`/`inngest` and `S2-7` target host |
| Spend ceiling | `EUR 10.00`, `max_hours <= 72` (`cpx22`/`cpx32`) | **`USD $5.00`**, `max_hours <= 4` (`cpx32` only; est. `$0.28`) | Matches Ref `#14941` bundled NTE spend ceiling and tight runaway-VM bound (CTO `T1` dissent) |
| Lifecycle phases | 4 CI phases (`seed`, `detach`, `adopt`, `destroy`) | **2 CI phases (`apply`, `destroy`)** | Single VM runs 5 sequential internal stages (Stages 1–4 pre-`k3s`, Stage 5 Arm B) then powers off |
| Harness delivery | Inline `cloud-init-seed.sh` / `cloud-init-adopt.sh` | **Minimal `< 8 KiB` `cloud-init.sh`** cloning exact `repo_commit_sha` + SHA-256 verifying 4 upstream artifacts | Stays well under Hetzner 32 KiB `user_data` cap and runs the exact offline-tested commit |
| Teardown & orphan check | `if: always()` under `infra-privileged` + 6-endpoint paginated Hetzner readback | **Identical** (`servers`, `volumes`, `primary_ips`, `firewalls`, `ssh_keys`, `images?type=snapshot`, `per_page=50`) | Strict superset of 4-collection zero-orphan check; unattended cleanup never stalls |

### Verify-the-Negative & Post-Edit Self-Audit (Deepen-Plan §4.45)

- **Negative security claim 1 (`ZERO production edits`):** Confirmed — `## Files to Edit` contains zero paths under `apps/web-platform/server/`, `apps/web-platform/lib/`, `apps/web-platform/infra/`, `apps/web-platform/app/`, or frozen Stage-3 legal files; `boundary-guard.test.ts` pins this mechanically.
- **Negative security claim 2 (`ZERO SSH, zero remote-exec, zero GitHub PATs`):** Confirmed — `conformance.tf` uses throwaway `tls_private_key` solely to suppress Hetzner password email, deny-all inbound `hcloud_firewall`, zero `provisioner` blocks, and `cloud-init.sh` clones the verified `PUBLIC` repo with zero GitHub credentials; `test-stage0-cpx32-conformance-workflow.sh` rejects any `ssh`/`scp` command.
- **Negative security claim 3 (`ZERO live spend during PR #14954`):** Confirmed — `.pr-plan-skip` excludes the root from Tier-A `plan`, workflow is `workflow_dispatch`-only defaulting to credential-free `preview`, and `expenses.md` records `0.00 | approved-not-billing`.
- **Post-edit self-audit:** Zero dropped/renamed symbols left dangling; every path in `## Files to Create` and `## Files to Edit` is consistent across `## Technical Approach`, `## Guard Contract`, `## Scope Check`, and `tasks.md`.

### Residual Risks
- **Upstream mirror latency during Stage 5 (`k3s` + `agent-sandbox`):** Mitigated by `timeout-minutes: 120` on `run`, fail-closed SHA-256 verification, and automatic `teardown` capping any transient failure at `< $0.05`.
- **Sibling PR `#14923` rebase on `ADR-355`:** Mitigated by keeping our `ADR-355` edit strictly additive in the S0 section (`#### Spike S0 (#9859)`) without editing PR `#14923`'s S2 section.
- **Real `claude` CLI binary inside `cpx32` for `S2-8`:** Cloud-init installs pinned `@anthropic-ai/claude-code@2.1.354` (matching `apps/web-platform/package.json:33`) against the local hermetic mock Anthropic SSE server (zero live Anthropic API key or spend).
