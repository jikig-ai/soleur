---
title: "chore(infra): #14331 pre-O3 prep — remaining Tier-A state readers, 3rd state bucket in R2 move probes, and rundevoo .pr-plan-skip"
date: 2026-12-31
slug: chore-14331-pre-o3-prep
branch: feat-one-shot-14331-pre-o3-prep
issue: 14331
type: chore
priority: p1
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# chore(infra): #14331 pre-O3 prep — remaining Tier-A state readers, 3rd state bucket in R2 move probes, and rundevoo `.pr-plan-skip`

## Overview

Non-colliding preparation slice ahead of `#14331` step O3 (when the old Tier-A R2 state key pair in `soleur/prd_terraform` loses read access to `soleur-terraform-state` and is replaced with a key pair scoped exclusively to `soleur-terraform-state-pr-readable`).

This slice executes three operator-approved, non-colliding workstreams drawn from `#14331` comment `8254961990` (§1 and §2):

1. **Move remaining old Tier-A R2 state key pair readers before O3** (excluding `bastion-host.md`, touched by open PR `#15037`, and `apps/web-platform/infra/sentry/README.md`, which would wake `apply-web-platform-infra.yml`):
   - `scripts/capture-bastion-host-key.sh` + `scripts/capture-bastion-host-key.test.sh`
   - `scripts/lib/doppler-read.sh` (audit mode `tf` and all its callers; update header doc + add behavioral pin in `scripts/lib/doppler-read.test.sh`)
   - `knowledge-base/engineering/operations/runbooks/inngest-luks-cutover-6894.md`
   - `knowledge-base/engineering/operations/runbooks/cf-lb-a-record-gaplessness-verify.md`
   - `knowledge-base/engineering/operations/runbooks/vector-redeliver.md`
   - `infra/github/README.md`
   - `plugins/soleur/skills/admin-ip-refresh/SKILL.md` (frontmatter `description` untouched — preserves `SKILL_DESCRIPTION_WORD_BUDGET`) and `plugins/soleur/skills/admin-ip-refresh/references/admin-ip-refresh-procedure.md`
2. **Add the 3rd Terraform state bucket (`soleur-terraform-state-pr-readable`, created by PR B `#14986`)** to both R2 move negative-isolation scope probes:
   - `scripts/r2-luks-header-move.sh` (4 → 5 negative targets) + `plugins/soleur/test/r2-luks-header-move.test.sh`
   - `scripts/r2-cla-evidence-move.sh` (5 → 6 negative targets) + `plugins/soleur/test/r2-cla-evidence-move.test.sh`
3. **Replace the hardcoded `infra/rundevoo-run` exclusion in `.github/workflows/infra-validation.yml` with `infra/rundevoo-run/.pr-plan-skip`**:
   - Create non-empty `infra/rundevoo-run/.pr-plan-skip`
   - Remove `is_planned_elsewhere` from `.github/workflows/infra-validation.yml`
   - Correct line 28 of `infra/rundevoo-run/README.md` (and the matching comment in `infra/rundevoo-run/bootstrap.sh`)
   - Update `plugins/soleur/test/infra-validation-detect.test.sh` (TS11, TS11c, TS13, TS13b)

**Hard boundaries:**
- References are `Ref #14331` — **never** `Closes #14331`. O1, O2, PR C, O3, PR D, O4, and PR E still follow.
- Zero edits under `apps/web-platform/infra/**` (zero trigger of `apply-web-platform-infra.yml` or web-platform deploy).
- Zero edits to `bastion-host.md`, `ADR-327`, or `scripts/r2-state-pair.sh`.
- Zero credential rotations, state moves, or live R2 mutations occur in this PR.

Binding design: `knowledge-base/project/specs/archive/20261229-112706-feat-one-shot-14331-inngest-tokens-out-of-state/cto-ruling-2026-12-28.md` and `#14331` comment `8254961990`. Pending technical rulings for this slice (P1–P4) are recorded in `knowledge-base/project/specs/feat-one-shot-14331-pre-o3-prep/decision-challenges.md`.

---

## Research Insights

### Premise Validation (verified against HEAD `0c5ce446f3` on 2026-12-31)

- PR A (`#14866`, `9c6d8d517c`) moved the PR plan to stateless local comparison (`scripts/pr-stateless-plan.sh`) and moved both Inngest token relays (`relay-inngest-flip-read-token.sh`, `relay-inngest-write-token.sh`) onto `TF_STATE_AWS_ACCESS_KEY_ID` / `TF_STATE_AWS_SECRET_ACCESS_KEY` from `soleur-infra-privileged/prd`.
- PR B (`#14986`, `13fea97eb3`) created the empty bucket `soleur-terraform-state-pr-readable` on the Soleur account (`66d4f93f7397f196544e9fe84c3557c2`).
- `scripts/r2-state-pair.sh` does not exist on this branch and is excluded from scope.
- `apps/web-platform/infra/bastion-ssh-host-key.test.sh` checks `bastion.tf` and `bastion-ssh-host-key.pub`; `scripts/capture-bastion-host-key.test.sh` row `C9` diffs the generated pin header against `apps/web-platform/infra/bastion-ssh-host-key.pub`. Keeping `capture-bastion-host-key.sh`'s generated pin header lines unchanged preserves `C9` without touching `apps/web-platform/infra/**`.

### Baseline Measurements (unchanged tree, 2026-12-31)

| Suite / Check | Baseline Result | Notes |
|---|---|---|
| `bash scripts/capture-bastion-host-key.test.sh` | 31 passed, 0 failed (`FLOOR=31`) | Runs in <2s |
| `bash scripts/lib/doppler-read.test.sh` | 19/19 rows passed (`MIN_ROWS=19`) | Runs in <2s |
| `bash plugins/soleur/test/infra-validation-detect.test.sh` | 92 passed, 0 failed | Runs in ~28s |
| `bash plugins/soleur/test/r2-luks-header-move.test.sh` | 131 passed, 0 failed (`LH_FLOOR=131`) | Runs in ~107s |
| `plugins/soleur/test/r2-cla-evidence-move.test.sh` | Floor inspected at `CLA_FLOOR=1160` | Must run after Part 2 edits |
| `python3 scripts/lint-infra-no-human-steps.py` on the 3 target runbooks | `OK: no human-run infra steps in 3 scanned file(s)` (exit 0) | Must stay exit 0 after edits |

### Exhaustive Caller Audit of `scripts/lib/doppler-read.sh tf`

Every non-archive caller of `doppler-read.sh tf` in the repository was inspected via `git grep`:

