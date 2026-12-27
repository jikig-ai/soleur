---
title: "chore: Stage-0 OpenCode v2.5.1 exact-image-in-runsc verification gate and ADR-355 CTO ratio amendment"
type: chore
date: 2026-12-27
slug: chore-opencode-v251-runsc-verification-gate
branch: feat-one-shot-9773-opencode-runsc-gate
issue: 9773
lane: cross-domain
priority: p2-medium
domain: engineering
brand_survival_threshold: none
---

# chore: Stage-0 OpenCode v2.5.1 exact-image-in-`runsc` verification gate and `ADR-355` CTO ratio amendment

## Enhancement Summary

**Deepened on:** 2026-12-27
**Sections enhanced:** 12 (Overview, Research Reconciliation, Research Insights, Technical Approach, Files to Edit/Create, ADR/C4, User-Brand Impact, Observability, Guard Contract, Scope Check, Acceptance Criteria, Test Scenarios, Implementation Tasks, Risks & Mitigations)
**Research & verification sources used:** Live codebase inspection (`ADR-355-tenant-sandboxed-executor-topology.md`, `apps/web-platform/test/gvisor-canary-spike/{boundary-guard.test.ts,oci-bundle.ts,runsc-pin.ts,runsc-runner.ts,workloads.ts,run-canary.ts,mock-anthropic-sse.ts,runsc-pin.test.ts,mock-anthropic-sse.test.ts}`, `apps/web-platform/scripts/opencode-exact-image-probe.mjs`, `apps/web-platform/server/{opencode-launcher.ts,opencode-broker-plugin.ts,opencode-broker-contract.ts,opencode-model-config.ts,opencode-code-adapter.ts,opencode-route-config.ts}`, `apps/web-platform/Dockerfile`, `s1a-gvisor-canary-spike-results.md`, `s1b-kata-canary-spike-results.md`, `d7-01-exact-image-probe-report.md`), live read-only exact-image probe against locally cached `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7`, and live repo-guard inspection (`repo-wide-containment.test.ts`, `c4-render-argv-fixture.test.ts`, `lint-guard-contract.py`, `lint-cve-safe-status.py`, `lint-integration-env-gates.sh`, `lint-trap-tempfile-ownership.py`, `lint-infra-no-human-steps.py`, `check-adr-ordinals.sh`).

### Key Improvements

1. **Empirically verified OpenCode v2.5.1 exact-image wire protocol & native `opencode.json` schema:** Probing locally cached `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7` (`sha256:b50a800b3d46258845240abd9cb241f563431f61c97cd0f11934327089779d16`, `--network=none`) confirmed that `/usr/local/bin/opencode` (`v2.5.1`, Bun `v1.4.4`, SHA-256 `68a16c6e3c1ee6d1872bfdc8d5f42aeedfed863cfff3fc4a69e895678d9e025b`) reads native OpenCode config `$XDG_CONFIG_HOME/opencode/opencode.json` (`"$schema": "https://opencode.ai/config.json"`, `"npm": "@ai-sdk/openai-compatible"`), issues two `POST /v1/chat/completions` requests per turn (first title generation with `tools=[]`, second agent turn with `tools=['edit','glob','grep','question','read','shell','skill','subagent']`), executes its real `shell` tool (not `Bash`) on `finish_reason: "tool_calls"`, creates a real SQLite database at `$XDG_DATA_HOME/opencode/opencode.db`, and emits `step_start` / `tool_use` / `text` / `step_finish` NDJSON lines.
2. **Eliminated OCI read-only submount trap & SQLite `tmpfs` trap:** Host `/usr` is mounted read-only in `oci-bundle.ts`; attempting to submount a single file `/usr/local/bin/opencode` onto an absent host path inside read-only `/usr` fails with `EROFS`/`ENOENT`. Because `/usr/local` already exists as a directory on host `/usr`, extracting the pinned exact-image artifacts into `<extractDir>/usr-local/{bin/opencode,share/soleur/opencode-broker-plugin.{mjs,sha256}}` and mounting `<extractDir>/usr-local -> /usr/local` read-only via a validated `extraReadOnlyMappedBinds` seam places every production artifact at its exact path inside `runsc` without exporting the 10.8 GB image rootfs. Binding `XDG_DATA_HOME` to a per-run block-backed directory (`extraReadWriteBinds`) also exercises SQLite `opencode.db` locking/WAL over real `ext4` `--directfs=true` rather than RAM `tmpfs`.
3. **Preserved S1a historical integrity alongside CTO R1 ratio amendment:** Kept `evaluateS1aResults` in `workloads.ts` unchanged (continuing to evaluate the 2026-12-26 pre-run thresholds where S1a failed 8/10) and added a separate `evaluateS1aAmendedResults` implementing CTO R1 (2026-12-27: `S1a-2` ratio `<= 6.0x` AND `p95 <= 2,000 ms`; `S1a-6` `p50 <= 5 ms` AND total local `p95 <= 50 ms` AND delta `p95 <= 40 ms`; `--directfs=false` permanently ineligible) so historical records are never rewritten or goalpost-moved silently.
4. **Hardened repo-guard compliance from design time:** Verified zero `process.env.<VAR> === "1"` gates (`lint-integration-env-gates.sh`), zero literal `"/tmp"` strings (`lint-trap-tempfile-ownership.py`), zero parent-hop escapes or repo-root helper tokens (`repo-wide-containment.test.ts`), zero production imports inside `test/gvisor-canary-spike/` (Guard 1 `boundary-guard.test.ts` dynamically audits all new files), zero CVE/safe-status pairings (`lint-cve-safe-status.py`), zero frozen legal-file edits, and `Ref #9773 / Ref #9842 / Ref #9854 / Ref #14404` only.

## Overview

Execute the CTO-ruled (`2026-12-27`, Items `R1` and `R2`) **`$0.00` Stage-0 OpenCode v2.5.1 Exact-Image-in-`runsc` Verification Gate** and **`ADR-355` CTO Ratio Amendment** (`Ref #9773`, `Ref #9842`, `Ref #9854`, `Ref #14404`) with **zero live cash spend, zero production code edits, zero frozen legal-file edits, and zero flag flips**:

1. **Lock CTO R1 Ratio Amendment & Pre-Run `OC-1..OC-7` Gate Criteria in `ADR-355` (Before Live Measurement):** Update `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (keeping `status: proposed`, no `adr:` frontmatter key, and all referenced issues OPEN) to record CTO R1's Stage-0 threshold amendment (`S1a-2` `<= 6.0x` AND `p95 <= 2,000 ms`; `S1a-6` `p50 <= 5 ms` AND total local `p95 <= 50 ms` AND delta `p95 <= 40 ms`; `--directfs=false` permanently ineligible; original 2026-12-26 S1a/S1b FAIL rows preserved verbatim) and lock the pre-run `OC-1..OC-7` pass/fail criteria for the mandatory OpenCode v2.5.1 exact-image-in-`runsc` binary gate.
2. **Quarantined Exact-Image OpenCode-in-`runsc` Gate Harness:** Under `apps/web-platform/test/gvisor-canary-spike/` (outside `PRODUCTION_TREES`), add a validated mapped read-only bind seam to `oci-bundle.ts`, add `evaluateS1aAmendedResults` to `workloads.ts`, build a synthetic local OpenAI-compatible SSE mock server (`mock-openai-sse.ts`, `127.0.0.1:0`, decoy Bearer key only), build the exact-image artifact extractor + SHA-256 pre-exec verifier + gate evaluator (`opencode-runsc-gate.ts`), and build a standalone `tsx` runner (`run-opencode-gate.ts`) driving real `/usr/local/bin/opencode` v2.5.1 (`ghcr.io/jikig-ai/soleur-web-platform:v0.478.7`) inside SHA-256-pinned `runsc release-20261226.0 --platform=systrap --rootless --ignore-cgroups --directfs=true`.
3. **Always-On Offline Unit & Guard Suites:** Add `opencode-runsc-gate.test.ts` (Guard 3 + OpenAI SSE mock + NDJSON parser + evaluator matrix) and extend `runsc-pin.test.ts` (Guard 2 mapped read-only bind checks) and `mock-anthropic-sse.test.ts` (CTO R1 amended evaluator checks), all running unconditionally offline in `< 5 s` with zero Docker/`runsc`/network dependency and audited automatically by Guard 1 (`boundary-guard.test.ts`).
4. **Live `$0.00` Execution, Results Publication, & `ADR-355` Status Update:** Execute `run-opencode-gate.ts` on verified non-`tmpfs` block storage (`/data` dm-crypt `ext4`), publish `knowledge-base/project/s0-opencode-runsc-verification-gate-results.md` with verbatim raw numbers and an explicit `## Verdict: PASS` or `## Verdict: FAIL` (either unblocking S3/S5 on gVisor `--directfs=true` or flipping Stage-1 substrate to Kata `virtio-blk` per CTO R1/R2), and update the `S0-OC` row in `ADR-355`.

## Research Reconciliation — Spec vs. Codebase

