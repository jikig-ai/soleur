---
feature: feat-one-shot-13641-13702-stage3-ga
date: 2026-12-08
lane: cross-domain
closes: [13641, 13702]
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# Feature: AT4 Diagnostics (#13641), LUKS Readiness & Canary Hardening (#13702), and Stage 3 GA Launch Draft (CMO Beat 2)

## Problem Statement

1. **Opaque AT4 zero-egress failures (`#13641`):** While PR `#13619` (`86b4393d91`) fixed the missing `plugins/soleur/lib/kb-semantic` dependency install in `.github/workflows/main-health-monitor.yml`, `plugins/soleur/test/kb-semantic.test.ts` still asserts bare `expect(probeRun.status).toBe(0)` without printing `probeRun.stderr`/`stdout` or failing fast when `@huggingface/transformers` is absent under `CI=true`. Any future failure prints only `Expected: 0 / Received: 5`.
2. **Ambiguous LUKS readiness triage & missing canary check (`#13702`):** `wl_probe_readyz` (`apps/web-platform/infra/workspaces-luks-emit.sh`) scrapes only `workspaces_writable` and `workspaces_populated`, causing `luks-monitor.sh` (`LUKS_MONITOR_ASSERT_READYZ=1`) to log `FAIL (readyz_not_ready): readyz_writable=true readyz_populated=true` when a worktree or transcript LUKS check fails. Separately, `worktrees_luks_canary_check` (`apps/web-platform/infra/ci-deploy.sh`) drops `.checks.workspaces_writable == true` when `worktrees_on_luks` is present on `/internal/readyz`.
3. **Stage 3 GA launch announcement draft (CMO Beat 2):** ADR-337 Stage 3 hosted semantic retrieval went live on `2026-12-08` (PR `#13716`), and a draft-only, plain-language launch bundle is needed for operator review without risk of automated posting.

## Goals

- Make AT4 zero-egress probe failures immediately self-diagnosing in CI and local `CI=true` runs (`#13641`).
- Surface all four worktree/transcript LUKS readiness booleans through `wl_probe_readyz`, `workspaces_luks_emit()`, `luks-monitor.sh`, `workspaces-cutover.sh`, and runbook §5 (`#13702`).
- Enforce strict boolean `.checks.workspaces_writable == true` in `worktrees_luks_canary_check` on both `probe_absent` and `has_check == "true"` paths while keeping `soleur-web-2` (`workspaces_populated == false`) passing (`#13702`).
- Produce a brand-compliant, jargon-free, non-auto-posting (`status: parked`) CMO Beat 2 launch draft covering Founder Blog, LinkedIn Personal, X/Twitter Ship Tweet, and Discord `#releases` Digest.

## Non-Goals

- External-counsel Trigger `#1` (`knowledge-base/legal/audits/2026-12-counsel-review-13311.md`) — remains intentionally OPEN/deferred under founder risk-acceptance.
- Modifying `apps/web-platform/infra/workspaces-luks.tf` (existing `triggers_replace` hashes re-deliver updated scripts automatically).
- Modifying `2026-12-07-company-notes-disappear-when-you-rephrase.md` or auto-posting Beat 2.

## Functional Requirements

### FR1: Self-Diagnosing AT4 Zero-Egress Probe (`#13641`)
- `plugins/soleur/test/kb-semantic.test.ts` extracts `canResolveTransformers(libDir, deps?)` (checking `LIB_DIR/node_modules/@huggingface/transformers/package.json`, then resolving `./package.json` and bare `@huggingface/transformers`) and fails fast via `assertAt4TransformersAvailable` before spawning `probeScript` when `isCiEnv && !hasResolvableTransformers`, naming `plugins/soleur/lib/kb-semantic` and `npm ci --ignore-scripts`.
- All three AT4 subprocess assertions (`run`, `strictRun`, `probeRun`) format failure output via `formatAt4SubprocessFailure` with `status`, `signal`, `error`, `probeRun`-scoped exit-code meaning (`3`/`4`/`5`), `hasResolvableTransformers`, and `2000`-char tail-biased `stderr`/`stdout` (rendering `<empty>` when empty). `strictRun` checks `strictRun.status === 0 || strictRun.status === null` so signal kills fail loudly.
- Dedicated unit tests cover `canResolveTransformers`, `assertAt4TransformersAvailable`, and `formatAt4SubprocessFailure`.

