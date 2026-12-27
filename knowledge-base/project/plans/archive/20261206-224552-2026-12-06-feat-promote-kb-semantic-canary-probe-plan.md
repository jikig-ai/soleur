---
title: "feat(infra): promote run_kb_semantic_canary_probe to deploy-blocking gate"
type: feat
date: 2026-12-06
slug: feat-promote-kb-semantic-canary-probe
branch: feat-one-shot-promote-kb-semantic-canary-probe
lane: cross-domain
brand_survival_threshold: aggregate pattern
requires_cpo_signoff: false
related_issues: [13311, 13455, 4941, 12525, 1715]
related_prs: [13450, 4941]
---

# feat(infra): Promote `run_kb_semantic_canary_probe` to Deploy-Blocking Gate

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-06
**Sections enhanced:** 6 (`Research Insights`, `Proposed Solution`, `Observability`, `Architecture Decision (ADR/C4)`, `Test Scenarios`, `Dependencies & Risks`)
**Research agents used:** Repo Research Analyst, Learnings & SpecFlow Analyst, Plan Review Panel (DHH / Kieran / Code Simplicity / Sharp Edges), Deepen-Plan Verifier (Precedent-Diff, Verify-the-Negative, Test-Wiring, Check 10 Parser)

### Key Improvements
1. **Preflight Check 10 fix:** Replaced `|` regex alternation in `discoverability_test.command` (rejected by Check 10 Step 10.5 `SUBST_REJECT_RE`) with repeated `grep -F -o -e` literals, indent-anchored `'  CANARY_FAIL_REASON="canary_kb_semantic_probe_failed"'` to prevent comment double-matching, and tightened `expected_output` to the single non-vacuous literal `"canary_kb_semantic_probe_failed"`.
2. **Test-wiring realism for fragment 07 (`KB-2`, `KB-5`, `KB-6`, `KB-9`):** Caught that `PM_STOPRM_CANARY_TWICE` is unset at `ci-deploy-test-02-core-deploy-canary.sh:587` and `$IL_DIR` is deleted at `ci-deploy-test-02-core-deploy-canary.sh:1945`; specified self-contained `KB_STOPRM_CANARY_TWICE` and a self-contained TLS helper setting `INNGEST_LINK_DIR="$d/inngest-link"`, `MOCK_IL_RUN_LOG="$d/il.runs"` (required by `ci-deploy-test-01:1378` `${MOCK_IL_RUN_LOG:?}`), `MOCK_GAK_PRD_BODY`, `MOCK_DOCKER_MODE="apparmor-trace"`, and `MOCK_IL_CANARY=1`, plus anchored 2-line mutation needles with `! cmp -s` landed-mutation checks in `KB-9`.
3. **Complete merge-to-production workflow inventory & ADR-337 sync:** Added the explicit production-mutation impact summary covering all 4 triggered workflows (`apply-deploy-pipeline-fix.yml`, `web-platform-release.yml`, `apply-web-platform-infra.yml`, `validate-vector-config.yml`) and included `ADR-337` `## Status`, `### 5` heading dates, §5 item 7, and §6 cross-references.

### New Considerations Discovered
- Node 22's `node:sqlite` writes `ExperimentalWarning: SQLite is an experimental feature` to stderr, which merges into `$out` via `2>&1`; exit-code-only classification on `probe_rc == 0` (pinned by `KB-7`) prevents false production rollbacks.
- `ci-deploy-test-06-ghcr-retirement-key-overlay.sh` (`7.11b`) pins the exact 4-line `github_app_key_canary_check` block (`ci-deploy.sh:5974-5977`) including its comment, and `ci-deploy-test-03-sdk-bash-smoke-state.sh` (`SBS-12e`) pins the line immediately above `run_sdk_bash_smoke || true` to `if [[ "$CANARY_HEALTHY" == "true" ]]; then`. Both stay green by placing `run_kb_semantic_canary_probe` in its own `if` block between `inngest_link_canary_check` and the `run_sdk_bash_smoke` block.

## Overview

Promote `run_kb_semantic_canary_probe` in `apps/web-platform/infra/ci-deploy.sh` from a non-blocking dark-launch check (`|| true`) to a deploy-blocking canary gate per binding **CTO Ruling T2 (2026-12-06)** (recorded verbatim in `knowledge-base/project/specs/feat-one-shot-promote-kb-semantic-canary-probe/decision-challenges.md`), now that the `#13455` 72-hour hosted KB semantic OOM soak passed (`EXIT_CODE=0`, 72+ deploys passing, `anchor_ts=2026-12-03 19:47:48.697652`, `age_s=262197`, `post_anchor_bad_canary=0`, `bs_oom=0`, `sentry_restarts=0`, `sentry_kb_errors=0`).

When `kb-semantic-canary-probe.mjs` fails with a non-infrastructure exit code, the deploy refuses promotion (`CANARY_HEALTHY=false`, `CANARY_FAIL_REASON="canary_kb_semantic_probe_failed"`), tears down only `soleur-web-platform-canary` while keeping the live production container serving, logs the failure and rollback lines to journald/Better Stack, writes `exit_code=1` + `reason=canary_kb_semantic_probe_failed` to the deploy state file, and exits `1`. Probe absence (`pre_rc != 0`, `verdict=probe_absent`) and `#4941` infrastructure exit codes (`124`, `125`, `126`, `127`, `137`, `143` -> `verdict=infra_error`) remain non-blocking (`return 0`). The gate runs after `inngest_link_canary_check` and before `run_sdk_bash_smoke || true`.

## Problem Statement / Motivation

