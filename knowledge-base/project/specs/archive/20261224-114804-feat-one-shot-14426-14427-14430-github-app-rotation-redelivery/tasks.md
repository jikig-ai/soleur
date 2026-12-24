# Tasks — Wave 3B PR 3 (`#14426`, `#14427`, `#14430`; Ref `#13980`)

Branch: `feat-one-shot-14426-14427-14430-github-app-rotation-redelivery`
Plan: `knowledge-base/project/plans/2026-12-24-feat-github-app-rotation-and-redelivery-plan.md`

## Phase 1: Dedicated Ops `webhook-align` Parity (`#14427`)

- [x] 1.1 Write failing hermetic tests in `scripts/ops-github-app-webhook-align.test.sh` (RED, using canonical `assert_fixture_dir` inside the test harness):
  - [x] 1.1.1 Happy path & idempotent repeat PATCH to `https://app.soleur.ai/api/webhooks/github` (`app.dev.soleur.ai` allowlist, unknown `--domain` exits `2`, stdin `--config -` auth off argv, zero tmpfs residue)
  - [x] 1.1.2 Bounded 401-only retry (2×401 -> 200 succeeds with fresh JWT per retry; 3×401 fails; 403/500/curl transport fails on attempt 1 without retry)
  - [x] 1.1.3 Fail-closed identity & credential checks (`GET /app` wrong slug/id refuses before PATCH, `EVICTED_SEE_ADR_241` PEM rejected, empty/whitespace/control-char webhook secret rejected, non-canonical API base refused without test seam, `bash -x` and `SHELLOPTS=xtrace` exit `78`, `SHELLOPTS=braceexpand` must-PASS, S4 `bc_curl` self-check)
  - [x] 1.1.4 Static credential-partition scanner with positive + negative fixture controls (zero `CUSTOMER_GITHUB_APP_*`, `soleur-customer`, or `github-customer` tokens in `scripts/ops-github-app-webhook-align.sh`), zero secrets in stdout/stderr/argv/tmpfs, and main-shell ADR-193 `check()` self-test
- [x] 1.2 Implement `scripts/ops-github-app-webhook-align.sh` (`chmod +x`):
  - [x] 1.2.1 Canonical two-block xtrace refusal (`$-` and `:${SHELLOPTS:-}:`, `exit 78`) + `source "$SCRIPT_DIR/lib/bearer-curl.sh"` + bash-level `CANONICAL_GITHUB_API_BASE` Rule D origin pinning (loopback + canonical `https://api.github.com` when test seam set) + `--proto '=https'` when test seam off (never `2>/dev/null` on `bc_curl`, never branch on `rc == 2`)
  - [x] 1.2.2 `0700` RAM tmpfs workdir mirroring `scripts/restrict-ops-github-app.sh:140-165` (`case` absolute-path + non-symlink + canonicalization + rejecting `..`, `/dev/fd/*`, `/proc/*`, `/sys/*`, terminal `mktemp -d /dev/shm/...`, `nullglob dotglob` shred trap on `EXIT`/`INT`/`TERM` — NOT `assert_fixture_dir`), `GITHUB_APP_ID` (`type(aid) is int` no `bool`), `GITHUB_APP_PRIVATE_KEY` (`EVICTED_SEE_ADR_241` rejected), `GITHUB_APP_WEBHOOK_SECRET` (strip single trailing `\r\n`/`\n` then reject empty/whitespace/control-char), `verify_ops_app_identity()` (`slug=soleur-ai`, `id=GITHUB_APP_ID`), and bounded 401-only `PATCH /app/hook/config` via `bc_curl`
- [x] 1.3 Register `scripts/ops-github-app-webhook-align.test.sh` across all 4 test manifests (`scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh` adding `"scripts/lib/bearer-curl.sh"` to BOTH `AFFECTED_SCRIPTS_OPS_GITHUB_APP_WEBHOOK_ALIGN_PATHS` and `AFFECTED_SCRIPTS_BOOTSTRAP_CUSTOMER_GITHUB_APP_PATHS`, run `python3 scripts/regenerate-shard-manifest.py --incremental --write`, THEN replace `1723	floor` with `1740	floor` or measured ms in `scripts/suite-durations.tsv` preserving `LC_ALL=C` order) and verify `bash scripts/ops-github-app-webhook-align.test.sh` passes (GREEN)

