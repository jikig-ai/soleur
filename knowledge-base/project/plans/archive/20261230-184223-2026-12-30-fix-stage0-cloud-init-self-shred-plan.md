---
title: "Fix Stage-0 cloud-init.sh self-shredding at startup and add execution regression tests"
type: fix
date: 2026-12-30
slug: fix-stage0-cloud-init-self-shred
branch: feat-one-shot-stage0-cloud-init-self-shred
lane: single-domain
issue: 9844
ref: [9844, 9859, 14941]
brand_survival_threshold: none
requires_cpo_signoff: false
---

# Fix Stage-0 cloud-init.sh self-shredding at startup and add execution regression tests

## Overview

On live `workflow_dispatch` run `52792276553` of `.github/workflows/stage0-cpx32-conformance.yml` (`mode=run`), Terraform provisioned the disposable Hetzner `hel1` `cpx32` host cleanly, but zero Better Stack checkpoints (not even `stage=start`) arrived after 20+ minutes.

**Verified root cause:** `infra/stage0-cpx32-conformance/cloud-init.sh` defines `cleanup()` to run `shred -u /var/lib/cloud/instances/*/scripts/*` and calls `cleanup` immediately at startup (line 54). Because cloud-init executes user-data from `/var/lib/cloud/instances/<id>/scripts/part-001`, `shred -u` overwrites and truncates the running script's inode to 0 bytes mid-execution. When `shred` returns, `bash` reads from its open file descriptor, hits EOF immediately after line 54, and exits `0` silently without ever running `emit start`, `apt-get`, `git clone`, `run-cpx32-bundled.mjs`, or `systemctl poweroff`. Deterministic local reproduction confirmed a 3,796-byte bash script calling `shred -u "$0"` exits `rc=0` with empty stdout/stderr and executes zero lines after `cleanup`.

This fix:
1. Parameterizes `cleanup()` in `infra/stage0-cpx32-conformance/cloud-init.sh` (`startup` vs `exit`, default `exit`) so `cleanup startup` shreds `user-data*`, `obj.pkl`, `cloud-config.txt`, and any other `scripts/*` file while skipping `$0` (`[ "$${_f}" -ef "$0" ]`), and registers `trap 'cleanup exit' EXIT` so `cleanup exit` shreds all files including `$0` on normal or error exit.
2. Wraps the post-validation runtime body in `main() { ... }; main "$@"` as defense-in-depth so `bash` parses the entire function body into memory before executing the first line of `main`.
3. Captures `node "$${RUNNER}"` stderr to `"$${WORK_ROOT}/runner.err"` and, on non-zero `RUNNER_RC` or `EMIT_FAILED`, emits a secret-free sanitized tail (`detail=...`, filtered to `[A-Za-z0-9._:=/- ]`, max 200 chars, stripping any accidental literal `BS_TOKEN` without passing it on child argv) inside `emit benchmark fatal`.
4. Adds a real execution regression test in `infra/stage0-cpx32-conformance/main.test.sh` (TDD RED on unmodified `cloud-init.sh` -> GREEN after fix) and updates `MIN_CASES`.

Strict scope: `infra/stage0-cpx32-conformance/cloud-init.sh`, `infra/stage0-cpx32-conformance/main.test.sh`, and planning artifacts under `knowledge-base/project/{plans,specs}/`. Locked feature flags, frozen Stage-3 legal files, ADR-355, and `.github/workflows/stage0-cpx32-conformance.yml` are untouched. Issues `#9844`, `#9859`, and `#14941` stay OPEN (`Ref`, never `Closes`).

## Research Insights

