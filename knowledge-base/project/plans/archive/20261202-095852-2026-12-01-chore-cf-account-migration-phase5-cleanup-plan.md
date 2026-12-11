---
title: "chore(infra): Phase 5 cleanup of the Cloudflare account migration (#12931)"
date: 2026-12-01
slug: chore-cf-account-migration-phase5-cleanup
branch: feat-one-shot-12931-phase5-cleanup
issue: 12931
closes: none
refs: [12931, 13199]
type: chore
priority: p2
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
---

# chore(infra): Phase 5 cleanup of the Cloudflare account migration (#12931)

## Enhancement Summary

**Deepened on:** 2026-12-01. **Sections enhanced:** Research Insights (premise), Technical Rulings (Q13-Q15),
Phases 0, 1, 2, 3, 5, 6, 7, Files to Edit, Guard Contract, Acceptance Criteria, Scope Check.
**Agents used:** soleur:engineering:infra:terraform-architect, soleur:engineering:cto (Q13-Q15 and the review
dispositions), two general-purpose verification passes (verify-the-negative + attribution; plan self-consistency).
All 27 cited issue/PR numbers were checked live (`gh api .../issues/N`); all 5 cited rule ids exist in AGENTS.md.

### Key Improvements
1. Two live consumers the inventory missed: `tests/scripts/lib/deploy-policy-gate.sh` (its operator-facing
   `DEPLOY_POLICY_UNWEDGE` remedy names the deleted `tunnel` phase of cf-account-migrate) and
   `tests/scripts/test-deploy-access-token-forget.sh`. New wording per Q13/Q14; AC1 now matches bare `cf-account-migrate`.
2. Runbook "only the tunnel phase's plan passes `-var=cf_migration_import_app=true`" is on main (since #12958), not
   #13169's: rewritten in this PR unconditionally (Q15, Phase 5 item 9).
3. Terraform checks made non-vacuous: `-chdir` on every call (a bare `terraform validate` at the repo root passes on an
   empty directory), TF 1.10.5, and AC4 states what each command can and cannot catch.
4. The no-op premise now rests on the completion predicate (`required=60`) plus a Phase 0 coverage check that its
   required set holds all 30 import addresses, including the never-exercised `cloudflare_record.app`.
5. Sequencing tightened: Phase 2/3 removals ride the deletion commit; nothing deleting is pushed before #13274 merges.

### New Considerations Discovered
- Citation fixes: tftest 101-104 (not 102-104), seo test 383-392, census 56-61, AC5 block 219-242, SKILL.md 246 and
  340-350, both `PROMOTED_FILES` entries; `variables.tf:542` allow-list entry was dead and is removed.
- `terraform test` silently ignores an undeclared file-level variable: AC1's grep, not tftest, is what catches a
  leftover `cf_migration_imports_enabled` assignment.
- `origin/main` moved to `484f808d8f` during planning; counts are re-measured on the rebased tree, not copied.

## Overview

Phase 5 of epic #12931 (Cloudflare account migration). The migration's one-time machinery has done its job:
the predicate in `infra-credentials` answers `verdict=cf-account-migration-complete` on every gated run (apply
run 46700794841, 2026-12-01T17:18Z), and the 2026-12-01 drift run 46615935485 planned no `cloudflare_*` action.
This PR removes that machinery, corrects the migration runbook, resolves the 2026-11-18 post-mortem, accepts
ADR-329, and updates the zone-plan and id text. It contains only no-op deletions, docs and status.

Scope is fixed by the CTO ruling in #12931 comment 7319991809 and is not re-ruled here. Every live act (legacy
account deletes, the Origin CA revoke, backup-object deletes, the `soleur-docs` Pages project delete, the
`CF_*_PREV` Doppler deletes, the `CF_API_TOKEN` repo secret) stays OUT of this PR; each needs the owner's own
typed go naming the exact command, after merge. #13298 and #13299 are also out.

PR body: `Ref #12931` and `Ref #13199`. Never `Closes #12931`: the load balancer (#13169), Pro vs Free (#12988)
and the `api.soleur.ai` certificate lines stay open on the epic.

## Research Insights

### Premise Validation (Phase 0.6, 2026-12-01)

- #12931 OPEN (epic stays open). #13199 OPEN (R2 move; starts only after this PR merges). #13169 OPEN PR (LB).
  #13298, #13299, #13198, #12988, #9294 OPEN. Nothing cited is already resolved.
- At planning time `origin/main` was `1c9c96495b` (it has since moved; re-derive on rebase); the ADR-329 amendment `183527b0b1` is an ancestor of HEAD; HEAD..origin/main = 0.
- Every path named in the ruling exists on `origin/main` (inventory below). `cf-account-migrate-alert.yml` exists
  (`.github/workflows/cf-account-migrate-alert.yml`, a `workflow_run` child of `CF account migrate (#12931)`).
- The epic comments named in the brief were read: 7278934840 (CTO ruling on legacy-account facts), 7279031839
  (GET-only legacy capture, the pre-deletion record), 7224090171 (which bootstrap to delete), 7087295084
  (`CF_API_TOKEN_SOLEUR_ACCT` revoked 2026-11-22, id `07db8f84`), 7319794597 (Phase 4 evidence) and 7319991809
  (the scope ruling). The last two post-date the scratchpad dump and were fetched with `gh api`.
- Predicate is green today: apply run 46700794841 (2026-12-01T17:18Z, head `735e6694b9`) logged
  `cf-account-migration-complete scope=gated mode=full job=apply` and
  `verdict=cf-account-migration-complete mode=full required=60`. Deleting the action step is a behaviour no-op on
  current state. That run failed later at `Terraform init` on provider downloads from GitHub releases (a transient
  class, `unsuccessful request … 618`), not on anything this PR touches.
- Import blocks: 30 in `cf-account-migration-imports.tf`; 29 gated by `cf_migration_imports_enabled` (default
  `true`), 1 (`cloudflare_record.app`) by `cf_migration_import_app` (default `false`). The only `-var` writer of
  `cf_migration_import_app` is the deleted job script (`cf-account-migrate-job.sh:668`). Primary evidence that every
  target is in state: the completion predicate (`cf-account-migration-complete.sh`) reported
  `verdict=cf-account-migration-complete required=60` on apply run 46700794841, i.e. every required migrated address
  is in state (Phase 0 item 4 confirms its required set covers all 30 import `to` addresses, including
  `cloudflare_record.app`, whose import is off by default and so was never exercised by a drift run). Secondary:
  drift run 46615935485 planned no `cloudflare_*` action. So every import target is already in state, and Terraform skips an
  import block whose `to` is in state: deleting them cannot change a plan. `lb-staging/` and every other root hold no
  `cf_migration_*` reference (`git grep -n -i cf_migration`). `apply-web-platform-infra.yml` applies an explicit
  `-target` list, so the merge's apply cannot reach the hcloud replaces the drift run shows.
- Collision pre-check (`collision-precheck.sh 12931`, `13199`): open PRs naming #12931: #13300 (this branch's own
  draft), #13154, #13169, #13153, #13208, #13256; naming #13199: #13291. File overlap: #13169 (variables.tf,
  `web-hosts-eu-pin.tftest.hcl`, model.c4, the migration runbook, the post-mortem, ADR-329, expenses.md,
  `scripts/suite-*.tsv`, `scripts/test-all.sh`, `grep-q-pipe-guard.test.sh`); #13274 (the scope suite, check (12));
  #13154 draft (model.c4, `terraform-target-parity.test.ts`, `test-affected-paths.sh`); #13256 (action.yml, hunk at
  line ~137, far from this PR's lines 106, 245-249 and 619-647). A foreign `test-all.sh` run (another worktree) was live.

### Property List (Phase 0.6b)

1. P1. No file, step, variable, workflow, suite or registry row of the one-time migration machinery remains on main.
2. P2. Removing it changes no Terraform plan (no `cloudflare_*` action, no other action) in any root.
3. P3. Every Tier-B job keeps loading credentials exactly as today (the narrow deploy-channel arm included); only
   the in-progress gate step disappears.
4. P4. The #9294 deploy-channel narrow-load guarantees (classified loader calls, reviewed narrow set, no extra
   credential in a narrow job) stay enforced by a test.
