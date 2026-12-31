---
title: "Stage-0 Spike S9: Rootless runsc Lifecycle, git-data CAS Alignment, and Guard Hardening"
date: 2026-12-30
category: security
tags:
  - gvisor
  - runsc
  - luks
  - warm-pool
  - threat-t10
  - git-data
  - quarantine
issue: 9864
epic: 9842
---

# Stage-0 Spike S9: Rootless `runsc` Lifecycle, `git-data` CAS Alignment, and Guard Hardening

## Context

Stage-0 Spike S9 (`#9864`, Epic `#9842`, `ADR-355` Threat `T10`) evaluated all four workspace-attach candidates (CSI/hot-attach, late bind-mount via gofer/`--directfs=true`/`virtiofs`, cold-claim direct LUKS bind, and `git-data` sync-in) at `$0.00` incremental spend on real dm-crypt `ext4` (`/data`) with pinned `runsc release-20261226.0`, followed by a 14-seat review + coverage consult + 6-seat fix-round + fresh-eyes verification.

## Problem

Implementing and hardening the S9 harness exposed four architectural and toolchain traps:

1. **Rootless `runsc release-20261226.0` rejects `create` (`exit 128`):** `runsc --rootless create` fails with `Rootless mode not supported with "create"`. Pre-warmed sandboxes under rootless `runsc` must boot with `runsc --rootless run` (running a lightweight idle PID 1 such as `/usr/bin/sleep 3600` with stdin/stdout/stderr redirected so the detached child does not hold pipe FDs open) and execute subsequent commands via `runsc --rootless exec`.
2. **`git-data` lease-generation fencing semantics vs. production `git-data-pre-receive.sh`:** The initial S9 fence helper rejected `leaseGen === storedMax`, whereas production `apps/web-platform/infra/git-data-pre-receive.sh` intentionally accepts `leaseGen === storedMax` as an idempotent same-lease retry and rejects only strict `<` while enforcing the D0 ref namespace `refs/soleur/worktrees/<worktreeId>/*`.
3. **Host-side `preclaim-scan.cjs` bounded scanning & `run-s9-live.ts` teardown ordering:** Scanning unbounded `/tmp` on a noisy shared host exceeded Node's `1 MiB` `maxBuffer` (`ENOBUFS`), and unlinking `scratchDir` before calling `runsc list --quiet` hid container state in `runsc --root`.
4. **Shared-host contention during live I/O benchmarking (`loadavg 45.68–134`):** Sibling worktree builds and `test-all.sh` runs inflated `S9-3` `git`/`bun` wall-clock ratios above pre-run thresholds and OOM-killed local `tsc --noEmit` (`exit 137`). Per CTO Ruling `T5`, pre-run thresholds were preserved verbatim, PR `#14991` uses `Ref #9864` (keeping `#9864` OPEN and `ADR-355` at `status: proposed`) until one uncontended `S9-3` + hardened `S9-5` verification completes.

## Solution

- Switched `buildS9RunscArgs` to reject rootless `create` (`RunscPinVerificationError`) and boot warm slots with `runsc --rootless run` + `/usr/bin/sleep 3600` + `runsc --rootless exec /bin/true` readiness verification.
- Aligned `verifyGitDataPushFence` with `apps/web-platform/infra/git-data-pre-receive.sh` (strict `<` stale rejection, `===` idempotent retry, validated D0 ref namespace) and updated `ADR-355` and unit tests accordingly.
- Bounded `preclaim-scan.cjs` with an optional custom scan-dir list + `256 KiB` per-directory byte budget and split `auditLingeringResources` into `preDeleteAudit` (before `rmSync`) and `postDeleteAudit` (after `rmSync`).
- Hardened `s9-evaluator.ts` CLO C2 redaction (multi-hextet IPv6 `IPV6_LITERAL_RE`, Doppler `dp.st.*` tokens, `WeakSet` cycle unwind `seen.delete(value)`, `Object.create(null)`, `charCodeAt()` control/bidi checks) and `run-s9-live.ts` (`O_NOFOLLOW` `--out` write, fail-closed `measureS9QuarantineMetrics` + `auditLingeringResources`).

## Key Insight

Quarantined Stage-0 spike suites are scanned by at least five independent repo-wide guards (`fixture-env-adoption.test.sh` Derivation C inline `env:`, `eslint.test-dirs.config.mjs` `--no-inline-config`, `eslint.config.mjs` `no-control-regex`, `repo-wide-containment.test.ts` parent-hop/token caps, and `lint-trap-tempfile-ownership.py`). Verifying those guards together before pushing avoids multi-cycle CI churn, and preserving pre-run thresholds under host contention (via CTO Ruling `T5` + `Ref #9864`) keeps Stage-0 evidence honest.

## Session Errors

1. **`s9-evaluator.test.ts` ZodError on `disqualifiers[3]` length (204 > 200 chars).**
   - **Recovery:** Shortened the fixture string to 183 chars.
   - **Prevention:** Keep synthetic string fixtures well inside schema `.max()` bounds or derive length assertions directly from exported schema constants.
2. **`tsc --noEmit` TS2741 (`NODE_ENV` required by Next.js `ProcessEnv`) and `cursor: string` narrowing.**
   - **Recovery:** Added `minimalHostEnv()` helper with explicit `NODE_ENV` and narrowed `cursor`.
   - **Prevention:** Use a dedicated `minimalHostEnv()` builder whenever constructing `NodeJS.ProcessEnv` objects under `apps/web-platform`'s strict Next.js typings.
