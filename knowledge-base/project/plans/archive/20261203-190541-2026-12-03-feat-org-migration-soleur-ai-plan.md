---
title: "feat: Phase A pre-transfer preparation for jikig-ai to soleur-ai GitHub org migration"
type: feat
date: 2026-12-03
slug: org-migration-soleur-ai
branch: feat-org-migration-soleur-ai
issue: 13478
closes: []
priority: P1
domain: cross-domain
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat: Phase A Pre-Transfer Preparation for `jikig-ai` → `soleur-ai` GitHub Org Migration

## Enhancement Summary

**Deepened on:** 2026-12-03
**Sections enhanced:** Overview, Research Reconciliation, Proposed Solution, Technical Approach (all 6 components), Files to Create/Edit, Infrastructure (IaC) (+ Phase 4.5 Network-Outage Deep-Dive), Downtime & Cutover (new Phase 4.55 section), Guard Contract, Acceptance Criteria, Post-Merge Operational Gates, Test Scenarios, Dependencies & Risks (+ Precedent-Diff Table), Research Insights (+ Verify-the-Negative Audit), plus synchronized `tasks.md` and `spec.md`.
**Audit passes run:** 4 parallel read-only codebase/security/precedent/citation auditors covering Precedent-Diff & Byte-Budget, Verify-the-Negative & Sibling-Gate Realism, Security Sentinel & Downtime/Cutover, and Citation/Rule-ID/Learnings/`tasks.md` Parity.

### Key Improvements Discovered

1. **Zero-Downtime-First `## Downtime & Cutover` added (Phase 4.55) & realistic maintenance window:** Corrected the `inngest-host-replace` window from an understated "~3–5 min" to the measured **15–60 min + operator `inngest-cutover` approval latency** (runbook clean path 34m 49s, historical 59–76 min), documented why zero-downtime blue-green is structurally blocked (ADR-135 HARD-1 + ADR-100 single-writer + Hetzner single-attach sole-copy LUKS volume `#8285`), added the G3 Better Stack `noop-done` pre-resume guard, pre-dispatch `workflow-file-size.test.ts` + `-f reason=...` + `origin/main` tip checks, and the full `stock_recovery_report` / `op=rollback` recovery matrix.
2. **Prevented potential Wave 1 Cutover Sev-1 in `ci-deploy.sh`:** Added a mandatory Phase-0 empirical probe of the pinned `$COSIGN_IMAGE` (`v3.1.1` OCI 1.1 `sigstore-go` bundle format) against a real signed `soleur-web-platform` digest before locking the `verify_image_signature()` fallthrough stderr grep; pinned `T-1a-7` exact suffix `>/dev/null 2>"$err" 200>&-; then` (with leading space), `ci-deploy-test-04:1055` (`T-8714-2` 2-space indent + overlapping-token telemetry test), `ci-deploy-test-06` `7.b3` literal mutation strings, and `test-infra-privileged-tier-census.sh` `G6s` nested `do`/`done` depth tracking.
3. **Exact verified `cloud-init-inngest.yml` non-comment compaction targets (`~132 B` net reclaimed):** Verified 4 safe non-pinned prose trims (`L1004`, `L1080`, `L1134`, `L1882` — zero variable renames, zero LUKS lines, zero S1–S10 anchors) lifting `inngest-userdata-budget.sh` headroom from `388 B` → `~520 B` (well above the `448 B` target), catalogued sibling-pinned DO-NOT-TOUCH lines (`L174`, `L1734`, `L2531`, `L2573–2581`, `L2618`, `L2625`, `L2717`, `L2759`), and pinned `inngest-config-refresh.test.sh:770` `MIN_ASSERTIONS=163`.
4. **Fixed `jq` `// []` `false`-swallowing bug & security edge cases in `gh-org-transfer-snapshot.sh`:** Replaced `map(.<key> // []) | add // []` with explicit array type checking (`2026-11-03` learning); widened webhook sanitization to strip RFC 3986 userinfo (`user:pass@`), query strings, fragments, and `config.secret`; checked `rev-parse --git-dir` (catching `.git/` dirs) before and after `mkdir -p` while refusing symlinks/non-empty dirs; asserted `.permissions.admin == true` before 404 classification; added `rulesets.json` 3-key parity (`bypass_actors`, `conditions`, `rules`), `--expected-admins` canonicalization + count check, xtrace refusal (`exit 78`), `lint-trap-tempfile-ownership.py` Rule (e) compliance (no literal `/tmp/...`), and `--enumerate scripts` + `regenerate-shard-manifest.py` registration.
5. **Closed `plugin-version.test.sh` 301 vacuity trap & specified exact notify-only followthrough probe:** Added `STUB_CURL_301=1` (fails unless `-L`/`-*L*` AND `--proto-redir =https` are passed) while confirming 641 existing cases remain green; authored the copy-paste-ready notify-only `scripts/followthroughs/soleur-repo-owner-13473.sh` (`exit 2 / 3 / 5 / 78`, `set -uo pipefail`, `secrets=GH_TOKEN` ephemeral `GITHUB_TOKEN`, paired `.test.sh` + shard manifest regeneration) passing all 6 rules of `lint-followthrough-varq-ban.sh`.
6. **Resolved all internal plan/`tasks.md`/`spec.md` drift:** Eliminated all 10 stale `call-time` / `buildRoadmapReviewPrompt()` / `Doppler prd` / `G6s` general-parser / `>= 384 B` references; confirmed `execution-placement.test.ts` and `watchdog-dispatch-clock.test.ts` pass with `server/github/soleur-repo-owner.ts` (+ dedicated `soleur-repo-owner.test.ts`); documented 11 non-breaking display/runbook URLs for Wave 2 (`#13476`); verified 8/8 rule IDs and 10/10 ADRs; fixed `spec.md:28` (`Jikigai SARL`) and `spec.md:57` (Cosign array order).

> **Tracking, PR Split & Closure Note:** This plan governs **Phase A** (`#13469`, `#13470`, `#13471`) of Epic **#13478** (originating on branch `feat-org-migration-soleur-ai`, draft PR `#13468`). Per CPO Plan-Time Sign-Off and the Split Assessment below, implementation splits cleanly into **3 focused PRs** so `#13470`'s standalone `semver:patch` release ships immediately with maximum lead time before Wave 1 without coupling to live web-host delivery:
>
> - **PR-A1 (`#13469` + provisional `ADR-340`):** Cut cleanly off `origin/main` (6 files: `scripts/gh-org-transfer-snapshot.sh`, `scripts/gh-org-transfer-snapshot.test.sh`, `scripts/test-all.sh`, regenerated `scripts/suite-shard-legs.tsv` & `scripts/suite-durations.tsv`, and provisional `ADR-340`). **Does merging mutate prod?** NO (touches only `scripts/` and `knowledge-base/`).
> - **PR-A2 (`#13470`, label `semver:patch`):** Cut cleanly off `origin/main` (2 files only: `plugins/soleur/scripts/plugin-version.sh` and `plugins/soleur/test/plugin-version.test.sh` — zero KB/ADR files dragged into the standalone CLI patch release). **Does merging mutate prod?** YES — fires **both** `.github/workflows/version-bump-and-release.yml` (CLI `vX.Y.Z` patch release) **and** `.github/workflows/web-platform-release.yml` (ADR-080 plugin bake to live `web-1`/`web-2`).
> - **PR-A3 (`#13471` — retains branch `feat-org-migration-soleur-ai` / PR `#13468`):** Dual-accept Cosign/OCI/inngest/web-platform/guardrails bridge + sibling census/tests + `scripts/followthroughs/soleur-repo-owner-13473.sh` & `.test.sh` (registered in `scripts/test-all.sh` + shard manifests; archives the brainstorm/plan/spec artifacts via `archive-kb.sh` once PR-A1, PR-A2, and PR-A3 are ready per `wg-kb-artifacts-archived-in-pr`). **Does merging mutate prod?** YES — merge fires `.github/workflows/apply-deploy-pipeline-fix.yml` (pushes dual-accept `ci-deploy.sh` to live `web-1`/`web-2`) and `.github/workflows/web-platform-release.yml` (deploys additive `apps/web-platform/server/` changes defaulting to `"jikig-ai"`); `cloud-init-inngest.yml` is inert until explicit `inngest-host-replace` dispatch; `cloud-init-registry.yml` and `zot-registry.tf` are strictly untouched (`git diff --quiet origin/main...HEAD -- apps/web-platform/infra/cloud-init-registry.yml apps/web-platform/infra/zot-registry.tf`).
>
> Because `#13469`, `#13470`, and `#13471` include post-merge operational / empirical verification gates, all Phase A PRs use `Ref #13478`, `Ref #13469`, `Ref #13470`, `Ref #13471` — and MUST break every `close[sd]|fix(es|ed)|resolve[sd] #N` adjacency even in descriptive prose (e.g., write `"sweeper closes the tracker"` rather than `"closes #13473"`, per `wg-use-closes-n-in-pr-body-not-title-to`, ADR-329, and `2026-06-05` learning). Downstream phases remain tracked in `#13472` (Pre-staged Cutover PR), `#13473` (Atomic Wave 1 Transfer), and `#13474`–`#13477` (Wave 2 Completion & Post-Soak Retirement).

## Overview