## Phase 2: Harden Customer Transport & Add Customer Private-Key Rotation Stages (`#14426`)

- [x] 2.1 Write failing tests in `scripts/bootstrap-customer-github-app.test.sh` (RED):
  - [x] 2.1.1 Update mock `curl` (`:81-161`) to support `bc_curl` `--config -` stdin + `--proto '=https'` + `MOCK_APP_*` knobs; update 21 existing `BOOTSTRAP_TMPFS_DIR` invocations to pass `BOOTSTRAP_ALLOW_INSECURE_API_BASE=1`; update `T2b` (`SHELLOPTS=xtrace` + `SHELLOPTS=braceexpand` must-PASS), `T3c`, `T6c`, `T6e` (`assert_hook_modes`: 3 modes + `! -e curl-auth.cfg`), `T10e` (`assert_installation_modes`: 2 modes + `! -e curl-auth.cfg`); add S4 `bc_curl` self-check and hardened `webhook-align` / Stage 2 / `curl.err` checks; bump `MIN_TOTAL=88`
  - [x] 2.1.2 Add happy-path + fail-closed tests for `--stage rotate-key-park`, `--stage rotate-key-install`, and `--stage rotate-key-verify` (SPKI DER-SHA-256 fingerprint parity, stale `prd_retired` refusal + `--resume` on BOTH park and install, `doppler_write=committed_verify_failed` diagnostic, same-key refusal, wrong-App PEM refusal, `soleur/prd` leak refusal for BOTH `PRIVATE_KEY` and `PRIVATE_KEY_RETIRED` + empty/error `--only-names` refusal, `prd_retired` `--only-names` transient-error refusal, symlink/`EVICTED_SEE_ADR_241` refusal, caller `--pem-file` untouched on failure, read-back retry lag, `prd_retired` 0-token JSON-list check, `--expect-retired-revoked` exact `401` with `--expected-retired-fingerprint` check, `--prune-retired` gating, `USED_FLAGS` per-stage allowlist + `--apply`/`--apply-doppler` cross-stage hints)
  - [x] 2.1.3 Add static credential-partition scanner with positive + negative fixture controls asserting zero bare ops `(?<![A-Z0-9_])GITHUB_APP_(?:PRIVATE_KEY|WEBHOOK_SECRET|ID)\b` references in `scripts/bootstrap-customer-github-app.sh`
- [x] 2.2 Harden shared helpers and implement `rotate-key-park`, `rotate-key-install`, and `rotate-key-verify` in `scripts/bootstrap-customer-github-app.sh`:
  - [x] 2.2.1 Canonical two-block xtrace refusal, `source "$SCRIPT_DIR/lib/bearer-curl.sh"`, bash-level `CANONICAL_GITHUB_API_BASE` Rule D origin pinning (loopback + canonical `https://api.github.com` when test seam set), hardened `setup_customer_work_dir` mirroring `scripts/restrict-ops-github-app.sh:140-165` (`mktemp -d /dev/shm/...`, NOT `assert_fixture_dir`, `nullglob dotglob` shred trap), `normalize_and_fingerprint_pem` (SPKI DER-SHA-256), `customer_gh_api` (`--proto '=https'` when test seam off, `curl.err` `^SOLEUR_CREDENTIAL_REFUSED ` marker forwarding), `verify_customer_app_identity`, single shared column-0 `parse_customer_gate_a_bindings()` (`--mode verify-binding|active-set`) preserving all 5 `customer-dpa-register-parity.test.ts` constants, and `USED_FLAGS` per-stage flag allowlist + `--*` unknown-option rejection (preserving `-1` positional for `T11`)
  - [x] 2.2.2 Migrate ALL authenticated calls (`--stage webhook-align`, `fetch_customer_installation_json()` for `resolve-binding`/`verify-binding`, and Stage 2 — deleting `$CURL_CFG`, Stage 2 duplicate tmpfs/JWT helpers, and Stage 2 `WEBHOOK_SECRET=... python3` env exposure via `0600` `$SECRET_FILE`) onto `customer_gh_api` / `bc_curl` + `verify_customer_app_identity`
  - [x] 2.2.3 Implement `--stage rotate-key-park [--apply-doppler] [--resume]`, `--stage rotate-key-install --pem-file <path> [--apply-doppler] [--resume]`, and `--stage rotate-key-verify [--expect-retired-revoked --expected-retired-fingerprint <fp>] [--prune-retired --apply-doppler]` with non-empty `--only-names --json` checks and `doppler_write=committed_verify_failed` diagnostic
