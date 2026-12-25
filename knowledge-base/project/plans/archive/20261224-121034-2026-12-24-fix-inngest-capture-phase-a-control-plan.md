---
title: "fix(inngest): remove impossible Phase-A systemd_path_check deadlock from rehearsal capture"
type: fix
date: 2026-12-24
slug: fix-inngest-capture-phase-a-control
branch: feat-one-shot-inngest-capture-phase-a-control
issue: 13777
priority: p1-high
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# Plan: Fix Phase-A Deadlock in Inngest Provision Rehearsal Capture

## Enhancement Summary

**Deepened on:** 2026-12-24
**Review & deepen panel invoked:** 6 parallel seats (`soleur:product:spec-flow-analyzer`, `soleur:engineering:review:code-simplicity-reviewer`, `soleur:engineering:review:architecture-strategist`, `soleur:engineering:review:observability-coverage-reviewer`, `soleur:engineering:review:test-design-reviewer`, `soleur:engineering:review:security-sentinel`) + binding technical rulings from `soleur:engineering:cto` on 3 forks (recorded in `knowledge-base/project/specs/feat-one-shot-inngest-capture-phase-a-control/decision-challenges.md`).

**Key refinements folded from review + CTO rulings:**

1. **CTO Item 1 (Option 1C — ADR-286 strictness in `phase-a)`):** Keep `count_inngest_failed "$HOST_ROWS"` in `phase-a)` as **violation-only** (`viol` on `> 0`, informational `note` instead of `ok`/`PASS:` on `0`), eliminating any vacuous `PASS: zero 'Failed to start'` on an unshipped journald channel while retaining fail-loud detection and all 7 existing `phase-a` failure/FP tests plus `r-since.json` without churn.
2. **CTO Item 2 (Option 2B — single `--since`-bounded row set in `phase-b)`):** Switch `phase-b)` to `systemd_path_check "$HOST_ROWS"` and delete `CONTROL_SQL` / `fetch_control_rows` — closing a same-run-id re-run cross-attempt leak (within `2 HOUR`), removing one ClickHouse query per poll, and aligning `phase-b)` with `post-reboot)`. Flip `.test.sh` arm (d) to verify a stale pre-`--since` `$CTRL_ROW` does **not** satisfy `phase-b --since`.
3. **CTO Item 3 (Option 3A — strict 2-file scope + pre-dispatch blocker tracking):** Keep this PR strictly confined to `scripts/followthroughs/inngest-provision-rehearsal-capture.{sh,test.sh}` (+ pipeline KB/spec artifacts), correct §Technical Considerations to accurately describe Better Stack ingest-time `dt` coupling, and track two verified latent Phase-B live-rehearsal blockers (`soleur-inngest-tls.service` missing `INNGEST_TLS_KEY`/`INNGEST_TLS_CERT` in `rehearsal.tf` + backfilled Phase-A `Failed to start soleur-inngest-provision.service` colliding with `count_inngest_failed`) as a mandatory follow-up issue before the next live `#13777` dispatch.
4. **Hardened test guards (panel P1s):**
   - `r-ctrlforge.json` Python round-trip guard skips inner JSON parse **only** on `SOLEUR_INNGEST_BOOT_STAGE` lines (never blanket `except JSONDecodeError`), checks `isinstance(inner, dict)`, `inner_json_count == 5`, `host in o["raw"]`, `found_iv`, and `found_v`, and wires exit code into `pass`/`fail`.
   - `post-reboot` arm (e) seeds a **pre-reboot** `$CTRL_ROW` (`dt <= REBOOT_SINCE`, inside `--window 2 HOUR`) alongside post-reboot `stage=bs-token-restaged`, killing both deleting `systemd_path_check` and weakening `"$POST_ROWS"` to a run-window read.
   - Verdict ordering (`WAIT: systemd-path control row absent` precedes `PASS: zero 'Failed to start'`) is explicitly pinned via `awk` in both `phase-b` and `post-reboot` control-absent arms.
   - Every `## Observability` `failure_modes` entry explicitly cites its observability layer (`workflow run log`, `::error::`, `vector`).

## Overview

During live Ubuntu 26.04 forced-race rehearsal run `51547599490` on 2026-12-24 (`soleur-inngest-rehearsal-51547599490`, `iid=182660182`), every real Phase-A assertion passed (no `bootstrap-done`, `provision-unit-armed` observed, 3 distinct `provision-attempt-start` attempts >= 2, NIC-absent failure observed `n=11`, zero `'Failed to start'` journal rows, zero `stage=unpointed_raw_refused` rows). Yet `cap_a` (`--mode phase-a`) timed out after 20 minutes solely on:

```text
WAIT: systemd-path control row absent (SOLEUR_SYSTEMD_JOURNALD_CONTROL tagged SYSLOG_IDENTIFIER=systemd, n=0)
```

PR #10128 (#9963) added `fetch_control_rows` + `systemd_path_check "$CONTROL_ROWS"` to `phase-a` under the false premise that `inngest-server-probe.timer` fires `OnBootSec=90s` during Phase A. In reality, **neither** `inngest-server-probe.{service,timer}` (`inngest-bootstrap.sh`, `PROBESCRIPTEOF` / `systemctl enable --now inngest-server-probe.timer`) **nor** `vector.service` (`inngest-bootstrap.sh`, `VECTOREOF` / `systemctl restart vector.service`) is installed by `cloud-init-inngest.yml`. Both units are installed and started **only** by `inngest-bootstrap.sh` inside the Zot bootstrap container during Phase B (after private NIC attach). During Phase A (NIC absent), `inngest-bootstrap.sh` never runs and all host markers travel over direct-HTTP `inngest-boot-phone-home.sh`.

This plan removes the impossible `systemd_path_check` from `phase-a`, switches `phase-a`'s `'Failed to start'` check to violation-only (no vacuous `PASS:` on an unshipped channel, per ADR-286), binds `phase-b`'s `systemd_path_check` to `--since`-scoped `$HOST_ROWS` (deleting the obsolete `CONTROL_SQL`/`fetch_control_rows` plumbing invented for the refuted Phase-A premise), keeps `post-reboot` enforcing `systemd_path_check "$POST_ROWS"`, updates comments across both files, and hardens `scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh`.

*Spec lacks valid `lane:` (`spec.md` absent on direct one-shot path) — defaulted to `cross-domain` (TR2 fail-closed).*

## Stack Skills

- `soleur:typescript-node` (workspace root contains `tsconfig.json` / `package.json`; edited files are bash-only under `scripts/followthroughs/`)
- `soleur:nextjs-react` (`stack=nextjs; app_dirs=apps/web-platform`; edited files are outside `apps/web-platform`)

## Research Insights

### Premise Validation (Phase 0.6)

All cited issues, PRs, code symbols, and sibling test/doc surfaces were verified against the worktree and GitHub before design:

