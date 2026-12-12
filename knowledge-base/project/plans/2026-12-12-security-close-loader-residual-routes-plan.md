---
title: "security(infra-credentials): close the loader residual routes"
type: fix
date: 2026-12-12
slug: security-close-loader-residual-routes
branch: feat-one-shot-13696-loader-residual-routes
issue: 13696
closes: 13696
priority: p1-high
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# security(infra-credentials): close the loader residual routes

## Enhancement Summary

**Deepened on:** 2026-12-12
**Sections enhanced:** `Proposed Solution`, `Attack Surface Enumeration`, `Architecture & Design Details` (§1–§6), `Files to Edit`, `Implementation Phases`, `Sequencing`, `Scope Check`, `Acceptance Criteria`, `Test Scenarios`, and `tasks.md`
**Research & verification agents run:** Verify-the-Negative & Pre-Loader Inventory Auditor, Security-Sentinel & Precedent-Diff Auditor, Test-Design & Mutant-Anchor Verifier, plus all `deepen-plan` §4.6–§4.12 halt gates (`probe-verb-gate.sh`, PAT-shaped variable scan, `lint-guard-contract.py`, `Scope Check` unfenced header check, and live `gh api` issue/milestone verification).

### Key Improvements from Deepening

1. **Caught P0 live-breaking `G8i` Layer 3 bug:** `.github/workflows/apply-github-infra.yml:174-176` (`Verify required secrets present`, step `[4]`, between loader `[3]` and broad mint `[5]`) binds `env.DOPPLER_TOKEN_CHECK: ${{ secrets.DOPPLER_TOKEN }}`. Added `("apply-github-infra.yml", "apply", "Verify required secrets present"): {"DOPPLER_TOKEN_CHECK"}` to the per-step `G8i` Layer 3 reviewed non-steering `DOPPLER_*` exception map so `G8i` passes live on `main`.
2. **Caught blocking downstream test failure (`git-data-cutover-access.test.sh:2223-2225`):** `AC9 pins` asserts `len(remote) == 4` ("three checkouts and the Doppler install"). Replacing `uses: DopplerHQ/cli-action@5351693e...` with an inline pinned tar install drops `len(remote)` to `3`; added the 2-line update to `apps/web-platform/infra/git-data-cutover-access.test.sh` (L2223–2224) and corrected `Merge-impact` and `Split Assessment` honestly.
3. **Caught `G7f` census landmine & meta-guard traps:**
   - `test-infra-privileged-tier-census.sh:2505-2509` (`G7f`) scrapes `case` arms ending in `: ;;` in `mint-infra-app-token/action.yml` — the `/proc/self/environ` allow-list arm MUST use `continue ;;` (never `: ;;`).
   - `.claude/hooks/grep-q-pipe-guard.test.sh` pins `PJ_TRIPLES=454`: `S3.exec` MUST NOT stub `jq` in `infra-credentials.test.sh` (use 100% real `jq` with a Check-4-neutralized negative control + planted `$HOME/.jq`, and neutralize `HOME="$(mktemp -d ...)"` rather than `export HOME` alone for Check 4's mutant).
   - `tests/scripts/test-cf-account-migration-scope.sh` `driver.py` receives mutated `$WORK/drive-$n.yml` as `sys.argv[2]` — derive `RULED_SHELL` from the real `$ACTION`, never `sys.argv[2]`, and pass `$REPO_ROOT/.github/actions/infra-credentials/action.yml` to `shape.py` at BOTH L1841 and L1853 in `test-mint-inngest-bootstrap-tag.sh`.
   - `plugins/soleur/test/fixture-relative-assert.test.sh` enforces exact equality (`0`/`0`/`2`/`9` across the 4 touched test suites).
4. **Precedent-Diff env-list & ADR-280 parity (verified 0 live conflicts across all 58 loader jobs):** Added `NODE_OPTIONS`, `GITHUB_ENV`, `GITHUB_PATH`, `RUNNER_TEMP`, `GITHUB_WORKSPACE`, `OPENSSL_ENGINES`, `CURL_SSL_BACKEND`, `NETRC`, `XDG_CONFIG_HOME`, `NO_PROXY`, interpreter (`PYTHON*`/`PERL5*`/`RUBYOPT`), `GIT_*`, `BASH_COMPAT`/`SHELL`/`INPUTRC`, and `SSH_*` to `G8i` Layer 3; added ADR-280 D6 `HOSTALIASES|LOCALDOMAIN|RES_OPTIONS|CURL_CA_BUNDLE|CURL_HOME|OPENSSL_ENGINES` to `/proc/self/environ` refusal in both composites; unified `GODEBUG|SSLKEYLOGFILE` across every prose section; and explicitly included the `set -euo pipefail`-safe post-loop `if [[ -n "$set_names" ]]` refusal block.
5. **Embedded canonical `G8i` 27-step / 13-job allow-list & `S.2` / `S.3` live-verified invariants:** Verified all 612 live command occurrences in `infra-credentials/action.yml`, 7 required `S.2` tokenizer invariants (incl. `2>&1`, nested quotes/parens inside `"$(...)"`, `ARR=(...)` vs `( cmd )`, `$(...)` inside `[[ ... ]]`/`(( ... ))`), and all 8 exact runtime checks in `shell-launch-smoke/action.yml` (L29–80).

## Overview

*(Lane provenance: Spec lacks valid `lane:` — defaulted to `cross-domain` (TR2 fail-closed).)*

Close the residual environment, process-inheritance, pre-loader execution, sibling-composite, inline-install, and test-verification gaps tracked in #13696 for `.github/actions/infra-credentials` and sibling Tier-B credential paths so the #13199 Cloudflare R2 bucket cutover is unblocked.

Per CTO rulings R1–R7 (2026-12-12, persisted in `knowledge-base/project/specs/feat-one-shot-13696-loader-residual-routes/decision-challenges.md`), this plan satisfies the CTO deepen S5 trigger — adding a 3-layer pre-loader step allow-list and environment-steering ban across all 58 loader jobs in `tests/scripts/test-infra-privileged-tier-census.sh` (`G8i`) while removing/replacing the two unpinned third-party Doppler CLI actions before loaders — AND lands the concrete defense-in-depth hardening for `.github/actions/infra-credentials/action.yml`, `.github/actions/mint-infra-app-token/action.yml`, all 5 inline workflow Doppler CLI installs (`G8j`), and `infra-credentials.test.sh` rows `S.2` and `S.3`. `.github/workflows/apply-web-platform-infra.yml` (`487,804` / `488,000` bytes, 196 bytes headroom) is not modified.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform)

*(Note: this plan modifies GitHub Actions YAML, shell scripts/tests, Python census code, and knowledge-base markdown only; no `.ts`/`.tsx` or Next.js source files under `apps/web-platform/src/` or `server/` are touched.)*

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues & PRs verified via `gh`:**
  - `#13696`: **OPEN**, gates `#13199` cutover (`#13199` OPEN, `#13201` OPEN).
  - `#13832`: **CLOSED** via merged PR `#14022` (2026-12-12; `G1e`/`G3g` non-static `secrets.*` allow-list).
  - PR `#13690`: **MERGED** (2026-12-08; `#13627` + `#13623-A`). Already closed `#13696` comment item 4 (`shell-launch-smoke.yml` runs matrix `[ubuntu-24.04, ubuntu-latest]` derived by `S.4`).
  - PR `#13788`: **MERGED** (`#13626` + `#13623-B`). Already unified main-tier `.err` file cleanup under `new_err_file` + single `EXIT` trap (`loader_tmp`), leaving only the legacy arm's bare `mktemp` at `.github/actions/infra-credentials/action.yml:687`.
  - **Collision precheck:** `collision-precheck.sh 13696` returned PR `#14045`, verified to be this branch's auto-created draft PR (`headRefName: feat-one-shot-13696-loader-residual-routes`, `isDraft: true`, 0 files). No foreign duplicate exists.
- **Cited files & live workflow reality verified on `origin/main`:**
  - 58 loader jobs across `.github/workflows/*.yml`: 44 already run only `actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5` and optionally `hashicorp/setup-terraform@5e8dbf3c6d9deaf4193ca7a8fb23f2ac83bb6c85` before `./.github/actions/infra-credentials`.
  - 2 loader jobs still invoke unpinned third-party Doppler actions before the loader: `cutover-inngest.yml::cutover` (`dopplerhq/cli-action@014df23b...`, 100% redundant with unconditional narrow loader `[3]`) and `git-data-cutover.yml::cutover` (`DopplerHQ/cli-action@5351693e...`, replaceable in-place with pinned tar install + `unset TAR_OPTIONS`, keeping `id: doppler` for `D-6`).
  - 1 loader job (`scheduled-terraform-drift.yml::heartbeat-live-reconcile`) runs SHA-pinned `oven-sh/setup-bun`, `actions/setup-node` (`cache: npm`), and `npm ci --ignore-scripts` before the loader.
  - 11 loader jobs have repo-owned pre-loader `run:` / local-action steps (5 strictly pinned before the loader by existing tests / ADR-241:1077-1083).
  - `apply-web-platform-infra.yml` is `487,804` bytes vs `APPLY_WEB_PLATFORM_INFRA_CEILING_BYTES = 488_000` (196 bytes headroom; ADR-231 `#8385` counter tripped). Zero edits to `apply-web-platform-infra.yml`.
  - `.github/actions/mint-infra-app-token/action.yml:70` runs plain `shell: bash` and holds `secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED` in `apply-github-infra.yml::apply[5]` (and `DOPPLER_TOKEN_INFRA_APP` in 3 other workflows).
  - 5 inline Doppler CLI tar installs omit `unset TAR_OPTIONS`: `scheduled-terraform-drift.yml` (lines 2648, 3276, 4062, 4625 — lockstep-pinned equal to each other) and `git-data-cutover.yml:988` (`wipe`).
  - `${RUNNER_TEMP}/doppler-cli/doppler` is hard-coupled to `apps/web-platform/infra/lb-weight-gate-with-marker.sh:35-40,67-74` (`seam:dbin-exact`) and 4 test suites.
- **CLI verification (Plan §6):** Locally verified `/usr/bin/env` and `/usr/bin/bash` exist; `curl 8.23.0` `--help all` confirms `-q, --disable`, `--proto <protocols>`, and `--proto-redir <protocols>`; `env 'BASH_FUNC_foo%%=() { ... }' /usr/bin/env -u BASH_ENV /usr/bin/bash --noprofile --norc -p` confirmed `-p` ignores `BASH_FUNC_*%%` while `/proc/self/environ` exposes non-identifier env keys. `shell-launch-smoke.yml` verifies all shell and curl flags live on both `ubuntu-24.04` and `ubuntu-latest` on this PR.
- **ADR corpus verified:** ADR-241 (Tier-B credentials + D3/S5 + `#13696` cutover gate), ADR-231 (workflow byte budget), ADR-252 (infra test registration & matrix), ADR-280 (`bearer-curl.sh`), ADR-329 (R2 Soleur migration), ADR-339 (review-seat credential strip).

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**