| Spec / Issue / Prior-Art Claim | Codebase & Exact-Image Reality (verified 2026-12-27) | Plan Response |
|---|---|---|
| D7-01 (`G1`) observed `/usr/local/bin/opencode` v2.5.1 (Bun v1.4.4) aborting (`rc=134` `SIGABRT`) under single-level `bwrap --tmpfs /proc`, and mandated running `/usr/local/bin/opencode` inside `runsc` as a first-class gate. | Confirmed in `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7` (`sha256:b50a800b3d46258845240abd9cb241f563431f61c97cd0f11934327089779d16`): `/usr/local/bin/opencode` is a 274,344,112-byte Bun v1.4.4 ELF binary (SHA-256 `68a16c6e3c1ee6d1872bfdc8d5f42aeedfed863cfff3fc4a69e895678d9e025b`, linked against glibc 2.41 `libc.so.6`, `libpthread.so.0`, `libdl.so.2`, `libm.so.6`; host glibc 2.44 is backward-compatible). Unlike `bwrap --tmpfs /proc`, `runsc` provides a sandbox-private virtual `proc` mount (`/proc/self/exe`). | Verify real `/usr/local/bin/opencode` v2.5.1 inside `runsc --platform=systrap --directfs=true` across `--version`, `run --help`, `debug paths`, live streaming turn + SQLite `opencode.db`, real `shell` tool call, baked broker plugin load/hooks, memory, and `N=2` concurrency (`OC-1..OC-6`). |
| `apps/web-platform/Dockerfile` & `server/opencode-route-config.ts` pin `OPENCODE_BINARY_SHA256 = 44fb9fb3...`. | Verified in `Dockerfile:154-158`: `44fb9fb3...` is the **tarball** (`opencode-linux-x64.tar.gz`) digest; the extracted ELF `/usr/local/bin/opencode` inside `v0.478.7` has SHA-256 `68a16c6e3c1ee6d1872bfdc8d5f42aeedfed863cfff3fc4a69e895678d9e025b`, and `/usr/local/share/soleur/opencode-broker-plugin.mjs` has SHA-256 `6c8483edf3736596c906ace3abcf881fe944bc2ceb5f3a8056e59d34812c7c9f` (matching `.sha256`). | Pin both the exact image digest and the extracted ELF + broker-plugin SHA-256 digests in quarantined `opencode-runsc-gate.ts` (zero imports from `server/`), verifying every extracted artifact pre-exec (`OC-1`). |
| `server/opencode-model-config.ts` writes `opencode.json` in Soleur's internal `opencode.model-config.v1` schema. | Live read-only probe of `opencode v2.5.1` confirmed OpenCode's native runtime config expects `"$schema": "https://opencode.ai/config.json"` with `"provider": { "<id>": { "npm": "@ai-sdk/openai-compatible", "options": { "baseURL": "http://127.0.0.1:<port>/v1", "apiKey": "..." }, "models": { "<model>": { "name": "..." } } } }`. | Generate native OpenCode v2.5.1 `opencode.json` with decoy key `sk-or-v1-s0-synthetic-decoy-0000000000000000` pointing at local `127.0.0.1:0` synthetic OpenAI-compatible SSE mock (`mock-openai-sse.ts`); note the schema distinction explicitly for downstream `D7-11`. |
| Claude CLI uses tool name `Bash` and Anthropic `/v1/messages` SSE; OpenCode might be assumed similar. | Live probe of `opencode run --standalone --format json` confirmed OpenCode calls `POST /v1/chat/completions` twice per turn (Request 1: title generation with `tools=[]`; Request 2: agent turn with `tools=['edit','glob','grep','question','read','shell','skill','subagent']`), invokes `shell` (`{ "command": "..." }`), and writes SQLite `$XDG_DATA_HOME/opencode/opencode.db`. | Build dedicated `mock-openai-sse.ts` discriminating title vs. agent requests, emitting OpenAI `chat.completion.chunk` SSE deltas and `shell` `tool_calls` -> `role: "tool"` round trips, and bind `XDG_DATA_HOME` to block-backed storage so SQLite exercises real `ext4` `--directfs=true`. |
| Mounting single extracted files onto `/usr/local/bin/opencode` inside `oci-bundle.ts` might seem straightforward. | Host `/usr` is mounted read-only (`rbind,ro`) in `oci-bundle.ts`, and `/usr/local/bin/opencode` does not exist on host `/usr`, so submounting a file onto a missing path under read-only `/usr` fails. However, `/usr/local` DOES exist as a directory on host `/usr`. | Add validated `extraReadOnlyMappedBinds` to `oci-bundle.ts` and mount `<extractDir>/usr-local -> /usr/local` and `<extractDir>/etc-claude-code -> /etc/claude-code` read-only (`rbind,ro,nodev,nosuid`), exposing exact production paths inside `runsc` with zero host mutations and zero 10.8 GB rootfs export. |
| `opencode-broker-plugin.mjs` inside the image could be assumed to be a top-level OpenCode plugin registration. | Verified via live inspection of `/usr/local/share/soleur/opencode-broker-plugin.mjs` (3,997 bytes): it exports `{ createOpencodeBrokerPlugin }` (factory returning `{ name, hooks: { "session.model.request", "session.http.request", "session.retry" } }`). | In `OC-5`, verify `/usr/local/share/soleur/opencode-broker-plugin.sha256` inside `runsc`, dynamically `import("/usr/local/share/soleur/opencode-broker-plugin.mjs")`, instantiate `createOpencodeBrokerPlugin(...)`, and verify all positive and fail-closed hook invariants inside `runsc`. |
| `scripts/lint-integration-env-gates.sh` and `vitest.config.ts` (`16 s` timeout) constrain `.test.ts` files. | Any unwired `process.env.<VAR> === "1"` or `!== "1"` under `apps/web-platform/{test,lib}/` fails CI; live `runsc`/Docker runs exceed 16 s and require host `runsc` + cached image. | Keep all `.test.ts` suites 100% always-on, offline, `< 5 s`, with zero `process.env.<VAR> === "1"` gates; execute live `runsc` verification via standalone `./node_modules/.bin/tsx test/gvisor-canary-spike/run-opencode-gate.ts`. |

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub issues verified live (2026-12-27):**
  - `#9773` (`OPEN`): `feat(agent-sandbox): per-tenant executor topology (subprocess/container boundary) — ADR-075 Option B end-state beyond mount isolation`
  - `#9842` (`OPEN`): `epic: tenant sandboxed executor (gVisor per session, supervisor, portable host contract)`
  - `#9854` (`OPEN`): `adr: tenant sandboxed executor topology (amends ADR-068 section 8 and ADR-075 Option B)`
  - `#14404` (`OPEN`): `feat: OpenRouter onboarding for hosted OpenCode`
  - All four remain `OPEN`; this PR uses `Ref #9773 / Ref #9842 / Ref #9854 / Ref #14404` exclusively (never `Closes`).
- **Collision pre-check (`bash plugins/soleur/scripts/collision-precheck.sh 9773 9842 9854 14404`):** Returned `SOLEUR_COLLISION exit=10 prs=14791 foreign=none`. Verified via `gh pr view 14791` that PR `#14791` (`WIP: feat-one-shot-9773-opencode-runsc-gate`, `headRefName: feat-one-shot-9773-opencode-runsc-gate`, `isDraft: true`, `0` files) is **this branch's own draft PR**. No foreign PR or conflicting run exists.
- **Cached image & host environment verified live (2026-12-27):**
  - Docker image `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7` is present locally (`sha256:b50a800b3d46258845240abd9cb241f563431f61c97cd0f11934327089779d16`, 10.8 GB).
  - Extracted binary digests verified inside `v0.478.7`:
    - `/usr/local/bin/opencode` (`opencode v2.5.1`, Bun v1.4.4, 274,344,112 bytes): `68a16c6e3c1ee6d1872bfdc8d5f42aeedfed863cfff3fc4a69e895678d9e025b`
    - `/usr/local/share/soleur/opencode-broker-plugin.mjs` (3,997 bytes): `6c8483edf3736596c906ace3abcf881fe944bc2ceb5f3a8056e59d34812c7c9f` (passes `sha256sum -c /usr/local/share/soleur/opencode-broker-plugin.sha256`)
  - Host filesystems (`df -T`): `/tmp` is `tmpfs` (rejected fail-closed), `/data` is `ext4` (`/dev/mapper/shared`, 20 GiB free), `/home` is `btrfs` (`/dev/mapper/omarchy_root`, 26 GiB free).
  - Host tools verified: `docker`, `tar`, `zstd`, `curl`, `node` (`v26.15.1`), `git`. `runsc` is not currently cached on disk and will be fetched during `soleur:work` from `RUNSC_PIN` (`release-20261226.0`, archive SHA-256 `951645b124c265c94cd2f4a97b5a9556d6b4701b7b1acab4944f28ca2ac628ab`, binary SHA-256 `06e29aac4d74d9f23d68b3c1c23a760e62b78446908b8d8ef3620130a026eeb4`) into a cleaned temp directory on block-backed storage.
- **Prior Stage-0 S1a & S1b baselines verified in repo:**
  - `knowledge-base/project/s1a-gvisor-canary-spike-results.md`: S1a `runsc --directfs=true` passed 8/10, failed `S1a-2` (`976.2 ms` / `5.34x > 4.0x`) and `S1a-6` (`p50=2.0 ms`, `p95=39.0 ms`, delta `+34.0 ms > 25 ms`); `--directfs=false` failed `S1a-2` (`28.50x`) and `S1a-4` (`16.29x`).
  - `knowledge-base/project/s1b-kata-canary-spike-results.md`: S1b Kata `4.5.0` `virtiofs` failed 3/11 (`S1b-2` `18.64x`, `S1b-4` `10.61x`, `S1b-7` `+369.0 MiB` steady RSS); `virtio-blk` arm passed 3/3 I/O gates (`1.71x`, `1.23x`, `0.76x`).

### Mechanism Minimality Gate (Phase 0.6b)

#### Property List (Observable Outcomes Required by CTO R1–R2, D7-01, & Operator Constraints)

