---
title: "fix: health-monitor test-bun kb-semantic install + ci.yml parity guard; names-only deploy-channel absence check"
date: 2026-12-06
slug: fix-health-bun-kb-semantic-parity-and-deploy-channel-names-only-check
branch: feat-one-shot-10390-health-bun-kb-semantic-names-only
issue: 12990
closes: []  # split ruling: Part A (this branch) closes nothing; #13587 is closed by the Part B PR
type: bug
priority: p1
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# fix: health-monitor test-bun kb-semantic install + ci.yml parity guard; names-only deploy-channel absence check

## Enhancement Summary

**Deepened on:** 2026-12-06
**Sections enhanced:** 9 (Part A step 1, Part B steps 2, 3, 6-9, User-Brand Impact, Observability, Task Design, Guard Contract,
Acceptance Criteria, Dependencies & Risks)
**Agents used:** security-sentinel, test-design-reviewer, user-impact-reviewer, observability-coverage-reviewer, a verify-the-negative +
self-audit sweep, a learnings/precedent researcher, and the CTO agent for six contested rulings (D1-D6 in `decision-challenges.md`).
Gates 4.6 (User-Brand Impact), 4.7 (Observability), 4.8 (PAT), 4.11 (Guard Contract lint), 4.12 (Scope Check), 4.13 (Task Design)
pass; 4.5/4.55/4.9/4.10 do not fire (no network-outage hypothesis, no downtime operation, no UI, no new store or connection class).

### Key Improvements

1. The follow-through probe reads the probe step through the per-step logs endpoint (`UNKNOWN STEP` makes the `gh run view --log`
   step column unreliable on aged jobs), checks every completed run and needs 2 clean ones, silences its own stderr (the sweeper
   posts stderr publicly), and prints `run <id> line <n>` only.
2. The check script runs the CLI in a throwaway `HOME`/config dir, never with `--token`, with traps that delete the key file; the
   job passes outputs to filers through `env:` and emails through the existing `notify-ops-email` action when a filer fails.
3. Guard 3 gains rows for `GITHUB_ENV`/step-summary/artifact/cache/xtrace-shell routes, `--token`/login, `${{ }}` in `run:`, and the
   email trigger; Guard 2 gains exact-argv stub matching, reason-slug assertions, a kill-mid-run row and a behavioural
   closed-vocabulary row; Guard 1 asserts violation kinds and exact resolved site sets.
4. The leak response names its actor (the owner) and a 24 h log-deletion target; the plan states the branch-dispatch exposure is
   ADR-241's existing one, not a property Guard 3 provides.

### New Considerations Discovered

- The sweeper folds probe stderr into a PUBLIC comment (`scripts/sweep-followthroughs.sh`, `tail -c 4000`), so the probe itself was
  a leak path.
- Drift runs are `workflow_dispatch` (Inngest), so the precedent's `--event schedule` run filter would match nothing.
- Liveness when Inngest stops dispatching is already covered by the `scheduled-terraform-drift` Sentry monitor; a skipped job inside
  a healthy run is not, and stays with #10430.
- Estimated diff is now ~800 lines; re-measure at work and split per CTO plan-review ruling (b) if it passes 800.

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

Two items from Epic #10390 in one PR. First, the Main Health Monitor's bun leg is red on main because it does not
install the kb-semantic engine's dependencies the way ci.yml's bun job does; the fix mirrors the install and adds a
guard so the monitor's per-leg installs cannot drift from ci.yml again (#12990). Second, a check outside pull_request
that lists only the names in the Terraform credential config and fails if a deploy-channel variable reappears there
(#13587).

## Research Insights

### Premise Validation (Phase 0.6)

- #12990 OPEN ("CI: main branch tests failing"), no closing PR. Latest tracker comments (2026-12-05T18:50Z, 2026-12-06T00:58Z,
  06:32Z) show `bun=failure` with every other leg green since `infra=success` returned. Run 47615732125's log (`gh run view
  --log-failed`) has exactly one `(fail)` line: `kb-semantic: embedder, MODEL_MANIFEST & Guard 2 > AT4: live
  @huggingface/transformers zero-egress spy + sentinel $HOME zero-touch`. Held.
- Root cause held against `origin/main` (`7ce06e96fb`): `.github/workflows/main-health-monitor.yml` job `test-bun` (anchor:
  `# LEG: bun-side suites — mirrors ci.yml's test-bun toolchain.`) has one install step (`Install root dependencies`) and
  `cache-dependency-path: package-lock.json`; `.github/workflows/ci.yml` job `test-bun` has `Install kb-semantic dependencies`
  (`working-directory: plugins/soleur/lib/kb-semantic`, `npm ci --ignore-scripts`) and a block-scalar cache path listing
  `plugins/soleur/lib/kb-semantic/package-lock.json`. `plugins/soleur/test/kb-semantic.test.ts` AT4 computes `isCiEnv` from
  `CI`/`GITHUB_ACTIONS` and only skips when transformers is unresolvable AND not CI; its probe exits 5 on
  `ERR_MODULE_NOT_FOUND`. The probe uses a synthetic model dir, so module presence is the only missing input.
- History (review addendum 2026-12-06: the first red monitor run, 46774974157 at 2026-12-02 00:14Z, failed on an unrelated
  `stale-file save guard (#11168)` test and predates #13281 reaching main; the kb-semantic cause below applies from the AT4
  failures onward, and run 47615732125 shows the one AT4 case on two `(fail)` lines): the ci.yml step arrived with #13281 (2026-12-02, kb-semantic Stage 1); AT4 became CI-strict with #13450 (#13363,
  2026-12-03). The monitor was never updated, which is the drift class the new guard closes. Only ci.yml and the monitor run the
  bun group (`grep -n "TEST_GROUP: bun\|test-all.sh bun" .github/workflows/*.yml`).
