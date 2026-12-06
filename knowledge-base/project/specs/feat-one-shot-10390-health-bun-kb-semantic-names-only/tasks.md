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
- 1.1 RED: in plugins/soleur/test/main-health-monitor-workflow.test.sh add the shell PyYAML pre-check, the MHM_CI_WORKFLOW seam, install_profile (step -> job -> workflow working-directory; non-first `npm ci` -> UNPARSEABLE; non-mapping doc -> zero jobs), the (PAR) row, floors (>=5 pairs, >=3 with installs), Guard 1 mutation rows 1-8 on deep copies, H2/H3. Run it; it must FAIL naming test-bun.
- 1.2 GREEN: main-health-monitor.yml test-bun - block-form cache-dependency-path (both lockfiles) + `Install kb-semantic dependencies` step (working-directory plugins/soleur/lib/kb-semantic, `npm ci --ignore-scripts`, no timeout-minutes); header comment.
- 1.3 Set MIN_ASSERTIONS to the measured count; add ci.yml to AFFECTED_PLUGINS_SOLEUR_TEST_MAIN_HEALTH_MONITOR_WORKFLOW_TEST_SH_PATHS.
- 1.4 One-off proofs: MHM_WORKFLOW pointed at `git show 7ce06e96fb:.github/workflows/main-health-monitor.yml` exits non-zero with (PAR) FAIL; H1 (stubbed parity function -> survivors -> red).

## Phase 2 - Part B suites (RED)
- 2.1 scripts/check-deploy-channel-absent-prd-terraform.test.sh: stub doppler (modes refuse/leak/behaviour-change), names built from fixture stems, Guard 2 rows 1-10 + H1-H3.
- 2.2 plugins/soleur/test/deploy-channel-absent-check.test.sh: Guard 3 rows 1, 2, 2b, 3-6 over the parsed drift workflow + check script text.
- 2.3 scripts/followthroughs/deploy-channel-first-run-log-13587.test.sh: stub gh, real log column shape with synthesized content, Guard 4 rows 1-6 + must-PASS.
- 2.4 Run all three; they must fail.

## Phase 3 - Part B implementation (GREEN)
- 3.1 scripts/check-deploy-channel-absent-prd-terraform.sh: sweep-followthroughs awk stem parse, one doppler|jq pipeline into a mktemp file with PIPESTATUS, family match, `emit` printer only, `--vocabulary`, EXIT trap only when no verdict, unset DOPPLER_TOKEN, exit 0/1/2.
- 3.2 scheduled-terraform-drift.yml job deploy-channel-absent-check (main-gated, no environment, header with RETIREMENT line + #10430 gap): checkout, pinned Doppler CLI byte-identical to sole-copy, probe (only DOPPLER_TOKEN binding), finding filer (p1, fail-closed dedupe, rotate note), could-not-perform filer (complement), clear step (`always() && verdict == 'clean'`; closes could-not-read only, comments on finding), final gate.
- 3.3 scripts/followthroughs/deploy-channel-first-run-log-13587.sh: exit 0/2/3/5, step-scoped every-line allowlist from `--vocabulary`, line+length-only reporting, header credential posture (secrets=GH_TOKEN) and RETIREMENT line.
- 3.4 Registration: two run_suite lines; AFFECTED_*_PATHS for both new Part B suites; `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write`.
- 3.5 tests/scripts/trio-baseline.tsv PRODUCTION CONSUMER header names the new script.
- 3.6 Runbooks: cloudflare-service-token-rotation.md (check + removal procedure); infra-credential-tiers-8209.md Group 3 row.

## Phase 4 - Cross-guard sweep
- 4.1 Plan Phase 5 list (census suites, drift-workflow suites, alarm-issue-filing-guard, whole-tree workflow lints, orphan/weight lints, c4-count-parity, apt retry, actionlint).

## Phase 5 - Ship / post-merge
- 5.1 Comment on #10430; PR body `Closes #12990`, `Closes #13587`, `Ref #10390`.
- 5.2 After merge: file the follow-through tracker (unfenced column-0 directive, earliest=<merge time>, secrets=GH_TOKEN, leak response in body).
- 5.3 Next monitor run reports bun=success, else reopen #12990; first drift run verdict clean or its issue triaged.
