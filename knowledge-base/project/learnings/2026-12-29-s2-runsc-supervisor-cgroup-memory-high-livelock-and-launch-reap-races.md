---
title: "S2 runsc Supervisor: cgroup v2 MemoryHigh Livelock, Fail-Closed Reap/Shutdown Invariants, and Host-Contention Discipline"
date: 2026-12-29
category: architecture
tags: [epic-9842, s2, adr-355, runsc, gvisor, cgroup-v2, memory-high, systemd-scope, supervisor, workspace-bind]
issue: 9844
pr: 14923
---

# Learning: S2 runsc Supervisor — cgroup v2 MemoryHigh Livelock and Launch/Reap Concurrency Invariants

## Problem

Stage-0 Spike S2 (`#9844`, Epic `#9842`, `ADR-355`) needed a quarantined host-level `runsc` (`release-20261226.0`) supervisor harness behind `ADR-161` transient `systemd` scopes, an `ext4` workspace bind-mount benchmark, and a `cpx32` streaming-tail probe (`S2-1`–`S2-8`). During live kernel verification and multi-round code review, three deep technical classes surfaced:

1. **Linux cgroup v2 `MemoryHigh < MemoryMax` + `MemorySwapMax=0` gVisor livelock:** Under `MemoryHigh=192M` / `MemoryMax=256M` (and even `MemoryHigh=248M` / `MemoryMax=256M`) with `MemorySwapMax=0`, an aggressive allocating workload inside `runsc` hit continuous kernel reclaim throttling instead of deterministic OOM kill — stalling `30 s` / `12 s` with `memory.events` `oom_kill=0` until timeout.
2. **Supervisor launch/reap/shutdown concurrency & accounting races:** Mid-launch caller disconnects could race past `handleLaunchRequest` into `backend.launch()` after disconnect, leaking orphan sandboxes; concurrent launches could bypass `maxActiveSessions` if slot reservation waited until after async `backend.launch()`; a throwing `backend.reap()` could drop the session from `sessions` and free its admission slot while the OS scope/sandbox stayed alive; and a single-pass `shutdown()` could miss launches that entered `inFlightLaunchPromises` while earlier promises were draining.
3. **Quarantined harness guard & fixture hygiene:** Bare `git init` without a scrubbed `gitFixtureEnv` failed `fixture-env-adoption.test.sh`; a regex control-char class tripped ESLint's ratcheted `no-control-regex` rule (`BASELINE_BY_RULE = 19`); and host load contention (`27–49`) caused local full-app `tsc` OOM and in-runner Vitest latency inflation (`20.3 s` vs. standalone `4.17 s` / `8.85 s`).

## Solution

1. **Omit `MemoryHigh` (`null` / `infinity` / `memory.high=max`) on per-sandbox scopes and `soleur-sandboxes.slice` (CTO Ruling `T5` / Fork A Option A1):**
   - Per-sandbox transient scopes enforce `MemoryMax=1024M`, `MemorySwapMax=0`, `TasksMax=256`, `OOMPolicy=stop` (plus OCI `RLIMIT_NPROC=256`) with `MemoryHigh` omitted so the cgroup v2 OOM killer fires deterministically (`oom_kill >= 1`, `<= 1.4 s` observed on live `S2-3` `256M` probe) instead of livelocking in zero-swap reclaim.
   - Fleet-level memory protection is enforced by `soleur-sandboxes.slice` (`MemoryMax=5120M`, `MemorySwapMax=0`, `TasksMax=1024`, `MemoryHigh` omitted) paired with `S2SupervisorDaemon`'s fail-closed `maxActiveSessions=4` synchronous admission cap (`admission_cap_reached`).
