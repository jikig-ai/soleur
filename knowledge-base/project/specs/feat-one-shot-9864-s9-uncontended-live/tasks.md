# Tasks: Stage-0 Spike S9 Uncontended Live Verification and Closure (`#9864`)

- **Branch:** `feat-one-shot-9864-s9-uncontended-live`
- **Plan:** `knowledge-base/project/plans/2026-12-30-chore-s9-uncontended-live-verification-plan.md`
- **Issue:** `#9864` (Epic `#9842`, Tracking ADR `#9854` OPEN, `ADR-355` `status: proposed`)

## Phase 1: Pre-Flight & Uncontended Live Execution (`$0.00`)

- [x] 1.1 Verify worktree CWD equals `/data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-9864-s9-uncontended-live`, pinned `runsc` + `gvisor-bin/gvisor_sentry` exist under `/home/jean/.cache/soleur/runsc-release-20261226.0/`, `/data/tmp/s9-bench-ext4` exists and is empty on `ext4` (`0xef53`), `bun 1.5.0` is on PATH, `apps/web-platform/node_modules/.bin/{tsx,vitest}` exist, and `1-min loadavg < 8.0` (observed `3.06` / `3.94`)
- [x] 1.2 Pre-warm Vitest caches once: `cd apps/web-platform && ./node_modules/.bin/vitest run test/s9-warm-pool-luks-spike/ --maxWorkers=1` (and fixed pre-existing 251-char `hostParityDisclosure.caveats[0]` schema crash in quarantined `attach-candidates-bench.ts` + TDD regression test in `runsc-pin-and-bench.test.ts`, `4/4` files / `28/28` tests GREEN)
- [x] 1.3 Run the non-zero-safe live capture in one shell invocation (`run-s9-live.ts --runsc /home/jean/.cache/soleur/runsc-release-20261226.0/runsc --bench-dir /data/tmp/s9-bench-ext4 --run-id s9-local-ext4-uncontended --out "$OUT_JSON"`): `START_LOADAVG=3.94`, `END_LOADAVG=3.97`, `EXIT_CODE=1`, `S9_CONFORMANCE_VERDICT=FAIL S9_CONFORMANCE_SHA256=e7601a39f4d5cf5c19016d2821ab6fda5ccdf621b17c4a33a2248f71ff0a7109 PASSED=5/7`
  - [x] 1.3.1 Confirm `sha256sum "$OUT_JSON"` matches `S9_CONFORMANCE_SHA256` (`e7601a39f4d5cf5c19016d2821ab6fda5ccdf621b17c4a33a2248f71ff0a7109`) and `BENCH_DIR_REMAINING=0`
  - [x] 1.3.2 Mid-Run Contention Guard clean (`START_LOADAVG=3.94`, `END_LOADAVG=3.97`, `offlineSuiteDurationMs=3779.38 ms`)

## Phase 2: Outcome Triage & CTO Ruling `T5` Edge-Case Gate

- [x] 2.1 Extract full `S9-1`–`S9-7` measurements from `"<printed-OUT_JSON>"` via `jq` and classify into **Branch B** (`bun`-ratio-only denominator edge case: `gitClone` `153.07 ms`/`3.30x` PASS, `gitWorkingTreeCycle` `135.65 ms`/`5.61x` PASS, `bun 1.5.0` `0` `SIGABRT`/`ENOSYS`, `221.38 ms` p95 `<= 2,000 ms`, `nativeP95Ms=23.55 ms <= 300 ms`, `ratioVsNativeP95=9.40x > 5.0x`)
- [x] 2.2 Spawn `soleur:engineering:cto` (`Rule on this technical question. Do NOT use AskUserQuestion.`) with verbatim `s9.warmpool.v1` metrics and caveats; append binding **CTO Ruling `T6`** directly inside `## Decision Classes` of `knowledge-base/project/specs/feat-one-shot-9864-s9-uncontended-live/decision-challenges.md` (Option A: discharge `#9864` via append-only addendum, keep `requires_cpx32_verification = true`, ship 2-file quarantined caveat-schema bugfix)
- [x] 2.3 Confirm `apps/web-platform/test/s9-warm-pool-luks-spike/s9-evaluator.ts` pre-run thresholds remain completely unmodified

## Phase 3: Append-Only Documentation Updates & Read-Back Cleanup

- [x] 3.1 Update `knowledge-base/project/s9-warm-pool-luks-attach-results.md`:
  - [x] 3.1.1 Update frontmatter `status:` line to `"phase-b-uncontended-cto-t6-conditional-pass"` and append Phase-B verdict blockquote
  - [x] 3.1.2 Append `## Phase-B Uncontended Live Verification (Run s9-local-ext4-uncontended)` with verbatim capture identity, full `S9-1`–`S9-7` scoreboard, Candidate 4 3-tier curve, and binding CTO Ruling `T6` addendum
  - [x] 3.1.3 Append Phase-B discharge confirmation under ``## Hardware-Parity Disclosure & `#9864` Discharge Criteria (CTO Ruling `T5`)`` without linking unarchived `plans/` or `specs/` files
- [x] 3.2 Update `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md`:
  - [x] 3.2.1 Keep `status: proposed` on line 3 in YAML frontmatter bytes `0..1024` and keep locked `S9-1`–`S9-7` criteria table 100% verbatim
  - [x] 3.2.2 Update the `S9` row in `#### Stage-0 Spike Status Summary` append-only with Phase-B `s9-local-ext4-uncontended` verbatim metrics, SHA-256, `requires_cpx32_verification=true`, and `#9864` discharge status
  - [x] 3.2.3 Append explicit `CTO Ruling T6` addendum immediately below the locked `S9` criteria table and update `## Cost Impacts` `S9 T1–T5` -> `S9 T1–T6`
- [x] 3.3 Cross-check every recorded Phase-B number and 64-hex SHA-256 in both docs against `"<printed-OUT_JSON>"`, then delete `"<printed-OUT_DIR>"`

## Phase 4: Verification, Quarantine Audit & Repo Lint Gates

- [x] 4.1 Run offline S9 Vitest suite: `4/4` files, `28/28` tests PASS
- [x] 4.2 Run all 7 repo lint/parity checks plus pinned results-doc `markdownlint`, `technical-ruling-gate.sh --branch`, and Phase-B discoverability anchor
- [x] 4.3 Verify `ADR-355` `status: proposed` in bytes `0..1024` and quarantine diff discipline (`0` prod/shared/infra/legal/C4 edits; only quarantined `s9-warm-pool-luks-spike/` bugfix + KB docs)
- [ ] 4.4 Ensure PR `#15041` body carries `Closes #9864` on its own line (`Ref #9842`, `Ref #9854`, `#9854`/`#9842`/`#9773`/`#14404` remain OPEN); CI's required `test` check on the pushed head gates merge
