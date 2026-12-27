# Tasks: Fix Phase-A Deadlock in Inngest Provision Rehearsal Capture

**Branch:** `feat-one-shot-inngest-capture-phase-a-control`
**Plan:** `knowledge-base/project/plans/2026-12-24-fix-inngest-capture-phase-a-control-plan.md`
**Decisions:** `knowledge-base/project/specs/feat-one-shot-inngest-capture-phase-a-control/decision-challenges.md`
**Refs:** `Ref #13777`, `Ref #9175`, `Ref #9963`, Draft PR `#14633`

## Phase 1: RED Tests First (`scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh`)

- [x] 1.1 Update `CTRL_ROW` header comment in `scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh` to state that `inngest-server-probe.service` and `vector.service` exist only in `phase-b` and `post-reboot` (absent by construction in `phase-a`).
- [x] 1.2 Update the `--window "60 MINUTE"` refusal test arm to pass `--mode phase-b` (retaining mode-agnostic floor coverage while aligning intent with `phase-b`).
- [x] 1.3 Remove `"$CTRL_ROW"` from all 5 `phase-a` fixtures (`r-phasea.json`, `r-luksfp.json`, `r-jlembedded.json`, `r-unprefused-fp.json`, `r-since.json`) and add two assertions after `r-phasea.json` PASS using `< <(printf '%s' "$LAST_OUT")`:
  - `! grep -qF "PASS: zero 'Failed to start'"` (CTO Item 1C — no vacuous green `PASS:` on unshipped channel),
  - `grep -qF 'systemd-path control check deferred to phase-b/post-reboot'` (deferral info note present).
- [x] 1.4 Move the `#9963` positive-control & 5-class forgery battery (arms (a), (b), (c)) from `--mode phase-a` to `--mode phase-b` using realistic Phase-B rows (`provision-attempt-start` + `bootstrap-done`).
  - [x] 1.4.1 Add `awk` ordering assertion on arm (b) (`phase-b` control absent) verifying `WAIT: systemd-path control row absent` prints before `PASS: zero 'Failed to start'`.
  - [x] 1.4.2 Harden the `r-ctrlforge.json` Python round-trip guard: pass `"$TMP/r-ctrlforge.json"` and `"$HOST"`; assert outer `json.loads(line)` and `host in o["raw"]` on every line; skip inner `json.loads(o["raw"])` **only** when `o["raw"].startswith("SOLEUR_INNGEST_BOOT_STAGE")` (setting `found_v` when `jl=`, `SOLEUR_SYSTEMD_JOURNALD_CONTROL`, and `\"SYSLOG_IDENTIFIER\":\"systemd\"` match); require `isinstance(inner, dict)` on all non-`BOOT_STAGE` lines, `inner_json_count == 5`, `found_iv`, and `found_v`; wire exit status into `pass`/`fail`.
- [x] 1.5 Flip arm (d) (CTO Item 2B):
  - [x] 1.5.1 Arm (d1): `--mode phase-b --since "$SINCE_B"` with stale pre-`--since` `$CTRL_ROW` (`CTRL_DT` = 20m ago, `SINCE_B` = 10m ago, inside `--window 2 HOUR`) expects `rc=2` (`TRANSIENT`) and `systemd-path control row absent`.
  - [x] 1.5.2 Arm (d2): same fixture invoked as `--mode phase-b` without `--since` (`--window 2 HOUR`) expects `rc=0` (`PASS`) and `systemd-path control row observed` (non-canonical must-PASS path).
- [x] 1.6 Add arm (e) for `post-reboot`: seed `$TMP/r-post-noctrl.json` with post-reboot `stage=bs-token-restaged` at `$NOW` plus a pre-reboot `$CTRL_ROW` (`dt <= REBOOT_BOUND`, inside `--window 2 HOUR`), invoke `--mode post-reboot --since "$PRIOR_DT" --reboot-since "$REBOOT_BOUND"`, and assert:
  - `rc=2` (`TRANSIENT`),
  - `systemd-path control row absent` in `LAST_OUT`,
  - `token-restage anchor re-emitted post-reboot` in `LAST_OUT`,
  - `awk` ordering pin: `WAIT: systemd-path control row absent` precedes `PASS: zero 'Failed to start'`.
- [x] 1.7 Run `bash scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh` and confirm the new/updated arms fail RED against the unmodified script (54 passed, 11 failed).

