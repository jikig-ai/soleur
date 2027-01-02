# Decision Challenges — Stage-0 Spike S10 Phase-B Uncontended Live Verification (`#9865`)

- **Branch:** `feat-one-shot-9865-s10-phase-b`
- **Issue:** `#9865` (Epic `#9842`, Tracking ADR `#9854` OPEN, `ADR-355` `status: proposed`)
- **Date:** `2027-01-02`
- **Brand-Survival Threshold:** `none` (Phase-B verification and append-only documentation PR; zero production runtime, infra, UI, or legal-doc mutations; Phase-A Threat `T13` / `S10-5` controls remain untouched and re-verified live)

## Carry-Forward Baseline (Settled in Phase A, PR `#15059`)

- **CTO Rulings `T1`–`T6` (`2026-12-31`):** Archived in `knowledge-base/project/specs/archive/20261231-140142-feat-one-shot-9865-s10-session-resume/decision-challenges.md`. Settled locked pre-run `S10-1`–`S10-7` thresholds (`T1`), Two-Stage Resume Contract (`T2`), Mechanism D structural matrix (`T3`), `$0.00` live SDK/CLI execution & fail-closed `requires_cpx32_verification` (`T4`), Two-Tier Deploy/Drain Contract + OpenCode `opencode.db` out-of-scope note (`T5`), and Phase-B uncontended `$0.00` discharge criteria (`T6`: `1-min loadavg < 8.0` on dm-crypt `ext4` or target `cpx32`, preserving `S10_THRESHOLDS` unmodified).
- **CLO Legal Posture `L1` (`2026-12-31`):** `QUARANTINED / ZERO-TRIGGER CONDITIONAL PASS` (`S10-CLO-C1`–`S10-CLO-C6`). Zero personal data, zero WAN calls, `$0.00` spend, zero legal-doc edits, CLO C2 redaction enforced, `disclosed_as: "not-publicly-claimed"`; `#9853` remains OPEN.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| TASTE-1 Allocate a unique per-run mode-`0700` bench dir via `mktemp -d /var/tmp/s10-bench-ext4.XXXXXXXX` and explicit `/tmp/s10-uncontended.XXXXXXXX` output dir (rather than fixed `/var/tmp/s10-bench-ext4` and `mktemp -t`) | taste | Auto-decided: eliminates cross-session collisions under `cq-ac-must-not-depend-on-concurrent-sessions`, avoids pre-existing loose-mode dir traps, and guarantees `--out` stays outside the git worktree even if `TMPDIR` is overridden |
| TASTE-2 Run offline S10 Vitest once in Phase-1 pre-flight before launching `run-s10-live.ts` (and wait for `< 8.0` / `< 6.0` load settle) | taste | Auto-decided: confirms `4/4` offline files pass pre-run and warms V8/module caches so `S10-7`'s in-runner `< 15_000 ms` Vitest ceiling does not false-fail on cold caches |
| TASTE-3 Classify this Phase-B verification and append-only KB/ADR documentation PR as `brand_survival_threshold: none` (carrying forward Phase-A's `single-user incident` Threat `T13` / `S10-5` isolation controls unmodified) | taste | Auto-decided: zero production runtime, sensitive paths, infra, UI, or legal-doc mutations in this PR |
| TASTE-4 Keep `< 1 s` `bash plugins/soleur/test/c4-count-parity.test.sh` in Phase 4 / `AC-7` (Plan Review T3 noted it is redundant with `AC-6` since zero C4/workflow files change) | taste | Auto-decided: kept as a `< 1 s` defense-in-depth parity check mirroring S9 Phase-B precedent |
| TASTE-5 Keep `apps/web-platform/test/s10-session-resume-spike/session-resume-bench.ts` unmodified pre-run rather than preemptively patching the Scenario 3b `s10-driver.mjs` `errorText` edge case (Advisor #1 vs. Cut List zero-code diff) | taste | Auto-decided: preserves strictly zero-code `knowledge-base/`-only diff (avoiding unnecessary `web-platform-release.yml` trigger) while routing any observed Scenario 3b failure cleanly to CTO Ruling `T7` under Branch C |

## Conditional Runtime Gate (Phase 2 — Work Phase Only)

If live uncontended execution (`s10-local-ext4-uncontended`) enters **Branch B** (`6/7`, uncontended `S10-3` cold-start breach only while `S10-1`/`S10-2`/`S10-4`/`S10-5`/`S10-6`/`S10-7`, `matP95 <= 750 ms`, and both `loadTimeout` checks pass under `< 8.0` loadavg) or **Branch C** (any other uncontended failure), `soleur:work` spawns `soleur:engineering:cto` (`Rule on this technical question. Do NOT use AskUserQuestion.`) with the verbatim `s10.resume.v1` JSON metrics and appends a binding `T7` row (Class `technical`, Ruling `Ruled by CTO agent, YYYY-MM-DD: <decision> - <rationale>`) directly inside the `## Decision Classes` table above with no blank line separating it from the preceding row and no unescaped pipe characters.
