---
title: "feat(infra): Track B decommission PR A — ci-ssh-key-root teardown enablement"
type: feat
date: 2026-12-15
slug: feat-track-b-decommission-pr-a-teardown
branch: feat-track-b-decommission-pr-a-teardown
issue: 13786
priority: p2-medium
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(infra): Track B decommission PR A — ci-ssh-key-root teardown enablement

## Enhancement Summary

**Deepened on:** 2026-12-15
**Sections enhanced:** Proposed Solution, Files to Edit, Research Insights (Precedent-Diff & Verify-the-Negative), Technical Approach (Phases 2–4), Guard Contract (Guards 1–3), Acceptance Criteria (AC3–AC14), Test Scenarios (TS1–TS6 + TS4b + Regression Verification).
**Research & review agents used:** `soleur:engineering:cto` (T1–T7), `soleur:engineering:research:repo-research-analyst`, `soleur:engineering:research:learnings-researcher`, `architecture-c4-and-precedent-researcher`, `soleur:engineering:infra:terraform-architect`, `soleur:product:spec-flow-analyzer`, `soleur:operations:coo`, `soleur:product:cpo`, `soleur:gdpr-gate`, `soleur:engineering:review:code-simplicity-reviewer`, `soleur:engineering:review:architecture-strategist`, `soleur:engineering:review:security-sentinel`, `soleur:engineering:review:test-design-reviewer`, and `verify-the-negative` / `precedent-diff` / `scoped-advisor`.

### Key Improvements Applied
1. **Static-scanner text contracts baked directly into Phase 2:** Confirmed four raw-text CI scanner invariants on disk: (a) `G7d` does not strip inline `#` comments, so `readonly target_project="soleur-ci-ssh"` stays on its own uncontinued line and the `bc_curl` logical line stays free of `soleur-ci-ssh`; (b) `G8i` scans `code_blob` including `echo` strings in `validate`, so `validate` contains zero mentions of `GITHUB_ENV`/`GITHUB_PATH`; (c) `S3_D5_RE` (`04-s3-workflow.sh`) does not strip `#` comments, so `teardown-preconditions` contains zero mentions of `-eq 2`, `rc == 2`, or `case "$rc"` even in comments; (d) `TFCMD` scans raw unstripped `run:` bodies for `terraform [a-z]` and `WF.bans` scans all non-comment lines for `-destroy` / `terraform destroy`, so `teardown-preconditions` contains zero `terraform <verb>` strings and `-destroy` appears exclusively on `plan_flags=(-destroy)` inside `Terraform plan`.
2. **Eliminated a `PRODUCER_JOIN` (`grep-q-pipe-guard.test.sh`) trap before implementation:** Naming literal `g1b-ssh-trio-bootstrap.sh` inside `ci-ssh-key-root.test.sh` Check 2 fixtures would have incremented `PJ_TRIPLES` (475 -> 476) because `g1b-ssh-trio-bootstrap.sh:306` pipes to `doppler` and `ci-ssh-key-root.test.sh` stubs `doppler`. Using a synthesized path (`apps/web-platform/infra/scripts/synth-ssh-trio-bootstrap.sh`) keeps `grep-q-pipe-guard.test.sh` untouched and removes conditional file `#13`.
3. **Closed execution-boundary & secret-handling gaps in `teardown-preconditions`, `allowlist`, `Terraform plan`, `verify-teardown`, and `Shred`:** Added `export LC_ALL=C` whitespace trimming, `unset TF_VAR_doppler_token_tf` / post-call `unset DOPPLER_TOKEN_TF`, strict 3-digit `http_code` regex validation, symlink-guarded `mktemp` cleanup (`EXIT INT TERM HUP`), `python3 -I` 1 MiB cap + `parse_constant` + `"next_page"`/`"cursor"` rejection + static exception tokens, `git -c core.quotePath=true grep -z` NUL-safe path sanitization, `allowlist` `set -euo pipefail` + `2>/dev/null` on both `terraform show` and `jq` + explicit `($mode == "apply" ...) or ($mode == "teardown" ...)` (never `else`) + 2nd detail line on all-no-op teardown, `verify-teardown` `set +e ... set -e` + `configuration`/`prior_state`/`errored`/`.values.outputs` rejection, and symlink-guarded `Shred`.
4. **Expanded executed test & mutation coverage to cover `Terraform plan` directly:** Added `EXTRACT.plan` + TS4b (`MODE=apply`, `MODE=teardown` with `ok=true` / unset / `false`, invalid `MODE`) + YAML `env:` pins in `WF_FACTS`, explicit `WF.teardown-preconditions`/`WF.publish`/`WF.verify-teardown` pins, exact inverse `M2` mutant, `M9` scoping to `publish`, `M28` anchor preservation, `WF.shred` `csk-tokens` coverage, and 5 additional fixture/workflow lint commands.

### New Considerations Discovered
- Four `taste`-class Plan Review suggestions (TR1–TR4: moving `teardown-preconditions` before `extract`, replacing `python3 -I` with `jq -e`, trimming redundant `allowlist` handoff check / test permutations, and optional cosmetic doc/C4 tweaks) were logged in `decision-challenges.md` rather than auto-applied, preserving CTO rulings T1–T7 verbatim.

*Lane note:* Spec lacks valid `lane:` (`spec.md` not present) — defaulted to `cross-domain` (fail-closed).

## Overview

Enable precondition-checked Terraform teardown of the privileged CI SSH key root (`apps/web-platform/infra/ci-ssh-key-root/`) via `.github/workflows/apply-ci-ssh-key-root.yml` as PR A of the two-PR Track B decommission sequence (`Ref #12867`, `Ref #13786`, `Ref #14105` — **no `Closes`**).

Track A (G1b, `#10582`, PRs `#14163` and `#14194`) moved the CI SSH key and Cloudflare Access service token trio into `soleur-ssh-bridge/prd` under the zero-reviewer main-only `ssh-bridge` environment, superseding Track B (`ci-ssh-key-root` / `soleur-ci-ssh/prd`). Because `.github/workflows/apply-ci-ssh-key-root.yml` already ran once (`49519295434`, `2026-12-15T10:30:47Z`, `success`), all 8 resources of `apps/web-platform/infra/ci-ssh-key-root/` currently exist live in `soleur-terraform-state-privileged`, Doppler `soleur-ci-ssh/prd`, and Cloudflare Access. PR A removes `prevent_destroy = true` on the 7 protected resources inside `ci-ssh-key-root/` (while preserving `prevent_destroy = true` on `cloudflare_zero_trust_access_application.ssh` in `apps/web-platform/infra/tunnel.tf`), adds a fail-closed, mode-switched teardown arm inside the existing `apply` job of `.github/workflows/apply-ci-ssh-key-root.yml`, updates the drift-guard/mutation suite (`apps/web-platform/infra/ci-ssh-key-root.test.sh`) and the minimal required sibling registries (`G7K_PROJECTS` in `tests/scripts/test-infra-privileged-tier-census.sh`, `S3_MANIFEST` in `tests/scripts/argv-bearer-sweep/04-s3-workflow.sh`), and updates `ADR-327`, `ADR-320`, `model.c4`/`model.likec4.json`, and `infra-credential-tiers-8209.md` so documentation stays accurate during the live teardown window.

PR B (out of scope here; after live teardown completes and is verified at 0 resources) deletes `apps/web-platform/infra/ci-ssh-key-root/`, `.github/workflows/apply-ci-ssh-key-root.yml`, `apps/web-platform/infra/ci-ssh-key-root.test.sh`, and remaining registry rows, and closes `#14105`.

## Stack Skills

- soleur:typescript-node (repo root carries `tsconfig.json` / `package.json`; no TypeScript files modified in PR A)
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform; no Next.js app code modified in PR A)

## Problem Statement / Motivation

1. **Superseded privileged root still holds live secrets and vendor objects.** Run `49519295434` provisioned 8 live resources across Doppler (`soleur-ci-ssh`, `prd`, and 3 secrets), Cloudflare Access (`github-actions-ci-ssh-key-root` token and precedence-2 policy on `ssh.soleur.ai`), and `soleur-terraform-state-privileged` (`tls_private_key.ci_ssh`). Leaving an unused privileged root alive increases credential sprawl and consumes a Doppler workplace project slot.
2. **Current root and workflow block clean Terraform destruction.** Seven of the 8 resources in `apps/web-platform/infra/ci-ssh-key-root/` carry `lifecycle { prevent_destroy = true }`, and `.github/workflows/apply-ci-ssh-key-root.yml` refuses any plan containing `["delete"]` actions or `-destroy`. Deleting the directory before tearing down the live resources would orphan live Doppler/Cloudflare objects and state.
3. **Sibling repository censuses tightly pin this root and workflow.** `tests/scripts/test-infra-privileged-tier-census.sh` (`G1i-ck`, `G1l`, `G7d`, `G7k`, `G8c`, `G8d`, `G8g`, `G8i`), `tests/scripts/test-jump-holder-gate.sh` (`KEY_ROOTS`, `G2-4`, `MIN_SITES`), `tests/scripts/argv-bearer-sweep/04-s3-workflow.sh` (`S3_MANIFEST`, `S3_D5_RE`), `apps/web-platform/infra/ci-ssh-key-root.test.sh`, and `scripts/guard-vacuity-floor.test.sh` enforce strict structural invariants. A naive second job or unguarded `curl` call would violate multiple censuses and collide with sibling PR-D work.

## Proposed Solution

Implement PR A strictly as a mode-switched teardown enablement on the existing `apply` job of `.github/workflows/apply-ci-ssh-key-root.yml` (per CTO Rulings T1–T7, recorded in `knowledge-base/project/specs/feat-track-b-decommission-pr-a-teardown/decision-challenges.md`):

1. **Drop `prevent_destroy = true` on the 7 resources in `apps/web-platform/infra/ci-ssh-key-root/`:**
   - `access.tf`: `doppler_project.ci_ssh`, `doppler_environment.ci_ssh_prd`, `cloudflare_zero_trust_access_service_token.ci_ssh` (keeping `create_before_destroy = true`), `doppler_secret.ci_ssh_access_token_id`, `doppler_secret.ci_ssh_access_token_secret`.
   - `key.tf`: `tls_private_key.ci_ssh`, `doppler_secret.deploy_ssh_private_key`.
   - `main.tf`: update the line-11 comment to reflect teardown enablement.
   - **Explicitly untouched:** `apps/web-platform/infra/tunnel.tf` (`cloudflare_zero_trust_access_application.ssh` keeps `prevent_destroy = true`) and `apps/web-platform/infra/ssh-bridge-environment.tf` (`soleur-ssh-bridge/prd` keeps `prevent_destroy = true`).