Phase A prepares every live production, CI/CD, plugin, and local-tooling boundary so that transferring `jikig-ai/soleur` and `jikig-ai/soleur-marketplace` into the lowercase `soleur-ai` GitHub organization executes with **zero user-facing HTTP downtime** (with one bounded, pre-authorized **15–60 min + approval-latency** Inngest worker pause during Phase A's `inngest-host-replace` + `op=resume` documented in `## Downtime & Cutover`), **zero broken CLI/cloud plugin installs**, and **empty-diff verified GitHub configuration parity**.

All Phase A repository changes are strictly additive or dual-accept (`jikig-ai/soleur` ∪ `soleur-ai/soleur`) and produce zero breaking production behavior while `jikig-ai/soleur` remains the active repository. Once Phase A ships and its live host/org/redirect prerequisites pass, `#13472` (Cutover PR) and `#13473` (15–30 minute atomic Wave 1 transfer) can proceed cleanly.

## Research Reconciliation — Spec vs. Codebase

| Spec / Issue Claim | Codebase Reality (Verified @ `origin/main` `bb03ea88ad`) | Plan Response |
|---|---|---|
| `#13471` cites 7 web-platform server paths directly under `apps/web-platform/server/` (`_cron-shared.ts`, `probe-octokit.ts`, `cron-oauth-probe.ts`, etc.) | All 7 live in nested subdirectories: `apps/web-platform/server/inngest/functions/*` (6 files) and `apps/web-platform/server/github/probe-octokit.ts` (1 file). Only `apps/web-platform/server/webhook-draft-ci-run.ts` is at top level (and has no unit test file). Additionally, `execution-placement.test.ts` (`PORTABLE_SAFE_SHARED_EXPORTS`) is a default-deny allowlist on `_cron-shared.ts`, `watchdog-dispatch-clock.test.ts:945-970` forbids `probe-octokit.ts` reaching `server/inngest/*`, and 35+ tests `vi.mock("_cron-shared")` without `importOriginal`. | Use exact verified paths, place `getSoleurRepoOwner()` in a dedicated pure leaf helper `apps/web-platform/server/github/soleur-repo-owner.ts` (passes `execution-placement.test.ts`, `watchdog-dispatch-clock.test.ts`, and leaves all 35+ `_cron-shared` mocks untouched), evaluate uniformly at module load (`export const REPO_OWNER = getSoleurRepoOwner()`, documenting container-restart semantics matching `KB_TEMPLATE_OWNER`), and add `apps/web-platform/test/server/github/soleur-repo-owner.test.ts` + `apps/web-platform/test/server/webhook-draft-ci-run.test.ts`. Eleven non-breaking display/runbook URLs across 6 `server/inngest/functions/*.ts` files (301-redirected in Wave 1) are logged for Wave 2 (`#13476`). |
| `#13471` asks to parameterize `cron-oauth-probe.ts:455` (`.../organizations/jikig-ai/settings/apps/soleur-ai`) via `SOLEUR_REPO_OWNER` | The `soleur-ai` GitHub App stays owned by `jikig-ai` during Wave 1 (`#13473`) and moves in Wave 2 (`#13474`); GitHub does **not** redirect `/organizations/soleur-ai/settings/apps/<app>` to `jikig-ai`. | Parameterize `cron-oauth-probe.ts:487` (`owner`) via `getSoleurRepoOwner()`, but keep the `:455` App-settings audit URL pinned to `jikig-ai` until Wave 2 (`#13474`) so it does not 404 between waves. |
| `#13471` lists `ci-deploy.sh` + `ci-deploy-test-*.sh` as the only tests guarding `COSIGN_WORKFLOW_REPOSITORY`, `COSIGN_IDENTITY_REGEXP`, and `ALLOWED_IMAGES` | Four sibling gates pin `ci-deploy.sh` (plus `ci-deploy-test-04:1055` `T-8714-2` on classifier indent): (1) `tests/scripts/test-infra-privileged-tier-census.sh` (`G6s` L2538–2576, fixture L3422–3439, mutant L5010), (2) `apps/web-platform/infra/ci-deploy-test-06-ghcr-retirement-key-overlay.sh` (`7.b1`–`7.b4`), (3) `apps/web-platform/infra/ci-deploy-test-02-core-deploy-canary.sh` (`T-1a-6` extracts `verify_image_signature` under `set -u`, `assert_verify_6129` asserts exact attempt counts, `T-1a-7` & `Guard 2` pin single `docker run` with exact suffix `>/dev/null 2>"$err" 200>&-; then` (with leading space)), and (4) `apps/web-platform/infra/web-zot-consumer-probe.test.sh` (T7 `allowed_set_ok` parses single-value `ALLOWED_IMAGES`). | Keep `ALLOWED_IMAGES` single-valued and pair it with `readonly -a ALLOWED_IMAGE_ORGS=("jikig-ai" "soleur-ai")` (stripped via `#ghcr.io/*/`, statically pinned + 3rd-org mutant in `ci-deploy-test-06`, T7 stays green); run a Phase-0 empirical `$COSIGN_IMAGE` (`v3.1.1`) stderr probe against a real signed `soleur-web-platform` digest before locking the fallthrough grep; order `COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai/soleur" "soleur-ai/soleur")` with single `_pull_retried=0` inner-loop guard around the single `docker run` (preserving `#6129` exact attempt counts and `T-1a-7` suffix); introduce separate `MOCK_COSIGN_SAN_REPO` knob in `ci-deploy-test-01` (preserving non-vacuous `sigfork` `7.b2`); update `ci-deploy-test-02` (`T-1a-6`), `ci-deploy-test-06` (`7.b1`–`7.b4`, incl. `7.b3` literal mutation), and `test-infra-privileged-tier-census.sh` (`G6s` with nested `do`/`done` depth tracking + bare `local _wf_repo` vs `_wf_repo=` check) in the same commit. |
| `#13471` references updating live `inngest` host via `cloud-init-inngest.yml` (and suggests dual-org bundle/cosign verification) | `hcloud_server.inngest` lives in `apps/web-platform/infra/inngest-host.tf` (not `inngest.tf`), has no `ignore_changes` on `user_data`, and per **ADR-135 HARD-1** `inngest-config-refresh.sh` cannot update its own `IDENTITY_REGEXP`. `inngest-userdata-budget.sh` reports **32,380 B / 32,768 B (388 B headroom vs 384 B floor — 4 B spare)**, `local.inngest_rationale_strip` already strips `#` comments, and `cloud-init-user-data-size.test.ts:155-158` documents a ~32 B local-vs-CI zlib delta (`INNGEST_GZIP_BUDGET = 32_300`). Furthermore, `inngest-host-replace` (`#7228`) wipes the root-disk `done-owner` marker when `INNGEST_CUTOVER_FLIP=done`, requiring `gh workflow run cutover-inngest.yml -f op=resume` (+ `inngest-cutover` approval) with a measured 15–60 min + approval-latency maintenance window. | Keep `cloud-init-inngest.yml` edit strictly to `IDENTITY_REGEXP` (L1917) paired with 4 verified non-comment prose trims (`L1004`, `L1080`, `L1134`, `L1882` — zero variable renames, zero LUKS lines, zero S1–S10 anchors) reclaiming **`~132 B` net** (`headroom ~520 B` vs `>= 448 B` target, and `>= 64 B` under `INNGEST_GZIP_BUDGET = 32_300`), verified by both `inngest-userdata-budget.sh` and `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts`, bumping `inngest-config-refresh.test.sh:770` `MIN_ASSERTIONS=163`. Defer dual-org Zot mirroring to `build-inngest-config-bundle.yml` in `#13472`. Deliver via `apply-web-platform-infra.yml` (`apply_target=inngest-host-replace`, `confirm=REPLACE-INNGEST-HOST`, `-f reason=...`) followed by G3 `noop-done` verification + `cutover-inngest.yml -f op=resume` (see `## Downtime & Cutover`). Never touch `cloud-init-registry.yml`. |
| `#13470` specifies patching `plugin-version.sh` (`curl -L`) + adding a unit test | `plugins/soleur/test/plugin-version.test.sh` enforces exact case/run counts (`MIN_CASES=641` L1275, `MIN_RUNS=319` L1282), asserts `-q` is the first curl argument (`curl-first-arg-is-q` L491), and its `$STUBS/curl` (L89–99) does not parse flags — meaning a naive 301 test would pass vacuously even without `-L`. | Keep `-q` first, add `-L --proto-redir =https --max-redirs 5`, add opt-in `STUB_CURL_301=1` branch in `$STUBS/curl` (failing with synthetic GitHub 301 JSON unless both `-L`/`-*L*` and `--proto-redir =https` appear in argv), add argv checks + curl exit `47`/`1` tests, and update `MIN_CASES`/`MIN_RUNS` to exact post-addition counts. |
| `#13469` specifies committing `scripts/gh-org-transfer-snapshot.sh` + tests | `scripts/test-all.sh` `SUITE_GLOBS` (L96–109) globs `scripts/lib/*.test.sh`, **not** `scripts/*.test.sh`, `reg_ok`/`G2-shape` requires exact 2-space-indented `run_suite "` lines **before** `--enumerate` exit/drain, and shard manifests (`suite-shard-legs.tsv` / `suite-durations.tsv`) must stay in sync. Existing `bin/snapshot-github-app.sh` only snapshots `GET /app` via App JWT. Six GitHub REST endpoints return **enveloped objects** (`{"total_count": N, "<key>": [...]}`), not bare arrays, and `jq`'s `// []` swallows `false` (`2026-11-03` learning). | Explicitly register a 2-space-indented `run_suite "scripts/gh-org-transfer-snapshot" bash scripts/gh-org-transfer-snapshot.test.sh` line in `scripts/test-all.sh` (verified via `--print-selection` AND `--enumerate scripts \| grep gh-org-transfer-snapshot`) + run `python3 scripts/regenerate-shard-manifest.py --incremental --write`; unpack enveloped pages via explicit type check (`if .<key> == null then [] elif (.<key> \| type) == "array" then .<key> else error(...) end`) with non-null `total_count` parity; enforce `chmod 0700`, `rev-parse --git-dir` (before & after `mkdir -p`), `.permissions.admin == true`, full webhook URL sanitization (userinfo + query + fragment + `config.secret`), minimized `org.json`, and canonicalized `--assert-hardened-org`. |
| `#13471` adds `process.env.SOLEUR_REPO_OWNER` reads without a same-PR Doppler write (flipped at Wave 1 cutover `#13473`) | `wg-pm-class-followthrough-for-operator-dogfood` requires a committed followthrough probe script + dedicated tracker. `scheduled-followthrough-sweeper.yml` carries **zero Doppler `soleur/prd` read creds** (only ephemeral Actions `GITHUB_TOKEN` wired as `secrets=GH_TOKEN`), `GH_REPO` is not forwarded to probes, attaching a `follow-through` directive to `#13473` risks premature auto-close on exit 0, and `scripts/lint-followthrough-varq-ban.sh` enforces 6 CI rules + `lint-shell-trace-credential-refusal.py` Rule A. | Document `SOLEUR_REPO_OWNER` in `apps/web-platform/.env.example`, default safely to `"jikig-ai"`, and add a **notify-only** probe `scripts/followthroughs/soleur-repo-owner-13473.sh` + `.test.sh` (`set -uo pipefail`, xtrace refusal `exit 78` first, `EXIT` trap pinning `{2, 3, 5, 78}` — never `0` or `1`, `CREDENTIAL POSTURE` citing ephemeral Actions `GITHUB_TOKEN` via `secrets=GH_TOKEN` + `RETIREMENT: #13477` headers, self-deriving repo slug from `git remote get-url origin`), registered in `scripts/test-all.sh` + shard manifests, enrolled on its **own** dedicated `follow-through` issue (not `#13473`) via `soleur:ship` Phase 7 Step 3.5, and passing `bash scripts/lint-followthrough-varq-ban.sh`. |
| `#13472` scheduled the org-migration ADR for the Cutover PR | `plan` Phase 2.10 (`wg-architecture-decision-is-a-plan-deliverable`) mandates that an ADR for an architectural boundary move ships in the plan that introduces the mechanism, never deferred. Scanning all `origin/*` refs showed `ADR-338` and `ADR-339` are already claimed on pushed branches. | Author `ADR-340-soleur-ai-org-migration-dual-accept-and-redirect-invariants.md` (provisional ordinal — verified free across all `origin/*` refs) in PR-A1. |

## Problem Statement

Transferring `jikig-ai/soleur` and `jikig-ai/soleur-marketplace` to `soleur-ai` directly without Phase A preparation triggers five immediate production failures:

1. **Production deploy & key-overlay outage (ADR-241 D10):** `apps/web-platform/infra/ci-deploy.sh` pins `--certificate-github-workflow-repository="jikig-ai/soleur"` (exact match in Cosign v3.1.1) and single-org `ALLOWED_IMAGES`. Any release built after transfer emits OIDC repository `soleur-ai/soleur`, failing `IMAGE_VERIFY_MODE=enforce` and withholding `GITHUB_APP_PRIVATE_KEY` on `web-1` and `web-2`.
2. **Inngest config-refresh rejection (ADR-135):** `cloud-init-inngest.yml` pins `IDENTITY_REGEXP` to `jikig-ai/soleur` and cannot self-update its verifier regexp.
3. **Silent CLI update-check breakage:** `plugins/soleur/scripts/plugin-version.sh` invokes `curl` without `-L`, turning GitHub Compare API 301 redirects into `compare-unparseable` → `relation=unknown` for every existing Claude Code / Codex / Devin user, while Devin Cloud (`git-manager.devin.ai`) 301 redirect behavior is untested.
4. **Web-platform cron & webhook misrouting:** 8 files under `apps/web-platform/server/` hardcode `jikig-ai` / `jikig-ai/soleur` (preventing a clean cutover flip via `SOLEUR_REPO_OWNER`).
5. **Target-org security, billing, concurrency, and verification exposure:** `Soleur-ai` currently has uppercase casing, 8 non-admin members (4 lacking 2FA) with `default_repository_permission: read`, `visibility: all` org secrets, Free-tier 20-job Actions cap (vs Team's 60 required by merge queue), unexempted `org-cla-guard.yml`, missing App installations, `PENDING` GitHub DPA row scoped only to `jikig-ai`, and no read-only snapshot/empty-diff gate (the exact operational gap behind the 2026-11-18 Cloudflare outage, ADR-329).

## Proposed Solution

Deliver Phase A across three clean PRs (PR-A1, PR-A2, PR-A3) plus post-merge operational verification so each deliverable ships independently with minimal blast radius:

1. **PR-A1 (`#13469` + provisional `ADR-340` — Snapshot/Diff Gate + Org Hardening Assertion + Architecture Record):**
   - Commit `scripts/gh-org-transfer-snapshot.sh` (+ `scripts/gh-org-transfer-snapshot.test.sh` registered in `scripts/test-all.sh` + regenerated shard manifests) with:
     - Read-only `capture` (`umask 077`, xtrace refusal `exit 78`, `chmod 0700` verified, refuses symlinks, pre-existing non-empty dirs, and any path inside a git work-tree or `.git` dir via `rev-parse --git-dir` before AND after `mkdir -p` — tests use bare `mktemp -d`, never literal `/tmp/...`) across **exact 8 repo surfaces** + optional minimized `org.json` (counts + SHA-256 hashes of canonicalized member/admin/collaborator/2FA-disabled rosters; no dead `--include-roster` flag), asserting `.permissions.admin == true` before 404 classification, strict enveloped-object pagination (explicit array type check avoiding `jq` `// []` `false`-swallowing + non-null `total_count` parity), `@uri`-encoded `{env}` names, explicit HTTP 404 vs 403/500 distinction on `pages` and `immutable-releases` (preserving `enabled` + `enforced_by_owner`), `rulesets.json` preserving all 3 top-level PUT keys (`bypass_actors`, `conditions`, `rules`), and full webhook URL sanitization (stripping userinfo, query strings, fragments, and `config.secret`, retaining `userinfo_sha256`/`query_sha256`/`fragment_sha256`/`has_secret`).
     - Fail-closed `diff` checking `MANIFEST.json` completeness, exact `== 8` repo surface census (plus symmetric `org.json` presence), volatile field stripping (`created_at`, `updated_at`, numeric `id`/`node_id`, `url`/`html_url`), deterministic sorting, and `--allow-owner-change old:new`.
     - Fail-closed `assert-hardened-org --snapshot <dir> --expected-admins <csv>` read-back gate (zero hardcoded personal usernames in script source; caller passes `--expected-admins agafox,deruelle`) verifying `default_repository_permission == "none"`, `members_can_create_repositories == false`, `two_factor_requirement_enabled == true`, `two_factor_disabled_count == 0`, zero org secrets with `visibility == "all"`, and canonicalized `admin_count` + admin roster SHA-256 hash match. Record post-soak retention vs retirement disposition in `#13477`.
   - Author `knowledge-base/engineering/architecture/decisions/ADR-340-soleur-ai-org-migration-dual-accept-and-redirect-invariants.md` (provisional ordinal — verified free across all `origin/*` refs; public-repo hygiene: reference org rosters by role/count only, never naming personal GitHub handles).
2. **PR-A2 (`#13470`, label `semver:patch` — Standalone CLI Redirect Patch):**
   - Ship `plugins/soleur/scripts/plugin-version.sh` (`compute_relation` adds `-L --proto-redir =https --max-redirs 5`, keeping `-q` first) + `plugins/soleur/test/plugin-version.test.sh` (301 redirect, curl exit `47`, curl exit `1`, updated `MIN_CASES`/`MIN_RUNS`) independently so CLI users receive the 301 fix with maximum lead time before Wave 1 (`#13473`).
3. **PR-A3 (`#13471` — Dual-Accept Bridge on Live Hosts, Web Runtime & Guardrails):**
   - **`ci-deploy.sh` + 4 sibling gates:** Widen `COSIGN_IDENTITY_REGEXP` to `(jikig-ai|soleur-ai)` (`@refs/heads/main$`, zero tag arm); replace `COSIGN_WORKFLOW_REPOSITORY` with `readonly -a COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai/soleur" "soleur-ai/soleur")` (active Phase A org first) inside `verify_image_signature` with single `_pull_retried=0` daemon-pull guard and identity-mismatch-only fallthrough (preserving `#6129` exact attempt counts and `T-1a-7` single `docker run`); keep `ALLOWED_IMAGES` single-valued and pair with `readonly -a ALLOWED_IMAGE_ORGS=("jikig-ai" "soleur-ai")` (keeping `web-zot-consumer-probe.test.sh` T7 green and avoiding `SC2086` word-splitting); update `ci-deploy-test-01`, `ci-deploy-test-02` (`T-1a-6`), `ci-deploy-test-06` (`7.b1`–`7.b4`), and `tests/scripts/test-infra-privileged-tier-census.sh` (`G6s` array-resolution + 3rd-repo append mutant).
   - **`cloud-init-inngest.yml` + tests:** Widen `IDENTITY_REGEXP` (`L1917`) to `(jikig-ai|soleur-ai)` + upfront minimal non-comment whitespace/prose trimming only (zero local variable renames; outside S1–S10 pinned strings) reclaiming `>= 64 B` stored headroom (and `>= 64 B` under `INNGEST_GZIP_BUDGET = 32_300`), verified by `inngest-userdata-budget.sh` and `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts`; add positive/negative regex evaluation tests in `inngest-config-refresh.test.sh` (note in `#13477` that removing `(jikig-ai|soleur-ai)` post-soak reclaims the alternation bytes).
   - **`apps/web-platform/server/` (8 files + pure helper + `.env.example` + followthrough + tests):** Create `apps/web-platform/server/github/soleur-repo-owner.ts` (`getSoleurRepoOwner()`), used uniformly at boot/module-load time across `_cron-shared.ts`, `probe-octokit.ts`, `cron-oauth-probe.ts` (`owner` at L487; keep L455 App-settings URL on `jikig-ai` until Wave 2 `#13474`), `oneshot-gdpr-gate-50d-eval.ts`, and `cron-roadmap-review.ts` (keeping `PORTABLE_SAFE_SHARED_EXPORTS` + 35+ `_cron-shared` mocks untouched, documenting container-restart semantics matching `KB_TEMPLATE_OWNER`, and recording post-soak retirement/retention in `#13477`); dual-list `jikig-ai/soleur` + `soleur-ai/soleur` in `workspace-reconcile-on-push.ts`, `webhook-draft-ci-run.ts`, and `_cron-claude-eval-substrate.ts`; add `apps/web-platform/test/server/webhook-draft-ci-run.test.ts` and `scripts/followthroughs/soleur-repo-owner-13473.sh`.
   - **`.claude/hooks/guardrails.sh` + test:** Dual-accept `jikig-ai` and `soleur-ai` at L786; add lowercase `soleur-ai`, mixed-case `Soleur-ai`, and external-org cases to `.claude/hooks/guardrails.test.sh`.
4. **Post-Merge Operational Execution (Two Parallel Fast Tracks → Live-Host Track, Required Before Unblocking `#13472`/`#13473`):**
   - **Parallel Fast Track 1 (PR-A2 → `#13470`):** Merge PR-A2 (`semver:patch`), verify release, execute throwaway-repo 301 redirect verification across Claude Code, Codex, Devin CLI, and Devin Cloud (`git-manager.devin.ai`), inspecting actual delivered on-disk files; if any harness fails on 301, publish a direct, jargon-free pre-transfer re-install notice (avoiding internal terms like `git-manager.devin.ai`/Cosign/Wave 1, and messaging alpha tester #1 directly before the freeze window) prior to unblocking `#13473`.
   - **Parallel Fast Track 2 (PR-A1 → `#13469`):** Merge PR-A1, execute `#13469` target org prep via `gh api` + Playwright MCP: rename `Soleur-ai` → `soleur-ai`, update live org profile metadata (`name: Soleur`, `description: The Company-as-a-Service Platform`, `blog: https://soleur.ai`, `twitter_username: soleur_ai`, Solar Forge avatar), convert 8 non-admins to Outside Collaborators on `soleur-benchmark`, harden org security/2FA, upgrade `soleur-ai` to GitHub Team for 2 seats = $8/mo with Code Quality OFF + cancel $10/mo Copilot + verify GitHub Customer Agreement/DPA under `Jikigai SARL` for `compliance-posture.md` update before Wave 1, exempt `soleur` + `soleur-marketplace` in `soleur-ai/.github/.github/workflows/org-cla-guard.yml`, publish `soleur-ai/.github/profile/README.md` (soft floors `60+ agents`/`60+ skills`, device-agnostic, capitalized `Soleur`, `"Soleur is built and operated by Jikigai."` footer, links to `soleur.ai`/`app.soleur.ai`/Discord/`@soleur_ai`/`@soleur.bsky.social`), pre-install `claude`, `linear`, `doppler`, `soleur-infra`, `soleur-ai`, `soleur-board` scoped to `selected` repositories where supported — dropping `entire` and `boxes-dev` — and record/probe all new `installation_id`s; run `gh-org-transfer-snapshot.sh assert-hardened-org --snapshot <dir> --expected-admins agafox,deruelle` on `soleur-ai`; capture baseline snapshots of `jikig-ai/soleur` and `jikig-ai/soleur-marketplace` (shred/delete post-cutover `<= 30d`).
   - **Live-Host Track (PR-A3 → `#13471`):** Merge PR-A3 (`#13468`), confirm `apply-deploy-pipeline-fix.yml` (`--commit "$PR_A3_MERGE_SHA"`) delivers `ci-deploy.sh` cleanly to both `web-1` and `web-2`, verify Doppler `prd` `WORKSPACE_RECONCILE_IGNORE_REPOS` is unset or dual-org, dispatch `apply-web-platform-infra.yml` (`apply_target=inngest-host-replace`, `confirm=REPLACE-INNGEST-HOST`, `environment: infra-privileged`) followed by mandatory `#7228` recovery `gh workflow run cutover-inngest.yml -f op=resume` (+ `inngest-cutover` approval), verify `#12742` `sdk_url` and post-replace Better Stack Logs phone-home health, and enroll the dedicated `follow-through` issue for `scripts/followthroughs/soleur-repo-owner-13473.sh`.

## Technical Approach

### Architecture

```mermaid
flowchart LR
  subgraph PhaseA["Phase A (Pre-Transfer, Zero Prod Impact — 3 Focused PRs)"]
    A1["PR-A1 (#13469 + ADR-340):\ngh-org-transfer-snapshot.sh\n+ ADR-340 + org prep"]
    A2["PR-A2 (#13470, semver:patch):\nplugin-version.sh (-L HTTPS-only)\n+ live 301 harness test"]
    A3["PR-A3 (#13471):\nDual-accept ci-deploy.sh + cloud-init-inngest.yml\n+ web-platform server + guardrails.sh"]
  end
  subgraph PhaseB["Phase B (Downstream)"]
    B1["#13472: Pre-staged Cutover PR\n(3 TF roots, 5 OCI/Zot, Day-0 docs)"]
    B2["#13473: Freeze & Atomic Wave 1 Transfer\n(soleur + soleur-marketplace)"]
  end
  subgraph PhaseC["Phase C (Downstream)"]
    C1["#13474-#13476: Wave 2 kb-template,\nApps, Kanban, CLA/Legal, Content Sweep"]
    C2["#13477: 14-30d Soak Retirement\n& Permanent Redirect Lock"]
  end
  A1 --> B1
  A2 --> B2
  A3 --> B2
  B1 --> B2
  B2 --> C1 --> C2
```

### Detailed Design per Component

1. **`scripts/gh-org-transfer-snapshot.sh` (`#13469` / PR-A1):**
   - CLI subcommands:
     - `bash scripts/gh-org-transfer-snapshot.sh capture --repo <owner/repo> --out <dir> [--org <org>]`
     - `bash scripts/gh-org-transfer-snapshot.sh diff --before <dir> --after <dir> [--allow-owner-change <old>:<new>]`
     - `bash scripts/gh-org-transfer-snapshot.sh assert-hardened-org --snapshot <dir> --expected-admins <csv>`
   - Security & fail-closed invariants (ADR-329, ADR-241 O0, ADR-169, GDPR Art. 5(1)(c)/(e) & Art. 32):
     - `set -euo pipefail`, immediately followed by xtrace refusal (`case "$-" in *x*) ... exit 78 ;; esac` per `lint-shell-trace-credential-refusal.py` Rule A), `umask 077`, refuse symlink (`[[ -L "$OUT" ]]`) or pre-existing non-empty `--out` dir, `mkdir -p "$OUT"` + `chmod 0700 "$OUT"` + portable mode check (`stat -c %a 2>/dev/null || stat -f %Lp` for Linux/macOS parity; zero GNU-only `mktemp -p`, `sed -i`, `date -d`, or `readlink -f`); unconditionally refuses any `--out` inside a git working tree **or `.git` directory** by walking up to the nearest existing ancestor, resolving via `cd -P -- "$ancestor" && pwd -P`, and checking `env -u GIT_DIR -u GIT_WORK_TREE -u GIT_CEILING_DIRECTORIES git -C "$resolved" rev-parse --git-dir >/dev/null 2>&1` **both before and after `mkdir -p`** (closing TOCTOU). Unit tests always use bare `mktemp -d` (never literal `/tmp/...` per `lint-trap-tempfile-ownership.py` Rule (e)), place the owning `EXIT` trap before sourcing helpers, and unset ambient `GH_TOKEN`/`GITHUB_TOKEN`/`DOPPLER_*` (`2026-05-04` learning).
     - In PR-A1 Phase 1 preflight, run one read-only `gh api` probe against `jikig-ai/soleur` to capture real response envelopes & 404 shapes before authoring test stubs so fakes replay real `gh` output shapes (note REST carries `.id`, never GraphQL `.databaseId`). Never embed snapshot file bodies in public issues/PR comments.
     - Raw `gh api` output goes to a `mktemp` file inside `$STAGE` (under `umask 077`, trap-cleaned) so `gh api`'s exact exit code is checked directly under `set -euo pipefail` (`rc=0; gh api ... >"$raw" 2>"$err" || rc=$?` — never piped through `| jq ... || true`).
     - **Explicit `jq` array-type unpacking (avoiding `// []` `false`-swallowing bug, `2026-11-03` learning):** Never write `map(.<key> // []) | add // []`. Unpack enveloped pages with explicit type guards: `jq -s 'map(if .<key> == null then [] elif (.<key> | type) == "array" then .<key> else error("expected array for <key>") end) | add // []'` and assert `.total_count != null and (.total_count | type) == "number"` and `length == total_count`.
     - Captures **exact 8 repo surfaces** (`REQUIRED_SURFACES=(repo rulesets environments repo-secrets repo-vars webhooks pages immutable-releases)`):
       1. `repo.json` (default branch, visibility, `allow_auto_merge`, `delete_branch_on_merge`, `allow_squash_merge`, etc. — **assert `.permissions.admin == true` at capture start**, aborting exit `2` if lacking admin scope so `404` on `pages`/`immutable-releases` is never misclassified as disabled)
       2. `rulesets.json` (bare array paginated with explicit array-type check + full detail per ruleset ID via `GET /repos/{o}/{r}/rulesets/{id}`, sorted by `name`; explicitly preserves & diffs all 3 top-level PUT payload keys `bypass_actors`, `conditions`, and `rules` per `2026-04-03` learning)
       3. `environments.json` (**enveloped object** `{"total_count", "environments"}` unpacked with explicit array-type check + non-null `length == total_count` assertion; for each env `@uri`-encoded via `jq -rn --arg e "$env" '$e | @uri'`, captures `protection_rules`, `deployment_branch_policy`, enveloped `deployment-branch-policies` (`branch_policies`), and enveloped env-secret **names only** (`secrets`, `length == total_count`) — enforces ADR-241 O0)
       4. `repo-secrets.json` (enveloped `secrets` — sorted **names only**, `length == total_count`)
       5. `repo-vars.json` (enveloped `variables` — sorted `name` + `value`, `length == total_count`)
       6. `webhooks.json` (bare array — `active`, `events`, `has_secret: (.config.secret != null and .config.secret != "")` dropping raw `config.secret`, and `config.url` sanitized strictly to `scheme://host[:port]/path` with separate portable SHA-256 hashes `userinfo_sha256`, `query_sha256`, and `fragment_sha256` via `command -v sha256sum >/dev/null && sha256sum || shasum -a 256` so userinfo passwords, query tokens, and URL fragments never land in plaintext)
       7. `pages.json` (explicit HTTP status check after `.permissions.admin == true` confirmed: `404` → `{"enabled":false}`; any `403`/`500`/network error → abort exit `2`)
       8. `immutable-releases.json` (`GET /repos/{o}/{r}/immutable-releases` — confirmed exact REST path; preserves both `enabled` and `enforced_by_owner` on `200`, records `{"enabled":false}` on `404`, aborts exit `2` on `403`/`500`)
       9. Optional `org.json` (when `--org` supplied: org security settings, `two_factor_requirement_enabled`, enveloped org secret names + visibilities with non-null `length == total_count`, counts + sorted SHA-256 hashes of canonicalized member/admin/collaborator/2FA-disabled rosters — zero raw personal logins persisted).
     - Writes `MANIFEST.json` (schema version, `surface_count: 8`, `has_org: true|false`, repo, timestamp) ONLY after every surface succeeds.
     - `diff` refuses directories missing `MANIFEST.json`, asserts `checked_surfaces == 8`, fails exit `2` if only one side has `org.json`, strips volatile fields (`created_at`, `updated_at`, numeric `id`/`node_id`, `url`/`html_url`), sorts arrays deterministically, normalizes owner strings when `--allow-owner-change old:new` is passed, and exits `0` (`PASS: empty diff across 8 repo surfaces`) or `1` (printing every drifted surface to stdout) or `2` (incomplete/invalid).
     - `assert-hardened-org --snapshot <dir> --expected-admins <csv>` shares one canonicalizer with `capture` (split CSV, trim whitespace, validate `^[A-Za-z0-9-]+$`, lowercase, deduplicate, `LC_ALL=C` sort, `\n`-join, SHA-256 hash) and exits `0` ONLY when `default_repository_permission == "none"`, `members_can_create_repositories == false`, `two_factor_requirement_enabled == true`, `two_factor_disabled_count == 0`, zero org secrets have `visibility == "all"`, and both `admin_count == expected_admin_count` AND admin roster SHA-256 hash match (zero hardcoded usernames in script source).
     - **Census safety:** Contains zero Tier-B privileged secret literal names (ADR-241 D6/D8).

2. **`plugins/soleur/scripts/plugin-version.sh` (`#13470` / PR-A2):**
   - At `compute_relation` (`plugins/soleur/scripts/plugin-version.sh:443` — the sole `curl` call site in the file):

     ```bash
     body="$(cd / 2>/dev/null; run_bounded curl -q -fsSL --proto =https --proto-redir =https --max-redirs 5 --compressed -m "$FETCH_TIMEOUT" \
       -H 'Accept: application/vnd.github+json' \
       "$COMPARE_API/$INST_COMMIT...$F_TAG?per_page=1&page=2000" 2>/dev/null)" || { REL_REASON=compare-failed; return 0; }
     ```

   - Keeps `-q` first (`curl-first-arg-is-q` L491, `iso-curl-first-arg` L776), keeps `--proto =https` and `-m "$FETCH_TIMEOUT"` as two separate tokens (`curl-https-only` L492, `cafter -m` L494/L808/L814/L823), keeps the URL last (`tail -1` L495–496), enforces HTTPS across all hops (macOS `/usr/bin/curl` and Linux `curl` both support `--proto-redir` since curl 7.19.4), caps redirects at 5, stays unauthenticated (explicitly asserting absence of `--location-trusted`), and preserves `FETCH_TIMEOUT` + `FAIL_FRESH_S=3600` (`-82800` stamp) backdated cache TTL on curl exits `47` and `1`.
   - **Closing the `plugin-version.test.sh` 301 vacuity trap (Research Insight):** Because `$STUBS/curl` (`plugins/soleur/test/plugin-version.test.sh:89-99`) does not parse flags, existing 641 cases / 319 runs are completely unaffected by adding `-L --proto-redir =https --max-redirs 5`, **but** a naive 301 test would pass vacuously even if `-L` were removed. Add an opt-in `STUB_CURL_301=1` branch inside `$STUBS/curl` that returns synthetic GitHub 301 JSON (`{"message":"Moved Permanently","url":"..."}`, exit 0 → `compare-unparseable`/`unknown`) UNLESS both `-L`/`-*L*`/`--location` AND `--proto-redir =https` appear in argv, plus explicit `check_has`/`cafter`/`check_lacks` assertions at L491–497 and `cmp_case` rows for curl exits `47` and `1`, then bump strict `MIN_CASES=641` (L1275) and `MIN_RUNS=319` (L1282) to exact post-addition totals.

3. **`apps/web-platform/infra/ci-deploy.sh` (`#13471` / PR-A3):**
   - **Mandatory Phase-0 empirical Cosign v3.1.1 stderr probe (prevents Wave 1 Cutover Sev-1):** `reusable-release.yml:952` signs images with Cosign `v3.1.1` (defaulting to OCI 1.1 `sigstore-go` bundle verification). Before locking the workflow-repo mismatch fallthrough grep in `verify_image_signature()`, run a 1-command live probe invoking the exact pinned `$COSIGN_IMAGE` (`gcr.io/projectsigstore/cosign@sha256:57c0e93a...`) against a real signed `soleur-web-platform` digest with `--certificate-github-workflow-repository="soleur-ai/soleur"` and record the exact stderr bytes (`hr-verify-repo-capability-claim-before-assert`, `2026-07-04` learning). Pin the fallthrough grep (and `ci-deploy-test-01:924` mock if needed) to the empirically verified v3.1.1 mismatch token while ensuring bare `no matching signatures` / `no signatures found` stays exact 1 attempt (`#6129`).
   - Lines `170-172`:

     ```bash
     readonly COSIGN_IDENTITY_REGEXP='^https://github\.com/(jikig-ai|soleur-ai)/soleur/\.github/workflows/reusable-release\.yml@refs/heads/main$'
     readonly COSIGN_WORKFLOW_REF="refs/heads/main"
     readonly -a COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai/soleur" "soleur-ai/soleur")
     ```

   - Inside `verify_image_signature` (`L3190-3253`):
     - Keep **exactly one** `"${verify_env[@]}" docker run` call site ending in the exact literal suffix `>/dev/null 2>"$err" 200>&-; then` (with leading space) (`ci-deploy-test-02` `T-1a-7` L1310–1315 and `Guard 2` L1382–1396). Wrap the single `if "${verify_env[@]}" docker run ...; then` inside an inner `while true; do ... done` daemon-pull retry loop nested within the outer `for _wf_repo in "${COSIGN_WORKFLOW_REPOSITORIES[@]}"; do ... done` loop.
     - Track `local _pull_retried=0 _v_ok=0 _wf_repo` across the outer loop (active `"jikig-ai/soleur"` tried first so Phase A steady-state deploys succeed on attempt 1 with zero extra `docker run`).
     - On non-zero cosign exit:
       - If stderr matches the daemon pull-error regex (`^docker: Error response from daemon: ...`): if `[[ "$_pull_retried" == "0" ]]`, set `_pull_retried=1`, log `IMAGE_VERIFY_RETRY`, `sleep 5`, and `continue` the inner retry loop once; if already retried (`_pull_retried==1`), `break 2` immediately so `$err` preserves `cosign_absent` and total attempts stay **exact 2** (`#6129`).
       - Else if whole stderr indicates an exact workflow-repository pin mismatch (`if grep -qiF '<empirically-verified-v3.1.1-token>' "$err" 2>/dev/null; then` — guarded inside `if` so `set -e` never aborts on non-match; avoids wasting a second `docker run` on `sigtag`/`sigbranch` SAN failures and avoids `tail -c 400` truncation), `break` the inner loop to advance to the next `_wf_repo`.
       - Else (`no matching signatures` without workflow-repo mismatch, `rekor`, malformed bundle, etc.), `break 2` immediately so `unsigned` stays **exact 1 attempt** (`#6129`).
     - In `ci-deploy.sh:3233-3234`, check `expected GitHub Workflow` (or verified v3.1.1 token) before `no matching signatures` so real Cosign v3.1.1 workflow-repo errors emit `wrong_identity` instead of `unsigned` in Sentry telemetry — **keeping `local result="verify_failed" tail` and `fi` at exact 2-space indent** so `ci-deploy-test-04-replica-restart-pull-policy.sh:1055` (`T-8714-2` `awk` extractor) stays intact, and adding an overlapping-token test case (`Error: no matching signatures: expected GitHub Workflow Repository not found in certificate` → `wrong_identity`).
     - Any third/foreign repo (`evil-fork/soleur`) fails both repos, returns `1` under `IMAGE_VERIFY_MODE=enforce` (or `3` under warn — never `0`), keeping `GITHUB_APP_PRIVATE_KEY` overlay and `/mnt/data/github-app-key-verified-ref` fail-closed across all 3 D10 arms.
   - Lines `4772-4775` & `4842-4856` (`ALLOWED_IMAGES`):
     - Keep `declare -A ALLOWED_IMAGES` **single-valued** (preserving `apps/web-platform/infra/web-zot-consumer-probe.test.sh` T7 `allowed_set_ok` L813–821 byte-for-byte!) and add:

       ```bash
       readonly -a ALLOWED_IMAGE_ORGS=("jikig-ai" "soleur-ai")
       ```

     - Validate `$IMAGE` against exact `"ghcr.io/${_org}/${ALLOWED_IMAGES[$COMPONENT]#ghcr.io/*/}"` for each `_org` in `"${ALLOWED_IMAGE_ORGS[@]}"` (quoted array iteration — zero `SC2086` word-splitting, zero prefix/suffix injection, safe if `ALLOWED_IMAGES` later flips to `soleur-ai`).
   - Update all sibling test/census files in PR-A3 (noting `2026-03-20` learning: never write `export PATH="$MOCK_DIR:\$PATH"` inside heredocs; use stdout trace markers):
     - `apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh` (add separate `MOCK_COSIGN_SAN_REPO` knob defaulting to `jikig-ai/soleur` at L916, independent of `MOCK_COSIGN_WF_REPO`, so `sigfork` `7.b2` keeps SAN=`jikig-ai/soleur` + `WF_REPO=evil-fork/soleur` and remains non-vacuous; derive `RepoDigests` org from `${*: -1}` at L960,962 so `soleur-ai` images resolve cleanly).
     - `apps/web-platform/infra/ci-deploy-test-02-core-deploy-canary.sh` (`T-1a-6` L1336–1341: define `COSIGN_WORKFLOW_REPOSITORIES=('jikig-ai/soleur' 'soleur-ai/soleur')` under `set -u`; verify `#6129` exact attempt counts, `T-1a-7`, and `Guard 2` remain green).
     - `apps/web-platform/infra/ci-deploy-test-04-replica-restart-pull-policy.sh` (`T-8714-2` L1055: verify 2-space-indent extraction passes and add overlapping-token `no matching signatures` + `expected GitHub Workflow` → `wrong_identity` case).
     - `apps/web-platform/infra/ci-deploy-test-06-ghcr-retirement-key-overlay.sh` (`7.b1`–`7.b4`: pin exact 2-repo `COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai/soleur" "soleur-ai/soleur")`, exact 2-org `ALLOWED_IMAGE_ORGS=("jikig-ai" "soleur-ai")` + 3rd-org append mutant, dual-org main-only `COSIGN_IDENTITY_REGEXP`, **update `7.b3` L1451–1455 `old`/`new` mutation strings from `jikig-ai` to `(jikig-ai|soleur-ai)`**, pin exact leading indentation in `7.b1`/`7.b2`/`7.b4` after adding the outer loop, add positive `soleur-ai/soleur` case with both `MOCK_COSIGN_SAN_REPO` and `MOCK_COSIGN_WF_REPO`, preserve `sigfork` RED on `evil-fork/soleur`).
     - `tests/scripts/test-infra-privileged-tier-census.sh` (`G6s` L2538–2576: directly match exact literal `readonly -a COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai/soleur" "soleur-ai/soleur")` + verify the `docker run ... verify` call sits inside `for _wf_repo in "${COSIGN_WORKFLOW_REPOSITORIES[@]}"; do ... done` **tracking `do`/`done` nesting depth** so the inner retry loop's `done` cannot falsely terminate enclosure, plus zero `_wf_repo=` assignments inside `verify_image_signature()` while allowing bare `local ... _wf_repo`, strict `refs/heads/main`, zero `refs/tags` arm; update fixture L3422–3439 + `g6s-repository-value` mutant L5010 + add 3rd-repo append mutant).

4. **`apps/web-platform/infra/cloud-init-inngest.yml` (`#13471` / PR-A3):**
   - Line `1917`: update `IDENTITY_REGEXP` default to:

     ```bash
     IDENTITY_REGEXP="$${REFRESH_IDENTITY_REGEXP:-^https://github\\.com/(jikig-ai|soleur-ai)/soleur/\\.github/workflows/build-inngest-config-bundle\\.yml@refs/heads/main$}"
     ```

   - **Exact verified non-comment compaction targets (`~132 B` net reclaimed, zero variable renames, zero LUKS lines, zero S1–S10 anchors):** Because `local.inngest_rationale_strip` (`inngest-host.tf:320`) already strips whole-line `#` comments, baseline `inngest-userdata-budget.sh` headroom is `388 B` vs `384 B` floor (4 B spare; adding `(jikig-ai|soleur-ai)` costs `+12 B` raw / `+8 B` b64gzip), and `cloud-init-user-data-size.test.ts:155-158` documents a ~32 B local-vs-CI zlib delta (`INNGEST_GZIP_BUDGET = 32_300`, current TS model `31,696 B` = `604 B` margin), apply these **4 verified safe prose trims** (all confirmed 0 repo-wide test hits via `git grep`; simulated net b64gzip delta `-132 B` → headroom **`~520 B`**, well above the `>= 448 B` target):

     | Line | Original Text | Compacted Text | Raw Δ | Cum. Net b64gzip Δ (incl. L1917 `+8 B`) |
     |---|---|---|---:|---:|
     | `L1004` | `printf '[FATAL] soleur-inngest-provision refuses to run under xtrace: every attempt pipes the zot pull token to a registry login and this journal is persistent (#8562)\n'` | `printf '[FATAL] soleur-inngest-provision: xtrace refused (#8562)\n'` | `-103 B` | `-12 B` |
     | `L1080` | `echo "[inngest] FATAL: the unit environment lacks $_missing (EnvironmentFile=/etc/default/inngest-doppler or Environment= did not deliver it)" >&2` | `echo "[inngest] FATAL: missing env $_missing" >&2` | `-97 B` | `-44 B` |
     | `L1134` | `echo "[inngest] zot login failed (the bootstrap pull will miss and end this attempt)"` | `echo "[inngest] zot login failed"` | `-52 B` | `-72 B` |
     | `L1882` | `printf '[FATAL] inngest-config-refresh refuses to run under xtrace: the pull pipes the zot token to a registry login and this journal is persistent (#7797)\n'` | `printf '[FATAL] inngest-config-refresh: xtrace refused (#7797)\n'` | `-93 B` | **`-132 B`** |

     - **Sibling-pinned DO-NOT-TOUCH lines (verified):** Never compact `L174`, `L1734`, `L2531`, `L2573–2581`, `L2618`, `L2625`, `L2717`, `L2759` (pinned verbatim by `inngest-redis-luks.test.sh`, `inngest-redis-luks-loopback.test.sh`, and `inngest-provision-rehearsal-capture.test.sh`). Optional extra safe reserve if ever needed: `L2530` (`-48 B`), `L2645` (`-40 B`), `L2655` (keeping `'is not attached'`, `-48 B`) for up to `-268 B` net. Note in `#13477` that retiring `(jikig-ai|soleur-ai)` post-soak reclaims the alternation bytes.
   - Add positive/negative `IDENTITY_REGEXP` evaluation assertions in `apps/web-platform/infra/inngest-config-refresh.test.sh` (accepting `jikig-ai/soleur` and `soleur-ai/soleur` on `refs/heads/main`; rejecting `evil-jikig-ai/soleur`, `jikig-ai-evil/soleur`, and `@refs/tags/v1.0.0`) and **bump `MIN_ASSERTIONS=163` (`L770`)** to exact post-addition count.
   - Do **not** touch `BUNDLE_REPO`, `COSIGN_IMAGE`, `IREF`, `ZIREF`, or `cloud-init-registry.yml` in Phase A.

5. **`apps/web-platform/server/` (8 files + pure leaf helper, `#13471` / PR-A3):**
   - Create `apps/web-platform/server/github/soleur-repo-owner.ts` exporting `export function getSoleurRepoOwner(): string { const raw = process.env.SOLEUR_REPO_OWNER?.trim(); return raw && raw.length > 0 ? raw : "jikig-ai"; }`. Placing this pure 4-line leaf under `server/github/` (not `server/inngest/`) is verified to pass **all 4 guards** of `execution-placement.test.ts` (`PORTABLE_SAFE_SHARED_EXPORTS`), `watchdog-dispatch-clock.test.ts:945-970` (which forbids `probe-octokit.ts` reaching `server/inngest/*`), `cron-substrate-imports.test.ts`, and leaves all 35+ `vi.mock("_cron-shared")` factories untouched. Add dedicated unit suite `apps/web-platform/test/server/github/soleur-repo-owner.test.ts` covering default, trimmed override, and whitespace-only fallback (`"   "` → `"jikig-ai"`).
   - **Uniform boot-time semantics:** Because 18–50 existing `REPO_OWNER`/`PROBE_ISSUE_OWNER` importers freeze at module load (meaning flipping `SOLEUR_REPO_OWNER` in Doppler requires a container restart anyway, matching `KB_TEMPLATE_OWNER` in `apps/web-platform/server/github-app.ts:1088-1089`), use `getSoleurRepoOwner()` consistently at module load (`export const REPO_OWNER = getSoleurRepoOwner()`, `export const PROBE_ISSUE_OWNER = getSoleurRepoOwner()`, `const REPO_OWNER = getSoleurRepoOwner()`) without inventing extra dynamic prompt builders or half-dynamic wrappers. Document the container-restart requirement in JSDoc and record post-soak retirement vs retention in `#13477`.
   - Update:
     1. `apps/web-platform/server/inngest/functions/_cron-shared.ts` (`export const REPO_OWNER = getSoleurRepoOwner();`).
     2. `apps/web-platform/server/github/probe-octokit.ts` (`export const PROBE_ISSUE_OWNER = getSoleurRepoOwner();`).
     3. `apps/web-platform/server/inngest/functions/cron-oauth-probe.ts` (L487 `const owner = getSoleurRepoOwner();`; keep L455 App-settings audit URL `https://github.com/organizations/jikig-ai/settings/apps/soleur-ai` pinned to `jikig-ai` until Wave 2 `#13474`).
     4. `apps/web-platform/server/inngest/functions/oneshot-gdpr-gate-50d-eval.ts` (L30 `const REPO_OWNER = getSoleurRepoOwner();`).
     5. `apps/web-platform/server/inngest/functions/workspace-reconcile-on-push.ts` (default fallback becomes `"jikig-ai/soleur,soleur-ai/soleur"`).
     6. `apps/web-platform/server/webhook-draft-ci-run.ts` (L63 `DRAFT_LIGHT_REPOS = new Set(["jikig-ai/soleur", "soleur-ai/soleur"])`).
     7. `apps/web-platform/server/inngest/functions/_cron-claude-eval-substrate.ts` (L492 adds `"gh api repos/soleur-ai/soleur/"` alongside `"gh api repos/jikig-ai/soleur/"`; L1548 interpolates `${REPO_OWNER}/soleur`).
     8. `apps/web-platform/server/inngest/functions/cron-roadmap-review.ts` (L127–128 interpolate `${REPO_OWNER}/soleur` directly in `ROADMAP_REVIEW_PROMPT`, verified zero conflict with `cron-roadmap-review.test.ts` `SUT_SOURCE` anchors L76–164).
   - Note: `cron-gh-pages-cert-reissue.ts:1524` (`_github-pages-challenge-${REPO_OWNER}.${APEX_NAME}`) intentionally flips with `SOLEUR_REPO_OWNER` at Wave 1; 11 non-breaking display/runbook/Actions URLs across 6 `server/inngest/functions/*.ts` files (`cron-github-app-drift-guard.ts:721,884`, `cron-kb-template-health.ts:58`, `cron-supabase-disk-io.ts:299`, `cron-oauth-probe.ts:581,662,667`, `cron-membership-health.ts:223`, `cron-cloud-task-heartbeat.ts:328,332,528`) remain GitHub 301-redirected in Wave 1 and are scoped to Wave 2 (`#13476`). Vitest tests overriding `SOLEUR_REPO_OWNER` for module-load constants use `vi.resetModules()` + dynamic `import()`.
   - Document `SOLEUR_REPO_OWNER=jikig-ai` and updated `WORKSPACE_RECONCILE_IGNORE_REPOS` default in `apps/web-platform/.env.example`.
   - **Notify-only followthrough probe (`scripts/followthroughs/soleur-repo-owner-13473.sh` + `.test.sh`):** Because `scheduled-followthrough-sweeper.yml` holds zero Doppler `soleur/prd` read credentials (and does not forward `GH_REPO`), implement a **notify-only** probe modeled on `archive-kb-staged-rename-9136.sh`:
     - Uses `set -uo pipefail` (NOT `-e`, because unguarded exit `1` = FAIL / reopen!), xtrace refusal `exit 78` immediately below `set` (Rule A), and single `EXIT` trap cleaning `target_err` and remapping any unexpected rc outside `{2, 3, 5, 78}` to `3` (never exits `0` or `1`).
     - Declares `CREDENTIAL POSTURE:` (ephemeral Actions `GITHUB_TOKEN` wired via tracker directive `secrets=GH_TOKEN`, zero Doppler/Sentry creds, zero mention of retired Sentry token names) and `RETIREMENT: #13477` (listing probe, `.test.sh`, `scripts/test-all.sh`, `scripts/suite-shard-legs.tsv` + `scripts/suite-durations.tsv`, and `git grep` re-census).
     - Self-derives active `owner/repo` from `git -C "$REPO_ROOT" remote get-url origin` (works before and after transfer), verifies `apps/web-platform/server/github/soleur-repo-owner.ts` exists, probes `#13473` state via `timeout 30 gh issue view 13473 --repo "$REPO" --json state --jq '.state'` and `soleur-ai/soleur` via `timeout 30 gh api repos/soleur-ai/soleur --jq '.full_name'` (distinguishing `404` vs error): exits `2` (`NOT YET`) while `#13473` is `OPEN` and `soleur-ai/soleur` is `404`; exits `5` (`ACTION REQUIRED`) once `#13473` is `CLOSED` or `soleur-ai/soleur` is live; exits `3` (`CANNOT ESTABLISH`) on missing token or API error.
     - Add `scripts/followthroughs/soleur-repo-owner-13473.test.sh` (asserting never-0/never-1, xtrace-first + EXIT-trap ordering, and draining stdin in failable stubs), register in `scripts/test-all.sh` + `python3 scripts/regenerate-shard-manifest.py --incremental --write`, enroll on its **own** dedicated `follow-through` issue (never `#13473`) via `soleur:ship` Phase 7 Step 3.5, and verify `bash scripts/lint-followthrough-varq-ban.sh`.

6. **`.claude/hooks/guardrails.sh` (`#13471` / PR-A3):**
   - Line `786` (verified sole `jikig-ai` hit in the file): change `"${BASH_REMATCH[1]}" != "jikig-ai"` to `"${BASH_REMATCH[1]}" != "jikig-ai" && "${BASH_REMATCH[1]}" != "soleur-ai"`.
   - Add cases in `.claude/hooks/guardrails.test.sh` verifying lowercase `soleur-ai/soleur`, mixed-case `Soleur-ai/soleur` (proving lexer lowercasing runs before comparison), and external-org exemption (`External-Org/demo`).

### Implementation Phases

#### Phase 1 (PR-A1): Snapshot/Diff Gate & Architecture Decision (`#13469` + `ADR-340`)

- Preflight: capture real read-only `gh api` response envelope & 404 shapes against `jikig-ai/soleur` before writing mock stubs.
- Write failing tests in `scripts/gh-org-transfer-snapshot.test.sh` (TDD RED; owning `EXIT` trap placed before sourcing any helper; bare `mktemp -d` with no literal `/tmp/...`; ambient `GH_TOKEN`/`GITHUB_TOKEN`/`DOPPLER_*` cleared) covering capture of all 8 repo surfaces (incl. `.permissions.admin == true` gate and 3-key `rulesets.json` parity) + optional minimized `org.json`, strict enveloped-object pagination (rejecting `false`-typed fields & `total_count` mismatch), `@uri`-encoded env names, HTTP `404` vs `403`/`500` handling, xtrace refusal `exit 78`, portable `chmod 0700` + symlink/non-empty/`rev-parse --git-dir` refusal (work-tree and `.git/`), webhook userinfo/query/fragment/`config.secret` stripping, `diff` empty-diff pass + drift detection + volatile-field normalization + symmetric `org.json` check, canonicalized `assert-hardened-org` pass/fail cases (`admin_count` + SHA-256 hash), and `^  FAIL` mutation battery.
- Implement `scripts/gh-org-transfer-snapshot.sh` to GREEN (portable across Linux/macOS).
- Register a 2-space-indented `run_suite "scripts/gh-org-transfer-snapshot" bash scripts/gh-org-transfer-snapshot.test.sh` line in `scripts/test-all.sh` (`reg_ok`/`G2-shape`, placed **before** `--enumerate` exit/drain) and run `python3 scripts/regenerate-shard-manifest.py --incremental --write`.
- Author `knowledge-base/engineering/architecture/decisions/ADR-340-soleur-ai-org-migration-dual-accept-and-redirect-invariants.md` (provisional ordinal — re-probe all `origin/*` refs before merge).
- Verify: `bash scripts/gh-org-transfer-snapshot.test.sh`, `bash scripts/test-all.sh --print-selection`, `bash scripts/test-all.sh --enumerate scripts | grep gh-org-transfer-snapshot`, `bash scripts/lint-orphan-test-suites.sh`, `bash tests/scripts/guard-vacuity-floor.test.sh`, `python3 scripts/fixture-scan.py`, `bash tests/scripts/test-infra-privileged-tier-census.sh`, `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`, and the repo `adr-ordinals` check.

#### Phase 2 (PR-A2, `semver:patch`): Standalone CLI Redirect Safety (`#13470`)

- Add opt-in `STUB_CURL_301=1` branch to `$STUBS/curl` and failing 301 redirect, HTTPS-only flag (`-q` first, `-L`, `--proto =https`, `--proto-redir =https`, `--max-redirs 5`, no `--location-trusted`), curl exit `47` (max-redirs), and curl exit `1` (unsupported protocol) tests to `plugins/soleur/test/plugin-version.test.sh` (updating exact `MIN_CASES=641` / `MIN_RUNS=319` to exact post-addition totals).
- Patch `plugins/soleur/scripts/plugin-version.sh:443` (`compute_relation`).
- Verify `bash plugins/soleur/test/plugin-version.test.sh` GREEN and merge PR-A2 immediately with `semver:patch` label so existing CLI users receive the 301-redirect fix ahead of Wave 1.

#### Phase 3 (PR-A3): Dual-Accept Infra, Web Runtime & Guardrails (`#13471`)

- **3a (`ci-deploy.sh` + sibling gates):** Run Phase-0 empirical `$COSIGN_IMAGE` (`v3.1.1`) stderr probe against a real signed `soleur-web-platform` digest with `--certificate-github-workflow-repository="soleur-ai/soleur"`; update `ci-deploy-test-01` (`MOCK_COSIGN_SAN_REPO` + dynamic `RepoDigests`), `ci-deploy-test-02` (`T-1a-6`), `ci-deploy-test-04` (`T-8714-2` overlapping-token case), `ci-deploy-test-06` (`7.b1`–`7.b4`, incl. `7.b3` literal mutation), and `tests/scripts/test-infra-privileged-tier-census.sh` (`G6s` nested `do`/`done` depth tracking + 3rd-repo mutant) RED first; implement `apps/web-platform/infra/ci-deploy.sh` (`COSIGN_IDENTITY_REGEXP`, `COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai/soleur" "soleur-ai/soleur")` loop around single `docker run` keeping `T-1a-7` suffix, `_pull_retried` + guarded `if grep -qiF ...` fallthrough, single-valued `ALLOWED_IMAGES` + `ALLOWED_IMAGE_ORGS`); verify `ci-deploy.test.sh`, `ci-deploy-wrapper.test.sh`, `web-zot-consumer-probe.test.sh`, `check-deploy-script-parity.test.sh`, and `test-infra-privileged-tier-census.sh` all GREEN.
- **3b (`cloud-init-inngest.yml`):** Add positive/negative `IDENTITY_REGEXP` evaluation tests to `inngest-config-refresh.test.sh` (bumping `MIN_ASSERTIONS=163`); update `cloud-init-inngest.yml:1917` plus the 4 verified safe non-comment prose trims (`L1004`, `L1080`, `L1134`, `L1882`); verify `bash apps/web-platform/infra/inngest-userdata-budget.sh` (`headroom >= 448 B`), `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts` (`>= 64 B` under `32_300`), and all `inngest-*.test.sh` / `cloud-init-inngest-*.test.sh` suites GREEN.
- **3c (`apps/web-platform/server/` + followthrough):** Create `apps/web-platform/server/github/soleur-repo-owner.ts` + `apps/web-platform/test/server/github/soleur-repo-owner.test.ts` + `apps/web-platform/test/server/webhook-draft-ci-run.test.ts`; update all 8 server files + `apps/web-platform/.env.example` + notify-only `scripts/followthroughs/soleur-repo-owner-13473.sh` & `.test.sh` (registered in `scripts/test-all.sh` + `regenerate-shard-manifest.py`); verify Vitest (including `execution-placement.test.ts`, `watchdog-dispatch-clock.test.ts`, `cron-substrate-imports.test.ts`, `cron-claude-eval-substrate.test.ts`, and all 8 server suites) + `cd apps/web-platform && ./node_modules/.bin/tsc --noEmit` + `bash scripts/lint-followthrough-varq-ban.sh` + `soleur:gdpr-gate` GREEN.
- **3d (`.claude/hooks/guardrails.sh`):** Add lowercase `soleur-ai`, mixed-case `Soleur-ai`, and external-org cases to `.claude/hooks/guardrails.test.sh`; update `.claude/hooks/guardrails.sh:786`; verify `bash .claude/hooks/guardrails.test.sh` GREEN.

#### Phase 4: Post-Merge Live Delivery, Org Prep & Empirical Verification (`#13469`, `#13470`, `#13471`)

1. Confirm `apply-deploy-pipeline-fix.yml` delivers `ci-deploy.sh` cleanly to both `web-1` and `web-2` (`exit_code == 0 && files_failed == 0 && files_written == files_total`).
2. After verifying `origin/main` contains PR-A3's merge SHA, `workflow-file-size.test.ts` passes, and rendered `user_data` carries the widened `IDENTITY_REGEXP`, execute `## Downtime & Cutover` (`apply-web-platform-infra.yml` with `-f apply_target=inngest-host-replace -f confirm=REPLACE-INNGEST-HOST -f reason='...'`, verify Better Stack `bootstrap-done` + valid `noop-done` JSON row, then run mandatory `#7228` `gh workflow run cutover-inngest.yml -f op=resume` + `inngest-cutover` approval, verifying `#12742` `sdk_url`, `registry_fns > 0`, and post-window webhook deliveries).
3. Execute `#13469` target org readiness via `gh api` + Playwright MCP (confirm `.mcp.json` uses `--user-data-dir`, not `--isolated`, and authenticate in the Playwright window per `2026-05-12` learning: rename `Soleur-ai` → `soleur-ai`, convert 8 non-admins to Outside Collaborators on `soleur-benchmark`, harden org settings/2FA, upgrade `soleur-ai` to GitHub Team for 2 seats = $8/mo with Code Quality OFF + cancel $10/mo Copilot + verify GitHub Customer Agreement/DPA under `Jikigai SARL`, exempt `soleur` + `soleur-marketplace` in `soleur-ai/.github/.github/workflows/org-cla-guard.yml`, publish `soleur-ai/.github/profile/README.md`, pre-install the 6 required GitHub Apps scoped to `selected` repositories where supported — dropping `entire` and `boxes-dev` — and record/probe all new `installation_id`s); verify `gh-org-transfer-snapshot.sh assert-hardened-org` passes on `soleur-ai`; capture baseline snapshots of `jikig-ai/soleur` and `jikig-ai/soleur-marketplace` (shred/delete all local snapshots immediately after Wave 1 empty-diff sign-off, hard ceiling `<= 30d`).
4. Execute `#13470` throwaway-repo 301 redirect verification across Claude Code, Codex, Devin CLI, and Devin Cloud (`git-manager.devin.ai`), inspecting actual delivered on-disk files and `git ls-remote` 301 behavior; record pass/fail evidence on `#13470` and, if any harness fails 301, publish a pre-transfer re-install notice (with direct outreach to alpha tester #1) before unblocking `#13473`.
5. Schedule `compliance-posture.md` `GitHub Inc` Vendor DPA row update (`PENDING → AUTO` + `soleur-ai` org scope, consulted with `soleur:legal:clo`) prior to Wave 1 transfer (`#13472`/`#13473`).

## Files to Create

- `scripts/gh-org-transfer-snapshot.sh` — Reusable read-only GitHub org/repo snapshot, fail-closed `--diff`, and canonicalized `assert-hardened-org` gate (`PR-A1`, `#13469`, ~340 lines)
- `scripts/gh-org-transfer-snapshot.test.sh` — Unit & `^  FAIL` mutation test suite for `gh-org-transfer-snapshot.sh` (`PR-A1`, `#13469`, ~280 lines)
- `knowledge-base/engineering/architecture/decisions/ADR-340-soleur-ai-org-migration-dual-accept-and-redirect-invariants.md` — Architecture Decision Record (provisional ordinal, `PR-A1`, ~95 lines)
- `apps/web-platform/server/github/soleur-repo-owner.ts` — Pure 4-line leaf `getSoleurRepoOwner()` helper with uniform module-load/boot-time semantics (`PR-A3`, `#13471`, ~15 lines)
- `apps/web-platform/test/server/github/soleur-repo-owner.test.ts` — Dedicated unit test covering default, trimmed override, and whitespace-only fallback (`PR-A3`, `#13471`, ~35 lines)
- `apps/web-platform/test/server/webhook-draft-ci-run.test.ts` — Unit test covering `DRAFT_LIGHT_REPOS` dual-org matching (`PR-A3`, `#13471`, ~60 lines)
- `scripts/followthroughs/soleur-repo-owner-13473.sh` — Notify-only PM-class followthrough probe (`exit 2/3/5/78`, ephemeral `GITHUB_TOKEN` via `secrets=GH_TOKEN`, zero Doppler creds) firing `ACTION REQUIRED` once `#13473` closes or `soleur-ai/soleur` goes live (`PR-A3`, ~75 lines)
- `scripts/followthroughs/soleur-repo-owner-13473.test.sh` — Unit suite pinning never-0/never-1, xtrace-first, and EXIT-trap invariants (`PR-A3`, ~90 lines)

## Files to Edit

- `scripts/test-all.sh` — Exact 2-space-indented `run_suite` registrations for `scripts/gh-org-transfer-snapshot.test.sh` (`PR-A1`, ~1 line) and `scripts/followthroughs/soleur-repo-owner-13473.test.sh` (`PR-A3`, ~1 line)
- `scripts/suite-shard-legs.tsv` & `scripts/suite-durations.tsv` — Incremental shard manifest updates generated via `python3 scripts/regenerate-shard-manifest.py --incremental --write` (`PR-A1` + `PR-A3`)
- `plugins/soleur/scripts/plugin-version.sh` — Add `-L --proto-redir =https --max-redirs 5` to `curl` in `compute_relation` (`PR-A2`, ~2 lines)
- `plugins/soleur/test/plugin-version.test.sh` — Add `STUB_CURL_301=1` non-vacuous 301 mock, HTTPS-only flag checks, curl exit `47` & exit `1` assertions; update exact `MIN_CASES=641` / `MIN_RUNS=319` (`PR-A2`, ~60 lines)
- `apps/web-platform/infra/ci-deploy.sh` — Dual-org `COSIGN_IDENTITY_REGEXP`, `COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai/soleur" "soleur-ai/soleur")` outer loop + inner `_pull_retried` retry around single `docker run` (preserving `T-1a-7` suffix), empirically verified fallthrough grep, telemetry classifier reorder (preserving `T-8714-2` 2-space indent), and `ALLOWED_IMAGE_ORGS` alongside single-valued `ALLOWED_IMAGES` (`PR-A3`, ~45 lines)
- `apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh` — Add separate `MOCK_COSIGN_SAN_REPO` knob independent of `MOCK_COSIGN_WF_REPO` (preserving non-vacuous `sigfork` `7.b2`) and dynamic `RepoDigests` org matching (`PR-A3`, ~20 lines)
- `apps/web-platform/infra/ci-deploy-test-02-core-deploy-canary.sh` — Define `COSIGN_WORKFLOW_REPOSITORIES` in `T-1a-6` harness (`PR-A3`, ~5 lines)
- `apps/web-platform/infra/ci-deploy-test-04-replica-restart-pull-policy.sh` — Add overlapping-token `no matching signatures` + `expected GitHub Workflow` → `wrong_identity` telemetry case (`PR-A3`, ~12 lines)
- `apps/web-platform/infra/ci-deploy-test-06-ghcr-retirement-key-overlay.sh` — Update `7.b1`–`7.b4` pins (incl. `7.b3` literal mutation strings and indentation) + add `soleur-ai/soleur` positive case and `ALLOWED_IMAGE_ORGS` 3rd-org mutant while preserving `sigfork` RED (`PR-A3`, ~50 lines)
- `tests/scripts/test-infra-privileged-tier-census.sh` — Update `G6s` direct literal `COSIGN_WORKFLOW_REPOSITORIES` match + nested `do`/`done` depth-tracked loop-enclosure & zero-`_wf_repo=` check, fixture, `g6s-repository-value`, and 3rd-repo append mutant (`PR-A3`, ~30 lines)
- `apps/web-platform/infra/cloud-init-inngest.yml` — Widen `IDENTITY_REGEXP` at L1917 to `(jikig-ai|soleur-ai)` + 4 verified safe non-comment prose trims (`L1004`, `L1080`, `L1134`, `L1882`) lifting `inngest-userdata-budget.sh` headroom to `~520 B` (`>= 448 B` target, zero variable renames) (`PR-A3`, ~10 lines)
- `apps/web-platform/infra/inngest-config-refresh.test.sh` — Verify rendered `IDENTITY_REGEXP` accepts both `jikig-ai/soleur` and `soleur-ai/soleur` and rejects `evil-jikig-ai/soleur`, `jikig-ai-evil/soleur`, and `@refs/tags/v1.0.0`, bumping `MIN_ASSERTIONS=163` (`PR-A3`, ~25 lines)
- `apps/web-platform/server/inngest/functions/_cron-shared.ts` — Initialize `export const REPO_OWNER = getSoleurRepoOwner();` at module load (`PR-A3`, ~3 lines)
- `apps/web-platform/server/github/probe-octokit.ts` — Initialize `export const PROBE_ISSUE_OWNER = getSoleurRepoOwner();` at module load (`PR-A3`, ~3 lines)
- `apps/web-platform/server/inngest/functions/cron-oauth-probe.ts` — Use `getSoleurRepoOwner()` at L487 `owner` (keep L455 App-settings URL on `jikig-ai` until Wave 2 `#13474`) (`PR-A3`, ~4 lines)
- `apps/web-platform/server/inngest/functions/oneshot-gdpr-gate-50d-eval.ts` — Initialize `const REPO_OWNER = getSoleurRepoOwner();` at module load (`PR-A3`, ~3 lines)
- `apps/web-platform/server/inngest/functions/workspace-reconcile-on-push.ts` — Default `WORKSPACE_RECONCILE_IGNORE_REPOS` to `"jikig-ai/soleur,soleur-ai/soleur"` (`PR-A3`, ~4 lines)
- `apps/web-platform/server/webhook-draft-ci-run.ts` — Add `"soleur-ai/soleur"` to `DRAFT_LIGHT_REPOS` (`PR-A3`, ~2 lines)
- `apps/web-platform/server/inngest/functions/_cron-claude-eval-substrate.ts` — Add `"gh api repos/soleur-ai/soleur/"` to `cron-roadmap-review` allowlist and interpolate `${REPO_OWNER}/soleur` at L1548 (`PR-A3`, ~5 lines)
- `apps/web-platform/server/inngest/functions/cron-roadmap-review.ts` — Interpolate `${REPO_OWNER}/soleur` directly in `ROADMAP_REVIEW_PROMPT` at L127–128 (`PR-A3`, ~4 lines)
- `apps/web-platform/.env.example` — Document `SOLEUR_REPO_OWNER=jikig-ai` and updated `WORKSPACE_RECONCILE_IGNORE_REPOS` default (`PR-A3`, ~5 lines)
- `apps/web-platform/test/server/inngest/cron-shared.test.ts` (and paired tests `cron-oauth-probe.test.ts`, `cron-roadmap-review.test.ts`, `oneshot-gdpr-gate-50d-eval.test.ts`, `workspace-reconcile-on-push.test.ts`, `cron-claude-eval-substrate.test.ts`, `probe-octokit-retry.test.ts`) — Unit coverage for module-load `SOLEUR_REPO_OWNER` overrides via `vi.resetModules()` + dynamic `import()` and dual-org defaults (`PR-A3`, ~70 lines)
- `.claude/hooks/guardrails.sh` — Dual-accept `jikig-ai` and `soleur-ai` as first-party orgs at L786 (`PR-A3`, ~2 lines)
- `.claude/hooks/guardrails.test.sh` — Add lowercase `soleur-ai`, mixed-case `Soleur-ai`, and external-org cases (`PR-A3`, ~25 lines)

## Open Code-Review Overlap

Checked 99 open `code-review` issues via `gh issue list --label code-review --state open --limit 200`:

- **#10243 (`review: nft comment correction on PR 8945`)** touches `apps/web-platform/infra/cloud-init-inngest.yml` → **Acknowledge:** Unrelated nft comment prose; Phase A touches only `IDENTITY_REGEXP` at L1917 + safe non-comment whitespace compaction for the 384 B floor.
- **#7942 (`Two mutation batteries in plugins/soleur/test/ are named *.mutation.sh and run in no gate`)** touches `scripts/test-all.sh` → **Acknowledge:** Unrelated mutation-battery naming; PR-A1 adds only a single `run_suite` line to `scripts/test-all.sh` to stay on the `registration-only` `--affected` fast path.

## Alternative Approaches Considered

| Alternative | Why Rejected | Tracking Issue (if deferred) |
|---|---|---|
| Pack space-separated dual-org URLs into `ALLOWED_IMAGES` | Breaks `apps/web-platform/infra/web-zot-consumer-probe.test.sh` T7 (`allowed_set_ok`) and introduces `SC2086` unquoted word-splitting. Keeping `ALLOWED_IMAGES` single-valued + `ALLOWED_IMAGE_ORGS` preserves T7 and uses quoted array iteration. | N/A |
| Relax Cosign `--certificate-github-workflow-repository` to SAN-only or flip `IMAGE_VERIFY_MODE=warn` during transfer | Rejected by ADR-241 D10: SAN-only admits branch runs calling `reusable-release.yml@main`, and warn-mode returns rc 3 which still withholds `GITHUB_APP_PRIVATE_KEY`. | N/A (rejected invariant) |
| Add a multi-repo Zot fallback loop inside `cloud-init-inngest.yml` | `inngest-userdata-budget.sh` has only 4 B spare headroom (388 B vs 384 B floor); producer-side dual-org mirroring in `build-inngest-config-bundle.yml` achieves the same property with zero host `user_data` risk. | Tracked in `#13472` |
| Edit `cloud-init-registry.yml` / `zot-registry.tf` in Phase A | `registry-host-replace-dispatch.yml` auto-replaces the live registry host (sole production pull path, ADR-169) on merge with no reviewer gate. | Tracked in `#13472` / `#13473` |
| Ship all 3 Phase A sub-issues in one monolithic 28-file PR | Couples `#13470`'s standalone `semver:patch` CLI redirect release to live `web-1`/`web-2` delivery and exceeds all three Scope Check split thresholds. Splitting into PR-A1 / PR-A2 / PR-A3 ships `#13470` immediately. | N/A (adopted split) |
| Execute Wave 1 transfer (`#13473`) or Wave 2 migrations (`#13474`–`#13477`) in Phase A | Mixes pre-transfer prep with atomic cutover and 14–30d soak retirement; violates zero-downtime staging. | Tracked in `#13472`, `#13473`, `#13474`, `#13475`, `#13476`, `#13477` |

## User-Brand Impact

*(Carried forward from `knowledge-base/project/brainstorms/2026-12-03-org-migration-soleur-ai-brainstorm.md`.)*

- **If this lands broken, the user experiences:**
  - Production deploy failure on `app.soleur.ai` or `inngest` (`IMAGE_VERIFY_MODE=enforce` rejecting new releases or withholding `GITHUB_APP_PRIVATE_KEY` overlay per ADR-241 D10, causing silent or loud downtime).
  - Broken `/soleur:version` and `SOLEUR_UPDATE_CHECK=1` update checks (and potential install/update failures on Claude Code, Codex, Devin CLI, or Devin Cloud) when GitHub serves 301 redirects for `jikig-ai/soleur`.
  - Web-platform automated Inngest probes/crons or draft-CI/push-reconcile handlers misrouting or failing once `SOLEUR_REPO_OWNER` flips at cutover.
- **If this leaks, the user's [data / workflow / money] is exposed via:**
  - Accidental widening of Cosign verification or `ALLOWED_IMAGES` allowing a foreign fork's image to receive `GITHUB_APP_PRIVATE_KEY` on `web-1`/`web-2`.
  - Unbounded or HTTP-downgraded redirect following in `plugin-version.sh` running inside untrusted user repositories.
  - Pre-transfer `soleur-ai` org misconfiguration (`default_repository_permission: read`, `visibility: all` org secrets, 4 non-2FA members) exposing private org secrets or admin access, or committing a `gh-org-transfer-snapshot.sh` snapshot containing member/webhook metadata into the public repository.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** A single broken Cosign key-overlay hand-off, leaked `GITHUB_APP_PRIVATE_KEY`, or org-secret exposure impacts production customer workspaces and Soleur's security reputation immediately rather than requiring an aggregate pattern.
- **Sign-off & Review Gates:** `requires_cpo_signoff: true` (CPO Plan-Time Sign-Off: **`APPROVED WITH CONDITIONS`** — all 4 conditions folded into this plan; `soleur:engineering:review:user-impact-reviewer` will run automatically at `soleur:review` time).
- **Sharp Edge:** A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Keep every field concrete before requesting `deepen-plan` or `soleur:work`.

## Infrastructure (IaC)

### Terraform changes

- **Phase A Terraform `.tf` edits:** None. All 3 `provider "github"` roots (`infra/github`, `apps/web-platform/infra`, `apps/web-platform/infra/git-data-root-key`) remain pinned to `owner = "jikig-ai"` until the Cutover PR (`#13472`), guaranteeing zero unintended drift or `github_repository_file.marketplace_manifest` destroy risk during Phase A. Zero mutations to `jikig-ai` Terraform-managed rulesets, environments, or files occur during `#13469`.
- **Host-consumed infra files edited in PR-A3:**
  - `apps/web-platform/infra/ci-deploy.sh` (consumed by `terraform_data.deploy_pipeline_fix` and `terraform_data.deploy_pipeline_fix_web2` in `apps/web-platform/infra/server.tf`, delivered by `.github/workflows/apply-deploy-pipeline-fix.yml`; also hashed into `local.host_scripts_content_hash` in `server.tf` for fresh web boots — any fresh `web-host-create`/`web-host-replace` after PR-A3 merges must boot a post-merge app image).
  - `apps/web-platform/infra/cloud-init-inngest.yml` (rendered by `hcloud_server.inngest` in `apps/web-platform/infra/inngest-host.tf`, pinned provider `hetznercloud/hcloud` `1.63.0`, R2 remote backend `soleur-terraform-state`, plan-time precondition `<= 32768 B` base64gzip'd `user_data` and `#cloud-config\n` prefix).
- **Sensitive variables:** Zero new `TF_VAR_*` or Terraform-minted secrets added in Phase A. Existing Tier-B delivery uses `DOPPLER_TOKEN_INFRA_PRIVILEGED` and `github-app-runtime-token: true` opt-in strictly on the 3 `G6q`-allowlisted jobs (`test-infra-privileged-tier-census.sh`).

### Apply path

- **`web-1` & `web-2` (`ci-deploy.sh`):** Automatic post-merge delivery via `.github/workflows/apply-deploy-pipeline-fix.yml` (Option (c) — existing declared hot-delivery provisioner pair; zero downtime, zero host replace). Verify delivery telemetry (`exit_code == 0 && files_failed == 0 && files_written == files_total`).
- **`soleur-inngest` (`cloud-init-inngest.yml`):** Option (b) — **immutable replace** via `.github/workflows/apply-web-platform-infra.yml` (`apply_target=inngest-host-replace`, `environment: infra-privileged`, typed `confirm=REPLACE-INNGEST-HOST`, required `-f reason=...`), targeting strictly 3 resources (`hcloud_server.inngest`, `hcloud_server_network.inngest`, `hcloud_volume_attachment.inngest_redis_luks`; `hcloud_firewall_attachment.inngest` was retired in `#8754` and `hcloud_volume.inngest_redis_luks` carries `delete_protection = true` + `prevent_destroy = true`). Preconditions enforced by workflow gates: `Public sdk_url strict-SSL preflight (#12742)`, inherited-`done` preflight (`#8252`/`#9927`), `inngest-userdata-budget.sh --cap-only`, `inngest_host_replace_gate`, and `stock_preflight_gate`. Followed by mandatory `#7228` post-replace recovery `gh workflow run cutover-inngest.yml -f op=resume` (+ `inngest-cutover` environment approval). See **`## Downtime & Cutover`** below for the full zero-downtime evaluation, measured **15–60 min + approval-latency** maintenance window, G3 `noop-done` pre-resume guard, and `stock_recovery_report` recovery matrix.
- **`soleur-registry` (`cloud-init-registry.yml`):** Untouched in Phase A (avoids un-gated auto-replace via `registry-host-replace-dispatch.yml`).
- **GitHub org preparation (`#13469`):** Executed via `gh api` and Playwright MCP (pausing only at interactive 2FA/billing/payment confirmation gates per `hr-exhaust-all-automated-options-before`).

### Network-Outage Deep-Dive (Phase 4.5 — Implicit SSH Provisioner Check)

Because PR-A3 triggers `.github/workflows/apply-deploy-pipeline-fix.yml` on merge (which executes `terraform_data.deploy_pipeline_fix_web2` via bastion-forwarded SSH alongside `terraform_data.deploy_pipeline_fix` over HTTPS `/hooks/infra-config`), Phase 4.5 applies (L3 → L7 ordering per `plugins/soleur/skills/plan/references/plan-network-outage-checklist.md`):

1. **L3 — Firewall allow-list:** Opt-out verified by architecture — `apply-deploy-pipeline-fix.yml` runs on GitHub Actions runners against the dedicated `soleur-bastion` jump host (`bastion.tf`) and `hcloud_firewall` rules managed in `apps/web-platform/infra/`; no admin workstation egress IP is involved in CI delivery (`hcloud_firewall.inngest` is bound via `firewall_ids = [hcloud_firewall.inngest.id]` at `inngest-host.tf:527` and verified by `inngest_host_replace_gate`'s `firewall_not_bound==0` invariant). If CI SSH delivery fails, inspect the workflow's bastion/firewall step logs before assuming `sshd` drift.
2. **L3 — DNS / routing:** `web-1` and `web-2` private VLAN (`10.0.1.0/24`) and public DNS (`app.soleur.ai`) are unchanged by Phase A; verified live prior to `inngest-host-replace` by `tests/scripts/lib/inngest-public-sdk-url-preflight.sh` (`#12742`).
3. **L7 — TLS / proxy layer:** Verified automatically before `inngest-host-replace` via `cloudflare-readonly.sh config-entrypoint` asserting pinned ruleset `036af6ef0b5943a2aa58fadd27a819b1` enforces host-wide `ssl: "strict"` on `app.soleur.ai` with no trailing override, and post-merge via `/api/health` HTTP 200 on `app.soleur.ai`.
4. **L7 — Application layer:** Verified zero-SSH via `apply-deploy-pipeline-fix.yml` delivery telemetry (`exit_code == 0 && files_failed == 0 && files_written == files_total`), `scripts/inngest-host-state.sh --since 30m`, and Better Stack Logs source `2457081` (`inngest-cutover-flip` / `inngest-config-refresh` JSON rows).

### Host fan-out

Per `plugins/soleur/skills/plan/references/plan-host-fanout.md`, classifying every declared `hcloud_server` in `apps/web-platform/infra/*.tf`:

| Artifact | Delivery Mechanism | `web-1` | `web-2` | `soleur-inngest` | `soleur-registry` | `soleur-git-data` | `soleur-bastion` | `grok_dogfood` |
|---|---|---|---|---|---|---|---|---|
| `apps/web-platform/infra/ci-deploy.sh` | `.github/workflows/apply-deploy-pipeline-fix.yml` | **`twin`** (`terraform_data.deploy_pipeline_fix` via `/hooks/infra-config`) | **`twin`** (`terraform_data.deploy_pipeline_fix_web2` via bastion-forwarded SSH; zero prd-credential material) | **`role-only`** (uses ADR-135 signed config refresh) | **`role-only`** (runs Zot registry) | **`role-only`** (serves bare git repos) | **`role-only`** (`bastion.tf` SSH jump host) | **`role-only`** (`grok-dogfood.tf` dogfood runner) |
| `apps/web-platform/infra/cloud-init-inngest.yml` | `apply-web-platform-infra.yml` (`inngest-host-replace`) + `cutover-inngest.yml -f op=resume` | **`role-only`** (uses `cloud-init.yml`) | **`role-only`** (uses `cloud-init.yml`) | **primary** (immutable replace delivers widened `IDENTITY_REGEXP`) | **`role-only`** (uses `cloud-init-registry.yml`) | **`role-only`** (uses `cloud-init-git-data.yml`) | **`role-only`** (`bastion.tf`) | **`role-only`** (`grok-dogfood.tf`) |

No new `terraform_data` SSH provisioner is added; `apps/web-platform/infra/web-host-provisioner-parity.test.sh` remains green.

### Distinctness / drift safeguards

- **`dev != prd` separation:** Phase A touches zero Supabase/Doppler `dev`/`prd` database URLs (`hr-dev-prd-distinct-supabase-projects` unaffected). `SOLEUR_REPO_OWNER` defaults to `"jikig-ai"` in both `dev` and `prd` until Phase B cutover (`#13473`).
- **`lifecycle.ignore_changes`:** `hcloud_server.inngest` ignores only `ssh_keys` (`inngest-host.tf:547`); merging PR-A3's `cloud-init-inngest.yml` will appear as a planned replace in `scheduled-terraform-drift.yml` until `inngest-host-replace` + `op=resume` run immediately post-merge.
- **State storage:** All 3 Terraform roots use the encrypted Cloudflare R2 remote backend (`soleur-terraform-state`, ADR-006); zero secrets are added to state in Phase A.

### Vendor-tier reality check

- **GitHub Team (`soleur-ai`):** Required before Wave 1 transfer (`#13469`) because GitHub Free caps hosted Actions at 20 concurrent jobs vs Team's 60 (causing merge-queue `checks_timed_out` ejections per ADR-032 / #8450). Converting the 8 non-admin `Soleur-ai` members to free public Outside Collaborators on `soleur-benchmark` *before* upgrading keeps Team cost at 2 seats (`deruelle` + `agafox` = $8/mo), offset by canceling GitHub Copilot ($10/mo) for net **-$2/mo** spend (verify current GitHub pricing at checkout). Confirm GitHub Code Quality remains OFF (#9730) and verify GitHub Customer Agreement/DPA incorporation under `Jikigai SARL`.
- **Hetzner Cloud:** `stock_preflight_gate` probes `GET /v1/server_types?name=<type>` (`locations[].available == true`) before `inngest-host-replace` (`hr-prod-host-config-change-immutable-redeploy`).

## Downtime & Cutover

### 1. Offline-Inducing Operation & Affected Surfaces

- **Exact operation:** `.github/workflows/apply-web-platform-infra.yml` (`inngest_host_replace` job, `apply_target=inngest-host-replace`, `confirm=REPLACE-INNGEST-HOST`, `environment: infra-privileged`, `concurrency: deploy-inngest-restart`), which replaces `hcloud_server.inngest`, `hcloud_server_network.inngest`, and `hcloud_volume_attachment.inngest_redis_luks` (3 resources; inert on PR-A3 merge until explicitly dispatched) to deliver the widened `IDENTITY_REGEXP` in `apps/web-platform/infra/cloud-init-inngest.yml`.
- **Zero-downtime surfaces (`app.soleur.ai` web tier):** `web-1` and `web-2` (`ci-deploy.sh` + Next.js app) incur **zero user-facing HTTP downtime** (PR-A3's `ci-deploy.sh` lands via `apply-deploy-pipeline-fix.yml` hot delivery; `soleur-registry` is untouched).
- **Affected surface (`soleur-inngest` background scheduler):** Background Inngest cron/reminder execution pauses from host destroy until `cutover-inngest.yml -f op=resume` completes (`#7228`). Durable Redis AOF state and armed reminders survive intact on `hcloud_volume.inngest_redis_luks` (no re-FLUSHALL), and missed cron ticks fire **exactly once** on resume (do not re-fire them). During the dark window (`sendInngestWithRetry`: 3 tries, 0.5s/1s backoff): GitHub push and Resend inbound webhooks release their dedup row and return HTTP 500 (audit & redeliver failed GitHub webhooks post-window); Stripe `invoice.payment_failed` releases its dedup row and returns 500 (Stripe auto-retries); dashboard sends return 503 `enqueue_unavailable` preserving drafts/approvals for re-click up to 23h (`#10543`); `schedule-reminder` returns 503/502.

### 2. Zero-Downtime Alternatives Evaluated

| Zero-Downtime Path | Evaluation & Structural Blocker |
|---|---|
| In-place config refresh via `inngest-config-refresh.sh` | **Blocked by ADR-135 HARD-1** (`ADR-135:99`): `inngest-config-refresh.sh` and its `IDENTITY_REGEXP` verifier are strictly outside the signed refresh-set (preventing self-modifying verifier compromise); `hr-prod-host-config-change-immutable-redeploy` mandates immutable host replace for `cloud-init-inngest.yml` edits. |
| Blue-green host cutover (boot second `soleur-inngest` before destroying old) | **Blocked by two hard constraints:** (1) OSS Inngest v1.x is a single-writer singleton against prod Postgres — running two instances concurrently double-fires every cron (**ADR-100**, `inngest-host.tf:6-9`); (2) `hcloud_volume.inngest_redis_luks` (`delete_protection = true`, `prevent_destroy = true`, `inngest-redis-luks.tf:19-26,164-201`) is the **sole copy** of the Redis AOF queue (plaintext backstop retired `#8285`) and Hetzner volumes are strictly single-attach (`hcloud_volume_attachment.inngest_redis_luks` is ForceNew on `server_id`), requiring detach before attach. |
| State-only `terraform state mv` / `ignore_changes` | **Not applicable:** `user_data` must actually execute on boot so the updated `IDENTITY_REGEXP` lands on `/usr/local/bin/inngest-config-refresh.sh`. |

### 3. Bounded Maintenance Window & Authorization

- **Measured bounded window:** **15–60 minutes + `inngest-cutover` reviewer approval latency** (verified from `knowledge-base/engineering/operations/runbooks/inngest-server.md:1831,1900-1926`: clean path 34m 49s [2.5m apply + 79s boot + ~30m approval latency]; historical incidents 59–76 min). Schedule during a low-traffic window; Better Stack `inngest_cutover_flip_silent` alerts at 15 min silence and self-clears on resume.
- **Authorization gate:** PR-A3 merge does **not** trigger host replacement. The maintenance window begins only after explicit approval of both the `inngest-host-replace` dispatch (`confirm=REPLACE-INNGEST-HOST`) and the GitHub `inngest-cutover` environment required-reviewer gate on `cutover-inngest.yml -f op=resume`.

### 4. Per-Stage Zero-SSH Verification & Recovery Matrix

1. **Stage 1 — Pre-dispatch checks (`2026-09-19` & `2026-07-16` learnings):**
   - Confirm `git fetch origin main` includes PR-A3's merge SHA, `workflow-file-size.test.ts` passes (`<= 490 KB` vs GitHub's silent 512 KB `startup_failure` cliff), `inngest-userdata-budget` CI passed on PR-A3, rendered `user_data` at `origin/main` tip contains `(jikig-ai|soleur-ai)`, and live `scripts/inngest-host-state.sh --since 30m` reports `INNGEST_CUTOVER_FLIP=done` (NEVER dispatch if `armed` or `flipping` — strands in dead-end `aborted`).
2. **Stage 2 — Immutable host replace:**
   - Dispatch `gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=inngest-host-replace -f confirm=REPLACE-INNGEST-HOST -f reason='PR-A3 widen inngest IDENTITY_REGEXP for soleur-ai org migration (#13471)'` (all built-in gates run fail-closed: `#12742` `sdk_url` strict-SSL preflight, inherited-`done` check, `inngest-userdata-budget.sh --cap-only`, `inngest_host_replace_gate`, `stock_preflight_gate`, post-apply Redis-volume-preserved check, and `#12708` 20-min liveness poll).
3. **Stage 3 — Pre-resume G3 Better Stack audibility check (`inngest-server.md:1840-1846`):**
   - Confirm the new `INNGEST_NEW_IID` reached `bootstrap-done` (NOT `bootstrap-done-DEGRADED`) **and** emitted a valid `inngest-cutover-flip` JSON `noop-done` row (`dt >= new server created` UTC). **STOP before resuming if only error text / `unexpected-exit` appears** (G3 counts error rows as audible).
4. **Stage 4 — Mandatory `#7228` resume & post-resume verification:**
   - Dispatch `gh workflow run cutover-inngest.yml -f op=resume` and approve the `inngest-cutover` environment gate (`cutover-inngest.yml` writes `INNGEST_CUTOVER_FLIP=flushed` → 30s on-host timer starts `inngest-server`, writes `done-owner`, completes to `done` with no re-FLUSHALL).
   - Verify `reason="flushed-resume-no-reflush"` → `noop-done` via `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 30m --grep inngest-cutover-flip --raw-only --limit 20`, confirm `scripts/inngest-host-state.sh --since 30m --instance-id "$INNGEST_NEW_IID"` reports `server_active=active` + `registry_fns > 0`, confirm clean `inngest-config-refresh` tick, and audit/redeliver any failed GitHub webhooks during the window.
5. **Stage 5 — Mid-flight failure & rollback decision tree (`inngest-server.md:1854-1889`):**
   - Inspect `stock_recovery_report inngest-host-replace tfplan.json --probe-state` in the failed run log **before** taking any recovery action:
     - *Aborted before destroy (budget / `#12742` / replace gate / stock gate):* host untouched → resolve root cause and re-dispatch `inngest-host-replace`.
     - *Attachment or network destroyed, server present or tainted:* re-dispatch `inngest-host-replace` (`confirm=REPLACE-INNGEST-HOST`).
     - *Server destroyed, both tokens no-op, create failed (stock race / Hetzner error):* `inngest-host-replace` rejects `server_not_replaced` → recover via `apply-web-platform-infra.yml` with `-f apply_target=inngest-host` (additive birth, re-attaches retained `hcloud_volume.inngest_redis_luks`).
     - *Server destroyed and boot-token disrupted:* run Tier-B token recovery workflow per `inngest-server.md:1869-1879`, then `-f apply_target=inngest-host`.
     - *Flag lands in `aborted`:* known dead end (G1 accepts `done` only) → halt and escalate to CTO.
     - *Emergency scheduler fallback if dedicated host is unrecoverable:* dispatch `gh workflow run cutover-inngest.yml -f op=rollback` (+ `inngest-cutover` approval) to re-enable the co-located scheduler on `web-1`.

## Observability

```yaml
liveness_signal:
  what: "web-1/web-2 deploy pipeline telemetry (apply-deploy-pipeline-fix.yml + /api/health HTTP 200) and soleur-inngest boot/config-refresh phone-home (Better Stack Logs source 2457081) + Sentry cron monitors"
  cadence: "per-deploy (web-1/web-2) / 60s config-refresh tick with 300s noop throttle (soleur-inngest)"
  alert_target: "Sentry web-platform project + Better Stack Logs/uptime + GitHub Actions failure notification"
  configured_in: ".github/workflows/apply-deploy-pipeline-fix.yml, apps/web-platform/infra/ci-deploy.sh, apps/web-platform/infra/cloud-init-inngest.yml, apps/web-platform/infra/inngest-host.tf"

error_reporting:
  destination: "Sentry web-platform via SENTRY_DSN (apps/web-platform/server/observability.ts + ci-deploy.sh cosign_verify_event) and Better Stack Logs (https://s2457081.eu-fsn-3.betterstackdata.com/ via inngest-boot-phone-home.sh)"
  fail_loud: "ci-deploy.sh exits 1 + emits structured Sentry cosign_verify_event(result=wrong_identity|unsigned|cosign_absent|verify_failed); inngest-config-refresh.sh emits VERIFY_FAIL with bounded [a-z-]{1,24} detail token to journald + Better Stack Logs via inngest-boot-phone-home.sh; gh-org-transfer-snapshot.sh exits 1/2 printing failing surface names to stdout; plugin-version.sh records structured REL_REASON=compare-failed|compare-unparseable"

failure_modes:
  - mode: "Cosign verify rejects soleur-ai/soleur or jikig-ai/soleur release image on web-1/web-2 (withholding GITHUB_APP_PRIVATE_KEY per ADR-241 D10)"
    detection: "Layer 1 (in-surface deploy probe): ci-deploy.sh cosign_verify_event emits structured Sentry event with result + ref + stderr tail and exits 1, failing web-platform-release.yml"
    alert_route: "Sentry alert + GitHub Actions release failure"
  - mode: "Inngest config-refresh rejects signed bundle after org transfer due to stale IDENTITY_REGEXP on running host"
    detection: "Layer 1 (in-surface worker probe): inngest-config-refresh.sh emits VERIFY_FAIL (detail=wrong-identity|signature) to both journald and Better Stack Logs via inngest-boot-phone-home.sh"
    alert_route: "Better Stack Logs alert/heartbeat + inngest health monitor"
  - mode: "Web-platform Inngest cron (probe-octokit, cron-oauth-probe, cron-roadmap-review, oneshot-gdpr-gate-50d-eval) targets wrong GitHub org after cutover"
    detection: "Layer 2 (cron worker telemetry): Inngest cron emits structured pino error mirrored to Sentry via reportSilentFallback + Sentry cron monitor miss/error check-in"
    alert_route: "Sentry web-platform cron monitor + GitHub failure issue"
  - mode: "gh-org-transfer-snapshot.sh encounters truncated/403 API response, failed org-hardening check, or post-transfer settings/environment drift"
    detection: "Layer 3 (CLI gate stdout): capture aborts exit 2 omitting MANIFEST.json; diff/assert-hardened-org prints offending surface + field path to stdout and exits 1 (drift/unhardened) or 2 (incomplete/vacuous)"
    alert_route: "Cutover operator terminal / CI gate halt (blocks Wave 1 completion)"
  - mode: "plugin-version.sh fails to follow GitHub Compare API 301 redirect"
    detection: "Layer 3 (CLI status output): /soleur:version prints relation=unknown (compare-failed/compare-unparseable) and plugin-version.test.sh fails in CI"
    alert_route: "CI pr-quality-guards / plugin-delivery-canary issue"

logs:
  where: "web-1/web-2 syslog via Vector -> aggregator & GitHub Actions run logs (apply-deploy-pipeline-fix.yml); soleur-inngest journald + /var/lib/inngest-config/verify.stderr (4 KiB bounded, 0600) + Better Stack Logs source 2457081; web-platform pino stdout -> Sentry"
  retention: "GitHub Actions logs 90d; Sentry events 90d; Better Stack Logs per plan retention; on-host journald/syslog rotated locally"

discoverability_test:
  command: grep -n "COSIGN_WORKFLOW_REPOSITORIES" apps/web-platform/infra/ci-deploy.sh
  expected_output: "soleur-ai/soleur"
```

## Encryption Posture

```yaml
at_rest:
  - store: "hcloud_volume.inngest_redis_luks (/mnt/data/redis — Redis AOF durable queue preserved across inngest-host-replace)"
    mechanism: "luks"
    evidence: "apps/web-platform/infra/inngest-redis-luks.tf and scripts/encryption-posture-ledger.json (guest-side LUKS unlocked via Doppler prd_inngest key; blkid TYPE guard)"
    defends_against: "Physical disk seizure or raw Hetzner volume snapshot exposing queued Inngest job payloads"
    does_not_defend: "Compromised root session on unlocked running host or stolen prd_inngest Doppler service token"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:SOLEUR_INNGEST_SERVER_PROBE verifies data_mount_devid, not crypto_LUKS (matches scripts/encryption-posture-ledger.json)"
  - store: "soleur-inngest root-disk config-refresh state (/var/lib/inngest-config)"
    mechanism: "plaintext-exception"
    evidence: "apps/web-platform/infra/cloud-init-inngest.yml (/var/lib/inngest-config/applied.version & 4 KiB 0600 verify.stderr — non-PII monotonic version/digest metadata only)"
    defends_against: "Unprivileged local processes reading verify.stderr (mode 0600, root-owned)"
    does_not_defend: "Physical root-disk seizure or Hetzner host snapshot exposing non-secret applied bundle version/digest metadata"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:ephemeral host root-disk state wiped on every inngest-host-replace"
  - store: "gh-org-transfer-snapshot.sh local snapshot output directory (chmod 0700, umask 077, outside git working tree)"
    mechanism: "plaintext-exception"
    evidence: "scripts/gh-org-transfer-snapshot.sh (chmod 0700 + umask 077; secret NAMES only, webhook queries stripped, org rosters hashed by default; shredded post-cutover <=30d)"
    defends_against: "Other local OS users reading snapshot metadata or accidental git commit into public repository"
    does_not_defend: "Compromised operator workstation account with access to operator filesystem during the active cutover window"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:ephemeral local operator CLI artifact outside hosted infrastructure"
in_transit:
  - connection: "plugin-version.sh -> api.github.com (Compare API with 301 redirect following)"
    enforced_at: "plugins/soleur/scripts/plugin-version.sh:compute_relation"
    tls: "HTTPS TLS 1.2+ (--proto =https --proto-redir =https --max-redirs 5)"
    cert_verification: "on"
    does_not_defend: "Compromised GitHub API endpoint or DNS-level availability outage"
    disclosed_as: "not-publicly-claimed"
  - connection: "gh-org-transfer-snapshot.sh -> api.github.com (via gh api)"
    enforced_at: "scripts/gh-org-transfer-snapshot.sh"
    tls: "HTTPS TLS 1.2+ (gh CLI Go net/http system root CA verification)"
    cert_verification: "on"
    does_not_defend: "Compromised operator gh OAuth token with admin:org/repo scope"
    disclosed_as: "not-publicly-claimed"
  - connection: "web-1/web-2 ci-deploy.sh & soleur-inngest -> Zot registry (10.0.1.30:5000 on Hetzner private VLAN)"
    enforced_at: "apps/web-platform/infra/ci-deploy.sh:verify_image_signature and apps/web-platform/infra/cloud-init-inngest.yml:inngest-config-refresh.sh"
    tls: "Private Hetzner VLAN HTTP with offline Cosign v3.1.1 Sigstore bundle verification + immutable @sha256 digest pin (ADR-096 / ADR-135)"
    cert_verification: "off"
    does_not_defend: "Passive traffic inspection on Hetzner private VLAN 10.0.1.0/24 exposing public container layers and cleartext HTTP Basic zot_pull_token (integrity & provenance enforced by @sha256 digest + Cosign OIDC signature)"
    disclosed_as: "not-publicly-claimed"
exception:
  justification: "Zot private-VLAN pull carries the existing accepted-risk ledger row in scripts/encryption-posture-ledger.json (ADR-096/ADR-135, unchanged by Phase A); /var/lib/inngest-config holds non-PII monotonic version metadata on ephemeral root disk; gh-org-transfer-snapshot.sh stores non-secret minimized metadata under mode 0700 and is shredded post-cutover."
  tracking_issue: "#10136"
  reevaluate_when: "Zot private-VLAN TLS review (#10136) and post-soak migration cleanup (#13477)"
  expires_on: "2027-01-31"
```

## Architecture Decision (ADR/C4)

### ADR

- **Create `knowledge-base/engineering/architecture/decisions/ADR-340-soleur-ai-org-migration-dual-accept-and-redirect-invariants.md`** in PR-A1 (provisional ordinal — verified free across all `origin/*` refs; `ADR-338` and `ADR-339` are claimed on pushed branches; `soleur:ship` re-checks `adr-ordinals` before merge and sweeps this plan + `tasks.md` if renumbered).
- **One-line decision:** Migrate `jikig-ai/soleur` and `jikig-ai/soleur-marketplace` to lowercase `soleur-ai` using a pre-staged dual-accept Cosign/OCI/runtime bridge retired after a 14–30 day soak, while keeping `Jikigai SARL` as legal controller, keeping `operator-digest`/`mu1-fixture` in `jikig-ai` (Art. 32 separation), and permanently locking `jikig-ai` alive with unclaimed repo slugs to preserve GitHub 301 redirects.

### C4 views

- **Complete `.c4` read performed:** Read all three model files (`knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `spec.c4`) and verified `bash plugins/soleur/test/c4-count-parity.test.sh` passes **13/13** (`PASS`).
- **Actor / External System / Container / Access-Relationship Enumeration:**
  - *External human actors checked:* `publicReader` (`model.c4:107`), `founder` (`model.c4:645,763`) — already modeled, unchanged in Phase A.
  - *External systems / vendors checked:* `github` (`model.c4:459`), `npmRegistry` (`model.c4:468`, cites `jikig-ai/soleur + npm-publish.yml`), `soleurMarketplace` (`model.c4:477`), `ghcr` (`model.c4:533`), `projectZot` (`model.c4:545`), `zotRegistry` (`model.c4:553`), `sigstore` (`model.c4:598`), `betterstack` (`model.c4:1106`) — all already modeled.
  - *Containers & edges checked:* `founder -> github`, `founder -> soleurMarketplace`, `soleurMarketplace -> plugin`, `github -> soleurMarketplace`, `plugin -> github`, `github -> npmRegistry`, `hetzner -> zotRegistry`, `hetzner -> sigstore`, `github -> sigstore`, `github -> ghcr`, `github -> zotRegistry`, `inngest -> ghcr`, `zotRegistry -> github`, `betterstack -> github` — all already modeled.
- **No C4 edit in Phase A:** During Phase A, `jikig-ai/soleur` remains the live repository and `npm-publish.yml` OIDC trusted publishing remains bound to `jikig-ai/soleur`, so no existing C4 node description or edge is falsified by Phase A, and `c4-count-parity.test.sh` is 13/13 green. Updating `model.c4`'s `jikig-ai/soleur` prose references (`npmRegistry` L468) + running `scripts/regenerate-c4-model.sh` flips atomically with the repo transfer in `#13472`.

### Sequencing

- `ADR-340` lands in PR-A1 (`status: active`, noting Phase A dual-accept bridge live now and target `soleur-ai` state completing across `#13472`–`#13477`).

## Guard Contract

### Guard 1 — `scripts/gh-org-transfer-snapshot.sh` Empty-Diff, O0 Environment & Org-Hardening Gate

**Property.** No post-transfer diff or org-hardening verification exits 0 unless all 8 required GitHub repository surfaces (with full pagination verified against `total_count` and ADR-241 O0 deployment-environment policies intact) or all 6 Art. 32 org-hardening invariants were captured cleanly and satisfy parity/policy.

**Assembly.** Every snapshot capture writes through `capture_surface()` into a `chmod 0700` directory outside git and emits `MANIFEST.json` only after all 8 `REQUIRED_SURFACES` succeed; `cmd_diff()` is the sole comparison chokepoint iterating `REQUIRED_SURFACES` (refusing missing `MANIFEST.json` or asymmetric `org.json`); `cmd_assert_hardened_org()` is the sole org-readiness chokepoint inspecting `org.json`.

**Anchor.** Compares two external, independently captured live API snapshots (`--before` vs `--after`); `REQUIRED_SURFACES` count (`== 8`) and `assert-hardened-org` invariant count (`== 6`) are pinned in `scripts/gh-org-transfer-snapshot.test.sh` with `^  FAIL` mutation attribution per `guard-vacuity-floor.test.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove one deployment environment's `main` branch policy or a required reviewer in `--after/environments.json`, OR drop 1 page of enveloped secrets so `length != total_count` | RED (exit 1 on drift / exit 2 on truncated pagination) |
| 2 | Empty `REQUIRED_SURFACES=()` or delete `MANIFEST.json` from `--after` (guard dispatch / vacuity check: 0 checked must NEVER exit 0) | RED (exit 2, abort on vacuous/incomplete snapshot) |
| 3 | Add a second drifted env secret or unhardened org secret (`visibility: "all"`) after a compliant first member (multi-member check) | RED (exit 1, names offending surface/secret) |
| 4 | Suite harness mutation: replace `cmd_diff` body with `exit 0` or invert exit-code check in `gh-org-transfer-snapshot.test.sh` | RED (suite prints `^  FAIL` on negative drift cases) |
| 5 | Non-canonical must-PASS input: `--after` has reordered JSON keys, remapped numeric ruleset IDs, new `updated_at` timestamps, and `soleur-ai/soleur` owner URLs with `--allow-owner-change jikig-ai:soleur-ai` | GREEN (exit 0) |

### Guard 2 — `apps/web-platform/infra/ci-deploy.sh` Dual-Org Cosign OIDC & `ALLOWED_IMAGES`/`ALLOWED_IMAGE_ORGS` Gate (with `G6s` & `7.b4` Static Pins)

**Property.** `verify_image_signature()` returns exit 0 (authorizing deploy and `GITHUB_APP_PRIVATE_KEY` overlay per ADR-241 D10) if and only if `$IMAGE` matches an exact `ALLOWED_IMAGE_ORGS` × `ALLOWED_IMAGES` pair AND Cosign v3.1.1 offline verification succeeds against `--certificate-github-workflow-ref="refs/heads/main"`, the main-only dual-org `COSIGN_IDENTITY_REGEXP`, and one exact entry of `COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai/soleur" "soleur-ai/soleur")`.

**Assembly.** Image admission flows solely through the `ALLOWED_IMAGES` + `ALLOWED_IMAGE_ORGS` check at `ci-deploy.sh:4842-4856`; signature verification flows solely through the single `docker run` inside `verify_image_signature()` at `ci-deploy.sh:3190-3253`; static enforcement flows through `tests/scripts/test-infra-privileged-tier-census.sh` (`G6s`), `apps/web-platform/infra/ci-deploy-test-06-ghcr-retirement-key-overlay.sh` (`7.b1`–`7.b4`), `apps/web-platform/infra/ci-deploy-test-02-core-deploy-canary.sh` (`#6129`/`T-1a-7`), and `apps/web-platform/infra/web-zot-consumer-probe.test.sh` (`T7`).

**Anchor.** `test-infra-privileged-tier-census.sh` (`G6s`) and `ci-deploy-test-06` independently resolve `COSIGN_WORKFLOW_REPOSITORIES` and pin exact 2-element set equality `{"jikig-ai/soleur", "soleur-ai/soleur"}` plus `refs/heads/main` against live `ci-deploy.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Sign image from `evil-fork/soleur` (`sigfork`) or pass `ghcr.io/evil-fork/soleur-web-platform` | RED (verify returns non-zero, key overlay withheld, deploy exits 1) |
| 2 | Drop `--certificate-github-workflow-ref="$COSIGN_WORKFLOW_REF"` or `--certificate-github-workflow-repository="$_wf_repo"` (or mutate `G6s` to inspect 0 verify calls) | RED (`7.b1`/`7.b2`/`G6s` fail) |
| 3 | Append a third entry `"evil-fork/soleur"` after the two compliant entries in `COSIGN_WORKFLOW_REPOSITORIES` (multi-member check) | RED (`G6s` and `7.b4` exact-set pins fail) |
| 4 | Re-add `refs/tags/v[0-9].+` to `COSIGN_IDENTITY_REGEXP` (`7.b3` / `g6s-identity-tag-arm`), OR let `unsigned` retry a second repo (`#6129`) | RED (`7.b3`, `7.b4`, `G6s`, and `assert_verify_6129` fail) |
| 5 | Non-canonical must-PASS input: deploy `ghcr.io/soleur-ai/soleur-web-platform` signed by `soleur-ai/soleur` on `refs/heads/main`, AND deploy `ghcr.io/jikig-ai/soleur-web-platform` signed by `jikig-ai/soleur` on `refs/heads/main` | GREEN (exit 0 + key overlay granted on both) |

### Guard 3 — `.claude/hooks/guardrails.sh` First-Party Org Issue-Filing Gate

**Property.** Any `gh issue create` targeting either `jikig-ai/*` or `soleur-ai/*` (any casing, or omitting `--repo`) must satisfy Soleur's `--milestone` and filing-justification gates, while only positively-identified external `owner/repo` targets are exempt.

**Assembly.** Sole external-repo exemption chokepoint is `.claude/hooks/guardrails.sh:785-788` (after lexer normalization lowercases owner); tested by `.claude/hooks/guardrails.test.sh` copying the full `.claude/hooks/` directory including `lib/`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `gh issue create --repo soleur-ai/soleur --title x --body y` or `--repo Soleur-ai/soleur` (missing `--milestone` and justification) | RED (denied by `guardrails-require-milestone`) |
| 2 | Delete the `soleur-ai` condition in `.claude/hooks/guardrails.sh:786` (dispatch/bypass check) | RED (`guardrails.test.sh` fails on the `soleur-ai` case) |
| 3 | Chained command: compliant external `gh issue create -R octocat/repo` followed by `&& gh issue create -R soleur-ai/soleur --title x` (second-member check) | RED (denied on the second filing) |
| 4 | Suite harness mutation: make hook exit non-zero without JSON output | RED (`decision_of` reports `<rc=N>`, not allow) |
| 5 | Non-canonical must-PASS input: `gh issue create --repo https://github.com/External-Org/foo --title x --body y` (URL form, mixed-case external owner) | GREEN (allowed as external repo) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief] Ready for Phase A (#13469, #13470, #13471)." | Phases 1–4, PR-A1 / PR-A2 / PR-A3 | mapped |
| 2 | "[issue #13469] Build reusable snapshot & diff script: Commit `scripts/gh-org-transfer-snapshot.sh` (read-only export of rulesets, 11 deployment environments + reviewers + branch policies + env-secret names, 30+ repo secret names, 7 vars, webhooks, Pages, `immutable-releases`, with `--diff` mode for empty-diff post-transfer verification per ADR-329)." | Phase 1 / PR-A1: `scripts/gh-org-transfer-snapshot.sh`, `scripts/gh-org-transfer-snapshot.test.sh`, `scripts/test-all.sh` | mapped |
| 3 | "[issue #13469] Rename org to lowercase: Rename GitHub org `Soleur-ai` → `soleur-ai` *before* any repo transfer or App installation... Audit & prune members... Harden org security settings... Upgrade `soleur-ai` to GitHub Team... Defuse `org-cla-guard.yml` collision... Pre-install required GitHub Apps on `soleur-ai` & record new `installation_id`s... Publish org brand profile" | Phase 4 step 3 (`gh api` + Playwright MCP + `assert-hardened-org` gate) | mapped |
| 4 | "[issue #13470] Patch `plugins/soleur/scripts/plugin-version.sh` to pass `-L` (location redirect follow) to `curl` in `compute_relation`, with a unit test in `plugins/soleur/test/plugin-version.test.sh` proving 301 redirects resolve cleanly." | Phase 2 / PR-A2: `plugins/soleur/scripts/plugin-version.sh`, `plugins/soleur/test/plugin-version.test.sh` | mapped |
| 5 | "[issue #13470] Run a live redirect test using a throwaway transferred public repo across: Claude Code, Codex, Devin CLI, Devin Cloud (`git-manager.devin.ai`) ... Record exact pass/fail evidence in this issue" | Phase 4 step 4 | mapped |
| 6 | "[issue #13471] Live web hosts (`apps/web-platform/infra/ci-deploy.sh` + tests): Widen `ALLOWED_IMAGES`... Update `verify_image_signature`... Deliver updated `ci-deploy.sh` to live `web-1` and `web-2` via `apply-deploy-pipeline-fix.yml`" | Phase 3a + Phase 4 step 1 / PR-A3: `ci-deploy.sh`, `ci-deploy-test-01/02/06`, `test-infra-privileged-tier-census.sh` | mapped |
| 7 | "[issue #13471] Inngest host (`apps/web-platform/infra/cloud-init-inngest.yml` + live host): Widen `IDENTITY_REGEXP` (`:1917`) to `^https://github\\.com/(jikig-ai\|soleur-ai)/soleur/\\.github/workflows/build-inngest-config-bundle\\.yml@refs/heads/main$` ... (following `hr-prod-host-config-change-immutable-redeploy` for live host update)." | Phase 3b + Phase 4 step 2 / PR-A3: `cloud-init-inngest.yml`, `inngest-config-refresh.test.sh`, `inngest-host-replace` + `op=resume` | mapped |
| 8 | "[issue #13471] Web-platform runtime (`apps/web-platform/server/`): Parameterize `REPO_OWNER` (`_cron-shared.ts:22`), `PROBE_ISSUE_OWNER` (`probe-octokit.ts:99`), `cron-oauth-probe.ts:455,487`, and `oneshot-gdpr-gate-50d-eval.ts:30` via `process.env.SOLEUR_REPO_OWNER ?? \"jikig-ai\"`... Dual-list `jikig-ai/soleur` + `soleur-ai/soleur` in `WORKSPACE_RECONCILE_IGNORE_REPOS` (`workspace-reconcile-on-push.ts:95`), `DRAFT_LIGHT_REPOS` (`webhook-draft-ci-run.ts:63`), `_cron-claude-eval-substrate.ts:492`... and `cron-roadmap-review.ts:127-128`." | Phase 3c / PR-A3: `soleur-repo-owner.ts` + 8 server files + paired tests + `.env.example` (with `:455` App-settings URL retained on `jikig-ai` until Wave 2 `#13474` per Research Reconciliation) | mapped |
| 9 | "[issue #13471] Local guardrail hook (`.claude/hooks/guardrails.sh:786` + `guardrails.test.sh`): Accept both `jikig-ai` and `soleur-ai` as first-party orgs during the transition window." | Phase 3d / PR-A3: `.claude/hooks/guardrails.sh`, `.claude/hooks/guardrails.test.sh` | mapped |
| 10 | "[issue #13478] Phase A #13472 (Cutover PR), Phase B #13473 (Atomic Wave 1 Transfer), Phase C #13474–#13477 (Wave 2 & Soak Retirement)" | Downstream tracking issues `#13472`–`#13477` | descoped — justification: brief explicitly scopes this plan to "Ready for Phase A (#13469, #13470, #13471)"; `#13472` is blocked on `#13469` App installation IDs, `#13473` is the atomic transfer window, and `#13474`–`#13477` are post-transfer waves already tracked as separate linked sub-issues under Epic `#13478`. |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/gh-org-transfer-snapshot.sh` + `scripts/gh-org-transfer-snapshot.test.sh` | asks 1–2 ("Commit `scripts/gh-org-transfer-snapshot.sh` ... with `--diff` mode for empty-diff post-transfer verification per ADR-329") | asked |
| `scripts/test-all.sh` + shard manifests (`suite-shard-legs.tsv`, `suite-durations.tsv`) | — | inferred — justification: `scripts/test-all.sh` `SUITE_GLOBS` covers `scripts/lib/*.test.sh`, not `scripts/*.test.sh` or `scripts/followthroughs/*.test.sh`; without an explicit `run_suite` line before `--enumerate` plus `regenerate-shard-manifest.py --incremental --write`, the new test suites never run in CI (`13469-G1`). |
| `plugins/soleur/scripts/plugin-version.sh` + `plugins/soleur/test/plugin-version.test.sh` | ask 4 ("Patch `plugins/soleur/scripts/plugin-version.sh` to pass `-L` ... with a unit test in `plugins/soleur/test/plugin-version.test.sh`") | asked |
| `apps/web-platform/infra/ci-deploy.sh` + `ci-deploy-test-01/02/04/06` | ask 6 ("Widen `ALLOWED_IMAGES` ... Update `verify_image_signature` ... All unit tests (`ci-deploy-test-*.sh` ...) pass") | asked |
| `tests/scripts/test-infra-privileged-tier-census.sh` (`G6s` update) | — | inferred — justification: `test-infra-privileged-tier-census.sh` `G6s` (L2538–2576) statically pins `COSIGN_WORKFLOW_REPOSITORY="jikig-ai/soleur"` and fails required CI if not updated in lockstep with `ci-deploy.sh` (`13471-G1`). |
| `apps/web-platform/infra/cloud-init-inngest.yml` + `inngest-config-refresh.test.sh` | ask 7 ("Widen `IDENTITY_REGEXP` (`:1917`) to `^https://github\\.com/(jikig-ai\|soleur-ai)/soleur/\\.github/workflows/build-inngest-config-bundle\\.yml@refs/heads/main$`") | asked |
| `apps/web-platform/server/github/soleur-repo-owner.ts` + `soleur-repo-owner.test.ts` | — | inferred — justification: pure leaf module under `server/github/` passes `execution-placement.test.ts` (`PORTABLE_SAFE_SHARED_EXPORTS`), `watchdog-dispatch-clock.test.ts`, and leaves 35+ non-`importOriginal` `vi.mock("_cron-shared")` factories untouched with uniform module-load semantics (`SpecFlow P0-2`). |
| 8 `apps/web-platform/server/` files + paired tests + `webhook-draft-ci-run.test.ts` | ask 8 ("Parameterize `REPO_OWNER` ... Dual-list `jikig-ai/soleur` + `soleur-ai/soleur`") | asked |
| `apps/web-platform/.env.example` + `scripts/followthroughs/soleur-repo-owner-13473.sh` & `.test.sh` | — | inferred — justification: `wg-pm-class-followthrough-for-operator-dogfood` mandates a committed followthrough probe script + test for any PR adding a new `process.env.*` read (`SOLEUR_REPO_OWNER`) without a same-PR Doppler write. |
| `.claude/hooks/guardrails.sh` + `.claude/hooks/guardrails.test.sh` | ask 9 ("Accept both `jikig-ai` and `soleur-ai` as first-party orgs during the transition window.") | asked |
| `ADR-340-soleur-ai-org-migration-dual-accept-and-redirect-invariants.md` | — | inferred — justification: `plan` Phase 2.10 (`wg-architecture-decision-is-a-plan-deliverable`) requires the ADR to ship with the first phase introducing the dual-accept architecture rather than being deferred. |

### Split Assessment

- **Subsystems touched:** 6 — `scripts`, `plugins/soleur`, `apps/web-platform`, `.claude`, `tests`, `knowledge-base`
- **Planned files:** 33 (8 created, 25 edited) | **Estimated changed lines:** ~1,220 (code + tests + ADR + shard manifests)
- **Thresholds:** `>= 4` subsystem roots OR `> 25` planned files OR `> 800` estimated lines
- **Recommendation:** `split — PR-A1 (#13469 snapshot/diff/hardening gate + ADR-340 + shard manifests, 6 files), PR-A2 (#13470 standalone semver:patch CLI redirect patch, 2 files), PR-A3 (#13471 dual-accept infra/web-platform/guardrails bridge + followthrough probe/test, 25 files)` *(adopted per CPO Plan-Time Sign-Off Condition 1)*.

## Acceptance Criteria

- [ ] **AC1 (`#13469` Snapshot, Diff & Hardening Gate — `scripts/gh-org-transfer-snapshot.sh:capture_surface,cmd_diff,cmd_assert_hardened_org`):** `capture` enforces `set -euo pipefail`, xtrace refusal (`exit 78`), `umask 077` + portable `chmod 0700` (refusing symlinks, pre-existing non-empty dirs, and git work-trees/`.git` dirs via `rev-parse --git-dir` before & after `mkdir -p`), asserts `.permissions.admin == true`, unpacks enveloped paginated responses via explicit array-type checks (zero `// []` `false`-swallowing; non-null `total_count` parity verified), preserves all 3 top-level `rulesets.json` keys (`bypass_actors`, `conditions`, `rules`), `@uri`-encodes env names, separates HTTP 404 vs 403/500 (preserving `enabled` + `enforced_by_owner` on `immutable-releases`), strips webhook userinfo/query/fragment/`config.secret`, writes minimized hashed `org.json` (zero raw logins), and writes `MANIFEST.json` only after all 8 repo surfaces succeed; `diff` enforces exact 8-surface parity with `--allow-owner-change` and volatile-field normalization; `assert-hardened-org --snapshot <dir> --expected-admins <csv>` enforces all 6 Art. 32 org invariants with canonicalized `admin_count` + SHA-256 hash match and zero hardcoded personal usernames.
- [ ] **AC2 (`#13469` Test Registration — `scripts/test-all.sh`):** `scripts/gh-org-transfer-snapshot.test.sh` (bare `mktemp -d`, no literal `/tmp/...`, ambient `GH_TOKEN`/`GITHUB_TOKEN`/`DOPPLER_*` unset) is registered via a 2-space-indented `run_suite` line before `--enumerate` in `scripts/test-all.sh` (`reg_ok`/`G2-shape` + `--print-selection` confirmed `registration-only` + `bash scripts/test-all.sh --enumerate scripts | grep gh-org-transfer-snapshot` matches + shard manifests regenerated via `regenerate-shard-manifest.py --incremental --write`) and passes unit + `^  FAIL` mutation battery, `bash scripts/lint-orphan-test-suites.sh`, `guard-vacuity-floor.test.sh`, and `fixture-scan.py`.
- [ ] **AC3 (`#13470` Standalone CLI Redirect Patch — `plugins/soleur/scripts/plugin-version.sh:compute_relation`):** `curl` keeps `-q` first and passes `-fsSL --proto =https --proto-redir =https --max-redirs 5 --compressed -m "$FETCH_TIMEOUT"`; `plugins/soleur/test/plugin-version.test.sh` adds non-vacuous `STUB_CURL_301=1` proving 301 resolution (fails without `-L` + `--proto-redir =https`), asserts absence of `--location-trusted`, covers curl exits `47` and `1`, and updates exact `MIN_CASES=641` / `MIN_RUNS=319`; ships in standalone PR-A2 with `semver:patch`.
- [ ] **AC4 (`#13471` Dual-Accept Web Host Deploy — `apps/web-platform/infra/ci-deploy.sh:verify_image_signature,ALLOWED_IMAGES,ALLOWED_IMAGE_ORGS`):** Phase-0 empirical `$COSIGN_IMAGE` (`v3.1.1`) stderr probe recorded; `verify_image_signature` keeps single `docker run` with exact `T-1a-7` suffix `>/dev/null 2>"$err" 200>&-; then` (with leading space), orders `COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai/soleur" "soleur-ai/soleur")`, preserves `#6129` exact attempt counts (`unsigned`=1, `pull_fail`=2) via inner `_pull_retried` loop + guarded `if grep -qiF ...` fallthrough, preserves `T-8714-2` 2-space indent + overlapping-token `wrong_identity` telemetry case, grants `GITHUB_APP_PRIVATE_KEY` overlay on both orgs on `refs/heads/main`, and rejects `evil-fork/soleur` (`sigfork` non-vacuous via separate `MOCK_COSIGN_SAN_REPO`) and tag refs; single-valued `ALLOWED_IMAGES` + `ALLOWED_IMAGE_ORGS` (`#ghcr.io/*/`, pinned + 3rd-org mutant in `ci-deploy-test-06`) admits exact `ghcr.io/{jikig-ai,soleur-ai}/soleur-{web-platform,inngest-bootstrap}` pairs; `ci-deploy.test.sh`, `web-zot-consumer-probe.test.sh` (T7), and `test-infra-privileged-tier-census.sh` (`G6s` nested `do`/`done` depth tracking + bare `local _wf_repo` vs `_wf_repo=` + 3rd-repo mutant) all pass.
- [ ] **AC5 (`#13471` Dual-Accept Inngest Host — `apps/web-platform/infra/cloud-init-inngest.yml:1917`):** `IDENTITY_REGEXP` accepts `(jikig-ai|soleur-ai)/soleur` on `refs/heads/main`, rejects `evil-jikig-ai/soleur`, `jikig-ai-evil/soleur`, and `@refs/tags/v1.0.0` in `inngest-config-refresh.test.sh` (bumping `MIN_ASSERTIONS=163`), 4 verified non-comment prose trims (`L1004`, `L1080`, `L1134`, `L1882`) keep BOTH `bash apps/web-platform/infra/inngest-userdata-budget.sh` (`headroom >= 448 B`, simulated `~520 B`) AND `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts` (`>= 64 B` under `INNGEST_GZIP_BUDGET = 32_300`) green without touching any sibling-pinned LUKS/provision lines, and `git diff --quiet origin/main...HEAD -- apps/web-platform/infra/cloud-init-registry.yml apps/web-platform/infra/zot-registry.tf` exits `0`.
- [ ] **AC6 (`#13471` Web-Platform Runtime Bridge — `apps/web-platform/server/github/soleur-repo-owner.ts` + 8 server files):** `getSoleurRepoOwner()` reads `SOLEUR_REPO_OWNER` (trimmed, fallback `"jikig-ai"`) uniformly at module load across `_cron-shared.ts`, `probe-octokit.ts`, `cron-oauth-probe.ts` (`:487` owner; `:455` App URL stays `jikig-ai` until Wave 2 `#13474`), `oneshot-gdpr-gate-50d-eval.ts`, and `cron-roadmap-review.ts`; `workspace-reconcile-on-push.ts`, `webhook-draft-ci-run.ts`, and `_cron-claude-eval-substrate.ts` admit both orgs; `.env.example`, `soleur-repo-owner.test.ts`, `webhook-draft-ci-run.test.ts`, and notify-only `scripts/followthroughs/soleur-repo-owner-13473.sh` & `.test.sh` (registered in `scripts/test-all.sh` + shard manifests, with `CREDENTIAL POSTURE` + `RETIREMENT: #13477` headers, passing `bash scripts/lint-followthrough-varq-ban.sh`) are committed; `cd apps/web-platform && ./node_modules/.bin/tsc --noEmit` and `./node_modules/.bin/vitest run ...` (including `execution-placement.test.ts`, `watchdog-dispatch-clock.test.ts`, `cron-substrate-imports.test.ts`, and `cron-claude-eval-substrate.test.ts`) pass.
- [ ] **AC7 (`#13471` Local Guardrails — `.claude/hooks/guardrails.sh:786`):** Lowercase `soleur-ai` and mixed-case `Soleur-ai` are gated identically to `jikig-ai` while external repos remain exempt; `.claude/hooks/guardrails.test.sh` passes.
- [ ] **AC8 (Architecture Decision Record — provisional `ADR-340`):** ADR authored at the assigned free ordinal (provisional `ADR-340`, re-derived against `origin/*` at ship if a concurrent branch claims it) documenting dual-accept invariants, Art. 32 separation, `Jikigai SARL` legal-entity boundary, pre- vs post-transfer rollback asymmetry, and permanent redirect lock; the repo's `adr-ordinals` check and `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` pass.
- [ ] **AC9 (Non-Functional & Quality Gates):** NFR-011, NFR-014, NFR-016, NFR-026, NFR-034/035/036 satisfied; `python3 scripts/lint-guard-contract.py`, `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13), `soleur:gdpr-gate` (0 Art. 9 Critical), and `soleur:review` (incl. `user-impact-reviewer`) pass on each PR before merge; PR bodies contain zero `<closing-keyword> #N` adjacencies (`2026-06-05` learning).

## Post-Merge Operational & Phase-B Unblock Gates

*(Tracked via `Ref #13469`, `Ref #13470`, `Ref #13471` — kept separate from deterministic PR `## Acceptance Criteria` per `cq-ac-must-not-depend-on-concurrent-sessions`.)*

- [ ] **OP1 (`#13471` Live Host Delivery & Doppler Override Check):** `gh run list --workflow=apply-deploy-pipeline-fix.yml --commit "$PR_A3_MERGE_SHA"` concludes `success` on both `web-1` and `web-2` (`exit_code == 0 && files_failed == 0 && files_written == files_total`); read-only Doppler `prd` check confirms `WORKSPACE_RECONCILE_IGNORE_REPOS` is either unset or updated to `"jikig-ai/soleur,soleur-ai/soleur"`; after verifying `origin/main` contains `$PR_A3_MERGE_SHA`, `workflow-file-size.test.ts` passes, rendered `user_data` has `(jikig-ai|soleur-ai)`, and `INNGEST_CUTOVER_FLIP=done`, execute `## Downtime & Cutover` (`apply-web-platform-infra.yml` `-f apply_target=inngest-host-replace -f confirm=REPLACE-INNGEST-HOST -f reason='...'`, pinned by dispatched `run_id` → verify `bootstrap-done` + valid `noop-done` JSON row → mandatory `#7228` `gh workflow run cutover-inngest.yml -f op=resume`, pinned by dispatched `run_id`, `+ inngest-cutover` approval) confirming `server_active=active`, `registry_fns > 0`, Better Stack Logs phone-home (`timestamp >= replace_dispatch_utc`), and post-window webhook delivery audit; dedicated `follow-through` issue enrolled for `scripts/followthroughs/soleur-repo-owner-13473.sh`.
- [ ] **OP2 (`#13469` Target Org Readiness & Snapshot):** Using `gh api` + Playwright MCP (verify `.mcp.json` uses `--user-data-dir`, not `--isolated`, and authenticate in the Playwright window per `2026-05-12` learning), `Soleur-ai` is renamed to `soleur-ai`, live org profile metadata updated (`name: Soleur`, `description: The Company-as-a-Service Platform`, `blog: https://soleur.ai`, `twitter_username: soleur_ai`, matching Solar Forge avatar), 8 non-admins converted to Outside Collaborators, org hardened (`gh-org-transfer-snapshot.sh assert-hardened-org --snapshot <dir> --expected-admins agafox,deruelle` exits `0`), upgraded to GitHub Team (2 seats, Code Quality OFF, Copilot canceled, GitHub Customer Agreement/DPA verified under `Jikigai SARL`), Apps pre-installed scoped to `selected` repos with `installation_id`s recorded, `org-cla-guard.yml` exempted, `profile/README.md` published (soft floors `60+ agents`/`60+ skills`, device-agnostic, capitalized `Soleur`, `"Soleur is built and operated by Jikigai."` footer, links), `compliance-posture.md` GitHub DPA update scheduled before Wave 1, and baseline snapshots captured (`<= 30d` post-cutover shred/deletion ceiling). *(Browser/billing/org-rename steps: `automation-status: UNVERIFIED — soleur:work MUST run a Playwright attempt before any operator handoff`.)*
- [ ] **OP3 (`#13470` Empirical 301 Harness Verification):** Live throwaway-repo 301 redirect verification across Claude Code, Codex, Devin CLI, and Devin Cloud (`git-manager.devin.ai`), inspecting delivered on-disk files and `git ls-remote` 301s, is recorded on `#13470` (with direct, jargon-free pre-transfer re-install notice + direct alpha tester #1 outreach before the freeze window if any harness fails 301 before unblocking `#13473`).

## Domain Review

**Domains relevant:** Engineering, Product, Legal, Operations, Marketing *(carried forward from brainstorm `2026-12-03-org-migration-soleur-ai-brainstorm.md`, plus plan-time CPO sign-off, SpecFlow Analyzer, Terraform Architect, and GDPR Gate).*

**Brainstorm-recommended specialists:** `soleur:gdpr-gate` (invoked at Phase 2.7: `brand_survival_threshold: single-user incident` + 1 canonical regulated-path match on `cron-oauth-probe.ts`).

### Engineering

**Status:** reviewed (brainstorm carry-forward + Phase 1 repo verification + SpecFlow Analyzer + Scoped Advisor Consult)
**Assessment:** Dual-accept bridge (`ci-deploy.sh` ordered 2-repo loop preserving `#6129` attempt counts + single-valued `ALLOWED_IMAGES` paired with `ALLOWED_IMAGE_ORGS` preserving `web-zot-consumer-probe.test.sh` T7, `cloud-init-inngest.yml` minimal `IDENTITY_REGEXP` + upfront non-comment compaction respecting 384 B floor, pure leaf `soleur-repo-owner.ts` preserving `PORTABLE_SAFE_SHARED_EXPORTS` and `_cron-shared` mocks, `.claude/hooks/guardrails.sh`) guarantees zero downtime while keeping `test-infra-privileged-tier-census.sh` `G6s` and `ci-deploy-test-06` `7.b4` strict. `cloud-init-registry.yml` is strictly untouched.

### Operations

**Status:** reviewed (brainstorm carry-forward + Terraform Architect Phase 2.8 audit)
**Assessment:** `scripts/gh-org-transfer-snapshot.sh` closes the ADR-329 operational verification gap (enveloped-object pagination + `total_count` parity, ADR-241 O0 environment read-back, `immutable-releases`, `assert-hardened-org`). `inngest-host-replace` targets the exact 3 active resources (`#8754`), followed by mandatory `#7228` `cutover-inngest.yml -f op=resume` and `#12742` `sdk_url` check. Member pruning before GitHub Team upgrade ($8/mo for 2 seats) + Copilot cancellation (-$10/mo) yields net -$2/mo while restoring the 60-job Actions cap (#8450).

### Legal

**Status:** reviewed (brainstorm carry-forward + Phase 2.7 GDPR Gate)
**Assessment:** **This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.** Zero `Critical` (`GDPR-Art-9`) findings. Canonical regulated-path scan matched 1 of 28 files (`apps/web-platform/server/inngest/functions/cron-oauth-probe.ts` matches `*auth*`; low-risk owner parameterization only, zero auth/session/schema changes) and zero `docs/legal/**` edits. Four `Important` GDPR findings folded into Phase A: (1) `GDPR-Art-5e` snapshot disposal ceiling (`<= 30d`) + minimized `org.json` hashes by default, (2) `GDPR-Chapter-V` verify GitHub Customer Agreement/DPA on `soleur-ai` during Team upgrade and update `compliance-posture.md` (`PENDING → AUTO` + `soleur-ai` scope) with CLO before Wave 1, (3) `GDPR-Art-32-1` `chmod 0700` + webhook query stripping + unconditional git-tree refusal, (4) `GDPR-Art-32-2` fail-closed `assert-hardened-org` gate + `selected`-repo App installation scoping. `operator-digest` and `mu1-fixture` remain in `jikig-ai` (Art. 32 separation verified).

### Marketing

**Status:** reviewed (brainstorm carry-forward)
**Assessment:** Publishing `soleur-ai/.github/profile/README.md` in `#13469` establishes the canonical org landing page ahead of Wave 1 (preserving `Jikigai SARL` legal entity vs `Soleur` product brand, avoiding calling Soleur a "plugin" in public positioning prose outside literal CLI commands); zero `soleur.ai` / Eleventy templates change in Phase A.

### Product/UX Gate

**Tier:** none *(mechanical UI-surface override checked against `plugins/soleur/skills/brainstorm/references/ui-surface-terms.md`: zero UI files in `Files to Create` or `Files to Edit`)*
**Decision:** reviewed — **CPO Plan-Time Sign-Off: `APPROVED WITH CONDITIONS` (all 4 conditions folded into plan)**
**Agents invoked:** `soleur:product:cpo`, `soleur:product:spec-flow-analyzer`
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

- **CPO (`APPROVED WITH CONDITIONS` — folded):** (1) Split `#13470` into standalone `semver:patch` PR-A2 for immediate CLI rollout ahead of Wave 1, (2) hard empirical 301 redirect gate on `#13470` across all 4 harnesses with pre-transfer re-install notice + alpha tester #1 outreach if any fails, (3) all 3 SpecFlow P0s resolved in plan before work, (4) preserve `Jikigai SARL` / `Soleur` brand boundary on public artifacts.
- **SpecFlow Analyzer (3 P0, 4 P1, 3 P2 — all folded):** P0-1 (`ci-deploy.sh` `_pull_retried` + identity-mismatch-only fallthrough + `jikig-ai/soleur` first + `ci-deploy-test-02` `T-1a-6`), P0-2 (pure leaf `server/github/soleur-repo-owner.ts` with uniform module-load semantics avoiding `PORTABLE_SAFE_SHARED_EXPORTS`, `watchdog-dispatch-clock.test.ts`, and `_cron-shared` mocks), P0-3 (upfront non-comment prose trims for 388 B / 384 B floor + `cloud-init-user-data-size.test.ts`), P1-1 (single-valued `ALLOWED_IMAGES` + `ALLOWED_IMAGE_ORGS` keeping `web-zot-consumer-probe.test.sh` T7 green), P1-2 (strict enveloped-object pagination + `total_count` + `@uri` + 404 vs 403/500 + exact 8 surfaces), P1-3 (`cron-oauth-probe.ts:455` App URL stays on `jikig-ai` until Wave 2 `#13474`), P1-4 (`G6s` direct literal match + nested `do`/`done` loop-enclosure & zero-`_wf_repo=` check + 3rd-repo mutant), P2-1/2/3 (curl exits `47`/`1`, mixed-case `Soleur-ai` guardrails test, bare `mktemp -d` + `^  FAIL` mutation compliance).

## Test Scenarios

### Acceptance Tests (RED phase targets)

- **[unit]** Given a stubbed `gh` CLI (with ambient `GH_TOKEN`/`GITHUB_TOKEN`/`DOPPLER_*` unset) returning 8 repo surfaces (including `.permissions.admin == true`, 3-key `rulesets.json`, and multi-page enveloped secrets/environments with `total_count`) for `jikig-ai/soleur` and matching normalized surfaces for `soleur-ai/soleur` (with remapped numeric ruleset IDs and new `updated_at`), when `gh-org-transfer-snapshot.sh capture` and `diff --allow-owner-change jikig-ai:soleur-ai` run, then capture writes mode `0700` dir / `0600` files + `MANIFEST.json` and `diff` exits `0` printing `PASS: empty diff across 8 repo surfaces`.
- **[unit]** Given a stubbed `org.json` with all 6 Art. 32 hardening invariants satisfied (`default_repository_permission: "none"`, `members_can_create_repositories: false`, `two_factor_requirement_enabled: true`, `two_factor_disabled_count: 0`, zero `visibility: "all"` org secrets, canonicalized admin roster `["agafox", "deruelle"]`), when `gh-org-transfer-snapshot.sh assert-hardened-org --snapshot <dir> --expected-admins "AgaFox, deruelle"` runs, then it exits `0`; violating any single invariant or count exits `1`.
- **[unit]** Given `STUB_CURL_301=1` in `plugin-version.test.sh` simulating a 301 redirect on `/repos/jikig-ai/soleur/compare/...` (returning synthetic 301 JSON unless both `-L`/`-*L*` and `--proto-redir =https` appear in argv) and asserting argv order (`-q` first, `-L`, `--proto =https`, `--proto-redir =https`, `--max-redirs 5`, no `--location-trusted`), when `compute_relation` runs, then it resolves `REL=older` / `REL=current` cleanly; on curl exit `47` or `1`, it records `REL=unknown`, `REL_REASON=compare-failed`, and backdated `FAIL_FRESH_S=3600` cache TTL.
- **[unit]** Given `ci-deploy.sh` running with `MOCK_COSIGN_IDENTITY_SIM=1` and `IMAGE_VERIFY_MODE=enforce`, when deploying `ghcr.io/soleur-ai/soleur-web-platform` signed by `soleur-ai/soleur` on `refs/heads/main`, then `verify_image_signature` returns `0` and grants `GITHUB_APP_PRIVATE_KEY` overlay; when deploying `ghcr.io/jikig-ai/soleur-web-platform` signed by `jikig-ai/soleur` on `refs/heads/main`, it succeeds on attempt 1 with `0` retries and grants overlay.
- **[unit]** Given `cloud-init-inngest.yml`'s rendered `IDENTITY_REGEXP`, when matching `build-inngest-config-bundle.yml@refs/heads/main` for both `jikig-ai/soleur` and `soleur-ai/soleur`, then both match, while `evil-jikig-ai/soleur`, `jikig-ai-evil/soleur`, and `@refs/tags/v1.0.0` fail to match; `inngest-userdata-budget.sh` exits `0` with headroom `>= 448 B` and `cloud-init-user-data-size.test.ts` passes with `>= 64 B` under `32_300`.
- **[unit]** Given `SOLEUR_REPO_OWNER=soleur-ai` loaded via `vi.resetModules()` + dynamic `import()` in Vitest, when `soleur-repo-owner.ts`, `_cron-shared`, `probe-octokit`, `cron-oauth-probe` (`owner`), `oneshot-gdpr-gate-50d-eval`, `cron-roadmap-review`, `workspace-reconcile-on-push`, `webhook-draft-ci-run`, and `_cron-claude-eval-substrate` evaluate, then all resolve or admit `soleur-ai/soleur`; when unset, all default to `jikig-ai/soleur`.
- **[unit]** Given `gh issue create --repo soleur-ai/soleur --title test --body test` or `--repo Soleur-ai/soleur` (without `--milestone`), when `.claude/hooks/guardrails.sh` evaluates the tool call, then it denies with `guardrails-require-milestone`.

### Regression Tests

- **[unit]** Given `sigfork` (`MOCK_COSIGN_WF_REPO=evil-fork/soleur`), tag ref (`refs/tags/v1.0.0`), `MOCK_COSIGN_VERIFY_FAIL=1` (`unsigned`, must run exact 1 attempt), or `MOCK_COSIGN_PULL_FAIL=once|always` (must run exact 2 attempts), when `ci-deploy.test.sh` (`ci-deploy-test-02` `#6129` + `ci-deploy-test-04` `T-8714-2` + `ci-deploy-test-06` `7.b1`–`7.b4`), `web-zot-consumer-probe.test.sh` (T7), and `test-infra-privileged-tier-census.sh` (`G6s` + 3rd-repo append mutant) run, then all pass with every negative mutant RED.
- **[unit]** Given a snapshot `--after` missing a Tier-B environment's `main` deployment-branch policy or one required reviewer (ADR-241 O0), a `false`-typed enveloped field, or a stubbed API returning fewer enveloped items than `total_count`, when `gh-org-transfer-snapshot.sh` runs, then `diff` exits `1` naming `environments` and `capture` exits `2` omitting `MANIFEST.json`.
- **[unit]** Given a snapshot `--out` path inside the git working tree, inside `.git/`, pointing to a symlink, or pointing to a pre-existing non-empty directory, when `gh-org-transfer-snapshot.sh capture` runs, then it exits `2` without writing any file.

### Edge Cases

- **[unit]** Given `SOLEUR_REPO_OWNER="   "` (whitespace-only env var), when `getSoleurRepoOwner()` evaluates in `soleur-repo-owner.test.ts`, then it falls back safely to `"jikig-ai"`.
- **[unit]** Given a `404` from `GET /repos/{o}/{r}/pages` (after `.permissions.admin == true` verified), `gh-org-transfer-snapshot.sh capture` records `{"enabled":false}` cleanly; given `.permissions.admin != true` or `403`/`500` on `pages`, `rulesets`, or `environments`, it aborts exit `2` omitting `MANIFEST.json`.
- **[unit]** Given a webhook URL with userinfo, query parameters, fragment, and secret (`https://user:pass@example.test/hook?token=secret123#frag`), `gh-org-transfer-snapshot.sh capture` persists only `https://example.test/hook` plus `userinfo_sha256`, `query_sha256`, `fragment_sha256`, and `has_secret: true` (zero plaintext credentials on disk).
- **[unit]** Given `gh issue create --repo https://github.com/External-Org/demo --title x --body y`, `.claude/hooks/guardrails.sh` allows the external filing.

### Integration Verification (for `soleur:qa` & Post-Merge)

- **Local suite verification:**
  - PR-A1: `bash scripts/gh-org-transfer-snapshot.test.sh && bash scripts/test-all.sh --print-selection && bash scripts/test-all.sh --enumerate scripts | grep gh-org-transfer-snapshot && bash scripts/lint-orphan-test-suites.sh && bash tests/scripts/guard-vacuity-floor.test.sh && python3 scripts/fixture-scan.py && bash tests/scripts/test-infra-privileged-tier-census.sh && python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`
  - PR-A2: `bash plugins/soleur/test/plugin-version.test.sh`
  - PR-A3: `bash apps/web-platform/infra/ci-deploy.test.sh && bash apps/web-platform/infra/ci-deploy-wrapper.test.sh && bash apps/web-platform/infra/web-zot-consumer-probe.test.sh && bash scripts/check-deploy-script-parity.test.sh && bash tests/scripts/test-infra-privileged-tier-census.sh && bash apps/web-platform/infra/inngest-userdata-budget.sh && bun test plugins/soleur/test/cloud-init-user-data-size.test.ts && bash apps/web-platform/infra/inngest-config-refresh.test.sh && bash .claude/hooks/guardrails.test.sh && bash scripts/followthroughs/soleur-repo-owner-13473.test.sh && bash scripts/lint-followthrough-varq-ban.sh && (cd apps/web-platform && ./node_modules/.bin/tsc --noEmit && ./node_modules/.bin/vitest run test/server/github/soleur-repo-owner.test.ts test/server/webhook-draft-ci-run.test.ts test/server/inngest/execution-placement.test.ts test/server/inngest/watchdog-dispatch-clock.test.ts test/server/cron-substrate-imports.test.ts test/server/inngest/cron-claude-eval-substrate.test.ts test/server/inngest/cron-shared.test.ts test/server/inngest/cron-oauth-probe.test.ts test/server/inngest/cron-roadmap-review.test.ts test/server/inngest/oneshot-gdpr-gate-50d-eval.test.ts test/server/inngest/workspace-reconcile-on-push.test.ts test/server/github/probe-octokit-retry.test.ts)`
- **Post-merge delivery & live verification (`#13469`, `#13470`, `#13471`):**
  - `gh run list --workflow=apply-deploy-pipeline-fix.yml --commit "$PR_A3_MERGE_SHA"` → `conclusion=success` on both `web-1` and `web-2`.
  - Dispatched `inngest-host-replace` run ID + G3 `noop-done` JSON row verification + `cutover-inngest.yml -f op=resume` run ID complete green with `server_active=active`, `registry_fns > 0`, and Better Stack Logs (`s2457081.eu-fsn-3.betterstackdata.com`) phone-home (`timestamp >= replace_dispatch_utc`).
  - `bash scripts/gh-org-transfer-snapshot.sh capture --repo jikig-ai/soleur --org jikig-ai --out "$(mktemp -d)"` → exits `0` with `MANIFEST.json` and mode `0700`/`0600`; `assert-hardened-org` passes on `soleur-ai`.
  - Throwaway public repo transfer test across Claude Code, Codex, Devin CLI, and Devin Cloud (`git-manager.devin.ai`), confirming delivered on-disk files and `git ls-remote` 301s, recorded on `#13470`.

## Dependencies & Risks

- **Downstream Dependency Chain:** `#13472` (Cutover PR) is blocked on `#13469` (new `soleur-ai` GitHub App `installation_id`s). `#13473` (Atomic Wave 1 Transfer) is blocked on `#13469`, `#13470`, `#13471`, and `#13472`. `#13474`–`#13477` execute post-transfer.
- **Risk 1 — `cloud-init-inngest.yml` 384 B `user_data` floor & ~32 B CI zlib delta:** Only 4 B spare headroom exists locally (388 B vs 384 B floor), comments are already stripped, and CI zlib measures ~32 B higher. Mitigated by applying the 4 verified safe non-comment prose trims (`L1004`, `L1080`, `L1134`, `L1882`, reclaiming `~132 B` net → headroom `~520 B`, zero variable renames, zero LUKS/S1–S10 anchors touched) and gating on both `inngest-userdata-budget.sh` and `cloud-init-user-data-size.test.ts`.
- **Risk 2 — `inngest-host-replace` `#7228` `done-owner` lock, 15–60 min window & Hetzner stock:** If `stock_preflight_gate` aborts, live `soleur-inngest` stays up with zero outage, **but `#13473` remains hard-blocked** because `IDENTITY_REGEXP` is stale. Mitigated by executing the full `## Downtime & Cutover` checklist: verify `origin/main` tip + `workflow-file-size.test.ts` + `INNGEST_CUTOVER_FLIP=done`, confirm Better Stack `bootstrap-done` + valid `noop-done` JSON row before dispatching `cutover-inngest.yml -f op=resume`, and follow the `stock_recovery_report` / `op=rollback` tree on any mid-flight failure.
- **Risk 3 — Post-transfer rollback asymmetry (ADR-329) & Cosign v3.1.1 bundle stderr phrasing:** Before Wave 1 transfer (`#13473`), PR-A3 is cleanly revertible. **After Wave 1 transfer (`#13473`), reverting PR-A3 is a Sev-1 outage** (`apply-deploy-pipeline-fix.yml` would push single-org `jikig-ai/soleur` `ci-deploy.sh` back to `web-1`/`web-2`, breaking deploys and withholding `GITHUB_APP_PRIVATE_KEY`). Fix forward only after transfer; documented in `ADR-340`. Additionally, a Phase-0 empirical `$COSIGN_IMAGE` (`v3.1.1`) probe against a real signed `soleur-web-platform` digest verifies the exact OCI 1.1 `sigstore-go` workflow-repo mismatch stderr before locking the loop fallthrough predicate.
- **Risk 4 — Devin Cloud (`git-manager.devin.ai`) 301 redirect behavior unknown:** Mitigated by empirical throwaway-repo testing in `#13470` prior to Wave 1 freeze; if any harness rejects 301s, publish a concrete pre-transfer re-install notice (including direct outreach to alpha tester #1) before unblocking `#13473`.
- **Risk 5 — `GitHub Inc` Vendor DPA row (`compliance-posture.md`):** Currently `PENDING` and scoped to `jikig-ai`. Mitigated by verifying GitHub Customer Agreement/DPA under `Jikigai SARL` on `soleur-ai` during Team upgrade (`#13469`) and updating `compliance-posture.md` with CLO before Wave 1 (`#13472`/`#13473`).

### Precedent-Diff Gate (Phase 4.4)

| Planned Pattern | Repo Precedent | Key Delta / Required Guardrail |
|---|---|---|
| `scripts/gh-org-transfer-snapshot.sh` CLI + tempfiles + test registration | `bin/snapshot-github-app.sh` (`set -euo pipefail`, env-only, GNU `base64 -w 0`) & `scripts/audit-ruleset-bypass.sh` (`set -uo pipefail`, file-operand `curl -o` + `jq -e`, single `EXIT` trap) | Uses `set -euo pipefail` + **Rule A xtrace refusal (`exit 78`)** directly below `set`, bare `mktemp -d` (no literal `/tmp/...` per `lint-trap-tempfile-ownership.py` Rule (e)), portable Linux/macOS `stat`/`pwd -P`/`shasum`, explicit `run_suite` before `--enumerate` in `scripts/test-all.sh` + `regenerate-shard-manifest.py --incremental --write`. |
| `scripts/followthroughs/soleur-repo-owner-13473.sh` notify-only probe | `scripts/followthroughs/archive-kb-staged-rename-9136.sh` (`set -uo pipefail`, xtrace refusal first, rc-remapping `EXIT` trap) | Matches notify-only `{2, 3, 5, 78}` contract (never `0`/`1`), `secrets=GH_TOKEN` (ephemeral Actions `GITHUB_TOKEN`, zero Doppler/Sentry creds), derives repo from `git remote get-url origin` (`GH_REPO` is not forwarded), zero `${VAR:?}`, paired `.test.sh` + shard manifest regeneration. |
| `ci-deploy.sh` dual-org Cosign loop + `G6s` census | `apps/web-platform/infra/ci-deploy.sh:3190-3253` & `tests/scripts/test-infra-privileged-tier-census.sh:2538-2576` | Preserves single `docker run` with exact `T-1a-7` suffix, `T-8714-2` 2-space indent, `#6129` exact attempt counts via inner retry loop, and upgrades `G6s` with `do`/`done` nesting-depth tracking + bare `local _wf_repo` vs `_wf_repo=` check. |

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues & PR:** Verified via `gh issue view` and `gh pr view` on 2026-12-03: Epic `#13478` and all 9 sub-issues (`#13469`–`#13477`) are `OPEN` with zero closing PRs. Draft PR `#13468` (`WIP: feat-org-migration-soleur-ai`, head SHA `ea7f2215a6`) is `OPEN` on branch `feat-org-migration-soleur-ai` in worktree `.worktrees/feat-org-migration-soleur-ai/`.
- **Collision pre-check:** `collision-precheck.sh` returned `prs=none` (no conflicting open PRs) and `foreign=1902869,1902876` (two `test-all.sh` processes in `/tmp/claude-1000/s/114538270126/scratchpad/selsnap/b`, an unrelated worktree test run).
- **Cited file paths:** Verified against `origin/main` (`bb03ea88ad`). Seven of the eight server paths cited in `#13471` live in nested subdirectories (`apps/web-platform/server/inngest/functions/*` and `apps/web-platform/server/github/probe-octokit.ts`), not directly under `apps/web-platform/server/`. Reconciled in `## Research Reconciliation — Spec vs. Codebase`.
- **ADR corpus:** Checked `knowledge-base/engineering/architecture/decisions/` across `origin/main` (highest `ADR-337`) and all `origin/*` refs (`ADR-338` and `ADR-339` claimed on pushed branches; next provisional free ordinal `ADR-340`). Key governing ADRs: `ADR-135` (inngest signed config refresh, HARD-1 bootstrap paradox), `ADR-169` (Zot as sole pull path; independence & non-vacuity floors), `ADR-182` (keyless plugin manifests; `github_repository_file.marketplace_manifest` has no `keep_on_destroy`), `ADR-241` (D10 exact-string Cosign repository pin gating `GITHUB_APP_PRIVATE_KEY` overlay; O0 live environment read-back; Tier-B census `G6s`), `ADR-329` (Cloudflare account migration guardrails: read-only snapshot, empty-diff gate, pre-staged target credentials, fix-forward discipline). No rejected ADR alternative is revived.
- **Vocabulary (`knowledge-base/project/glossary.md`):** Uses canonical senses for *lane*, *shard*, *soak*, *ratchet*, and *WORM* (no bare ambiguous *register* or *shard*-as-work-slice).
- **Functional overlap (Phase 1.5b):** Checked `bin/snapshot-github-app.sh` (only snapshots `GET /app` App metadata via JWT) and external CLI tooling (`gh gei`, `reposets`, `safe-settings`). None provides a zero-dependency, read-only, mode-0700 snapshot + empty-diff + org-hardening gate covering Soleur's ADR-241 O0 deployment-environment policies, 3 rulesets, secret/var names, webhooks, Pages, and `immutable-releases`.

### Property List & Cut List (Phase 0.6b)

**Discrete Properties Required:**

1. **P1 (Pre-transfer org/repo snapshot, empty-diff & org-hardening verification):** Read-only capture of source repo rulesets, deployment environments (branch policies + reviewers + env-secret names per ADR-241 O0), repo secret names, variables, webhooks, Pages, and `immutable-releases`, with fail-closed `diff` and `assert-hardened-org` gates.
2. **P2 (Plugin redirect continuity):** `plugins/soleur/scripts/plugin-version.sh` resolves Compare API 301 redirects safely (HTTPS-only, bounded redirects, `-q` first) and empirical 301 behavior across Claude Code, Codex, Devin CLI, and Devin Cloud is verified before transfer.
3. **P3 (Live web-host dual-org Cosign & image allowlist):** `apps/web-platform/infra/ci-deploy.sh` accepts both `jikig-ai/soleur` and `soleur-ai/soleur` images and OIDC signatures in `IMAGE_VERIFY_MODE=enforce` while keeping `--certificate-github-workflow-ref=refs/heads/main` strict, rejecting foreign forks (`evil-fork/soleur`), preserving `#6129`/`T-1a-7`/`T7`/`G6s` invariants, and delivering `GITHUB_APP_PRIVATE_KEY` on both orgs across `web-1` and `web-2`.
4. **P4 (Dedicated inngest-host dual-org bundle verification):** `apps/web-platform/infra/cloud-init-inngest.yml` widens `IDENTITY_REGEXP` to `(jikig-ai|soleur-ai)` while reclaiming `>= 64 B` headroom (`>= 448 B` above the 32,768 B cap and `>= 64 B` under `INNGEST_GZIP_BUDGET = 32_300`) and without touching `cloud-init-registry.yml`.
5. **P5 (Web-platform runtime dual-org readiness):** All 8 runtime `jikig-ai` call sites under `apps/web-platform/server/` support uniform module-load flipping via `SOLEUR_REPO_OWNER=soleur-ai` at cutover and dual-listing both orgs for push-reconcile ignore, draft-CI light path, and roadmap-review allowlist (passing `execution-placement.test.ts`, `watchdog-dispatch-clock.test.ts`, and all 35+ `_cron-shared` mocks).
6. **P6 (Local guardrail dual-org recognition):** `.claude/hooks/guardrails.sh` treats both `jikig-ai` and `soleur-ai` (any casing) as first-party orgs.
7. **P7 (Recorded architectural decision):** `ADR-340` (provisional) records the org-migration invariants, dual-accept soak window, and permanent redirect lock alongside PR-A1 (per `wg-architecture-decision-is-a-plan-deliverable`).

**Cut List (Mechanisms Removed Before Research/Design):**

- **Multi-repo Zot pull loop inside `cloud-init-inngest.yml`** → *Property P4* → Cut because `inngest-userdata-budget.sh` reports only 388 B headroom against a 384 B floor (4 B spare); dual-org Zot mirroring is handled cleanly on the CI producer side (`build-inngest-config-bundle.yml`) in `#13472`.
- **Space-separated multi-org strings inside `ALLOWED_IMAGES`** → *Property P3* → Cut because `web-zot-consumer-probe.test.sh` T7 parses single-value `ALLOWED_IMAGES` and unquoted word-splitting trips `SC2086`; replaced by `ALLOWED_IMAGE_ORGS` paired with single-valued `ALLOWED_IMAGES`.
- **Editing `apps/web-platform/server/github-app.ts` (`KB_TEMPLATE_OWNER`)** → *Property P5* → Already parameterized via `process.env.KB_TEMPLATE_OWNER ?? "jikig-ai"` at line 1089.
- **Editing `apps/web-platform/infra/cloud-init-registry.yml` or `zot-registry.tf` in Phase A** → *Property P3/P4* → Explicitly cut because `registry-host-replace-dispatch.yml` auto-replaces the live registry host (sole production pull path per ADR-169) on merge with zero reviewer gate (`2026-11-08` learning).
- **Relaxing Cosign `--certificate-github-workflow-repository` or switching to `IMAGE_VERIFY_MODE=warn`** → *Property P3* → Rejected by ADR-241 D10.

### Relevant Codebase Anchors & Sibling Pins

- `plugins/soleur/scripts/plugin-version.sh:57-58,427-458` + `plugins/soleur/test/plugin-version.test.sh:490-497,1275,1282` (`curl-first-arg-is-q`, exact `MIN_CASES=641`, `MIN_RUNS=319`).
- `apps/web-platform/infra/ci-deploy.sh:170-172,2997,3190-3253,4772-4860` + 4 sibling gates: `ci-deploy-test-01-bootstrap-and-mocks.sh`, `ci-deploy-test-02-core-deploy-canary.sh` (`T-1a-6`, `T-1a-7`, `assert_verify_6129`), `ci-deploy-test-06-ghcr-retirement-key-overlay.sh` (`7.b1`–`7.b4`, `sigfork`), `web-zot-consumer-probe.test.sh` (`T7`), and `tests/scripts/test-infra-privileged-tier-census.sh` (`G6s` L2533–2567, fixture L3424–3431, mutant L5010).
- `apps/web-platform/infra/cloud-init-inngest.yml:1915-1917,2083,2148-2160` + `apps/web-platform/infra/inngest-host.tf:368-607` + `apps/web-platform/infra/inngest-userdata-budget.sh` (32,380 B / 32,768 B = 388 B headroom vs 384 B floor) + `plugins/soleur/test/cloud-init-user-data-size.test.ts` + `apps/web-platform/infra/inngest-config-refresh.test.sh`.
- 8 files under `apps/web-platform/server/` + `execution-placement.test.ts` (`PORTABLE_SAFE_SHARED_EXPORTS`) + `cron-substrate-imports.test.ts` + 35+ `_cron-shared` test mocks.
- `.claude/hooks/guardrails.sh:785-788` + `.claude/hooks/guardrails.test.sh`.
- `scripts/test-all.sh:96-109` (`SUITE_GLOBS` excludes `scripts/*.test.sh`).

### Institutional Learnings & External Research

- **Cloudflare outage post-mortem (`2026-11-18`) & ADR-329:** Pre-stage target credentials and verify read-only before transfer; org-scoped resources never transfer automatically; snapshot both org and repo surfaces mode-0700/0600 outside the repo and enforce an empty-diff gate; fix forward rather than blind-reverting.
- **GitHub transfer API & redirect semantics (external research):** Cross-org transfers preserve git history, issues, PRs, releases, and permanent web/git/API 301 redirects (provided the old org stays alive and repo slugs stay unclaimed), but drop repository/environment secrets and can invalidate org-bound ruleset bypass actors and App installations.
- **ADR-241 D10 & O0:** Cosign `--certificate-github-workflow-repository` is exact-match; all 3 key hand-off arms must remain aligned; O0 live read-back of Tier-B deployment environments is mandatory before any secret re-seeding.
- **ADR-135 HARD-1, `#7228`, `#8754`, `#12742`, & `2026-07-07-immutable-redeploy.md`:** `inngest-config-refresh.sh` cannot update its own `IDENTITY_REGEXP`; delivery requires immutable `inngest-host-replace` (3-resource target set) followed by `cutover-inngest.yml -f op=resume`.
- **ADR-182 & `2026-10-13` learning:** Never add `version` to plugin manifests; `plugin-version.sh` runs on untrusted repos so `-L` must be paired with `--proto =https --proto-redir =https --max-redirs 5` (`-q` first); live harness redirect checks must verify actual on-disk delivered files.
- **Shell test & guard discipline:** Pin exact assertion counts (`MIN_CASES=641`/`MIN_RUNS=319`, `MIN_ASSERTIONS=163`), attribute mutations on `^  FAIL` lines, unpack enveloped paginated GitHub API objects with explicit array-type checks (never `// []` which swallows `false`, per `2026-11-03` learning) + non-null `total_count`, avoid `producer | grep -q` SIGPIPE under `set -o pipefail`, root fixtures in bare `mktemp -d` (no literal `/tmp/...`, per `lint-trap-tempfile-ownership.py` Rule (e) and `fixture-scan.py`), verify `scripts/test-all.sh --enumerate scripts` + `regenerate-shard-manifest.py`, and keep `test-infra-privileged-tier-census.sh` green.

### Verify-the-Negative & Citation Audit (Phase 4.45)

| Claim / Surface Audited | Verdict | Evidence |
|---|---|---|
| `ci-deploy.sh` has zero `jikig-ai` refs outside L170–172 & L4772–4775 | **CONFIRMS** | Exact 4 hits total (`L170, L172, L4773, L4774`); zero 5th sibling gate repo-wide. |
| `cloud-init-inngest.yml` has zero `jikig-ai` refs outside 5 named vars | **CONFIRMS** | Exact 5 hits total (`L1331 IREF`, `L1381 ZIREF`, `L1915 BUNDLE_REPO`, `L1917 IDENTITY_REGEXP`, `L2083 COSIGN_IMAGE`). |
| `apps/web-platform/server/` (excl. tests) has zero missed API/routing `jikig-ai` refs | **CONFIRMS** | 39 hits across 15 files: all API/routing hits covered by 8 planned files + `KB_TEMPLATE_OWNER` + `REPO_OWNER` imports; 11 non-breaking display/runbook URLs logged for Wave 2 (`#13476`). |
| `.claude/hooks/guardrails.sh` has zero `jikig-ai` refs outside L786 | **CONFIRMS** | Exact 1 hit total (`L786`). |
| `plugins/soleur/scripts/plugin-version.sh` has zero other `curl` calls | **CONFIRMS** | Exact 1 `curl` invocation (`L443`) + 2 `jikig-ai` URLs (`L57, L58`). |
| `registry-host-replace-dispatch.yml` auto-replaces live registry with zero reviewer gate | **CONFIRMS** | `L33–42`, `L663–666` → `apply-web-platform-infra.yml:2189–2191` (`environment: infra-privileged`, no reviewer, no `confirm=`). |
| `server/github/soleur-repo-owner.ts` passes all static placement/import guards | **CONFIRMS** | `execution-placement.test.ts` (all 4 guards), `watchdog-dispatch-clock.test.ts:945–970`, `cron-substrate-imports.test.ts`, `cron-roadmap-review.test.ts` all pass. |
| All cited rule IDs (8) and ADRs (10 existing + `ADR-338`/`339` remote + `ADR-340` free) | **CONFIRMS** | 8/8 rule IDs active in `AGENTS.md`/`scripts/migrated-rule-ids.txt`; 10/10 existing ADRs match titles/decisions; `ADR-340` free across all `origin/*` refs. |