3. **`runsc --rootless create` exited `128` (`Rootless mode not supported with "create"`).**
   - **Recovery:** Switched warm slots to `runsc --rootless run` (`/usr/bin/sleep 3600`) + `runsc --rootless exec /bin/true`, and banned rootless `create` in `buildS9RunscArgs`.
   - **Prevention:** Probe subcommand support against the pinned `runsc` binary in rootless mode before codifying lifecycle wrappers, and reject unsupported flag/subcommand combinations at argument-build time.
4. **`gitWorkingTreeCycle` `/bin/sh -c` unquoted `safe.directory=*` globbing and `master` default branch in `git init --bare`.**
   - **Recovery:** Quoted `'safe.directory=*'` and initialized bare repos with `git init --bare -b main`.
   - **Prevention:** Always single-quote glob characters inside shell commands and pass `-b main` explicitly to `git init --bare` in test fixtures.
5. **`run-s9-live.ts` deleted `scratchDir` before `runsc list --quiet` ran.**
   - **Recovery:** Split teardown into `preDeleteAudit` before `rmSync` and `postDeleteAudit` after `rmSync`.
   - **Prevention:** Run runtime state audits (`runsc list --quiet`) while `--root` still exists on disk, then audit filesystem removal separately after `rmSync`.
6. **`markdownlint` `MD038` on `ADR-355` (unescaped `||` inside a Markdown table cell).**
   - **Recovery:** Replaced `||` with `OR` in the table cell.
   - **Prevention:** Run `markdownlint-cli2` on every modified KB/ADR file before pushing and avoid unescaped pipe characters inside Markdown table cells.
7. **`s9-evaluator.ts` ZodError on `complianceMatrix[3].notes` (246 > 240 chars) after expanding Stage-3 wording.**
   - **Recovery:** Tightened the note to 227 chars and re-ran Vitest.
   - **Prevention:** Re-run `vitest run` immediately after editing prose fields validated by strict Zod `.max()` schemas.
8. **`runsc-pin-and-bench.test.ts` `ENOBUFS` when running `preclaim-scan.cjs` against host `/tmp`.**
   - **Recovery:** Added an optional 4th CLI `scanDirs` argument plus a `256 KiB` total-byte cap per dir and pointed unit tests at a synthetic temp directory.
   - **Prevention:** Never let unit tests traverse ambient host `/tmp`; parameterize scan roots and cap per-directory bytes read.
9. **CLO C2 redaction regex misses (`2001:db8::1`, multi-hextet `fe80::1234:56ff:fe78:9abc`, and Doppler `dp.st.prd.*`).**
   - **Recovery:** Fixed `IPV6_LITERAL_RE` and `SECRET_VALUE_RE` and added explicit regression test rows for every pattern.
   - **Prevention:** Pair every redaction regex with multi-variant positive test vectors (compressed, multi-hextet, dot-separated prefixes) at authorship time.
10. **Host OOM kill (`exit 137`) on local `tsc --noEmit`, timeout on post-fix live `run-s9-live.ts` under `loadavg 114–134`, and non-fast-forward `measureGitDataTier` round-1 ref collision.**
    - **Recovery:** Changed `measureGitDataTier` to per-iteration D0 ref `refs/soleur/worktrees/wt-${tierLabel}/r${i}`, confirmed `0` leaked scratch dirs on error teardown, received operator `ci-is-the-gate` directive (`session-state.md`), and kept `#9864` open per CTO Ruling `T5` (`Ref #9864`).
    - **Prevention:** Use unique per-iteration refs in multi-round git push benchmarks and check `uptime` / `--capacity` before launching heavy local builds or latency benchmarks on a shared host.
11. **Invoked wrong paths (`scripts/format-lint-gate.py` instead of `${CLAUDE_PLUGIN_ROOT}/scripts/format-lint-gate.py`, and `scripts/c4-count-parity.test.sh` instead of `plugins/soleur/test/c4-count-parity.test.sh`).**
    - **Recovery:** Resolved exact plugin paths and ran `markdownlint-cli2` directly (fixing 10 `MD022`/`MD032`/`MD038` issues in `plan.md` and `session-state.md`).
    - **Prevention:** Verify script paths with `test -f` or cite `${CLAUDE_PLUGIN_ROOT}/scripts/...` verbatim from skill docs rather than recalling paths from memory.
12. **Three `execFileSync` calls in `runsc-pin-and-bench.test.ts` lacked inline `env:` (required by `fixture-env-adoption.test.sh` Derivation C in any file calling `gitFixtureEnv`).**
    - **Recovery:** Added explicit inline `env: scannerEnv` to all three calls.
    - **Prevention:** Whenever a file calls `gitFixtureEnv(...)`, pass explicit inline `env:` on every direct `spawn`/`spawnSync`/`execFile`/`execFileSync` call in that file and verify with `fixture-env-adoption.test.sh`.
13. **ESLint `no-control-regex` warning on `/[\s\x00-\x1f\x7f]/` in `warm-pool-t10-gate.ts` under `--max-warnings=0`.**
    - **Recovery:** Replaced the control-char regex literal with a `charCodeAt()` loop (`ESLINT_MAIN_RC=0`).
    - **Prevention:** Use `charCodeAt()` loops instead of control-character regex literals (`\x00-\x1f`, `\x7f`) across all `apps/web-platform` files, where `--no-inline-config` also forbids `eslint-disable` comments.
14. **Stray untracked file named `24` left in worktree root during debugging.**
    - **Recovery:** Caught by fresh-eyes verification and deleted before emitting the fix-round trailer.
    - **Prevention:** Check `git status --short` for stray untracked files before every commit and trailer emission.

## Related Documentation

- `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md`
- `knowledge-base/project/s9-warm-pool-luks-attach-results.md`
- `knowledge-base/project/learnings/2026-12-29-s6-two-tenant-redteam-isolation-harness-and-inner-bwrap-in-runsc-findings.md`

## Tags

category: security
module: s9-warm-pool-luks-spike