1. **P1 (`ADR-355` CTO R1 amendment & pre-run gate lock):** `ADR-355` (`status: proposed`, zero `adr:` key) records CTO R1's Stage-0 ratio amendment (`S1a-2`: `<= 6.0x` AND `p95 <= 2,000 ms`; `S1a-6`: `p50 <= 5 ms` AND total `p95 <= 50 ms` AND delta `p95 <= 40 ms`; `--directfs=false` permanently ineligible) while preserving the original 2026-12-26 S1a/S1b FAIL rows intact, and locks `OC-1..OC-7` pre-run criteria before live execution.
2. **P2 (Exact-image SHA-256 supply-chain fidelity):** The exact `/usr/local/bin/opencode` v2.5.1 binary and `/usr/local/share/soleur/opencode-broker-plugin.{mjs,sha256}` from locally cached `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7` are extracted without mutating host files, verified pre-exec by SHA-256 alongside `runsc release-20261226.0`, and mounted read-only at their exact production paths inside a device-free OCI bundle over block-backed storage (`statfs` rejecting `tmpfs`/`ramfs`).
3. **P3 (Retire Bun v1.4.4 `/proc/self/exe` & runtime compatibility risk):** Real `/usr/local/bin/opencode` v2.5.1 executes cleanly inside `runsc --platform=systrap --directfs=true` across CLI startup (`--version`, `run --help`, `debug paths`), live OpenAI-compatible SSE streaming + SQLite `opencode.db` on block-backed storage, real `shell` tool-call round trips writing to `/workspace`, and baked `opencode-broker-plugin.mjs` ESM load + hook enforcement, with zero `SIGABRT` and zero unhandled `ENOSYS`.
4. **P4 (Memory density, concurrency isolation, & security posture):** Non-double-counted host RAM (`sum(RssAnon) + deduped(RssFile) + max(RssShmem)`) stays within the `ADR-355` `<= 512 MiB` peak / `<= 256 MiB` incremental peak fleet envelope, `N=2` concurrent OpenCode `runsc` sandboxes run with zero crashes and zero cross-sandbox leaks, and `/dev/cuse` + `mknod` fail closed.
5. **P5 (Quarantine, zero production/legal mutation, & always-on CI coverage):** All spike code lives under `apps/web-platform/test/gvisor-canary-spike/` with zero production file edits, zero frozen legal-file edits, zero `opencode-stage3-wbs-v2.5.md` edits, zero flag flips, zero real credentials, zero unwired `process.env.<VAR> === "1"` gates, always-on offline Vitest suites (`< 5 s`), and Guard 1/2/3 coverage.
6. **P6 (Actionable results note & substrate routing):** `knowledge-base/project/s0-opencode-runsc-verification-gate-results.md` records verbatim raw measurements, explicit `## Verdict: PASS` or `## Verdict: FAIL`, hardware/netns/cgroup caveats, and updates `ADR-355`'s `S0-OC` status row while keeping `ADR-355` `status: proposed` and `#9773`/`#9842`/`#9854`/`#14404` OPEN.

#### Cut List (Removed Before Design)

- **Full `docker export` of 10.8 GB image rootfs** → buys exact Debian filesystem tree → **cut**: slow, disk-heavy (~11 GB on a `/data` volume with 20 GiB free), and unnecessary because `ldd /usr/local/bin/opencode` links only standard glibc (`libc.so.6`, `libpthread.so.0`, `libdl.so.2`, `libm.so.6`, `/lib64/ld-linux-x86-64.so.2`); targeted `docker cp` of the four exact-image artifacts mounted read-only onto `/usr/local` and `/etc/claude-code` buys P2 in `< 1 s` and `< 275 MiB`.
- **Rewriting `evaluateS1aResults` in-place to relax thresholds** → buys R1 threshold evaluation → **cut**: erases historical verification of the 2026-12-26 pre-run S1a FAIL; keeping `evaluateS1aResults` unchanged and adding `evaluateS1aAmendedResults` satisfies P1 honestly.
- **Launching live OpenRouter/Anthropic API calls or `soleur-opencode-broker` production sidecar** → buys live inference → **cut**: violates `$0.00` spend, zero real credentials, and zero production edits; local synthetic `mock-openai-sse.ts` (`127.0.0.1:0`, decoy Bearer key) plus in-sandbox `opencode-broker-plugin.mjs` hook verification covers P3 deterministically at `$0.00`.
- **Adding a new `.github/workflows/` CI file or `describe.skipIf(process.env.X !== "1")` Vitest gate** → buys CI execution of live `runsc` → **cut**: trips `lint-integration-env-gates.sh` and adds workflow maintenance sprawl; standalone `run-opencode-gate.ts` + always-on offline Vitest unit/guard suites satisfy P5 cleanly.

### Institutional Learnings Applied

- **`2026-12-23-opencode-pr-c-rpc-auth-sequence-revokes-and-tmpfs-benchmark-trap.md`:** Never place workspace or SQLite `XDG_DATA_HOME` benchmarks on `/tmp` (`tmpfs` RAM); enforce `assertBlockBackedFilesystem` fail-closed and avoid literal `"/tmp"` strings in TS files (`lint-trap-tempfile-ownership.py`).
- **`2026-12-26` D7-01 (`d7-01-exact-image-probe-report.md`):** Never synthesize expected signatures in the caller; assert real unmodified stdout/stderr from `/usr/local/bin/opencode` and verify positive controls alongside negative controls.
- **`2026-03-20-review-gate-promise-leak-abort-timeout.md`:** All mock server and sandbox timers call `.unref()` and clear in `finally`; `mock-openai-sse.ts` cancels active paced delays on `close()` so shutdown completes in `< 500 ms`.
- **`2026-11-09` (`lint-cve-safe-status.py`):** Never pair an advisory identifier with listed safe-status wording in the same paragraph/window across `knowledge-base/**` (cite release pins and ancestor commit hashes directly, matching `ADR-355`).

### CI & Repository Guard Constraints Discovered

- **`apps/web-platform/test/gvisor-canary-spike/boundary-guard.test.ts` (Guard 1):** Dynamically walks `codeTree(APP_ROOT, "test/gvisor-canary-spike")`. All new `.ts` files may import ONLY `SPIKE_ALLOWED_RUNTIME_PACKAGES` (`node:child_process`, `node:crypto`, `node:fs`, `node:http`, `node:net`, `node:os`, `node:path`, `node:perf_hooks`, `node:url`, `node:zlib`) and sibling modules inside `test/gvisor-canary-spike/` (plus `vitest` in `*.test.ts`). Zero production imports (`server/*`, `lib/*`, `@/*`).
- **`apps/web-platform/test/repo-wide-containment.test.ts`:** Raw-text scan across `test/`. Zero `../../../` hops (depth 2 allows at most 2 `..` hops) and zero repo-root helper tokens (`GIT_ROOT`, `findRepoRoot`, `repoRoot`, `REPO_ROOT`, `repo_root`, `--show-toplevel`) even in comments.
- **`apps/web-platform/test/c4-render-argv-fixture.test.ts`:** Census scans `server/**` and `scripts/**` for `bwrap` spawn sites; this PR edits zero files in `server/**` or `scripts/**`.
- **`apps/web-platform/test/eslint-config.test.ts`:** Zero new ESLint warnings/errors; binding-less `catch { /* reason */ }` everywhere.
- **`scripts/lint-integration-env-gates.sh`:** Zero `process.env.<VAR> === "1"` or `!== "1"` in `apps/web-platform/{test,lib}/**/*.{ts,tsx}`.
- **`scripts/lint-trap-tempfile-ownership.py`:** Zero literal `"/tmp"` strings in TS test files (use `os.tmpdir()` or `path.posix.join("/", "tmp")` for container mount paths).
- **`scripts/check-adr-ordinals.sh`:** `ADR-355` keeps zero `adr:` frontmatter key and `status: proposed`.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform)

*(This PR touches zero App Router routes, zero React components, zero server production modules, and zero legal files; all TypeScript work is quarantined Node.js test/spike code under `apps/web-platform/test/gvisor-canary-spike/`.)*

## Problem Statement

Both Stage-0 runtime canaries S1a (`#9843`, gVisor `runsc` `systrap`) and S1b (`#9863`, Kata `4.5.0` Cloud Hypervisor `virtiofs`) recorded `FAIL` against the initial 2026-12-26 thresholds. Apples-to-apples data decisively favors gVisor `runsc --platform=systrap --directfs=true` over Kata `virtiofs` on cold start (`297.1 ms` vs. `2,456.1 ms`), host RAM (`+31.2 MiB` peak vs. `+369.0 MiB` steady), open/close file I/O (`5.49x` vs. `10.61x`), existing Hetzner Cloud signed AVV, and zero bare-metal IaC drag.

On `2026-12-27`, the CTO agent ruled (Items `R1` and `R2`) to select gVisor `runsc --platform=systrap --directfs=true` on Hetzner Cloud as the sole primary Stage-1 runtime substrate via an explicit Stage-0 threshold amendment in `ADR-355` (`S1a-2` `<= 6.0x` AND `p95 <= 2,000 ms`; `S1a-6` `p50 <= 5 ms` AND total `p95 <= 50 ms` AND delta `p95 <= 40 ms`; `--directfs=false` permanently ineligible), **held behind one mandatory `$0.00` Stage-0 binary gate**: verifying exact-image `/usr/local/bin/opencode` v2.5.1 (Bun v1.4.4) from `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7` inside SHA-256-pinned `runsc release-20261226.0` before investing in S3/S5. D7-01 (`G1`) proved OpenCode v2.5.1 aborts (`rc=134` `SIGABRT`) under single-level `bwrap --tmpfs /proc`; retiring this single existential compatibility risk inside `runsc` at `$0.00` prevents substrate rework across S3 and S5.

## Proposed Solution

Execute in five ordered phases:

1. **Lock CTO R1 Amendment & Pre-Run `OC-1..OC-7` Criteria in `ADR-355`:** Commit the CTO R1 threshold amendment (preserving original 2026-12-26 S1a/S1b FAIL rows verbatim) and pre-run `OC-1..OC-7` pass/fail matrix into `ADR-355` (`status: proposed`) before running live measurements.
2. **Minimal Quarantined Extensions to `oci-bundle.ts` & `workloads.ts`:** Add validated `extraReadOnlyMappedBinds` to `oci-bundle.ts` (enforcing `validateOciConfigNoDevices` + symlink/device-node rejection) and add `evaluateS1aAmendedResults` alongside untouched `evaluateS1aResults` in `workloads.ts`.
3. **Build Synthetic OpenAI-Compatible SSE Mock Server & OpenCode-in-`runsc` Gate Runner:** Create `mock-openai-sse.ts`, `opencode-runsc-gate.ts`, and `run-opencode-gate.ts` under `apps/web-platform/test/gvisor-canary-spike/`.
4. **Add Always-On Offline Unit & Guard Suites:** Create `opencode-runsc-gate.test.ts` (Guard 3) and extend `runsc-pin.test.ts` (Guard 2) and `mock-anthropic-sse.test.ts` (CTO R1 evaluator), all verified by Guard 1 (`boundary-guard.test.ts`).
5. **Run Live `$0.00` Gate, Publish Results, Update `ADR-355`, & Verify All Guards:** Execute `run-opencode-gate.ts` against cached `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7` and SHA-256-pinned `runsc release-20261226.0` on `/data` dm-crypt `ext4`, publish `knowledge-base/project/s0-opencode-runsc-verification-gate-results.md`, update `ADR-355`'s `S0-OC` row (`status: proposed`), and verify every local repo guard.