- [x] 2.3 Widen `G6_CUST_IDENTITY` in `tests/scripts/test-infra-privileged-tier-census.sh` (`G6c3`) to forbid `CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED` alongside `PRIVATE_KEY`, `ID`, and `BINDINGS` (keeping `CENSUS_ROWS=68`), add 3 committed mutants right after `:9164` (`g6c3-retired-tf`, `g6c3-retired-tfjson`, `g6c3-retired-comment-pass`) and bump `FLOOR=956` -> `FLOOR=962` (`:9518`), update `plugins/soleur/test/fixture-relative-assert.baseline.txt` (`2 -> 0` via `--write-baseline`), and verify GREEN

## Phase 3: Operator-Controlled, Audited Customer Webhook Redelivery (`#14430`)

- [x] 3.1 Write failing tests in `scripts/bootstrap-customer-github-app.test.sh` (RED):
  - [x] 3.1.1 Dry-run default (zero POSTs), `--apply` `202` oldest-first replay, fresh JWT per call, RFC 8288 cursor `Link: rel="next"` multi-page pagination, strict RFC 3339 UTC timestamp validation, stop only on `[]`/no `next`/`max(delivered_at) < --since`, malicious/cyclic `Link` refusal, `MAX_DELIVERY_PAGES` fail-closed before `--since`, `retention_warning=since_older_than_72h`
  - [x] 3.1.2 `status_code` `null`/`0`/`401`/`500`/`200` handling, `max_2xx_key[guid] > (f_ts, f_id)` suppression (including after `--until`, preserving failed-after-2xx), newest-failed-only dedup, unsupported event skipping, optional `--installation-id <ID>` filter in failed-only mode (no `--status` flag)
  - [x] 3.1.3 Fail-closed binding gate tests (null `installation_id`, unbound account, pinned `installation_id` mismatch, `suspended_at != null`, `404`, `"unknown"` `503`/timeout, revoked/superseded DPA status in `customer-dpa-register.md`, corrupted `CUSTOMER_GITHUB_APP_BINDINGS` failing Gate-A closed while keeping `DOGFOOD_ACCOUNT_IDS` `145963795` bound, healthy empty `committed_ids = []` with unset Doppler `CUSTOMER_GITHUB_APP_BINDINGS`, per-installation mismatch quarantine without blocking other bound customers, `429`/`401` installation-lookup fail-closed abort)
  - [x] 3.1.4 `--include-2xx` flag enforcement (`--installation-id` + `--until <= 72h` required, unbound target aborts before scan, bound 2xx replay deduped by `guid`)
  - [x] 3.1.5 Mid-batch `401` (3-attempt retry + abort), `429` (immediate stop), `404`/`500` (continue + non-zero `partial_failure`), `--max-redeliveries` cap truncation (`cap_truncated` + non-PII `last_queued_delivered_at=<ISO>` watermark + non-zero), `--audit-log` `0600` `O_EXCL` `O_NOFOLLOW` `ensure_ascii=True` closed allowlist schema + existing-file/symlink/in-repo/worktree-`.git`/`git-common-dir` refusal, and strict neutrality checks over stdout/stderr/audit-log