- #13587 OPEN, no closing PR. #13461 CLOSED by PR #13586 (`55dadd7d32`), which added
  `apps/web-platform/infra/tests/pr-plan-inert.tfvars` (four names: the trio plus `webhook_deploy_secret_next`). CTO ruling F6 lives
  in the ARCHIVED spec: `knowledge-base/project/specs/archive/20261205-233844-feat-one-shot-11927-13461-dev-key-skip-redeploy-plan-placeholders/decision-challenges.md`
  (the brief's unarchived path no longer exists).
- Collision pre-check (`collision-precheck.sh 12990` and `13587`): no open PR names either issue; the only hits are three
  `test-all.sh` processes owned by the unrelated `feat-one-shot-12867-host-edit-pr-b` worktree. Not a duplicate.
- Measured 2026-12-06 (read-only, names only): `doppler secrets --only-names --json -p soleur -c prd_terraform | jq -r 'keys[]'` returns
  196 names; zero match the deploy-channel family, and zero contain any stem as a substring. The output shape is `{"NAME":{}}`. So
  the new check is green on its first run, and the match rule produces no false positive today.

### Property List (Phase 0.6b)

- P1. The scheduled health monitor's bun leg runs the bun suites with the same installed dependencies as ci.yml's bun job, so a
  suite that is green in ci.yml is not red on the monitor for a missing module.
- P2. A future install step added to a ci.yml job that the monitor mirrors cannot land without the monitor carrying it too (the
  drift is caught pre-merge, not by a red scheduled run).
- P3. A deploy-channel credential name planted into `soleur/prd_terraform` is detected within one drift cycle (twice daily) and
  reaches a human through an issue, without the PR plan's old "No value for required variable" signal.
- P4. The detector never exposes a secret value (log, argv, xtrace, issue body), even if one flag is dropped by a later edit.
- P5. The key-rotation runbook for the trio names the check.

### Cut List (Phase 0.6b)

- A new "health-monitor parity" test file -> P2 -> covered by extending `plugins/soleur/test/main-health-monitor-workflow.test.sh`, the
  monitor's existing static-guard suite (one row, not a file).
- A new workflow file for the names-only check -> P3 -> covered by a job in the existing Inngest-dispatched
  `scheduled-terraform-drift.yml` (no new dispatch path or cron).
- Literal stems in the workflow or script -> P3 -> covered by the census-pinned `@stems` record (precedent: `scripts/sweep-followthroughs.sh`,
  CTO D-1); literals would also redden the #9294 census in a one-PR delivery.
- A new email path and a Sentry check-in for the new job -> P3 -> covered by the issue channel; the check-in gap is the open #10430's
  scope (commented, not built).
- Widening the parity row to apt, likec4 and `npm install -g` -> P2 -> already pinned by `.github/scripts/test/test-apt-install-retry.sh`,
  `apps/web-platform/test/c4-likec4-version-pin.test.ts` and `apps/web-platform/test/adhoc-npm-install-pin-table.test.ts`.

### Relevant files (repo research)

- `plugins/soleur/test/main-health-monitor-workflow.test.sh`: python heredoc over a whole-line-comment-stripped copy; `LEG_JOBS`
  constant (six legs); `MHM_WORKFLOW` seam (only consumer is the file itself); `MIN_ASSERTIONS=158`, measured run 2026-12-06:
  `anti-vacuity: 158 assertions ran (floor 158)`, `159 passed, 0 failed`. Zero references to ci.yml today.
- No test anywhere compares monitor legs to ci.yml jobs (searched `scripts/`, `tests/`, `.github/`, `plugins/soleur/test/`,
  `apps/web-platform/test/`). Adjacent guards: `scripts/lint-workflow-install-sites.sh` clause 2 (every install step over a lockfile
  dir runs `npm ci --ignore-scripts`, per site, not parity), `plugins/soleur/test/required-checks-canonical-parity.test.sh` (gitleaks pin parity).
- Per-job install-site census (PyYAML, 2026-12-06): pairs present in both files = test-webplat, test-webplat-mutations, test-bun,
  test-scripts, test-scripts-heavy (test-infra has no ci.yml twin); legs with an `npm ci` = test-webplat, test-webplat-mutations,
  test-bun. After the fix every pair agrees.
- `scripts/lib/test-affected-paths.sh` `AFFECTED_PLUGINS_SOLEUR_TEST_MAIN_HEALTH_MONITOR_WORKFLOW_TEST_SH_PATHS` lacks
  `.github/workflows/ci.yml`; without it a ci.yml-only change never runs the guard locally.
- `.github/workflows/scheduled-terraform-drift.yml`: `on: workflow_dispatch` only (Inngest `cron-terraform-drift.ts`, 06:00/18:00 UTC);
  job `sole-copy-protection-check` is the shape to mirror (main-only `if:`, pinned Doppler CLI 3.75.3 + sha256, `secrets.DOPPLER_TOKEN`
  with no `environment:`, verdict output + EXIT-trap, exact-title-deduped `infra-drift` filers, clear-on-clean step that closes only
  issues authored by `github-actions`, a final fail gate; header discloses "no Sentry check-in covers this job (tracked: #10430)").
- Tests that read the drift workflow: job-scoped and unaffected by a new job (`terraform-drift-step-order`, `terraform-drift-sentry-leg`,
  `heartbeat-reconcile-issue-step`, `sole-copy-drift-check`); whole-file first-match walkers where a step-id collision matters
  (`terraform-drift-tunnel-zone-authority` keys on `tunnel_zone`, `token-drift-workflow-causes` keys on token-drift step ids); no
  test enumerates the job list; `c4-count-parity` C1/C5 move only with a new `sentry-heartbeat` file or slug (none added).
- Census facts (`tests/scripts/test-trio-baseline-census.sh`): keys come only from literal family matches in non-exempt files
  (whole-line comments dropped unless they carry a `$` expansion); nothing under `.github/` is exempt; `--only-names` is not a read
  shape; a new script with no literal stem that reads `@stems` at runtime adds no key. Tier-B census
  (`tests/scripts/test-infra-privileged-tier-census.sh`): a job binding bare `secrets.DOPPLER_TOKEN` and running only
  `doppler secrets --only-names` trips no row (G1g matches only `doppler secrets get`).
- Suite registration: `scripts/*.test.sh` is NOT auto-globbed (`bash scripts/test-all.sh --print-suite-globs` lists no `scripts/*.test.sh`);
  a new one needs a `run_suite "scripts/<name>" bash scripts/<name>.test.sh` line (precedent `scripts/check-cloudflare-token-drift`),
  a weight row (`scripts/test-all-corpus-weight-budget.test.sh` reds a registration with none; remedy
  `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write`), and an `--incremental --write` shard-legs regen.
- Doppler identity: learning `2026-03-29-doppler-service-token-config-scope-mismatch.md` (#7234 correction, ADR-168): a config-scoped
  token given a mismatched `-c` ERRORS on `doppler secrets`, so explicit `-p soleur -c prd_terraform` is the identity control.
- Runbooks: `knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md` (trio rotation; Key Details already
  says the legacy `soleur/prd_terraform` copies "must not be recreated by rotation tooling"); `infra-credential-tiers-8209.md` Group 3
  table (one row per drift-workflow job; the sole-copy row is the model).

### Institutional learnings applied

- `2026-12-03-i-copied-the-runners-hit-step-and-called-it-parity.md`: parity must compare the whole verdict input, with negative
  rows per arm and a raised assertion floor; a floor left at the old count lets deleted rows hide.
- `2026-07-27-a-check-that-cannot-report-is-indistinguishable-from-one-that-passed.md` and
  `2026-09-07-my-instruments-reported-green-while-measuring-nothing.md`: every guard needs a control row and must be driven RED
  before it is trusted.
- `2026-12-04-widening-a-guard-to-root-scope-made-its-comment-stripper-the-new-blind-spot.md`: ci.yml comments mention `npm ci`
  (for example `` `npm ci` DELETES node_modules ``), so the parity row parses YAML structure, not text.
- `2026-11-29-the-mutant-text-that-proved-my-fix-was-itself-a-credential-read-to-the-census.md`: test text is input to every
  whole-tree guard; the new suite's stub and fixtures must not spell a stem, and the trio census must be re-run on each fix commit.
- `2026-10-19-doppler-branch-config-does-not-inherit-new-keys-and-my-fix-trusted-prose-on-both-sides.md`: a names-only listing is
  the accepted measurement for presence questions (used above).
- `2026-11-20-a-detector-step-whose-failure-keys-on-the-wrong-output-reports-ok.md`: every reporter (filer, clear, gate) must key
  on the verdict output, and an absent verdict must not read as clean.

### CLAUDE.md / AGENTS.md conventions in play

`hr-observability-as-plan-quality-gate`, `hr-no-ssh-fallback-in-runbooks`, `hr-menu-option-ack-not-prod-write-auth` (removing a
planted name is a production write and stays owner-authorized), `cq-test-fixtures-synthesized-only`, `wg-use-closes-n-in-pr-body-not-title-to`,
`hr-technical-fork-is-not-an-operator-question` (all forks ruled by the CTO agent; see `decision-challenges.md`).

### Functional overlap (Phase 1.5b)

`soleur:engineering:discovery:functional-discovery` (report-only, nothing installed): no community skill or agent covers either
piece; the nearest (generic GitHub Actions templates, a Doppler secrets manager, a secret-value scanner) solve different problems.
Build in-house. Community discovery (Phase 1.5): no uncovered stack (shell, Python, YAML, TypeScript only).

## Research Reconciliation — Spec vs. Codebase

| Brief / issue claim | Reality | Plan response |
|---|---|---|
| CTO ruling F6 is in `knowledge-base/project/specs/feat-one-shot-11927-13461-.../decision-challenges.md` | The spec was archived to `specs/archive/20261205-233844-feat-one-shot-11927-13461-dev-key-skip-redeploy-plan-placeholders/` | Cite the archived path everywhere. |
| "the three deploy-channel Terraform variables" | `pr-plan-inert.tfvars` pins four names: the three required ones plus `webhook_deploy_secret_next` (default `""`), and `pr-plan-inert-tfvars.test.sh` row 2 pins them equal to the stems plus the `_next` partner | Match the census FAMILY (`^(TF_VAR_)?(STEM)(_[A-Za-z0-9]+)*$`), which covers all four and any later suffix. |
| "e.g. the scheduled drift workflow" (issue) | `scheduled-terraform-drift.yml` is not a GHA `schedule:`; it is `workflow_dispatch` fired by the Inngest cron twice daily | Same host; the property "outside pull_request" holds (`on:` carries only `workflow_dispatch`), and a Guard 3 row pins it. |
| "the key-rotation runbook or the drift runbook names the check" | `key-rotation.md` does not cover the trio; the trio's rotation runbook is `cloudflare-service-token-rotation.md`; the per-job reader table is `infra-credential-tiers-8209.md` | Edit those two (CTO F5). |
| Orchestrator: "look for an existing ci.yml <-> main-health-monitor parity test first and extend it" | None exists (repo research searched five trees) | Extend the monitor's own static-guard suite with one row (CTO F1) rather than a new file. |

## Proposed Solution

### Part A — #12990 (health-monitor bun leg)

1. **Guard first (RED).** Add a `(PAR)` row to `plugins/soleur/test/main-health-monitor-workflow.test.sh`:
   - New seam `MHM_CI_WORKFLOW` (default `<repo>/.github/workflows/ci.yml`), passed to the python block as a fifth argv.
   - PyYAML checked UP FRONT in the shell, before the python heredoc runs (`python3 -c 'import yaml'` or a named FAIL + exit, the
     `plugins/soleur/test/ci-concurrency-key.test.sh` shape) - inside the heredoc a failed import collapses into the suite's bare
     `exit 1` (plan review, Kieran 10). Parse both files with `yaml.safe_load` (structure, not text: comments in ci.yml say
     `` `npm ci` `` in prose, and step key order varies). A document that is not a mapping, or has no `jobs` mapping, is read as
     ZERO jobs, so it trips the pair floor through `bad()` instead of crashing the block (Kieran 6).
   - A pure function `install_profile(doc, job)` returns `(sites, cache)`: `sites` = the effective working directory of every step
     whose `run:` invokes `npm ci` as a command, resolved step `working-directory` -> job `defaults.run.working-directory` ->
     workflow `defaults.run.working-directory` -> `.` (Kieran 7); `cache` = the set of non-empty lines of every
     `with.cache-dependency-path` (scalar or block). A `run:` whose `npm ci` is not the first command of the script (a `cd <dir> &&`
     prefix, a subshell, a variable directory) - and any `bun install`, `pnpm install` or `yarn install` in a paired ci.yml job
     (CTO deepen ruling 6; `setup-*` actions stay out of scope, they are SHA-pinned toolchain, not dependency sets) - is returned
     as an explicit `UNPARSEABLE:<step name>` member, which can never be in
     the monitor's set, so it reds rather than vanishes. No `cd` parser: no workflow uses that shape today, and `UNPARSEABLE` already
     fails closed (plan review, DHH + simplicity F5).
   - For every job in `LEG_JOBS` that also exists in ci.yml: assert `ci.sites <= monitor.sites` and `ci.cache <= monitor.cache`
     (superset allowed: the monitor may install more). One aggregated `ok`/`bad` per sub-property, with the missing members named.
   - Floors, reported through `bad()` rows of their own: pairs compared `>= 5`, pairs whose ci.yml `sites` is non-empty `>= 3`.
   - In-suite mutation rows (Guard 1 matrix below), each applied to a deep copy of the parsed objects, each asserting the edit
     LANDED (the copied profile differs from the pristine one) before asserting the parity function reports `>= 1` violation.
   - Run it against today's monitor: the `(PAR)` row must FAIL naming `test-bun` + `plugins/soleur/lib/kb-semantic` and the
     missing lockfile path. That red output is the proof the guard sees the defect. (The proof against commit `7ce06e96fb` is a
     one-off Phase 2 command, never a `git show` inside the suite - CI checkouts are shallow.)
2. **Fix.** In `.github/workflows/main-health-monitor.yml` job `test-bun`: change `cache-dependency-path` to the block form
   listing `package-lock.json` and `plugins/soleur/lib/kb-semantic/package-lock.json`; add, after `Install root dependencies`, a
   step `Install kb-semantic dependencies` (`working-directory: plugins/soleur/lib/kb-semantic`, `run: npm ci --ignore-scripts`,
   no `timeout-minutes`, because check (6) reads the first step ceiling in the job as the suite's). Byte-mirror ci.yml's step.
   Update the leg's header comment to say the toolchain parity is now pinned by `(PAR)`.
3. **Floors and edges.** Raise `MIN_ASSERTIONS` to the new measured `anti-vacuity: N assertions ran` count (not below it). Add
   `".github/workflows/ci.yml"  # plugins/soleur/test/main-health-monitor-workflow.test.sh:<seam line>` to
   `AFFECTED_PLUGINS_SOLEUR_TEST_MAIN_HEALTH_MONITOR_WORKFLOW_TEST_SH_PATHS` in `scripts/lib/test-affected-paths.sh`.

### Part B — #13587 (names-only absence check)

1. **Suites first (RED).** `scripts/check-deploy-channel-absent-prd-terraform.test.sh` with a stub `doppler` on `PATH` (Guard 2
   matrix), and the job-wiring rows (Guard 3) in `plugins/soleur/test/deploy-channel-absent-check.test.sh`, beside
   `sole-copy-drift-check.test.sh`, which holds the sole-copy job's static rows (plan review, DHH: one kind of test per file). Every name it feeds the stub is BUILT from the stems it reads out of a synthesized TSV fixture at test
   time, so the suite spells no stem (census input, learning 2026-11-29). Fixtures are synthesized
   (`cq-test-fixtures-synthesized-only`); no real config listing is committed.
2. **Script.** `scripts/check-deploy-channel-absent-prd-terraform.sh` (spells no stem; header points at `@stems` as its source and
   names `scripts/sweep-followthroughs.sh` as the other production consumer):
   - Starts `set +x; unset BASH_ENV ENV SHELLOPTS; set -uo pipefail` (never `set -x`); runs the CLI with
     `HOME` and `DOPPLER_CONFIG_DIR` pointed at a `mktemp -d -p "$RUNNER_TEMP"` directory and `DOPPLER_ENABLE_VERSION_CHECK=false`,
     so nothing lands in the runner's real home; the token reaches the CLI only through the `DOPPLER_TOKEN` env var, never `--token`
     argv, and the script never calls `doppler login`/`configure` (deepen: security 6). The key file is `mktemp -p "$RUNNER_TEMP"`,
     removed by the EXIT trap and by a TERM/INT trap; `timeout` exit 124/137 maps to `listing_failed` (deepen: security 7). An EXIT trap publishes `verdict=could-not-read` ONLY when no verdict has been written yet,
     so a normal `exit 1` after `present` keeps its verdict (plan review, spec-flow 4).
   - Stems: parsed with the same awk as `scripts/sweep-followthroughs.sh` `load_trio_set` (`$1 == "@stems"`, whitespace-split - the
     record separates `@stems` from its list with a space, not a tab, so a `cut -f2` parser would read nothing; Kieran 5): exactly
     one record, comma-separated, each `^[A-Z][A-Z0-9_]*$`, no duplicates, `>= 3`; otherwise `could-not-read`
     (reason `stems-unparseable`). The validation regex admits no regex metacharacter, so stems are used in the pattern as they are;
     one comment states that invariant (no separate escaping; plan review, DHH + simplicity F4).
   - Listing (advisor consult, applied): ONE pipeline, so a value never sits in a shell variable a later `set -x` or `echo` could
     expose: `timeout -k 5 60 doppler secrets --only-names --json -p soleur -c prd_terraform 2>/dev/null | jq -er
     'if type == "object" and length > 0 and all(.[]; . == {}) then keys[] else error("not-names-only") end' 2>/dev/null >"$KEYS"`
     into a `mktemp` file, with `PIPESTATUS` read on the very next line (a `$(...)` capture would expose only one status, and the
     two members are what tell `listing_failed` from `not_names_only`; Kieran 4); only the KEY list ever reaches disk or memory. Doppler's and jq's stderr are discarded and replaced by fixed
     slugs. A failed listing, empty output, non-JSON, a non-object, zero names, or ANY member whose value is not exactly `{}` ->
     `could-not-read` with nothing echoed (the `{}` assertion is the runtime catch for a dropped `--only-names` or a CLI behaviour
     change).
   - Match each name case-insensitively and anchored against `^(TF_VAR_)?(<stem>)(_[A-Za-z0-9]+)*$` for every stem.
   - Output (closed vocabulary, nothing else on stdout): one line
     `deploy-channel-absent-check verdict=<clean|present|could-not-read> names_listed=<n> matched=<comma list or ->` plus at most
     one `::error::` or `::notice::` line from a fixed set. When `GITHUB_OUTPUT` is set it writes `verdict=`, `names_listed=`,
     `matched=` (a matched name already satisfied the anchored family pattern, so it is written as is). Exit 0 clean, 1 present,
     2 could-not-read. `--vocabulary` prints the allowlist regexes (one per line) and exits 0: it is the ONE source of the closed
     vocabulary, read by the first-run log probe (step 8) so the two cannot drift (plan review, CTO devex P1).
3. **Job.** New job `deploy-channel-absent-check` in `.github/workflows/scheduled-terraform-drift.yml`, placed after
   `sole-copy-protection-check`, with a header comment in that job's style (what it proves, the F6 lineage, NOTHING CONSUMES THIS
   JOB'S CONCLUSION, the #10430 check-in gap, bounded waits, and a RETIREMENT line: delete the job, both scripts' consumers and
   the runbook rows when the `@stems` record is retired; plan review, CTO devex P2). Steps:
   1. checkout (`persist-credentials: false`, 2 min);
   2. `Install Doppler CLI (pinned)` — byte-identical to the sole-copy job's step (3.75.3 + sha256; the shared step is #10431);
   3. `Check the deploy-channel names stay out of prd_terraform` (`id: probe`, `if: ${{ !cancelled() && steps.doppler_cli.outcome == 'success' }}`,
      2 min), the ONLY step that binds `DOPPLER_TOKEN: ${{ secrets.DOPPLER_TOKEN }}`; runs `bash scripts/check-deploy-channel-absent-prd-terraform.sh`
      and keeps the exit status for the gate (`|| true` is not used; the gate reads the verdict output);
   Every filer/clear step receives `verdict`/`matched` through its `env:` block, never `${{ }}` inside `run:` (script-injection
   shape; deepen: security 8).
   4. finding filer (`if: always() && steps.probe.outputs.verdict == 'present'`): exact-title dedupe among open `infra-drift`
      issues, title `infra: a deploy-channel credential name is back in the Terraform credential config`, labels `infra-drift`,
      `action-required`, `priority/p1-high`; body = matched names, run link, the runbook link, and the sentence that deleting the
      name from `soleur/prd_terraform` is an owner-authorized production write AND that the planted credential must be rotated,
      since its value sat in a branch-reachable config (no value, length, hash or full key list); an existing open issue gets one
      comment per run; a failed dedupe list declines to file and reds the step (fail-closed, the monitor's #1357 shape);
   5. could-not-perform filer: the complement (`always()` and verdict not `clean` and not `present`, so an EMPTY verdict files),
      title `infra: the deploy-channel names-only check could not read the Terraform credential config`, `priority/p2-medium`;
   6. clear step (`if: always() && steps.probe.outputs.verdict == 'clean'` - the status function is required:
      `scripts/alarm-issue-filing-guard.test.sh` counts an issue-closing step keyed on a step output without one as `no-status-fn`
      and its count may only fall; architecture review 1): CLOSE the could-not-read title's open issues authored by `github-actions`, with a comment
      linking the run; on the FINDING title only COMMENT ("name no longer present in run <link>; close once the planted credential
      is rotated") and leave it open - a re-planted name means its value sat in a branch-reachable config, so absence alone is not
      resolution (plan review, spec-flow 5; this deliberately differs from the sole-copy clear step, which closes its finding);
      a list or author-lookup failure reds the step;
   7. `Email notification` via the EXISTING `.github/actions/notify-ops-email` action (already called five-plus times in this file),
      `if: always() && (steps.file_finding.outcome == 'failure' || steps.file_cnp.outcome == 'failure' || steps.clear.outcome == 'failure')`,
      fixed text plus the run link, no names (CTO deepen ruling 1: a failed filer is the one case where nothing else reaches the
      owner; reusing the action is not the new email path F4 ruled out);
   8. `Fail the run on any verdict that is not clean` (`if: always()`).
   Job `timeout-minutes` above the sum of its step bounds; `if: github.ref == 'refs/heads/main'`; no `environment:`.
4. **Registration.** `run_suite "scripts/check-deploy-channel-absent-prd-terraform" bash scripts/check-deploy-channel-absent-prd-terraform.test.sh`
   in the `want_scripts` region of `scripts/test-all.sh` beside `scripts/check-cloudflare-token-drift`, and the step-8 probe suite
   beside the other `scripts/followthroughs/*` `run_suite` lines; `plugins/soleur/test/deploy-channel-absent-check.test.sh` is
   picked up by the `plugins/soleur/test/*.test.sh` glob (no `run_suite` line) but still needs its weight and shard rows and an
   `AFFECTED_*_PATHS` declaration like `sole-copy-drift-check.test.sh`'s. Then
   `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write` (weight rows + shard legs; the bare
   `--incremental --write` form defaults to the same group, so it is not run twice - Kieran 9).
5. **Runbooks.** `cloudflare-service-token-rotation.md`: beside the Key Details "must not be recreated" line, name the job, what
   it checks (names only, family derived from `@stems`), where its finding lands (`infra-drift` issue), and a short **removal**
   procedure (plan review, spec-flow 6): the owner deletes the name from `soleur/prd_terraform` (owner-authorized production
   write), confirms with a names-only listing (`doppler secrets --only-names --json -p soleur -c prd_terraform | jq -r 'keys[]'`),
   rotates the planted credential with this runbook's own rotation steps, then the next scheduled drift run (or an owner-authorized
   dispatch) confirms `verdict=clean`; the owner closes the finding issue after the rotation. `infra-credential-tiers-8209.md` Group 3: a row
   `scheduled-terraform-drift.yml::deploy-channel-absent-check` (workflow_dispatch; main-gated; no environment; `DOPPLER_TOKEN` ->
   `doppler secrets --only-names` of `soleur/prd_terraform`; read, names only; Tier A).
6. **#10430.** One comment on #10430 asking that the check-in work also cover `deploy-channel-absent-check`, by reading
   `needs.deploy-channel-absent-check.result` the way `orphan-sweeps-checkin` reads its jobs, so a skipped job inside a healthy
   run is visible (done at ship time; deepen: observability 4).
7. **Closed-vocabulary printing (CTO F8, prevention first — the repo is public, so a run log is readable as it is written).** The
   script prints ONLY through one printer function `emit <token> [<validated field>...]` whose tokens are a fixed list (the
   summary line and the fixed `::error::`/`::notice::` slugs `deploy_channel_listing_failed`,
   `deploy_channel_listing_unparseable`, `deploy_channel_listing_not_names_only`, `deploy_channel_stems_unparseable`,
   `deploy_channel_name_present`); `--vocabulary` prints the same list as regexes. `emit` is also the only writer of
   `GITHUB_OUTPUT` (deepen: security 8 - so the "no other printer" rule has no exception). No BEGIN/END sentinels: the log probe checks
   EVERY line of the probe step, not a fenced region (plan review, Kieran 3 + simplicity). Doppler's stdout flows only into the `jq` filter above (keys out, values never captured); its stderr goes to
   `/dev/null` and is replaced by the fixed `deploy_channel_listing_failed` slug; `DOPPLER_TOKEN` is `unset` immediately after the
   listing (CTO F7). The job-level `if: github.ref == 'refs/heads/main'` is hygiene, not a boundary. Guard 3 protects MERGED code:
   a leaking edit reds its PR. A write-access branch dispatch (`gh workflow run --ref <branch>`) of an edited workflow runs no PR
   guard; that is the existing exposure of the repository-level `DOPPLER_TOKEN`, already referenced 15 times in
   `scheduled-terraform-drift.yml` and described by ADR-241 - not new to this job, and no new tracker is filed (CTO deepen
   ruling 5). The job header says so.
8. **First-run log check, as a follow-through probe (CTO F8, restructured at plan review).** Instead of a standalone script an
   agent must remember to run, the check is a probe under the repo's existing follow-through convention
   (`knowledge-base/engineering/operations/runbooks/followthrough-convention.md`), so `scheduled-followthrough-sweeper.yml` owns
   running it after the session ends (plan review: spec-flow P0 2, Kieran 2, CTO devex P1). Files:
   `scripts/followthroughs/deploy-channel-first-run-log-13587.sh` and its `.test.sh` (stub `gh`). Credential posture in the header:
   `secrets=GH_TOKEN` only (the sweeper's `GITHUB_TOKEN`, which has `actions: read`); no Doppler. It:
   - checks EVERY `scheduled-terraform-drift.yml` run on `main` created after the directive's `earliest=` that has COMPLETED and
     contains a job named exactly `deploy-channel-absent-check` (job presence proven from `gh run view <id> --json jobs`, never from
     a log grep); fewer than 2 such runs, all clean -> exit **2 NOT YET** (CTO deepen ruling 2: PASS needs both dispatch slots);
   - fetches ONLY the probe step's log through the per-step endpoint
     (`gh api --allow-escape-sequences repos/<repo>/actions/jobs/<job_id>/steps/<n>/logs`, step number from the jobs JSON - the
     `scripts/followthroughs/machinery-drain-actor-gate-13122.sh` precedent), because the step column of `gh run view --log`
     degrades to `UNKNOWN STEP` on aged jobs (followthrough-convention.md "Sharp edges for gh run view --log probes"; deepen:
     learnings). Run lookup follows `jobs1-stopgap-7432.sh`: `gh run list --workflow scheduled-terraform-drift.yml --branch main
     --event workflow_dispatch --status completed --created ">=$EARLIEST" --limit 200`, CANNOT ESTABLISH when the result fills the
     limit (note: `--event schedule`, used by `bearer-curl-first-runs-9811.sh`, would match nothing here). Each line has CR and
     every UTF-8 BOM stripped, and the leading timestamp removed, before matching; each remaining line is checked against the allowlist =
     the script's `--vocabulary` regexes in their rendered form (`::error::x` renders as `##[error]x`) plus the runner's own
     preamble lines for that step (`##[group]Run ...`, the echoed `run:` source line, the `env:` block with `***` masked values,
     `##[endgroup]`) - the convention's own warning that GitHub echoes each step's `run:` source into the log;
   - zero step lines, a fetch or lookup failure, or a `gh` error -> exit **3 CANNOT ESTABLISH** (bounded retry inside the probe;
     never the leak path; spec-flow P0 1);
   - a confirmed off-list line in ANY checked run -> exit **5 ACTION REQUIRED** at once, printing only `run <id> line <n>` per
     mismatch - no length, no content, on stdout or stderr (the sweeper posts the probe's last 4 KB to a public comment, and a
     length would reveal a secret's length; CTO deepen ruling 3);
   - at least 2 qualifying runs, every step line of each on the allowlist -> exit **0 PASS** (the sweeper closes the tracker).
     Every run is checked WHATEVER its verdict (a red `could-not-read` run is still checked for leakage; spec-flow 3).
   The probe's FIRST statement is `exec 2>/dev/null`: the sweeper folds stderr into the 4000-byte tail it posts publicly, so a
   bash, `jq` or `gh` error quoting log text would otherwise leak; every failure is reported through a fixed slug on stdout
   (deepen: security P0). `##[debug]` lines (a debug re-run) are allowlisted by shape and their payload is still checked
   (deepen: security 4). Its suite's must-PASS fixture copies the SHAPE of a real per-step log (timestamps, BOM, `##[group]Run`,
   echoed source, masked env) with synthesized content (`cq-test-fixtures-synthesized-only`).
9. **Tracker and leak response.** At ship, after merge, file ONE `follow-through` tracker whose body carries the unfenced
   column-0 directive (`script=scripts/followthroughs/deploy-channel-first-run-log-13587.sh`, `earliest=<merge time UTC>`,
   `secrets=GH_TOKEN`), labels `follow-through` and `action-required` (so an exit-5 ACTION REQUIRED comment notifies the owner), and
   the leak response for exit 5 (CTO deepen rulings 3-4): the ACTOR is the owner, notified by the tracker's GitHub notification;
   any agent session reading the tracker may prepare the steps, but the deletion and the rotation wait for the owner's go. TARGET:
   the named runs' logs deleted within 24 hours of the FAIL comment
   (`gh api -X DELETE repos/jikig-ai/soleur/actions/runs/<id>/logs` per named run; reduces exposure only, `gh run delete-logs` does
   not exist), then rotation of every `soleur/prd_terraform` credential a value could have exposed, and `soleur:incident` opened.
   Rotation is owner-run (it can lock users out). Log deletion is not automated: the sweeper holds only `actions: read` and is
   shared by about 200 probes (flips to a dedicated deletion workflow if a real leak happens). No early supervised dispatch is planned, so no
   Production Envelope section is written (plan review, DHH + simplicity: the Inngest dispatch runs the job anyway).

## Files to Edit

- `.github/workflows/main-health-monitor.yml` (job `test-bun`: cache paths + kb-semantic install step + comment)
- `plugins/soleur/test/main-health-monitor-workflow.test.sh` (`MHM_CI_WORKFLOW` seam, `(PAR)` row, mutation rows, `MIN_ASSERTIONS`)
- `scripts/lib/test-affected-paths.sh` (add ci.yml to the monitor suite's affected paths)
- `.github/workflows/scheduled-terraform-drift.yml` (new job `deploy-channel-absent-check`)
- `scripts/test-all.sh` (two `run_suite` lines: the check's suite beside `scripts/check-cloudflare-token-drift`, the probe's suite beside the other follow-through probe suites)
- `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv` (regenerated, incremental)
- `knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md`
- `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`
- `scripts/lib/test-affected-paths.sh` also gains `AFFECTED_*_PATHS` arrays for `plugins/soleur/test/deploy-channel-absent-check.test.sh`
  and for `scripts/check-deploy-channel-absent-prd-terraform.test.sh` (`AFFECTED_SCRIPTS_CHECK_DEPLOY_CHANNEL_ABSENT_PRD_TERRAFORM_PATHS`,
  naming `.github/workflows/scheduled-terraform-drift.yml` and `tests/scripts/trio-baseline.tsv`, after
  `AFFECTED_SCRIPTS_CHECK_CLOUDFLARE_TOKEN_DRIFT_PATHS`; architecture review 5)
- `tests/scripts/trio-baseline.tsv` (the `# PRODUCTION CONSUMER OF @stems` header names the new script as a second consumer; `#`
  lines are ignored by the census, which checks records; architecture review 6)

## Files to Create

- `scripts/check-deploy-channel-absent-prd-terraform.sh`
- `scripts/check-deploy-channel-absent-prd-terraform.test.sh`
- `plugins/soleur/test/deploy-channel-absent-check.test.sh` (Guard 3, job wiring)
- `scripts/followthroughs/deploy-channel-first-run-log-13587.sh`
- `scripts/followthroughs/deploy-channel-first-run-log-13587.test.sh`

## Open Code-Review Overlap

1 open scope-out touches these files: #7942 (two `*.mutation.sh` batteries under `plugins/soleur/test/` run in no gate; names
`scripts/test-all.sh`). **Acknowledge:** different concern (orphaned mutation batteries); this plan adds two `run_suite` lines and
touches no battery. The scope-out stays open.

### Scoped advisor consult (Step 4.5, applied)

Strong-model consult on the riskiest phase (Part B). Applied: the listing is one `doppler | jq` pipeline so values never sit in a
shell variable; the stub gains independent modes so the `{}` check and the argv refusal are each tested on their own (Guard 2
rows 6, 7, 9); the post-merge moment is named (the Inngest cron's 06:00/18:00 UTC dispatch). Not applied,
with reason: (a) moving the token into a main-only GitHub Environment - `secrets.DOPPLER_TOKEN` is a Tier-A repository secret
already bindable from any branch (CTO F7 kept it), so an environment for this job alone narrows nothing; the boundary that stops a
leaking edit is Guard 3 going red on the PR (CTO plan-review ruling (a), same reason); (b) splitting A from B - the orchestrator
scoped one PR and the CPO said do not split; CTO plan-review ruling (b): one PR, Part A in its own leading commits so "ship #12990
first" is a cherry-pick; (c) regex-escaping the stems - dropped at plan review, the validation regex already admits no
metacharacter.

## Implementation Phases

Part A lands as its own leading commits (CTO plan-review ruling (b)), so it can be cherry-picked into a separate PR if #13587's
review stalls.

1. **Part A RED.** `(PAR)` row + seam + mutation rows in the monitor suite. Run
   `bash plugins/soleur/test/main-health-monitor-workflow.test.sh`; it must exit non-zero with a `(PAR)` FAIL naming `test-bun`.
2. **Part A GREEN.** Fix `main-health-monitor.yml` `test-bun`; re-run (green); set `MIN_ASSERTIONS` to the measured count; add ci.yml
   to the affected-paths array. Prove the guard on the real pre-fix file:
   `T="$(mktemp -d)"; git show 7ce06e96fb:.github/workflows/main-health-monitor.yml > "$T/mhm.yml"; MHM_WORKFLOW="$T/mhm.yml" bash plugins/soleur/test/main-health-monitor-workflow.test.sh`
   exits non-zero with the `(PAR)` FAIL. Also the one-off harness proof H1: stub the parity function to return no violations on a
   copy of the suite and confirm the in-suite mutation rows report survivors and the suite reds.
3. **Part B RED.** The three new suites against absent or stub scripts; they must fail.
4. **Part B GREEN.** The check script and the probe; the drift job; registration, the affected-paths array and manifest regen;
   runbooks.
5. **Cross-guard sweep** (each must stay green; the new text is input to every whole-tree guard): `tests/scripts/test-trio-baseline-census.sh`,
   `tests/scripts/test-infra-privileged-tier-census.sh`, `plugins/soleur/test/sole-copy-drift-check.test.sh`,
   `plugins/soleur/test/token-drift-workflow-causes.test.sh`, `plugins/soleur/test/terraform-drift-tunnel-zone-authority.test.sh`,
   `plugins/soleur/test/terraform-drift-step-order.test.sh`, `plugins/soleur/test/terraform-drift-sentry-leg.test.sh`,
   `plugins/soleur/test/c4-count-parity.test.sh`, `bash scripts/lint-workflow-install-sites.sh`, `bash scripts/lint-orphan-test-suites.sh`,
   `bash scripts/test-all-corpus-weight-budget.test.sh`, `bash .github/scripts/test/test-apt-install-retry.sh`,
   `bash scripts/alarm-issue-filing-guard.test.sh`, and the whole-tree workflow lints run against the live tree
   (`python3 scripts/lint-gh-dedupe-shape.py`, `python3 scripts/lint-workflow-errexit-capture.py`,
   `python3 scripts/lint-workflow-step-env-refs.py`, `python3 scripts/lint-workflow-run-body-syntax.py`, each as its own suite
   invokes it), and `actionlint` on both workflows when available (architecture review 2). `token-drift-workflow-causes.test.sh`
   scans every step's text: no non-GET `-X` and no doppler+secrets+delete phrase may appear in the new job, so the leak-response
   `gh api -X DELETE` recipe lives only in the follow-through tracker body (filed by the agent, not by a workflow step) and never in
   a filer's issue body. Local `test-all.sh --affected` may degrade to the full battery (the affected-paths edit); CI's full
   battery is the gate.
6. **Ship-time.** Comment on #10430; PR body `Closes #13587`, `Ref #12990`, `Ref #10390` (CTO ruling, decision-challenges row "`Closes #12990`"). **Amended by the split ruling:** that body belongs to the Part B PR; the Part A PR carries only `Ref #12990` and `Ref #10390` and must not close #13587. After merge, file the
   follow-through tracker (Part B step 9).
7. **Post-merge.** The sweeper runs the probe until it PASSes (or exits 5: leak response). The next health-monitor run (every 6 h)
   must report `bun=success`. #12990 is only referenced (`Ref`), never closed at merge: it carries the monitor's
   `<!-- soleur:main-health-monitor -->` marker, and the monitor's own "Close issue on success" step closes it on the first run
   where all six legs pass and mint is not red. Post-merge verification confirms the monitor closed #12990 on its next green run
   (a `Closes` would make a still-red run file a duplicate, since the red path searches only open issues - CTO ruling).

## User-Brand Impact

- **If this lands broken, the user experiences:** (Part A) the founder keeps getting a P1 "CI: main branch tests failing" tracker for
  a bun leg that is not really broken, which trains them to ignore the one main-branch backstop; (Part B) a false red drift alarm, or
  a deploy-channel credential silently re-planted into the branch-reachable Terraform credential config with no alarm, re-opening the
  path #9294 closed to forge production deploys to user-facing hosts.
- **If this leaks, the user's data / workflow / money is exposed via:** a public GitHub Actions log. The new job binds a token that
  can read all 196 `soleur/prd_terraform` values (deploy SSH key, the deploy webhook secret that signs production deploys, Stripe
  webhook secret, R2 state keys). If a later edit drops `--only-names` and the closed-vocabulary printer, values could print into a
  log any visitor can read.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** ruled by the CTO agent (F6): one leaked value is enough to harm users, and unlike the
  2026-12-05 `aggregate pattern` ruling, this diff does touch a value path (the token).
- **Leak response actor and target (CTO deepen ruling 4):** the owner acts, notified by the follow-through tracker
  (`action-required`); named runs' logs deleted within 24 hours of the FAIL comment; rotation follows if a value could have been
  exposed. A re-planted name (verdict `present`) is likewise owner-handled from its p1 issue: delete the name, rotate the planted
  credential, close the issue - target within 24 hours of the issue, since the forge-a-deploy path stays open until rotation.
- **Detecting use of a leaked credential:** the plan adds no new signal. The decision to tell users therefore does NOT wait on
  detection: if a deploy-signing or Stripe value is confirmed exposed in a public log, the incident (`soleur:incident`) decides
  disclosure on exposure, not on observed use (deepen: user-impact 3).
- **Leak response (CPO condition 4), triggered by the follow-through probe's exit 5 (Part B step 9):** delete the run's logs (`gh api -X DELETE repos/jikig-ai/soleur/actions/runs/<id>/logs`), file one
  `action-required` issue for the owner to rotate every `soleur/prd_terraform` credential (deploy webhook secret, deploy SSH key and
  Stripe webhook secret first), and open an incident with `soleur:incident`. Internal only; no user-facing disclosure unless a leaked
  credential is then used.
- **Sign-off:** CPO signed off with conditions on 2026-12-06 (recorded in `decision-challenges.md`);
  `soleur:engineering:review:user-impact-reviewer` runs at review.

## Observability

```yaml
liveness_signal:
  what: "workflow-level: the existing scheduled-terraform-drift Sentry cron monitor (layer 3), checked in by the drift-check job's final step, which goes red within its 60-min margin if Inngest stops dispatching (cron-terraform-drift.ts header, Liveness Design A); job-level: scheduled-terraform-drift.yml run, job deploy-channel-absent-check, summary line 'deploy-channel-absent-check verdict=<v> names_listed=<n> matched=<m>'"
  cadence: "twice daily (06:00 and 18:00 UTC), dispatched by the Inngest cron cron-terraform-drift"
  alert_target: "GitHub issue under the infra-drift label (action-required; p1 on a finding, p2 on could-not-read)"
  configured_in: ".github/workflows/scheduled-terraform-drift.yml (job deploy-channel-absent-check); apps/web-platform/server/inngest/functions/cron-terraform-drift.ts"
error_reporting:
  destination: "GitHub issue (infra-drift) plus a red job; no Sentry check-in covers this job yet (disclosed in the job header; #10430 commented)"
  fail_loud: "::error::deploy_channel_name_present or ::error::deploy_channel_listing_failed on the run, and the final gate step 'Fail the run on any verdict that is not clean'"
failure_modes:
  - mode: "a deploy-channel family name is present in soleur/prd_terraform"
    detection: "layer 6 workflow run log: ::error::deploy_channel_name_present and the summary line verdict=present"
    alert_route: "p1 infra-drift issue (exact-title dedupe), red job"
  - mode: "listing failed, empty, non-JSON, or not names-only (a value other than {})"
    detection: "layer 6 workflow run log: ::error::deploy_channel_listing_failed / deploy_channel_listing_unparseable / deploy_channel_listing_not_names_only, summary line verdict=could-not-read"
    alert_route: "p2 infra-drift issue with a distinct title, red job"
  - mode: "@stems record missing, duplicated or below the 3-stem floor"
    detection: "layer 6 workflow run log: ::error::deploy_channel_stems_unparseable, verdict=could-not-read"
    alert_route: "p2 infra-drift issue, red job"
  - mode: "probe step crashed or never ran (empty verdict)"
    detection: "layer 6 workflow run log: the gate step 'Fail the run on any verdict that is not clean'; the could-not-perform filer is the complement of clean and present, so an empty verdict files"
    alert_route: "p2 infra-drift issue, red job"
  - mode: "a filer or the clear step fails (dedupe list error, renamed label, lost permission)"
    detection: "layer 6 workflow run log: the failed step's ::error:: slug; the step outcome is failure"
    alert_route: "email via the existing .github/actions/notify-ops-email action (fixed text + run link), red job"
  - mode: "the job is skipped or never starts inside an otherwise healthy drift run"
    detection: "none today - the drift-check job's Sentry check-in (layer 3) reports the RUN, not this job; tracked on #10430 (comment asks for needs.deploy-channel-absent-check.result)"
    alert_route: "out of scope for this PR (#10430)"
  - mode: "a value or other off-vocabulary text printed into the probe step's public log"
    detection: "follow-through probe scripts/followthroughs/deploy-channel-first-run-log-13587.sh exit 5 on any of the first completed runs (PASS needs 2) (pre-merge: Guard 3 rows and Guard 2 rows 6-9)"
    alert_route: "the sweeper's ACTION REQUIRED comment on the follow-through tracker, then the leak response in that tracker's body"
  - mode: "health-monitor bun leg red for a missing install (Part A)"
    detection: "main-health-monitor report job (bun=failure) and, pre-merge, the (PAR) row in main-health-monitor-workflow.test.sh"
    alert_route: "the ci/main-broken tracker filed by the monitor; the required test check pre-merge"
logs:
  where: "GitHub Actions run log of scheduled-terraform-drift.yml (public repo; closed vocabulary only)"
  retention: "GitHub Actions default log retention for the repository"
discoverability_test:
  command: "bash scripts/check-deploy-channel-absent-prd-terraform.sh"
  expected_output: "verdict=clean"
  credentials_required: "Doppler read token for soleur/prd_terraform (DOPPLER_TOKEN) — the property is the live config's name set; no unauthenticated probe can list a Doppler config's names"
```

## Task Design

```yaml
tasks:
  - task: "deploy-channel-absent-check (job in scheduled-terraform-drift.yml)"
    trigger: "workflow_dispatch from the Inngest cron cron-terraform-drift, twice daily; manual gh workflow run on main"
    services: "reads Doppler soleur/prd_terraform secret NAMES and tests/scripts/trio-baseline.tsv; writes GitHub issues under infra-drift"
    next: "nothing"
    human_reentry: "close or comment on the filed issue; the owner removes a planted name (owner-authorized production write); a manual dispatch re-runs the check"
    dedupe: "exact-title match among open infra-drift issues before filing (comment instead of a second issue); the clear step closes only the github-actions-authored could-not-read issue and only comments on the finding issue, which the owner closes after rotation"
    source_dedupe: "not a ticket source"
  - task: "deploy-channel-first-run-log-13587 (follow-through probe)"
    trigger: "scheduled-followthrough-sweeper.yml, enrolled by the unfenced soleur:followthrough directive in one follow-through tracker filed after merge (earliest=<merge time UTC>)"
    services: "reads GitHub Actions run/job metadata and the deploy-channel-absent-check job log via GH_TOKEN (actions: read); writes only the sweeper's comment/close on its own tracker"
    next: "exit 0 closes the tracker (the sweeper); exit 5 leaves it open with an ACTION REQUIRED comment, and the tracker body names the leak response"
    human_reentry: "comment on or close the tracker and remove its follow-through label to stop the probe; edit the directive's earliest= to re-target"
    dedupe: "one tracker per probe, filed once at ship; the probe is read-only and keyed to the completed runs after earliest=, so repeated sweeps re-measure the same run instead of filing anything"
    source_dedupe: "not a ticket source"
```

## Guard Contract

### Guard 1 — monitor/ci.yml install parity (`(PAR)` in main-health-monitor-workflow.test.sh)

**Property.** For every health-monitor leg job that has a same-named ci.yml job, every `npm ci` install directory and every
setup-node `cache-dependency-path` entry of the ci.yml job is also present in the monitor job.

**Assembly.** The pairs are `LEG_JOBS` (the suite's constant, itself pinned against the report job's `needs:` by row (5)) intersected
with ci.yml's `jobs` keys, read by PyYAML from the two files named by `MHM_WORKFLOW` and `MHM_CI_WORKFLOW`; per job, the install
sites are EVERY step whose `run:` invokes `npm ci` (by command, not by step name), placed by step -> job -> workflow
`working-directory`, else `UNPARSEABLE:<step>`; the cache set is every step's `with.cache-dependency-path` split into lines. One
chokepoint per side (the parsed `jobs` map), no name-keyed shortcut. One verdict function returns EVERY violation with its kind
(`missing-site`, `missing-cache`, `unparseable`, `pairs<5`, `installs<3`), and each mutation row asserts its own kind (deepen:
test-design 1). Anchor: ci.yml is the reference and runs under the required
`test` check; one diff can edit both files consistently, which is allowed (the property is parity, not integrity).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete the monitor's kb-semantic `npm ci` step from `test-bun` (deep copy; the real pre-fix file at `7ce06e96fb` is the one-off Phase 2 proof) | RED |
| 2 | Drop `plugins/soleur/lib/kb-semantic/package-lock.json` from the monitor's `test-bun` `cache-dependency-path` | RED |
| 3 | Dispatch: rename ci.yml's `test-bun:` job key (pairs compared fall to 4, below the floor of 5) | RED, kind `pairs<5` |
| 4 | Second member: add a new `npm ci` site (`working-directory: spike`) to ci.yml `test-webplat-mutations`, after the compliant `test-webplat` pair | RED |
| 5 | Write ci.yml's kb-semantic install as `run: cd plugins/soleur/lib/kb-semantic && npm ci --ignore-scripts` with no `working-directory` | RED (`UNPARSEABLE:<step>`) |
| 6 | Dispatch: a ci.yml document that is not a mapping (`safe_load` returns `None`) | RED, kind `pairs<5`, not a crash |
| 7 | Add a third path to ci.yml `test-bun`'s block-scalar cache list | RED |
| 8 | Move ci.yml `test-bun`'s kb-semantic directory into job `defaults.run.working-directory`, drop the step key, and give the root install step an explicit `working-directory: .` | the resolved ci.yml site set equals exactly `{., plugins/soleur/lib/kb-semantic}` (must-PASS); RED once the monitor's kb-semantic step is deleted |
| 8b | Same move at WORKFLOW-level `defaults.run.working-directory` | same exact-set assertion (deepen: test-design 2) |

**Harness rows:** (H1, one-off Phase 2 proof, not in-suite) replace the parity function with one that returns no violations: the
in-suite mutation rows report "mutant survived" and the suite reds; (H2) must-PASS: the monitor carries an EXTRA install site and cache path ci.yml lacks;
(H3) must-PASS: the monitor's kb-semantic step is renamed (name-independence); (H4) `MIN_ASSERTIONS` equals the measured count,
so deleting the new rows trips the anti-vacuity floor.

### Guard 2 — names-only absence verdict (`scripts/check-deploy-channel-absent-prd-terraform.sh`)

**Property.** The check reports `clean` only when the names-only listing of `soleur/prd_terraform` was read, is non-empty, every
member's value is `{}`, and no listed name matches the deploy-channel family of any `@stems` stem; every other state is `present`
or `could-not-read`, never `clean`.

**Assembly.** One stem source (the single `^@stems` record of `tests/scripts/trio-baseline.tsv`, the record census T6 pins);
one Doppler call (`doppler secrets --only-names --json -p soleur -c prd_terraform`); one matcher applied to EVERY key
(`jq -r 'keys[]'`) against EVERY stem; one verdict writer (`GITHUB_OUTPUT` + the summary line, through the single printer), with an
EXIT trap that publishes `could-not-read` only when no verdict was written.

**Mutation matrix** (stub `doppler`; names built from fixture stems, never spelled):

| # | Mutation | Expected |
|---|---|---|
| 1 | Listing contains stem 1 exactly | RED (`present`, exit 1) |
| 2 | Second member: listing `[AWS_ACCESS_KEY_ID, HCLOUD_TOKEN, lower-case(stem 3)+"_NEXT"]` | RED (`present`, matched names only that one) |
| 3 | Listing contains `TF_VAR_` + stem 2 | RED (`present`) |
| 4 | Dispatch: `@stems` record absent / duplicated / two stems / a malformed stem, with a VALID clean listing from the stub | RED (`could-not-read`, exit 2, slug `deploy_channel_stems_unparseable`) |
| 5 | Stub prints a valid names-only listing THEN exits 1 / prints nothing / prints non-JSON / prints `{}` | RED (`could-not-read`, slug `deploy_channel_listing_failed` or `_unparseable` as applicable; the first case proves `PIPESTATUS[0]` is read) |
| 6 | Stub mode "CLI behaviour change": `--only-names` PRESENT, exit 0, members carry synthesized sentinel values | RED (`could-not-read`), sentinel in none of stdout, stderr, `GITHUB_OUTPUT` |
| 7 | Remove `--only-names` (or change `-p soleur`/`-c prd_terraform`) in a copy of the script; the stub accepts EXACTLY `secrets --only-names --json -p soleur -c prd_terraform` and exits 64 + logs anything else | RED (`could-not-read`); every pristine row asserts the refusal log is EMPTY (deepen: test-design 4) |
| 8 | Delete the `all(.[]; . == {})` assertion from a copy of the script and feed it row 6's stub mode (values present, flag present) | RED: the mutant reports `clean`, so row 6's assertion on that copy fails and the suite marks the `{}` check load-bearing (mutant killed) |
| 9 | `present` verdict then the EXIT trap fires on `exit 1` | `GITHUB_OUTPUT` and stdout still read `present` (one `verdict=` line) |
| 9b | Kill the script mid-run (stub sleeps; suite sends TERM) | `could-not-read` written by the trap alone, key file removed |
| 9c | Behavioural closed-vocabulary check: every stdout and stderr line produced by EVERY row above matches `--vocabulary` | any extra line reds (catches `set -o xtrace`, `cat`, `printenv`, a dropped redirect; deepen: test-design 5) |
| 10 | Parse the COMMITTED `tests/scripts/trio-baseline.tsv` (no fixture) | must-PASS: >= 3 stems read; a reshaped `@stems` record reds on the PR, not in production (CTO devex P2) |

(Former row 8, "flag removed, values leak", was cut at plan review as a duplicate of rows 6 and 8 - DHH, simplicity F3.)

**Harness rows:** (H1) must-PASS: near-miss names (`GITHUB_APP_WEBHOOK_SECRET`, `OLD_` + stem 1, stem 2 + `X` with no underscore)
report `clean`; (H2) a stub that ignores argv (returns names for any call) is caught by row 7's argv-value assertion; (H3) a suite
floor on the number of rows dispatched, reported by `printf` + `exit`, never through the pass/fail helpers.

### Guard 3 — job wiring and no-leak shape (`plugins/soleur/test/deploy-channel-absent-check.test.sh`)

**Property.** The names-only check runs only outside pull_request on main, holds the Doppler token in exactly one step, prints only
its closed vocabulary, installs the same pinned Doppler CLI as the sole-copy job, and every reporter keys on its verdict with the
could-not-perform filer as the complement. Must-PASS control: the pristine workflow passes and the suite locates the single
token binding by itself, printing the step it found. (Spelling no stem is the trio census's property, not this guard's.)

**Assembly.** The whole `scheduled-terraform-drift.yml` document (`on:` and the `deploy-channel-absent-check` job, parsed with
PyYAML) plus the full text of the check script.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `pull_request:`, `pull_request_target:`, `push:`, `schedule:` or `workflow_run:` to the drift workflow's `on:` (PyYAML key `True` normalised to `on`, as `sole-copy-drift-check.test.sh` does; the row asserts the key set EQUALS `{workflow_dispatch}`) | RED |
| 2 | Second member: bind `DOPPLER_TOKEN` in a second step of the job, after the probe | RED |
| 2b | Bind `DOPPLER_TOKEN` in the job-level `env:`, the workflow-level `env:`, or any step's `with:` (the row counts `secrets.DOPPLER_TOKEN` across the new job and requires exactly one, at the probe step's `env:`) | RED (architecture review 4) |
| 2c | Add to the job a `GITHUB_ENV`/`GITHUB_STEP_SUMMARY` write, an `actions/upload-artifact` or `actions/cache` step, `shell: bash -x {0}`, or `bash -x` on the probe's run line | RED (deepen: security 5) |
| 2d | Add `--token`, `doppler login` or `doppler configure` to the check script | RED (deepen: security 6) |
| 2e | Inline `${{ steps.probe.outputs.matched }}` (or `.verdict`) inside a filer's `run:` instead of `env:` | RED (deepen: security 8) |
| 3 | Dispatch: rename the job id (the row reports job-not-found as a FAIL, not a skip) | RED |
| 4 | Change the new job's `Install Doppler CLI (pinned)` step so it is no longer byte-identical to the sole-copy job's (version or sha256) | RED |
| 5 | Change the could-not-perform filer's `if:` to `verdict == 'could-not-read'` (an empty verdict no longer files) | RED |
| 6 | Add `set -x` to the script, or a `printf`/`echo` that is not the `emit` printer (static; the behavioural twin is Guard 2 row 9c) | RED |
| 7 | Drop `steps.file_finding.outcome == 'failure'` from the email step's `if:` (or remove the email step) | RED (CTO deepen ruling 1) |

(Former row 4, "literal stem in the issue body", was cut at plan review: `tests/scripts/test-trio-baseline-census.sh` already scans
`.github/` and reds on it - simplicity F6.)

### Guard 4 — first-run log probe (`scripts/followthroughs/deploy-channel-first-run-log-13587.sh`)

**Property.** The probe exits 0 only when at least 2 completed drift runs after `earliest=` contain the job and EVERY line of each
one's probe step is on the allowlist; it exits 5 on a confirmed off-list line in any checked run, 2 when fewer than 2 such runs
exist, 3 when it cannot measure; it never prints a log line's content or length.

**Assembly.** One run lookup (`gh run list` + `gh run view --json jobs`, job matched by exact name), one log fetch, one line parser
for `JOB<TAB>STEP<TAB>TIMESTAMP text`, one allowlist = the check script's `--vocabulary` output (rendered `##[error]`/`##[notice]`
forms) plus the runner preamble lines of that step, one reporter that emits `run <id> line <n>` only.

**Mutation matrix** (stub `gh`):

| # | Mutation | Expected |
|---|---|---|
| 1 | A synthesized value-shaped line inside the probe step | exit 5, output carries only `run <id> line <n>` (no length) |
| 1b | Second member: run 1 clean, run 2 carries the bad line | exit 5 naming run 2 |
| 2 | Second member: a valid summary line followed by a bad line | exit 5 |
| 3 | Dispatch: the qualifying run's probe step has zero lines, or its step number cannot be resolved | exit 3 (never 0, never 5) |
| 3b | No completed run after `earliest=` contains the job (job absent everywhere) | exit 2 NOT YET (deepen: test-design 7) |
| 3c | A summary line whose `matched=` field carries a value-shaped token; an env line with an unmasked value instead of `***`; a `run:` echo line that differs from the workflow's literal source | exit 5 each (deepen: test-design 6) |
| 3d | A log field that breaks the parser (stray tab, NUL, overlong line) | exit 3, and the field's content appears in neither stdout nor stderr (deepen: security P0) |
| 4 | `gh` fails on the log fetch | exit 3 (never 5 - a fetch failure must not start the leak response) |
| 5 | No completed run after `earliest=`, or exactly one clean run | exit 2 |
| 6 | The check script gains a new slug and the probe's allowlist does not | must-PASS: the probe reads `--vocabulary`, so it accepts the new slug with no probe edit |

**Harness rows:** a `printf`+`exit` floor on the number of rows dispatched (deepen: test-design 8); must-PASS: a per-step log fixture with the real shape (tabs, timestamps, `##[group]Run`, masked env, one
`##[notice]` slug) exits 0; the stub records argv and the suite asserts the job id came from the exact-name lookup.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "(A) close #12990" | Part A steps 1-3 | mapped |
| 2 | "mirror the install step + cache path, AND add a drift guard so the health monitor's per-leg install steps cannot silently diverge from ci.yml again" | Part A steps 1-2; Guard 1 | mapped |
| 3 | "The guard must be drivable RED (prove it fails on the pre-fix workflow)" | Phases 1-2 (pre-fix file run); AC2 | mapped |
| 4 | "(B) close #13587" | Part B steps 1-9 | mapped |
| 5 | "lists names only, never prints a value, fails if any of the three is present" | Part B steps 2, 7; Guards 2-3 | mapped |
| 6 | "the key-rotation or drift runbook names it" | Part B step 5 | mapped |
| 7 | "Close with `Closes #12990` and `Closes #13587` in the PR body (not the title); `Ref #10390`" | Phase 6; AC12 | amended by CTO ruling: `Ref #12990`, monitor closes it |
| 8 | "Note those as standing items, do not plan work for them" | `## Standing Items (not in this PR)` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Parity row + monitor fix | "mirror the install step + cache path, AND add a drift guard" | asked |
| ci.yml in the monitor suite's affected paths | — | inferred — justification: without it a ci.yml-only change never runs Guard 1 locally (CTO F1) |
| `{}` value check and closed-vocabulary printer | "never expand a value into a log, argv or xtrace" | asked |
| Issue filers / clear step / final gate | "fails if any of the three is present" | asked |
| First-run log follow-through probe + tracker | — | inferred — justification: CPO sign-off condition 3 at the `single-user incident` threshold (CTO F8, restructured onto the existing follow-through convention at plan review) |
| Runbook edits | "the key-rotation or drift runbook names it" | asked |
| #10430 comment | — | inferred — justification: discloses the Sentry check-in gap on its tracking issue instead of building it here (CTO F4) |

### Split Assessment

- Subsystems touched: 3 — `.github/workflows`, `scripts` (+ `plugins/soleur/test`), `knowledge-base/engineering/operations/runbooks`
- Planned files: 15 (10 edited + 5 created) | Estimated changed lines: ~800 (deepen added guard rows; re-measure at work and split per CTO ruling (b) if it passes 800)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR (orchestrator scope; CPO: do not split, but if #13587's review stalls, ship #12990 first)

## Domain Review

**Domains relevant:** Engineering, Product

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled every fork (F1-F8, `decision-challenges.md`): extend the monitor suite with a PyYAML parity row;
derive the trio family from `@stems` at runtime; host the check as a new job in the Inngest-dispatched drift workflow with the
existing Tier-A token bound to one step; closed-vocabulary output plus a first-run log probe on the follow-through sweeper;
threshold `single-user incident`. Plan review (DHH, Kieran, simplicity, architecture, spec-flow, CTO devex) consolidated in
`decision-challenges.md`.

### Product/UX Gate

**Tier:** advisory
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

No UI surface (no `components/**` or `app/**` path in the file lists), so no wireframe. CPO was invoked only for the plan-time
sign-off the `single-user incident` threshold requires: signed-off-with-conditions (distinct red for a broken check; public-safe
issue body; agent-checked first run; leak response in the plan; least privilege to the CTO; do not split). All six are folded in.

## Acceptance Criteria

- [x] AC1 — `.github/workflows/main-health-monitor.yml` job `test-bun` has a step whose `working-directory` is
  `plugins/soleur/lib/kb-semantic` and whose `run` is `npm ci --ignore-scripts`, and its `cache-dependency-path` lists both
  `package-lock.json` and `plugins/soleur/lib/kb-semantic/package-lock.json` (checked by Guard 1, not by grep).
- [x] AC2 — Guard 1 is drivable RED: with `MHM_WORKFLOW` pointed at `git show 7ce06e96fb:.github/workflows/main-health-monitor.yml`,
  `bash plugins/soleur/test/main-health-monitor-workflow.test.sh` exits non-zero and prints a `(PAR)` FAIL naming `test-bun`; on the
  branch it exits 0.
- [x] AC3 — Guard 1's in-suite mutation rows 1-8 (incl. 8b) and harness rows H2-H3 run and pass, each asserting its violation kind (mutants killed, must-PASS inputs green);
  `MIN_ASSERTIONS` equals the measured `anti-vacuity: N assertions ran` count.
- [x] AC4 — `scripts/lib/test-affected-paths.sh` lists `.github/workflows/ci.yml` in the monitor suite's affected-paths array.
> **Split 2026-12-06:** the diff passed 800 lines, so AC5-AC11 and the #13587 half of AC12/AC13 moved with Part B to branch
> `feat-one-shot-13587-deploy-channel-names-only` (see decision-challenges.md, "Work phase"). This PR (#13619) ships Part A.

- [ ] AC5 — `scripts/check-deploy-channel-absent-prd-terraform.test.sh` runs Guard 2 rows 1-10 (incl. 9b, 9c) and H1-H3, and
  `plugins/soleur/test/deploy-channel-absent-check.test.sh` runs Guard 3 rows 1, 2, 2b-2e, 3-7, all green,
  and its row floor fires when rows are removed.
- [ ] AC6 — `scripts/followthroughs/deploy-channel-first-run-log-13587.test.sh` runs Guard 4 rows 1, 1b, 2, 3, 3b-3d, 4-6, its
  row floor and its must-PASS row, all green; the probe never exits 0 or 5 on a fetch failure and never prints a length.
- [ ] AC7 — Neither new script nor the new job spells a stem: `tests/scripts/test-trio-baseline-census.sh` stays green with no
  `tests/scripts/trio-baseline.tsv` row added, and `tests/scripts/test-infra-privileged-tier-census.sh` stays green.
- [ ] AC8 — `scheduled-terraform-drift.yml` `on:` carries only `workflow_dispatch`; the new job is main-gated, declares no
  `environment:`, and binds `DOPPLER_TOKEN` in exactly one step (Guard 3).
- [ ] AC9 — Both new suites are registered (`bash scripts/lint-orphan-test-suites.sh` green) and have weight rows
  (`bash scripts/test-all-corpus-weight-budget.test.sh` green).
- [ ] AC10 — The cross-guard sweep in Phase 5 is green.
- [ ] AC11 — `cloudflare-service-token-rotation.md` names `deploy-channel-absent-check` and carries the removal procedure
  (delete, names-only confirm, rotate, re-run, owner closes the finding); `infra-credential-tiers-8209.md` has its Group 3 row.
- [ ] AC12 — The PR body carries `Closes #13587`, `Ref #12990` and `Ref #10390` (body, not title), and #10430 has the comment.
- [ ] AC13 (post-merge) — a `follow-through` tracker with the unfenced column-0 directive for
  `scripts/followthroughs/deploy-channel-first-run-log-13587.sh` (`earliest=<merge time>`, `secrets=GH_TOKEN`) and the leak
  response is open; the sweeper closes it on PASS (at least 2 clean runs). The first drift run's verdict is `clean`, or its could-not-read / present issue
  is triaged and this AC stays open until a clean run. The next health-monitor run reports `bun=success`, else #12990 is reopened.

## Test Scenarios

- Given the pre-fix monitor, when the monitor suite runs, then `(PAR)` fails naming `test-bun` (unit, static).
- Given the fixed monitor, when the suite runs, then `(PAR)` passes and every mutation row kills its mutant (unit).
- Given a stub listing with a family name (built from fixture stems), when the check runs, then verdict `present`, exit 1, and only
  that name is reported (unit).
- Given a stub that leaks values (`--only-names` removed from a script copy), when the check runs, then verdict `could-not-read`
  and the sentinel value is printed nowhere (unit).
- Given a broken `@stems` record, when the check runs, then verdict `could-not-read`, never `clean` (unit).
- Given a job log with a value-shaped line in the probe step, when the follow-through probe runs, then exit 5 and only `run <id> line <n>`
  is printed (unit).
- Given the merged workflow, when the 06:00/18:00 UTC drift run fires, then the job prints one closed-vocabulary summary with
  `verdict=clean` (post-merge verification, AC13).

## Dependencies & Risks

- The Doppler JSON shape `{"NAME":{}}` was measured with the local CLI, not 3.75.3 (CTO extra risk 4). The stub fixture uses this
  shape; Guard 2 row 6 makes a shape change fail as `could-not-read`, not `clean`.
- Second production reader of `@stems` (after `sweep-followthroughs.sh`): a stem edit now moves two consumers. The baseline's
  `# PRODUCTION CONSUMER OF @stems` header names both (unconditional; comment lines are not census records), and Guard 2 row 10
  parses the committed file so a reshaped record reds on the PR.
- The new job runs on the next Inngest dispatch after merge without a separate authorization; prevention (closed vocabulary,
  `{}` check, stub suites, Guard 3) carries the risk until the follow-through probe reads the first run's log.
- The follow-through probe depends on the log line format (`JOB<TAB>STEP<TAB>TIMESTAMP`, `##[...]` command rendering). A format
  change makes it exit 3 (CANNOT ESTABLISH, retried each sweep), never 0 or 5.
- A failed filer or clear step emails through the existing `notify-ops-email` action (CTO deepen ruling 1, reversing the
  plan-review decline); the job's own per-job liveness gap (a skipped job inside a healthy run) stays with #10430, whose comment
  asks for `needs.deploy-channel-absent-check.result` the way `orphan-sweeps-checkin` reads its jobs (deepen: observability 4).
- `scheduled-terraform-drift.yml` is 4,108 lines; step ids in the new job must not collide with `tunnel_zone` or the token-drift
  step ids that whole-file first-match walkers key on.

## Standing Items (not in this PR)

- #8620 / #9927: need the owner's typed go for the Inngest host replace.
- #10290: triggered by the next `probe_schema` bump, which this PR does not do.
- #9294: the rotation and census themselves; only the #13587 names-only check is in scope here.
- No early supervised dispatch is planned. An owner who wants one types the go for `gh workflow run scheduled-terraform-drift.yml`;
  the 10390 drift delegation (comment 6718712430) is expired, so no agent dispatches it on its own.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail
  `deepen-plan` Phase 4.6. It is filled here; keep it filled.
- Fixtures and stubs must BUILD trio names from stems read at test time; a literal stem in a suite under `scripts/` is a census key.
- A `doppler` stub that checks only the shape of argv can be satisfied by a script that never passes `--only-names`; Guard 2 row 7
  asserts the VALUE of the argv (the flag is present) and that values never surface.
- `scripts/*.test.sh` and `scripts/followthroughs/*.test.sh` are not auto-globbed; a missing `run_suite` line is an orphan suite.
  `plugins/soleur/test/*.test.sh` IS globbed but still needs weight/shard rows and an affected-paths declaration.
- A follow-through directive pasted inside a code fence or indented enrols nothing (convention, #4200 Gap 3); paste it unfenced at
  column 0 and confirm the sweeper's next run lists the tracker.