## Technical Approach

### Architecture

```text
apps/web-platform/test/gvisor-canary-spike/ (quarantined outside PRODUCTION_TREES)
===================================================================================
[1] opencode-runsc-gate.ts (Exact-Image Artifact Extractor, Pin Verifier, & OC-1..OC-7 Evaluator)
    - Pinned image: ghcr.io/jikig-ai/soleur-web-platform:v0.478.7
      * Digest: sha256:b50a800b3d46258845240abd9cb241f563431f61c97cd0f11934327089779d16
      * /usr/local/bin/opencode (v2.5.1, Bun v1.4.4) SHA-256: 68a16c6e3c1ee6d1872bfdc8d5f42aeedfed863cfff3fc4a69e895678d9e025b
      * /usr/local/share/soleur/opencode-broker-plugin.mjs SHA-256: 6c8483edf3736596c906ace3abcf881fe944bc2ceb5f3a8056e59d34812c7c9f
    - Ephemeral `docker create` -> `docker cp` -> `docker rm -f` (always cleaned in finally)
    - Pre-exec SHA-256 verification before mounting read-only into OCI bundle

[2] oci-bundle.ts (Extended with Validated `extraReadOnlyMappedBinds`)
    - Maps <extractDir>/usr-local -> /usr/local (rbind,ro,nodev,nosuid) over existing host /usr/local dir
    - Maps <extractDir>/etc-claude-code -> /etc/claude-code (rbind,ro,nodev,nosuid)
    - Maps <runDir>/xdg-config -> /etc/soleur-opencode-config (rbind,ro,nodev,nosuid)
    - Maps <runDir>/xdg-data -> /var/lib/soleur-opencode-data (rbind,rw,nodev,nosuid on block-backed ext4)
    - Maps <runDir>/workspace -> /workspace (rbind,rw,nodev,nosuid; fail-closed statfs rejects tmpfs/ramfs)
    - Keeps linux.devices=[], empty caps, noNewPrivileges=true, root.readonly=true

[3] mock-openai-sse.ts (Synthetic Local OpenAI-Compatible SSE Mock, 127.0.0.1:0)
    - Allowlisted paths: POST /v1/chat/completions, POST /api/v1/chat/completions (404 otherwise)
    - Auth guard: rejects non-decoy Bearer tokens (403); decoy: sk-or-v1-s0-synthetic-decoy-0000000000000000
    - Body cap: 1 MiB (413); .unref() timers; prompt < 500 ms close()
    - Auto-discriminates OpenCode v2.5.1 title request (tools=[]) vs. agent turn (tools includes `shell`)
    - Modes: `streaming_delta` (paced chat.completion.chunk deltas) & `tool_roundtrip` (`shell` tool_calls -> role:tool)

[4] run-opencode-gate.ts (Standalone tsx Gate Driver, $0.00 spend)
    - Verifies runsc release-20261226.0 SHA-256 pre-exec (runsc-pin.ts)
    - Verifies non-tmpfs block storage (oci-bundle.ts)
    - Runs OC-1..OC-6 in bare baseline vs. runsc --platform=systrap --rootless --ignore-cgroups --directfs=true
    - Emits deterministic JSON report + Markdown scoreboard evaluated by evaluateOpencodeRunscGate()
```

### Pre-Run Numeric Pass/Fail Criteria Locked in `ADR-355` Before Execution (`OC-1..OC-7`)

| Gate ID | Dimension | Locked Pass Threshold (`runsc release-20261226.0 --platform=systrap --directfs=true`) | Fail Trigger / Routing |
|---|---|---|---|
| **OC-1** | Exact-image & `runsc` supply-chain pin integrity | `runsc` binary SHA-256 matches `RUNSC_PIN.binarySha256.x86_64` (`06e29aac...`) and `release-20261226.0` pre-exec; cached `v0.478.7` image digest matches `sha256:b50a800b...`; extracted `/usr/local/bin/opencode` matches `68a16c6e...` and `opencode-broker-plugin.mjs` matches `6c8483ed...` pre-exec; OCI config passes `validateOciConfigNoDevices`; block storage passes `assertBlockBackedFilesystem` (non-`tmpfs`/`ramfs`). | Hard supply-chain / harness FAIL (must fix before claiming gate result) |
| **OC-2** | Bun v1.4.4 `/proc/self/exe` & CLI startup under `runsc` virtual `/proc` (`N >= 5`) | `/usr/local/bin/opencode --version`, `opencode run --help`, and `opencode debug paths` exit `0` across `N >= 5` `runsc --network=none` runs; stdout confirms `opencode v2.5.1` and `--standalone`; `uname -r` confirms `gvisor`; `0` `SIGABRT` / Bun crash banners; `0` unhandled `ENOSYS`; cold-start `p95 <= 1,500 ms` (matching `S1a-1`). | **Existential Bun-in-`runsc` FAIL -> flips primary Stage-1 substrate to Kata `virtio-blk` per CTO R1/R2** |
| **OC-3** | Live OpenAI-compatible SSE streaming turn (`opencode run --standalone --format json`) & SQLite `opencode.db` on block-backed storage (`N >= 3` turns) | `3/3` turns exit `0` against `mock-openai-sse.ts` (`127.0.0.1:0`, decoy Bearer key); NDJSON stdout parses `step_start` + `text` (containing synthetic completion sentinel) + `step_finish`; SQLite `opencode.db` is created cleanly on block-backed `XDG_DATA_HOME/opencode/opencode.db` (`> 0` bytes); `0` SQLite locking/WAL errors or unhandled `ENOSYS`. | **Runtime / SQLite-in-`runsc` FAIL -> flips substrate to Kata `virtio-blk` per CTO R1/R2** |
| **OC-4** | Real `shell` tool-call round-trip inside `runsc` (`N >= 3` turns) | `3/3` turns (`--standalone --auto --format json`, spike-only `--auto`; production `buildOpencodeRunArgs` never emits `--auto`) invoke OpenCode's real `shell` tool, write `OPENCODE_RUNSC_TOOL_OK:<uname -r>` to `/workspace/oc-tool-probe-<n>.txt`, return `role: "tool"` containing `gvisor` to mock server, and exit `0`; `0` subprocess/PTY/signal `ENOSYS`; report bare vs. `runsc` round-trip latency (`p95 <= 2,000 ms` or incremental delta `<= 250 ms`). | **Tool / subprocess-in-`runsc` FAIL -> flips substrate to Kata `virtio-blk` per CTO R1/R2** |
| **OC-5** | Baked `opencode-broker-plugin.mjs` integrity & hook execution inside `runsc` | Inside `runsc --network=none`, `/usr/local/share/soleur/opencode-broker-plugin.mjs` matches `/usr/local/share/soleur/opencode-broker-plugin.sha256` (`6c8483ed...`), dynamically imports cleanly, and passes all 8 `createOpencodeBrokerPlugin` positive/negative hook assertions (`session.model.request` accepts `soleur-openrouter` + `soleur-broker-placeholder-v1` and rejects provider/model/baseUrl/websocket/non-placeholder tampering; `session.http.request` allows `POST /api/v1/chat/completions` and denies GET/query/arbitrary path; `session.retry` returns `{ decision: { retry: false } }`); `0` `ENOSYS`. | **Plugin-in-`runsc` FAIL -> diagnose / flip substrate per CTO R1/R2** |
| **OC-6** | Per-sandbox host RAM, `N = 2` concurrent OpenCode isolation, & device-node rejection | Non-double-counted host RAM (`sum(RssAnon) + deduped(RssFile) + max(RssShmem)`) peak `<= 512 MiB` and incremental peak `<= 256 MiB` (matching `S1a-7` fleet density envelope); `2/2` concurrent OpenCode `runsc` sandboxes with disjoint `/workspace` binds exit `0` with `0` crashes, `0` OOMs, and `0` cross-sandbox sentinel leaks (`ENOENT` on sibling path); inside-sandbox `/dev/cuse` open & `mknod` fail closed (`0` forbidden host devices). | **Memory ceiling or isolation breach -> FAIL** |
| **OC-7** | `ADR-355` CTO R1 Ratio Amendment & historical preservation | `ADR-355` records CTO R1 (`S1a-2` `<= 6.0x` AND `p95 <= 2,000 ms`; `S1a-6` `p50 <= 5 ms` AND total `p95 <= 50 ms` AND delta `p95 <= 40 ms`; `--directfs=false` permanently ineligible) while preserving original 2026-12-26 S1a/S1b FAIL rows verbatim and keeping `status: proposed`; `evaluateS1aAmendedResults` evaluates recorded S1a numbers as `PASS (10/10)` while `evaluateS1aResults` retains `FAIL (8/10)`. | **Governance / amendment integrity FAIL** |

### CTO R1 Amended Thresholds (`evaluateS1aAmendedResults`, Recorded in `ADR-355`)

| Criterion | Original Pre-Run Gate (2026-12-26) | Recorded S1a Value (`runsc --directfs=true`) | CTO R1 Amended Gate (2026-12-27) | Amended Status |
|---|---|---|---|---|
| **S1a-2** (`git clone`, 1,050 files) | Ratio `<= 4.0x` AND `p95 <= 8,000 ms` (FAIL at `5.34x`) | `p95 = 976.2 ms`, ratio `5.34x` | **Ratio `<= 6.0x` AND `p95 <= 2,000 ms`** | **PASS** (11% ratio headroom, 51% abs headroom) |
| **S1a-6** (Streaming delta, 250 samples) | Delta `p95 <= 25 ms`, total `p95 <= 50 ms` (FAIL at `+34.0 ms`) | `p50 = 2.0 ms`, `p95 = 39.0 ms`, delta `+34.0 ms` | **`p50 <= 5 ms` AND total `p95 <= 50 ms` AND delta `p95 <= 40 ms`** | **PASS** (60% p50 headroom, 22% total headroom, 15% delta headroom) |
| **`--directfs=false` (gofer-only)** | Side-by-side comparison (`28.50x` / `16.29x` FAIL) | Ineligible | **Permanently ineligible** | **INELIGIBLE** (`--directfs=true` sole primary; T3/T5 residual retained) |

