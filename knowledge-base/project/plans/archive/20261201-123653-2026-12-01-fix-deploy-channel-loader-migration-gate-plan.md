---
title: "fix(ci): a deploy-channel-only load is outside the account-migration gate"
type: fix
date: 2026-12-01
slug: fix-deploy-channel-loader-migration-gate
branch: feat-one-shot-9294-deploy-channel-cfam-gate
issue: 9294
priority: p0
domain: engineering
lane: cross-domain
brand_survival_threshold: aggregate pattern
---

# fix(ci): a deploy-channel-only load is outside the account-migration gate

Ref #9294 (never Closes). Draft PR #13239. Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-01, two reviewers (security-sentinel, code-simplicity-reviewer) and the CTO rulings; scoped to an
incident fix. The security seat found no current load that can plan or write the root and get the skip (no P1), and no
narrow job with one of the seven names in its environment.

1. Guard 1 row 3 was false: the legacy token masks the broad flag. Broad-only and legacy-only calls are now separate.
2. The loader census could be evaded by input-name case or by an uncanonical `uses:`. Both are now RED.
3. The drive now carries each job's real `env:`, and the other 50 calls run with the source forced to the narrow value.
4. Duplicate mutation rows were cut, and rows the existing helpers cannot express were re-homed.

## Overview

Every production deploy from main has failed since #13006 merged (2026-11-30T23:06Z). The migrated jobs load the narrow
`soleur-deploy-channel` credentials through `.github/actions/infra-credentials`. The load succeeds. The loader's last
step, the #12931 account-migration gate, then asks for a Terraform state credential that a deploy-channel load never
carries, and exits 2.

Fix: the gate script skips a load when the narrow arm is the arm that ran, the call passed no broad token, and no state
or Doppler credential is in the environment. Anything else stays gated, as today. No workflow file changes.

Ruled by CTO agent, 2026-12-01 (candidate C). Rulings: the table in
`knowledge-base/project/specs/feat-one-shot-9294-deploy-channel-cfam-gate/decision-challenges.md`.

## Research Insights

**Premise validation (measured 2026-12-01).**

- #9294 is open. No other PR fixes this (collision check: #13239 is this draft, #13126 only names the issue).
- Run 46594851637 (`deploy`, `8d260a9d21`): `source=tier_b_deploy_channel exported=3`, then `scope=gated mode=full
  job=deploy`, `reason=no-credentials-none`, exit 2. Same lines in run 46597071075
  (`scheduled-inngest-health`, job `probe`), so the Inngest watchdog is red too. The issue comment inferred that one; it
  is now measured.
- The migration itself is done: run 46533560584 logged `verdict=cf-account-migration-complete mode=full required=60`,
  and #12931 recorded the end of the merge freeze on 2026-11-30T19:37Z. The gate is still fail-closed and stays so.

**Loader census (parsed YAML, every workflow).** 61 loader calls, 11 narrow. All 11 pass exactly the two keys
`doppler-project: soleur-deploy-channel` and `doppler-token-deploy-channel`:
`canary-status/read-canary-status`, `cutover-inngest/cutover` (exempt by name), `deploy-inngest-image/deploy`,
`inngest-key-rotate/redeploy`, `inngest-link-flip/flip`, `key-rotate/redeploy`, `restart-inngest-server/restart`,
`scheduled-followthrough-sweeper/sweep-deploy-channel`, `scheduled-inngest-health/probe`, `web-platform-release/deploy`,
`web-platform-release/verify-peer-deploy`.

**Question (a): can a deploy-channel-only job later reach Terraform state?** No, for all 10 non-exempt jobs. Each has one
loader call, one Doppler secret (`DOPPLER_TOKEN_DEPLOY_CHANNEL`), no AWS, R2 or Cloudflare secret, and no inline
Terraform. `doppler-read.sh tf` needs a `DOPPLER_TOKEN` they do not hold. A second loader call in the same job is gated
on its own arm, because the decision is per call. A workflow edit that adds a credential is caught by check A9 below.

**Question (b): do the key-rotate callers differ?** No. `doppler-token-legacy` is passed by their other jobs (key-rotate:
one before and one after `redeploy`; inngest-key-rotate: `apply1`, `reboot`, `apply2`), which are broad loads and stay
gated. `redeploy` runs `scripts/key-rotate.sh` / `scripts/inngest-key-rotate.sh`, which contain a root planner in other
subcommands, so a script-following check would redden them wrongly. The credential check is the one that holds.

