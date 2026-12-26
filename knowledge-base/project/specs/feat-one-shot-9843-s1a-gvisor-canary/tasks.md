# Tasks: Stage 0 Spike S1a — gVisor `runsc` `systrap` Canary on Real Node + `claude` CLI Workload (#9843)

Plan: `knowledge-base/project/plans/2026-12-26-feat-s1a-gvisor-runsc-systrap-canary-plan.md`
Decision record: `knowledge-base/project/specs/feat-one-shot-9843-s1a-gvisor-canary/decision-challenges.md`
Branch: `feat-one-shot-9843-s1a-gvisor-canary`
Issues: Closes `#9843` · Ref `#9842`, `#9854` (keep `#9854` and `#9842` OPEN until S0–S6 report)

## Phase 1: Lock Pre-Run S1a Numeric Pass/Fail Criteria in `ADR-355` (BEFORE Running Measurements)

- [ ] 1.1 Verify CTO rulings `T1–T4` are finalized in `knowledge-base/project/specs/feat-one-shot-9843-s1a-gvisor-canary/decision-challenges.md`.
- [ ] 1.2 Edit `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`status: proposed`, NO `adr:` frontmatter key):
  - [ ] 1.2.1 Insert `#### Spike S1a (#9843) — Locked Pre-Run Criteria (Ruled by CTO Agent, 2026-12-26)` locking all 10 criteria (`S1a-1` through `S1a-10`: cold start, `git clone`, `npm`/`bun` install, open/close file I/O, tool-call round-trip, streaming-delta p95, steady-state & peak memory, N-concurrent sandboxes, syscall compatibility, and CVE-2026-96812 pin + device-node rejection) and the exact `ADR-325` Flip Fact F2 / TR5 failure trigger.
  - [ ] 1.2.2 Mark the S1a row in the Stage-0 table as `Pre-run thresholds locked (measurement in progress)` while keeping S1b/S0/S2/S3/S5/S6 rows and `status: proposed` intact.
- [ ] 1.3 Verify `bash scripts/check-adr-ordinals.sh` exits 0 before running any benchmark.

## Phase 2: `runsc` Pin Verifier, Hardened OCI Bundle Builder, & `runsc` Runner

- [ ] 2.1 Create `apps/web-platform/test/gvisor-canary-spike/runsc-pin.ts`:
  - [ ] 2.1.1 Pin `release-20261226.0` with verified SHA-256 digests (`gvisor-x86_64.tar.zstd`, `gvisor-x86_64.tar.bz2`, `gvisor-aarch64.tar.zstd`) and CVE-2026-96812 ancestor commit `573a9e73cf844f9196cbdf776d6a98836b5c0f5c`.
  - [ ] 2.1.2 Implement fail-closed `verifySha256Digest` / `verifyFileSha256` and optional atomic downloader/extractor for `runsc`.
- [ ] 2.2 Create `apps/web-platform/test/gvisor-canary-spike/oci-bundle.ts`:
  - [ ] 2.2.1 Implement `assertBlockBackedFilesystem(dirPath, statfsTypeReader?)` rejecting `TMPFS_MAGIC` (`0x01021994`) and `RAMFS_MAGIC` (`0x858458f6`) fail-closed (avoiding literal `"/tmp"` strings per `lint-trap-tempfile-ownership.py`).
  - [ ] 2.2.2 Implement `buildS1aOciConfig(opts)` and `validateOciConfigNoDevices(config)` enforcing `linux.devices = []`, rejecting `/dev/cuse` or any char/block device mount, setting `noNewPrivileges: true`, `cwd: "/workspace"`, private `/proc` + `tmpfs` `/tmp` + `/home/sandbox`, read-only system/Node/`claude` binds, and read-write host-bind `/workspace`.
- [ ] 2.3 Create `apps/web-platform/test/gvisor-canary-spike/runsc-runner.ts`:
  - [ ] 2.3.1 Implement rootless `runsc --platform=systrap --rootless --ignore-cgroups --directfs=<bool> --network=host run <id>` execution with bounded `.unref()`'d timeouts and guaranteed `kill` + `delete --force` cleanup in `finally`.
  - [ ] 2.3.2 Implement `/proc/<pid>/status` (`VmRSS`/`VmHWM`) process-tree memory sampler covering sentry, gofer, and sandboxed workload processes.

## Phase 3: Synthetic Anthropic Messages SSE Mock Server & Real-Workload Harness

- [ ] 3.1 Create `apps/web-platform/test/gvisor-canary-spike/mock-anthropic-sse.ts`:
  - [ ] 3.1.1 Implement local `127.0.0.1:0` HTTP server handling `POST /v1/messages` (and `POST /v1/messages/count_tokens`, returning 404 on non-model paths per `ADR-354`), with deterministic tool-use (`Bash`/`Read`/`Write`) round-trip mode and paced `>= 50`-delta SSE streaming mode with monotonic emission timestamps.
  - [ ] 3.1.2 Ensure zero real credentials (synthetic decoy `sk-ant-s1a-synthetic-decoy-0000`) and clean timer/socket teardown on `close()`.
