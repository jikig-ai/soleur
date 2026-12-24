# Decision Challenges — `feat-one-shot-inngest-capture-phase-a-control`

**Date:** 2026-12-24
**Branch:** `feat-one-shot-inngest-capture-phase-a-control`
**Plan:** `knowledge-base/project/plans/2026-12-24-fix-inngest-capture-phase-a-control-plan.md`
**PR:** `#14633` (`Ref #13777, Ref #9175, Ref #9963`)

## CTO Technical Rulings (2026-12-24)

### Item 1 — `inngest_failed_check` in `phase-a)`

Ruled by CTO agent, 2026-12-24: Option 1C (keep `count_inngest_failed "$HOST_ROWS"` in `phase-a)` as violation-only, calling `viol` if `> 0` and emitting an informational deferral `note` instead of `ok`/`PASS:` when `0`) - `cloud-init-inngest.yml` never installs `inngest-server-probe.*` or `vector.service`; ADR-286 Decision §2 forbids printing a green `PASS: zero 'Failed to start'` on an unproven systemd delivery path, while violation-only preserves fail-loud detection of leaked rows and keeps all 8 existing `phase-a` failure/FP/`--since` unit tests green without rewrite churn.

**Dissent:** `phase-a)` carries a small asymmetry where `inngest_failed_check` emits `ok` in `phase-b)`/`post-reboot)` while `phase-a)` runs violation-only, so a future refactor could re-introduce `inngest_failed_check` unless `.test.sh` explicitly pins `! grep -qF "PASS: zero 'Failed to start'"` on `phase-a` PASS `LAST_OUT` (folded into Plan AC4 & Task 1.3).

### Item 2 — `phase-b)` `systemd_path_check` row set (`CONTROL_ROWS` vs `HOST_ROWS`)

Ruled by CTO agent, 2026-12-24: Option 2B (switch `phase-b)` to `systemd_path_check "$HOST_ROWS"`, delete `CONTROL_SQL` and `fetch_control_rows`, and flip `.test.sh` arm (d) to prove a stale pre-`--since` control row does NOT satisfy `phase-b --since`) - `CONTROL_SQL`/`fetch_control_rows` existed solely on the refuted Phase-A `OnBootSec` premise; `inngest-bootstrap.sh` unconditionally starts `inngest-server-probe.service` and `vector.service` strictly after `phase-b-since.txt` and before `bootstrap-done`, so `$HOST_ROWS` always carries the fresh control row while closing a real same-run-id re-run cross-attempt ADR-286 leak and eliminating one ClickHouse query per poll.

**Dissent:** If a future manual invocation passes a `--since` timestamp hand-picked inside the narrow sub-second-to-few-second gap between `vector.service` flushing the control row and `soleur-inngest-provision` emitting `bootstrap-done`, `phase-b` would wait until the next hourly `OnUnitActiveSec=1h` tick; the operational remedy is to pass `phase-b-since.txt` or omit `--since` to use `--window`.

### Item 3 — Scope boundary for latent Phase-B live-rehearsal blockers

Ruled by CTO agent, 2026-12-24: Option 3A (keep this PR strictly scoped to `scripts/followthroughs/inngest-provision-rehearsal-capture.{sh,test.sh}` plus plan/spec updates, fix inaccurate Phase-A backfill / ingest-time `dt` prose, and file/track the two verified latent Phase-B live-rehearsal blockers as mandatory follow-up work before the next live `#13777` dispatch) - `rehearsal.tf` missing `INNGEST_TLS_KEY`/`INNGEST_TLS_CERT` (causing continuous `Failed to start soleur-inngest-tls.service`) touches Terraform state and plan-shape invariants, and Phase-B backfill of intentional Phase-A `Failed to start soleur-inngest-provision.service` touches `#9962` detector semantics; widening this PR mixes unrelated infra/detector changes into a scoped Phase-A deadlock fix.

**Dissent:** Merging this PR unblocks `cap_a` (`phase-a`), NOT an end-to-end green live `#13777` rehearsal: the next live dispatch of `.github/workflows/inngest-provision-rehearsal.yml` will fail in `cap_b` (and `cap_c`) with `VIOLATION` on `Failed to start soleur-inngest-tls.service` and backfilled `Failed to start soleur-inngest-provision.service` unless the deferred follow-up issue is filed and resolved prior to dispatching `#13777`.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| 1. `inngest_failed_check` in `phase-a)` (`architecture-strategist` / `cto`) | technical | Ruled by CTO agent, 2026-12-24: Option 1C (violation-only in `phase-a`, negative `PASS:` pin in `.test.sh`) - `cloud-init-inngest.yml` never installs `inngest-server-probe.*` or `vector.service`; ADR-286 Decision §2 forbids printing green `PASS:` on an unproven systemd delivery path while violation-only keeps fail-loud detection and all 8 existing `phase-a` failure/FP/`--since` unit tests green |
| 2. `phase-b)` `CONTROL_ROWS` vs `HOST_ROWS` (`architecture-strategist` / `spec-flow-analyzer` / `cto`) | technical | Ruled by CTO agent, 2026-12-24: Option 2B (`systemd_path_check "$HOST_ROWS"`, delete `CONTROL_SQL`/`fetch_control_rows`, flip arm (d)) - `inngest-bootstrap.sh` unconditionally starts probe + Vector strictly after `phase-b-since.txt` and before `bootstrap-done`, closing a same-run-id re-run cross-attempt ADR-286 leak and removing one ClickHouse query per poll |
| 3. Latent Phase-B live blockers (`soleur-inngest-tls.service` missing TLS secrets in `rehearsal.tf` + `soleur-inngest-provision.service` backfill collision) (`security-sentinel` / `architecture-strategist` / `spec-flow-analyzer` / `cto`) | technical | Ruled by CTO agent, 2026-12-24: Option 3A (keep PR scoped to 2 capture files; file tracking follow-up issue before next live `#13777` dispatch) - `rehearsal.tf` touches Terraform state/plan-shape invariants and backfill touches `#9962` detector semantics; separating them keeps this Phase-A deadlock fix isolated |
| 4. Arm (a) (`r-ctrlpresent.json`) overlap with `r-phaseb.json` (`code-simplicity-reviewer`) | taste | Kept arm (a) inside `#9963` block for self-contained clarity (<50ms cost) |
| 5. Pre-existing capture hardening (`EVIDENCE_URL` end anchor, `LC_ALL=C`, `jq select(. == "systemd")`) (`security-sentinel`) | taste | Out of scope for this fix; noted under Plan §Non-Goals & Deferred Follow-Ups |