| Cited artifact | Verified state | Finding |
|---|---|---|
| `#13777` | OPEN | Ubuntu 26.04 cattle host upgrade; live rehearsal run `51547599490` blocked on this Phase-A capture deadlock (`Ref #13777`) |
| `#9175` | CLOSED | Forced-race rehearsal harness origin (`Ref #9175`) |
| `#9963` / PR `#10128` | CLOSED / MERGED (`2026-10-12`) | Introduced `SOLEUR_SYSTEMD_JOURNALD_CONTROL` and `systemd_path_check` in `inngest-provision-rehearsal-capture.sh` (`Ref #9963`) |
| PR `#14633` | OPEN (draft) | Draft PR for this branch (`feat-one-shot-inngest-capture-phase-a-control`) |
| `scripts/followthroughs/inngest-provision-rehearsal-capture.sh` | Present | Calls `fetch_control_rows` + `systemd_path_check "$CONTROL_ROWS"` in both `phase-a` and `phase-b`, and `systemd_path_check "$POST_ROWS"` in `post-reboot`; `CONTROL_SQL` header falsely states `OnBootSec` lands inside `phase-a`'s window |
| `apps/web-platform/infra/cloud-init-inngest.yml` | Verified (`rg 'path: /etc/systemd/system/'`) | Installs 11 unit/timer/drop-in paths (`inngest-cutover-flip.service.d/10-flip-token.conf`, `inngest-luks-open.service`, `inngest-nftables.service`, `soleur-inngest-tls.service`, `soleur-inngest-tls-health.{service,timer}`, `inngest-bs-token-restage.service`, `soleur-inngest-provision.{service,timer}`, `inngest-config-refresh.{service,timer}`). **Neither** `inngest-server-probe.*` nor `vector.service` is present |
| `apps/web-platform/infra/inngest-bootstrap.sh` | Verified (`PROBESCRIPTEOF`, `VECTOREOF`) | Installs and immediately starts `inngest-server-probe.{service,timer}` (`systemctl enable --now inngest-server-probe.timer` + `systemctl start inngest-server-probe.service`) and `vector.service` (`mkdir -p /var/log/journal`, `journalctl --flush`, `systemctl enable/restart vector.service`) during Phase B only — all before `soleur-inngest-provision` emits `bootstrap-done` |
| `apps/web-platform/infra/vector.toml` | Verified (`rg since_now` = 0 hits; `[transforms.tag_journald]`) | No `since_now = true` on any journald source (Vector default `since_now = false`), and `[transforms.tag_journald]` does not set `.dt`, so Better Stack assigns Phase-B ingest time |
| `ADR-286` (`ADR-286-vector-journald-source-admits-by-or-and-the-systemd-path-control.md`) | Verified | Requires path-scoped control (`SOLEUR_SYSTEMD_JOURNALD_CONTROL` + own-field `SYSLOG_IDENTIFIER=systemd`) before emitting a clean zero-`'Failed to start'` verdict; does NOT require Phase-A enforcement before Vector/probe exist |
| `plugins/soleur/test/fixture-relative-assert.baseline.txt` | Verified (`2` sites on `inngest-provision-rehearsal-capture.test.sh`) | Measured via `fixture-scan.py --rule relative`: the 2 sites are inside `rows()` (`: > "$f"` and `printf ... >> "$f"`). Keeping `rows()` untouched and routing all new fixtures through `$TMP/...` preserves `SITES=2` exact equality |
| `apps/web-platform/infra/inngest-provision-rehearsal.test.sh` | Verified (all 391 lines) | Pins `INNGEST_PROVISION_CAPTURE_VERDICT`, `soleur-inngest-rehearsal-`, write-on-PASS ordering, `>= 2` 3-arg `parseDateTime64BestEffort` calls (`host_where` + `POST_ROWS` satisfy this even after deleting `CONTROL_SQL`), and `--mode phase-a/phase-b/post-reboot`. Does NOT pin Phase-A `systemd_path_check` or `CONTROL_SQL` |
| `knowledge-base/engineering/operations/runbooks/inngest-provision-rehearsal.md` | Verified (all 243 lines) | Does NOT mention `systemd_path_check` or claim the probe runs in Phase A |
| `apps/web-platform/infra/journald-config.test.sh` | Verified | Pins `inngest-bootstrap.sh` emit (`SOLEUR_SYSTEMD_JOURNALD_CONTROL`, `-t systemd`, `-p err`) and `vector.toml` (`systemd` excluded from Source 4). Does NOT reference the capture script |
| `apps/web-platform/infra/inngest-provision-rehearsal/rehearsal.tf` | Verified (deepen-plan discovery) | Seeds 6 Doppler secrets and omits `INNGEST_TLS_KEY`/`INNGEST_TLS_CERT` while `cloud-init-inngest.yml` arms `soleur-inngest-tls.service` (`RestartSec=15`) — latent Phase-B live-rehearsal blocker tracked as follow-up (CTO Item 3, Option 3A) |
| Collision pre-check (`collision-precheck.sh` on `13777`, `9175`, `9963`) | `prs=none` | No open conflicting PRs; foreign `test-all.sh` processes exist only in unrelated sibling worktrees (`feat-one-shot-14278-parity-suite-timeout`, `feat-one-shot-13221-faster-suite-selection`, `feat-agent-model-relay`) |

### Property List (Phase 0.6b)

- **P1 (Phase-A unblocked & ADR-286 honest):** `scripts/followthroughs/inngest-provision-rehearsal-capture.sh --mode phase-a` exits `0` (`PASS`) when all real Phase-A markers hold (`provision-unit-armed`, `>= 2` distinct `provision-attempt-start`, `>= 1` NIC-absent failure, zero `bootstrap-done`, zero `'Failed to start'`, zero `stage=unpointed_raw_refused`) with **zero** `SOLEUR_SYSTEMD_JOURNALD_CONTROL` rows present — and emits an informational deferral `note` rather than a vacuous `PASS: zero 'Failed to start'` verdict while still failing (`viol` -> `rc=1`) if any `'Failed to start'` row is present.
- **P2 (ADR-286 preserved & re-run isolated in Phase B and post-reboot):** `--mode phase-b` (`systemd_path_check "$HOST_ROWS"`) and `--mode post-reboot` (`systemd_path_check "$POST_ROWS"`) enforce `systemd_path_check` **before** `inngest_failed_check` over their respective `--since` / `--reboot-since` bounded row sets, returning `TRANSIENT (2)` with `WAIT: systemd-path control row absent` whenever the control row is missing, stale (pre-`--since` / pre-`--reboot-since`), or forged (all 5 non-`systemd` forgery classes rejected by `jq` own-field `SYSLOG_IDENTIFIER == "systemd"`).
- **P3 (Test & ratchet fidelity):** `scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh` pins P1 and P2 across all three modes (including verdict ordering, pre-boundary stale-control rejection in both `phase-b` and `post-reboot`, and strict `r-ctrlforge.json` Python round-trip verification wired to `pass`/`fail`), keeps `fixture-relative-assert` live sites at exact baseline `2`, and sets its anti-vacuity `MIN` floor to the exact executed assertion count (zero slack).
- **P4 (Accurate operational comments):** Comments in `inngest-provision-rehearsal-capture.sh` and `inngest-provision-rehearsal-capture.test.sh` state the true lifecycle (`inngest-server-probe.{service,timer}` and `vector.service` install in Phase B via `inngest-bootstrap.sh`, not Phase A) using symbol anchors rather than volatile line numbers.

### Cut List (Phase 0.6b + CTO Rulings)

