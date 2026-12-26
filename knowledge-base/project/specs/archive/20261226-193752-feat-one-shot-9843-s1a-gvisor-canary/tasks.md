# Tasks: Stage 0 Spike S1a — gVisor `runsc` `systrap` Canary on Real Node + `claude` CLI Workload (#9843)

Plan: `knowledge-base/project/plans/2026-12-26-feat-s1a-gvisor-runsc-systrap-canary-plan.md`
Decision record: `knowledge-base/project/specs/feat-one-shot-9843-s1a-gvisor-canary/decision-challenges.md`
Branch: `feat-one-shot-9843-s1a-gvisor-canary`
Issues: Closes `#9843` · Ref `#9842`, `#9854` (keep `#9854` and `#9842` OPEN until S0–S6 report)

## Phase 1: Lock Pre-Run S1a Numeric Pass/Fail Criteria in `ADR-355` (BEFORE Running Measurements)

- [x] 1.1 Verify CTO rulings `T1–T4` are finalized in `knowledge-base/project/specs/feat-one-shot-9843-s1a-gvisor-canary/decision-challenges.md`.
- [x] 1.2 Edit `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`status: proposed`, NO `adr:` frontmatter key):
  - [x] 1.2.1 Insert `#### Spike S1a (#9843) — Locked Pre-Run Criteria (Ruled by CTO Agent, 2026-12-26, Items T1–T4)` locking all 10 criteria (`S1a-1` through `S1a-10`) and the exact `ADR-325` Flip Fact F2 / TR5 failure trigger (committed pre-run in `2f411c213c`).
  - [x] 1.2.2 Mark the S1a row in the Stage-0 table as `Pre-run thresholds locked (measurement in progress)` prior to execution.
- [x] 1.3 Verify `bash scripts/check-adr-ordinals.sh` exits 0 before running any benchmark.

## Phase 2: `runsc` Pin Verifier, Hardened OCI Bundle Builder, & `runsc` Runner

- [x] 2.1 Create `apps/web-platform/test/gvisor-canary-spike/runsc-pin.ts` pinning `release-20261226.0` (verified past CVE-2026-96812 commit `573a9e73cf844f9196cbdf776d6a98836b5c0f5c`) with fail-closed SHA-256 verification.
- [x] 2.2 Create `apps/web-platform/test/gvisor-canary-spike/oci-bundle.ts` with fail-closed `assertBlockBackedFilesystem`, `buildS1aOciConfig`, `validateOciConfigNoDevices`, and `materializeOciBundle`.
- [x] 2.3 Create `apps/web-platform/test/gvisor-canary-spike/runsc-runner.ts` with rootless `runsc --platform=systrap` execution, guaranteed cleanup, and non-double-counted `RssAnon + deduped RssFile + max RssShmem` memory sampling.

## Phase 3: Synthetic Anthropic Messages SSE Mock Server & Real-Workload Harness

- [x] 3.1 Create `apps/web-platform/test/gvisor-canary-spike/mock-anthropic-sse.ts` (`127.0.0.1:0`, synthetic decoy key, `ADR-354` paths, tool-use round-trip + paced 50-delta SSE modes).
- [x] 3.2 Create `apps/web-platform/test/gvisor-canary-spike/workloads.ts` (1,050-file bare git repo, 24-pkg/576-file offline npm fixture, 2,000-file open/close I/O script, CVE-2026-96812 device-node probe, live `stream_event` delta parser, CTO T1–T3 threshold evaluator).
- [x] 3.3 Create `apps/web-platform/test/gvisor-canary-spike/run-canary.ts` executing all 10 criteria across bare, `runsc --directfs=true`, and `runsc --directfs=false`.

## Phase 4: Always-On Offline Unit Suites & Structural Guards

- [x] 4.1 Create `apps/web-platform/test/gvisor-canary-spike/runsc-pin.test.ts` (Guard 2, 7/7 tests).
- [x] 4.2 Create `apps/web-platform/test/gvisor-canary-spike/mock-anthropic-sse.test.ts` (5/5 tests).
- [x] 4.3 Create `apps/web-platform/test/gvisor-canary-spike/boundary-guard.test.ts` (Guard 1, 7/7 tests with 5-row mutation matrix).

## Phase 5: Execute Live `runsc` Canary, Publish Results, Update `ADR-355`, & Verify Gates

- [x] 5.1 Execute live `./node_modules/.bin/tsx test/gvisor-canary-spike/run-canary.ts` against SHA-256-verified `runsc release-20261226.0` on dm-crypt `ext4` block storage.
- [x] 5.2 Create `knowledge-base/project/s1a-gvisor-canary-spike-results.md` recording `## Verdict: FAIL (ADR-325 Flip Fact F2 FIRES)`, complete raw scoreboard, honest caveats, and S1b `#9863` routing.
- [x] 5.3 Update `ADR-355` Stage-0 S1a outcome row + CTO T3 `--directfs=true` sentry privilege residual under Threats T3/T5 (keeping `status: proposed` and `#9854` OPEN).
- [x] 5.4 Run all affected local verification gates cleanly (`check-adr-ordinals.sh`, `lint-integration-env-gates.sh`, `lint-trap-tempfile-ownership.py`, Vitest suites, `typecheck`, `lint`, `c4-count-parity.test.sh`).
