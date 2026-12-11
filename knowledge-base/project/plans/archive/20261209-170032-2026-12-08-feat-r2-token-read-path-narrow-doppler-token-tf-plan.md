---
title: "PR-B for #13199: the loader reads the R2 account tokens from their isolated Doppler project (#13623-B), and DOPPLER_TOKEN_TF reaches only the jobs that need it (#13626)"
date: 2026-12-08
slug: feat-r2-token-read-path-narrow-doppler-token-tf
branch: feat-one-shot-13626-13623b-r2-token-read-path
issue: 13626
closes: 13626   # PR body: "Closes #13626", "Ref #13623" (R2-O4 still follows), "Ref #13199"
pr: 13788
type: feat
priority: p2
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

## Enhancement Summary

**Deepened on:** 2026-12-08
**Gates:** User-Brand Impact, Observability, PAT, Encryption Posture, Guard Contract
(`lint-guard-contract.py` rc=0) and Scope Check all passed. Downtime, network, UI and task-design
gates were not triggered.
**Review agents:** security-sentinel, architecture-strategist, a verify-the-negative grep pass.
Plan review before deepen: user-impact-reviewer and the CPO (sign-off with conditions, applied).

### Key Improvements

1. **The job count is corrected** to 35 opted-in jobs (34 plus the drift web leg). AC-P3 now
   expects 35.
2. **The reach statement is corrected.** The broad token keeps a two-hop route to the R2 tokens
   through `DOPPLER_TOKEN_TF` after R2-O4, until #13790. The broad-token holders outside the
   loader are named.
3. **Every refusal now fires before the generic export**, and the isolated payload is
   shape-checked before any jq call that could echo it.
4. **The owner-act commands are hardened.**
   - The R2-O1+O2 pipe has a `dp.st.` guard, a throwaway `HOME` and discarded stderr.
   - A sha256 mismatch exits non-zero.
   - A pre-merge sweep checks that no other key aliases `DOPPLER_TOKEN_TF`.
   - The orphan-token recovery is written out.
5. **Census additions.**
   - G8b covers the DTF population.
   - G8d scans terraform calls inside scripts and pins the LUKS, host-replace and key-rotation
     jobs by name.
   - New row G8g: every script that reads the token refuses the stand-in.
   - Every new row has a fixture branch.

### New Considerations Discovered

- After R2-O4, a non-opted job's alias check has no isolated value to compare against. A one-off
  names-only sweep is now an R2-O4 precondition, and the residual is stated in ADR-241.
- `heartbeat-live-reconcile` runs no terraform at all; `terraform console` callers are all already
  opted in.

## Overview

This is PR-B of the #13199 cutover preconditions, on draft PR #13788. PR-A (#13690, merged
2026-12-08 as 4b01b43d) hardened the loader's launch shell and declared the empty Doppler project
`soleur-r2-account-tokens` with its `prd` environment. PR-B adds two things to the infra-credentials
loader (`.github/actions/infra-credentials/action.yml`) and pins both in the Tier-B census:

1. **#13623-B: the R2 read path.** When a job opts in with `r2-account-tokens: true`, the loader
   reads `CF_API_TOKEN_R2_SOLEUR` and `CF_API_TOKEN_R2` from the isolated project, not from
   `soleur-infra-privileged/prd`.
   - It authenticates with a new read service token, `gha-r2-account-tokens`, stored as the GitHub
     environment secret `DOPPLER_TOKEN_R2_ACCOUNT_TOKENS` in the existing main-only environment
     `infra-privileged`.
   - Exactly three jobs name that secret, and only on their loader step:
     `apply-web-platform-infra.yml::apply`, `apply-deploy-pipeline-fix.yml::apply`, and the
     `apps/web-platform/infra` leg of `scheduled-terraform-drift.yml::drift-check`.
   - There is no fallback to the broad copies; every failure is a named refusal.
2. **#13626: withhold `DOPPLER_TOKEN_TF` by opt-in.** A new loader input `doppler-token-tf: true`
   hands the real workplace personal token to the jobs that configure the Terraform `doppler`
   provider or read the token. Every other loader job gets an inert stand-in.
   - 48 broad-arm loader jobs receive the token today. After PR-B, 35 receive it: 34 jobs with `true`,
     plus the drift job on its web leg only.
   - Replacing the personal token with a non-personal identity is not possible without a paid
     plan, and would not narrow its reach anyway (evidence below). That option is deferred to
     #13790.

It also fills the runbook row R2-O1+O2's `<SECRET>`/`<ENV>` placeholders and makes that row a
pre-merge step, updates ADR-241's reach statement, the C4 model, the encryption-posture ledger,
and the remaining readers of the old copies (`scripts/lib/doppler-read.sh tfapply`, the #13505
expiry follow-through, the `variables.tf` scope ledger).

**Sequencing, for the PR body.** After review and before merge, the owner runs R2-O1+O2 (mint
the read token and store it) and R2-O3 (copy the two values), each on its own typed go. The
merging session then checks names and sha256 digests only. Without those acts, all three R2 jobs
stop at `r2_account_tokens_token_missing` and the merge's own push-apply fails. The merge enqueues
on the merge queue with `gh pr merge 13788 --squash`, and it needs the owner's typed go naming
that command. #13623 stays open: R2-O4, which deletes the broad copies, follows in its own step.

## Research Insights

### Premise Validation

Checked on 2026-12-08 with `gh` and `git`:

- **Issues.** #13626, #13623 and #13199 are OPEN.
- **PRs.** PR-A #13690 is MERGED (4b01b43de3). PR-B #13788 is an OPEN draft with the placeholder
  body.