2. **Fail-closed supervisor state machine & admission invariants (`supervisor-daemon.ts`):**
   - Reserve the admission slot synchronously via `inFlightLaunches` before any `await`, serialize mid-launch disconnects through `inFlightLaunchConns` + `isCallerAlive` + `onDisconnectObserved`, and wrap `handleLaunchRequestInternal` so `launchReachedBackend` is hoisted into the outer function scope and always reaps on post-launch failure/disconnect.
   - Keep `reapSession()` fail-closed on `backend.reap()` throw: preserve the `phase: "reaping"` tombstone in `sessions` (holding the admission slot) until a retry succeeds so no leaked sandbox is silently forgotten.
   - Drain `shutdown()` in a `while` loop until both `inFlightLaunchPromises` and `sessions` quiesce, clearing watcher timers before `server.close()`.
   - Require signed `claim.command` (`claim_missing_command`), verify safe ancestor directories (`assertSafeAncestorDirs`), confine startup reconciler sweeps to `scopeUnitPrefix`, reject broad-root extra RO binds (`collectNodeExtraRoBinds`), and fail closed on missing/dangling OCI bundle sources (`materializeS2OciBundle`).
3. **Two-PR spend split (`T4`) and CI-gate discipline:**
   - PR 1 (`#14923`, `$0.00` spend, `Ref #9844`, `ADR-355` kept `status: proposed`) ships the quarantined spike harness, Phase-A live results, and Phase-B `uds-native` + `CUT_SHORT` TCP `RST` bridge probe (`S2_BRIDGE_PROBE_REPORT_SCHEMA` with `.superRefine()` anti-vacuity/latency bounds). Live `cpx32` provisioning (`S2-7`/`S2-8`) is deferred to PR 2 behind Operator Hold `O1` (`operator (money)`).
   - Replaced control-char regexes with `hasControlOrLineSep()` char-code checks, adopted a self-contained `gitFixtureEnv(fixtureDir)` in `workspace-bind-bench.ts`, and recorded the operator's CI reliance (`- ci-is-the-gate:`) in `session-state.md` rather than fighting host contention with repeated local full-app `tsc` runs.

## Key Insight

- **On swap-disabled (`MemorySwapMax=0`) Linux cgroup v2 hosts running gVisor (`runsc`), setting `MemoryHigh < MemoryMax` creates a reclaim livelock rather than a soft memory ceiling.** Without swap, anonymous allocations cannot be paged out; kernel throttling loops indefinitely below `MemoryMax` while `oom_kill` stays `0`. Deterministic isolation requires hard `MemoryMax` + `OOMPolicy=stop` + explicit supervisor admission caps, never a `MemoryHigh` throttle band.
- **Admission-controlled supervisors must treat failed reaps as occupied tombstones, not freed slots.** Deleting a session map entry in a `finally` block when `backend.reap()` throws turns a single teardown error into silent capacity leakage and double-booking.

## Session Errors

