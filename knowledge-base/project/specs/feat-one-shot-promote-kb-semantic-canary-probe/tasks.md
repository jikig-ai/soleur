# Tasks: Promote `run_kb_semantic_canary_probe` to Deploy-Blocking Gate

- **Branch:** `feat-one-shot-promote-kb-semantic-canary-probe`
- **Plan:** `knowledge-base/project/plans/2026-12-06-feat-promote-kb-semantic-canary-probe-plan.md`
- **Decisions:** `knowledge-base/project/specs/feat-one-shot-promote-kb-semantic-canary-probe/decision-challenges.md`
- **References:** `Ref #13311`, `Ref #13455`, `Ref #4941`, `Ref #12525`, `Ref #1715`, `ADR-337`

## Phase 1: RED Tests & Mock Fix

- [ ] **1.1** Update `apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh` (`*kb-semantic-canary-probe.mjs*` mock handler, lines `:852-861`) to preserve empty `MOCK_KB_SEMANTIC_PROBE_OUT=""` (`${MOCK_KB_SEMANTIC_PROBE_OUT-$_kb_probe_default}` or `+x` branch) and refresh the mock header comment while keeping it before `case "$mode"` so existing `DOCKER_TRACE` assertions remain intact.
- [ ] **1.2** Add the `KB-1..KB-9` test battery to `apps/web-platform/infra/ci-deploy-test-07-relay-hostkey-footer.sh` directly above `CI_DEPLOY_ASSERT_FLOOR`:
  - Define `kb_deploy` helper and `KB_STOPRM_CANARY_TWICE` (since `PM_STOPRM_CANARY_TWICE` is unset at `ci-deploy-test-02:587`).
  - `KB-1`: passing probe (`rc=0`) promotes, state `reason=ok`, logs `KB_SEMANTIC_CANARY_PROBE verdict=ok rc=0 blocking=true detail=` (trailing space after `verdict=ok`), `run_sdk_bash_smoke` runs.
  - `KB-2`: blocking failures (`rc=1` fail JSON, `rc=2`, and `rc=1` with `MOCK_KB_SEMANTIC_PROBE_OUT=""`) exit `1`, state `exit_code=1` + `reason=canary_kb_semantic_probe_failed`, `DOCKER_TRACE` stops at canary teardown, `MOCK_DOCKER_STOPRM_LOG` equals `KB_STOPRM_CANARY_TWICE` (live `soleur-web-platform` untouched), `MOCK_SMOKE_LOG` is empty, and journald logs both `KB_SEMANTIC_CANARY_PROBE verdict=fail rc=<N> blocking=true detail=` and `DEPLOY_ROLLBACK: ... (reason=canary_kb_semantic_probe_failed)`.
  - `KB-3`: `probe_absent` (`MOCK_KB_SEMANTIC_PROBE_ABSENT=1` and `124`) promotes, logs `KB_SEMANTIC_CANARY_PROBE verdict=probe_absent pre_rc=<N> non_blocking=true`, and skips `node`.
  - `KB-4`: all six `#4941` infra exit codes (`124`, `125`, `126`, `127`, `137`, `143`) promote, state `reason=ok`, log `KB_SEMANTIC_CANARY_PROBE verdict=infra_error rc=<N> non_blocking=true detail=`, and emit zero `DEPLOY_ROLLBACK`.
  - `KB-5` & `KB-6`: self-contained TLS helper (NOT `il_deploy`, since `02:1945` deletes `$IL_DIR`) with per-test `INNGEST_LINK_DIR="$d/inngest-link"`, `MOCK_DOCKER_MODE="apparmor-trace"`, `MOCK_IL_CANARY=1`, `MOCK_IL_RUN_LOG="$d/il.runs"`, `MOCK_GAK_PRD_BODY="$d/prd.env"` (`INNGEST_LINK_TLS=1` + valid base64 `INNGEST_TLS_CA`), and `MOCK_EXEC_ALL_LOG` — verify runtime order `inngest_link_canary` < `kb-semantic-canary-probe.mjs` < `sdk-bash-probe.mjs` (`KB-5`), and verify `MOCK_IL_NEG=inngest_link_canary_neg=accepted` exits `1` with `reason=canary_inngest_link_failed` while skipping `kb-semantic-canary-probe.mjs` (`KB-6`).
  - `KB-7`: Node 22 `ExperimentalWarning` multiline stderr + JSON on `rc=0` promotes with single-line sanitized `verdict=ok` log.
  - `KB-8`: static source pins on comment-stripped `ci-deploy.sh` (single blocking call site, zero `run_kb_semantic_canary_probe || true`, `L_INNGEST < L_KB_SEMANTIC < L_SMOKE`, canary-only `"$ctr"`, `env -i PATH=/usr/local/bin:/usr/bin:/bin`, `200>&-`, and `timeout "$KB_SEMANTIC_CANARY_PROBE_TIMEOUT"`).
  - `KB-9`: anchored mutation self-checks (`! cmp -s` verified) swapping the 2-line `CANARY_FAIL_REASON="canary_kb_semantic_probe_failed"\n  return 1` -> `return 0` and dropping `137` from `124|125|126|127|137|143`, asserting each mutant fails its respective predicate.