5. P5. The runbook says what is true after 2026-11-30 (old-zone reads prove nothing; Origin CA 1001/404 is not a
   revocation; Pages project and backup go last; R2 Paid stays until #13199; per-object GET before each delete) and
   its text contract stays tested.
6. P6. The post-mortem, ADR-329, expenses.md and the id text state the measured state, with evidence cited.
7. P7. No count pin, census, parity check or C4 cardinality goes stale or vacuous because a member was removed.

### Cut List (Phase 0.6b)

- A new replacement gate for the deleted predicate -> P3 -> nothing needs gating any more (the migration is
  complete); cut.
- Keeping `cf-account-migration-complete.sh` alive only for `cfam_narrow_load` -> P4 -> that function is only an
  exemption from the gate being deleted; the narrow arm's own refusals live in the action's load step (Arm N) and
  check (12) is a static workflow analysis; cut.
- Retiring the workflows behind `exit 1` instead of deleting -> P1 -> master plan Phase 5 item 1 already ruled
  "delete, do not retire; git history keeps them"; cut.

### Inventory: the deletion set (git grep, 2026-12-01)

| Path | Lines | Note |
|---|---|---|
| `apps/web-platform/infra/cf-account-migration-imports.tf` | 214 | 30 import blocks + 2 locals |
| `apps/web-platform/infra/variables.tf` lines ~581-604 | 24 | `cf_migration_imports_enabled`, `cf_migration_import_app` + comments |
| `apps/web-platform/infra/scripts/cf-account-state-migrate.sh` + `apps/web-platform/infra/cf-account-state-migrate.test.sh` | | the forget |
| `apps/web-platform/infra/scripts/cf-account-migration-complete.sh` + `apps/web-platform/infra/cf-account-migration-complete.test.sh` | 353 + | the predicate |
| `.github/actions/infra-credentials/action.yml` lines 619-647 | 29 | the predicate step (the file's last step) |
| `.github/workflows/cf-account-migrate.yml`, `.github/workflows/cf-account-migrate-alert.yml` | | dispatch + alert |
| `apps/web-platform/infra/scripts/cf-account-migrate-job.sh` + `apps/web-platform/infra/cf-account-migrate-job.test.sh` | | the job |
| `tests/scripts/lib/cf-account-migrate-gate.sh` + `tests/scripts/test-cf-account-migrate-gate.sh` | | the phase gate |
| `knowledge-base/project/specs/archive/20261120-013510-feat-one-shot-12931-cf-account-migration/bootstrap.sh` + `tests/scripts/test-cf-account-migration-bootstrap.sh` | | per comment 7224090171 |

About 10,800 lines in total (`wc -l`). KEEP, untouched: `knowledge-base/project/specs/archive/20261127-221105-feat-one-shot-12931-phase5-token-remint/` (its `bootstrap.sh` carries `P5-MANIFEST` sha pins), `cloudflare-old-login-token-remint.md` (its `<file> sha256=` citations are pinned by `test-cf-old-login-token-remint-browser.sh`), `apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh`, `plugins/soleur/skills/cf-token-scope/scripts/cf-token-scope.sh` (profiles untouched; only the comment at 628-630 changes per Q6). None of them reads a deleted file (`git grep` over each).

### Inventory: every reference outside the deletion set (call sites, for the PR body)

| File | Reference | Disposition |
|---|---|---|
| `.github/actions/infra-credentials/action.yml:106` | `source` output description names "the account-migration gate (cfam_narrow_load)" | reword: "Jobs and the census read this" |
| `.github/actions/infra-credentials/action.yml:247-249` | narrow-arm comment + `::notice` say a broad input "keeps this job gated (cfam_narrow_load, last step)" | reword: the inputs are not used to load; remove them |
| `.github/actions/infra-credentials/action.yml:619-647` | the predicate step | delete |
| `.github/workflows/infra-validation.yml:120-124` | paths: `cf-account-migrate.yml`, the gate lib, the gate suite, the scope suite | drop the three deleted paths; keep the scope-suite path (filename kept); add `scripts/check-cloudflare-token-drift.sh` and `scripts/tunnel-connector-census.sh` (Q4 edge) |
| `.github/workflows/scheduled-inngest-health.yml:1591-1594` | comment: census account parity-tested against `CFAM_NEW_ACCOUNT_ID` | repoint to the Q4 source |
| `scripts/tunnel-connector-census.sh:56-61` | comment: AC5 asserts it equals `CFAM_NEW_ACCOUNT_ID`; "until the phase has run" | repoint to the Q4 source; past tense |
| `apps/web-platform/infra/tunnel-origin-relative-ingress.test.sh:219-242` | AC5 parity + mutation row read the gate lib | repoint per Q4 |
| `tests/scripts/lib/destroy-guard-filter-web-platform.jq:248-253` | comment names the tunnel phase "of cf-account-migrate" and its gate | past tense, drop the deleted path |
| `apps/web-platform/infra/scripts/cf-tunnel-host-predelete.sh` + `apps/web-platform/infra/cf-tunnel-host-predelete.test.sh` | only caller is `cf-account-migrate-job.sh:121` | delete (Q8) |
| `apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl:101-104` | `cf_migration_imports_enabled = false` + comment | delete the two lines (also edited by #13169) |
| `apps/web-platform/infra/seo-config-rules.tf:147-149, 197` | comments: "created in the cf-account-migrate `redirects-dns` phase" | past tense ("was created in ... (#12931)") |
| `apps/web-platform/test/seo-config-rules.test.ts:363-392` | one test reads the gate lib; tombstone comment | per Q5: delete the `cf-account-migrate redirects-dns allow-set` test from its 2-line comment through its closing `});` (383-392 today; cite by content) |
| `apps/web-platform/infra/run-registered-suites.sh:806-819` | timeout row for `cf-account-migrate-job.test.sh` + its comment block | delete |
| `apps/web-platform/infra/suite-durations.tsv:21-23`, `apps/web-platform/infra/suite-shard-legs.tsv:23-25` | the three infra suites | delete rows; re-run the manifest check (see Phase 2) |
| `scripts/suite-durations.tsv:699-702`, `scripts/suite-shard-legs.tsv:701-704` | gate, bootstrap, scope, runbook | delete the gate and bootstrap rows; the scope and runbook rows stay |
| `scripts/test-all.sh:6802-6808` | `run_suite` lines + comment | delete the gate and bootstrap lines; the scope and runbook lines stay |
| `scripts/lib/test-affected-paths.sh:5344-5353, 5375-5382` | bootstrap array; runbook array's bootstrap glob | delete the bootstrap array; drop the glob from the runbook array |
| `scripts/test-affected-kb-consumers.baseline.txt:375` | scope suite consumes the runbook | regenerate; expected to drop (the trimmed scope suite reads no runbook) |
| `plugins/soleur/test/fixture-relative-assert.baseline.txt:190-192, 269-271, 640-641` | deleted files' rows | delete rows |
| `plugins/soleur/test/terraform-target-parity.test.ts:3425, 3556-3561, 3589, 3646` | `cf-account-migrate.yml` in two lists + positive control | per Q7 |
| `plugins/soleur/test/cf-token-scope.test.sh:1343-1370` | M5h reads the archived bootstrap | per Q6 |
| `plugins/soleur/scripts/merge-effect-class.ci-only.tsv:31` | `cf-account-migrate-alert.yml` row | delete |
| `.claude/hooks/grep-q-pipe-guard.test.sh:66-76` | archived bootstrap listed as a known-caller archived script | drop that entry |
| `.claude/hooks/grep-q-pipe-guard.test.sh:2050, 2059-2065, 2261-2262` | `PJ_TRIPLES` count + exempt rows of deleted suites | delete the rows; recompute `PJ_TRIPLES` with the file's own recipe (line 2032) and log the delta in its history comment |
| `scripts/guard-vacuity-floor.test.sh:1163,1175`; `tests/scripts/argv-bearer-sweep/05-s4-through-guard2-row12.sh:489,527-528`; `tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh:693` | name `cf-tunnel-host-predelete` | edit per Q8 |
| `plugins/soleur/skills/cf-token-scope/SKILL.md:340-345` and `:246` ("so the swap-0b wrapper keeps them"), `plugins/soleur/skills/cf-token-scope/scripts/cf-token-scope.sh:628-630` | name the deleted swap-0b wrapper (`run_scope_probe`) as the consumer of `probe=` lines | reword per Q6 (comments/prose only; profiles unchanged) |
| `knowledge-base/engineering/architecture/diagrams/model.c4:1057` | "one of fifteen Resend emitters ... #12931 added the fifteenth, cf-account-migrate.yml" | "fourteen"; drop the clause; `c4-count-parity` derives 15 today (`grep -rlE 'api\.resend\.com|notify-ops-email' .github/workflows .github/actions | wc -l`) |
| `knowledge-base/engineering/architecture/diagrams/model.likec4.json` | generated mirror of model.c4 | regenerate with the repo's own generator (the c4 mirror test pins parity) |
| `knowledge-base/engineering/architecture/decisions/ADR-329-*.md` | body cites the gate, the workflow, `cf_migration_import_app` | status flip only (fixed scope item 4); the body is a decision record |
| `knowledge-base/engineering/operations/post-mortems/deploy-channel-loader-migration-gate-outage-postmortem.md` | names `cfam_scope` | historical record; unchanged |
| `knowledge-base/project/plans/archive/**`, `knowledge-base/project/specs/archive/**` (other than the deleted bootstrap), `knowledge-base/project/learnings/**` | historical mentions | unchanged (point-in-time records) |

### Learnings applied

- `2026-09-27-an-import-block-breaks-terraform-test-and-a-count-ack-reaches-every-destroy.md`: an import block reads
  live state in every plan that evaluates the root; enumerate them before removal. Here the only test-side setter
  is the tftest line, deleted with the variable.
- `2026-07-20-terraform-plan-cannot-see-what-a-whole-list-resource-destroys.md`: read what the apply actually did
  (post-merge apply log), not only the plan.
- `2026-09-08-the-guard-was-deleted-the-plan-still-cited-it-and-the-linter-validated-the-citation.md`: after
  deleting machinery, grep every doc and registry for each deleted name; AC1 is that residual-zero grep.
- `2026-07-19-a-self-graded-mutation-battery-went-vacuous-twice-in-one-pr-...md` and
  `2026-09-03-a-type-check-cannot-protect-against-a-count-change.md`: removing a positive control (target-parity
  line 3646) or a sourced list (scope suite) can leave a guard vacuous; each trimmed guard keeps a RED row.
- `2026-10-15-a-new-nonpaging-marker-moved-a-pin-in-a-suite-the-affected-gate-never-selects.md`: count pins
  (`PJ_TRIPLES`, `MIN_ASSERTIONS`, `fixture-relative-assert` baseline) live in suites `--affected` may not
  select; run them by name.
- `2026-08-13-making-a-red-gate-green-arms-everything-it-was-silently-gating.md`: deleting a gate arms what it
  gated. The predicate is already green, so nothing new is armed.
- `2026-05-06-cap-coupling-between-adjacent-prs.md`, `2026-10-29-grep-open-prs-...md`: #13169 / #13274 / #13154
  touch shared files; whichever lands second rebases and re-derives counts (`PJ_TRIPLES`, c4 counts, shard rows).
- `2026-09-19-a-generated-artifact-in-my-diff-made-every-landing-on-main-a-conflict.md`: on rebase, take main's
  `model.likec4.json` and regenerate, never hand-merge it.

### Conventions (CLAUDE.md / AGENTS.md)

`hr-menu-option-ack-not-prod-write-auth` (no live act without a typed go), `hr-never-run-commands-with-unbounded-output`,
`cq-rule-ids-are-immutable`, `wg-use-closes-n-in-pr-body-not-title-to` (here: `Ref`, never `Closes`),
`hr-technical-fork-is-not-an-operator-question` (forks went to the CTO agent, recorded below and in
`knowledge-base/project/specs/feat-one-shot-12931-phase5-cleanup/decision-challenges.md`).

## Research Reconciliation — Spec vs. Codebase

| Brief / ruling claim | Reality on `origin/main` | Plan response |
|---|---|---|
| "`scripts/cf-account-state-migrate.sh`", "`scripts/cf-account-migration-complete.sh`" | Both live under `apps/web-platform/infra/scripts/`; each has a sibling suite in `apps/web-platform/infra/` (`cf-account-state-migrate.test.sh`, `cf-account-migration-complete.test.sh`) | Delete script and suite together |
| "its call site in `infra-credentials/action.yml` (~line 647 and the narrow-load gate step)" | One step, lines 619-647 (it is the file's last step). The "narrow-load" logic (`cfam_narrow_load`) is inside the deleted script and is only an exemption from that step; the narrow arm's refusals stay in the load step | Delete the step; reword the narrow-arm comment/notice at 247-249 that says a broad input "keeps this job gated" |
| "Zone and account id text in ... `infra-credential-tiers-8209.md`" | Its only Cloudflare id is line 445 `ACCOUNT=4d5ba6f0…` inside the R2 copy block: R2 text, which item 6 leaves to #13199 | No edit (Q10) |
| "Zone and account id text in `infra-security.md`" | `plugins/soleur/agents/engineering/infra/infra-security.md` already carries the new ids (since #13084); line 47 still says "the old zone is `status=moved`" | Correct that sentence only (Q11) |
| `expenses.md` "only the soleur.ai row zone-plan text" | Row 46 already says Free on the Soleur account; it lacks the 2026-12-01 read (`Free Website` on `66d4f93f…`, comment 7319991809) | Restate the zone-plan clause with that read; nothing else in the row |
| Post-mortem "#12931 action-item row -> resolved" | The row's text includes "load balancer" and "plan check (Pro vs Free)", which stay open on the epic (7319991809) | Q9 |
| "test-cf-account-migration-scope.sh: keep or move the narrow-load checks" | Checks (12) and (11) read the deleted script's exempt lists and `cfam_scope` | Q1 |
| "Update literals pinned by test-cf-account-migration-runbook.sh" | That suite requires the deleted bootstrap at start (exit 2 otherwise) and reads the deleted job, forget, gate and imports files | Q2 |

## Technical Rulings (CTO agent)

Spawned `soleur:engineering:cto` on 2026-12-01 with the evidence above (no AskUserQuestion). Rulings, verbatim in
substance; the same rows are in `knowledge-base/project/specs/feat-one-shot-12931-phase5-cleanup/decision-challenges.md`.

| Q | Ruling |
|---|---|
| Q1 scope suite | Ruled by CTO agent, 2026-12-01: trim `tests/scripts/test-cf-account-migration-scope.sh` IN PLACE (keep the filename), and only AFTER #13274 merges (this PR rebases onto it). Keep check (12) and the load-body half of (11): A11-narrow-call (load exit code only), A11-narrow-count, A11-stub-authenticates, the load-refusal part of A11-gated-narrow, and the analyzer helpers (12) needs (`classify`, `docs`/`texts`, `analyze_workflow`/`analyzed`, `TF_INVOKE`, `normal_text`, `inputs`/`CANON`/`NARROW_WITH`). Drop checks (1)-(10), the `cfam_scope` drives, A11-other-calls and every `CFAM_*` sourcing. A12-classify and A12-token read every workflow with no skip (measured OK with an empty exempt list). A12-narrow-jobs goes RED on `cutover-inngest.yml/cutover` once nothing is exempt (it passes `secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED` for `op=backup` and installs Doppler before the narrow load), so replace the exempt set with ONE reviewed pair `MIXED_OK = {("cutover-inngest.yml","cutover")}` plus a stale-name check (RED if the pair is missing or no longer has exactly one narrow load) and a mutation row adding the same mixed shape to `canary-status.yml` (RED). Floors: A12-floor stays 10 (the counted value becomes 11: the reviewed pair is counted); A12-total 61 -> 59 (expected; re-measured on the rebased tree) (`cf-account-migrate.yml` held 2 loader calls); A12-narrow-set keeps its 11 rows. Rewrite the header to say the file guards the deploy-channel narrow load (#9294). Rename is optional later. [Amended at plan review 2026-12-01: the stale-name check becomes `MIXED_OK <= set(NARROW_WANT)`, the cutover job stays counted, and the rename/archive is tracked by #13303, cited in the header.] - a rename touches files #13169 also edits and resets duration history; landing after #13274 removes the conflict. Dissent: the filename becomes a misnomer. |
| Q2 runbook suite | Ruled by CTO agent, 2026-12-01: trim `tests/scripts/test-cf-account-migration-runbook.sh` in place. Drop the exactly-one-bootstrap precondition (lines 54-55), the JOB/FORGET/GATE precondition (238), and R4, R7-R17 with their M-rows. Keep R1, R2, R3, R5, R6, R18. Add one row per Phase 5 correction, each with a mutation row that drives it RED. Recompute the related grep-q-pipe-guard exempt rows (2061-2062) and `PJ_TRIPLES`. - the corrections need a regression pin; deleting the suite would leave them unpinned. |
| Q3 runbook text | Ruled by CTO agent, 2026-12-01: one banner under the title; leave the Halt and Phase 2/3 command blocks intact; drop the `verdict=cf-account-migration-in-progress` trigger (only the deleted predicate emitted it). No literal sha in the banner: use `git show "$(git log --diff-filter=D -1 --format=%H -- <path>)^:<path>"`. Keep the Phase 5 post-merge items as live `Operator-authorizes:` items; the banner must not say "all complete". - a deleted command fails safely; a rewrite would collide with #13169's runbook edits. |
| Q4 AC5 parity | Ruled by CTO agent, 2026-12-01: point AC5 at `readonly CF_VERIFY_ACCOUNT=` in `scripts/check-cloudflare-token-drift.sh:163` (regex adjusted for the `readonly` prefix), keep the mutation row against a copy of that file, update the census header (`scripts/tunnel-connector-census.sh:56-61`). - a steady-state name in the same `scripts/` dir with a scheduled live consumer; `cf-token-scope.sh` `NEW_ACCT_ID` is migration-era, markdown parsing is fragile, dropping AC5 loses the only check on the census literal. |
| Q5 seo test | Ruled by CTO agent, 2026-12-01: delete the gate-lib test (`seo-config-rules.test.ts:383-392`, through the closing `});`), keep the three tombstones. - it pins an allow-set inside a deleted file; the ruleset is in state. |
| Q6 M5h | Ruled by CTO agent, 2026-12-01 (re-ruled at plan review, superseding the inline-constant ruling): delete `M5H_BOOT`, `M5H_RE` and `M5H_CAP`, add no constant, make `m5h_wrap` read only `"$OUTFILE"` (stdout); keep every row assertion; reword `plugins/soleur/skills/cf-token-scope/SKILL.md:246` and `:340-350` (incl. "Test M5h reads the wrapper's filter from `bootstrap.sh`") and `cf-token-scope.sh:628-630` so they no longer name the deleted swap-0b wrapper as the consumer. - with the wrapper gone nothing applies the filter, so a copy would test only itself; stdout-only is stricter than the old 2>&1 replay (`mig_report` prints to stdout, `cf-token-scope.sh:634`; `run_out` splits stdout/stderr, `cf-token-scope.test.sh:376`). |
| Q7 parity positive control | Ruled by CTO agent, 2026-12-01: a synthesized fixture pair. Extract the census filter into a named predicate (e.g. `isScriptPlanner(workflowText, readScript)`); assert true on a temp workflow calling `apps/web-platform/infra/scripts/x.sh` whose script runs `terraform plan`; assert false on two near-misses (a script with no terraform command; a planner script outside the root). Drop `cf-account-migrate.yml` from `MAIN_ROOT_TF_WORKFLOWS` and `HAND_LISTED`; replace line 3646. - the only other real match (`check-cloudflare-token-drift.sh:1695`, an `echo` string) is accidental and must not become the control. |
| Q8 predelete script | Ruled by CTO agent, 2026-12-01: DELETE `apps/web-platform/infra/scripts/cf-tunnel-host-predelete.sh` and `apps/web-platform/infra/cf-tunnel-host-predelete.test.sh` with the machinery. Consumers: `scripts/guard-vacuity-floor.test.sh:1175` (`PROMOTED_FILES`: drop the `cf-tunnel-host-predelete` and `cf-account-migration-complete` test entries; the grounds paragraph at 1163 stays verbatim as promotion history); `tests/scripts/argv-bearer-sweep/05-s4-through-guard2-row12.sh:489` (manifest) and `:527-528` (`S4_SCALLS_FLOOR` to the count realized on the rebased tree (expected 16 -> 15), "predelete x1"); `tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh:693`; `apps/web-platform/infra/suite-durations.tsv:24`, `suite-shard-legs.tsv:26`. - its only caller is `cf-account-migrate-job.sh:121`; it is DELETE-capable and holds 6 pinned record ids. Dissent: beyond the fixed delete list; an engineering consequence of that scope, not a re-ruling. |
| Q9 post-mortem rows | Ruled by CTO agent, 2026-12-01: narrow the #12931 row to the migration work and set it `resolved (PR #12932, PR #12958, ..., this PR)`; take "load balancer" and "plan check (Pro vs Free)" out of its text (LB is the #12983 row). Add a #12988 row (Pro vs Free, open). File new issues for the `api.soleur.ai` certificate check and the Search Console check and cite each in an open row. - the template requires a filed issue per row, and an open row citing #12931 beside a resolved #12931 row contradicts itself. Filed by the planner 2026-12-01: #13301 (api cert, due before 2026-12-26), #13302 (Search Console). |
| Q10 8209 runbook | Ruled by CTO agent, 2026-12-01: no edit; line 445 is the R2 endpoint, which stays on the legacy account until #13199. |
| Q11 infra-security.md | Ruled by CTO agent, 2026-12-01: replace the old-zone sentence with "the old zone is no longer listed on the legacy account (its id answers error 1001; cause not established) and is never queried here." Keep the canonical-source pointer and the Free plan. |
| Q12 C4 | Ruled by CTO agent, 2026-12-01: rewrite `model.c4` lines 373 and 486 to the completed state (tunnel and Access on the Soleur account since PR #12958, merged 2026-11-28; R2 on the legacy account until #13199; removing the legacy tunnel is a separate owner-authorized act in runbook Phase 5, its live state not asserted), fix line 1057 (fifteen -> fourteen, drop the #12931 clause), regenerate `model.likec4.json` in the same commit; touch only those three strings (#13169 also edits the file). |
| Q13 deploy-policy UNWEDGE text | Ruled by CTO agent, 2026-12-01: `DEPLOY_POLICY_UNWEDGE="UNWEDGE: fix local.deploy_service_token_ids in tunnel.tf (it must hold the LIVE token id); if the plan creates or replaces a gated Access address, do not apply it: that change needs its own reviewed PR with a CTO ruling, never an ack or an apply override (their one-time create ran in the #12931 migration, ADR-329); or add a line containing exactly '[skip-web-platform-apply]' to the merge commit message."` and the `::error::` parenthetical as in Phase 3. - the old text sends the operator to a deleted workflow; the HALT stays non-ackable and `[skip-web-platform-apply]` stays the only bypass. |
| Q14 deploy-policy comments/labels | Ruled by CTO agent, 2026-12-01: past tense in the `deploy-policy-gate.sh` header and four lines of `test-deploy-access-token-forget.sh`. - the only other present-tense mentions of the phase; labels only. |
| Q15 runbook tunnel-phase sentence | Ruled by CTO agent, 2026-12-01: rewrite in this PR (Phase 5 item 9) whatever the landing order. - on main since #12958, not #13169's; AC1 excludes the runbook so no sweep catches it. |

Sequencing consequence of Q1: this PR's scope-suite edit lands after #13274. The scope suite reads
`cf-account-migration-complete.sh` and `cf-account-migrate-job.sh` as inputs and exits 2 when one is missing, so a
pushed deletion without the trim leaves the #9294 narrow-load check (P4) not running and every push red. Rule: no
commit that deletes a Phase 1 path is pushed until the branch is rebased onto merged #13274; the Phase 1 deletions
and the scope-suite trim land in the same commit. Work on Phases 4-6 (comments and docs) may be pushed
earlier. Every Phase 2 or 3 edit that removes a row, baseline entry or `PROMOTED_FILES` entry for a Phase 1 path lands
in the same commit as that deletion. If #13274 is still open, the branch stays local (or draft with no deletion pushed).

Amended by the CTO agent, 2026-12-01 ~21:30Z (#13274 idle since 16:53Z, not armed; main red on the same
`deploy-script-tests` legs): stack, do not wait. Rebase this branch onto #13274's head (5160b69d49), trim the
scope suite on #13274's version of the file, push, and set #13300's base to `feat-cfam-scope-unparseable-red`;
merge only after #13274; after it squash-merges, `git rebase --onto origin/main 5160b69d49` and retarget the base
to `main`. A stacked branch cannot merge ahead of #13274, so the rule's purpose (no conflicting rewrite of the
file) holds. If #13274's head moves, rebase onto it and re-run AC5 and the A12 floors; if it closes unmerged, drop
the base to `main` and keep its commits whole. Not chosen: waiting (nothing merges while main is red, and #13199's
dates slip); trimming on main's version (an idle owner would have to hand-re-apply a fail-closed guard). Dissent:
a stacked PR can strand review comments across the final rebase; retargeting the base handles it.
Outcome: #13274 merged at 21:12Z (0f8b6a32c3) before the base was retargeted, so the branch went straight to
`git rebase --onto origin/main 5160b69d49`; the base stayed `main` and AC5 and the A12 floors were re-measured on
that tree (A12-total 59, scope suite 74/74).

## Implementation Phases

All work is file edits in this worktree. No phase writes to Cloudflare, Doppler, R2, GitHub secrets or Terraform
state, and no phase dispatches a workflow. Every `Agent:` read below is GET-only.

### Phase 0 — Read-only preconditions (before the first deletion commit)

1. `Agent:` confirm no `cf-account-migrate.yml` run is queued or in progress:
   `gh run list --workflow cf-account-migrate.yml -L 5 --json status --jq '[.[]|select(.status!="completed")]|length'`
   prints `0` (read 2026-12-01: last run 46168018843, completed success, 2026-11-28).
2. `Agent:` confirm the predicate still answers complete on the newest gated run of `apply-web-platform-infra.yml`
   (`gh run view <id> --log | grep -m2 -E 'cf-account-migration-complete (scope|verdict)='`, expect
   `verdict=cf-account-migration-complete`). If it answers `in-progress` or `unreadable`, STOP and post on #12931
   for a CTO ruling: deleting the gate would then arm jobs it currently blocks.
3. `Agent:` confirm #13274 is merged (`gh pr view 13274 --json state --jq .state` prints `MERGED`) before the first
   push that contains a Phase 1 deletion (see the sequencing rule under `## Technical Rulings`).
4. `Agent:` read-only coverage check, run BEFORE the gate lib is deleted: source
   `tests/scripts/lib/cf-account-migrate-gate.sh` in a subshell, print `cfam_required_addresses` and
   `cfam_required_records`, and confirm every `to = ...` address in `cf-account-migration-imports.tf` (30) appears in
   that set. A missing address is a STOP for a CTO ruling: the predicate's green would then not prove that target is
   in state. No network, no credentials.

An earlier draft's re-read of main's drift run was cut at plan review: the PR's own CI plan (AC14) and the merge's
apply read (AC16) are the reads that see this diff.

### Phase 1 — Delete the machinery (fixed scope item 1)

`git rm` exactly the 15 paths listed in `## Files to Delete` (nothing else: `variables.tf` and `action.yml` are edited by items 1-2 below, never removed), and:

1. `.github/actions/infra-credentials/action.yml`: delete the step block from the `# ---- #12931 / CTO L79` comment
   (line 619) to end of file (line 647). Reword line 106 (the `source` output description: "Jobs, the census and the account-migration gate (cfam_narrow_load) read this" -> "Jobs and the census read this") and lines 245-249 so the narrow-arm comment and `::notice` no longer
   claim a gate: the broad inputs are not used to load and should be removed from a deploy-channel-only job. Keep
   the notice's `title=infra-privileged` and the arm's behaviour byte-identical otherwise.
2. `apps/web-platform/infra/variables.tf`: delete the two variables and their comment blocks (lines 581-604).
3. `apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl`: delete lines 101-104 (the 3-line `mock_provider does not mock import blocks` comment + the
   `cf_migration_imports_enabled = false` assignment). The file's other `#12931` blocks (old-id refusal runs,
   lines ~192-256) stay: they test `variables.tf` validations that remain.
4. `plugins/soleur/scripts/merge-effect-class.ci-only.tsv`: delete the `cf-account-migrate-alert.yml` row.

### Phase 2 — Registries, counts and manifests

1. `scripts/test-all.sh`: delete the `cf-account-migrate-gate` and `cf-account-migration-bootstrap` `run_suite`
   lines and fold their comment; keep the scope and runbook `run_suite` lines (both suites are trimmed in place).
2. `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`: delete the rows of deleted suites. `apps/web-platform/infra/suite-durations.tsv`, `apps/web-platform/infra/suite-shard-legs.tsv`:
   delete the three infra-suite rows. Then run `plugins/soleur/test/scripts-shard-manifest.test.sh`, `scripts-shard-totality.test.sh`,
   `regenerate-shard-manifest.test.sh` and the infra runner's `--enumerate` and, if they require, rebalance with
   `python3 scripts/regenerate-shard-manifest.py` in its documented mode for each group; never hand-move another
   suite's leg.
3. `apps/web-platform/infra/run-registered-suites.sh`: delete the `cf-account-migrate-job.test.sh=790` bound and its
   comment block (lines 806-819).
4. `.github/workflows/infra-validation.yml`: delete the three deleted paths (lines 121-123); keep line 124 (the scope suite
   keeps its filename); update the `(#12931)` comment line to say what remains. Add `scripts/check-cloudflare-token-drift.sh` and
   `scripts/tunnel-connector-census.sh` to the paths filter: after Q4, `tunnel-origin-relative-ingress.test.sh`
   compares the census literal with `CF_VERIFY_ACCOUNT` in the drift script, and today an edit to either file alone
   would not run that suite (`test-affected-paths.sh` has no edge for them either).
5. `scripts/lib/test-affected-paths.sh`: delete `AFFECTED_TESTS_SCRIPTS_CF_ACCOUNT_MIGRATION_BOOTSTRAP_PATHS` and its
   comment; drop the bootstrap glob from the runbook array (the array stays: the runbook suite is kept); nothing to add or rename for the scope suite.
6. `scripts/test-affected-kb-consumers.baseline.txt`: regenerate with its own recipe (expected: line 375 goes, since
   the trimmed scope suite reads no runbook; the recipe's output decides).
7. `plugins/soleur/test/fixture-relative-assert.baseline.txt`: delete the eight rows naming deleted files
   (190-192, 269-271, 640-641), then run `fixture-relative-assert` to confirm the baseline matches.
8. `.claude/hooks/grep-q-pipe-guard.test.sh`: delete the exempt rows naming deleted suites (2059-2065 except rows
   for suites that survive, 2261-2262), remove the archived-bootstrap entry from the known-callers comment (72-73),
   and recompute `PJ_TRIPLES` with the recipe at line 2032 on a tree with no uncommitted tracked change; prepend the
   delta to the history comment (`-N at #<this PR>: ...`). Rows for `tests/scripts/test-cf-account-migration-runbook.sh`
   and `plugins/soleur/test/cf-token-scope.test.sh` are re-checked by running the guard after the deletions: a row
   goes stale when its stub, producer OR suite is gone (the guard's own rule), not only when Q2/Q6 remove a stub.
   Rewrite the reason text of the row saying "M5h reads the archived #12931 bootstrap.sh with sed" (Q6 removes that
   read) and of the row naming "two bootstrap.sh files matched by basename" (one is deleted), or delete them if the
   guard reports them stale; re-derive the known-callers census comment near line 70 ("14 hits in 6 scripts ...").
9. Q8 consumers: `scripts/guard-vacuity-floor.test.sh:1163,1175` (drop both deleted entries from `PROMOTED_FILES`, `cf-tunnel-host-predelete\.test\.sh` and `apps/web-platform/infra/cf-account-migration-complete\.test\.sh`; keep its grounds paragraph verbatim, per that file's rule that the comment log is the promotion history); `tests/scripts/argv-bearer-sweep/05-s4-through-guard2-row12.sh:489` (manifest) and `:527-528` (`S4_SCALLS_FLOOR` to the realized count on the rebased tree, expected 16 -> 15; drop "predelete x1" from the floor comment); `tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh:693`; `apps/web-platform/infra/suite-durations.tsv:24` and `apps/web-platform/infra/suite-shard-legs.tsv:26`. Read those two sweep files with `git grep -n predelete` (a privacy hook refuses direct reads there).

### Phase 3 — Guards that read deleted files (Q1-Q8)

Apply each ruling in the Technical Rulings table. Each trimmed or repointed guard keeps at least one mutation row
that drives it RED (Guard Contract below).

Q13/Q14 (found at deepen-plan; the deploy policy gate names the deleted `tunnel` phase as the remedy):
- `tests/scripts/lib/deploy-policy-gate.sh`: set `DEPLOY_POLICY_UNWEDGE` to the Q13 wording (it must still start
  with exactly `UNWEDGE:`, which `sred()` in `test-deploy-access-token-forget.sh` greps for ~40 RED rows); in the
  `::error::` line replace only the parenthetical with "(deploy, ssh/ci_ssh or registry/registry_push; their one-time
  create ran in the #12931 migration, ADR-329, and any later create or replace is a reviewed PR with a CTO ruling)";
  rewrite the header comment from "are unsafe:" through the tunnel-phase sentence per Q14.
- `tests/scripts/test-deploy-access-token-forget.sh`: past-tense the four phase mentions per Q14 (header comment, the
  "never judged by this gate" comment, the "A create ... unsafe" comment, the "first create" row label). Labels only;
  no row's check changes. Run the suite by name (AC7).

### Phase 4 — Comment and prose references

Past tense, no deleted path left as if live:

- `scripts/tunnel-connector-census.sh:56-61`, `.github/workflows/scheduled-inngest-health.yml:1591-1594`: name the
  Q4 parity source; drop "Before that phase this reads census_unavailable".
- `tests/scripts/lib/destroy-guard-filter-web-platform.jq:248-253`: "the #12931 tunnel phase (done 2026-11-28,
  PR #12958) forgot and recreated these addresses under its own gate"; no deleted path.
- `apps/web-platform/infra/seo-config-rules.tf:147-149, 194-199`: "was created in the #12931 `redirects-dns` phase";
  drop "the job's entrypoint gate refuses and prints the import block" (that job is gone).

### Phase 5 — Runbook corrections (fixed scope item 2)

File: `knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md`. Each correction cites its
source comment. Wording below is the content; the work phase writes it in the runbook's register.

1. **Status banner** under the H1 (per Q3): Phases 0-4 complete (Phase 4 evidence 7319794597); the machinery was
   deleted by the Phase 5 cleanup PR; commands below that name `cf-account-migrate.yml`, its job script, the gate
   library, the state-forget script, the predicate or the archived bootstrap are a historical record, readable with
   `git show "$(git log --diff-filter=D -1 --format=%H -- <path>)^:<path>"` (no literal sha to fill in later); Phase 5 still
   lists live `Operator-authorizes:` items, so the banner never says "all complete". Also drop the frontmatter
   trigger `verdict=cf-account-migration-in-progress` (nothing emits it any more).
2. **Ids table** (line 92): old zone cell `status=moved` becomes: not listed on the legacy account; the id answers
   `1001` there since 2026-11-30 (cause and date unknown; never re-added; 7278934840, 7279031839).
3. **Halt, "A revert copy is not sound"** (1287-1314) and the `<KEY>=swapped-prev-revoked` arm (1356-1359): reads
   of the OLD zone no longer prove anything (the zone is gone from the legacy account), so the NEW/OLD classifier
   cannot run; "Revert copy not sound" is a stop for a CTO ruling, never a copy either way (7278934840). Per Q3 the
   NEW/OLD table and its command block stay, under a dated sentence that says they no longer decide anything; the
   stop sentence is one of the Guard 2 needles (R8, which tested the classifier against the deleted bootstrap, goes
   with Q2's R7-R17 cut).
4. **Phase 5 section** (929-963), rewritten as a status list plus the remaining post-merge items, in this order:
   - Token revocations: one line pointing at the Phase 0 citations (item 6), not repeated here. The citations, for
     item 6: `CF_API_TOKEN_SOLEUR_ACCT` revoked 2026-11-22 (id `07db8f84`, 7087295084, so its 2026-12-18 expiry
     no longer matters, 7319991809); 0a `CF_API_TOKEN_PREV` revoked 2026-11-26 (7193709692); the three 0b `_PREV`
     revoked 2026-11-26 (7203873359); the three old-login read tokens revoked 2026-11-28 (7245693878);
     `CF_API_TOKEN_PURGE_PREV` revoked 2026-11-29 (7256533675); Origin CA token `34acd675` revoked 2026-11-29
     (7257399572, 7257413799, 7257469010). Remove the now-stale "R2 token stays, because the old account keeps R2"
     sentence only if it is token text; R2 text stays for #13199.
   - Pre-deletion record: capture 7279031839 (GET-only, 2026-11-30T12:50:48Z-12:51:42Z) is the record of what the
     legacy account held. Every delete below first does a GET of that object by id and posts it, then deletes, then
     posts the read-back.
   - `Operator-authorizes:` old tunnel `fc4509ed…` delete (unchanged).
   - `Operator-authorizes:` legacy-account objects, each by name and id, each on its own go: LB monitor and pool
     only after #13169 lands and its own ruling (the LB subscription runs to 2026-12-21, 7278934840); lists; the
     account ruleset; service tokens; notification policies. The `ssh` and `registry` Access apps (and their
     policies) carry the OLD zone id, so an account filter misses them: a CTO ruling precedes their deletion
     (7278934840).
   - Old-zone Origin CA certificate: `1001`, `404` or an empty list is NOT a revocation; it stays open as
     "unverified" and needs its own read (in a session signed in to the old account) before any revoke (7278934840).
   - `R2 Paid` hosts the Terraform state: never cancelled before #13199 completes (7278934840).
   - Pre-migration backup objects (`web-platform/backups/pre-cf-account-migration-*`, every version): deleted LAST
     of the account objects, after every other legacy delete, before only the Pages project.
   - The legacy Pages project `soleur-docs` (`580147db…`, on the LEGACY account `4d5ba6f0…`; the live docs project on
     the Soleur account has the SAME name, subdomain `soleur-docs-40x.pages.dev`, so the command names the account id
     and the GET-before-delete must show `580147db…` and `soleur-docs.pages.dev`): deleted by name, LAST of the legacy-account deletes (the Doppler and repo-secret deletes below are not account objects), on its own go whose text
     states the deletion may release `soleur-docs.pages.dev`; not while bradley/nora still serve the old `www`
     CNAME to it (7278934840).
   - `CF_ZONE_ID_PREV` / `CF_ACCOUNT_ID_PREV` Doppler deletes and the repo secret `CF_API_TOKEN` (#13169): each on
     its own go; named here so nothing is lost.
   - Keep the existing "Do NOT remove the TEMPORARY `ssl = "full"` config rule here" bullet (#7799) unchanged.
5. **Phase 3 step 5 local-run prerequisites** (after line 819): a local `verify-tunnel-ingress-origin.sh` run needs
   the state pair from `soleur-infra-privileged/prd` (`TF_STATE_AWS_*` exported as `AWS_*`; `prd_terraform` no
   longer reads the state) and `APP_DOMAIN_BASE` from `scripts/derive-app-domain-base.sh`; without them it exits 1
   before any check; filter `::add-mask::` lines from its output (7319794597). Mark step 5 verified 2026-11-29 and
   re-verified 2026-12-01T17:42:34Z.
6. **Phase 0 token steps**: mark each done with the citations listed under item 4 (they live here, in Phase 0; Phase 5
   only points at them).
7. Every literal pinned by `tests/scripts/test-cf-account-migration-runbook.sh` that these edits move is updated in
   the same commit as the runbook edit, per Q2; new rows pin items 2-5.
8. Q2's precondition cut, completed (Kieran review): dropping only the exactly-one-bootstrap check and the
   JOB/FORGET/GATE check still leaves the suite exiting 2 before any row runs. Also remove, located by content:
   the `BOOTSTRAP=` assignment and its `-r "${REPO_ROOT}/${BOOTSTRAP}"` check; the block that reads `NZ`/`NA`/`OZ`/`OA`
   from the bootstrap and exits 2 when they are empty; and every helper used only by the dropped rows R4 and R7-R17
   (`declared_stages`, `new_read` (reads `$JOB`), `failure_markers`, `pin_of` (sources the gate lib)). Check with
   `git grep -n -e bootstrap -e '\$JOB' -e FORGET -e GATE_LIB -- tests/scripts/test-cf-account-migration-runbook.sh`
   after the trim: only comments that name the deletion as history may remain (AC1 allow-list). Also remove every
   M-row that reads `$BOOTSTRAP`, `$JOB` or `$GATE` (for example the `cp "$BOOTSTRAP"` mutant), then delete every
   helper left with zero callers (`bs_id`/`bs_keys`, the R14-R17 stub harness). Keep the pass/fail counter self-test
   near the top of the suite. The suite must reach its rows and exit 0 (AC6), not exit 2.
9. Runbook lines ~977-980 (Q15), located by content "only the tunnel phase's plan passes": rewrite to "PR2 deleted the
   `cf_migration_import_app` validation by that same procedure; only the tunnel phase's plan ever passed
   `-var=cf_migration_import_app=true`, and the Phase 5 cleanup deleted that variable with the migration workflow.
   `cf_r2_account_id` stays pinned to the legacy account until #13199." Done in this PR whatever the landing order.
10. The troubleshooting row "Every gated job fails at the predicate, the last step of `infra-credentials`" describes a
   failure that can no longer occur: mark it historical under the Q3 banner (one dated clause in the row), not deleted.

### Phase 6 — Post-mortem, ADR-329, ledger, id text, C4 (fixed scope items 3-6)

1. Post-mortem `knowledge-base/engineering/operations/post-mortems/soleur-ai-cloudflare-account-move-outage-2026-11-18-postmortem.md`:
   - frontmatter `status: open` -> `status: resolved`; `## Status` first line `open — …` -> `resolved — …`;
   - replace the "Still degraded at the time of writing" paragraph with the recovered state and its timestamps:
     apex monitor resolved 2026-11-18T17:16:41Z; the four 301 monitors resolved 2026-11-26T13:26:03Z (blog dated
     slug), 13:26:06Z (legal privacy), 13:28:00Z (www), 13:28:32Z (pages agents); no incident on any of the nine
     after 2026-11-26T13:28:32Z (read 2026-12-01T17:40:47Z); tunnel hosts `deploy`/`ssh`/`registry` verified
     2026-11-29 and re-verified 2026-12-01T17:42:34Z (`verify rc=0`); noindex on the token URL shapes read
     2026-12-01T17:41Z (all from 7319794597);
   - add matching rows to `## Incident Timeline` (agent rows, 2026-11-26 and 2026-12-01) and a line under
     `## Recovery verification`;
   - action items per Q9: the #12931 row narrowed to the migration work (drop "load balancer" and "plan check (Pro
     vs Free)" from its text) and set `resolved (PR #12932, PR #13019, PR #13057, PR #12958, PR #13084, PR #<this>)`;
     #12982 and #12983 rows unchanged; new open rows: #12988 (Pro vs Free, owner money decision), #13301
     (`api.soleur.ai` certificate renewal from the new zone, before 2026-12-26), #13302 (Search Console check for
     indexed `app.soleur.ai` token URLs since 2026-11-18 16:24Z, an owner row).
2. ADR-329 frontmatter `status: adopting` -> `status: accepted`. Body unchanged (the 2026-12-01 amendment already
   says the flip covers only the zone split and the R2 part stays with #13199).
3. `knowledge-base/operations/expenses.md` row 46 (`soleur.ai`): the zone-plan clause states the 2026-12-01 read:
   `Free Website` on the Soleur account `66d4f93f…` (#12931 comment 7319991809). Nothing else in that row; no other
   row; no new row.
4. `plugins/soleur/agents/engineering/infra/infra-security.md:47`: the old-zone sentence per Q11. Check the three
   generated mirrors (`.grok/agents/soleur-engineering-infra-infra-security.md`,
   `plugins/soleur/cursor/agents/soleur-engineering-infra-infra-security.md`,
   `plugins/soleur/opencode/agents/engineering/infra/infra-security.md`) with the repo's mirror-drift suite; they
   hold no id text today (`grep -c 'Zone ID'` = 0 each), so a regenerate is needed only if the suite says so.
5. `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`: per Q10.
6. C4 per Q12: `knowledge-base/engineering/architecture/diagrams/model.c4` lines 373 and 486 (completed-state wording)
   and line 1057 (fifteen -> fourteen, drop the `cf-account-migrate.yml` clause), nothing else; regenerate
   `model.likec4.json` with `bash plugins/soleur/scripts/render-c4-model.sh`; run `plugins/soleur/test/c4-count-parity.test.sh`,
   `apps/web-platform/test/c4-code-syntax.test.ts` and `apps/web-platform/test/c4-render.test.ts`, `apps/web-platform/test/c4-canonical-mirror.test.ts`.

### Phase 7 — Verify, PR, merge

1. Residual sweep (AC1) and every suite named in Test Scenarios, by name, not only `--affected`.
2. Offline Terraform checks, `-chdir` on every call (a bare `terraform validate` at the repo root validates an empty
   directory and prints Success), with CI's Terraform version (`infra-validation.yml`, 1.10.5):
   `terraform -chdir=apps/web-platform/infra init -backend=false -input=false -lockfile=readonly`,
   `terraform -chdir=apps/web-platform/infra validate`, `terraform -chdir=apps/web-platform/infra fmt -check -recursive`,
   `terraform -chdir=apps/web-platform/infra test -filter=tests/web-hosts-eu-pin.tftest.hcl`. `init -backend=false`
   never touches the state backend.
3. PR body: `Ref #12931`, `Ref #13199`; the call-site list (the reference inventory) inside a collapsed `<details>`
   block; a pointer to runbook Phase 5 for the post-merge acts (one list to maintain, not two); an "After merge"
   section of three plain sentences (nothing changes for users; the agent reads the merge's apply and posts it on
   #12931; #13199 can then start; each remaining legacy delete will be asked for separately, in order, with what it
   may release); the overlap note for #13169/#13274/#13154. No `Closes`.
4. Merge: alone in its merge-queue window (not with #13169). No `[skip-web-platform-apply]` token, unless the PR's
   CI plan shows a `cloudflare_*` action (then stop and ask the CTO agent; a cloudflare action means the no-op
   premise failed). After merge, `Agent:` read the push-triggered `apply-web-platform-infra.yml` run of the merge
   commit: `preflight` success; the `apply` job's plan shows no `cloudflare_*` action and no `will be imported`;
   the log no longer prints `cf-account-migration-complete` (anchors in AC16). A red apply run of the merge commit goes
   to the `Re-running` section of `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-red-run.md`
   (#13223): no Re-run button, no `manual-rerun` dispatch by the agent; any new apply it calls for is an
   `Operator-authorizes:` act on the owner's typed go. A `cloudflare_*` action goes to the CTO agent.
5. #13199's R2 move starts only after this merge (record the merge sha on #13199 and #12931).
5b. Merge-triggered workflows: `apply-web-platform-infra.yml` (paths `apps/web-platform/infra/**` and the destroy-guard
   jq) and `registry-host-replace-dispatch.yml` (path `variables.tf`; its render gate should answer `deliver=false`).
   Both reads are AC16/AC19.
6. Landing order (CTO devex review F2): #13274, then #13169, then this PR. After rebasing onto #13169: repoint
   `tests/scripts/test-cf-lb-overlay-gate.sh`'s `d4_row "the zone equals cf-tunnel-host-predelete.sh's"` to
   `NEW_ZONE_ID=` in `plugins/soleur/skills/cf-token-scope/scripts/cf-token-scope.sh:139` (Q8 deletes the script it
   reads). (The runbook sentence "only the tunnel phase's plan passes `-var=cf_migration_import_app=true`" is on main
   since #12958, not #13169's; it is Phase 5 item 9, done unconditionally.) If #13169 has not merged when this PR is
   otherwise green, land this PR first and post the repoint on #13169 as its rebase item (#13199 is gated on this merge, so no open-ended wait). Wait with
   `gh event listen`, not polling.
7. Immediately before merge, repeat Phase 0 items 1-2 and re-run every count recipe by name in one pass on the final
   rebased tree: `PJ_TRIPLES`, `S4_SCALLS_FLOOR`, A12 floors, `TEST_FLOOR` in
   `plugins/soleur/test/terraform-target-parity.test.ts` (414 on main, line 134; #13154 moves it), the shard
   manifests, the fixture-relative-assert baseline, `c4-count-parity`.


## Files to Delete

- `apps/web-platform/infra/cf-account-migration-imports.tf`
- `apps/web-platform/infra/scripts/cf-account-state-migrate.sh`
- `apps/web-platform/infra/cf-account-state-migrate.test.sh`
- `apps/web-platform/infra/scripts/cf-account-migration-complete.sh`
- `apps/web-platform/infra/cf-account-migration-complete.test.sh`
- `apps/web-platform/infra/scripts/cf-account-migrate-job.sh`
- `apps/web-platform/infra/cf-account-migrate-job.test.sh`
- `apps/web-platform/infra/scripts/cf-tunnel-host-predelete.sh` (Q8)
- `apps/web-platform/infra/cf-tunnel-host-predelete.test.sh` (Q8)
- `.github/workflows/cf-account-migrate.yml`
- `.github/workflows/cf-account-migrate-alert.yml`
- `tests/scripts/lib/cf-account-migrate-gate.sh`
- `tests/scripts/test-cf-account-migrate-gate.sh`
- `tests/scripts/test-cf-account-migration-bootstrap.sh`
- `knowledge-base/project/specs/archive/20261120-013510-feat-one-shot-12931-cf-account-migration/bootstrap.sh`

## Files to Create

None.

## Files to Edit

- `.github/actions/infra-credentials/action.yml` (delete lines 619-647; reword 106 and 245-249)
- `apps/web-platform/infra/variables.tf` (delete lines 581-604)
- `apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl` (delete lines 101-104)
- `tests/scripts/lib/deploy-policy-gate.sh` (Q13/Q14: UNWEDGE string, `::error::` parenthetical, header comment)
- `tests/scripts/test-deploy-access-token-forget.sh` (Q14: comments and one row label)
- `apps/web-platform/infra/seo-config-rules.tf` (comments only, 147-149 and 194-199)
- `apps/web-platform/infra/run-registered-suites.sh` (806-819)
- `apps/web-platform/infra/suite-durations.tsv`, `apps/web-platform/infra/suite-shard-legs.tsv`
- `apps/web-platform/infra/tunnel-origin-relative-ingress.test.sh` (AC5, Q4)
- `apps/web-platform/test/seo-config-rules.test.ts` (Q5)
- `.github/workflows/infra-validation.yml` (delete paths 121-123, update the comment, add `scripts/check-cloudflare-token-drift.sh` and `scripts/tunnel-connector-census.sh`)
- `.github/workflows/scheduled-inngest-health.yml` (comment 1591-1594)
- `scripts/tunnel-connector-census.sh` (comment 56-62)
- `scripts/test-all.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`
- `scripts/lib/test-affected-paths.sh`, `scripts/test-affected-kb-consumers.baseline.txt`
- `scripts/guard-vacuity-floor.test.sh` (Q8)
- `tests/scripts/argv-bearer-sweep/05-s4-through-guard2-row12.sh`, `tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh` (Q8)
- `tests/scripts/lib/destroy-guard-filter-web-platform.jq` (comment 248-253)
- `tests/scripts/test-cf-account-migration-scope.sh` (Q1, after #13274)
- `tests/scripts/test-cf-account-migration-runbook.sh` (Q2)
- `plugins/soleur/test/terraform-target-parity.test.ts` (Q7)
- `plugins/soleur/test/cf-token-scope.test.sh` (Q6)
- `plugins/soleur/skills/cf-token-scope/SKILL.md` (body lines 246 and 340-350 only, Q6; the `description:` is not touched)
- `plugins/soleur/skills/cf-token-scope/scripts/cf-token-scope.sh` (comment 628-630 only, Q6)
- `plugins/soleur/test/fixture-relative-assert.baseline.txt`
- `plugins/soleur/scripts/merge-effect-class.ci-only.tsv` (row 31)
- `.claude/hooks/grep-q-pipe-guard.test.sh` (comment 72-73, rows, `PJ_TRIPLES`)
- `plugins/soleur/agents/engineering/infra/infra-security.md` (line 47, Q11)
- `knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md` (Phase 5 of this plan)
- `knowledge-base/engineering/operations/post-mortems/soleur-ai-cloudflare-account-move-outage-2026-11-18-postmortem.md`
- `knowledge-base/engineering/architecture/decisions/ADR-329-cloudflare-zone-resources-live-on-the-soleur-account-r2-stays.md` (frontmatter only)
- `knowledge-base/operations/expenses.md` (row 46 zone-plan clause only)
- `knowledge-base/engineering/architecture/diagrams/model.c4` (lines 373, 486, 1057), `knowledge-base/engineering/architecture/diagrams/model.likec4.json` (regenerated)

Not edited (checked): `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` (Q10), the
phase5 token-remint archive directory, `cloudflare-old-login-token-remint.md`, `cf-access-deploy-token-mint.sh`,
ADR-329 body, `lb-staging/`.

## Open Code-Review Overlap

None. `gh issue list --label code-review --state open` (95 issues, 2026-12-01) has no body naming any planned path.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Delete the migration machinery (git grep every call site first; list them in the PR body)" | Phase 1, Phase 2, Phase 3, reference inventory table, Phase 7 item 3 | mapped |
| 2 | "Clean every reference: infra-validation.yml paths, suite-durations / suite-shard-legs, test-all.sh, fixture baseline, guard tests, comments in scheduled-inngest-health.yml, tunnel-connector-census.sh, destroy-guard-filter-web-platform.jq" | Phase 2, Phase 4 | mapped |
| 3 | "KEEP `cf-access-deploy-token-mint.sh` and the `cf-token-scope.sh` profiles" | Files to Edit "Not edited"; Q6 touches only comments/prose | mapped |
| 4 | "In `test-cf-account-migration-scope.sh` keep or move the deploy-channel narrow-load checks (#9294), do not delete them." | Q1, Guard 1 | mapped |
| 5 | "Runbook ... corrections (CTO ruling 7278934840 + Phase 4 evidence 7319794597)" | Phase 5 | mapped |
| 6 | "Update literals pinned by test-cf-account-migration-runbook.sh consistently." | Q2, Phase 5 item 7, Guard 2 | mapped |
| 7 | "Post-mortem ... status open→resolved ... add recovery timestamps ... #12931 action-item row → resolved with PR numbers. Search Console check ... stays an open operator row." | Phase 6 item 1, Q9 | mapped |
| 8 | "ADR-329 frontmatter `status: accepted`; leave the 2026-12-01 amendment text as is" | Phase 6 item 2 | mapped |
| 9 | "`knowledge-base/operations/expenses.md`: only the soleur.ai row zone-plan text" | Phase 6 item 3 | mapped |
| 10 | "Zone and account id text in `infra-security.md` and `infra-credential-tiers-8209.md`; leave R2 text alone" | Phase 6 items 4-5, Q10, Q11 | mapped |
| 11 | "OUT OF THE PR — never do these in this run" | Out of Scope section; no phase writes live state | mapped |
| 12 | "No skip token unless CI's plan shows any cloudflare_* action; merge alone and read its apply run." | Phase 7 item 4 | mapped |
| 13 | "PR body: `Ref #12931` and `Ref #13199`; NEVER `Closes #12931`" | Phase 7 item 3, frontmatter `closes: none` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Delete the 13 deletion-set paths (15 with the two Q8 paths) | "Delete the migration machinery" | asked |
| Delete `cf-tunnel-host-predelete.sh` + test (Q8) | "Delete the migration machinery" | inferred — justification: its only caller is the deleted `cf-account-migrate-job.sh:121`; it is DELETE-capable with six pinned record ids and would otherwise be an orphan that sweep floors keep alive (CTO Q8) |
| Registry/count edits | "Clean every reference" | asked |
| Trim scope suite in place after #13274 (Q1) | "keep or move the deploy-channel narrow-load checks (#9294), do not delete them" | asked |
| Trim runbook suite + new rows (Q2) | "Update literals pinned by test-cf-account-migration-runbook.sh consistently" | asked |
| Repoint AC5 parity (Q4), seo test (Q5), M5h (Q6), target-parity control (Q7) | "Clean every reference ... guard tests" | asked |
| Runbook corrections | "Runbook ... corrections" | asked |
| Post-mortem flip and rows, #13301/#13302 filed | "#12931 action-item row → resolved with PR numbers. Search Console check ... stays an open operator row" | asked |
| ADR-329 `accepted` | "ADR-329 frontmatter `status: accepted`" | asked |
| C4 lines 373/486 rewrite (Q12) | "ADR-329 frontmatter `status: accepted`" | inferred — justification: the architecture gate (the soleur:plan skill's Phase 2.10 architecture gate) requires the C4 model to agree with an ADR status change in the same PR; lines 373/486 describe the migration as TRANSITIONAL, which the flip falsifies (CTO Q12) |
| C4 line 1057 count | "Clean every reference" | asked |
| expenses.md zone-plan clause | "only the soleur.ai row zone-plan text" | asked |
| infra-security.md sentence (Q11) | "Zone and account id text in `infra-security.md`" | asked |

### Split Assessment

- Subsystems touched: 4 — `apps/web-platform/infra`, `.github` (action + workflows), `tests/scripts` + `scripts` + `plugins/soleur/test` (test registries), `knowledge-base` (docs)
- Planned files: 15 deleted + 39 edited = 54 (two deploy-policy files added at deepen-plan) | Estimated changed lines: ~11,000 deleted, ~600 added/changed
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the thresholds trip on deletions, which must land atomically (a half-deleted machinery leaves suites reading missing files and a predicate step calling a deleted script); the scope is fixed by the CTO ruling as ONE Phase 5 PR, and the live acts are already split out to post-merge gos.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly; the failure surface is CI. A broken
  `infra-credentials` action edit (bad YAML, a removed step id another step reads) would fail every Tier-B job,
  including `web-platform-release.yml` deploys and `key-rotate.yml`, so a user-facing fix could not ship until it is
  reverted. A `cloudflare_*` action in the merge's apply is the other failure (P2), caught by Phase 7 item 4.
- **If this leaks, the user's data / workflow / money is exposed via:** no new exposure. The PR deletes code and
  edits docs; no secret, token value or credential path is added. The post-merge live acts it lists are not run.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** deletions behind a predicate that already answers complete, plus docs; the
  worst case is a CI outage for infra jobs, visible and revertible, never a user-data event.
- `threshold: none, reason: the touched apps/web-platform/infra/ paths are deleted migration scripts, a deleted import file whose targets are already in state, and two deleted variables; none serves users, and the merge's apply is read for any cloudflare_* action before anything else proceeds.`

## Observability

```yaml
liveness_signal:
  what: the push-triggered apply-web-platform-infra.yml run of the merge commit completes its preflight and apply jobs, and its log has no cf-account-migration-complete line
  cadence: once, at merge; then every later infra-credentials run
  alert_target: the existing apply-failure notify job (notify-apply-failure) and the #12931 thread
  configured_in: .github/workflows/apply-web-platform-infra.yml
error_reporting:
  destination: GitHub Actions job failure plus the workflow's existing notify-ops-email failure path
  fail_loud: true
failure_modes:
  - mode: the action.yml edit breaks the composite (YAML error or a dangling step reference)
    detection: every infra-credentials caller fails at "Load infra credentials"; infra-validation runs the action-parsing suites on the PR
    alert_route: PR CI red before merge; after merge, the apply job's failure notification
  - mode: removing an import block or variable changes the plan
    detection: the merge's apply job plan shows a cloudflare_* action or "will be imported"
    alert_route: Phase 7 item 4 read; stop and ask the CTO agent
  - mode: a deleted file is still read by a surviving suite
    detection: that suite exits non-zero in infra-validation / test-all
    alert_route: PR CI red
logs:
  where: GitHub Actions run logs for apply-web-platform-infra.yml and infra-validation.yml
  retention: GitHub default (90 days)
discoverability_test:
  command: grep -c cf-account-migration .github/actions/infra-credentials/action.yml
  expected_output: "0"
```

## Encryption Posture

No persistent store and no cross-component connection is introduced, changed or removed. The `.tf` edits delete
import blocks whose targets (DNS records, the Pages project and its domains) are already managed in state, and two
boolean variables; they create no volume, bucket, table, queue, cache, backup target or log sink, and open no new
connection. The pre-migration state backups in R2 (`web-platform/backups/pre-cf-account-migration-*`) are NOT
touched by this PR; their deletion is a post-merge act on its own go.

```yaml
at_rest: []
in_transit: []
```

## Guard Contract

### Guard 1 — deploy-channel narrow-load check (12) without an exempt list

**Property.** Every `./.github/actions/infra-credentials` call in any workflow is classified broad or narrow, and
every narrow call is one of the reviewed (workflow, job) rows whose job holds no credential outside the closed list,
with exactly one reviewed mixed job (`cutover-inngest.yml/cutover`).

**Assembly.** The chokepoint is the loader `uses:` reference: the analyzer walks every parsed `*.yml`/`*.yaml`
under `.github/workflows/` (and the token scan walks all of `.github/`), classifies each step through ONE
`classify()` function, and compares the narrow multiset against `NARROW_WANT`; `MIXED_OK` is the one escape and is
itself asserted to be a subset of `NARROW_WANT` (`MIXED_OK <= set(NARROW_WANT)`), so A12-narrow-set's exact multiset
comparison is the single source for the cutover row; `MIXED_OK` relaxes only the mixed-shape condition inside
A12-narrow-jobs and the cutover job stays counted (A12-floor stays `10` as a floor; the counted value becomes 11).
There is no second path: no exempt-workflow skip remains after this PR.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | add the cutover-style mixed shape (a `secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED` binding and a step before the load) to `canary-status.yml/read-canary-status` | RED A12-narrow-jobs |
| 2 | dispatch: point the analyzer at an empty workflows dir (0 loader calls read) | RED A12-total (below the floor measured on the rebased tree, expected 59) |
| 3 | a previously exempt broad caller (`apply-github-infra.yml`) gains a second narrow load after the compliant reviewed set | RED A12-narrow-set |
| 4 | delete `cutover-inngest.yml`'s narrow load | RED A12-narrow-set |
| 5 | `MIXED_OK = {("cutover-inngest.yml","cutover-x")}` with the workflow unchanged | RED on the `MIXED_OK <= set(NARROW_WANT)` assert alone (and A12-narrow-jobs, since cutover loses its escape) |

Harness rows: run the analyzer with `classify()` stubbed to return `None` for every step: RED A12-classify (unclassified calls). Must-PASS
non-canonical input: a workflow whose narrow call spells its inputs in the other documented order: OK.

### Guard 2 — runbook Phase 5 corrections text contract

**Property.** The migration runbook states each Phase 5 correction (old-zone reads prove nothing and "Revert copy
not sound" is a stop; Origin CA `1001`/`404`/empty is not a revocation; Pages project last on its own go naming
`soleur-docs.pages.dev`; backup objects last before only the Pages project; a CTO ruling before the ssh/registry
Access app deletes; `R2 Paid` never cancelled before #13199; capture 7279031839 plus a per-object GET before each
delete; Phase 3 step 5 local-run prerequisites), and states the ORDER of the deletion items.

**Assembly.** The existing needle mechanism: a new `P5_NEEDLES` array (one literal per correction, including the stop
sentence that replaces the deleted R8 classifier) checked by the same `joined` + `grep -qF` loop as `R18_NEEDLES`;
the mutations are GENERATED by one loop (for each needle: delete it from a copy, prove the copy differs with `cmp`,
expect RED), so a new needle cannot ship without its mutant. One separate order row reads the Phase 5 section as one
joined block and compares item positions, so a reorder is visible even when every sentence survives.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | delete the "1001, 404 or an empty list is not a revocation" sentence | RED |
| 2 | dispatch: run the rows against an empty file | RED (every new row) |
| 3 | MOVE the Pages-project item above the backup-object item (every sentence kept) | RED (order row) |
| 4 | MOVE the backup-object item above the legacy-object item | RED (order row) |
| 5 | delete the Halt stop sentence ("Revert copy not sound" is a stop) while keeping the NEW/OLD table | RED (needle loop) |
| 6 | drop the `R2 Paid` sentence | RED |
| 7 | one generated mutant per remaining needle: Ids-table `1001` cell, CTO ruling before the ssh/registry Access app deletes, capture 7279031839 + per-object GET, the Pages go text naming `soleur-docs.pages.dev` and the legacy account id, step 5 prerequisites (`TF_STATE_AWS_*`, `APP_DOMAIN_BASE`, `::add-mask::`), the banner | RED each |
| 8 | banner rewritten to say "all complete" | RED (absence row) |
| 9 | the `verdict=cf-account-migration-in-progress` trigger restored to the frontmatter | RED (absence row) |
| 10 | gut a correction's body while keeping its lead-in words | RED (needles are the rule sentences, not the lead-ins) |

Harness rows: a mutant that does not land (`cmp` identical) is a failing row, never a pass; the suite's
assertion floor (`FLOOR=` near the end of the suite, 193 today) is re-measured after the trim; the suite has no PASS/FAIL conservation check and this PR does not add one. Must-PASS non-canonical
input: the same runbook with the Phase 5 items re-wrapped at a different line width: OK.

### Guard 3 — tunnel census account parity (AC5)

**Property.** `CF_TUNNEL_ACCOUNT_ID` in `scripts/tunnel-connector-census.sh` equals the Soleur account literal
`readonly CF_VERIFY_ACCOUNT=` in `scripts/check-cloudflare-token-drift.sh`.

**Assembly.** Two committed literals, each read by one anchored extractor (`acct_of` adjusted for the `readonly`
prefix; the census value by sourcing the census file); one predicate `acct_parity` used for both the real and the
mutated copy.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | change `CF_VERIFY_ACCOUNT` to `ffff…` in a copy | RED |
| 2 | dispatch: the extractor finds no `readonly CF_VERIFY_ACCOUNT=` line (renamed key) | RED (empty never equals) |
| 3 | change the census literal `CF_TUNNEL_ACCOUNT_ID` to `ffff…` in a copy | RED |

Harness rows: the mutation must land (`cmp`), or the row fails.

### Guard 4 — terraform-target-parity script-planner census positive control

**Property.** The script-planner census finds a workflow that plans the main root only through a repo script.

**Assembly.** One named predicate `isScriptPlanner(workflowText, readScript)` extracted from the census filter; the
real-tree loop and the fixture rows both call it.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | fixture workflow calls `apps/web-platform/infra/scripts/x.sh` whose body runs `terraform plan` | predicate true (control passes); a predicate that always returns false makes it RED |
| 2 | fixture script with no terraform command | predicate false (near-miss stays false); a predicate that always returns true makes it RED |
| 3 | fixture planner script outside the main root | predicate false |

## Architecture Decision (ADR/C4)

### ADR

Amend nothing new: ADR-329 frontmatter `status: adopting` -> `accepted` (its own line 115 says the flip lands in the
cleanup PR; the 2026-12-01 amendment already scopes it to the zone split, R2 stays with #13199). No new ADR: the
deletion reverses no decision.

### C4 views

Read all three model files for this change. Elements touched: the Cloudflare external system (line 486, the
two-account description), the tunnel element (line 373), the `github -> resend` edge (line 1057, emitter count).
External actors: none added or removed (the migration added none). External systems: Cloudflare (both accounts),
Resend (one emitter fewer); no new vendor. Containers/stores: R2 state buckets unchanged (#13199). Access
relationships: unchanged. Edits per Q12, then `plugins/soleur/test/c4-count-parity.test.sh`,
`apps/web-platform/test/c4-code-syntax.test.ts`, `apps/web-platform/test/c4-render.test.ts`.

### Sequencing

None: the ADR flip is true at merge (zone split done; R2 amendment stays adopting).

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — infrastructure/tooling cleanup. The `expenses.md` edit restates an already
recorded $0 plan with its 2026-12-01 read and moves no money; the post-mortem flip is an engineering record.

## Out of Scope (each needs its own typed go naming the exact command, after merge)

- delete the old tunnel `fc4509ed…`; legacy-account object deletes; the old-zone Origin CA revoke; backup object
  deletes (`web-platform/backups/pre-cf-account-migration-*`); the Pages project `soleur-docs` delete; the
  `CF_ZONE_ID_PREV` / `CF_ACCOUNT_ID_PREV` Doppler deletes; the repo secret `CF_API_TOKEN` (#13169).
- #13298 (leaked-token alert), #13299 (app email obfuscation), the R2 move (#13199), Load Balancing (#13169).
- Nothing in the old zone or the legacy account is touched in this PR or by any command it runs.

## Acceptance Criteria

### Pre-merge

- [ ] AC1 residual sweep: `git grep -n -E 'cf-account-migration-imports|cf_migration_imports_enabled|cf_migration_import_app|cf-account-state-migrate|cf-account-migration-complete|cf-account-migrate\.yml|cf-account-migrate-alert|cf-account-migrate-job|cf-account-migrate-gate|test-cf-account-migration-bootstrap|cf-account-migration-bootstrap|CF_ACCOUNT_MIGRATION_BOOTSTRAP|20261120-013510-feat-one-shot-12931-cf-account-migration/bootstrap|cf-account-migrate\b|cf-tunnel-host-predelete|run_scope_probe|swap-0b|feat-one-shot-12931-cf-account-migration/bootstrap|tests/scripts/cf-account-migration-bootstrap|gated by the account-migration check|\bCFAM_|\bcfam_|CF account migrate' -- ':!knowledge-base/project' ':!knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md' ':!knowledge-base/engineering/architecture/decisions/ADR-329-*' ':!knowledge-base/engineering/operations/post-mortems/*'` prints only lines from an explicit allow-list the work phase writes into the PR body (file + content anchor + expected count; expected: the two trimmed suites' header lines that name the deletion as history; the `scripts/guard-vacuity-floor.test.sh` grounds paragraph for the predelete script, which that file's own rule keeps verbatim as promotion history (only `PROMOTED_FILES` loses the entry); and the `PJ_TRIPLES` history-comment line in `.claude/hooks/grep-q-pipe-guard.test.sh` that this PR prepends). Anything else is a failure; zero in `.github/`, `apps/`, `scripts/` (except the `guard-vacuity-floor.test.sh` grounds paragraph) and `plugins/`.
- [ ] AC2 every file in `## Files to Delete` is absent (`git ls-files <path>` prints nothing for each).
- [ ] AC3 `grep -c -e cf-account-migration -e cfam_ -e CFAM_ .github/actions/infra-credentials/action.yml` prints `0`; the action still parses (`python3 -c 'import yaml,sys; yaml.safe_load(open(sys.argv[1]))' .github/actions/infra-credentials/action.yml`); `git diff origin/main -- .github/actions/infra-credentials/action.yml` shows only the removed gate block, the line-106 output-description reword and the 245-249 reword.
- [ ] AC4 the four Phase 7 item 2 commands pass. What each proves: `validate` catches a dangling `var.`/`local.` reference ("Reference to undeclared input variable"); `test -filter=...web-hosts-eu-pin...` proves the remaining variable validations still hold. Neither catches a leftover `variables { cf_migration_imports_enabled = ... }` assignment (`terraform test` ignores an undeclared file-level variable silently); AC1's grep over `apps/` is the check for that.
- [ ] AC5 `bash tests/scripts/test-cf-account-migration-scope.sh` green on the rebased tree (after #13274), with the A12-total floor set to the loader calls measured on that tree (expected main's floor minus 2, i.e. 59 today), A12-floor `10`, A12-narrow-set 11 rows, the `MIXED_OK` stale-name check and every Guard 1 mutation row RED where expected.
- [ ] AC6 `bash tests/scripts/test-cf-account-migration-runbook.sh` green; every Guard 2 row and mutation present; its assertion floor re-measured.
- [ ] AC7 `bash tests/scripts/test-deploy-access-token-forget.sh`, `bun test plugins/soleur/test/invocation-axis.test.ts` (pins the runbook's `cf-token-scope` mention at `lines: 1`; Phase 5 must keep it there, else update the pin), `bash plugins/soleur/test/scripts-shard-manifest.test.sh`, `bash plugins/soleur/test/scripts-shard-totality.test.sh`, `bash plugins/soleur/test/regenerate-shard-manifest.test.sh`, `bash scripts/lint-orphan-test-suites.sh`, `bash apps/web-platform/infra/run-registered-suites.sh --enumerate` (infra manifest consistency), `bash apps/web-platform/infra/tunnel-origin-relative-ingress.test.sh`, `bash plugins/soleur/test/cf-token-scope.test.sh`, the vitest files `plugins/soleur/test/terraform-target-parity.test.ts` and `apps/web-platform/test/seo-config-rules.test.ts`, `bash scripts/guard-vacuity-floor.test.sh`, the two argv-bearer-sweep parts, `bash .claude/hooks/grep-q-pipe-guard.test.sh`, the fixture-relative-assert suite, `bash plugins/soleur/test/merge-effect-class-parity.test.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh` all green, run by name.
- [ ] AC8 C4: `bash plugins/soleur/test/c4-count-parity.test.sh` green; `model.likec4.json` regenerated; `apps/web-platform/test/c4-canonical-mirror.test.ts`, `c4-code-syntax.test.ts` and `c4-render.test.ts` green.
- [ ] AC9 runbook: the banner, Ids-table cell, Halt stop sentence, the Phase 5 list in the ordered form of Phase 5 item 4, Phase 3 step 5 prerequisites and the token-done citations are present; the `verdict=cf-account-migration-in-progress` trigger is gone.
- [ ] AC10 post-mortem: `status: resolved` in frontmatter and `## Status`; the recovery timestamps of Phase 6 item 1 present verbatim; action items exactly: #12931 resolved with PR numbers, #12982 and #12983 unchanged, #12988, #13301 and #13302 open.
- [ ] AC11 `git diff -U0 origin/main...HEAD -- knowledge-base/engineering/architecture/decisions/ADR-329-cloudflare-zone-resources-live-on-the-soleur-account-r2-stays.md | grep -E '^[-+][^-+]'` prints exactly `-status: adopting` and `+status: accepted`.
- [ ] AC12 `git diff -U0 origin/main...HEAD -- knowledge-base/operations/expenses.md | grep -E '^[-+]' | grep -vE '^(---|\+\+\+) ' | grep -vF '| soleur.ai | Cloudflare | domain |'` prints nothing; `git diff --quiet origin/main...HEAD -- knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` exits 0; `git diff -U0 origin/main...HEAD -- plugins/soleur/agents/engineering/infra/infra-security.md | grep -E '^[-+][^-+]' | grep -vF 'Zone and account IDs (canonical source'` prints nothing.
- [ ] AC13 PR body has `Ref #12931` and `Ref #13199`, no `Closes`/`Fixes`/`Resolves` for #12931, the call-site list (collapsed), the pointer to runbook Phase 5, the "After merge" section and the overlap note.
- [ ] AC14 every PR CI job that plans `apps/web-platform/infra` printed a positive `Plan:` or `No changes.` line after a successful credentials step, and none shows a `cloudflare_*` action or `will be imported`; no `[skip-web-platform-apply]` in any commit body.

### Post-merge

- [ ] AC15 the merge rode a merge-queue window with no #13169 commit in it.
- [ ] AC16 the push-triggered `apply-web-platform-infra.yml` run of the merge commit, anchors first: its `headSha` equals the merge sha; the step `Load infra credentials (tiered)` concluded `success`; the `apply` job's plan step printed a `Plan:` line or `No changes`. Only then do the absences count: no `cloudflare_*` action, no `will be imported`, no `cf-account-migration-complete` line. Run id and result posted on #12931 in plain words (nothing changed for users; #13199 may start). A run that fails before the plan prints satisfies nothing; route it per Phase 7 item 4.
- [ ] AC17 the merge sha recorded on #13199 as the start gate for the R2 move.
- [ ] AC18 the first `scheduled-terraform-drift.yml` web-platform run whose head contains the merge sha prints a positive `Plan:` / `No changes.` summary and shows no `cloudflare_*` action and no `will be imported`. This is the full-root read: four import targets (`cloudflare_record.dkim_resend_inbound`, `mx_receiving_inbound`, `mx_send_inbound`, `spf_send_inbound`) are outside the apply's `-target` list, so AC16 alone cannot see them. Posted on #12931.
- [ ] AC19 `variables.tf` also wakes `registry-host-replace-dispatch.yml` on push; its gate run of the merge commit logs `deliver=false` (no `render_changed=true`): the removed variables are not in the registry render.

## Test Scenarios

- Given the deletion set is removed, when `terraform validate` runs on `apps/web-platform/infra`, then it passes (unit).
- Given the predicate step is gone, when the scope suite drives every narrow call through the action's real load body under a stub doppler, then each narrow load exits 0 and a wrong token fails the load (integration).
- Given `canary-status.yml` gains the cutover mixed shape, when check (12) runs, then A12-narrow-jobs is RED (unit, mutation).
- Given the runbook's Pages item is moved above the backup item, when the runbook suite runs, then the order row is RED (unit, mutation).
- Given `CF_VERIFY_ACCOUNT` is mutated in a copy, when AC5 runs, then it is RED (unit, mutation).
- Given a fixture workflow runs a root-planning script, when the target-parity census runs, then the positive control finds it; given a near-miss, it does not (unit).
- Given the merge commit, when its apply run plans, then there is no `cloudflare_*` action (post-merge read; integration).

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only stub text, or omits the threshold
  fails `deepen-plan` Phase 4.6. This one sets `none` with a scope-out reason because it touches `apps/*/infra/`.
- The scope-suite trim waits for #13274. Do not hand-port #13274's check (12) fix into this branch.
- `PJ_TRIPLES`, `MIN_ASSERTIONS`, `S4_SCALLS_FLOOR`, `TEST_FLOOR`, A12 floors and the shard manifests are counts: recompute each
  from its own recipe after the deletions, never by subtracting from memory; #13169 moves some of the same counts,
  so the second PR to land re-derives them.
- `model.likec4.json` is generated: on any rebase take main's copy and regenerate.
- The KEEP files carry sha pins (`P5-MANIFEST`, `<file> sha256=`); a comment edit there breaks a pinned suite.
- No local command in this work prints a token value; any local script run filters `::add-mask::` lines.