| Caller | Execution Context | Where `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` Come From | Verdict for O3 |
|---|---|---|---|
| `.github/actions/cf-tunnel-ssh-bridge/action.yml` (`tf console`) | Tier-B CI workflows (`apply-web-platform-infra.yml`, `apply-deploy-pipeline-fix.yml`, `registry-host-replace-dispatch.yml`, etc.) | Exported to `$GITHUB_ENV` by prior `./.github/actions/infra-credentials` step from `soleur-infra-privileged/prd` `TF_STATE_AWS_*` (`.github/actions/infra-credentials/action.yml:1235-1246`) | Safe — Tier-B pair already in env; step binds Tier-A `DOPPLER_TOKEN` only |
| `.github/workflows/apply-deploy-pipeline-fix.yml` (`tf plan`, `tf apply`, `tf console`) | `environment: web-platform-infra-apply` | Same prior `./.github/actions/infra-credentials` Tier-B export | Safe — step binds Tier-A `DOPPLER_TOKEN` only |
| `apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh` (`tf console`) | `apply-web-platform-infra.yml` post-apply | Same prior `./.github/actions/infra-credentials` Tier-B export | Safe |
| `scripts/inngest-key-rotate.sh` (`kr_tf` → `tf init/plan/show/apply`) | `inngest-key-rotate.yml` / `key-rotate.yml` | Same prior `./.github/actions/infra-credentials` Tier-B export | Safe |
| `scripts/capture-bastion-host-key.sh` (`tf console`, `tf output`) | Operator-local terminal (refuses under `CI`/`GITHUB_ACTIONS`) | Previously relied on caller's ambient `AWS_*` (documented in `bastion-host.md` as `prd_terraform`'s old Tier-A pair) | **Migrated in Part 1.1** to fetch Tier-B `TF_STATE_AWS_*` from `soleur-infra-privileged/prd` |

**Why `doppler-read.sh` mode `tf` itself is harmless (and must NOT fetch `soleur-infra-privileged/prd`):**
1. `exec doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform "$@"` transforms every `prd_terraform` secret to `TF_VAR_<lowercase>`, turning Doppler's `AWS_ACCESS_KEY_ID` into inert `TF_VAR_aws_access_key_id`. It never exports bare `AWS_ACCESS_KEY_ID` or `AWS_SECRET_ACCESS_KEY` to the S3 backend.
2. `--preserve-env` preserves the caller's ambient `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` (and Tier-B `TF_VAR_*` from `infra-credentials`).
3. CI steps calling `doppler-read.sh tf` bind `DOPPLER_TOKEN: ${{ secrets.DOPPLER_TOKEN }}` (a Tier-A token scoped exclusively to `soleur/prd_terraform`), so attempting a `soleur-infra-privileged/prd` read inside mode `tf` would break all four CI callers AND fail `.github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh` (row `C2` pins the exact `exec doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform "$@"` line).

### Constraints & Cross-Repo Guard Pins Found in the Codebase

1. **`.github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh` (row `C2`):** pins the literal `exec doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform "$@"` line in `scripts/lib/doppler-read.sh`. Keep that line byte-identical.
2. **`plugins/soleur/test/r2-p4-fence.test.sh` (line 1257):** lists `'scripts/capture-bastion-host-key.sh|attended|Operator-reserved hold'` in the `terraform init` census (`CZ_RE`). Keep the `terraform init` mention in `capture-bastion-host-key.sh`'s refusal message so the census entry does not go stale.
3. **`scripts/capture-bastion-host-key.test.sh` (row `C9`):** diffs the emitted pin header against `apps/web-platform/infra/bastion-ssh-host-key.pub`. Do NOT alter the `# ...` header lines written to `$WORK/pin`.
4. **`plugins/soleur/test/invocation-axis.test.ts` (line 61):** pins `"knowledge-base/engineering/operations/runbooks/vector-redeliver.md|admin-ip-refresh": { reason: "doc-mention", lines: 1 }`. Do NOT add or remove any occurrence of `admin-ip-refresh` in `vector-redeliver.md`.
5. **`tests/scripts/test-audit-ruleset-bypass.sh` (Guard 2):** parses the `## Merge queue` params table in `infra/github/README.md`. Do NOT touch that table.
6. **`plugins/soleur/test/sole-copy-drift-check.test.sh` (row `N3b`):** inspects `inngest-luks-cutover-6894.md` sections `### Read-backs after destroy` and `## 5c` Hetzner read-backs. Do NOT alter those blocks; edit only the Step 1 `Credentials:` paragraph and the `Route B` credentials paragraph + command block.
7. **`plugins/soleur/test/components.test.ts` (`SKILL_DESCRIPTION_WORD_BUDGET`):** do NOT touch `plugins/soleur/skills/admin-ip-refresh/SKILL.md` YAML frontmatter (`description:` stays byte-identical; also `admin-ip-refresh` is not in `skill-body-budget.json`).
8. **`plugins/soleur/test/r2-luks-header-move.test.sh` (`reset_r2`, line 386) and `plugins/soleur/test/r2-cla-evidence-move.test.sh` (`reset_r2`, line 694):** both fake R2 stores `mkdir -p` an explicit bucket directory list. Both MUST add `"$R2_STORE/soleur/soleur-terraform-state-pr-readable"` so over-scoped mutation tests return HTTP 200 instead of 404.
9. **`plugins/soleur/test/infra-validation-detect.test.sh` (`root_block()` & `TS18`):**
   - `root_block()` slices `.github/workflows/infra-validation.yml` from `CHANGED_ROOTS="$DIRS"` to the first column-10 `fi`. Removing `elif is_planned_elsewhere` keeps that exact column-10 `fi` terminator intact.
   - `TS18` hashes ONLY `jobs.plan`'s credentials step; editing `jobs.detect-changes` leaves `TS18` completely undisturbed.
10. **`scripts/guard-vacuity-floor.test.sh`:** pins exact anti-vacuity floor syntax in `doppler-read.test.sh` (`TOTAL` and `MIN_ROWS` bound on the two lines immediately above `if`, no `printf` between), `capture-bastion-host-key.test.sh` (`FLOOR`), `r2-luks-header-move.test.sh` (`LH_FLOOR`), and `r2-cla-evidence-move.test.sh` (`CLA_FLOOR`). Preserve each file's exact floor structure and raise the constant to the exact new measured count.
11. **`scripts/lint-infra-no-human-steps.py`:** runs on every changed `knowledge-base/**/*.md` file (non-archive). Keep all CLI invocations inside fenced code blocks and avoid pairing human-actor words with infra imperatives in prose.

### What Merging This PR Starts (and Does NOT Start)

- **Does NOT start `apply-web-platform-infra.yml`:** zero files changed under `apps/web-platform/infra/**`.
- **Does NOT start `apply-github-infra.yml`:** its `paths:` filter matches `infra/github/*.tf`, `.terraform.lock.hcl`, `soleur-marketplace-manifest.json`, and `destroy-guard-filter.jq` — NOT `infra/github/README.md`.
- **DOES start `web-platform-release.yml`, `deploy-docs.yml`, and `version-bump-and-release.yml`:** editing `plugins/soleur/skills/admin-ip-refresh/**` matches `plugins/soleur/**` (vendored plugin markdown only, ADR-080). Post-merge verification (`wg-after-a-pr-merges-to-main-verify-all`) MUST watch all three release/deploy runs alongside `apply-rundevoo-infra.yml` (live `web-1` container swap carries markdown-only vendored plugin changes; zero `apps/web-platform/**` runtime code changes).
- **DOES start `apply-rundevoo-infra.yml`:** its `paths:` filter watches `infra/rundevoo-run/**` (matched by creating `infra/rundevoo-run/.pr-plan-skip` and editing `infra/rundevoo-run/README.md` / `bootstrap.sh`). Because zero `.tf` files change, the PR check `rundevoo-destroy-required` will plan `0 to add, 0 to change, 0 to destroy` before merge, and the post-merge apply is expected `0/0/0`. If `rundevoo-destroy-required` reports any non-zero drift on the PR, stop and escalate before merging (Decision P4).
- **DOES start `infra-validation.yml`:** validates `infra/rundevoo-run` offline (`validate` job) and skips `infra/rundevoo-run` in `plan_directories` via its new `.pr-plan-skip` sentinel (`::warning::excluding infra/rundevoo-run from the terraform-plan matrix (.pr-plan-skip present)`).