- **Collision pre-check.** The only open PR naming #13626 is #13788, which is this PR. The foreign
  `test-all.sh` processes belong to the `feat-one-shot-inngest-replace-hygiene` worktree (#13751),
  a different scope.
- **Branch.** It sits at the `origin/main` tip, so there is no drift since the cut.
- **Cited artifacts exist.**
  - `r2-account-tokens-project.tf`.
  - The runbook row R2-O1+O2 with `<SECRET>`/`<ENV>`.
  - Census rows G8a and G8b, plus `G7_PROJECTS`, which includes `soleur-r2-account-tokens`.
  - ADR-241 entries 2026-12-06 (#13199 P3) and 2026-12-07 (#13623-A).
- **Prior rulings.** A 2026-12-07 CTO ruling already chose "withhold" for #13626, in the archived
  `specs/archive/20261208-163133-feat-one-shot-13199-r2-move-next-phase/decision-challenges.md`.
  This plan re-measured the identity question rather than inheriting it; the conclusion holds.
- **ADR corpus.** Searched for the mechanism (Doppler service account, project-scoped identity).
  - ADR-164 chose a project-scoped service account for the token-drift scan.
  - ADR-168 superseded it after a live measurement: a service account with
    `workplace_permissions = []` "could neither enumerate NOR read". The values that would work
    (`all_enclave_projects`, or any `workplace_role`) reach every project.
  - So "replace with a project-scoped identity" is a mechanism this repo already measured and
    retired.

**Doppler identity evidence (#13626's first step).**

- The docs (docs.doppler.com/docs/service-accounts, fetched 2026-12-08) say: "Service accounts is
  available with our Team and Enterprise plans."
- doppler.com/pricing lists service accounts under Team, and custom roles as a Team add-on or
  Enterprise. Projects are capped at Developer 10, Team 250.
- `knowledge-base/operations/expenses.md` records the Developer (free) plan. The account holds
  10/10 projects.
- The Terraform docs (docs.doppler.com/docs/terraform) say writes need a personal token, and do
  not document service-account project management.
- Terraform manages `doppler_project.r2_account_tokens` itself. Any identity that manages the
  Terraform-managed projects therefore reaches the R2 project.

Conclusion: a non-personal identity is plan-gated, which is a money decision, and it does not
narrow reach. It is deferred to #13790.

### Job inventory (repo research, 2026-12-08)

The loader is called by 25 workflow files: 59 loader steps in 58 jobs.

- **Deploy-channel arm.** 10 jobs. This arm never exports `DOPPLER_TOKEN_TF`.
- **Broad arm.** 48 jobs. Every one of the five roots with a `provider "doppler"` takes
  `doppler_token = var.doppler_token_tf`:
  - `apps/web-platform/infra/main.tf`
  - `git-data-root-key/main.tf`
  - `rung2-rehearsal/main.tf`
  - `inngest-provision-rehearsal/main.tf`
  - `apps/keyward/infra/main.tf` (no CI job runs it)
- **Why a target list does not save a job.** The variable has no default and no validation, and
  Terraform resolves every root variable before `-target` pruning (`variables.tf`, the
  `cf_api_token_r2` ledger's NO DEFAULT note). So any plan, apply or destroy on those roots needs a
  value.

**NEEDS the real token (35 jobs: 34 below plus the drift job's web leg; deepen-plan corrected an earlier "35+1" double count).**

- **Main root:**
  - `apply-deploy-pipeline-fix::apply`.
  - `apply-web-platform-infra`: `apply`, `inngest_host`, `inngest_host_replace`,
    `registry_host_replace`, `registry_region_migrate`, `registry_luks_recut`,
    `git_data_host_replace`, `workspaces_luks_cutover`, `workspaces_luks_recut`, `web_host_create`,
    `web_host_replace`, `git_data_host_create`, `ci_ssh_token_replace`, `inngest_link_flag`,
    `vector_redeliver`.
  - `bastion-host-create::bastion_host_create` and `bastion-host-replace::bastion_host_replace`.
  - `cf-lb-overlay`: `ga_overlay`, `ga_monitor_fix`, `ga_monitor_https`, `ga_pool_update`.
- **Other roots:**
  - `apply-git-data-root-key::apply`.
  - `git-data-rung2-rehearsal`: `rehearse`, `teardown`.
  - `inngest-provision-rehearsal`: `rehearse`, `teardown`. `teardown` also reads `$DOPPLER_TOKEN_TF`
    directly.
- **Script readers:**
  - `inngest-key-rotate`: `apply1`, `reboot`, `apply2` (`scripts/inngest-key-rotate.sh` refuses an
    empty token).
  - `key-rotate`: `apply`, `clear` (`scripts/key-rotate.sh` `kk_copy_state` and
    `kk_egress_previous_feed`). Which mode reaches which read is untraced, so the CTO's rule
    counts them as needing it.
  - `mint-origin-ca-cert::mint` (`no_provider_token`).
  - `web-host-escrow-diagnose::escrow-check` (`scripts/web-host-escrow-preflight.sh` refuses a
    non-`dp.pt.` value).
- **Per leg:** `scheduled-terraform-drift::drift-check`, on its `apps/web-platform/infra` leg only.

**Does NOT need it (13 jobs).**

- `apply-github-infra::apply`, `apply-rundevoo-infra::apply`, `apply-sentry-infra::apply`: their
  roots have no doppler provider.
- `cf-lb-overlay`: `staging_record`, `staging_overlay`, `staging_teardown` (the `lb-staging` root:
  hcloud and cloudflare only).
- `apply-web-platform-infra`: `registry_pull_path_gate`, `registry_store_restore`,
  `entrypoint_audit` (no terraform).
- `cutover-inngest::cutover` (its broad step runs no terraform and reads no token).
- `git-data-cutover`: `cutover`, `wipe`.
- `scheduled-terraform-drift::heartbeat-live-reconcile`. It runs no terraform at all: no
  `setup-terraform` step, only `bun plugins/soleur/scripts/reconcile-live-heartbeats.ts` plus `gh`
  calls. This was corrected by the deepen-plan grep pass; the earlier "terraform output only"
  rationale was wrong, though the verdict stands.
  - Separately, `terraform output` does not count under D4. Measured 2026-12-08 on Terraform
    1.17.2: `terraform output -raw` on a root with a required variable that has no value printed
    the output with rc=0.
- **Deepen-plan grep pass (2026-12-08):**
  - Claims 1-5 and 7-11 hold. The five doppler roots are
    `apps/{keyward/infra,web-platform/infra,web-platform/infra/git-data-root-key,web-platform/infra/inngest-provision-rehearsal,web-platform/infra/rung2-rehearsal}/main.tf`.
  - The five env-first token readers are exactly the Phase 3 step 8 list.
  - Every loader job that runs `terraform console` on the main root (`apply-deploy-pipeline-fix::apply`,
    `apply-web-platform-infra::apply`, `web_host_create`, `web_host_replace`) is already in the
    needs list.
  - `registry_pull_path_gate` sources `tests/scripts/lib/stock-preflight-gate.sh`, which runs
    `terraform show -json` only on a failure path, behind `command -v terraform`, in a job with no
    `setup-terraform` step. `show` reads state without configuring providers, so G8d treats `show`
    as not-needs.
  - `apps/keyward/bin/keyward-admin.ts` sets `TF_VAR_doppler_token_tf` from its own Doppler read.
    It is an operator CLI, not a CI job, so it is out of the G8d population.

The classification rests on greps of run bodies and directly invoked scripts. Sourced
`scripts/lib/*-gate.sh` helpers were not traced end to end. Census row G8d (below) derives the set
from the tree, so an untraced reader shows up as unclassified rather than silently withheld.

### Environments (measured)

- **The three R2 jobs** all bind the literal environment `infra-privileged`, as does every drift
  matrix leg.
- **`infra-privileged`** is bound by 35 jobs: the 3 R2 jobs, 27 other loader jobs, and 5
  non-loader jobs.
- **No `github_actions_environment_secret` exists in any `.tf` file.** Environment secrets are
  owner-set (ADR-241 D3).
- **Precedents for a narrow-project read token held as an environment secret:**
  `DOPPLER_TOKEN_INFRA_APP` (bound by 3 jobs on `infra-privileged`) and
  `DOPPLER_TOKEN_DEPLOY_CHANNEL`. The C4 edge calls this "least privilege by reference under the
  main-only policy, not a boundary against a change merged to main".
- **Precedent for passing a secret on one drift leg only:**
  `SENTRY_IAC_AUTH_TOKEN: ${{ matrix.directory == 'apps/web-platform/infra/sentry' && secrets.SENTRY_IAC_AUTH_TOKEN || '' }}`
  in `scheduled-terraform-drift.yml`.
- **Merge queue.** The `main` ruleset's merge queue is `merge_method: SQUASH`, read from
  `gh api repos/jikig-ai/soleur/rules/branches/main` on 2026-12-08.

### Code anchors (by content)

- **`action.yml`:**
  - `readonly R2_NAMES=(CF_API_TOKEN_R2_SOLEUR CF_API_TOKEN_R2)`.
  - `r2_read() { printf '%s' "$payload" | jq …` is the one site that reads the real values today.
  - The `r2_aliased=` alias check.
  - The generic loop skip `[[ " ${R2_NAMES[*]} " == *" ${k^^} "* ]] && continue`.
  - The `export_pair` writer.
  - The input checks `case "${R2_ACCOUNT_TOKENS_OPT_IN:-}" in true|false)`.
  - The notice line `source=tier_b exported=${n} … r2_account_tokens=${r2_state}`.
- **`infra-credentials.test.sh`:**
  - `MIN_ASSERTIONS=342`.
  - The R2 rows `r2.0`-`r2.11` and `gar.1`, with helpers `r2_run`, `r2_row` and `r2_payload`.
  - The Guard 8 rows `8.1`-`8.8`.
  - The fake `doppler` stub dispatches on the exact argv in `case "$args"`. The narrow arm already
    has a token check (`STUB_EXPECT_DEPLOY_TOKEN`).
- **`test-infra-privileged-tier-census.sh`:**
  - `ENV_SECRETS = [`, `TIER_B_ENVIRONMENTS =`, `G8_OPTIN_KEYS = ("r2-account-tokens", "github-app-runtime-token")`.
  - `def loader_optins(key):`, `R2_OPTIN_EXPECTED =`, `check("G8a:`, `check("G8b:`.
  - Floors: `CENSUS_ROWS=56`, `MUTANT_FLOOR=233`, `FLOOR=567`.
  - G8c-G8g are free ids (grep 2026-12-08).
- **Tests that pin a loader step's `with:` dict exactly** and will need the new key:
  - `plugins/soleur/test/web-host-escrow-diagnose-workflow.test.sh` (S5);
  - `tests/scripts/test-bastion-host-replace-workflow.sh`;
  - `tests/scripts/test-cf-lb-overlay-gate.sh`.
  - Others read single keys: `git-data-rung2-rehearsal.test.sh` and
    `terraform-target-parity.test.ts`.
- **`apply-web-platform-infra.yml`** is bound by its own 488,000-byte per-file ceiling
  (`APPLY_WEB_PLATFORM_INFRA_CEILING_BYTES` in `plugins/soleur/test/workflow-file-size.test.ts`),
  not the shared 490,000-byte gate (`WORKFLOW_FILE_GATE_BYTES`). PR-B adds about 15 opt-in lines
  plus one secret line, roughly 650 bytes. *Re-measured 2026-12-09 (review perf-2), after merging
  `main`:* 479,970 bytes, so 8,030 bytes of headroom to the 488,000 ceiling.

### Institutional learnings applied

- `2026-12-01-a-fail-closed-gate-must-census-the-callers-that-can-never-satisfy-it.md` and
  `2026-12-01-a-narrower-credential-load-inherited-a-gate-that-needed-the-broad-one.md`. A withhold
  needs a reverse census (G8d) as well as an exact map (G8c).
- `2026-11-25-i-fixed-the-gate-instead-of-the-workflow-and-shipped-an-empty-token.md`. An
  unnamed or absent secret resolves to "" with no error. Hence the named
  `r2_account_tokens_token_missing` refusal and the pre-merge names check.
- `2026-05-20-doppler-write-token-bootstrap-cycle-and-access-enum.md`. `${{ secrets.X }}` is
  interpolated at job start, so the secret must exist before the first opted-in run, which is the
  merge's own push-apply.
- `2026-03-29-doppler-service-token-config-scope-mismatch.md`. Explicit `-p/-c` makes a mis-bound
  service token fail loudly (ADR-168).
- `2026-05-04-github-secrets-cannot-start-with-github-prefix.md`. `DOPPLER_TOKEN_R2_ACCOUNT_TOKENS`
  complies.
- `2026-03-21-github-actions-heredoc-yaml-and-credential-masking.md`. Values written to
  `$GITHUB_ENV` are not auto-masked; mask every line first.
- Sharp edges applied:
  - a census with a red unclassified bucket plus an unseen-instance row (G8d, G8f);
  - a reverse census for a fail-closed gate;
  - binding briefs list the facts that disqualify each option;
  - every named artifact is verified against the repo.

### CLI verification

- `doppler configs tokens create [name] -p -c --access read --plain`: verified against
  `doppler configs tokens create --help` on CLI v3.77.1, 2026-12-08.
- `gh secret set NAME --env ENV` reads the value from stdin when `--body` is absent: verified
  against `gh secret set --help`, 2026-12-08.

### Property List

- **P1.** An opted-in R2 job receives both R2 tokens from `soleur-r2-account-tokens/prd` only. A
  broad-project copy never reaches any job's `$GITHUB_ENV` by any path.
- **P2.** A missing, unreadable or mis-bound R2 read token, a missing name, or an unexpected key
  stops the job with a named verdict before anything is exported. Nothing is partially delivered,
  and nothing falls back.
- **P3.** Every line of every value the loader reads from the isolated project is masked before
  any other use.
- **P4.** Exactly the three R2 jobs name `secrets.DOPPLER_TOKEN_R2_ACCOUNT_TOKENS`, only into the
  loader's new input, and the drift job only on its web leg.
- **P5.** `DOPPLER_TOKEN_TF` and `TF_VAR_doppler_token_tf` carry the real value only in jobs that
  opt in. Every other loader job carries an inert stand-in that a `prd_terraform` plant cannot
  override.
- **P6.** The opt-in set equals the set derived from the tree by the needs criterion. A job that
  needs the token and does not opt in reds the census.
- **P7.** The recorded reach (ADR-241, runbook, C4, ledger, `variables.tf`) states the post-PR-B
  truth exactly, and the rotation and re-mint instructions point at the authoritative copy.
- **P8.** The owner acts that must precede the merge are named with their exact secret,
  environment and token names, plus a names-and-digests verification.

### Cut List

- **A new GitHub environment for the R2 token.** Cut. It would have to duplicate
  `DOPPLER_TOKEN_INFRA_PRIVILEGED`, and Terraform would create it in the very merge whose apply
  needs the secret. P4 is covered by the census row G8e instead (CTO, Item 2).
- **One token per R2 job.** Cut. All three sit in the same environment, so it buys no narrowing
  (CTO).
- **A fallback to the broad copies.** Cut. It would hide a missing secret and keep the old reach
  (P2).
- **Replacing DOPPLER_TOKEN_TF with a service account.** Deferred to #13790 (plan-gated; no
  narrowing).
- **Moving DOPPLER_TOKEN_TF into its own project.** Deferred to #13790 (10/10 project cap).
- **Deleting the broad copies (R2-O4).** Not in this PR. It is an irreversible owner act after
  PR-B's jobs are green, and #13623 closes with it.

## Research Reconciliation — Spec vs. Codebase

| Brief / prior plan says | Codebase / evidence says | Plan does |
|---|---|---|
| Runbook R2-O1+O2: mint "After the merge's push apply is green" | The new loader refuses an opted-in job whose token input is empty, and the merge itself fires the push-apply (`apply-web-platform-infra.yml` is edited). | R2-O1+O2 becomes a pre-merge step, with a read-proof before the store (CTO, Item 7). |
| The brief's merge command form (prior PR-A used `--merge`) | The `main` merge queue enforces `merge_method: SQUASH`. | `gh pr merge 13788 --squash`. |
| "held only by the three R2 jobs" | `infra-privileged` is bound by 35 jobs, and GitHub hands a job only the secrets its text names. | The "only" holds by reference and is pinned by census row G8e, not by environment binding. Stated as such in ADR-241. |
| #13626 issue: "48 broad-project loader jobs" | 48 confirmed; 35 need the token (34 plus the drift job's web leg). | The withhold narrows 48 to 35. The residual is stated exactly. |
| Prior plan: "PR-B fixes `<SECRET>` and `<ENV>`" | Neither name existed in the repo. | `DOPPLER_TOKEN_R2_ACCOUNT_TOKENS` / `infra-privileged`, token `gha-r2-account-tokens` (CTO). |

## Decisions

All rulings are rows in `knowledge-base/project/specs/feat-one-shot-13626-13623b-r2-token-read-path/decision-challenges.md`.

- **D1 (CTO, Item 1): withhold DOPPLER_TOKEN_TF by opt-in.** Replacement and isolation are
  deferred to #13790. Dissent: this narrows about 27% while the token stays readable in
  `soleur-infra-privileged/prd` by any `DOPPLER_TOKEN_INFRA_PRIVILEGED` holder.
- **D2 (CTO, Item 2): one read token for all three R2 jobs.**
  - Secret `DOPPLER_TOKEN_R2_ACCOUNT_TOKENS` in environment `infra-privileged`.
  - Doppler token name `gha-r2-account-tokens`, access `read`.
  - The drift job passes it as
    `${{ matrix.directory == 'apps/web-platform/infra' && secrets.DOPPLER_TOKEN_R2_ACCOUNT_TOKENS || '' }}`.
- **D3 (CTO, Item 3): the R2 read path.** Sub-rulings (a)-(j) are implemented in Phase 2 below.
- **D4 (CTO, Item 4): the DOPPLER_TOKEN_TF withhold.**
  - The input, the stand-in, the alias extension, the notice field and the arm behaviour are
    implemented in Phase 3.
  - The needs criterion: a job needs the token iff it runs a terraform
    plan/apply/destroy/import/refresh on any of the five doppler-provider roots (whatever its
    `-target` list), or a run step or an invoked or sourced script reads either name.
  - `terraform output`, `state`, `init`, `validate` and `fmt` do not count.
  - An untraced reader counts as needs.
  - A reader that takes the token from the environment first refuses the stand-in by name.
- **D4b (planning, derived from the R2 precedent and the CTO's "every failure closed and named"):**
  an opted-in job whose broad payload lacks `DOPPLER_TOKEN_TF` is refused with
  `doppler_token_tf_absent`, rather than handed the stand-in to fail later with a 401.
- **D5 (CTO, Item 5): census rows.**
  - G8c: the exact `doppler-token-tf` map.
  - G8d: the derived reverse census.
  - G8e: the R2 secret holders.
  - G8f: an unseen-instance mutant under G8d (a mutant, not a row).
  - G8g: every repo script that reads `DOPPLER_TOKEN_TF` also carries the stand-in refusal
    (added at plan review, user-impact F3).
  - G8b is extended to the new keys AND its population: a job opted in to `doppler-token-tf`
    has exactly one loader step (architecture review finding 3). The floors are measured.
- **D6 (CTO, Item 6): everything that names the old copies as authoritative moves in this PR.**
  That covers `tfapply`, the #13505 follow-through, the `variables.tf` ledger, C4 and the posture
  ledger.
- **D7 (CTO, Item 7): pre-merge bar.**
  - The pre-merge owner acts and the names/sha256 checks come first.
  - The merge's push-apply is the acceptance test.
  - Rollback is a revert PR.
  - A post-merge dispatch of `scheduled-terraform-drift.yml` follows, with a watch.
  - Merge method squash.

## Implementation Phases

### Phase 0: preflight (read-only)

1. Rebase on `origin/main`. If #13751 has merged, re-measure every floor rather than hand-merging
   the numbers.
2. Re-run the inventory greps to confirm 48 broad loader jobs and the R2 opt-in set:
   - `git grep -n "uses: ./.github/actions/infra-credentials" .github/workflows`
   - `git grep -n "r2-account-tokens:" .github/workflows`
3. Re-read every anchor above by content (cq-cite-content-anchor-not-line-number).

### Phase 1: failing tests first (`test(infra-credentials): …`)

Write the new loader rows, the census rows and their mutants before the code, and confirm that
each fails for the expected reason (cq-write-failing-tests-before).

**Loader suite (`.github/actions/infra-credentials/infra-credentials.test.sh`).**

1. **Stub.** Add a case arm for
   `secrets download --no-file --no-fallback --format json -p soleur-r2-account-tokens -c prd`.
   - It answers from `STUB_R2_PAYLOAD` only when `DOPPLER_TOKEN` equals `STUB_EXPECT_R2_TOKEN`
     (default `dp.st.R2-FIXTURE`), and exits with `STUB_R2_RC` otherwise.
   - It writes a token-shaped stderr fixture on failure.
   - Thread `DP_R2` (positional argument 10, using the `-` rather than `:-` form so an explicit ""
     reaches the loader) and `DOPPLER_TOKEN_TF_OPT_IN` through the run helper.
   - Broad and isolated fixtures carry **distinct** values for the same names, so a row can tell
     which project was delivered.
2. **New R2 rows (`r2i.*`).**
   - **r2i.1:** opted in with both names in the isolated project.
     - Delivered, with all four names carrying the isolated values.
     - No broad value appears anywhere in `$GITHUB_ENV` or the log.
     - Every value appears in the log only inside its `::add-mask::` line.
     - The stub saw the exact argv and the expected token.
     - The notice reads `r2_account_tokens=delivered`.
   - **r2i.2:** opted in, `DP_R2` empty: `r2_account_tokens_token_missing`. No isolated call is
     made, and the four names stay at the stand-in.
   - **r2i.3:** opted in, isolated read fails (`STUB_R2_RC=1`; wrong token): `r2_account_tokens_read_failed rc=`.
     The stderr fixture is absent from the output and present in
     a `mktemp` file `$RUNNER_TEMP/r2-err.XXXXXX`, removed when the step exits; `cause=unknown` (review fix 2026-12-09).
   - **r2i.4:** opted in with one, the other, or neither name in the isolated project:
     `r2_account_tokens_absent project=soleur-r2-account-tokens missing=<exact names>`, nothing
     delivered.
   - **r2i.5:** an extra key (`EXTRA_FIXTURE`) in the isolated project:
     `r2_account_tokens_unexpected_keys keys=EXTRA_FIXTURE`. Names only, no value printed,
     nothing delivered.
   - **r2i.6:** a non-empty `DP_R2` without the opt-in, on each of the Tier-B, legacy and narrow
     arms: `r2_account_tokens_token_unrequested`, raised before any Doppler call and any
     `$GITHUB_ENV` write.
   - **r2i.7:**
     - On opt-in, a broad key (neither R2 name) equal to an isolated value:
       `r2_account_tokens_aliased`, naming that key.
     - A broad R2 copy whose value differs from the isolated one: a `::warning`
       (`r2_broad_copy_differs`) and delivery of the isolated values.
   - **r2i.8:** a non-opted job always reports `r2_account_tokens=withheld`, with
     `r2_broad_copies=present|partial|absent` matching the broad payload (three fixtures).
   - **r2i.9:** Doppler metadata keys in the isolated payload (`DOPPLER_PROJECT`,
     `DOPPLER_CONFIG`, `DOPPLER_ENVIRONMENT`) are filtered. They neither trip r2i.5 nor reach
     `$GITHUB_ENV`.
   - **r2i.10:** a multi-line isolated value is masked line by line (the PEM precedent).
3. **Adapt the existing rows** whose fixtures assume delivery from the broad payload (r2.2,
   r2.3, r2.10) to the isolated source. Keep each row's id and claim. The broad-alias row r2.10
   keeps its non-opted half unchanged.
4. **New DOPPLER_TOKEN_TF rows (`dtf.*`).** A shared fixture carries `DOPPLER_TOKEN_TF="dp.pt.TF-FIXTURE"`.
   - **dtf.0:** the written stand-in equals `dp.pt.tierAplaceholderNotARealToken0000000000`
     (it contains the word `placeholder`, so a secret scanner or a reader can tell it is not real;
     security review finding 8),
     matches `^dp\.pt\.[A-Za-z0-9._-]+$` (the `web-host-escrow-preflight.sh` shape), and equals the
     `infra-validation.yml` PR-plan placeholder. That makes it one literal in two places, so the
     row is a parity pin.
   - **dtf.1:** not opted in (Tier B). The last `DOPPLER_TOKEN_TF` and `TF_VAR_doppler_token_tf`
     are the stand-in. The fixture value is absent from `$GITHUB_ENV`, every other key is still
     exported, and the notice reads `doppler_token_tf=withheld`.
   - **dtf.2:** opted in. Both names carry the fixture value, it is masked, and the notice reads
     `doppler_token_tf=delivered`.
   - **dtf.3:** opted in with the token absent from the broad payload: `doppler_token_tf_absent`,
     nothing exported. Not opted in with it absent: rc 0, `doppler_token_tf=absent`, stand-in
     written.
   - **dtf.4:** the input `True`, `TRUE`, `1`, `yes`, `' true'`, `'true '` or `''` gives
     `doppler_token_tf_input_invalid`, before any Doppler call or env write.
   - **dtf.5:** legacy arm opted in gives `doppler_token_tf_legacy_arm`. Not opted in gives the
     stand-in, and a `prd_terraform`-planted value cannot win, by the Guard 9 `--preserve-env`
     sentinel shape.
   - **dtf.6:** narrow arm opted in gives `doppler_token_tf_deploy_channel_arm`. Not opted in gives
     the stand-in and is never delivered.
   - **dtf.7:** another broad key equal to `DOPPLER_TOKEN_TF`'s value gives
     `doppler_token_tf_aliased`, naming the key, with no value exported.
   - **dtf.8:** a lower-case `doppler_token_tf` key never reaches the generic export.
5. **Mutants** (`r2_mutant` shape, plus one `dtf_mutant` helper). Each must turn its row RED:
   - (m1) `r2_read` reading `$payload` again;
   - (m2) delete the isolated mask loop;
   - (m3) re-add a fallback to the broad copies;
   - (m4) drop `r2_account_tokens_token_unrequested`;
   - (m5) remove `DOPPLER_TOKEN_TF` from the generic-loop skip;
   - (m6) export the real `DOPPLER_TOKEN_TF` unconditionally;
   - (m7) move the isolated read after the generic export (a reorder row: r2i.5 must see a non-stand-in line
     in `$GITHUB_ENV` written before the refusal);
   - (m8) drop the dtf alias extension.
6. Raise `MIN_ASSERTIONS` to the measured count, with no slack.

**Census (`tests/scripts/test-infra-privileged-tier-census.sh`).**

1. `ENV_SECRETS` gains `DOPPLER_TOKEN_R2_ACCOUNT_TOKENS`, so G1b/G1c require every job that names
   it to declare a literal Tier-B environment.
2. `G8_OPTIN_KEYS` gains `doppler-token-tf` and `doppler-token-r2-account-tokens`, so G8b covers
   them and refuses a non-loader step that passes either input.
   - G8b's population also gains `loader_optins("doppler-token-tf")`, and the G8c map joins the
     expected set.
   - Every loader run now writes the DTF stand-in before the split, so a second loader step in an
     opted-in job would overwrite the real token. G8b must red on it, with a mutant (architecture
     review finding 3).
   - Every new row (G8c, G8d, G8e, G8g) carries a `CHECK_GIT=false` fixture branch, so H0 stays
     green (architecture review finding 5):
     - G8d's fixture: a fixture `.tf` containing `doppler_token = var.doppler_token_tf` and a
       fixture script.
     - G8e's fixture: a `tierb-*` workflow trio.
     - G8g's fixture: a fixture script with and without the refusal.
   - Write G8d's unclassified-bucket mutant first (architecture review finding 7).
3. **G8c.** `DTF_OPTIN_EXPECTED` maps each of the 34 jobs to `"true"` (35 keys in all), plus
   `workflows/scheduled-terraform-drift.yml::drift-check` to
   `${{ matrix.directory == 'apps/web-platform/infra' }}` (the R2_DRIFT_EXPR literal).
   - It compares by exact string to `loader_optins("doppler-token-tf")`.
   - It keeps a `tierb-*` fixture branch when `CHECK_GIT` is false, mirroring G8a.
4. **G8d.** Derive the needs set from the tree.
   - **Scope:** every broad-arm loader job, meaning a loader step whose `doppler-project` is not
     `soleur-deploy-channel`.
   - **Directory resolution.** Resolve each `terraform …` invocation's directory from
     `working-directory:` / `-chdir=` / `cd`, expanding job and workflow `env:` values such as
     `INFRA_DIR`, `REHEARSAL_DIR` and `ROOT_KEY_DIR`.
   - **Classify as needs** a terraform subcommand in {plan, apply, destroy, import, refresh} whose
     resolved directory is one of the five doppler-provider roots. Discover those roots by
     grepping `doppler_token\s*=\s*var\.doppler_token_tf` across `*.tf`, never from a literal list.
   - **Also classify as needs** any run body, or any repo script it invokes (`bash <path>`,
     `./scripts/…`) or that script sources (`source`/`.` of `scripts/lib/…`, one level
     transitively), that contains `DOPPLER_TOKEN_TF` or `TF_VAR_doppler_token_tf`.
   - **The terraform-subcommand test also runs inside those invoked and sourced scripts** (user-impact
     F1). It is not limited to run bodies. A `scripts/lib/doppler-read.sh tf|tfapply` call counts
     as a terraform call on `apps/web-platform/infra`, because tfapply pins that directory and tf
     inherits the caller's cwd. Mutants: a script that runs `terraform apply` without naming the
     token, and a script that calls `doppler-read.sh tfapply`. Each must red.
   - **`terraform console` counts as needs** until measured (user-impact F2). The work phase
     measures `terraform console` on Terraform 1.17.2 against a root whose required variable has
     no value, the way `output` was measured. It moves to not-needs only on a measured rc=0 without
     provider configuration. Its known callers (`host-image-coherence-preflight.sh`,
     `verify-tunnel-ingress-origin.sh`) run only in `apply-web-platform-infra.yml` jobs that
     already need the token, so the classification of today's jobs does not change.
   - **Unclassified:** a terraform invocation whose directory cannot be resolved, or an invoked
     script path that does not exist. Any unclassified job reds the row.
   - **Matrix jobs:** the needed legs are those whose `matrix.directory` value resolves to a
     needs root, and the G8c value must be exactly the expression selecting those legs.
   - **Assert** derived-needs == keys of the G8c map, and the derived not-needs set is opted out.
   - **Pinned members.** A literal `DTF_MUST_NEED` set must be a subset of derived-needs, so a
     derivation regression cannot withhold the token from jobs that touch user volumes or rotate
     keys: `workspaces_luks_cutover`, `workspaces_luks_recut`, `registry_luks_recut`, the three
     `*_host_replace` jobs, `inngest-key-rotate::apply1/apply2` and `key-rotate::apply`.
5. **G8e.** Every reference to `secrets.DOPPLER_TOKEN_R2_ACCOUNT_TOKENS`, matched with the same
   spelling tolerance as `SEC_REF`:
   - lives in exactly the three R2 jobs;
   - is the value of the loader step's `doppler-token-r2-account-tokens` input and nowhere else;
   - in the drift job, is exactly
     `${{ matrix.directory == 'apps/web-platform/infra' && secrets.DOPPLER_TOKEN_R2_ACCOUNT_TOKENS || '' }}`;
   - comes from a job set equal to the G8a key set;
   - and no file outside `.github/workflows/` names the secret except the census, the loader
     suite, `.github/actions/infra-credentials/action.yml` (its input description) and the docs
     allow-list (security review finding 6);
   - dynamic access (`toJSON(secrets)`) is covered by the existing G1e row, and G8e's comment
     cites G1e as that limb (security review finding 5).
6. **Mutants**, each RED on its row:
   - G8c: an opt-in dropped; an extra opt-in on a not-needs job; the drift expression widened to
     `true`; a `yes` value.
   - G8d:
     - **G8f, the unseen-instance mutant:** a synthetic new job that runs `terraform apply` with
       `working-directory: apps/web-platform/infra` without the opt-in;
     - a synthetic job whose script sources a `scripts/lib` helper that reads `$DOPPLER_TOKEN_TF`;
     - a terraform call in an unresolvable directory (must red as unclassified);
     - a second needs job added after a compliant first.
   - G8e: a fourth job naming the secret; the secret passed via `env:` instead of the input; the
     drift expression replaced by the bare secret; a job with the secret but no R2 opt-in.
   - G8d dispatch: the derived population is empty, so a scan that found zero jobs reds.
7. Floors: raise `CENSUS_ROWS` from 56 to 60 (G8c, G8d, G8e, G8g; G8f is a mutant, not a row), and set `MUTANT_FLOOR` and `FLOOR` to the measured
   values.

**Other suites that pin a loader `with:` dict exactly** gain the new key in their expected dict:

- `plugins/soleur/test/web-host-escrow-diagnose-workflow.test.sh` S5 and its mutant m4a;
- `tests/scripts/test-bastion-host-replace-workflow.sh`;
- `tests/scripts/test-cf-lb-overlay-gate.sh`;
- any other suite `scripts/test-all.sh` reds on.

Run the full battery to find the rest. Do not hand-enumerate.

### Phase 2: the R2 read path (`feat(infra-credentials): …`, #13623-B)

In `.github/actions/infra-credentials/action.yml`:

1. **New input `doppler-token-r2-account-tokens`** (default ""), passed to the load step as
   `DP_R2`. Its description names the secret, the environment and the runbook section.
2. **Pre-split checks**, placed after the existing opt-in input checks and before any Doppler call
   or `$GITHUB_ENV` write: a non-empty `DP_R2` with `R2_ACCOUNT_TOKENS_OPT_IN != true` gives
   `r2_account_tokens_token_unrequested` and exit 1.
3. **Narrow and legacy arms.** A non-empty `DP_R2` is refused with
   `r2_account_tokens_token_unrequested` **whatever the opt-in**, before the arm's first Doppler
   call. r2i.6 covers both opted-in and non-opted variants on both arms (security review finding
   5). An opted-in legacy job with an empty `DP_R2` keeps `r2_account_tokens_legacy_arm`, and an
   opted-in narrow job is still never delivered.
   - After the input checks, copy `DP_R2` into a local variable and `unset DP_R2`, so later
     children (the broad download, jq, openssl) do not inherit it (security review finding 7).
4. **Tier-B arm**, after the broad download, META filter and per-line mask, and before the alias
   check and the generic export loop (CTO (i)). When opted in:
   - Refuse an empty `DP_R2` with `r2_account_tokens_token_missing`, emitting `source=tier_b` and
     an empty bucket like the other Tier-B refusals.
   - Download with
     `r2_payload="$(DOPPLER_TOKEN="$DP_R2" doppler secrets download --no-file --no-fallback --format json -p soleur-r2-account-tokens -c prd 2>"${RUNNER_TEMP:-/tmp}/r2-account-tokens-download.err")" || rc=$?`.
     On a non-zero rc or an empty payload, refuse with `r2_account_tokens_read_failed rc=`. The
     stderr is never read or echoed. An `EXIT` trap deletes the `.err` file at the end of the step,
     so later steps, third-party actions and `if: always()` steps cannot read a token prefix from
     it. r2i.3 reads the file before the trap runs (security review finding 7).
   - **Shape check first** (security review finding 2): before any other jq call, run
     `jq -e 'type=="object" and all(.[]; type=="string")' >/dev/null 2>&1 <<<"$r2_payload"`.
     - On failure, refuse with `r2_account_tokens_read_failed shape=`.
     - jq echoes bad input into its error message: a top-level string payload would print
       unmasked. A nested-object value would skip the string-only mask loop.
     - Every jq call that runs before the mask gets `2>/dev/null`.
     - New rows r2i.11 (top-level string fixture) and r2i.12 (nested-object fixture) must red
       with no fixture byte in the output.
   - Apply `$META_FILTER`, then mask every line of every string value
     (`while IFS= read -r line … ::add-mask::`) before any other use.
   - Unexpected keys are the keys not in `R2_NAMES`. If any exist, refuse with
     `r2_account_tokens_unexpected_keys keys=<names>`, sanitised with the same
     `tr -c 'A-Za-z0-9_\n' '?'` as the alias list.
   - `r2_read` reads `$r2_payload`. This is the one change to the read site, and its comment is
     rewritten.
5. **Alias check.** Keep the broad check as is. When opted in, add the isolated values to `$vals`,
   so a broad key equal to an isolated value is refused. Before R2-O4, the broad R2 names
   themselves are excluded by name, and a broad R2 copy whose value differs from the isolated one
   emits `::warning title=infra-privileged::verdict=r2_broad_copy_differs names=<names>`.
6. **Generic loop.** Keep the R2 skip, and update its comment to say it is permanent.
7. **Delivery block.**
   - When opted in, the presence check for both names (`r2_account_tokens_absent project=soleur-r2-account-tokens missing=…`)
     runs **inside the step 4 isolated-read block, before the alias check and the generic
     export**. Otherwise a refusal would land after every broad key is already in `$GITHUB_ENV`,
     contradicting P2 (architecture review finding 4). The delivery block only `export_pair`s them.
   - Mutant m7 / Guard 1 #6 asserts "no non-stand-in line written before the refusal". The R2,
     DTF and App-token stand-ins are always written pre-split, so a bare "`$GITHUB_ENV` written"
     check would be vacuous.
   - A non-opted job sets `r2_state=withheld` unconditionally.
   - Compute `r2_broad_copies` from the broad payload: `present` when both are there, `partial`
     when one is, `absent` when neither is.
   - Add the field to the Tier-B notice. The deploy-channel and legacy notices carry
     `r2_broad_copies=` only where they read the broad payload. The legacy arm does not, so leave
     it out there.
8. **Header and input description.** Rewrite the `r2-account-tokens` input description and the
   "WITHHELD by default" comment: the values now come from the isolated project, and the
   generic-loop skip is permanent.

### Phase 3: the DOPPLER_TOKEN_TF withhold (`feat(infra-credentials): …`, #13626)

1. **New input `doppler-token-tf`** (default `"false"`), passed as `DOPPLER_TOKEN_TF_OPT_IN`. It is
   checked like the other two opt-ins and refused with `doppler_token_tf_input_invalid`.
2. **Pre-split.**
   - Declare `readonly DTF_NAME="DOPPLER_TOKEN_TF"` and
     `readonly DTF_STANDIN='dp.pt.tierAplaceholderNotARealToken0000000000'`.
   - `export_pair "$DTF_NAME" "$DTF_STANDIN"` writes the stand-in for both names, so a
     `prd_terraform` plant cannot win.
   - The stand-in is not masked, because it is not a secret.
   - Add a comment naming why the value is not empty: the provider would read an empty token as
     unset.
3. **Narrow arm.** An opt-in gives `doppler_token_tf_deploy_channel_arm`. The arm keeps the
   stand-in and adds `doppler_token_tf=withheld` to its notice.
4. **Legacy arm.** An opt-in gives `doppler_token_tf_legacy_arm`, before any legacy read.
5. **Tier-B arm.**
   - The generic loop skips `${k^^} == DTF_NAME`.
   - The alias check also refuses any other key equal to a non-empty `DOPPLER_TOKEN_TF` value
     (`doppler_token_tf_aliased aliased=<names>`).
   - **Before the generic loop** (architecture review finding 4): opted in and absent gives
     `doppler_token_tf_absent`, exit 1.
   - After the floor:
     - opted in and present: `export_pair` the real value, `delivered`;
     - not opted in: `withheld`, or `absent` when the key is missing.
   - Add `doppler_token_tf=<state>` to the Tier-B notice.
6. **The anti-vacuity floor counts the exported names.** `DOPPLER_TOKEN_TF` no longer counts, so
   the Tier-B notice's `exported=` drops by 1. Record that in the runbook.
7. **Workflows: add `doppler-token-tf: true` to the loader step of each of the 34 jobs.**
   - The drift job gets the expression `${{ matrix.directory == 'apps/web-platform/infra' }}`.
   - Files:
     - `apply-web-platform-infra.yml` (15 jobs)
     - `apply-deploy-pipeline-fix.yml`
     - `bastion-host-create.yml`, `bastion-host-replace.yml`
     - `cf-lb-overlay.yml` (4 jobs)
     - `apply-git-data-root-key.yml`
     - `git-data-rung2-rehearsal.yml` (2), `inngest-provision-rehearsal.yml` (2)
     - `inngest-key-rotate.yml` (3), `key-rotate.yml` (2)
     - `mint-origin-ca-cert.yml`, `web-host-escrow-diagnose.yml`
     - `scheduled-terraform-drift.yml`
   - Re-measure `apply-web-platform-infra.yml` against its 488,000-byte per-file ceiling
     (`APPLY_WEB_PLATFORM_INFRA_CEILING_BYTES`), which binds before the 490,000-byte shared gate.
8. **Env-first readers refuse the stand-in.**
   - `apps/web-platform/infra/scripts/web-probes-token-rotation-verify.sh`: when `T` equals the
     stand-in, treat it as `FETCH_RC=92` ("DOPPLER_TOKEN_TF is the loader's withheld stand-in; the
     job did not opt in to doppler-token-tf"), add the reason to `FETCH_REASONS`, and add a row in
     `web-probes-token-rotation.test.sh`.
   - The named stand-in refusal is **mandatory** in all five env-first readers (user-impact F3):
     `scripts/inngest-key-rotate.sh`, `scripts/key-rotate.sh`, `scripts/mint-origin-ca-cert.sh`,
     `scripts/web-host-escrow-preflight.sh` and the web-probes verifier. The stand-in matches
     `^dp\.pt\.` on purpose, so a shape-only check accepts it and the job dies on an opaque 401.
     - The verdict is
       `DOPPLER_TOKEN_TF is the loader's withheld stand-in; the job did not opt in to doppler-token-tf`.
     - Each script gets one test row.
     - Census row G8g: every repo script naming `DOPPLER_TOKEN_TF` or `TF_VAR_doppler_token_tf`
       also names the stand-in literal or sources a shared refusal helper. A mutant script that
       reads the token without the refusal must red.
     - Every current caller is opted in, so this is defence against a future misclassification,
       not a live path.

### Phase 4: the R2 jobs name the secret (`feat(infra): …`)

- `apply-web-platform-infra.yml::apply` and `apply-deploy-pipeline-fix.yml::apply` add
  `doppler-token-r2-account-tokens: ${{ secrets.DOPPLER_TOKEN_R2_ACCOUNT_TOKENS }}` to their loader
  step.
- `scheduled-terraform-drift.yml::drift-check` adds
  `doppler-token-r2-account-tokens: ${{ matrix.directory == 'apps/web-platform/infra' && secrets.DOPPLER_TOKEN_R2_ACCOUNT_TOKENS || '' }}`.

### Phase 5: the other readers of the old copies (D6)

1. **`scripts/lib/doppler-read.sh tfapply`.**
   - Wrap the existing two layers in an outermost
     `doppler run --preserve-env -p soleur-r2-account-tokens -c prd --name-transformer tf-var --`.
     It is outermost because, under `--preserve-env`, the first layer to set a name wins, so the
     isolated values win over the broad copies.
   - Update its header comment.
   - Add a row in `scripts/lib/doppler-read.test.sh` asserting the layer order from the exec line.
2. **`scripts/followthroughs/r2-soleur-token-expiry-13505.sh`.** The re-mint text names
   `soleur-r2-account-tokens/prd` as the authoritative copy. Until R2-O4, it also says to update
   the broad copy or delete it. Update its `.test.sh` expected strings.
3. **`apps/web-platform/infra/variables.tf`, comments and descriptions only.**
   - The `cf_api_token_r2` comment and description, and the `cf_api_token_r2_soleur` ledger:
     - DELIVERY names the isolated project and the read token;
     - REACH states the post-PR-B reach exactly (below);
     - ONE VALUE, TWO NAMES becomes
       `Doppler soleur-r2-account-tokens/prd CF_API_TOKEN_R2_SOLEUR -> TF_VAR_cf_api_token_r2_soleur`.
     - The validation's `error_message` names the isolated project.
   - The `doppler_token_tf` description adds the opt-in.
   - Gate: `terraform fmt -check`, and the diff is comment and description lines only.

### Phase 6: records (`docs(infra): …`)

1. **Runbook `infra-credential-tiers-8209.md`.**
   - **§What the two tiers are:** the R2 tokens now live in `soleur-r2-account-tokens`. Their
     broad copies remain until R2-O4.
   - **§R2 account tokens:**
     - **The input:** add the token input row.
     - **Notice states:** `withheld` is now unconditional for a non-opted job, plus the
       `r2_broad_copies` field.
     - **Refusals:** add `token_missing`, `read_failed`, `unexpected_keys`, `token_unrequested`
       and the `r2_broad_copy_differs` warning.
     - **Symptom map:** `r2_account_tokens_token_missing` means the environment secret is missing
       or misnamed; `read_failed` means the token is revoked or bound to the wrong project/config.
     - **Adding a job** now also needs the secret line and G8e.
     - **Residuals:** #13623 is half closed; #13626 is closed by withhold, with #13790 and the
       reach sentence.
   - **New subsection "DOPPLER_TOKEN_TF: withheld by default (#13626)":**
     - the input;
     - the 35 opted-in jobs (the drift job on its web leg only), by workflow;
     - the needs criterion;
     - the stand-in;
     - the states and refusals;
     - census G8c/G8d;
     - how to add a job;
     - the symptom map: a Doppler 401 in a job that runs terraform on a doppler-provider root
       with `doppler_token_tf=withheld` means the job lacks the opt-in.
   - **§R2 account-token project owner steps:**
     - **R2-O1+O2** becomes a pre-merge step for PR-B, with the exact names (code block below).
     - **R2-O3** gains a per-name sha256 equality check.
     - **R2-O4** preconditions: drop the three readers that PR-B repointed, and keep "PR-B's three
       opted-in jobs are green".
       - Add a one-off names-only sweep: no broad key other than the two R2 names holds an R2
         value. It uses the same in-process `python3` comparison as the pre-merge DTF alias sweep,
         fed both downloads, printing names only. After R2-O4, a non-opted job's alias check has no
         isolated value to compare against (security review finding 3; ADR residual).
   - **§Consumer inventory:** no row changes. Note that `DOPPLER_TOKEN_R2_ACCOUNT_TOKENS` is the
     seventh `ENV_SECRETS` member (architecture review finding 6).
2. **ADR-241.**
   - The D1/D2 reach sentence (content anchor: "`DOPPLER_TOKEN_TF` — a workplace **personal** token") gains "(delivered only to opted-in jobs since #13626)".
   - The 2026-12-06 "Reach, stated exactly" bullet gets a dated forward pointer.
   - So do the D9 statements that the loader exports `DOPPLER_TOKEN_TF`: the 2026-10-23
     post-loader containment convention entries and the #9294 PR-2 accepted residual
     (architecture review finding 6).
   - **The residual after R2-O4** is stated too: a non-opted job never reads the isolated values,
     so its alias check cannot catch a broad key holding an R2 token value once the broad copies
     are gone. R2-O4's precondition sweep (Deepen-Plan Revisions S3) is the one-off control.
     Afterwards, the residual is accepted and named (security review finding 3).
   - **New amendment entry "2026-12-08 (#13623-B, #13626): the R2 tokens are read from their own
     project; DOPPLER_TOKEN_TF is withheld by default".** It states the reach exactly:
     - **The R2 tokens** are readable after PR-B by:
       - the three R2 jobs, through `DOPPLER_TOKEN_R2_ACCOUNT_TOKENS`;
       - any holder of `DOPPLER_TOKEN_TF`, which reads every project: the 35 opted-in jobs (the
         drift job on its web leg only), and the operator lever;
       - any holder of `DOPPLER_TOKEN_INFRA_PRIVILEGED`, at the Doppler level. Until R2-O4 it
         reads the broad copies directly. **After R2-O4 it still has a two-hop route:** it reads
         `DOPPLER_TOKEN_TF` from `soleur-infra-privileged/prd`, and that token reads the R2 project.
         This route closes only with #13790. The holders are every broad loader job plus the
         holders outside the loader: the `git-data-cutover.yml::cutover` preflight steps,
         `apply-github-infra.yml::apply`'s `mint-infra-app-token` step, and the bastion jobs'
         "Require the Tier-B credential source" step (architecture review finding 2);
       - workplace members.
     - **`DOPPLER_TOKEN_TF` itself** reaches 35 jobs' `$GITHUB_ENV`, and every broad-token holder at the Doppler level. It is still readable by any
       `DOPPLER_TOKEN_INFRA_PRIVILEGED` holder, because it sits in that project. Narrowing that is
       deferred to #13790.
     - **"Held only by the three jobs" is least privilege by reference** under the main-only
       policy, pinned by G8e. It is not a boundary against a change merged to main.
   - No status change.
3. **C4 (`knowledge-base/engineering/architecture/diagrams/model.c4`).**
   - Rewrite the `github -> doppler` Tier-B edge text: the loader no longer hands
     `DOPPLER_TOKEN_TF` to every job.
   - Add one `github -> doppler` edge, "R2 account tokens (#13623-B, ADR-241 D11)": the three jobs
     read `soleur-r2-account-tokens/prd` with the environment secret
     `DOPPLER_TOKEN_R2_ACCOUNT_TOKENS`, delivered on `r2-account-tokens: true` only.
   - The actors and systems are already modelled: `github` and `doppler` exist, and no new
     external actor or store is added.
   - Check `views.c4` renders the new edge (both elements are already in the views that include the
     Tier-B edge).
   - Run `apps/web-platform/test/c4-code-syntax.test.ts`, `c4-render.test.ts` and
     `plugins/soleur/test/c4-count-parity.test.sh`.
4. **`scripts/encryption-posture-ledger.json`.**
   - `stores[15..17]` (`*_soleur` buckets) `does_not_defend`: name the isolated project and the
     exact reach above.
   - `stores[6]`: `DOPPLER_TOKEN_TF` wording, no reach change for that store.
   - Run the ledger's lint (`scripts/lint-encryption-posture.py`).

### Pre-merge (ship, not work)

1. **Rebase and measure.** Rebase on `main`, which carries #13751 if it merged. Re-measure every
   floor: `MIN_ASSERTIONS`, `CENSUS_ROWS`, `MUTANT_FLOOR`, `FLOOR` and the workflow byte size.
   Amend the owning commit, and put the measured values in the PR body.
2. **Owner acts, each on its own typed go naming the exact command.** The session never prints a
   value. A menu answer is not a go.
   - **R2-O1+O2** (one pipe, with the token proven against the isolated project before it is
     stored):

     ```bash
     T="$(doppler configs tokens create gha-r2-account-tokens -p soleur-r2-account-tokens -c prd --access read --plain 2>/dev/null)" \
       && [[ "$T" == dp.st.* ]] \
       && HOME="$(mktemp -d)" DOPPLER_TOKEN="$T" doppler secrets --only-names -p soleur-r2-account-tokens -c prd >/dev/null 2>&1 \
       && printf '%s' "$T" | gh secret set DOPPLER_TOKEN_R2_ACCOUNT_TOKENS --env infra-privileged --repo jikig-ai/soleur \
       && echo "R2-O1+O2 stored"; unset T
     ```

     Each guard closes a hole found by the security review (finding 1):
     - The `dp.st.` guard stops an empty `T`. Otherwise `DOPPLER_TOKEN=""` reads as unset and the
       CLI falls back to the owner's logged-in personal token, so the read proof passes vacuously.
     - The throwaway `HOME` removes that fallback login.
     - `2>/dev/null` keeps any token prefix in a Doppler auth error out of the transcript.

     **Recovery from a half-failed pipe.** The token is created first, so a failed read check or
     `gh secret set` leaves a live read token with no holder. Recover in three steps:
     1. List the config's tokens by name and creation time only:
        `doppler configs tokens -p soleur-r2-account-tokens -c prd --json | jq -r '.[] | "\(.name) \(.created_at)"'`.
     2. Revoke the orphan by its slug, which is a revoke and needs its own typed go.
     3. Re-run the pipe.

     The runbook row carries this recovery. Without it, a re-run leaves two `gha-r2-account-tokens`
     entries, and step 3's exactly-one check halts.
   - **R2-O3:** as written in the runbook row, one name at a time. Its row says why the set
     command's output is discarded.
3. **The merging session's checks.** Names and digests only, run in the same step as the merge
   command so they cannot go stale:
   - `gh secret list --env infra-privileged --repo jikig-ai/soleur --json name --jq '.[].name'`
     includes `DOPPLER_TOKEN_R2_ACCOUNT_TOKENS`.
   - `doppler configs tokens -p soleur-r2-account-tokens -c prd --json | jq -r '.[] | "\(.name) \(.access)"'`
     prints exactly `gha-r2-account-tokens read`.
   - `doppler secrets --only-names -p soleur-r2-account-tokens -c prd --json | jq -r 'keys[]' | grep -v '^DOPPLER_' | sort`
     prints exactly `CF_API_TOKEN_R2` and `CF_API_TOKEN_R2_SOLEUR`.
   - For each name, the sha256 of the value in `soleur-infra-privileged/prd` equals the sha256 in
     `soleur-r2-account-tokens/prd`. Use the existing `hash` mode, which prints only a digest, and
     run without `set -x`:

     ```bash
     for n in CF_API_TOKEN_R2 CF_API_TOKEN_R2_SOLEUR; do
       a="$(bash scripts/lib/doppler-read.sh hash soleur-infra-privileged prd "$n")" \
         && b="$(bash scripts/lib/doppler-read.sh hash soleur-r2-account-tokens prd "$n")" \
         && [ "$a" = "$b" ] && echo "$n equal" || { echo "$n differ"; exit 1; }
     done
     ```

     A mismatch exits non-zero, so the halt does not depend on someone reading the output
     (security review finding 8).
   - **No other broad key aliases `DOPPLER_TOKEN_TF`** (security review finding 4). Otherwise the
     new `doppler_token_tf_aliased` refusal stops all 48 broad jobs, starting with the merge's
     push-apply. Compare in-process and print names only:

     ```bash
     doppler secrets download --no-file --format json -p soleur-infra-privileged -c prd 2>/dev/null \
       | python3 -c 'import json,sys; d=json.load(sys.stdin); t=d.get("DOPPLER_TOKEN_TF",""); m=sorted(k for k,v in d.items() if k!="DOPPLER_TOKEN_TF" and t and v==t); print("dtf-aliases:", " ".join(m) or "none"); sys.exit(1 if (m or not t) else 0)'
     ```

     It must print `dtf-aliases: none`.
   - **Terminal halt** if any check fails. The session stops and neither merges nor retries without
     a fresh typed go.
4. **Merge.** `gh pr merge 13788 --squash` enqueues on the merge queue, which is the merge itself.
   It needs the owner's typed go naming that command. Never arm auto-merge.

## Deepen-Plan Revisions (2026-12-08)

The deepen pass ran the halt gates 4.6, 4.7, 4.8, 4.10, 4.11 and 4.12; all passed, and 4.5, 4.55,
4.9 and 4.13 were not triggered. It also ran security-sentinel, architecture-strategist and a
grep pass that checks the plan's negative claims. Every MECHANICAL finding is applied inline
above, each tagged with its source. Summary:

- **Count (architecture 1).** "35+1" double-counted the drift job. The correct count is 35 opted-in
  jobs: 34 with `true`, plus the drift web-leg expression. AC-P3 now expects 35, and the G8c map
  has 35 keys. #13790's body is corrected to match.
- **Reach (architecture 2, security 3).** `DOPPLER_TOKEN_INFRA_PRIVILEGED` keeps a two-hop route to
  the R2 tokens through `DOPPLER_TOKEN_TF` after R2-O4, until #13790. The holders outside the
  loader are named. The post-R2-O4 alias residual is stated, with a one-off sweep.
- **Ordering (architecture 4).** The `r2_account_tokens_absent` and `doppler_token_tf_absent`
  checks move before the generic export.
- **Census (architecture 3, 5, 6; security 5, 6).**
  - G8b gains the DTF population, which catches a double loader step.
  - Every new row has a `CHECK_GIT=false` fixture.
  - G8g is listed in D5.
  - The G8e allow-list adds `action.yml`, and G1e is cited as the limb for dynamic access.
- **Loader hardening (security 2, 5, 7).**
  - A payload shape check runs before any jq call that could echo input (rows r2i.11 and r2i.12).
  - The token is refused on the narrow and legacy arms whatever the opt-in.
  - `DP_R2` is unset after the input checks.
  - The `.err` file is deleted on exit.
- **Owner-act safety (security 1, 4, 8; user-impact F4, F5).**
  - The R2-O1+O2 pipe guards `dp.st.`, uses a throwaway `HOME` and discards stderr.
  - The sha256 mismatch exits non-zero.
  - A DTF alias sweep runs pre-merge.
  - The orphan-token recovery is written out.
- **Facts (grep pass).** `heartbeat-live-reconcile` runs no terraform. The rationale is corrected;
  the verdict is unchanged.
- **TASTE, persisted to `decision-challenges.md`.**
  - `DTF_MUST_NEED` stays, with its reason in the census comment: it guards a same-diff removal
    of a job's opt-in, its G8c entry and its derivation together. The CPO asked for it (finding 2).
  - `DP_R2` unset and the `.err` cleanup are applied, because they are cheap.

## Files to Edit

- `.github/actions/infra-credentials/action.yml`
- `.github/actions/infra-credentials/infra-credentials.test.sh`
- `tests/scripts/test-infra-privileged-tier-census.sh`
- `.github/workflows/apply-web-platform-infra.yml`
- `.github/workflows/apply-deploy-pipeline-fix.yml`
- `.github/workflows/scheduled-terraform-drift.yml`
- `.github/workflows/bastion-host-create.yml`
- `.github/workflows/bastion-host-replace.yml`
- `.github/workflows/cf-lb-overlay.yml`
- `.github/workflows/apply-git-data-root-key.yml`
- `.github/workflows/git-data-rung2-rehearsal.yml`
- `.github/workflows/inngest-provision-rehearsal.yml`
- `.github/workflows/inngest-key-rotate.yml`
- `.github/workflows/key-rotate.yml`
- `.github/workflows/mint-origin-ca-cert.yml`
- `.github/workflows/web-host-escrow-diagnose.yml`
- `plugins/soleur/test/web-host-escrow-diagnose-workflow.test.sh`
- `tests/scripts/test-bastion-host-replace-workflow.sh`
- `tests/scripts/test-cf-lb-overlay-gate.sh`
- `apps/web-platform/infra/scripts/web-probes-token-rotation-verify.sh` and
  `apps/web-platform/infra/web-probes-token-rotation.test.sh`
- `scripts/lib/doppler-read.sh` and `scripts/lib/doppler-read.test.sh`
- `scripts/followthroughs/r2-soleur-token-expiry-13505.sh` and its `.test.sh`
- `apps/web-platform/infra/variables.tf` (comments and descriptions only)
- `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`
- `knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `scripts/encryption-posture-ledger.json`
- Any further suite the full battery reds on because it pins a loader `with:` dict or the Tier-B
  notice text. Measured, not enumerated.

## Files to Create

None.

## Open Code-Review Overlap

All 100 open `code-review` issues were checked against the planned paths (loader, loader suite,
census, the three R2 workflows, runbook, ADR-241, `variables.tf`, `model.c4`, posture ledger): no
matches. **None.**

## User-Brand Impact

**If this lands broken, the user experiences:**

- A broken R2 read path or a misclassified `DOPPLER_TOKEN_TF` opt-in stops infra jobs at the
  credential step or at Terraform.
- **The merge's own push-apply** (`apply-web-platform-infra.yml::apply`) fails. Every later infra
  merge is then undelivered until fixed, including host-provisioning changes and the CF Access
  CI-SSH token sync.
- **A misclassified host-replace or birth job** (`web_host_replace`, `git_data_host_replace`,
  `inngest_host_replace`) fails with a Doppler 401 during an owner-dispatched replace. In the
  worst case it stops mid-replace.
- **A misclassified `inngest-key-rotate` or `key-rotate` job** stops a rotation between its two
  applies.
- **A misclassified LUKS job** (`workspaces_luks_cutover`, `workspaces_luks_recut`,
  `registry_luks_recut`) stops while acting on users' encrypted volumes. These three are pinned by
  name in G8d as well as derived (CPO finding 2).

There is no change to runtime behaviour: the web app, its deploy channel and its runtime secrets
use neither token. User exposure changes only through the reach of the two tokens, which ADR-241
states. Mitigations:

- the G8d reverse census (derived, with an unclassified bucket);
- every failure is a named refusal before any Terraform step;
- the pre-merge names and digests bar;
- the revert path keeps working until R2-O4.

**If this leaks, the user's data is exposed via:** the two account-wide R2 tokens and
`DOPPLER_TOKEN_TF`.

- The R2 tokens read and delete every R2 bucket. After the #13199 cutovers those buckets hold the
  privileged Terraform state and the LUKS header escrow, which is the unlock path for a user's
  encrypted workspace volume.
- `DOPPLER_TOKEN_TF` reads every Doppler project, the R2 project included.
- PR-B narrows both reaches. It does not close them. The residual reach is stated exactly in
  ADR-241, and the remaining blockers are R2-O4, #13790, #13696 and the D3 residuals.
- A PR-B that claimed more than it delivers would carry false assurance into the cutover. That is
  why the reach sentence is the deliverable.

**Brand-survival threshold:** `single-user incident`

**Threshold decision (challengeable):** carried forward from the P3 and PR-A plans. This PR is a
stated precondition for moving user-unlock material into buckets these tokens can delete.

**Sign-off:**

- `requires_cpo_signoff: true`. The CPO domain leader reviews at plan time (Phase 2.5 below).
- `soleur:engineering:review:user-impact-reviewer` runs at review time.

## Observability

```yaml
liveness_signal:
  what: the loader's ::notice line on every Tier-B run, now carrying `r2_account_tokens=<delivered|withheld>`, `r2_broad_copies=<present|partial|absent>` and `doppler_token_tf=<delivered|withheld|absent>`; the first post-merge proof is the merge's push-apply (`apply-web-platform-infra.yml::apply`) showing `r2_account_tokens=delivered doppler_token_tf=delivered`
  cadence: per run; scheduled-terraform-drift.yml runs twice daily (its web leg exercises both opt-ins, its other legs exercise the withhold)
  alert_target: a refused loader step reds the job; the push-apply's existing notify-apply-failure and the drift workflow's existing red-run notification
  configured_in: .github/actions/infra-credentials/action.yml
error_reporting:
  destination: GitHub Actions job failure + ::error annotation (CI-only surface; no Sentry)
  fail_loud: "::error title=infra-privileged::verdict=<r2_account_tokens_token_missing|r2_account_tokens_read_failed|r2_account_tokens_unexpected_keys|r2_account_tokens_token_unrequested|r2_account_tokens_absent|r2_account_tokens_aliased|doppler_token_tf_input_invalid|doppler_token_tf_absent|doppler_token_tf_aliased|doppler_token_tf_legacy_arm|doppler_token_tf_deploy_channel_arm>, exit 1"
failure_modes:
  - mode: the environment secret DOPPLER_TOKEN_R2_ACCOUNT_TOKENS is absent or misnamed at merge (R2-O1+O2 skipped)
    detection: layer 6 (workflow-run log) — `verdict=r2_account_tokens_token_missing` on the push-apply's loader step, read via the check-run annotations (`gh api repos/jikig-ai/soleur/check-runs/<job_id>/annotations`); prevented pre-merge by the names check in ship
    alert_route: push-apply failure notification; recovery is R2-O1+O2 then a re-run, or a revert PR
  - mode: the isolated read fails (token revoked or mis-bound, a Doppler or network failure, or an empty payload)
    detection: layer 6 (workflow-run log) — `verdict=r2_account_tokens_read_failed rc=<n> cause=<auth|network|empty|unknown>`; the CLI stderr goes to a mktemp file in $RUNNER_TEMP, is matched only against fixed substrings, never echoed, and is removed when the step exits
    alert_route: the failing job's existing notification (push-apply, drift)
  - mode: the isolated project lacks a name (R2-O3 incomplete) or gains a stray key
    detection: layer 6 (workflow-run log) — `r2_account_tokens_absent project=soleur-r2-account-tokens missing=<names>` / `r2_account_tokens_unexpected_keys keys=<names>`
    alert_route: the failing job's notification
  - mode: the broad copy and the isolated copy diverge before R2-O4 (a rotation updated only one)
    detection: layer 6 (workflow-run log) — `::warning … verdict=r2_broad_copy_differs names=<names>` on every opted-in run
    alert_route: warning annotation on the push-apply and drift runs; resolved by R2-O4
  - mode: a job that needs DOPPLER_TOKEN_TF is not opted in (misclassification, or a new job)
    detection: layer 6 (workflow-run log of the PR's test job) — census G8d/G8c red the PR before merge; post-merge, a Doppler provider 401 in a job whose notice reads `doppler_token_tf=withheld`
    alert_route: PR check failure; post-merge, that job's failure
  - mode: a fourth job names the R2 read token, or passes it anywhere but the loader input
    detection: layer 6 (workflow-run log of the PR's test job) — census G8e reds the PR
    alert_route: PR check failure
logs:
  where: GitHub Actions run logs (gh run view <id> --log) and check-run annotations
  retention: 90 days (repository default)
discoverability_test:
  # The post-merge runtime read is `gh run view <id> --log | grep -E '##\[(notice|warning|error)\].*r2_account_tokens=' | grep -oE '(r2_account_tokens|doppler_token_tf|r2_broad_copies)=[a-z]*'` on the push-apply run (anchored: a bare grep matches the echoed script).
  command: grep -cE "^ +doppler-token-tf:|^ +doppler-token-r2-account-tokens:" .github/actions/infra-credentials/action.yml
  expected_output: "2"
```

## Encryption Posture

```yaml
# PR-B adds no store (the isolated project was declared by PR-A); it adds one new cross-component read (loader -> the isolated project) and starts delivering the values R2-O3 copies there.
at_rest:
  - store: "Doppler project soleur-r2-account-tokens, environment prd (doppler_project.r2_account_tokens, doppler_environment.r2_account_tokens_prd); holds CF_API_TOKEN_R2 and CF_API_TOKEN_R2_SOLEUR after owner act R2-O3"
    mechanism: "provider-managed:Doppler-SOC2-AES-256-GCM"
    evidence: "Doppler security page (https://www.doppler.com/security): SOC 2 certified, AES-256-GCM encryption of stored secrets (as cited by the PR-A plan's posture block)"
    defends_against: "a copy of Doppler's storage media or database leaving Doppler's control"
    does_not_defend: "any workplace member's personal token and DOPPLER_TOKEN_TF (each reads every project); until R2-O4, the broad copies in soleur-infra-privileged/prd readable by DOPPLER_TOKEN_INFRA_PRIVILEGED; a Doppler-side compromise"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable: provider-side encryption has no customer-readable probe"
in_transit:
  - connection: "infra-credentials loader (GitHub-hosted runner, job on environment infra-privileged) -> api.doppler.com (secrets download, project soleur-r2-account-tokens, config prd, read service token gha-r2-account-tokens)"
    enforced_at: ".github/actions/infra-credentials/action.yml (pinned Doppler CLI, default HTTPS API host; DOPPLER_API_HOST, DOPPLER_VERIFY_TLS, proxies and SSL_CERT_* refused by doppler_cli_env_refused)"
    tls: "HTTPS, TLS 1.2+"
    cert_verification: "on"
    does_not_defend: "a compromised runner or an earlier step's LD_PRELOAD/PATH plant (#13696, D3 residuals); a leaked DOPPLER_TOKEN_R2_ACCOUNT_TOKENS"
    disclosed_as: not-publicly-claimed
```

## Infrastructure (IaC)

### Terraform changes

None. No resource, variable, provider or root changes. `variables.tf` changes comments and
`description`/`error_message` strings only, so the plan shows no resource diff.

### Apply path

The merge's push-apply is a routine apply, expected to plan 0 to add, 0 to change and 0 to destroy
(the PR touches `apply-web-platform-infra.yml` and `apps/web-platform/infra/variables.tf`). It is
the first live run of both new loader paths. The downtime is none, and the blast radius is the
infra job set.

### Host fan-out

None. No `terraform_data` provisioner is touched.

### Distinctness and drift safeguards

The read token and the environment secret are not Terraform-managed, by ADR-241 D3: the
web-platform root's state is Tier-A readable, so a `doppler_service_token` or a GitHub environment
secret declared there would land the token in the tier this design evicts it from. This is the same
carrier pattern as `DOPPLER_TOKEN_INFRA_APP` and `DOPPLER_TOKEN_DEPLOY_CHANNEL`: Terraform declares
the containers (the project, the environment and its main-only policy), and the values are owner
acts with names-only verification (runbook R2-O1..O3). `hr-tf-variable-no-operator-mint-default`
is not engaged, because no variable is added.

### Vendor-tier reality check

- The Doppler free plan is at 10/10 projects. PR-B creates no project.
- Service tokens are available on the free plan, as the existing `gha-infra-privileged`
  precedent shows.

## Architecture Decision (ADR/C4)

### ADR

ADR-241 gets a new amendment-log entry: 2026-12-08 (#13623-B, #13626), with the exact reach
statement (Phase 6.2). It also gets the D1/D2 reach-sentence pointer. No status change, and no new
ADR.

### C4 views

- **Container/Context:** the `github -> doppler` Tier-B edge text is rewritten, and one new
  `github -> doppler` edge is added for the R2 read path.
- **Completeness check, against `model.c4`, `views.c4` and `spec.c4`:**
  - **External actors:** none new. The owner act is the existing founder actor's.
  - **External systems:** GitHub Actions (`github`) and Doppler (`doppler`) are both already
    modelled.
  - **Data stores:** the isolated Doppler project sits inside the `doppler` system, which is how
    the other narrow projects are modelled, as edge text.
  - **Access relationships:** the R2 tokens' reader set changes from every Tier-B job to the three
    jobs. That is the new edge.
- The work phase runs `plugins/soleur/test/c4-count-parity.test.sh`, because the edge prose
  carries counts.

### Sequencing

The entry describes the state after merge plus R2-O1..O3. Its R2-O4 sentence is future tense,
gated on that act.

## Guard Contract

### Guard 1 — the R2 tokens are delivered only from the isolated project

**Property.** An opted-in job's four R2 names carry the values of `soleur-r2-account-tokens/prd`,
read with `DP_R2`, and no byte of a broad-project R2 copy reaches `$GITHUB_ENV` in any job.

**Assembly.** Every `$GITHUB_ENV` writer in the load step: `export_pair`, the generic Tier-B
loop, the narrow-arm loop, the legacy arm's HCLOUD line and the AWS alias block. Every reader of an
R2 value: `r2_read`, the alias check and the delivery block. The chokepoint is `r2_read` plus the
generic-loop skip. A second writer that bypasses `export_pair` is the defect class.

**Mutation matrix:**

| # | Edit | Must red |
|---|---|---|
| 1 | `r2_read` reads `$payload` (broad) instead of `$r2_payload` | r2i.1 (broad fixture value delivered) |
| 2 | a fallback: empty `DP_R2` reads the broad copies | r2i.2 |
| 3 | delete the generic-loop R2 skip | r2.1, r2i.8 (broad value exported) |
| 4 | add a second R2 name to `R2_NAMES` after a compliant first, with the delivery loop stopping at the first | r2i.4 (missing names list) |
| 5 | dispatch: `r2_row` given an undefined predicate | HARNESS-BLIND fail |
| 6 | move the isolated read after the generic export loop (REORDER) | r2i.5 sees a non-stand-in `$GITHUB_ENV` line written before the refusal |

**Harness rows.**

- RED: replace the isolated fixture's values with the broad ones. r2i.1 must fail as
  "cannot distinguish source", because the row asserts the fixtures differ before it asserts
  delivery.
- Must-PASS: an isolated payload with keys in reverse order, with a META key and a multi-line
  value, is delivered.

**Anchor.** `MIN_ASSERTIONS` is a floor. The set identity is the row ids listed in
`EXPECTED_ROWS`, and any change to it is reviewed in the same diff as the loader.

### Guard 2 — every failure of the R2 read path is named and exports nothing

**Property.** For every R2 read failure (empty token, read error, missing name, extra key,
unrequested token, alias), the step exits non-zero with its verdict word. No real R2 value and no
isolated-payload byte reaches `$GITHUB_ENV` or the log outside a mask line.

**Assembly.** The pre-split input checks; the Tier-B arm between the isolated download and the
R2 export; the narrow and legacy arms' handling of `DP_R2`.

**Mutation matrix:**

| # | Edit | Must red |
|---|---|---|
| 1 | delete the `r2_account_tokens_unexpected_keys` refusal | r2i.5 |
| 2 | delete the `token_unrequested` check | r2i.6 (all three arms) |
| 3 | echo the download stderr | r2i.3 (fixture text in output) |
| 4 | delete the isolated mask loop | r2i.1, r2i.10 (value printed outside a mask line) |
| 5 | a second extra key after a first, with the refusal naming only the first | r2i.5 (exact `keys=` list) |

**Harness rows.**

- RED: make the stub ignore `DOPPLER_TOKEN`. r2i.3 must fail, because the wrong token is then
  served.
- Must-PASS: an isolated payload carrying only the two names plus `DOPPLER_PROJECT`/`DOPPLER_CONFIG`
  (r2i.9).

**Anchor.** The verdict words are pinned in the runbook's refusal list. The census row G8e and the
loader suite are reviewed together.

### Guard 3 — DOPPLER_TOKEN_TF reaches only opted-in jobs (loader)

**Property.** In a job without `doppler-token-tf: true`, the last `$GITHUB_ENV` value of both
`DOPPLER_TOKEN_TF` and `TF_VAR_doppler_token_tf` is the stand-in, on every arm.

**Assembly.** The pre-split `export_pair` of the stand-in, the generic-loop skip (upper-cased), the
narrow-arm loop, the alias check, and the Tier-B delivery block.

**Mutation matrix:**

| # | Edit | Must red |
|---|---|---|
| 1 | remove `DTF_NAME` from the generic-loop skip | dtf.1 |
| 2 | skip by exact case only | dtf.8 |
| 3 | delete the pre-split stand-in export | dtf.5 (a prd_terraform plant wins) |
| 4 | deliver on opt-in `yes` | dtf.4 |
| 5 | drop the alias extension | dtf.7 |
| 6 | an empty stand-in | dtf.0 |

**Harness rows.**

- RED: the fixture's `DOPPLER_TOKEN_TF` equal to the stand-in. dtf.1 must refuse to pass,
  because the row asserts the fixture differs from the stand-in.
- Must-PASS: an opted-in run where the broad payload's key is lower-case `Doppler_Token_TF`
  (a distinct value) is refused as an alias or skipped, and never exported.

**Anchor.** dtf.0 pins the literal against the `infra-validation.yml` placeholder, so changing one
without the other reds.

### Guard 4 — the opt-in set equals the needs set (census G8c + G8d)

**Property.** Every broad loader job that runs a terraform plan/apply/destroy/import/refresh on a
doppler-provider root, or reads the token in a run step or an invoked or sourced script, opts in
with the exact value. No other job opts in.

**Assembly.** Every workflow job with a loader step:

- its run bodies;
- the scripts those bodies invoke, plus one level of `scripts/lib` sources;
- `working-directory`, `-chdir` and `cd` resolution through job and workflow `env:`;
- the roots discovered by grepping `doppler_token = var.doppler_token_tf`;
- matrix legs.

**Mutation matrix:**

| # | Edit | Must red |
|---|---|---|
| 1 | G8f: add a synthetic job running `terraform apply` in `apps/web-platform/infra` without the opt-in | G8d |
| 2 | add a needs job after a compliant first (second member) | G8d |
| 3 | a job whose invoked script sources a `scripts/lib` helper reading `$DOPPLER_TOKEN_TF` | G8d |
| 4 | a terraform call in an unresolvable directory | G8d (unclassified) |
| 5 | opt in a not-needs job (`apply-github-infra::apply`) | G8c, G8d |
| 6 | dispatch: the job scan returns zero jobs | G8d (population floor) |
| 7 | drop a doppler-provider root's `doppler_token` line from the discovery (fixture) | G8d (root count floor) |
| 8 | an invoked script runs `terraform apply` on the main root without naming the token | G8d |
| 9 | an invoked script calls `scripts/lib/doppler-read.sh tfapply` | G8d |
| 10 | a repo script reads `$DOPPLER_TOKEN_TF` without the stand-in refusal | G8g |
| 11 | drop a pinned `DTF_MUST_NEED` job's opt-in | G8c, G8d |

**Harness rows.**

- RED: the derivation run against a fixture tree where every job is opted in. Row 5's
  over-opt-in must red, so the derivation cannot be "everything needs".
- Must-PASS: a matrix job whose non-doppler legs are opted out by an expression selecting only
  the doppler-root leg.

**Anchor.** The root set is derived from `*.tf`. The job set is derived from workflows. The G8c map
is a reviewed literal, and G8d checks it against the derivation, so neither can move alone.

### Guard 5 — exactly the three R2 jobs name the R2 read token (census G8e)

**Property.** Every reference to `secrets.DOPPLER_TOKEN_R2_ACCOUNT_TOKENS`, in any spelling
GitHub parses, sits in one of the three G8a jobs, as the value of the loader's
`doppler-token-r2-account-tokens` input, and the drift job's value is exactly the web-leg
expression.

**Assembly.** All workflow YAML (`jobs`, job `env:`, step `env:`, `with:`, workflow-level `env:`),
composite actions under `.github/actions/`, and reusable workflows. The match uses the `SEC_REF`
spelling tolerance (case, whitespace around `.`, bracket form).

**Mutation matrix:**

| # | Edit | Must red |
|---|---|---|
| 1 | a fourth job names the secret | G8e |
| 2 | the secret in a step `env:` instead of the input | G8e |
| 3 | `secrets['DOPPLER_TOKEN_R2_ACCOUNT_TOKENS']` bracket form in a fifth place | G8e |
| 4 | drift job passes the bare secret | G8e |
| 5 | a job with the secret but no `r2-account-tokens` opt-in | G8e |

**Harness rows.**

- RED: an empty secret-reference scan. The row needs exactly 3 references.
- Must-PASS: the drift expression with different whitespace inside `${{ }}`, if the comparison
  normalises it. Otherwise document exact-string matching and keep a must-PASS row with the
  canonical text from a fixture copy.

**Anchor.** `ENV_SECRETS` membership plus G1b/G1c force a Tier-B environment on any job naming the
secret, independently of G8e.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "implement #13626 (narrow DOPPLER_TOKEN_TF reach)" [brief] | Phase 3, Phase 1 dtf rows, G8c/G8d | mapped |
| 2 | "repoint the infra-credentials loader's `r2-account-tokens` opt-in to read the isolated Doppler project `soleur-r2-account-tokens/prd` through a main-only GitHub environment secret held only by the three R2 jobs" [brief] | Phase 2, Phase 4, G8e | mapped |
| 3 | "fix the exact GitHub environment-secret name and environment that runbook … row R2-O1+O2 leaves as <SECRET>/<ENV>, update that runbook row" [brief] | D2, Phase 6.1 | mapped |
| 4 | "pin the opt-in set in the Tier-B census" [brief] | G8c, G8d, G8e, G8b extension | mapped |
| 5 | "add loader test rows" [brief] | Phase 1 r2i.*, dtf.* | mapped |
| 6 | "update ADR-241's reach statement" [brief] | Phase 6.2 | mapped |
| 7 | "first verify with evidence whether Doppler offers a non-personal project-scoped identity that can manage the projects Terraform manages; the CTO agent rules the approach" [brief] | Research Insights (identity evidence), D1, #13790 | mapped |
| 8 | "PR body: Closes #13626, Ref #13623 (do NOT close #13623: R2-O4 still follows), Ref #13199." [brief] | frontmatter `closes`, AC-P9 | mapped |
| 9 | "Sequencing to state in the PR body: after review, the owner runs R2-O1+O2 (mint and store) and R2-O3 (copy) BEFORE merge" [brief] | Overview, Pre-merge, AC-P9 | mapped |
| 10 | "Stop at ready-for-merge and name the exact merge command." [brief] | Pre-merge step 4, AC-P10 | mapped |
| 11 | "`DOPPLER_TOKEN_TF` reaches only the jobs that need it, or is replaced. A census row pins the exact set." [issue #13626] | G8c/G8d | mapped |
| 12 | "The loader's opt-in reads the isolated project, and its test rows cover it." [issue #13623] | Phase 2, r2i.* | mapped |
| 13 | "Neither name is present in `soleur-infra-privileged/prd`" [issue #13623] | — | descoped — justification: R2-O4, an irreversible owner act after PR-B is green; the brief says "do NOT close #13623: R2-O4 still follows" |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `action.yml`, `infra-credentials.test.sh`, census | asks 1, 2, 4, 5 | asked |
| R2-job workflow edits (3 files) | ask 2 | asked |
| `doppler-token-tf` opt-in lines (13 workflow files) | ask 11 ("reaches only the jobs that need it") | asked |
| exact-`with:` test suites (3 files) | — | inferred — justification: they pin each loader step's `with:` dict exactly, so the opt-in lines red them; the dependency forces the edit |
| `web-probes-token-rotation-verify.sh` stand-in refusal | — | inferred — justification: CTO D4, an env-first reader would send the stand-in and report UNAVAILABLE rather than a named cause |
| `doppler-read.sh tfapply`, the #13505 follow-through, `variables.tf` ledger | — | inferred — justification: CTO D6, after merge the isolated copy is authoritative, so stale rotation text breaks the three R2 jobs |
| runbook | ask 3 | asked |
| ADR-241 | ask 6 | asked |
| `model.c4`, `encryption-posture-ledger.json` | — | inferred — justification: the ADR/C4 gate (the read path changes an access relationship) and the posture ledger's reach sentence would otherwise state the pre-PR-B reach |
| #13790 deferral issue | ask 7 | asked |

### Split Assessment

- Subsystems touched: 5 — `.github`, `tests`, `scripts`, `apps/web-platform`, `knowledge-base`.
- Planned files: about 33, counting test companions. Estimated changed lines: about 1,400, most
  of it new test rows and census code.
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines. All three are
  exceeded.
- Recommendation: **split**, advisory. The seam would be PR-B1 (#13623-B: Phases 2, 4 and 5 plus
  the r2i rows, G8e and the R2 records) and PR-B2 (#13626: Phase 3, the dtf rows, G8c/G8d and the
  DTF records).
- Not applied. The CTO ruled the bundle on 2026-12-07 ("PR-B = #13626 + #13623-B"), and the brief
  names one PR (#13788) that closes #13626.
- Both halves edit the same loader block (pre-split exports, alias check, notice line), the same
  census rows (G8b keys, floors) and the same runbook sections. A split would double the
  floor-rebase churn against #13751.
- Persisted as a User-Challenge row in `decision-challenges.md` for ship to render.

## Acceptance Criteria

### Pre-merge (PR)

- **AC-P1.** `bash .github/actions/infra-credentials/infra-credentials.test.sh` passes. It
  includes rows r2i.1-r2i.10 and dtf.0-dtf.8, and every mutant in Phase 1 step 5 reds its row.
  `MIN_ASSERTIONS` equals the measured count.
- **AC-P2.** `bash tests/scripts/test-infra-privileged-tier-census.sh` passes with rows G8c, G8d, G8g
  and G8e present, and every Phase 1 census mutant red, G8f included. `CENSUS_ROWS=60`;
  `MUTANT_FLOOR` and `FLOOR` equal the measured counts.
- **AC-P3.** `grep -c 'doppler-token-tf:' .github/workflows/*.yml` sums to 35 (34 `true` plus the
  drift expression). G8d reports derived-needs == opt-in map.
- **AC-P4.** `git grep -n 'DOPPLER_TOKEN_R2_ACCOUNT_TOKENS' -- .github/workflows` returns exactly
  three lines, in the three R2 jobs' loader steps.
- **AC-P5.** `bash scripts/test-all.sh` is green, which includes the exact-`with:` suites,
  `doppler-read.test.sh`, the #13505 follow-through test and the web-probes suite. So is
  `bun test plugins/soleur/test/workflow-file-size.test.ts`.
- **AC-P6.** `terraform fmt -check` passes on `apps/web-platform/infra`, and the `variables.tf` diff
  is comment, `description` and `error_message` lines only.
- **AC-P7.** C4 tests pass: `c4-code-syntax`, `c4-render` and `c4-count-parity`. The posture-ledger
  lint passes.
- **AC-P8.** The runbook row R2-O1+O2 contains `DOPPLER_TOKEN_R2_ACCOUNT_TOKENS`, `--env infra-privileged`
  and `gha-r2-account-tokens`, and no `<SECRET>` or `<ENV>` remains
  (`grep -c '<SECRET>\|<ENV>' … == 0`).
- **AC-P9.** The PR body:
  - says `Closes #13626`, `Ref #13623` and `Ref #13199`, and never says `Closes #13623`;
  - states the sequencing: R2-O1+O2 and R2-O3 before merge, or the three jobs fail at
    `r2_account_tokens_token_missing`;
  - lists the measured floors;
  - names #13790.
- **AC-P10.** The session stops at ready-for-merge and names `gh pr merge 13788 --squash`. The
  merge needs the owner's typed go naming that command. No auto-merge is armed.
- **AC-P11.** Before the merge command runs, the Pre-merge step 3 checks all print their expected
  names, `equal` for both R2 names, and `dtf-aliases: none`, in the same shell step as the merge command. No value is printed.

### Post-merge

- **AC-M1.** The merge's push-apply run of `apply-web-platform-infra.yml::apply` is green and plans
  0 to add, 0 to change and 0 to destroy. Its loader notice carries
  `r2_account_tokens=delivered`, `doppler_token_tf=delivered` and `r2_broad_copies=present`.
- **AC-M2.** On the owner's typed go,
  `gh workflow run scheduled-terraform-drift.yml --ref main` is dispatched and watched to
  completion:
  - the web leg's notice reads `r2_account_tokens=delivered doppler_token_tf=delivered`;
  - the `infra/github`, `sentry` and `rundevoo` legs read `doppler_token_tf=withheld` and pass;
  - the pre-existing `infra/github` CLA failure (#13710) is out of scope and noted, not
    attributed.
- **AC-M3.** The next scheduled or dispatched run of a withheld job (for example
  `apply-github-infra::apply` on its next trigger) shows `doppler_token_tf=withheld` and succeeds.
  Read from its run log, never assumed.
- **AC-M4.** #13626 is closed by the merge. #13623 stays open, with a comment naming R2-O4 as the
  remaining step.
- **AC-M5 (CPO finding 1, before #13626 closes, so set in ship).** #13626's title says it "gates
  #13199 cutover", but `DOPPLER_TOKEN_TF` still reaches 35 jobs and reads
  `soleur-r2-account-tokens`. The PR body and a #13199 comment name #13790 and #13696 as the open
  reach residuals. The residual becomes a cutover gate or an accepted risk only by the owner's
  decision: a scope or priority class, recorded in `decision-challenges.md`, never decided by the
  session.
- **AC-M6 (CPO finding 3).** For each multi-apply OPTED-IN owner job (the host replaces, the key
  rotations and the LUKS jobs, listed in the runbook's §"First post-merge run checks (#13626)",
  group (b)), the first run after the merge SHA passes that section's criterion: the run concluded
  `success`, AND its `infra-privileged` annotation carries `doppler_token_tf=delivered`, AND no step
  shows a Doppler 401, `credential_absent`, `no_provider_token` or `doppler_token_tf_*` verdict.
  Checked with that section's `check_job` command, never read by eye.
- **AC-M7 (user-impact F7).** For each rarely-run WITHHELD job (runbook §"First post-merge run
  checks (#13626)", group (a): `git-data-cutover::cutover`/`wipe`,
  `apply-web-platform-infra::registry_store_restore`, `cutover-inngest::cutover`, the
  `cf-lb-overlay` staging jobs, and the others that section lists), the first run after the merge
  SHA passes the same criterion with `doppler_token_tf=withheld`. "Passes its credential step" was
  not a criterion: a withheld job always passes the loader step (it gets the stand-in), so a
  misclassified job fails later, inside its own steps. This is tracked as a follow-through issue
  filed at ship, with the job list. It is not assumed.

## Domain Review

**Domains relevant:** Engineering, Product

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled seven items (D1-D7), recorded in `decision-challenges.md`. The
dissents it recorded:

- the withhold narrows only about 27% while the token stays in the broad project, so #13790
  carries the rest;
- the `unexpected_keys` refusal can stop the production apply on a stray key.

### Product/UX Gate

**Tier:** none (no user-facing surface; the CPO sign-off below is the threshold's requirement, not
the UX gate)
**Decision:** reviewed
**Agents invoked:** soleur:engineering:cto
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

CPO sign-off (soleur:product:cpo, 2026-12-08): **SIGN-OFF WITH CONDITIONS.**

- **The threshold is confirmed:** the leak path ends at the LUKS header escrow.
- **The split-PR row** goes to the owner, with a recommendation to keep one PR.
- **Applied:** finding 1 (AC-M5 plus an operator scope row), finding 2 (the LUKS jobs named in
  User-Brand Impact and pinned in G8d), finding 3 (AC-M6) and finding 4 (the runtime-behaviour
  wording).

## Test Scenarios

The rows are the Guard Contract matrices above. End-to-end, on a real runner, only after merge:

- the push-apply (AC-M1);
- the drift dispatch (AC-M2), covering one opted-in leg and three withheld legs;
- a withheld job's next run (AC-M3).

No pre-merge live run is possible, because every Tier-B environment admits `main` only. The proof
moves to mint time (R2-O1+O2's in-pipe read check) and to the names and digests bar.

## Risks

- **Rebase overlap with #13751.** That PR edits `tests/scripts/test-infra-privileged-tier-census.sh`,
  `apply-web-platform-infra.yml` and `plugins/soleur/test/terraform-target-parity.test.ts`. Expect
  conflicts on `CENSUS_ROWS`, `MUTANT_FLOOR` and `FLOOR`, and on the workflow's byte budget. Re-run
  the suites and take measured values; never sum by hand. Do not touch #13751.
- **Misclassified opt-in.** A job that needs `DOPPLER_TOKEN_TF` but is withheld fails with a
  Doppler 401, possibly during an owner-dispatched host replace. G8d derives the set. The residual
  is a reader G8d cannot see: a script run through `eval`, a heredoc or a path built at run time; a
  script run (not sourced) by a called script, beyond the followed depth; and non-`.sh` readers (a
  `.py`, `.ts` or `.js` script that reads either name; the census residual comment in `tests/scripts/test-infra-privileged-tier-census.sh` lists them).
  The CTO rule "untraced = needs" applies. The work phase reviews each of the 13 not-needs jobs'
  run bodies by hand once, and records the result in the PR body as a table: job, reader forms
  checked, verdict (user-impact F7).
- **Rarely-run withheld jobs** (`git-data-cutover::wipe`, `registry_store_restore`,
  `cutover-inngest::cutover`) may first run after merge during an incident. AC-M7 tracks their
  first post-merge run.
- **A half-failed R2-O1+O2 pipe** leaves an orphan read token. The recovery (list by name and
  creation time, revoke, re-run) is in Pre-merge step 2 and the runbook row.
- **The merge is the first live run of both paths.** A wiring fault fails before Terraform starts,
  with no state change, and the revert PR restores the old read path, since the broad copies stay
  until R2-O4. A revert after any object sits in a `*_soleur` bucket is still forbidden by the P3
  rule. Fix forward then. PR-B is merged before any cutover, so this does not apply yet.
- **The broad copy drifts from the isolated copy** before R2-O4: the `r2_broad_copy_differs`
  warning, and the #13505 follow-through text now names the isolated copy.
- **Unexpected keys stop the production apply** (CTO dissent). The fix is deleting the key; the
  verdict names it.
- **Workflow byte cap.** About 650 bytes added; after merging `main` the file is 479,970 bytes, 8,030 bytes under
  its 488,000-byte per-file ceiling. It is re-measured at rebase.
- **Pre-existing drift failure on the `infra/github` leg** (CLA `startup_failure`, #13710) is out of
  scope. AC-M2 does not attribute it to PR-B.

## Rollback

- Before R2-O4: a revert PR of the squashed commit (`git revert <sha>` on a branch, then a PR). It
  restores the broad read path and the generic `DOPPLER_TOKEN_TF` export.
- The environment secret and the isolated values can stay, because they are inert without the
  loader code.
- After R2-O4, a revert would leave every opted-in job at `r2_account_tokens_absent`, so fix
  forward.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits
  the threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or
  `soleur:work`.
- **The exact-`with:` suites** are measured by the full battery, not enumerated here; the three
  named are the ones found by grep.
- **The G8d derivation must use the same root discovery** the runbook names
  (`doppler_token = var.doppler_token_tf`). A literal root list would pin today's five roots and
  miss a sixth.
- **Do not word G8d's claim as "any job that needs it".** It covers the reader forms it parses:
  run bodies, directly invoked scripts, and one level of sources. State the residual in the row's
  comment.
- **The R2-O1+O2 command proves the token before storing it.** Do not split the pipe into two
  commands: the token would then sit in a shell variable across a typed-go boundary.