### Premise Validation
- `#9844` (`OPEN`): `spike(S2): runsc host-level supervisor, cgroup scopes, workspace bind performance` — verified via `gh issue view`.
- `#9859` (`OPEN`): `spike(S0): three-way comparison - bespoke supervisor vs k3s+agent-sandbox+gVisor vs k3s+agent-sandbox+Kata` — verified via `gh issue view`.
- `#14941` (`OPEN`): `Approve up to $5.00 spend for throwaway Hetzner EU test server (Spike S2 Phase B, PR #14923)` — verified via `gh issue view`.
- Collision pre-check (`plugins/soleur/scripts/collision-precheck.sh`): zero open duplicate PRs (`prs=none`); foreign `test-all.sh` processes (`2488349`, `2488549`) observed in unrelated worktree `feat-one-shot-14081-web1-g2-restore-drill` (no overlap with `infra/stage0-cpx32-conformance/`).
- Codebase reality verified directly in `infra/stage0-cpx32-conformance/cloud-init.sh`, `infra/stage0-cpx32-conformance/main.test.sh`, `infra/stage0-cpx32-conformance/conformance.tf`, `scripts/stage0-cpx32-conformance-plan-shape.sh`, and `.github/workflows/stage0-cpx32-conformance.yml`.

### Property List
1. Executing rendered `cloud-init.sh` from `/var/lib/cloud/instances/<id>/scripts/part-001` completes past startup cleanup through `stage=start`, all 6 stage JSON checkpoints, `stage=complete`, and `systemctl poweroff`.
2. Non-running cloud-init credential artifacts (`user-data*`, `obj.pkl`, `cloud-config.txt`, sibling `scripts/*`) are shredded before `apt-get` runs.
3. The running script `scripts/part-001` (`$0`) is shredded on exit (both normal completion and error exit), leaving zero files in the instance directory.
4. When `node` exits non-zero or checkpoint emission fails, `stage=benchmark` emits `status=failed reason=bundled_runner_nonzero` with a sanitized `detail=` tail (character class `[A-Za-z0-9._:=/- ]`, <= 200 chars) and never leaks `BS_TOKEN`.
5. `cloud-init.sh` remains strictly `< 8192` bytes and preserves all Terraform `templatefile()` escapes (`$${...}`, `%%{...}`) and static security anchors enforced by `main.test.sh` and `stage0-cpx32-conformance-plan-shape.sh`.

### Cut List
- Adding runtime env-var overrides for `/var/lib/cloud/instances` or `WORK_ROOT` inside `cloud-init.sh`: cut — weakens hardcoded paths and consumes byte headroom; covered by patching the rendered temporary copy in `main.test.sh` (`<tmp>/cloud/instances` and `<tmp>/work`).
- Editing `.github/workflows/stage0-cpx32-conformance.yml`: cut — `fail_re` (`^SOLEUR_STAGE0_CPX32 run_id=<id> stage=[a-z0-9_]+ status=failed\b`) already matches `status=failed reason=bundled_runner_nonzero detail=...` without workflow changes.

### Relevant Anchors & Implementation Notes
- **Byte budget:** `infra/stage0-cpx32-conformance/cloud-init.sh` is currently **7,308 bytes** against a hard ceiling of `< 8,192` bytes (**883 bytes headroom**), enforced in both `main.test.sh:113` and `scripts/stage0-cpx32-conformance-plan-shape.sh:104`. Keep `main()` body concise (avoid unnecessary re-indentation waste if tight) and verify `wc -c < cloud-init.sh < 8192`.
- **Preserved column-0 / anchored checks (`main.test.sh:120-127` and `stage0-cpx32-conformance-plan-shape.sh:106`):**
  - `^case "\$-" in$`
  - `^[[:space:]]*exit 78$`
  - `^readonly BS_URL_PINNED="https://s2457081\.eu-fsn-3\.betterstackdata\.com/"$`
  - `^[[:space:]]*-K -([[:space:]]|\\|$)`
  - `^[[:space:]]*shred -u `
  - `git -C "\$\$\{REPO_DIR\}" rev-parse HEAD`
  - Zero `curl|sh`, zero `set -x`/`--verbose`/`--insecure`/`curl -k`, zero prod references.