During Stage 3 dark launch (`#13311`, PR `#13450`), `run_kb_semantic_canary_probe` was wired as `run_kb_semantic_canary_probe || true` inside the non-blocking dark-launch block alongside `run_sdk_bash_smoke || true` (`wg-dark-launch-deploy-gates`). As CTO Ruling T2 noted, `run_kb_semantic_canary_probe` emits only journald rows (zero Better Stack alert rules exist for it in `apps/web-platform/infra/betterstack-logs-alerts.tf`), so a broken Docker build (corrupted baked ONNX weights manifest, broken `@huggingface/transformers` package resolution, or broken `node:sqlite` FTS5) would silently promote to production without failing the release. Because `kb-semantic-canary-probe.mjs` checks deterministic, zero-network Docker build-time invariants at `<15 MiB` RSS and has passed 72+ consecutive production deploys across the `#13455` 72h soak, promoting it to deploy-blocking closes the blind promotion gap while keeping rollbacks to pre-Stage-3 images and `#4941` transient infra errors safe.

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues/PRs verified live (`gh`):** `#13455` (`CLOSED`, *Follow-through (72h OOM soak): Stage 3 KB semantic hosted rollout (#13311)*), `#13311` (`CLOSED` by PR `#13450`), `#4941` (`MERGED`, *fix(infra): revert too-strict canary bwrap userns/proc probe (unblock deploys)*).
- **Target symbols verified on `origin/main`:**
  - `apps/web-platform/infra/ci-deploy.sh` › `run_kb_semantic_canary_probe` (`:3513-3542`, currently always returns `0` with `non_blocking=true`) and call site `:5994` (`run_kb_semantic_canary_probe || true` inside the `run_sdk_bash_smoke` block).
  - `apps/web-platform/scripts/kb-semantic-canary-probe.mjs` (`runCanaryProbe`, exits `0` with `{"verdict":"ok",...}` on stdout or exits `1` with `{"verdict":"fail",...}` on stderr; zero network, zero `$HOME` read, `<15 MiB` RSS).
  - `apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh` (`:852-861`, `MOCK_KB_SEMANTIC_PROBE_*` mock handler).
  - `apps/web-platform/infra/ci-deploy-test-07-relay-hostkey-footer.sh` (`:631`, `CI_DEPLOY_ASSERT_FLOOR=834`).
  - `scripts/followthroughs/kb-semantic-oom-soak-13311.sh` (`:97, :115`, matches exact prefix `'KB_SEMANTIC_CANARY_PROBE verdict=ok '` with trailing space).
- **ADR corpus check:** `knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md` (`## Status`, §5 item 5 & §6) currently describes `run_kb_semantic_canary_probe || true` as non-blocking dark-launch; this plan amends ADR-337 per CTO Ruling T2.
- **Collision pre-check (`collision-precheck.sh 13455`):** `prs=none` (zero open colliding PRs). Foreign processes (`test-all.sh`) belonged to an unrelated worktree (`feat-git-data-nbde-unlock`).

### Mechanism Minimality Gate (Phase 0.6b)

**Property List (observable outcomes):**
1. A Stage 3 canary image whose `kb-semantic-canary-probe.mjs` exits with a non-infra non-zero code blocks promotion (`CANARY_HEALTHY=false`, `CANARY_FAIL_REASON="canary_kb_semantic_probe_failed"`), tears down only `soleur-web-platform-canary` (live `soleur-web-platform` untouched), logs `KB_SEMANTIC_CANARY_PROBE verdict=fail rc=<N> blocking=true detail=<out>` and `DEPLOY_ROLLBACK: ... (reason=canary_kb_semantic_probe_failed)`, writes `exit_code=1` / `reason=canary_kb_semantic_probe_failed` via `final_write_state`, and exits `1`.
2. A pre-Stage-3 rollback image where the `test -f` pre-check exits non-zero (`pre_rc != 0`) logs `KB_SEMANTIC_CANARY_PROBE verdict=probe_absent pre_rc=<N> non_blocking=true`, returns `0`, never invokes `node`, and allows the deploy to proceed.
3. Any `#4941` infrastructure exit code (`124`, `125`, `126`, `127`, `137`, `143`) from the probe exec logs `KB_SEMANTIC_CANARY_PROBE verdict=infra_error rc=<N> non_blocking=true detail=<out>`, returns `0`, leaves `CANARY_FAIL_REASON` untouched, and never falsely rolls back a healthy deploy.
4. A passing probe (`probe_rc == 0`) logs `KB_SEMANTIC_CANARY_PROBE verdict=ok rc=0 blocking=true detail=<out>` (preserving the `KB_SEMANTIC_CANARY_PROBE verdict=ok ` prefix required by `kb-semantic-oom-soak-13311.sh`) and returns `0`.
5. The blocking gate executes after `inngest_link_canary_check` and before `run_sdk_bash_smoke || true`, inside its own `if [[ "$CANARY_HEALTHY" == "true" ]] && ! run_kb_semantic_canary_probe; then CANARY_HEALTHY=false; fi` block so: (a) an earlier gate failure skips it without clobbering `CANARY_FAIL_REASON`, (b) a KB semantic gate failure skips `run_sdk_bash_smoke`, and (c) `SBS-12e` (`prev_line == 'if [[ "$CANARY_HEALTHY" == "true" ]]; then'` above `run_sdk_bash_smoke || true`) stays green.
6. The registered `apps/web-platform/infra/ci-deploy.test.sh` battery pins all four verdicts, all six `#4941` exit codes, rollback isolation, ordering (runtime + source), and `CI_DEPLOY_ASSERT_FLOOR` exact count with zero slack.

**Cut List (mechanisms rejected before design):**
- *New Better Stack alert rule / Terraform edit* -> Property 1 (failure visibility) -> already covered by `final_write_state 1 "canary_kb_semantic_probe_failed"` + `.github/workflows/web-platform-release.yml` hard-failing the deploy with `::error::ci-deploy.sh exited 1 (reason=canary_kb_semantic_probe_failed, ...)` plus Better Stack `SYSLOG_IDENTIFIER=ci-deploy` logs; out of CTO Ruling T2 scope.
- *New standalone `*.test.sh` or `ci-deploy-test-08-*.sh` file* -> Property 6 (test registration) -> `apps/web-platform/infra/sandbox-canary-soak.test.sh` (`OUTER_COMMON_EXCLUDES`) hardcodes fragments `01..07`, and `ci-deploy-test-07-relay-hostkey-footer.sh` (640 lines / 59 KB) already runs inside the registered `ci-deploy.test.sh` suite with all mocks pre-wired.
- *JSON-parsing `$out` on `probe_rc == 0`* -> rejected -> `ci-deploy.sh` captures `2>&1` and Node 22 `node:sqlite` emits `ExperimentalWarning: SQLite is an experimental feature` on stderr, which would false-rollback every production deploy if `$out` were parsed as strict JSON.

### Verify-the-Negative Audit (Deepen-Plan §4.45)

| Negative Claim | Verdict | Live Evidence (`file:line`) |
|---|---|---|
| `kb-semantic-canary-probe.mjs` reads zero secrets, zero `$HOME`, zero network | confirms | `apps/web-platform/scripts/kb-semantic-canary-probe.mjs:21-53`, `lib/kb-semantic/paths.mjs:298-325` (`resolveModelDir`), `lib/kb-semantic/embedder.mjs:97-296` (`verifyModelDirIntegrity`) |
| `cat-deploy-state.sh` has zero `CANARY_FAIL_REASON` enum allowlist | confirms | `apps/web-platform/infra/cat-deploy-state.sh:912-932,963` passes `.reason` verbatim; `ci-deploy.sh:918-919` formats `"reason":"%s"` directly |
| `betterstack-logs-alerts.tf` has zero `KB_SEMANTIC_CANARY_PROBE` alert rules | confirms | `grep -niE 'kb.semantic\|KB_SEMANTIC' apps/web-platform/infra/betterstack-logs-alerts.tf` -> 0 matches across 2,687 lines |
| Existing `canary-probe-set.md` anchors checked by alert drift guards remain untouched | confirms | `#blocking-bwrap-sandbox-probe--reading-its-self-report-8016-pr-8026` and `#sdk-bash-smoke-and-the-helper_userns_eperm-denial-10445` checked by `bwrap-probe-rollback-alert.test.sh:268-304` and `faithful-canary-sandbox-alert.test.sh:345-399` |
| `run_kb_semantic_canary_probe` never targets live `soleur-web-platform` | confirms | `apps/web-platform/infra/ci-deploy.sh:3519,3521,3530` binds `local ctr="soleur-web-platform-canary"` and passes `"$ctr"` to both `docker exec` calls |
| Zero remaining `run_kb_semantic_canary_probe \|\| true` call sites after edit | confirms | Single existing call site at `apps/web-platform/infra/ci-deploy.sh:5994` |
| `sandbox-canary-soak.test.sh` hardcodes `ci-deploy-test-01..07` | confirms | `apps/web-platform/infra/sandbox-canary-soak.test.sh:125-140` (`OUTER_COMMON_EXCLUDES`) |

### Key Codebase & Learning Anchors

- **Critical existing pins (must not break):**
  - `apps/web-platform/infra/ci-deploy-test-03-sdk-bash-smoke-state.sh` (`SBS-12e`, `:479-488`): asserts `smoke_src - 1` (immediately above `run_sdk_bash_smoke || true`) equals literally `if [[ "$CANARY_HEALTHY" == "true" ]]; then`.
  - `apps/web-platform/infra/ci-deploy-test-06-ghcr-retirement-key-overlay.sh` (`7.11b`, `:1421-1434`): exact 4-line match on the `# #8609 (plan §3.3): ...` comment + `github_app_key_canary_check` block (`ci-deploy.sh:5974-5977`) — leave untouched.
  - `apps/web-platform/infra/inngest-link-resolver.test.sh` (`wiring` checks, `:1601-1620`): asserts `L_GAK < L_LAYER5 < L_SWAP`.
  - `apps/web-platform/infra/ci-deploy-test-02-core-deploy-canary.sh` (`DOCKER_TRACE`, `:545,559`): expects exact trace `"image|pull|stop|rm|run|run|exec|exec|stop|rm|stop|rm|ps|run"` on success and `"image|pull|stop|rm|run|run|exec|exec|stop|rm"` on rollback; keeping the `*kb-semantic-canary-probe.mjs*` mock interceptor before `case "$mode"` preserves all existing trace rows.
  - `apps/web-platform/infra/sandbox-canary-soak.test.sh` (`OUTER_COMMON_EXCLUDES`, `:125-140`): hardcodes `ci-deploy-test-01..07`.
- **Mock edge case found:** `apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh:859` uses `${MOCK_KB_SEMANTIC_PROBE_OUT:-$_kb_probe_default}`, which substitutes the default `ok` JSON when `MOCK_KB_SEMANTIC_PROBE_OUT=""`. Switching to `+x` expansion (or `${MOCK_KB_SEMANTIC_PROBE_OUT-$_kb_probe_default}`) lets tests exercise empty probe output cleanly.
- **Shell linter constraints:**
  - `scripts/lint-shell-capture-exit.py` (S1–S4): keep `if ...; then rc=0; else rc=$?; fi`, guard any `grep` captures with `|| true`, and end every non-predicate function with explicit `return 0` / `return 1`.
  - `scripts/lint-trap-tempfile-ownership.py`: use bare `mktemp -d` (never `/tmp/...`), never append cleanup arrays inside `$(...)`.
  - `scripts/lint-art30-reverification.sh`: do not touch `--log-driver`, `--log-opt`, or `--restart` lines in `ci-deploy.sh`.
  - `review-scan-gate.sh` (30s `shellcheck --norc`): placing new rows in `ci-deploy-test-07-relay-hostkey-footer.sh` (59 KB) stays fast; declare `local d; d="$(mktemp -d)"` (avoid SC2155).
- **Institutional learnings applied:**
  - `#4932 -> #4941` false-rollback guard (`2026-06-04-cron-silence-was-bwrap-userns-drift-not-turn-budget.md`).
  - Guard vacuity & `.reason` assertions (`2026-07-19-a-self-graded-mutation-battery-went-vacuous-twice-in-one-pr-and-the-two-producer-count-that-fixed-it.md`, `engineering/2026-12-02-kb-semantic-stage2-deps-dir-recall-wrapper-and-guard-vacuity.md`).
  - `env -i` credential isolation on canary `docker exec` (`security-issues/2026-10-09-docker-exec-inherits-the-canarys-prod-env-scrub-with-env-i.md`).
  - `CI_DEPLOY_ASSERT_FLOOR` zero-slack ratchet (`2026-10-12-a-sudo-denial-signature-must-name-both-flavors-and-a-one-form-census-is-a-sieve.md`).
  - Stage 3 bash/lint lessons (`engineering/2026-12-03-kb-semantic-stage3-hosted-singleton-art17-prune-and-flagsmith-env-guard.md`).
- **Merge-to-production workflow inventory:** **Does merging THIS alone mutate production? Yes** — `.github/workflows/apply-deploy-pipeline-fix.yml` (push trigger on `apps/web-platform/infra/ci-deploy.sh`) delivers `/usr/local/bin/ci-deploy.sh` atomically to `web-1` (via `/hooks/infra-config` + sha256 verify) and `web-2` (via bastion forward + sha256 verify); `.github/workflows/web-platform-release.yml` (`apps/web-platform/**`) builds and deploys `web-platform` serialized with `apply-deploy-pipeline-fix.yml` via `concurrency: group: web-1-swap`; `.github/workflows/apply-web-platform-infra.yml` (`apps/web-platform/infra/**`) runs a no-op push apply (zero `.tf` edits); and `.github/workflows/validate-vector-config.yml` (`apps/web-platform/infra/*.sh`) validates CI-only.

## Open Code-Review Overlap

None (queried open `code-review` GitHub issues against all planned files; zero matches).

## Proposed Solution

### 1. Promote `run_kb_semantic_canary_probe` in `apps/web-platform/infra/ci-deploy.sh`

Update `run_kb_semantic_canary_probe` (`ci-deploy.sh` › `run_kb_semantic_canary_probe`) to:

```bash
# run_kb_semantic_canary_probe: BLOCKING canary gate (#13311, ADR-337; promoted per CTO Ruling T2, 2026-12-06
# after #13455 72h OOM soak passed). Runs weight-free integrity, module-resolve, and node:sqlite FTS5
# verification inside the canary container without loading ONNX weights (<15 MiB RSS within 1536m cap).
# Pre-check absence (`pre_rc != 0`, verdict=probe_absent) and #4941 infra exit codes
# (124/125/126/127/137/143, verdict=infra_error) stay non-blocking (return 0) so rollbacks to
# pre-Stage-3 images and transient daemon/timeout/OOM-killer hiccups never falsely roll back deploys.
# Any other non-zero exit blocks promotion (sets canary_kb_semantic_probe_failed and returns 1).
KB_SEMANTIC_CANARY_PROBE="${KB_SEMANTIC_CANARY_PROBE:-/app/scripts/kb-semantic-canary-probe.mjs}"
KB_SEMANTIC_CANARY_PROBE_TIMEOUT="${KB_SEMANTIC_CANARY_PROBE_TIMEOUT:-15}"
run_kb_semantic_canary_probe() {
  local ctr="soleur-web-platform-canary"
  local pre_rc=0 probe_rc=0 out=""
  if timeout "$KB_SEMANTIC_CANARY_PROBE_TIMEOUT" docker exec "$ctr" /bin/sh -c 'test -f "$1"' sh "$KB_SEMANTIC_CANARY_PROBE" >/dev/null 2>&1 200>&-; then
    pre_rc=0
  else
    pre_rc=$?
  fi
  if [[ "$pre_rc" -ne 0 ]]; then
    logger -t "$LOG_TAG" "KB_SEMANTIC_CANARY_PROBE verdict=probe_absent pre_rc=${pre_rc} non_blocking=true" || true
    return 0
  fi
  if out="$(timeout "$KB_SEMANTIC_CANARY_PROBE_TIMEOUT" docker exec "$ctr" env -i PATH=/usr/local/bin:/usr/bin:/bin node "$KB_SEMANTIC_CANARY_PROBE" 2>&1 200>&-)"; then
    probe_rc=0
  else
    probe_rc=$?
  fi
  out="$(printf '%s' "$out" | LC_ALL=C tr '\r\n' '  ' | LC_ALL=C tr -cd '\040-\176' | LC_ALL=C cut -c1-240)" || out=""
  if [[ "$probe_rc" -eq 0 ]]; then
    logger -t "$LOG_TAG" "KB_SEMANTIC_CANARY_PROBE verdict=ok rc=0 blocking=true detail=${out}" || true
    return 0
  fi
  case "$probe_rc" in
    124|125|126|127|137|143)
      logger -t "$LOG_TAG" "KB_SEMANTIC_CANARY_PROBE verdict=infra_error rc=${probe_rc} non_blocking=true detail=${out}" || true
      return 0
      ;;
  esac
  logger -t "$LOG_TAG" "KB_SEMANTIC_CANARY_PROBE verdict=fail rc=${probe_rc} blocking=true detail=${out}" || true
  CANARY_FAIL_REASON="canary_kb_semantic_probe_failed"
  return 1
}
```

### 2. Move Call Site After `inngest_link_canary_check` and Before `run_sdk_bash_smoke || true`

In the `web-platform` deploy arm of `apps/web-platform/infra/ci-deploy.sh` (preserving `github_app_key_canary_check`'s exact 4-line block for test `7.11b` and preserving `if [[ "$CANARY_HEALTHY" == "true" ]]; then` directly above `run_sdk_bash_smoke || true` for test `SBS-12e`):

```bash
    # #10136 (canary-probe-set.md layer 5): ...
    if [[ "$CANARY_HEALTHY" == "true" ]] && ! inngest_link_canary_check; then
      CANARY_HEALTHY=false
    fi

    # #13311 (ADR-337; promoted per CTO Ruling T2, 2026-12-06 after #13455 72h OOM soak passed):
    # weight-free KB semantic canary gate (baked model SHA256 integrity, @huggingface/transformers
    # resolution, node:sqlite FTS5). Runs after inngest_link_canary_check and before non-blocking
    # run_sdk_bash_smoke || true. probe_absent (pre_rc != 0) and #4941 infra exit codes
    # (124/125/126/127/137/143) remain non-blocking (return 0).
    if [[ "$CANARY_HEALTHY" == "true" ]] && ! run_kb_semantic_canary_probe; then
      CANARY_HEALTHY=false
    fi

    # Deploy-time SDK Bash smoke (#10453) — NON-BLOCKING dark-launch ...
    if [[ "$CANARY_HEALTHY" == "true" ]]; then
      run_sdk_bash_smoke || true
    fi
```

### 3. Update Mock & Add Comprehensive Tests in `ci-deploy.test.sh`

- In `apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh`, switch `MOCK_KB_SEMANTIC_PROBE_OUT` from `:-` to `${MOCK_KB_SEMANTIC_PROBE_OUT+x}` (or `${MOCK_KB_SEMANTIC_PROBE_OUT-$_kb_probe_default}`) so empty output can be tested cleanly, while keeping the mock handler before `case "$mode"` so existing `DOCKER_TRACE` assertions are untouched.
- In `apps/web-platform/infra/ci-deploy-test-07-relay-hostkey-footer.sh` (right before `CI_DEPLOY_ASSERT_FLOOR`), add the `KB-1..KB-9` test battery (detailed in `## Test Scenarios`) covering every verdict, all six `#4941` exit codes, canary-only teardown, `run_sdk_bash_smoke` skip on failure, runtime + static ordering relative to `inngest_link_canary_check` and `run_sdk_bash_smoke`, earlier gate short-circuit, Node 22 stderr warning tolerance, `env -i` + `200>&-` + canary-only pins, and anchored mutation checks, and bump `CI_DEPLOY_ASSERT_FLOOR` from `834` to the exact measured passing `TOTAL`.

### 4. Sync Architecture & Runbook Docs

- Amend `knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md`: update `## Status` (note `#13455` 72h OOM soak passed and `run_kb_semantic_canary_probe` promoted to deploy-blocking; remaining adopting until `role-prd` flips), update `### 5` heading date list (`2026-12-01, 2026-12-02, 2026-12-03 & 2026-12-06`), add **§5 item 7** recording CTO Ruling T2 (2026-12-06), and cross-reference §5 item 5 & §6 Stage 3 bullet.
- Update `knowledge-base/engineering/operations/runbooks/canary-probe-set.md`: add Layer 6 row to `## Layered probes` and a concise decode subsection documenting `canary_kb_semantic_probe_failed` and the four verdicts (`ok`, `fail`, `probe_absent`, `infra_error`), leaving all existing headings/anchors untouched.

## Files to Edit

- `apps/web-platform/infra/ci-deploy.sh` — promote `run_kb_semantic_canary_probe` to deploy-blocking (`CANARY_FAIL_REASON="canary_kb_semantic_probe_failed"`, `return 1`), keep `pre_rc != 0` (`verdict=probe_absent`) and `#4941` exit codes (`124/125/126/127/137/143` -> `verdict=infra_error`) non-blocking (`return 0`), and place the blocking `if` block after `inngest_link_canary_check` and before `run_sdk_bash_smoke || true`.
- `apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh` — fix `MOCK_KB_SEMANTIC_PROBE_OUT` empty-string handling and refresh the mock header comment.
- `apps/web-platform/infra/ci-deploy-test-07-relay-hostkey-footer.sh` — add the `KB-1..KB-9` test battery and bump `CI_DEPLOY_ASSERT_FLOOR` to exact measured `TOTAL`.
- `knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md` — update `## Status`, `### 5` heading dates, add §5 item 7 (CTO Ruling T2, 2026-12-06), and cross-reference §5 item 5 & §6.
- `knowledge-base/engineering/operations/runbooks/canary-probe-set.md` — add Layer 6 row and decode subsection for `canary_kb_semantic_probe_failed` without modifying existing anchors.

## Files to Create

None.

## Implementation Phases

### Phase 1: RED Tests & Mock Fix

- Update `apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh` (empty-output mock fix).
- Add the `KB-1..KB-9` test battery to `apps/web-platform/infra/ci-deploy-test-07-relay-hostkey-footer.sh` and confirm the new blocking/ordering/`#4941` rows fail against the unpromoted `ci-deploy.sh` (`cq-write-failing-tests-before`).

### Phase 2: Promote `run_kb_semantic_canary_probe` in `ci-deploy.sh`

- Update `run_kb_semantic_canary_probe` and its call site in `apps/web-platform/infra/ci-deploy.sh`.
- Raise `CI_DEPLOY_ASSERT_FLOOR` in `apps/web-platform/infra/ci-deploy-test-07-relay-hostkey-footer.sh` to the exact measured `TOTAL` with a ledger comment.

### Phase 3: ADR-337 & Canary Runbook Sync + Full Verification

- Amend `ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md` and `canary-probe-set.md`.
- Run `apps/web-platform/infra/ci-deploy.test.sh`, `apps/web-platform/infra/inngest-link-resolver.test.sh`, `apps/web-platform/infra/sandbox-canary-soak.test.sh`, `apps/web-platform/test/infra/bwrap-probe-rollback-alert.test.sh`, `apps/web-platform/test/infra/faithful-canary-sandbox-alert.test.sh`, `scripts/followthroughs/kb-semantic-oom-soak-13311.test.sh`, `plugins/soleur/test/c4-count-parity.test.sh`, `shellcheck --norc`, `scripts/lint-shell-capture-exit.py`, `scripts/lint-trap-tempfile-ownership.py`, `scripts/lint-shell-trace-credential-refusal.py`, and `scripts/lint-art30-reverification.sh`.

## Technical Considerations

- **Architecture impacts:** Promotes an existing dark-launched canary probe to an enforced Layer 6 deploy gate; no new services, containers, credentials, network paths, or Terraform resources.
- **Performance implications:** Weight-free probe (`<15 MiB` RSS, `<500 ms` typical, bounded by `KB_SEMANTIC_CANARY_PROBE_TIMEOUT=15` s); zero runtime impact on serving traffic.
- **Security considerations:** Preserves `env -i PATH=/usr/local/bin:/usr/bin:/bin` (no production secrets exposed to the probe child), closes flock FD `200>&-`, targets only `soleur-web-platform-canary`, sanitizes stdout/stderr to 240 printable ASCII bytes via `LC_ALL=C tr`/`cut` with `|| out=""`, and uses a fixed literal `CANARY_FAIL_REASON="canary_kb_semantic_probe_failed"` in `write_state`.
- **NFR impacts:** Strengthens **NFR-048** (*Local Semantic Retrieval & Index Integrity*) in `knowledge-base/engineering/architecture/nfr-register.md` by making baked-image integrity (`MODEL_MANIFEST` SHA256), `@huggingface/transformers` resolution, and `node:sqlite` FTS5 availability enforced pre-swap gates on every web-platform deploy.

## User-Brand Impact

- **If this lands broken, the user experiences:** On a false-positive defect (e.g., a `#4941` transient daemon/timeout exit code or pre-Stage-3 `probe_absent` blocking promotion), production releases and emergency rollbacks stall while the previous container keeps serving; on a false-negative defect (failing to block a corrupted Stage 3 image), hosted KB semantic search degrades gracefully to lexical `searchKb()` with debounced Sentry warnings and zero crash or data loss.
- **If this leaks, the user's data / workflow / money is exposed via:** No user data, credentials, or secrets enter `run_kb_semantic_canary_probe` (`env -i` scrubs the canary environment before invoking `node`, and the probe inspects only baked model files and an in-memory `:memory:` SQLite FTS5 table); the sanitized 240-char ASCII `detail=` log line carries only static probe JSON.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** A broken deploy gate affects release velocity and recovery across deploys (aggregate operational pattern) rather than causing an immediate single-user data breach or live-serving outage, because canary rollback keeps the prior healthy container serving and `kb-semantic-service.ts` fails closed to lexical search.

## Observability

```yaml
liveness_signal:
  what: "Per-deploy KB_SEMANTIC_CANARY_PROBE verdict=ok|fail|probe_absent|infra_error syslog line (SYSLOG_IDENTIFIER=ci-deploy) and /hooks/deploy-status terminal exit_code + reason JSON"
  cadence: "per-deploy (every web-platform release and rollback on web-1 and web-2)"
  alert_target: "GitHub Actions web-platform-release.yml hard failure (::error::ci-deploy.sh exited 1 (reason=canary_kb_semantic_probe_failed, tag=...)) + release failure notification"
  configured_in: "apps/web-platform/infra/ci-deploy.sh (run_kb_semantic_canary_probe + rollback branch) and .github/workflows/web-platform-release.yml (deploy-status polling loop)"

error_reporting:
  destination: "Layer 1: /hooks/deploy-status (.reason=canary_kb_semantic_probe_failed, .exit_code=1) + GitHub Actions release run; Layer 2: Better Stack Logs (SYSLOG_IDENTIFIER=ci-deploy via vector.service); Layer 3: Sentry web-platform via SENTRY_DSN for runtime kb-semantic-service.ts degradation (feature=kb-semantic-search)"
  fail_loud: "KB_SEMANTIC_CANARY_PROBE verdict=fail rc=<N> blocking=true detail=<sanitized-probe-json> followed by DEPLOY_ROLLBACK: canary failed for <image>:<tag> (reason=canary_kb_semantic_probe_failed), keeping previous version and exit 1"

failure_modes:
  - mode: "Baked model SHA256 mismatch, @huggingface/transformers resolve failure, or node:sqlite FTS5 failure inside canary container"
    detection: "In-container kb-semantic-canary-probe.mjs prints structured JSON {verdict:'fail',code,message} and exits 1; host logs KB_SEMANTIC_CANARY_PROBE verdict=fail rc=1 blocking=true detail=... and DEPLOY_ROLLBACK (reason=canary_kb_semantic_probe_failed); /hooks/deploy-status records exit_code=1 reason=canary_kb_semantic_probe_failed"
    alert_route: "web-platform-release.yml fails loud with ::error:: annotation and release-failure alert; queryable without SSH via /hooks/deploy-status and scripts/betterstack-query.sh --grep KB_SEMANTIC_CANARY_PROBE"
  - mode: "Pre-Stage-3 rollback image missing /app/scripts/kb-semantic-canary-probe.mjs"
    detection: "In-container test -f pre-check returns pre_rc!=0; host logs KB_SEMANTIC_CANARY_PROBE verdict=probe_absent pre_rc=<N> non_blocking=true and returns 0"
    alert_route: "Non-blocking by design (safe rollback); inspectable in Better Stack via scripts/betterstack-query.sh --grep KB_SEMANTIC_CANARY_PROBE"
  - mode: "Transient #4941 infrastructure exit code (124 timeout, 125 daemon, 126 not-executable, 127 not-found, 137 SIGKILL/OOM, 143 SIGTERM)"
    detection: "Host classifies probe_rc in {124,125,126,127,137,143} and logs KB_SEMANTIC_CANARY_PROBE verdict=infra_error rc=<N> non_blocking=true detail=<out> and returns 0"
    alert_route: "Non-blocking by design (false-rollback guard); inspectable in Better Stack via scripts/betterstack-query.sh --grep 'KB_SEMANTIC_CANARY_PROBE verdict=infra_error'"

logs:
  where: "Host journald (logger -t ci-deploy, SYSLOG_IDENTIFIER=ci-deploy) shipped by vector.service to Better Stack Logs (soleur-prd hot + S3 archive)"
  retention: "Better Stack hot retention + S3 archive (30d+ queryable via scripts/betterstack-query.sh and remote()/s3Cluster() UNION)"

discoverability_test:
  command: grep -F -o -e '  CANARY_FAIL_REASON="canary_kb_semantic_probe_failed"' -e 'KB_SEMANTIC_CANARY_PROBE verdict=ok ' -e 'KB_SEMANTIC_CANARY_PROBE verdict=fail ' -e 'KB_SEMANTIC_CANARY_PROBE verdict=probe_absent ' -e 'KB_SEMANTIC_CANARY_PROBE verdict=infra_error ' apps/web-platform/infra/ci-deploy.sh
  expected_output: "canary_kb_semantic_probe_failed"
```

## Architecture Decision (ADR/C4)

### ADR

Amend `knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md` (`## Status`, `### 5` heading dates, new §5 item 7, and cross-references in §5 item 5 & §6) to record CTO Ruling T2 (2026-12-06) promoting `run_kb_semantic_canary_probe` in `apps/web-platform/infra/ci-deploy.sh` from non-blocking dark-launch to a deploy-blocking Layer 6 canary gate now that `#13455` passed.

### C4 views

No C4 impact. All three model files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) were read in full and `bash plugins/soleur/test/c4-count-parity.test.sh` passed (`13/13`):
- **External human actors checked:** `founder` (already modeled; receives existing release-failure notifications).
- **External systems / vendors checked:** `github` (CI/release), `betterstack` (Logs), `sentry` (error reporting), `cloudflare` (`tunnel` -> `hetzner`) — all already modeled, zero new vendor edges.
- **Containers / data stores checked:** `platform.webapp.api` (already documents ADR-337 Stage 3 and baked `/usr/local/share/soleur/models/` weights), `platform.infra.hetzner` (runs `ci-deploy.sh`), `platform.plugin.kbSemantic` — no new containers, stores, or components.
- **Actor <-> surface access relationships checked:** Unchanged; `ci-deploy.sh` already executes on `web-1`/`web-2` via `tunnel -> hetzner` and ships logs via `vector.service -> betterstack`.
- **Embedded count parity:** `plugins/soleur/test/c4-count-parity.test.sh` 13/13 PASS (zero workflow/monitor/agent count shifts).

### Sequencing

Effective immediately on merge to `main`: `apply-deploy-pipeline-fix.yml` delivers `/usr/local/bin/ci-deploy.sh` to `web-1` and `web-2`, serialized with `web-platform-release.yml` on `concurrency: group: web-1-swap`; `apply-web-platform-infra.yml` runs a no-op push apply (zero `.tf` edits); `validate-vector-config.yml` runs CI-only.

## Guard Contract

### Guard 1 — Blocking KB Semantic Canary Gate and `#4941` Non-Blocking Boundary

**Property.** Any non-infrastructure failure of `kb-semantic-canary-probe.mjs` blocks canary promotion with `CANARY_FAIL_REASON="canary_kb_semantic_probe_failed"` after `inngest_link_canary_check` and before `run_sdk_bash_smoke || true`, while probe absence (`pre_rc != 0`) and every `#4941` infrastructure exit code (`124`, `125`, `126`, `127`, `137`, `143`) remain non-blocking.

**Assembly.** The single pre-swap canary promotion chokepoint in `apps/web-platform/infra/ci-deploy.sh` (`web-platform` deploy arm: `CANARY_HEALTHY` gate chain -> `run_kb_semantic_canary_probe` -> `run_sdk_bash_smoke || true` -> swap vs rollback at `final_write_state 1 "$CANARY_FAIL_REASON"`), exercised end-to-end and statically pinned by the registered `apps/web-platform/infra/ci-deploy.test.sh` suite (`ci-deploy-test-01-bootstrap-and-mocks.sh` + `ci-deploy-test-07-relay-hostkey-footer.sh` + `CI_DEPLOY_ASSERT_FLOOR`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Change `run_kb_semantic_canary_probe` failure branch from `return 1` to `return 0` (or keep `run_kb_semantic_canary_probe \|\| true` at the call site) | RED |
| 2 | Bypass dispatch of the `KB-*` test block (0 rows executed) or drop a test row without adjusting `CI_DEPLOY_ASSERT_FLOOR` | RED |
| 3 | Remove a second `#4941` infra exit code (e.g. `137` or `143`) from the `case "$probe_rc"` allowlist while keeping `124` non-blocking | RED |
| 4 | Change the `pre_rc != 0` (`probe_absent`) branch from `return 0` to `return 1` | RED |
| 5 | Reorder `run_kb_semantic_canary_probe` after `run_sdk_bash_smoke \|\| true` or before `inngest_link_canary_check` | RED |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Promote `run_kb_semantic_canary_probe` to deploy-blocking (`CANARY_HEALTHY=false`, `CANARY_FAIL_REASON=\"canary_kb_semantic_probe_failed\"`)." | Proposed Solution §1–§2 / Phase 2 / `apps/web-platform/infra/ci-deploy.sh` | mapped |
| 2 | "Keep `pre_rc != 0` (`verdict=probe_absent`) non-blocking (return 0) so rollbacks to pre-Stage-3 images remain safe." | Proposed Solution §1 / Phase 2 / `apps/web-platform/infra/ci-deploy.sh` | mapped |
| 3 | "Keep `#4941` infra exit codes (`124`, `125`, `126`, `127`, `137`, `143`) as `verdict=infra_error` non-blocking (return 0) so transient container/daemon/timeout/OOM-killer infra errors never falsely roll back a healthy deploy." | Proposed Solution §1 / Phase 2 / `apps/web-platform/infra/ci-deploy.sh` | mapped |
| 4 | "Place the blocking call in `ci-deploy.sh` AFTER `inngest_link_canary_check` and BEFORE `run_sdk_bash_smoke \|\| true` (so blocking gates complete before non-blocking dark-launch smoke)." | Proposed Solution §2 / Phase 2 / `apps/web-platform/infra/ci-deploy.sh` | mapped |
| 5 | "Check how `CANARY_FAIL_REASON` and sibling canary checks (`inngest_link_canary_check`, `github_app_key_canary_check`, `bwrap`/sandbox checks, Better Stack / journald / Sentry observability) work in `apps/web-platform/infra/ci-deploy.sh` and its registered test suites (`apps/web-platform/infra/ci-deploy*.test.sh`, `scripts/run-registered-suites.sh`, etc.)." | Research Insights + Observability + Guard Contract | mapped |
| 6 | "Update `ci-deploy` test suites to cover blocking failure (`CANARY_HEALTHY=false`, `CANARY_FAIL_REASON`), `verdict=ok`, `verdict=probe_absent` (non-blocking), and all `#4941` infra exit codes (`124/125/126/127/137/143` -> `verdict=infra_error`, non-blocking), plus ordering after `inngest_link_canary_check` and before `run_sdk_bash_smoke`." | Proposed Solution §3 / Phase 1–2 / `ci-deploy-test-01-bootstrap-and-mocks.sh` + `ci-deploy-test-07-relay-hostkey-footer.sh` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/infra/ci-deploy.sh` | asks 1–4 ("Promote `run_kb_semantic_canary_probe` to deploy-blocking...", "Keep `pre_rc != 0`...", "Keep `#4941` infra exit codes...", "Place the blocking call in `ci-deploy.sh` AFTER `inngest_link_canary_check` and BEFORE `run_sdk_bash_smoke \|\| true`") | asked |
| `apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh` | ask 6 ("Update `ci-deploy` test suites to cover blocking failure...") — empty-output mock fix enables empty-output failure coverage in the shared mock | asked |
| `apps/web-platform/infra/ci-deploy-test-07-relay-hostkey-footer.sh` | ask 6 ("Update `ci-deploy` test suites to cover blocking failure (`CANARY_HEALTHY=false`, `CANARY_FAIL_REASON`), `verdict=ok`, `verdict=probe_absent` (non-blocking), and all `#4941` infra exit codes (`124/125/126/127/137/143` -> `verdict=infra_error`, non-blocking), plus ordering after `inngest_link_canary_check` and before `run_sdk_bash_smoke`.") | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md` | — | inferred — justification: required by `plan Phase 2.10` (`wg-architecture-decision-is-a-plan-deliverable`) because ADR-337 `## Status` and §5/§6 currently state `run_kb_semantic_canary_probe \|\| true` is non-blocking; leaving it unamended would ship contradictory architecture docs |
| `knowledge-base/engineering/operations/runbooks/canary-probe-set.md` | — | inferred — justification: canonical no-SSH canary probe contract (`applies_to: apps/web-platform/infra/ci-deploy.sh`); documents the new Layer 6 `canary_kb_semantic_probe_failed` decode so incident triage has an authoritative no-SSH runbook |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `knowledge-base`
- Planned files: 5 | Estimated changed lines: 240
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **AC-1 (Blocking failure path):** In `apps/web-platform/infra/ci-deploy.sh` › `run_kb_semantic_canary_probe`, when `pre_rc == 0` and `probe_rc` is non-zero and NOT in `{124, 125, 126, 127, 137, 143}` (e.g. `1`, `2`), the function logs `KB_SEMANTIC_CANARY_PROBE verdict=fail rc=${probe_rc} blocking=true detail=${out}`, sets `CANARY_FAIL_REASON="canary_kb_semantic_probe_failed"`, and returns `1`; the deploy sets `CANARY_HEALTHY=false`, skips `run_sdk_bash_smoke`, tears down only `soleur-web-platform-canary` (leaving `soleur-web-platform` untouched), logs `DEPLOY_ROLLBACK: ... (reason=canary_kb_semantic_probe_failed)`, writes `exit_code=1` and `reason=canary_kb_semantic_probe_failed` via `final_write_state`, and exits `1`.
- [ ] **AC-2 (Passing path & soak-query compatibility):** When `pre_rc == 0` and `probe_rc == 0`, `run_kb_semantic_canary_probe` logs `KB_SEMANTIC_CANARY_PROBE verdict=ok rc=0 blocking=true detail=${out}` (preserving the exact `KB_SEMANTIC_CANARY_PROBE verdict=ok ` prefix with trailing space), returns `0`, and does not set `CANARY_FAIL_REASON`.
- [ ] **AC-3 (`probe_absent` non-blocking rollback safety):** When `pre_rc != 0` (e.g. `1` on a pre-Stage-3 rollback image, or `124`/`125`), `run_kb_semantic_canary_probe` logs `KB_SEMANTIC_CANARY_PROBE verdict=probe_absent pre_rc=${pre_rc} non_blocking=true`, does not exec `node`, returns `0`, and allows deploy promotion.
- [ ] **AC-4 (`#4941` infra exit codes non-blocking):** For every exit code in `{124, 125, 126, 127, 137, 143}`, `run_kb_semantic_canary_probe` logs `KB_SEMANTIC_CANARY_PROBE verdict=infra_error rc=${probe_rc} non_blocking=true detail=${out}`, does not set `CANARY_FAIL_REASON`, returns `0`, and allows deploy promotion.
- [ ] **AC-5 (Call-site ordering & existing pins):** In `apps/web-platform/infra/ci-deploy.sh`, `run_kb_semantic_canary_probe` is invoked exactly once as `if [[ "$CANARY_HEALTHY" == "true" ]] && ! run_kb_semantic_canary_probe; then` (`CANARY_HEALTHY=false`), placed strictly after `! inngest_link_canary_check; then` and strictly before `if [[ "$CANARY_HEALTHY" == "true" ]]; then` / `run_sdk_bash_smoke || true` (preserving `SBS-12e` and `7.11b`), with zero remaining `run_kb_semantic_canary_probe || true` call sites.
- [ ] **AC-6 (Sanitization, FD hygiene, & env isolation):** `run_kb_semantic_canary_probe` keeps `env -i PATH=/usr/local/bin:/usr/bin:/bin`, closes flock FD `200>&-` on both `docker exec` calls, targets only `soleur-web-platform-canary`, and sanitizes `out` under `LC_ALL=C` with `|| out=""` safe under `set -euo pipefail` (never JSON-parsing `$out` on `probe_rc == 0`).
- [ ] **AC-7 (Registered test coverage & floor ratchet):** `apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh` fixes `MOCK_KB_SEMANTIC_PROBE_OUT` empty-string handling; `apps/web-platform/infra/ci-deploy-test-07-relay-hostkey-footer.sh` adds the `KB-1..KB-9` test battery covering AC-1 through AC-6 plus anchored mutation checks; `CI_DEPLOY_ASSERT_FLOOR` is raised to the exact measured green `TOTAL` count; and `bash apps/web-platform/infra/ci-deploy.test.sh`, `bash apps/web-platform/infra/inngest-link-resolver.test.sh`, `bash apps/web-platform/infra/sandbox-canary-soak.test.sh`, `bash apps/web-platform/test/infra/bwrap-probe-rollback-alert.test.sh`, `bash apps/web-platform/test/infra/faithful-canary-sandbox-alert.test.sh`, and `bash scripts/followthroughs/kb-semantic-oom-soak-13311.test.sh` all pass.
- [ ] **AC-8 (Shell lint & docs sync):** `shellcheck --norc`, `python3 scripts/lint-shell-capture-exit.py --baseline scripts/lint-shell-capture-exit.baseline.txt`, `python3 scripts/lint-trap-tempfile-ownership.py`, `python3 scripts/lint-shell-trace-credential-refusal.py`, and `bash scripts/lint-art30-reverification.sh` pass with zero new findings; `ADR-337` and `canary-probe-set.md` reflect Layer 6 promotion without altering existing runbook anchors.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** Governed by binding CTO Ruling T2 (2026-12-06, recorded in `knowledge-base/project/specs/feat-one-shot-promote-kb-semantic-canary-probe/decision-challenges.md`): promote `run_kb_semantic_canary_probe` to deploy-blocking (`CANARY_HEALTHY=false`, `CANARY_FAIL_REASON="canary_kb_semantic_probe_failed"`), preserve non-blocking `verdict=probe_absent` (`pre_rc != 0`) and `#4941` infra exit codes (`124/125/126/127/137/143` -> `verdict=infra_error`), and place the gate after `inngest_link_canary_check` and before `run_sdk_bash_smoke || true`.

No other business domains (Marketing, Operations, Product, Legal, Sales, Finance, Support) are implicated — infrastructure deploy gate promotion only; zero UI surface (`Pencil available: N/A (no UI surface)`).

## Test Scenarios

All scenarios live in `apps/web-platform/infra/ci-deploy-test-07-relay-hostkey-footer.sh` (executed by registered suite `apps/web-platform/infra/ci-deploy.test.sh`) using a dedicated `kb_deploy` helper mirroring `pm_deploy` (`ci-deploy-test-02-core-deploy-canary.sh`), with `MOCK_LOGGER_CAPTURE_FILE`, `MOCK_DOCKER_STOPRM_LOG`, `MOCK_EXEC_ALL_LOG`, `MOCK_SMOKE_LOG`, and `CI_DEPLOY_STATE`. Because `PM_STOPRM_CANARY_TWICE` is unset at `ci-deploy-test-02-core-deploy-canary.sh:587`, the block defines its own `KB_STOPRM_CANARY_TWICE="stop soleur-web-platform-canary"$'\n'"rm soleur-web-platform-canary"$'\n'"rm -f soleur-plugin-seed"$'\n'"stop soleur-web-platform-canary"$'\n'"rm soleur-web-platform-canary"`.

- **KB-1 (`integration`) — Passing probe (`verdict=ok`):** Given a Stage 3 canary image (`MOCK_KB_SEMANTIC_PROBE_ABSENT=0`, `MOCK_KB_SEMANTIC_PROBE_RC=0`), when `deploy web-platform` runs, then deploy exits `0`, state reason is `ok`, journald contains `KB_SEMANTIC_CANARY_PROBE verdict=ok rc=0 blocking=true detail=` (preserving the trailing space after `verdict=ok`), `run_sdk_bash_smoke` runs, and production swaps cleanly.
- **KB-2 (`integration`) — Blocking failure (`rc=1`, `rc=2`, and empty-output `rc=1`):** Given `MOCK_KB_SEMANTIC_PROBE_RC=1` (with fail JSON), `MOCK_KB_SEMANTIC_PROBE_RC=2`, and `MOCK_KB_SEMANTIC_PROBE_RC=1` with `MOCK_KB_SEMANTIC_PROBE_OUT=""`, when `deploy web-platform` runs, then deploy exits `1`, state has `exit_code=1` and `reason=canary_kb_semantic_probe_failed`, `DOCKER_TRACE` stops at canary teardown (`image|pull|stop|rm|run|run|exec|exec|stop|rm`), `MOCK_DOCKER_STOPRM_LOG` equals `KB_STOPRM_CANARY_TWICE` (never stopping/removing `soleur-web-platform`), `MOCK_SMOKE_LOG` is empty (`run_sdk_bash_smoke` skipped), and journald carries both `KB_SEMANTIC_CANARY_PROBE verdict=fail rc=<N> blocking=true detail=` and `DEPLOY_ROLLBACK: canary failed for ... (reason=canary_kb_semantic_probe_failed)`.
- **KB-3 (`integration`) — Pre-Stage-3 rollback image (`verdict=probe_absent`):** Given `MOCK_KB_SEMANTIC_PROBE_ABSENT=1` (and a second sub-case `MOCK_KB_SEMANTIC_PROBE_ABSENT=124`), when `deploy web-platform` runs, then deploy exits `0`, state reason is `ok`, journald contains `KB_SEMANTIC_CANARY_PROBE verdict=probe_absent pre_rc=<N> non_blocking=true`, `node /app/scripts/kb-semantic-canary-probe.mjs` is NOT in `MOCK_EXEC_ALL_LOG`, and production swaps cleanly.
- **KB-4 (`integration`) — All six `#4941` infra exit codes (`124`, `125`, `126`, `127`, `137`, `143`):** Given `MOCK_KB_SEMANTIC_PROBE_RC` set to each of `124 125 126 127 137 143` in turn, when `deploy web-platform` runs, then deploy exits `0`, state reason is `ok` (NOT `canary_kb_semantic_probe_failed`), journald contains `KB_SEMANTIC_CANARY_PROBE verdict=infra_error rc=<N> non_blocking=true detail=`, journald contains zero `DEPLOY_ROLLBACK`, and production swaps cleanly.
- **KB-5 (`integration`) — Runtime ordering (`inngest_link_canary_check` -> `run_kb_semantic_canary_probe` -> `run_sdk_bash_smoke`):** Using a self-contained TLS helper (NOT `il_deploy`, since `ci-deploy-test-02:1945` deletes `$IL_DIR`) with a fresh per-test `INNGEST_LINK_DIR="$d/inngest-link"` (preventing `last-scheme=https` leak), `MOCK_DOCKER_MODE="apparmor-trace"`, `MOCK_IL_CANARY=1`, `MOCK_IL_RUN_LOG="$d/il.runs"` (required by `01:1378` `${MOCK_IL_RUN_LOG:?}`), `MOCK_GAK_PRD_BODY="$d/prd.env"` (carrying `DOPPLER_PROJECT=soleur`, `DOPPLER_CONFIG=prd`, `DOPPLER_ENVIRONMENT=prd`, `INNGEST_LINK_TLS=1`, `INNGEST_TLS_CA=<base64-pem>` reusing `$IL_GOOD_B64` guarded by `IL_CERT_OK` or synthesized EC cert, `GITHUB_APP_ID=4242`, `GITHUB_APP_PRIVATE_KEY=mock-prd-app-key`), and `MOCK_EXEC_ALL_LOG="$d/exec-all.log"`, when a green deploy runs, then `inngest_link_canary` line number < `kb-semantic-canary-probe.mjs` line number < `sdk-bash-probe.mjs` line number in `MOCK_EXEC_ALL_LOG`.
- **KB-6 (`integration`) — Upstream gate failure short-circuit:** Using the same self-contained TLS helper with `MOCK_IL_NEG=inngest_link_canary_neg=accepted`, when `inngest_link_canary_check` fails, then deploy exits `1` with `reason=canary_inngest_link_failed` and `kb-semantic-canary-probe.mjs` does NOT appear in `MOCK_EXEC_ALL_LOG` (never runs and never clobbers `CANARY_FAIL_REASON`).
- **KB-7 (`integration`) — Node 22 `ExperimentalWarning` stderr tolerance on `rc=0`:** Given `MOCK_KB_SEMANTIC_PROBE_RC=0` and `MOCK_KB_SEMANTIC_PROBE_OUT=$'(node:42) ExperimentalWarning: SQLite is an experimental feature\n{"verdict":"ok","files":5}'`, when `deploy web-platform` runs, then deploy exits `0`, state reason is `ok`, and journald logs a single-line sanitized `KB_SEMANTIC_CANARY_PROBE verdict=ok rc=0 blocking=true detail=...` with no embedded newlines.
- **KB-8 (`unit`) — Static source & isolation pins:** Comment-stripped `apps/web-platform/infra/ci-deploy.sh` asserts: (a) exactly one call site `if [[ "$CANARY_HEALTHY" == "true" ]] && ! run_kb_semantic_canary_probe; then` and zero `run_kb_semantic_canary_probe || true` call sites; (b) `L_INNGEST < L_KB_SEMANTIC < L_SMOKE` line order; (c) `run_kb_semantic_canary_probe` targets only `"$ctr"` (`ctr="soleur-web-platform-canary"`), uses `env -i PATH=/usr/local/bin:/usr/bin:/bin`, passes `200>&-` on both `docker exec` calls, and wraps both execs in `timeout "$KB_SEMANTIC_CANARY_PROBE_TIMEOUT"`.
- **KB-9 (`unit`) — Guard mutation self-checks:** Running a temp-copied mutated `ci-deploy.sh` (`DEPLOY_SCRIPT="$mut_dir/ci-deploy.sh"` in a subshell, verified landed via `! cmp -s "$DEPLOY_SCRIPT" "$mut_file"`) with (a) the exact 2-line pair `CANARY_FAIL_REASON="canary_kb_semantic_probe_failed"\n  return 1` swapped to `...\n  return 0`, and (b) `137` removed from `124|125|126|127|137|143`, confirms the blocking-failure and `#4941`-non-blocking predicates fail on their respective mutants (non-vacuity proof matching `SBS-5k/mutant`).

## Success Metrics

- `apps/web-platform/infra/ci-deploy.test.sh` passes 100% with `CI_DEPLOY_ASSERT_FLOOR` ratcheted to the exact new passing row count (`>= 834` + new `KB-1..KB-9` rows, zero slack).
- All sibling infra suites and shell linters pass with zero new findings.
- On post-merge `apply-deploy-pipeline-fix.yml` delivery + next `web-platform-release.yml` deploy, Better Stack shows `SYSLOG_IDENTIFIER=ci-deploy` emitting `KB_SEMANTIC_CANARY_PROBE verdict=ok rc=0 blocking=true detail=...` on both `web-1` and `web-2`.

## Dependencies & Risks

### Precedent-Diff Side-by-Side (Deepen-Plan §4.4)

| Dimension | `github_app_key_canary_check` (`ci-deploy.sh:3972-4006`) | `inngest_link_canary_check` (`ci-deploy.sh:4502-4557`) | `PLUGIN_MOUNT_RC` (`ci-deploy.sh:5961-5972`) | `sdk-bash-verdict.sh` (`:29-78`) | Promoted `run_kb_semantic_canary_probe` |
|---|---|---|---|---|---|
| Container target | `soleur-web-platform-canary` | `soleur-web-platform-canary` | `soleur-web-platform-canary` | `soleur-web-platform-canary` | `soleur-web-platform-canary` |
| Host timeout + FD close | None | `timeout 90` | None | `timeout` + `200>&-` | `timeout "$KB_SEMANTIC_CANARY_PROBE_TIMEOUT"` + `200>&-` on both execs |
| Env scrubbing | `env -i PATH=... GITHUB_APP_*` | `env -u NODE_EXTRA_CA_CERTS` (neg) | None (stat only) | `env -i PATH=... HOME=...` | `env -i PATH=/usr/local/bin:/usr/bin:/bin` |
| Absent probe | `rc == 127` -> non-blocking | N/A | Blocks | `rc == 66` -> non-blocking | `pre_rc != 0` -> `verdict=probe_absent`, non-blocking (`return 0`) |
| `#4941` exit codes | Only `127` non-blocking | All non-zero block | All non-zero block | `124` (pre-dispatch), `125/126/127`, `137/143` -> non-blocking | All six `{124,125,126,127,137,143}` -> `verdict=infra_error`, non-blocking (`return 0`) |
| Blocking failure contract | `CANARY_FAIL_REASON` + `return 1` | `CANARY_FAIL_REASON` + `return 1` | `CANARY_FAIL_REASON` + `CANARY_HEALTHY=false` | Never blocks | `CANARY_FAIL_REASON="canary_kb_semantic_probe_failed"` + `return 1`; caller sets `CANARY_HEALTHY=false` |

### Risks & Mitigations

- **Prerequisite satisfied:** `#13455` 72h OOM soak passed and is `CLOSED`.
- **Risk — `SBS-12e` or `7.11b` regression:** Mitigated by keeping `github_app_key_canary_check`'s 4-line block verbatim and keeping `if [[ "$CANARY_HEALTHY" == "true" ]]; then` directly above `run_sdk_bash_smoke || true`, verified by running the full `ci-deploy.test.sh` suite.
- **Risk — `ci-deploy.test.sh` runtime / shellcheck 30s cap:** Mitigated by appending to the smallest fragment (`ci-deploy-test-07-relay-hostkey-footer.sh`, 59 KB) and keeping test invocations lean (~17 mock deploys, ~12–15 s total).
- **Risk — Node 22 `ExperimentalWarning` on stderr:** Mitigated by exit-code classification only (never JSON-parsing `$out` on `rc=0`) and explicitly pinned by test `KB-7`.

## References & Research

- CTO Ruling T2 (2026-12-06): `knowledge-base/project/specs/archive/20261206-172241-feat-one-shot-13455-soak-anchor-fix/decision-challenges.md`
- ADR-337: `knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md`
- Canary probe runbook: `knowledge-base/engineering/operations/runbooks/canary-probe-set.md`
- Target script & probe: `apps/web-platform/infra/ci-deploy.sh` (`run_kb_semantic_canary_probe`), `apps/web-platform/scripts/kb-semantic-canary-probe.mjs`
- Sibling gates: `apps/web-platform/infra/ci-deploy.sh` (`github_app_key_canary_check`, `inngest_link_canary_check`, `run_sdk_bash_smoke`)
- Related issues & PRs: `#13311` (PR `#13450`), `#13455`, `#4941`, `#12525`, `#1715`