### Implementation Phases

#### Phase 1: Lock CTO R1 Ratio Amendment & `OC-1..OC-7` Pre-Run Criteria in `ADR-355`

- Edit `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md`:
  - Keep `status: proposed` and zero `adr:` frontmatter key.
  - Insert `#### CTO Ratio Amendment & Stage-0 OpenCode v2.5.1 Exact-Image-in-runsc Gate (Ruled by CTO Agent, 2026-12-27, Items R1–R2)` right after the S1b criteria section, recording the CTO R1 amended thresholds (`S1a-2`, `S1a-6`, `--directfs=false` permanently ineligible) alongside the pre-run `OC-1..OC-7` table and substrate-flip rule.
  - Preserve the existing 2026-12-26 `S1a` FAIL (`8/10`) and `S1b` FAIL (`8/11`) rows in the Stage-0 criteria table verbatim, add a clear parenthetical reference to the 2026-12-27 CTO R1 amendment, and append the `S0-OC` (`OpenCode v2.5.1 in runsc`) row as `Pre-run criteria locked (measurement in progress)`.
  - Ensure zero CVE/safe-status pairings (`lint-cve-safe-status.py`) and run `bash scripts/check-adr-ordinals.sh`.

#### Phase 2: Extend Quarantined `oci-bundle.ts` & `workloads.ts`

- Edit `apps/web-platform/test/gvisor-canary-spike/oci-bundle.ts`:
  - Add `readonly extraReadOnlyMappedBinds?: readonly { readonly source: string; readonly destination: string }[];` to `BuildS1aOciConfigOptions`.
  - Mount each entry with `options: ["rbind", "ro", "nodev", "nosuid"]`, **throwing `DeviceNodeRejectedError` fail-closed** (never silently skipping via `continue`) on any reserved-destination collision (`/`, `/proc`, `/dev`, `/dev/*`, `/sys`, `/tmp`, `/home/sandbox`, `workspaceContainerDir`) or duplicate destination, validating canonical absolute paths via `validateOciConfigNoDevices()`, and verifying symlink/device-node safety in `materializeOciBundle()`.
  - Keep literal `"/tmp"` absent (`path.posix.join("/", "tmp")`).
- Edit `apps/web-platform/test/gvisor-canary-spike/workloads.ts`:
  - Keep `evaluateS1aResults` unchanged.
  - Add `evaluateS1aAmendedResults(m: S1aMeasuredInputs)` applying CTO R1 thresholds (`S1a-2`: `ratio <= 6.0 && p95 <= 2000`, `S1a-6`: `p50 <= 5 && p95 <= 50 && delta <= 40`, `directfsFalseEligible: false`).

#### Phase 3: Synthetic OpenAI-Compatible SSE Mock & Exact-Image OpenCode Gate Harness

- Create `apps/web-platform/test/gvisor-canary-spike/mock-openai-sse.ts`:
  - `127.0.0.1:0` HTTP server, decoy key `SYNTHETIC_OPENROUTER_DECOY_KEY = "sk-or-v1-s0-synthetic-decoy-0000000000000000"`, `MAX_MOCK_OPENAI_BODY_BYTES = 1024 * 1024`.
  - Allowlists `POST /v1/chat/completions` and `POST /api/v1/chat/completions` (`404` otherwise); rejects any non-decoy `Authorization: Bearer ...` token (`403`); rejects oversized payloads (`413`).
  - Handles title-generation requests (`tools.length === 0`) cleanly with a short non-tool `chat.completion.chunk` stop sequence without polluting tool/delta metrics.
  - Supports `streaming_delta` (paced chunks with `[D<i>:<epochMs>]` tokens + usage chunk + `data: [DONE]`) and `tool_roundtrip` (emits `tool_calls` invoking `shell` with `{ command }`, records server-side dispatch & `role: "tool"` receipt timestamps and result snippet, then emits final completion text).
- Create `apps/web-platform/test/gvisor-canary-spike/opencode-runsc-gate.ts`:
  - Exports `OPENCODE_EXACT_IMAGE_PIN` (image ref, digest, `/usr/local/bin/opencode` SHA-256, `opencode-broker-plugin.mjs` SHA-256), `isSafeDockerImageRef`, `extractExactImageOpencodeArtifacts` (ephemeral `docker create` + `docker cp` + `docker rm -f` in `finally` + pre-exec SHA-256 verification), `buildSyntheticOpencodeConfigJson`, `parseOpencodeNdjsonStream`, `buildBrokerPluginInSandboxProbeScript`, and `evaluateOpencodeRunscGate` (`OC-1..OC-7`).