---

## Proposed Solution

### Part 1 — Move Remaining Old Tier-A R2 State Key Pair Readers Before O3

#### 1.1 `scripts/capture-bastion-host-key.sh` + `scripts/capture-bastion-host-key.test.sh` (Decision P1)
- Add unconditional xtrace refusal immediately after `set -euo pipefail` (matching `scripts/lib/doppler-read.sh` and `#7797`), because the script now handles live Tier-B state credentials (`TF_STATE_AWS_*`):
  - Refuse both `case "$-" in *x*)` and `[[ "${SHELLOPTS:-}" == *xtrace* ]]` with exit `78` before any Doppler read.
- Update header comments and the step-1 `no state backend` error message to name `soleur-infra-privileged/prd` (Tier-B `TF_STATE_AWS_*` state pair) + `soleur/prd_terraform`, while preserving the `terraform init` text for `r2-p4-fence.test.sh`.
- Before step 2's `doppler-read.sh tf console` read, fetch the Tier-B state backend pair fail-closed via `"$DOPPLER_READ"`:
  ```bash
  aws_id="$(bash "$DOPPLER_READ" get soleur-infra-privileged prd TF_STATE_AWS_ACCESS_KEY_ID 2>/dev/null)" \
    || die "Tier-B state key read failed (soleur-infra-privileged/prd TF_STATE_AWS_ACCESS_KEY_ID)"
  aws_secret="$(bash "$DOPPLER_READ" get soleur-infra-privileged prd TF_STATE_AWS_SECRET_ACCESS_KEY 2>/dev/null)" \
    || die "Tier-B state secret read failed (soleur-infra-privileged/prd TF_STATE_AWS_SECRET_ACCESS_KEY)"
  [[ -n "$aws_id" && -n "$aws_secret" ]] || die "Tier-B state pair read empty (soleur-infra-privileged/prd)"
  ```
- Pass the Tier-B pair cleanly ONLY to the two `doppler-read.sh tf` invocations (`console` and `output -raw bastion_ssh_host_key_fingerprint`) via `env -u AWS_SESSION_TOKEN -u AWS_PROFILE -u AWS_DEFAULT_PROFILE -u TF_CLI_ARGS -u TF_CLI_ARGS_console -u TF_CLI_ARGS_output -u TF_WORKSPACE AWS_ACCESS_KEY_ID="$aws_id" AWS_SECRET_ACCESS_KEY="$aws_secret" bash "$DOPPLER_READ" tf ...`. Never echo `aws_id` or `aws_secret`, never export them globally beyond those two invocations, and preserve `TF_DATA_DIR` (used by step 1 and tests).
- Keep the generated pin file header lines (`# soleur-bastion ...` through `# captured: ...`) byte-identical so `C9` and `bastion-ssh-host-key.test.sh` stay green.
- Update `scripts/capture-bastion-host-key.test.sh`:
  - Extend the `DOPPLER_READ` stub to handle `get soleur-infra-privileged prd TF_STATE_AWS_ACCESS_KEY_ID` and `get soleur-infra-privileged prd TF_STATE_AWS_SECRET_ACCESS_KEY`, and to record/assert the `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`, `AWS_PROFILE`, `AWS_DEFAULT_PROFILE`, `TF_WORKSPACE`, and `TF_CLI_ARGS` seen by `tf console` and `tf output`.
  - Update `C2` to assert the exact 4-call sequence (`get ... ID`, `get ... SECRET`, `tf console`, `tf output -raw bastion_ssh_host_key_fingerprint`) and zero refused calls.
  - Add new test cases:
    - `C10`: Tier-B `TF_STATE_AWS_*` overrides any stale ambient `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` (e.g., an old Tier-A wrapper) and scrubs `AWS_SESSION_TOKEN`/`AWS_PROFILE`/`AWS_DEFAULT_PROFILE`/`TF_WORKSPACE`/`TF_CLI_ARGS*` on both `tf` reads, while never echoing the Tier-B credentials to stdout/stderr.
    - `R15`: `bash -x` and `SHELLOPTS=xtrace` refuse with exit `78` before any Doppler call.
    - `R16`: Failing or empty `TF_STATE_AWS_ACCESS_KEY_ID` fetch refuses before `tf console` with nothing written.
    - `R17`: Failing or empty `TF_STATE_AWS_SECRET_ACCESS_KEY` fetch refuses before `tf console` with nothing written.
  - Update `X3` to assert both `get)` and `tf)` exist in `scripts/lib/doppler-read.sh`, and raise `FLOOR` from `31` to the exact new measured count (expected `37`: +`C10`, `R15a`, `R15b`, `R16a`, `R16b`, `R17`).

#### 1.2 `scripts/lib/doppler-read.sh` + `scripts/lib/doppler-read.test.sh` (Decision P2)
- Keep `tf)`'s execution body byte-identical (`exec doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform "$@"`).
- Update the `tf` mode header comment in `scripts/lib/doppler-read.sh` to state explicitly that `--name-transformer tf-var` rewrites `prd_terraform`'s `AWS_*` to `TF_VAR_aws_*` and never supplies S3 backend credentials; callers MUST already hold the Tier-B `TF_STATE_AWS_*` pair in `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` (via `./.github/actions/infra-credentials` in CI or explicit export locally — never `prd_terraform`'s Tier-A `AWS_*` pair, which reads only `soleur-terraform-state-pr-readable` after `#14331` O3).
- Add one behavioral row in `scripts/lib/doppler-read.test.sh` proving that `tf` mode preserves caller-supplied ambient `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` through to `terraform` without calling `doppler secrets get` on `prd_terraform` (`MIN_ROWS` raised `19` → `20`, keeping `TOTAL` and `MIN_ROWS` directly above `if`).

