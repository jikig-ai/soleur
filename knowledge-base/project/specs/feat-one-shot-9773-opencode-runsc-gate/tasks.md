# Tasks: Stage-0 OpenCode v2.5.1 Exact-Image-in-`runsc` Verification Gate & `ADR-355` CTO Ratio Amendment

Plan: `knowledge-base/project/plans/2026-12-27-chore-opencode-v251-runsc-verification-gate-plan.md`
Decision record: `knowledge-base/project/specs/feat-one-shot-9773-opencode-runsc-gate/decision-challenges.md`
Branch: `feat-one-shot-9773-opencode-runsc-gate`
Issues: Ref `#9773`, Ref `#9842`, Ref `#9854`, Ref `#14404` (NEVER `Closes` — all four issues stay OPEN; `ADR-355` stays `status: proposed`)

## Phase 1: Lock `ADR-355` CTO Ratio Amendment (R1) & Pre-Run `OC-1..OC-7` Gate Criteria (BEFORE Live Measurement)

- [ ] 1.1 Verify CTO rulings `R1` and `R2` are recorded verbatim in `knowledge-base/project/specs/feat-one-shot-9773-opencode-runsc-gate/decision-challenges.md`.
- [ ] 1.2 Edit `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`status: proposed`, NO `adr:` frontmatter key):
  - [ ] 1.2.1 Add `#### CTO Ratio Amendment & Stage-0 OpenCode v2.5.1 Exact-Image-in-runsc Gate (Ruled by CTO Agent, 2026-12-27, Items R1–R2)` explicitly recording:
    - Amended Stage-0 thresholds (`S1a-2`: ratio `<= 6.0x` AND `p95 <= 2,000 ms`; `S1a-6`: `p50 <= 5 ms` AND total local `p95 <= 50 ms` AND delta `p95 <= 40 ms`; `--directfs=false` permanently ineligible) while preserving the original 2026-12-26 S1a FAIL (`8/10`) and S1b FAIL (`8/11`) historical measurements verbatim.
    - Mandatory `$0.00` Stage-0 OpenCode v2.5.1 exact-image-in-`runsc` gate criteria table (`OC-1` through `OC-7`) and substrate-flip rule (failure in `runsc` or S2/S3/S5 flips primary substrate to Kata `virtio-blk`).
    - Updated `ADR-355` Stage-0 status table adding the `S0-OC` (`OpenCode v2.5.1 in runsc`) row as `Pre-run criteria locked (measurement in progress)` while keeping `status: proposed` and `#9854`/`#9842`/`#9773`/`#14404` OPEN.
- [ ] 1.3 Run `bash scripts/check-adr-ordinals.sh` and `python3 scripts/lint-cve-safe-status.py --paths knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` before executing the live spike.

## Phase 2: Extend Quarantined `oci-bundle.ts` & `workloads.ts` (Zero Production Edits)

- [ ] 2.1 Edit `apps/web-platform/test/gvisor-canary-spike/oci-bundle.ts`:
  - [ ] 2.1.1 Add optional `extraReadOnlyMappedBinds?: readonly { readonly source: string; readonly destination: string }[]` to `BuildS1aOciConfigOptions`, normalizing destinations, preventing reserved-destination collisions, mounting with `["rbind", "ro", "nodev", "nosuid"]`, and passing through `validateOciConfigNoDevices()` and `materializeOciBundle()` symlink/device-node checks.
- [ ] 2.2 Edit `apps/web-platform/test/gvisor-canary-spike/workloads.ts`:
  - [ ] 2.2.1 Keep `evaluateS1aResults` (2026-12-26 pre-run S1a evaluator) completely unchanged for historical fidelity.
  - [ ] 2.2.2 Add `evaluateS1aAmendedResults(m: S1aMeasuredInputs): S1aAmendedVerdict` encoding CTO R1 (`S1a-2`: ratio `<= 6.0x` AND `p95 <= 2,000 ms`; `S1a-6`: `p50 <= 5 ms` AND total `p95 <= 50 ms` AND delta `p95 <= 40 ms`; `directfsFalseEligible: false` permanently).

