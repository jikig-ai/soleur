---
feature: health-monitor bun kb-semantic parity + names-only deploy-channel absence check
issue: "#12990, #13587 (Ref #10390)"
pr: "#13619"
branch: feat-one-shot-10390-health-bun-kb-semantic-names-only
plan: knowledge-base/project/plans/2026-12-06-fix-health-bun-kb-semantic-parity-and-deploy-channel-names-only-check-plan.md
lane: cross-domain
status: ready-for-work
---

# Tasks: #12990 + #13587

Plan: knowledge-base/project/plans/2026-12-06-fix-health-bun-kb-semantic-parity-and-deploy-channel-names-only-check-plan.md
Rulings: decision-challenges.md (F1-F8, CPO sign-off, plan review). Never print a secret value; names-only Doppler patterns only.

## Phase 1 - Part A (own leading commits, cherry-pickable)
- 1.1 RED: in plugins/soleur/test/main-health-monitor-workflow.test.sh add the shell PyYAML pre-check, the MHM_CI_WORKFLOW seam, install_profile (step -> job -> workflow working-directory; non-first `npm ci` and any bun/pnpm/yarn install -> UNPARSEABLE; non-mapping doc -> zero jobs), one verdict function returning violation kinds, the (PAR) row, floors (>=5 pairs, >=3 with installs), Guard 1 mutation rows 1-8 + 8b on deep copies (each asserting its kind), H2/H3. Run it; it must FAIL naming test-bun.
- 1.2 GREEN: main-health-monitor.yml test-bun - block-form cache-dependency-path (both lockfiles) + `Install kb-semantic dependencies` step (working-directory plugins/soleur/lib/kb-semantic, `npm ci --ignore-scripts`, no timeout-minutes); header comment.
- 1.3 Set MIN_ASSERTIONS to the measured count; add ci.yml to AFFECTED_PLUGINS_SOLEUR_TEST_MAIN_HEALTH_MONITOR_WORKFLOW_TEST_SH_PATHS.
- 1.4 One-off proofs: MHM_WORKFLOW pointed at `git show 7ce06e96fb:.github/workflows/main-health-monitor.yml` exits non-zero with (PAR) FAIL; H1 (stubbed parity function -> survivors -> red).

## Phase 2 - Part B suites (RED)
- 2.1 scripts/check-deploy-channel-absent-prd-terraform.test.sh: stub doppler accepting EXACTLY `secrets --only-names --json -p soleur -c prd_terraform` (refusal log asserted empty on pristine rows; modes refuse/behaviour-change), names built from fixture stems, Guard 2 rows 1-10 incl. 9b (kill mid-run) and 9c (behavioural closed vocabulary), reason-slug assertions, H1-H3.
- 2.2 plugins/soleur/test/deploy-channel-absent-check.test.sh: Guard 3 rows 1 (on: keys == {workflow_dispatch}), 2, 2b-2e, 3-7 over the parsed drift workflow + check script text; must-PASS control locating the single token binding.
- 2.3 scripts/followthroughs/deploy-channel-first-run-log-13587.test.sh: stub gh, real per-step log shape (timestamps, BOM, ##[group]Run, echoed source, masked env) with synthesized content, Guard 4 rows 1, 1b, 2, 3, 3b-3d, 4-6, a row floor + must-PASS.
- 2.4 Run all three; they must fail.

## Phase 3 - Part B implementation (GREEN)
- 3.1 scripts/check-deploy-channel-absent-prd-terraform.sh: `set +x; unset BASH_ENV ENV SHELLOPTS`, throwaway HOME/DOPPLER_CONFIG_DIR under RUNNER_TEMP, version check off, no --token/login/configure; sweep-followthroughs awk stem parse; one doppler|jq pipeline into `mktemp -p $RUNNER_TEMP` with PIPESTATUS (124/137 -> listing_failed); family match; `emit` the only printer and GITHUB_OUTPUT writer; `--vocabulary`; EXIT trap (verdict only if none) + TERM/INT trap removing the key file; unset DOPPLER_TOKEN; exit 0/1/2.
- 3.2 scheduled-terraform-drift.yml job deploy-channel-absent-check (main-gated, no environment, header with RETIREMENT line + #10430 gap): checkout, pinned Doppler CLI byte-identical to sole-copy, probe (only DOPPLER_TOKEN binding), outputs passed to filers via env:, finding filer (p1, fail-closed dedupe, rotate note), could-not-perform filer (complement), clear step (`always() && verdict == 'clean'`; closes could-not-read only, comments on finding), notify-ops-email on filer/clear failure, final gate. Header states the ADR-241 branch-dispatch exposure.
- 3.3 scripts/followthroughs/deploy-channel-first-run-log-13587.sh: first statement `exec 2>/dev/null`; run list `--branch main --event workflow_dispatch --status completed --created >=EARLIEST --limit 200`; per-step logs endpoint (13122 precedent); CR/BOM/timestamp strip; every-line allowlist from `--vocabulary` + runner preamble + `##[debug]` shape; every completed run checked, PASS after >=2 clean; exit 0/2/3/5; reports `run <id> line <n>` only; header credential posture (secrets=GH_TOKEN) and RETIREMENT line.
- 3.4 Registration: two run_suite lines; AFFECTED_*_PATHS for both new Part B suites; `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write`.
- 3.5 tests/scripts/trio-baseline.tsv PRODUCTION CONSUMER header names the new script.
- 3.6 Runbooks: cloudflare-service-token-rotation.md (check + removal procedure); infra-credential-tiers-8209.md Group 3 row.

## Phase 4 - Cross-guard sweep
- 4.1 Plan Phase 5 list (census suites, drift-workflow suites, alarm-issue-filing-guard, whole-tree workflow lints, orphan/weight lints, c4-count-parity, apt retry, actionlint).
- 4.2 Re-measure the diff; if it passes 800 lines, split Part A into its own PR (CTO plan-review ruling (b)).

## Phase 5 - Ship / post-merge
- 5.1 Comment on #10430 (ask for needs.deploy-channel-absent-check.result like orphan-sweeps-checkin); PR body `Closes #13587`, `Ref #12990`, `Ref #10390`; post-merge, confirm the monitor closed #12990 on its next green run.
- 5.2 After merge: file the follow-through tracker (labels follow-through + action-required; unfenced column-0 directive, earliest=<merge time>, secrets=GH_TOKEN; leak response in body: owner acts, logs deleted within 24 h, rotation, soleur:incident).
- 5.3 Next monitor run reports bun=success, else reopen #12990; first drift run verdict clean or its issue triaged.
