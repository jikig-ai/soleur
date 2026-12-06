---
title: "chore(infra): the infra-credentials loader withholds the account-wide R2 tokens by default (#13199 P3 precondition)"
date: 2026-12-06
slug: chore-infra-credentials-withhold-r2-tokens
branch: feat-one-shot-13199-p3-r2-token-withhold
issue: 13199
closes: null   # PR body uses "Ref #13199", "Ref #13201" and "Ref #13623" only; this PR alone does not meet #13199's "Done when"
type: chore
priority: p2
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-06
**Sections enhanced:** 11 (Overview, Decisions, Phases 1-3, User-Brand Impact, Observability, Encryption
Posture (new), Guard Contract, Risks, Scope Check, Acceptance Criteria)
**Agents used:** verify-the-negative pass, `soleur:engineering:review:security-sentinel`,
`soleur:engineering:review:test-design-reviewer`, `soleur:engineering:research:git-history-analyzer`,
`soleur:engineering:cto` (rulings S1-S5). Deepen gates 4.6, 4.7, 4.8, 4.10, 4.11, 4.12 run; 4.5, 4.55,
4.9, 4.13 not triggered.

### Key Improvements

1. A second residual found and tracked: `DOPPLER_TOKEN_TF`, a personal token that reads every Doppler
   project, is still exported to every Tier-B job. The value claim is reworded (S1) and #13626 now blocks
   #13199 alongside #13623.
2. A pre-existing loader hole found: `BASH_ENV`/`SHELLOPTS` inherited from `$GITHUB_ENV` act at bash startup,
   before any mask or refusal. Filed as #13627 (type/security, p1) with the correct launch-time fix; it also
   blocks #13199.
3. The census counts any opt-in that is not literal `false` (S2), closing an expression-shaped bypass in
   both G8a and the existing App-runtime row G6q; strict `true|false` input check added (S3).
4. Test rows hardened: mutants range-limited per arm, stand-in precondition, regexes checked on their own
   with Python, 9.3c both-absent case, env-file-wide absence of fixture values.
5. Observability probe moved to an allowlisted verb; Encryption Posture section added (no new store).

### New Considerations Discovered

- The narrow project's contents are not verifiable from the repo; the loop skip makes that irrelevant.
- "45 jobs" re-measured: 48 broad-project loader jobs plus 11 narrow.
- A strict input check on `github-app-runtime-token` needs its default confirmed first (checklist line).

## Overview

The shared Tier-B credential loader (`.github/actions/infra-credentials`) hands the two account-wide
Cloudflare R2 tokens, `CF_API_TOKEN_R2` (legacy account) and `CF_API_TOKEN_R2_SOLEUR` (Soleur account),
to every job that loads the privileged Doppler project: 48 jobs today (measured 2026-12-06 by walking
every `uses: ./.github/actions/infra-credentials` step in `.github/workflows/*.yml`; 11 more use the narrow
deploy-channel project). Each token can read, write
and delete every R2 bucket of its account. This plan narrows that reach to the three jobs that manage R2
buckets, before any object moves into a Soleur-account bucket (#13199 P3 precondition, epic #13201;
Ref #12931, Ref #13505).

Shape (CTO rulings F1-F13, X1-X4, R1-R6, 2026-12-06, in `## Decisions`):

- The loader exports an inert, well-formed 40-character stand-in for all four names
  (`CF_API_TOKEN_R2`, `CF_API_TOKEN_R2_SOLEUR`, `TF_VAR_cf_api_token_r2`, `TF_VAR_cf_api_token_r2_soleur`)
  BEFORE the arm split, so every arm defines them and a `prd_terraform` plant cannot win.
- A new input `r2-account-tokens` (default `"false"`) re-exports the real values on opt-in. An opt-in
  that cannot be honored fails the loader with a named verdict and its fix: `r2_account_token_absent`
  (Tier B, a token missing) or `r2_account_tokens_legacy_arm` (the job fell back to the legacy arm).
- Exactly three jobs opt in: `apply-web-platform-infra.yml::apply`, `apply-deploy-pipeline-fix.yml::apply`,
  and `scheduled-terraform-drift.yml::drift-check` on its `apps/web-platform/infra` leg only.
- Loader tests pin the behaviour; two census rows pin the exact opt-in set and one loader step per
  opted-in job. A job that reaches R2 without opting in fails loudly at the bucket read (X4); the
  runbook maps that symptom to the missing opt-in (R1).
- **Merging this PR is a production apply** (R5): editing `apply-web-platform-infra.yml` fires the
  default push-apply of `apps/web-platform/infra`, which is also the live proof. The merge therefore
  needs the owner's own typed go naming the exact `gh pr merge <N> --squash` command.

Withholding is not revocation: both tokens stay live in `soleur-infra-privileged/prd`.

Value claim, worded per CTO S1: this PR **removes the R2 tokens' plaintext from the environment of every
Tier-B job except three; any job holding `DOPPLER_TOKEN_TF` can still fetch them.**

This PR is ONE PART of the P3 precondition (CTO X3/S1/S4, 2026-12-06): it narrows who sees the tokens in a
job's environment, not who can read them from Doppler. Three filed issues block #13199's cutover alongside
it: #13623 (isolate both tokens in their own Doppler project), #13626 (narrow `DOPPLER_TOKEN_TF`, a personal
token that reads every project and is still exported to every Tier-B job), and #13627 (strip
`BASH_ENV`/`SHELLOPTS` at the loader's shell launch).

## Research Insights

### Premise Validation (Phase 0.6)

- #13199 (OPEN), #13201 (OPEN epic), #12931 (OPEN), #13505 (OPEN) — all live. The scope comes from the CTO
  ruling on #13199 (comment 7405905577, 2026-12-04), recorded in
  `knowledge-base/project/specs/archive/20261204-105440-feat-13199-p2-r2-soleur-buckets/decision-challenges.md`
  ("Review (security F1)" row).
- The loader opt-in shape exists on `main` exactly as the brief cites it:
  `.github/actions/infra-credentials/action.yml` input `github-app-runtime-token`, env
  `GITHUB_APP_RUNTIME_OPT_IN`, `export_gar ""` before the arm split, the Tier-B loop skipping
  `GAR_NAME`, the opt-in re-export, the narrow arm forcing the delivered flag to `false`, and the
  `github_app_runtime_token=delivered|withheld|absent` notice.
- `infra-credentials.test.sh` row3 asserts `TF_VAR_cf_api_token_r2_soleur` is delivered by default
  (the P2 pin); `MIN_ASSERTIONS=176` is the literal floor.
- Collision pre-check: the only open PR naming #13199 is #13615, this branch's own draft. The three
  foreign `test-all.sh` processes belong to an unrelated worktree.
- The Cloudflare account-migration gate that once ended the loader (learning
  `2026-12-01-a-narrower-credential-load-inherited-a-gate-that-needed-the-broad-one.md`) was removed
  in #13300; `action.yml` on this branch has two steps (install, load) and no trailing gate. A
  narrower default therefore inherits no gate that needs the R2 tokens.