- **`tr` character-class pitfall under `LC_ALL=C`:** `tr -cd 'A-Za-z0-9._:=/- '` treats `/- ` as a reverse ASCII range (`0x2F`..`0x20`) and fails under `LC_ALL=C`. Place `-` at the end (`'A-Za-z0-9._:=/ -'`) so hyphen is literal and matches the exact allowed character set `[A-Za-z0-9._:=/- ]`.
- **Secret scrubbing without argv exposure:** `BS_TOKEN` is never exported to `node`. To scrub any accidental literal `BS_TOKEN` from `runner.err` without placing `BS_TOKEN` in child process `argv`, use pure-bash substitution (`_err="$${_err//"$${BS_TOKEN}"/redacted}"`) before `tr`/`tail -c 200`, noting `BS_TOKEN` is validated against `^[A-Za-z0-9._~+/=-]+$` (bash 5.x double-quoted pattern treats `/`, `+`, `.` literally).

## Files to Edit

- `infra/stage0-cpx32-conformance/cloud-init.sh` — parameterize `cleanup()` (`startup` vs `exit`), register `trap 'cleanup exit' EXIT`, wrap post-validation runtime body in `main() { ... }; main "$@"`, capture `node` stderr to `"$${WORK_ROOT}/runner.err"`, and emit sanitized `detail=...` on `emit benchmark fatal`.
- `infra/stage0-cpx32-conformance/main.test.sh` — add real execution regression tests (happy path through `part-001` -> `stage=start` -> 6 stages -> `stage=complete` -> `systemctl poweroff`, pre-`apt-get` shred check, post-`EXIT` full instance shred check, non-zero `node` failure path with sanitized `detail=` and zero `BS_TOKEN` leak) and raise `MIN_CASES`.

## Files to Create

- `knowledge-base/project/plans/2026-12-30-fix-stage0-cloud-init-self-shred-plan.md` (this plan)
- `knowledge-base/project/specs/feat-one-shot-stage0-cloud-init-self-shred/tasks.md`
- `knowledge-base/project/specs/feat-one-shot-stage0-cloud-init-self-shred/decision-challenges.md`

## Open Code-Review Overlap

None

## Domain Review

- **Engineering (infra/conformance):** Relevant — fixes silent cloud-init self-termination and adds execution-level regression guard in `main.test.sh`.
- **Product / UX:** `NONE` — zero UI-surface files in `Files to Edit` or `Files to Create`.
- **Other domains:** Not implicated — no legal, marketing, pricing, billing, or production customer-data surface touched.

## User-Brand Impact

- **If this lands broken, the user experiences:** None — no user-facing surface exists; only internal Stage-0 conformance benchmark CI runs fail to emit checkpoints.
- **If this leaks, the user's data / workflow / money is exposed via:** None — disposable conformance host holds zero customer data, zero production network access, and zero production secrets (only a write-only Better Stack ingest token already masked and shredded).
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Disposable internal benchmark infrastructure (`infra/stage0-cpx32-conformance/`) has zero user-facing runtime surface and cannot impact customer data or brand trust.

*Scope-out override:* `threshold: none, reason: infra/stage0-cpx32-conformance/ provisions a disposable zero-prod-network benchmark host with zero customer data or serving surface; defects affect only internal Stage-0 conformance CI runs.`

## Observability