**Why not the other candidates.** Workflow exemption fails A6 and A8 (measured, 108/2). A job-name list would let a
later broad load in a named job inherit the exemption. An `if:` on the gate step breaks A2-action-step.

**A hole the naive skip would open.** Check A2 accepts any loader call before the first Terraform command. With a
load-level skip, a narrow load would satisfy A2 while the gate skipped. A2 must count broad loads only.

**Merge side effects.** The script sits under `apps/web-platform/infra/**`, so the merge starts
`apply-web-platform-infra.yml` (push) and the web-platform release. The release is the wanted proof. The apply is
handled by ruling 6.

**Suites that pin these files.** `cf-account-migration-complete.test.sh` (119 rows, floor 118),
`test-cf-account-migration-scope.sh` (110 rows, floor 110, 60 s here and 103 s in a reviewer's run), `infra-credentials.test.sh`,
`cf-account-migrate-job.test.sh` (sources the exempt list), `test-cf-account-migrate-gate.sh`,
`test-infra-privileged-tier-census.sh` and `test-trio-baseline-census.sh` (the new test must not name a trio member),
`.claude/hooks/grep-q-pipe-guard.test.sh` (`PJ_TRIPLES`: a suite that starts stubbing `doppler` may owe one row),
`plugins/soleur/test/fixture-relative-assert.baseline.txt` (row equality: 17 and 26 today),
`scripts/guard-vacuity-floor.test.sh`.

**Learnings applied.** `2026-11-20-the-guard-allowed-everything-it-did-not-name…` (deny by default, name the exceptions);
`2026-11-05-a-gate-suite-that-pins-the-step-body-cannot-see-the-wiring…` (render the real step `env:`, do not only run
the body); `2026-09-25-gh-stub-must-mirror-real-cli-flags` (stubs refuse unknown argv);
`2026-08-11-my-battery-reported-all-caught-and-eight-axes-were-untouched` (environment inheritance is an axis).

**Property List.** P1: each of the 11 narrow calls passes the last loader step. P2: no loader call that can plan or write
the root skips the gate. P3: the skip cannot be obtained from caller inputs alone. P4: a later edit that widens a narrow
job goes red before merge. **Cut List.** A new suite file (the scope suite is registered already); a job-name list; any
workflow edit; a new ADR; script-following for narrow jobs.

**Fan-out cut.** Community and functional discovery, external research and SpecFlow were skipped: an internal CI fix with
no new stack, no user flow. The sharp-edges catalogue (275 KB) was searched by topic, not read in full.

## Research Reconciliation — Spec vs. Codebase

| Claim | Reality | Plan response |
|---|---|---|
| The key-rotate callers also pass `doppler-token-legacy` | Only their other jobs do; `redeploy` passes the two narrow keys | One rule for all narrow calls |
| Nine workflows to cover | 10 workflows, 11 calls: `web-platform-release` has two jobs (`deploy`, `verify-peer-deploy`) | Test enumerates from YAML, set equality on 11 |
| "The Phase 5 cleanup PR deletes the gate anyway" | Not merged yet | Keep the change deletable with the script and suite |

## Files to Edit

- `.github/actions/infra-credentials/action.yml` — two env bindings on the last step; comment updated. No other key.
- `apps/web-platform/infra/scripts/cf-account-migration-complete.sh` — `cfam_narrow_load`, one branch in `cfam_scope`,
  one kind in `cfam_from_r2`, usage comment.
- `apps/web-platform/infra/cf-account-migration-complete.test.sh` — condition rows and mutation rows.
- `tests/scripts/test-cf-account-migration-scope.sh` — A2 tightening, A9, `want_env`, the caller drive.
- `knowledge-base/engineering/architecture/decisions/ADR-329-cloudflare-zone-resources-live-on-the-soleur-account-r2-stays.md`
  — one amendment under item 3's predicate bullet.
- `knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md` — one clause in the "Every gated job
  fails at the predicate" row.
- Only if their own guard asks: `plugins/soleur/test/fixture-relative-assert.baseline.txt`,
  `.claude/hooks/grep-q-pipe-guard.test.sh`.

## Files to Create

None.

## Open Code-Review Overlap

None (queried 2026-12-01 against the action, the script, both suites and ADR-329). PR #13169 also edits ADR-329 (item
4), the sweeper workflow and `grep-q-pipe-guard.test.sh`; keep hunks minimal. This PR edits no workflow.

