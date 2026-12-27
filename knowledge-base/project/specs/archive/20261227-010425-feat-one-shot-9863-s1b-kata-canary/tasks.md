# Tasks: Stage 0 Spike S1b — Kata Containers / Cloud Hypervisor Canary on Real Node + `claude` CLI Workload (#9863)

Plan: `knowledge-base/project/plans/2026-12-26-chore-s1b-kata-cloud-hypervisor-canary-plan.md`
Decision record: `knowledge-base/project/specs/feat-one-shot-9863-s1b-kata-canary/decision-challenges.md`
Branch: `feat-one-shot-9863-s1b-kata-canary`
Issues: Closes `#9863` · Ref `#9842`, `#9854`, `#9866` (keep `#9854`, `#9842`, and `#9866` OPEN until Stage-0 spikes report)

## Phase 1: Lock CTO-Ruled Pre-Run Thresholds in `ADR-355` (BEFORE Running Benchmarks)

- [ ] 1.1 Verify CTO rulings `T1–T4` are finalized in `knowledge-base/project/specs/feat-one-shot-9863-s1b-kata-canary/decision-challenges.md`.
- [ ] 1.2 Edit `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`status: proposed`, NO `adr:` frontmatter key):
  - [ ] 1.2.1 Insert `#### Spike S1b (#9863) — Locked Pre-Run Criteria (Ruled by CTO Agent, 2026-12-26, Items T1–T4)` locking all 10 criteria (`S1b-1a`/`S1b-1b` through `S1b-10`), `virtiofs` primary vs. `virtio-blk` comparison rule, per-sandbox microVM memory ceiling, and post-run TR5/Kata routing rule.
  - [ ] 1.2.2 Mark the S1b row in the Stage-0 table as `Pre-run thresholds locked (measurement in progress)` prior to execution.
- [ ] 1.3 Verify `bash scripts/check-adr-ordinals.sh` and `python3 scripts/lint-cve-safe-status.py` pass before Phase 3 executes.

## Phase 2: Build Quarantined S1b Harness & Always-On Offline Unit/Guard Suites

- [ ] 2.1 Create `apps/web-platform/test/kata-canary-spike/kata-pin.ts` (official Kata `4.5.0` SHA-256 constants, pre-exec open-fd `verifyOpenFileSha256`, `validateVirtiofsdArgs`, `validateClhArgs`).
- [ ] 2.2 Create `apps/web-platform/test/kata-canary-spike/guest-image.ts` (unprivileged read-only `ext4` runtime rootfs via `mkfs.ext4 -d` + minimal `cpio.gz` initramfs with `virtiofs` / `virtio-blk` mount, `AF_VSOCK` guest command agent, and `socat` loopback HTTP->vsock SSE forwarder).
- [ ] 2.3 Create `apps/web-platform/test/kata-canary-spike/kata-runner.ts` (`assertBlockBackedFilesystem` `statfs` guard, `virtiofsd` + `cloud-hypervisor` cold & warm-pool lifecycle, host-side `virtio-vsock` SSE proxy, non-double-counted `computeHostMicroVmMemoryMiB`, guaranteed teardown).
- [ ] 2.4 Create `apps/web-platform/test/kata-canary-spike/mock-anthropic-sse.ts` (self-contained local `127.0.0.1:0` synthetic Anthropic Messages SSE mock server, zero real credentials, `ADR-354` path contract).
- [ ] 2.5 Create `apps/web-platform/test/kata-canary-spike/workloads.ts` (exact S1a-parity 1,050-file bare git repo, 24-pkg/576-file offline npm fixture, 2,000-file open/close script, strict `stream_event` delta parser, inside-guest kernel/device/confinement probe, and `S1b-1a..S1b-10` threshold evaluator).
- [ ] 2.6 Create `apps/web-platform/test/kata-canary-spike/run-canary.ts` (standalone `tsx` runner executing bare baseline, Kata `virtiofs` cold/warm-pool/I/O/CLI/memory/`N=4` concurrent, and Kata `virtio-blk` comparison).
- [ ] 2.7 Create offline Vitest unit & guard suites (`< 10 s`, zero `/dev/kvm` or Kata binary dependency in CI):
  - [ ] 2.7.1 `apps/web-platform/test/kata-canary-spike/boundary-guard.test.ts` (Guard 1, 5-row mutation matrix).
  - [ ] 2.7.2 `apps/web-platform/test/kata-canary-spike/kata-pin.test.ts` (Guard 2, 5-row mutation matrix).
  - [ ] 2.7.3 `apps/web-platform/test/kata-canary-spike/kata-runner.test.ts` (Guard 3, 4-row mutation matrix).
  - [ ] 2.7.4 `apps/web-platform/test/kata-canary-spike/mock-anthropic-sse.test.ts` (SSE server & bare fixture determinism).

## Phase 3: Run Live Bare vs. Cloud Hypervisor (`virtiofs` + `virtio-blk` + Cold + Warm-Pool + `N=4`) Benchmarks

- [ ] 3.1 Execute live `./node_modules/.bin/tsx test/kata-canary-spike/run-canary.ts` against SHA-256-verified Kata `4.5.0` artifacts (`~/.cache/soleur-s1b-kata/`) on dm-crypt `ext4` block storage (`/data/git-repositories/.s1b-bench-ext4`).
- [ ] 3.2 Verify zero leftover `cloud-hypervisor` or `virtiofsd` processes and clean removal of ephemeral workspace images/sockets.

## Phase 4: Record Results, Update `ADR-355`, Capture Learnings, & Run All Gates

- [ ] 4.1 Create `knowledge-base/project/s1b-kata-canary-spike-results.md` with explicit `## Verdict: PASS|FAIL`, complete side-by-side S1b vs. S1a raw scoreboard, hardware/shim/vsock caveats, and post-run routing recommendation.
- [ ] 4.2 Update `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` Stage-0 S1b outcome row (keeping `status: proposed` and `#9854`/`#9842` OPEN).
- [ ] 4.3 Create `knowledge-base/project/learnings/2026-12-26-s1b-kata-cloud-hypervisor-canary-virtiofs-vs-blk-and-warm-pool-findings.md`.
- [ ] 4.4 Run all local verification gates cleanly (`check-adr-ordinals.sh`, `lint-integration-env-gates.sh`, `lint-trap-tempfile-ownership.py --check-highwater`, `lint-cve-safe-status.py`, `lint-infra-no-human-steps.py --changed`, Vitest suites including S1a `boundary-guard.test.ts` + `repo-wide-containment.test.ts` + `eslint-config.test.ts`, `npm run typecheck`, `npm run lint`, `c4-count-parity.test.sh`).
- [ ] 4.5 Post Epic `#9842` side-by-side S1a vs. S1b go/no-go comment and open conditional TR5 fallback design issue if both S1a and S1b fail.
