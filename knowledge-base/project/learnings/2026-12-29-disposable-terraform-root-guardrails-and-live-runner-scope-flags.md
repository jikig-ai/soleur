---
title: "Disposable Terraform Root Guardrails, Credential-Refusal Prologue Order, and systemd-run --scope Fidelity"
date: 2026-12-29
category: workflow-issues
tags:
  - terraform
  - ci-guardrails
  - gvisor
  - systemd-run
  - stage0-conformance
related_issues:
  - "#9844"
  - "#9859"
  - "#14941"
related_prs:
  - "#14954"
---

# Disposable Terraform Root Guardrails, Credential-Refusal Prologue Order, and `systemd-run --scope` Fidelity

## Context

Adding a new standalone, disposable Terraform root (`infra/stage0-cpx32-conformance/`), manual AP-024 GitHub Actions workflow (`.github/workflows/stage0-cpx32-conformance.yml`), fail-closed plan-shape guard (`scripts/stage0-cpx32-conformance-plan-shape.sh`), and live `runsc` conformance runner (`apps/web-platform/test/s0-cpx32-conformance-spike/run-cpx32-bundled.mjs`) exercised 11 repo-wide CI registries and surfaced several non-obvious guardrail and live-execution invariants.

## Key Learnings

1. **New R2-backed Terraform roots touch 11 repo-wide registries plus Guard 3's backend floor:**
   - Beyond `.github/workflows/infra-validation.yml`, `scripts/r2-state-move.sh`, `plugins/soleur/test/r2-p4-fence.test.sh`, `scripts/lint-betterstack-emitter-read.sh`, `scripts/lint-orphan-consumed-workflows.txt`, `scripts/lib/test-relevance-paths.sh`, `scripts/lint-orphan-test-suites.sh`, `scripts/guard-vacuity-floor.test.sh`, `tests/scripts/test-jump-holder-gate.sh`, `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, and `scripts/suite-shard-legs.tsv`, `plugins/soleur/test/r2-state-move.test.sh` enforces a strict backend count floor (`12 -> 13`).
   - In `main.test.sh`, the `MIN_CASES` check **must precede** the `passes + fails != cases` accounting check or `guard-vacuity-floor.test.sh` fails with `mutant not constructible`.
   - In workflows checked by `test-jump-holder-gate.sh` (SW2/C2) and `test-infra-privileged-tier-census.sh` (G2b), use literal `working-directory: infra/<root>`, invoke repo scripts via `"${GITHUB_WORKSPACE}/scripts/..."` (never `../../scripts/...`), and avoid bare `apply` as a mode argument on plan-shape guards (use `create|destroy`).

2. **Shell credential-refusal lint & `gitleaks` naming traps:**
   - `scripts/lint-shell-trace-credential-refusal.py` requires `case "$-" in *x*) exit 78 ;; esac` **immediately** after `set -uo pipefail` — even `export LC_ALL=C` placed above it triggers a prologue violation.
   - Prose allowlist entries inside `.sh` files (e.g., `scripts/lint-betterstack-emitter-read.sh`) are also scanned by `lint-shell-trace-credential-refusal.py`; writing literal `curl -K -` inside a bash associative-array string triggers the missing `--disable --noproxy '*'` check.
   - Naming a 64-hex SHA-256 constant `*SENTRY*` (e.g., `GVISOR_SENTRY_SHA256`) trips gitleaks' `sentry-access-token` detector; use `GVISOR_KERNEL_BIN_SHA256` instead.

3. **Live `systemd-run` `.scope` + OCI `root.readonly: true` runner correctness:**
   - `systemd-run --wait --unit=*.scope` without `--scope` creates a `.service` unit and routes stdout/stderr to journald instead of `spawnSync`, causing empty `res.stdout` on every probe. Use `systemd-run --scope --collect --unit=*.scope ...` so the scope runs synchronously and inherits stdio directly.
   - OCI bundles with `root: { path: "rootfs", readonly: true }` require creating every mount destination directory under `rootfs/` before launch and mounting `/dev` as `tmpfs` (`nosuid,noexec,mode=755`).
   - Peak-to-steady RSS envelope probes (e.g., S0-OC 460.2 MiB peak -> 309.4 MiB steady) must allocate `steady + peakDelta` and release `peakDelta`, never `peak + steady` simultaneously.

## Session Errors

1. **`cloud-init.sh` comment tripped `main.test.sh` forbidden `curl|sh` regex.**
   - **Prevention:** Avoid writing literal forbidden command patterns inside comments of files guarded by regex checks; phrase as "zero piped-shell installs".
2. **`test-stage0-cpx32-conformance-plan-shape.sh` expanded `$5` in double quotes.**
   - **Prevention:** Write `USD 5.00` or single-quote currency labels in bash test names.
3. **`boundary-guard.test.ts` initially mismatched `source-scan.ts` return shape and scanned without substring prefilter.**
   - **Prevention:** Read `apps/web-platform/test/approval/source-scan.ts` exports and port the latest sibling guard (`s6-redteam-isolation-spike/boundary-guard.test.ts`) verbatim before customizing.
4. **`conformance-evaluator.test.ts` CJS default-export interop & reason-string mismatch.**
   - **Prevention:** Read exact exported reason strings from `conformance-evaluator.ts` before writing assertions, and normalize CJS dynamic imports via `mod.fn ?? mod.default?.fn`.
5. **`shellcheck` SC2337 (`grep -q` in pipe under `pipefail`) and SC2336 (`cp -r`).**
   - **Prevention:** Capture command output into a variable before substring matching under `pipefail`, and always use `cp -R` in bash scripts.
6. **`guard-vacuity-floor.test.sh` rejected `main.test.sh` as `mutant not constructible`.**
   - **Prevention:** Always place `if [[ "$cases" -lt "$MIN_CASES" ]]` BEFORE the `passes + fails != cases` accounting check (matching `infra/web1-luks-rehearsal/main.test.sh`).
7. **`test-jump-holder-gate.sh` (SW2/C2) and `test-infra-privileged-tier-census.sh` (G2b) flagged `apply` verb, `-chdir=`, and `../../scripts/...`.**
   - **Prevention:** Use `create|destroy` for plan-shape modes, literal `working-directory:`, and `"${GITHUB_WORKSPACE}/scripts/..."` in all `infra-privileged` workflows.
8. **`r2-state-move.test.sh` Guard 3 backend floor failed at `12` after adding the 13th R2 backend.**
   - **Prevention:** Whenever adding a new R2-backed Terraform root, update `FLOOR` in `plugins/soleur/test/r2-state-move.test.sh` in the same commit and run it locally.
9. **`fixture-scan.py` flagged `mktemp -d "<template>"` and unguarded `WORK_DIR` operands.**
   - **Prevention:** Use bare `mktemp -d` in test scripts and include canonical `assert_fixture_dir()` before `mkdir`/`cp` on path variables in operational scripts.
10. **`lint-shell-trace-credential-refusal.py` flagged `export LC_ALL=C` above xtrace refusal and literal `curl -K -` in allowlist prose.**
    - **Prevention:** Always place `case "$-" in *x*) ... exit 78 ;; esac` immediately below `set -uo pipefail`, and run `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main` before every commit.
11. **`gitleaks` flagged `GVISOR_SENTRY_SHA256` as `sentry-access-token`.**
    - **Prevention:** Avoid `SENTRY` in constant names holding 64-hex SHA-256 digests (`GVISOR_KERNEL_BIN_SHA256`).
12. **Fix-round verifier caught `systemd-run --wait` (instead of `--scope`), simultaneous 777 MiB RSS allocation, missing OCI mountpoints + `/dev` tmpfs, and hardcoded `overallPassed: true` in `run-cpx32-bundled.mjs`.**
    - **Prevention:** Always pair live runner changes with unit tests asserting `--scope` (no `--wait`), `evaluateLiveStages` threshold failure, and exact mountpoint creation, and run a fresh-eyes verifier on every fix commit.