- `prd_terraform` no longer holds `CF_API_TOKEN_R2` (ADR-241 amendment 2026-10-12: "absent from
  `soleur/prd_terraform`"; runbook O10 done 2026-10-20). `CF_API_TOKEN_R2_SOLEUR` was minted straight
  into `soleur-infra-privileged/prd` (archived P2 plan, 2026-12-02); no Tier-A placement is recorded. Withholding in the loader is therefore
  withholding from the job — unless the loader exports a stand-in.

### Property List (Phase 0.6b)

- P1. A job that does not manage R2 resources never holds the real value of `CF_API_TOKEN_R2` or
  `CF_API_TOKEN_R2_SOLEUR` (plain name or `TF_VAR_` name) in its environment.
- P2. A job that manages R2 resources gets both real values, masked, and says so in its log.
- P3. The narrow `soleur-deploy-channel` arm never delivers either value, opt-in or not.
- P4. No `prd_terraform` plant of either name can reach a loader job's Terraform under
  `doppler run --preserve-env`.
- P5. Every job that runs Terraform on the web-platform root keeps planning: both root variables
  are no-default and `cf_api_token_r2_soleur` carries a `^[A-Za-z0-9_-]{40,}$` validation, so a
  non-opted-in job still needs a well-formed value.
- P6. The opt-in set is pinned exactly, so a dropped or an added opt-in turns CI red.
- P7. Merging the PR does not silently become a production apply or a production deploy: it is a
  production apply (R5), declared as such and gated on the owner's typed go; it is never a deploy.

### Cut List (Phase 0.6b)

- "Object-only consumers move to bucket-scoped S3 credentials" → P1 → already holds: no loader job
  does R2 object access with the account token (no `r2.cloudflarestorage.com` literal in
  `.github/workflows`, `.github/actions` or `scripts`); the state backend uses the `TF_STATE_AWS_*` /
  `GIT_DATA_ROOT_STATE_AWS_*` S3 keys and the hosts use `WORKSPACES_HEADER_R2_*`. No migration work;
  the plan records the finding.
- A Terraform-side "delivered" flag + precondition (the GAR `TF_VAR_github_app_runtime_token_delivered`
  twin) → P2 → cut (F8): the stand-in fails at the first R2 API call.
- Census reverse-coverage row ("every R2-reaching job is opted in") → P1/P2 → cut at plan review (R1):
  provider 4.52.7's bucket Read turns any error into a failing diagnostic, so a missed opt-in fails loudly;
  a text-matching row would false-red on saved-plan applies, continuation lines and nested roots.
- Narrow-arm opt-in verdict → P3 → cut (R2): by design the narrow project never holds the names (not
  verifiable from the repo; the loop skip makes it irrelevant), the exact-set
  census row reds any narrow opt-in, and the stand-in fails the R2 read loudly anyway.
- Stand-in equality pin to `infra-validation.yml` → P5 → replaced (R3) by asserting the property itself
  (both validation regexes).
- `model.c4` edge sentence → none → cut (R4): the edge's "loads the whole project" stays true (X3).

### Per-job classification (measured 2026-12-06; full table in a sweep reported to the planner)

R2 resources exist only in the web-platform root: `cloudflare_r2_bucket.{terraform_state_privileged,
workspaces_luks_header, workspaces_luks_header_web}` on `cloudflare.r2` and the three `*_soleur`
buckets on `cloudflare.r2_soleur` (`main.tf` ~l.241, ~l.258). Their only dependents are
`doppler_secret.workspaces_luks_header_bucket` and `doppler_secret.workspaces_luks_web_header_bucket`;
nothing references those two. `-target` includes dependencies and prunes unused providers, so a
targeted job reaches R2 only by naming a bucket or one of those two secrets.

| Job | Why it reaches R2 | Verdict |
|---|---|---|
| `apply-web-platform-infra.yml::apply` (push + `manual-rerun`) | default `-target` block ~l.519-534 names all six buckets and both secrets; both arms share the plan step | opt in |
| `apply-deploy-pipeline-fix.yml::apply` | "Post-apply full-root drift plan" (~l.2618) runs an UNTARGETED refreshing plan through `scripts/lib/doppler-read.sh tf` (`doppler run --preserve-env -c prd_terraform`) | opt in |
| `scheduled-terraform-drift.yml::drift-check`, leg `apps/web-platform/infra` | full untargeted refreshing plan (~l.229) | opt in (web leg) |
| every other web-root job (inngest_host*, registry_*, git_data_host_*, workspaces_luks_*, web_host_create/replace, ci_ssh_token_replace, inngest_link_flag, vector_redeliver, bastion create/replace, cf-lb-overlay `ga_*`, key-rotate / inngest-key-rotate apply jobs) | targeted, no R2 address, no dependency path; `console`/`output`/`state list` configure no provider | inert placeholder |
| other roots and non-Terraform jobs (github, sentry, rundevoo, git-data-root-key, rehearsals, lb-staging, cutover, mint, escrow-diagnose, heartbeat reconcile) | no R2 variable | withheld; irrelevant |
| narrow-arm jobs (deploy-channel) | never received these tokens | unchanged |

Consumer grep (plan review, architecture-strategist, 2026-12-06): all four names and the `cloudflare.r2` /
`cloudflare.r2_soleur` aliases across `.github/workflows`, `.github/actions` and `scripts`. No plain-name
reader, no `${X:-$(doppler secrets get X)}` fallback for either name; the only R2 `-target`s are in
`apply-web-platform-infra.yml` (~l.519-535); the only untargeted web-root plans are
`apply-deploy-pipeline-fix.yml` (~l.2632, advisory — the R1 quiet case, opted in) and
`scheduled-terraform-drift.yml` (~l.228); `lb-staging`, `rung2-rehearsal` and `inngest-provision-rehearsal`
sit under `apps/web-platform/infra/` but declare no R2 variable.

### Merge-trigger facts

Network-outage gate (deepen 4.5): not triggered. The plan addresses no connectivity symptom; the merge's
push-apply runs the existing default target set with no `.tf` change, so it carries no SSH dependency
that today's push-applies do not already carry.

- `apply-web-platform-infra.yml` `push.paths` includes its own file, so the PR that opts its `apply`
  job in fires the production push-apply on merge. A `[skip-web-platform-apply]` line would skip it,
  but the repo squashes with `squash_merge_commit_message: COMMIT_MESSAGES`, the preflight scans every
  commit message in the push, and the `CI Required` ruleset carries a `merge_queue` rule — so a skip
  line here would also skip every other PR's production apply in the same merge group (learning
  `2026-12-02-my-queue-read-checked-one-entry-and-called-it-the-queue.md`). Ruled R5: no skip; the
  merge is the apply and needs the owner's typed go.
- Any edit under `apps/web-platform/**` additionally fires `web-platform-release.yml` (a production
  deploy), `registry-host-replace-dispatch.yml` and `infra-validation.yml`. Measured with a path-filter
  scan of every `push:` workflow. Hence this plan edits nothing under `apps/web-platform/**`.
- `apply-deploy-pipeline-fix.yml` (38 literal `apps/web-platform/infra/<file>` paths, not its own
  file), `apply-github-infra`, `apply-sentry-infra`, `apply-rundevoo-infra` are not triggered.
  `cutover-inngest`, `inngest-key-rotate` and `key-rotate` push-trigger on their own files but every
  job requires `workflow_dispatch`.
- `scheduled-terraform-drift.yml` is `workflow_dispatch` only; Inngest fires it at 06:00 and 18:00 UTC
  (runs 47615743517, 47551062059, 47486633321). Its loader notice is readable in the run log today:
  `source=tier_b exported=15 git_data_root_state=privileged github_app_runtime_token=withheld`.
- Push workflows with no path filter (ci, codeql, secret-scan, …) touch no production surface;
  `web-platform-release.yml` runs after CI but its `check_changed` filter (`apps/web-platform/`,
  `plugins/soleur/`) matches none of this PR's files, so no deploy (plan review, architecture).
- `apply-web-platform-infra.yml` is 481,109 bytes against its 488,000-byte per-file ceiling
  (`plugins/soleur/test/workflow-file-size.test.ts`): ~6.9 KB headroom; this plan adds one `with:` line.

### Relevant files

- `.github/actions/infra-credentials/action.yml` (loader; `export_gar` pattern ~l.208-231, Tier-B
  loop skip ~l.510, opt-in re-export ~l.540-552, narrow arm ~l.247-328, notice ~l.618).
- `.github/actions/infra-credentials/infra-credentials.test.sh` (`run_loader` ~l.188 uses `env -i`,
  so a new opt-in knob must be threaded explicitly; row3 ~l.320; Guard 8 rows ~l.903-998 with
  `effective_tfvar`; dc4 ~l.760; `extract_loader` marker list ~l.88; floor ~l.1412).
- `tests/scripts/test-infra-privileged-tier-census.sh` (G6q exact opt-in set ~l.2520-2534 with a
  fixture-mode expected set, fixture `tierb-apply.yml` ~l.2810-2825, mutation rows g6q ~l.5022-5027,
  `CENSUS_ROWS=52` ~l.2632; `TIER_B_NAMES` ~l.214 feeds only G1g and needs no change).
- `.github/workflows/infra-validation.yml` ~l.1830-1837, ~l.1920 (the PR plan's inert 40-char
  placeholders — the value this plan reuses; NOT edited, R3).
- `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` (Tier-B names
  ~l.37-46; Group 1/3 tables).