```yaml
liveness_signal:
  what: "Better Stack direct-POST JSON checkpoint stream (SOLEUR_STAGE0_CPX32 run_id=<id> stage=start|baseline|arm_a_s2|s5_nftables|s6_parity|arm_b_k3s|summary|complete)"
  cadence: "per workflow_dispatch conformance run"
  alert_target: "GitHub Actions stage0-cpx32-conformance.yml run job status and workflow artifact"
  configured_in: "infra/stage0-cpx32-conformance/cloud-init.sh:emit"

error_reporting:
  destination: "Better Stack Logs source 2457081 via pinned HTTPS POST (BS_URL_PINNED)"
  fail_loud: "SOLEUR_STAGE0_CPX32 run_id=<id> stage=benchmark status=failed reason=bundled_runner_nonzero detail=<sanitized-tail>"

failure_modes:
  - mode: "cloud-init.sh shreds $0 at startup and exits 0 before emitting stage=start"
    detection: "infra/stage0-cpx32-conformance/main.test.sh real execution regression test fails in CI (infra-validation.yml and stage0-cpx32-conformance.yml preview)"
    alert_route: "PR CI gate blocks merge before any live run"
  - mode: "run-cpx32-bundled.mjs exits non-zero on live disposable host"
    detection: "stage=benchmark status=failed reason=bundled_runner_nonzero detail=... emitted to Better Stack and caught by ClickHouse poll fail_re"
    alert_route: "GitHub Actions run job exits 1 immediately and triggers unattended teardown job"

logs:
  where: "Better Stack Logs source 2457081 (host_name=soleur-stage0-cpx32-<run_id>, message prefix SOLEUR_STAGE0_CPX32); local runner stderr captured in /var/lib/soleur-stage0/runner.err on disposable host"
  retention: "Better Stack Logs retention window (30 days); disposable host destroyed unconditionally by teardown job"

discoverability_test:
  command: bash infra/stage0-cpx32-conformance/main.test.sh
  expected_output: "infra/stage0-cpx32-conformance/main.test.sh: PASS"
```

## Guard Contract

### Guard 1 — Stage-0 cloud-init.sh execution and shred-order regression gate

**Property.** Rendered `infra/stage0-cpx32-conformance/cloud-init.sh` executed as `/var/lib/cloud/instances/<id>/scripts/part-001` completes all checkpoints through `stage=complete` and `systemctl poweroff` without self-shredding `$0` mid-run, shreds credential files before `apt-get`, shreds `$0` on `EXIT`, and emits a secret-free sanitized `detail=` on `node` failure.

**Assembly.** Every live disposable Stage-0 conformance boot renders `infra/stage0-cpx32-conformance/cloud-init.sh` via `templatefile()` in `infra/stage0-cpx32-conformance/conformance.tf:conformance_user_data`. `infra/stage0-cpx32-conformance/main.test.sh` is the single per-root guard executed by both `.github/workflows/infra-validation.yml` (`validate` job) and `.github/workflows/stage0-cpx32-conformance.yml` (`preview` and `run` jobs).