- Create `apps/web-platform/test/gvisor-canary-spike/run-opencode-gate.ts`:
  - Standalone `tsx` CLI executing `OC-1..OC-6` on verified non-`tmpfs` block storage against `runsc release-20261226.0 --platform=systrap --rootless --ignore-cgroups --directfs=true` and bare baseline, reporting JSON + Markdown verdict and cleaning up all ephemeral containers/directories in `finally`.
  - Resolves and bind-mounts the host `node` installation prefix read-only (mirroring `run-canary.ts`'s mise-prefix helper) so `OC-5` (in-sandbox ESM import of `/usr/local/share/soleur/opencode-broker-plugin.mjs`) and `OC-6` (in-sandbox `/dev/cuse` + `mknod` probe) run Node cleanly inside `runsc`.
  - Sets isolated OpenCode env inside `runsc`: `HOME=/home/sandbox`, `XDG_CONFIG_HOME=/etc/soleur-opencode-config` (read-only mapped bind), `XDG_DATA_HOME=/var/lib/soleur-opencode-data` (block-backed read-write bind verified via `assertBlockBackedFilesystem`), `XDG_CACHE_HOME=/home/sandbox/xdg-cache`, `XDG_STATE_HOME=/home/sandbox/xdg-state`, `OPENCODE_DISABLE_MODELS_FETCH=1`, `OPENCODE_DISABLE_AUTOUPDATE=1`.

#### Phase 4: Always-On Offline Unit & Guard Suites

- Create `apps/web-platform/test/gvisor-canary-spike/opencode-runsc-gate.test.ts` (Guard 3 + mock server + NDJSON parser + evaluator tests).
- Extend `apps/web-platform/test/gvisor-canary-spike/runsc-pin.test.ts` (Guard 2 mapped read-only bind tests).
- Extend `apps/web-platform/test/gvisor-canary-spike/mock-anthropic-sse.test.ts` (CTO R1 `evaluateS1aAmendedResults` tests).
- Verify `apps/web-platform/test/gvisor-canary-spike/boundary-guard.test.ts` (Guard 1) passes across all dynamically enumerated spike files.

#### Phase 5: Execute Live `$0.00` Gate, Publish Results, Update `ADR-355`, & Verify All Repo Guards

- Fetch and SHA-256-verify `runsc release-20261226.0` into a scratch dir on `/data`, execute `run-opencode-gate.ts` against cached `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7`, and clean up scratch dirs afterward.
- Write `knowledge-base/project/s0-opencode-runsc-verification-gate-results.md` with verbatim raw numbers, explicit `## Verdict: PASS` or `## Verdict: FAIL`, caveats, and routing.
- Update `ADR-355`'s `S0-OC` status row (keeping `status: proposed` and all issues OPEN).
- Run all repo guards (`check-adr-ordinals.sh`, `lint-integration-env-gates.sh`, `lint-trap-tempfile-ownership.py`, `lint-cve-safe-status.py`, `lint-infra-no-human-steps.py`, `lint-guard-contract.py`, Vitest suites, `typecheck`, `lint`) and confirm `git diff --name-only origin/main` contains zero production or frozen legal files.

## Files to Edit

1. `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (~70 lines added: CTO R1 ratio amendment preserving 2026-12-26 S1a/S1b FAIL rows verbatim, pre-run `OC-1..OC-7` table, and `S0-OC` Stage-0 status row; keeps `status: proposed` and `#9854` OPEN).
2. `apps/web-platform/test/gvisor-canary-spike/oci-bundle.ts` (~25 lines added: optional `extraReadOnlyMappedBinds` validated through `validateOciConfigNoDevices` and `materializeOciBundle`).
3. `apps/web-platform/test/gvisor-canary-spike/workloads.ts` (~85 lines added: `evaluateS1aAmendedResults` implementing CTO R1 while leaving historical `evaluateS1aResults` untouched).
4. `apps/web-platform/test/gvisor-canary-spike/runsc-pin.test.ts` (~40 lines added: Guard 2 tests for `extraReadOnlyMappedBinds` device/symlink/reserved-destination rejection).
5. `apps/web-platform/test/gvisor-canary-spike/mock-anthropic-sse.test.ts` (~60 lines added: unit tests for `evaluateS1aAmendedResults` vs. historical `evaluateS1aResults`).

*(Zero edits to production code under `apps/web-platform/{server,lib,app,components,hooks,scripts,infra}`, zero edits to `.github/workflows/`, zero edits to frozen Stage-3 legal files, and zero edits to `opencode-stage3-wbs-v2.5.md`.)*

## Files to Create

1. `apps/web-platform/test/gvisor-canary-spike/mock-openai-sse.ts` (~280 LOC)
2. `apps/web-platform/test/gvisor-canary-spike/opencode-runsc-gate.ts` (~360 LOC)
3. `apps/web-platform/test/gvisor-canary-spike/run-opencode-gate.ts` (~340 LOC)
4. `apps/web-platform/test/gvisor-canary-spike/opencode-runsc-gate.test.ts` (~260 LOC)
5. `knowledge-base/project/s0-opencode-runsc-verification-gate-results.md` (~160 LOC)

## Open Code-Review Overlap

None. (Queried `gh issue list --label code-review --state open --json number,title,body --limit 200` and matched via standalone `jq` against `ADR-355` and `gvisor-canary-spike`: 0 matches.)

## Architecture Decision (ADR/C4)

### ADR

- **Update `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md`** (`status: proposed`, no `adr:` frontmatter key):
  - Pre-run: add CTO R1 ratio amendment (`S1a-2`, `S1a-6`, `--directfs=false` permanently ineligible) while preserving original 2026-12-26 S1a/S1b FAIL rows verbatim, and lock pre-run `OC-1..OC-7` thresholds.
  - Post-run: update the `S0-OC` Stage-0 status row with measured verdict and link to `s0-opencode-runsc-verification-gate-results.md`; keep `status: proposed` and `#9854`/`#9842`/`#9773`/`#14404` OPEN.

### C4 views

No C4 `.c4` edits in this PR:
- **(a) External human actors:** Unchanged — zero human actors or user-facing surfaces added.
- **(b) External systems / vendors:** Unchanged — `$0.00` local synthetic OpenAI-compatible SSE mock (`127.0.0.1:0`), zero WAN or vendor dependencies.
- **(c) Containers / data stores:** Unchanged — zero live containers, runtime topologies, or persistent stores modified in Stage 0.
- **(d) Actor↔surface access relationships:** Unchanged — `executorSupervisor` and `tenantSandbox` C4 elements stay sequenced with Stage 1 after Stage-0 completes.

## User-Brand Impact

- **Brand-survival threshold:** `none`
- **Target user impact:** Zero direct user-facing, billing, credential, data-residency, or legal-disclosure change in Stage 0 (`$0.00` quarantined verification spike + `status: proposed` ADR amendment only; zero production code edits, zero frozen Stage-3 legal file edits, zero feature-flag flips).
- **Why this protects users downstream:** Retiring the D7-01 Bun v1.4.4 `/proc/self/exe` risk inside `runsc` before S3/S5 prevents shipping a broken OpenCode executor or absorbing multi-week substrate rework, keeping hosted multi-tenant isolation delivery on track without customer exposure.
- **Sensitive-path scope-out:** `threshold: none, reason: All planned edits touch only quarantined apps/web-platform/test/gvisor-canary-spike/ harness/tests and non-public knowledge-base/ engineering/project docs; zero files match the production sensitive-path regex.`

## Observability

```yaml
liveness_signal:
  what: "Machine-readable verdict line (`## Verdict: PASS` or `## Verdict: FAIL`) in `knowledge-base/project/s0-opencode-runsc-verification-gate-results.md` plus `S0-OC` status row in `ADR-355`"
  where: "knowledge-base/project/s0-opencode-runsc-verification-gate-results.md and knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md"
  cadence: "Emitted once per Stage-0 gate execution; offline unit/guard assertions run on every web-platform CI push"
error_reporting:
  channel: "Fail-closed non-zero exit codes from `run-opencode-gate.ts` (JSON `verdict.overallPassed === false`), Vitest guard suites (`boundary-guard.test.ts`, `runsc-pin.test.ts`, `opencode-runsc-gate.test.ts`), and `scripts/check-adr-ordinals.sh`"
  sanitization: "Decoy Bearer key (`sk-or-v1-s0-synthetic-decoy-0000000000000000`) only; mock server rejects any non-decoy Authorization header with HTTP 403 and never logs raw secrets"
failure_modes:
  - "Bun v1.4.4 SIGABRT or unhandled ENOSYS inside runsc -> OC-2/OC-3/OC-4 FAIL -> emits `## Verdict: FAIL` and routes primary Stage-1 substrate flip to Kata `virtio-blk` per CTO R1/R2"
  - "Exact-image or runsc SHA-256 mismatch -> OC-1 pre-exec fail-closed throw (`RunscPinVerificationError` / `OpencodePinVerificationError`) before executing any binary"
  - "Workspace or XDG_DATA_HOME placed on tmpfs/ramfs -> `TmpfsBenchmarkTrapError` fail-closed before running workloads"
  - "Quarantine boundary drift (production import of spike or forbidden server/lib import inside spike) -> Guard 1 `boundary-guard.test.ts` fails CI"
logs:
  format: "Structured JSON summary (`--out-json`) + stderr phase progress tags (`[S0-OC] ...`) from `run-opencode-gate.ts`; zero production runtime logs modified"
  retention: "Ephemeral runner scratch cleaned in `finally`; distilled empirical report committed at `knowledge-base/project/s0-opencode-runsc-verification-gate-results.md`"
discoverability_test:
  command: 'grep -E "^## Verdict: (PASS|FAIL)" knowledge-base/project/s0-opencode-runsc-verification-gate-results.md'
  expected_output: "PASS or FAIL"
```

## Guard Contract

### Guard 1 — Quarantine & Zero-Production-Leakage Boundary Guard (Existing Structural AST Guard Covering All New Spike Files)

**Property.** Zero files across the production codebase (`PRODUCTION_TREES`, `PRODUCTION_FILES`, `proxy.ts`, and non-spike `test/` files) import any file under `apps/web-platform/test/gvisor-canary-spike/`, and zero modules dynamically discovered under `apps/web-platform/test/gvisor-canary-spike/` import any production module (`server/*`, `lib/*`, Supabase, BYOK, `opencode-*` server modules) or non-allowlisted package or evasive loader.

**Assembly.** Structural AST walk in `apps/web-platform/test/gvisor-canary-spike/boundary-guard.test.ts` via `codeTree(APP_ROOT, ...)` + `importClosure` + `moduleEdges` + `globPrefix` + `stripComments` from `apps/web-platform/test/approval/source-scan.ts` across two dynamic chokepoints: (1) all production files (`PRODUCTION_TREES`, `PRODUCTION_FILES`, `proxy.ts`, non-spike `test/`) with anti-vacuity floor `scannedCount >= 50`; and (2) all `.ts` files under `codeTree(APP_ROOT, "test/gvisor-canary-spike")` (automatically including `mock-openai-sse.ts`, `opencode-runsc-gate.ts`, `run-opencode-gate.ts`, and `opencode-runsc-gate.test.ts`) with anti-vacuity floor `checkedCount >= 6` against closed `SPIKE_ALLOWED_RUNTIME_PACKAGES`.

**Threat model.** deliberate evasion — catches relative traversal, unnormalized `@/` aliases, JS string escapes, ancestor `import.meta.glob`, and evasive dynamic loaders (`getBuiltinModule`, `createRequire`, `process.dlopen`, aliased `require`); accepted residual: runtime-constructed `new Function` strings outside static module edges are out of scope for static AST scanning and prevented by code review + zero-production-import quarantine.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Plant `import { OPENCODE_EXACT_IMAGE_PIN } from "../test/gvisor-canary-spike/opencode-runsc-gate"` (or unnormalized `@/` / escaped / `import.meta.glob("../**/*.ts")`) into a production file via `overlay()` | RED |
| 2 | Plant `import { OPENCODE_BINARY_SHA256 } from "@/server/opencode-route-config"` or `import { createServiceClient } from "@/lib/supabase/service"` into `test/gvisor-canary-spike/opencode-runsc-gate.ts` via `overlay()` | RED |
| 3 | Plant `process?.getBuiltinModule?.("node:module")` or `createRequire` into `test/gvisor-canary-spike/mock-openai-sse.ts` via `overlay()` | RED |
| 4 | Pass empty `prodFilesOverride: []` or `spikeFilesOverride: []` to `runS1aBoundaryAudit()` (anti-vacuity floor check) | RED |
| 5 | Non-canonical must-PASS input: add a compliant spike module importing only `node:crypto` and `node:fs` plus a comment-only prod mention via `overlay()` | PASS |

### Guard 2 — `runsc` Pin, Device-Node Rejection, Mapped Read-Only Bind Safety, & Block-Storage Guard

**Property.** No `runsc` binary executes unless its SHA-256 matches `RUNSC_PIN.binarySha256[arch]` pre-exec, no OCI bundle (including `extraReadOnlyMappedBinds`) passes validation if it exposes any host device node (`/dev/cuse`, `/dev/*`, `/`, `devtmpfs`, symlink into `/dev`, missing `nodev`, non-empty `linux.devices`, or `CAP_MKNOD`), and no workspace or SQLite data directory executes on `tmpfs`/`ramfs`.

**Assembly.** Direct execution of `verifyInstalledRunscBinary` (`runsc-pin.ts`), `validateOciConfigNoDevices` + `buildS1aOciConfig` + `materializeOciBundle` + `assertBlockBackedFilesystem` (`oci-bundle.ts`) in `apps/web-platform/test/gvisor-canary-spike/runsc-pin.test.ts`, quantifying over every mount in `config.mounts` (base, `extraReadOnlyBinds`, `extraReadOnlyMappedBinds`, `extraReadWriteBinds`) before `config.json` is written or `runsc` is spawned.

**Threat model.** deliberate evasion — defends against tampered `runsc` binaries, symlink-redirected bind sources targeting `/dev/*`, reserved-destination collisions (`/dev`, `/workspace`, `/`), missing `nodev` options, and RAM-backed `tmpfs` benchmark traps; accepted residual: rootless `--directfs=true` sentry host-FD blast radius is an accepted Stage-0/Stage-1 residual documented in `ADR-355` Threats `T3`/`T5` (CTO R1).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Pass a tampered `fake-runsc` binary whose SHA-256 mismatches `RUNSC_PIN.binarySha256.x86_64` to `verifyInstalledRunscBinary()` and assert it throws without ever executing the binary | RED |
| 2 | Supply `extraReadOnlyMappedBinds: [{ source: "/dev", destination: "/usr/local" }]` or a symlink source resolving to `/dev/null` to `buildS1aOciConfig()` / `materializeOciBundle()` | RED |
| 3 | Supply `extraReadOnlyMappedBinds: [{ source: "/data/ok", destination: "/dev" }]` (reserved destination collision) or `TMPFS_MAGIC` (`0x01021994`) via `statfsTypeReader` | RED |
| 4 | Non-canonical must-PASS input: pass valid `EXT4_SUPER_MAGIC` (`0xef53`), matching SHA-256, and `extraReadOnlyMappedBinds: [{ source: "/data/extract/usr-local", destination: "/usr/local" }]` with `nodev,nosuid,ro` | PASS |

### Guard 3 — Exact-Image OpenCode Pin, Anti-Vacuity Gate Evaluator, & Decoy-Only OpenAI Mock Guard

**Property.** No extracted `/usr/local/bin/opencode` or `opencode-broker-plugin.mjs` artifact is accepted unless its SHA-256 matches `OPENCODE_EXACT_IMAGE_PIN` pre-exec, no unsafe/flag-injected Docker image reference reaches `docker create`, `mock-openai-sse.ts` rejects any non-decoy Bearer token (`403`) and non-allowlisted path (`404`), and `evaluateOpencodeRunscGate` fails closed on any `OC-1..OC-6` failure, zero sample count, non-`gvisor` kernel string, `ENOSYS` error, missing `opencode.db`, plugin hook failure, or cross-sandbox leak.

**Assembly.** Direct execution of `isSafeDockerImageRef`, `verifyExtractedOpencodeArtifacts`, `buildSyntheticOpencodeConfigJson`, `parseOpencodeNdjsonStream`, and `evaluateOpencodeRunscGate` in `apps/web-platform/test/gvisor-canary-spike/opencode-runsc-gate.ts` plus live loopback HTTP assertions against `startMockOpenAiSseServer` (`mock-openai-sse.ts`), verified in `apps/web-platform/test/gvisor-canary-spike/opencode-runsc-gate.test.ts`.

**Threat model.** accidental drift and deliberate evasion — prevents silent substitution of an unpinned OpenCode binary, command-flag injection via `--image -v`, accidental leakage of real OpenRouter/Anthropic API keys into synthetic mocks, or vacuous green gate verdicts when probes fail to execute inside `gvisor`; accepted residual: local 16-vCPU host contention and `--network=host`/`--ignore-cgroups` scope remain unmeasured until S2/S5 (explicitly disclosed in `ADR-355` and the results doc per CTO R1).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Flip one byte in a synthetic extracted `opencode` binary or `opencode-broker-plugin.mjs` passed to `verifyExtractedOpencodeArtifacts()`, or pass `--image "--privileged"` / `"../evil"` to `isSafeDockerImageRef()` | RED |
| 2 | Send a real-shaped non-decoy `Authorization: Bearer sk-or-v1-live-secret` header (expect `403`), non-allowlisted path `GET /v1/models` (expect `404`), or `> 1 MiB` payload (expect `413`) to `mock-openai-sse.ts` | RED |
| 3 | Feed `evaluateOpencodeRunscGate()` a passing payload mutated with (a) `oc2.isGvisorKernel = false`, (b) `oc3.sqliteDbCreated = false`, (c) `oc4.unhandledEnosysCount = 1`, (d) `oc5.pluginHooksPassed = false`, or (e) `oc6.crossSandboxLeaks = 1` — each must flip `overallPassed = false` and set `flipToKataVirtioBlk = true` on `OC-2..OC-5` | RED |
| 4 | Non-canonical must-PASS input: pass exact matching SHA-256 digests, decoy Bearer key on `POST /api/v1/chat/completions`, `tools=[]` title request followed by `shell` tool round-trip, and a complete `OC-1..OC-6` passing measurement payload | PASS |

## Scope Check

### Ask Mapping

| # | User / CTO ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Select gVisor runsc systrap --directfs=true on Hetzner Cloud as the sole primary Stage-1 runtime substrate for Epic #9842 / #9773 / ADR-355 with explicit Stage-0 threshold amendment (S1a-2 ratio <= 6.0x AND p95 <= 2,000 ms; S1a-6 p50 <= 5 ms AND total local p95 <= 50 ms AND delta p95 <= 40 ms; --directfs=false permanently ineligible; ADR-355 remains status: proposed)" `[CTO R1]` | Phase 1 (`ADR-355`), Phase 2 (`workloads.ts` `evaluateS1aAmendedResults`), Phase 4 (`mock-anthropic-sse.test.ts`) | mapped |
| 2 | "held behind one mandatory $0.00 Stage-0 binary gate verifying exact-image /usr/local/bin/opencode v2.5.1 (Bun v1.4.4) inside SHA-256-pinned runsc release-20261226.0" `[CTO R1 & R2]` | Phase 2 (`oci-bundle.ts`), Phase 3 (`mock-openai-sse.ts`, `opencode-runsc-gate.ts`, `run-opencode-gate.ts`), Phase 4 (`opencode-runsc-gate.test.ts`), Phase 5 (live run + `s0-opencode-runsc-verification-gate-results.md`) | mapped |
| 3 | "failure of OpenCode in runsc or S2/S3/S5 flips to Kata virtio-blk" `[CTO R1]` | Phase 1 (`ADR-355` routing rule), Phase 3 (`evaluateOpencodeRunscGate` `flipToKataVirtioBlk`), Phase 5 (results verdict & routing) | mapped |
| 4 | "$0.00 live cash spend; zero production code edits (quarantined test/gvisor-canary-spike/ + docs/ADR-355/KB only); zero edits to frozen Stage-3 legal files ... or opencode-stage3-wbs-v2.5.md; zero flag flips; use Ref #9773 / Ref #9842 / Ref #9854 / Ref #14404 only; keep ADR-355 status: proposed" `[Operator constraints]` | All phases + Guard 1 + Phase 5 diff verification | mapped |

### Plan-Item Provenance

| Plan item | Ask cited (verbatim quote) | Verdict |
|---|---|---|
| `ADR-355-tenant-sandboxed-executor-topology.md` (edit) | Ask 1 ("explicit Stage-0 threshold amendment ... ADR-355 remains status: proposed") & Ask 3 ("flips to Kata virtio-blk") | asked |
| `oci-bundle.ts` & `runsc-pin.test.ts` (edit) | Ask 2 ("exact-image /usr/local/bin/opencode v2.5.1 ... inside SHA-256-pinned runsc release-20261226.0") | asked |
| `workloads.ts` & `mock-anthropic-sse.test.ts` (edit) | Ask 1 ("S1a-2 ratio <= 6.0x AND p95 <= 2,000 ms; S1a-6 p50 <= 5 ms AND total local p95 <= 50 ms AND delta p95 <= 40 ms; --directfs=false permanently ineligible") | asked |
| `mock-openai-sse.ts`, `opencode-runsc-gate.ts`, `run-opencode-gate.ts`, `opencode-runsc-gate.test.ts` (create) | Ask 2 ("mandatory $0.00 Stage-0 binary gate verifying exact-image /usr/local/bin/opencode v2.5.1 (Bun v1.4.4) inside SHA-256-pinned runsc release-20261226.0") | asked |
| `knowledge-base/project/s0-opencode-runsc-verification-gate-results.md` (create) | Ask 2 & Ask 4 ("quarantined test/gvisor-canary-spike/ + docs/ADR-355/KB only") | asked |

### Split Assessment

- Subsystems touched: 2 — `knowledge-base`, `apps/web-platform` (quarantined `test/gvisor-canary-spike/` subtree only)
- Planned files: 10 (5 targeted edits, 5 new quarantined spike/KB files) | Estimated changed lines: ~1,680 (all quarantined test/spike + docs; 0 production lines modified)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — CTO R2 explicitly mandates executing the `$0.00` OpenCode v2.5.1 exact-image-in-`runsc` verification spike plus `ADR-355` CTO ratio amendment together in one atomic PR before S3/S5; zero production files are touched.

## Acceptance Criteria

### Functional Requirements

- [ ] **AC-1 (`ADR-355` CTO R1 amendment & pre-run `OC-1..OC-7` lock):** `ADR-355-tenant-sandboxed-executor-topology.md` records CTO R1's Stage-0 ratio amendment (`S1a-2` `<= 6.0x` AND `p95 <= 2,000 ms`; `S1a-6` `p50 <= 5 ms` AND total `p95 <= 50 ms` AND delta `p95 <= 40 ms`; `--directfs=false` permanently ineligible) while preserving original 2026-12-26 S1a/S1b FAIL rows verbatim, locks pre-run `OC-1..OC-7` criteria before measurement, keeps `status: proposed` (zero `adr:` key), and keeps `#9773`/`#9842`/`#9854`/`#14404` OPEN (`Ref` only).
- [ ] **AC-2 (Exact-image & `runsc` pre-exec SHA-256 verification — `OC-1`):** `opencode-runsc-gate.ts` extracts `/usr/local/bin/opencode` (`68a16c6e...`), `/usr/local/share/soleur/opencode-broker-plugin.mjs` (`6c8483ed...`), `.sha256`, and `/etc/claude-code/managed-settings.json` from cached `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7` (`sha256:b50a800b...`), verifies all SHA-256 digests pre-exec alongside `runsc release-20261226.0`, mounts them read-only via `extraReadOnlyMappedBinds`, enforces `assertBlockBackedFilesystem` (non-`tmpfs`/`ramfs`), and cleans up ephemeral Docker containers and scratch dirs in `finally`.
- [ ] **AC-3 (OpenCode v2.5.1 Bun `/proc/self/exe`, streaming + SQLite, real `shell` tool, & broker plugin inside `runsc` — `OC-2..OC-5`):** `run-opencode-gate.ts` executes real `/usr/local/bin/opencode` v2.5.1 inside `runsc --platform=systrap --rootless --ignore-cgroups --directfs=true` across CLI startup (`N >= 5`), OpenAI-compatible SSE streaming + block-backed SQLite `opencode.db` (`N >= 3`), real `shell` tool-call round trips writing `gvisor` to `/workspace` (`N >= 3`), and baked `opencode-broker-plugin.mjs` SHA-256 + 8 hook assertions, recording bare vs. `runsc` metrics honestly.
- [ ] **AC-4 (Memory, `N=2` concurrent isolation, & device-node rejection — `OC-6`):** `run-opencode-gate.ts` measures non-double-counted host RAM (`RssAnon + deduped RssFile + max RssShmem`) against `<= 512 MiB` peak / `<= 256 MiB` incremental peak, verifies `N=2` concurrent OpenCode `runsc` sandboxes complete with `0` crashes and `0` cross-sandbox sentinel leaks, and verifies `/dev/cuse` open & `mknod` fail closed inside `runsc`.
- [ ] **AC-5 (Results publication & `ADR-355` status update — `OC-7`):** `knowledge-base/project/s0-opencode-runsc-verification-gate-results.md` publishes verbatim raw measurements, explicit `## Verdict: PASS` or `## Verdict: FAIL`, hardware/netns/cgroup caveats, and S3/S5 vs. Kata `virtio-blk` routing; `ADR-355` updates its `S0-OC` row while staying `status: proposed`.

### Non-Functional Requirements

- [ ] **NFR-1 (Strict quarantine & frozen-file protection):** `git diff --name-only origin/main` contains ONLY files under `apps/web-platform/test/gvisor-canary-spike/` and `knowledge-base/` (zero production files, zero frozen Stage-3 legal files, zero `opencode-stage3-wbs-v2.5.md`, zero `.github/workflows/`).
- [ ] **NFR-2 (Always-on fast offline unit & guard suites):** All `.test.ts` suites under `apps/web-platform/test/gvisor-canary-spike/` run unconditionally offline in `< 5 s` with zero Docker/`runsc`/network dependency, passing Guard 1 (5 mutation rows), Guard 2 (4 mutation rows), and Guard 3 (4 mutation rows).
- [ ] **NFR-3 (Repo guard cleanliness):** Zero unwired `process.env.<VAR> === "1"` gates, zero literal `"/tmp"` strings in TS files, zero app-containment escapes, zero ESLint findings, zero CVE/safe-status pairings, and zero human-infra prose violations.

### Quality Gates

- [ ] `bash scripts/check-adr-ordinals.sh` exits 0.
- [ ] `bash scripts/lint-integration-env-gates.sh` exits 0.
- [ ] `python3 scripts/lint-trap-tempfile-ownership.py --check-highwater` exits 0.
- [ ] `python3 scripts/lint-cve-safe-status.py` exits 0.
- [ ] `python3 scripts/lint-infra-no-human-steps.py --changed` exits 0.
- [ ] `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-27-chore-opencode-v251-runsc-verification-gate-plan.md` exits 0.
- [ ] `cd apps/web-platform && ./node_modules/.bin/vitest run test/gvisor-canary-spike/ test/repo-wide-containment.test.ts test/eslint-config.test.ts test/c4-render-argv-fixture.test.ts` passes 100%.
- [ ] `cd apps/web-platform && npm run typecheck && npm run lint` exits 0.

## Domain Review

**Domains relevant:** Engineering (CTO — pre-ruled Items R1 & R2, 2026-12-27), Legal (CLO — verified zero frozen Stage-3 legal files touched; `--directfs=true` technical residual remains in non-public `ADR-355` `status: proposed` only, with `ADR-311` Decision 6 / `#9853` CLO sign-off gated to Stage-1 rollout), Operations (COO — `$0.00` local execution, zero host mutations), Product (CPO — Product/UX Gate tier: **NONE**, mechanical UI-surface override checked: zero files match `ui-surface-terms.md`).

## Test Scenarios

### Offline Unit & Guard Suites (`unit`, Always-On in CI, `< 5 s`)

- **T-U1 (Guard 1 — `boundary-guard.test.ts`):** Dynamic AST quarantine scan over all `apps/web-platform/test/gvisor-canary-spike/*.ts` files (including the 4 new files) + all 5 Guard 1 mutation rows.
- **T-U2 (Guard 2 — `runsc-pin.test.ts`):** `runsc` pre-exec SHA-256 pin verification, `extraReadOnlyMappedBinds` validation (accepts `/usr/local`, rejects `/dev` source, symlink into `/dev`, and reserved destination collisions), and `assertBlockBackedFilesystem` non-`tmpfs` enforcement.
- **T-U3 (CTO R1 Evaluator — `mock-anthropic-sse.test.ts`):** Verify `evaluateS1aAmendedResults` marks recorded S1a numbers `PASS (10/10)` while historical `evaluateS1aResults` still marks them `FAIL (8/10)`, rejects `S1a-2 > 6.0x` or `> 2,000 ms`, rejects `S1a-6 p50 > 5 ms` or `p95 > 50 ms` or `delta > 40 ms`, and keeps `directfsFalseEligible: false`.
- **T-U4 (Guard 3 & OpenAI SSE Mock — `opencode-runsc-gate.test.ts`):** Verify `mock-openai-sse.ts` (`POST /v1/chat/completions` & `/api/v1/chat/completions`, `404` other paths, `403` non-decoy Bearer key, `413` `> 1 MiB`, title vs. agent discrimination, paced streaming chunks, `shell` `tool_calls` -> `role: "tool"` round-trip timing, `< 500 ms` mid-stream `close()`), `isSafeDockerImageRef`, `verifyExtractedOpencodeArtifacts`, `buildSyntheticOpencodeConfigJson`, `parseOpencodeNdjsonStream`, and all `evaluateOpencodeRunscGate` PASS/FAIL + substrate-flip mutation cases.

### Live `$0.00` Exact-Image Gate (`run-opencode-gate.ts`, Real `runsc release-20261226.0` + Cached `v0.478.7`)

- **T-L1 (`OC-1` Extraction & Pin):** Extract artifacts from `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7`, verify SHA-256 digests pre-exec alongside `runsc release-20261226.0`, verify `/data` dm-crypt `ext4` block storage.
- **T-L2 (`OC-2` CLI Startup & `/proc/self/exe`):** `N = 5` bare vs. `runsc --network=none` runs of `/usr/local/bin/opencode --version`, `run --help`, and `debug paths`.
- **T-L3 (`OC-3` Streaming & Block-Backed SQLite):** `N = 3` bare vs. `runsc --network=host` turns of `opencode run --standalone --format json` against `mock-openai-sse.ts`, asserting NDJSON `step_start`/`text`/`step_finish` and non-empty `opencode.db` on block-backed `XDG_DATA_HOME`.
- **T-L4 (`OC-4` Real `shell` Tool Round-Trip):** `N = 3` bare vs. `runsc --network=host` turns invoking `shell` to write `OPENCODE_RUNSC_TOOL_OK:$(uname -r)` to `/workspace`, asserting `gvisor` in both `/workspace` file and server-received `role: "tool"` payload.
- **T-L5 (`OC-5` Broker Plugin Load & Hooks):** Inside `runsc --network=none`, verify `.sha256`, dynamically import `/usr/local/share/soleur/opencode-broker-plugin.mjs`, and pass all 8 hook assertions.
- **T-L6 (`OC-6` Memory, `N=2` Concurrency, & Device Probe):** Sample non-double-counted host RAM during active OpenCode turns, run `N = 2` concurrent OpenCode `runsc` sandboxes with disjoint workspaces/sentinels, and confirm `/dev/cuse` + `mknod` fail closed.

## Implementation Tasks

Full checklist tracked in `knowledge-base/project/specs/feat-one-shot-9773-opencode-runsc-gate/tasks.md`:

1. **Phase 1:** Record CTO R1 ratio amendment (preserving 2026-12-26 S1a/S1b FAIL rows verbatim) and pre-run `OC-1..OC-7` gate criteria in `ADR-355` (`status: proposed`); run `check-adr-ordinals.sh` and `lint-cve-safe-status.py`.
2. **Phase 2:** Add validated `extraReadOnlyMappedBinds` to `oci-bundle.ts` and `evaluateS1aAmendedResults` to `workloads.ts` (keeping `evaluateS1aResults` intact).
3. **Phase 3:** Implement `mock-openai-sse.ts`, `opencode-runsc-gate.ts`, and `run-opencode-gate.ts` under `apps/web-platform/test/gvisor-canary-spike/`.
4. **Phase 4:** Implement `opencode-runsc-gate.test.ts` (Guard 3) and extend `runsc-pin.test.ts` (Guard 2) and `mock-anthropic-sse.test.ts` (CTO R1 evaluator); confirm Guard 1 (`boundary-guard.test.ts`) passes dynamically.
5. **Phase 5:** Run `run-opencode-gate.ts` live at `$0.00` against cached `v0.478.7` and SHA-256-pinned `runsc release-20261226.0`, write `knowledge-base/project/s0-opencode-runsc-verification-gate-results.md`, update `ADR-355`'s `S0-OC` row (`status: proposed`), and verify all local repo guards.

## Risks & Mitigations

| Risk | Severity | Mitigation |
|---|---|---|
| **Bun v1.4.4 `/proc/self/exe` or SQLite WAL syscall incompatibility inside `runsc`** | High | This is the exact existential risk the gate exists to test (`OC-2`, `OC-3`, `OC-4`). On any unhandled `ENOSYS` or `SIGABRT`, record `## Verdict: FAIL` honestly with zero workarounds and trigger the CTO R1/R2 substrate flip to Kata `virtio-blk`. |
| **OCI submount failure when mounting extracted files under read-only `/usr`** | Medium | Mount the extracted `<extractDir>/usr-local` directory over existing host `/usr/local` (and `<extractDir>/etc-claude-code` over `/etc/claude-code`) via validated `extraReadOnlyMappedBinds`, avoiding single-file submounts onto non-existent host paths. |
| **Host vs. image glibc mismatch when running extracted Debian 13 `/usr/local/bin/opencode` with host `/lib`** | Low | Verified empirically: image `opencode` links against glibc 2.41 (`libc.so.6`, `libpthread.so.0`, `libdl.so.2`, `libm.so.6`) and host runs glibc 2.44 (backward-compatible). If a symbol mismatch ever occurs on another host, `OC-1`/`OC-2` fails loudly rather than silently passing. |
| **SQLite `opencode.db` `tmpfs` benchmark trap** | Medium | Bind `XDG_DATA_HOME` to a per-run directory on verified block-backed storage (`assertBlockBackedFilesystem`), ensuring SQLite exercises real `ext4` `--directfs=true` locking/fsync semantics. |
| **Stray ephemeral Docker containers or extracted 274 MiB binaries left on disk after interrupt** | Medium | Register `SIGINT`/`SIGTERM` handlers and wrap `docker create`/`docker cp`/`docker rm -f` and `fs.rmSync(runRoot)` in `try/finally`, cleaning up unconditionally before exit. |
| **Hardware-parity & netns/cgroup scope caveats (local 16-vCPU host vs. Hetzner `cpx32` 4-vCPU)** | Medium | Disclose local hardware specs, `--network=host` loopback SSE mock, and `--ignore-cgroups` explicitly in `s0-opencode-runsc-verification-gate-results.md` and `ADR-355`; S2 (`#9844`) and S5 (`#9847`) remain mandatory pre-Stage-1 gates per CTO R1. |