- [ ] 3.2 Create `apps/web-platform/test/gvisor-canary-spike/workloads.ts`:
  - [ ] 3.2.1 Implement deterministic offline fixture builders: `>= 1,000`-file bare git repo (`S1a-2`), `>= 20`-package / `>= 500`-file offline npm tarball fixture (`S1a-3`, plus optional `bun` arm), and `2,000`-file open/close/stat/read/write + recursive walk (`S1a-4`).
  - [ ] 3.2.2 Implement real Node + pinned `@anthropic-ai/claude-code@2.1.321` / `@anthropic-ai/claude-agent-sdk@0.3.321` workload runner carrying `ADR-354` env invariants and multi-tenant SDK hygiene (`CLAUDE_CONFIG_DIR`, `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`, `DISABLE_AUTOUPDATER=1`, `DISABLE_TELEMETRY=1`) for `S1a-1`, `S1a-5`, `S1a-6`, `S1a-9`.
  - [ ] 3.2.3 Implement CVE-2026-96812 inside-sandbox device-node rejection probe (`/dev/cuse` open + `mknod` fail-closed check, `S1a-10`) and percentile/threshold evaluator (`p50`, `p95`, `max`, slowdown ratios).
- [ ] 3.3 Create `apps/web-platform/test/gvisor-canary-spike/run-canary.ts`:
  - [ ] 3.3.1 Execute `S1a-1` through `S1a-10` across bare baseline, `runsc --directfs=true` (primary gate), and `runsc --directfs=false` (gofer comparison on `S1a-2..S1a-4`), plus `N = 4` concurrent sandboxes (`S1a-8`).
  - [ ] 3.3.2 Emit structured JSON + Markdown scoreboard comparing all raw measurements against locked `ADR-355` criteria.

## Phase 4: Always-On Offline Unit Suites & Structural Guards

- [ ] 4.1 Create `apps/web-platform/test/gvisor-canary-spike/runsc-pin.test.ts` (Guard 2): test SHA-256 verification, `validateOciConfigNoDevices`, `assertBlockBackedFilesystem`, and all 4 Guard 2 mutation rows (zero network, zero `runsc` binary dependency).
- [ ] 4.2 Create `apps/web-platform/test/gvisor-canary-spike/mock-anthropic-sse.test.ts`: test synthetic SSE mock server tool-use round-trip, 50-delta streaming pacing, 404 path refusal, timer cleanup, and bare fixture harness (`< 3 s`, 100% offline).
- [ ] 4.3 Create `apps/web-platform/test/gvisor-canary-spike/boundary-guard.test.ts` (Guard 1): reuse `test/approval/source-scan.ts` enforcing zero production imports of `test/gvisor-canary-spike/` and zero Supabase/BYOK/cc-dispatcher/model-relay imports in spike modules, covering all 5 Guard 1 mutation rows.

## Phase 5: Execute Live `runsc` Canary, Publish Results, Update `ADR-355`, & Verify Gates

- [ ] 5.1 Run `./node_modules/.bin/tsx test/gvisor-canary-spike/run-canary.ts` against SHA-256-verified `runsc release-20261226.0` on verified block-backed host storage (non-`tmpfs`) and capture raw JSON/Markdown measurements.
- [ ] 5.2 Create `knowledge-base/project/s1a-gvisor-canary-spike-results.md`:
  - [ ] 5.2.1 Record explicit `## Verdict: PASS` or `## Verdict: FAIL` and explicit `ADR-325` Flip Fact F2 verdict (noting S4 `#9846` passed in PR `#14728`).
  - [ ] 5.2.2 Publish full measured scoreboard (`bare`, `runsc --directfs=true`, `runsc --directfs=false` for file I/O) across `S1a-1..S1a-10`, host metadata, hardware-parity caveats (local host vs Hetzner `cpx32`, `--network=host` vs S5 netns, `--ignore-cgroups` vs S2 `ADR-161` scopes), and fallback guidance if FAIL.
- [ ] 5.3 Update `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` S1a Stage-0 status row with the measured verdict & results link (keeping `status: proposed` and `#9854` OPEN).
- [ ] 5.4 Run all affected local verification gates cleanly:
  - [ ] 5.4.1 `bash scripts/check-adr-ordinals.sh`
  - [ ] 5.4.2 `bash scripts/lint-integration-env-gates.sh`
  - [ ] 5.4.3 `python3 scripts/lint-trap-tempfile-ownership.py --check-highwater`
  - [ ] 5.4.4 `cd apps/web-platform && ./node_modules/.bin/vitest run test/gvisor-canary-spike/ test/repo-wide-containment.test.ts test/eslint-config.test.ts`
  - [ ] 5.4.5 `cd apps/web-platform && npm run typecheck && npm run lint`
  - [ ] 5.4.6 `bash plugins/soleur/test/c4-count-parity.test.sh`
  - [ ] 5.4.7 Confirm `git diff --name-only origin/main` touches ONLY `knowledge-base/` and `apps/web-platform/test/gvisor-canary-spike/` (zero production file edits), and confirm CI's required `test` check passes on the pushed head.