| Cut mechanism | Property it would buy | Why cut / what already covers it |
|---|---|---|
| Pre-installing `inngest-server-probe` + `vector.service` in `cloud-init-inngest.yml` for Phase A | Make `SOLEUR_SYSTEMD_JOURNALD_CONTROL` exist during Phase A | Bloats `cloud-init` user_data and adds binary/Doppler dependencies to NIC-absent boot solely to satisfy an artificial check; Phase B's `inngest-bootstrap.sh` already installs and starts both |
| `CONTROL_SQL` / `fetch_control_rows` separate run-window query in `phase-b` (CTO Item 2, Option 2B) | Read control rows across `--window` ignoring `--since` | Invented solely on the refuted Phase-A `OnBootSec` premise; creates a same-run-id re-run cross-attempt leak (Attempt 1's control row vouches for Attempt 2) and wastes 1 ClickHouse query per poll; `inngest-bootstrap.sh` always fires the probe + starts Vector AFTER `phase-b-since.txt` and BEFORE `bootstrap-done`, so `$HOST_ROWS` already contains it (and no-`--since` invocations already use `--window` via `host_where`) |
| Deleting `count_inngest_failed` completely from `phase-a` (CTO Item 1, Option 1C) | Remove failure scan from `phase-a` | Violation-only `count_inngest_failed` in `phase-a` upholds ADR-286 equally (zero `PASS:` emitted) while preserving fail-loud detection of leaked rows and all 8 existing `phase-a` failure/FP/`--since` tests |
| Widening this PR into `rehearsal.tf` / `count_inngest_failed` regex for latent Phase-B `soleur-inngest-{tls,provision}.service` blockers (CTO Item 3, Option 3A) | Unblock Phase B in the same PR | Touches Terraform state, plan-shape guards, and `#9962` detector semantics — tracked as a dedicated pre-dispatch follow-up issue before running live `#13777` |
| Editing `inngest-provision-rehearsal.test.sh`, `fixture-relative-assert.baseline.txt`, `runbooks/inngest-provision-rehearsal.md`, or `ADR-286` | Keep sibling files aligned | Verified none pin Phase-A `systemd_path_check` or `CONTROL_SQL`, and `fixture-relative-assert` stays at exact baseline `2` when `rows()` is untouched |

### Relevant Files & Institutional Learnings

- `scripts/followthroughs/inngest-provision-rehearsal-capture.sh` — primary script under fix (`inngest_failed_check`, `count_inngest_failed`, `systemd_path_check`, `count_systemd_path_control`, `--window` floor comment, `phase-a`/`phase-b`/`post-reboot` case arms; deletion of `CONTROL_SQL` and `fetch_control_rows`).
- `scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh` — primary unit suite (`CTRL_ROW`, `phase-a`/`phase-b`/`post-reboot` fixtures, `#9963` positive-control & forgery arms, `r-ctrlforge.json` Python round-trip guard, verdict ordering assertions, `MIN` floor).
- Learning `knowledge-base/project/learnings/workflow-issues/2026-10-12-a-text-grep-over-a-grammar-is-never-closed.md`:
  - Never ship a hand-escaped fixture without a working Python `json.loads` round-trip guard wired into `pass`/`fail`.
  - Floor `MIN` must sit immediately adjacent to the `if` as the LAST statement before results, exact count with zero slack.
- Learning `knowledge-base/project/learnings/bug-fixes/2026-10-11-conditioning-a-unit-also-conditions-every-detector-wired-to-its-failures.md`:
  - `<<< 'literal'` here-strings are banned inside `*.test.sh` (use `< <(printf '%s' "$LAST_OUT")`).
  - Exact floors with zero slack.
- Learning `knowledge-base/project/learnings/workflow-patterns/2026-10-08-stub-fidelity-masked-format-jsoneachrow.md`:
  - Keep `bs-stub.py` faithful to ClickHouse SQL bounds (`--since` vs `--window`).

## Hypotheses (Network-Outage Checklist — Phase 1.4 / Deepen 4.5)

Triggered by the keyword `timeout` ("Phase A timed out after 20 min"). Layers verified in L3 -> L7 order using live run `51547599490` telemetry:

1. **L3 — Firewall allow-list:** Verified non-causal (opt-out with artifact) — rehearsal host `soleur-inngest-rehearsal-51547599490` (`iid=182660182`) successfully reached Better Stack HTTPS ingest and delivered 11+ phone-home rows during Phase A; GitHub Actions runner reached Better Stack ClickHouse Query API with a live source anchor (`ANCHOR_N > 0`) and read the host's rows cleanly.
2. **L3 — DNS / routing:** Verified non-causal (opt-out with artifact) — same live run `51547599490` resolved Better Stack ingest (from host) and Better Stack ClickHouse Query API (from runner) with zero transport faults (`TRANSIENT` came from `want`, not query failure).
3. **L7 — TLS / proxy layer:** Verified non-causal (opt-out with artifact) — Better Stack HTTPS POST ingest and ClickHouse query responses succeeded over TLS on every poll iteration.
4. **L7 — Application / unit lifecycle layer (confirmed root cause):** Confirmed by code inspection of `cloud-init-inngest.yml` (11 units installed; neither `inngest-server-probe.*` nor `vector.service` present) and `inngest-bootstrap.sh` (`PROBESCRIPTEOF` + `VECTOREOF` run only inside the Zot bootstrap container during Phase B after NIC attach). `systemd_path_check` in `phase-a` therefore waits unconditionally on a control row that is structurally unemittable and unshippable in Phase A.

## Problem Statement / Motivation

Rehearsal runs on `inngest-provision-rehearsal.yml` (blocking Ubuntu 26.04 rehearsal verification under `#13777`) cannot pass Phase A. Every real Phase-A condition passes in minutes, but `inngest-provision-rehearsal-capture.sh --mode phase-a` polls for 20 minutes waiting on `SOLEUR_SYSTEMD_JOURNALD_CONTROL` (`SYSLOG_IDENTIFIER=systemd`) and then aborts the rehearsal before Phase B can attach the private NIC.

## Proposed Solution

### 1. `scripts/followthroughs/inngest-provision-rehearsal-capture.sh`

- **Delete `CONTROL_SQL` and `fetch_control_rows()` (CTO Item 2, Option 2B):**
  - Remove `CONTROL_SQL`, `CONTROL_ROWS`, and `fetch_control_rows()` completely.
  - Keep the `--window` `< 61` minute floor (`_win_min < 61`) for manual `--window`-only (no `--since`) captures, updating its comment to note it bounds `--window`-only reads against the hourly `OnUnitActiveSec=1h` + `AccuracySec=1min` control cadence rather than a separate run-window control query.
- **Update `phase-a)` arm (CTO Item 1, Option 1C):**
  - Do NOT call `systemd_path_check` in `phase-a)`.
  - Replace `inngest_failed_check "$HOST_ROWS"` with a **violation-only** helper (e.g., `inngest_failed_check_phase_a "$HOST_ROWS"` or an inline violation-only check using `count_inngest_failed "$HOST_ROWS"`): if `n_inngest_failed > 0`, call `viol ...`; if `0`, emit `note "info: zero 'Failed to start' rows observed (systemd-path control check deferred to phase-b/post-reboot; inngest-server-probe + vector.service install during phase-b bootstrap)"` — **never** calling `ok`/`PASS:` on an unshipped journald channel (strict ADR-286 Decision §2 compliance).
  - Keep `unpointed_refused_check "$HOST_ROWS"` unchanged.
  - Add a symbol-anchored comment citing `inngest-bootstrap.sh` (`PROBESCRIPTEOF`, `VECTOREOF`), `inngest-boot-phone-home.sh`, and `ADR-286`.
- **Update `phase-b)` arm (CTO Item 2, Option 2B):**
  - Replace `fetch_control_rows` + `systemd_path_check "$CONTROL_ROWS"` with `systemd_path_check "$HOST_ROWS"`, keeping it immediately **before** `inngest_failed_check "$HOST_ROWS"` (preserving the `#9963` ordering invariant where `WAIT:` on an unproven systemd channel precedes and dominates the zero-failed note).
  - Add a concise comment noting that `inngest-bootstrap.sh` starts `inngest-server-probe.service` and `vector.service` strictly after `phase-b-since.txt` and before `bootstrap-done`, so `$HOST_ROWS` (`--since`-bounded) contains the fresh control row while excluding any prior re-run attempt's control row.
- **Keep `post-reboot)` arm unchanged:**
  - `systemd_path_check "$POST_ROWS"` remains immediately before `inngest_failed_check "$POST_ROWS"` and `unpointed_refused_check "$POST_ROWS"`.
- **Correct stale comments** (symbol anchors only, no volatile line numbers):
  - `inngest_failed_check` / `count_inngest_failed` header comment: clarify `systemd_path_check` attests the delivery path is live in `phase-b` and `post-reboot` (the two modes where `inngest-server-probe` and `vector.service` exist).
  - `count_systemd_path_control` header comment: update `"reads as a green zero on every capture"` -> `"reads as a green zero on every phase-b and post-reboot capture"`.

### 2. `scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh`

- **Update `CTRL_ROW` header comment:** state that `CTRL_ROW` is emitted by `inngest-server-probe.service` and shipped by `vector.service` in `phase-b` and `post-reboot` only (absent by construction in `phase-a`).
- **Update `--window "60 MINUTE"` refusal test label/mode:** pass `--mode phase-b` (retaining mode-agnostic validation while aligning test intent with `phase-b`'s control read).
- **Make all `phase-a` fixtures faithful to live Phase-A reality (zero `CTRL_ROW`):**
  - Remove `"$CTRL_ROW"` from `r-phasea.json`, `r-luksfp.json`, `r-jlembedded.json`, `r-unprefused-fp.json`, and `r-since.json`.
  - After `r-phasea.json` PASS (`rc=0`), add two explicit assertions on `< <(printf '%s' "$LAST_OUT")`:
    1. `! grep -qF "PASS: zero 'Failed to start'"` — proves CTO Item 1C (no vacuous green `PASS:` on an unshipped journald channel in `phase-a`, preventing regression back to `inngest_failed_check`).
    2. `grep -qF 'systemd-path control check deferred to phase-b/post-reboot'` — proves the deferral info note is emitted.
- **Move the `#9963` positive-control & 5-class forgery battery (arms (a), (b), (c)) from `--mode phase-a` to `--mode phase-b`:**
  - Update `r-ctrlpresent.json`, `r-noctrl.json`, and `r-ctrlforge.json` to realistic Phase-B rows (`stage=provision-attempt-start detail=attempt=3 iid=abc123`, `stage=bootstrap-done detail=attempt=4 iid=abc123`).
  - In arm (b) (`phase-b` control absent -> `rc=2`), add an `awk` ordering assertion on `< <(printf '%s\n' "$LAST_OUT")` pinning that `WAIT: systemd-path control row absent` prints on a line **before** `PASS: zero 'Failed to start'`.
  - **Fix and harden the `r-ctrlforge.json` Python round-trip guard** (panel concurring P1):
    - Pass both `"$TMP/r-ctrlforge.json"` and `"$HOST"` to `python3`.
    - For every line: decode outer `o = json.loads(line)` unconditionally and assert `host in o["raw"]`.
    - If `o["raw"].startswith("SOLEUR_INNGEST_BOOT_STAGE")`: check whether it is row (v) (contains `jl=`, `SOLEUR_SYSTEMD_JOURNALD_CONTROL`, and `"SYSLOG_IDENTIFIER":"systemd"` -> `found_v = True`) and `continue`.
    - Otherwise (NO blanket `except json.JSONDecodeError`): decode `inner = json.loads(o["raw"])`, assert `isinstance(inner, dict)`, increment `inner_json_count`, and check row (iv) (`inner.get("SYSLOG_IDENTIFIER") == "doppler"` and `"verbatim fragment" in inner.get("message", "")` and `'"SYSLOG_IDENTIFIER":"systemd"' in inner["message"]` -> `found_iv = True`).
    - Assert `inner_json_count == 5`, `found_iv`, and `found_v`.
    - Wire exit status via `if python3 - "$TMP/r-ctrlforge.json" "$HOST" <<'PYEOF' ... PYEOF; then pass ...; else fail ...; fi` so a failure can never be swallowed under `set -uo pipefail`.
- **Flip arm (d) (`phase-b` `--since` isolation, per CTO Item 2B):**
  - Keep `r-phaseb-ctrl.json` with `bootstrap-done` at `$NOW` and a stale `$CTRL_ROW` at `CTRL_DT` (20 minutes ago, older than `SINCE_B` 10 minutes ago, inside `--window 2 HOUR`).
  - Assert `--mode phase-b --since "$SINCE_B"` exits **`2` (`TRANSIENT`)** and prints `systemd-path control row absent` (proving a stale pre-`--since` control row from a prior attempt cannot satisfy `phase-b --since`!).
  - Add paired arm (d2): same fixture with `--mode phase-b` (omitting `--since`, using `--window 2 HOUR`) exits **`0` (`PASS`)** and prints `systemd-path control row observed` (proving `--window`-only captures still observe control rows within `--window`), OR a fresh post-`--since` `$CTRL_ROW` with `--since "$SINCE_B"` exits **`0` (`PASS`)** (let's include BOTH: `--since "$SINCE_B"` with stale `$CTRL_ROW` -> `2`, and `--window 2 HOUR` without `--since` -> `0`, which exercises the non-canonical must-PASS path without a duplicate fixture!).
- **Add arm (e) (`post-reboot` control-absent & pre-reboot stale-control isolation):**
  - Seed `$TMP/r-post-noctrl.json` with post-reboot `stage=bs-token-restaged` at `$NOW` **plus** a pre-reboot `$CTRL_ROW` at `CTRL_DT` (20 minutes ago, older than `REBOOT_BOUND` 10 minutes ago, inside `--window 2 HOUR`).
  - Run `--mode post-reboot --since "$PRIOR_DT" --reboot-since "$REBOOT_BOUND"` -> assert:
    1. `rc=2` (`TRANSIENT`) + `INNGEST_PROVISION_CAPTURE_VERDICT=2`,
    2. `LAST_OUT` contains `systemd-path control row absent`,
    3. `LAST_OUT` contains `token-restage anchor re-emitted post-reboot` (proves `rc=2` came solely from the missing post-reboot control, not a missing restage anchor),
    4. `awk` ordering pin: `WAIT: systemd-path control row absent` precedes `PASS: zero 'Failed to start'`.
- **Preserve `fixture-relative-assert` baseline (`SITES=2`) and set exact anti-vacuity `MIN` floor:**
  - Keep `rows()` untouched and route all temp files strictly under `"$TMP/..."` so `python3 plugins/soleur/test/lib/fixture-scan.py --rule relative scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh` continues to report `SITES=2`.
  - Use `< <(printf '%s' "$LAST_OUT")` everywhere (zero `<<< 'literal'` here-strings).
  - Re-derive `MIN=` (immediately adjacent to `if (( passes + fails < MIN ))`) to the exact observed total assertion count (zero slack).

## Files to Edit

- `scripts/followthroughs/inngest-provision-rehearsal-capture.sh` — remove `CONTROL_SQL` / `fetch_control_rows`; remove `systemd_path_check` from `phase-a` and make `phase-a`'s `'Failed to start'` check violation-only (emitting deferral `note` on `0`); bind `phase-b` `systemd_path_check` to `"$HOST_ROWS"`; keep `post-reboot` `systemd_path_check "$POST_ROWS"`; update stale comments.
- `scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh` — remove `$CTRL_ROW` from all 5 `phase-a` fixtures; pin absence of `PASS: zero 'Failed to start'` and presence of deferral `note` on `phase-a` PASS; move `#9963` arms (a)–(c) to `phase-b`; harden `r-ctrlforge.json` Python round-trip guard and wire `pass`/`fail`; flip arm (d) to pin `--since` stale-control rejection + `--window` must-PASS; add arm (e) `post-reboot` pre-reboot-control rejection + ordering pins on arms (b) and (e); update `--window "60 MINUTE"` arm and comments; update exact `MIN` floor.

## Files to Create

None (excluding planning/spec artifacts under `knowledge-base/project/`).

## Open Code-Review Overlap

None — `gh issue list --label code-review --state open --limit 200` returned zero issues naming `inngest-provision-rehearsal-capture`, `inngest-provision-rehearsal.md`, or `ADR-286` (verified 2026-12-24).

## Technical Considerations

- **ADR-286 invariant preservation:** ADR-286 Decision §2 forbids emitting a clean zero-`'Failed to start'` verdict on an unproven `SYSLOG_IDENTIFIER=systemd` channel. By making `phase-a)` violation-only (never printing `PASS: zero 'Failed to start'`) and binding `phase-b)` (`$HOST_ROWS`) and `post-reboot)` (`$POST_ROWS`) to `systemd_path_check` ahead of `inngest_failed_check`, every `PASS: zero 'Failed to start'` verdict rides a proven, attempt-isolated systemd delivery channel.
- **Better Stack ingest-time `dt` coupling (documented accurately):** `apps/web-platform/infra/vector.toml` (`[sources.inngest_journald]`) does not set `since_now = true`, and `[transforms.tag_journald]` leaves `.dt` unset, so Better Stack stamps `dt` at Phase-B ingest time when `vector.service` flushes `/var/log/journal`. Note this coupling explicitly in comments: if a future `vector.toml` edit ever maps `.dt = del(.timestamp)`, pre-`phase-b-since` journald rows would backdate outside `phase-b`'s `HOST_ROWS` (`--since phase-b-since.txt`), while fresh Phase-B probe/control rows (emitted after `phase-b-since.txt`) still land inside `HOST_ROWS`.
- **No workflow or Terraform changes:** `.github/workflows/inngest-provision-rehearsal.yml` and `apps/web-platform/infra/inngest-provision-rehearsal.test.sh` need no edits (verified `parseDateTime64BestEffort` count remains `2` in `host_where` and `POST_ROWS` after deleting `CONTROL_SQL`).
- **Ratchet & shell hygiene:** Keep `fixture-relative-assert` at `SITES=2` (exact match to `plugins/soleur/test/fixture-relative-assert.baseline.txt`); zero `<<< 'literal'` here-strings inside `*.test.sh`; symbol anchors only in comments.
- **NFR register assessment:** No user-facing latency, availability, security boundary, or data-store NFR is altered; the change strictly repairs an internal throwaway-host rehearsal evidence script.

## Non-Goals & Deferred Follow-Ups (Pre-Dispatch Blockers for Live `#13777` Rehearsal)

Per **CTO Item 3 (Option 3A)**, this PR stays strictly scoped to the Phase-A capture deadlock (`scripts/followthroughs/inngest-provision-rehearsal-capture.{sh,test.sh}`). Merging this PR unblocks `cap_a`, **not** an end-to-end green live `#13777` Ubuntu 26.04 rehearsal. Deepen-plan verified two latent Phase-B live-rehearsal blockers that MUST be filed as a tracking GitHub issue (with `--milestone`, linked `Ref #13777`) during `soleur:work` / `soleur:ship` and resolved before spending the next live rehearsal host:

1. **`soleur-inngest-tls.service` missing secrets in `rehearsal.tf`:** `apps/web-platform/infra/cloud-init-inngest.yml` unconditionally enables `soleur-inngest-tls.service` (`ExecStartPre=+/usr/local/bin/soleur-inngest-tls fetch`, `RestartSec=15`), which reads `INNGEST_TLS_KEY` and `INNGEST_TLS_CERT` from `DOPPLER_CONFIG=rehearsal_<runid>`, while `apps/web-platform/infra/inngest-provision-rehearsal/rehearsal.tf` seeds only 6 secrets and omits both TLS secrets. Once Vector starts in Phase B, `Failed to start soleur-inngest-tls.service` (`PRIORITY=3`, `SYSLOG_IDENTIFIER=systemd`) will match `count_inngest_failed` and fail `cap_b` and `cap_c` (`rc=1`).
2. **Intentional Phase-A `soleur-inngest-provision.service` retries colliding with `count_inngest_failed` on Phase-B journal backfill:** `soleur-inngest-provision.service` (`Type=oneshot`, `Restart=on-failure`) intentionally exits `1` on NIC-absent during Phase A (and any retry finishing after `phase-b-since.txt`), logging `Failed to start soleur-inngest-provision.service`. Under Better Stack ingest-time `dt`, Phase-B Vector backfill ships those Phase-A rows with `dt > phase-b-since.txt`, colliding with `count_inngest_failed`'s `Failed to start (inngest|vector|soleur-inngest)` regex in `cap_b`.
3. **Pre-existing capture script hardening (low-priority, out of scope):** Anchoring `EVIDENCE_URL` end-of-string (newline defense), pinning `LC_ALL=C`, and moving `SYSLOG_IDENTIFIER == "systemd"` equality inside `jq` (`select(. == "systemd")`) in `count_systemd_path_control`.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing user-facing — this script is an internal CI evidence capture tool for throwaway Hetzner rehearsal hosts (`soleur-inngest-rehearsal-<run-id>`), never invoked on user traffic or production schedulers. The worst broken outcome is `inngest-provision-rehearsal.yml` stalling on Phase A (today's bug) or accepting a Phase-B/post-reboot zero-failure verdict on an unproven systemd log channel.
- **If this leaks, the user's [data / workflow / money] is exposed via:** no user-data or credential path is altered — host-name validation (`^soleur-inngest-rehearsal-[A-Za-z0-9._-]+$`), xtrace refusal, and Better Stack query read-only scoping remain untouched.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** purely internal rehearsal-capture script and its unit test (`scripts/followthroughs/`); touches no user-facing surface, no production host config, no user data, and no credential flow.

## Observability

```yaml
liveness_signal:
  what: SOLEUR_SYSTEMD_JOURNALD_CONTROL journald row (SYSLOG_IDENTIFIER=systemd, PRIORITY=3) verified by systemd_path_check in phase-b (HOST_ROWS) and post-reboot (POST_ROWS); Phase-A liveness verified by direct-HTTP phone-home markers (provision-unit-armed, >=2 distinct provision-attempt-start, NIC-absent marker)
  cadence: per rehearsal dispatch (inngest-provision-rehearsal.yml workflow_dispatch); probe emits immediately on Phase-B bootstrap and hourly/OnBootSec=90s thereafter
  alert_target: GitHub Actions workflow run log (cap_a / cap_b / cap_c ::error:: step exit) and uploaded capture-logs/ artifact
  configured_in: scripts/followthroughs/inngest-provision-rehearsal-capture.sh (phase-a, phase-b, post-reboot arms) invoked by .github/workflows/inngest-provision-rehearsal.yml

error_reporting:
  destination: GitHub Actions workflow run log + uploaded capture-logs/capture-{a,b,c}.log artifact (no Sentry on throwaway rehearsal hosts by design — sentry_dsn="")
  fail_loud: terminal sentinel INNGEST_PROVISION_CAPTURE_VERDICT=<0|1|2|64|78> printed via EXIT trap, plus explicit PASS:/WAIT:/VIOLATION: lines per check

failure_modes:
  - mode: systemd_path_check re-introduced into phase-a (regression of #13777 deadlock) or phase-a emits vacuous PASS for zero Failed to start
    detection: inngest-provision-rehearsal-capture.test.sh phase-a no-control PASS arm + negative PASS-line pin fail in CI workflow run log; live cap_a times out with WAIT systemd-path control row absent
    alert_route: CI workflow run log (test failure) and live rehearsal workflow run log (cap_a ::error:: timeout)
  - mode: systemd_path_check dropped from phase-b or post-reboot, or weakened to accept stale pre-boundary control rows (regression of ADR-286 / #9963)
    detection: inngest-provision-rehearsal-capture.test.sh phase-b control-absent + 5-class forgery + stale-since arms and post-reboot stale-control arm fail in CI workflow run log
    alert_route: CI workflow run log (test failure); runtime systemd channel guarded via vector journald shipper + cap_b/cap_c ::error:: in workflow run log
  - mode: vector.service or inngest-server-probe.service fails to ship SOLEUR_SYSTEMD_JOURNALD_CONTROL during live phase-b or post-reboot
    detection: vector journald shipper produces zero matching rows in Better Stack source 2457081, causing systemd_path_check to hold TRANSIENT (rc=2) with WAIT systemd-path control row absent until cap_b/cap_c poll deadline
    alert_route: live rehearsal workflow run log (cap_b / cap_c ::error:: deadline failure + uploaded capture-logs/ artifact)
  - mode: r-ctrlforge.json fixture malformed so forgery test passes vacuously on JSON parse error
    detection: hardened Python round-trip guard in inngest-provision-rehearsal-capture.test.sh wired to pass/fail asserts outer JSONEachRow validity, inner_json_count == 5, host match, row (iv), and row (v)
    alert_route: CI workflow run log (test failure)

logs:
  where: Better Stack Logs source 2457081 (host-scoped rehearsal rows via vector journald shipper and direct-HTTP phone-home) and GitHub Actions workflow artifact inngest-provision-rehearsal-evidence-<run_id>-<attempt> (capture-logs/)
  retention: Better Stack source retention + 90-day GitHub Actions artifact retention

discoverability_test:
  command: grep -c '^[[:space:]]*systemd_path_check ' scripts/followthroughs/inngest-provision-rehearsal-capture.sh
  expected_output: "2"
```

## Guard Contract

### Guard 1 — Rehearsal capture mode-scoped systemd-path control gate

**Property.** `systemd_path_check` is never invoked in `phase-a` (where `count_inngest_failed` is violation-only and never emits `PASS: zero 'Failed to start'`), and is always invoked before `inngest_failed_check` in `phase-b` (over `--since`-bounded `HOST_ROWS`) and `post-reboot` (over `--reboot-since`-bounded `POST_ROWS`) using own-field `SYSLOG_IDENTIFIER == "systemd"` matching.

**Assembly.** The single mode dispatch `case "$MODE" in phase-a|phase-b|post-reboot` in `scripts/followthroughs/inngest-provision-rehearsal-capture.sh`, its two host-scoped row queries (`HOST_SQL` via `host_where` for `phase-a`/`phase-b` and `POST_ROWS` via `--reboot-since` for `post-reboot`), the helper chain `systemd_path_check` -> `count_systemd_path_control` + `inngest_failed_check` / `count_inngest_failed`, and the test harness `scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh` (exercising all three modes through the `BETTERSTACK_QUERY_SH` SQL-faithful stub `bs-stub.py` with an exact-count anti-vacuity `MIN` floor).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Re-add `systemd_path_check "$HOST_ROWS"` to `phase-a)` in `inngest-provision-rehearsal-capture.sh` | RED — all 5 `phase-a` PASS arms (carrying zero `CTRL_ROW`) exit `2` instead of `0` |
| 2 | Replace `phase-a)`'s violation-only `'Failed to start'` check with `inngest_failed_check "$HOST_ROWS"` (emitting `PASS: zero 'Failed to start'`) | RED — `phase-a` PASS negative assertion on `PASS: zero 'Failed to start'` fails |
| 3 | Remove `systemd_path_check "$HOST_ROWS"` from `phase-b)` | RED — `phase-b` control-absent arm (b), 5-class forgery arm (c), and stale-`--since` arm (d1) all exit `0` instead of `2` |
| 4 | Widen `phase-b)` `systemd_path_check` from `--since`-bounded `$HOST_ROWS` back to a `--window`-only query | RED — `phase-b` stale pre-`--since` control arm (d1) exits `0` instead of `2` |
| 5 | Remove `systemd_path_check "$POST_ROWS"` from `post-reboot)` OR widen it from `$POST_ROWS` to `$HOST_ROWS` / run-window | RED — `post-reboot` arm (e) (seeded with a pre-reboot `$CTRL_ROW` inside `--window` + `--since`) exits `0` instead of `2` (second enforced mode after `phase-b`) |
| 6 | Reorder `inngest_failed_check` ahead of `systemd_path_check` in `phase-b)` or `post-reboot)` | RED — `awk` ordering pins in arm (b) (`phase-b`) and arm (e) (`post-reboot`) fail |
| 7 | Weaken `count_systemd_path_control` from `jq` own-field `SYSLOG_IDENTIFIER` extraction to text grep | RED — `phase-b` contaminated forgery arm (`r-ctrlforge.json`, verified by hardened Python round-trip guard for all 5 JSON forgery rows + `BOOT_STAGE` row v) exits `0` instead of `2` |
| 8 | Harness dispatch-kill: delete or comment out control arms or `post-reboot` arm in `inngest-provision-rehearsal-capture.test.sh` without lowering `MIN` | RED — anti-vacuity floor `passes + fails < MIN` aborts with exit `1` |
| 9 | Harness must-PASS non-canonical input: `phase-b` invoked without `--since` (`--window 2 HOUR`) observes a `$CTRL_ROW` stamped 20 minutes ago alongside non-canonical retry exit rows | PASS — proves `--window`-only capture mode works for non-canonical retry timings |

**Anchor.** The live rehearsal workflow `.github/workflows/inngest-provision-rehearsal.yml` runs all three modes end-to-end against real Better Stack ClickHouse data on a throwaway Hetzner host; `apps/web-platform/infra/inngest-provision-rehearsal.test.sh` independently pins capture contract invariants (`INNGEST_PROVISION_CAPTURE_VERDICT`, write-on-PASS ordering, `>= 2` 3-arg `parseDateTime64BestEffort` calls), and `plugins/soleur/test/fixture-relative-assert.test.sh` pins exact `SITES=2` against the merge-base baseline.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Fix Phase-A deadlock in scripts/followthroughs/inngest-provision-rehearsal-capture.sh (remove impossible systemd_path_check from phase-a where neither inngest-server-probe.service nor vector.service exists yet" | Proposed Solution §1 / `Files to Edit`: `scripts/followthroughs/inngest-provision-rehearsal-capture.sh` (`phase-a)` arm) / AC1 | mapped |
| 2 | "keep systemd_path_check enforced in phase-b and post-reboot" | Proposed Solution §1 / `phase-b)` (`$HOST_ROWS`) and `post-reboot)` (`$POST_ROWS`) arms / AC2 | mapped |
| 3 | "update scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh and comments" | Proposed Solution §1–§2 / `Files to Edit`: both `.sh` and `.test.sh` / AC3, AC4, AC5 | mapped |
| 4 | "Also check if any other files or tests (e.g. plugins/soleur/test/fixture-relative-assert.baseline.txt, apps/web-platform/infra/inngest-provision-rehearsal.test.sh, knowledge-base/engineering/operations/runbooks/inngest-provision-rehearsal.md) pin the Phase-A systemd_path_check behavior!" | Research Insights §Premise Validation (all 3 + `ADR-286` + `journald-config.test.sh` + `rehearsal.tf` audited; none pin Phase-A `systemd_path_check`, `fixture-relative-assert` baseline preserved at `2`) / AC6 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Remove `systemd_path_check` from `phase-a)` and make `phase-a)` `'Failed to start'` check violation-only (CTO Item 1C) | "remove impossible systemd_path_check from phase-a where neither inngest-server-probe.service nor vector.service exists yet" | asked (ADR-286 violation-only refinement ruled by CTO Item 1C) |
| Keep `systemd_path_check` in `phase-b)` (bound to `$HOST_ROWS`, deleting obsolete `CONTROL_SQL`/`fetch_control_rows`, CTO Item 2B) and `post-reboot)` (`$POST_ROWS`) | "keep systemd_path_check enforced in phase-b and post-reboot" | asked (`$HOST_ROWS` tightening ruled by CTO Item 2B to close same-run-id re-run ADR-286 leak) |
| Update comments in `inngest-provision-rehearsal-capture.sh` and `.test.sh` | "update scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh and comments" | asked |
| Remove `$CTRL_ROW` from `phase-a` fixtures, add `phase-a` deferral/no-PASS pins, move `#9963` battery to `phase-b`, flip arm (d), add arm (e) `post-reboot` pre-reboot-control arm + ordering pins | "keep systemd_path_check enforced in phase-b and post-reboot; update scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh" | asked |
| Fix silent Python traceback in `r-ctrlforge.json` round-trip guard (explicit `SOLEUR_INNGEST_BOOT_STAGE` skip, `inner_json_count == 5`, `found_iv`, `found_v`, wired `pass`/`fail`) | — | inferred — justification: moving `r-ctrlforge.json` to `phase-b` directly edits that block; its existing `json.loads(o["raw"])` crashes on line 1 non-JSON `BOOT_STAGE` rows and was silently swallowed, leaving the forgery fixture's structure unverified |
| Re-derive exact `MIN` floor and preserve `fixture-relative-assert` `SITES=2` | — | inferred — justification: mandatory repo anti-vacuity (ADR-193) and `fixture-relative-assert.test.sh` exact-equality CI gates |
| File follow-up issue for latent Phase-B live blockers (`soleur-inngest-tls.service` secrets + `soleur-inngest-provision.service` backfill collision) | — | inferred — justification: CTO Item 3A deferral tracking (`wg-when-deferring-a-capability-create-a`); prevents wasting a live `#13777` rehearsal host on known Phase-B failures |

### Split Assessment

- Subsystems touched: 1 — `scripts`
- Planned files: 2 | Estimated changed lines: ~145
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — internal infrastructure rehearsal capture bugfix under `scripts/followthroughs/`. Mechanical UI-surface scan: zero files match UI-surface globs (`components/**`, `app/**/page|layout.tsx`, or `ui-surface-terms.md`) -> Product/UX Gate not triggered.

## Acceptance Criteria

- [ ] **AC1 (Phase-A unblocked & ADR-286 honest):** `scripts/followthroughs/inngest-provision-rehearsal-capture.sh` `phase-a)` arm does NOT call `systemd_path_check`; its `'Failed to start'` check is violation-only (`viol` if `count_inngest_failed "$HOST_ROWS" > 0`, informational deferral `note` when `0` — never `ok`/`PASS: zero 'Failed to start'`); `unpointed_refused_check "$HOST_ROWS"` remains enforced; `--mode phase-a` returns `0` (`PASS`) when all real Phase-A assertions hold with zero `SOLEUR_SYSTEMD_JOURNALD_CONTROL` rows.
- [ ] **AC2 (Phase-B and post-reboot ADR-286 enforcement & attempt isolation):** `CONTROL_SQL`, `CONTROL_ROWS`, and `fetch_control_rows` are removed; `phase-b)` invokes `systemd_path_check "$HOST_ROWS"` immediately before `inngest_failed_check "$HOST_ROWS"`, and `post-reboot)` invokes `systemd_path_check "$POST_ROWS"` immediately before `inngest_failed_check "$POST_ROWS"`. `grep -c '^[[:space:]]*systemd_path_check ' scripts/followthroughs/inngest-provision-rehearsal-capture.sh` prints `2`.
- [ ] **AC3 (Comments accurate, symbol-anchored):** Stale claims that `OnBootSec` fires during Phase A and `"reads as a green zero on every capture"` are removed from `inngest-provision-rehearsal-capture.sh` and `inngest-provision-rehearsal-capture.test.sh`; comments accurately document Phase-B `inngest-bootstrap.sh` (`PROBESCRIPTEOF` / `VECTOREOF`) installation, Better Stack ingest-time `dt` coupling, and `--window`-only floor rationale using symbol anchors (no volatile line numbers).
- [ ] **AC4 (Test coverage complete, strict, & truthful):** `scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh`:
  - carries zero `$CTRL_ROW` in all 5 `phase-a` fixtures (`r-phasea.json`, `r-luksfp.json`, `r-jlembedded.json`, `r-unprefused-fp.json`, `r-since.json`),
  - asserts `phase-a` PASS output omits `PASS: zero 'Failed to start'` and prints the deferral `info:` note,
  - runs the full `#9963` positive-control & 5-class forgery battery (arms (a)–(c)) against `--mode phase-b`,
  - runs a hardened, zero-traceback `r-ctrlforge.json` Python round-trip guard (explicit `SOLEUR_INNGEST_BOOT_STAGE` skip, `isinstance(inner, dict)`, `inner_json_count == 5`, `host in o["raw"]`, `found_iv`, `found_v`) wired into `pass`/`fail`,
  - flips arm (d) to prove a stale pre-`--since` `$CTRL_ROW` returns `TRANSIENT (2)` under `--mode phase-b --since`, while `--window 2 HOUR` without `--since` passes (`rc=0`),
  - adds arm (e) proving `--mode post-reboot --since <PRIOR> --reboot-since <BOUND>` rejects a pre-reboot `$CTRL_ROW` with `TRANSIENT (2)` (`systemd-path control row absent` + `token-restage anchor re-emitted post-reboot`),
  - pins via `awk` in both arm (b) and arm (e) that `WAIT: systemd-path control row absent` precedes `PASS: zero 'Failed to start'`,
  - sets `MIN=` immediately adjacent to the floor `if` to the exact executed assertion count (zero slack), with zero `<<< 'literal'` here-strings.
- [ ] **AC5 (Gates & ratchets green):**
  - `bash -n scripts/followthroughs/inngest-provision-rehearsal-capture.sh scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh` exits `0`,
  - `bash scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh` passes with 0 failures and 0 Python tracebacks,
  - `bash apps/web-platform/infra/inngest-provision-rehearsal.test.sh` passes with 0 failures,
  - `python3 plugins/soleur/test/lib/fixture-scan.py --rule relative scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh` reports `SITES=2` (exact match to `plugins/soleur/test/fixture-relative-assert.baseline.txt`),
  - CI required `test` check and `fixture-relative-assert.test.sh` pass on the pushed head.
- [ ] **AC6 (Scope & deferral hygiene):** Implementation edits are confined to `scripts/followthroughs/inngest-provision-rehearsal-capture.{sh,test.sh}` (plus pipeline-managed artifacts: `knowledge-base/project/plans/2026-12-24-fix-inngest-capture-phase-a-control-plan.md`, `knowledge-base/project/specs/feat-one-shot-inngest-capture-phase-a-control/*`, `knowledge-base/INDEX.md`, and any archive/compound files written by the pipeline). A tracking GitHub issue is filed during `soleur:work`/`soleur:ship` for the two deferred Phase-B live-rehearsal blockers (`soleur-inngest-tls.service` missing secrets in `rehearsal.tf` + `soleur-inngest-provision.service` backfill collision), and the PR body cites `Ref #13777, Ref #9175, Ref #9963` (never `Closes #13777`).

## Test Scenarios

- **Regression — Phase-A PASS without control row & no vacuous PASS (`unit`):** Given Phase-A fixture `r-phasea.json` containing `provision-unit-armed`, 2 distinct `provision-attempt-start`, `private_nic_timeout`/`provision-nic-ABSENT`, zero `bootstrap-done`, and zero `SOLEUR_SYSTEMD_JOURNALD_CONTROL` rows, when `--mode phase-a` runs, then exit code is `0`, `INNGEST_PROVISION_CAPTURE_VERDICT=0`, `REHEARSAL_PHASE_A_OBSERVED=PASS` is written, stdout does NOT contain `PASS: zero 'Failed to start'`, and stdout prints the deferral `info:` note.
- **Phase-A defensive violation checks retained (`unit`):** Given Phase-A fixtures carrying a `Failed to start (inngest|vector|soleur-inngest)*` systemd row or `stage=unpointed_raw_refused` row (and zero `CTRL_ROW`), when `--mode phase-a` runs, then exit code is `1` (`FAIL`), while non-systemd doppler webhook FPs and `BOOT_STAGE` embedded journalctl excerpts still exit `0` (`PASS`) without `CTRL_ROW`.
- **Phase-B control present (`unit`):** Given Phase-B fixture with `bootstrap-done` and `$CTRL_ROW` (own-field `SYSLOG_IDENTIFIER=systemd`), when `--mode phase-b` runs, then exit code is `0` and stdout reports `systemd-path control row observed`.
- **Phase-B control absent & verdict ordering (`unit`):** Given Phase-B fixture with `bootstrap-done` and unrelated `SYSLOG_IDENTIFIER=systemd` noise (no control marker), when `--mode phase-b` runs, then exit code is `2` (`TRANSIENT`), stdout reports `systemd-path control row absent`, and `WAIT: systemd-path control row absent` precedes `PASS: zero 'Failed to start'`.
- **Phase-B 5-class forgery rejection & fixture guard (`unit`):** Given `r-ctrlforge.json` (validated cleanly with zero traceback by the hardened Python round-trip guard: outer JSONEachRow + `host` on all lines, `inner_json_count == 5`, `isinstance(inner, dict)`, `found_iv`, `found_v`) containing `bootstrap-done` plus all 5 non-`systemd` forgery shapes, when `--mode phase-b` runs, then exit code is `2`, stdout reports `systemd-path control row absent`, and stdout never reports `systemd-path control row observed`.
- **Phase-B `--since` stale-control rejection vs `--window`-only must-PASS (`unit`):** Given `bootstrap-done` at `$NOW` and a stale `$CTRL_ROW` older than `SINCE_B` (20m ago vs 10m ago, inside `--window 2 HOUR`), when `--mode phase-b --since "$SINCE_B"` runs, then exit code is `2` (`TRANSIENT`, `systemd-path control row absent`); when the same fixture runs `--mode phase-b` without `--since` (`--window 2 HOUR`), then exit code is `0` (`PASS`, `systemd-path control row observed`).
- **Post-reboot pre-reboot stale-control rejection & ordering (`unit`):** Given post-reboot fixture with `stage=bs-token-restaged` at `$NOW`, zero provision rows, and a pre-reboot `$CTRL_ROW` older than `REBOOT_BOUND` (inside `--window 2 HOUR`), when `--mode post-reboot --since "$PRIOR_DT" --reboot-since "$REBOOT_BOUND"` runs, then exit code is `2` (`TRANSIENT`), stdout contains both `systemd-path control row absent` and `token-restage anchor re-emitted post-reboot`, and `WAIT: systemd-path control row absent` precedes `PASS: zero 'Failed to start'`.
- **Post-reboot control present (`unit`):** Given post-reboot fixture with `stage=bs-token-restaged`, zero provision rows, and `$CTRL_ROW` after `PRE_REBOOT`, when `--mode post-reboot --reboot-since "$PRE_REBOOT"` runs, then exit code is `0` (`PASS`) and `REHEARSAL_POST_REBOOT_LATCH=PASS` is written.

## Deepen Pass — 2026-12-24

**Panel & rulings executed:** 6 independent subagent seats (`spec-flow-analyzer`, `code-simplicity-reviewer`, `architecture-strategist`, `observability-coverage-reviewer`, `test-design-reviewer`, `security-sentinel`) + `soleur:engineering:cto` (Rule interface on 3 technical forks).

### Gate Results (Deepen Phases 4.5–4.13)

| Gate | Verdict | Note |
|---|---|---|
| 4.5 Network-outage deep-dive | pass | Triggered by `timeout`; L3->L7 layers verified via live run `51547599490` opt-out artifacts in `## Hypotheses` |
| 4.55 Downtime & cutover | skip | Pure script/test change under `scripts/followthroughs/`; zero serving infra/DB/deploy mutation |
| 4.6 User-Brand Impact | pass | Section present, concrete, `brand_survival_threshold: none`; diff does not match `SENSITIVE_PATH_RE` |
| 4.7 Observability | pass | All 5 fields non-placeholder; every `failure_modes` entry cites Layer 3 (`vector`) / Layer 6 (`workflow run log`, `::error::`); `discoverability_test.command` passes `probe-verb-gate.sh` (`grep`, <10ms, no SSH, literal `expected_output: "2"`) |
| 4.8 PAT-shaped variables | pass | Zero matches |
| 4.9 UI wireframe | skip | No UI-surface files in `Files to Edit` / `Files to Create` |
| 4.10 Encryption posture | skip | No persistent store or new cross-component connection introduced |
| 4.11 Guard contract | pass | `python3 scripts/lint-guard-contract.py` GREEN (1 guard entry, structural assembly, 9 mutation rows including dispatch-kill, reorder, second-member, and non-canonical must-PASS) |
| 4.12 Scope check | pass | 4/4 asks `mapped`; every `inferred` provenance row justified; `Recommendation: single PR` |
| 4.13 Task-Design | skip | No new autonomous task/workflow/Inngest function/timer created |

### Verify-the-Negative Sweep (Deepen 4.45 — `security-sentinel`)

| Negative / safety claim | Verdict | Citation |
|---|---|---|
| Neither `inngest-server-probe.*` nor `vector.service` is installed by `cloud-init-inngest.yml` | `confirms` | `apps/web-platform/infra/cloud-init-inngest.yml` (11 `/etc/systemd/system/*` write_files) |
| Both units install and start only in `inngest-bootstrap.sh` during Phase B | `confirms` | `apps/web-platform/infra/inngest-bootstrap.sh` (`PROBESCRIPTEOF`, `VECTOREOF`); `apps/web-platform/infra/journald-config.test.sh` (`9963f`) |
| `vector.toml` sets no `since_now = true` on any journald source | `confirms` | `apps/web-platform/infra/vector.toml` (`[sources.inngest_journald]`..`host_scripts_journald`) |
| Initial draft claim that Phase-A `soleur-inngest-provision` failures cleanly backfill into Phase B without colliding with `count_inngest_failed` | `contradicts` (resolved by CTO Item 3A) | `rehearsal.tf` + `cloud-init-inngest.yml` (`soleur-inngest-tls.service` + `soleur-inngest-provision.service`) — prose corrected and tracked as deferred pre-dispatch blocker |
| `ADR-286` does not require Phase-A enforcement before Vector/probe exist | `confirms` | `knowledge-base/engineering/architecture/decisions/ADR-286-vector-journald-source-admits-by-or-and-the-systemd-path-control.md` (Decision §2) |
| Sibling tests & runbook (`inngest-provision-rehearsal.test.sh`, `journald-config.test.sh`, `runbooks/inngest-provision-rehearsal.md`) do not pin Phase-A `systemd_path_check` or `CONTROL_SQL` | `confirms` | All 3 files read and verified |
| `fixture-relative-assert.baseline.txt` (`SITES=2`) remains exact when `rows()` is untouched and fixtures use `$TMP/...` | `confirms` | `plugins/soleur/test/fixture-relative-assert.baseline.txt` + `fixture-scan.py --rule relative` |
| Host-name confinement (`^soleur-inngest-rehearsal-[A-Za-z0-9._-]+$`), xtrace refusal, SQL interpolation safety, and own-field `SYSLOG_IDENTIFIER=systemd` forgery resistance remain intact | `confirms` | `scripts/followthroughs/inngest-provision-rehearsal-capture.sh` |

## References

- Related issues / PRs: `#13777`, `#9175`, `#9963`, PR `#10128`, draft PR `#14633`
- Live evidence: Actions run `51547599490` (2026-12-24, Ubuntu 26.04, `soleur-inngest-rehearsal-51547599490`, `iid=182660182`)
- ADR: `knowledge-base/engineering/architecture/decisions/ADR-286-vector-journald-source-admits-by-or-and-the-systemd-path-control.md`
- Runbook: `knowledge-base/engineering/operations/runbooks/inngest-provision-rehearsal.md`
- Decision challenges & CTO rulings: `knowledge-base/project/specs/feat-one-shot-inngest-capture-phase-a-control/decision-challenges.md`