2. **Mode-switch `.github/workflows/apply-ci-ssh-key-root.yml` inside the existing `apply` job:**
   - **`validate` (`Validate dispatch inputs`):** Keep single `confirm` input (T2). Accept `APPLY-CI-SSH-KEY-ROOT` (`mode=apply`) or `TEARDOWN-CI-SSH-KEY-ROOT` (`mode=teardown`); refuse any other string (`verdict=confirm_mismatch`) and any `GITHUB_REF != "refs/heads/main"` (`verdict=ref_not_main`). Emit `mode=<apply|teardown>` to `$GITHUB_OUTPUT` (never `$GITHUB_ENV`, satisfying `G8i`). Update `inputs.confirm.description` with zero trio secret names (`G1l`).
   - **`teardown-preconditions` (`id: teardown-preconditions`, `if: steps.validate.outputs.mode == 'teardown'`, placed AFTER `bucket-post` and BEFORE `tfvars`):**
     - **Xtrace refusal** on line 2 (`case "$-" in *x*) ...; exit 1 ;; esac`) before touching `DOPPLER_TOKEN_TF`.
     - **Check 1 (Doppler 0-service-token live API check, T3a/T3b):** `export LC_ALL=C`; read `${DOPPLER_TOKEN_TF:-}`, trim trailing `[[:space:]]`, refuse empty or `readonly DTF_STANDIN='dp.pt.tierAplaceholderNotARealToken0000000000'` (`G8g`). `unset TF_VAR_doppler_token_tf` before calling `bc_curl` (defense-in-depth). Bind `readonly target_project="soleur-ci-ssh"` on its own uncontinued line (`G7d`, keeping `soleur-ci-ssh` off the `bc_curl` logical line even in inline comments or `|| { ... }`). Source `${GITHUB_WORKSPACE:?}/scripts/lib/bearer-curl.sh || { ...; exit 1; }` (ADR-280 D1). Allocate `tokens_body="$(umask 077; mktemp "${RUNNER_TEMP:?}/csk-tokens.XXXXXXXX")"` with a `cleanup()` function guarding `[[ -f "$tokens_body" && ! -L "$tokens_body" ]]` registered via `trap cleanup EXIT INT TERM HUP` before `bc_curl`. Call `bc_curl apply-ci-ssh-key-root 'Authorization:Bearer :DOPPLER_TOKEN_TF' -- -sS -X GET --proto '=https' --proto-redir '=https' --max-time 10 -o "$tokens_body" -w '%{http_code}' "https://api.doppler.com/v3/configs/config/tokens?project=${target_project}&config=prd"` (no `2>/dev/null`, no `-f`, never branching on rc `2` — and never mentioning `-eq 2`, `rc == 2`, or `case "$rc"` even in comments per `S3_D5_RE`), then immediately `unset DOPPLER_TOKEN_TF`. Validate `[[ "$http_code" =~ ^[0-9]{3}$ ]] || http_code="invalid"`. Fail closed unless `bc_rc -eq 0` AND `http_code == "200"` (emit distinct diagnostic on `404` noting wrong scope OR prior partial destroy already deleted `doppler_project.ci_ssh`). Parse `$tokens_body` with `python3 -I` enforcing a 1 MiB body size cap, `parse_constant=_reject_const` (rejecting `NaN`/`Infinity`/`-Infinity`), `object_pairs_hook=unique_keys`, `isinstance(doc, dict)`, none of `"page"`, `"next_page"`, `"cursor"` in `doc`, `"tokens" in doc and isinstance(doc["tokens"], list)`, `len(doc["tokens"]) == 0`, catching `Exception` and emitting only a static reason token (never `str(e)` or raw body). Shred `$tokens_body` immediately after parse.
     - **Check 2 (Repo-wide `soleur-ci-ssh` caller scan):** Run `git -C "${GITHUB_WORKSPACE:?}" -c core.quotePath=true grep -z -lE '(^|[^A-Za-z0-9_-])soleur-ci-ssh([^A-Za-z0-9_-]|$)' HEAD -- . ':(exclude)apps/web-platform/infra/ci-ssh-key-root/**' ':(exclude)apps/web-platform/infra/ci-ssh-key-root.test.sh' ':(exclude).github/workflows/apply-ci-ssh-key-root.yml' ':(exclude)tests/scripts/test-infra-privileged-tier-census.sh' ':(exclude)knowledge-base/**'` capturing `grep_rc` cleanly (`set +e ... set -e` or `|| grep_rc=$?` per AP-022). Use `if [[ "$grep_rc" -eq 0 ]]` (callers found -> refuse, sanitizing each NUL-delimited path with positive allowlist `[^A-Za-z0-9._/@-]` -> `?`, max 160 chars, max 20 paths) `elif [[ "$grep_rc" -ne 1 ]]` (git error -> fail closed; never write `-eq 2` / `rc == 2` / `case "$rc"` even in comments). Also avoid any `terraform <verb>` string anywhere in `teardown-preconditions` (including comments and `echo`, per `TFCMD`).
     - Emit `echo "ok=true" >> "${GITHUB_OUTPUT:?}"` as the final line on pass.
   - **`Terraform plan` (single step, single `terraform plan` invocation):** Read `MODE: ${{ steps.validate.outputs.mode }}` and `TEARDOWN_PRECONDITIONS_OK: ${{ steps.teardown-preconditions.outputs.ok }}`. Validate `MODE` (`apply` -> `plan_flags=()`, `teardown` -> require `TEARDOWN_PRECONDITIONS_OK == "true"` else refuse with `verdict=ci_ssh_key_root_teardown_preconditions_skipped`, set `plan_flags=(-destroy)`, anything else -> fail closed with `verdict=ci_ssh_key_root_mode_invalid`). Keep `-destroy` exclusively on `plan_flags=(-destroy)` (never in `echo`, `::error::`, descriptions, or `notify` per `WF.bans`). Run `terraform plan ${plan_flags[@]+"${plan_flags[@]}"} -input=false -no-color -out "$RUNNER_TEMP/tfplan"` (preserves `WF.plan-once`, `WF.saved-plan`, `WF.tfplan-writes`, `G8d`).
   - **`allowlist` (`id: allowlist`, strictly unconditional — no `if:`, no `continue-on-error`):** Upgrade header from `set -uo pipefail` to `set -euo pipefail` (keeping `set +e ... set -e` only around `terraform show -json "$RUNNER_TEMP/tfplan" 2>/dev/null | jq -r -s ... 2>/dev/null`). Receive `MODE: ${{ steps.validate.outputs.mode }}` and `TEARDOWN_PRECONDITIONS_OK: ${{ steps.teardown-preconditions.outputs.ok }}`. Fail closed if `MODE` is not `apply` or `teardown` (`verdict=ci_ssh_key_root_mode_invalid`), or if `MODE == "teardown"` and `TEARDOWN_PRECONDITIONS_OK != "true"` (`verdict=ci_ssh_key_root_teardown_preconditions_skipped`). Inside `jq` (`--arg mode "$MODE"`, preserving exact single defs `def create_addrs`, `def declared(`, `def allowed` per `ALLOW_DEFS == 1|1|1`):
     - Require `length == 1`, `(.[0] | type) == "object"`, `has("format_version")`, `(.[0].resource_changes | type) == "array"`, `(.[0].resource_changes | length) > 0` (T4: fail closed on empty/omitted `resource_changes` in both modes); type-check every `.resource_changes[]` item as `"object"` and `.change` as `"object"` BEFORE projecting `.address`, and require string `.address` and string-array `.change.actions`.
     - Explicit mode predicate in `def allowed:` (`($mode == "apply" and ...) or ($mode == "teardown" and ...)`, never `else`):
       - `apply` mode: every item has `declared(.address)`, `.change.importing == null`, `.previous_address == null`, and `.change.actions` in `(["no-op"], ["create"])`.
       - `teardown` mode: every item has `declared(.address)`, `.change.importing == null`, `.previous_address == null`, `.change.actions` in `(["no-op"], ["delete"])`, **AND** `any($c[]; .[1] == ["delete"])` (on all-no-op teardown plan, emit `verdict=ci_ssh_key_root_non_additive` PLUS a second detail line `refused all-no-op teardown plan (0 deletes)` so `${report#*$'\n'}` never collapses to the header line).
     - Branch `verdict=ci_ssh_key_root_non_additive` error text by `$MODE` (AP-021, removing stale M3 prose). Keep the exact 5 emitted verdicts (`ok`, `ci_ssh_key_root_mode_invalid`, `ci_ssh_key_root_teardown_preconditions_skipped`, `ci_ssh_key_root_plan_unreadable`, `ci_ssh_key_root_non_additive`) matched 1:1 with `G3.*` cases (`G3.allowlist-verdicts-reachable`).
     - Emit `changes=${n}` to `$GITHUB_OUTPUT`.
   - **`gate` (`id: gate`) and `Terraform apply (saved plan, gated)`:** Completely untouched and strictly unconditional (`no if:`, preserving `WF.gate-body`, `WF.allowlist-gates-apply`, `M8`, `H2`, `G2-4`, `MIN_SITES`, and `connector-guard-plan`).
   - **Post-apply verification (T6):**
     - `id: publish`: keep body and `PUBLISH_ENV` verbatim, gated with `if: steps.validate.outputs.mode == 'apply'`.
     - `id: verify-teardown`: gated with `if: steps.validate.outputs.mode == 'teardown'`, `working-directory: ${{ env.CI_SSH_KEY_DIR }}`, `env: { CHANGES: ${{ steps.allowlist.outputs.changes }} }`. Validate `CHANGES` via `case "${CHANGES:-}" in ''|0*|*[!0-9]*) ... ;; esac`. Run `terraform show -json 2>/dev/null | jq -r -s "$program" 2>/dev/null` inside `set +e ... set -e` capturing `rc=${PIPESTATUS[0]},${PIPESTATUS[1]}`. Require `length == 1`, `(.[0] | type) == "object"`, `has("format_version")` and `(.[0].format_version | type) == "string"` and `(.[0].format_version | length) > 0`, and reject plan/errored keys (`planned_values`, `resource_changes`, `configuration`, `prior_state`, `errored`). Accept absent `.values` (`remaining=0`) OR `.values` is an object where optional `outputs` (if present) is an empty object (`type == "object" and length == 0`) and optional `root_module` is an object whose optional `resources` and `child_modules` are arrays of length 0 (zero `// []` / `// {}` coalescing; rejecting `null`/`false`/non-object/non-array/count > 0). Emit `SOLEUR_CI_SSH_KEY_ROOT_TEARDOWN result=destroyed deleted=${CHANGES} remaining=0` to stdout and `$GITHUB_STEP_SUMMARY`.
   - **`Shred` (`if: always()`):** Keep as sole `always()` step; add `"$RUNNER_TEMP"/csk-tokens.*` to the sweep and guard each iteration with `if [[ -f "$f" && ! -L "$f" ]]; then shred -u "$f" || rm -f "$f" || true; fi` so an error or symlink cannot abort before shredding `errored.tfstate` (preserving `M28`'s comment anchor `# The plan embeds TF_VAR_doppler_token_tf.` directly above `Shred`).
   - **`notify-ci-ssh-key-root-apply`:** Preserve `WF.notify-job`'s substring (`not successful (failed, cancelled or rejected); a partial apply is possible; read the refusal verdict, then re-dispatch`), add partial-teardown + `infra-credential-tiers-8209.md` recovery note, and replace the stale M3 line with accurate Track A (`soleur-ssh-bridge/prd`, `#10582`) wording with zero trio secret names (`G1l`).
3. **Update guards & documentation (in scope of PR A):**
   - `apps/web-platform/infra/ci-ssh-key-root.test.sh`: update `ROOT.prevent-destroy.*` (assert all 7 dropped while `ROOT.main-app-prevent-destroy` stays `1|1` on `tunnel.tf`), narrow `WF.bans` `destroy_flag` check to exactly 1 mode-gated `-destroy` inside `Terraform plan` (0 outside), update `WF.step-set`, add explicit `WF.teardown-preconditions`, `WF.publish`, `WF.verify-teardown`, `WF.shred` (`csk-tokens`), and `WF_FACTS` YAML `env:` pins for `Terraform plan` and `allowlist`, update `WF.validate`, extract and execute `Terraform plan` (`EXTRACT.plan` / TS4b), expand `G3` allowlist cases (driving all 5 verdicts across both `apply` and `teardown` arms + all-no-op teardown refusal + `create,delete` refusal), add executed tests for `teardown-preconditions` (Check 1 HTTP/JSON/stand-in/pagination/xtrace/404/count>0 + hostile-canary argv/output non-leak + 0-curl-calls assertion on pre-curl refusals; Check 2 real `git init` fixtures using synthesized `apps/web-platform/infra/scripts/synth-ssh-trio-bootstrap.sh` — NEVER literal `g1b-ssh-trio-bootstrap.sh`, which would trigger `grep-q-pipe-guard.test.sh` `PJ_TRIPLES` — with `scripts/lib/bearer-curl.sh` staged in every fixture and `assert_fixture_dir "$repo"` inside the `git -C` helper) and `verify-teardown`, replace `M2` with its exact inverse mutant (re-injecting `prevent_destroy = true` on `doppler_secret.ci_ssh_access_token_secret`), scope `M9` to `publish`, preserve `M28`'s comment anchor, add teardown code mutants, and recompute exact zero-slack `MUTANT_FLOOR`, `ASSERT_FLOOR_BASE`, `ASSERT_FLOOR_MUTANTS` (contiguous above `if [[ "$cases" -lt "$_floor" ]]; then` for `guard-vacuity-floor.test.sh`).
   - `tests/scripts/test-infra-privileged-tier-census.sh:2553`: remove `"soleur-ci-ssh"` from `G7K_PROJECTS` ONLY (T5); keep it in `G7_PROJECTS` and `G7_OWNER_ROOTS`; do NOT touch `trio-baseline.tsv`, `CENSUS_ROWS`, or `MUTANT_FLOOR`.
   - `tests/scripts/argv-bearer-sweep/04-s3-workflow.sh:121-131`: add `.github/workflows/apply-ci-ssh-key-root.yml` to `S3_MANIFEST` (required because the workflow now sources `scripts/lib/bearer-curl.sh`).
   - Docs (T7): `ADR-327` (dated 2026-12-15 addendum), `ADR-320:31` (1-line progress note), `model.c4:991-992` + `model.likec4.json` (regenerated via `scripts/regenerate-c4-model.sh`), and `infra-credential-tiers-8209.md:128, 158-218` (teardown mode, Case A T3b 404 deadlock recovery, Cloudflare v4.52.7 token-read 404 recovery, post-teardown read-only verification checklist; preserving `inngest_link_flag`, `| O5 |`, and `admin-ip-refresh`).

## Files to Edit

1. `apps/web-platform/infra/ci-ssh-key-root/access.tf` — remove `prevent_destroy = true` on 5 resources (keep `create_before_destroy = true` on `service_token` and `precondition` on `policy`).
2. `apps/web-platform/infra/ci-ssh-key-root/key.tf` — remove `prevent_destroy = true` on 2 resources.
3. `apps/web-platform/infra/ci-ssh-key-root/main.tf` — update line-11 comment to reflect teardown enablement.
4. `.github/workflows/apply-ci-ssh-key-root.yml` — mode-switch `validate`, add `teardown-preconditions`, parameterize `Terraform plan` with conditional `-destroy`, make `allowlist` mode-aware, gate `publish` on `mode == 'apply'`, add `verify-teardown` on `mode == 'teardown'`, extend `shred` for `csk-tokens.*` with loop resilience, update `notify-ci-ssh-key-root-apply` email copy.
5. `apps/web-platform/infra/ci-ssh-key-root.test.sh` — update assertions, executed step tests, mutation matrix, and zero-slack floors (`MUTANT_FLOOR`, `ASSERT_FLOOR_BASE`, `ASSERT_FLOOR_MUTANTS`).
6. `tests/scripts/test-infra-privileged-tier-census.sh` — single-line `G7K_PROJECTS` update at line 2553 excluding `"soleur-ci-ssh"` (T5; `G7_PROJECTS`, `G7_OWNER_ROOTS`, `CENSUS_ROWS`, `MUTANT_FLOOR`, and `trio-baseline.tsv` untouched).
7. `tests/scripts/argv-bearer-sweep/04-s3-workflow.sh` — add `.github/workflows/apply-ci-ssh-key-root.yml` to `S3_MANIFEST` (lines 121–131).
8. `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md` — append dated 2026-12-15 Track B decommission PR A addendum.
9. `knowledge-base/engineering/architecture/decisions/ADR-320-terraform-minted-secrets-must-not-land-in-tier-a-readable-state.md` — add 1-line 2026-12-15 progress note at line 31.
10. `knowledge-base/engineering/architecture/diagrams/model.c4` — update falsified edge descriptions at lines 991–992.
11. `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — regenerate from `model.c4` via `scripts/regenerate-c4-model.sh`.
12. `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` — update Group 2 row (L128), add 2026-12-15 Track B decommission note and `Teardown and recovery after a partial teardown` section (Case A T3b 404 deadlock, Case B Cloudflare v4.52.7 404-on-delete gotcha, Case C empty-state/R2-object fate in PR B, pre-dispatch & post-teardown read-only checklists).

## Files to Create

None (all edits are to existing tracked files; planning artifacts live under `knowledge-base/project/plans/` and `knowledge-base/project/specs/feat-track-b-decommission-pr-a-teardown/`).

## Open Code-Review Overlap

None — `gh issue list --label code-review --state open --limit 200` returned 0 issues naming any of the 12 planned files. (Note: open `deferred-scope-out` issue `#14105` references `apps/web-platform/infra/ci-ssh-key-root.test.sh`; PR A explicitly uses `Ref #14105` and defers closure to PR B, which deletes `ci-ssh-key-root.test.sh`.)

## Hypotheses

*(Triggered by Phase 1.4 / §4.5 keyword match on `SSH` in the feature description. PR A is a planned Terraform decommission, not an active SSH outage investigation; each L3–L7 layer carries an explicit verification artifact / opt-out per `plan-network-outage-checklist.md`.)*

1. **L3 — Firewall allow-list:** Opt-out verified — `apps/web-platform/infra/ci-ssh-key-root/` contains 0 `hcloud_firewall`, `connection`, or `provisioner` blocks (`ROOT.census` asserts `provisioner:0`, `hcloud:0`), and PR A opens zero SSH connections.
2. **L3 — DNS / routing:** Opt-out verified — `ssh.soleur.ai` DNS and `cloudflare_zero_trust_access_application.ssh` (`apps/web-platform/infra/tunnel.tf:290-309`) are untouched; `local.jump_holder` is `"web-1"` (`tunnel.tf:41`).
3. **L7 — TLS / proxy layer:** Verified for outbound HTTPS to `api.doppler.com` — enforced via `bc_curl --proto '=https' --proto-redir '=https'` (`scripts/lib/bearer-curl.sh`, cert verification on; `scripts/encryption-posture-ledger.json:1301` `X25519MLKEM768`).
4. **L7 — Application layer:** Verified — `gh run list --workflow=apply-ci-ssh-key-root.yml` confirmed run `49519295434` (`success`, `2026-12-15T10:30:47Z`) proved live Doppler/Cloudflare/R2 API reachability; no host `sshd` service is touched.

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues & PR (live `gh` check 2026-12-15):** `#12867` (OPEN — web-1 retirement step 3), `#13786` (OPEN — three `cf-tunnel-ssh-bridge` callers without protected env), `#14105` (OPEN — share HCL probe/mutation harness between `ci-ssh-key-root.test.sh` and `git-data-root-key.test.sh`), PR `#14231` (OPEN, draft, `feat-track-b-decommission-pr-a-teardown`). PR A uses `Ref #12867`, `Ref #13786`, `Ref #14105` and closes none.
- **Live state premise:** `gh run list --workflow=apply-ci-ssh-key-root.yml` confirmed 1 completed `success` run (`49519295434`, `2026-12-15T10:30:47Z`, branch `main`), proving all 8 resources of `apps/web-platform/infra/ci-ssh-key-root/` currently exist live in `soleur-terraform-state-privileged`, Doppler `soleur-ci-ssh/prd`, and Cloudflare Access. Track A (G1b `#10582`, PRs `#14163` and `#14194`) cut all SSH bridge callers over to `soleur-ssh-bridge/prd`, superseding Track B.
- **Cited files on `origin/main`:** Confirmed `apps/web-platform/infra/ci-ssh-key-root/{access.tf,key.tf,main.tf,variables.tf,.terraform.lock.hcl}`, `.github/workflows/apply-ci-ssh-key-root.yml`, `apps/web-platform/infra/ci-ssh-key-root.test.sh`, `apps/web-platform/infra/tunnel.tf` (`cloudflare_zero_trust_access_application.ssh` carries `prevent_destroy = true`, `local.jump_holder = "web-1"`).
- **Collision precheck:** `collision-precheck.sh` for `12867`, `13786`, `14105` reported `prs=none` (no colliding open PRs); `foreign=2194434` is an unrelated `test-all.sh` run in `.worktrees/feat-wave-3a-legal-gate-a-french-counsel-packet`.
- **ADR corpus check:** Checked `ADR-327` (`:803-825`), `ADR-320` (`:31`), `ADR-241` (`D11`), and `ADR-280` (stdin-config `bc_curl`, no `2>/dev/null`). PR A supersedes the 2026-12-13 addendum's create/no-op-only rule and M2–M4 plan; CTO T7 mandates updating `ADR-327`, `ADR-320:31`, `model.c4:991-992` (+ `model.likec4.json`), and `infra-credential-tiers-8209.md` in PR A.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**
1. The 7 `prevent_destroy`-guarded resources in `apps/web-platform/infra/ci-ssh-key-root/` allow `terraform plan -destroy`, while `cloudflare_zero_trust_access_application.ssh` in `apps/web-platform/infra/tunnel.tf` retains `prevent_destroy = true`.
2. `.github/workflows/apply-ci-ssh-key-root.yml` admits a reviewer-gated, `refs/heads/main`-only teardown dispatch that fails closed unless `soleur-ci-ssh/prd` has 0 Doppler service tokens (live API check via `bc_curl` + `DOPPLER_TOKEN_TF`, rejecting stand-in, non-200, pagination, malformed JSON, or count > 0) AND 0 repo-wide callers reference `soleur-ci-ssh`.
3. Teardown plans via `terraform plan -destroy -input=false -no-color -out "$RUNNER_TEMP/tfplan"`, restricts the saved plan via a strict delete-only allowlist across the exact 8 declared addresses (`["delete"]` or `["no-op"]` with at least one `["delete"]`; refusing `create`, `update`, `replace`, `forget`, undeclared addresses, `importing`, `moved`, and empty/unparseable plans), runs `ci_key_rotation_gate` + `connector-guard-plan` + `ci_key_rotation_bound`, applies the saved plan, verifies post-teardown state has 0 resources and emits `SOLEUR_CI_SSH_KEY_ROOT_TEARDOWN`, and shreds `$RUNNER_TEMP/tfplan` and temp files in `if: always()`.
4. Every existing apply-arm safety invariant and every sibling repository guard stays green, without touching `trio-baseline.tsv`.

**Cut List (mechanisms cut before design):**
- Separate `teardown:` workflow job -> Properties 2–3 -> Cut (CTO T1: reusing existing `apply` job avoids duplicating 12 steps and churning `G1i-ck`, `G8c`, `G8i`, `G2-4`).
- Separate `mode` dispatch input alongside `confirm` -> Property 2 -> Cut (CTO T2: distinct `confirm` literal `TEARDOWN-CI-SSH-KEY-ROOT` eliminates mode/confirm mismatch and preserves `WF.dispatch-only` and `WF.validate-and-loader`).
- Conditional `if:` on `Terraform apply` + editing `bastion-host-replace-gate.sh` for 0-resource destroy plans -> Property 3 -> Cut (CTO T4: failing closed on empty/omitted `resource_changes` preserves unconditional `allowlist` -> `gate` -> `apply`, `WF.allowlist-gates-apply`, `M8`, `H2`, and catches state-loss orphans; partial-destroy re-runs with `soleur-ci-ssh/prd` still live and 1–7 resources remaining pass cleanly, while a Doppler-deleted/Cloudflare-remaining split follows Case A runbook recovery).
- New ADR ordinal -> Property 4 -> Cut (CTO T7: dated addendum in `ADR-327` + 1-line progress note in `ADR-320`).
- Editing `tests/scripts/trio-baseline.tsv` -> Property 4 -> Cut (verified `trio-baseline.tsv` tracks only deploy-channel trio stems and has zero `ci-ssh-key-root` rows).

### Institutional Learnings & Precedents Applied

- `2026-12-13-my-fix-commit-pinned-step-ids-and-names-while-the-defect-lived-in-bodies-and-spellings.md`: Pin executed bodies, single `terraform plan` producer, and single `$RUNNER_TEMP/tfplan` writer.
- `2026-11-03-fixture-fields-must-match-the-wire-shape-and-jq-coalesce-swallows-false.md`: Never use `// []` or `// {}` to coerce `null`/`false` to empty; require explicit `has(...)` + `type == "array"` / `type == "object"`.
- `2026-05-16-adr-amendment-required-when-reversing-and-destroy-guard-empty-string-bypass.md`: Validate numeric counts with `^[0-9]+$` / `^[1-9][0-9]*$` under `set -euo pipefail`.
- `2026-12-14-composite-environ-allowlist-must-permit-prior-loader-exports.md`: Refuse `DTF_STANDIN='dp.pt.tierAplaceholderNotARealToken0000000000'` (after trimming trailing whitespace).
- `2026-12-02-an-elif-floor-is-not-a-constructible-vacuity-mutant.md`: Keep `ASSERT_FLOOR_BASE`, `ASSERT_FLOOR_MUTANTS`, and `_floor=$((...))` as contiguous simple assignments immediately above standalone `if [[ "$cases" -lt "$_floor" ]]; then`.
- `ADR-280` & `tests/scripts/argv-bearer-sweep/04-s3-workflow.sh`: `bc_curl` with literal `SCRIPT=apply-ci-ssh-key-root`, no `2>/dev/null`, no `case "$rc"` or `-eq 2` anywhere in the step, and register `.github/workflows/apply-ci-ssh-key-root.yml` in `S3_MANIFEST`.
- **Provider-source verifications (Terraform `1.10.5`, `cloudflare/cloudflare` `4.52.7`, `DopplerHQ/doppler` `1.21.2`, `hashicorp/tls` `4.3.0`):**
  - `create_before_destroy = true` on `cloudflare_zero_trust_access_service_token.ci_ssh` does not invert destroy order in `DestroyMode` (`transform_destroy_cbd.go:120-150`); `access_policy` destroys before `service_token`.
  - `data.cloudflare_zero_trust_access_application.ssh` is filtered out of `resource_changes` in `terraform show -json` (`internal/command/jsonplan/plan.go:400-407`), and `precondition` is skipped on pure destroy.
  - `cloudflare_zero_trust_access_service_token` in v4.52.7 does not call `d.SetId("")` on 404 Read and does not ignore `*cloudflare.NotFoundError` on Delete (`resource_cloudflare_access_service_tokens.go:62-120, 209-225`) — documented in `infra-credential-tiers-8209.md` Case B recovery.
- **Push-trigger operational note (COO):** Editing `apps/web-platform/infra/ci-ssh-key-root.test.sh` is not excluded by `!apps/web-platform/infra/ci-ssh-key-root/**` in `apply-web-platform-infra.yml`, so merging PR A triggers a no-op push run of `apply-web-platform-infra.yml` (same as M1 PR `#14115`, run `49515988359`) with zero production mutations; verify that run finishes green post-merge before dispatching teardown.

### Precedent-Diff Verification (Deepen-Plan §4.4)

| Precedent | Contract Checked | Aligned or Intentionally Different |
|---|---|---|
| `.github/workflows/cf-lb-overlay.yml:432-469` + `tests/scripts/lib/cf-lb-overlay-gate.sh:185-197` | Mode-gated `-destroy` + `allowlist` plan-JSON verification + `apply` saved plan | **Aligned** — single `terraform plan` invocation with `plan_flags=(-destroy)` in teardown mode and strict action allowlist before `terraform apply "$RUNNER_TEMP/tfplan"`. |
| `apps/web-platform/infra/scripts/web-probes-token-rotation-verify.sh:91-195` | `bc_curl` call to `api.doppler.com/v3/configs/config/tokens`, `DTF_STANDIN` refusal, `python3 -I` strict JSON parse with `unique_keys`, no raw-body echo | **Aligned** — identical `bc_curl` pattern plus `parse_constant`, 1 MiB cap, `"page"`/`"next_page"`/`"cursor"` rejection, and `LC_ALL=C` trim. |
| `scripts/lib/bearer-curl.sh` + `tests/scripts/argv-bearer-sweep/04-s3-workflow.sh` | `S3_MANIFEST` registration, literal `SCRIPT=apply-ci-ssh-key-root`, no `2>/dev/null`, no `rc == 2` / `-eq 2` / `case "$rc"` anywhere in step (`S3_D5_RE` scans comments too) | **Aligned** — registered in `S3_MANIFEST` and strictly compliant with D1–D6. |
| `.github/workflows/inngest-provision-rehearsal.yml` | Temp file `umask 077` + `mktemp` under `$RUNNER_TEMP` + `shred` in `if: always()` | **Aligned** — `$RUNNER_TEMP/csk-tokens.XXXXXXXX` shredded both via `cleanup()` trap (`EXIT INT TERM HUP`, `-f && ! -L`) and in `Shred` (`if: always()`). |

### Verify-the-Negative Summary (Deepen-Plan §4.45)

10 negative-condition checks verified against live disk files before finalizing this plan:
1. `tests/scripts/trio-baseline.tsv`: confirmed 0 rows for `ci-ssh-key-root` or `apply-ci-ssh-key-root.yml` (untouched by PR A).
2. `tests/scripts/test-infra-privileged-tier-census.sh`: confirmed 0 `g7k-*` mutants target `soleur-ci-ssh`, so removing `"soleur-ci-ssh"` from `G7K_PROJECTS` (`:2553`) leaves `MUTANT_FLOOR` and `CENSUS_ROWS` intact.
3. `.claude/hooks/grep-q-pipe-guard.test.sh` (`PJ_TRIPLES`): confirmed stubbing `curl` in `ci-ssh-key-root.test.sh` does NOT add a triple, whereas naming literal `g1b-ssh-trio-bootstrap.sh` WOULD increment `PJ_TRIPLES` (475 -> 476) — avoided via synthesized `apps/web-platform/infra/scripts/synth-ssh-trio-bootstrap.sh`.
4. `tests/scripts/argv-bearer-sweep/04-s3-workflow.sh` (`S3_D5_RE`): confirmed raw unstripped body scan (comments NOT stripped) — zero `-eq 2`, `rc == 2`, or `case "$rc"` strings in `teardown-preconditions`.
5. `tests/scripts/test-infra-privileged-tier-census.sh` (`G7d`, `G8i`): confirmed `G7d` only skips full-line `^\s*#` comments and `G8i` scans `echo` strings in `validate` — contracts baked into Phase 2.
6. `apps/web-platform/infra/ci-ssh-key-root.test.sh` (`TFCMD`, `WF.bans`, `ALLOW_DEFS`, `G3.allowlist-verdicts-reachable`, `M9`, `M28`): confirmed raw-text scanner boundaries — `teardown-preconditions` free of `terraform <verb>`, `-destroy` isolated to `plan_flags=(-destroy)`, `ALLOW_DEFS == 1|1|1` preserved, `M9` scoped to `publish`, `M28` anchor preserved.
7. `scripts/guard-vacuity-floor.test.sh` (`PROMOTED_FILES`): confirmed contiguous `ASSERT_FLOOR_BASE`/`ASSERT_FLOOR_MUTANTS`/`_floor=$((...))` layout above `if [[ "$cases" -lt "$_floor" ]]; then` and no unclosed `<<WORD` in strings/sed.
8. `apps/web-platform/infra/tunnel.tf` & `ssh-bridge-environment.tf`: confirmed untouched (`prevent_destroy = true` intact on `cloudflare_zero_trust_access_application.ssh` and `soleur-ssh-bridge/prd`).
9. `scripts/regenerate-c4-model.sh`: confirmed exact full path on disk.
10. `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`: confirmed pinned strings (`inngest_link_flag`, `| O5 |`, `admin-ip-refresh`) preserved across runbook edits.

### CTO Technical Rulings (2026-12-15)

Recorded in `knowledge-base/project/specs/feat-track-b-decommission-pr-a-teardown/decision-challenges.md`:
- **T1:** Mode-switch the existing `apply` job (Option A).
- **T2:** Keep `confirm`-only dispatch input (`APPLY-CI-SSH-KEY-ROOT` / `TEARDOWN-CI-SSH-KEY-ROOT`), writing `mode` to `$GITHUB_OUTPUT` (Option A).
- **T3a / T3b:** Use `bc_curl` REST API `GET https://api.doppler.com/v3/configs/config/tokens?project=${target_project}&config=prd` with `readonly target_project="soleur-ci-ssh"` on a separate line, explicit `DTF_STANDIN` refusal, no `2>/dev/null`, strict JSON `{"tokens": []}` + `unique_keys` + `"page"` rejection; fail closed on HTTP 404 (Option A).
- **T4:** Fail closed on 0-resource destroy plans; keep `allowlist`, `gate`, and `apply` strictly unconditional (`no if:`) (Option A).
- **T5:** Remove `"soleur-ci-ssh"` from `G7K_PROJECTS` only (`tests/scripts/test-infra-privileged-tier-census.sh:2553`); keep it in `G7_PROJECTS` and `G7_OWNER_ROOTS`; leave `trio-baseline.tsv`, `CENSUS_ROWS`, and `MUTANT_FLOOR` untouched.
- **T6:** Two mutually-exclusive post-apply steps (`publish` gated on `mode == 'apply'`, new `verify-teardown` gated on `mode == 'teardown'`).
- **T7:** Update `ADR-327`, `ADR-320:31`, `model.c4:991-992` (+ `model.likec4.json`), and `infra-credential-tiers-8209.md:128, 158-218` in PR A.

## Technical Approach

### Architecture & Implementation Phases

#### Phase 1: Drop `prevent_destroy` in `ci-ssh-key-root` HCL & Update `G7K_PROJECTS`
- Edit `apps/web-platform/infra/ci-ssh-key-root/access.tf`: remove `prevent_destroy = true` on `doppler_project.ci_ssh`, `doppler_environment.ci_ssh_prd`, `cloudflare_zero_trust_access_service_token.ci_ssh` (retaining `lifecycle { create_before_destroy = true }`), `doppler_secret.ci_ssh_access_token_id`, `doppler_secret.ci_ssh_access_token_secret`. Leave `data.cloudflare_zero_trust_access_application.ssh` and `cloudflare_zero_trust_access_policy.ci_ssh_service_token` (including its `precondition`) intact.
- Edit `apps/web-platform/infra/ci-ssh-key-root/key.tf`: remove `prevent_destroy = true` on `tls_private_key.ci_ssh` and `doppler_secret.deploy_ssh_private_key`.
- Edit `apps/web-platform/infra/ci-ssh-key-root/main.tf`: update line-11 comment.
- Edit `tests/scripts/test-infra-privileged-tier-census.sh:2553`: change `G7K_PROJECTS = G7_PROJECTS + ("soleur-github-app",)` to exclude `"soleur-ci-ssh"` with a dated PR A comment (`tuple(p for p in G7_PROJECTS if p != "soleur-ci-ssh") + ("soleur-github-app",)`), keeping `"soleur-ci-ssh"` in `G7_PROJECTS` and `G7_OWNER_ROOTS`.
- Verify `terraform init -backend=false -lockfile=readonly && terraform validate` in `apps/web-platform/infra/ci-ssh-key-root/` (with `TF_DATA_DIR` in `/tmp`).

#### Phase 2: Add Mode-Switched Teardown Arm to `.github/workflows/apply-ci-ssh-key-root.yml` & Register `S3_MANIFEST`
- **Static-scanner text contracts enforced across every Phase 2 edit:**
  - `G7d` skips only full-line `^\s*#` comments -> keep `readonly target_project="soleur-ci-ssh"` on its own uncontinued line and keep the `bc_curl` logical line free of `soleur-ci-ssh` (even in inline comments or `|| { ... }`).
  - `G8i` scans `code_blob` including `echo` strings inside `validate` -> zero mentions of `GITHUB_ENV` or `GITHUB_PATH` anywhere in `validate`.
  - `S3_D5_RE` (`04-s3-workflow.sh`) does not strip `#` comments -> zero mentions of `-eq 2`, `rc == 2`, or `case "$rc"` anywhere in `teardown-preconditions` (not even in comments).
  - `TFCMD` scans raw unstripped `run:` bodies for `terraform [a-z]` and `WF.bans` scans all non-comment lines for `terraform destroy` / `-destroy` -> zero `terraform <verb>` strings in `teardown-preconditions` (including comments/echo), and `-destroy` appears ONLY on `plan_flags=(-destroy)` inside `Terraform plan`.
- Update `inputs.confirm.description` to document both `APPLY-CI-SSH-KEY-ROOT` and `TEARDOWN-CI-SSH-KEY-ROOT` (zero `TRIO_NAMES` literals per `G1l`).
- Update `validate` (`Validate dispatch inputs`): map `APPLY-CI-SSH-KEY-ROOT` -> `mode=apply`, `TEARDOWN-CI-SSH-KEY-ROOT` -> `mode=teardown`, verify `GITHUB_REF == "refs/heads/main"` BEFORE writing `mode=${mode}` to `${GITHUB_OUTPUT:?}` (never mentioning `GITHUB_ENV` or `GITHUB_PATH` per `G8i`).
- Add `id: teardown-preconditions` step (`if: steps.validate.outputs.mode == 'teardown'`, immediately after `bucket-post` and before `tfvars`):
  - Line 2 xtrace refusal (`case "$-" in *x*) ...; exit 1 ;; esac`).
  - `export LC_ALL=C`; guarded `${DOPPLER_TOKEN_TF:-}` read, trailing `[[:space:]]` trim, empty refusal, and `DTF_STANDIN='dp.pt.tierAplaceholderNotARealToken0000000000'` refusal (`G8g`), plus `unset TF_VAR_doppler_token_tf` before `bc_curl`.
  - `readonly target_project="soleur-ci-ssh"` on its own uncontinued statement (`G7d`).
  - Source `${GITHUB_WORKSPACE:?}/scripts/lib/bearer-curl.sh || { echo "::error::verdict=ci_ssh_key_root_teardown_bearer_lib_missing ..."; exit 1; }`.
  - Allocate temp response file via `tokens_body="$(umask 077; mktemp "${RUNNER_TEMP:?}/csk-tokens.XXXXXXXX")"` with `cleanup()` guarding `[[ -f "$tokens_body" && ! -L "$tokens_body" ]]` registered via `trap cleanup EXIT INT TERM HUP` before `bc_curl`.
  - `bc_curl apply-ci-ssh-key-root 'Authorization:Bearer :DOPPLER_TOKEN_TF' -- -sS -X GET --proto '=https' --proto-redir '=https' --max-time 10 -o "$tokens_body" -w '%{http_code}' "https://api.doppler.com/v3/configs/config/tokens?project=${target_project}&config=prd"` (no `2>/dev/null`, no `-f`, never branching on rc `2`), immediately followed by `unset DOPPLER_TOKEN_TF`. Validate `[[ "$http_code" =~ ^[0-9]{3}$ ]] || http_code="invalid"`.
  - Fail closed on `bc_rc -ne 0` or `http_code != "200"` (distinct diagnostic on `404` pointing to `infra-credential-tiers-8209.md`).
  - `python3 -I` strict JSON parser enforcing 1 MiB body cap, `parse_constant=_reject_const`, `object_pairs_hook=unique_keys`, `isinstance(doc, dict)`, rejecting `"page"`, `"next_page"`, and `"cursor"`, requiring `"tokens" in doc and isinstance(doc["tokens"], list)` and `len == 0`, catching `Exception` and emitting only a static reason token (never `str(e)` or raw body); shred `$tokens_body`.
  - Repo-wide caller scan: `git -C "${GITHUB_WORKSPACE:?}" -c core.quotePath=true grep -z -lE '(^|[^A-Za-z0-9_-])soleur-ci-ssh([^A-Za-z0-9_-]|$)' HEAD -- . ':(exclude)apps/web-platform/infra/ci-ssh-key-root/**' ':(exclude)apps/web-platform/infra/ci-ssh-key-root.test.sh' ':(exclude).github/workflows/apply-ci-ssh-key-root.yml' ':(exclude)tests/scripts/test-infra-privileged-tier-census.sh' ':(exclude)knowledge-base/**'` capturing `grep_rc` cleanly (`set +e ... set -e` or `|| grep_rc=$?` per AP-022); refuse on `grep_rc -eq 0` (sanitizing each NUL-delimited path via positive allowlist `[^A-Za-z0-9._/@-]` -> `?`, max 160 chars, max 20 paths) or `grep_rc -ne 1` (git failure, fail closed; zero mentions of `-eq 2` / `rc == 2` / `case "$rc"` even in comments).
  - Emit `echo "ok=true" >> "${GITHUB_OUTPUT:?}"`.
- Update `Terraform plan` step: accept `MODE: ${{ steps.validate.outputs.mode }}` and `TEARDOWN_PRECONDITIONS_OK: ${{ steps.teardown-preconditions.outputs.ok }}`; validate `MODE` (`apply` vs `teardown` with `TEARDOWN_PRECONDITIONS_OK == "true"`, refusing invalid `MODE` with `verdict=ci_ssh_key_root_mode_invalid` and skipped preconditions with `verdict=ci_ssh_key_root_teardown_preconditions_skipped`); build `plan_flags=()` / `plan_flags=(-destroy)`; invoke single `terraform plan ${plan_flags[@]+"${plan_flags[@]}"} -input=false -no-color -out "$RUNNER_TEMP/tfplan"`.
- Update `allowlist` step (strictly unconditional — no `if:`, no `continue-on-error`): upgrade header to `set -euo pipefail` (keeping `set +e ... set -e` only around `terraform show -json "$RUNNER_TEMP/tfplan" 2>/dev/null | jq -r -s ... 2>/dev/null`); pass `MODE` and `TEARDOWN_PRECONDITIONS_OK`; keep exact `def create_addrs`, `def declared(`, `def allowed` (`ALLOW_DEFS == 1|1|1`) with explicit `($mode == "apply" ...) or ($mode == "teardown" ...)` (never `else`); type-check each `.resource_changes[]` item and `.change` as `"object"` BEFORE projecting `.address`; on all-no-op teardown emit a 2nd detail line (`refused all-no-op teardown plan (0 deletes)`) after `verdict=ci_ssh_key_root_non_additive`; branch `verdict=ci_ssh_key_root_non_additive` error message by `$MODE` (AP-021); keep exact 5 verdicts (`ok`, `ci_ssh_key_root_mode_invalid`, `ci_ssh_key_root_teardown_preconditions_skipped`, `ci_ssh_key_root_plan_unreadable`, `ci_ssh_key_root_non_additive`) matched 1:1 with `G3.*`.
- Keep `gate` and `Terraform apply (saved plan, gated)` verbatim and unconditional.
- Gate `publish` on `if: steps.validate.outputs.mode == 'apply'` (body & `PUBLISH_ENV` verbatim).
- Add `id: verify-teardown` (`if: steps.validate.outputs.mode == 'teardown'`, `working-directory: ${{ env.CI_SSH_KEY_DIR }}`, `env: { CHANGES: ${{ steps.allowlist.outputs.changes }} }`): validate `CHANGES` via `case "${CHANGES:-}" in ''|0*|*[!0-9]*) ... ;; esac`; run `terraform show -json 2>/dev/null | jq -r -s "$program" 2>/dev/null` inside `set +e ... set -e` capturing `PIPESTATUS[0],${PIPESTATUS[1]}`; require non-empty string `format_version`; reject `planned_values`, `resource_changes`, `configuration`, `prior_state`, and `errored`; reject non-object/non-empty `.values.outputs` and non-empty `resources`/`child_modules` (zero `// []` or `// {}` coalescing); emit `SOLEUR_CI_SSH_KEY_ROOT_TEARDOWN result=destroyed deleted=${CHANGES} remaining=0` via `tee -a "$GITHUB_STEP_SUMMARY"`.
- Update `Shred` (`if: always()`): preserve `# The plan embeds TF_VAR_doppler_token_tf.` anchor directly above `Shred` (`M28`), include `"$RUNNER_TEMP"/csk-tokens.*`, and guard each file with `if [[ -f "$f" && ! -L "$f" ]]; then shred -u "$f" || rm -f "$f" || true; fi`.
- Update `notify-ci-ssh-key-root-apply`: keep `WF.notify-job` required substring, add teardown recovery pointer to `infra-credential-tiers-8209.md`, replace stale M3 line with Track A `soleur-ssh-bridge/prd` (`#10582`) wording (zero `TRIO_NAMES`).
- Register `.github/workflows/apply-ci-ssh-key-root.yml` in `S3_MANIFEST` (`tests/scripts/argv-bearer-sweep/04-s3-workflow.sh:121-131`).

#### Phase 3: Update `apps/web-platform/infra/ci-ssh-key-root.test.sh` (Guards, Executed Step Tests, Mutation Battery, Floors)
- Update `ROOT.prevent-destroy.*` to assert `PD_<addr> == 0` for the 7 resources in `ci-ssh-key-root/` while preserving `ROOT.main-app-prevent-destroy` (`MAIN_APP_PD == 1|1` on `tunnel.tf`, `M24` intact).
- Update `WF.bans` to allow exactly 1 mode-gated `-destroy` inside `Terraform plan` (and 0 outside it) while preserving all other bans (including `tf_state_cmds:0` banning bare `terraform destroy`).
- Update `WF.step-set` (`WANT_STEPS` for the 17 ordered steps), `WF.fail-loud`, `WF.allowlist-gates-apply`, add explicit `WF.teardown-preconditions` (`if: steps.validate.outputs.mode == 'teardown'`, no `continue-on-error`, `shell: bash`, `tp_idx < plan_idx`), `WF.publish` (`if:`/no `continue-on-error`/`shell: bash`), `WF.verify-teardown` (`if:`/no `continue-on-error`/`shell: bash`/env/wd), extend `WF.shred` to assert `csk-tokens` shredding + RED mutant, pin `Terraform plan` and `allowlist` YAML `env:` (`MODE`, `TEARDOWN_PRECONDITIONS_OK`) in `WF_FACTS` + RED mutants, and update `WF.notify-job` body assertion.
- Update executed `validate.sh` cases (pass `GITHUB_OUTPUT`, assert `mode=apply`, `mode=teardown`, and empty on refusals).
- Add `Terraform plan` extraction (`$WORK/plan.sh`, `EXTRACT.plan`) and executed tests (**TS4b**): `MODE=apply` (no `-destroy`), `MODE=teardown` + `ok=true` (`-destroy`), `MODE=teardown` + unset/`false` `ok` (`verdict=ci_ssh_key_root_teardown_preconditions_skipped`, 0 terraform calls), empty/invalid `MODE` (`verdict=ci_ssh_key_root_mode_invalid`, 0 terraform calls), plus a RED mutant dropping the `TEARDOWN_PRECONDITIONS_OK` check.
- Add executed `teardown-preconditions.sh` tests (using strict `$STUB/curl` draining stdin and exiting 64 on argv/stdin mismatch or token-in-argv, and isolated `git init` fixture repos in `$WORK` that stage `scripts/lib/bearer-curl.sh` and call `assert_fixture_dir "$repo"` inside any `git -C "$repo"` helper — no bare `( cd "$repo"; ... )`):
  - Check 1: pass (HTTP 200 + `{"tokens":[]}`, valid-token canary absent from recorded curl argv), assert 0 curl calls on all pre-curl refusals (xtrace, empty token, `DTF_STANDIN`, `DTF_STANDIN` + trailing newline), hostile-character canary token (`SYNTH_CANARY"x`) -> `SOLEUR_CREDENTIAL_REFUSED script=apply-ci-ssh-key-root` + canary absent from stdout/stderr/`$GITHUB_OUTPUT`, `bc_curl` non-zero rc, HTTP 401/403/404/500, malformed JSON, duplicate keys, `"page"`/`"next_page"`/`"cursor"` keys, `tokens: null`/`false`/`{}`/absent, `tokens.length > 0` (assert raw body never printed, temp file shredded).
  - Check 2: pass (0 callers + `soleur-ci-ssh-10582` non-caller control in synthesized `apps/web-platform/infra/scripts/synth-ssh-trio-bootstrap.sh`), refuse caller in `.github/workflows/x.yml`, refuse caller in `apps/web-platform/infra/scripts/synth-ssh-trio-bootstrap.sh` (NEVER literal `g1b-ssh-trio-bootstrap.sh` so `grep-q-pipe-guard.test.sh` `PJ_TRIPLES` stays unchanged), refuse `git` exit >= 2 (corrupt repo), asserting exact `verdict=...` tokens on every refusal.
- Expand executed `allowlist.sh` tests (`G3`): pass `MODE=apply` on existing cases (plus missing/invalid `MODE` refused); add `MODE=teardown` cases (full 8-delete pass, partial 3-delete + 5-no-op pass, all-no-op teardown refused with 2nd detail line, missing `TEARDOWN_PRECONDITIONS_OK` refused, `["create"]` refused, `["update"]` refused, `["delete","create"]` and `["create","delete"]` refused, `["forget"]` refused, undeclared address refused, `importing` refused, `moved` refused, empty `resource_changes: []` refused); drive all 5 emitted verdicts in `G3.*` without breaking `SELFTEST` so `G3.allowlist-verdicts-reachable` stays 1:1.
- Add executed `verify-teardown.sh` tests: omitted `.values` pass, empty `root_module` pass, remaining resource > 0 refused, non-empty `child_modules` refused, non-empty `.values.outputs` refused, plan/errored JSON masquerade (`planned_values`/`configuration`/`prior_state`/`errored` present) refused, `values: null` refused, `terraform show` non-zero `PIPESTATUS` refused, `CHANGES=0`/empty refused.
- Replace `M2` with its exact **inverse** mutant (re-inject `lifecycle { prevent_destroy = true }` on `doppler_secret.ci_ssh_access_token_secret` -> `ROOT.prevent-destroy.doppler_secret.ci_ssh_access_token_secret` goes RED), scope `M9` `sed` to `publish` (`/^        id: publish$/,/^      - name:/`), preserve `M28`'s comment anchor, add new teardown code mutants (dropping `TEARDOWN_PRECONDITIONS_OK` check in `Terraform plan`, dropping `if:` on `teardown-preconditions`/`verify-teardown`, dropping `env:` on `Terraform plan`/`allowlist`, dropping `csk-tokens` from `Shred`, adding `-destroy` outside `Terraform plan`, breaking `verify-teardown` state check), and update `MUTANT_FLOOR`, `ASSERT_FLOOR_BASE`, and `ASSERT_FLOOR_MUTANTS` to exact zero-slack measured values (keeping the contiguous assignment block directly above `if [[ "$cases" -lt "$_floor" ]]; then` for `guard-vacuity-floor.test.sh`).

#### Phase 4: Architecture Docs, C4 Regeneration, Runbook, and Full Verification
- Append dated 2026-12-15 addendum to `ADR-327` and 1-line progress note at `ADR-320:31`.
- Update `model.c4:991-992` and regenerate `model.likec4.json` via `scripts/regenerate-c4-model.sh`.
- Update `infra-credential-tiers-8209.md:128, 158-218` (teardown mode, Case A T3b 404 deadlock recovery, Case B Cloudflare v4.52.7 token-read 404 recovery, Case C empty-state/R2-object fate in PR B, pre-dispatch and post-teardown read-only checklists; preserve `inngest_link_flag`, `| O5 |`, `admin-ip-refresh`).
- Run all affected verification suites locally (see Quality Gates / Test Scenarios).

## Infrastructure (IaC)

### Terraform Changes
- **Target root:** `apps/web-platform/infra/ci-ssh-key-root/` (locked providers unchanged: `cloudflare/cloudflare` `4.52.7`, `DopplerHQ/doppler` `1.21.2`, `hashicorp/tls` `4.3.0`; `.terraform.lock.hcl` untouched; Terraform CLI `1.10.5`).
- **`access.tf`:** Remove `prevent_destroy = true` on 5 resources (`doppler_project.ci_ssh`, `doppler_environment.ci_ssh_prd`, `cloudflare_zero_trust_access_service_token.ci_ssh`, `doppler_secret.ci_ssh_access_token_id`, `doppler_secret.ci_ssh_access_token_secret`). Retain `create_before_destroy = true` on `cloudflare_zero_trust_access_service_token.ci_ssh` and `lifecycle { precondition { ... } }` on `cloudflare_zero_trust_access_policy.ci_ssh_service_token`.
- **`key.tf`:** Remove `prevent_destroy = true` on 2 resources (`tls_private_key.ci_ssh`, `doppler_secret.deploy_ssh_private_key`).
- **`main.tf`:** Update line-11 comment (backend, endpoint, key, and provider blocks untouched).
- **Sensitive variables (unchanged, no defaults per `hr-tf-variable-no-operator-mint-default`):** `TF_VAR_doppler_token_tf` (via `infra-credentials` with `doppler-token-tf: true`), `TF_VAR_cf_api_token`, `TF_VAR_cf_account_id`, `TF_VAR_cf_zone_id` (3 explicit masked reads from `soleur/prd_terraform`).
- **Untouched main-root IaC:** `apps/web-platform/infra/tunnel.tf` (`cloudflare_zero_trust_access_application.ssh` retains `prevent_destroy = true`; precedence-1 Track A policy untouched) and `apps/web-platform/infra/ssh-bridge-environment.tf` (`soleur-ssh-bridge/prd` retains `prevent_destroy = true`).

### Apply Path
- **Path:** Dispatch-only Terraform teardown via `.github/workflows/apply-ci-ssh-key-root.yml` (`workflow_dispatch`, `refs/heads/main`, `environment: web-platform-infra-apply`, `concurrency: { group: ci-ssh-key-state, cancel-in-progress: false }`). Zero downtime and zero host replacement.
- **Destroy wave order:** Wave 1 (`cloudflare_zero_trust_access_policy.ci_ssh_service_token` + 3 `doppler_secret.*`) -> Wave 2 (`cloudflare_zero_trust_access_service_token.ci_ssh`, `doppler_environment.ci_ssh_prd`, `tls_private_key.ci_ssh` [state-only]) -> Wave 3 (`doppler_project.ci_ssh`). `data.cloudflare_zero_trust_access_application.ssh` is filtered from `resource_changes` by Terraform 1.10.5 and purged from state on apply.
- **Post-merge push note:** Merging PR A modifies `apps/web-platform/infra/ci-ssh-key-root.test.sh` (not excluded by `!apps/web-platform/infra/ci-ssh-key-root/**`), triggering a no-op push run of `apply-web-platform-infra.yml` (zero main-root `.tf` changes, zero production mutations); confirm that run finishes green before dispatching `TEARDOWN-CI-SSH-KEY-ROOT`.
- **Rollback plan:** Before live teardown dispatch, reverting PR A restores `prevent_destroy = true` on all 7 resources and removes the teardown arm with zero live changes. After a partial teardown, follow `infra-credential-tiers-8209.md` Case A/B/C recovery (never run `APPLY-CI-SSH-KEY-ROOT` to recreate `soleur-ci-ssh`).

### Host Fan-Out
- **0 hosts touched.** `ci-ssh-key-root` declares no `hcloud_server`, no cloud-init, and no SSH provisioners (`ROOT.census` asserts `hcloud:0`, `provisioner:0`). `tls_private_key.ci_ssh` was never deployed to `web-1`, `web-2`, or `bastion`. C2 rotation gate (`ci_key_rotation_gate`) runs on `tls_private_key.ci_ssh` / `doppler_secret.deploy_ssh_private_key` deletes and passes (`clear`) while `local.jump_holder == "web-1"` (`tunnel.tf:41`).

### Distinctness / Drift Safeguards
- **State isolation:** Privileged bucket `soleur-terraform-state-privileged` on Soleur account endpoint `https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com`, distinct state key `web-platform/ci-ssh-key-root/terraform.tfstate`, enforced pre-init (`bucket-pre`), post-init (`bucket-post` bucket + endpoint literal pin), and via `apply-refusals.sh`. No `ignore_changes` blocks (`ROOT.census` asserts `ignore_changes:0`).
- **State-storage note:** `terraform.tfstate` in `soleur-terraform-state-privileged` currently holds the private key and token secret in encrypted R2 storage; after teardown succeeds, state drops to 0 resources (until PR B retires the state object).

### Vendor-Tier Reality Check
- **Doppler:** Deleting `soleur-ci-ssh` reclaims 1 workplace project slot (alleviating the workplace project cap). No paid-tier feature required.
- **Cloudflare Zero Trust Access & R2:** Deleting 1 service token and 1 precedence-2 policy reduces object count with zero paid-tier dependency. Cost delta: $0.

## Architecture Decision (ADR/C4)

### ADR
- **Amend `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`:** Append a dated `2026-12-15` addendum superseding the 2026-12-13 addendum's create/no-op-only rule and M2–M4 plan in favor of Track A (`#10582`, `soleur-ssh-bridge/prd`), recording PR A's `prevent_destroy` removal on the 7 resources (retaining `prevent_destroy = true` on `tunnel.tf`'s `ssh` Access app) and the precondition-checked teardown arm.
- **Amend `knowledge-base/engineering/architecture/decisions/ADR-320-terraform-minted-secrets-must-not-land-in-tier-a-readable-state.md:31`:** Add a 1-line 2026-12-15 progress note recording that `tls_private_key.ci_ssh` moved under decision 2a (`#10582`) and `ci-ssh-key-root` is being decommissioned.
- **No new ADR ordinal** (CTO T7: extends `ADR-327`'s existing scope using an established two-PR decommission pattern).

### C4 Views
- **Complete enumeration verified against `model.c4`, `views.c4`, and `spec.c4`:**
  - External human actors: `founder` (`model.c4:101-106`, dispatches workflow and approves `web-platform-infra-apply`).
  - External systems / vendors: `github` (`model.c4:539-542`), `doppler` (`model.c4:574-577`), `cloudflare` (`model.c4:570-573`), `resend` (`model.c4:609-612`).
  - Containers / data stores: none added or altered (`platform.infra.tunnel`, `platform.infra.hetzner`, `platform.infra.bastion` untouched).
  - Relationships checked: `github -> doppler` (`model.c4:991`), `github -> cloudflare` (`model.c4:992`, `:997`), `github -> resend` (`model.c4:1190`). `views.c4` (`view context` L29, 48; `view containers` L77, 86) and `spec.c4` (L1–54) already include all actors and systems — no new elements or view includes needed.
  - Derived cardinalities verified via `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 passed; `github -> resend` remains `sixteen` in PR A and drops to `fifteen` in PR B).
- **Required `.c4` updates in PR A:** Update the two falsified edge descriptions at `model.c4:991` (add teardown arm + `bc_curl` 0-token check; remove stale M3 caller-move prose) and `model.c4:992` (replace `"The plan is refused unless it is creates and no-ops only"` with dual apply/teardown allowlist description), regenerate `model.likec4.json` via `scripts/regenerate-c4-model.sh`, and run `c4-code-syntax.test.ts`, `c4-render.test.ts`, and `c4-count-parity.test.sh`.

### Sequencing
- PR A records the active teardown-armed state; PR B removes the `ci-ssh-key-root` edges from `model.c4` and decrements the `github -> resend` count after live teardown completes.

## Alternative Approaches Considered

| Approach | Why Considered | Why Rejected |
|---|---|---|
| Separate `teardown` job in `apply-ci-ssh-key-root.yml` | Keeps `apply` job YAML untouched | Duplicates 12 steps and violates `G1i-ck`, `G8c`, `G8i`, `G2-4`, `WF.jobs`, `WF.plan-once`, and `WF.saved-plan` (CTO T1) |
| Second `mode` dispatch input alongside `confirm` | Explicit dropdown selector | Introduces mode/confirm mismatch state and breaks `WF.dispatch-only` / `WF.validate-and-loader` (CTO T2) |
| `doppler configs tokens -p soleur-ci-ssh -c prd --json` CLI for Check 1 | Reuses existing `doppler` CLI stub | Prints `null` on empty list (`infra-credential-tiers-8209.md:1417`), exposes neither HTTP status nor pagination metadata (CTO T3a) |
| Treat HTTP 404 from Doppler token list as 0 tokens | Allows re-dispatch if project already deleted | Conflates project absence with slug typo or broken workplace token scope; fail-closed 200-only is safer, with explicit Case A runbook recovery (CTO T3b) |
| Conditional `if: steps.allowlist.outputs.changes != '0'` on `Terraform apply` | Allows idempotent 0-resource re-run past `connector-guard-plan` | Relaxes unconditional `allowlist` -> `gate` -> `apply` (`WF.allowlist-gates-apply`, `M8`, `H2`) and masks out-of-band state loss (CTO T4) |
| Delete `ci-ssh-key-root/` directly without PR A teardown | Single PR | Orphans 8 live Doppler/Cloudflare/R2 resources; two-PR teardown -> delete sequence is mandatory |

## User-Brand Impact

- **If this lands broken, the user experiences:** If the teardown arm accidentally targeted or destroyed `cloudflare_zero_trust_access_application.ssh` or the active Track A `soleur-ssh-bridge/prd` credentials, or bypassed the C2 rotation gate while `local.jump_holder == "bastion"`, CI deployments and emergency host recovery for `soleur.ai` / `app.soleur.ai` would fail until restored.
- **If this leaks, the user's data / workflow / money is exposed via:** If workplace-scope `DOPPLER_TOKEN_TF` or the saved `tfplan` (which embeds `TF_VAR_doppler_token_tf` and `TF_VAR_cf_api_token`) leaked into public GitHub Actions logs via argv, xtrace, raw HTTP error bodies, or unshredded temp files, an attacker could read every Doppler project in the workplace including `soleur/prd` customer and application secrets.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** A workplace-scope `DOPPLER_TOKEN_TF` leak to public GitHub Actions logs exposes all production customer/app secrets on `app.soleur.ai`, making a single incident brand-threatening even though no end-user UI is touched.

*CPO sign-off:* Conditionally approved at plan time (`requires_cpo_signoff: true`); all 4 CPO conditions (User-Brand Impact framing, updated `notify-ci-ssh-key-root-apply` copy, temp-file shred + rollback/recovery docs, and Phase 2.7 `gdpr-gate` advisory run) are incorporated into this plan. `soleur:engineering:review:user-impact-reviewer` will run at review time per `plan-signoff-lifecycle.md`.

*Sharp Edge:* A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6.

## Observability

```yaml
liveness_signal:
  what: "SOLEUR_CI_SSH_KEY_ROOT_TEARDOWN (teardown mode) and SOLEUR_CI_SSH_KEY_ROOT_APPLY (apply mode) step-summary markers plus notify-ci-ssh-key-root-apply ops-email alert on non-success"
  cadence: "per-dispatch (workflow_dispatch only)"
  alert_target: "ops email via ./.github/actions/notify-ops-email (Resend) and GitHub Actions check-run ::error::verdict= annotations"
  configured_in: ".github/workflows/apply-ci-ssh-key-root.yml"

error_reporting:
  destination: "GitHub Actions step annotations (::error::verdict=...) and ops email via ./.github/actions/notify-ops-email (RESEND_API_KEY) on any non-success apply job result"
  fail_loud: "Every refusal exits 1 with a named ::error::verdict=ci_ssh_key_root_* annotation; bc_curl emits SOLEUR_CREDENTIAL_REFUSED on stderr; notify-ci-ssh-key-root-apply emails ops when needs.apply.result != 'success'"

failure_modes:
  - mode: "Doppler soleur-ci-ssh/prd holds >=1 service token, returns non-200 (incl. 404), paginates, returns malformed JSON, or DOPPLER_TOKEN_TF is empty/stand-in"
    detection: "teardown-preconditions Check 1 exits 1 with ::error::verdict=ci_ssh_key_root_teardown_tokens_* before Terraform plan runs"
    alert_route: "notify-ci-ssh-key-root-apply emails ops via Resend"
  - mode: "Repo-wide caller references soleur-ci-ssh outside the 5 allowed self/test/KB paths or git grep errors"
    detection: "teardown-preconditions Check 2 exits 1 with ::error::verdict=ci_ssh_key_root_teardown_callers_* listing sanitized paths"
    alert_route: "notify-ci-ssh-key-root-apply emails ops via Resend"
  - mode: "Saved destroy plan contains create/update/replace/forget/undeclared/importing/moved, is all-no-op, or is empty/unreadable"
    detection: "unconditional allowlist step exits 1 with ::error::verdict=ci_ssh_key_root_non_additive or ci_ssh_key_root_plan_unreadable"
    alert_route: "notify-ci-ssh-key-root-apply emails ops via Resend"
  - mode: "Bastion holds jump during key deletion or saved plan bytes change before apply"
    detection: "ci_key_rotation_gate / ci_key_rotation_bound aborts with ::error::ci_key_rotation_*: ABORT"
    alert_route: "notify-ci-ssh-key-root-apply emails ops via Resend"
  - mode: "Post-teardown state still contains >=1 resource or state JSON is unreadable/plan-shaped"
    detection: "verify-teardown exits 1 with ::error::verdict=ci_ssh_key_root_teardown_incomplete or ci_ssh_key_root_teardown_verify_failed"
    alert_route: "notify-ci-ssh-key-root-apply emails ops via Resend"

logs:
  where: "GitHub Actions run logs and $GITHUB_STEP_SUMMARY for .github/workflows/apply-ci-ssh-key-root.yml (secret-free markers and verdicts only; tfplan and csk-tokens.* shredded in if: always())"
  retention: "GitHub Actions default 90-day log retention; ops failure emails retained in ops inbox"

discoverability_test:
  command: "grep -oE 'SOLEUR_CI_SSH_KEY_ROOT_TEARDOWN|notify-ops-email' .github/workflows/apply-ci-ssh-key-root.yml | sort -u"
  expected_output: "SOLEUR_CI_SSH_KEY_ROOT_TEARDOWN"
```

## Encryption Posture

```yaml
at_rest:
  - store: "cloudflare_r2_bucket.terraform_state_privileged_soleur (web-platform/ci-ssh-key-root/terraform.tfstate)"
    mechanism: "provider-managed:cloudflare-r2-aes256-gcm"
    evidence: "scripts/encryption-posture-ledger.json:stores[17] (cloudflare_r2_bucket.terraform_state_privileged_soleur, Cloudflare R2 SSE-S3 AES-256-GCM attestation)"
    defends_against: "physical disk theft or unauthorized raw storage read of the privileged Terraform state object holding tls_private_key.ci_ssh and token secret prior to teardown"
    does_not_defend: "compromise of GIT_DATA_ROOT_STATE_AWS_* R2 bucket credentials or a runner/workflow with Tier-B access reading state in memory"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:Cloudflare R2 SSE-S3 is non-configurable and verified via provider attestation rather than per-object toggle"
  - store: "doppler.secrets (soleur-ci-ssh/prd — being torn down)"
    mechanism: "provider-managed:doppler-aes256-gcm"
    evidence: "scripts/encryption-posture-ledger.json:stores[6] (doppler.secrets, Doppler SOC2 Type II AES-256-GCM attestation)"
    defends_against: "offline storage compromise of Doppler secret blobs prior to teardown"
    does_not_defend: "leak of workplace-scope DOPPLER_TOKEN_TF into CI logs or unauthorized Doppler workplace admin access"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:Doppler at-rest encryption is verified via SOC2 attestation in scripts/encryption-posture-ledger.json"
in_transit:
  - connection: "GitHub Actions runner (.github/workflows/apply-ci-ssh-key-root.yml::teardown-preconditions) -> api.doppler.com"
    enforced_at: ".github/workflows/apply-ci-ssh-key-root.yml:teardown-preconditions (via scripts/lib/bearer-curl.sh bc_curl --proto '=https' --proto-redir '=https')"
    tls: "HTTPS / TLS 1.3 (X25519MLKEM768 per scripts/encryption-posture-ledger.json:1301)"
    cert_verification: "on"
    does_not_defend: "compromised runner host memory, xtrace before refusal guard, or a leaked DOPPLER_TOKEN_TF credential"
    disclosed_as: "not-publicly-claimed"
```

## Guard Contract

### Guard 1 — Root & Workflow Teardown-Enablement Drift Guard (`apps/web-platform/infra/ci-ssh-key-root.test.sh`)

**Property.** `apps/web-platform/infra/ci-ssh-key-root/` retains its exact 8-address closed-world contract with `prevent_destroy` removed only on the 7 root resources (never on `tunnel.tf`'s `cloudflare_zero_trust_access_application.ssh`), and `.github/workflows/apply-ci-ssh-key-root.yml` keeps its closed step set, single plan/apply/gate topology, single mode-gated `-destroy` flag, fail-loud unconditional refusal steps, and updated failure notification.

**Assembly.** Every HCL file Terraform can load under `apps/web-platform/infra/ci-ssh-key-root/` (`*.tf`, `*.tf.json`, `*.tfvars*`, `*_override.tf*`) parsed through the shared comment stripper `CSK_HCL_STRIP` plus `apps/web-platform/infra/tunnel.tf`, and every job/step/env/run body of `.github/workflows/apply-ci-ssh-key-root.yml` parsed via PyYAML (`WF_FACTS`) with step bodies executed directly against synthesized PATH stubs and verified under `scripts/guard-vacuity-floor.test.sh` (`PROMOTED_FILES`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop `prevent_destroy = true` from `cloudflare_zero_trust_access_application.ssh` in `tunnel.tf` (M24) | RED (`ROOT.main-app-prevent-destroy`) |
| 2 | Add `-destroy` to a step other than `Terraform plan` (or add a second `terraform plan` invocation) | RED (`WF.bans` / `WF.plan-once`) |
| 3 | Add `if: always()` to `allowlist` (M8) or add an unlisted step to the `apply` job (M28) | RED (`WF.allowlist-gates-apply` / `WF.step-set`) |
| 4 | Point `CSK_ROOT_DIR` at an empty directory (own-dispatch vacuity check, M10) | RED (`[FATAL] root census scanned 0`) |
| 5 | Add a second resource/output in a new file `extra.tf` after the 8 compliant resources (M1/M23) | RED (`ROOT.census`) |
| 6 | Harness row: redefine `fail()` as a no-op (H1) or pass pristine workflow to `expect_red` (H2) | RED (`[FATAL] instrument self-test` / `[FATAL] expect_red`) |
| 7 | Must-PASS input (non-canonical): all 8 resources combined into one reordered `all.tf` with extra block comments and doubled blank lines (P1) | PASS |

### Guard 2 — Teardown Preconditions Gate (`apply-ci-ssh-key-root.yml::teardown-preconditions` + `Terraform plan` handoff)

**Property.** No `terraform plan -destroy` can execute unless `soleur-ci-ssh/prd` returns HTTP `200` with strictly 0 Doppler service tokens (over `bc_curl` with a non-stand-in `DOPPLER_TOKEN_TF`) AND `git grep` on `HEAD` finds 0 callers of `soleur-ci-ssh` outside the 5 explicit self/test/KB exclusions, AND `teardown-preconditions` actually passed (`ok=true`) before `Terraform plan` runs.

**Assembly.** The extracted `teardown-preconditions` step body in `.github/workflows/apply-ci-ssh-key-root.yml` (sourcing `scripts/lib/bearer-curl.sh`, registered in `tests/scripts/argv-bearer-sweep/04-s3-workflow.sh` `S3_MANIFEST`) and the `TEARDOWN_PRECONDITIONS_OK == "true"` gate in both `Terraform plan` and `allowlist`, executed in `ci-ssh-key-root.test.sh` against stubbed `curl` and isolated `git init` repos.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Bypass `teardown-preconditions` by mutating its `if:` (or passing unset `TEARDOWN_PRECONDITIONS_OK` into `Terraform plan` / `allowlist` in `teardown` mode) | RED (`verdict=ci_ssh_key_root_teardown_preconditions_skipped` / `WF.teardown-preconditions` / `G3`) |
| 2 | Feed `DTF_STANDIN` (`dp.pt.tierAplaceholderNotARealToken0000000000`, with or without trailing newline), HTTP `404`/`500`, `"page"`/`"next_page"`/`"cursor"` key, `{"tokens": null}`, `{"tokens": false}`, `{"tokens": [{"slug":"s1"}]}`, or hostile-character canary token into `teardown-preconditions` | RED (`verdict=ci_ssh_key_root_teardown_tokens_*` / `SOLEUR_CREDENTIAL_REFUSED`, 0 curl calls on pre-curl refusals, zero raw body/canary echoed) |
| 3 | Plant a second file referencing `soleur-ci-ssh` (e.g., `.github/workflows/caller.yml` after a compliant excluded file, or `apps/web-platform/infra/scripts/synth-ssh-trio-bootstrap.sh`) or point Check 2 at a corrupt git dir (`rc >= 2`) | RED (`verdict=ci_ssh_key_root_teardown_callers_*`) |
| 4 | Reorder / drop `TEARDOWN_PRECONDITIONS_OK` check or `env:` wiring in `Terraform plan` | RED (code mutant in `ci-ssh-key-root.test.sh` — `EXTRACT.plan` / `WF_FACTS`) |
| 5 | Must-PASS input (non-canonical): HTTP `200` with `{"tokens": []}` and a repo containing `soleur-ci-ssh-10582` in `apps/web-platform/infra/scripts/synth-ssh-trio-bootstrap.sh` plus all 5 excluded files | PASS (`ok=true`) |

### Guard 3 — Mode-Aware Plan Allowlist & Post-Teardown State Verifier (`allowlist` + `verify-teardown`)

**Property.** `apply` mode admits only `["create"]`/`["no-op"]` on the 8 declared addresses; `teardown` mode admits only `["delete"]`/`["no-op"]` on the 8 declared addresses with at least one `["delete"]` and non-empty `resource_changes`; and `verify-teardown` emits `SOLEUR_CI_SSH_KEY_ROOT_TEARDOWN` only when post-teardown `terraform show -json` is a state document (never a plan document) with 0 resources and 0 child modules.

**Assembly.** The extracted `allowlist` and `verify-teardown` step bodies in `.github/workflows/apply-ci-ssh-key-root.yml` executed against synthesized `terraform show -json` fixtures in `ci-ssh-key-root.test.sh`, with `G3.create-set-parity` comparing `create_addrs` by identity to `WANT_ADDRS` and the root's declared HCL, and `G3.allowlist-verdicts-reachable` pinning emitted verdicts == driven verdicts.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | In `teardown` mode, supply a second member with `["create"]`, `["update"]`, `["delete","create"]`, `["create","delete"]`, `["forget"]`, undeclared address, `importing`, or `previous_address` after a compliant `["delete"]` | RED (`verdict=ci_ssh_key_root_non_additive`) |
| 2 | In `teardown` mode, supply an all-`["no-op"]` plan (models dropped `-destroy` flag) or empty `resource_changes: []` / omitted `resource_changes` | RED (`verdict=ci_ssh_key_root_non_additive` / `verdict=ci_ssh_key_root_plan_unreadable`) |
| 3 | In `verify-teardown`, supply a plan JSON (`{"format_version":"1.2","planned_values":{}}`), `{"format_version":"1.0","values":null}`, 1 remaining resource, non-empty `child_modules`, or `terraform show` exiting non-zero after printing empty state | RED (`verdict=ci_ssh_key_root_teardown_verify_failed` / `ci_ssh_key_root_teardown_incomplete`) |
| 4 | Must-PASS inputs (non-canonical): (a) partial teardown (3 `["delete"]` + 5 `["no-op"]` in reversed order), (b) `verify-teardown` on `{"format_version":"1.0"}` (omitted `.values`) and on `{"format_version":"1.0","values":{"root_module":{"resources":[],"child_modules":[]}}}` | PASS |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief] Drop `prevent_destroy` on the resources in `apps/web-platform/infra/ci-ssh-key-root/` (7 of the 8 resources currently carry `prevent_destroy = true`: `tls_private_key.ci_ssh`, `doppler_secret.deploy_ssh_private_key`, `doppler_project.ci_ssh`, `doppler_environment.ci_ssh_prd`, `cloudflare_zero_trust_access_service_token.ci_ssh`, `doppler_secret.ci_ssh_access_token_id`, `doppler_secret.ci_ssh_access_token_secret`). Keep `prevent_destroy = true` on `cloudflare_zero_trust_access_application.ssh` in `apps/web-platform/infra/tunnel.tf`!" | Phase 1 (`access.tf`, `key.tf`, `main.tf`), AC1–AC2 | mapped |
| 2 | "[brief] Add a precondition-checked teardown arm to `.github/workflows/apply-ci-ssh-key-root.yml` that: Fails closed unless `soleur-ci-ssh/prd` has 0 Doppler service tokens (live API check using `DOPPLER_TOKEN_TF` or the workplace-scope Doppler token loaded by `infra-credentials` with `doppler-token-tf: true`, failing closed on HTTP/JSON/network error or count > 0) AND 0 workflow callers reference `soleur-ci-ssh`" | Phase 2 (`validate`, `teardown-preconditions`), AC3–AC5 | mapped |
| 3 | "[brief] Uses `terraform plan -destroy -input=false -no-color -out \"$RUNNER_TEMP/tfplan\"` (or equivalent saved plan), checks a strict delete-only allowlist restricted to the exact 8 declared addresses of `ci-ssh-key-root` (only `[\"delete\"]` or `[\"no-op\"]`, never `update`/`create`/`replace`/`forget`/undeclared/importing/moved), runs the C2 rotation gate (`ci_key_rotation_gate` + `ci_key_rotation_bound`) and `connector-guard-plan` as required by `tests/scripts/test-jump-holder-gate.sh`, applies the saved plan, verifies post-teardown state has 0 resources (or emits clean teardown summary markers), and shreds the plan and temp files in `if: always()`." | Phase 2 (`Terraform plan`, `allowlist`, `gate`, `apply`, `verify-teardown`, `shred`), AC6–AC9 | mapped |
| 4 | "[brief] Keeps the existing `apply` arm / safety invariants intact (dispatch-only, `refs/heads/main` only, `environment: web-platform-infra-apply`, `concurrency: group: ci-ssh-key-state`, privileged bucket before/after init, endpoint pin, 3 explicit `prd_terraform` reads, ops email notification on non-success)." | Phase 2 (`apply` job invariants + `notify-ci-ssh-key-root-apply`), AC10 | mapped |
| 5 | "[brief] Check ALL repo tests that inspect `apps/web-platform/infra/ci-ssh-key-root/`, `.github/workflows/apply-ci-ssh-key-root.yml`, `apps/web-platform/infra/ci-ssh-key-root.test.sh` — specifically: `ci-ssh-key-root.test.sh` (including `MUTANT_FLOOR`!), `guard-vacuity-floor.test.sh`, `test-jump-holder-gate.sh`, `test-infra-privileged-tier-census.sh` (do NOT touch `trio-baseline.tsv` or `test-infra-privileged-tier-census.sh` unless strictly required), `terraform-target-parity.test.ts`, `r2-p4-fence.test.sh`, `infra-validation.yml`, `infra-credential-tiers-8209.md`" | Phase 1 (`G7K_PROJECTS`), Phase 2 (`S3_MANIFEST`), Phase 3 (`ci-ssh-key-root.test.sh`), Phase 4 (docs + test suite verification), AC11–AC14 | mapped |
| 6 | "[brief] strictly PR A only — do NOT delete `ci-ssh-key-root/` or close `#14105`, that is PR B after teardown runs ... NO `Closes #...` in PR A (use `Ref #12867`, `Ref #13786`, `Ref #14105`)" | Overview, Phase 1–4 scope boundaries, AC15 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/infra/ci-ssh-key-root/{access.tf,key.tf,main.tf}` | Ask 1: "Drop `prevent_destroy` on the resources in `apps/web-platform/infra/ci-ssh-key-root/` (7 of the 8 resources...)" | asked |
| `.github/workflows/apply-ci-ssh-key-root.yml` (`validate`, `teardown-preconditions`, `Terraform plan`, `allowlist`, `publish`, `verify-teardown`, `shred`, `notify-ci-ssh-key-root-apply`) | Asks 2–4: "Add a precondition-checked teardown arm to `.github/workflows/apply-ci-ssh-key-root.yml`..." | asked |
| `apps/web-platform/infra/ci-ssh-key-root.test.sh` | Ask 5: "Check ALL repo tests ... specifically: `apps/web-platform/infra/ci-ssh-key-root.test.sh` (including `MUTANT_FLOOR`!)" | asked |
| `tests/scripts/test-infra-privileged-tier-census.sh` (`G7K_PROJECTS` single-line edit) | Ask 5: "do NOT touch `trio-baseline.tsv` or `test-infra-privileged-tier-census.sh` unless strictly required" — empirically verified `G7k` (`:2553-2575`) hard-fails when `doppler_project.ci_ssh` and `doppler_environment.ci_ssh_prd` drop `prevent_destroy` (CTO T5) | asked |
| `tests/scripts/argv-bearer-sweep/04-s3-workflow.sh` (`S3_MANIFEST` row) | — | inferred — justification: ADR-280 requires `bc_curl` for workflow bearer HTTP calls, and `04-s3-workflow.sh:120-138` automatically derives `S3_POP` from every workflow sourcing `bearer-curl.sh` and fails CI unless registered in `S3_MANIFEST` |
| `ADR-327`, `ADR-320:31`, `model.c4:991-992` + `model.likec4.json`, `infra-credential-tiers-8209.md` | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable` (plan §2.10) + CTO T7 require updating ADRs, falsified C4 edges ("creates and no-ops only" / "until M3"), and the operational runbook in the same PR that changes the behavior |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `.github`, `tests` (`knowledge-base` docs/ADRs/C4 are architectural deliverables of the same change)
- Planned files: 12 | Estimated changed lines: ~450
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — PR A is already the first half of the explicit PR A (teardown enablement) / PR B (deletion) split; all 12 files are tightly coupled to keeping CI green on PR A's two asks.

## Acceptance Criteria

### Functional Requirements

- [ ] **AC1 (`apps/web-platform/infra/ci-ssh-key-root/{access.tf,key.tf,main.tf}`):** `prevent_destroy = true` is removed from all 7 resources (`tls_private_key.ci_ssh`, `doppler_secret.deploy_ssh_private_key`, `doppler_project.ci_ssh`, `doppler_environment.ci_ssh_prd`, `cloudflare_zero_trust_access_service_token.ci_ssh`, `doppler_secret.ci_ssh_access_token_id`, `doppler_secret.ci_ssh_access_token_secret`); `create_before_destroy = true` on `cloudflare_zero_trust_access_service_token.ci_ssh` and `precondition` on `cloudflare_zero_trust_access_policy.ci_ssh_service_token` remain intact; `terraform init -backend=false -lockfile=readonly && terraform validate` passes in `apps/web-platform/infra/ci-ssh-key-root/`.
- [ ] **AC2 (`apps/web-platform/infra/tunnel.tf`):** `cloudflare_zero_trust_access_application.ssh` retains `lifecycle { prevent_destroy = true }` untouched (`git diff origin/main -- apps/web-platform/infra/tunnel.tf` is empty).
- [ ] **AC3 (`.github/workflows/apply-ci-ssh-key-root.yml:validate`):** Single `confirm` dispatch input accepts `APPLY-CI-SSH-KEY-ROOT` (`mode=apply`) or `TEARDOWN-CI-SSH-KEY-ROOT` (`mode=teardown`), rejects any other value (`verdict=confirm_mismatch`) and any `GITHUB_REF != "refs/heads/main"` (`verdict=ref_not_main`), writes `mode` via `$GITHUB_OUTPUT` only (never `GITHUB_ENV`/`GITHUB_PATH`), keeps step name `Validate dispatch inputs`, and keeps `on:` / `env:` / `notify-ci-ssh-key-root-apply` free of trio secret names (`G1l`).
- [ ] **AC4 (`.github/workflows/apply-ci-ssh-key-root.yml:teardown-preconditions` Check 1):** Gated on `steps.validate.outputs.mode == 'teardown'`; refuses xtrace before reading `DOPPLER_TOKEN_TF`; sets `LC_ALL=C`, trims trailing `[[:space:]]`, refuses empty and `DTF_STANDIN='dp.pt.tierAplaceholderNotARealToken0000000000'`, unsets `TF_VAR_doppler_token_tf` before `bc_curl` and `DOPPLER_TOKEN_TF` right after; allocates `$tokens_body` with `umask 077` + `mktemp` + symlink-guarded `cleanup()` on `EXIT INT TERM HUP`; calls `bc_curl apply-ci-ssh-key-root 'Authorization:Bearer :DOPPLER_TOKEN_TF' -- -sS -X GET --proto '=https' --proto-redir '=https' --max-time 10 -o "$tokens_body" -w '%{http_code}' "https://api.doppler.com/v3/configs/config/tokens?project=${target_project}&config=prd"` (with `readonly target_project="soleur-ci-ssh"` on its own uncontinued line, no `2>/dev/null`, no `-f`, zero mentions of `-eq 2` / `rc == 2` / `case "$rc"` or `terraform <verb>` even in comments); validates 3-digit `http_code`; fails closed on `bc_rc != 0`, `http_code != 200` (including `404`), body > 1 MiB, non-JSON/duplicate-keys/`NaN`/`Infinity`, `"page"`/`"next_page"`/`"cursor"` keys, missing/non-array `tokens`, or `len(tokens) > 0`; never prints `str(e)` or raw response body; shreds `$tokens_body`.
- [ ] **AC5 (`.github/workflows/apply-ci-ssh-key-root.yml:teardown-preconditions` Check 2):** Runs `git -C "${GITHUB_WORKSPACE:?}" -c core.quotePath=true grep -z -lE '(^|[^A-Za-z0-9_-])soleur-ci-ssh([^A-Za-z0-9_-]|$)' HEAD -- .` excluding exactly the 5 paths (`ci-ssh-key-root/**`, `ci-ssh-key-root.test.sh`, `apply-ci-ssh-key-root.yml`, `test-infra-privileged-tier-census.sh`, `knowledge-base/**`); refuses on `grep_rc == 0` (callers found, printing positive-allowlist-sanitized paths capped at 160 chars / 20 paths) or `grep_rc != 1` (git error); passes on `grep_rc == 1` (zero false positive on `soleur-ci-ssh-10582`) and emits `ok=true` to `$GITHUB_OUTPUT`.
- [ ] **AC6 (`.github/workflows/apply-ci-ssh-key-root.yml:Terraform plan`):** Single `terraform plan` invocation in step `"Terraform plan"` with `working-directory: ${{ env.CI_SSH_KEY_DIR }}`; refuses unless `MODE` is `apply` or (`teardown` AND `TEARDOWN_PRECONDITIONS_OK == "true"`); passes `-destroy` iff `MODE == "teardown"` (the sole `-destroy` occurrence in the workflow); writes `-out "$RUNNER_TEMP/tfplan"`.
- [ ] **AC7 (`.github/workflows/apply-ci-ssh-key-root.yml:allowlist`):** Strictly unconditional (`no if:`, `no continue-on-error`, `set -euo pipefail`); suppresses stderr on both `terraform show` and `jq`; preserves exact `def create_addrs`, `def declared(`, `def allowed` (`ALLOW_DEFS == 1|1|1`) with explicit `($mode == "apply" ...) or ($mode == "teardown" ...)` (never `else`); type-checks each item and `.change` as `"object"` before projecting `.address`; enforces `apply` (`["create"]`/`["no-op"]`) vs `teardown` (`["delete"]`/`["no-op"]` AND `any($c[]; .[1] == ["delete"])`, emitting a 2nd detail line on all-no-op teardown, requiring `TEARDOWN_PRECONDITIONS_OK == "true"`) across the exact 8 declared addresses; branches `ci_ssh_key_root_non_additive` prose by `$MODE`; refuses `update`, `replace` (`["delete","create"]` and `["create","delete"]`), `forget`, undeclared addresses, `importing`, `previous_address`, empty/omitted `resource_changes`, malformed JSON, and non-zero `terraform show` `PIPESTATUS`.
- [ ] **AC8 (`.github/workflows/apply-ci-ssh-key-root.yml:gate,apply`):** `gate` (`ci_key_rotation_gate "$RUNNER_TEMP/tfplan" || exit 1`) and `Terraform apply (saved plan, gated)` (`connector-guard-plan` + `ci_key_rotation_bound` + `terraform apply -input=false "$RUNNER_TEMP/tfplan"`) remain verbatim and strictly unconditional.
- [ ] **AC9 (`.github/workflows/apply-ci-ssh-key-root.yml:publish,verify-teardown,shred`):** `publish` runs only when `steps.validate.outputs.mode == 'apply'` (body verbatim); `verify-teardown` runs only when `steps.validate.outputs.mode == 'teardown'`, validates `CHANGES` with `case "${CHANGES:-}" in ''|0*|*[!0-9]*) ... ;; esac`, runs `terraform show -json 2>/dev/null | jq -r -s "$program" 2>/dev/null` inside `set +e ... set -e` with `PIPESTATUS`, requires non-empty string `format_version`, rejects `planned_values`/`resource_changes`/`configuration`/`prior_state`/`errored`, rejects `values: null`, non-empty `.values.outputs`, or non-empty `resources`/`child_modules`, and emits `SOLEUR_CI_SSH_KEY_ROOT_TEARDOWN result=destroyed deleted=${CHANGES} remaining=0` to stdout and `$GITHUB_STEP_SUMMARY`; `shred` (`if: always()`, sole `always()` step, preserving `# The plan embeds TF_VAR_doppler_token_tf.` anchor) also shreds `"$RUNNER_TEMP"/csk-tokens.*` with symlink-guarded loop-resilient cleanup (`-f && ! -L`).
- [ ] **AC10 (`.github/workflows/apply-ci-ssh-key-root.yml:apply invariants + notify`):** Preserves `workflow_dispatch`-only, `environment: web-platform-infra-apply`, `concurrency: { group: ci-ssh-key-state, cancel-in-progress: false }`, `bucket-pre`/`bucket-post` + Soleur endpoint pin, single `Extract R2 backend credentials`, 3 explicit `prd_terraform` reads in `tfvars`, and updates `notify-ci-ssh-key-root-apply` email body (preserving `WF.notify-job` substring, replacing stale M3 text with Track A `soleur-ssh-bridge/prd`, pointing to `infra-credential-tiers-8209.md`, zero `TRIO_NAMES`).

### Non-Functional & Guard Requirements

- [ ] **AC11 (`apps/web-platform/infra/ci-ssh-key-root.test.sh` & `scripts/guard-vacuity-floor.test.sh`):** Both suites pass 100% green (`0 failed, 0 skipped`) with exact zero-slack `MUTANT_FLOOR`, `ASSERT_FLOOR_BASE`, and `ASSERT_FLOOR_MUTANTS` (contiguous above `if [[ "$cases" -lt "$_floor" ]]; then`).
- [ ] **AC12 (`tests/scripts/test-infra-privileged-tier-census.sh` & `tests/scripts/trio-baseline.tsv`):** `test-infra-privileged-tier-census.sh` passes 100% green with ONLY `G7K_PROJECTS` (`:2553`) excluding `"soleur-ci-ssh"` (`G7_PROJECTS`, `G7_OWNER_ROOTS`, `CENSUS_ROWS`, `MUTANT_FLOOR`, and `trio-baseline.tsv` untouched).
- [ ] **AC13 (Sibling gates & workflow/fixture lints):** `tests/scripts/test-jump-holder-gate.sh`, `tests/scripts/test-argv-bearer-sweep.sh` (with `apply-ci-ssh-key-root.yml` in `S3_MANIFEST`), `bun test plugins/soleur/test/terraform-target-parity.test.ts`, `plugins/soleur/test/r2-p4-fence.test.sh`, `tests/scripts/test-deploy-access-token-forget.sh`, `python3 scripts/lint-workflow-local-action-checkout.py`, `python3 scripts/lint-workflow-step-env-refs.py .github/workflows/apply-ci-ssh-key-root.yml`, `python3 scripts/lint-workflow-errexit-capture.py`, `python3 scripts/lint-shell-trace-credential-refusal.py .github/workflows/apply-ci-ssh-key-root.yml`, `bash .claude/hooks/grep-q-pipe-guard.test.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`, and `bash plugins/soleur/test/fixture-cd-containment.test.sh` all pass green.
- [ ] **AC14 (Docs & C4):** `ADR-327`, `ADR-320:31`, `model.c4:991-992` + regenerated `model.likec4.json`, and `infra-credential-tiers-8209.md:128, 158-218` are updated; `c4-code-syntax.test.ts`, `c4-render.test.ts`, `c4-count-parity.test.sh`, `plugins/soleur/test/sole-copy-drift-check.test.sh`, and `bun test plugins/soleur/test/invocation-axis.test.ts` pass green.
- [ ] **AC15 (PR A Scope & PR Body):** `apps/web-platform/infra/ci-ssh-key-root/` and `.github/workflows/apply-ci-ssh-key-root.yml` are NOT deleted; PR body uses `Ref #12867`, `Ref #13786`, `Ref #14105` (zero `Closes #...`), notes the expected no-op push run of `apply-web-platform-infra.yml` triggered by `ci-ssh-key-root.test.sh`, and does NOT arm `--auto`.

### Quality Gates

- [ ] NFR register assessment (`knowledge-base/engineering/architecture/nfr-register.md`): PR A affects NFR-001 (Logging: structured secret-free markers and refusal verdicts in GHA logs/summary) and Security/Credential Isolation (ADR-241/280/320); zero regressions to runtime containers (`dashboard`, `api`, `supabase`, `hetzner`).
- [ ] All affected local test suites and lints pass before PR review.
- [ ] `soleur:engineering:review:user-impact-reviewer` and multi-agent code review pass with 0 P1 findings.

## Domain Review

**Domains relevant:** Engineering (CTO + Terraform Architect + SpecFlow), Operations (COO), Product (CPO — `single-user incident` sign-off; Product/UX tier: `NONE`, zero UI surfaces).

### Engineering
**Status:** reviewed
**Assessment:** CTO ruled T1–T7 (mode-switched `apply` job, `confirm`-only input, `bc_curl` 0-token REST check failing closed on 404, unconditional `allowlist`/`gate`/`apply` failing closed on 0-resource plans, minimal `G7K_PROJECTS` update, separate `verify-teardown` step, and in-PR doc updates). Terraform Architect verified destroy DAG ordering across locked providers (`cloudflare` `4.52.7`, `doppler` `1.21.2`, `tls` `4.3.0`) and flagged `access_service_token` v4.52.7 404-on-delete behavior for the runbook. SpecFlow Analyzer caught 5 P0 items (`S3_MANIFEST`, `S3_D5_RE` vs `git grep` exit 2, `TEARDOWN_PRECONDITIONS_OK` anti-skip handoff, pre-`bc_curl` xtrace/stand-in trim, and `verify-teardown` plan-JSON masquerade protection) — all folded into Phases 2–3.

### Operations
**Status:** reviewed
**Assessment:** COO gave Conditional Pass: confirmed `$0` spend impact (reclaims 1 Doppler project slot), caught that editing `apps/web-platform/infra/ci-ssh-key-root.test.sh` triggers a no-op push run of `apply-web-platform-infra.yml` on merge (to be verified green before dispatch), caught stale `notify-ci-ssh-key-root-apply` M3 copy and Case A T3b 404 deadlock recovery for `infra-credential-tiers-8209.md`, and enumerated the 5 pre-dispatch checks (`local.jump_holder == "web-1"`, green post-merge push run, read-only Doppler/Cloudflare pre-snapshots, no concurrent `GIT_DATA_ROOT_STATE_*` rotation).

### Product (`single-user incident` CPO Sign-Off)
**Status:** reviewed (CPO conditionally approved; Product/UX Gate: `NONE` — zero UI surfaces)
**Assessment:** CPO confirmed alignment with Phase 4 soft-freeze and Segment B positioning, endorsed `Brand-survival threshold: single-user incident` (`requires_cpo_signoff: true`), and verified all 4 conditions (User-Brand Impact framing, updated ops failure email, temp-file shred + rollback docs, and Phase 2.7 `gdpr-gate` advisory run — 0 GDPR findings). `soleur:engineering:review:user-impact-reviewer` scheduled for review time.

## Test Scenarios

### Acceptance Tests (RED Phase Targets — `unit` / `integration` via `apps/web-platform/infra/ci-ssh-key-root.test.sh`)

- **TS1 (`unit` — HCL `prevent_destroy` removal + `tunnel.tf` protection):** Given the updated `ci-ssh-key-root/*.tf`, when `ROOT_FACTS` scans all loadable files and `tunnel.tf`, then `PD_<addr> == 0` for all 7 root resources, `MAIN_APP_PD == 1|1` on `tunnel.tf`, `ROOT.address-set` equals the exact 8 addresses, and `terraform validate` exits 0.
- **TS2 (`unit` — `validate` step mode dispatch):** Given extracted `validate.sh`, when invoked with `CONFIRM_RAW=APPLY-CI-SSH-KEY-ROOT` on `refs/heads/main`, then rc=0 and `$GITHUB_OUTPUT` contains `mode=apply`; when `CONFIRM_RAW=TEARDOWN-CI-SSH-KEY-ROOT` on `refs/heads/main`, then rc=0 and `mode=teardown`; when bad confirm or non-`main` ref (including unset), then rc=1 and `$GITHUB_OUTPUT` is empty.
- **TS3 (`unit` — `teardown-preconditions` Check 1 Doppler API):** Given extracted `teardown-preconditions.sh` with strict `$STUB/curl` (draining stdin, exiting 64 on argv/stdin mismatch or token-in-argv) and `bc_curl`, when HTTP 200 returns `{"tokens":[]}` and Check 2 passes, then rc=0, `ok=true` in `$GITHUB_OUTPUT`, valid-token canary is absent from recorded curl argv, and temp response file is shredded; when xtrace is on, token is empty, or token equals `DTF_STANDIN` (exact or trailing newline), then rc=1 with 0 curl calls; when a hostile-character canary token (`SYNTH_CANARY"x`) is passed, then rc=1 with `SOLEUR_CREDENTIAL_REFUSED script=apply-ci-ssh-key-root` and canary absent from stdout/stderr/`$GITHUB_OUTPUT`; when `bc_curl` exits non-zero, HTTP is `401`/`403`/`404`/`500`, JSON is truncated/duplicate-key/`NaN`, `"page"`/`"next_page"`/`"cursor"` is present, `tokens` is `null`/`false`/`{}`/absent, or `tokens` has 1+ entries, then rc=1, `$GITHUB_OUTPUT` is empty, and no raw response body leaks to stdout/stderr.
- **TS4 (`unit` — `teardown-preconditions` Check 2 repo caller scan):** Given an isolated `git init` fixture repo (staging `scripts/lib/bearer-curl.sh`, accessed via `assert_fixture_dir "$repo"` + `git -C "$repo"`) containing the 5 excluded paths plus synthesized `apps/web-platform/infra/scripts/synth-ssh-trio-bootstrap.sh` with `-C "soleur-ci-ssh-10582"`, when Check 2 runs, then rc=0 (zero false positive); when a caller referencing `soleur-ci-ssh` is committed to `.github/workflows/caller.yml` or `apps/web-platform/infra/scripts/synth-ssh-trio-bootstrap.sh`, then rc=1 with exact `verdict=...` naming the sanitized file; when `GITHUB_WORKSPACE` is not a valid git repo (`git grep` exit >= 2), then rc=1 with exact `verdict=...` (fail closed).
- **TS4b (`unit` — `Terraform plan` mode & precondition handoff):** Given extracted `plan.sh` (`EXTRACT.plan`) with stubbed `terraform`, when `MODE=apply`, then `terraform plan` runs without `-destroy`; when `MODE=teardown` and `TEARDOWN_PRECONDITIONS_OK=true`, then `terraform plan` runs with `-destroy`; when `MODE=teardown` and `TEARDOWN_PRECONDITIONS_OK` is unset or `false`, then rc=1 with `verdict=ci_ssh_key_root_teardown_preconditions_skipped` and 0 `terraform` calls; when `MODE` is empty or invalid, then rc=1 with `verdict=ci_ssh_key_root_mode_invalid` and 0 `terraform` calls.
- **TS5 (`unit` — `allowlist` mode-aware gating):** Given extracted `allowlist.sh` with `MODE=teardown` and `TEARDOWN_PRECONDITIONS_OK=true`, when plan JSON has 8 `["delete"]` entries (or 3 `["delete"]` + 5 `["no-op"]`), then rc=0 and `changes=8` (or `3`); when `TEARDOWN_PRECONDITIONS_OK` is empty/false, or plan is all `["no-op"]` (asserting 2nd detail line `refused all-no-op teardown plan (0 deletes)`), or contains `["create"]`, `["update"]`, `["delete","create"]`, `["create","delete"]`, `["forget"]`, undeclared address, `importing`, `previous_address`, empty `resource_changes: []`, or non-zero `terraform show` `PIPESTATUS`, then rc=1 and `$GITHUB_OUTPUT` is empty. Given `MODE=apply`, all existing create/no-op pass cases and delete/update/replace/forget refusals still hold; all 5 emitted verdicts are driven 1:1 (`G3.allowlist-verdicts-reachable`).
- **TS6 (`unit` — `verify-teardown` state verification):** Given extracted `verify-teardown.sh` with `CHANGES=8`, when `terraform show -json` outputs `{"format_version":"1.0"}` or `{"format_version":"1.0","values":{"root_module":{"resources":[],"child_modules":[]}}}`, then rc=0 and both stdout and `$GITHUB_STEP_SUMMARY` equal `SOLEUR_CI_SSH_KEY_ROOT_TEARDOWN result=destroyed deleted=8 remaining=0`; when output is a plan/errored JSON (`planned_values`/`configuration`/`prior_state`/`errored` present), `values: null`, non-empty `.values.outputs`, 1 remaining resource, non-empty `child_modules`, invalid JSON, `CHANGES=0`, or `terraform show` exits non-zero after printing empty state, then rc=1 and no marker is written.

### Regression & Sibling Integration Verification (for `soleur:qa`)

- `bash apps/web-platform/infra/ci-ssh-key-root.test.sh` (`integration` — all static, executed, and mutation rows + zero-slack `MUTANT_FLOOR` / `ASSERT_FLOOR_*`)
- `bash scripts/guard-vacuity-floor.test.sh` (`integration` — promoted floor slice FIRES on `ci-ssh-key-root.test.sh`)
- `bash tests/scripts/test-jump-holder-gate.sh` (`integration` — `KEY_ROOTS`, `G2-4`, `MIN_SITES`)
- `bash tests/scripts/test-infra-privileged-tier-census.sh` (`integration` — `G1i-ck`, `G1l`, `G7c`/`G7d`/`G7e`/`G7k`, `G8c`/`G8d`/`G8g`/`G8i`)
- `bash tests/scripts/test-argv-bearer-sweep.sh` (`integration` — `S3_MANIFEST`, `S3` D1–D6, `S3_D5_RE`)
- `bun test plugins/soleur/test/terraform-target-parity.test.ts` (`integration`)
- `bash plugins/soleur/test/r2-p4-fence.test.sh` (`integration`)
- `bash tests/scripts/test-deploy-access-token-forget.sh` (`integration` — `Q12k`)
- `bash .claude/hooks/grep-q-pipe-guard.test.sh` (`integration` — `PRODUCER_JOIN` unchanged)
- `python3 scripts/lint-workflow-local-action-checkout.py && python3 scripts/lint-workflow-step-env-refs.py .github/workflows/apply-ci-ssh-key-root.yml && python3 scripts/lint-workflow-errexit-capture.py && python3 scripts/lint-shell-trace-credential-refusal.py .github/workflows/apply-ci-ssh-key-root.yml` (`unit`)
- `bash plugins/soleur/test/fixture-relative-assert.test.sh && bash plugins/soleur/test/fixture-dir-operand-assert.test.sh && bash plugins/soleur/test/fixture-cd-containment.test.sh` (`integration`)
- `bash plugins/soleur/test/c4-count-parity.test.sh && bun test apps/web-platform/test/c4-code-syntax.test.ts apps/web-platform/test/c4-render.test.ts` (`integration`)
- `bash plugins/soleur/test/sole-copy-drift-check.test.sh && bun test plugins/soleur/test/invocation-axis.test.ts` (`integration` — runbook pin checks)
- `TF_DATA_DIR="$(mktemp -d)" bash -c 'cd apps/web-platform/infra/ci-ssh-key-root && terraform init -backend=false -lockfile=readonly -input=false && terraform validate'` (`integration`)

## Dependencies & Risks

- **Sibling PR-D contention:** PR-D may add `trio-baseline.tsv` rows; PR A does NOT touch `trio-baseline.tsv` and makes only a 1-line `G7K_PROJECTS` change in `tests/scripts/test-infra-privileged-tier-census.sh:2553`, minimizing rebase risk.
- **C2 jump-holder window:** Teardown dispatch deletes `tls_private_key.ci_ssh` and `doppler_secret.deploy_ssh_private_key`, triggering `ci_key_rotation_gate`; operator must dispatch `TEARDOWN-CI-SSH-KEY-ROOT` while `local.jump_holder == "web-1"` (before `#12867` J-b flips to `"bastion"`).
- **Partial-destroy Case A (T3b 404 deadlock) & Case B (Cloudflare v4.52.7 404-on-delete):** Documented explicitly in `infra-credential-tiers-8209.md` so an interrupted teardown never leads to re-running `APPLY-CI-SSH-KEY-ROOT`.
- **Expected post-merge `apply-web-platform-infra.yml` push run:** Modifying `ci-ssh-key-root.test.sh` triggers a no-op parent-root push run on merge; verify it completes green before dispatching teardown.

## References & Research

- Related issues: `#12867`, `#13786`, `#14105` (Ref only; none closed by PR A)
- Draft PR: `#14231`
- Prior-art M1 plan: `knowledge-base/project/plans/archive/20261214-155413-2026-12-13-feat-ci-key-custody-move-plan.md`
- Track A superseding plan: `knowledge-base/project/plans/archive/20261213-231435-2026-12-13-feat-g1b-ssh-trio-tier-b-plan.md`
- Teardown workflow precedent: `.github/workflows/cf-lb-overlay.yml:432-469` + `tests/scripts/lib/cf-lb-overlay-gate.sh:185-197`
- Doppler token-list API precedent: `apps/web-platform/infra/scripts/web-probes-token-rotation-verify.sh:91-195` and [Doppler API Docs](https://docs.doppler.com/reference/service_tokens-list)
- Technical rulings & decisions: `knowledge-base/project/specs/feat-track-b-decommission-pr-a-teardown/decision-challenges.md`