**Threat model.** Accidental drift (re-introducing unconditional startup shredding of `$0`, dropping `trap 'cleanup exit' EXIT`, leaking `BS_TOKEN` into `detail=`, or exceeding 8,192 bytes); residual accepted: stubbed PATH commands (`apt-get`, `git`, `node`, `curl`, `systemctl`) do not exercise real cloud-init packaging or Hetzner metadata services (validated only by gated live `mode=run`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the `[ "$${_f}" -ef "$0" ]` skip in `cleanup startup` (or revert to unmodified `cloud-init.sh`) so `part-001` shreds itself at startup | RED |
| 2 | Drop `MIN_CASES` / skip executing the execution-regression block so fewer than `MIN_CASES` cases run or accounting diverges | RED |
| 3 | Leave a second credential file (`obj.pkl` or `cloud-config.txt`) unshredded before `apt-get` runs, or leave `scripts/part-001` unshredded after `EXIT` | RED |
| 4 | Echo `BS_TOKEN` or unstripped control chars into `detail=` on non-zero `node` exit | RED |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Parameterize `cleanup()` with mode (`startup` vs `exit`, default `exit`): during `cleanup startup`, shred `user-data*`, `obj.pkl`, `cloud-config.txt`, and any other `scripts/*` file EXCEPT the currently running script (`if [ \"$${mode}\" = startup ] && [ \"$${_f}\" -ef \"$0\" ]; then continue; fi`). Register `trap 'cleanup exit' EXIT` so `cleanup exit` shreds ALL files including `$0` on normal or error exit." | `infra/stage0-cpx32-conformance/cloud-init.sh` (`cleanup()`, `trap`), Tasks 2.1 | mapped |
| 2 | "Wrap the post-validation runtime body in `main() { ... }; main \"$@\"` as defense-in-depth so bash parses the entire function body into memory before executing line 1 of `main`." | `infra/stage0-cpx32-conformance/cloud-init.sh` (`main()`), Task 2.2 | mapped |
| 3 | "Capture `node \"$${RUNNER}\"` stderr to `\"$${WORK_ROOT}/runner.err\"` and, on non-zero `RUNNER_RC` or `EMIT_FAILED`, include a secret-free sanitized tail (filtered to `[A-Za-z0-9._:=/- ]`, max 200 chars; note `BS_TOKEN` is never exported to `node` and strip any accidental `BS_TOKEN` literal too!) in `emit benchmark fatal` (`detail=...`) so live failures self-report without SSH." | `infra/stage0-cpx32-conformance/cloud-init.sh` (`runner.err` + sanitized `detail=`), Task 2.3 | mapped |
| 4 | "Add a real execution regression test (TDD RED -> GREEN!) that renders `cloud-init.sh` into a fake `<tmp>/cloud/instances/i-test/scripts/part-001` ... verifying: (a) ... (b) ... (c) ... (d) ... Keep `MIN_CASES` updated before `passes + fails != cases`." | `infra/stage0-cpx32-conformance/main.test.sh` execution regression suite + `MIN_CASES`, Tasks 1.1–1.2, 3.1 | mapped |
| 5 | "must stay strictly `< 8192` bytes, preserve all `main.test.sh` column-0 anchors `^case \"\\$-\" in$`, `^readonly BS_URL_PINNED=...`, `exit 78`, `-K -`, `shred -u`, and Terraform `templatefile()` `$${...}` / `%%{...}` escaping" | `infra/stage0-cpx32-conformance/cloud-init.sh` invariants + verification Task 3.2 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `infra/stage0-cpx32-conformance/cloud-init.sh` (`cleanup`, `trap`, `main`, `runner.err` + `detail=`) | asks 1–3, 5 | asked |
| `infra/stage0-cpx32-conformance/main.test.sh` (execution regression test + `MIN_CASES`) | ask 4 | asked |
| `knowledge-base/project/plans/...`, `specs/.../{tasks,decision-challenges}.md` | "write a concise, complete MINIMAL plan ... plus `tasks.md` and `decision-challenges.md`" | asked |

### Split Assessment

- Subsystems touched: 1 — `infra` (`infra/stage0-cpx32-conformance/`, plus `knowledge-base` planning artifacts)
- Planned files: 2 code/test files (+ 3 planning docs) | Estimated changed lines: ~180
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] `infra/stage0-cpx32-conformance/cloud-init.sh` parameterizes `cleanup()` (`startup` vs `exit`, default `exit`), skips `[ "$${_f}" -ef "$0" ]` only during `cleanup startup`, registers `trap 'cleanup exit' EXIT`, and invokes `cleanup startup` at start of `main()` and `cleanup exit` before `systemctl poweroff`.
- [ ] `infra/stage0-cpx32-conformance/cloud-init.sh` wraps the post-validation runtime body in `main() { ... }; main "$@"` while keeping column-0 anchors (`^case "\$-" in$`, `^readonly BS_URL_PINNED=...`) and `exit 78`, `-K -`, `shred -u`, and Terraform `templatefile()` escaping intact, and stays strictly `< 8192` bytes.
- [ ] `infra/stage0-cpx32-conformance/cloud-init.sh` redirects `node "$${RUNNER}"` stderr to `"$${WORK_ROOT}/runner.err"` and, on non-zero `RUNNER_RC` or `EMIT_FAILED`, emits `status=failed reason=bundled_runner_nonzero detail=<sanitized>` where `<sanitized>` has any accidental `BS_TOKEN` literal stripped (never via child argv), contains only `[A-Za-z0-9._:=/- ]`, and is <= 200 bytes.
- [ ] `infra/stage0-cpx32-conformance/main.test.sh` adds the real execution regression test covering (a) full execution from `scripts/part-001` through `stage=start`, all 6 stage JSON checkpoints, `stage=complete`, and `systemctl poweroff`, (b) `user-data.txt`, `obj.pkl`, `cloud-config.txt` shredded before `apt-get`, (c) `scripts/part-001` shredded on `EXIT` with zero remaining instance files, and (d) non-zero `node` exit emitting `status=failed reason=bundled_runner_nonzero` with sanitized `detail=` and zero `BS_TOKEN` echo; verified RED on unmodified `cloud-init.sh` and GREEN after fix.
- [ ] `MIN_CASES` in `infra/stage0-cpx32-conformance/main.test.sh` is updated to cover the new cases before the `passes + fails != cases` check.
- [ ] `bash infra/stage0-cpx32-conformance/main.test.sh` and `bash scripts/stage0-cpx32-conformance-plan-shape.sh --check-root infra/stage0-cpx32-conformance` exit `0`.