### FR2: LUKS Readiness 4-Field Surfacing & Runbook §5 (`#13702`)
- `wl_probe_readyz` (`workspaces-luks-emit.sh`) scrapes and exports `WL_READYZ_WORKTREES_ON_LUKS`, `WL_READYZ_WORKTREES_WRITABLE`, `WL_READYZ_TRANSCRIPTS_ON_LUKS`, and `WL_READYZ_TRANSCRIPTS_WRITABLE` with pre-loop and per-attempt `unknown` resets.
- `workspaces_luks_emit()` emits all four scrubbed `readyz_*` tags in its Sentry envelope.
- `luks-monitor.sh` exports and logs all four in `emit_readiness_and_die()` and appends them to `SOLEUR_WORKSPACES_READYZ` (preserving its anchor prefix); `workspaces-cutover.sh:775` appends them on `app_canary` failure.
- `knowledge-base/engineering/operations/runbooks/workspaces-luks-cutover-6604.md` §5 adds the matching triage row (passing `lint-infra-no-human-steps.py`).

### FR3: Canary `workspaces_writable` Gate (`#13702`)
- `worktrees_luks_canary_check` (`apps/web-platform/infra/ci-deploy.sh`) hoists `ws_wr` above `has_check`, standardizes all 5 readiness checks (`ws_wr`, `wt_luks`, `wt_wr`, `tr_luks`, `tr_wr`) on strict boolean `jq -r '.checks.<k> == true'`, enforces `ws_wr == "true"` on both `probe_absent` and `has_check == "true"` paths, logs `workspaces_writable=${ws_wr}` on both pass and rollback, and keeps `soleur-web-2` (`http=503`, `workspaces_populated == false`, `workspaces_writable == true`) passing.

### FR4: CMO Beat 2 Launch Draft (Held from Auto-Posting)
- `knowledge-base/marketing/distribution-content/2026-12-08-kb-semantic-stage3-hosted-ga.md` uses `status: parked`, `publish_date: ""`, `channels: discord, x, linkedin-personal`, exact `CHANNEL_TO_SECTION` headings, `### ` internal headings in `## Founder Blog` (marked do-not-submit-to-HN), General register, zero banned jargon/phrases, and a single plain-word link to `ADR-337` at the end of the blog draft.

## Technical Requirements

### TR1: Shell Strict Mode, Test Harness Seam & Census Guard Parity
- All shell edits remain safe under both `set -euo pipefail` and `set -uo pipefail`, with `:-unknown` defaults on every `WL_READYZ_*` expansion, whitespace-normalized `body_c` matching in `wl_probe_readyz`, zero tempfiles/`trap` changes inside `workspaces-luks-emit.sh`, and zero `grep -q` pipe traps.
- `workspaces-luks-harness.sh` adds opt-in `MON_SENTRY_DSN` and `MON_SENTRY_BODY_FILE` capture (curl `-d` payload only, zero URL/auth logging) so `luks-monitor.test.sh` exercises the end-to-end Sentry tag chain outside `[ -r /etc/default/luks-monitor ]`.
- All exact assertion counts and anti-vacuity floors (`EXPECTED_PASSES`, `LUKS_MONITOR_MIN_PASS`, `MIN_PASS`, `WF_MIN_ASSERTIONS`) are updated cleanly and pass `scripts/guard-vacuity-floor.test.sh`.

### TR2: Observability & Sentry Contract Preservation
- Keep `feature=workspaces-luks`, `op=workspaces-luks-drift`, flat `"tags":{...}`, and exactly 2 `emit_refusal` calls in `workspaces-luks-emit.sh` (verified by `sentry-workspaces-luks-drift-alert-op-contract.test.ts` and `betterstack-send-failed-alert-mutation.test.sh`).
- Keep `luks-monitor.sh` steady-state `OK:` line untouched (`deadman-heartbeat-feeder.test.sh`).

### TR3: Content Pipeline Safety
- `status: parked` guarantees `isReadyDraft` (`content-promotion.ts:181-187`) returns `false` while passing `scripts/lint-distribution-content.sh`, `plugins/soleur/skills/content-writer/scripts/blog-jargon-scan.sh`, and an explicit parked-file pre-merge `bun -e` verification of `distribution-content-format.test.ts` rules (since `distribution-content-format.test.ts:56` skips `status: parked` files).