## Phase 2: Core Implementation (`scripts/followthroughs/inngest-provision-rehearsal-capture.sh`)

- [x] 2.1 Delete `CONTROL_SQL`, `CONTROL_ROWS`, and `fetch_control_rows()` (CTO Item 2B); update the `--window` `< 61` minute floor comment to explain it bounds `--window`-only (no `--since`) reads against the hourly probe cadence.
- [x] 2.2 Update `phase-a)` arm (CTO Item 1C):
  - Remove `fetch_control_rows` and `systemd_path_check "$CONTROL_ROWS"`.
  - Replace `inngest_failed_check "$HOST_ROWS"` with a violation-only check over `count_inngest_failed "$HOST_ROWS"`: emit `viol` when `> 0`, and emit `note "info: zero 'Failed to start' rows observed (systemd-path control check deferred to phase-b/post-reboot; inngest-server-probe + vector.service install during phase-b bootstrap)"` when `0` (never calling `ok`/`PASS:`).
  - Keep `unpointed_refused_check "$HOST_ROWS"`.
  - Add symbol-anchored comment referencing `inngest-bootstrap.sh` (`PROBESCRIPTEOF`, `VECTOREOF`), `inngest-boot-phone-home.sh`, and `ADR-286`.
- [x] 2.3 Update `phase-b)` arm (CTO Item 2B):
  - Replace `fetch_control_rows` + `systemd_path_check "$CONTROL_ROWS"` with `systemd_path_check "$HOST_ROWS"` immediately before `inngest_failed_check "$HOST_ROWS"`.
  - Document why `$HOST_ROWS` (`--since`-bounded) contains the fresh Phase-B control row (emitted before `bootstrap-done`), prevents same-run-id re-run leakage, and relies on `vector.toml` leaving `.dt` to Better Stack ingest time.
- [x] 2.4 Keep `post-reboot)` arm enforcing `systemd_path_check "$POST_ROWS"` immediately before `inngest_failed_check "$POST_ROWS"` and `unpointed_refused_check "$POST_ROWS"`.
- [x] 2.5 Sweep stale comments in `inngest_failed_check` and `count_systemd_path_control` (`"on every phase-b and post-reboot capture"`, symbol anchors only — zero line-number references).

## Phase 3: Anti-Vacuity Floor, Mutation Check & Verification

- [x] 3.1 Run `bash scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh` and set `MIN=65` (immediately adjacent to `if (( passes + fails < MIN ))`) to the exact total `passes + fails` count (65/65, zero slack); confirm zero `<<< 'literal'` here-strings and zero Python tracebacks.
- [x] 3.2 Verify `bash -n scripts/followthroughs/inngest-provision-rehearsal-capture.sh scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh`.
- [x] 3.3 Verify `grep -c '^[[:space:]]*systemd_path_check ' scripts/followthroughs/inngest-provision-rehearsal-capture.sh` prints `2` (matching plan `discoverability_test.expected_output`).
- [x] 3.4 Verify `bash apps/web-platform/infra/inngest-provision-rehearsal.test.sh` passes with 0 failures (97/97).
- [x] 3.5 Verify `python3 plugins/soleur/test/lib/fixture-scan.py --rule relative scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh` prints `SITES=2` (exact match to `plugins/soleur/test/fixture-relative-assert.baseline.txt`), and run `bash plugins/soleur/test/fixture-relative-assert.test.sh` (63/63) + `fixture-dir-operand-assert.test.sh` (71/71).
- [x] 3.6 Exercise the Guard Contract mutation matrix (temporary sandbox copies — never leave mutated tracked files) verifying mutations #1–#7 drive the suite RED (`ALL_MUTANTS_KILLED=true`) and #9 passes.
- [ ] 3.7 Run the affected-shard gate (`scripts/test-all.sh --affected` or `scripts/pre-push-ratchet-lane.sh`) and confirm CI's required `test` check is green on the pushed head.

## Phase 4: Follow-Up Tracking (Pre-Dispatch Blocker for `#13777`)

- [x] 4.1 File GitHub tracking issue `#14638` (`--milestone "Post-MVP / Later"`, referencing `#13777`, `#9175`, `#9962`, `#9963`) for the two latent Phase-B live-rehearsal blockers verified during deepen-plan.
- [ ] 4.2 Ensure PR `#14633` body cites `Ref #13777, Ref #9175, Ref #9963, Ref #14638` (never `Closes #13777`).
