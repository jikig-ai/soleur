---
title: "feat(opencode): Stage-2.5a dark prerequisites for OpenRouter hosted OpenCode"
date: 2026-12-23
slug: feat-openrouter-stage2-5a-dark-prereqs
branch: feat-one-shot-openrouter-stage2-5a-dark-prereqs
issue: 14404
type: feature
priority: p1-high
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(opencode): Stage-2.5a dark prerequisites for OpenRouter hosted OpenCode

## Overview

Stage-2.5a completes six strictly flag-off (`FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`, `$0.00` external spend, zero live OpenRouter keys, zero AppArmor or `server.tf` mutations, zero `docs/legal/*` edits) dark prerequisite deliverables for OpenRouter hosted OpenCode (Ref #14404, Ref #13980, Ref #14416, Ref #14417) following merged Stage-1/Stage-2 PR #14403:

1. **W36 DPA transition follow-through probe (#14416):** Add `scripts/followthroughs/openrouter-dpa-transition-14416.sh` (notify-only, never exits 0 or 1), its mutation test suite `scripts/followthroughs/openrouter-dpa-transition-14416.test.sh`, register it in `scripts/test-all.sh` and shard manifests, verify sweeper dry-run locally before merge, and enroll `#14416` with `follow-through` label + column-0 directive + live workflow dry-run immediately post-merge on `main` ahead of the `2027-01-03` deadline.
2. **DPA Schedule 4 TOM 7 + TOM 9 + RLS posture lockstep:** Align `knowledge-base/legal/data-processing-agreement-template.md` Schedule 4 TOM 7 (25 WORM trigger functions across 25 ledgers, distinguishing legacy `ERRCODE = P0001` from `guard_*_worm` `ERRCODE = 42501`, enumerating the 6 mutable dark OpenCode tables + `guard_customer_authorization_grant_monotonic`), tighten TOM 4 precision on `api_key_versions`, correct TOM 9 and `knowledge-base/legal/article-30-register.md` resilience text to match live OD-12 proof (`pitr_enabled=false`, 7-day daily physical backups, Hetzner backups disabled), and update `scripts/check-tom4-rls-posture.sh` Assertion 17 (trigger-replay counting across shared functions) + Assertion 21 (`guard_[a-z_]+_worm`) + Assertion 17 mutation tests in `scripts/check-tom4-rls-posture.test.sh`.
3. **W10 `--mode=supabase-ebs` wiring + outbox retention remediation:** Wire `--mode=supabase-ebs` in `apps/web-platform/scripts/opencode-capacity-measure.ts` against `soleur-dev` (refusing prod refs and loopback DSNs, exercising real `211_opencode_request_cap_ledger` RPC transactions and measuring PG 17 stat views), execute a real `soleur-dev` measurement run, record durable results in `knowledge-base/engineering/operations/references/opencode-w10-capacity-results.md`, and remediate `apps/web-platform/server/opencode-telemetry-outbox.ts` (`w17-outbox-v1` -> `w17-outbox-v2`, default cap `64 MiB` -> `512 MiB`, explicit drained-segment rotation with fail-closed undrained total-bytes accounting) so both S1 and S2 exceed the `>49h` outage floor under both measured (`579 B/ev`) and conservative (`1.2 KiB/ev`) projections.
4. **Live OD-12 backup-window verification record:** Record live verified Supabase 7-day rolling daily physical backup (`ifsccnjhymdmidffkzhl`, `eu-west-1`, `pitr_enabled=false`, 8 completed backups `2026-12-16`..`2026-12-23`) and Hetzner backups disabled / 0 snapshots / 0 backups evidence in `knowledge-base/legal/audits/2026-12-23-od12-backup-window-verification-14404.md` with cross-reference in `knowledge-base/legal/compliance-posture.md`.
5. **Stage-3 WBS recalibration:** Publish durable WBS v2.5 (`knowledge-base/engineering/operations/references/opencode-stage3-wbs-v2.5.md`) recalibrating `W27`–`W40` conservatively from authoritative WBS v2.4 + archived `§PR B` + `§PR C` actuals, preserving the zero-summing rule, keeping `W29` and `W45` strictly `UNESTIMATED`, refreshing `expenses.md` headroom, marking `D7` (`#9773`) triggered, and splitting `W36`/`W37` dark completion vs Stage-3 live residuals.
6. **W37 CWV field RUM generalization + T47b auth unification (#14417):** Generalize `scripts/followthroughs/cwv-field-rum-9178.sh` with versioned profiles (`dashboard-9178-v1`, `openrouter-14417-v1`), unify T47b exit-3 auth handling (missing/malformed token and HTTP 401/403 -> exit 3 `CANNOT ESTABLISH` with closed classified error text, zero raw response body echo), add thin wrapper `scripts/followthroughs/openrouter-cwv-field-rum-14417.sh` + mutation test suite, and update `scripts/sentry-events-dataset-pins.test.sh` and `scripts/followthroughs/cwv-field-rum-9178.test.sh` in lockstep (`#14417` remains unenrolled until PR D UI deploys).

## Research Insights

### Premise Validation (Phase 0.6)
- **GitHub trackers verified OPEN:** `#14404`, `#13980`, `#14416`, `#14417`, `#14514`, `#9773` are all `OPEN`; PR `#14403` is `MERGED` (`061aeb2b00`). Collision pre-check (`collision-precheck.sh 14404 14416 14417`) returned `exit=0 prs=none foreign=none`.
- **Migrations `207`–`211` verified on disk & on `soleur-dev`:** Exactly 5 `guard_*_worm` functions across 6 ledgers (`guard_customer_authorization_worm` guards both `customer_authorization_events` and `customer_authorization_receipts`) plus 6 mutable dark tables (`210` alters existing tables only). Combined corpus = **25** WORM trigger functions across **25** ledgers. `soleur-dev` runs PostgreSQL 17.6 with all 6 stat views (`pg_stat_wal`, `pg_stat_io`, `pg_stat_checkpointer`, `pg_stat_database`, `pg_stat_user_tables`, `pg_stat_activity`) readable and `207`–`211` deployed.
- **Live OD-12 API probes verified (`2026-12-23T19:35:42Z`, HTTP 200):** Supabase `ifsccnjhymdmidffkzhl` (`eu-west-1`) returned `pitr_enabled: false`, `backup_count: 8` (`2026-12-16`..`2026-12-23`, all `COMPLETED`, `is_physical_backup: true`); Hetzner Cloud returned 6 running servers all with `backup_window: null`, `0` snapshots, `0` backups. This also surfaced two stale claims in `data-processing-agreement-template.md` TOM 9 and `article-30-register.md` Resilience (resolved in Deliverable 2 per CLO C3).
- **CI couplings verified:** `scripts/sentry-events-dataset-pins.test.sh:178,550-614` + `scripts/lib/sentry-events-dataset-scan.py:3829-3900` pin a single `QUERY=` + `QUERY_ENC=` + `/events/?dataset=spans` shape in `cwv-field-rum-9178.sh`. `scripts/lint-followthrough-varq-ban.sh`, `scripts/lint-shell-trace-credential-refusal.py`, `scripts/lint-legal-registers.sh`, `scripts/lint-orphan-test-suites.sh`, and `.claude/hooks/ship-kb-archive-gate.sh` all govern this PR's touched surfaces.

### Property List & Cut List (Phase 0.6b)
- **Properties bought:**
  1. Legal tracker `#14416` notifies on/after `2027-01-03` and `2027-01-10` without ever auto-closing (`0`) or reopening (`1`).
  2. DPA Schedule 4 TOM 7, TOM 4, TOM 9, Article 30 register, and `check-tom4-rls-posture.sh` mechanically match migrations `207`–`211` and live backup posture.
  3. W10 capacity harness empirically measures `soleur-dev` EBS DB metrics (PG 17 views + RPC commit latency) and host-local outbox (`512 MiB`, `w17-outbox-v2`) exceeds the `49h` outage floor for both S1 and S2 under measured and conservative event sizes without silently dropping undrained events.
  4. Live OD-12 backup-window evidence is durably committed with exact read-only provenance and zero secrets/PII.
  5. Stage-3 WBS v2.5 recalibrates `W27`–`W40` from authoritative v2.4 + PR B/C actuals while locking `W29`/`W45` `UNESTIMATED` and preserving zero-summing.
  6. `cwv-field-rum-9178.sh` supports versioned profiles + T47b exit-3 auth handling across all profiles, and `openrouter-cwv-field-rum-14417.sh` delegates cleanly with full tests.
- **Cut List:**
  - *Duplicate Sentry `/events/` client in `openrouter-cwv-field-rum-14417.sh`* -> property 6 -> covered by thin delegation wrapper calling generalized `cwv-field-rum-9178.sh` (avoids duplicating `scan_spans` & `argv-bearer-sweep` maintenance).
  - *Editing archived spec dir `knowledge-base/project/specs/archive/20261223-121353-feat-openrouter-hosted-opencode/`* -> properties 3/4/5 -> cut because archived dirs are read-only and `ship-kb-archive-gate.sh` blocks non-archived session artifacts; durable records land under `knowledge-base/engineering/operations/references/` and `knowledge-base/legal/audits/`.
  - *Pre-merge `#14416` GitHub issue enrollment* -> property 1 -> deferred to post-merge (`soleur:postmerge` step) per CLO C4 because `scheduled-followthrough-sweeper.yml` checks out `main`.

### Relevant Institutional Learnings
- `security-issues/2026-12-23-opencode-pr-c-rpc-auth-sequence-revokes-and-tmpfs-benchmark-trap.md`: real block storage check (`stat -f -c %T`), `os.tmpdir()` instead of literal `"/tmp"` in TS tests, explicit registration in `scripts/test-all.sh`.
- `2026-09-17-followthrough-directive-on-existing-issue-three-silent-traps.md` & `workflow-patterns/2026-11-05-deleting-a-literal-referenced-file-reds-followthrough-varq-ban.md`: canonical `scripts/followthroughs/<name>.sh` path, column-0 unfenced directive, `follow-through` label, `chmod +x`, `lint-followthrough-varq-ban.sh`.
- `2026-10-29-sentry-events-sort-optional-pin-it-for-coverage-arguments.md`: `start=` + `end=` pinned on Sentry `/events/`, `sentry-events-dataset-pins.test.sh` & `argv-bearer-sweep` parity.
- `2026-11-04-a-database-that-cannot-see-the-registry-needs-the-server-to-issue-every-intent.md`: trigger-replay classification and scoped legal prose.

## Open Code-Review Overlap

None — verified on `2026-12-23` via `gh issue list --label code-review --state open --limit 200` against all planned file paths.

## User-Brand Impact

- **If this lands broken, the user experiences:** Once Stage-3 PR D enables hosted OpenCode BYOK, an outbox rotation bug or mis-sized cap could either drop undrained usage/cap telemetry during a sink outage (violating Soleur's *"hard cap, no automatic overage"* promise) or exhaust disk / fail-closed prematurely on active founder workspaces; a broken `/dashboard` CWV profile refactor could blind `#9178` field RUM monitoring; or an inaccurate DPA Schedule 4 TOM 7 / TOM 9 could misstate Soleur's actual WORM and backup controls ahead of Design Partner #1 execution.
- **If this leaks, the user's data / workflow is exposed via:** Unscrubbed telemetry written to rotated outbox segments (mitigated by shared `sanitizeOutboxJsonlField` + `sanitizeRecursive` across all segments), raw Sentry HTTP response bodies echoed into public GitHub follow-through comments (eliminated by T47b closed classified error strings), or live credential/PII leakage into committed OD-12 / W10 evidence records (eliminated by read-only summary-only output and `gitleaks` / `lint-fixture-content`).
- **Brand-survival threshold:** `single-user incident`
- **Sign-off & Review:** CPO signed off in Phase 2.5/2.6 (`Product/UX Gate Tier: NONE`; zero UI changes; strictly flag-off `FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`, `$0.00` spend). `soleur:engineering:review:user-impact-reviewer` will run during `soleur:review`.

## Observability

```yaml
liveness_signal:
  what: "check-tom4-rls-posture 22/22 pass + outbox w17-outbox-v2 append/rotate/prune receipts + follow-through probe exit codes (2/3/5/78 for #14416; 0/1/2/3/78 for CWV RUM)"
  cadence: "CI on every PR (check-tom4-rls-posture, followthrough suites, vitest); daily via scheduled-followthrough-sweeper.yml once enrolled"
  alert_target: "GitHub Actions CI checks + Sentry (reportSilentFallback on opencode-telemetry-outbox) + #14416 daily ACTION REQUIRED comment from 2027-01-03"
  configured_in: "scripts/test-all.sh, .github/workflows/scheduled-followthrough-sweeper.yml, apps/web-platform/server/opencode-telemetry-outbox.ts"
error_reporting:
  destination: "Sentry via reportSilentFallback(null, { feature: 'opencode-telemetry-outbox', op }) + CI stdout/stderr + sweeper issue comments (sanitized, closed error classes)"
  fail_loud: true
failure_modes:
  - mode: "Outbox exceeds 512 MiB undrained byte ceiling during sink outage"
    detection: "reportSilentFallback(null, { feature: 'opencode-telemetry-outbox', op: 'append-failed' }) + OpencodeOutboxFullError fail-closed throw (application Sentry + Better Stack layer)"
    alert_route: "Sentry alert on feature:opencode-telemetry-outbox op:append-failed"
  - mode: "Drained-segment rotation or prune filesystem error"
    detection: "reportSilentFallback(null, { feature: 'opencode-telemetry-outbox', op: 'rotate-failed' | 'prune-failed' }) + fail-closed throw (application Sentry layer)"
    alert_route: "Sentry alert on feature:opencode-telemetry-outbox"
  - mode: "DPA Schedule 4 TOM 7 / TOM 4 drift against migration corpus"
    detection: "scripts/check-tom4-rls-posture.sh Assertion 17 / 21 non-zero exit in CI (CI guard layer)"
    alert_route: "PR CI failure on scripts/check-tom4-rls-posture-live"
  - mode: "CWV field RUM Sentry token invalid/401/403 or missing start/release pin"
    detection: "Exit 3 CANNOT ESTABLISH with closed classified error message (no raw body echo) via scheduled-followthrough-sweeper.yml (sweeper layer)"
    alert_route: "Sweeper job log & issue comment"
  - mode: "W36 DPA transition probe unexpected command failure"
    detection: "EXIT trap remaps any rc outside 2|3|5|78 to exit 3 CANNOT ESTABLISH; never auto-closes or reopens #14416 (sweeper layer)"
    alert_route: "Sweeper job log & #14416 comment"
logs:
  where: "GitHub Actions workflow logs, host-local JSONL outbox (0o600/0o700, scrubbed/pseudonymized), Sentry (EU)"
  retention: "GitHub Actions 90d; outbox min(7d, 512 MiB) cap; Sentry 90d"
discoverability_test:
  command: "bash scripts/check-tom4-rls-posture.sh"
  expected_output: "22/22 assertions PASS"
```

## Files to Create

- `scripts/followthroughs/openrouter-dpa-transition-14416.sh` — W36 notify-only DPA transition follow-through probe for `#14416` (executable, never 0 or 1, xtrace refusal + EXIT trap remap).
- `scripts/followthroughs/openrouter-dpa-transition-14416.test.sh` — Mutation & contract test suite for `#14416` probe (never-0/1 across all branches, SIGPIPE-safe, ADR-193 floor, mutate self-test).
- `scripts/followthroughs/openrouter-cwv-field-rum-14417.sh` — Thin executable wrapper delegating to `cwv-field-rum-9178.sh` with `CWV_RUM_PROFILE=openrouter-14417-v1`.
- `scripts/followthroughs/openrouter-cwv-field-rum-14417.test.sh` — Unit & mutation test suite for the `#14417` wrapper + `openrouter-14417-v1` profile (5-vital completeness, exact release/route liveness, scrub proof, T47b exit-3 auth).
- `knowledge-base/legal/audits/2026-12-23-od12-backup-window-verification-14404.md` — Live OD-12 Supabase 7-day daily physical backup & Hetzner backups-disabled/0-snapshots verification record.
- `knowledge-base/engineering/operations/references/opencode-w10-capacity-results.md` — Durable W10 capacity evidence recording live `soleur-dev` EBS DB benchmark + host-local `512 MiB` outbox results.
- `knowledge-base/engineering/operations/references/opencode-stage3-wbs-v2.5.md` — Durable Stage-3 WBS v2.5 recalibration (`W27`–`W40`, `W29` strictly `UNESTIMATED`, CFO guardrails, refreshed `expenses.md` headroom).

## Files to Edit

- `knowledge-base/legal/data-processing-agreement-template.md` — Update Schedule 4 TOM 7 (CLO C1 exact wording), optional TOM 4 precision tightening (CLO C2), TOM 9 live backup restoration text + Custodian metadata dated note (CLO C3).
- `knowledge-base/legal/article-30-register.md` — Append dated `[Superseded 2026-12-23 (#14404, conditioned on merge): ...]` marker to Cross-Cutting TOMs `Resilience` line matching OD-12 proof (CLO C3).
- `knowledge-base/legal/compliance-posture.md` — Add dated `2026-12-23` top HTML comment + cross-reference to OD-12 verification record under `### Agent-engine processing` + update `last_updated: 2026-12-23` (keeping `## Vendor DPA Status` columns 1–5 untouched per CLO C5).
- `scripts/check-tom4-rls-posture.sh` — Update Assertion 17 (trigger-replay across all migrations -> 25 WORM functions across 25 ledgers + `guard_[a-z_]+_worm` TOM 7 citations) and Assertion 21 (`POLICY_CITE` includes `guard_[a-z_]+_worm`).
- `scripts/check-tom4-rls-posture.test.sh` — Add Assertion 17 mutation cases (missing `guard_*_worm`, shared-ledger undercount, stale TOM 7 `guard_*_worm` citation) and bump `FLOOR`.
- `apps/web-platform/server/opencode-telemetry-outbox.ts` — Bump `OPENCODE_OUTBOX_LIMIT_VERSION` to `"w17-outbox-v2"`, raise `OPENCODE_OUTBOX_DEFAULT_MAX_BYTES` to `512 * 1024 * 1024` (512 MiB), add explicit segment rollover + `pruneDrainedSegments()` with fail-closed total-undrained-bytes enforcement across active + rotated segments, register `rotate-failed`/`prune-failed` in `OPENCODE_OBSERVABILITY_OP_REGISTRY`.
- `apps/web-platform/scripts/opencode-capacity-measure.ts` — Wire `--mode=supabase-ebs` driver (`soleur-dev` PG 17 views + real `211` RPC transactions + prod/loopback refusal + strict protocol thresholds), replace 512 MiB `Buffer.alloc` overflow probe with `truncateSync` (zero 512 MiB heap spike), and report updated `512 MiB` outbox retention metrics.
- `apps/web-platform/test/opencode-production-observability.test.ts` — Update assertions for `w17-outbox-v2` + `512 MiB` default + add TDD tests for segment rotation, undrained total-byte fail-closed refusal, drained-segment pruning, and cross-segment scrub parity.
- `apps/web-platform/test/opencode-cap-ledger-capacity.test.ts` — Add tests for `--mode=supabase-ebs` DSN/loopback/prod-ref refusal helpers & PG metric evaluation thresholds.
- `knowledge-base/engineering/operations/runbooks/opencode-telemetry-outbox.md` — Update to `w17-outbox-v2` / `min(7d, 512 MiB)` + drained-segment rotation semantics + CLO C6 note not claiming LUKS at-rest encryption until runtime mount path on `/mnt/data` is verified in Stage-3.
- `knowledge-base/engineering/operations/runbooks/opencode-capacity.md` — Cross-link `opencode-w10-capacity-results.md` and document `--mode=supabase-ebs` invocation against `soleur-dev`.
- `scripts/followthroughs/cwv-field-rum-9178.sh` — Generalize with `CWV_RUM_PROFILE` (`dashboard-9178-v1` default, `openrouter-14417-v1` for `#14417`), unify T47b exit-3 auth handling (missing/malformed token + HTTP 401/403 -> exit 3 with closed classified error text, zero raw body echo), keep single `QUERY=`/`QUERY_ENC=`/`/events/?dataset=spans` shape for `scan_spans`.
- `scripts/followthroughs/cwv-field-rum-9178.test.sh` — Update cases 7, 9, 9b to exit 3 (T47b), add HTTP 403 -> exit 3, 5xx/429 -> exit 2, closed-error (no raw body echo), and profile regression tests.
- `scripts/sentry-events-dataset-pins.test.sh` — Update `cwv-query-rebound` / `cwv-query-printf-rebound` (and `manifest_rows` URL if extended with `field=release`) in lockstep with generalized `cwv-field-rum-9178.sh`.
- `scripts/test-all.sh`, `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv` (and `scripts/lib/test-affected-paths.sh` if needed) — Register `openrouter-dpa-transition-14416.test.sh` and `openrouter-cwv-field-rum-14417.test.sh` cleanly (`lint-orphan-test-suites.sh` + `regenerate-shard-manifest.py`).

## Implementation Phases

### Phase 1: W36 DPA Transition Follow-Through Probe (#14416)
- Write failing test suite `scripts/followthroughs/openrouter-dpa-transition-14416.test.sh` first (TDD), testing: exit 2 before `2027-01-03`, exit 5 on `2027-01-03`..`2027-01-09` (Milestone 1 message), exit 5 on/after `2027-01-10` (Milestone 2 standalone DPA live public read-back message, zero Phase-1 vendor outreach, closing + removing `follow-through` label instructions), exit 3 on malformed clock / forced error via EXIT trap, exit 78 under `set -x`, never-0/never-1 across every branch, SIGPIPE-safe stubs, ADR-193 floor, and `mutate()` self-test.
- Implement `scripts/followthroughs/openrouter-dpa-transition-14416.sh` (`chmod +x`, `set -uo pipefail`, Rule A xtrace refusal first, rc-remapping EXIT trap directly after, `CREDENTIAL POSTURE: none`, `NOTIFY-ONLY`, `RETIREMENT:`).
- Register suite in `scripts/test-all.sh` and shard manifests; verify `lint-followthrough-varq-ban.sh` and `lint-shell-trace-credential-refusal.py`.
- Verify sweeper dry-run parsing locally against `scripts/sweep-followthroughs.sh` (post-merge: enroll `#14416` with `follow-through` label + column-0 directive `earliest=2027-01-03T00:00:00Z` and trigger live `scheduled-followthrough-sweeper.yml --ref main -f dry_run=true`).

### Phase 2: DPA Schedule 4 TOM 7 / TOM 4 / TOM 9 + Article 30 + `check-tom4-rls-posture.sh` Lockstep
- Add failing Assertion 17 mutation cases to `scripts/check-tom4-rls-posture.test.sh` (TDD).
- Update `scripts/check-tom4-rls-posture.sh` Assertion 17 (net-of-drops `CREATE TRIGGER` / `DROP TRIGGER` replay across all migrations matching both `*_no_mutate`/`*_no_update`/`*_no_delete` and `guard_*_worm`, asserting 25 functions across 25 ledgers + `named_in_tom7 <= worm_fns`) and Assertion 21 (`POLICY_CITE` includes `guard_[a-z_]+_worm`).
- Update `knowledge-base/legal/data-processing-agreement-template.md` (CLO C1 exact TOM 7 wording, CLO C2 TOM 4 precision, CLO C3 TOM 9 restoration wording + Custodian metadata dated correction) and `knowledge-base/legal/article-30-register.md` (CLO C3 Resilience superseded marker).
- Run `check-tom4-rls-posture.sh --verbose`, `check-tom4-rls-posture.test.sh`, and `lint-legal-registers.sh`.

### Phase 3: Outbox Retention Remediation (`w17-outbox-v2`) + W10 `--mode=supabase-ebs` Wiring & Live `soleur-dev` Run
- Write failing TDD unit tests in `apps/web-platform/test/opencode-production-observability.test.ts` and `apps/web-platform/test/opencode-cap-ledger-capacity.test.ts` covering: `w17-outbox-v2`, `512 MiB` default cap, segment rotation at configurable `segmentMaxBytes`, total undrained bytes accounting across active + rotated segments (fail-closed `OpencodeOutboxFullError` with zero silent overwrite), explicit `pruneDrainedSegments(upToSequence)` reclaiming drained files, scrub/pseudonymization parity on rotated segments, and `--mode=supabase-ebs` DSN/prod-ref/loopback fail-closed guards.
- Implement outbox remediation in `apps/web-platform/server/opencode-telemetry-outbox.ts` (keeping `OPENCODE_OBSERVABILITY_OP_REGISTRY` bidirectionally synced for `opencode-observability-op-contract.test.ts`).
- Wire `--mode=supabase-ebs` in `apps/web-platform/scripts/opencode-capacity-measure.ts` using `postgres` (`prepare: false`), strictly refusing prod project ref `ifsccnjhymdmidffkzhl` and loopback hosts, exercising `upsert_opencode_budget_policy` + `reserve_opencode_cap` + `mark_opencode_cap_dispatched` + `settle_opencode_cap` on synthetic `w10-bench-*` workspace rows on `soleur-dev`, collecting PG 17 stat view deltas (`pg_stat_wal`, `pg_stat_io`, `pg_stat_checkpointer`, `pg_stat_database`, `pg_stat_user_tables`, `pg_stat_activity`) + `EXPLAIN (ANALYZE, BUFFERS)` + RPC commit `fsync` p50/p95/p99, cleaning up mutable synthetic rows post-run, and fixing the overflow filler in `runHostLocal` via `truncateSync`.
- Execute real `--mode=host-local` (on ext4 block storage) and `--mode=supabase-ebs` (against `soleur-dev` via `doppler run -p soleur -c dev`) runs and record genuine results in `knowledge-base/engineering/operations/references/opencode-w10-capacity-results.md` + update `opencode-telemetry-outbox.md` and `opencode-capacity.md` runbooks.

### Phase 4: Live OD-12 Backup-Window Verification Record
- Write `knowledge-base/legal/audits/2026-12-23-od12-backup-window-verification-14404.md` capturing the live `2026-12-23T19:35:42Z` Supabase + Hetzner verification results, exact read-only commands (no secret values), scope caveats (`#13365` precedent), and re-evaluation triggers, avoiding `DETERMINATION_PATTERN` tokens per CLO C5.
- Update `knowledge-base/legal/compliance-posture.md` (dated HTML comment, `### Agent-engine processing` OD-12 cross-ref + N1 cleanup, `last_updated: 2026-12-23`, leaving `## Vendor DPA Status` columns 1–5 untouched).
- Verify `lint-legal-registers.sh`, `lint-encryption-posture.py`, and `lint-subprocessors-parity.py`.

### Phase 5: Stage-3 WBS v2.5 Recalibration
- Write `knowledge-base/engineering/operations/references/opencode-stage3-wbs-v2.5.md` anchored to authoritative WBS v2.4 + archived `§PR B`/`§PR C` actuals + distinct `§Stage-2.5a` actuals window, preserving zero-summing, locking `W29` and `W45` `UNESTIMATED`, enforcing exact CFO `W27`–`W40` ranges & `W36`/`W37` live residuals, refreshing live `expenses.md` headroom (`18/23` -> `19/20` heartbeats, `10/10` uptime, `29`/`28` Sentry crons, `4 GB/mo` Logs PAYG, `web-2` `$22.83/mo`), keeping `OD-08` (`#14514`) standalone, and updating `D7` (`#9773`) to triggered hard prerequisite (`UNESTIMATED; weeks-scale`).

### Phase 6: W37 CWV Field RUM Generalization + T47b Auth Unification (#14417)
- Update `scripts/followthroughs/cwv-field-rum-9178.test.sh` (T47b exit-3 cases + 403/5xx/closed-error cases) and create failing `scripts/followthroughs/openrouter-cwv-field-rum-14417.test.sh` first (TDD).
- Generalize `scripts/followthroughs/cwv-field-rum-9178.sh` with `CWV_RUM_PROFILE` (`dashboard-9178-v1` default; `openrouter-14417-v1` requiring exact release pin, exact target route, all 5 vitals `lcp`/`fcp`/`cls`/`inp`/`ttfb` non-null, and scrub proof on returned transaction rows), unifying T47b exit-3 auth handling with closed classified error text (no raw Sentry body echo) while preserving the single `QUERY=`/`QUERY_ENC=`/`/events/?dataset=spans` shape for `scan_spans`.
- Create executable wrapper `scripts/followthroughs/openrouter-cwv-field-rum-14417.sh` (`chmod +x`, xtrace refusal first, delegates to `cwv-field-rum-9178.sh` with `CWV_RUM_PROFILE=openrouter-14417-v1`).
- Update `scripts/sentry-events-dataset-pins.test.sh` needles/manifest in lockstep, register `openrouter-cwv-field-rum-14417.test.sh` in `scripts/test-all.sh` and shard manifests (`regenerate-shard-manifest.py`), and verify `argv-bearer-sweep`, `sentry-events-dataset-pins`, `followthrough-varq-ban`, and both CWV suites pass. Keep `#14417` unenrolled until Stage-3 PR D UI deploys.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "[brief] W36 DPA transition follow-through probe (#14416): Add scripts/followthroughs/openrouter-dpa-transition-14416.sh, its mutation test suite, and dry-run verification against the follow-through sweeper ahead of the 2027-01-03 deadline." | Phase 1; `openrouter-dpa-transition-14416.sh`, `openrouter-dpa-transition-14416.test.sh`, `scripts/test-all.sh` | mapped |
| 2 | "[brief] DPA Schedule 4 TOM 7 + RLS posture lockstep: Align knowledge-base/legal/data-processing-agreement-template.md Schedule 4 TOM 7 (and TOM 4 as required) and scripts/check-tom4-rls-posture.sh Assertion 17 (with CLO review) for the 5 guard_*_worm functions across 6 ledgers and 6 mutable dark tables introduced in migrations 207-211." | Phase 2; `data-processing-agreement-template.md`, `check-tom4-rls-posture.sh`, `check-tom4-rls-posture.test.sh` | mapped |
| 3 | "[brief] W10 --mode=supabase-ebs wiring + outbox retention remediation: Wire --mode=supabase-ebs in the W10 capacity harness, execute a real soleur-dev measurement run, and remediate apps/web-platform/server/opencode-telemetry-outbox.ts (cap increase and/or drained-segment rotation) so both S1 and S2 pass the >49h incident outage floor." | Phase 3; `opencode-telemetry-outbox.ts`, `opencode-capacity-measure.ts`, `opencode-w10-capacity-results.md`, runbooks & tests | mapped |
| 4 | "[brief] Live OD-12 backup-window verification record: Record live verified Supabase 7-day daily backup and Hetzner backups disabled / 0 snapshots evidence for OD-12." | Phase 4; `2026-12-23-od12-backup-window-verification-14404.md`, `compliance-posture.md` | mapped |
| 5 | "[brief] Stage-3 WBS recalibration: Recalibrate Stage-3 WBS (W27-W40) from archived §PR B + §PR C actuals while keeping W29 strictly UNESTIMATED." | Phase 5; `opencode-stage3-wbs-v2.5.md` | mapped |
| 6 | "[brief] W37 CWV field RUM generalization + T47b auth unification (#14417): Generalize scripts/followthroughs/cwv-field-rum-9178.sh with profiles, unify T47b exit-3 auth handling, and add scripts/followthroughs/openrouter-cwv-field-rum-14417.sh with tests." | Phase 6; `cwv-field-rum-9178.sh`, `cwv-field-rum-9178.test.sh`, `openrouter-cwv-field-rum-14417.sh`, `openrouter-cwv-field-rum-14417.test.sh`, `sentry-events-dataset-pins.test.sh` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `scripts/followthroughs/openrouter-dpa-transition-14416.sh` & `.test.sh` | asks 1 | asked |
| `knowledge-base/legal/data-processing-agreement-template.md` (TOM 7, TOM 4) & `scripts/check-tom4-rls-posture.sh` + `.test.sh` | asks 2 | asked |
| `knowledge-base/legal/data-processing-agreement-template.md` (TOM 9) & `knowledge-base/legal/article-30-register.md` (Resilience marker) | — | inferred — justification: CLO Phase 2.5 binding condition C3; live OD-12 proof (`pitr_enabled=false`, Hetzner `backup_window=null`) directly contradicts existing TOM 9 and Article 30 Resilience claims, so leaving them stale in the same PR creates a factual contradiction on `main`. |
| `apps/web-platform/server/opencode-telemetry-outbox.ts`, `apps/web-platform/scripts/opencode-capacity-measure.ts`, tests, runbooks & `opencode-w10-capacity-results.md` | asks 3 | asked |
| `knowledge-base/legal/audits/2026-12-23-od12-backup-window-verification-14404.md` & `knowledge-base/legal/compliance-posture.md` | asks 4 | asked |
| `knowledge-base/engineering/operations/references/opencode-stage3-wbs-v2.5.md` | asks 5 | asked |
| `scripts/followthroughs/cwv-field-rum-9178.sh`, `.test.sh`, `openrouter-cwv-field-rum-14417.sh`, `.test.sh` | asks 6 | asked |
| `scripts/sentry-events-dataset-pins.test.sh`, `scripts/test-all.sh`, `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv` | — | inferred — justification: CI drift-pin and orphan-test-suite contracts (`lint-orphan-test-suites.sh`, `sentry-events-dataset-pins.test.sh`) fail CI unless new `.test.sh` suites are registered and `cwv-field-rum-9178.sh` query pins stay in lockstep. |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `knowledge-base`, `scripts`
- Planned files: 21 | Estimated changed lines: ~1,350
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — estimated changed lines (~1,350) exceed the 800-line advisory threshold (natural seam: legal/follow-through scripts vs W10/outbox/WBS). Keeping as a single PR for this Stage-2.5a dark-prereqs bundle because the user explicitly requested shipping all 6 dark prerequisites together on existing worktree `feat-one-shot-openrouter-stage2-5a-dark-prereqs` (draft PR #14603) and all 6 share zero live-flag activation and a single dark-prereq milestone checkpoint before Stage-3 PR D.

## Acceptance Criteria

- [ ] **AC1 (W36 `#14416` probe):** `scripts/followthroughs/openrouter-dpa-transition-14416.sh` is executable (`chmod +x`), passes `openrouter-dpa-transition-14416.test.sh` (asserting never-0/never-1, exit 2 pre-`2027-01-03`, exit 5 on `2027-01-03` and `2027-01-10`, exit 3 via EXIT trap on error/malformed clock, exit 78 under `-x`, SIGPIPE safety, ADR-193 floor + mutate self-test), passes `lint-followthrough-varq-ban.sh` and `lint-shell-trace-credential-refusal.py`, and verifies cleanly under sweeper dry-run (with post-merge enrollment of `#14416` + live `scheduled-followthrough-sweeper.yml --ref main -f dry_run=true` executed in postmerge).
- [ ] **AC2 (DPA TOM 7/4/9 + Art. 30 + Assertion 17/21 lockstep):** `data-processing-agreement-template.md` TOM 7 matches CLO C1 verbatim (25 WORM functions across 25 ledgers, `ERRCODE = P0001` vs `42501`, 6 mutable dark OpenCode tables + monotonic guard), TOM 9 and `article-30-register.md` reflect live OD-12 backup reality (CLO C3), `scripts/check-tom4-rls-posture.sh --verbose` passes 22/22 using trigger-replay counting, `scripts/check-tom4-rls-posture.test.sh` passes with new Assertion 17 mutation cases, and `scripts/lint-legal-registers.sh` passes with 0 failures.
- [ ] **AC3 (Outbox `w17-outbox-v2` + W10 `--mode=supabase-ebs`):** `opencode-telemetry-outbox.ts` bumps to `w17-outbox-v2` + `512 MiB` default cap with segment rotation + explicit `pruneDrainedSegments()`, zero silent overwrite of undrained bytes, full scrub parity, and bidirectionally synced `OPENCODE_OBSERVABILITY_OP_REGISTRY`; `opencode-capacity-measure.ts` wires `--mode=supabase-ebs` (refusing prod ref & loopback), runs live against `soleur-dev` and host-local ext4, both S1 and S2 exceed `49h` under measured & conservative `1.2 KiB/ev` projections, and genuine outputs are recorded in `opencode-w10-capacity-results.md`.
- [ ] **AC4 (Live OD-12 record):** `knowledge-base/legal/audits/2026-12-23-od12-backup-window-verification-14404.md` records live `2026-12-23T19:35:42Z` Supabase (7-day daily physical backups, `pitr_enabled=false`) and Hetzner (`backup_window=null`, 0 snapshots, 0 backups) evidence with zero secrets/PII and zero `DETERMINATION_PATTERN` tokens; `compliance-posture.md` cross-references it without mutating `## Vendor DPA Status` columns 1–5 (`lint-encryption-posture.py` and `lint-subprocessors-parity.py` pass).
- [ ] **AC5 (Stage-3 WBS v2.5):** `knowledge-base/engineering/operations/references/opencode-stage3-wbs-v2.5.md` preserves zero-summing, locks `W29` and `W45` `UNESTIMATED`, anchors to authoritative v2.4 baselines with exact CFO `W27`–`W40` guardrails and `W36`/`W37` dark-vs-live residuals, refreshes `expenses.md` headroom, marks `D7` (`#9773`) triggered, and preserves standalone `OD-08` (`#14514`).
- [ ] **AC6 (W37 CWV field RUM + T47b auth + `#14417` wrapper):** `cwv-field-rum-9178.sh` supports `dashboard-9178-v1` (zero `#9178` regression) and `openrouter-14417-v1` (exact release + route + all 5 vitals + scrub proof), exits `3` on missing/malformed token and HTTP `401`/`403` with closed classified error messages (no raw body echo), `openrouter-cwv-field-rum-14417.sh` delegates cleanly, and `cwv-field-rum-9178.test.sh`, `openrouter-cwv-field-rum-14417.test.sh`, `sentry-events-dataset-pins.test.sh`, and `argv-bearer-sweep` all pass. `#14417` remains unenrolled until PR D UI deploys.
- [ ] **AC7 (Dark posture & CI gates):** `FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`, `$0.00` external spend, zero edits to `docs/legal/*` or `plugins/soleur/docs/pages/legal/*`, all new `.test.sh` suites registered (`lint-orphan-test-suites.sh` green), `tsc --noEmit`, affected vitest suites, and `pre-push-ratchet-lane.sh` all pass.

## Domain Review

**Domains relevant:** Legal (CLO), Finance (CFO), Product (CPO)

### Legal (CLO)
**Status:** reviewed (APPROVE-WITH-CONDITIONS C1–C6)
**Assessment:** All 6 binding conditions incorporated: exact TOM 7 wording (25 functions / 25 ledgers, `P0001` vs `42501`, 6 mutable dark tables + monotonic guard, removing stale "function count exceeds ledger count" tail) + trigger-replay Assertion 17 / widened Assertion 21 (C1); optional TOM 4 precision tightening on `api_key_versions` (C2); correcting stale PITR/Hetzner backup claims in TOM 9 and `article-30-register.md` (C3); enrolling `#14416` post-merge on `main` with `earliest=2027-01-03T00:00:00Z` (C4); keeping OD-12 audit free of `DETERMINATION_PATTERN` tokens and `compliance-posture.md` Vendor DPA columns 1–5 untouched (C5); bounded drained-segment reclamation + not over-claiming LUKS on `/var/lib/soleur` in outbox runbook (C6).

### Finance (CFO)
**Status:** reviewed (APPROVE-WITH-CONDITIONS)
**Assessment:** Confirmed `$0.00/mo` incremental spend (512 MiB = 2.50% of existing 20 GiB volume; `soleur-dev` Micro is strictly conservative vs prod `ci_small`). Exact `W27`–`W40` guardrails incorporated: anchor v2.5 to authoritative v2.4 (not `actuals.md` typos), preserve zero-summing, lock `W29` & `W45` `UNESTIMATED`, hold `W27`/`W28`/`W31`/`W35`/`W38`/`W39`/`W40` unchanged, tighten conservatively `W30` (`2.0–3.5d`), `W32` (`1.75–3.25d`, excl. `#14514`), `W33` (`0.75–1.5d`), `W34` (`1.25–2.5d`), split `W36` (residual `0.5–1.0d`) & `W37` (residual `0.5–1.25d`), refresh `expenses.md` headroom (`18/23` -> `19/20` heartbeats), mark `D7` (`#9773`) triggered, and record Stage-2.5a actuals in a distinct `§Stage-2.5a` window.

### Product (CPO)
**Status:** reviewed (APPROVED — Conditional Sign-Off; `Product/UX Gate Tier: NONE`)
**Assessment:** Confirmed zero user-facing UI surfaces touched (`Product/UX Gate: NONE`, no `.pen` wireframes required). Conditions incorporated: fail-closed undrained byte accounting + bounded disk footprint in outbox rotation, exact CLO-reviewed TOM 7 lockstep, `#9178` regression safety + `#14417` non-enrollment, and strict dark flags.

## GDPR / Compliance Gate

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

- **`GDPR-Art-6` / `GDPR-Art-5e` / `GDPR-Art-17` / `GDPR-Art-17-caller` / `GDPR-Chapter-V`:** No new SQL migrations, DB columns, auth flows, API routes, or external vendor SDKs/env vars are introduced in Stage-2.5a (`FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`, zero live Customer Data). Outbox retention remediation (`w17-outbox-v2`, `min(7d, 512 MiB)`) preserves scrubbing/pseudonymization across all segments and explicit drained-segment reclamation (`Art. 5(1)(e)`). OD-12 live verification confirms 7-day rolling Supabase daily backups and 0 Hetzner backups/snapshots (`Art. 5(1)(e)` / `Art. 17` / `Art. 32`).
- **`GDPR-Art-9`:** None (0 Critical findings).

## Risks & Mitigations

- **Precedent-diff (atomic/durable outbox rotation):** `opencode-telemetry-outbox.ts` already follows `O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW` + `writeSync` loop + `fsyncSync(fd)` + `fsyncDirectory`. Segment rollover will rename the full active file to `<base>.<seq>.jsonl` via `renameSync` followed by `fsyncDirectory(opts.outboxDir)` so durability matches the existing precedent; `currentBytes()` sums active + all unpruned rotated segments so `maxBytes` remains strictly fail-closed on undrained bytes.
- **512 MiB overflow test heap spike (`opencode-capacity-measure.ts`):** Replacing `Buffer.alloc(512 MiB)` with `truncateSync(path, fillerBytes)` verifies exact `512 MiB` boundary refusal without allocating 512 MiB RAM.
- **`scan_spans` static AST pin (`sentry-events-dataset-scan.py`):** Preserving a single `QUERY=` line, single `QUERY_ENC=` line, and single `/events/?dataset=spans` URL constructor in `cwv-field-rum-9178.sh` (with `openrouter-cwv-field-rum-14417.sh` delegating as a thin wrapper) keeps `scan_spans` and `argv-bearer-sweep` green without weakening either gate.
- **`soleur-dev` WORM rows during `--mode=supabase-ebs`:** Use minimal synthetic workspace/attempt counts (e.g. 30–60 tx) strictly guarded against prod ref `ifsccnjhymdmidffkzhl` and loopback hosts, cleaning up all mutable synthetic rows (`opencode_cap_reservations`, `opencode_budget_policies`, `agent_engine_runs`) post-run while never disabling WORM triggers.
- **Verify-the-negative & post-edit self-audit (Deepen-Plan §4.45):** Confirmed zero `docs/legal/*` edits, zero live OpenRouter keys, zero `SENTRY_AUTH_TOKEN` references under `scripts/followthroughs/`, zero `DETERMINATION_PATTERN` hits in the OD-12 audit file, and zero `"/tmp"` literals in TypeScript tests.

## Test Scenarios

1. **W36 `#14416` probe contract & mutations:** `bash scripts/followthroughs/openrouter-dpa-transition-14416.test.sh` passes all cases (pre-2027-01-03 exit 2, 2027-01-03 exit 5, 2027-01-10 exit 5, error/malformed clock exit 3, xtrace exit 78, never 0/1, SIGPIPE-safe, mutate self-test).
2. **TOM 7 / TOM 4 / TOM 9 & legal corpus gates:** `bash scripts/check-tom4-rls-posture.sh --verbose` (22/22 pass), `bash scripts/check-tom4-rls-posture.test.sh` (all mutation cases incl. Assertion 17 pass), `bash scripts/lint-legal-registers.sh`, `python3 scripts/lint-encryption-posture.py`, `python3 scripts/lint-subprocessors-parity.py`.
3. **Outbox `w17-outbox-v2` unit & contract tests:** `vitest run test/opencode-production-observability.test.ts test/opencode-observability-op-contract.test.ts test/opencode-cap-ledger-capacity.test.ts` + `tsc --noEmit`.
4. **Live W10 `--mode=host-local` (ext4) & `--mode=supabase-ebs` (`soleur-dev`) runs:** Both exit 0 with genuine measured metrics; S1 & S2 pass `>49h` outage floor under measured & conservative `1.2 KiB/ev` projections; prod-ref and loopback DSNs refused fail-closed.
5. **W37 CWV RUM + T47b + `#14417` suites & pins:** `bash scripts/followthroughs/cwv-field-rum-9178.test.sh`, `bash scripts/followthroughs/openrouter-cwv-field-rum-14417.test.sh`, `bash scripts/sentry-events-dataset-pins.test.sh`, `bash tests/scripts/argv-bearer-sweep.test.sh`, `bash scripts/lint-followthrough-varq-ban.sh`.
6. **Repo-wide registration & ratchets:** `bash scripts/lint-orphan-test-suites.sh`, `bash scripts/markdown-lint.sh`, `bash scripts/pre-push-ratchet-lane.sh`.

## Non-Goals

- Enabling `FLAG_OPENCODE_OPENROUTER_BYOK` or `FLAG_OPENCODE_ENGINE` (both remain `0`).
- Spending any external API budget (`$0.00`), minting OpenRouter keys, or touching AppArmor / `server.tf`.
- Publishing `docs/legal/*` or `plugins/soleur/docs/pages/legal/*` (`TC_VERSION` stays `2.6.2`).
- Enrolling `#14417` before Stage-3 PR D UI deploys.
- Estimating `W29` or `W45` (both remain strictly `UNESTIMATED`).