## Phase 3: Synthetic OpenAI-Compatible SSE Mock Server & Exact-Image OpenCode-in-`runsc` Gate Harness

- [ ] 3.1 Create `apps/web-platform/test/gvisor-canary-spike/mock-openai-sse.ts`:
  - [ ] 3.1.1 Local `127.0.0.1:0` HTTP server handling `POST /v1/chat/completions` and `POST /api/v1/chat/completions` (`404` on all other paths, `403` on non-decoy `Authorization: Bearer ...` header, `413` on bodies `> 1 MiB`, `.unref()` timers, prompt `< 500 ms` `close()`).
  - [ ] 3.1.2 Auto-detect title-generation requests (`!Array.isArray(parsed.tools) || parsed.tools.length === 0`) vs. agent turns (`tools.length > 0`).
  - [ ] 3.1.3 Support `streaming_delta` mode (paced OpenAI `chat.completion.chunk` SSE deltas with embedded `[D<i>:<epochMs>]` tokens + final `usage` chunk + `data: [DONE]`) and `tool_roundtrip` mode (emits `tool_calls` for OpenCode's real `shell` tool, captures `role: "tool"` message receipt timestamp and content snippet, then emits final stop text).
- [ ] 3.2 Create `apps/web-platform/test/gvisor-canary-spike/opencode-runsc-gate.ts`:
  - [ ] 3.2.1 Pin exact-image metadata (`ghcr.io/jikig-ai/soleur-web-platform:v0.478.7`, image digest `sha256:b50a800b3d46258845240abd9cb241f563431f61c97cd0f11934327089779d16`, `/usr/local/bin/opencode` SHA-256 `68a16c6e3c1ee6d1872bfdc8d5f42aeedfed863cfff3fc4a69e895678d9e025b`, `opencode-broker-plugin.mjs` SHA-256 `6c8483edf3736596c906ace3abcf881fe944bc2ceb5f3a8056e59d34812c7c9f`, decoy key `sk-or-v1-s0-synthetic-decoy-0000000000000000`).
  - [ ] 3.2.2 Implement `isSafeDockerImageRef`, `extractExactImageOpencodeArtifacts` (ephemeral `docker create` -> `docker cp` -> `docker rm -f` in `finally` with SHA-256 pre-exec verification), `buildSyntheticOpencodeConfigJson`, `parseOpencodeNdjsonStream`, `buildBrokerPluginInSandboxProbeScript`, and `evaluateOpencodeRunscGate` (`OC-1..OC-7`, anti-vacuity positive-control checks, substrate-flip determination).
- [ ] 3.3 Create `apps/web-platform/test/gvisor-canary-spike/run-opencode-gate.ts`:
  - [ ] 3.3.1 Standalone CLI runner (`./node_modules/.bin/tsx test/gvisor-canary-spike/run-opencode-gate.ts --runsc <path> [--archive <path>] --bench-dir <block-backed-dir> [--image <ref>] [--out-json <path>]`).
  - [ ] 3.3.2 Executes all `OC-1` through `OC-6` live probes against SHA-256-verified `runsc release-20261226.0 --platform=systrap --rootless --ignore-cgroups --directfs=true` and bare baseline on verified non-`tmpfs` block storage, cleaning up every ephemeral Docker container and temp directory unconditionally in `finally`.

## Phase 4: Always-On Offline Unit & Guard Suites (`< 5 s`, Zero `runsc` / Docker / Network Dependency)

- [ ] 4.1 Create `apps/web-platform/test/gvisor-canary-spike/opencode-runsc-gate.test.ts`:
  - [ ] 4.1.1 Unit tests for `mock-openai-sse.ts` (title vs agent request discrimination, paced `chat.completion.chunk` SSE streaming, `shell` `tool_calls` -> `role: "tool"` round-trip timing, `404` non-allowlisted path, `403` non-decoy Bearer key, `413` oversized body, `< 500 ms` mid-stream `close()`).
  - [ ] 4.1.2 Guard 3 tests (exact-image pin & digest verification, `isSafeDockerImageRef` flag/traversal rejection, synthetic `opencode.json` schema & decoy-only key invariant, `parseOpencodeNdjsonStream`, `evaluateOpencodeRunscGate` PASS/FAIL & substrate-flip matrix, anti-vacuity zero-sample/missing-gvisor/ENOSYS/plugin/leak rejections).
- [ ] 4.2 Extend `apps/web-platform/test/gvisor-canary-spike/runsc-pin.test.ts` with Guard 2 mapped read-only bind tests (host `/dev` mapped source rejected, symlink mapped source into `/dev` rejected, `/usr/local` mapped bind accepted with `nodev,nosuid,ro`).
- [ ] 4.3 Extend `apps/web-platform/test/gvisor-canary-spike/mock-anthropic-sse.test.ts` with CTO R1 `evaluateS1aAmendedResults` unit tests (confirming recorded S1a numbers pass `10/10` under CTO R1 while failing `8/10` under historical `evaluateS1aResults`, `S1a-2 > 6.0x` or `> 2,000 ms` fails, `S1a-6 p50 > 5 ms` or `delta > 40 ms` or `p95 > 50 ms` fails, and `directfsFalseEligible` is permanently `false`).
- [ ] 4.4 Verify `apps/web-platform/test/gvisor-canary-spike/boundary-guard.test.ts` (Guard 1) dynamically scans every new spike file (floor rises automatically from 9 to 13+ files) with zero production leakage and zero forbidden imports.

## Phase 5: Execute Live `$0.00` Verification Gate, Publish Results, Update `ADR-355`, & Verify All Repo Guards

- [ ] 5.1 Obtain/verify SHA-256-pinned `runsc release-20261226.0` into scratch directory on block-backed storage (`/data` or `$HOME/.cache`, never `/tmp`), and run `./node_modules/.bin/tsx test/gvisor-canary-spike/run-opencode-gate.ts` against cached `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7`.
- [ ] 5.2 Create `knowledge-base/project/s0-opencode-runsc-verification-gate-results.md` recording verbatim raw measurements for `OC-1..OC-6`, `evaluateS1aAmendedResults` cross-check (`OC-7`), explicit `## Verdict: PASS` or `## Verdict: FAIL`, hardware-parity & `--network=host`/`--ignore-cgroups` caveats, and S3/S5 vs. Kata `virtio-blk` routing per CTO R1/R2.
- [ ] 5.3 Update `ADR-355` Stage-0 `S0-OC` status row with the measured verdict & link to `s0-opencode-runsc-verification-gate-results.md` (keeping `ADR-355` `status: proposed` and `#9854`/`#9842`/`#9773`/`#14404` OPEN).
- [ ] 5.4 Run all local verification gates and confirm zero stray artifacts or frozen-file edits:
  - [ ] `bash scripts/check-adr-ordinals.sh`
  - [ ] `bash scripts/lint-integration-env-gates.sh`
  - [ ] `python3 scripts/lint-trap-tempfile-ownership.py --check-highwater`
  - [ ] `python3 scripts/lint-cve-safe-status.py`
  - [ ] `python3 scripts/lint-infra-no-human-steps.py --changed`
  - [ ] `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-27-chore-opencode-v251-runsc-verification-gate-plan.md`
  - [ ] `cd apps/web-platform && ./node_modules/.bin/vitest run test/gvisor-canary-spike/ test/repo-wide-containment.test.ts test/eslint-config.test.ts test/c4-render-argv-fixture.test.ts`
  - [ ] `cd apps/web-platform && npm run typecheck && npm run lint`
  - [ ] `git diff --name-only origin/main` confirms zero production edits, zero frozen legal-file edits, and zero edits to `opencode-stage3-wbs-v2.5.md`.