1. **P1 (Pre-loader trust boundary — S5):** No unreviewed or unpinned step, and no shell-launch/linker/loader-steering env var, can execute or be planted before `./.github/actions/infra-credentials` in any Tier-B loader job — closing `LD_PRELOAD`/sudo/outliving-process planting, `PATH`/`GITHUB_PATH` hijacking, `~/.doppler` steering of later steps, and later-step `$GITHUB_ENV` export hijacking (#13696 body + comment item 1).
2. **P2 (Loader shell & env defense-in-depth):** Both `infra-credentials` steps launch via absolute `/usr/bin/env ... /usr/bin/bash` stripping non-exec and input-file env vectors, `load` refuses any unexpected `DOPPLER_*`/`DOPPLER-*` (outside exact-case `{"DOPPLER_TOKEN_TF_OPT_IN", "DOPPLER_TOKEN_TF"}`) or proxy/CA/`LD_*` env var by default via `/proc/self/environ`, `install` passes `curl -q --proto =https --proto-redir =https`, and the legacy arm's `.err` temp file lives under `${RUNNER_TEMP:?}` (reusing `new_err_file`) and is cleaned by the unified `EXIT` trap.
3. **P3 (Sibling Tier-B composite parity — comment item 2):** `.github/actions/mint-infra-app-token/action.yml` launches under the same hardened `RULED_SHELL`, isolates `HOME` under `${RUNNER_TEMP:?}` (cleaned on `EXIT` alongside `APP_PEM_FILE`), and enforces deny-by-default `DOPPLER_*`/`DOPPLER-*` (exact-case `{"DOPPLER_TOKEN", "DOPPLER_SOURCE", "DOPPLER_TOKEN_TF"}`) + proxy/CA/`LD_*` refusal.
4. **P4 (Inline Doppler tar parity — comment item 3):** Every `tar` extracting a Doppler CLI archive across `.github/` unsets `TAR_OPTIONS` immediately before `tar`, enforced repo-wide by a census guard with mutants.
5. **P5 (Non-vacuous loader & smoke test guards — comment items 5–6):** `S.2` enforces a closed command allow-list (blocking all wrapper bypasses) and `S.3` enforces both static coverage and local behavioral execution of every assertion in `.github/actions/shell-launch-smoke/action.yml`.

**Cut List (mechanisms cut before design per CTO rulings R1–R7):**

- **Loader job `ubuntu-latest` smoke coverage (comment item 4)** → P5 → Already closed in PR `#13690` (`shell-launch-smoke.yml` matrix `[ubuntu-24.04, ubuntu-latest]` + `S.4` workflow derivation).
- **Main-tier `.err` file cleanup & `${RUNNER_TEMP:?}` on `deploy-channel-download.err`** → P2 → Already closed in PR `#13788` (`new_err_file` + `loader_tmp` EXIT trap at `action.yml:294,488-492`; only legacy arm `action.yml:687` remains).
- **`mktemp -d` Doppler CLI directory replacing `${RUNNER_TEMP}/doppler-cli`** → P2 → Cut per CTO R3: hard-coupled to `apps/web-platform/infra/lb-weight-gate-with-marker.sh:35,68` (`seam:dbin-exact`) + 4 test suites; P1 (S5) prevents any untrusted pre-loader step from pre-creating the directory.
- **Body-level `PATH` reset inside `infra-credentials/action.yml`** → P2 → Cut per CTO R3: conflicts with `${RUNNER_TEMP}/doppler-cli` on `$GITHUB_PATH` and ~300 `PATH`-stubbed tests; P1 (S5) + `/usr/bin/env ... /usr/bin/bash` closes `PATH` hijacking without test/prod divergence.
- **Refusing `BASH_FUNC_*` in `load` body** → P2 → Cut per CTO R3: `E5` explicitly asserts `BASH_FUNC_jq%%` is inert (`rc=0`); P1 (S5) + `-p` + P5 (closed-allow-list `S.2`) guarantee no child shell ever executes.
- **Moving all 11 repo-owned pre-loader `run:` steps after the loader** → P1 → Cut per CTO R1: breaks fail-closed pre-credential gates (`workspaces_luks_recut`, `apply-git-data-root-key`, `bastion-host-replace`), violates ADR-241:1077-1083 (`git-data-cutover`), and trips `apply-web-platform-infra.yml`'s 196-byte ADR-231 ceiling.
- **Moving `setup-bun`/`setup-node`/`npm ci --ignore-scripts` after loader in `heartbeat-live-reconcile`** → P1 → Cut per CTO R2: would expose all loader-exported Tier-B `$GITHUB_ENV` secrets to two third-party actions (including post-step cache upload) and `npm ci`; scoped strictly to that one job in S5 with exact SHA pins and `--ignore-scripts`.
- **Replacing `DopplerHQ/cli-action` in the 3 non-loader `mint-infra-app-token` callers (`build-inngest-bootstrap-image.yml`, `mint-inngest-bootstrap-tag.yml`, `weakness-miner.yml`)** → Out of #13696 loader scope per CTO R4 dissent (narrow `DOPPLER_TOKEN_INFRA_APP`, not `DOPPLER_TOKEN_INFRA_PRIVILEGED`); file a low-priority follow-up issue not gating `#13199`.

### Key Institutional Learnings Applied

- `knowledge-base/project/learnings/2026-12-08-the-claims-my-fix-round-made-were-true-only-in-prose.md`: `declare -F` check on mutant predicate dispatch (no silent rc-127 pass); name `$loader_home` explicitly in `EXIT` trap (never `rm -rf "$HOME"`); measure mutant diff line counts against pristine copies; allow 2400s local timeout for `infra-credentials.test.sh`.
- `knowledge-base/project/learnings/2026-12-09-hand-picked-suites-missed-three-readers-of-the-loader-prose.md`: Rewording `action.yml` messages/comments can trip external suites (`inngest-host-replace-preflight.test.sh`, `git-data-wipe-access.test.sh`, `trio-baseline-census`); run `scripts/test-all.sh --affected` and respect `guard-vacuity-floor.test.sh`, `fixture-relative-assert.test.sh` (`assert_fixture_dir` before every fixture write), and `grep-q-pipe-guard.test.sh` (no `producer | grep -q`; recompute `PJ_TRIPLES` on merged tree).
- `knowledge-base/project/learnings/security-issues/2026-12-12-census-g1e-secrets-star-expression-allowlist-and-key-walk.md`: Use `_G8StrLoader` (`raw_doc`/`raw_steps`), assert `g8_cause` on every census mutant so syntax errors never masquerade as semantic kills, write YAML fixtures with single-quoted heredocs (not GNU `sed a\`), and run `lint-shell-trace-credential-refusal.test.sh` via `setsid -w ... </dev/null` and `token-sweep-preflight.sh` via `env -u LINES`.
- `knowledge-base/project/learnings/2026-11-20-a-syntax-census-claimed-to-close-a-credential-channel-it-could-only-sample.md`: Read NUL-delimited `/proc/self/environ` directly (never `compgen -e` alone, which misses non-identifier env entries like `DOPPLER-API-HOST`).
- `knowledge-base/project/learnings/2026-11-10-a-closed-allow-list-that-pins-names-leaves-the-deny-list-one-level-down.md`: S5 must pin SHA-pinned `uses:`, exact `(workflow, job, step_name)` + static body invariants, and workflow/job/step `env:` bans — never step names alone.

### Functional Overlap Check (Phase 1.5b)

Queried 3 community registries (`api.claude-plugins.dev`, `claudepluginhub.com`, `anthropics/claude-plugins-official`) and local plugin skills/agents. Zero overlapping artifacts found.

## Problem Statement

PR #13690 (#13627) hardened the shell launch of `.github/actions/infra-credentials`'s two `run:` steps (`env -u BASH_ENV -u SHELLOPTS -u BASH_XTRACEFD -u ENV -u BASHOPTS -u PS4 bash --noprofile --norc -p -eo pipefail {0}`), added named Doppler/proxy/CA refusals, moved `HOME`, and added `unset TAR_OPTIONS`. However, #13696 remains an active blocker on the #13199 Cloudflare R2 bucket cutover because:

1. **No structural pre-loader boundary (S5):** Nothing prevents a Tier-B loader job from running an unpinned third-party action or unreviewed step before `./.github/actions/infra-credentials`. Today, two loader jobs (`cutover-inngest.yml::cutover` and `git-data-cutover.yml::cutover`) run unpinned `DopplerHQ/cli-action` (which fetches mutable `cli.doppler.com/install.sh`) before the loader. On a hosted runner with passwordless sudo and outliving processes, any untrusted pre-loader step can plant `LD_PRELOAD`, `/etc/ld.so.preload`, `PATH`/`GITHUB_PATH` shims, `~/.doppler/` config files, or `BASH_ENV`/`SHELLOPTS`/`BASH_FUNC_*` affecting both the loader and the 507 later default-shell steps that hold loader-exported Tier-B secrets (#13696 body + comment item 1).
2. **Residual loader shell/env/install gaps:** The loader's `shell:` still resolves `env`/`bash` through `PATH` and omits `POSIXLY_CORRECT`, `GLOBIGNORE`, `CDPATH`, `OPENSSL_CONF`, `OPENSSL_MODULES`, `GCONV_PATH`, `LD_PRELOAD`, `LD_LIBRARY_PATH`, and `LD_AUDIT`; `load` refuses only 4 named `DOPPLER_*` vars rather than deny-by-default over all `DOPPLER_*`/`DOPPLER-*` and `LD_*`; `install` omits `curl -q --proto =https --proto-redir =https`; and `action.yml:687` (`legacy_err_file`) still uses bare `mktemp` outside `${RUNNER_TEMP:?}` and outside the unified `EXIT` trap.
3. **Unhardened sibling Tier-B composite (comment item 2):** `.github/actions/mint-infra-app-token/action.yml` holds `secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED` in `apply-github-infra.yml::apply[5]` (and `DOPPLER_TOKEN_INFRA_APP` in 3 other workflows) under plain `shell: bash`, without `HOME` isolation, env refusals, or `${RUNNER_TEMP:?}` on `APP_PEM_FILE`.
4. **Inline Doppler CLI installs missing `unset TAR_OPTIONS` (comment item 3):** Five inline workflow installs (`scheduled-terraform-drift.yml` x4, `git-data-cutover.yml::wipe` x1) extract `doppler.tar.gz` without `unset TAR_OPTIONS`.
5. **Test guard blind spots (comment items 5–6):** `infra-credentials.test.sh` `S.2` uses a first-word denylist bypassed by `doppler run -- bash`, `timeout`, `nohup`, `command`, `awk system()`, and `sed .../e`; `S.3` inspects only `shell:` and CLI version/sha256 on `shell-launch-smoke/action.yml`, so deleting every runtime assertion in the smoke composite keeps all 441 assertions green.

## Proposed Solution

Implement the CTO-ruled Option A package (R1–R7) across four coordinated surfaces in a single PR:

1. **S5 Pre-Loader Trust Boundary & Inline Tar Parity (Census + Workflow Hygiene):**
   - Remove redundant `dopplerhq/cli-action` from `.github/workflows/cutover-inngest.yml::cutover` (keeping `MIXED_OK` in `test-cf-account-migration-scope.sh` because the conditional broad loader still precedes the unconditional narrow loader).
   - Replace `DopplerHQ/cli-action` (SHA-pinned `uses:` fetching mutable `cli.doppler.com/install.sh`) in `.github/workflows/git-data-cutover.yml::cutover` (`id: doppler`) with the pinned Doppler CLI 3.75.3 tar install (matching `wipe`, with `curl -q --proto =https --proto-redir =https` and `unset TAR_OPTIONS`), preserving `D-6` step order and updating `AC9 pins` (`len(remote) == 4 -> 3`) at `apps/web-platform/infra/git-data-cutover-access.test.sh:2223-2224`.
   - Add `unset TAR_OPTIONS` immediately before `tar xzf` in all 4 lockstep `scheduled-terraform-drift.yml` `doppler_cli` steps (lines 2648, 3276, 4062, 4625 — no `shell:` key added) and `git-data-cutover.yml::wipe` (line 988).
   - Add census row **`G8i`** (S5 3-layer pre-loader allow-list + env steering ban) and census row **`G8j`** (repo-wide Doppler tar `unset TAR_OPTIONS` guard) in `tests/scripts/test-infra-privileged-tier-census.sh`, each backed by labeled-cause (`g8_cause`) mutants and updated `CENSUS_ROWS`, `MUTANT_FLOOR`, and `FLOOR`.
2. **Loader Hardening (`.github/actions/infra-credentials/action.yml` + `shell-launch-smoke/action.yml`):**
   - Upgrade `RULED_SHELL` to:
     `/usr/bin/env -u BASH_ENV -u SHELLOPTS -u BASH_XTRACEFD -u ENV -u BASHOPTS -u PS4 -u POSIXLY_CORRECT -u GLOBIGNORE -u CDPATH -u OPENSSL_CONF -u OPENSSL_MODULES -u GCONV_PATH -u LD_PRELOAD -u LD_LIBRARY_PATH -u LD_AUDIT /usr/bin/bash --noprofile --norc -p -eo pipefail {0}`
     across `infra-credentials/action.yml` (both steps), `shell-launch-smoke/action.yml`, `mint-infra-app-token/action.yml`, `infra-credentials.test.sh`, `test-cf-account-migration-scope.sh`, and `test-mint-inngest-bootstrap-tag.sh`.
   - Replace the named 12-variable check in `infra-credentials/action.yml:261-276` with a NUL-delimited `/proc/self/environ` scanner refusing any `DOPPLER_*`/`DOPPLER-*` (case-insensitive) except exact-case `DOPPLER_TOKEN_TF_OPT_IN` and `DOPPLER_TOKEN_TF`, plus proxy/CA/TLS/DNS/debug (`HTTPS_PROXY`, `HTTP_PROXY`, `ALL_PROXY`, `SSL_CERT_FILE`, `SSL_CERT_DIR`, `CURL_CA_BUNDLE`, `CURL_HOME`, `OPENSSL_ENGINES`, `HOSTALIASES`, `LOCALDOMAIN`, `RES_OPTIONS`, `GODEBUG`, `SSLKEYLOGFILE`, case-insensitive) and any remaining `LD_*` (case-insensitive) — emitting sanitized length-capped names-only `verdict=doppler_cli_env_refused set=...` and exiting 1.
   - Add `-q --proto =https --proto-redir =https` as leading flags to `curl` in `infra-credentials/action.yml:201` and `shell-launch-smoke/action.yml:44`.
   - Replace bare `mktemp` at `infra-credentials/action.yml:687` (`legacy_err_file`) by reusing the existing `new_err_file` helper (`action.yml:488-492`, which creates `${RUNNER_TEMP:?}/legacy-hcloud-err.XXXXXX`, registers it in `loader_tmp`, and fails closed with `cause=runner_temp`, updating L688 `2>>"$ERR_FILE"` and L724 `grep ... "$ERR_FILE"` and removing L730 `rm -f "$legacy_err_file"`) so the unified `EXIT` trap removes it on every exit path.
3. **Sibling Composite Hardening (`.github/actions/mint-infra-app-token/action.yml`):**
   - Apply byte-identical `RULED_SHELL`, `umask 077`, `unset TMOUT LANGUAGE; export LC_ALL=C`, NUL-delimited `/proc/self/environ` refusal (exact-case `DOPPLER_*`/`DOPPLER-*` allow-list `{"DOPPLER_TOKEN", "DOPPLER_SOURCE", "DOPPLER_TOKEN_TF"}` using `continue ;;` — NEVER `: ;;` per `G7f` — plus proxy/CA/TLS/DNS/debug + `LD_*`), fresh private `HOME` under `${RUNNER_TEMP:?}` BEFORE L83/L93 `jq` cleaned alongside `APP_PEM_FILE` (`${RUNNER_TEMP:?}`) in one unified `EXIT` trap (`APP_PEM_FILE` deleted first, both guarded with `|| true`), and update + expand `.github/scripts/test/test-mint-inngest-bootstrap-tag.sh`.
4. **Non-Vacuous Loader & Smoke Test Hardening (`infra-credentials.test.sh`) + Docs (ADR-241 & Runbook):**
   - Replace `S.2` with a closed command allow-list (plus `doppler` sub-command allow-list `secrets download`/`secrets get`, `sed` `e`/`w` ban, no variable-expanded command positions, and wrapper mutant battery covering comment item 5).
   - Extend `S.3` with a per-check structural + deletion mutant battery AND local behavioral execution of `shell-launch-smoke/action.yml` under its parsed `shell:` with stubbed `doppler`/`curl` proving every failure arm exits non-zero.
   - Append a `2026-12-12 (#13696)` amendment-log entry to ADR-241 and update `infra-credential-tiers-8209.md`.

## Technical Approach

### Attack Surface Enumeration (Security Fix)

| Surface / Attack Vector | Chokepoint | Closed by This PR? | Mechanism / Residual Justification |
|---|---|---|---|
| Untrusted / unpinned pre-loader step planting `LD_PRELOAD`, `/etc/ld.so.preload`, `PATH`/`GITHUB_PATH` shims, `~/.doppler`, `BASH_ENV`/`SHELLOPTS`/`BASH_FUNC_*` (affects loader + 507 later default-shell steps) | All 58 loader jobs' pre-loader step slices (extending through broad `mint-infra-app-token` in `apply-github-infra.yml::apply`) & workflow/job/step `env:` (`test-infra-privileged-tier-census.sh` `G8i`) | **YES** | 3-layer S5 census (`G8i`): exact 40-hex SHA-pinned `uses:` allow-list (plus static audit of reviewed local composite `./.github/actions/cf-tunnel-ssh-bridge` in `wipe`), closed `(workflow, job, step_name)` reviewed `run:` allow-list (27 steps / 13 jobs) + static body invariants, closed workflow/job/step steering `env:` ban; removes both unpinned `cli-action` pre-loader steps. Residual: the 12 reviewed repo-owned pre-loader jobs run main-protected bash under S5 body invariants, and `wipe`'s reviewed `cf-tunnel-ssh-bridge` runs audited `sudo`/`cloudflared` (CTO R1 dissent). |
| `PATH` hijack of `env`/`bash` at loader launch | `shell:` string of `infra-credentials` (2 steps), `mint-infra-app-token`, `shell-launch-smoke` | **YES** | Absolute `/usr/bin/env ... /usr/bin/bash` in `RULED_SHELL`, live-tested on `ubuntu-24.04` and `ubuntu-latest` by `shell-launch-smoke.yml`. Body `PATH` reset cut (CTO R3; S5 prevents pre-loader `GITHUB_PATH` planting). |
| Non-exec & input-file env vars (`POSIXLY_CORRECT`, `GLOBIGNORE`, `CDPATH`, `OPENSSL_CONF`, `OPENSSL_MODULES`, `GCONV_PATH`, `LD_PRELOAD`, `LD_LIBRARY_PATH`, `LD_AUDIT`) | `RULED_SHELL` `-u` list + `/proc/self/environ` refusal in `load` and `mint` | **YES** | Stripped before `/usr/bin/bash` starts; any remaining `LD_*` refused in body. Note: `/usr/bin/env` is dynamically linked, so S5 is the primary defense against pre-loader `LD_PRELOAD` (CTO R3 dissent). |
| Arbitrary/unknown `DOPPLER_*` or `DOPPLER-*` CLI steering vars + proxy/CA/TLS/DNS/Go-debug vars | `/proc/self/environ` NUL-delimited scan in `infra-credentials` `load` (exact-case `{"DOPPLER_TOKEN_TF_OPT_IN", "DOPPLER_TOKEN_TF"}`) and `mint-infra-app-token` (exact-case `{"DOPPLER_TOKEN", "DOPPLER_SOURCE", "DOPPLER_TOKEN_TF"}`) | **YES** | Deny-by-default over raw `/proc/self/environ` (catches non-identifier names `compgen -e` misses), refusing non-allow-listed `DOPPLER_*`/`DOPPLER-*`, proxy/CA, `CURL_CA_BUNDLE`, `CURL_HOME`, `OPENSSL_ENGINES`, `HOSTALIASES`, `LOCALDOMAIN`, `RES_OPTIONS`, `LD_*`, `GODEBUG`, and `SSLKEYLOGFILE` before any Doppler/`jq`/openssl call. |
| `BASH_FUNC_*` inherited by child processes | `RULED_SHELL` `-p` + `S.2` closed command allow-list + S5 | **YES** | `-p` blocks import in loader/mint shells; `S.2` closed allow-list proves zero child shells (no wrapper bypasses) in `infra-credentials`; S5 prevents planting. |
| `curl` reading `~/.curlrc` or following non-HTTPS redirect during Doppler CLI install | `curl -q --proto =https --proto-redir =https` in `infra-credentials`, `shell-launch-smoke`, and `git-data-cutover::cutover` | **YES** | `-q` as first arg disables `.curlrc`; `--proto =https --proto-redir =https` restricts scheme on initial request and redirects; sha256 pin verifies bytes. |
| `TAR_OPTIONS` `--to-command=` code execution in inline Doppler CLI tar installs | All 8 Doppler tar installs under `.github/` (`G8j`) | **YES** | `unset TAR_OPTIONS` immediately before `tar xzf` in all 5 workflow sites (+ new `cutover` install) and both composites, enforced repo-wide by census `G8j` + mutants. |
| Residual bare `mktemp` outside `${RUNNER_TEMP:?}` / `EXIT` trap (`action.yml:687`) | `infra-credentials/action.yml` Arm 1 (`ERR_FILE` via `new_err_file`) | **YES** | Reuses `new_err_file` (parameterized as `<project/config>` so Arm 1 prints `soleur/prd_terraform`, upholding AP-021) under `${RUNNER_TEMP:?}/legacy-hcloud-err.XXXXXX` + `loader_tmp` unified `EXIT` trap. |
| `mint-infra-app-token` holding `DOPPLER_TOKEN_INFRA_PRIVILEGED` (and `DOPPLER_TOKEN_INFRA_APP`) under plain `shell: bash` | `.github/actions/mint-infra-app-token/action.yml` | **YES** | Byte-identical `RULED_SHELL`, `unset TMOUT LANGUAGE; export LC_ALL=C`, `/proc/self/environ` deny-by-default refusal, fresh `HOME` cleaned in unified `EXIT` trap with `${RUNNER_TEMP:?}` `APP_PEM_FILE`. Non-gating follow-up filed for 3 narrow non-loader callers' `DopplerHQ/cli-action` (CTO R4 dissent). |
| Fixed `${RUNNER_TEMP}/doppler-cli` directory | `infra-credentials/action.yml:199` & `lb-weight-gate-with-marker.sh` (`seam:dbin-exact`) | **Closed by S5** | Kept fixed per CTO R3 (`lb-weight-gate-with-marker.sh` requires exact `${RUNNER_TEMP}/doppler-cli/doppler`, owned by euid, non-symlink); S5 prevents pre-loader pre-creation. |
| `shell-launch-smoke/action.yml` assertions silently deleted while `infra-credentials.test.sh` stays green | `S.3` in `infra-credentials.test.sh` | **YES** | Per-check static + deletion mutant battery PLUS local execution of the smoke body proving every failure arm exits non-zero. |

### Architecture & Design Details

#### 1. Canonical `RULED_SHELL` String

All four hardened composite steps (`.github/actions/infra-credentials/action.yml` install + load, `.github/actions/shell-launch-smoke/action.yml`, `.github/actions/mint-infra-app-token/action.yml`) carry this exact quote-free string (long options precede `-p`, `{0}` last, no shell metacharacters):

```text
/usr/bin/env -u BASH_ENV -u SHELLOPTS -u BASH_XTRACEFD -u ENV -u BASHOPTS -u PS4 -u POSIXLY_CORRECT -u GLOBIGNORE -u CDPATH -u OPENSSL_CONF -u OPENSSL_MODULES -u GCONV_PATH -u LD_PRELOAD -u LD_LIBRARY_PATH -u LD_AUDIT /usr/bin/bash --noprofile --norc -p -eo pipefail {0}
```

Note on `infra-credentials.test.sh` shell mutant anchors and `p_e9`:

<!-- markdownlint-disable-next-line MD038 -->
- Update `RULED_SHELL` (L133), `E9_NAMES` (L1383 — expand to cover all 15 `-u` names, and derive the `p_e9` probe loop/args cleanly across all 3 sites at L1383–1400 passing empty values `LD_PRELOAD=`, `LD_AUDIT=`, `LD_LIBRARY_PATH=` so `ld.so` stays silent while `printenv "$n"` exits `0` when unstripped and `1` when stripped), `M3_SHELL` regex (L1822: `s#^/usr/bin/env( -u [A-Za-z_0-9]+)+ ##`), `M5.<var>` loop (L1848 — keep the 7-row `E1..E9` matrix for the original 6 shell-startup vars and run lightweight `battery_row "M5.$_nm" "$_m5" p_e9` for the 9 newly added `-u` vars, saving 54 redundant full-loader executions with zero loss of mutation coverage), `G1.5.<var>` loop (L1944 — cover all 15 `-u` names), and `G1.7` anchor (L1955: ` -u LD_AUDIT /usr/bin/bash` -> ` -u LD_AUDIT  /usr/bin/bash`).
- Update `G2.2d` and `G2.2e.*` mutants (`infra-credentials.test.sh:1910-1913`) from the deleted 12-variable `if` block to mutate the new `/proc/self/environ` `case` clauses (dropping `DOPPLER_*`, `DOPPLER-*`, `HTTPS_PROXY`, `HTTP_PROXY`, `ALL_PROXY`, `SSL_CERT_FILE`, `SSL_CERT_DIR`, `LD_*`, `GODEBUG`, `SSLKEYLOGFILE`, or dropping the loop) and verify `p_h2`/`p_h2b`/`p_h2c`/`p_h2d` catch every mutant.
- Update `D1–D5` `curl` stub (`infra-credentials.test.sh:2056-2070,2095-2096`): log the raw unmodified `"$@"` FIRST (L2059, so `D5` asserts exact leading `-q --proto =https --proto-redir =https` in `DL_ARGV_WANT`), and THEN translate `=https` following `--proto`/`--proto-redir` to `=http` when rewriting `DL_URL` to `http://127.0.0.1:${DL_PORT}` so real `curl` works against the local HTTP test server without test/prod divergence in `action.yml`.
- Keep `infra-credentials/action.yml:294`'s exact `trap 'rm -rf -- "$loader_home"; rm -f -- "${loader_tmp[@]}"' EXIT` literal verbatim (pinned by `infra-credentials.test.sh:1919,1933` `G2.2i`/`G3.t`). Parameterize `new_err_file`'s 3rd argument (`action.yml:488-492`) from `<project>` to `<project/config>` (printing `$3` verbatim instead of `$3/prd`, updating the 3 existing callers to `soleur-deploy-channel/prd`, `soleur-infra-privileged/prd`, `soleur-r2-account-tokens/prd` — zero emitted text change — and passing `soleur/prd_terraform` on Arm 1 at L687 using `ERR_FILE`, updating L688 `2>>"$ERR_FILE"` and L724 `grep ... "$ERR_FILE"`, and dropping the redundant L730 `rm -f "$legacy_err_file"`).
- Update `tests/scripts/test-cf-account-migration-scope.sh` (L456) to derive `RULED_SHELL` from the **real** `$ACTION` (`$REPO/.github/actions/infra-credentials/action.yml` passed via `sys.argv[4]` — NEVER from `sys.argv[2]`, which is the mutated `$WORK/drive-$n.yml` during `drive_row`!) and update `drive_row` sed patterns (L610–612: `shell: /usr/bin/env -u .*`).
- Update `.github/scripts/test/test-mint-inngest-bootstrap-tag.sh` `comp.shape:exact` (L1835: assert `st.get("shell") == loader_shell`, derived directly from `$REPO_ROOT/.github/actions/infra-credentials/action.yml` passed into `shape.py` at BOTH L1841 and L1853 `comp_shape_mut` so the two cannot drift!) and `run_comp` (L1701, inside `run_comp` L1694–1702: run hermetically via `env -i` under the parsed `shell:` argv rather than hardcoded `bash --noprofile --norc -eo pipefail`, keeping `PATH`/`HOME`/`TMPDIR`/`RUNNER_TEMP`/`GITHUB_OUTPUT`/`GITHUB_WORKSPACE`/`MINT_DOPPLER_LOG`/`CURL_LOG` + conditional stub flags, switching `CBIN/doppler` L1666 and `CBIN/curl` L1679 to `#!<bash> -p`, and using a per-run `RUNNER_TEMP` subdir for `mint_home` cleanup assertions).
- **Exact-equality meta-guard note (`plugins/soleur/test/fixture-relative-assert.test.sh`):** Baseline counts are exact (`infra-credentials.test.sh`: `0`, `test-infra-privileged-tier-census.sh`: `0`, `test-mint-inngest-bootstrap-tag.sh`: `2`, `test-cf-account-migration-scope.sh`: `9`). Call `assert_fixture_dir` before every new fixture write/mkdir/rm and do not add or silently drop baseline rows without updating the baseline.

#### 2. Deny-by-Default `/proc/self/environ` Refusal (Both `infra-credentials` `load` and `mint-infra-app-token`)

Read NUL-delimited `/proc/self/environ` using pure bash `while IFS= read -r -d '' _entry || [[ -n "$_entry" ]]` (NO external process needed, so it passes `S.2`'s closed command allow-list and never leaks values onto argv!). Check **exact-case allow-list BEFORE uppercasing**, guard readability (`[[ -r /proc/self/environ ]]`) and malformed entries (`[[ "$_entry" == *=* ]] || continue`), ignore empty values (`[[ -n "$_v" ]] || continue`, load-bearing because `infra-credentials.test.sh:373-374` passes empty `DOPPLER_API_HOST=""`/`DOPPLER_VERIFY_TLS=""`), and sanitize + length-cap emitted key names (per `gdpr-gate` Art. 32 log-bound suggestion):

```bash
if [[ ! -r /proc/self/environ ]]; then
  echo "::error title=infra-privileged::verdict=doppler_cli_env_refused reason=environ_unreadable — /proc/self/environ is not readable, so the loader cannot verify its environment is free of steering variables. Refused."
  exit 1
fi
set_names=""
while IFS= read -r -d '' _entry || [[ -n "$_entry" ]]; do
  [[ "$_entry" == *=* ]] || continue
  _k="${_entry%%=*}"
  _v="${_entry#*=}"
  [[ -n "$_v" ]] || continue
  # Exact-case allow-list BEFORE uppercasing (DOPPLER_TOKEN_TF is exported by an earlier
  # infra-credentials step in cutover-inngest.yml::cutover op=backup and apply-github-infra.yml::apply;
  # never read by the Doppler CLI).
  case "$_k" in
    DOPPLER_TOKEN_TF_OPT_IN|DOPPLER_TOKEN_TF) continue ;;
    # In mint-infra-app-token: DOPPLER_TOKEN|DOPPLER_SOURCE|DOPPLER_TOKEN_TF) continue ;;
    # CRITICAL (G7f census regex at test-infra-privileged-tier-census.sh:2506): MUST use `continue ;;`, NEVER `: ;;`.
  esac
  _ku="${_k^^}"
  case "$_ku" in
    DOPPLER_*|DOPPLER-*|HTTPS_PROXY|HTTP_PROXY|ALL_PROXY|SSL_CERT_FILE|SSL_CERT_DIR|CURL_CA_BUNDLE|CURL_HOME|OPENSSL_ENGINES|HOSTALIASES|LOCALDOMAIN|RES_OPTIONS|LD_*|GODEBUG|SSLKEYLOGFILE)
      _ks="${_k//[^A-Za-z0-9_-]/?}"
      _ks="${_ks:0:64}"
      if (( ${#set_names} < 256 )); then
        set_names+="${set_names:+,}${_ks}"
      elif [[ "$set_names" != *",+..." ]]; then
        set_names+=",+..."
      fi
      ;;
  esac
done < /proc/self/environ
if [[ -n "$set_names" ]]; then
  echo "::error title=infra-privileged::verdict=doppler_cli_env_refused set=${set_names} — unexpected Doppler/proxy/CA/TLS/DNS/linker/debug env vars are present; remove them before invoking the loader (only exact-case DOPPLER_TOKEN_TF_OPT_IN and DOPPLER_TOKEN_TF are permitted). Refused."
  exit 1
fi
```

*(Note on `set -euo pipefail` safety: always emit the refusal via `if [[ -n "$set_names" ]]; then ...; exit 1; fi` — never bare `[[ -n "$set_names" ]] && { ... }`; `NO_PROXY` is intentionally excluded from `install` because `infra-credentials.test.sh:2083` sets `NO_PROXY=127.0.0.1` for the local loopback stub.)*

- **Why `DOPPLER_TOKEN_TF` is allow-listed (exact case) in BOTH composites:** `infra-credentials/action.yml:448` unconditionally writes `DOPPLER_TOKEN_TF` (inert stand-in or real value) to `$GITHUB_ENV` on every loader run. Both `apply-github-infra.yml::apply` (step `[3]` `infra-credentials` → step `[5]` `mint-infra-app-token`) and `cutover-inngest.yml::cutover` on `op=backup` (broad loader `[1]` → narrow loader `[2]`) inherit `DOPPLER_TOKEN_TF` in `/proc/self/environ`. `DOPPLER_TOKEN_TF` is a Terraform provider secret never read by the Doppler CLI (`action.yml:788`). Checking exact-case `DOPPLER_TOKEN_TF` / `DOPPLER_TOKEN_TF_OPT_IN` (and `DOPPLER_TOKEN`/`DOPPLER_SOURCE` in `mint`) *before* `${_k^^}` ensures lowercase `doppler_token_tf=evil` or `doppler_token=evil` is STILL refused!
- **Layer separation (`RULED_SHELL` vs `/proc/self/environ` `LD_*`):** `RULED_SHELL` strips `LD_PRELOAD`, `LD_LIBRARY_PATH`, `LD_AUDIT`, `OPENSSL_CONF`, `OPENSSL_MODULES`, and `GCONV_PATH` before `/usr/bin/bash` starts (verified by `E9` + `M5.*`), while `/proc/self/environ` refuses any unstripped `LD_*` (such as `LD_DEBUG`, `LD_ORIGIN_PATH`, `LD_PROFILE`, verified by `H2d`) plus any non-allow-listed `DOPPLER_*`/`DOPPLER-*` and proxy/CA variable (`H2`/`H2b`/`H2c`).
- **`L1` preservation:** `L1` in `infra-credentials.test.sh:1653-1661` pins the first 3 non-comment code lines of `load` (`set -euo pipefail`, `unset TMOUT LANGUAGE`, `export LC_ALL=C`). Those 3 lines remain untouched; the `/proc/self/environ` loop replaces lines 261–276, after `LC_ALL=C` and before `loader_home` `mktemp`.

#### 3. Census Row `G8i` (S5 Pre-Loader Step Allow-List + Env Steering Ban) in `test-infra-privileged-tier-census.sh`

Uses the existing `_G8StrLoader` / `raw_doc` / `raw_steps(j)` / `is_loader(uses)` pipeline (zero duplicate YAML parsers; use `split("\n")` rather than `splitlines()` in all Python line scans so U+2028/U+2029 cannot split lines, and add a ~6-line duplicate-key-checking `construct_mapping` override directly on `_G8StrLoader` recording into `parse_err` — verified 0 duplicate YAML keys exist repo-wide today) across every workflow job that contains at least one loader step (and enforces `set(g8i_checked_jobs) == set(g1j_loader_jobs)` and `len(g8i_checked_jobs) > 0` so `0 checked` is impossible; include a `# MAINTAINING G8i:` header note and self-guiding failure output naming `(workflow, job, step_name)`, `g8_cause`, and the constant to update).

For each loader job `(wf, jid)`:

- Let `loader_indices` be all step indices matching `is_loader(uses)` and `broad_mint_indices` be any step indices calling `./.github/actions/mint-infra-app-token` with `soleur-infra-privileged` / `DOPPLER_TOKEN_INFRA_PRIVILEGED` (covering `apply-github-infra.yml::apply[5]`). Let `last_protected_idx = max(loader_indices + broad_mint_indices)` (handling dual-loader `cutover-inngest.yml::cutover` AND `apply-github-infra.yml::apply[4]` sitting between `infra-credentials` and broad `mint-infra-app-token`; steps at `idx in loader_indices | broad_mint_indices` are checked for Layer 3 `step.env` and skipped for Layer 1/2).
- **Layer 1 (Closed SHA-pinned `uses:` allow-list before any loader / broad mint):**
  - Global allow-list (exact 40-hex SHA pin required, no tag/branch refs):
    - `actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5`
    - `hashicorp/setup-terraform@5e8dbf3c6d9deaf4193ca7a8fb23f2ac83bb6c85`
  - Job-scoped allow-list (exact `(wf, jid)` -> set of exact allowed `uses:` strings):
    - `("git-data-cutover.yml", "wipe")`: `{"./.github/actions/cf-tunnel-ssh-bridge"}` — `G8i` also statically audits `.github/actions/cf-tunnel-ssh-bridge/action.yml` (`runs.steps`: 0 `uses:` steps, `shell in {None, "bash"}`, 0 forbidden Layer-3 steering `env:` keys aside from step-scoped `DOPPLER_TOKEN`/`DOPPLER_PROJECT`/`DOPPLER_CONFIG`), and refuses any other `./` composite before a loader.
    - `("scheduled-terraform-drift.yml", "heartbeat-live-reconcile")`: `{"oven-sh/setup-bun@3d267786b128fe76c2f16a390aa2448b815359f3", "actions/setup-node@49933ea5288caeca8642d1e84afbd3f7d6820020"}`
  - Any other `uses:` before `last_protected_idx` (including `DopplerHQ/cli-action`, `dopplerhq/cli-action`, unpinned `@v4`, an unreviewed `./` composite, or a job-scoped action used in a different job) -> FAIL with labeled cause `uses_not_allowlisted`.
- **Layer 2 (Closed `(wf, jid, step_name)` reviewed `run:` allow-list + static body & `step.shell` invariants):**
  - Exact closed set of **27** reviewed pre-loader `run:` steps across **13** jobs (verified verbatim against `.github/workflows/*.yml`; ZERO unlisted `run:` steps admitted; enforce a `CHECK_GIT=1` exact-set staleness check so retired entries cannot rot while synthetic `_ctl` fixtures with 0 pre-loader steps stay green):
    1. `('apply-git-data-root-key.yml', 'apply', 'Validate dispatch inputs')`
    2. `('apply-github-infra.yml', 'apply', "Assert the tree being applied is main's current tree")`
    3. `('apply-github-infra.yml', 'apply', 'Verify required secrets present')` *(between loader `[3]` and broad mint `[5]`)*
    4. `('apply-web-platform-infra.yml', 'inngest_host_replace', 'Validate typed confirm (inngest-host-replace)')`
    5. `('apply-web-platform-infra.yml', 'registry_host_replace', 'Boot-image asset gate (preflight P6, --check-asset)')`
    6. `('apply-web-platform-infra.yml', 'registry_region_migrate', 'Boot-image asset gate (preflight P6, --check-asset)')`
    7. `('apply-web-platform-infra.yml', 'registry_luks_recut', 'Boot-image asset gate (preflight P6, --check-asset)')`
    8. `('apply-web-platform-infra.yml', 'git_data_host_replace', 'Validate dispatch inputs (rotate confirm token)')`
    9. `('apply-web-platform-infra.yml', 'workspaces_luks_recut', 'RETIRED — refuse every workspaces-luks-recut dispatch (#6604 PR B)')`
    10. `('bastion-host-replace.yml', 'bastion_host_replace', 'Require main')`
    11. `('cf-lb-overlay.yml', 'ga_pool_update', 'Pre-dispatch audit gate (serve only — fail-closed BEFORE credentials and plan)')`
    12. `('git-data-cutover.yml', 'cutover', 'Validate mode + confirm token')`
    13. `('git-data-cutover.yml', 'cutover', 'Install Doppler CLI (pinned)')` *(Phase 2 replacement of `DopplerHQ/cli-action`, `id: doppler`)*
    14. `('git-data-cutover.yml', 'cutover', 'Flag precheck (mode-aware read of GIT_DATA_STORE_ENABLED)')`
    15. `('git-data-cutover.yml', 'cutover', 'Nothing to rollback')`
    16. `('git-data-cutover.yml', 'cutover', 'Verify required secrets present')`
    17. `('git-data-cutover.yml', 'wipe', 'Validate mode, confirm token and ids (W1)')`
    18. `('git-data-cutover.yml', 'wipe', 'Install Doppler CLI (pinned; same release and sha256 as the credential loader)')`
    19. `('git-data-cutover.yml', 'wipe', 'Flag, soak and rollback-recency precheck (W3)')`
    20. `('git-data-cutover.yml', 'wipe', 'Origin run check (the detaching wipe run)')`
    21. `('git-data-cutover.yml', 'wipe', 'Hetzner identity read (W4)')`
    22. `('git-data-cutover.yml', 'wipe', 'Boot-signal read (W5)')`
    23. `('git-data-cutover.yml', 'wipe', 'Fetch git-data root key')`
    24. `('git-data-cutover.yml', 'wipe', 'Clear a leftover transient snapshot (snapshot_clear)')`
    25. `('git-data-cutover.yml', 'wipe', 'Host-side wipe assertion (W7)')`
    26. `('git-data-cutover.yml', 'wipe', 'Flag re-read (W7b)')`
    27. `('scheduled-terraform-drift.yml', 'heartbeat-live-reconcile', 'Install dependencies')`
  - `step.shell` invariant: every pre-loader `run:` step MUST have `step.get("shell") in {None, "bash"}` (0 pre-loader steps use `RULED_SHELL`, avoiding a duplicate copy of `RULED_SHELL` in census; refusing `shell: python {0}`, `shell: bash -x {0}`, etc. with `step_shell_not_allowed`).
  - Static body invariants enforced on EVERY pre-loader `run:` step (comment-stripped `split("\n")` lines):
    - Zero `$GITHUB_ENV` / `${GITHUB_ENV}` / `GITHUB_ENV` writes (`github_env_write`).
    - `$GITHUB_PATH` / `${GITHUB_PATH}` writes permitted ONLY in the two pinned Doppler CLI install steps (`("git-data-cutover.yml", "cutover", "Install Doppler CLI (pinned)")` and `("git-data-cutover.yml", "wipe", "Install Doppler CLI (pinned; same release and sha256 as the credential loader)")`), and those two steps MUST use `${RUNNER_TEMP}/doppler-cli`, `sha256sum -c`, and matching `DOPPLER_CLI_VERSION`/`DOPPLER_CLI_SHA256` (`github_path_write`; `unset TAR_OPTIONS` is owned solely by `G8j` so there is no duplicate matcher).
    - Zero `sudo` command invocations (`sudo_invoked`), zero `/etc/ld.so.preload` references (`ld_so_preload`), zero remote pipe-to-shell patterns (`curl|wget ... | ... (sh|bash)`) (`pipe_to_shell`).
    - Specifically for `("scheduled-terraform-drift.yml", "heartbeat-live-reconcile", "Install dependencies")`: body MUST invoke `npm ci` with `--ignore-scripts` and no other command (`npm_missing_ignore_scripts`).
- **Layer 3 (Closed ban on workflow-level, job-level, and pre-loader/loader/broad-mint step-level steering `env:` keys + `defaults.run.shell`):**
  - Inspect `workflow.env`, `job.env`, and `step.env` for ALL steps with `idx <= last_protected_idx` (fail closed if any `env:` block is present and not a `dict`!), plus `defaults.run.shell` on workflow or job (must be absent or `"bash"`), for forbidden keys (case-insensitive explicit dangerous key/prefix list aligned with `git-data-wipe-access.test.sh:464`, `test-apply-github-infra-mint-shape.sh:88`, and ADR-280 Decision 6 — verified 0 live conflicts across all 58 loader jobs' benign `env:` keys like `TF_VAR_terraform_version` and `RECONCILE_LATEST_POST_JQ`):
    - Shell-launch / non-exec: `BASH_ENV`, `ENV`, `SHELLOPTS`, `BASHOPTS`, `BASH_XTRACEFD`, `PS4`, `PROMPT_COMMAND`, `IFS`, `BASH_FUNC_*`, `POSIXLY_CORRECT`, `GLOBIGNORE`, `CDPATH`, `TMOUT`, `BASH_COMPAT`, `SHELL`, `INPUTRC`
    - Linker / library / TLS / proxy / Go-debug / DNS / curl / tar / path / home / runner / interpreter / git / ssh: `LD_*`, `OPENSSL_CONF`, `OPENSSL_MODULES`, `OPENSSL_ENGINES`, `GCONV_PATH`, `HTTPS_PROXY`, `HTTP_PROXY`, `ALL_PROXY`, `NO_PROXY`, `SSL_CERT_FILE`, `SSL_CERT_DIR`, `GODEBUG`, `SSLKEYLOGFILE`, `CURL_CA_BUNDLE`, `CURL_HOME`, `CURL_SSL_BACKEND`, `NETRC`, `HOSTALIASES`, `LOCALDOMAIN`, `RES_OPTIONS`, `TAR_OPTIONS`, `PATH`, `HOME`, `TMPDIR`, `XDG_CONFIG_HOME`, `GITHUB_ENV`, `GITHUB_PATH`, `RUNNER_TEMP`, `GITHUB_WORKSPACE`, `NODE_OPTIONS`, `PYTHONSTARTUP`, `PYTHONPATH`, `PYTHONHOME`, `PERL5OPT`, `PERL5LIB`, `RUBYOPT`, `GIT_SSH_COMMAND`, `GIT_EXEC_PATH`, `GIT_TEMPLATE_DIR`, `GIT_CONFIG_*`, `SSH_ASKPASS`, `SSH_AUTH_SOCK`
    - `DOPPLER_*` / `DOPPLER-*`: banned at workflow-level, job-level, and loader/broad-mint step-level unconditionally; at pre-loader step-level banned EXCEPT the explicit per-step reviewed non-steering map (`env_steering_key`):
      - `("apply-github-infra.yml", "apply", "Verify required secrets present")`: `{"DOPPLER_TOKEN_CHECK"}` (live at `apply-github-infra.yml:176`)
      - `("git-data-cutover.yml", "cutover", "Install Doppler CLI (pinned)")` & `("git-data-cutover.yml", "wipe", "Install Doppler CLI (pinned; same release and sha256 as the credential loader)")`: `{"DOPPLER_CLI_VERSION", "DOPPLER_CLI_SHA256"}`
      - `("git-data-cutover.yml", "cutover", "Verify required secrets present")`: `{"DOPPLER_TOKEN_PRESENT"}`
      - Reviewed `git-data-cutover.yml::{cutover,wipe}` read steps (`cutover[3]`, `wipe[3,5,6,7,11]`): `{"DOPPLER_TOKEN"}`

#### 4. Census Row `G8j` (Repo-Wide Doppler Tar `unset TAR_OPTIONS` Guard) in `test-infra-privileged-tier-census.sh`

- Single repo-wide owner of `unset TAR_OPTIONS` across all CI files enumerated by `G1a` (`.github/workflows/*.y*ml` and `.github/actions/**/action.y*ml` via `raw_doc` / `raw_steps`; deliberately excludes `apps/web-platform/infra/cloud-init*.yml` where `cloud-init-inngest-doppler-checks.py` pins exact `sha256sum -c - && tar xzf ...` syntax).
- `TAR_SITES_FLOOR = 8 if CHECK_GIT else 1` (so the synthetic control fixture `_ctl` with `CHECK_GIT=0` stays green after adding a compliant pinned Doppler CLI install step to `$FIX/tree/.github/actions/infra-credentials/action.yml`, while live runs enforce `>= 8`: 2 composites + 4 `scheduled-terraform-drift.yml` + `git-data-cutover.yml::wipe` + `git-data-cutover.yml::cutover`).
- Logical-line command-position matcher: split on `"\n"` (never `splitlines()`), strip `#` comments, join `\\\n` line continuations, and detect any logical line containing `tar` in command position (`(?:^|[;&|]\s*|&&\s*|\|\|\s*)tar(?:\s|$)`) alongside `doppler` (avoiding `.tar.gz` false positives on `curl`/`sha256sum`/`rm` lines). Require the matched logical line itself to begin with `tar` followed by whitespace (forbidding inline `TAR_OPTIONS=... tar` or `echo ok && tar`), and require the immediately preceding non-blank non-comment logical line to be exact `unset TAR_OPTIONS`. Fails with labeled cause `missing_unset_tar_options` or `tar_sites_floor`.

#### 5. `S.2` Closed Command Allow-List & `S.3` Body + Behavioral Gate + `S.4` Parity in `infra-credentials.test.sh`

- **`S.2` redesign:**
  - Use a lightweight Python quote-aware, `\`-continuation-joining, `[[ ... ]]`/`case`-pattern-aware tokenizer inside `p_s2` (lexing the full step body as one stream, splitting on `"\n"` never `splitlines()`, zero external parser deps) over both `run:` bodies of `.github/actions/infra-credentials/action.yml` — recursively tokenizing `$(...)`, backticks, **`<(...)`**, **`>(...)`** across all positions (including inside `[[ ... ]]`, `(( ... ))`, command arguments, and `VAR=val` assignments), and **all `trap` quoting/flag forms** (`trap '...'`, `trap "..."`, `trap cmd`, `trap -- '...'`) so `trap 'bash -c evil' EXIT`, `: < <(sh -c true)`, `[[ "$(bash -c evil)" == x ]]`, and line-continued `ba\`+`\n`+`sh` cannot bypass it. Must handle all 7 live `action.yml` syntax patterns verified by dry-run (612 command occurrences): (1) `[0-9]*>&[0-9-]+`/`<&` fd-duplication as a single redirection token (`action.yml:463`), (2) nested `'...'`/`"..."` and literal `(...)` inside `"$(...)"` (`action.yml:861,1105`), (3) leading `VAR=val` env prefixes (`DOPPLER_TOKEN=... doppler`, `while IFS= read`), (4) array literals `ARR=(...)` / `ARR+=(...)` distinct from `( cmd )` subshells (`action.yml:293,362,489`), (5) multi-line quoted `jq`/`META_FILTER` strings containing `|` / `;`, (6) indented `<fn>() {` declarations parsed per-step (`action.yml:643,695,840,854`), and (7) recursive `$(...)`/backticks inside `[[ ... ]]` and `(( ... ))` (`action.yml:892`). Emit line-numbered diagnostics naming the offending command token and `ALLOWED_CMDS` location.
  - Allow only shell keywords/builtins (`if`, `then`, `elif`, `else`, `fi`, `for`, `in`, `while`, `until`, `do`, `done`, `case`, `esac`, `[[`, `]]`, `((`, `))`, `{`, `}`, `!`, `set`, `unset`, `export`, `readonly`, `local`, `return`, `exit`, `continue`, `break`, `true`, `false`, `echo`, `printf`, `read`, `trap`, `:`), the step's own defined shell function names parsed directly from `^\s*<fn>\(\)\s*\{` declarations (19 in Step 1, 0 in Step 0), and the exact closed external-binary allow-list (100% verified union of all 13 live binaries): `{"mkdir", "curl", "sha256sum", "tar", "rm", "mktemp", "jq", "tr", "openssl", "paste", "grep", "sed", "doppler"}`.
  - **Refuse:** any variable-expanded command position (`$VAR`, `${VAR}`), any path-qualified command (`/bin/...`, `./...`), any unlisted command (`bash`, `sh`, `dash`, `zsh`, `ksh`, `env`, `exec`, `xargs`, `command`, `timeout`, `nohup`, `nice`, `stdbuf`, `setsid`, `sudo`, `awk`, `python3`, `perl`, `eval`, `source`, `.`), any `doppler` invocation whose `args[:2]` is NOT `("secrets", "download")` or `("secrets", "get")` (zero leading flags permitted, blocking `doppler run -- bash` and `doppler --debug run -- bash`), any `sed` invocation carrying `-f`/`--file`/`-i`/`--in-place` (including clustered short flags like `-nf`) or standalone/flag `e`/`w` commands (`sed 's/a/b/e'`, `sed 's/a/b/ge'`, `sed '1e sh'`, `sed -f /tmp/x`), and any `tar` invocation carrying any `--*` long flag or bundled `-I` (blocking `--to-command`, abbreviated `--to-com=sh`, `--checkpoint-action`, `--use-compress-program`, `--rsh-command`, `--rmt-command`, `--index-file`, `--filter`, `tar xIf sh`).
  - Backed by wrapper mutants in `infra-credentials.test.sh` proving ALL 6 comment-item-5 wrappers (`doppler run -- bash`, `timeout 1 bash`, `nohup sh`, `command bash`, `awk 'BEGIN{system("sh")}'`, `sed 's/a/b/e'`) plus `sed -f /tmp/x`, `: < <(sh -c true)`, `trap 'sh' EXIT`, `tar --to-command=sh`, `eval`, `exec`, and `"$CMD"` turn `S.2` RED!
- **`S.3` redesign (structural + behavioral execution + 8 deletion mutants):**
  - `p_s3` keeps the clean structural pins (`shell:` byte-equality, single `run:` step, `DOPPLER_CLI_VERSION`/`DOPPLER_CLI_SHA256` equality, `curl -q --proto =https --proto-redir =https`, and absence of literal `SHELL_LAUNCH_SMOKE_OK`; `unset TAR_OPTIONS` is owned by `G8j`).
  - Add a **local behavioral smoke execution test (`S3.exec.*`)** that extracts `shell-launch-smoke/action.yml`'s `run:` body and executes it under its parsed `shell:` with a 5-line `cp`-based `curl` stub (asserting leading `-q --proto =https --proto-redir =https`, reading `-o <dst>`, and copying a local fixture tarball containing a `#!<real-bash> -p` stub `doppler` whose sha256 is passed via `DOPPLER_CLI_VERSION`/`DOPPLER_CLI_SHA256` env — zero HTTP server rewrite, zero temp YAML copy) and **100% real `jq`** (**DO NOT stub `jq` in `infra-credentials.test.sh`**: adding a `jq` stub trips `.claude/hooks/grep-q-pipe-guard.test.sh`'s `PJ_TRIPLES=454`!) with a planted `$HOME/.jq` (`def keys: "PLANTED";`). Covers all 8 exact runtime checks verified in `shell-launch-smoke/action.yml`: (1) L29–32 `BASH_ENV` canary, (2) L33–36 `SHELLOPTS` xtrace, (3) L37–40 `BASH_FUNC_smoke_fn%%`, (4) L54–56 `HOME` move (`HOME="$(mktemp -d ...)"` — mutate the assignment block, NOT `export HOME` alone which is a no-op because `HOME` is already exported), (5) L60–65 token-less auth error, (6) L67–71 `api-host` default, (7) L73–77 `jq` `~/.jq` under moved `HOME` (killed with 100% real `jq` via a negative-control arm neutralizing Check 4 + planted `$HOME/.jq`: pristine smoke exits non-zero `not ["a"]`, Check 7 deletion mutant exits 0), and (8) L80 parted sentinel `SHELL_LAUNCH_%s_OK`:
    - Clean run -> exits 0 and prints `SHELL_LAUNCH_SMOKE_OK`.
    - Fired canary file present -> exits non-zero (`the planted BASH_ENV canary ran`).
    - Under `LOADER_SHELL_OVERRIDE="$PREFIX_SHELL"` with `SHELLOPTS=xtrace` -> exits non-zero (`xtrace is on`).
    - Under `LOADER_SHELL_OVERRIDE="$PREFIX_SHELL"` with `BASH_FUNC_smoke_fn%%` -> exits non-zero (`smoke_fn was imported`).
    - Non-default `api-host` returned by stub `doppler` -> exits non-zero (`not the default`).
    - Check-4-neutralized negative control with planted `$HOME/.jq` + real `jq` -> exits non-zero (`not ["a"]`).
    - Token-less download failing without `"you must provide a token"` -> exits non-zero (`did not fail on auth`).
    - **8 per-check deletion mutants** (plus a comment-only mutant) driven directly through `S3.exec` (~0.25s total) proving deleting OR commenting out ANY of the 8 runtime checks in `shell-launch-smoke/action.yml` turns `S3.exec` RED without brittle regex duplication!
- **`S.4` parity update (`infra-credentials.test.sh:1629-1650`):**
  - Widen workflow glob from `*.yml` to `*.yml` + `*.yaml`, add `.github/actions/mint-infra-app-token/**` to `want` paths in `p_s4` (matching `.github/workflows/shell-launch-smoke.yml`, backed by new `S4.paths-mint` mutant), and include `./.github/actions/mint-infra-app-token` callers in `p_s4`'s runner-label derivation (all 4 callers already use `ubuntu-24.04` or `ubuntu-latest`).

#### 6. `mint-infra-app-token` Hardening (`.github/actions/mint-infra-app-token/action.yml` + `test-mint-inngest-bootstrap-tag.sh`)

- Replace `shell: bash` (L70) with exact `RULED_SHELL`.
- Place ALL hardening **at the very top of `run:` BEFORE L83 input checks and BEFORE L93 `jq -nc`** (so a planted `$HOME/.jq` can never run at L93!):
  - `set -euo pipefail`
  - `umask 077` (hoisted from L122 per `gdpr-gate` suggestion so every file created under `mint_home` inherits `077`)
  - `unset TMOUT LANGUAGE`
  - `export LC_ALL=C`
  - NUL-delimited `/proc/self/environ` refusal loop allowing ONLY exact-case `DOPPLER_TOKEN`, `DOPPLER_SOURCE`, and `DOPPLER_TOKEN_TF` among `DOPPLER_*`/`DOPPLER-*` (**CRITICAL `G7f` landmine at `test-infra-privileged-tier-census.sh:2506`:** the allow-list `case` arm MUST use `continue ;;`, NEVER `: ;;`, or `G7f`'s regex captures `DOPPLER_TOKEN|DOPPLER_SOURCE|DOPPLER_TOKEN_TF` into `allowed` and fails!) and refusing proxy/CA/TLS/DNS/debug (`HTTPS_PROXY`, `HTTP_PROXY`, `ALL_PROXY`, `SSL_CERT_FILE`, `SSL_CERT_DIR`, `CURL_CA_BUNDLE`, `CURL_HOME`, `OPENSSL_ENGINES`, `HOSTALIASES`, `LOCALDOMAIN`, `RES_OPTIONS`, `GODEBUG`, `SSLKEYLOGFILE`, case-insensitive) and `LD_*`, emitting sanitized length-capped `::error::mint-infra-app-token: verdict=doppler_cli_env_refused set=...` and exiting 1 before any Doppler/`jq`/openssl/curl call.
  - `mint_home="$(mktemp -d "${RUNNER_TEMP:?}/mint-infra-app-home.XXXXXX")" || { echo "::error::mint-infra-app-token: verdict=loader_home_unavailable — could not create a fresh HOME under RUNNER_TEMP. Refused."; exit 1; }`
  - `HOME="$mint_home"; export HOME`
  - Unified `EXIT` trap deleting `APP_PEM_FILE` FIRST and guarding both commands under `set -e`: `APP_PEM_FILE=""; trap '[[ -n "${APP_PEM_FILE:-}" ]] && rm -f -- "$APP_PEM_FILE" || true; rm -rf -- "$mint_home" || true' EXIT` (remove the old duplicate trap at L126).
  - Change L123 `APP_PEM_FILE=$(mktemp -p "$RUNNER_TEMP" soleur-infra-app-pem.XXXXXX)` to `APP_PEM_FILE=$(mktemp -p "${RUNNER_TEMP:?}" soleur-infra-app-pem.XXXXXX)`.
- Update `.github/scripts/test/test-mint-inngest-bootstrap-tag.sh`:
  - Rename the test stub's internal env vars `DOPPLER_LOG` and `DOPPLER_EXPECT_PROJECT` (L1654–1727) to `MINT_DOPPLER_LOG` and `MINT_EXPECT_PROJECT` so the test harness itself does not trip the deny-by-default `DOPPLER_*` refusal.
  - L1835: assert `st.get("shell") == loader_shell` (read from `.github/actions/infra-credentials/action.yml`, not a drifted duplicate literal!).
  - L1701 (`run_comp`, L1694–1702): execute `mint` under the parsed `shell:` argv (via `shell_argv` split), not hardcoded `bash --noprofile --norc -eo pipefail`; use a per-run `RUNNER_TEMP` subdir when asserting `mint_home` cleanup.
  - Add behavioral tests + mutants: `BASH_ENV`, `SHELLOPTS=xtrace`, `BASH_FUNC_jq%%` inert; `DOPPLER_TOKEN_TF=<standin>` must-PASS (simulating `apply-github-infra.yml::apply[3]->[5]`); `DOPPLER_API_HOST`/`DOPPLER_DEBUG`/`doppler_token`/`HTTPS_PROXY`/`LD_DEBUG` refused (`verdict=doppler_cli_env_refused`, 0 Doppler calls); planted `$HOME/.jq` isolated BEFORE L93 `jq` and `mint_home` removed on exit (including when `APP_PEM_FILE` exists); unset `RUNNER_TEMP` fails closed; raise `MIN_ASSERTIONS` (L99, currently `674`) to exact measured count.
  - **CPO verification note (source-verified 2026-12-12):** Inspected upstream `DopplerHQ/cli-action` `action.yml` and `bin/index.js` at exact pinned SHA `5351693ec144fc7f7a2d30025061acfc3c53c47c` via `gh api`: 0 occurrences of `GITHUB_ENV`, `exportVariable`, or `DOPPLER_*` exports (installs `/usr/bin/doppler` only), confirming the 3 non-loader narrow `mint-infra-app-token` callers will not fail-close on merge.

### Files to Edit

1. `.github/actions/infra-credentials/action.yml` — upgrade `shell:` (2 steps) to `RULED_SHELL`, add `curl -q --proto =https --proto-redir =https`, replace named env check with `/proc/self/environ` deny-by-default refusal (exact-case `DOPPLER_TOKEN_TF_OPT_IN`/`DOPPLER_TOKEN_TF` allow-list + proxy/CA + `LD_*`), replace `legacy_err_file` bare `mktemp` (L687) by reusing `new_err_file`, update header comment removing closed `#13696` items.
2. `.github/actions/shell-launch-smoke/action.yml` — upgrade `shell:` to byte-identical `RULED_SHELL`, mirror `curl -q --proto =https --proto-redir =https`.
3. `.github/workflows/shell-launch-smoke.yml` — add `paths:` entry for `.github/actions/mint-infra-app-token/**` (pinned by `S.4`).
4. `.github/actions/mint-infra-app-token/action.yml` — upgrade `shell:` to byte-identical `RULED_SHELL`, hoist `umask 077`, add `unset TMOUT LANGUAGE; export LC_ALL=C`, `/proc/self/environ` deny-by-default refusal (exact-case `DOPPLER_TOKEN`/`DOPPLER_SOURCE`/`DOPPLER_TOKEN_TF` allow-list + proxy/CA + `LD_*`), fresh `HOME` before L83/L93 `jq` + unified `EXIT` trap (`APP_PEM_FILE` first, both `|| true`), `${RUNNER_TEMP:?}` on `APP_PEM_FILE`.
5. `.github/workflows/cutover-inngest.yml` — remove redundant `uses: dopplerhq/cli-action@014df23b...` step (`cutover` `[1]`, L146–147) and update its inline comment noting unconditional narrow loader `[2]` installs pinned Doppler CLI 3.75.3 on every op.
6. `.github/workflows/git-data-cutover.yml` — replace `uses: DopplerHQ/cli-action@5351693e...` in `cutover` (`id: doppler`, L203–205) with pinned Doppler CLI 3.75.3 inline tar install renamed to `Install Doppler CLI (pinned)` (preserving `id: doppler`, with `curl -q --proto =https --proto-redir =https`, sha256 pin, `unset TAR_OPTIONS`), AND add `unset TAR_OPTIONS` before `tar xzf` in `wipe` (L988, preserving existing `--connect-timeout 20 --max-time 120` pinned by `git-data-wipe-access.test.sh:1995-1996`).
7. `.github/workflows/scheduled-terraform-drift.yml` — add `unset TAR_OPTIONS` immediately before `tar xzf` in all 4 lockstep `doppler_cli` steps (lines 2648, 3276, 4062, 4625; no `shell:` key added; preserve existing `--connect-timeout 20 --max-time 120` pinned by `sole-copy-drift-check.test.sh:476,671`).
8. `tests/scripts/test-infra-privileged-tier-census.sh` — add `_G8StrLoader` duplicate-key rejection, `G8i` (S5 3-layer pre-loader step allow-list over 27 steps / 13 jobs extending through broad `mint-infra-app-token` + static audit of `cf-tunnel-ssh-bridge/action.yml` + `{None, "bash"}` `step.shell` ban + `idx <= last_protected_idx` ADR-280-aligned env steering ban + `CHECK_GIT=1` staleness check + `# MAINTAINING G8i:` diagnostics) and `G8j` (CI-scoped command-position Doppler tar `unset TAR_OPTIONS` guard with `TAR_SITES_FLOOR = 8 if CHECK_GIT else 1`), add a compliant Doppler install step to `$FIX/tree/.github/actions/infra-credentials/action.yml`, labeled-cause (`g8_cause`) mutants for every clause, and re-measured `CENSUS_ROWS`, `MUTANT_FLOOR`, and `FLOOR`.
9. `.github/actions/infra-credentials/infra-credentials.test.sh` — update `RULED_SHELL`, `E9_NAMES` (all 3 sites at L1383–1400 with empty `LD_*` parent values), `M3_SHELL`, `M5.*` (7-row matrix for original 6, `p_e9`-only for new 9), `G1.5.*`, `G1.7`, `G2.2d`/`G2.2e.*`, `D1–D5` curl stub (`--proto =https -> =http` after raw argv log) + `DL_ARGV_WANT`; add `H2c`/`H2d` deny-by-default `/proc/self/environ` (`DOPPLER_*`/`LD_*`/`GODEBUG`/`SSLKEYLOGFILE`) + `DOPPLER_TOKEN_TF` must-PASS + `H5b` Arm 1 fd-2 target & `EXIT` cleanup + `mktemp` mutant; replace `S.2` with quote/continuation/`[[ ]]`/`case`/`<(...)`/`>(...)`/`trap`-aware closed command allow-list + wrapper/`sed -f`/`<(...)`/`trap`/`tar` mutants; extend `S.3` with `S3.exec.*` (`cp` curl stub + real `jq` + 8 behavioral deletion mutants + `xtrace`/`smoke_fn` negative controls); update `S.4` (`*.yml`/`*.yaml` glob, `mint-infra-app-token` path + `S4.paths-mint` mutant + runner labels); update `MIN_ASSERTIONS` to exact measured count.
10. `tests/scripts/test-cf-account-migration-scope.sh` — derive `RULED_SHELL` from `.github/actions/infra-credentials/action.yml` (L456) and update `drive_row` sed anchors (L610–612) to `/usr/bin/env ... /usr/bin/bash`.
11. `.github/scripts/test/test-mint-inngest-bootstrap-tag.sh` — rename stub env vars `DOPPLER_LOG`/`DOPPLER_EXPECT_PROJECT` -> `MINT_DOPPLER_LOG`/`MINT_EXPECT_PROJECT`, update `comp.shape:exact` (L1835, passing `$REPO_ROOT/.github/actions/infra-credentials/action.yml` at BOTH L1841 and L1853) to pin `mint-infra-app-token` `shell:` byte-identical to `infra-credentials`, switch `CBIN/doppler` (L1666) and `CBIN/curl` (L1679) to `#!<bash> -p`, run `run_comp` (L1701) hermetically via `env -i` under parsed `shell:`, add behavioral tests (incl. `DOPPLER_TOKEN_TF` must-PASS, pre-L93 `$HOME/.jq` isolation, `APP_PEM_FILE`-first trap cleanup with per-run `RUNNER_TEMP`) + mutants, and raise `MIN_ASSERTIONS` (L99) to exact measured count.
12. `apps/web-platform/infra/git-data-cutover-access.test.sh` — update `AC9 pins` at L2223–2224 from `len(remote) == 4` ("three checkouts and the Doppler install") to `len(remote) == 3` ("three checkouts") because `git-data-cutover.yml::cutover` replaces `uses: DopplerHQ/cli-action` with an inline pinned tar `run:` step (`D-6` at L2012/L2031-2033 requires no change).
13. `knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md` — append `2026-12-12 (#13696)` amendment-log entry recording S5 (`G8i`), `G8j`, upgraded `RULED_SHELL`, `/proc/self/environ` deny-by-default refusals, `mint-infra-app-token` hardening, `S.2`/`S.3` closure, closed-by-S5 residuals, and unblocking of `#13199`.
14. `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` — update the `#13627`/`#13696` loader shell hardening section (L972–987) with the upgraded `RULED_SHELL`, S5 `G8i`/`G8j` census rows, `mint-infra-app-token` parity, and closed residual status.

### Files to Create

None (all deliverables extend existing actions, workflows, tests, ADR-241, and runbook).

### Implementation Phases

#### Phase 1: Loader, Smoke & `mint-infra-app-token` Hardening (RED → GREEN)

- Write/update RED tests first in `.github/actions/infra-credentials/infra-credentials.test.sh`, `tests/scripts/test-cf-account-migration-scope.sh`, and `.github/scripts/test/test-mint-inngest-bootstrap-tag.sh` (new `RULED_SHELL`, `E9` 15-var strip, `H2c`/`H2d` deny-by-default `/proc/self/environ` refusal, `H5b` legacy `.err` cleanup under `${RUNNER_TEMP:?}`, `D5` `curl -q --proto =https --proto-redir =https`, `S.2` closed command allow-list + wrapper mutants, `S.3` 8-check deletion mutants + local smoke execution, and `mint-infra-app-token` shell/env/HOME behavioral + mutant rows).
- Update `.github/actions/infra-credentials/action.yml`, `.github/actions/shell-launch-smoke/action.yml`, `.github/workflows/shell-launch-smoke.yml`, and `.github/actions/mint-infra-app-token/action.yml`.
- Verify GREEN: `infra-credentials.test.sh`, `test-cf-account-migration-scope.sh`, `test-mint-inngest-bootstrap-tag.sh`, `test-bump-inngest-bootstrap-pin.sh`, `tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh`.

#### Phase 2: Workflow Cleanup & Inline Doppler Tar `unset TAR_OPTIONS` (RED → GREEN)

- Remove redundant `dopplerhq/cli-action` from `.github/workflows/cutover-inngest.yml::cutover`.
- Replace `DopplerHQ/cli-action` in `.github/workflows/git-data-cutover.yml::cutover` (`id: doppler`, renamed to `Install Doppler CLI (pinned)`) with pinned Doppler CLI 3.75.3 tar install (`curl -q --proto =https --proto-redir =https`, sha256 check, `unset TAR_OPTIONS`), add `unset TAR_OPTIONS` before `tar xzf` in `git-data-cutover.yml::wipe` (L988), and update `apps/web-platform/infra/git-data-cutover-access.test.sh:2223-2224` (`AC9 pins`: `len(remote) == 4 -> 3`).
- Add `unset TAR_OPTIONS` immediately before `tar xzf` in all 4 lockstep `scheduled-terraform-drift.yml` `doppler_cli` steps (lines 2648, 3276, 4062, 4625).
- Verify GREEN: `apps/web-platform/infra/cutover-inngest-workflow.test.sh`, `apps/web-platform/infra/git-data-cutover-access.test.sh`, `apps/web-platform/infra/git-data-wipe-access.test.sh`, `plugins/soleur/test/sole-copy-drift-check.test.sh`, `plugins/soleur/test/deploy-channel-absent-check.test.sh`, `plugins/soleur/test/token-drift-workflow-causes.test.sh`.

#### Phase 3: Census Guards `G8i` (S5) and `G8j` (Tar `TAR_OPTIONS`) + Mutants

- Add `G8i` and `G8j` to `tests/scripts/test-infra-privileged-tier-census.sh` with synthetic fixture coverage, exact labeled-cause (`g8_cause`) mutants for every clause in the Guard Contract below, and re-measured `CENSUS_ROWS` (`61 -> 63`), `MUTANT_FLOOR`, and `FLOOR`.
- Verify GREEN: `tests/scripts/test-infra-privileged-tier-census.sh`.

#### Phase 4: ADR-241, Runbook, Follow-Up Issue & Full Affected Verification

- Append `2026-12-12 (#13696)` amendment-log entry to ADR-241 (preserving all prior dated entries byte-identically) and update `infra-credential-tiers-8209.md`.
- File low-priority non-gating follow-up issue for replacing `DopplerHQ/cli-action` in the 3 non-loader `mint-infra-app-token` callers (`build-inngest-bootstrap-image.yml`, `mint-inngest-bootstrap-tag.yml`, `weakness-miner.yml`) per CTO R4 dissent (`--milestone "Post-MVP / Later"`).
- Run meta-guards and affected suites: `scripts/guard-vacuity-floor.test.sh`, `plugins/soleur/test/fixture-relative-assert.test.sh`, `.claude/hooks/grep-q-pipe-guard.test.sh`, `plugins/soleur/test/workflow-file-size.test.ts`, `plugins/soleur/test/c4-count-parity.test.sh`, and `scripts/test-all.sh --affected` (with `setsid -w ... </dev/null` for `lint-shell-trace-credential-refusal.test.sh` and `env -u LINES` for `token-sweep-preflight.sh`).
- Confirm `shell-launch-smoke.yml` passes GREEN on BOTH `ubuntu-24.04` and `ubuntu-latest` on the PR head SHA before merge.

## Alternative Approaches Considered

| Approach | Why Considered | Why Rejected |
|---|---|---|
| S5 census row + remove 2 `cli-action` steps only (CTO R1 Option B) | Smaller diff; `#13696` body notes S5 closes hosted-runner pre-loader planting | Leaves `mint-infra-app-token` on plain `shell: bash` (comment item 2, including 3 non-loader callers), leaves 5 inline Doppler installs without `unset TAR_OPTIONS` (item 3), and leaves `S.2`/`S.3` blind spots open (items 5–6). |
| Move all 11 repo-owned pre-loader `run:` steps after the loader (CTO R1 Option C) | Strictest possible pre-loader set (`checkout` + `setup-terraform` only) | Breaks fail-closed pre-credential refusal gates (`workspaces_luks_recut`, `apply-git-data-root-key`, `bastion-host-replace`), violates ADR-241:1077-1083 (`git-data-cutover`), and forces splitting `apply-web-platform-infra.yml` under its 196-byte ADR-231 ceiling. |
| Move `setup-bun`/`setup-node`/`npm ci --ignore-scripts` after loader in `heartbeat-live-reconcile` (CTO R2 Option B) | Removes third-party JS setup from pre-loader set | Directly increases Tier-B credential exposure by handing all loader-exported `$GITHUB_ENV` secrets to `setup-bun`, `setup-node` (and its post-step cache upload), and `npm ci`. |
| Rewrite `${RUNNER_TEMP}/doppler-cli` to `mktemp -d` and add a test-bypassed `PATH` reset (CTO R3 Option B) | Literal completion of every bullet in `#13696` body | Hard-coupled to `lb-weight-gate-with-marker.sh` (`seam:dbin-exact`) + 4 test suites and ~300 `PATH`-stubbed tests; creates test/prod divergence for zero incremental gain under S5. |
| Replace `DopplerHQ/cli-action` in 3 non-loader narrow `mint-infra-app-token` callers in this PR | Completes unpinned `cli-action` elimination on `mint-infra-app-token` callers | Out of `#13696` loader scope (those 3 jobs hold narrow `DOPPLER_TOKEN_INFRA_APP`, not `DOPPLER_TOKEN_INFRA_PRIVILEGED`); deferred to a tracked low-priority follow-up issue not gating `#13199` (CTO R4 dissent). |

## User-Brand Impact

- **If this lands broken, the user experiences:** Production infrastructure apply, release deploy (`web-platform-release.yml`), Inngest/database recovery, or drift monitoring fails closed at the `infra-credentials` or `mint-infra-app-token` step (`verdict=doppler_cli_env_refused`, shell launch error, or `mint-infra-app-token` exit 1), blocking security patches and deployments for every hosted workspace user.
- **If this leaks, the user's data and production infrastructure are exposed via:** A pre-loader supply-chain or env-steering hijack in any Tier-B loader job or `mint-infra-app-token` step exfiltrating `DOPPLER_TOKEN_INFRA_PRIVILEGED` (or `DOPPLER_TOKEN_R2_ACCOUNT_TOKENS` / `DOPPLER_TOKEN_TF`), granting read/write access to production Hetzner hosts, LUKS escrow buckets, R2 Terraform state, and GitHub App administration tokens protecting every user's repositories and secrets.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Tier-B infrastructure credentials guard production compute, encrypted workspace volumes, and state buckets for all hosted users, so a single credential compromise is a brand-ending security incident rather than an aggregate defect.

*(Per Plan Phase 2.6 Step 3: `requires_cpo_signoff: true` is declared in frontmatter, plan-time CPO sign-off is obtained in Domain Review below, and `soleur:engineering:review:user-impact-reviewer` is required at review time.)*

## Observability

```yaml
liveness_signal:
  what: "CI census rows G8i/G8j (test-infra-privileged-tier-census.sh), loader suite rows S.1-S.4/E1-E9/H1-H6 (infra-credentials.test.sh), mint suite (test-mint-inngest-bootstrap-tag.sh), and live PR runner verification (shell-launch-smoke.yml on ubuntu-24.04 and ubuntu-latest)"
  cadence: "per-PR and per-push to main (plus every runtime loader/mint invocation emitting structured ::notice:: / ::error:: verdict= annotations)"
  alert_target: "GitHub Actions required check failure on PRs (Layer 5 CI gate) and GitHub Actions workflow failure / Sentry cron monitor & Better Stack alerts on scheduled/apply runs (Layer 5/6)"
  configured_in: "tests/scripts/test-infra-privileged-tier-census.sh (G8i/G8j), .github/actions/infra-credentials/infra-credentials.test.sh (S.1-S.4/E/H/D), .github/scripts/test/test-mint-inngest-bootstrap-tag.sh, and .github/workflows/shell-launch-smoke.yml"

error_reporting:
  destination: "GitHub Actions step annotations (::error title=infra-privileged:: and ::error::mint-infra-app-token:) plus calling workflow Sentry/email failure paths (Layer 5/6)"
  fail_loud: "verdict=doppler_cli_env_refused set=<sanitized-names> (exit 1 before any Doppler call), verdict=loader_home_unavailable (exit 1), verdict=legacy_read_failed cause=runner_temp (exit 1 via new_err_file), and census FAIL rows G8i/G8j naming the offending workflow, job, step, and labeled cause"

failure_modes:
  - mode: "Unreviewed or unpinned pre-loader step or steering env key added to any loader job"
    detection: "Layer 5 CI required check runs tests/scripts/test-infra-privileged-tier-census.sh row G8i and fails with labeled cause (uses_not_allowlisted / run_not_allowlisted / github_env_write / github_path_write / sudo_invoked / env_steering_key)"
    alert_route: "PR merge blocked by required CI check"
  - mode: "Inline Doppler CLI tar install omits unset TAR_OPTIONS"
    detection: "Layer 5 CI required check runs tests/scripts/test-infra-privileged-tier-census.sh row G8j and fails with missing_unset_tar_options"
    alert_route: "PR merge blocked by required CI check"
  - mode: "Ubuntu runner image change breaks /usr/bin/env ... /usr/bin/bash RULED_SHELL or curl -q --proto =https flags"
    detection: "Layer 5 PR workflow .github/workflows/shell-launch-smoke.yml runs the exact RULED_SHELL and curl install on both ubuntu-24.04 and ubuntu-latest and fails loudly if canary fires or SHELL_LAUNCH_SMOKE_OK is absent"
    alert_route: "PR merge hold (smoke check red on PR head SHA) and runtime step failure annotation on main"
  - mode: "Unexpected DOPPLER_* / proxy / CA / LD_* env var present at runtime in infra-credentials load or mint-infra-app-token"
    detection: "In-step /proc/self/environ scan emits ::error:: ... verdict=doppler_cli_env_refused set=<names> and exits 1 before any Doppler or jq call (Layer 6 runtime)"
    alert_route: "GitHub Actions workflow failure notification / scheduled-drift failure alert"
  - mode: "Wrapper command added to infra-credentials body or assertion deleted from shell-launch-smoke/action.yml"
    detection: "Layer 5 CI runs .github/actions/infra-credentials/infra-credentials.test.sh rows S.2 (closed command allow-list) and S.3 (8-check deletion mutants + local behavioral execution)"
    alert_route: "PR merge blocked by required CI check"

logs:
  where: "GitHub Actions workflow run logs and step annotations (zero secret values logged; env refusal logs sanitized key names only)"
  retention: "GitHub Actions default 90-day log retention"

discoverability_test:
  command: grep -cF '/usr/bin/env -u BASH_ENV -u SHELLOPTS -u BASH_XTRACEFD -u ENV -u BASHOPTS -u PS4 -u POSIXLY_CORRECT -u GLOBIGNORE -u CDPATH -u OPENSSL_CONF -u OPENSSL_MODULES -u GCONV_PATH -u LD_PRELOAD -u LD_LIBRARY_PATH -u LD_AUDIT /usr/bin/bash --noprofile --norc -p -eo pipefail {0}' .github/actions/infra-credentials/action.yml .github/actions/mint-infra-app-token/action.yml .github/actions/shell-launch-smoke/action.yml
  expected_output: ".github/actions/infra-credentials/action.yml:2"
```

## Guard Contract

### Guard 1 — S5 Pre-Loader Step Allow-List & Env Steering Ban (`G8i`)

**Property.** Every step preceding any `./.github/actions/infra-credentials` call in every loader job runs only closed-allow-listed 40-hex SHA-pinned `uses:` actions or closed-allow-listed repo-owned `run:` steps that satisfy static body invariants, and no workflow, job, or pre-loader step `env:` sets any shell-launch, linker, or loader-steering variable.

**Assembly.** All `.github/workflows/*.y*ml` files enumerated by `G1a` (`raw_doc` / `raw_steps(j)` under duplicate-key-rejecting `_G8StrLoader`), quantifying over every job where `is_loader(uses)` matches at least one step (cross-checked for exact set equality against `G1j`'s loader job set), every non-loader/non-broad-mint step at index `< max(loader_indices + broad_mint_indices)` (including `{None, "bash"}` `step.shell` check and static audit of allow-listed local composite `cf-tunnel-ssh-bridge/action.yml`), plus `workflow.env`, `job.env`, `defaults.run.shell`, and `step.env` (fail-closed on non-dict) for all `idx <= max(loader_indices + broad_mint_indices)`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add an unpinned `uses: DopplerHQ/cli-action@v4` before the loader in a compliant loader job | RED (`G8i`, `uses_not_allowlisted`) |
| 2 | Add a job-scoped action (`oven-sh/setup-bun@3d267786...`) before the loader in a DIFFERENT loader job (not `heartbeat-live-reconcile`) | RED (`G8i`, `uses_not_allowlisted`) |
| 3 | Add an unlisted `run:` step before a loader job (second member after a compliant first) | RED (`G8i`, `run_not_allowlisted`) |
| 4 | Insert `echo "FOO=1" >> "$GITHUB_ENV"` or `sudo true` inside an allow-listed pre-loader `run:` step (precondition holds — name is allow-listed — property fails) | RED (`G8i`, `github_env_write` / `sudo_invoked`) |
| 5 | Drop `--ignore-scripts` from `heartbeat-live-reconcile`'s `Install dependencies` pre-loader `run:` step | RED (`G8i`, `npm_missing_ignore_scripts`) |
| 6 | Add `LD_PRELOAD: /tmp/x.so` or `BASH_ENV: /tmp/x` or `DOPPLER_API_HOST: https://evil` in `workflow.env`, `job.env`, a pre-loader `step.env`, or the loader step's own `env:`, OR set `step.shell: python {0}` on an allow-listed pre-loader `run:` step | RED (`G8i`, `env_steering_key` / `step_shell_not_allowed`) |
| 7 | Guard dispatch vacuity: mutate `G8i`'s loader selector to match 0 jobs (or drop `g8i_checked_jobs == g1j_loader_jobs` parity) | RED (`G8i`, `loader_set_mismatch` / `0 checked`) |
| 8 | Suite harness row: inject a YAML syntax error into the fixture and verify `g8_cause` rejects an unlabeled/parse-only failure as not proving `uses_not_allowlisted` | RED (harness) |
| 9 | Non-canonical must-PASS input: a second loader job with `actions/checkout@34e11487...` + `hashicorp/setup-terraform@5e8dbf3c...` and benign non-steering `env: { RUN_MODE: dry }` | PASS (`G8i`) |

**Anchor.** `G8i`'s job population is derived from `raw_steps` and cross-checked for exact set equality against `G1j`'s loader job set; `CENSUS_ROWS`, exact `MUTANT_FLOOR`, and `FLOOR` prevent silently dropping the row or its mutants.

### Guard 2 — Repo-Wide Doppler Tar `unset TAR_OPTIONS` (`G8j`)

**Property.** Every `run:` step across `.github/workflows/*.y*ml` and `.github/actions/**/action.y*ml` that invokes `tar` on a Doppler archive runs `unset TAR_OPTIONS` as the immediately preceding non-comment command line.

**Assembly.** All workflow and composite-action files enumerated by `G1a` (`raw_doc` / `raw_steps`; excludes `apps/web-platform/infra/cloud-init*.yml`), scanning every `run:` step's comment-stripped `\\\n`-joined logical lines for `tar` in command position referencing `doppler`, with `TAR_SITES_FLOOR = 8 if CHECK_GIT else 1` (live: 2 composites + 4 `scheduled-terraform-drift.yml` + `git-data-cutover.yml::wipe` + `git-data-cutover.yml::cutover`; synthetic `_ctl`: 1 compliant install step in `$FIX/tree/.github/actions/infra-credentials/action.yml`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete `unset TAR_OPTIONS` from one inline Doppler install in `scheduled-terraform-drift.yml` or `git-data-cutover.yml` | RED (`G8j`, `missing_unset_tar_options`) |
| 2 | Reorder `unset TAR_OPTIONS` to appear AFTER `tar xzf` (order-sensitive row, not delete-only) | RED (`G8j`, `missing_unset_tar_options`) |
| 3 | Add a second compliant Doppler tar install followed by a third non-compliant one in the same workflow (stops-at-first check) | RED (`G8j`, `missing_unset_tar_options`) |
| 4 | Insert a command (`echo ok`) between `unset TAR_OPTIONS` and `tar xzf` (precondition `unset TAR_OPTIONS` present, adjacency property fails) | RED (`G8j`, `missing_unset_tar_options`) |
| 5 | Guard dispatch vacuity: mutate the tar detector regex to match 0 sites | RED (`G8j`, `tar_sites_floor`) |
| 6 | Non-canonical must-PASS input: `unset TAR_OPTIONS` followed by a `# comment` and blank line then `tar xzf "$d/doppler.tar.gz" -C "$d" doppler` | PASS (`G8j`) |

**Anchor.** Floor `tar_sites_checked >= 8` is pinned against the repo's 8 real tar-extract sites plus `CENSUS_ROWS` and `MUTANT_FLOOR`.

### Guard 3 — Loader Body Closed Command Allow-List (`S.2`)

**Property.** Neither `run:` body of `.github/actions/infra-credentials/action.yml` invokes any command outside the closed allow-list of shell builtins (including `trap`), file-defined functions, and exact external binaries (`mkdir`, `curl`, `sha256sum`, `tar`, `rm`, `mktemp`, `jq`, `tr`, `openssl`, `paste`, `grep`, `sed`, `doppler`), and neither invokes `doppler run`, `sed` with `e`/`w`/`-f`/`--file`/`-i`, nor `tar` exec flags (`--to-command`, `--checkpoint-action`, `--use-compress-program`, `-I`, `--rsh-command`, `--filter`).

**Assembly.** `p_s2` in `.github/actions/infra-credentials/infra-credentials.test.sh`, running a quote/continuation/`[[ ]]`/`case`/`<(...)`/`>(...)`/`trap`-aware Python tokenizer over both `run:` bodies of `.github/actions/infra-credentials/action.yml` (recursively inspecting `$(...)`, backticks, `<(...)`, `>(...)`, and all `trap` quoting/flag forms) plus sub-argument inspection for `doppler`, `sed`, and `tar`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Insert each comment-item-5 wrapper (`doppler run -- bash`, `timeout 1 bash`, `nohup sh`, `command bash`, `awk 'BEGIN{system("sh")}'`, `sed 's/a/b/e'`) plus `sed -f /tmp/x`, `: < <(sh -c true)`, `trap 'sh' EXIT`, and `tar --to-command=sh` into `load` (10 separate mutants) | RED (`S.2` on all 10) |
| 2 | Insert a variable-expanded command position (`"$CMD"`) or path-qualified command (`/usr/bin/env true`) after compliant commands (second-member check) | RED (`S.2`) |
| 3 | Guard dispatch vacuity: empty both `run:` bodies (0 commands extracted) -> `S.2` must fail on `commands_checked < MIN` | RED (`S.2`) |
| 4 | Suite harness row: pass an unknown predicate name to `static_mutant` -> `declare -F` refusal (`HX.r2-dispatch`) catches it instead of scoring rc 127 as a pass | RED (harness) |
| 5 | Non-canonical must-PASS input: add an allow-listed `rm -f -- "$ERR_FILE"` and `doppler secrets get` in a copied `action.yml` | PASS (`S.2`) |

**Anchor.** Exact `MIN_ASSERTIONS` floor in `infra-credentials.test.sh` (swept by `scripts/guard-vacuity-floor.test.sh`) plus `S.2`'s non-zero extracted-command floor.

### Guard 4 — Smoke Composite Body & Behavioral Assertion Gate (`S.3`)

**Property.** `.github/actions/shell-launch-smoke/action.yml` carries byte-identical `RULED_SHELL`, pinned Doppler CLI version/sha256, `curl -q --proto =https --proto-redir =https`, `unset TAR_OPTIONS`, and all 8 live runtime assertions whose failure arms each exit non-zero when executed under the parsed shell.

**Assembly.** `p_s3` (static structural checks + 8 per-check deletion mutants) and `S3.exec.*` (local behavioral execution of the extracted smoke body under `shell_argv` with stubbed `curl`/`doppler`/`jq`) in `.github/actions/infra-credentials/infra-credentials.test.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete ANY single one of the 8 runtime checks in `shell-launch-smoke/action.yml` (BASH_ENV canary, `$-` xtrace, `smoke_fn`, `HOME` move, token-less auth check, `api-host` check, `jq` `~/.jq` check, parted sentinel) — 8 separate mutants | RED (`S.3` on all 8) |
| 2 | Keep the check text inside a `#` comment while deleting the live `if` block (precondition text exists, property fails) | RED (`S.3` static comment-stripped check AND `S3.exec.*`) |
| 3 | Add a second `run:` step to `shell-launch-smoke/action.yml` after the compliant first step | RED (`S.3`) |
| 4 | Run `S3.exec` with a fired canary file / non-default `api-host` / poisoned `jq` / bad auth stderr -> assert non-zero exit | RED (exit != 0) -> PASS for behavioral assertion |
| 5 | Guard dispatch vacuity: stub `S3.exec`'s smoke body to `exit 0` unconditionally -> negative-control arm fails because fired canary must exit non-zero | RED (`S3.exec`) |
| 6 | Non-canonical must-PASS input: add an extra `# comment` line and reorder two independent checks inside `shell-launch-smoke/action.yml` | PASS (`S.3` & `S3.exec`) |

**Anchor.** `MIN_ASSERTIONS` floor in `infra-credentials.test.sh` + live PR execution of `.github/workflows/shell-launch-smoke.yml` on `ubuntu-24.04` and `ubuntu-latest`.

### Guard 5 — `mint-infra-app-token` Hardened Shell, Env & HOME Gate

**Property.** `.github/actions/mint-infra-app-token/action.yml` launches under a `shell:` byte-identical to `infra-credentials/action.yml`'s `RULED_SHELL`, refuses any non-allow-listed `DOPPLER_*`/`DOPPLER-*` (outside exact-case `{DOPPLER_TOKEN, DOPPLER_SOURCE, DOPPLER_TOKEN_TF}`), proxy/CA, or `LD_*` env var before any Doppler or `jq` call, isolates `HOME` under `${RUNNER_TEMP:?}` before L83/L93 `jq`, and cleans `APP_PEM_FILE` first then `mint_home` (both `|| true`) on exit.

**Assembly.** `comp.shape:exact` and behavioral/mutant rows in `.github/scripts/test/test-mint-inngest-bootstrap-tag.sh` (reading `RULED_SHELL` directly from `.github/actions/infra-credentials/action.yml` and executing `run_comp` at L1701 under the parsed `shell:` argv).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Revert `mint-infra-app-token/action.yml` `shell:` back to `bash` (or drop `-p` / any `-u` flag) | RED (`comp.shape:exact` & behavioral `BASH_ENV`/`BASH_FUNC_*` rows) |
| 2 | Drop the `/proc/self/environ` refusal loop in `mint-infra-app-token/action.yml` while keeping `shell:` intact (precondition holds, property fails) | RED (behavioral `DOPPLER_API_HOST`/`DOPPLER_DEBUG`/`HTTPS_PROXY`/`LD_DEBUG` rows) |
| 3 | Drop `export HOME` or the `mint_home` removal from the `EXIT` trap (or add a second `trap` that overwrites the first) | RED (planted `$HOME/.jq` isolation row & post-exit `mint_home` cleanup row) |
| 4 | Add a second unhardened `run:` step after the compliant `mint` step | RED (`comp.shape:exact`) |
| 5 | Guard dispatch vacuity: run behavioral test with `mint` stubbed to exit 0 unconditionally -> refusal rows fail because `DOPPLER_API_HOST` must exit 1 with `verdict=doppler_cli_env_refused` | RED (behavioral suite) |
| 6 | Non-canonical must-PASS input: benign extra env var `CI_TRACE_NOTE=1` AND `DOPPLER_TOKEN_TF=dp.pt.tierAplaceholderNotARealToken0000000000` (simulating `apply-github-infra.yml::apply[3]->[5]`) with valid `DOPPLER_TOKEN` + `DOPPLER_SOURCE=soleur-infra-app` | PASS (behavioral suite) |

**Anchor.** `shell:` is compared directly against `.github/actions/infra-credentials/action.yml` (no duplicate hardcoded copy in `test-mint-inngest-bootstrap-tag.sh`), and `GITHUB_SCRIPTS_SUITE_PATHS` (`scripts/lib/test-relevance-paths.sh:498`) arms `.github/scripts/test/run-all.sh` on any `.github/` diff.

## Architecture Decision (ADR/C4)

### ADR

Append a `2026-12-12 (#13696)` amendment-log entry to `knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md` (no new ADR ordinal, per CTO R7). Preserve all prior dated amendment sentences byte-identically. Record:

- The S5 3-layer pre-loader trust boundary (`G8i`) and repo-wide Doppler tar `unset TAR_OPTIONS` guard (`G8j`);
- The upgraded absolute `RULED_SHELL`, `/proc/self/environ` deny-by-default env refusal, `curl -q --proto =https --proto-redir =https`, and legacy `.err` cleanup;
- `mint-infra-app-token` parity hardening;
- `S.2` closed command allow-list and `S.3` smoke body/behavioral enforcement;
- Explicitly closed-by-S5 residuals (body `PATH` reset, `mktemp -d` doppler-cli dir, `BASH_FUNC_*` refusal in `load`, the 12 allow-listed repo-owned pre-loader jobs, and `wipe`'s audited `cf-tunnel-ssh-bridge` pre-loader `sudo`/`cloudflared`), plus cross-reference to `#10431` (shared pinned Doppler CLI install) and the non-gating follow-up for 3 narrow non-loader `mint-infra-app-token` callers;
- Closure of `#13696` as the `#13199` R2 cutover gate.

### C4 views

No C4 `.c4` edits required. All three model files (`knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `spec.c4`) were read in full and checked against every entity touched by this plan:

- **External human actors checked:** `founder`, `contributor` — unchanged (no new actor or operator surface).
- **External systems / vendors checked:** `github`, `doppler`, `cloudflare`, `hetzner` — all already modeled; no new external service or registry edge added.
- **Containers / data stores checked:** `platform.infra.*`, `github -> doppler` Tier-B and narrow edges (`model.c4:919-937`), `github -> soleurMarketplace` (`model.c4:815`) — no container, secret store, or credential read path added or moved; `rg '13696|13627' knowledge-base/engineering/architecture/diagrams/` returned 0 stale prose references.
- **Access relationships checked:** No actor-to-surface or job-to-project credential reach widens or changes; `mint-infra-app-token` and `infra-credentials` keep their existing Doppler project targets.
- **Derived cardinality parity:** Verified live via `bash plugins/soleur/test/c4-count-parity.test.sh` → **13/13 PASS**.

### Sequencing

Immediate — active upon merge to `main` (no soak window, no dark-launch flag, no post-merge manual action).

**Merge-impact (`on.push.paths` audit):** Updating `apps/web-platform/infra/git-data-cutover-access.test.sh:2223-2224` (`len(remote) == 4 -> 3`, required by CI `AC9 pins` once `DopplerHQ/cli-action` is removed from `git-data-cutover.yml::cutover`) matches `apps/web-platform/**` (`web-platform-release.yml`) and `apps/web-platform/infra/**` (`apply-web-platform-infra.yml`) on `push` to `main`. Zero `.tf` files and zero web-platform runtime source files change, so `apply-web-platform-infra.yml` runs a zero-diff plan/no-op and `.github/workflows/cutover-inngest.yml` is a guaranteed no-op on `push` (`if: github.event_name == 'workflow_dispatch'` at L88).

## Open Code-Review Overlap

None. (Checked `gh issue list --label code-review --state open --limit 200` against all 14 files in `## Files to Edit` via standalone `jq --arg` — 0 matches.)

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #13696] `LD_PRELOAD` and other `LD_*` names reach the loader and every child." | Phase 1 (`RULED_SHELL` `-u LD_PRELOAD -u LD_LIBRARY_PATH -u LD_AUDIT` + `/proc/self/environ` `LD_*` refusal) + Phase 3 (`G8i` S5 pre-loader boundary) | mapped |
| 2 | "[issue #13696] `PATH` and `GITHUB_PATH` prepends: the runner resolves `env` through `PATH` before any body line runs, so only a change to the shell string (`/usr/bin/env … /usr/bin/bash`) closes this. The bodies also need a `PATH` reset." | Phase 1 (`/usr/bin/env ... /usr/bin/bash` in `RULED_SHELL`) + Phase 3 (`G8i` S5 `GITHUB_PATH` restriction); body `PATH` reset descoped per CTO R3 | mapped (body `PATH` reset descoped — justification: CTO R3 ruled body `PATH` reset breaks `${RUNNER_TEMP}/doppler-cli` on `$GITHUB_PATH` and ~300 `PATH`-stubbed tests; S5 + absolute shell string closes the route without test/prod divergence) |
| 3 | "[issue #13696] Exported `BASH_FUNC_*` functions reach child processes started by the loader bodies." | Phase 1 (`S.2` closed command allow-list proving zero child shells) + Phase 3 (`G8i` S5 blocking pre-loader planting); refusing `BASH_FUNC_*` in `load` descoped per CTO R3 | mapped (body refusal descoped — justification: CTO R3 ruled `E5` pins `BASH_FUNC_jq%%` inert with `rc=0`; S5 + `-p` + closed-allow-list `S.2` prevent any child shell execution) |
| 4 | "[issue #13696] Non-exec environment influences: `POSIXLY_CORRECT`, `GLOBIGNORE`, `CDPATH`." | Phase 1 (`RULED_SHELL` `-u POSIXLY_CORRECT -u GLOBIGNORE -u CDPATH` + `E9` + `M5`/`G1.5`) + Phase 3 (`G8i` env ban) | mapped |
| 5 | "[issue #13696] Environment-only input files: `OPENSSL_CONF`, `GCONV_PATH`." | Phase 1 (`RULED_SHELL` `-u OPENSSL_CONF -u OPENSSL_MODULES -u GCONV_PATH` + `E9` + `M5`/`G1.5`) + Phase 3 (`G8i` env ban) | mapped |
| 6 | "[issue #13696] A planted `~/.doppler/` config file still steers later `doppler run` steps in the same job. The loader moves `HOME` for its own step only." | Phase 3 (`G8i` S5 pre-loader step allow-list preventing untrusted pre-loader steps from planting `~/.doppler/`) | mapped |
| 7 | "[issue #13696] Deny by default for every `DOPPLER_*` name not on an allow-list. PR #13690 refuses named ones only." | Phase 1 (`/proc/self/environ` deny-by-default scan in `infra-credentials` `load` allowing exact-case `DOPPLER_TOKEN_TF_OPT_IN`/`DOPPLER_TOKEN_TF`, and in `mint-infra-app-token` allowing exact-case `DOPPLER_TOKEN`/`DOPPLER_SOURCE`/`DOPPLER_TOKEN_TF`) | mapped |
| 8 | "[issue #13696] The install download: `curl -q` as the first argument and `--proto =https`." | Phase 1 (`curl -q --proto =https --proto-redir =https` in `infra-credentials/action.yml`, `shell-launch-smoke/action.yml`, and `git-data-cutover.yml::cutover`, pinned in `D5`) | mapped |
| 9 | "[issue #13696] A `mktemp -d` Doppler CLI directory in place of the fixed `$RUNNER_TEMP/doppler-cli`." | — | descoped — justification: CTO R3 ruled `${RUNNER_TEMP}/doppler-cli/doppler` is hard-coupled to `apps/web-platform/infra/lb-weight-gate-with-marker.sh:35,68` (`seam:dbin-exact`) and 4 test suites; S5 (`G8i`) closes pre-loader pre-creation without churning unrelated LUKS/LB-weight gates |
| 10 | "[issue #13696] Remove the `.err` files after the verdict, and use a `${RUNNER_TEMP:?}` template on the bare `mktemp` near `deploy-channel-download.err`." | Phase 1 (`action.yml:687` `legacy_err_file` moved to `${RUNNER_TEMP:?}/legacy-hcloud-err.XXXXXX` + `loader_tmp` `EXIT` trap; main-tier `.err` files already unified in PR #13788) | mapped |
| 11 | "[issue #13696] a census row requires that every step before the loader, in every loader job, runs only allow-listed pinned code (CTO deepen ruling S5)" | Phase 2 (remove/replace 2 unpinned `cli-action` steps) + Phase 3 (`G8i` 3-layer pre-loader census row in `test-infra-privileged-tier-census.sh`) | mapped |
| 12 | "[issue #13696 comment 1, item 1] Later steps hold what the loader exports. ... The re-evaluation criterion here (an allow-list for the steps BEFORE the loader) closes this route too, because the plant has to come from a step before the loader." | Phase 2 + Phase 3 (`G8i` S5 pre-loader step allow-list + workflow/job/pre-loader-step steering `env:` ban) | mapped |
| 13 | "[issue #13696 comment 1, item 2] `mint-infra-app-token` holds the same Tier-B token. ... That composite runs `doppler secrets get` under plain `shell: bash`, without the loader's refusals or HOME move." | Phase 1 (`.github/actions/mint-infra-app-token/action.yml` hardened `RULED_SHELL`, `/proc/self/environ` refusal, fresh `HOME` + unified `EXIT` trap, updated/expanded `test-mint-inngest-bootstrap-tag.sh`) | mapped |
| 14 | "[issue #13696 comment 1, item 3] Inline Doppler CLI installs skip `unset TAR_OPTIONS`. Four in `scheduled-terraform-drift.yml` ... and one in `git-data-cutover.yml`" | Phase 2 (`unset TAR_OPTIONS` in all 5 inline installs + new `cutover` install) + Phase 3 (`G8j` repo-wide Doppler tar guard) | mapped |
| 15 | "[issue #13696 comment 1, item 4] 7 of the 58 loader jobs run on `ubuntu-latest`." | — | descoped — justification: already closed in PR #13690 per #13696 comment 2 (`shell-launch-smoke.yml` matrix `[ubuntu-24.04, ubuntu-latest]` + `S.4` workflow derivation) |
| 16 | "[issue #13696 comment 1, item 5] Row S.2 checks spelled patterns only. As ruled, it misses a shell started through a wrapper: `doppler run -- bash`, `timeout N bash`, `nohup sh`, `command bash`, awk `system()`, `sed …/e`." | Phase 1 (`S.2` closed command allow-list + `doppler`/`sed` checks + wrapper mutant battery in `infra-credentials.test.sh`) | mapped |
| 17 | "[issue #13696 comment 1, item 6] Deleting the smoke composite's own checks keeps the suite green (mutant measured at review). S.3 pins the composite's `shell:` and its CLI pin, not its assertions." | Phase 1 (`S.3` 8-check deletion mutants + local behavioral execution `S3.exec.*` in `infra-credentials.test.sh`) | mapped |
| 18 | "[brief] Continuing Cloudflare migration Epic #13201 / #13199 ... so the plan accurately resolves #13696 and unblocks R2 cutover." | Phase 4 (ADR-241 amendment + runbook update closing `#13696` as `#13199` cutover gate) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `.github/actions/infra-credentials/action.yml` | asks 1, 2, 4, 5, 7, 8, 10 | asked |
| `.github/actions/shell-launch-smoke/action.yml` | asks 2, 8, 17 | asked |
| `.github/workflows/shell-launch-smoke.yml` | — | inferred — justification: adding `.github/actions/mint-infra-app-token/**` to `paths:` ensures future `mint-infra-app-token` shell edits also trigger live smoke verification on `ubuntu-24.04` and `ubuntu-latest` |
| `.github/actions/mint-infra-app-token/action.yml` | ask 13 | asked |
| `.github/workflows/cutover-inngest.yml` | ask 11 ("every step before the loader, in every loader job, runs only allow-listed pinned code") | asked |
| `.github/workflows/git-data-cutover.yml` | asks 11, 14 | asked |
| `.github/workflows/scheduled-terraform-drift.yml` | ask 14 | asked |
| `tests/scripts/test-infra-privileged-tier-census.sh` (`G8i`, `G8j`) | asks 11, 12, 14 | asked |
| `.github/actions/infra-credentials/infra-credentials.test.sh` | asks 1, 2, 4, 5, 7, 8, 10, 16, 17 | asked |
| `tests/scripts/test-cf-account-migration-scope.sh` | — | inferred — justification: pins `RULED_SHELL` at L456 and `drive_row` sed anchors at L610–612; would fail CI if not updated in lockstep with `action.yml`'s `shell:` string |
| `.github/scripts/test/test-mint-inngest-bootstrap-tag.sh` | ask 13 | asked |
| `apps/web-platform/infra/git-data-cutover-access.test.sh` | — | inferred — justification: `AC9 pins` (L2223–2224) asserts `len(remote) == 4` ("three checkouts and the Doppler install"); replacing `DopplerHQ/cli-action` in `git-data-cutover.yml::cutover` drops `len(remote)` to `3` and would fail CI without this 2-line update |
| `knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md` | ask 18 | asked (also mandated by `wg-architecture-decision-is-a-plan-deliverable` / CTO R7) |
| `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` | ask 18 | asked (documents `#13627`/`#13696` `RULED_SHELL` and residuals at L972–987; prevents doc drift) |
| Non-gating follow-up issue for 3 narrow `mint-infra-app-token` callers' `DopplerHQ/cli-action` | — | inferred — justification: CTO R4 dissent + Plan §6 deferral tracking rule (`wg-when-deferring-a-capability-create-a`) |

### Split Assessment

- Subsystems touched: 4 — `.github`, `tests`, `apps` (2-line test assertion update only), `knowledge-base`
- Planned files: 14 | Estimated changed lines: ~665
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR (14 <= 25 files, ~665 <= 800 lines; the 4th root `apps/` is a single 2-line test update `len(remote) == 4 -> 3` in `git-data-cutover-access.test.sh:2223-2224` tightly coupled to `.github/workflows/git-data-cutover.yml` — splitting would fail CI on `AC9 pins`, and CTO R1 ruled all `#13696` items belong in one atomic PR to unblock `#13199`).

## Acceptance Criteria

### Functional Requirements

- [ ] **AC1 (Upgraded `RULED_SHELL` parity):** `.github/actions/infra-credentials/action.yml` (both steps), `.github/actions/shell-launch-smoke/action.yml`, and `.github/actions/mint-infra-app-token/action.yml` all carry the exact quote-free `RULED_SHELL` (`/usr/bin/env -u BASH_ENV -u SHELLOPTS -u BASH_XTRACEFD -u ENV -u BASHOPTS -u PS4 -u POSIXLY_CORRECT -u GLOBIGNORE -u CDPATH -u OPENSSL_CONF -u OPENSSL_MODULES -u GCONV_PATH -u LD_PRELOAD -u LD_LIBRARY_PATH -u LD_AUDIT /usr/bin/bash --noprofile --norc -p -eo pipefail {0}`), verified by `S.1`, `S.3`, `test-cf-account-migration-scope.sh`, and `test-mint-inngest-bootstrap-tag.sh` (`comp.shape:exact`).
- [ ] **AC2 (Deny-by-default `/proc/self/environ` refusal in `infra-credentials`):** `.github/actions/infra-credentials/action.yml:261-276` checks `/proc/self/environ` readability and scans NUL-delimited entries, allows exact-case `DOPPLER_TOKEN_TF_OPT_IN` and `DOPPLER_TOKEN_TF` before uppercasing, and refuses every other non-empty `DOPPLER_*`/`DOPPLER-*`, proxy/CA/TLS/DNS/debug (`HTTPS_PROXY`, `HTTP_PROXY`, `ALL_PROXY`, `SSL_CERT_FILE`, `SSL_CERT_DIR`, `CURL_CA_BUNDLE`, `CURL_HOME`, `OPENSSL_ENGINES`, `HOSTALIASES`, `LOCALDOMAIN`, `RES_OPTIONS`, `GODEBUG`, `SSLKEYLOGFILE`, case-insensitive), and `LD_*` variable with sanitized length-capped names-only `verdict=doppler_cli_env_refused set=...` and exit 1 before any Doppler or `jq` call.
- [ ] **AC3 (Install `curl` & legacy `.err` hardening):** `.github/actions/infra-credentials/action.yml:199,201` (`${RUNNER_TEMP:?}/doppler-cli` and `curl -q --proto =https --proto-redir =https`) and `.github/actions/shell-launch-smoke/action.yml:44` pass `curl -q --proto =https --proto-redir =https` as leading flags (pinned by `D5` after raw argv logging and `S.3`), and `.github/actions/infra-credentials/action.yml:687` allocates `ERR_FILE` by reusing parameterized `new_err_file` (`<project/config>` printing `soleur/prd_terraform`, `${RUNNER_TEMP:?}/legacy-hcloud-err.XXXXXX`, registered in `loader_tmp`, updating L688/L724 to `"$ERR_FILE"`, failing closed on `mktemp` failure verified via targeted `mktemp` stub in `H5b`) and cleaned by the unified `EXIT` trap (`action.yml:294` literal preserved for `G2.2i`/`G3.t`, redundant L730 `rm -f` removed).
- [ ] **AC4 (`mint-infra-app-token` hardening):** `.github/actions/mint-infra-app-token/action.yml` runs under byte-identical `RULED_SHELL`, hoists `umask 077`, runs `unset TMOUT LANGUAGE; export LC_ALL=C`, enforces `/proc/self/environ` deny-by-default refusal (exact-case `{"DOPPLER_TOKEN", "DOPPLER_SOURCE", "DOPPLER_TOKEN_TF"}` allow-list using `continue ;;` — NEVER `: ;;` per `G7f` — plus proxy/CA/TLS/DNS/debug + `LD_*`, emitting `::error::mint-infra-app-token: verdict=doppler_cli_env_refused ...` with allow-list remediation guidance), creates a private `HOME` under `${RUNNER_TEMP:?}` BEFORE L83/L93 `jq`, guards `APP_PEM_FILE` with `${RUNNER_TEMP:?}`, and cleans `APP_PEM_FILE` first then `mint_home` (both guarded with `|| true`) in one unified `EXIT` trap; `.github/scripts/test/test-mint-inngest-bootstrap-tag.sh` renames stub env vars to `MINT_DOPPLER_LOG`/`MINT_EXPECT_PROJECT`, passes `$REPO_ROOT/.github/actions/infra-credentials/action.yml` to `shape.py` at BOTH L1841 and L1853, runs `run_comp` (L1701) hermetically via `env -i` under the parsed `shell:` with `#!<bash> -p` stubs, bumps `MIN_ASSERTIONS`, and passes all new behavioral and mutant rows.
- [ ] **AC5 (Pre-loader `cli-action` elimination & inline `TAR_OPTIONS` parity):** Redundant `dopplerhq/cli-action` is removed from `.github/workflows/cutover-inngest.yml::cutover`; `DopplerHQ/cli-action` in `.github/workflows/git-data-cutover.yml::cutover` (`id: doppler`, renamed to `Install Doppler CLI (pinned)`) is replaced with pinned Doppler CLI 3.75.3 tar install (`curl -q --proto =https --proto-redir =https`, sha256 check, `unset TAR_OPTIONS`) and `apps/web-platform/infra/git-data-cutover-access.test.sh:2223-2224` updates `AC9 pins` (`len(remote) == 4 -> 3`); and `unset TAR_OPTIONS` immediately precedes `tar xzf` in `.github/workflows/git-data-cutover.yml::wipe` (L988) and all 4 lockstep `scheduled-terraform-drift.yml` `doppler_cli` steps (lines 2648, 3276, 4062, 4625, no `shell:` key added, preserving `--connect-timeout 20 --max-time 120`).
- [ ] **AC6 (Census rows `G8i` S5 & `G8j` Tar parity):** `tests/scripts/test-infra-privileged-tier-census.sh` rejects duplicate YAML mapping keys in `_G8StrLoader`, enforces `G8i` (3-layer pre-loader step allow-list over all 27 reviewed steps across 13 jobs extending through broad `mint-infra-app-token` in `apply-github-infra.yml::apply`, static audit of `cf-tunnel-ssh-bridge/action.yml`, `{None, "bash"}` `step.shell` ban, `idx <= last_protected_idx` ADR-280/`NODE_OPTIONS`/`GITHUB_*`-aligned env steering ban with per-step `DOPPLER_*` exception map including `DOPPLER_TOKEN_CHECK` on `apply-github-infra.yml::apply[4]` and non-dict fail-closed, `CHECK_GIT=1` staleness check, and `G1j` set identity) and `G8j` (CI-scoped command-position `unset TAR_OPTIONS` immediately before `tar` across `TAR_SITES_FLOOR = 8 if CHECK_GIT else 1` Doppler tar extract sites, with compliant install step in `$FIX/tree`), with labeled-cause (`g8_cause`) mutants for every clause and re-measured `CENSUS_ROWS`, `MUTANT_FLOOR`, and `FLOOR`.
- [ ] **AC7 (Non-vacuous `S.2`, `S.3` & `S.4`):** `infra-credentials.test.sh` enforces `S.2` via a quote/continuation/`[[ ]]`/`case`/`<(...)`/`>(...)`/`trap`-aware closed command allow-list (handling all 7 verified `action.yml` syntax patterns, `doppler` strict `args[:2]` allow-list, `sed` `e`/`w`/`-f`/`--file`/`-i` + clustered short-flag ban, `tar` `--*` & `-I` ban) with mutants catching all 6 comment-item-5 wrappers + `sed -f`/`<(...)`/`trap`/`tar`, enforces `S.3` via structural pins PLUS `S3.exec.*` (`cp` curl stub + `#!<real-bash> -p` `doppler` stub + 100% real `jq` with zero `jq` stub + 8 behavioral deletion mutants + Check-4-neutralized negative control + `xtrace`/`smoke_fn` negative controls), updates `S.4` (`*.yml`/`*.yaml` glob, `mint-infra-app-token` path + `S4.paths-mint` mutant + runner labels), updates `G2.2d`/`G2.2e.*`, trims new-9 `M5.*` to `p_e9`, and raises `MIN_ASSERTIONS` to the exact measured assertion count.
- [ ] **AC8 (ADR-241, runbook, breach-path cross-ref & byte-budget preservation):** ADR-241 carries an appended `2026-12-12 (#13696)` amendment-log entry (all prior entries byte-identical), `infra-credential-tiers-8209.md` reflects the closed state and retains its incident/breach cross-reference (`soleur:incident` / `breach-register.md`), `git diff --quiet origin/main...HEAD -- .github/workflows/apply-web-platform-infra.yml` exits 0 (`apply-web-platform-infra.yml` untouched and under `488,000` bytes), and a non-gating follow-up issue is filed for the 3 non-loader `mint-infra-app-token` callers' `DopplerHQ/cli-action` (`--milestone "Post-MVP / Later"`).

### Non-Functional Requirements & Quality Gates

- [ ] **NFR check (`nfr-register.md`):** No degradation to workflow execution latency (pure bash `/proc/self/environ` loop adds <5 ms; removing redundant `dopplerhq/cli-action` from `cutover-inngest.yml` saves ~5 s/run); zero secret values written to logs or `/proc/<pid>/cmdline`.
- [ ] **Meta-guards & affected battery GREEN:** `scripts/guard-vacuity-floor.test.sh`, `plugins/soleur/test/fixture-relative-assert.test.sh`, `.claude/hooks/grep-q-pipe-guard.test.sh`, `plugins/soleur/test/workflow-file-size.test.ts`, `plugins/soleur/test/c4-count-parity.test.sh`, and `scripts/test-all.sh --affected` all pass (0 failures).
- [ ] **Live PR runner smoke GREEN:** `.github/workflows/shell-launch-smoke.yml` passes on BOTH `ubuntu-24.04` and `ubuntu-latest` on the PR head SHA before merge.
- [ ] **Discoverability probe GREEN:** Running the `## Observability` `discoverability_test.command` locally prints `.github/actions/infra-credentials/action.yml:2` (alongside `:1` for `mint-infra-app-token` and `:1` for `shell-launch-smoke`) with zero shell-active tokens.

## Domain Review

**Domains relevant:** Engineering, Product (CPO plan-time sign-off for `single-user incident` brand-survival threshold), Compliance (Phase 2.7 `gdpr-gate` advisory trigger (b))

### Engineering

**Status:** reviewed
**Assessment:** CTO (`soleur:engineering:cto`) ruled on all 7 technical items (R1–R7, 2026-12-12, persisted in `decision-challenges.md`): adopted Option A across R1–R7 (S5 3-layer pre-loader census `G8i` + `G8j` tar guard + upgraded `RULED_SHELL` + `/proc/self/environ` deny-by-default refusal + `mint-infra-app-token` hardening + `S.2`/`S.3` closure + ADR-241 amendment), preserving `apply-web-platform-infra.yml`'s 196-byte ceiling and `seam:dbin-exact`.

### Product (CPO Plan-Time Sign-Off — `single-user incident` threshold)

**Status:** reviewed (`SIGN-OFF WITH NOTES`, 2026-12-12)
**Assessment:** CPO (`soleur:product:cpo`) approved plan-time sign-off for `brand_survival_threshold: single-user incident`. User-Brand Impact framing, fail-closed vs. Tier-B exposure trade-off, and review-time `soleur:engineering:review:user-impact-reviewer` handoff are sound and aligned with Strategic Theme T2 ("Secure Before Beta"). Notes resolved/folded into plan: (1) verified upstream `DopplerHQ/cli-action@5351693ec144fc7f7a2d30025061acfc3c53c47c` `action.yml` + `bin/index.js` via `gh api` — 0 `GITHUB_ENV`/`DOPPLER_*` exports, so the 3 non-loader `mint-infra-app-token` callers will not fail-close on merge; (2) AC8 enforces filing the non-gating follow-up issue for those 3 narrow callers (`--milestone "Post-MVP / Later"`).

### Compliance (Phase 2.7 `gdpr-gate` — trigger (b) `single-user incident`)

**Status:** reviewed (`PASS — Advisory`, 2026-12-12; disclaimer: not legal review, heuristic only)
**Assessment:** `gdpr-gate` scanned the planned files (0 regulated-data surface matches; corpus `NOTICE` last-verified 2026-12-07; 0 `Critical`, 0 `Important`, 3 `Suggestion` findings). Art. 32(1)(b) posture is net positive with zero new Art. 30/Chapter V/CCPA/HIPAA obligations. Suggestions folded into plan: (1) length-cap sanitized env key names emitted in `verdict=doppler_cli_env_refused set=...` (`${_ks:0:64}`, 256-char cap) and hoist `umask 077` above `mint_home` in `mint-infra-app-token/action.yml`; (2) preserve runbook cross-reference to `soleur:incident` / `breach-register.md` (AC8); (3) file the tracked follow-up issue for the 3 narrow `mint-infra-app-token` callers (AC8).

### Product/UX Gate

**Tier:** none (no UI-surface file in `## Files to Edit` / `## Files to Create`; mechanical UI-surface override checked and did not fire).

## Test Scenarios

### Acceptance Tests (RED phase targets)

1. **`unit` — `RULED_SHELL` 15-var strip (`E9` & `M5.*` in `infra-credentials.test.sh`):** Given all 15 `-u` env vars (`BASH_ENV`, `SHELLOPTS`, `BASH_XTRACEFD`, `ENV`, `BASHOPTS`, `PS4`, `POSIXLY_CORRECT`, `GLOBIGNORE`, `CDPATH`, `OPENSSL_CONF`, `OPENSSL_MODULES`, `GCONV_PATH`, `LD_PRELOAD`, `LD_LIBRARY_PATH`, `LD_AUDIT`) plus `E9_CONTROL=alive` set in the parent env, when a probe runs under `shell_argv` parsed from `action.yml`, then all 15 are absent in child `printenv` and `E9_CONTROL` is present; dropping any single `-u <name>` turns `M5.<name>` RED.
2. **`unit` — Deny-by-default `/proc/self/environ` refusal (`H2c`/`H2d` in `infra-credentials.test.sh`):** Given an unexpected `DOPPLER_DEBUG=1`, `DOPPLER_NO_CHECK_VERSION=1`, lowercase `doppler_api_host=https://x`, lowercase `doppler_token_tf=evil`, non-identifier `DOPPLER-API-HOST=https://x`, or `LD_DEBUG=libs` in the step env, when `load` executes, then it exits 1 with `verdict=doppler_cli_env_refused`, names only the sanitized length-capped offending key, makes 0 Doppler calls, and echoes no value; given `DOPPLER_TOKEN_TF_OPT_IN=false` AND `DOPPLER_TOKEN_TF=dp.pt.tierAplaceholderNotARealToken0000000000` (simulating `cutover-inngest.yml::cutover` `op=backup`), it succeeds.
3. **`unit` — Install `curl` flags & legacy `.err` cleanup (`D5` & `H5b` in `infra-credentials.test.sh`):** Given `Install Doppler CLI (pinned)`, when executed against the local stub server, then `curl` receives `-q --proto =https --proto-redir =https` as leading flags (`D5`). Given Arm 1 (legacy) running with a controlled `RUNNER_TEMP`, when `load` executes (both normal and error paths), then the `doppler` stub's fd-2 target points to `${RUNNER_TEMP}/legacy-hcloud-err.XXXXXX`, no `legacy-hcloud-err.*` file remains after `EXIT`, and a `body_mutant` reverting `new_err_file` to bare `mktemp` drives `H5b` RED.
4. **`unit` — `mint-infra-app-token` hardened shell, env refusal & HOME isolation (`test-mint-inngest-bootstrap-tag.sh`):** Given planted `BASH_ENV`, `SHELLOPTS=xtrace`, `BASH_FUNC_jq%%`, and `$HOME/.jq`, when `mint-infra-app-token`'s body runs under its parsed `shell:`, then all plants are inert, `mint_home` is deleted on exit, and setting `DOPPLER_API_HOST`, `DOPPLER_DEBUG`, `HTTPS_PROXY`, or `LD_DEBUG` exits 1 with `verdict=doppler_cli_env_refused` and 0 Doppler calls.
5. **`unit` — `S.2` closed command allow-list & wrapper mutants (`infra-credentials.test.sh`):** Given `action.yml` mutated to inject `doppler run -- bash`, `timeout 1 bash`, `nohup sh`, `command bash`, `awk 'BEGIN{system("sh")}'`, `sed 's/a/b/e'`, `eval true`, or `"$CMD"`, when `p_s2` runs, then every mutant drives `S.2` RED; pristine `action.yml` passes.
6. **`unit` — `S.3` smoke assertion mutants & local behavioral execution (`infra-credentials.test.sh`):** Given `shell-launch-smoke/action.yml` with any 1 of the 8 runtime checks deleted (or commented out), when `p_s3` runs, then each deletion mutant drives `S.3` RED; when `S3.exec.*` executes the smoke body locally with stubbed `curl`/`doppler`/`jq`, a clean run prints `SHELL_LAUNCH_SMOKE_OK` (`rc=0`) and each injected failure condition (fired canary, bad `api-host`, poisoned `jq`, unexpected auth stderr) exits non-zero.
7. **`integration` — Census `G8i` (S5) & `G8j` (Tar `TAR_OPTIONS`) (`test-infra-privileged-tier-census.sh`):** Given the live repository, when `test-infra-privileged-tier-census.sh` runs, then all 63 census rows (including `G8i` over all 58 loader jobs and `G8j` over all `>= 8` Doppler tar extract sites) pass, and every synthetic mutant in Guards 1 & 2 above drives its target row RED with the exact expected `g8_cause` string.
8. **`e2e` — Live runner shell-launch smoke (`.github/workflows/shell-launch-smoke.yml`, `pyramid-justified: proves /usr/bin/env ... /usr/bin/bash and curl -q --proto =https on real GitHub-hosted ubuntu-24.04 and ubuntu-latest images where actions/runner ParseShellOptionString executes`):** Given PR `#14045`'s head SHA, when `shell-launch-smoke.yml` runs on GitHub Actions, then both matrix legs (`ubuntu-24.04` and `ubuntu-latest`) print `SHELL_LAUNCH_SMOKE_OK` and pass the plain-bash positive control step.

### Regression & Integration Verification Commands

```bash
bash .github/actions/infra-credentials/infra-credentials.test.sh
bash tests/scripts/test-infra-privileged-tier-census.sh
bash tests/scripts/test-cf-account-migration-scope.sh
bash .github/scripts/test/test-mint-inngest-bootstrap-tag.sh
bash .github/scripts/test/test-bump-inngest-bootstrap-pin.sh
bash tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh
bash apps/web-platform/infra/cutover-inngest-workflow.test.sh
bash apps/web-platform/infra/git-data-cutover-access.test.sh
bash apps/web-platform/infra/git-data-wipe-access.test.sh
bash plugins/soleur/test/sole-copy-drift-check.test.sh
bash plugins/soleur/test/deploy-channel-absent-check.test.sh
bash plugins/soleur/test/token-drift-workflow-causes.test.sh
bash scripts/guard-vacuity-floor.test.sh
bash plugins/soleur/test/fixture-relative-assert.test.sh
bash .claude/hooks/grep-q-pipe-guard.test.sh
bun test plugins/soleur/test/workflow-file-size.test.ts
bash plugins/soleur/test/c4-count-parity.test.sh
```

## Dependencies & Risks

- **Risk 1 (Live runner image compatibility):** Changing `RULED_SHELL` from `env ... bash` to `/usr/bin/env ... /usr/bin/bash` with 9 additional `-u` flags affects all 58 Tier-B loader jobs plus 4 `mint-infra-app-token` callers on merge. **Mitigation:** Live verification on BOTH `ubuntu-24.04` and `ubuntu-latest` via `.github/workflows/shell-launch-smoke.yml` on the PR head SHA before merge, plus local behavioral execution of both `infra-credentials` and `mint-infra-app-token` under the parsed `shell:` string.
- **Risk 2 (Prose/anchor regressions in external suites):** Editing `action.yml` or workflow step comments can trip unrelated test suites (`inngest-host-replace-preflight.test.sh`, `trio-baseline-census`, `grep-q-pipe-guard.test.sh`). **Mitigation:** Run `scripts/test-all.sh --affected` and all meta-guards before marking PR ready.
- **Risk 3 (`apply-web-platform-infra.yml` 196-byte ceiling):** Strictly zero edits to `apply-web-platform-infra.yml`; verified by `workflow-file-size.test.ts`.
- **Sharp Edge Note (Phase 2.6 Step 4):** A plan whose `## User-Brand Impact` section is empty, contains banned placeholder tokens, or omits the threshold will fail `deepen-plan` Phase 4.6. All fields are populated above.

## References & Research

- Issue: `#13696` (gates `#13199` / Epic `#13201`)
- Prior PRs: `#13690` (`#13627`, `#13623-A`), `#13788` (`#13626`, `#13623-B`), `#13909`, `#14022` (`#13832`)
- Decisions: `knowledge-base/project/specs/feat-one-shot-13696-loader-residual-routes/decision-challenges.md` (CTO rulings R1–R7), `knowledge-base/project/specs/archive/20261208-163133-feat-one-shot-13199-r2-move-next-phase/decision-challenges.md` (D3, S5)
- Governing ADRs: `ADR-241`, `ADR-231`, `ADR-252`, `ADR-280`, `ADR-329`, `ADR-339`
- Runbook: `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`