- [ ] **1.3** Run `bash apps/web-platform/infra/ci-deploy.test.sh` (or targeted RED check) and confirm the new blocking/ordering/`#4941` tests fail against unpromoted `ci-deploy.sh` (`cq-write-failing-tests-before`).

## Phase 2: Promote `run_kb_semantic_canary_probe` in `ci-deploy.sh`

- [ ] **2.1** Update `run_kb_semantic_canary_probe` in `apps/web-platform/infra/ci-deploy.sh`:
  - Keep `pre_rc != 0` -> `KB_SEMANTIC_CANARY_PROBE verdict=probe_absent pre_rc=${pre_rc} non_blocking=true` + `return 0`.
  - Harden sanitization with `LC_ALL=C` + `|| out=""`.
  - Keep `probe_rc == 0` -> `KB_SEMANTIC_CANARY_PROBE verdict=ok rc=0 blocking=true detail=${out}` + `return 0` (preserving exact trailing space after `verdict=ok`, never JSON-parsing `$out`).
  - Map `#4941` infra exit codes `124|125|126|127|137|143` -> `KB_SEMANTIC_CANARY_PROBE verdict=infra_error rc=${probe_rc} non_blocking=true detail=${out}` + `return 0`.
  - Map all other non-zero `probe_rc` -> `KB_SEMANTIC_CANARY_PROBE verdict=fail rc=${probe_rc} blocking=true detail=${out}`, `CANARY_FAIL_REASON="canary_kb_semantic_probe_failed"`, `return 1`.
- [ ] **2.2** Move the call site in `apps/web-platform/infra/ci-deploy.sh` out of the `run_sdk_bash_smoke || true` block into its own `if [[ "$CANARY_HEALTHY" == "true" ]] && ! run_kb_semantic_canary_probe; then CANARY_HEALTHY=false; fi` block strictly after `inngest_link_canary_check` and strictly before `if [[ "$CANARY_HEALTHY" == "true" ]]; then` / `run_sdk_bash_smoke || true` (preserving `7.11b` and `SBS-12e` verbatim).
- [ ] **2.3** Run `bash apps/web-platform/infra/ci-deploy.test.sh`, record the exact measured green `TOTAL`, raise `CI_DEPLOY_ASSERT_FLOOR` in `apps/web-platform/infra/ci-deploy-test-07-relay-hostkey-footer.sh` from `834` to that exact count with a ledger comment, and re-run `ci-deploy.test.sh` to verify 100% pass.

## Phase 3: ADR-337 & Canary Runbook Sync + Full Verification

- [ ] **3.1** Amend `knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md`: update `## Status` (`#13455` soak passed and probe promoted; remaining adopting until `role-prd` flips), update `### 5` heading dates (`2026-12-01, 2026-12-02, 2026-12-03 & 2026-12-06`), add §5 item 7 recording CTO Ruling T2 (2026-12-06), and cross-reference §5 item 5 & §6 Stage 3 bullet.
- [ ] **3.2** Update `knowledge-base/engineering/operations/runbooks/canary-probe-set.md`: add Layer 6 row to `## Layered probes` and add `### Registered: the KB semantic canary probe (Layer 6, #13311, ADR-337)` decode subsection without modifying any existing headings/anchors.
- [ ] **3.3** Run full verification suite and shell linters:
  - `bash apps/web-platform/infra/ci-deploy.test.sh`
  - `bash apps/web-platform/infra/inngest-link-resolver.test.sh`
  - `bash apps/web-platform/infra/sandbox-canary-soak.test.sh`
  - `bash apps/web-platform/test/infra/bwrap-probe-rollback-alert.test.sh`
  - `bash apps/web-platform/test/infra/faithful-canary-sandbox-alert.test.sh`
  - `bash scripts/followthroughs/kb-semantic-oom-soak-13311.test.sh`
  - `bash plugins/soleur/test/c4-count-parity.test.sh`
  - `timeout -k 5s 30s shellcheck --norc apps/web-platform/infra/ci-deploy.sh apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh apps/web-platform/infra/ci-deploy-test-07-relay-hostkey-footer.sh`
  - `python3 scripts/lint-shell-capture-exit.py --baseline scripts/lint-shell-capture-exit.baseline.txt apps/web-platform/infra/ci-deploy.sh apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh apps/web-platform/infra/ci-deploy-test-07-relay-hostkey-footer.sh`
  - `python3 scripts/lint-trap-tempfile-ownership.py`
  - `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main`
  - `bash scripts/lint-art30-reverification.sh`
  - Verify `discoverability_test.command` prints `canary_kb_semantic_probe_failed` and all 4 `KB_SEMANTIC_CANARY_PROBE verdict=` markers.