1. **`prepush-secret-scan.sh` wrong path (`${CLAUDE_PLUGIN_ROOT}/scripts/` vs. `${CLAUDE_PLUGIN_ROOT}/skills/ship/scripts/prepush-secret-scan.sh`)** — Recovery: resolved actual path under `skills/ship/scripts/` immediately. **Prevention:** Verify plugin helper paths under `skills/<skill>/scripts/` instead of assuming top-level `scripts/`.
2. **`technical-ruling-gate.sh` wrong path (`${CLAUDE_PLUGIN_ROOT}/scripts/` and `skills/brainstorm-techniques/scripts/` vs. `${CLAUDE_PLUGIN_ROOT}/skills/ship/scripts/technical-ruling-gate.sh`)** — Recovery: resolved actual path under `skills/ship/scripts/`. **Prevention:** Read the canonical invocation path directly from `ship/SKILL.md` or `decision-challenges-render.md` before invoking.
3. **`fixture-env-adoption.test.sh` failed on `workspace-bind-bench.ts` (`execFileAsync("git", ["init", ...])` without `gitFixtureEnv`)** — Recovery: added self-contained `gitFixtureEnv(fixtureDir)` clearing `GIT_*` and `SSH_ASKPASS` and pinning `GIT_CEILING_DIRECTORIES` and `GIT_CONFIG_GLOBAL=/dev/null` (`26/26 PASS`). **Prevention:** Whenever a test or benchmark spawns `git`, wrap its `env` with a `GIT_*`-scrubbed fixture helper and run `fixture-env-adoption.test.sh` locally before review.
4. **`lint-infra-no-human-steps.py` failed on `ADR-355` (`operator (money)` co-occurring with `ci-deploy.sh`/`cloud-init.yml` on the same table row)** — Recovery: separated infrastructure script references from the `operator (money)` row wording (`OK`). **Prevention:** Run `python3 scripts/lint-infra-no-human-steps.py` immediately after editing any ADR that mentions `operator` gates alongside infra script names.
5. **`markdownlint-cli2` `MD032` blank line before list in `s2-runsc-supervisor-spike-results.md`** — Recovery: inserted blank line before bullet list (`0 issues`). **Prevention:** Run `markdownlint-cli2` on every newly authored or edited `knowledge-base/` markdown file before committing.
6. **Contended host load (`27–49`) inflated in-runner `S2-6` Vitest duration (`20.3 s > 10 s`) during `run-s2-live.ts` and OOM-killed local `tsc --noEmit --incremental false`** — Recovery: reported the `20.3 s` capture honestly alongside standalone `4.17 s` (`24/24`) and `8.85 s` (`26/26`) runs, cancelled local full-app `tsc`, and recorded `- ci-is-the-gate:` in `session-state.md` after operator confirmation. **Prevention:** Check host load before starting heavy local full-app `tsc` or benchmark captures; on contended hosts, keep local runs scoped to affected tests and rely on CI for full-repo typecheck/battery once the operator authorizes `ci-is-the-gate`.
7. **Stray untracked file `24` left in worktree root from an earlier shell redirect** — Recovery: inspected and removed (`rm -f 24`). **Prevention:** Always check `git status --porcelain` before commits and avoid shell snippets with bare numeric redirections.
8. **Synthetic `makePassingFakeApp` fixture in `s2-evaluator-and-audit.test.ts` used `cat <<'EOF'` instead of `install -m 0644 ...` expected by `web1-posture-audit.ts`** — Recovery: updated fixture to `install -m 0644` (`9/9 PASS`). **Prevention:** Mirror the exact shell idiom asserted by the posture regex when authoring synthetic positive-control fixtures.
9. **ESLint `no-control-regex` warning in `s2-evaluator.ts` (`[\u0000-\u001f...]`) against ratcheted `BASELINE_BY_RULE["no-control-regex"] = 19`** — Recovery: replaced regex with `hasControlOrLineSep()` char-code loop (`0` errors, `0` warnings). **Prevention:** Check ASCII/Unicode control characters with `charCodeAt()` loops rather than control-character regex literals, and run `eslint --no-inline-config --max-warnings=0` on touched TS files.
10. **Block-scoped `let launchReachedBackend = false;` declared inside `try` but referenced in `finally` in `supervisor-daemon.ts`** — Recovery: hoisted declaration next to `let launchPromoted = false;` in commit `a1cec4621a` (`0` ESLint errors/warnings, `26/26 PASS`). **Prevention:** Run `eslint --no-inline-config --max-warnings=0` on every modified file before committing review fixes, even on small targeted edits.
11. **`seat-liveness.sh` invoked with non-existent subcommand `mark-ok`** — Recovery: noted harmless sweep warning and verified actual script subcommands. **Prevention:** Check `--help` or the script header before calling helper scripts with subcommands from memory.
12. **Linux cgroup v2 `MemoryHigh < MemoryMax` + `MemorySwapMax=0` livelock under `runsc` (`192M/256M` and `248M/256M` stalled 30 s / 12 s at `oom_kill=0`)** — Recovery: obtained binding CTO Ruling `T5` (Fork A Option A1) omitting `MemoryHigh` on per-sandbox scopes and `soleur-sandboxes.slice` with fail-closed `maxActiveSessions=4`, verified live `S2-3` `oom_kill=1` in `<= 1.4 s`. **Prevention:** Never pair `MemoryHigh < MemoryMax` with `MemorySwapMax=0` for gVisor sandboxes; enforce hard `MemoryMax` + `OOMPolicy=stop` + explicit supervisor concurrency caps.

## Tags

- category: architecture
- module: web-platform/s2-runsc-supervisor-spike