## Test Scenarios

- **Scenario 1 (`unit` / TDD RED -> GREEN — happy-path execution past startup cleanup):**
  - Given rendered `cloud-init.sh` placed at `<tmp>/cloud/instances/i-test/scripts/part-001` alongside `user-data.txt`, `obj.pkl`, `cloud-config.txt`, with `/var/lib/cloud/instances` and `/var/lib/soleur-stage0` patched to `<tmp>` paths and stubbed `apt-get`, `git`, `node`, `curl`, `systemctl` on `PATH`
  - When `bash <tmp>/cloud/instances/i-test/scripts/part-001` runs
  - Then it exits `0`, emits `stage=start`, all 6 stage JSON checkpoints (`baseline`, `arm_a_s2`, `s5_nftables`, `s6_parity`, `arm_b_k3s`, `summary`), and `stage=complete` to stub `curl`, and invokes `systemctl poweroff --no-block`. (Fails RED on unmodified `cloud-init.sh`.)

- **Scenario 2 (`unit` — pre-`apt-get` credential shredding):**
  - Given the same fixture with `user-data.txt`, `obj.pkl`, and `cloud-config.txt` present before execution
  - When stub `apt-get` is invoked
  - Then `user-data.txt`, `obj.pkl`, and `cloud-config.txt` are already absent from `<tmp>/cloud/instances/i-test/`, while `scripts/part-001` was still readable through startup.

- **Scenario 3 (`unit` — `EXIT` trap shreds `scripts/part-001` leaving zero files):**
  - Given either the happy-path run or the `node`-failure run completes
  - When the script exits
  - Then `find <tmp>/cloud/instances/i-test -type f` is empty (zero files remain, including `scripts/part-001`).

- **Scenario 4 (`unit` — non-zero `node` failure emits sanitized `detail=` with zero secret leak):**
  - Given stub `node` writes multi-line stderr containing the synthetic `BS_TOKEN` (including `/` and `+` chars) plus forbidden characters (`$`, `;`, quotes, newlines) exceeding 250 chars and exits non-zero
  - When `part-001` executes
  - Then it exits `1`, emits `stage=benchmark` with `status=failed reason=bundled_runner_nonzero detail=...`, the `detail=` value contains only `[A-Za-z0-9._:=/- ]` with length <= 200, and the synthetic `BS_TOKEN` never appears anywhere in emitted payloads or captured stdout/stderr.

- **Deterministic verification commands:**
  - `bash infra/stage0-cpx32-conformance/main.test.sh` (expects `infra/stage0-cpx32-conformance/main.test.sh: PASS`)
  - `bash scripts/stage0-cpx32-conformance-plan-shape.sh --check-root infra/stage0-cpx32-conformance` (expects `PASS reason=stage0_cpx32_root_verified`)

## References

- Ref #9844 (`spike(S2): runsc host-level supervisor, cgroup scopes, workspace bind performance`)
- Ref #9859 (`spike(S0): three-way comparison - bespoke supervisor vs k3s+agent-sandbox+gVisor vs k3s+agent-sandbox+Kata`)
- Ref #14941 (`Approve up to $5.00 spend for throwaway Hetzner EU test server (Spike S2 Phase B, PR #14923)`)
- Live failure evidence: GitHub Actions `stage0-cpx32-conformance.yml` run `52792276553`