- `knowledge-base/engineering/architecture/decisions/ADR-241-…md` (amendment log),
  `scripts/encryption-posture-ledger.json` (three `*_soleur` rows' `does_not_defend`).

### Institutional learnings applied

- `2026-12-01-a-narrower-credential-load-inherited-a-gate-that-needed-the-broad-one.md` — list a
  shared step's downstream reads before narrowing it; here the downstream readers are the Terraform
  plans of every web-root job (P5), which is why the withheld value is a well-formed stand-in.
- `2026-09-23-every-fix-i-shipped-to-close-a-defect-carried-the-same-defect.md` and
  `2026-08-13-every-guard-i-shipped-was-satisfiable-by-a-guard-that-asserts-nothing.md` (via the
  plan skill) — the loader stub must make "delivered" and "withheld" observably different, and the
  matrix needs a must-PASS row that is not the canonical input.
- `2026-10-24-credential-tier-cutover-invalidates-recipes-asymmetrically.md` — `--preserve-env`
  precedence: an exported name wins, an absent one does not (P4).
- `2026-11-29-the-mutant-text-that-proved-my-fix-was-itself-a-credential-read-to-the-census.md` —
  new mutant fixture text must not be shaped like a credential read, or the census reddens.
- `2026-12-05-my-reminder-retired-with-its-host-issue-and-my-grader-was-never-graded.md` — never
  describe withholding as revocation; the token stays live in Tier B.
- `2026-07-26-a-green-test-run-is-only-evidence-for-what-it-actually-ran.md` — both suites are
  registered: `scripts/test-all.sh` ~l.6697 (loader) and ~l.7065 (census); the census also runs in
  `infra-validation.yml` (~l.151).
- `2026-09-19-a-sibling-merge-took-the-apply-workflow-over-githubs-byte-limit-…` — re-measure the
  apply workflow's bytes after rebase.

### CLAUDE.md / AGENTS conventions in force

`hr-menu-option-ack-not-prod-write-auth` (merge go is the owner's typed command),
`hr-tf-variable-no-operator-mint-default` (no default added to either variable),
`cq-assert-anchor-not-bare-token`, `cq-cite-content-anchor-not-line-number`,
`hr-technical-fork-is-not-an-operator-question` (forks ruled by the CTO agent below).

### Research decision

No external research: the change is internal CI plumbing with complete local precedent (the GAR
opt-in, #8609), and the only vendor semantics it depends on (`doppler run --preserve-env`
precedence; Terraform `-target` provider pruning) are already measured in-repo (runbook §Local
Terraform invocation; P2 decision-challenges "Deepen: 4b/4d fallbacks").
Functional-overlap / community discovery: not applicable (no registry analogue for a repo-internal
credential loader).

## Research Reconciliation — Spec vs. Codebase

| Brief claim | Reality (measured 2026-12-06) | Plan response |
|---|---|---|
| "web-platform push-apply and PR-plan/validation paths ... the scheduled drift plan ... manual-rerun/host-replace jobs" need the tokens | push-apply + `manual-rerun` (one job) and the drift web leg do. The PR plan (`infra-validation.yml::plan`) never uses the loader; it already runs on inert placeholders with `-refresh=false`. Host replace / birth jobs use `-target` sets with no R2 path. A job the brief did not name does reach R2: `apply-deploy-pipeline-fix.yml::apply`'s post-apply full-root drift plan. | Opt in the three R2-reaching jobs; the PR plan is unchanged; host jobs get the stand-in. |
| "any job that only needs object access must use bucket-scoped S3 credentials" | No loader job does R2 object access with the account token. The backend uses `TF_STATE_AWS_*` / `GIT_DATA_ROOT_STATE_AWS_*`, hosts use `WORKSPACES_HEADER_R2_*`. | Recorded as already true; no migration. |
| "Update ... any Tier-B census test" | `TIER_B_NAMES` (feeds only G1g) needs no change. The opt-in set has no census row yet. | Two new census rows (exact opt-in set; one loader step per opted-in job). |
| "and their TF_VAR_ mappings" | Withholding by omission breaks every web-root plan: both variables are no-default, and `cf_api_token_r2_soleur` validates its shape. | Withheld means "inert well-formed stand-in", not "absent" (F1). |
| "Merging this PR may trigger infra workflows" | Editing `apply-web-platform-infra.yml` fires the production push-apply; editing anything under `apps/web-platform/**` also fires a production release deploy. | No file under `apps/web-platform/**` changes (F9), so no deploy. The merge IS the production push-apply (R5): owner's typed go naming the exact merge command; the apply is the live proof. |

## Decisions

All technical forks were ruled by the CTO agent on 2026-12-06 and are persisted in
`knowledge-base/project/specs/feat-one-shot-13199-p3-r2-token-withhold/decision-challenges.md`. Summary:

| # | Ruling |
|---|---|
| F1 | Withheld value = `0000000000tierAplaceholder0000000000zzzz` (the literal the PR plan already uses), exported for all four names (plain + `TF_VAR_`) before the arm split. Not empty (fails `cf_api_token_r2_soleur` validation), not absent (fails the no-default variable; lets a `prd_terraform` plant win under `--preserve-env`). The equality pin is replaced by R3. (Plan review: no `${X:-$(doppler secrets get X)}` fallback for either name exists today; the plain-name stand-in comes from the helper's shape.) |
| F2 | One input `r2-account-tokens` (default `"false"`) -> env `R2_ACCOUNT_TOKENS_OPT_IN`; notice field `r2_account_tokens=delivered\|withheld\|absent`. |
| F3 | (as refined by R2) Tier B + opt-in + either token missing -> exit 1, verdict `r2_account_token_absent` naming the missing token(s) and the fix. Both tokens are required: the loader requires exactly the R2 variables Terraform requires. Not opted in: `withheld` (at least one present) or `absent` (both missing), rc 0. |
| F4 | (as refined by R2) Narrow arm never delivers; its loop skips both names (uniform with `GAR_NAME`); its notice carries `r2_account_tokens=withheld`. No narrow-arm verdict. |
| F5 | `drift-check` opts in by the exact expression `${{ matrix.directory == 'apps/web-platform/infra' }}`; the census accepts exactly that string for that job. |
| F6 | Exact opt-in set: `apply-web-platform-infra.yml::apply`, `apply-deploy-pipeline-fix.yml::apply` (literal `true`), `scheduled-terraform-drift.yml::drift-check` (F5 expression). Nothing else. |
| F7 | (as refined by R1/R6) Two census rows (`CENSUS_ROWS` 52 -> 54): exact R2 opt-in set (with a literal-`true` drift mutant), and exactly one `infra-credentials` step per opted-in job (R2 and App-runtime opt-ins). No reverse-coverage row. Loader rows listed under Phase 1. |
| F8 | No Terraform-side guard / `_delivered` flag. |
| F9 | `apps/web-platform/infra/variables.tf` scope-ledger comment is deferred to the next P3 PR that edits that root anyway (checklist line on #13199). `infra-validation.yml` is not edited (R3). |
| F10 | Superseded by R5. |
| F11 | (as refined by R4) ADR-241 amendment entry (status unchanged); runbook opt-in section. No C4 edit, no ADR-329 edit. |
| F12 | Rewrite the reach sentence in the three `*_soleur` ledger rows; keep the bucket-scoped re-evaluation clause. |
| F13 | Brand-survival threshold `single-user incident`. |
| X1 | Every arm's notice line carries `r2_account_tokens=`. |
| X2 | (wording widened by S5) ADR-241 amendment records as an accepted residual that in an opted-in job the real values reach every later step, every third-party action, and every Terraform provider or plugin process started under `doppler run --preserve-env`. |
| X3 | This PR narrows who SEES the tokens in a job environment, not who can READ them: any job holding `DOPPLER_TOKEN_INFRA_PRIVILEGED` can still fetch both from `soleur-infra-privileged/prd`. This PR alone does NOT satisfy the P3 precondition (revises the 2026-12-04 ruling); the other half is isolating both tokens in their own Doppler project read only by the three opted-in jobs (D10/D11 precedent), filed as #13623, which now blocks #13199 (`gh issue edit 13199 --add-blocked-by 13623`, done at plan time). Bucket-scoped tokens rejected as that fix (Terraform needs account-level R2 permission to manage buckets; unverified). |
| X4 | No new pre-merge AC; evidence collected at plan time: cloudflare/cloudflare 4.52.7 (lock file), `internal/framework/service/r2_bucket/resource.go` Read: `if err != nil { resp.Diagnostics.AddError("failed reading R2 bucket", err.Error()); return }` — any error (a 401 from the stand-in, even a 404) is a diagnostic; Read never removes the resource, so a plan stops rather than treating a bucket as gone (which would plan a CREATE; `prevent_destroy` on all six buckets does not guard that). The ADR-241 amendment adds: any cloudflare provider bump must re-check this Read path (5.x differs). |
| R1 | Delete the census reverse-coverage row. Replacement: runbook symptom entry (`failed reading R2 bucket` + 401 -> the job is missing `r2-account-tokens: true`; any new advisory full-root plan step must opt in). Dissent (CTO): the one quiet case is an advisory untargeted plan whose failure is only `::error::`; today that is `apply-deploy-pipeline-fix`, which is opted in. |
| R2 | Keep F3 (both tokens required; retiring `CF_API_TOKEN_R2` removes the variable and drops the name from the loader's readonly list in the same PR — checklist line on #13201). Add `r2_account_tokens_legacy_arm` (exit 1; fix: restore `DOPPLER_TOKEN_INFRA_PRIVILEGED` to the job). Delete F4's narrow-arm verdict. Every refusal message carries its fix sentence and the runbook section name. |
| R3 | Row 9.0 asserts the property: the stand-in matches the `cf_api_token_r2_soleur` validation regex read from `apps/web-platform/infra/variables.tf` AND the provider's `api_token` check `^[0-9A-Za-z\-_]{40,80}$` (cloudflare/cloudflare v4.52.7 `internal/framework/provider/provider.go`). No equality pin; no `infra-validation.yml` edit. |
| R4 | No `model.c4` / `model.likec4.json` change. |
| R5 | No `[skip-web-platform-apply]` anywhere in the branch. This merge's push-apply runs and is the live proof; the merge is an `Operator-authorizes:` hold naming the exact `gh pr merge <N> --squash` and stating it runs the default production push-apply of `apps/web-platform/infra`. Safe because the PR changes no `.tf`: with the opt-in working the apply equals today's; broken, the loader exits 1 or the refresh 401s before any change, and `notify-apply-failure` fires; recovery is `manual-rerun` after the fix. Not merging outside the queue (bypasses a ruleset); not a pre-merge queue read (racy). |
| S1 | Residual stated as fact: every Tier-B job keeps `DOPPLER_TOKEN_TF` (personal token, reads every project); value claim reworded ("removes the R2 tokens' plaintext from every Tier-B job's environment except three; any job holding `DOPPLER_TOKEN_TF` can still fetch them"). Narrowing it is out of scope (feeds the `doppler` provider in most web-root jobs; would widen a merge that runs the production apply) — filed #13626, blocks #13199; #13623 amended "necessary, not sufficient". |
| S2 | Census counts an opt-in whenever the input key is present and its value is not the literal `false`; any (job, value) pair outside the expected map (exact-string compare) reds. Applied to G8a AND to the existing G6q (App-runtime) in this PR; mutants `${{ github.event_name == 'push' }}` and `${{ inputs.x }}`. |
| S3 | `r2-account-tokens` accepts only `true`/`false`; anything else exits 1, verdict `r2_account_tokens_input_invalid` (row + mutant). Not applied to `github-app-runtime-token` here (its omitted value may be `""`); checklist line in the runbook. |
| S4 | `BASH_ENV`/`SHELLOPTS`/`BASH_XTRACEFD`/`ENV` act at bash startup, before any in-script refusal — fix is a custom shell that strips them at launch plus stderr redirect of the Tier-B download; pre-existing, every Tier-B secret, ~59 loader jobs — filed separately as #13627 (type/security, p1), blocks #13199. Not in this PR. |
| S5 | Census assertion: no composite action under `.github/actions/` `uses:` the loader (none today). Reusable workflows NOT banned (`bastion-host-create.yml`/`bastion-host-replace.yml` are `workflow_call` and call the loader directly; the census already walks them, and S2 catches an `${{ inputs.* }}` opt-in). X2 widened. |
| R6 | Census row: each job that opts into `r2-account-tokens` or `github-app-runtime-token` has exactly one `infra-credentials` step (today: one each). No loader "skip the stand-in if already set" rule — it would reopen the `--preserve-env` plant hole. |

## Implementation Phases

Order is test-first (`cq-write-failing-tests-before`): each phase writes its rows RED, then the change.

### Phase 1 — Loader tests (RED first)

File: `.github/actions/infra-credentials/infra-credentials.test.sh`.

1. Thread the knob through `run_loader`: it runs under `env -i`, so add
   `R2_ACCOUNT_TOKENS_OPT_IN="${9:-false}"` to its whitelist as a NEW POSITIONAL argument 9, matching
   the App-runtime knob's positional argument 6 (plan review, Kieran: an env-prefix knob such as
   `R2_OPTIN=true run_loader …` leaks into every later row if ever written on its own line). Existing
   callers pass fewer arguments and get `false`. Add `"R2_NAMES"`-style defining construct(s) of the new
   code to `extract_loader`'s marker tuple so a truncated extraction cannot pass.
2. Flip row3's `TF_VAR_cf_api_token_r2_soleur` assertion: by default, `env_last` of each of the four names
   equals the stand-in literal (not the fixture value `cf-soleur-fixture` / `cf-fixture`).
3. New Guard 9 block (model it on Guard 8, ~l.903). First, a precondition every row depends on
   (deepen, test-design): the expected stand-in constant is non-empty and exactly 40 characters, or the
   block aborts RED — otherwise an undefined name would pass `[[ "" == "" ]]`. Rows:
   - 9.0 (R3) The stand-in value a run actually WROTE (`env_last` of `TF_VAR_cf_api_token_r2_soleur`
     from the 9.1 run, not the `R2_STANDIN=` source text) full-matches BOTH real constraints, each tested
     ON ITS OWN with Python `re.fullmatch` (not bash `=~`, whose ERE reads `\-_` as a range):
     (i) the `cf_api_token_r2_soleur` validation regex READ from `apps/web-platform/infra/variables.tf` —
     assert the extraction is non-empty and comes from exactly one match inside that variable's
     `validation` block; companions: a 39-char string and a 40-char string containing `.` must FAIL it;
     (ii) the provider's `api_token` check `^[0-9A-Za-z\-_]{40,80}$` (cloudflare/cloudflare v4.52.7
     `internal/framework/provider/provider.go`, cited in a comment with the version; written as the
     Python pattern `^[0-9A-Za-z_-]{40,80}$`); companions: an 81-char string and a `.`-containing string
     must FAIL it.
   - 9.1 Tier B, not opted in, both tokens in the project: each of the four names is DEFINED
     (`env_last … >/dev/null`, as row 8.1 does) and its last value is the stand-in; neither fixture value
     (`cf-fixture`, `cf-soleur-fixture`) appears ANYWHERE in the env file (`grep -cF` == 0, not just "not
     last"); notice says `r2_account_tokens=withheld`; `HCLOUD_TOKEN` still exported (withholding
     withholds nothing else).
   - 9.2 Tier B, opted in, both present: all four names' last value is the fixture value; each fixture
     value appears in the loader's combined stdout+stderr exactly once, inside its `::add-mask::` line;
     notice `delivered`. (No ordering claim: stdout and the env file are separate files.)
   - 9.3 SECOND MEMBER: opted in, only `CF_API_TOKEN_R2_SOLEUR` present -> rc != 0, verdict
     `r2_account_token_absent` names `CF_API_TOKEN_R2`; and the mirror case (only `CF_API_TOKEN_R2`
     present) names `CF_API_TOKEN_R2_SOLEUR`; and 9.3c opted in with NEITHER present names BOTH. A check
     that reads or reports only one token fails one of the three.
     In both cases no real-value export line for either name reaches `$GITHUB_ENV` (CTO X4: an opted-in
     job never plans against the stand-in or a half-delivered pair).
   - 9.4 Legacy arm + opt-in -> rc != 0, verdict `r2_account_tokens_legacy_arm` (R2), no real-value
     line written, and the stub's calls log has NO `secrets get` line (proves the refusal runs before any
     legacy Doppler read);
     legacy arm, not opted in -> rc 0, the four names DEFINED as the stand-in (pre-split export), and
     `effective` precedence: a planted `prd_terraform` value cannot win (reuse the `effective_tfvar` idea
     with an R2-specific name).
   - 9.5 Narrow arm, payload carrying both names (fixture-only; the real narrow project never holds
     them by design — not verifiable from the repo), opted in AND not opted in -> names stay at the
     stand-in, neither fixture value anywhere in the env file, notice `r2_account_tokens=withheld`, rc 0
     (R2: no narrow-arm verdict; the loop skip alone carries P3).
   - 9.6 Not opted in, both tokens absent from the project -> rc 0, notice `absent`, names = stand-in.
   - 9.6b Not opted in, exactly one token present -> rc 0, notice `withheld` (a live token was withheld;
     `absent` means BOTH names missing from the payload); the present fixture value appears nowhere in the
     env file.
   - 9.6c `exported=` in the Tier-B notice counts generic-loop keys only: a payload of K keys including
     both R2 names reports `exported=K-2` whether or not the job opted in.
   - 9.6d Anti-vacuity is untouched by the stand-in: a Tier-B payload whose ONLY keys are the two R2
     names (and an empty payload) still fails `privileged_empty` with rc != 0 — the pre-split stand-in
     export never increments `n` (plan review, architecture).
   - 9.7 Input default: `action.yml`'s `inputs.r2-account-tokens.default` is the string `"false"`
     (PyYAML read, not grep; assert `isinstance(default, str)` — an unquoted `false` parses as a bool).
   - 9.8 Every refusal message (`r2_account_token_absent`, `r2_account_tokens_legacy_arm`) carries
     `r2_account_tokens=refused` and its fix sentence (anchored on the runbook section title), and
     contains no `${` expansion of a token value (row 1i's rule).
   - 9.9 (S3) `r2-account-tokens` values `True`, `1`, a leading-space `true` and the empty string each -> rc != 0, verdict
     `r2_account_tokens_input_invalid`, no real-value line, before any Doppler call (calls log empty of
     `secrets`); `true` and `false` pass the check.
   - 9.m Mutants (same `extract_loader`, real `action.yml` with one edit each) — the single list; Guard 1's
     matrix references these ids: (a) the Tier-B loop's R2 skip removed -> 9.1 RED; (b) the opt-in
     comparison inverted -> 9.1/9.2 RED; (c) the pre-split stand-in export deleted -> 9.4 legacy row RED;
     (d) the F3 check reads only `CF_API_TOKEN_R2_SOLEUR` -> 9.3 / 9.3c RED; (e) the narrow loop's R2 skip
     removed -> 9.5 RED; (f) the legacy-arm opt-in check deleted -> 9.4 RED; (g) the S3 input check
     deleted -> 9.9 RED.
     Mutant mechanics (deepen, test-design): both loops will carry a textually identical skip line, so a
     bare `sed s///` hits the FIRST (narrow) loop. Each mutant's sed is range-limited to its arm, anchored
     on an arm-unique marker; the harness asserts exactly one line changed inside that range, and that
     the mutant fails its NAMED row (not any row). A control run of the unmutated tree is green first.
4. Raise `MIN_ASSERTIONS` from 176 to the measured count, with a dated ledger comment line in the
   existing style ("176 -> N (2026-12-xx, #13199 P3): … Measured: N ran.").

### Phase 2 — Loader change

File: `.github/actions/infra-credentials/action.yml`.

1. Input `r2-account-tokens` (default `"false"`, description naming the three opting jobs, the two
   refusal verdicts and the runbook section) and env `R2_ACCOUNT_TOKENS_OPT_IN: ${{ inputs.r2-account-tokens }}` on the `load` step.
2. Before the arm split, FIRST validate the input (S3): `case "${R2_ACCOUNT_TOKENS_OPT_IN}" in true|false) ;;
   *) ::error verdict=r2_account_tokens_input_invalid (static text, names the accepted values and the
   runbook section) ; exit 1 ;; esac`. Then, beside `export_gar ""`: `readonly R2_NAMES` (the two names), `readonly
   R2_STANDIN='0000000000tierAplaceholder0000000000zzzz'`, an `export_pair <NAME> <value>` helper (shared with GAR) writing
   the plain and `TF_VAR_<lower>` names with a random heredoc delimiter (same shape as `export_gar`), and
   the stand-in export for both names. The stand-in is not a secret; it is not masked. Plan review (DHH):
   do not add a third copy of the heredoc printf — generalise `export_gar` and the new writer into one
   `export_pair NAME VALUE` helper. Devex (CTO): keep the real-value read in one function (`r2_read`) and
   keep "Tier B" / the project name out of the verdict text, so #13623 (isolated Doppler project) rewrites
   one function body and two strings.
3. Legacy arm: if opted in, `::error` verdict `r2_account_tokens_legacy_arm` with its fix ("this job ran
   on the legacy Tier-A arm; restore `DOPPLER_TOKEN_INFRA_PRIVILEGED` to the job's environment") and
   `exit 1`, BEFORE any legacy Doppler read; otherwise the legacy notice/warning gains
   `r2_account_tokens=withheld`. Mechanism (advisor consult, verified in `action.yml`): the legacy arm
   writes exactly one `$GITHUB_ENV` key, `HCLOUD_TOKEN`, then `exit 0`s; the job's own Terraform runs
   under `doppler run --preserve-env -c prd_terraform`, where an exported name wins over Doppler. So the
   pre-split stand-in is what Terraform sees, and a `prd_terraform` plant of either name cannot win —
   that is the precedence row 9.4 models (`effective_tfvar`). If the legacy arm ever starts exporting
   payload keys, it needs the same `R2_NAMES` skip and its own mutant.
4. Narrow arm: skip `R2_NAMES` in its export loop (one line, uniform with `GAR_NAME`); no verdict (R2);
   its notice line gains `r2_account_tokens=withheld`.
5. Tier-B arm: skip `R2_NAMES` in the generic loop (comment: "Exported below, and only on opt-in");
   after the GAR block read both values with `// ""`; not opted in -> state `absent` if BOTH are missing,
   else `withheld`; opted in -> both present: `export_pair` the real values, state `delivered`; either
   missing: `::error` verdict `r2_account_token_absent` naming the missing name(s) and the fix ("mint
   it into the privileged project; see runbook §R2 account tokens"), `exit 1`. The values are already masked by the
   per-line mask loop (it masks every payload value before any export). Add `r2_account_tokens=${r2_state}`
   to the final notice. `n` (the `exported=` count and the `MIN_EXPORTED` anti-vacuity floor) counts
   generic-loop keys only; neither the stand-in nor a delivered pair increments it. The drift-run notice
   therefore drops by 2 (e.g. `exported=15` -> `exported=13`); grep tests, census and runbooks for a
   pinned `exported=` count before merging.
   Every refusal exit added here first runs the same `emit source …` / `emit
   git_data_root_state_bucket ""` pair the sibling verdicts of its arm run, and its `::error` line
   carries `r2_account_tokens=refused` (X1: a failed run prints no final
   notice, so the refusal line is the notice). The R2 opt-in check sits AFTER the anti-vacuity floor and
   BEFORE the git-data-root checks.
6. Row dc4 (narrow arm, "every trigger present, none may fire"): extend it to arm the R2 opt-in too —
   with no narrow-arm verdict (R2) it still exits 0 and the four names stay at the stand-in.
7. Keep `::error` strings static (row 1i's rule: no `${` expansion of a secret in annotation text; a
   token NAME is not a secret and may appear).

### Phase 3 — Census rows (RED first, then the opt-ins)

File: `tests/scripts/test-infra-privileged-tier-census.sh`.

1. Row "exact R2 opt-in set" (e.g. `G8a`). Counting rule (S2): a loader step counts as opted in whenever
   `with.r2-account-tokens` is PRESENT and its value is anything other than the literal `false` — a
   literal-`true`-only count is blind to an expression that evaluates to `"true"`. The row compares the
   observed (job, value) map against an expected map by exact string: real tree = the three F6 jobs,
   `true` for the two applies and exactly `${{ matrix.directory == 'apps/web-platform/infra' }}` for
   `drift-check`, and it also asserts that job's `matrix.directory` list contains
   `apps/web-platform/infra` (otherwise a renamed matrix leaves an opt-in that never fires). Fixture
   (deepen, test-design): `tierb-apply.yml::apply` (`true`) plus a fixture drift-shaped job carrying the
   F5 expression with its matrix. Mutants: opt-in dropped (RED); a fourth opted-in job (RED); the fixture
   drift job's expression replaced by literal `true` (RED); by `${{ true }}` (RED); by the expression
   with a different path (RED); a new job with `${{ github.event_name == 'push' }}` (RED); a new job with
   `${{ inputs.x }}` (RED); must-PASS: an explicit `r2-account-tokens: false` job stays GREEN.
   Apply the same counting rule to the EXISTING G6q (`github-app-runtime-token`) in this PR (S2), with the
   two expression mutants mirrored there.
2. Row "one loader step per opted-in job" (e.g. `G8b`, R6): every job that sets `r2-account-tokens`
   (to `true` or the F5 expression) or `github-app-runtime-token: true` on an `infra-credentials` step has
   exactly ONE `uses: ./.github/actions/infra-credentials` step (a later loader step would overwrite the
   delivered values with the stand-in). Real-tree population = the union of the R2 and App-runtime
   opted-in jobs, asserted equal to `len(R2_OPTIN_EXPECTED ∪ GAR_OPTIN_EXPECTED)` (not `>= 1`). Mutant: a
   second loader step appended to the fixture's opted-in job (RED); must-PASS: a NON-opted fixture job
   with two loader steps (the `cutover-inngest.yml::cutover` shape) stays GREEN. Same row, second
   assertion (S5): no file under `.github/actions/` other than the loader itself `uses:` the loader
   (none today); mutant: a fixture composite action that `uses: ./.github/actions/infra-credentials`
   (RED). Reusable (`workflow_call`) workflows are NOT banned — the walk already covers them.
   Both rows share one `R2_OPTIN_EXPECTED` constant (devex), print missing AND extra jobs like G6q, and
   the failure text names the fix (add/remove the `with:` line, or update the constant in the same PR).
   Build G8a as a second input on G6q's existing loader-step walker, not a new walker (simplicity).
3. `CENSUS_ROWS` 52 -> 54; `MUTANT_FLOOR` (exact, 205) and `FLOOR` (509, minimum) raised to the measured
   counts, each ledger entry one clause (devex: history lives in git). Mutant fixture text must not be shaped like a credential read (learning
   2026-11-29).

### Phase 4 — Opt the three jobs in

1. `.github/workflows/apply-web-platform-infra.yml::apply` loader step (~l.288): `r2-account-tokens: true`
   with a one-line comment pointing at the runbook section (byte budget: re-measure vs 488,000).
2. `.github/workflows/apply-deploy-pipeline-fix.yml::apply` loader step (~l.275): `r2-account-tokens: true`
   (comment: the post-apply full-root drift plan refreshes the six buckets).
3. `.github/workflows/scheduled-terraform-drift.yml::drift-check` loader step (~l.110):
   `r2-account-tokens: ${{ matrix.directory == 'apps/web-platform/infra' }}`.

### Phase 5 — Documentation, ADR, ledger

1. Runbook `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`: new section
   "R2 account tokens: withheld by default (#13199 P3)" — the input, the three opted-in jobs, the stand-in,
   the notice values, the two refusal verdicts and their fixes (keyed by verdict name), the symptom map
   (`failed reading R2 bucket` + 401 with `r2_account_tokens=withheld` -> missing opt-in; with `delivered`
   -> expired/revoked token: rotate in place, never delete either name; any new advisory full-root plan
   step on the web root must opt in — R1), how to add a job (`with:` line + `R2_OPTIN_EXPECTED` in the
   census, one loader step), the `exported=` count change (-2), retiring a token (same PR drops the name
   from the loader list), the `r2_account_tokens_input_invalid` verdict (S3), a checklist line "apply the
   strict `true|false` check to `github-app-runtime-token` once its declared default is confirmed" (S3),
   and the residuals with their gating issues: X3 / #13623, S1 `DOPPLER_TOKEN_TF` / #13626, S4 shell
   launch / #13627. Update the Tier-B names paragraph (~l.37-46) with one clause.
2. ADR-241: new amendment-log entry dated 2026-12-xx (#13199 P3), status unchanged: the reach, the
   corrected 2026-10-23 "accepted residual" sentence (now: R2 tokens only in the three jobs), X2 residual,
   X3 residual (#13623 is one of the three remaining parts of the P3 precondition), the X4 provider-version note
   (a cloudflare provider bump must re-check the R2 bucket Read error path AND the `api_token` 40-80 check
   R3 asserts), the R1 dissent (an advisory untargeted plan is the one quiet failure), the S1 residual
   (`DOPPLER_TOKEN_TF` in every Tier-B job; #13626), the S4 residual (startup variables; #13627), and the
   widened X2 wording (S5).
3. `scripts/encryption-posture-ledger.json`: the three `*_soleur` rows' reach sentence becomes "The
   infra-credentials loader delivers this token only to apply-web-platform-infra.yml::apply,
   apply-deploy-pipeline-fix.yml::apply and the apps/web-platform/infra leg of
   scheduled-terraform-drift.yml::drift-check (#13199 P3); every other loader job gets an inert stand-in." —
   keep the bucket-scoped re-evaluation clause verbatim. Run `scripts/lint-encryption-posture.py`.

### Phase 6 — Tracking (no code)

1. One comment on #13199 adding a checklist line: "Before the first object moves into a Soleur-account
   bucket, update the `cf_api_token_r2_soleur` scope ledger in `apps/web-platform/infra/variables.tf`
   (DELIVERY/REACH/expiry list) to the three-job reach (deferred from the P3 precondition PR, CTO F9)".
2. One comment on #13201 adding a checklist line: "The PR that retires `CF_API_TOKEN_R2` (removing
   `variable "cf_api_token_r2"` and the `cloudflare.r2` alias) drops the name from the infra-credentials
   loader's `R2_NAMES` list in the same change, or every opted-in job fails `r2_account_token_absent`
   (CTO R2)".
3. Done at plan time: #13623 filed (isolate the two R2 tokens in their own Doppler project) and linked
   as blocking #13199; deepen pass: #13626 (`DOPPLER_TOKEN_TF`) and #13627 (loader shell launch) filed and
   linked as blocking #13199, and #13623 amended "necessary, not sufficient". The PR body says this PR is
   one part of the P3 precondition.

## Files to Edit

- `.github/actions/infra-credentials/action.yml`
- `.github/actions/infra-credentials/infra-credentials.test.sh`
- `tests/scripts/test-infra-privileged-tier-census.sh`
- `.github/workflows/apply-web-platform-infra.yml`
- `.github/workflows/apply-deploy-pipeline-fix.yml`
- `.github/workflows/scheduled-terraform-drift.yml`
- `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`
- `knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md`
- `scripts/encryption-posture-ledger.json`

Deliberately NOT edited: anything under `apps/web-platform/**` (would fire `web-platform-release.yml`, a
production deploy, plus `registry-host-replace-dispatch.yml`; F9); `.github/workflows/infra-validation.yml`
(R3); `model.c4` / `model.likec4.json` (R4).

## Files to Create

None.

## Open Code-Review Overlap

Matches from open `code-review` issues against the planned files:

- #7098 (`apply-web-platform-infra.yml`: audit `run:` bodies without `-e`) — **Acknowledge**: this PR adds a
  `with:` input, no `run:` body.
- #13542 (`apply-deploy-pipeline-fix.yml`: webhook dual-secret, Access pair holders) — **Acknowledge**:
  different credential family; this PR adds one loader input.
- #8735, #8487, #7942 (`infra-validation.yml`) — no longer overlapping: the file is not edited (R3).

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly; the operator sees infra stop
  shipping. A loader that fails closed on the opted-in jobs blocks the push-apply of every infra merge,
  the `manual-rerun` recovery and the deploy-pipeline push, and turns the twice-daily drift web leg red; a
  missed opt-in leaves the deploy-pipeline post-apply plan erroring (advisory) so drift issues never
  auto-close. The merge itself runs the production push-apply (R5); a broken opt-in stops it at the loader
  or the first R2 read, before any change is applied. No user request path reads these tokens.
- **If this leaks, the user's data is exposed via:** an account-wide R2 token that can delete every bucket
  of its account. After later P3 cutovers those buckets hold the privileged Terraform state and the LUKS
  header escrow without which a user's workspace volume cannot be unlocked. Today the token sits in the
  environment of 48 jobs (and every third-party action and provider those jobs run); after this PR, the
  plaintext sits in three. **Residuals this PR does NOT close:**
  - (S1) every Tier-B job still has `DOPPLER_TOKEN_TF` / `TF_VAR_doppler_token_tf` in its environment from
    the generic loop: a workplace personal token that reads every Doppler project (ADR-241), so any later
    step in any Tier-B job is one API call away from both R2 tokens — #13626;
  - (X3) the loader step itself holds `DOPPLER_TOKEN_INFRA_PRIVILEGED`, which reads the whole project; a
    change merged to `main` can fetch the tokens — #13623;
  - (S4) an earlier step that writes `BASH_ENV` or `SHELLOPTS` into `$GITHUB_ENV` runs code or traces
    inside the loader step before any mask — #13627.
  This PR alone therefore does NOT satisfy the P3 precondition; #13623, #13626 and #13627 all block #13199.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Ruled by CTO agent (F13): this PR is the stated precondition for
  moving user-unlock material into buckets this token can delete, so a withhold that looks done but is not
  carries false assurance into that cutover.

CPO sign-off (plan time, 2026-12-06): approved with conditions — X3 stated above and ruled; an opted-in job
never plans against the stand-in (F3 rows 9.3/9.4); stand-in cannot lead to bucket destruction (X4);
rollback and owner named (`## Rollback`); negative proof included (AC-M1); wording "withheld", never
"revoked"; the merge mechanics verified before merge (AC-P9 — superseded by R5: no skip line at all; the
merge is the apply, behind the owner's typed go).
`soleur:engineering:review:user-impact-reviewer` runs at review time.

## Observability

```yaml
liveness_signal:
  what: the loader's ::notice line `source=tier_b ... r2_account_tokens=<delivered|withheld|absent>` in every loader job's log
  cadence: per run; the drift workflow runs at 06:00 and 18:00 UTC (Inngest-dispatched)
  alert_target: a failed loader step reds the job; the drift workflow's existing failure email/issue path
  configured_in: .github/actions/infra-credentials/action.yml (notice + verdicts); .github/workflows/scheduled-terraform-drift.yml
error_reporting:
  destination: GitHub Actions job failure + ::error annotation (no Sentry: CI-only surface)
  fail_loud: "::error title=infra-privileged::verdict=r2_account_token_absent r2_account_tokens=refused", "verdict=r2_account_tokens_legacy_arm r2_account_tokens=refused" or "verdict=r2_account_tokens_input_invalid", each with its fix sentence, exit 1
failure_modes:
  - mode: an opted-in job cannot get the real tokens (a token missing from Tier B; the job fell back to the legacy arm)
    detection: loader exits 1 with a named verdict before any Terraform runs
    alert_route: job failure; the push-apply's notify-apply-failure and the drift workflow's existing red-run notification
  - mode: a job reaches R2 without opting in (stand-in)
    detection: provider 4.52.7 bucket Read fails with `failed reading R2 bucket` (401); runbook symptom entry maps it to the missing opt-in (R1)
    alert_route: job failure on that workflow (an advisory full-root plan step only prints ::error — runbook rule: such a step must opt in)
  - mode: the opt-in set drifts (dropped or added), or an opted-in job gains a second loader step
    detection: census exact-set row / one-loader-step row reds the PR
    alert_route: PR check failure
  - mode: the stand-in stops satisfying the variable validation or the provider's 40-80 token check (variables.tf edit, provider bump)
    detection: loader row 9.0 reads both constraints and reds
    alert_route: PR check failure
logs:
  where: GitHub Actions run logs (gh run view <id> --log)
  retention: 90 days (repository default)
discoverability_test:
  # Check 10 allowlists curl/bash/grep/rg/jq/python3/node/bun/printf/git, and run logs need GitHub auth;
  # this probe proves the signal is emitted by the shipped loader. The runtime read (AC-M0/AC-M1) is
  # `gh run view <id> --log | grep -o 'r2_account_tokens=[a-z]*'`, run by the merging session.
  command: grep -m1 -o "r2_account_tokens=" .github/actions/infra-credentials/action.yml
  expected_output: "r2_account_tokens="
```

## Encryption Posture

```yaml
# No new persistent store and no new cross-component connection: the change narrows which CI jobs
# receive two existing Cloudflare API tokens. The six R2 buckets and their existing ledger rows are
# unchanged in mechanism; only the reach sentence inside the three `*_soleur` rows' `does_not_defend`
# is rewritten (F12), and `scripts/lint-encryption-posture.py` re-validates them (AC-P6).
at_rest: []
in_transit: []
```

## Guard Contract

### Guard 1 — loader withholds both R2 tokens unless the job opted in

**Property.** In every arm of the loader, the LAST `$GITHUB_ENV` definition of each of `CF_API_TOKEN_R2`,
`CF_API_TOKEN_R2_SOLEUR`, `TF_VAR_cf_api_token_r2` and `TF_VAR_cf_api_token_r2_soleur` is the stand-in
unless the job opted in on the broad Tier-B arm with both tokens present, in which case it is the real
value, masked; an opt-in that cannot be honored on the Tier-B or legacy arm exits non-zero; the narrow
arm never delivers.

**Assembly.** The single chokepoint is the `load` step's `run:` body in `.github/actions/infra-credentials/action.yml`;
it writes `$GITHUB_ENV` at four sites: the pre-split exports (`export_pair` for GAR and the R2 stand-in),
the narrow arm's export loop, the legacy arm's `HCLOUD_TOKEN` write, and the Tier-B generic loop plus its
opt-in re-exports. Every site is quantified: the stand-in precedes the split; both loops skip `R2_NAMES`;
only the Tier-B opt-in block writes real values.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | 9.m(a) Remove the `R2_NAMES` skip from the Tier-B generic loop | RED (9.1: a non-opted-in job gets the real value) |
| 2 | 9.m(b) Invert the opt-in comparison (`!= "true"`) | RED (9.1 and 9.2) |
| 3 | 9.m(c) Delete the pre-split stand-in export | RED (9.4 legacy row: names undefined, a plant wins) |
| 4 | 9.m(d) The F3 check reads only `CF_API_TOKEN_R2_SOLEUR` (second member) | RED (9.3 mirror case, 9.3c) |
| 5 | 9.m(e) Remove the narrow loop's `R2_NAMES` skip | RED (9.5) |
| 6 | 9.m(f) Delete the legacy-arm opt-in check | RED (9.4: legacy + opt-in exits 0 on the stand-in) |
| 7 | 9.m(g) Delete the S3 input check | RED (9.9: `True`/`1` pass silently) |
| 8 | Own dispatch: `run_loader` drops positional argument 9 | RED (9.2: an opted-in run can never deliver) |

**Harness rows.** Suite edit that must RED: make the stub payload omit both R2 names in 9.2 (the
"delivered" row then reads the stand-in and fails). Must-PASS non-canonical input: a Tier-B payload where the
R2 values are multi-line-free but carry `-`/`_` (still masked, still delivered).

**Anchor.** Row 9.0 reads its constraints from files this guard does not own (`variables.tf` validation;
the provider check cited with its version), so a weakening of the stand-in must contradict them. The
assertion floor `MIN_ASSERTIONS` is a literal raised in the same diff.

### Guard 2 — census: the exact R2 opt-in set

**Property.** The map of (job, value) over loader steps whose `r2-account-tokens` is present and not the
literal `false` equals, by exact string, the three F6 jobs with their expected values (S2); the same rule
holds for `github-app-runtime-token` in G6q.

**Assembly.** Every `uses: ./.github/actions/infra-credentials` step in every `.github/workflows/*.yml`
job, parsed by G6q's existing loader-step walker (same population). The companion row G8b reads the same
population and asserts one loader step per job opted into either credential (R6).

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop the fixture job's `r2-account-tokens: true` | RED |
| 2 | Add a second opted-in job after the compliant first (`zz-r2.yml`) | RED |
| 3 | Replace the fixture drift job's expression with literal `true`, with `${{ true }}`, or with a different path | RED (each) |
| 3b | New job opting in by `${{ github.event_name == 'push' }}` or `${{ inputs.x }}` | RED (S2; mirrored in G6q) |
| 3c | Must-PASS: a job with explicit `r2-account-tokens: false` | GREEN |
| 4 | Own dispatch: the row's walker finds zero loader steps (empty tree) | RED (population floor, not `>= 1`) |
| 5 | G8b: a second loader step appended to the fixture's opted-in job | RED |
| 6 | G8b must-PASS: a non-opted fixture job with two loader steps (`cutover-inngest` shape) | GREEN |
| 7 | G8b (S5): a fixture composite action that `uses:` the loader | RED |

**Harness rows.** RED: the expected set edited to include a fourth job while the tree has three. Must-PASS:
an opted-in job whose `with:` key order differs and whose value is quoted `"true"`.

**Anchor.** The expected set is a literal in the census; changing it is a reviewed diff beside the
workflow change it admits.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-241 (new amendment-log entry, status unchanged; `soleur:architecture`): "#13199 P3: the loader
withholds the two account-wide R2 tokens by default and delivers them only to the three R2-managing jobs;
the 2026-10-23 accepted-residual sentence is narrowed accordingly; residuals X2 and X3 recorded; the
provider-bump re-check (X4, R3) and the R1 dissent noted." No new
ADR: this extends D10's opt-in mechanism to a second credential. ADR-329 unchanged (no claim about token
recipients).

### C4 views

No C4 change (R4). Checked against the model: the actors/systems involved are `github`, `doppler` and
`cloudflare` (`model.c4` ~l.502, ~l.533, ~l.537), all modeled; no new element, relationship or view include.
The `github -> doppler` edge says a job loads the whole privileged project, which stays true under X3; the
narrower token recipient set is recorded in ADR-241 and the runbook.

### Sequencing

Lands before any object moves into a Soleur-account bucket; #13623 (X3, blocks #13199) gates that
cutover per the CTO ruling.

## Domain Review

**Domains relevant:** Engineering, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO agent ruled F1-F13, X1-X4 and the plan-review forks R1-R6 (decision-challenges.md).
Narrowing is least privilege by reference under the main-only policy, not a boundary against a change
merged to main (X3).

### Plan review (2026-12-06)

Panel: DHH, Kieran, code-simplicity, architecture-strategist, spec-flow-analyzer (5-agent panel for
`single-user incident`) plus `soleur:engineering:cto` in a devex lens; `soleur:gdpr-gate` PASS (no
regulated-data surface; Art. 32 suggestion = the X3 residual, already tracked as #13623). Both panels fired
on the reverse-coverage row and the narrow-arm verdict — deleted (R1, R2). Mechanical fixes applied:
positional test knob, notice/`exported=` semantics, anti-vacuity row, refusal-exit emits, AC-M1 run
selection by `headSha`, rollback trigger/cut-off, expiry and token-retirement notes, one mutant list.
Not applied, with reason: DHH's "drop F3" (CTO R2: both variables have no default, absence is always a
broken plan); Kieran's `check-cloudflare-token-drift.sh` residual (verified not true today, recorded under
Risks).

### Product/UX Gate

**Tier:** none (no UI surface) — CPO consulted only for the `single-user incident` sign-off.
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

CPO: approved with conditions; each condition is mapped in `## User-Brand Impact`.

## Rollback

**Trigger.** Revert only when an opted-in job fails because of this change: a loader refusal verdict
(`r2_account_tokens=refused`), or an R2 bucket refresh/plan error, on the drift web leg, a push-apply or a
deploy-pipeline-fix run. Anything else is fixed forward.

**How.** A revert PR, merged the same way as this PR (R5): no skip line; its merge runs the push-apply
with the old whole-project loader, which is today's known-good path; it therefore needs the owner's own
typed go naming its exact `gh pr merge <N> --squash` command. The revert restores whole-project delivery;
nothing in Doppler, Terraform state or any bucket changes in either direction. If the merge's own
push-apply fails on this change, the faster recovery is fix-forward plus `manual-rerun`.

**Cut-off.** Once any object sits in a Soleur-account (`*_soleur`) bucket, revert is forbidden — it would
put a token that can delete user-unlock material back in front of 48 jobs. Fix forward instead.

**Owner.** The session that runs the owner's merge go reads the merge's push-apply and the first
post-merge drift run per AC-M1, posts the result on #13199, and opens the fix or revert PR the same day if
AC-M1 fails.

## Risks

- **A job that needs R2 was missed.** The per-job sweep and the architecture review both found exactly
  three. A missed one fails loudly at the bucket Read (X4, provider 4.52.7); the runbook maps the symptom
  to the opt-in (R1). Quiet case: an advisory untargeted plan step — only `apply-deploy-pipeline-fix` has
  one today, and it is opted in.
- **The merge is a production apply** (R5). It changes no `.tf`, so with the opt-in working the push-apply
  equals today's; broken, it stops at the loader or the first R2 read before applying anything, and
  `notify-apply-failure` fires. Gated on the owner's typed go.
- **`r2_account_token_absent` fires on the push-apply** if either token is ever deleted from Tier B — this
  is the intended fail-closed outcome (the plan would have failed anyway at the R2 refresh), now named.
- **`CF_API_TOKEN_R2_SOLEUR` expires 2027-03-02** (#13505): after expiry the token is still in Doppler, so
  the notice still says `delivered` and the failure is a Cloudflare 401 at the R2 refresh in all three
  opted-in jobs (unchanged by this PR; non-opted-in jobs never use it). Runbook entry: rotate in place,
  never delete either name; `delivered` + 401 = expired token, `withheld` + 401 = missing opt-in.
- **Retiring a token.** Retiring `CF_API_TOKEN_R2` (epic #13201) removes `variable "cf_api_token_r2"` and
  must drop the name from the `R2_NAMES` list this PR adds, in the same PR (the comment Phase 6.2 adds to
  #13201).
- **Not a residual today (verified 2026-12-06):** `scripts/check-cloudflare-token-drift.sh` fetches token
  values from Doppler itself, but from project `${DOPPLER_PROJECT:-soleur}`; no workflow sets
  `DOPPLER_PROJECT` to anything but `soleur` (~100 literal `DOPPLER_PROJECT: soleur` settings; the one
  dynamic site, `dev-migration-drift-probe/action.yml`, serves a different probe), and `CF_API_TOKEN_R2_SOLEUR` lives only in `soleur-infra-privileged`. If that script is
  ever pointed at Tier B (the P2 Tier-B scanner-coverage follow-up), it becomes an X3-class reader and
  must be named in the ADR-241 amendment.
- **Precedent diff (deepen 4.4).** The opt-in copies the App-runtime token (#8609, `action.yml` ~l.74,
  ~l.157, ~l.208-231, ~l.540-552). Side by side:

  | Aspect | `github-app-runtime-token` (precedent) | `r2-account-tokens` (this plan) | Why it differs |
  |---|---|---|---|
  | Value when withheld | `""` (variable defaults to `""`) | 40-char stand-in | R2 variables have no default and a shape validation (F1) |
  | Opted in, value absent | `absent`, rc 0 | exit 1 `r2_account_token_absent` | absence is always a broken plan (R2) |
  | Legacy arm + opt-in | name stays `""`, rc 0 | exit 1 `r2_account_tokens_legacy_arm` | legacy cannot supply; distinct fix (R2) |
  | Narrow arm | loop skip, flag forced false | loop skip, no verdict | same (R2) |
  | Input validation | none | strict `true\|false` (S3) | GAR default unconfirmed; checklist line |
  | Terraform-side flag | `TF_VAR_github_app_runtime_token_delivered` | none | F8 |
  | Census | G6q (fixed to not-literal-`false` in this PR, S2) | G8a + G8b | — |
  | Writer | `export_gar` | shared `export_pair` (both) | one heredoc writer |

- **First real execution is the merge's push-apply** (advisor consult). A pre-merge dispatch of the drift
  plan from the PR branch was considered and rejected: Tier B is a main-only environment secret (ADR-241),
  so a branch run takes the legacy arm and cannot exercise the opt-in; and a dispatch needs the owner's
  typed go anyway. Mitigation: the loader rows run the real `action.yml` body against fixture payloads;
  the merge's push-apply fails closed before any change (R5), and AC-M0 reads it.
- **Byte budget:** `apply-web-platform-infra.yml` +~80 bytes against ~6.9 KB headroom; re-measure after rebase.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "the `.github/actions/infra-credentials` loader must WITHHOLD `CF_API_TOKEN_R2_SOLEUR` and `CF_API_TOKEN_R2` by default (and their TF_VAR_ mappings, e.g. TF_VAR_cf_api_token_r2_soleur)" [brief] | Phase 2 (action.yml), F1 | mapped |
| 2 | "Only jobs that manage R2 resources opt in, using the same opt-in shape as the existing App-runtime token" [brief] | Phase 2 input `r2-account-tokens`, F2-F4, R2 | mapped |
| 3 | "Add loader test rows in `infra-credentials.test.sh` asserting both tokens are withheld by default, delivered on opt-in, and never delivered in narrow mode" [brief] | Phase 1 rows 9.0-9.9, 9.m, row3 flip | mapped |
| 4 | "Find every workflow job that needs these tokens today ... and opt them in explicitly" [brief] | Research Insights per-job table; Phase 4 | mapped |
| 5 | "any job that only needs object access must use bucket-scoped S3 credentials, not the account token" [brief] | Cut List (already true, measured) | mapped |
| 6 | "Update `infra-credential-tiers-8209.md` and any Tier-B census test" [brief] | Phase 5.1; Phase 3 | mapped |
| 7 | "Must land before any object moves into a Soleur-account bucket" [brief] | Sequencing; #13623, #13626, #13627 block #13199 | mapped |
| 8 | "confirm whether the merge itself is an apply; if it is, the merge needs the owner's typed go" [brief] | Merge-trigger facts; R5 (the merge IS the production push-apply); AC-P9 | mapped |
| 9 | "PR body uses \"Ref #13199\" and \"Ref #13201\", never a closing keyword" [brief] | frontmatter `closes: null`; AC-P10 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `action.yml` | asks 1-2 | asked |
| `infra-credentials.test.sh` | ask 3 | asked |
| `test-infra-privileged-tier-census.sh` | ask 6 | asked |
| `apply-web-platform-infra.yml`, `apply-deploy-pipeline-fix.yml`, `scheduled-terraform-drift.yml` | ask 4 | asked |
| runbook section | ask 6 | asked |
| ADR-241 amendment | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable`; ADR-241's 2026-10-23 accepted residual states today's whole-project reach and would lie after this PR (F11) |
| `encryption-posture-ledger.json` | — | inferred — justification: three `does_not_defend` entries state the reach this PR changes; a stale posture ledger is the defect ADR-140 exists to prevent (F12) |
| G6q counting-rule fix (S2) | — | inferred — justification: the same literal-`true` blind spot lets an expression opt-in to the App-runtime token escape the census; same few lines as G8a (CTO S2) |
| #13626, #13627 + blocked-by links; #13623 amended | ask 7 | asked — CTO S1/S4: the withhold plus #13623 still leave two reads of the tokens before "any object moves" |
| Census one-loader-step row (G8b) | — | inferred — justification: without it a second loader step silently overwrites the delivered values with the stand-in (R6) |
| #13623 + blocked-by link | ask 7 | asked — CTO X3: the withhold alone does not meet "before any object moves" |

### Split Assessment

- Subsystems touched: 4 — `.github`, `tests`, `knowledge-base`, `scripts`
- Planned files: 9 | Estimated changed lines: ~450 (loader ~90, loader tests ~200, census ~90, workflows ~8, docs ~70)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the four roots are one change (loader + its pins + the docs that describe its reach); splitting the docs out would leave ADR-241/ledger stating the old reach on `main` (`wg-architecture-decision-is-a-plan-deliverable`).

## Acceptance Criteria

### Pre-merge (PR)

- [ ] AC-P1 `bash .github/actions/infra-credentials/infra-credentials.test.sh` passes; rows 9.0-9.9 and mutants 9.m(a)-(g) present and green; row3 asserts the stand-in by default; `MIN_ASSERTIONS` raised to the measured count with a one-clause ledger line.
- [ ] AC-P2 Row 9.0 reads the `cf_api_token_r2_soleur` validation regex from `apps/web-platform/infra/variables.tf` and asserts the loader's stand-in full-matches it and `^[0-9A-Za-z\-_]{40,80}$`; its 39/81-char companions fail.
- [ ] AC-P3 `bash tests/scripts/test-infra-privileged-tier-census.sh` passes with `CENSUS_ROWS=54`; G8a (not-literal-`false` counting, S2) maps exactly the three F6 jobs with the drift job carrying `${{ matrix.directory == 'apps/web-platform/infra' }}`; G6q uses the same counting rule; G8b asserts no composite action uses the loader and finds exactly one loader step in each R2- and App-runtime-opted job; all new mutants RED and the must-PASS rows GREEN; `MUTANT_FLOOR`/`FLOOR` raised.
- [ ] AC-P4 `git diff --name-only origin/main...HEAD -- apps/web-platform .github/workflows/infra-validation.yml knowledge-base/engineering/architecture/diagrams` is empty (merge-base diff; F9, R3, R4).
- [ ] AC-P5 `bun test plugins/soleur/test/workflow-file-size.test.ts` passes (apply workflow under 488,000 bytes).
- [ ] AC-P6 `python3 scripts/lint-encryption-posture.py` passes on the edited ledger.
- [ ] AC-P7 `git log origin/main..HEAD --format=%B | grep -c 'skip-web-platform-apply'` prints 0 (R5: no skip line anywhere in the branch, so this merge cannot skip another queued PR's apply).
- [ ] AC-P8 Each refusal verdict's runbook section exists under the exact title the loader's fix sentence names (`grep -F` both sides).
- [ ] AC-P9 Merge hold (R5): `ship` marks the PR ready and stops without arming auto-merge. The PR body carries `Operator-authorizes: gh pr merge <N> --squash — runs the default production push-apply of apps/web-platform/infra (no .tf change; proof that the R2 opt-in delivers)`. No agent merges, arms auto-merge, dispatches or applies; the merge runs only on the owner's own typed go naming that exact command (`hr-menu-option-ack-not-prod-write-auth`).
- [ ] AC-P10 PR body: "Ref #13199", "Ref #13201", "Ref #13623", "Ref #13626", "Ref #13627"; no closing keyword; carries the S1 value claim verbatim, states this PR is one part of the P3 precondition (#13623, #13626, #13627 also block #13199), and that withholding is not revocation.
- [ ] AC-P11 No token value is printed anywhere: every new row reads fixture values only; `grep -c` of each fixture value in the loader's stdout equals 1 (its mask line).

### Post-merge (automated reads; no dispatch)

- [ ] AC-M0 The merge's own push-apply run of `apply-web-platform-infra.yml` (`gh run list --workflow=apply-web-platform-infra.yml --json databaseId,headSha,event -L 5`, `headSha` = the merge commit): its `apply` job's loader notice contains `r2_account_tokens=delivered` (read as in AC-M1) and the job concludes `success`. On failure: Rollback trigger (fix forward + `manual-rerun`, or revert).
- [ ] AC-M1 The first `scheduled-terraform-drift.yml` run whose `headSha` contains the merge commit (`gh run list --workflow=scheduled-terraform-drift.yml --json databaseId,headSha,createdAt -L 5`; a run queued before the merge runs the old action and does not count): the `apps/web-platform/infra` leg's loader notice contains `r2_account_tokens=delivered` and its plan step concludes success (plan exit 0 or 2, read from `gh run view <id> --json jobs` step conclusions, never inferred from silence); the `infra/github`, `apps/web-platform/infra/sentry`, `infra/rundevoo-run` legs and `heartbeat-live-reconcile` show `r2_account_tokens=withheld` (or `absent`); the web leg's plan shows no R2 bucket change. Read with `gh run view "$ID" --log | grep -E '##\[(notice|warning|error)\].*r2_account_tokens=' | sed -E 's/^([^\t]*)\t.*(r2_account_tokens=[a-z]+).*/\1\t\2/'` (only rendered annotation lines, job column kept; never a bare `grep -o`, which also matches the step's `with:` echo and loses the job). The web leg must also carry no `Terraform plan failed in web-platform` annotation (`gh api repos/jikig-ai/soleur/check-runs/<web_job_id>/annotations --jq '.[]|select(.annotation_level=="failure")|.message'`), since a plan exit 1 can still leave the step `success`. First confirm the run includes the merge: `git merge-base --is-ancestor <merge_sha> <run headSha>`. Result posted on #13199. (Review amendment 2026-12-06, agent-native P2-1/P2-2.) On a refusal verdict or plan failure: Rollback trigger.
- [ ] AC-M2 (follow-through, not merge-blocking) The next `apply-deploy-pipeline-fix.yml::apply` run (including a `apply-delivery-gap-follower.yml` redispatch) shows `delivered` and its post-apply full-root plan exits 0 or 2. Recorded on #13199 when they occur; if no deploy-pipeline-fix run occurs within 14 days, note on #13199 that the census exact-set row is the only evidence for that job.

## Test Scenarios

- unit — Given a Tier-B payload holding both R2 tokens and no opt-in, when the loader runs, then all four names' last `$GITHUB_ENV` value is the stand-in and the notice says `withheld` (9.1).
- unit — Given opt-in and both tokens, then the real values are exported and masked, notice `delivered` (9.2).
- unit — Given opt-in and exactly one token, then exit 1, `r2_account_token_absent` names the missing one, and no real-value line is written (9.3, both directions).
- unit — Given the legacy arm with opt-in, then exit 1 `r2_account_tokens_legacy_arm`; without opt-in, the names are defined as the stand-in and a planted `prd_terraform` value cannot win (9.4).
- unit — Given the narrow arm, opted in or not, then names stay at the stand-in, notice `withheld`, rc 0 (9.5).
- unit — Given `r2-account-tokens: True` (or `1`, a leading-space `true`, or empty), then exit 1 `r2_account_tokens_input_invalid` before any Doppler call (9.9).
- unit — Given the stand-in, then it full-matches the `variables.tf` validation and the provider's 40-80 check (9.0).
- unit — Given each census mutant (dropped opt-in, fourth opt-in, literal-`true` drift, second loader step in an opted job), then the row reds; given a non-opted job with two loader steps, then GREEN.
- integration (post-merge, read-only) — AC-M0 (the merge's push-apply) and AC-M1 (first drift run).

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold
  fails `deepen-plan` Phase 4.6.
- `run_loader` runs under `env -i`: a new env knob that is not added to its whitelist makes every opt-in row
  read "not opted in" and the delivered rows fail for the wrong reason (Guard 1 row 7).
- Never edit `apps/web-platform/**` in this PR: it fires a production release deploy on merge.
- The drift opt-in is an EXPRESSION; a census row comparing only against the string `true` misses it, and a
  row accepting any expression accepts `${{ true }}`. Match the exact string.
- The legacy arm `exit 0`s early: the stand-in export must precede the arm split (Guard 1 row 3), exactly as
  `export_gar ""` does.
- Withholding is not revocation, and this PR is not the whole P3 precondition (#13623).
- Never put `[skip-web-platform-apply]` in any branch commit (R5): squash bodies are built from commit
  messages and the merge queue batches pushes, so it would skip other PRs' production applies.
- The `exported=` count drops by 2 after this PR; a runbook or test pinning the old count must move.
- Mutant fixture text in the census must not be shaped like a credential read (learning 2026-11-29).