## Implementation Phases

### Phase 1 — RED tests

1. `cf-account-migration-complete.test.sh`, section B, through `scope_of` extended to pass extra `VAR=VAL` pairs:
   narrow + `false` + clean env is `exempt-load deploy-channel`; each of these stays `gated full`: source `tier_b`,
   source `legacy`, source unset, source with a suffix; broad flag `true` with the legacy token empty, unset, `False`;
   legacy token set with the flag `false`; each of the six env names set (one row each); unparseable ref. An exempt
   workflow with a narrow load stays `exempt-workflow`; `web_host_replace` web-2 stays `gated web2-replace`. Section C,
   end to end: narrow is rc 0 with no aws or doppler call; narrow plus the broad token, and narrow plus the legacy token,
   each rc 2 with `scope=gated`.
2. Scope suite, one shared classifier over parsed `with`: **broad** (`doppler-project` absent, empty or the literal
   `soleur-infra-privileged`, and no `doppler-token-deploy-channel`), **narrow** (exactly the two reviewed literal
   pairs), else **unclassified**. A `with` key that is not a declared input, compared case-sensitively, is unclassified
   (Actions input names are case-insensitive, so `Doppler-Project` would run the narrow arm and look broad). A `uses:`
   that contains `actions/infra-credentials` but is not the canonical `./.github/actions/infra-credentials`, in a workflow
   or in any `.github/actions/*/action.yml`, is unclassified too. Unclassified is RED in every non-exempt workflow.
   A2 then requires the first **broad** load before the first Terraform command, unconditional as today.
3. Scope suite, A9. Admit a file to `docs` when its text contains `terraform` **or** `infra-credentials`, so A9 reuses
   the parse, the cache and the parse-RED line (`.yml` and `.yaml`). For each narrow job outside the exempt workflows:
   no `TF_INVOKE` match and no broker hit in the job (`TF_INVOKE` also sees `destroy`, `taint` and `refresh`); only
   checkout steps come before the narrow call; the workflow has no `workflow_call` trigger (it could remap an allowed
   secret name); every `secrets` token inside a `${{ }}` of the job or the workflow `env` (case-insensitive, not part of a
   hyphenated name such as `verify-doppler-secrets`) is `secrets.<NAME>` with NAME in the closed list:
   `DOPPLER_TOKEN_DEPLOY_CHANNEL`, `GITHUB_TOKEN`, `RESEND_API_KEY`, `SUPABASE_ACCESS_TOKEN`, `BETTERSTACK_QUERY_HOST`,
   `BETTERSTACK_QUERY_USERNAME`, `BETTERSTACK_QUERY_PASSWORD`, `SENTRY_INGEST_DOMAIN`, `SENTRY_PROJECT_ID`,
   `SENTRY_PUBLIC_KEY`. All 10 jobs comply today. The analyzer also emits, as their own ids in the "never ran" list: the
   narrow calls as (workflow, job, step index) equal to the 11 literal rows, narrow floor 11, A9 floor 10, total calls at
   least 61.
4. Scope suite, check (11), the caller drive: its own helper beside `run_analyzer`, with the same CRASH rule. The helper
   lists every loader call with its parsed `with` and its rendered workflow, job and step `env:` (step wins).
   `${{ secrets.DOPPLER_TOKEN_DEPLOY_CHANNEL }}` becomes one fixed literal that the stub checks independently;
   other secrets become distinct synthetic strings; `${{ vars.X }}` becomes empty; any other expression in `with` is
   non-empty (the gated direction). It renders action.yml's own `env:` maps for the load step and the last step over
   exactly these forms: `inputs.<n>` (declared default), `inputs.<n> != ''`, `github.workflow_ref`, `github.job`,
   `github.event_name`, `github.event.inputs.web_host_key`, `steps.load.outputs.source`. An unknown form is FATAL.
   - Each of the 11 narrow calls: run the extracted `id: load` body under `env -i` plus that env, with a stub `doppler`
     that requires the exact argv and token and refuses anything else (exit 64). The source is read from the written
     `GITHUB_OUTPUT`; the written `GITHUB_ENV` is parsed into the next step, and the synthetic payload key must arrive.
     Then run the last step's real `run:` text from a tree where `GITHUB_ACTION_PATH` resolves to the script, under a
     stub `aws` that records and fails. Require rc 0, no aws call, and `scope=exempt-load` (`scope=exempt-workflow` for
     `cutover-inngest`).
   - Each of the other 50 calls: its rendered tokens with the source **forced** to `tier_b_deploy_channel`. The
     `cfam_scope` decision is never `exempt-load`, and equals the decision with the two new variables unset.
   - Synthetic calls through the load body and the gate, each rc 2 and `scope=gated`: narrow plus the broad token; narrow
     plus the legacy token. A payload that contains `TF_STATE_AWS_ACCESS_KEY_ID` must also be gated (rc 2).
   - A wrong deploy-channel token makes the load body exit non-zero (the stub authenticates).
