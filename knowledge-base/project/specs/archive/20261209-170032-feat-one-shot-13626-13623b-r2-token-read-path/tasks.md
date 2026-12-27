# Tasks: PR-B for #13199 (#13623-B R2 read path from the isolated project, #13626 DOPPLER_TOKEN_TF withheld by opt-in)

Plan: `knowledge-base/project/plans/2026-12-08-feat-r2-token-read-path-narrow-doppler-token-tf-plan.md`
Decisions: `knowledge-base/project/specs/feat-one-shot-13626-13623b-r2-token-read-path/decision-challenges.md`
Deferral: #13790 (DOPPLER_TOKEN_TF replacement / isolation)
lane: cross-domain

## Phase 0: Preflight (read-only)

- [x] 0.1 Rebase on `origin/main`; if #13751 merged, plan to re-measure every floor (never hand-merge numbers)
- [x] 0.2 Re-run inventory: 48 broad-arm loader jobs; `git grep -n "r2-account-tokens:" .github/workflows` = 3 hits
- [x] 0.3 Re-read every anchor by content (action.yml R2_NAMES / r2_read / alias / generic loop / notice; test stub `case "$args"`; census ENV_SECRETS / G8_OPTIN_KEYS / loader_optins / floors)

## Phase 1: Failing tests first (`test(infra-credentials): …`)

- [x] 1.1 Loader stub: isolated-project download arm keyed on `STUB_EXPECT_R2_TOKEN`, `STUB_R2_PAYLOAD`, `STUB_R2_RC`, token-shaped stderr fixture; `DP_R2` + `DOPPLER_TOKEN_TF_OPT_IN` threaded through the run helper; broad and isolated fixtures carry distinct values
- [x] 1.2 Rows r2i.1-r2i.10 (delivered from isolated; token_missing; read_failed; absent; unexpected_keys; token_unrequested x3 arms; aliased + r2_broad_copy_differs warning; withheld + r2_broad_copies; META filter; multi-line mask)
- [x] 1.2b Rows r2i.11 (top-level string payload) and r2i.12 (nested-object value): refused `read_failed shape=`, no fixture byte in output
- [x] 1.3 Adapt r2.2, r2.3, r2.10 fixtures to the isolated source (ids and claims unchanged)
- [x] 1.4 Rows dtf.0-dtf.8 (stand-in literal parity with infra-validation.yml; withheld; delivered; absent opted/non-opted; input_invalid; legacy_arm + prd_terraform plant; deploy_channel_arm; aliased; lower-case key)
- [x] 1.5 Mutants m1-m8 (r2_read on $payload; no isolated mask; broad fallback; no token_unrequested; DTF not skipped; DTF exported unconditionally; isolated read reordered after generic export; no DTF alias)
- [x] 1.6 Census: ENV_SECRETS += DOPPLER_TOKEN_R2_ACCOUNT_TOKENS; G8_OPTIN_KEYS += doppler-token-tf, doppler-token-r2-account-tokens
- [x] 1.7 Census G8c (exact DTF_OPTIN_EXPECTED map: 34 x "true" + drift web-leg expression = 35 keys; tierb-* fixture branch)
- [x] 1.8 Census G8d (derived reverse census: roots discovered from `doppler_token = var.doppler_token_tf`; dir resolution via working-directory/-chdir/cd + env; run bodies + invoked scripts + one level of scripts/lib sources; unclassified bucket reds; matrix legs; population floor)
- [x] 1.9 Census G8e (exactly 3 refs, SEC_REF spelling tolerance, loader input only, drift web-leg expression exact, job set == G8a keys)
- [x] 1.10 Census mutants incl. G8f unseen-instance (synthetic web-root `terraform apply` job without opt-in), sourced-helper reader, unresolvable dir, second-member, over-opt-in, zero-population
- [x] 1.10a G8b population += doppler-token-tf opt-ins (a second loader step in an opted-in job reds); `CHECK_GIT=false` fixture branches for G8c/G8d/G8e/G8g; G8e allow-list includes action.yml and cites G1e; G8d unclassified-bucket mutant written first
- [x] 1.10b G8d also scans invoked/sourced scripts for terraform subcommands (doppler-read.sh tf|tfapply = main root); `terraform console` = needs until measured; G8g stand-in-refusal row + mutant
- [x] 1.11 Confirm every new row/mutant fails for the expected reason before code

## Phase 2: R2 read path (`feat(infra-credentials): …`, #13623-B)