#### 1.3 `knowledge-base/engineering/operations/runbooks/inngest-luks-cutover-6894.md`
- Section 5c, "State-loss recovery: owner procedure", step 1 (`Credentials:`): replace the sentence claiming `prd_terraform`'s pair works for reads and Route B's `state pull` with the post-O3 rule: **every** backend operation (`init`, `plan`, `state pull`, `import`, `state push`) against `soleur-terraform-state` requires the Tier-B `TF_STATE_AWS_*` pair from `soleur-infra-privileged/prd` (`prd_terraform`'s `AWS_*` pair reads only `soleur-terraform-state-pr-readable` after `#14331` O3).
- Section 5c, "Route B: write the state value back to the Doppler secret", `Credentials.` paragraph + fenced code block:
  - Update prose to state the state read loads `TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY` from `soleur-infra-privileged/prd` via `--no-fallback --only-secrets` and maps them to `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` inside the subshell (so other Tier-B secrets such as the Hetzner token are never injected), and the Doppler login must reach both `soleur-infra-privileged/prd` and `soleur-inngest/prd`.
  - Update the fenced command block to:
    ```bash
    ( set -o pipefail; unset DOPPLER_TOKEN
      v=$(doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY -- sh -c 'export AWS_ACCESS_KEY_ID="${TF_STATE_AWS_ACCESS_KEY_ID:?}" AWS_SECRET_ACCESS_KEY="${TF_STATE_AWS_SECRET_ACCESS_KEY:?}"; unset TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_PROFILE AWS_DEFAULT_PROFILE; terraform -chdir=apps/web-platform/infra init -input=false -lockfile=readonly >/dev/null && terraform -chdir=apps/web-platform/infra state pull' | jq -er '[.resources[] | select(.mode == "managed" and .type == "random_password" and .name == "inngest_redis_luks" and .module == null) | .instances[0].attributes.result] | if length == 1 and (.[0] | type == "string" and test("^[A-Za-z0-9]{40}$")) then .[0] else error("no unique 40-char value") end') \
      && printf %s "$v" | doppler secrets set INNGEST_REDIS_LUKS_KEY -p soleur-inngest -c prd --silent \
      && [ "$(printf %s "$(doppler secrets get INNGEST_REDIS_LUKS_KEY -p soleur-inngest -c prd --plain)" | sha256sum)" = "$(printf %s "$v" | sha256sum)" ] \
      && echo written-and-verified || echo NOT-VERIFIED
      unset v )
    ```
  - Note in prose that the offline stub exercise predated the Tier-B wrapper swap (honest verification provenance).

#### 1.4 `knowledge-base/engineering/operations/runbooks/cf-lb-a-record-gaplessness-verify.md`
- Section "Fresh create on the Soleur account", step 3 (`state pull` fenced block): replace `doppler run -p soleur -c prd_terraform --only-secrets AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY -- sh -c '...'` with:
  ```bash
  doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY -- sh -c '
    export AWS_ACCESS_KEY_ID="${TF_STATE_AWS_ACCESS_KEY_ID:?}" AWS_SECRET_ACCESS_KEY="${TF_STATE_AWS_SECRET_ACCESS_KEY:?}"
    unset TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_PROFILE AWS_DEFAULT_PROFILE
    mise x terraform@1.10.5 -- terraform -chdir=apps/web-platform/infra init -input=false -lockfile=readonly >/dev/null &&
    mise x terraform@1.10.5 -- terraform -chdir=apps/web-platform/infra state pull' \
  | jq -r '"state resources=\(.resources|length)", (.resources[] | select(.mode=="managed" and ((.type|startswith("cloudflare_load_balancer")) or .name=="web_lb_health")) | .type as $t | .name as $n | .instances[] | "\($t).\($n)[\(.index_key)] \(.status // "ok") \(.attributes.id)")'
  ```
- Update the parenthetical reference in the "quiet window" bullet below it (`the step 3 state-pull command loads only AWS_*`) to name `TF_STATE_AWS_*` from `soleur-infra-privileged/prd` mapped to `AWS_*`.

#### 1.5 `knowledge-base/engineering/operations/runbooks/vector-redeliver.md`
- Section "Break-glass for the terminal case": update the `#8209 / ADR-241` callout and fenced snippet so it no longer shows the stale single-loader `prd_terraform` command without Tier-B state credentials:
  - Note that `soleur-terraform-state` requires the Tier-B `TF_STATE_AWS_*` pair from `soleur-infra-privileged/prd` (after `#14331` O3, `prd_terraform`'s `AWS_*` pair reads only `soleur-terraform-state-pr-readable`) plus the three nested Doppler loaders (`soleur-r2-account-tokens/prd`, `soleur-infra-privileged/prd`, `soleur/prd_terraform`), encapsulated by `scripts/lib/doppler-read.sh tfapply`.
  - Update the fenced command block to:
    ```bash
    bash scripts/lib/doppler-read.sh tfapply plan
    ```
  - Preserve the single `admin-ip-refresh` mention elsewhere in the file unchanged (`plugins/soleur/test/invocation-axis.test.ts` pins `lines: 1`).

#### 1.6 `infra/github/README.md`
- Update all four `#8209 / #9360` callout notes (Phase 0, Phase 1, Phase 4, Phase 5 §5c) that currently say "`prd_terraform`'s pair is read-only post-O5b — state-WRITING invocations export `AWS_*` from `TF_STATE_AWS_*`" so they accurately reflect `#14331`: `github/terraform.tfstate` lives in `soleur-terraform-state`, which `prd_terraform`'s `AWS_*` pair loses read access to at `#14331` O3 (it reads only `soleur-terraform-state-pr-readable`), so **every** local backend operation (`init`, `plan`, `state pull`, `import`, `apply`, `state push`) on `infra/github/` exports `AWS_*` from `TF_STATE_AWS_*` in `soleur-infra-privileged/prd` (matching the code blocks already present in the file).
- Do NOT touch the `## Merge queue` params table (`test-audit-ruleset-bypass.sh` Guard 2).

#### 1.7 `plugins/soleur/skills/admin-ip-refresh/SKILL.md` + `references/admin-ip-refresh-procedure.md`
- **Frontmatter `description:` MUST NOT change** (0-word delta; preserves `SKILL_DESCRIPTION_WORD_BUDGET`).
- In `SKILL.md` §`Sharp Edges`, bullet `The emitted apply fails three ways on this root unless prepared`, clause `(2)`: replace `export those two from prd_terraform directly, then run the single tf-var doppler run` with the Tier-B state pair instruction: export `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` from `TF_STATE_AWS_ACCESS_KEY_ID` and `TF_STATE_AWS_SECRET_ACCESS_KEY` in `soleur-infra-privileged/prd` (not `prd_terraform`, whose `AWS_*` pair loses read access to `soleur-terraform-state` at `#14331` O3 and is read-only on `soleur-terraform-state-pr-readable`), or invoke `bash scripts/lib/doppler-read.sh tfapply` (which exports the Tier-B state pair and nests all three Doppler loaders).
- In `references/admin-ip-refresh-procedure.md` §`Step 7 -- Emit Terraform invocations`: add a concise note above the snippet pointing to `bash scripts/lib/doppler-read.sh tfapply` (for local plan/apply with the Tier-B `TF_STATE_AWS_*` backend pair and nested loaders) and `gh workflow run apply-web-platform-infra.yml -f apply_target=manual-rerun` (the preferred CI path per `SKILL.md` Sharp Edges, `#9372`, `#14331`).

---

### Part 2 — Add the 3rd Terraform State Bucket (`soleur-terraform-state-pr-readable`) to R2 Move Scope Probes (Decision P3)

#### 2.1 `scripts/r2-luks-header-move.sh` + `plugins/soleur/test/r2-luks-header-move.test.sh`
- `scripts/r2-luks-header-move.sh`:
  - Header comment: `4-target C4 scope probe` → `5-target C4 scope probe`.
  - Constants: add `readonly TFSTATE_PR_READABLE_BUCKET="soleur-terraform-state-pr-readable"` directly below `TFSTATE_PRIV_BUCKET`.
  - `say()` closed-grammar vocabulary: add `|target=soleur-tfstate-pr-readable` alongside `target=soleur-tfstate-priv`.
  - `s3_req()` comment + slot resolver: add `tfstate-pr-readable) bucket="$TFSTATE_PR_READABLE_BUCKET" ;;`.
  - `do_probe_scope()` comment + calls: update `4-target` / `4 negative targets` → `5-target` / `5 negative targets` and append `_neg_one "soleur-tfstate-pr-readable" "soleur" "tfstate-pr-readable"`.
- `plugins/soleur/test/r2-luks-header-move.test.sh`:
  - Update comments (`4-target` → `5-target`, `ALL 4` → `ALL 5`).
  - `reset_r2`: add `"$R2_STORE/soleur/soleur-terraform-state-pr-readable"` to the `mkdir -p` list.
  - `LH17`: add `"soleur:soleur-terraform-state-pr-readable|soleur-tfstate-pr-readable"` to the `for target_spec in ...` loop (+2 assertions: exit 1 + `target=soleur-tfstate-pr-readable`).
  - Raise `LH_FLOOR=131` → `LH_FLOOR=133` (verify exact measured count).

#### 2.2 `scripts/r2-cla-evidence-move.sh` + `plugins/soleur/test/r2-cla-evidence-move.test.sh`
- `scripts/r2-cla-evidence-move.sh`:
  - Header comment: `5-target scope probe` → `6-target scope probe`.
  - Constants: add `readonly TFSTATE_PR_READABLE_BUCKET="soleur-terraform-state-pr-readable"` directly below `TFSTATE_PRIV_BUCKET`.
  - `say()` closed-grammar vocabulary: add `|target=soleur-tfstate-pr-readable` alongside `target=soleur-tfstate-priv`.
  - `s3_req()` slot resolver: add `tfstate-pr-readable) bucket="$TFSTATE_PR_READABLE_BUCKET" ;;`.
  - `do_probe_scope()` comment + calls: update `5-target` → `6-target` and add `_neg_one "soleur-tfstate-pr-readable" "soleur" "tfstate-pr-readable"`.
- `plugins/soleur/test/r2-cla-evidence-move.test.sh`:
  - Update comments (`5-target` → `6-target`).
  - `reset_r2`: add `"$R2_STORE/soleur/soleur-terraform-state-pr-readable"` to the `mkdir -p` list.
  - Add `CE30b` right after `CE30` (with a fresh `reset_r2`): allow `"soleur:soleur-terraform-state-pr-readable"` for `f1701111`, run `probe-scope --staged`, assert `RRC == 1` and `OUT` contains `UNEXPECTED-OPEN target=soleur-tfstate-pr-readable code=200` (+2 assertions).
  - Raise `CLA_FLOOR=1160` → `CLA_FLOOR=1162` (verify exact measured count).

---

### Part 3 — Replace Hardcoded `infra/rundevoo-run` Exclusion with `infra/rundevoo-run/.pr-plan-skip`

#### 3.1 Create `infra/rundevoo-run/.pr-plan-skip`
Non-empty sentinel explaining why `infra/rundevoo-run` is excluded from `infra-validation.yml`'s `plan` matrix:
- Planned against its own Terraform state by the required check `rundevoo-destroy-required` (`.github/workflows/apply-rundevoo-infra.yml`, ruleset `14145388`).
- Carrying `.pr-plan-skip` keeps the exclusion travelling with the root rather than hardcoded by name in `infra-validation.yml` (Ref `#14331`).
- Offline `validate` (`terraform fmt -check`, `terraform validate`, `terraform test`) still runs on every change via `directories`.

#### 3.2 Edit `.github/workflows/infra-validation.yml`
In `jobs.detect-changes`, step `Find changed infra directories`:
- Update the comment above `is_plan_skipped` from "minus three kinds" to "minus two kinds", removing the hardcoded `infra/rundevoo-run` bullet and noting that sentinel exclusions print a `::warning::`.
- Remove `is_planned_elsewhere() { [ "$1" = "infra/rundevoo-run" ]; }`.
- Simplify `PLAN_DIRS` filter line to:
  ```bash
  if is_plan_skipped "$d" || ! is_on_a_side "$d"; then continue; fi
  ```
- Remove the `elif is_planned_elsewhere "$d"; then ...` arm from the `pull_request` warning loop, keeping the column-10 `fi` terminator identical for `root_block()`.

#### 3.3 Edit `infra/rundevoo-run/README.md` (and `infra/rundevoo-run/bootstrap.sh` comment)
- `infra/rundevoo-run/README.md` (around line 26–29): correct the sentence stating "`apps/cla-evidence/infra` carries `.pr-plan-skip`; this root must plan under the Tier-A credential". State instead that declaring `data.cloudflare_api_token_permission_groups` would make `rundevoo-destroy-required` (`.github/workflows/apply-rundevoo-infra.yml`) and `scheduled-terraform-drift.yml` permanently red because `CF_API_TOKEN_RUNDEVOO` lacks `User → API Tokens → Read`; separately, this root carries `.pr-plan-skip` so `infra-validation.yml`'s stateless PR `plan` matrix skips it while `rundevoo-destroy-required` plans it against state (Ref `#14331`).
- `infra/rundevoo-run/bootstrap.sh` (lines 6–8 comment): update the stale parenthetical `(the same reason apps/cla-evidence/infra carries .pr-plan-skip; this root deliberately does NOT, per plan TR5)` so it does not contradict the committed `.pr-plan-skip` sentinel.

#### 3.4 Edit `plugins/soleur/test/infra-validation-detect.test.sh`
- Update the `TS9-TS18` property header comment (no longer names a hardcoded `infra/rundevoo-run` rule).
- In the `FIX_PLAN` fixture builder: write `echo "fixture sentinel" > infra/rundevoo-run/.pr-plan-skip` (while `infra/rundevoo-run-2` has no sentinel).
- Update `TS11`:
  - Assert `infra/rundevoo-run` is dropped via its `.pr-plan-skip` sentinel while `infra/rundevoo-run-2` stays in `PLAN_ROOTS` and all three stay in `VALIDATE_ROOTS`.
  - Assert warning annotation is `::warning::excluding infra/rundevoo-run from the terraform-plan matrix (.pr-plan-skip present)`.
  - Keep the `rundevoo-destroy-required` check in `scripts/required-checks.txt`.
  - Add an explicit assertion that `is_planned_elsewhere` no longer appears in `.github/workflows/infra-validation.yml` (`grep -c 'is_planned_elsewhere'` == `0`).
- Update `TS11c`:
  - Replace the 3 `is_planned_elsewhere` mutants with 3 sentinel-filter mutants of `is_plan_skipped` (disabling `is_plan_skipped`, removing the `-s` non-empty check against an empty sentinel, and dropping `is_plan_skipped "$d" ||` from the `PLAN_DIRS` loop) while keeping all 3 `is_on_a_side` / deleted-root mutants.
- Update `TS13`: assert both `apps/cla-evidence/infra/.pr-plan-skip` and `infra/rundevoo-run/.pr-plan-skip` exist and are non-empty (`-s`).
- Update `TS13b`: add `infra/rundevoo-run/.pr-plan-skip` in sorted order (between `apps/keyward/infra/.pr-plan-skip` and `infra/stage0-cpx32-conformance/.pr-plan-skip`) with a comment citing Ref `#14331` and `rundevoo-destroy-required`.

---

## Files to Create

| File | Purpose |
|---|---|
| `infra/rundevoo-run/.pr-plan-skip` | Non-empty sentinel excluding `infra/rundevoo-run` from `infra-validation.yml`'s stateless `plan` matrix (planned by required check `rundevoo-destroy-required`, Ref `#14331`) |
| `knowledge-base/project/plans/2026-12-31-chore-14331-pre-o3-prep-plan.md` | This implementation plan |
| `knowledge-base/project/specs/feat-one-shot-14331-pre-o3-prep/tasks.md` | Implementation task checklist |
| `knowledge-base/project/specs/feat-one-shot-14331-pre-o3-prep/decision-challenges.md` | Technical ruling ledger (P1–P4) |

---

## Files to Edit

| File | Change Summary | Relevant Tests / Guards |
|---|---|---|
| `scripts/capture-bastion-host-key.sh` | Add xtrace refusal (`exit 78`), fetch Tier-B `TF_STATE_AWS_*` via `DOPPLER_READ get`, scrub ambient `AWS_*`/`TF_CLI_ARGS*`/`TF_WORKSPACE` on `tf` calls, update header & backend refusal wording | `scripts/capture-bastion-host-key.test.sh`, `plugins/soleur/test/r2-p4-fence.test.sh`, `apps/web-platform/infra/bastion-ssh-host-key.test.sh` |
| `scripts/capture-bastion-host-key.test.sh` | Extend stub for Tier-B `get` calls + env verification; add `C10`, `R15a/b`, `R16a/b`, `R17`; update `C2`, `X3`, `FLOOR` | `scripts/capture-bastion-host-key.test.sh`, `scripts/guard-vacuity-floor.test.sh` |
| `scripts/lib/doppler-read.sh` | Clarify `tf` mode header comment (no bare `AWS_*` injected; callers hold Tier-B `TF_STATE_AWS_*`); keep `exec` line byte-identical | `scripts/lib/doppler-read.test.sh`, `.github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh`, `tests/scripts/test-infra-privileged-tier-census.sh`, `tests/scripts/test-cf-account-migration-scope.sh` |
| `scripts/lib/doppler-read.test.sh` | Add behavioral row asserting `tf` mode preserves caller ambient `AWS_*` without `secrets get`; raise `MIN_ROWS` `19` → `20` | `scripts/lib/doppler-read.test.sh`, `scripts/guard-vacuity-floor.test.sh` |
| `knowledge-base/engineering/operations/runbooks/inngest-luks-cutover-6894.md` | Move §5c Step 1 prose + Route B credentials prose & command from `prd_terraform` `AWS_*` to `soleur-infra-privileged/prd` `TF_STATE_AWS_*` | `scripts/lint-infra-no-human-steps.py`, `plugins/soleur/test/sole-copy-drift-check.test.sh` |
| `knowledge-base/engineering/operations/runbooks/cf-lb-a-record-gaplessness-verify.md` | Move Fresh-create Step 3 `state pull` block + quiet-window cross-reference from `prd_terraform` `AWS_*` to `soleur-infra-privileged/prd` `TF_STATE_AWS_*` | `scripts/lint-infra-no-human-steps.py` |
| `knowledge-base/engineering/operations/runbooks/vector-redeliver.md` | Update Break-glass callout + snippet to canonical `scripts/lib/doppler-read.sh tfapply plan` (Tier-B state pair + 3-layer loaders); preserve single `admin-ip-refresh` line | `scripts/lint-infra-no-human-steps.py`, `plugins/soleur/test/invocation-axis.test.ts` |
| `infra/github/README.md` | Update the 4 `#8209/#9360` backend `AWS_*` callout notes to state all reads and writes of `soleur-terraform-state` require Tier-B `TF_STATE_AWS_*` (leave Merge queue table untouched) | `tests/scripts/test-audit-ruleset-bypass.sh` |
| `plugins/soleur/skills/admin-ip-refresh/SKILL.md` | Update Sharp Edges bullet (2) from `prd_terraform` `AWS_*` to Tier-B `TF_STATE_AWS_*` / `doppler-read.sh tfapply`; leave YAML frontmatter untouched | `plugins/soleur/test/components.test.ts`, `plugins/soleur/test/invocation-axis.test.ts`, `plugins/soleur/test/devin-cloud-mode.test.ts` |
| `plugins/soleur/skills/admin-ip-refresh/references/admin-ip-refresh-procedure.md` | Add Tier-B `doppler-read.sh tfapply` / CI `manual-rerun` note in Step 7 | `plugins/soleur/test/components.test.ts` |
| `scripts/r2-luks-header-move.sh` | Add `TFSTATE_PR_READABLE_BUCKET`, `say()` token `target=soleur-tfstate-pr-readable`, `s3_req` slot `tfstate-pr-readable`, 5th `_neg_one` target in `do_probe_scope`, update `4-target` → `5-target` comments | `plugins/soleur/test/r2-luks-header-move.test.sh`, `tests/scripts/test-web1-g2-restore-evidence-gate.sh` |
| `plugins/soleur/test/r2-luks-header-move.test.sh` | Add `soleur-terraform-state-pr-readable` to `reset_r2` + `LH17`; update `4-target` → `5-target` comments; raise `LH_FLOOR` `131` → `133` | `plugins/soleur/test/r2-luks-header-move.test.sh`, `scripts/guard-vacuity-floor.test.sh` |
| `scripts/r2-cla-evidence-move.sh` | Add `TFSTATE_PR_READABLE_BUCKET`, `say()` token `target=soleur-tfstate-pr-readable`, `s3_req` slot `tfstate-pr-readable`, 6th `_neg_one` target in `do_probe_scope`, update `5-target` → `6-target` comments | `plugins/soleur/test/r2-cla-evidence-move.test.sh` |
| `plugins/soleur/test/r2-cla-evidence-move.test.sh` | Add `soleur-terraform-state-pr-readable` to `reset_r2` + new `CE30b` mutation row; update `5-target` → `6-target` comments; raise `CLA_FLOOR` `1160` → `1162` | `plugins/soleur/test/r2-cla-evidence-move.test.sh`, `scripts/guard-vacuity-floor.test.sh` |
| `.github/workflows/infra-validation.yml` | Remove hardcoded `is_planned_elsewhere` function, filter branch, and `elif` warning branch; update comment | `plugins/soleur/test/infra-validation-detect.test.sh`, `plugins/soleur/test/changed-path-readers.test.sh` |
| `infra/rundevoo-run/README.md` | Correct line 28 (`.pr-plan-skip` sentinel + `rundevoo-destroy-required` stateful plan) | Manual review + `rundevoo-destroy-required` on PR |
| `infra/rundevoo-run/bootstrap.sh` | Update stale line 7 comment contradicting `.pr-plan-skip` | `tests/scripts/test-single-job-required-gates.sh` |
| `plugins/soleur/test/infra-validation-detect.test.sh` | Add `infra/rundevoo-run/.pr-plan-skip` to fixture, `TS11`, `TS13`, `TS13b`; replace `is_planned_elsewhere` mutants in `TS11c` with sentinel-filter mutants; assert `is_planned_elsewhere` count == 0 | `plugins/soleur/test/infra-validation-detect.test.sh` |

---

## Observability

- **signal_name:** `scope-ok` / `UNEXPECTED-OPEN target=soleur-tfstate-pr-readable` (R2 move probes); `::warning::excluding infra/rundevoo-run from the terraform-plan matrix (.pr-plan-skip present)` (`infra-validation.yml`); `capture-bastion-host-key: Tier-B state ...` stderr diagnostics + exit `78` on xtrace (`scripts/capture-bastion-host-key.sh`).
- **signal_type:** Structured closed-grammar stdout/stderr tokens (R2 move scripts), GitHub Actions workflow annotations (`infra-validation.yml`), fail-closed exit codes + named stderr reasons (`capture-bastion-host-key.sh`, `doppler-read.sh`).
- **where_emitted:** Local operator/CI stdout & stderr (`scripts/r2-luks-header-move.sh`, `scripts/r2-cla-evidence-move.sh`, `scripts/capture-bastion-host-key.sh`, `scripts/lib/doppler-read.sh`) and GitHub Actions `detect-changes` step log + run annotations (`.github/workflows/infra-validation.yml`).
- **alert_or_query:** Automated hermetic CI test suites + GitHub Actions run inspection (`gh run list --workflow infra-validation.yml --branch <branch> --limit 5 --json databaseId,conclusion` and `gh run view <id> --log | grep -F 'excluding infra/rundevoo-run'`). No SSH is used anywhere.
- **discoverability_test.command:** `bash scripts/capture-bastion-host-key.test.sh && bash scripts/lib/doppler-read.test.sh && bash plugins/soleur/test/infra-validation-detect.test.sh && bash plugins/soleur/test/r2-luks-header-move.test.sh && bash plugins/soleur/test/r2-cla-evidence-move.test.sh`

| Failure Mode | Silent or Loud? | How It Surfaces (No SSH) |
|---|---|---|
| `capture-bastion-host-key.sh` fails to fetch Tier-B `TF_STATE_AWS_*` or runs under `-x` | Loud (exit 1 / exit 78) | Named stderr error before `terraform console`, nothing written to pin file |
| Over-scoped LUKS or CLA R2 token can read `soleur-terraform-state-pr-readable` | Loud (exit 1) | Closed-grammar `UNEXPECTED-OPEN ... target=soleur-tfstate-pr-readable code=200` on stdout |
| `infra/rundevoo-run/.pr-plan-skip` deleted or emptied | Loud (CI red) | `infra-validation-detect.test.sh` `TS13` & `TS13b` fail; `infra-validation.yml` emits no skip warning and plans `infra/rundevoo-run` in the stateless matrix |
| `doppler-read.sh tf` regresses ambient `AWS_*` preservation or alters its `exec` shape | Loud (CI red) | `doppler-read.test.sh` and `bridge-run-bodies.test.sh` `C2` fail immediately |

---

## User-Brand Impact

`brand_survival_threshold: single-user incident`

**Worst the target user experiences if this fails, silently or loudly:**
1. **Stale Tier-A reader left behind past O3 (silent until incident, then loud outage extension):** During an emergency bastion host-key re-pin (`capture-bastion-host-key.sh`), an Inngest LUKS passphrase restore (`inngest-luks-cutover-6894.md` Route B), a Cloudflare LB recovery (`cf-lb-a-record-gaplessness-verify.md`), a Vector log-shipping break-glass (`vector-redeliver.md`), a GitHub ruleset disaster recovery (`infra/github/README.md`), or a firewall admin-IP refresh (`admin-ip-refresh`), the operator executes a command that 403s against `soleur-terraform-state` after O3. That extends recovery time during a live production incident — directly threatening a single-user or whole-platform availability outage (e.g., stuck Inngest reminders/jobs or unrecoverable web/bastion access).
2. **Broken `doppler-read.sh tf` (loud CI failure):** Breaking `doppler-read.sh tf` in CI would halt `apply-web-platform-infra.yml`, `apply-deploy-pipeline-fix.yml`, `cf-tunnel-ssh-bridge`, and `inngest-key-rotate.yml`, blocking emergency fixes and deploys to live users. Keeping `tf` mode's `exec` line byte-identical and pinning ambient `AWS_*` preservation eliminates this risk.
3. **3rd state bucket omitted from R2 scope probes (silent security gap):** An over-scoped LUKS-header or CLA-evidence R2 token able to list/read `soleur-terraform-state-pr-readable` would pass `probe-scope` green, widening blast radius if a host/CLA token leaks. Adding the 5th/6th negative target closes that blind spot loudly (`UNEXPECTED-OPEN target=soleur-tfstate-pr-readable`).
4. **Misconfigured `infra/rundevoo-run/.pr-plan-skip` or `infra-validation.yml` (loud CI failure or unintended `apply-rundevoo-infra.yml` change):** An empty sentinel or syntax defect breaks `infra-validation.yml` for all PRs, delaying fixes. Because zero `.tf` files change in `infra/rundevoo-run/`, `rundevoo-destroy-required` proves a `0/0/0` plan on the PR before merge, protecting the parked `rundevoo.run` zone (zero production user impact).

Zero customer-facing runtime code, database schemas, or web-platform infrastructure resources are modified by this PR. Note: editing `plugins/soleur/skills/admin-ip-refresh/**` triggers `web-platform-release.yml` (a live `web-1` container swap vending the updated plugin markdown), `deploy-docs.yml`, and `version-bump-and-release.yml` on merge; all post-merge workflows are monitored to green via `soleur:postmerge`.

---

## Test Scenarios

Every suite below runs hermetically with zero live Doppler/R2/Hetzner/Cloudflare writes:

1. **Part 1 suites:**
   - `bash scripts/capture-bastion-host-key.test.sh` — all existing 31 cases + new `C10` (Tier-B overrides stale ambient `AWS_*`, scrubs `AWS_SESSION_TOKEN`/`AWS_PROFILE`/`AWS_DEFAULT_PROFILE`/`TF_WORKSPACE`/`TF_CLI_ARGS*`, zero secret echo), `R15a/b` (xtrace exit 78), `R16a/b` (failing/empty `TF_STATE_AWS_ACCESS_KEY_ID`), `R17` (failing/empty `TF_STATE_AWS_SECRET_ACCESS_KEY`), `X3` (`get)` + `tf)`).
   - `bash scripts/lib/doppler-read.test.sh` — all 19 existing rows + 1 new row pinning `tf` mode preserves caller ambient `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` (`20/20`, `MIN_ROWS=20`).
   - `bash .github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh` — verifies `C2` pin on `scripts/lib/doppler-read.sh` still passes.
   - `bash apps/web-platform/infra/bastion-ssh-host-key.test.sh` — verifies committed pin and `bastion.tf` contract untouched.
   - `bash plugins/soleur/test/r2-p4-fence.test.sh` — verifies `capture-bastion-host-key.sh` census row stays valid.
   - `bash plugins/soleur/test/sole-copy-drift-check.test.sh` — verifies `inngest-luks-cutover-6894.md` edits do not break `N3b` or section 5c checks.
   - `bash tests/scripts/test-audit-ruleset-bypass.sh` — verifies `infra/github/README.md` edits do not break Guard 2 merge-queue table parity.
   - `python3 scripts/lint-infra-no-human-steps.py knowledge-base/engineering/operations/runbooks/inngest-luks-cutover-6894.md knowledge-base/engineering/operations/runbooks/cf-lb-a-record-gaplessness-verify.md knowledge-base/engineering/operations/runbooks/vector-redeliver.md` — exit `0`.
   - `npm --prefix plugins/soleur test` (or targeted `vitest` on `plugins/soleur/test/components.test.ts`, `invocation-axis.test.ts`, `devin-cloud-mode.test.ts`) — verifies `SKILL_DESCRIPTION_WORD_BUDGET` and `vector-redeliver.md|admin-ip-refresh` line count stay green.
2. **Part 2 suites:**
   - `bash plugins/soleur/test/r2-luks-header-move.test.sh` — `133 passed, 0 failed` (`LH_FLOOR=133`), including `LH17` mutation of `soleur:soleur-terraform-state-pr-readable`.
   - `bash plugins/soleur/test/r2-cla-evidence-move.test.sh` — `1162 passed, 0 failed` (`CLA_FLOOR=1162`), including `CE30b` mutation of `soleur:soleur-terraform-state-pr-readable` and `CE47` PUT-site guard.
   - `bash tests/scripts/test-web1-g2-restore-evidence-gate.sh` — verifies `r2-luks-header-move.sh` integration untouched.
3. **Part 3 suites:**
   - `bash plugins/soleur/test/infra-validation-detect.test.sh` — all rows green, including updated `TS11`, `TS11c` sentinel mutants, `TS13`, `TS13b` (6 sentinels including `infra/rundevoo-run/.pr-plan-skip`), `TS18` unchanged.
   - `bash plugins/soleur/test/changed-path-readers.test.sh` — verifies `infra-validation.yml` diff/sentinel handling stays green.
   - `bash tests/scripts/test-single-job-required-gates.sh` — verifies `infra/rundevoo-run/bootstrap.sh` exclusion entry stays valid.
4. **Cross-repo guards & meta-suites:**
   - `bash tests/scripts/test-cf-account-migration-scope.sh`
   - `bash tests/scripts/test-infra-privileged-tier-census.sh`
   - `bash scripts/guard-vacuity-floor.test.sh`
   - `bash scripts/fixture-relative-assert.test.sh` (and `fixture-dir-operand-assert.test.sh` if present)
   - `bash scripts/lib/test-affected-paths.sh` / affected-path coverage check
   - `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh` on `knowledge-base/project/specs/feat-one-shot-14331-pre-o3-prep/decision-challenges.md` (after CTO rulings replace `pending - assumed:`)

---

## Acceptance Criteria

- [ ] **AC 1 (Zero forbidden paths):** `git diff --name-only origin/main...HEAD` touches zero files under `apps/web-platform/infra/**`, zero edits to `knowledge-base/engineering/operations/runbooks/bastion-host.md`, zero edits to `ADR-327*`, and zero edits to `scripts/r2-state-pair.sh`.
- [ ] **AC 2 (`capture-bastion-host-key.sh` Tier-B migration):** `scripts/capture-bastion-host-key.sh` refuses xtrace (exit 78), fetches `TF_STATE_AWS_ACCESS_KEY_ID` and `TF_STATE_AWS_SECRET_ACCESS_KEY` from `soleur-infra-privileged/prd` via `DOPPLER_READ get`, overrides stale ambient `AWS_*` and scrubs `AWS_SESSION_TOKEN`/`AWS_PROFILE`/`AWS_DEFAULT_PROFILE`/`TF_WORKSPACE`/`TF_CLI_ARGS*` on both `tf` reads, never echoes secrets, and `bash scripts/capture-bastion-host-key.test.sh` passes at the raised floor.
- [ ] **AC 3 (`doppler-read.sh tf` audit & pin):** `scripts/lib/doppler-read.sh` keeps its `tf` `exec` line byte-identical, documents the Tier-B ambient `AWS_*` precondition in its header, and `bash scripts/lib/doppler-read.test.sh` passes `20/20` (`MIN_ROWS=20`) including the ambient `AWS_*` preservation test, while `bridge-run-bodies.test.sh` stays green.
- [ ] **AC 4 (Runbooks, README, and `admin-ip-refresh` migrated):** `inngest-luks-cutover-6894.md` (§5c Step 1 + Route B), `cf-lb-a-record-gaplessness-verify.md` (Step 3 `state pull` + note), `vector-redeliver.md` (Break-glass block), `infra/github/README.md` (all four backend `AWS_*` callouts), and `plugins/soleur/skills/admin-ip-refresh/SKILL.md` (+ `references/admin-ip-refresh-procedure.md`) contain zero remaining instructions to read `soleur-terraform-state` with `prd_terraform`'s `AWS_*` pair; `admin-ip-refresh/SKILL.md` frontmatter `description:` is byte-identical; `lint-infra-no-human-steps.py`, `sole-copy-drift-check.test.sh`, `test-audit-ruleset-bypass.sh`, `components.test.ts`, and `invocation-axis.test.ts` all pass.
- [ ] **AC 5 (3rd state bucket in both R2 move probes):** Both `scripts/r2-luks-header-move.sh` (5 negative targets) and `scripts/r2-cla-evidence-move.sh` (6 negative targets) declare `TFSTATE_PR_READABLE_BUCKET="soleur-terraform-state-pr-readable"`, accept `target=soleur-tfstate-pr-readable` in `say()`, resolve slot `tfstate-pr-readable` in `s3_req()`, and probe it in `do_probe_scope()`. Both suites (`r2-luks-header-move.test.sh` at `LH_FLOOR=133`, `r2-cla-evidence-move.test.sh` at `CLA_FLOOR=1162`) pass with individual over-scoped mutation tests for `soleur-terraform-state-pr-readable`.
- [ ] **AC 6 (`infra/rundevoo-run/.pr-plan-skip` replaces hardcoded exclusion):** Non-empty `infra/rundevoo-run/.pr-plan-skip` exists; `is_planned_elsewhere` is completely absent from `.github/workflows/infra-validation.yml`; `infra/rundevoo-run/README.md` line 28 (and `bootstrap.sh` line 7 comment) accurately describes `.pr-plan-skip` + `rundevoo-destroy-required`; `bash plugins/soleur/test/infra-validation-detect.test.sh` passes with updated `TS11`, `TS11c` sentinel mutants, `TS13`, and 6-entry `TS13b` census.
- [ ] **AC 7 (Cross-repo guards & PR checks green):** `test-cf-account-migration-scope.sh`, `test-infra-privileged-tier-census.sh`, `guard-vacuity-floor.test.sh`, `fixture-relative-assert.test.sh`, `changed-path-readers.test.sh`, `test-single-job-required-gates.sh`, and `r2-p4-fence.test.sh` all pass; on the PR, `rundevoo-destroy-required` plans `0/0/0` and PR title/body uses `Ref #14331` (never `Closes #14331`).

---

## Non-Goals

- Editing `knowledge-base/engineering/operations/runbooks/bastion-host.md` (owned by open PR `#15037`).
- Editing `apps/web-platform/infra/sentry/README.md` or ANY file under `apps/web-platform/infra/**` (deliberately avoids triggering `apply-web-platform-infra.yml` and web-platform deploy).
- Editing `ADR-327` or `scripts/r2-state-pair.sh`.
- PR C items from `#14331` comment `8254961990` §2 (`scripts/pr-stateless-plan.sh` `workspace` gap, F9 `.terraform/modules/modules.json` check, CQ-1 nested `sentry` description fix, backend bucket swaps for Sentry/rundevoo, ADR-320 gate).
- Editing historical P5/P6 runbook prose in `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md`.
- Performing operator steps O1, O2, O3, or O4 (credential minting, state copies, revocations, relays).
- Closing `#14331`.