5. Run both suites and record the failures. On the unfixed tree the drive must fail for exactly the 10 non-exempt narrow
   calls.

### Phase 2 — GREEN

1. action.yml, last step only:

```yaml
        CFAM_LOAD_SOURCE: ${{ steps.load.outputs.source }}
        CFAM_BROAD_TOKEN_PASSED: ${{ inputs.doppler-token-infra-privileged != '' }}
```

2. The script (prototype run on 2026-12-01: rc 0 for the narrow case, rc 2 for every other case tried):

```bash
# cfam_narrow_load: 0 only for a load that carries no way to read or write Terraform state (#9294).
cfam_narrow_load() {
  local v
  [[ "${CFAM_LOAD_SOURCE:-}" == tier_b_deploy_channel ]] || return 1
  [[ "${CFAM_BROAD_TOKEN_PASSED:-}" == false ]] || return 1
  for v in CFAM_DOPPLER_TOKEN_LEGACY TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY \
    AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY DOPPLER_TOKEN DOPPLER_TOKEN_TF; do
    [[ -z "${!v:-}" ]] || return 1
  done
}
```

   Called last in `cfam_scope`, directly before its final `printf 'gated full\n'`:
   `if cfam_narrow_load; then printf 'exempt-load deploy-channel\n'; return 0; fi`. `cfam_from_r2` adds `exempt-load` to
   the pass-through arm. `CFAM_EXEMPT_WORKFLOWS`, `CFAM_EXEMPT_JOBS` and the migrate job are untouched.
3. `want_env` in A2-action-step gains the two keys, exactly.

### Phase 3 — Mutations, docs, verification

1. Add the mutation rows of the Guard Contract. Raise both `MIN_ASSERTIONS` to the measured counts.
2. ADR-329: one blockquote under item 3's predicate bullet, `> **Amended 2026-12-01 (#9294):** …` — a load that ran only
   the `soleur-deploy-channel` arm, passed no broad token and has no state or Doppler credential in its environment is
   out of scope; the migrate job's in-flight check still counts those workflows as gated. Runbook: one clause.