- [x] 2.1 Input `doppler-token-r2-account-tokens` -> `DP_R2`; description names secret, environment, runbook section
- [x] 2.2 Pre-split `r2_account_tokens_token_unrequested` (non-empty DP_R2 without opt-in, any arm; and on narrow/legacy arms whatever the opt-in) before any Doppler call or env write; copy DP_R2 to a local and `unset DP_R2`
- [x] 2.3 Tier-B: after broad download/filter/mask, before alias + generic export: token_missing; explicit `-p soleur-r2-account-tokens -c prd --no-fallback` download, stderr to `$RUNNER_TEMP/r2-account-tokens-download.err` (deleted by an EXIT trap); read_failed rc=; shape check (`read_failed shape=`, jq 2>/dev/null before mask); presence check for both names (absent) HERE, before alias + generic export; META filter; per-line mask; unexpected_keys (sanitised names); `r2_read` reads `$r2_payload`
- [x] 2.4 Alias check: isolated values added on opt-in; `r2_broad_copy_differs` warning
- [x] 2.5 Generic-loop R2 skip kept (comment: permanent)
- [x] 2.6 Delivery: export_pair only (presence checked in 2.3); non-opted always `withheld`; `r2_broad_copies=<present|partial|absent>` on Tier-B notice
- [x] 2.7 Rewrite r2-account-tokens input description and "WITHHELD by default" header comment

## Phase 3: DOPPLER_TOKEN_TF withhold (`feat(infra-credentials): …`, #13626)

- [x] 3.1 Input `doppler-token-tf` (default "false") -> `DOPPLER_TOKEN_TF_OPT_IN`; `doppler_token_tf_input_invalid`
- [x] 3.2 Pre-split `export_pair DOPPLER_TOKEN_TF <stand-in>`; comment why non-empty
- [x] 3.3 Narrow arm: opt-in -> `doppler_token_tf_deploy_channel_arm`; notice `doppler_token_tf=withheld`
- [x] 3.4 Legacy arm: opt-in -> `doppler_token_tf_legacy_arm`
- [x] 3.5 Tier-B: generic skip by `${k^^}`; `doppler_token_tf_aliased`; `doppler_token_tf_absent` checked BEFORE the generic loop; delivered / withheld / absent; notice field
- [x] 3.6 Record `exported=` drops by 1 (runbook)
- [x] 3.7 Add `doppler-token-tf: true` to the 34 jobs (13 workflow files); drift job gets `${{ matrix.directory == 'apps/web-platform/infra' }}`; re-measure apply-web-platform-infra.yml vs 490,000 bytes
- [x] 3.8 Mandatory named stand-in refusal in all five env-first readers (a sixth, the `inngest-provision-rehearsal.yml` teardown `run:` body, was added in review) (web-probes verifier FETCH_RC=92, inngest-key-rotate.sh, key-rotate.sh, mint-origin-ca-cert.sh, web-host-escrow-preflight.sh), one test row each
- [x] 3.9 Update exact-`with:` suites (web-host-escrow-diagnose S5/m4a, bastion-host-replace, cf-lb-overlay-gate) and any other suite the full battery reds on

## Phase 4: R2 jobs name the secret (`feat(infra): …`)

- [x] 4.1 apply-web-platform-infra.yml::apply and apply-deploy-pipeline-fix.yml::apply: `doppler-token-r2-account-tokens: ${{ secrets.DOPPLER_TOKEN_R2_ACCOUNT_TOKENS }}`
- [x] 4.2 scheduled-terraform-drift.yml::drift-check: web-leg expression

## Phase 5: Other readers of the old copies

- [x] 5.1 `scripts/lib/doppler-read.sh tfapply`: outermost `doppler run -p soleur-r2-account-tokens -c prd`; header comment; layer-order row in doppler-read.test.sh
- [x] 5.2 `scripts/followthroughs/r2-soleur-token-expiry-13505.sh` re-mint text + its test strings
- [x] 5.3 `variables.tf` comments/descriptions/error_message only (DELIVERY, REACH, ONE VALUE TWO NAMES; doppler_token_tf opt-in); `terraform fmt -check`; diff is comment/description lines only

## Phase 6: Records (`docs(infra): …`)

- [x] 6.1 Runbook infra-credential-tiers-8209.md: tiers section; §R2 (input, states, refusals, symptom map, adding a job, residuals); new §DOPPLER_TOKEN_TF withheld by default; R2-O1+O2 pre-merge with exact names (no `<SECRET>`/`<ENV>` left); R2-O3 sha256 check; R2-O4 preconditions
- [x] 6.2 ADR-241: reach-sentence pointer (content anchor), D9 / 2026-10-23 / #9294 PR-2 forward pointers, new 2026-12-08 amendment with the exact reach (two-hop route via DOPPLER_TOKEN_TF after R2-O4; holders outside the loader; post-R2-O4 alias residual)
- [x] 6.3 model.c4: rewrite Tier-B edge; add R2 read edge; run c4-code-syntax, c4-render, c4-count-parity
- [x] 6.4 encryption-posture-ledger.json stores 15-17 (and 6 wording); run its lint

## Phase 7: Verification

- [x] 7.1 Loader suite green; MIN_ASSERTIONS = measured
- [x] 7.2 Census green; CENSUS_ROWS=60; MUTANT_FLOOR / FLOOR = measured
- [ ] 7.3 `bash scripts/test-all.sh` green; workflow-file-size test green
- [x] 7.4 AC-P3 / AC-P4 greps

## Pre-merge (ship; each owner act needs a typed go naming the exact command)