- [x] 3.2 Implement `--stage redeliver-webhooks` in `scripts/bootstrap-customer-github-app.sh` and verify `bash scripts/bootstrap-customer-github-app.test.sh` passes (GREEN)

## Phase 4: Wire `scripts/key-rotate.sh`, Runbooks & `ADR-350`

- [x] 4.1 Update `scripts/key-rotate.sh` (`kk_degrade` `owner_step_pending:github_webhook_secret` and dry-run-first `owner_step_pending:customer_github_webhook_secret`) and update `apps/web-platform/infra/key-rotate-workflow.test.sh` (`C6.10`, `C6.10c`, `C7.9c`, `C7.17b`) in place keeping exact-equality `FLOOR=711`; verify `bash apps/web-platform/infra/key-rotate-workflow.test.sh` passes
- [x] 4.2 Update runbooks and `ADR-350`:
  - [x] 4.2.1 `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`: add `### Customer GitHub App private-key rotation (#14426)` with full staged commands (including `--resume`), explicit runtime-pickup gate (fleet redeploy + Better Stack `class=customer_ok` on BOTH `soleur-web-1` and `soleur-web-2` + `cron/github-app-drift-guard.manual-trigger` before GitHub old-key deletion), coupled read-token rotation note, rollback/recovery, and CLO L5 honesty disclosures
  - [x] 4.2.2 `knowledge-base/engineering/operations/runbooks/key-rotation.md`: update ops & customer webhook owner-step sections to cite `ops-github-app-webhook-align.sh` and `bootstrap-customer-github-app.sh --stage webhook-align` + dry-run-first `--stage redeliver-webhooks`, plus add pointer separating Tier-B `CUSTOMER_GITHUB_APP_PRIVATE_KEY` rotation
  - [x] 4.2.3 `knowledge-base/engineering/operations/runbooks/github-app-provisioning.md`: update Step 4 to make `bash scripts/ops-github-app-webhook-align.sh` the primary procedure (retiring `/tmp/app.pem` + argv secret snippet)
  - [x] 4.2.4 `knowledge-base/engineering/operations/runbooks/github-app-drift.md`: cross-reference enrolled Tier-B customer PEM rotation under `## Rotation`
  - [x] 4.2.5 `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md`: append `## Amendment 2026-12-24 (#14426, #14427, #14430)`

## Phase 5: Verification & Gate Sweep

- [x] 5.1 Run `git add -N scripts/ops-github-app-webhook-align.sh scripts/ops-github-app-webhook-align.test.sh` and execute all affected suites & repo linters:
  - `bash scripts/ops-github-app-webhook-align.test.sh`
  - `bash scripts/bootstrap-customer-github-app.test.sh`
  - `bash apps/web-platform/infra/key-rotate-workflow.test.sh`
  - `bash tests/scripts/test-infra-privileged-tier-census.sh`
  - `cd apps/web-platform && ./node_modules/.bin/vitest run test/customer-dpa-register-parity.test.ts`
  - `shellcheck -x scripts/ops-github-app-webhook-align.sh scripts/ops-github-app-webhook-align.test.sh scripts/bootstrap-customer-github-app.sh scripts/bootstrap-customer-github-app.test.sh scripts/key-rotate.sh`
  - `python3 scripts/lint-shell-trace-credential-refusal.py`
  - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash plugins/soleur/test/scripts-shard-manifest.test.sh`
  - `bash plugins/soleur/test/scripts-shard-totality.test.sh`
  - `bash plugins/soleur/test/test-all-corpus-weight-budget.test.sh`
  - `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`
  - `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch`
  - Verify `git diff origin/main -- apps/web-platform/server/github/customer-bindings.ts apps/web-platform/app/api/webhooks/github-customer/route.ts apps/web-platform/server/webhooks/github-customer-pipeline.ts docs/legal knowledge-base/legal` is empty
  - Rely on CI's required `test` check on the pushed head for full sharded verification