3. Run, one at a time (memory-tight box, no full battery beside another worktree's): both suites,
   `infra-credentials.test.sh`, `cf-account-migrate-job.test.sh`, `test-cf-account-migrate-gate.sh`,
   `test-infra-privileged-tier-census.sh`, `test-trio-baseline-census.sh`, `test-cf-account-migration-runbook.sh`,
   `.claude/hooks/grep-q-pipe-guard.test.sh`, `fixture-relative-assert.test.sh`, `guard-vacuity-floor.test.sh`,
   `c4-count-parity.test.sh`, `bash -n` and shellcheck on the changed shell files. Re-pin a baseline only with the edit
   that moved it.
4. Merge with a line holding only `[skip-web-platform-apply]` in the squash body (ruling 6: no Terraform input changes,
   and a routine apply could carry unrelated drift and take the shared apply slot while the app recovers). The switch
   covers that workflow only; the release still runs. After merge, read-only: the squash message kept the line and the
   `apply` job is skipped; the push range holds only this commit, otherwise report the other commit as unapplied and
   dispatch nothing; the release run's `deploy` and `verify-peer-deploy` jobs are green and log `scope=exempt-load`;
   production serves the commit; the next `scheduled-inngest-health` run is green. If deploy fails after the loader step,
   that is a new fault: report it on #9294. The next natural infra push must log `scope=gated` and pass; until then the
   broad path is proven by the suites only (CTO dissent: that live proof is delayed).

## Guard Contract

### Guard 1 — the load-level skip in `cfam_scope`

**Property.** A loader call skips the migration gate only if the narrow arm ran, no broad token was passed, and none of
the seven credential names is set in the gate step's environment.

**Assembly.** One chokepoint: `cfam_scope`, reached only from the last step of `infra-credentials/action.yml`. Inputs:
the two new bindings, `CFAM_DOPPLER_TOKEN_LEGACY`, and the six names that come from job env or `GITHUB_ENV`. Residuals
accepted by the CTO: a credential bound only on a later step (A9 covers direct secret references), one carried by an
artifact or job output, `BASH_ENV` planted in Doppler, and a workflow that never calls the loader. Not verified here:
that a composite step's `env:` beats job env (the existing `CFAM_*` bindings already rely on it).

**Anchor.** The 11 narrow calls are literal rows compared with parsed YAML. For narrow calls the source value is produced
by the real load body. For the other 50 it is forced to the worst case, not typed as benign.

**Mutation matrix** (rows 1–7 in `cf-account-migration-complete.test.sh` through its `mut_row`; 8 in the scope suite):

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop the source comparison | RED (a `tier_b` load with a clean env skips) |
| 2 | Relax `== false` to `!= true` (unset passes) | RED |
| 3 | Drop the broad-flag line | RED (flag `true`, legacy empty, skips) |
| 4 | Remove each of the seven names from the loop, one row per name, with the sed anchored on the loop's lines and word boundaries (`\bNAME\b`; the names are substrings of each other); one row function over a loop global | RED, seven rows |
| 5 | Move the branch above the unparseable-ref return | RED |
| 6 | Move the branch above the exempt-workflow loop, or above the web-2 branch | RED (decision strings change) |
| 7 | `cfam_narrow_load` always returns 1 (its own dispatch) | RED (the narrow row) |
| 8 | action.yml binds the source to `inputs.doppler-project`, or drops a binding | RED (A2-action-step) |

Must-PASS that is not the canonical: the narrow case with `CFAM_WEB_HOST_KEY` set and an unrelated env name set.

### Guard 2 — A2 tightened and A9 (static)

**Property.** A root-planning job of a gated workflow makes a broad load before its first Terraform command, and a narrow
job holds no credential outside the closed list.

**Assembly.** Every job of every workflow file with a loader call, plus every local composite, from parsed YAML.
Chokepoint: the one classifier over a step's `uses` and `with`; unclassified is RED. A9 reads every `${{ }}` in the job
and the workflow `env`. A2 sees inline Terraform only (existing residual); A9's credential list covers script-borne reach.

**Mutation matrix** (all through the scope suite's `mut_row`; the suite takes 60 to 103 s, so rows are kept few):

| # | Mutation | Expected |
|---|---|---|
| 1 | `apply` job of apply-web-platform-infra.yml: make its load narrow | RED A2 |
| 2 | A broad load's `doppler-project` becomes `${{ inputs.p }}`, and a second row with the key spelled `Doppler-Project` | RED (unclassified), two rows |
| 3 | `canary-status` job env gains `secrets.DOPPLER_TOKEN` | RED A9 |
| 4 | Same in the workflow-level env, as `toJSON(secrets)`, and as `secrets['DOPPLER_TOKEN']` | RED A9, three rows |
| 5 | A narrow call gains `doppler-token-legacy` | RED (unclassified) |
| 6 | A narrow job gains a `terraform destroy` step | RED A9 |
| 7 | A second narrow job is appended after a compliant one, with a quoted `uses:` and an extra secret | RED A9 and set equality |
| 8 | A step that writes `GITHUB_ENV` is put before the narrow call | RED A9 |
| 9 | The enumerator is given a tree with no loader call | RED floors (grep the existing `SCAN_OUT`) |

**Harness rows.** Rendering an unknown expression as empty must be FATAL, proven by one row with an extra action.yml
binding. Must-PASS: `needs.verify-doppler-secrets.result` in `web-platform-release/deploy` is not a secret reference.

If same-day landing is at risk, trim A9's mutation rows, never the check (CTO dissent note).

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-329 item 3 (see Phase 3). No new ADR, no ADR-241 change (Ruled by CTO agent, 2026-12-01).

### C4 views

No C4 impact. Checked `model.c4` (the two `github -> doppler` edges for the broad and the narrow arm; neither models this
gate, and no `in-progress` or gate text matches), `views.c4` and `spec.c4`: no actor, system, store or access relation
changes, and no workflow is added or removed. `plugins/soleur/test/c4-count-parity.test.sh` must be green.

## Infrastructure (IaC)

No resource, secret, host or Doppler object changes. The only file under `apps/web-platform/infra/` besides a test is a
CI script.

## Observability

```yaml
liveness_signal:
  what: "the deploy job of web-platform-release.yml and the 15-minute scheduled-inngest-health run, both of which pass through this step"
  cadence: "every merge to main that touches the app; every 15 minutes"
  alert_target: "failed workflow run and its ops email; the Sentry cron monitor of scheduled-inngest-health"
  configured_in: ".github/workflows/web-platform-release.yml, .github/workflows/scheduled-inngest-health.yml"
error_reporting:
  destination: "GitHub Actions ::error:: annotation and the step summary line written by _cfam_summary"
  fail_loud: "verdict=cf-account-migration-state-unreadable reason=<name>, exit 2, the job stops"
failure_modes:
  - mode: "a narrow caller is gated again (this incident)"
    detection: "scope=gated mode=full plus reason=no-credentials-none in the step log; the caller drive fails in CI before merge"
    alert_route: "failed required check on the PR; failed deploy run on main"
  - mode: "a load that can plan the root skips the gate"
    detection: "the step prints scope=exempt-load name=deploy-channel; A2, A9 and the condition rows fail in CI"
    alert_route: "failed required check on the PR"
logs:
  where: "GitHub Actions run log of the calling job"
  retention: "90 days"
discoverability_test:
  command: bash -c "env -i PATH=/usr/bin:/bin CFAM_WORKFLOW_REF=o/r/.github/workflows/x.yml@m CFAM_JOB=j CFAM_LOAD_SOURCE=tier_b_deploy_channel CFAM_BROAD_TOKEN_PASSED=false bash apps/web-platform/infra/scripts/cf-account-migration-complete.sh --from-r2"
  expected_output: "scope=exempt-load"
```

## User-Brand Impact

- **If this lands broken, the user experiences:** the app stays on the build of 2026-11-30 (`4d9d20efb5`), with no fix or
  feature reaching production, and migrations that can land without their code. The Inngest watchdog and restart stay
  down, and a key rotation can write new keys without redeploying the app.
- **If this leaks, the user's data is exposed via:** nothing new. The change adds no credential and prints none. A wrong
  skip would let a Terraform job run against the `soleur.ai` DNS records, the tunnel and the state object without the
  migration check. The condition set and check (12) prevent that; the check being green today does not. If a migration
  window reopens, deploys and probes run ungated, as before #13006, and the in-flight check still refuses to migrate
  while one runs.
- **Brand-survival threshold:** aggregate pattern
- **Threshold decision (challengeable):** it blocks every release for everyone but exposes no single user's data, so the
  single-user tier does not fit and `none` understates it.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO ruled the mechanism, the static checks, the test location, the ADR, the in-flight check and the merge
handling (decision-challenges.md). No other domain: no user surface, spend, legal text or copy.

GDPR gate: skipped; no regulated-data surface and none of triggers (a)–(d).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Get a CTO ruling on the gate choice (it is fail-closed and must stay so for every loader call that can plan or write the web-platform root)." | Rulings 1–6; Guard 1 | mapped |
| 2 | "Cover every deploy-channel caller (canary-status, deploy-inngest-image, inngest-link-flip, restart-inngest-server, scheduled-followthrough-sweeper, scheduled-inngest-health, web-platform-release, and the key-rotate/inngest-key-rotate callers; cutover-inngest is already exempt)" | Phase 2 | mapped |
| 3 | "with a test that drives each caller's real inputs through the gate." | Phase 1 item 4 | mapped |
| 4 | "a caller passing both tokens must still be gated" | Phase 1 items 1 and 4; Guard 1 rows 2–3 | mapped |
| 5 | "can a job that does a deploy-channel-only load later reach Terraform state or the web-platform root" | Research Insights (a); A9 | mapped |
| 6 | "do the key-rotate / inngest-key-rotate callers, which also pass doppler-token-legacy, behave differently" | Research Insights (b) | mapped |
| 7 | "Own worktree and branch, separate from PR #13169." | This branch, PR #13239 | mapped |
| 8 | "No production dispatch, secret, Doppler or Cloudflare change." | No such step; ruling 6 for the merge-triggered apply | mapped |
| 9 | "Ref #9294 (never Closes)" | PR body | mapped |
| 10 | "Also owed here (P3, review of PR #13169): `vector-redeliver.md` and `inngest-server.md` still read the trio from `prd_terraform`" [issue comment] | — | descoped — justification: not in the brief, not the incident, stays recorded on #9294, and PR #13169 edits both files |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| action.yml bindings, script branch | "Prefer the narrowest rule whose condition cannot be forged by a caller that plans or writes the root" | asked |
| complete.test.sh rows | asks 1 and 4 | asked |
| Scope suite caller drive | ask 3 | asked |
| A2 tightening, A9 | ask 5: "or a workflow edit" | asked |
| ADR-329 and runbook sentence | — | inferred — justification: both state the gate's scope and would be false after the change |
| Baseline and pipe-guard rows | — | inferred — justification: row-equality guards redden CI when a pinned suite changes |

### Split Assessment

- Subsystems touched: 4 — `.github`, `apps/web-platform`, `tests`, `knowledge-base` (the conditional rows add
  `plugins/soleur` and `.claude`)
- Planned files: 6 (8 with the conditional ones) | Estimated changed lines: 380
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. The root count trips the threshold, but the test, the script and the one-line binding must
  land together or the required suite is red.

## Acceptance Criteria

### Pre-merge (PR)

- [ ] On the unfixed tree the caller drive fails for exactly the 10 non-exempt narrow calls; on the fixed tree all 11 pass
  with no aws call.
- [ ] For each of the other 50 calls, with the source forced to the narrow value, the decision is never `exempt-load` and
  equals the decision with the two new variables unset.
- [ ] A narrow load plus the broad token, and a narrow load plus the legacy token, each exit 2 with `scope=gated`. A narrow load with any one of the seven names set exits non-zero.
- [ ] `bash tests/scripts/test-cf-account-migration-scope.sh` and
  `bash apps/web-platform/infra/cf-account-migration-complete.test.sh` report 0 failed, with raised floors.
- [ ] Every mutation row above is RED, and each mutated copy is proven different from the original.
- [ ] `git diff --name-only origin/main...HEAD -- .github/workflows` prints nothing.
- [ ] `CFAM_EXEMPT_WORKFLOWS` and `CFAM_EXEMPT_JOBS` are unchanged; the gate step has no `if:` and no
  `continue-on-error`, and is the last step.
- [ ] The other suites listed in Phase 3 item 3 pass.
- [ ] PR body says `Ref #9294`, with no closing keyword.

### Post-merge (agent, read-only)

- [ ] The squash commit carries the skip line and the `apply` job of `apply-web-platform-infra.yml` is skipped.
- [ ] The release run for the merge commit has green `deploy` and `verify-peer-deploy` jobs that log
  `scope=exempt-load`, and production serves that commit.
- [ ] The first `scheduled-inngest-health` run after the merge is green at the loader step.
- [ ] The result is commented on #9294, so PR #13169 can be released from its hold.

## Test Scenarios

- Given the real inputs of `web-platform-release/deploy`, when the load and the gate run, then rc 0 and `scope=exempt-load`.
- Given the same job with an earlier broad load's exports in the environment, when the gate runs, then it is gated.
- Given a new workflow with a broad load, when the gate runs, then `gated full`.

## Alternative Approaches Considered

| Option | Verdict |
|---|---|
| Add workflows to `CFAM_EXEMPT_WORKFLOWS` | Rejected: fails A6 and A8; exempts their other jobs |
| `workflow/job` exemption list | Rejected: a later broad load in a named job inherits it |
| `if:` on the gate step | Rejected: breaks the unconditional-step check |
| Decide in the load step | Rejected: splits the decision out of the script |
| Delete the gate now | Rejected: that is the Phase 5 cleanup PR of #12931 |

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6.
- Do not write a trio member's name (the webhook secret or the Access pair) in either suite: the trio census counts it.
- `${{ inputs.x != '' }}` renders the strings `true` and `false`; the script accepts the literal `false` only.
- `scope_of` uses `env -i`; pass the new names explicitly or every condition row is vacuous.
- The real-tree loop reddens on an unknown line kind, and the analyzer reads six arguments: the drive is a separate helper.
- The drive runs the gate by a path relative to `GITHUB_ACTION_PATH`; use a mirrored tree (links, no copies).
- The branch is one commit behind `origin/main` (`ac626b2cde`); sync before the first push of code.