- [ ] P.1 Rebase, re-measure floors and byte size, put measured values in the PR body
- [ ] P.2 PR body: Closes #13626, Ref #13623 (never Closes), Ref #13199, sequencing, #13790
- [ ] P.3 Owner: R2-O1+O2 (mint `gha-r2-account-tokens`, prove read, store `DOPPLER_TOKEN_R2_ACCOUNT_TOKENS` in `infra-privileged`)
- [x] P.4 Owner: R2-O3 (copy both names)
- [x] P.4b Runbook R2-O1+O2 row: hardened pipe (`dp.st.` guard, throwaway HOME, stderr discarded) + orphan-token recovery; R2-O4 preconditions gain the names-only R2-value alias sweep
- [ ] P.4c PR body: hand-check table for the 13 not-needs jobs; stays draft until P.5 passes
- [ ] P.5 The runbook's five exit-code checks (§"The merging session's checks, before PR-B merges": secret listed, exactly one read token, exactly the two names besides the loader's exact Doppler metadata names, exact-byte `equal` per R2 name read raw and computed so a stored reference reads `reference` (not `doppler-read.sh hash`, which strips trailing newlines), `dtf-aliases: none`), run as `r2_premerge_checks && gh pr merge 13788 --squash` in one step; the function prints `pre-merge checks: PASS` or `HALT` and returns 1 on `HALT`, so the chained merge cannot run; terminal halt on `HALT`
- [ ] P.6 Stop at ready-for-merge; name `gh pr merge 13788 --squash` (owner's typed go; never auto-merge)

## Post-merge

- [ ] M.1 Push-apply green, plan 0/0/0, notice fields delivered/delivered/present, checked order-independently:
  ```bash
  SHA=$(gh pr view 13788 --repo jikig-ai/soleur --json mergeCommit -q .mergeCommit.oid)
  RUN=$(gh run list --repo jikig-ai/soleur --workflow apply-web-platform-infra.yml --commit "$SHA" --event push --json databaseId -q '.[0].databaseId')
  JID=$(gh run view "$RUN" --repo jikig-ai/soleur --json jobs -q '.jobs[]|select(.name=="apply")|.databaseId')
  [ "$(gh api repos/jikig-ai/soleur/actions/jobs/$JID --jq .conclusion)" = success ] && echo apply-green || echo apply-NOT-green
  diff <(gh api repos/jikig-ai/soleur/check-runs/$JID/annotations --jq '.[]|select(.title=="infra-privileged")|.message|select(startswith("source="))' \
           | grep -oE '(r2_account_tokens|r2_broad_copies|doppler_token_tf)=[a-z]+' | sort) \
       <(printf '%s\n' doppler_token_tf=delivered r2_account_tokens=delivered r2_broad_copies=present) && echo notice-ok
  L=$(gh run view --repo jikig-ai/soleur --job "$JID" --log)
  grep -qE 'No changes\.|Plan: (0 to import, )?0 to add, 0 to change, 0 to destroy' <<<"$L" \
    && ! grep -E 'Plan: .*[0-9]+ to add' <<<"$L" | grep -vqE 'Plan: (0 to import, )?0 to add, 0 to change, 0 to destroy' \
    && echo plan-000 || echo plan-NOT-000
  ```
- [ ] M.2 Owner typed go: `gh workflow run scheduled-terraform-drift.yml --ref main`, watched; web leg (`drift-check (apps/web-platform/infra)`) delivered, other legs withheld, each leg's job id and notice read with the anchored query (runbook §R2 account tokens, "Reading the loader's notice")
- [ ] M.3 `apply-github-infra.yml::apply`'s first run after the merge passes the runbook criterion with `doppler_token_tf=withheld`, read from its annotations with the anchored query (runbook §R2 account tokens, "Reading the loader's notice"), never from a bare log grep: `r=$(first_run apply-github-infra.yml apply) && check_job "${r#* }" withheld` (helpers in runbook §"First post-merge run checks (#13626)")
- [ ] M.4 #13626 closed; #13623 open with a comment naming R2-O4
- [ ] M.5 #13199 comment + PR body name #13790 and #13696 as reach residuals; owner rules gate vs accepted risk (decision-challenges row)
- [ ] M.6 Each multi-apply OPTED-IN owner job (runbook §"First post-merge run checks (#13626)", group (b): host replaces, LUKS jobs, key rotations) prints `PASS` from that section's loop with `delivered`: first run after the merge in which the job ran (a refused loader counts, as a FAIL) concluded success with no failed step (this is what catches a Doppler 401 from Terraform), its `infra-privileged` notice carries `doppler_token_tf=delivered`, and no annotation or `##[error]` line shows `credential_absent`, `no_provider_token`, a `doppler_token_tf_*` verdict or the stand-in text; the loop's `group (b):` summary line reads `FAIL=0 WAITING=0`
- [ ] M.7 Follow-through issue listing group (a) of the same section (the 13 WITHHELD jobs, rarely-run ones first); each closes when that loop prints `PASS` with `withheld` under the same criterion, and the issue closes when the `group (a):` summary line reads `FAIL=0 WAITING=0`. "Passes its credential step" is not a criterion: a withheld job always passes the loader step
