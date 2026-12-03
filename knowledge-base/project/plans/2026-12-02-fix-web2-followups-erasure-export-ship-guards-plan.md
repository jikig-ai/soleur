---
title: "fix: web-2 serving-history follow-ups (cross-host erasure, encrypted worktree root, export fallback, ship guards)"
date: 2026-12-02
slug: fix-web2-followups-erasure-export-ship-guards
branch: feat-one-shot-web2-followups-erasure-export-ship-guards
issue: 13364
closes: [13373, 13384]
refs: [13364, 13366, 13365, 13351, 12986]
type: fix
priority: p1
lane: cross-domain
domains: [engineering, legal, product]
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
pr: 13387
---

# fix: web-2 serving-history follow-ups

## Enhancement Summary

**Deepened on:** 2026-12-02
**Sections enhanced:** 7 (Phase 2, Phase 3, Phase 4, Research Reconciliation, Files to Edit, Risks, Acceptance Criteria)
**Passes run:**
- halt gates 4.6–4.13, all passing;
- a precedent-diff pass (4.4);
- a verify-the-negative pass and a post-edit self-audit pass (4.45);
- a live citation check (issues, rule ids, paths, ADR and migration ordinals).

### Key Improvements
1. Precedent diff against mig 182, `fetchFromGitData`, the `server/index.ts` pollers and `lib/tmp-classify.sh`. Concrete gaps were closed:
   - `describeHostIdentity()` throws in production, so it now sits in a `try/catch`;
   - the pause flag must be registered in `RUNTIME_FLAGS` and read with `ANON_IDENTITY`;
   - `fetchWorkspaceForExport` needs `userId`, a `git init`, `--update-shallow` and an explicit `store_disabled` result;
   - the move uses `mv -n` plus a post-check;
   - migration 195 gets a refusing `.down.sql`, a `requested_at` index and an rls-fuzz test.
2. Wording left from before the ledger redesign was cleared in about 20 places: "pending row" and "claim/resolve" language, `pipeline-tally.sh` listed as edited, "two new alert rules", and the escalation spelling.
3. Citations were corrected:
   - #8136 was mis-cited and is dropped;
   - #13159 and #4891 are marked closed;
   - the preflight probe-baseline test lives under `plugins/soleur/test/`.

### New Considerations Discovered
- All 12 negative claims about current code checked out against the code. None was contradicted.
- The per-host done rows with `finalize(p_roster)` and the in-process per-host erasure loop have no precedent in the repo. They are called out in Risks for reviewer scrutiny.
- ADR-338 and migration 195 were still free on every `origin/*` ref on 2026-12-02.

## Overview

This plan resolves the six follow-ups filed after the web-2 November serving-history correction
(PR #13348): two ship-pipeline defects (#13373, #13384), three P1 data-protection defects on the
web platform (#13364 cross-host erasure, #13365 working copies on the unencrypted root disk,
#13366 data export silently missing workspace files), and the pre-dispatch gate for the next
web-2 serve (#13351). The operator authorization tracked at #12986 is referenced, not closed.

**Closure:** this PR closes #13373 and #13384. #13364 and #13366 are `Ref` only: they close after
the post-deploy evidence and the follow-up docs PRs (CLO L2/L4). #13365 is carved out to its own
follow-up PR (CTO Q4/S1). #13351 and #12986 are `Ref` only. Spec lacks valid lane: — defaulted to
cross-domain (TR2 fail-closed).

## Research Insights

### Premise Validation (Phase 0.6)

- All six cited issues are OPEN (`gh issue view`, 2026-12-02): #13373, #13384, #13364, #13365,
  #13366, #13351. #12986 is OPEN, an operator authorization (`decision-challenge`,
  `action-required`), and is referenced only. Its item 1 (T9 redeploy) was already dropped as
  unnecessary on 2026-11-29. Items 2 and 3 (the serve dispatch and one chat turn) still stand, and
  they wait on #12983 (still open) as well as on this PR. #13159 (web-2 LUKS evidence RED) is closed.
- `collision-precheck.sh` for each issue: `prs=none`. The foreign hits are generic `test-all.sh`
  processes in two unrelated worktrees (`agent-a68996e02666bae44`, `feat-one-shot-doppler-json-guard`).
  No live duplicate of this work exists.
- **Stale or partly wrong issue claims (reconciled below):**
  - #13384 says `run-health-emit.sh --discover` "found no ledger for the run". In fact `--discover`
    is a self-test: it writes and seals a run in a mktemp dir and prints `ok`
    (`plugins/soleur/scripts/run-health-emit.sh`, the `--discover` branch). It never resolves a run.
    ship/SKILL.md never calls run-health-emit.
  - #13384 proposes `--pr`/`--branch` for `pipeline-tally.sh`, but that script already has `--branch`
    on `init|incr|show|gate`. The detached-worktree failure comes from the key
    (`_tally_paths()` falls back to the literal `HEAD`), not the storage directory, which is shared
    through `git-common-dir`.
  - #13373 line anchors hold. `_drop_flag_values()` is at `ship-kb-archive-gate.sh:473`. The census is
    `_pos_scan=$(awk …)` at `:830`. The second-positional deny text is at `:805`. The issue does not
    mention that the auto-close hook's own deny text (`pre-merge-auto-close-scan.sh` "Fix:" paragraph,
    about `:365`) *prescribes* the `--body-file` override as the remedy. Under the live merge queue
    plus `COMMIT_MESSAGES`, that advice is false, so it must change too.
- Live repo settings, read with read-only `gh api` by the research agent: `repos/jikig-ai/soleur`
  returns `squash_merge_commit_message: COMMIT_MESSAGES`, and `rules/branches/main` lists a
  `merge_queue` rule. This confirms #13373's second finding.

### Property List (Phase 0.6b)

- P1 (#13373): a `gh pr merge` command that the ship protocol documents, or that a deny message
  prescribes, passes both PreToolUse hooks whenever its commit surface is clean. Each hook parses
  `--body-file <p>`, `--body-file=<p>` and `-F <p>` the same way.
- P2 (#13373): the auto-close scanner never clears a merge on the strength of a surface that will not
  reach `main`. The PR's commit bodies are always scanned, even if a clean `--body-file` is given (CTO Q7).
- P3 (#13384): a feature run's ledger and tally survive until ship close-out seals them, and the
  close-out resolves *this* run's PR, branch and tally from a detached worktree.
- P4 (#13364): an Art. 17 deletion reaches every web host that holds, or can hold, the user's working
  trees. A host that misses it raises an alert, and the user is never told "deleted" while a copy
  survives without the gap being recorded.
- P5 (#13365): a workspace working copy is written only to LUKS-backed storage on every web host. A
  host where that does not hold refuses to start serving. **Carried by PR-3 (#13365), not this PR.**
- P6 (#13366): a data export either contains the subject's workspace files or carries a named,
  user-visible skip that is mirrored to Sentry. It never omits them silently.
- P7 (#13351): `cf-lb-overlay.yml mode=serve` refuses mechanically unless a CLO pre-dispatch audit is
  filed for that dispatch, and the `mode` description names the runbook heading.

### Cut List (Phase 0.6b)

- `pipeline-tally.sh --branch` (#13384 fix 2): already on main. Cut. Only the ship close-out call
  sites must pass it.
- `run-health-emit.sh --discover` repair (#13384 symptom 1): not a defect, since it is a self-test.
  Cut. The ledger-loss property is P3, carried by the cleanup-merged change.
- A new shared hook argv library (`.claude/hooks/lib/merge-args.sh`) for #13373: cut unless the CTO
  rules otherwise. `_drop_flag_values` already exists in `ship-kb-archive-gate.sh` (only there;
  no T43 parity covers it). Reusing it inside the census is the smallest fix
  that buys P1.

### Codebase findings (file: content anchor)

**Ship hooks (#13373)**
- `.claude/hooks/pre-merge-auto-close-scan.sh`: the `BODY_OVERRIDE=$(grep -oE
  '(^|[[:space:]])(--body-file|-F)[[:space:]]+[^[:space:]]+'` override block. The `=` form never
  matches, so the hook falls back fail-closed to `git log origin/main..HEAD --format=%B`. The hook
  makes no `gh api` call for repo merge settings. `GH_DEADLINE` is 8 s, and `gh_budget` wraps gh
  calls. Tests are in `.claude/hooks/pre-merge-auto-close-scan.test.sh`: `run_case()` with a
  `.binstub` gh stub, and squash-override cases T24–T30, all in the space form.
- `.claude/hooks/ship-kb-archive-gate.sh`: `_drop_flag_values()` (`-t/--subject`, `-b/--body`,
  `-F/--body-file`, `-A/--author-email`, `--match-head-commit`) is applied only to `_ptr_args` for the
  `-R` check. The `_pos_scan` census and the `--match-head-commit` second-positional branch both
  consume raw `_scan_args`. Tests are in `.claude/hooks/ship-kb-archive-gate.test.sh`
  (`g1_run`/`g1_deny`/`g1_pass`, and T92 for `-R` in value flags). `pre-merge-rebase.sh` does not carry
  `_drop_flag_values` (T43 pins only the `_repo_*` resolver helpers; verified 2026-12-02).
- `plugins/soleur/skills/ship/SKILL.md` arms `gh pr merge <number> --squash --auto
  --match-head-commit "${H:?…}"`, with no `--body-file`. The same arm appears in
  `plugins/soleur/skills/review/references/review-evidence-comment.md`.

**Run-health ledger (#13384)**
- `plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh` `cleanup_merged_worktrees()` has no
  awareness of `.soleur/runs`. Its skips are: active session, `is_lease_active`, recent commit
  (<10 min), tip not in merged head, and `git status --porcelain`. `.soleur/` is gitignored, so an
  unsealed ledger does not trip the dirty check. Tests are in
  `plugins/soleur/test/worktree-manager-cleanup-merged-*.test.sh` (mktemp real-git fixtures).
- The seal is the top-level boolean `sealed` in `run_health.json` (`run-health-emit.sh --seal`,
  `schema_version: 1`). `RUN_DIR=.soleur/runs/<branch>-<utc>` is worktree-relative
  (`plugins/soleur/skills/one-shot/references/run-health-schema.md`). It is also recorded as
  `run_health_dir:` in `knowledge-base/project/specs/<branch>/session-state.md`.
- `plugins/soleur/scripts/completion-floor.sh` accepts only `--phase`/`--root`. `BRANCH` comes from
  `git branch --show-current`, which is empty when detached. `EXTRA_PR` is an env override, used in
  `check_ship`. ship/SKILL.md's close-out (`completion-floor.sh --phase ship`) and
  `ship/references/pipeline-tally-render.md` (`pipeline-tally.sh show`) pass neither a PR nor a
  branch.

**Cross-host erasure (#13364)**
- `apps/web-platform/server/account-delete.ts`: the comment "deleteWorkspace reaps EVERY tenant root
  (WORKSPACES_ROOT/<id> and WORKTREE_ROOT/<id>, #8211) on THIS host". `removeGitDataRepo` returns an
  outcome that feeds the durable git-data ledger (`supabase/migrations/182_git_data_erasure_pending.sql`,
  `git_data_erasure_owner_gone` RPC) and the re-drive cron
  (`server/inngest/functions/cron-git-data-erasure-redrive.ts`). That ledger, its owner-gone proof and
  its Sentry alert (`infra/sentry/issue-alerts.tf` `art17_*` rules) are the in-repo precedent for a
  pending-erasure reconciler.
- `server/workspace.ts` `deleteWorkspace` / `removeWorkspaceDirAsync` / `REAP_DEADLINE_MS`, and
  `server/workspace-resolver.ts` `workspaceReapRoots()` (raw, flag-independent roots).
- `server/host-roster.ts` `loadHostRoster()` reads `SOLEUR_HOST_ROSTER` (web-1/web-2 to private IP).
  `server/host-identity.ts` provides `resolveHostId()`. `worktree_write_lease` (mig 116) records
  `host_id` per (workspace, worktree), tombstoned and never deleted.
- Every web host runs the app container. web-2 runs it at LB weight 0, because deploys fan out to both
  hosts. In-process periodic tasks already exist (`proxy-listener-status.ts`, `quiet-window.ts`, and
  the DSAR poller in `dsar-export.ts`).

**Working-copy placement (#13365)**
- `server/workspace-resolver.ts`: `WORKTREE_ROOT_DEFAULT = "/var/lib/soleur/worktrees"` and
  `getWorkspaceWorktreeRoot()` (flag-collapsed), plus the raw `workspaceTenantDenyRoots()`.
- `apps/web-platform/Dockerfile`, comment above `useradd`: "nothing is mounted there (the tree sits in
  the container's writable layer and is discarded at redeploy)". `git-data-flag-precheck.sh`
  `WORKTREE_ROOT_WRITABLE` parses that Dockerfile line and `WORKTREE_ROOT_DEFAULT`.
- `apps/web-platform/infra/ci-deploy.sh`: the canary and prod `docker run -d` bind only
  `/mnt/data/workspaces:/workspaces`, the plugin mount, `inngest-ca.pem` and egress-tokens.
  `infra/cloud-init.yml` (the first-boot `docker run`) has the same set.
- `infra/cloud-init.yml`: boot refuses unless `findmnt -no SOURCE /mnt/data` is
  `/dev/mapper/workspaces` (`soleur-boot-emit workspaces_luks_not_mounted fatal; poweroff -f`).
  sudoers allows the deploy user exactly `chown 1001:1001 /mnt/data/workspaces`. The volume is
  `var.volume_size` (20 GB default), shared with `/workspaces`. ENOSPC history: PR #4886 and issue #4891 (closed).
- SDK session transcripts live in the container HOME (`~/.claude/projects`,
  `server/agent-runner-sandbox-config.ts` `sessionTranscriptDirs`). `server/home-census.ts` says that
  HOME "is the container's writable layer; it is wiped when the container is recreated". This is the
  same root-disk class as #13365, and it is the source of the cross-host "Persisted session has zero
  messages" (`server/agent-prefill-guard.ts`, op `prefill-guard-empty-history`) named in #13351.
- `server/inflight-checkpoint.ts` writes `refs/checkpoints/<conversationId>` in the local clone.
  `server/git-data-replication.ts` `gitDataPushRefspecs` pushes only `heads/*`, `tags/*` and
  `soleur-store-tip-*`, so **checkpoint refs are not replicated and die at `docker rm`.** This
  answers #13365's second required read from code (recorded on the issue at work time).

**Data export (#13366)**
- `server/dsar-export.ts`: `resolveDsarWorkspacePath` returns `workspacePathForWorkspaceId(subjectUserId)`.
  When `stat` fails or the path is not a directory, `enumerateWorkspaceFiles` returns
  `{ included: [], skipped: [] }` with no skip recorded. `WorkspaceSkip.reason` is
  `"symlink_rejected" | "inode_mismatch"`, and skips land in the manifest `excluded_files`.
- The export worker is an in-process poller on **every** host (`claim_next_dsar_export_job` in a
  `setInterval`), so an export can run on a host that never held the subject's working copy. That
  includes web-2 at weight 0.
- Store access: `server/git-data-client.ts` (`authorizeGitDataAccess`, `fetchFromGitData`,
  `gitDataFetchRefspecs`) and `server/ensure-workspace-repo.ts`. The store keeps each worktree's
  heads under `refs/soleur/worktrees/<worktreeId>/heads/*`.

**Pre-dispatch gate (#13351)**
- `.github/workflows/cf-lb-overlay.yml` `ga_pool_update` job. Serve-only steps: "§(c) gate chain
  (serve mode only …)", "per-instance soak grader (serve only)", "web-2 health precondition" and
  "relay bind probe (serve only)". The `mode` input description does not name the legal heading.
- Runbook heading, verbatim: `### Legal condition for every web-2 weight>0 dispatch (#13173)` in
  `knowledge-base/engineering/operations/runbooks/cf-lb-a-record-gaplessness-verify.md`. It names
  the file convention `knowledge-base/legal/audits/<YYYY-MM-DD>-clo-predispatch-<issue>.md`, says
  any `unclassified` row holds the dispatch, and ends "This condition is prose only … Enforcement is
  tracked in #13351". No `*-clo-predispatch-*.md` file exists yet.
- `tests/scripts/test-cf-lb-overlay-gate.sh` pins the `ga_pool_update` ordered step list and each
  step's `if:` literal, so a new step must be added there. `apps/web-platform/infra/lb-weight-gate.test.sh`
  counts `web2_lb_weight`/`WEB2_LB_WEIGHT` tokens in the workflow, so the new step must not add any.

### Institutional learnings applied

- `knowledge-base/project/learnings/2026-12-02-the-volume-monitor-proved-the-volume-not-where-the-data-lived.md`:
  an encryption claim is a claim about where data is *written*. Verify the path resolver and the bind
  mount, not the volume monitor. This shapes the #13365 guard.
- `knowledge-base/project/learnings/2026-07-03-container-deep-readiness-st-dev-inert-use-write-probe.md`:
  inside the container, `st_dev(/workspaces) !== st_dev(/)` is always true under a bind mount, so only
  a host-side `findmnt` chain or a write probe proves placement. The #13365 refuse-to-serve check must
  not be an in-container `st_dev` compare.
- `knowledge-base/project/learnings/2026-10-09-an-erasure-guard-scoped-to-one-directory-missed-the-second-writer-and-residue-windows-keyed-on-merge-dates.md`
  and `2026-07-29-every-guard-i-fixed-this-session-was-narrower-than-the-claim-it-carried.md`:
  derive an erasure guard's scope from every writer of the identifier, and date residue windows from
  instance lifecycle, not merge dates. This applies to #13364 (WORKSPACES_ROOT, WORKTREE_ROOT,
  move-aside `*.orphaned-<ts>` dirs, and HOME session transcripts).
- `knowledge-base/project/learnings/runtime-errors/posix-rename-mv-aside-root-owned-workspace-files-20260406.md`:
  a move-aside leaves `<path>.orphaned-<ts>`, which holds user data, so the per-host reap must cover it.
- `knowledge-base/project/learnings/2026-07-24-guest-luks-store-must-gate-consumer-on-mount-and-guard-suite-must-pin-fail-loud-semantics.md`:
  gate the consumer on `findmnt`, and pin exit-code semantics with flip mutations.
- `knowledge-base/project/learnings/2026-06-29-auto-closes-meta-content-in-commit-body-trips-github-autoclose-on-hand-rolled-merge.md`:
  squash subject and body become the merge commit, so meta-content about closing trips the keywords.
- `knowledge-base/project/learnings/2026-04-21-concurrent-cleanup-merged-wipes-active-worktree.md`:
  precedent for a cleanup-merged skip predicate.
- `knowledge-base/project/learnings/2026-06-15-two-legal-mirror-gates-and-always-build-mcp-registered-list-desync.md`
  and `2026-05-29-legal-doc-triple-lockstep-and-rpc-grants-invoker-before-definer.md`: legal canonical
  and mirror edits need both `check-tc-document-sha.sh` and `legal-doc-consistency.test.ts`, plus the
  full suite.
- `knowledge-base/project/learnings/2026-08-20-my-correction-pr-published-three-new-false-statements.md`:
  a correction or revert PR is the highest-risk place to publish a new false statement, so enumerate
  every claim row before reverting.

### CLAUDE.md / AGENTS.md conventions in play

`hr-prod-host-config-change-immutable-redeploy`, `hr-all-infrastructure-provisioning-servers`,
`hr-no-ssh-fallback-in-runbooks`, `hr-observability-as-plan-quality-gate`,
`hr-gdpr-gate-on-regulated-data-surfaces`, `hr-menu-option-ack-not-prod-write-auth` (the serve
dispatch and any volume wipe stay operator holds), `cq-silent-fallback-must-mirror-to-sentry`,
`cq-write-failing-tests-before`, `wg-use-closes-n-in-pr-body-not-title-to`, and
`hr-technical-fork-is-not-an-operator-question`.

### Related issues

#12986 (Ref only), #13173 / PR #13348 (origin), #12983 (CPO/CLO re-ruling), #13350 (counsel Q1–Q4,
record side of #13366), #13352 (web-2 request-row alert), #2607 (orphaned-workspace GC), #8095
(move-aside retention), #9066, #4891 (dedicated volume, closed), and #3655 (auto-close scanner origin).

## Research Reconciliation — Spec vs. Codebase

| Issue claim | Codebase reality | Plan response |
|---|---|---|
| #13384: `run-health-emit.sh --discover` "found no ledger for the run" | `--discover` is a self-test that seals a mktemp run. It never resolves a run, and ship never calls it. | Not a defect. The ledger-loss property (P3) is fixed in `cleanup-merged`, not in `--discover`. |
| #13384: add `--pr`/`--branch` to `pipeline-tally.sh` | `--branch` already exists on `init\|incr\|show\|gate`. Detached runs key on the literal `HEAD`. | `pipeline-tally.sh` is not changed (CTO B-5). Ship's close-out passes `--branch` to it. `--pr` is not added there. |
| #13384: `completion-floor.sh` "failed `pr-merged` until `EXTRA_PR` was set" | Confirmed: only `--phase`/`--root`. `BRANCH` is empty when detached. | Add `--pr`/`--branch`, keep `EXTRA_PR` as a fallback, and pass both from ship's close-out. |
| #13373: a `--body-file` override "may not reach main" | Confirmed live: `squash_merge_commit_message=COMMIT_MESSAGES` plus a `merge_queue` rule on `main`. The auto-close deny text *prescribes* `--body-file` as the remedy. | Always scan both surfaces (CTO Q7) and rewrite the deny text's remedy to a message-only history rewrite. |
| #13364: "a deletion handled by web-1 never reaches web-2" | Confirmed: `deleteWorkspace` reaps this host's roots only. There is no cross-host channel for it, and Inngest calls one SDK URL. | A request ledger with per-host done rows, a per-host in-process reconciler and a report-only orphan sweep (CTO Q2, B-3). |
| #13365: "nothing is mounted at WORKTREE_ROOT" | Confirmed (`Dockerfile` comment, `ci-deploy.sh` and `cloud-init.yml` `docker run` binds). Session transcripts in `$HOME/.claude/projects` share the root-disk class, and the issue does not name them. | Deferred to the PR-3 follow-up one-shot on #13365 (CTO Q4/S1). The plan records the ruled design on #13365. |
| #13366: "export does not read the git-data store" | Confirmed. Also, the export poller runs on every host (web-2 included), so even a present working copy can be the wrong host's, or stale. | Store-built export unless this host holds the live lease (CTO Q3). |
| #13351: closes when "the runbook condition holds for the next weight>0 dispatch" | That closure depends on a future dispatch event, a CLO audit and a counsel answer or owner decline. A merge cannot satisfy it. | This PR ships the mechanical gate (R5) and the session-continuity ruling. #13351 is `Ref`, not `Closes`. |

## Problem Statement

Four production defects found while correcting the web-2 serving history block the operator's #12986
decision, or block arming the next PR safely:

1. **Erasure is host-local (#13364, P1).** `POST /api/account/delete` confirms deletion while the
   user's working trees can survive on another web host (web-2's LUKS volume 107059048 was populated
   2026-11-09..10, and any web host's `WORKTREE_ROOT`). This is an Art. 17 / Art. 5(1)(e) gap. The
   public text (DPD §10.3(b)) is currently qualified to say so.
2. **The export can omit every workspace file silently (#13366, P1).** Since the 2026-11-05 store flip,
   an export that runs on a host without the subject's working copy returns zero workspace files and
   records nothing. This is an Art. 15/20 gap, and Art. 30 PA-36 (h) required it to be closed or
   disclosed before the cutover.
3. **The next web-2 serve is gated in prose only (#13351).** No workflow step reads the CLO
   pre-dispatch file.
4. **Two ship-pipeline defects (#13373, #13384).** No `--body-file` spelling passes both PreToolUse
   hooks, and the scanner can clear a merge on a surface that never reaches `main`. Separately,
   `cleanup-merged` destroys an unsealed run-health ledger before ship close-out can seal it.

#13365 (working copies on the unencrypted root disk) is in scope of the ask but ships as a separate
PR (see `## Scope Check` → Split Assessment for the reviewer-grade reason).

## Proposed Solution

One PR (#13387) carries five issues in six phases, each independently testable. #13365 gets a
follow-up one-shot whose design is already ruled (Phase 7 records it on the issue).

### Phase 1 — #13373: both merge hooks agree on `--body-file`, and scan both surfaces

Files: `.claude/hooks/pre-merge-auto-close-scan.sh`, `.claude/hooks/pre-merge-auto-close-scan.test.sh`,
`.claude/hooks/ship-kb-archive-gate.sh`, `.claude/hooks/ship-kb-archive-gate.test.sh`,
`.claude/hooks/pre-merge-rebase.sh` (parity only, if a shared helper changes).

1. **RED first** (`cq-write-failing-tests-before`). Add fixture rows for `--body-file <p>`,
   `--body-file=<p>`, `-F <p>` and `-F<p>`, each with and without `--match-head-commit "$H"`, and each
   with the PR number before and after the flag:
   - in the KB gate (`g1_pass` for the clean archive case);
   - in the auto-close scanner (a clean body file + a contaminated branch body → DENY; a contaminated
     body file + clean branch bodies → DENY; both clean → PASS).
2. `ship-kb-archive-gate.sh`: run `_drop_flag_values` over `_scan_args` before the `_pos_scan` census
   (`_pos_scan=$(awk …)`) and before the `--match-head-commit` second-positional check (the
   `MERGE_TARGET_WHY="a second positional beside the bare PR number…"` branch). `_drop_flag_values`
   must also drop the value glued in `--body-file=<p>` / `-F<p>` forms. Today those pass only because
   they start with `-`. **No T43 parity applies** (sharp-edges pass, verified 2026-12-02):
   `_drop_flag_values` exists only in `ship-kb-archive-gate.sh`, and `t43_resolver_parity` pins only
   the `_repo_*`/`_strip_repo_flags` helpers. `pre-merge-rebase.sh` is not edited.
3. `pre-merge-auto-close-scan.sh`: parse all four spellings into `BODY_OVERRIDE`. Then, **always**
   scan the PR's commit bodies **in addition to** the body file, never instead of it (CTO Q7). Extend
   the hook's existing `gh pr view "$PR_REF" --json title,body` call to `--json title,body,commits`,
   and scan each commit's `messageHeadline` plus `messageBody`. Today the bodies come from
   `git log origin/main..HEAD`, which reads the current directory's `HEAD`, not the PR being merged.
   A failed read, or a `commits` array that is missing or of length 0, **denies**
   (`reason=commit_bodies_unreadable`). A commit whose body is empty is normal and does not deny.
   Today a failed read prints a notice and continues, which is fail-open (sharp-edges pass). `COMMIT_SURFACE` names both surfaces in the deny output. Delete
   the "branch commit bodies do not reach main on a squash merge" notice. Rewrite the deny message's
   "Fix:" paragraph: a stale keyword in a commit body is fixed by a message-only history rewrite
   (tree unchanged) and a force-push of the feature branch. The paragraph must stop prescribing
   `--body-file` as a sufficient remedy. Cite the live `COMMIT_MESSAGES` + merge-queue settings in the
   header comment, dated 2026-12-02, with the `gh api` read that showed them.
4. No `gh api` call at hook time (CTO Q7). The 8 s `GH_DEADLINE` budget is unchanged.

### Phase 2 — #13384: run ledgers survive cleanup, and close-out resolves the right run

Files: `plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh`,
`plugins/soleur/test/worktree-manager-cleanup-merged-*.test.sh` (new case file
`plugins/soleur/test/worktree-manager-cleanup-merged-run-ledger.test.sh`),
`plugins/soleur/scripts/completion-floor.sh`, `plugins/soleur/scripts/completion-floor.test.sh`,
`plugins/soleur/skills/ship/SKILL.md`, `plugins/soleur/skills/ship/references/pipeline-tally-render.md`,
`plugins/soleur/skills/one-shot/references/run-health-schema.md`.

1. RED tests:
   - a merged worktree holding `.soleur/runs/<run>/run_health.json` (sealed and unsealed variants) is
     reaped, and afterwards the ledger exists byte-identical under the shared root;
   - a pre-existing ledger with the same run name at the destination is never overwritten: the
     incoming one is moved as `<name>-dup-<N>` (CTO B-6), and the worktree is still removed;
   - ship's close-out with a detached HEAD (`git rev-parse --abbrev-ref HEAD` prints `HEAD`) refuses
     with a named reason before calling the tally;
   - `completion-floor.sh --phase ship --pr N` passes `pr-merged` from a detached checkout.
2. `cleanup_merged_worktrees()`: before `git worktree remove`, move every `<wt>/.soleur/runs/*`
   directory to **`$(_session_state_root)/runs/`** (`plugins/soleur/scripts/lib/session-state.sh`;
   it resolves to `<git-common-dir>/soleur-session-state`). That is the one shared root, named in one
   constant and used by item 4b, `run-health-schema.md`, ship's ledger lookup and Guard 3 row 6. When
   the helper returns its `/tmp/soleur-session-state-orphan` fallback, prints an empty string (a
   failed `cd -P`), or the library is missing (`_SS_LIB_MISSING`), refuse the move and skip the
   worktree. `SOLEUR_SESSION_STATE_ROOT` is honoured as the helper already does. If the destination name exists, use the first free `<name>-dup-<N>` (CTO B-6: skipping
   would pin every later worktree, because one-shot's seat-liveness writes
   `.soleur/runs/${RUN_ID:-default}`). Then move with the verified no-clobber idiom from
   `plugins/soleur/scripts/lib/tmp-classify.sh`: pick the name with `while [[ -e "$dest" || -L "$dest" ]]`,
   run `mv -n -- "$src" "$dest"`, then require `[[ ! -e "$src" && -e "$dest" ]]`, because `mv -n` exits 0
   even when it skips. `mv` already handles a cross-filesystem move. Never overwrite. If the move itself fails, skip the worktree and do NOT remove it, printing
   `(skip) run ledger not relocatable: <reason>` on the cleanup output where the operator sees it.
   Shared-root retention (pruning old sealed ledgers) is not in this PR. It is tracked in #13398.
3. `completion-floor.sh`: accept `--pr <N>` and `--branch <b>`. Precedence is `--pr` > `EXTRA_PR` >
   `gh pr list --head "$BRANCH"`. When detached with neither, fail with a named reason instead of
   passing an empty `--head`.
4. `pipeline-tally.sh` is **not changed** (CTO B-5). Ship's close-out sets
   `BRANCH=$(git rev-parse --abbrev-ref HEAD)` at both of its sites. On a detached HEAD that prints
   `HEAD`, not an empty string. Both sites therefore check `[[ -n "$BRANCH" && "$BRANCH" != HEAD ]]`,
   falling back to `gh pr view "$PR" --json headRefName`, and refuse with a named reason if neither
   gives a branch. They then always pass `--branch "$BRANCH"`. Every other tally caller is untouched:
   `stop-hook.sh`, `run-health-emit.sh`, `write-budget-marker.sh`, and merge-pr's `gate … || true`.
4b. The one-shot seal step (`run-health-schema.md`, `--run-dir "$RUN_DIR"`) resolves `RUN_DIR` at the
   shared root when the worktree copy is absent, because the ledger may have been relocated by
   `cleanup-merged`. Add a Guard 3 row for this.
5. `ship/SKILL.md` close-out: pass `--pr "$PR" --branch "$BRANCH"` to `completion-floor.sh`, and
   `--branch "$BRANCH"` to `pipeline-tally.sh show` (`references/pipeline-tally-render.md`). Then
   discover the ledger at the shared root (`$(_session_state_root)/runs/`) as well as the worktree.
   In a detached close-out, `$BRANCH` comes from `gh pr view "$PR" --json headRefName`, and the
   ledger is selected by the exact `run_health_dir` recorded in the spec's `session-state.md`, never
   by a `<branch>-*` glob that could match several runs (spec-flow P2-10).

### Phase 3 — #13364: cross-host workspace-tree erasure (ledger, per-host reconciler, report-only sweep)

Files to create:
- `apps/web-platform/supabase/migrations/195_workspace_tree_erasure_ledger.sql` and `.down.sql`. The
  ordinal is provisional: re-check the next free number against `origin/main` at work time.
- `apps/web-platform/server/workspace-tree-erasure-ledger.ts` (RPC wrappers, mirroring
  `server/git-data-erasure-ledger.ts`).
- `apps/web-platform/server/workspace-tree-erasure-reconciler.ts` (the per-host in-process loop and
  the report-only orphan sweep).
- `apps/web-platform/test/workspace-tree-erasure-reconciler.test.ts`,
  `apps/web-platform/test/supabase-migrations/195-workspace-tree-erasure-ledger.test.ts` and
  `apps/web-platform/test/rls-fuzz/workspace-tree-erasure-ledger.integration.test.ts` (the mig-182
  locations: `test/supabase-migrations/182-git-data-erasure-pending.test.ts` and
  `test/rls-fuzz/git-data-erasure-pending.integration.test.ts`). The `LAWFUL_BASIS:` regex pin copies
  the mig-180/185/186 migration tests.
- Precedent details from mig 182 that 195 copies: the tables are revoked from `PUBLIC, anon,
  authenticated, service_role` (service_role reaches them only through the SECURITY DEFINER RPCs); an
  index on `workspace_tree_erasure_requests(requested_at)` for the age reader (mig 182's
  `git_data_erasure_pending_requested_at_idx`); and a `.down.sql` that raises
  `'Refusing to drop …'` while any request row is open, as 182's down file does.

Files to edit: `apps/web-platform/server/account-delete.ts`, `apps/web-platform/server/index.ts`
(start the loop next to the other in-process pollers), `apps/web-platform/server/workspace.ts` (if a
host-local reap-by-id entry point is needed beyond `deleteWorkspace`),
`apps/web-platform/infra/sentry/issue-alerts.tf` (one new DSAR alert rule; erasure events reuse the existing rule),
`apps/web-platform/test/account-delete*.test.ts`.

1. **Migration** (mig-182 posture; shape per CTO A-P1, simplified by CTO batch ruling B-3,
   2026-12-02). There is one durable request row per deletion and one **done** row per host. No host
   depends on the roster at delete time. Two tables:
   - `workspace_tree_erasure_requests(workspace_id uuid PRIMARY KEY, requested_at timestamptz)`:
     one row per account deletion, written by account-delete. It is the Art. 12(3) clock;
   - `workspace_tree_erasure_done(workspace_id uuid, host_key text, done_at timestamptz,
     PRIMARY KEY(workspace_id, host_key))`: a host inserts its row (`ON CONFLICT DO NOTHING`) only
     after it has reaped. Each host works on the requests that lack its done row. There is no claim
     stamp, no `attempts` and no `SKIP LOCKED`, because there is one reconciler per host (identity
     gate) and the reap is idempotent. Per-host failure state (`root_unverified`, `skipped_live`)
     lives in the tick line and as a tag on the escalation event, not in a column;

   and:
   - no FK, RLS on, no policy, every table privilege revoked;
   - every function gets `REVOKE ALL ON FUNCTION … FROM PUBLIC, anon, authenticated` then
     `GRANT EXECUTE … TO service_role`, exactly as mig 182 does;
   - SECURITY DEFINER RPCs:
     - `record_…_request` (account-delete; `ON CONFLICT DO NOTHING`, so a retried deletion keeps the
       first `requested_at`);
     - `list_…_open(p_host_key, p_limit)` (requests lacking this host's done row);
     - `mark_done_…(p_workspace_id, p_host_key)`;
     - `finalize_…(p_roster text[])`. In one statement it deletes a request and its done rows and bumps
       the non-identifying monthly counter, **only when `p_roster` is non-empty and every key in it has
       a done row**. A done row whose host_key is outside `p_roster` emits
       `op=workspace-tree-erasure kind=roster-mismatch`. An empty roster finalizes nothing;
     - an oldest-open-request age reader that returns, per request, the roster keys still lacking a
       done row;
   - every function `SET search_path = public, pg_temp` (`cq-pg-security-definer-search-path-pin-pg-temp`);
   - `host_key` is CHECKed against `^web-[0-9]+$` (the roster key shape). The roster itself is runtime
     config, so it is not FK-able;
   - the header carries the `LAWFUL_BASIS:` line the CLO rules (Phase 6).
   - the header also states retention in one `-- RETENTION:` line: a request row lives until every
     roster host has a done row and the request finalizes; a host may be removed from the roster only after a
     destruction record for its disk is filed (CLO L1 re-ruling: finalize closes requests once the
     remaining roster hosts are done, so removal would otherwise close a request that host never
     confirmed); it is never removed on a timer; a host removed from the roster resolves only
     through a filed destruction record; the monthly counter holds no identifier (gdpr-gate
     GDPR-Art-5e, CLO L1);
   - **no** FK to `auth.users`, `users` or `workspaces`, and therefore no `ON DELETE CASCADE`: the
     row must outlive the cascade it records (gdpr-gate GDPR-Art-17, mig-182 precedent). The test
     asserts the absence of any `REFERENCES` clause in the migration;
2. **Write path** (`account-delete.ts`, **before** step 3's `deleteWorkspace`; CTO B-10):
   - record **one request row** for the workspace id. Account-delete never reads the roster (CTO
     A-P1: the roster is hand-maintained in Doppler until #12919, and a host missing from it at
     delete time would otherwise never be re-driven);
   - the deleting host's own reap stays synchronous at this step; its own **done** row is written by
     its next reconciler tick after that tick's reap, like every other host's, so a local failure is
     re-driven too;
   - **fail closed** (CTO B-10; the string stays inline in `account-delete.ts` beside the other
     "failed at <step>" strings and must not claim anything was deleted, per the CLO). The write gets up to 3 in-process attempts. If the final attempt
     fails, the deletion stops with "Account deletion failed at workspace-erasure-record. Please try
     again.", the same refusal pattern `account-delete.ts` already uses at its other fail-closed steps,
     plus `op=workspace-tree-erasure kind=ledger-write-failed`. The ledger is the only way a deletion
     reaches the other hosts, and the sweep cannot cure a missed one until #13388. A user who asks
     again repeats the cascade: the earlier steps (abort DSAR jobs, abort sessions) are idempotent,
     the row write is an upsert that keeps the first `requested_at` (since migration 196 it updates
     only `retained_reason`), and owner-gone stays FALSE while the user rows exist;
   - a request older than 24 h whose `auth.users` or `public.users` row still exists (an aborted
     cascade) emits `op=workspace-tree-erasure kind=request-stale-owner` once per day from the
     reconciler, because it would otherwise wait forever with no alert;
   - **no user-facing change in this PR.** Routine peer rows are the disclosed normal mechanism (CLO
     L1, DPD 10.3(k)), so raising the "erasure pending" notice on them would show it on every
     deletion. The existing `gitDataErasurePending` path (`app/api/account/delete/route.ts`,
     `components/settings/delete-account-dialog.tsx`, `lib/legal/account-deletion-copy.ts`) names the
     *repository copy* specifically, so its semantics and copy stay untouched. A local reap failure is
     Sentry-only today; it is now also re-driven by the reconciler through its self row. Surfacing a
     working-copy-pending notice to the user is a deliberate non-goal here (no UI file is edited), and
     the CPO assessment is asked to confirm it (Domain Review);
   - **no flag on the write.** The CLO (L1) requires the disclosure in the same PR as the write path,
     and Phase 6 lands it here. Under CTO S2 the write is therefore on at merge;
   - **transcripts and export temp dirs are part of "the tree"** (CTO T1, CLO L7(c)). The host-local
     reap that both account-delete and the reconciler run removes:
     - `<root>/<id>` for each raw reap root, as today;
     - for each `sessionTranscriptDirs()` entry `T` and each raw root `R`, the entry
       `T/<claudeProjectSlug(R/<id>)>` and every `T/<claudeProjectSlug(R/<id>)>-*` sibling.
       `claudeProjectSlug` is **exported** from `server/agent-outer-wrap.ts` and imported, never
       duplicated. The id is validated as a UUID first. The target must be a direct child of `T`, must
       not be `T` itself, and must contain the UUID, all checked with `lstat` (no symlink follow);
     - every `<raw WORKTREE_ROOT>/.dsar-export-<id>-<uuid>` dir (a prefix glob on the validated id;
       CTO B-4: the name exists the moment `mkdir` succeeds, so there is no window for a lost marker).

     Each removal goes through the existing remove helper with the same failure accounting. Any
     failure writes no done row (so the request stays open for this host), and a missing entry counts
     as success. Implement this as one
     exported host-local function, `reapWorkspaceTenantArtifacts(id)` in `server/workspace.ts`, which
     `deleteWorkspace` calls. That way the local path and the reconciler cannot diverge. **Verify at
     work time:** the CTO left open whether flag-off sessions (no outer wrap) write
     `history`/`file-history`/`backups`/`debug` under the real `$HOME`. `HOME_SESSION_DIRS` are bwrap
     `--dir`s only under the outer wrap. If any per-tenant file persists there, add it to this function
     before the CLO wording claims "every record".
3. **Per-host reconciler** (`workspace-tree-erasure-reconciler.ts`): a `setInterval` loop started at
   boot on **every** web host, `unref`'d, stopped on SIGTERM like the other pollers. **Identity gate**
   (sharp-edges pass): the reconciler, the sweep and the export-temp reaper start only when
   `describeHostIdentity().source === "web-host-key"`, evaluated inside a `try/catch`:
   `describeHostIdentity()` **throws** in production when there is no verified key and no
   `SOLEUR_HOST_ID`, so a throw counts as `identity-unverified`, as `hostIdentityBootReport` already
   handles it. The deploy canary runs this same server with
   `SOLEUR_HOST_KEY=` and the shared `/workspaces` bind. Any other source works on no requests, writes no done row, runs no
   sweep and sends one Sentry error per process. Each tick:
   - **root proof first** (CTO A-P3, refined after plan review; architecture and spec-flow P0). The
     "contains at least one workspace dir" check applies **only to the volume-backed
     `WORKSPACES_ROOT`**, which is where a failed attach shows up. `WORKTREE_ROOT` is created empty
     by the image and wiped at every redeploy, so it must only exist as a real directory (`lstat`,
     not a symlink) and pass the write/unlink probe reused from `server/readiness.ts`'s fail-closed
     checks. A transcripts dir that is absent (`ENOENT`) under an existing `$HOME` counts as proven
     empty. Any other failure means: work on no requests this tick and write no done row, send a Sentry error
     (`root_unverified`). Only after the proof passes does a missing entry count as success. A test
     pins the case: an empty `WORKTREE_ROOT` and no `.claude/projects` on a host with a populated
     `WORKSPACES_ROOT` still reaps and writes its done rows. Without it, web-2 at LB weight 0 would
     never resolve anything;
   - **pause flag** (CTO B-7): register `workspace-tree-erasure-reconciler-paused` in the
     `RUNTIME_FLAGS` registry in `lib/feature-flags/server.ts` (with its env mirror and Flagsmith
     feature, through `soleur:flag-create`; precedent `"new-sessions-paused"`), then read it as
     `getRuntimeFlag("workspace-tree-erasure-reconciler-paused", ANON_IDENTITY)` (30 s cache, the
     fleet-wide read used by `server/team-workspace-boot.ts`) at the start of every tick. It
     defaults to false, so the reconciler is on at merge. When the flag is set the tick does nothing
     and logs `paused=1`, so stopping needs no redeploy. A reconciler stuck off is caught by the 20d
     escalation. The ADR and the runbook note that pausing makes the L1 disclosure untrue while it
     lasts;
   - `list_…_open(resolveHostId(), N)`;
   - for each row, require the owner-gone proof to be TRUE. Any RPC error means "not gone", so skip.
     **Do not reuse `git_data_erasure_owner_gone` as-is.** Its "ex-solo workspace that kept a
     co-member" arm keys on the provenance of a row in `git_data_erasure_pending`. That row is deleted
     once the git-data erasure succeeds, which is usually seconds after the delete, so a peer host
     asking minutes later would get FALSE for every ex-solo workspace with a promoted co-member, and
     the tree would never be reaped. The migration therefore ships
     `workspace_tree_erasure_owner_gone(p_workspace_id)` with the same three conditions, keyed on
     provenance in the **new** ledger. **Order is load-bearing** (CTO A-P2): the function returns
     FALSE while an `auth.users` or `public.users` row exists for the id, exactly as mig 182 lines
     331–334 do, *before* it reads any provenance. The request row is written at account-delete step
     3, **before** that step's `deleteWorkspace` and long before `auth.admin.deleteUser`, so a cascade that fails after the write leaves the user
     rows and nothing is reaped. A `workspaces`-row-absent condition is wrong (mig 065 keeps orphan
     workspace rows). The provenance arm (a request row for that id) only decides the
     ex-solo-with-co-member case, and adds no destruction the deleting host does not already do at
     step 3. A test pins this: a request row plus live `auth.users`/`public.users` rows → FALSE.
     The sweep, which has no ledger row, uses the conservative "no workspace_members row" arm. That
     makes an ex-solo-with-co-member tree that the sweep finds stay FALSE, which is correct: the
     workspace still has a live member;
   - **live-member guard** (architecture P1-2): before reaping, if this host holds a live
     (non-tombstoned) lease on any of the workspace's worktrees, or `workspace_members` for the id
     is not empty, skip and count it in the tick line as `skipped_live=<n>`. This fails toward keeping data and
     closes the CTO's unverified co-member question for the peer-host path. Add a test;
   - run `reapWorkspaceTenantArtifacts(id)` (trees under every raw reap root and their move-aside
     `*.orphaned-<ts>` siblings, transcripts, and export temp dirs; see the write-path bullets) and
     `mark_done` on success; then `finalize_…(loadHostRoster() keys)`. Any failure writes no done row,
     so the request is retried on the next tick. The reason is counted in the tick line;
   - absent table → skip the tick and mirror to Sentry once per process (CTO S2), never throw;
   - an unresolved host id → no requests worked and no done row written, plus an error-level Sentry event;
   - never logs or tags a workspace id (hash prefix only, as the redrive does);
   - the tick, sweep and reaper count lines are plain non-JSON stdout lines (or `logger.warn`), each
     carrying `build=<git sha>` from the image's existing build-SHA env so the L2 read is anchored on
     the deploy (architecture P2-3).
     `vector.toml` `app_container_warn_filter` drops pino JSON below level 40, so a `logger.info` line
     never reaches Better Stack, and AC-P1 depends on it arriving;
   - an empty or invalid roster finalizes nothing and emits `op=workspace-tree-erasure kind=roster-empty`
     at error level. Hosts still write their done rows;
   - escalation: the oldest open **request** (by `requested_at`) whose owner is gone is aged every
     tick, split by which roster hosts lack a done row. At 20 days and again at 28 days a Sentry
     error goes out (`op=workspace-tree-erasure`, `kind=escalation-20d|escalation-28d`, plus the
     missing host keys and the last per-host reason as tags), with each tier re-emitted at most once per hour per process. The 20d/28d tiers and the 1 h
     re-emit (`ESCALATION_REPEAT_MS`) follow `cron-git-data-erasure-redrive.ts`. Two deliberate
     differences: the tier is a `kind` value routed through the existing op-only
     `art17_workspace_tree_erasure_incomplete` rule, not an `escalation` tag with its own rule; and
     `request-stale-owner` warns after 24 h, not the redrive's 3-day `LIVE_OWNER_WARN_AFTER_SECONDS`,
     because a live owner holding a request row here means an aborted delete cascade. Use the exported
     `ART17_WORKSPACE_TREE_ERASURE_OP` constant from `server/account-delete.ts` for the op.
4. **Report-only orphan sweep**, in its **own file** `server/workspace-tree-orphan-sweep.ts` (CTO
   B-1). It runs on its own slower interval, for example 6 h:
   - enumerate the UUID-shaped entries under each raw reap root (`workspaceReapRoots()`), excluding
     dot-entries and non-UUID names;
   - for each entry older than 1 h (dir mtime), ask `workspace_tree_erasure_owner_gone` with no
     request row in play. That is its conservative arm: an ex-solo-with-co-member tree stays FALSE
     (mig 182:63 documented limit);
   - emit ONE count line per root to stdout (Better Stack), plain non-JSON, with `build=<sha>`:
     `workspace_tree_orphan_sweep host=<key> root=<label> scanned=<n> owner_gone=<n> errors=<n>
     mode=report_only hash_prefixes=<comma list of 8-hex prefixes>`. Also emit a Sentry breadcrumb;
   - **this PR ships no reap code and no reap flag** (CTO B-1). The module imports no removal
     function. The reap arm arrives as its own reviewed PR under #13388, so the irreversible flip is a
     code review, not a Doppler change.
5. **Alerting: no new Sentry rule** (CTO B-2, which supersedes the "new rule" in Q2). Every event
   this PR adds is emitted under the existing `op=workspace-tree-erasure`, which
   `art17_workspace_tree_erasure_incomplete` (`infra/sentry/issue-alerts.tf`, `frequency_minutes =
   38`, op-only filter, `event_frequency_count` value 0) already emails on. A `kind` tag tells them
   apart: `escalation-20d`, `escalation-28d`, `ledger-write-failed`, `roster-empty`,
   `roster-mismatch`, `request-stale-owner`, `table-absent`, `identity-unverified` and
   `root-unverified`. Add one op-contract test for the existing rule that asserts every `kind`
   reaches it. `issue-alerts.tf` and `alert-reference.json` are **not** edited.

### Phase 4 — #13366: the export never silently omits workspace files

Files: `apps/web-platform/server/dsar-export.ts`, plus a new helper
`apps/web-platform/server/dsar-workspace-source.ts` (store materialization),
`apps/web-platform/test/dsar-export*.test.ts`, and the export README/manifest copy inside
`dsar-export.ts`.

1. RED tests:
   - (a) no local dir and the store reachable → files come from the store, with
     `workspace_source=git_data_store` and `uncommitted_changes_not_included` recorded;
   - (b) a local dir that this host does NOT hold the live lease for → store wins;
   - (c) a local dir plus the live lease on this host → `workspace_source=local_working_copy`;
   - (d) store fetch fails with a transient error (unreachable or timeout) → retried in the job
     (3 attempts, jittered backoff, about 2 min in total). If every attempt fails, the job ends
     `status: "failed"` with `failure_reason: workspace_source_unavailable`, **no archive**, a
     `reportSilentFallback` (`op: dsar-workspace-source-unavailable`) and the failure email for that
     reason (CTO ruling R-retry, 2026-12-02, which replaces the Q3 completion fallback);
   - (d2) a non-transient failure (unauthorized, host key mismatch, missing key or pin) → no retry,
     the same failed job, reason and Sentry event;
   - (d3) store disabled on this host (`isGitDataStoreEnabled()` false; `GIT_DATA_STORE_ENABLED` is
     per host) → the files live in the local `/workspaces` path, so read them locally
     (`workspace_source=local_working_copy`). Only when that local path is also absent does the export
     complete with the named skip `store_disabled` and `workspace_source=none_store_disabled`
     (spec-flow P0-2: otherwise host drift recreates the silent omission);
   - (e) `workspace_source=none` only when the subject has no workspace row, has never had a lease,
     and has no local dir. A workspace that should exist but has no store repo (pre-flip, never
     replicated) is `workspace_source_unavailable`, not `none`;
   - (e2) mixed leases: this host holds the live lease on some of the workspace's worktrees but not
     all → store build (a Guard 7 row);
   - (f) the temp dir is removed on success, on throw and on abort;
   - (g) a store-built export larger than the cap hits the existing `bundle_too_large` path.
2. `resolveDsarWorkspaceSource(subjectUserId)` decides by the live leases (leases are per
   (workspace, worktree)):
   - read `readWorktreeLeaseHolder` for **every** non-tombstoned worktree of the subject's solo
     workspace. Local only when this host (`resolveHostId()`) holds the live lease on **all** of them
     (Kieran P1-2, architecture P1-3, spec-flow P1-5). A partial local copy never ships as complete;
   - otherwise a **new** `fetchWorkspaceForExport({ userId, workspaceId, destDir })` in
     `server/git-data-client.ts` (architecture P1-1). `fetchFromGitData` cannot be reused: it takes
     one `worktreeId`, its `negativeRescue` refspec excludes the rescue tips, and git allows one `*`
     per refspec side. The new function reuses `fetchFromGitData`'s helpers:
     `authorizeGitDataAccess({ userId, workspaceId, op: "fetch" })` (so it needs the subject's
     `userId`), `resolveGitDataHostKeyPin()`, `gitDataRemoteUrl(workspaceId)`,
     `assertSafeWorkspaceId`, `gitWithPrivateKeyAuth` and `--update-shallow` (the store is shallow).
     `destDir` is `git init`ed before `assertNoUrlRewrite(destDir)` runs, because that guard reads
     `git config` in the directory. Unlike `fetchFromGitData`, which returns silently when the store is
     disabled, it returns a distinct `store_disabled` result so case (d3) is told apart. It fetches `+refs/soleur/worktrees/*:refs/export/*`, keeps only `*/heads/*`
     including the `soleur-store-tip-*` rescue tips, and checks `isGitDataStoreEnabled()` first.
     `dsar-export.ts` never touches the transport. The temp dir is
     `<raw WORKTREE_ROOT>/.dsar-export-<workspace_id>-<uuid>` (mode 0700). The location keeps the temp copy:
     - inside the sandbox tenant deny (`workspaceTenantDenyRoots`);
     - out of the orphan sweep (a dot-entry, not a UUID);
     - out of `/workspaces` readers;
     - moving onto LUKS automatically when PR-3 (#13365) lands.

     Until then it is a transient plaintext copy on the root disk. That is recorded as an
     encryption-posture `exception` with `tracking_issue: #13365` and covered by the CLO ruling L7. It
     is never under the container `TMPDIR`: agent processes share it, and it is outside the tenant deny
     set. Confirm against `agent-runner-sandbox-config.ts` at work time;
   - dedupe by tree hash, then materialize each distinct tree read-only (`git archive | tar -x` or
     `git worktree`-free checkout) into `workspace/<worktree>/<branch>/…`. A duplicate tree is
     materialized once, under the first label in sorted order, and the manifest lists the other labels
     as aliases of it;
   - feed the materialized trees through the unchanged `enumerateWorkspaceFiles` (`O_NOFOLLOW`, fstat
     ino check, SHA-256);
   - remove the temp dir in `finally`.
   - the temp dir is named `.dsar-export-<workspace_id>-<uuid>` (CTO B-4), so the #13364 reap finds a
     deleted account's export dirs with a prefix glob and needs no marker file (CLO L7(c)). The CLO
     confirms at review that this still meets L7(a);
   - no log or Sentry line carries a path or content from the temp dir, only its uuid and a
     workspace hash prefix (CLO L7(d)). That includes the remove helper's own log lines for these
     dirs (CLO re-confirmation, 2026-12-02).
2b. **Stale export-temp reaper** (CLO L7(b)). At boot and every hour, on every host, remove
   `<raw WORKTREE_ROOT>/.dsar-export-*` dirs older than **2 h**. That bound is longer than the export
   job's own timeout; take the constant from `dsar-export.ts` and assert the ordering in a test. Emit
   one count line `dsar_export_temp_reaper host=<key> removed=<n> errors=<n>` to stdout (Better
   Stack). The bound is the `<bound>` in the CLO L7 disclosure sentence. It lives in the reconciler
   module's interval set, so it adds no second daemon.
2c. **Export README wording** (CPO condition C2, 2026-12-02). Manifest values stay machine-stable.
   The README never uses internal terms (store, lease, host, web-2, worktree UUID):
   - `workspace_source_unavailable` (failed job, no archive): the failure email
     (`sendDsarExportFailedEmail` copy keyed on the reason) says plainly that the export could not
     include the workspace files right now and asks the user to request it again later. It carries no
     internal term;
   - `none_store_disabled`: the README says workspace files are not stored for this account. It is
     never an empty section;
   - `git_data_store`: "your latest saved state; edits not yet saved are not included", matching the
     CLO L4 text;
   - `none`: "no workspace files exist", never an empty section;
   - several worktrees: the README explains the folder layout in one short paragraph;
   - the wording stays consistent with the CLO-drafted #13390 re-offer email.

   A test asserts the failure-email copy for `workspace_source_unavailable`, and asserts that no `workspace_source` value puts
   an internal term into the README. Flagging a partial export on the download screen is a CPO
   follow-up, not part of this PR, because no UI file is edited.
3. Extend `WorkspaceSkip.reason` with `store_disabled`. Add `workspace_source_unavailable` to the
   `failure_reason` set, grepping every consumer of that union (`cq-union-widening-grep-three-patterns`). Add `workspace_source` and
   `uncommitted_changes_not_included` to the manifest and the export README, in wording the CLO
   provides (Phase 6).
4. The per-subject scope is unchanged: still the solo/N2 workspace (`resolveDsarWorkspacePath`'s
   no-over-export rationale). The store fetch is keyed on the same id, never on an active or shared
   workspace.

### Phase 5 — #13351: `mode=serve` refuses without a filed pre-dispatch audit (R5)

Files: `.github/workflows/cf-lb-overlay.yml`, `tests/scripts/test-cf-lb-overlay-gate.sh`, a new
`scripts/cf-lb-predispatch-audit-check.sh` (the step body, unit-testable), a new
`scripts/cf-lb-predispatch-audit-check.test.sh`, and
`knowledge-base/engineering/operations/runbooks/cf-lb-a-record-gaplessness-verify.md`.

1. A new input `predispatch_audit` (string, not required at the schema level, required when
   `mode=serve`). Its description names the runbook heading
   `Legal condition for every web-2 weight>0 dispatch (#13173)`. The `mode` description also names
   that heading. `run-name` includes the audit path for serve runs.
2. A new step, **the first serve-only step** of `ga_pool_update`
   (`if: inputs.mode == 'serve'`, before "§(c) gate chain"), runs
   `bash scripts/cf-lb-predispatch-audit-check.sh`. It refuses (exit 1, nothing planned) unless all of
   these hold:
   - `GITHUB_REF == refs/heads/main`;
   - the input matches `^knowledge-base/legal/audits/[0-9]{4}-[0-9]{2}-[0-9]{2}-clo-predispatch-[0-9]+(-r[0-9]+)?\.md$`
     (CTO B-8: the optional `-r<n>` suffix lets a rolled-back serve be re-dispatched the same day
     with a fresh audit file, and each path is still single-use);
   - `test -f` on it in the checkout;
   - the filename date equals today's UTC date;
   - the in-file read time (a fixed line `read_utc: <ISO>` the CLO template carries) is no more than
     12 h old;
   - no table row carries `unclassified`;
   - if any row carries `arms-length`, the frontmatter has `external_counsel:` whose value is either a
     `https://github.com/jikig-ai/soleur/issues/13350#issuecomment-<n>` link or
     `declined-by-owner <YYYY-MM-DD>` (CLO L6(1));
   - findings A and B are dispositioned (CLO L6(2)). Either #13364 **and** #13365 are `CLOSED`
     (`gh issue view <N> --json state`, using the job `GITHUB_TOKEN` with `issues: read`), or the file
     has no `arms-length` and no `unclassified` row and its frontmatter carries
     `finding_a: accepted-for-dispatch` and `finding_b: accepted-for-dispatch; interim_cure: D28`,
     plus a `d39_read:` line;
   - the issue numbers live in two named constants (CTO B-11): `FINDING_ISSUES=(13364 13365)` (with
     the accepted-for-dispatch alternative) and `NO_BYPASS_ISSUES=(13389)`. A test cross-checks both
     against the runbook text, so the gate and the legal text cannot drift;
   - **#13389 (session continuity) is `CLOSED`**, and no bypass key exists for it (CPO condition C1(a),
     2026-12-02). A legal acceptance never waives a product requirement. The CPO's #13351 requirement
     is "no lost history when a conversation moves between hosts", and a ruling is not a fix;
   - no earlier **successful** `cf-lb-overlay.yml` serve run has the same path in its run name
     (read-only `gh run list`, see 2b, using the job's `GITHUB_TOKEN` with `actions: read`).

   Each refusal names its reason (`predispatch_audit_refused reason=<word>`) in stderr and the step
   summary.
2b. Job and step wiring (sharp-edges pass):
   - the `ga_pool_update` job gains `permissions: {contents: read, issues: read, actions: read}`;
   - the step sets `env: GH_TOKEN: ${{ github.token }}` and runs **before** "Load infra
     credentials", so no Doppler export is in its environment;
   - the reuse read is `gh run list --workflow cf-lb-overlay.yml --created "$(date -u -d @"$NOW_EPOCH"
     +%F)" --limit 200 --json databaseId,displayTitle,status,conclusion` (the audit date is today, so
     only today's runs can reuse it). Any run whose title contains the path and is `queued` or
     `in_progress` refuses (`reason=concurrent_serve`). Any completed run with `conclusion == success`
     refuses (`reason=reused`), per CTO Q5. A failed read, or a count equal to the limit, refuses
     (`reason=run_list_unreadable`);
   - the script takes `NOW_EPOCH` (default `date -u +%s`) and derives "today" and the 12 h window from
     it, so every fixture is clock-independent (standing check `cq-ac-must-not-depend-on-concurrent-sessions`).
3. `tests/scripts/test-cf-lb-overlay-gate.sh`: update the workflow-key pin (add `run-name`), the
   `ga_pool_update` job-key pin (add `permissions`), row L12 (the `permissions:` literal), the ordered
   step list and the `if:` literal pins. Each addition gets a mutation row that removes it. The new step must not add `web2_lb_weight`/`WEB2_LB_WEIGHT` tokens
   (`lb-weight-gate.test.sh` C.4).
4. Runbook: replace "This condition is prose only: no workflow step reads the pre-dispatch file …"
   with the CLO-drafted paragraph (Phase 6, item 6). Document the file shape: frontmatter keys
   `read_utc:`, `external_counsel:`, `finding_a:`, `finding_b:` and `d39_read:`. Widen condition (c)'s
   description of finding A to name session transcripts and the export temp copy (CLO L3/L7).
5. The session-continuity ruling (CTO Q5) is posted on #12986 and filed as its own issue (Phase 7).

### Phase 6 — Legal documents and records (CLO rulings L1, L3, L5, L6, L7)

Every edit is made to the canonical `docs/legal/*.md` **and** the mirror
`plugins/soleur/docs/pages/legal/*.md`. Each one gets a new "Last Updated" note naming the sections,
and the December 2 "Previous:" entry stays unchanged (ruling D7). Re-pin the SHA in the TS const and
run both `check-tc-document-sha.sh` and `legal-doc-consistency.test.ts`, plus the full suite (learnings
2026-06-15 and 2026-05-29). Use the CLO's drafted wording verbatim apart from filling the `<date>` and
`<bound>` fields. **No revert of any December 2 qualification happens in this PR** (L2, L3, L4
and L5). Reverts are follow-up docs PRs after the post-deploy evidence.

1. **L1, new ledger disclosure.** Add the CLO sentence beginning "Since <date>, account deletion also
   asks each of our other web servers to delete the working copy of your workspace and the record the
   agent keeps to resume a conversation. …" to:
   - DPD 10.3(k);
   - Privacy Policy 4.16;
   - GDPR Policy 3.18, its retention paragraph, its DPIA bullet and register item 14;
   - Art. 30 PA-39 (c), (d), (f) and (g) in `knowledge-base/legal/article-30-register.md`, adding the
     report-only orphan sweep to PA-39 (g).

   The migration header carries the CLO-drafted `LAWFUL_BASIS:` line (Art. 6(1)(c), same posture as
   mig 182, ruled 2026-12-02, #13364).
2. **L3, transcript correction (present tense).** Extend the December 2 working-copy qualification in
   DPD 4.2/6.4, PP §5.7/§11 and GDPR §2.2 to say that the record the agent keeps to resume a
   conversation has also been on the system disk since `<T0>`. The agent derives `<T0>` from `git log`
   of `apps/web-platform/infra/ci-deploy.sh`, `apps/web-platform/Dockerfile` and
   `apps/web-platform/server/agent-env.ts` (the date `$HOME` transcripts first landed on the container
   layer, meaning no `$HOME` bind). It cites the commit in the counsel-review addendum. Wording follows
   the CLO's L3 historical sentence pattern, present tense, with no revert.
3. **L7, export temp copy sentence.** After the working-copy sentence in DPD 4.2 and 6.4, PP 5.7 and
   11, and the GDPR 2.2 Hetzner entry, add the CLO sentence: "When a data export is prepared from the
   repository store (Section 5.3(a)), the web server preparing it writes a temporary copy of your
   workspace files to that same system disk and deletes it once the export is built, or, if preparing
   the export fails, within 2 hours; deleting it does not overwrite that disk *(added <date>, ref
   #13366)*." The PP and GDPR versions point to their own export sections (8.1 and 5.3).
4. **Counsel review addendum** (append-only, dated 2026-12-02 or the merge date):
   `knowledge-base/legal/audits/2026-12-counsel-review-13173.md`. It records:
   - a Finding A extension covering transcripts and the export temp copy, conditional on this PR's
     merge;
   - the #13364 disposition path (ledger, reconciler and #13388), with the docs revert after the L2
     evidence;
   - the #13366 disposition path (store-built export and #13390).
5. **Encryption-posture ledger** (`scripts/encryption-posture-ledger.json`): ONE new
   `plaintext-exception` row for the web hosts' container writable layer under `WORKTREE_ROOT`,
   covering working copies, session transcripts and `.dsar-export-*` temp dirs (CLO L7(3)). Fields:
   - `disclosed_as` points to the DPD 4.2 *qualifying* text;
   - `tracking_issue: #13365`;
   - `reevaluate_when` is the PR-3 deploy evidence on both hosts;
   - `expires_on` is no more than 90 days out (2027-03-01 at the latest);
   - `live_verification: unavailable:<no in-container probe until #13365>`.

   Run `python3 scripts/lint-encryption-posture.py` green.
6. **Runbook** `cf-lb-a-record-gaplessness-verify.md`: replace the "prose only" sentence with the
   CLO's L6 paragraph ("Since PR #<N> (#13351), `cf-lb-overlay.yml` enforces this condition's
   mechanically checkable parts. … The dispatch itself remains an operator authorization.").
   After it, add one separate sentence, not part of the CLO text: "The same step also refuses while
   #13389 (session continuity across hosts) is open; this is a product condition and no key in the
   file waives it." (CPO C1(a).)
7. **#13366 export text, nothing published here.** The CLO's replacement DPD 5.3(a) text is kept in
   this plan (`### CLO-drafted follow-up texts`) for docs PR-B. The export's own README/manifest
   strings in `dsar-export.ts` describe `workspace_source`, `uncommitted_changes_not_included` and
   `store_disabled` in the same plain terms the CLO text uses ("read from the copy of your
   repository in our repository store, at the latest saved state; changes not saved there are not
   included"). **Note for docs PR-B:** the CLO L4 sentence "If neither source can be read, the export
   says that workspace files are missing" predates the CTO retry ruling, under which such an export
   *fails* and the user is emailed to retry. The CLO re-words that clause when PR-B is drafted. This
   PR publishes none of it.

#### CLO-drafted follow-up texts (for docs PRs after the post-deploy evidence, not this PR)

- **Docs PR-A, DPD §10.3(b)**, after the L2 conditions: the CLO's L2 replacement ("Account deletion
  deletes the working copy of your workspace (Section 4.2) and the record the agent keeps to resume a
  conversation on every web server. …"), with the count = 0 and count > 0 variants.
- **Docs PR-B, DPD 5.3(a)/PP 8.1/GDPR 5.3**, after the export fix is live on both hosts: the CLO's L4
  replacement ("Workspace files: if the web server that prepares the export is the one currently
  running your workspace, the files are read from its working copy … *(since <D_E>, ref #13366)*. From
  November 5, 2026 until <D_E>, …"). Re-point DPD 2.3(l), PP 4.7 and GDPR 3.7 to "as described in
  Section 5.3(a)".
- **Docs PR-C, at-rest (#13365)**, after PR-3's deploy evidence: the CLO's L3 replacement, with the L7
  history folded in. The encryption-posture row converts to `luks`.

The full drafted wording is persisted verbatim in
`knowledge-base/project/specs/feat-one-shot-web2-followups-erasure-export-ship-guards/clo-drafted-texts.md`.
At work time, copy each follow-up text into the issue that tracks its docs PR: #13364 for PR-A, #13366
for PR-B and #13365 for PR-C.

### Phase 7 — ADR/C4, tracking issues, issue records

1. **ADR-338** (provisional ordinal; re-verify at ship): "Per-host workspace-tree erasure: request ledger,
   in-process reconciler, report-only orphan sweep". It records the CTO Q2 decision, the rejected
   synchronous fan-out, the rejected volume wipe and the Inngest-single-URL constraint. Created through
   `soleur:architecture`.
2. **ADR-068 addendum** (dated 2026-12-02): the DSAR export reads the git-data store when this host
   does not hold the live lease (CTO Q3). The worktree-placement amendment is PR-3's deliverable, and
   this addendum cross-references it as pending on #13365.
3. **C4**: read all three of `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`
   and add or adjust:
   - the edge "web host app → git-data store: export reads worktree heads" (DSAR);
   - the edge "web host app → Supabase: erasure requests and per-host done rows (record / mark done / finalize)";
   - the description of the account-delete flow as reaching every web host.

   Run `apps/web-platform/test/c4-code-syntax.test.ts`, `apps/web-platform/test/c4-render.test.ts`
   and `plugins/soleur/test/c4-count-parity.test.sh`.
4. **Tracking issues, created at plan time** (see `## Deferrals`):
   - #13388: the operator-authorized flip of the orphan sweep to reap mode (P1, `action-required`,
     blocks #12986);
   - #13389: session continuity across hosts, rebuilding from Supabase `messages` (CTO Q5 ruling, also
     posted on #12986);
   - #13390: re-offer a complete export to affected accounts (operator act, CLO L4);
   - #13365 stays open as the PR-3 follow-up one-shot. The CTO's Q1 ruling and the CLO's L3/L7 terms
     are posted on it as the design brief (issuecomment-7351465412).
5. **Issue records at work time** (read-only data pulls, no SSH, per `hr-no-dashboard-eyeball-pull-data-yourself`):
   - on #13365, the code read that checkpoint refs are not replicated (`gitDataPushRefspecs`). The
     snapshot read stays with PR-3;
   - on #13366, the count-only read of exports since 2026-11-05 that returned zero workspace files
     (hash prefixes only), as the CLO rules in L4;
   - on #13364, the D39 Better Stack read of the first completed web-2 container swap after
     2026-11-18T14:08:06Z (`ci-deploy` swap row for `soleur-web-2`, corroborated by a later
     `soleur-web-platform` startup line).

## Files to Edit

- `.claude/hooks/pre-merge-auto-close-scan.sh`, `.claude/hooks/pre-merge-auto-close-scan.test.sh`
- `.claude/hooks/ship-kb-archive-gate.sh`, `.claude/hooks/ship-kb-archive-gate.test.sh`
- `plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh`
- `plugins/soleur/scripts/completion-floor.sh`, `plugins/soleur/scripts/completion-floor.test.sh`
- `plugins/soleur/skills/ship/SKILL.md` (close-out step: `--pr`/`--branch` flags and ledger discovery at the shared root; body text only, no `description:` edit)
- `plugins/soleur/skills/ship/references/pipeline-tally-render.md`
- `plugins/soleur/skills/one-shot/references/run-health-schema.md`
- `apps/web-platform/server/account-delete.ts`
- `apps/web-platform/lib/feature-flags/server.ts` (register `workspace-tree-erasure-reconciler-paused` in `RUNTIME_FLAGS`)
- `apps/web-platform/server/workspace.ts` (`reapWorkspaceTenantArtifacts`)
- `apps/web-platform/server/agent-outer-wrap.ts` (export `claudeProjectSlug`)
- `apps/web-platform/server/dsar-export.ts`
- `apps/web-platform/server/index.ts` (start/stop the reconciler loops)
- `apps/web-platform/infra/sentry/issue-alerts.tf`
- `apps/web-platform/test/account-delete*.test.ts`, `apps/web-platform/test/dsar-export*.test.ts`, `apps/web-platform/test/workspace*.test.ts` (existing suites extended)
- `.github/workflows/cf-lb-overlay.yml`
- `tests/scripts/test-cf-lb-overlay-gate.sh`
- `knowledge-base/engineering/operations/runbooks/cf-lb-a-record-gaplessness-verify.md`
- `docs/legal/data-protection-disclosure.md`, `docs/legal/privacy-policy.md`, `docs/legal/gdpr-policy.md`
- `plugins/soleur/docs/pages/legal/data-protection-disclosure.md`, `plugins/soleur/docs/pages/legal/privacy-policy.md`, `plugins/soleur/docs/pages/legal/gdpr-policy.md`
- `apps/web-platform/lib/legal/legal-doc-shas.ts` (`LEGAL_DOC_SHAS`; drift-only, `TC_VERSION` unchanged)
- `scripts/test-all.sh` (a `run_suite` row for `scripts/cf-lb-predispatch-audit-check.test.sh`; run `scripts/lint-orphan-test-suites.sh`)
- `plugins/soleur/test/preflight-discoverability-test.test.ts` (bump `BASELINE_DECLARED_PROBES` from 104 for the new `credentials_required` probe)
- `apps/web-platform/infra/sentry/alert-reference.json` (regenerated for the one new rule), `apps/web-platform/test/sentry-dsar-workspace-source-alert-op-contract.test.ts` and `apps/web-platform/test/sentry-workspace-tree-erasure-kinds-op-contract.test.ts` (new)
- `apps/web-platform/server/workspace-tree-orphan-sweep.ts` (new; the sweep in its own file, CTO B-1)
- `knowledge-base/legal/article-30-register.md` (PA-39)
- `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` (append-only addendum)
- `scripts/encryption-posture-ledger.json` (one `plaintext-exception` row)
- `knowledge-base/engineering/architecture/decisions/ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md` (dated addendum)
- `knowledge-base/engineering/architecture/diagrams/model.c4` (and `views.c4` only if a new element needs an include)

## Files to Create

- `plugins/soleur/test/worktree-manager-cleanup-merged-run-ledger.test.sh`
- `apps/web-platform/supabase/migrations/195_workspace_tree_erasure_ledger.sql` and `195_workspace_tree_erasure_ledger.down.sql` (ordinal provisional)
- `apps/web-platform/server/workspace-tree-erasure-ledger.ts`
- `apps/web-platform/server/workspace-tree-erasure-reconciler.ts`
- `apps/web-platform/server/dsar-workspace-source.ts`
- `apps/web-platform/test/workspace-tree-erasure-reconciler.test.ts`
- `apps/web-platform/test/supabase-migrations/195-workspace-tree-erasure-ledger.test.ts`
- `apps/web-platform/test/dsar-workspace-source.test.ts`
- `apps/web-platform/scripts/workspace-tree-erasure-status.sh` (the discoverability probe: a ~10-line wrapper around `scripts/betterstack-query.sh`) and `apps/web-platform/scripts/workspace-tree-erasure-status.test.sh`
- `scripts/cf-lb-predispatch-audit-check.sh`, `scripts/cf-lb-predispatch-audit-check.test.sh`
- `knowledge-base/engineering/architecture/decisions/ADR-338-per-host-workspace-tree-erasure-ledger.md` (ordinal provisional)

## Open Code-Review Overlap

There are three matches, none of them on the code this plan changes:

- #8436 (Convergence CCLA execution docs) matched on the bare substring `gdpr-policy.md`. **Acknowledge:** a different concern (CCLA evidence); this plan edits only the §2.2/§3.18/§5.3 passages.
- #3740 (author sentry-post-merge-smoke.yml) and #2349 (qa skill port-probe) matched on `server/index.ts`. **Acknowledge:** both name a different `server/index.ts` concern; this plan only adds a loop start/stop next to the existing pollers.

## User-Brand Impact

- **If this lands broken, the user experiences:** the Delete Account confirmation in Settings while their working trees or session transcripts survive on web-2. Or a Settings data export that contains no workspace files and gives no warning. Or a later serve of web-2 that the gate should have refused.
- **If this leaks, the user's data is exposed via:** a deleted account's workspace tree or transcript left on a second web host (Art. 17); a store-built export materialized into a temp dir that outlives the export on the unencrypted root disk; a reconciler that reaps a **live** user's tree because the owner-gone proof was wrong (data loss); a sweep that deletes before the operator authorizes it.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** one surviving copy of one deleted user's data, or one live user's tree reaped by mistake, is a reportable Art. 17 / Art. 5(1)(f) event for that one user. That is why this is not an aggregate pattern.

Each artifact/vector pair, for `soleur:engineering:review:user-impact-reviewer`:
- Delete Account (`POST /api/account/delete`) ↔ residual tree or transcript on a peer host. The cure is the ledger, the reconciler and the age alerts.
- Settings data export ↔ silently empty workspace section. The cure is `workspace_source`, an in-job retry, and a failed job (never a partial archive) plus Sentry when the store cannot be read.
- Store-built export ↔ a stale `.dsar-export-*` temp dir on the root disk. The cure is the `finally`, the 2 h reaper and the reap on deletion.
- Reconciler and sweep ↔ wrong-owner reap. The cure is the owner-gone RPC, which fails closed on any error, plus report-only sweep mode.
- `cf-lb-overlay.yml mode=serve` ↔ web-2 serving without the legal precondition. The cure is the R5 gate.

Added at review (2026-12-02/03, after the CLO co-member ruling):
- Delete Account when the workspace has other members ↔ the user's own working copy, store copy, session transcripts and logo are kept for the co-members. This is deliberate under the CLO ruling and disclosed in Privacy Policy 4.16, GDPR Policy 3.18 and DPD 10.3(b). The ledger row is terminal (`retained_reason`), so the ledger, reconciler and age alerts are **not** the cure here. Erasure once the last member leaves is #13418. The in-product dialog and the agent tool still read as a full deletion; that is #13419, whose trigger fires before team invitations reach an outside organisation (they are off in production).
- Delete Account when the membership read fails ↔ the deletion is refused ("Account deletion failed at workspace-membership-read. Please try again."). Nothing is deleted or reaped and the account still exists, but a refusal at the second read (`phase=pre-reap`) comes after the user's sessions and export jobs were aborted, so an export in progress is cancelled. The second read is one call with the invitation revoke (review round 4): a database error rolls the revoke back, while a malformed answer or a thrown call may leave the invitations revoked. The refusal itself pages `membership-read-failed`. The second read runs on the solo path only (review round 5), so only a solo-path refusal leaves an open request: the user can ask again, and if they do not, it warns `request-stale-owner` after 24 h. A kept-workspace deletion records its request retained before anything is deleted, so a later failure there leaves a retained row for a live account with no 24 h warning; that row is harmless while the owner's user rows exist, and #13418's erase condition must require `workspace_tree_erasure_user_rows_gone`.
- Delete Account while someone joins the workspace ↔ a live member's workspace reaped. The cure is the re-read before the local reap, and `owner_gone` / `list_open` refusing any workspace that still has a member (review round 2).
- Settings data export of a shared workspace ↔ only the user's own files, or none when the local copy is shared and the store is off. The cure is the subject-scoped refspec, the materialize namespace check, the manifest reason and the README line.

Added at review rounds 3 and 4 (2026-12-03):

- Delete Account of an owner whose kept workspace has pending invitations ↔ anonymisation nulls the invitee email, which disables migration 090's intended-invitee check in `accept_workspace_invitation`, so before review round 6 anyone holding the link could join the kept workspace and read its transcripts. The cure (round 6) is at the app layer: the function is granted to `service_role` only and its one caller, the accept-invite route, refuses an anonymised invitation (invitee email and invitee user both NULL), and the invite page explains that the invitation can no longer be accepted. The function's own NULL-email gap is pre-existing and stays, as defence in depth to fix, on #13453. Review round 5 dropped the round-4 kept-path revoke: a workspace can have several owners (ADR-073, migration 117), and `revoke_invitations_and_read_members` (migration 197) revokes every pending invitation of the workspace, so on the kept path it would cancel a co-owner's invitations with no notice to them. The step-3.0 revoke, in one call with the membership read, runs on the solo path only, where no co-owner exists.
- Delete Account while a member joins after the last membership read (an owner's direct add, or an invitation created after the revoke) ↔ a peer host reaps the new member's working data. The cure is `owner_gone` and `list_open` refusing any workspace with a member row (migration 197), a second `owner_gone` check after each peer's session drain and before its reap, and finalize marking such a request retained, reported as `request-retained-late-member` and `retained_late_member`.
- A Settings data export whose claim stamp failed, or whose `failed` update errored with the row state unknown ↔ the job stays `running` with no email until the next web process start resets it, and the one-active-job index blocks a new request meanwhile. The cure is a Sentry event (`dsar-export-claim-stamp`, `dsar-export-failed-update-unknown`) and the failed-job runbook's re-queue after the 30-minute check; an automatic re-queue was declined because a live slow worker would be run twice.
- A retired web host ↔ every account deletion waits up to 24 h longer to finalize while the remaining hosts report `roster_mismatch`. Erasure is delayed, never skipped. The cure is the reconciler runbook's "Retiring a web host" order (destroy the server and its volume, confirm, file the destruction record, then the roster change) and its optional early row delete.
- A retired web host whose volume survives ↔ a deleted user's tree left on `hcloud_volume.workspaces["web-N"]` (it carries `prevent_destroy`, so destroying the server leaves it) while finalize closes the request and counts it as complete once the roster drops the host. The cure is the one gate before the roster drop (ADR-338 items 4 and 31, review round 6): the server and its volume destroyed together through the operator-local full-scope apply (planned on the retirement PR's head before the merge; it always replaces the proxy certificate and the Inngest host too, and the Inngest replace runs in a maintenance window through its own dispatch, review round 7), the volume confirmed gone (not in Terraform state, not in the Hetzner project), and the destruction record filed. Until then the key stays on the roster, requests stay open and escalate, and the pooling gate refuses with `A_roster_key_not_web_host`. A detached or state-removed volume does not count, and a read showing that the host confirmed every open owner-gone request is evidence for the record, not a gate (the volume still holds every other user's copy).
- Settings > Team while the workspace has an anonymised pending invitation (the inviter or the invitee deleted their account; the kept-workspace path leaves the deleting user's invitations pending, and an invitee's own deletion does the same on `main` today) ↔ the page read the NULL invitee email as a string and crashed into the error boundary, so a co-owner could not open the Team page or revoke the row causing it. The cure (review round 6): the invitation type allows a NULL email, the row renders "Invitation (email removed)" and keeps its Cancel (revoke) action, every other `invitee_email` consumer was checked for the same assumption, and a component test renders a NULL row.

`requires_cpo_signoff: true`. `soleur:engineering:review:user-impact-reviewer` runs at review time.

## Architecture Decision (ADR/C4)

### ADR

- **Create ADR-338** (provisional, re-verified against `origin/main` by ship's ADR-Ordinal Collision Gate), "Per-host workspace-tree erasure: request ledger, in-process reconciler, report-only orphan sweep", via `soleur:architecture`. Decision: CTO Q2 + T1. Alternatives considered: synchronous peer fan-out over proxy TLS, an Inngest cron (rejected: one SDK URL reaches one host), a one-time volume wipe, and reusing `git_data_erasure_owner_gone` (rejected: provenance row resolved too early).
- **Amend ADR-068** with a dated addendum: the DSAR export source is chosen by the live lease, and the git-data store is the export source when this host does not hold the lease (CTO Q3). It cross-references the pending worktree-placement amendment owned by #13365 (PR-3), which this PR does not author.

### C4 views

At work time, read all three of `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}` and enumerate:
- (a) **external human actors**: the data subject (deletion and export requester), which is already modeled as the platform user. No new actor;
- (b) **external systems**: Supabase (existing), the git-data store host (existing), Sentry and Better Stack (existing). No new vendor;
- (c) **containers and stores touched**: the web-platform app container on each web host, Supabase (new table), the git-data store (new read edge for export);
- (d) **relationships that change**: "web app → git-data store: DSAR export fetches worktree heads", "web app (every host) → Supabase: erasure requests and per-host done rows (record / mark done / finalize)", and the account-delete description, which now reaches every web host.

Model the reconciler as a **component inside the web-platform container** (it runs on every host and was chosen over Inngest; an edge label alone hides that). Edit `model.c4` for (c) and (d), and fix any description these changes falsify ("deletes the workspace" on the handling host only). Run `apps/web-platform/test/c4-code-syntax.test.ts`, `apps/web-platform/test/c4-render.test.ts` and `plugins/soleur/test/c4-count-parity.test.sh` green.

### Sequencing

ADR-338 is authored now in `status: accepted` for the ledger and reconciler. The sweep's reap mode is described as gated on #13388. The ADR-068 worktree-placement amendment lands with PR-3 (#13365). This PR only references it.

## Infrastructure (IaC)

### Terraform changes

- `apps/web-platform/infra/sentry/issue-alerts.tf`: **one** new `sentry_alert`,
  `dsar_workspace_source_unavailable`. It filters `op=dsar-workspace-source-unavailable` and copies the
  trigger set of `art17_workspace_tree_erasure_incomplete` (first_seen, reappeared, regression,
  `event_frequency_count` 1h value 0), so every repeat from a misconfigured host re-alerts (CTO B-9).
  Its `frequency_minutes` is unique in the file: 48 was free on 2026-12-02, and it is re-checked at the
  last rebase. Regenerate `infra/sentry/alert-reference.json` and add
  `test/sentry-dsar-workspace-source-alert-op-contract.test.ts`.
- **Erasure alerting needs no new rule** (CTO B-2). Every erasure event goes under the existing
  `op=workspace-tree-erasure` with a `kind` tag, and an op-contract test asserts that every `kind`
  reaches `art17_workspace_tree_erasure_incomplete`.
- No host change: `ci-deploy.sh`, `cloud-init.yml` and the `Dockerfile` are not touched, because PR-3
  owns them.

### Apply path

On merge, `apply-sentry-infra.yml` applies the one new alert rule. Migration 195 runs through
`web-platform-release.yml`: migrate, then verify-migrations, then deploy. Neither needs a host
replace, and neither causes downtime. The blast radius is one alert rule and two new tables.

### Host fan-out

Not applicable. No `terraform_data` SSH provisioner is added or edited. The reconciler reaches every
web host because the app container runs on every web host, web-2 included at LB weight 0. No
provisioner is involved.

### Distinctness / drift safeguards

Migration 195 runs on prd through the release workflow's order, and on dev through the same
migration runner against the dev project (`hr-dev-prd-distinct-supabase-projects`). The existing
Sentry rule targets the prd project only.

### Vendor-tier reality check

The plan uses no new vendor feature. Better Stack log lines use the existing container log shipping.

## Observability

```yaml
liveness_signal:
  what: "per-host reconciler tick line `workspace_tree_erasure_reconciler host=<web-N> build=<sha> open=<n> done=<n> failed=<n> skipped_live=<n> root=<ok|unverified> paused=<0|1> oldest_open_age_s=<n>`, sweep line `workspace_tree_orphan_sweep host=<web-N> build=<sha> ... mode=report_only`, and `dsar_export_temp_reaper host=<web-N> build=<sha> removed=<n>`, all plain non-JSON stdout"
  cadence: "reconciler every 5 min, sweep every 6 h, temp reaper hourly and at boot, on every web host whose identity source is web-host-key"
  alert_target: "existing Sentry rule art17_workspace_tree_erasure_incomplete (op=workspace-tree-erasure, any kind) -> operator email; new rule dsar_workspace_source_unavailable (CTO B-9) -> operator email"
  configured_in: "apps/web-platform/server/workspace-tree-erasure-reconciler.ts, apps/web-platform/server/workspace-tree-orphan-sweep.ts (count lines are plain non-JSON stdout because vector.toml app_container_warn_filter drops pino JSON below level 40); apps/web-platform/infra/sentry/issue-alerts.tf (existing rule; one new DSAR rule)"

error_reporting:
  destination: "Sentry web-platform project (SENTRY_DSN), via reportSilentFallback / warnSilentFallback"
  fail_loud: "op=workspace-tree-erasure with kind in {escalation-20d, escalation-28d, ledger-write-failed, roster-empty, roster-mismatch, request-stale-owner, table-absent, identity-unverified, root-unverified}; op=dsar-workspace-source-unavailable (host tag); serve refusal prints predispatch_audit_refused reason=<word> in the cf-lb-overlay step summary"

failure_modes:
  - mode: "a peer host never writes its done row (container down, root unverified, live member, reap error)"
    detection: "oldest_open_age_s and failed/skipped_live/root in that host's tick line; escalation-20d/28d events from any host's age read naming the missing host keys"
    alert_route: "art17_workspace_tree_erasure_incomplete (existing, op-only filter) -> operator email"
  - mode: "account-delete cannot write the request row after 3 attempts"
    detection: "the deletion itself fails closed with 'Account deletion failed at workspace-erasure-record. Please try again.' (CTO B-10) and op=workspace-tree-erasure kind=ledger-write-failed"
    alert_route: "art17_workspace_tree_erasure_incomplete -> operator email; the user sees the existing failed-deletion error and retries"
  - mode: "the roster is empty or disagrees with a host's done row"
    detection: "kind=roster-empty / kind=roster-mismatch from the reconciler's finalize step"
    alert_route: "art17_workspace_tree_erasure_incomplete -> operator email"
  - mode: "a deletion aborted after the request row (user rows still exist)"
    detection: "kind=request-stale-owner once per day for a request older than 24 h"
    alert_route: "art17_workspace_tree_erasure_incomplete -> operator email"
  - mode: "migration absent when the code starts, or the canary/unkeyed process"
    detection: "kind=table-absent once per process; kind=identity-unverified once per process"
    alert_route: "art17_workspace_tree_erasure_incomplete -> operator email"
  - mode: "export cannot read the git-data store (transient after 3 retries, or non-transient)"
    detection: "job failed with failure_reason workspace_source_unavailable (no partial archive) + reportSilentFallback op dsar-workspace-source-unavailable tagged with the host"
    alert_route: "new sentry_alert dsar_workspace_source_unavailable with the art17 trigger set (first_seen, reappeared, regression, event_frequency_count 1h value 0) so every repeat re-alerts -> operator email"
  - mode: "stale .dsar-export-* temp dir survives a crash"
    detection: "dsar_export_temp_reaper removed=<n> line in Better Stack (non-zero means a crash left one); Sentry warn when removed>0"
    alert_route: "Sentry warn event -> operator email via the default issue-stream rule"
  - mode: "a serve dispatch without a valid pre-dispatch audit"
    detection: "the serve-only step exits 1 with predispatch_audit_refused reason=<word> before any plan"
    alert_route: "failed workflow run notification to the dispatcher"

logs:
  where: "container stdout -> Better Stack (soleur-web-platform, host_name soleur-web-1 / soleur-web-2); GitHub Actions run logs for cf-lb-overlay"
  retention: "Better Stack hot window plus S3 archive per the existing source retention; Actions logs 90 days"

discoverability_test:
  command: bash apps/web-platform/scripts/workspace-tree-erasure-status.sh   # a ~10-line wrapper around scripts/betterstack-query.sh with a fixed query
  expected_output: "RECONCILER_OK or RECONCILER_STALE"
  credentials_required: "Better Stack query read (BETTERSTACK_QUERY_HOST/USERNAME/PASSWORD from doppler prd_terraform) — loop liveness (is each host's reconciler ticking on the deployed build) exists only as container log lines in Better Stack (the ledger rows themselves are in Supabase, readable by service role); no unauthenticated endpoint exposes it, and adding one would publish erasure-ledger state"
```

## Encryption Posture

```yaml
at_rest:
  - store: supabase.prd (new tables workspace_tree_erasure_requests and workspace_tree_erasure_done, plus a monthly counter)
    mechanism: provider-managed:Supabase AES-256 at-rest encryption (the existing supabase.prd ledger row)
    evidence: scripts/encryption-posture-ledger.json store supabase.prd (existing row; no change to its evidence)
    defends_against: a seized or decommissioned Supabase storage medium; a raw provider-side disk image
    does_not_defend: a leaked service-role key or a SECURITY DEFINER RPC misuse reads every request and done row (workspace_id, host key, timestamps); Supabase backups retain resolved rows until rotation (unmeasured, as for mig 182)
    disclosed_as: docs/legal/data-protection-disclosure.md 10.3(k) (extended by this PR, CLO L1)
    live_verification: available
  - store: web-host container writable layer under WORKTREE_ROOT (working copies, $HOME/.claude/projects transcripts, .dsar-export-* temp dirs)
    mechanism: plaintext-exception
    evidence: apps/web-platform/Dockerfile comment above useradd ("nothing is mounted there"); apps/web-platform/infra/ci-deploy.sh docker run binds (no WORKTREE_ROOT bind)
    defends_against: nothing at rest; the content is deleted at each redeploy (container removal)
    does_not_defend: a seized or RMA'd root disk, a root-disk snapshot, or any root on the host reads current content and may recover deleted content from unoverwritten blocks
    disclosed_as: docs/legal/data-protection-disclosure.md 4.2 qualification "(qualified December 2, 2026, ref #13173)" (qualifying text, not an encryption claim)
    live_verification: unavailable:no in-container placement probe exists until #13365 lands
in_transit:
  - connection: web host app -> git-data store (export fetch of worktree heads)
    enforced_at: apps/web-platform/server/git-data-client.ts fetchFromGitData (SSH transport with pinned host key, resolveGitDataHostKeyPin in server/git-data-replication.ts)
    tls: SSH (pinned ed25519 host key) over the Hetzner private network
    cert_verification: on
    does_not_defend: a compromised git-data host or a leaked transport key reads the fetched repository
    disclosed_as: docs/legal/data-protection-disclosure.md 4.2 (repository store on a separate LUKS-encrypted server)
  - connection: web host app -> Supabase (ledger RPCs)
    enforced_at: apps/web-platform/lib/supabase service client (existing HTTPS client; no new connection)
    tls: HTTPS TLS 1.2+
    cert_verification: on
    does_not_defend: a leaked service-role key
    disclosed_as: docs/legal/data-protection-disclosure.md (existing Supabase transfer entry)
exception:
  justification: the web-host writable layer holds the working copy, the session transcripts and, from this PR, the transient export temp copy; all three share one disk and one cure (PR-3 bind onto the LUKS volume), ruled acceptable by the CLO (L7) for the subject's own Art. 15 copy with a finally, a 2 h reaper and a reap on deletion
  tracking_issue: "#13365"
  reevaluate_when: PR-3 deploy shows the findmnt LUKS check and the write probe passing on soleur-web-1 and soleur-web-2 in Better Stack
  expires_on: 2027-03-01
```

## Task Design

```yaml
tasks:
  - task: workspace-tree-erasure-reconciler
    trigger: in-process setInterval every 5 min on every web host whose identity source is web-host-key (started in server/index.ts at boot), plus one tick at boot
    services: reads Supabase workspace_tree_erasure_requests and writes workspace_tree_erasure_done via SECURITY DEFINER RPCs for host_key = resolveHostId(); reads workspace_tree_erasure_owner_gone and the worktree leases; deletes host-local tenant artifacts (reap roots, transcripts, .dsar-export-<id>-* dirs); Sentry + plain stdout
    next: finalize deletes a request and its done rows and bumps the non-identifying counter once every roster host is done
    human_reentry: the runtime flag workspace-tree-erasure-reconciler-paused (getRuntimeFlag, read every tick, default false) stops it without a redeploy; escalation events at 20d/28d name the hosts still missing; a request is never purged on a timer
    dedupe: done rows are INSERT … ON CONFLICT DO NOTHING on (workspace_id, host_key); one reconciler per host (identity gate) and an idempotent reap make a repeated tick harmless; reaping an absent path counts as success only after the root proof passed
    source_dedupe: not a ticket source
  - task: workspace-tree-orphan-sweep
    trigger: in-process setInterval every 6 h on every web host whose identity source is web-host-key, plus once 10 min after boot
    services: lists UUID-named entries under the raw reap roots; reads workspace_tree_erasure_owner_gone; writes one count line per root to stdout and a Sentry breadcrumb; contains no removal code (CTO B-1)
    next: nothing; the reap arm is a separate reviewed PR under #13388
    human_reentry: none needed (read-only); the operator reads the counts on #13388
    dedupe: side-effect free
    source_dedupe: not a ticket source
  - task: dsar-export-temp-reaper
    trigger: at boot and hourly on every web host (same module, its own interval)
    services: removes <raw WORKTREE_ROOT>/.dsar-export-* dirs older than 2 h; one stdout count line; Sentry warn when removed>0
    next: nothing
    human_reentry: the bound constant in dsar-export.ts; a non-zero count is a crash signal read from Better Stack
    dedupe: age predicate (>2 h, longer than the export job timeout, asserted by test) means a live export's dir is never selected; removal of an absent path is a no-op
    source_dedupe: not a ticket source
```

## Guard Contract

### Guard 1 — merge-target positional census ignores flag values (ship-kb-archive-gate.sh)

**Property.** For every `gh pr merge` argv, the positional census sees exactly the operands that are not flag values. A value consumed by `-t/--subject`, `-b/--body`, `-F/--body-file`, `-A/--author-email` or `--match-head-commit`, in either the spaced or the glued form, is never counted as a positional.

**Assembly.** Every census in `ship-kb-archive-gate.sh` that reads merge operands has to go through one chokepoint, `_drop_flag_values`. Those censuses are the `_pos_scan` `awk` census, the `--match-head-commit` second-positional branch (`MERGE_TARGET_WHY="a second positional beside the bare PR number…"`) and the `-R` `_ptr_args` read. A future second copy of the helper in another hook would be a second assembly member; today none exists.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | remove `-F/--body-file` from `_drop_flag_values`'s value-flag list | RED (the space-form fixture denies) |
| 2 | feed `_pos_scan` the raw `_scan_args` again (bypass the chokepoint at its dispatch) | RED |
| 3 | apply the chokepoint to `_pos_scan` but NOT to the `--match-head-commit` branch (second census after a compliant first) | RED (`--match-head-commit "$H" --body-file /p 123` fixture denies) |
| 4 | strip only the glued `--body-file=` handling | RED (`-F/p` glued fixture) |
| 5 | drop only the glued `-F<p>` form from the helper's value handling | RED (the glued fixture row) |

**Harness rows:** a must-PASS input that is not the canonical, `gh pr merge 123 --squash -F /tmp/x.md --auto`, with flags in a non-canonical order. A suite edit that drops the space-form row must make the row-count floor in the test file go RED. Pin the count of `g1_pass`/`g1_deny` rows for the `--body-file` family in the test itself.

### Guard 2 — auto-close scanner always scans the branch commit bodies (pre-merge-auto-close-scan.sh)

**Property.** A merge whose branch commit bodies contain a closing keyword for a tracker is denied, whatever `--body-file`/`-F`/`--body` override is present and however it is spelled.

**Assembly.** Every way an override can be given is in scope. That covers `--body-file <p>`, `--body-file=<p>`, `-F <p>`, `-F<p>`, an inline `-b/--body` and an unreadable override, and each one must reach the same scan set {body file (if readable), branch bodies}. The chokepoint is the single `SCAN_SURFACES` assembly that `COMMIT_SURFACE` reports. The deny text's "Fix:" remedy is the guard's own advice surface, so it is in scope as well.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | restore "body file REPLACES branch bodies" (scan the file only when it is readable) | RED (clean file + dirty branch fixture) |
| 2 | make the override parser match only the space form (current code) | RED (`=` form + dirty file fixture) |
| 3 | scan the body file and the FIRST branch commit only (second member after a compliant first) | RED (fixture with the keyword in the 2nd of 3 commits) |
| 4 | the deny text again prescribes `--body-file` as sufficient | RED (a string assertion on the Fix paragraph) |
| 5 | the hook allows the merge when the commit-body read fails or returns no commits | RED (stubbed `gh pr view` with no `commits` must deny) |
| 6 | the commit bodies are read from local `HEAD` instead of the PR's `commits` | RED (fixture whose local HEAD is clean while the PR's commits are dirty) |

**Harness rows:** a must-PASS input, clean file plus clean branch bodies containing `Ref #N`. A suite mutation that replaces the gh binstub with one that reports success for everything must turn the dirty-branch row RED in the harness self-check.

### Guard 3 — run ledgers are never lost by cleanup-merged (worktree-manager.sh)

**Property.** After `cleanup-merged` removes a worktree, every `.soleur/runs/*` directory that existed in it exists byte-identical under the shared root, and no existing ledger at the shared root was overwritten. A worktree whose ledger cannot be moved is not removed.

**Assembly.** Every removal arm in `cleanup_merged_worktrees()` (the `git worktree remove` call and any `rm -rf` fallback) must go through one pre-removal relocation call. A second removal arm is the class to look for.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | delete the relocation call | RED (ledger missing after reap) |
| 2 | move the relocation AFTER `git worktree remove` (reorder; the property is about the window) | RED (nothing left to move, ledger missing) |
| 3 | relocate only the first `.soleur/runs/*` dir (two runs in one worktree) | RED |
| 4 | allow overwrite at the destination (`mv -f`) | RED (pre-seeded destination changed) |
| 5 | on a failed move, still remove the worktree | RED |
| 6 | the seal step reads only the worktree-relative `RUN_DIR` after relocation | RED (the seal finds no ledger) |

**Harness rows:** a must-PASS case, a merged worktree with NO `.soleur/runs` that is reaped normally. A suite edit making the fixture's `git-common-dir` the worktree itself must turn the shared-root assertion RED.

### Guard 4 — `mode=serve` refuses without a valid pre-dispatch audit (cf-lb-predispatch-audit-check.sh)

**Property.** `ga_pool_update` with `mode=serve` plans nothing unless a CLO pre-dispatch audit is filed for this dispatch. The audit must be on main and dated today, with a read no older than 12 h, no `unclassified` row, counsel or decline when an arms-length row exists, findings A and B dispositioned, and no earlier completed serve (whatever its conclusion) and no re-run attempt using it (review round 2, R2-6).

**Assembly.** Every path to a weight>0 plan inside `cf-lb-overlay.yml`: today that is the `ga_pool_update` serve branch only. The step must be the FIRST serve-only step, and the test pins the ordered step list. The check script is the single implementation, and the workflow step only invokes it. Any future arm that plans `web2_lb_weight=1` is a second member, and the step-order pin in `tests/scripts/test-cf-lb-overlay-gate.sh` is where that surfaces.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | a fixture with an `unclassified` row | RED (exit 1, `reason=unclassified`) |
| 2 | the workflow step's `if:` changed to `false`, or the step moved after the plan (the guard's own dispatch) | RED (`test-cf-lb-overlay-gate.sh` step-order pin) |
| 3 | an audit whose first row is classified and whose SECOND row is `unclassified` | RED |
| 4 | filename date of yesterday | RED (`reason=stale_date`) |
| 5 | an `arms-length` row with no `external_counsel:` | RED |
| 6 | #13364 open and no `finding_b:` key | RED |
| 7 | the same path in any prior completed serve run's title, or a re-run attempt (stubbed `gh run list`) | RED (`reason=reused`) |
| 7b | the same path in a queued or in-progress serve run (stubbed) | RED (`reason=concurrent_serve`) |
| 8 | the ref is not main | RED |
| 9 | #13389 open while every legal key is present (stubbed) | RED (`reason=product_blocker_open`; no key bypasses it) |

**Harness rows:** a must-PASS fixture that is not the canonical. It has today's date, `read_utc` 11 h old, owner and alias rows only, and the acceptance keys present while the issues are open (stubbed). A suite edit that makes the stub `gh` print nothing must make row 7 RED, not PASS. In that case an unknown run list fails closed with `reason=run_list_unreadable`.

**Anchor.** The audit file is on `main`, which only a reviewed PR can change, and the reuse check reads GitHub's own run history. Neither the gate nor its fixtures can supply both.

### Guard 5 — the reconciler never reaps a live owner's tree

**Property.** `reapWorkspaceTenantArtifacts(id)` is reached from the reconciler only after `workspace_tree_erasure_owner_gone(id)` returned TRUE in the same tick and the live-member guard passed. Any RPC error, timeout or non-boolean result means no reap.

**Assembly.** `reapWorkspaceTenantArtifacts` has two callers. One is account-delete, which has its own proof: the in-cascade deletion. The other is the reconciler's open-request loop, which must go through one `reapIfOwnerGone(id)` chokepoint. The sweep has no reap code in this PR (CTO B-1), so it is not a caller. A future third caller, the #13388 reap arm, must use the same chokepoint.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | the RPC stub returns an error; the code treats it as gone | RED (live tree removed) |
| 2 | the reconciler calls `reapWorkspaceTenantArtifacts` directly (bypass the chokepoint) | RED (the call-site census test counts callers other than account-delete that skip `reapIfOwnerGone`) |
| 3 | a 2-request tick where request 1 is owner-gone and request 2 is live; the loop reuses request 1's verdict | RED |
| 4 | reorder: reap, then ask owner-gone | RED (a spy observes the call order) |
| 5 | the live-member guard is skipped (this host holds a live lease) | RED |

**Harness rows:** a must-PASS case is an owner-gone request whose paths are absent after the root proof passed. It writes the done row, because a missing entry counts as success. A suite edit that makes the RPC stub always return TRUE must turn the "live owner" row RED.

### Guard 6 — the orphan sweep removes nothing in this PR

**Property.** The sweep module `server/workspace-tree-orphan-sweep.ts` cannot remove, rename or unlink anything, because it contains no code that does.

**Assembly.** This covers the module and everything it imports. Its import graph must not reach `removeWorkspaceDir`, `removeWorkspaceDirAsync`, `reapWorkspaceTenantArtifacts`, or the `rm`, `unlink`, `rmdir` or `rename` functions of `fs`/`fs/promises`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | the sweep module imports `reapWorkspaceTenantArtifacts` | RED (the import-census test) |
| 2 | the sweep module imports `fs/promises` `rm` under an alias | RED (the census reads the resolved specifiers, not local names) |
| 3 | the sweep moves into the reconciler module again, which imports the reaper | RED (the file-boundary pin) |
| 4 | a runtime run over an owner-gone fixture calls any fs mutation | RED (a spy on the real `fs` module) |

**Harness rows:** a must-PASS case is a sweep over an owner-gone fixture that emits its count line and leaves the fixture byte-identical. A suite edit that stubs the import census to return an empty list must be caught by a positive control: the reconciler module's census does list `reapWorkspaceTenantArtifacts`.

### Guard 7 — an export never omits workspace files silently

**Property.** Every **completed** export manifest carries exactly one `workspace_source` in {`local_working_copy`, `git_data_store`, `none`, `none_store_disabled`}. A store failure never produces a completed archive. It ends in `status: "failed"` with `failure_reason: workspace_source_unavailable` and a Sentry event (CTO R-retry). `git_data_store` always comes with `uncommitted_changes_not_included`.

**Assembly.** Every return path of `resolveDsarWorkspaceSource` and every branch in `enumerateWorkspaceFiles` that returns early (the `stat` catch, `!isDirectory()`, a null path). The early returns in `enumerateWorkspaceFiles` are the second assembly, and they must no longer be reachable without a source verdict.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | restore the silent `catch { return { included, skipped } }` with no source verdict | RED |
| 2 | the store-fetch failure path completes the archive (with `none` or a skip) instead of failing the job | RED |
| 3 | two worktrees in the store, only the first materialized | RED (the second worktree's file missing) |
| 4 | the lease check is skipped (local copy always preferred) | RED (the non-holder fixture exports the stale local tree) |
| 4b | the lease check reads only the first worktree (holder of worktree 1, not of worktree 2) | RED (mixed-lease fixture must store-build) |
| 4c | the store-disabled host skips without reading its local path | RED (flag-off fixture with local files must export them) |
| 5 | the temp dir is not removed on throw | RED (an fs assertion after a forced throw) |

**Harness rows:** a must-PASS case, a subject with no workspace at all, giving `workspace_source=none`, no Sentry event and a completed export. A suite edit that stubs `fetchFromGitData` to resolve without writing anything must make row 3 RED.

## Deferrals

Each deferral has an issue (`wg-when-deferring-a-capability-create-a`):

| Deferred item | Why | Tracking |
|---|---|---|
| #13365: working copies and transcripts onto the LUKS volume, ADR-068 placement amendment | A merge touching `ci-deploy.sh` reaches both prod hosts through `deploy_pipeline_fix`, so it needs its own revert (CTO Q4/S1) | #13365 (open; design brief posted) |
| Orphan-sweep reap mode on prod (the web-2 backfill since 2026-11-08) | Irreversible data deletion. Operator authorization after the report-only read (CTO S3) | #13388 (blocks #12986) |
| Session continuity across hosts | CTO Q5: rebuild from `messages`. Out of this PR's scope | #13389 |
| Re-offer of a complete export to affected accounts | It contacts users, so it is an operator act (CLO L4) | #13390 |
| Retention for relocated run ledgers at the shared root | CTO B-6: kept out of this PR's scope | #13398 |
| Orphan-sweep reap arm (code) | CTO B-1: an irreversible delete needs its own reviewed PR | #13388 |
| Docs PR-A (DPD §10.3(b) revert), PR-B (export text), PR-C (at-rest text) | The CLO L2/L3/L4 evidence is post-deploy | #13364, #13366 and #13365 respectively (each stays open until its docs PR merges) |

## Risks

- **Wrong-owner reap (data loss).** Mitigated by Guard 5 (owner-gone first, fail-closed), report-only sweep mode (Guard 6) and the >1 h mtime floor.
- **Peer host permanently down.** Rows age, and the 20d/28d escalation fires from the age read. A host removed from the roster resolves its rows only through a destruction record (CLO L1).
- **Export fetch cost.** A store fetch of every worktree head per export. The size is bounded by the existing `bundle_too_large` cap, and exports are rare and run one job per tick.
- **Legal text drift.** Verbatim CLO wording, SHA re-pins and both legal-doc gates. No revert happens in this PR.
- **Precedent diff (deepen-plan 4.4, 2026-12-02).**

  | Pattern | Precedent | Plan vs precedent |
  |---|---|---|
  | SECURITY DEFINER RPCs, `SET search_path = public, pg_temp`, REVOKE from `PUBLIC, anon, authenticated` then GRANT to service_role | mig `182_git_data_erasure_pending.sql` | Matches. Tables are also revoked from service_role, as 182 does. |
  | Ledger `.down.sql` | 182's down file refuses to drop a populated ledger | Copied: 195's down file refuses while a request row is open. |
  | Age-reader index | `git_data_erasure_pending_requested_at_idx` | Copied on `requested_at`. |
  | `-- RETENTION:` header line | migs 180/184/185 (182 has prose only) | Follows 180/184/185. |
  | In-process poller started in `server/index.ts`, `unref`'d, stopped on SIGTERM | `startStuckActiveReaper`, `startCcIdleReaper` and siblings | Matches. The identity gate wraps `describeHostIdentity()` in `try/catch`, as `hostIdentityBootReport` does. |
  | Fleet-wide runtime flag | `"new-sessions-paused"` via `getRuntimeFlag(name, ANON_IDENTITY)` | Matches once registered in `RUNTIME_FLAGS`. |
  | No-clobber move | `lib/tmp-classify.sh` (`mv -n` plus post-check) | Copied. |
  | Store fetch with membership, host-key pin, URL guard | `fetchFromGitData` in `git-data-client.ts` | Same helpers. Differs: multi-namespace refspec and an explicit `store_disabled` result. |
  | Escalation tiers 20d/28d, 1 h re-emit | `cron-git-data-erasure-redrive.ts` | Same tiers and re-emit. Differs: `kind` value on the existing rule, and a 24 h (not 3 d) stale-owner warning. |
  | Per-host done rows with `finalize(p_roster)`; per-host in-process erasure loop | none: the existing redrive is an Inngest cron | **No precedent; pattern is novel.** Reviewers should scrutinize finalize and the roster semantics. |

- **The diff is large (two PR slices in one).** The phases are independent and each has its own tests, so review can proceed phase by phase. PR-1 and PR-2 share no deploy path (CTO S1).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "#13373 ship: arm hooks disagree on --body-file spelling, and the merge queue ignores it (COMMIT_MESSAGES)" [brief] | Phase 1, Guards 1–2 | mapped |
| 2 | "#13384 ship: cleanup-merged reaps the feature worktree before its run-health ledger is sealed" [brief] | Phase 2, Guard 3 | mapped |
| 3 | "#13364 account-delete: erasure reaps workspace trees only on the host that handles the request; web-2 copies survive (P1)" [brief] | Phase 3, Phase 6 item 1, Guards 5–6, #13388 | mapped |
| 4 | "#13365 git-data: WORKTREE_ROOT working copies sit on the unencrypted root disk on every web host (P1)" [brief] | — (follow-up one-shot on #13365; ruled design posted) | descoped — justification: CTO Q4/S1 reviewer-grade reason. A `ci-deploy.sh` merge auto-applies to both prod hosts and must be revertible without undoing the erasure fixes. The brief permits a split "only if a reviewer-grade reason forces it, and say why" |
| 5 | "#13366 dsar-export: export silently omits all workspace files when the working copy is missing (P1)" [brief] | Phase 4, Guard 7, #13390 | mapped |
| 6 | "#13351 legal: pre-dispatch conditions for the next web-2 weight>0 serve" [brief] | Phase 5, Guard 4, CTO Q5 ruling posted on #12986, #13389 | mapped |
| 7 | "in ONE PR if feasible (split only if a reviewer-grade reason forces it, and say why)" [brief] | Split Assessment below; decision-challenges rows Q4/S1 | mapped |
| 8 | "#12986 is an operator authorization, NOT a work target: do not close it, reference it with \"Ref\", never \"Closes\"" [brief] | frontmatter `closes:` excludes 12986; AC-17 | mapped |
| 9 | "Production acts (redeploy, serve dispatch) stay operator holds." [brief] | `## Deferrals`; no step dispatches, redeploys or wipes; AC-18 | mapped |
| 10 | "1. `ship-kb-archive-gate.sh`: treat the token after `--body-file` / `-F` / `--body` / `-b` / `--subject` / `-t` as a flag value in the `--match-head-commit` positional census." [issue #13373] | Phase 1 item 2 | mapped |
| 11 | "2. `pre-merge-auto-close-scan.sh`: when `main` has a merge queue (or `squash_merge_commit_message != PR_BODY`), do not let a `--body-file` override replace the branch commit bodies as the scanned surface. Scan both." [issue #13373] | Phase 1 item 3 (always both, CTO Q7) | mapped |
| 12 | "3. Fixture rows in both hooks' `.test.sh` for each spelling." [issue #13373] | Phase 1 item 1 | mapped |
| 13 | "1. `cleanup-merged`: skip a merged worktree whose `.soleur/runs/*/run_health.json` is not yet `sealed`. Alternatively, move the unsealed ledger to `<repo>/.soleur/runs/` before removing the worktree." [issue #13384] | Phase 2 item 2 (the move, CTO Q6) | mapped |
| 14 | "2. `completion-floor.sh` and `pipeline-tally.sh`: accept `--pr` / `--branch`, and point ship's close-out step at them so a detached worktree resolves the right run." [issue #13384] | Phase 2 items 3–5 (`completion-floor.sh` gains `--pr`/`--branch`; `pipeline-tally.sh` already has `--branch` and is unchanged, CTO B-5) | mapped |
| 15 | "A deletion erases or verifiably fans out to every web host that can hold the user's trees, or the deletion records a pending per-host erasure that a reconciler completes and that alerts on failure." [issue #13364] | Phase 3 items 1–5 | mapped |
| 16 | "The disposition is recorded in `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` re-evaluation triggers (append-only), or in the #12986 pre-dispatch file." [issue #13364] | Phase 6 item 4 | mapped |
| 17 | "When the cross-host reap merges, revert the data-protection disclosure §10.3(b) per-host deletion qualification under a dated note (canonical and mirror, SHA re-pin)." [issue #13364 comment, CLO D39] | Docs PR-A after the L2 evidence (CLO L2 supersedes "when … merges") | descoped — justification: CLO ruling L2, 2026-12-02. A merge proves neither deployment nor history coverage, so the revert waits for the five L2 conditions. #13364 stays open to carry it |
| 18 | "Close web-2's 2026-11-18T12:44:04Z–14:08:06Z window with a read, without SSH or a volume probe, of the first completed production container swap on web-2 after 14:08:06Z" [issue #13364 comment] | Phase 7 item 5 (agent read at work time) | mapped |
| 19 | "Two reads are recorded on this issue" [issue #13365] | Phase 7 item 5 (checkpoint read recorded now; snapshot read with PR-3) | mapped |
| 20 | "The export builds workspace files from the store when the working copy is missing; otherwise it records a named skip, shows it in the export, and mirrors it to Sentry." [issue #13366] | Phase 4 (stricter than asked: after retries the job fails rather than completing with a skip, CTO R-retry + CPO C2) | mapped |
| 21 | "A count-only read (hash prefixes only) of exports since 2026-11-05 that returned zero workspace files is recorded here, and a complete export is re-offered to each one found." [issue #13366] | Phase 7 item 5 (read); #13390 (re-offer) | mapped |
| 22 | "1. The `mode` input description in `.github/workflows/cf-lb-overlay.yml` names that heading." [issue #13351 comment] | Phase 5 item 1 | mapped |
| 23 | "2. A `serve`-only step refuses to run without a `knowledge-base/legal/audits/*-clo-predispatch-*.md` filed for this dispatch." [issue #13351 comment] | Phase 5 item 2 | mapped |
| 24 | "The CTO decides how at #12986." [issue #13351] | CTO Q5 ruling posted on #12986 (issuecomment-7351466173); #13389 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phase 1 (hook files and tests) | asks 1, 10–12 | asked |
| Phase 2 (worktree-manager, completion-floor, ship SKILL, pipeline-tally-render reference, run-health-schema) | asks 2, 13–14 | asked |
| Phase 3 migration, ledger, reconciler, account-delete write | asks 3, 15 | asked |
| Phase 3 report-only orphan sweep | ask 3 ("web-2 copies survive") | asked |
| Phase 3 transcript reap (`claudeProjectSlug` export) | "any working tree or session file under `WORKTREE_ROOT` on another host" [issue #13364] | asked |
| Phase 3 Sentry alerts in `issue-alerts.tf` | "that alerts on failure" [issue #13364] | asked |
| Phase 4 store-built export, `dsar-workspace-source.ts` | asks 5, 20 | asked |
| Phase 4 stale export-temp reaper and the id-bearing temp dir name | — | inferred — justification: the CLO L7 conditions (b)/(c) make the store-built export acceptable before PR-3; without them the Phase 4 temp copy is an unbounded plaintext residue |
| Phase 5 gate script, workflow step, test pins | asks 6, 22–23 | asked |
| Phase 5 #13389-CLOSED check (no bypass) | — | inferred — justification: CPO condition C1(a), 2026-12-02. It also blocks the operator's #12986 serve with no bypass, which #13351 did not ask for; surfaced in decision-challenges as a user-challenge for the PR body |
| Phase 5 `external_counsel` / findings A-B checks | — | inferred — justification: CLO L6. Without them, a file with an arms-length row and no counsel answer, or with findings open, passes the gate that ask 23 requires |
| Phase 6 L1 disclosure (DPD/PP/GDPR/Art. 30) | — | inferred — justification: CLO L1 requires the disclosure in the same PR as the ledger write path (ask 15), as the mig-182 precedent did |
| Phase 6 L3 transcript correction and L7 export-copy sentence | — | inferred — justification: CLO L3/L7. Present-tense gaps that start at this PR's deploy; publishing without them makes the public text false |
| Phase 6 counsel-review addendum | ask 16 | asked |
| Phase 6 encryption-posture ledger row | — | inferred — justification: CLO L7(3) plus `lint-encryption-posture.py`. The store has no ledger row today, and the plan's Encryption Posture section requires one |
| Phase 7 ADR-338, ADR-068 addendum, C4 | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable` (plan Phase 2.10). A new per-host reconciler substrate and a new export source are architectural decisions |
| Phase 7 tracking issues #13388/#13389/#13390 | asks 9, 21, 24 | asked |
| `apps/web-platform/scripts/workspace-tree-erasure-status.sh` | — | inferred — justification: `hr-observability-as-plan-quality-gate` requires a no-SSH discoverability command, and per-host reconciler state is only in Better Stack |
| `server/agent-outer-wrap.ts` export of `claudeProjectSlug` | — | inferred — justification: CTO T1 constraint 1 (import, never duplicate, so the slug cannot drift) |

### Split Assessment

- Subsystems touched: 8 — `.claude`, `plugins/soleur`, `apps/web-platform`, `.github`, `tests`, `scripts`, `docs`, `knowledge-base`
- Planned files: about 52 | Estimated changed lines: about 2,600
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — **already split by CTO ruling.** PR-3 (#13365: `ci-deploy.sh`, `cloud-init.yml`, `Dockerfile`, ADR-068 placement) is carved out because its merge auto-applies to both prod hosts and must revert independently. PR-1 (hooks) and PR-2 (app, gate, legal) stay together in #13387 per CTO S1. They touch disjoint subsystems with no shared deploy path. Because ship squash-merges, #13387 lands as ONE commit on `main`, so reverting one slice is a path-limited revert (`git revert --no-commit <sha>` then `git checkout <sha>^ -- <other slices' paths>`), using the per-slice path lists in `## Rollback`. Splitting them further would delay the P1 blockers of #12986 for no safety gain. The `docs`/`knowledge-base` roots are the legal and architecture records that CLO L1 and `wg-architecture-decision-is-a-plan-deliverable` require to ship with the code.

## GDPR Gate (plan Phase 2.7)

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

The gate was run inline against this plan on 2026-12-02. It was triggered by the new migration
`195_*.sql` (and the review-round migrations `196_*.sql` and `197_*.sql`) and by the `single-user incident` threshold. Column names only; no values.

- **`GDPR-Art-6` — lawful basis: satisfied.** The migration header carries the CLO-drafted
  `LAWFUL_BASIS:` line (Art. 6(1)(c), mig-182 posture). Columns: `workspace_id`, `requested_at`
  (requests); `workspace_id`, `host_key`, `done_at` (done rows).
- **`GDPR-Art-5e` — retention: Suggestion, applied.** The table holds a pseudonymous identifier with
  no timer-based removal by design. A `-- RETENTION:` header line is added to Phase 3 item 1, and the
  public retention text is the CLO L1 sentence.
- **`GDPR-Art-17` — erasure: satisfied by design.** There is deliberately no FK to `users`/`workspaces`
  (the ledger records the erasure and must outlive the cascade). The reconciler is the caller-site of
  every new RPC (`record_…_request` from `account-delete.ts`; `list_…_open`, `mark_done_…` and
  `finalize_…` from the reconciler; `workspace_tree_erasure_owner_gone` from the reconciler and the
  sweep). So `GDPR-Art-17-caller` does
  not fire: every RPC has a wired call site in this PR.
- **`GDPR-Chapter-V` — cross-border: none.** No new vendor, SDK or environment variable reaching a
  non-EEA processor. Sentry and Better Stack get hash prefixes only (CLO L1).
- **`GDPR-Art-9` — special category: none.** No column matches the Art. 9 list. No critical-finding
  escalation.
- **DL-04 (Art. 20 portability): improves.** Phase 4 closes the silent omission in the subject's
  export.
- **Art. 32 (security of processing): residual, disclosed.** The export temp copy and the transcripts
  sit on the unencrypted writable layer until #13365. This is accepted by CLO L7 with the four
  conditions and the encryption-posture `plaintext-exception` row.

## Acceptance Criteria

### Pre-merge (in the PR)

- [ ] **AC-1 (#13373).** `bash .claude/hooks/ship-kb-archive-gate.test.sh` and `bash .claude/hooks/pre-merge-auto-close-scan.test.sh` pass. Both carry a row for each of `--body-file <p>`, `--body-file=<p>`, `-F <p>`, `-F<p>`, with and without `--match-head-commit`. Guard 1 and Guard 2 mutation rows are executed as RED cases in those suites.
- [ ] **AC-2 (#13373).** The auto-close deny text no longer contains the sentence fragment "this hook scans that file INSTEAD of the branch commit bodies". Its Fix paragraph names a message-only history rewrite. Assert on that anchor, not on a bare token (`cq-assert-anchor-not-bare-token`).
- [ ] **AC-3 (#13373).** A RED row removes `-F/--body-file` from `_drop_flag_values`'s value-flag list and the suite fails. `pre-merge-rebase.sh` is untouched (`git diff --quiet origin/main...HEAD -- .claude/hooks/pre-merge-rebase.sh`).
- [ ] **AC-4 (#13384).** `bash plugins/soleur/test/worktree-manager-cleanup-merged-run-ledger.test.sh` passes, covering Guard 3 rows 1–5 plus the must-PASS row.
- [ ] **AC-5 (#13384).** `completion-floor.sh --phase ship --pr <N>` resolves `pr-merged` from a detached checkout, and ship's close-out refuses with a named reason on a detached HEAD whose branch cannot be resolved (a test runs the close-out snippet with `HEAD` as the branch). `completion-floor.test.sh` covers the first; `git diff --quiet origin/main...HEAD -- plugins/soleur/scripts/pipeline-tally.sh` exits 0.
- [ ] **AC-6 (#13384).** `ship/SKILL.md`'s close-out passes `--pr`/`--branch`, and `pipeline-tally-render.md` passes `--branch`. `bun test plugins/soleur/test/components.test.ts` is green (no `description:` change). `ship/SKILL.md` has 121 bytes of body headroom, so the close-out edit stays at 71 bytes or less, or its prose moves to `references/`. `python3 scripts/lint-skill-body-budget.py --base origin/main` passes.
- [ ] **AC-7 (#13364).** Migration 195 applies on a fresh DB in the repo's migration test idiom. Its RPCs are `SECURITY DEFINER` with `search_path` pinned to `public, pg_temp`. Table privileges are revoked from PUBLIC/anon/authenticated/service_role. Every function has `EXECUTE` revoked from PUBLIC/anon/authenticated and granted to service_role only. The test lives at `apps/web-platform/test/supabase-migrations/195-workspace-tree-erasure-ledger.test.ts`, alongside an `rls-fuzz/` integration row. `host_key` has a CHECK on `^web-[0-9]+$`. The header carries the CLO `LAWFUL_BASIS:` line.
- [ ] **AC-8 (#13364).** In vitest, account-delete writes exactly one request row, before `deleteWorkspace`, and never calls `loadHostRoster`. A write that fails 3 times stops the deletion with the named error and `kind=ledger-write-failed`. A retried deletion keeps the first `requested_at`.
- [ ] **AC-9 (#13364).** In vitest, the reconciler:
  - lists only requests that lack this host's done row;
  - does nothing when the pause flag is set (`paused=1`);
  - works on nothing when the root proof fails (a missing or symlinked root, a failed write probe, or a `WORKSPACES_ROOT` with no workspace dir), emitting `kind=root-unverified`. An empty `WORKTREE_ROOT` with no `.claude/projects` still proceeds;
  - skips and counts `skipped_live` when this host holds a live lease or `workspace_members` is non-empty;
  - reaps only after `workspace_tree_erasure_owner_gone` returns TRUE, which is FALSE whenever `auth.users` or `public.users` still holds the id, even with a request row present;
  - writes its done row on success and none on failure;
  - finalizes a request only when the roster is non-empty and every roster key has a done row. An empty roster finalizes nothing and emits `kind=roster-empty`. A done row from a host outside the roster emits `kind=roster-mismatch`. A host added to the roster after the deletion adopts the request and must finish before it finalizes;
  - skips the tick and mirrors to Sentry once when the table is absent;
  - emits `kind=escalation-20d` and `kind=escalation-28d` at the thresholds.

  Guard 5 rows run as RED cases.
- [ ] **AC-10 (#13364, T1).** `reapWorkspaceTenantArtifacts(id)` removes, for every raw reap root, the tree, its `*.orphaned-*` siblings, the transcript dirs `<T>/<claudeProjectSlug(root/id)>` and `-*` siblings, and the owned `.dsar-export-*` dirs. It refuses a symlinked or non-child target. `claudeProjectSlug` is exported from `agent-outer-wrap.ts`; a grep test asserts exactly one definition repo-wide.
- [ ] **AC-11 (#13364).** The sweep module's import census contains no removal function, and a sweep over an owner-gone fixture leaves it byte-identical and emits exactly one `workspace_tree_orphan_sweep … mode=report_only` line per root (Guard 6).
- [ ] **AC-12 (#13364, #13366).** `terraform validate` passes on `infra/sentry/issue-alerts.tf` (in `infra-validation.yml`). The one new rule `dsar_workspace_source_unavailable` has a `frequency_minutes` that is unique in the file, re-checked against `origin/main` at the last rebase. `alert-reference.json` is regenerated. One op-contract test asserts that every erasure `kind` reaches `art17_workspace_tree_erasure_incomplete`, and another asserts that `dsar-workspace-source-unavailable` reaches the new rule.
- [ ] **AC-13 (#13366).** The `dsar-workspace-source.test.ts` and `dsar-export*.test.ts` scenarios (a)–(g), including (d2) and (d3), of Phase 4 pass, and Guard 7 rows run as RED cases. Every manifest carries `workspace_source`. The temp dir is `<WORKTREE_ROOT>/.dsar-export-<workspace_id>-<uuid>` with mode 0700, and it is gone after success, throw and abort. The stale-temp reaper removes dirs older than 2 h, and a test asserts 2 h > `JOB_HARD_TIMEOUT_MS` (30 min). A transient store failure is retried 3 times. After that, or on any non-transient failure, the job ends `failed` with `failure_reason: workspace_source_unavailable` and no archive.
- [ ] **AC-14 (#13351).** `bash scripts/cf-lb-predispatch-audit-check.test.sh` passes Guard 4 rows 1–9 plus the must-PASS fixture. `bash tests/scripts/test-cf-lb-overlay-gate.sh` passes with the new step first among the serve-only steps. `bash apps/web-platform/infra/lb-weight-gate.test.sh` passes (no new `web2_lb_weight` tokens). The `mode` and `predispatch_audit` input descriptions contain the literal `Legal condition for every web-2 weight>0 dispatch (#13173)`.
- [ ] **AC-15 (legal).** The DPD/PP/GDPR canonical and mirror edits (L1, L3 present tense, L7) carry the CLO wording from `clo-drafted-texts.md`, with the angle-bracket fields filled. `bash apps/web-platform/scripts/check-tc-document-sha.sh` and `legal-doc-consistency.test.ts` are green. No December 2 qualification sentence is removed: a diff check shows the string "qualified December 2, 2026, ref #13173" count unchanged per file.
- [ ] **AC-16 (records).** `python3 scripts/lint-encryption-posture.py --today 2026-12-02` (pinned date, so an unrelated row's expiry cannot flip it) is green with the new `plaintext-exception` row, `tracking_issue` `#13365` and `expires_on` ≤ 2027-03-01. The counsel-review addendum is append-only (`git diff` shows additions only to that file). The Art. 30 PA-39 entries are extended. The runbook "prose only" sentence is replaced.
- [ ] **AC-17.** The PR body uses `Closes #13373`, `Closes #13384`, and `Ref #13364`, `Ref #13366`, `Ref #13365`, `Ref #13351`, `Ref #12986`. No closing keyword precedes #12986, #13364, #13365, #13366 or #13351 anywhere in the PR body, title or branch commit bodies (the Phase 1 scanner itself enforces this at merge).
- [ ] **AC-17b.** Before the PR is marked ready, both edited hooks are run on this branch's own `gh pr merge` arm command (the exact command ship will issue) and pass. Commit messages in this branch must not carry a closing keyword before #13364, #13365, #13366, #13351 or #12986.
- [ ] **AC-21.** `bash apps/web-platform/scripts/workspace-tree-erasure-status.test.sh` passes: with a stubbed `betterstack-query.sh`, fresh tick lines print `RECONCILER_OK`, stale ones print `RECONCILER_STALE`, and a failed query exits non-zero.
- [ ] **AC-18.** No step in the diff dispatches `cf-lb-overlay.yml`, runs a release or redeploy, sets the reconciler pause flag, or wipes a volume. The diff adds no sweep reap code (CTO B-1). `git diff --quiet origin/main...HEAD -- apps/web-platform/infra/ci-deploy.sh apps/web-platform/infra/cloud-init.yml apps/web-platform/Dockerfile` exits 0.
- [ ] **AC-19 (ADR/C4).** ADR-338 exists (ordinal re-verified at ship), and ADR-068 carries the dated DSAR-source addendum. The C4 tests named in `## Architecture Decision (ADR/C4)` are green.
- [ ] **AC-20.** `apps/web-platform` vitest suites touched by this PR, the `plugins/soleur` bun suites and the shell suites above pass. `tsc --noEmit` is clean for `apps/web-platform`.

### Post-merge (agent, read-only; no SSH; recorded on the named issue)

- [ ] **AC-P1.** Better Stack shows a `workspace_tree_erasure_reconciler host=web-1 build=<merge-deploy sha>` line and a `host=web-2 build=<same sha>` line, and the status probe prints `RECONCILER_OK` (exit 0) for both: `workspace-tree-erasure-status.sh --since 15m --build "$(git rev-parse <merge-sha>)"` (the full 40-char sha). A line that exists but carries a reason word (`heartbeat_failed`, `roster_invalid`, a root-proof word) fails this AC. Anchoring on the deploy SHA (AP-027), not only the host name, means a pre-merge container or a replaced host cannot satisfy it. Record this on #13364 as CLO L2 condition 2.
- [ ] **AC-P2.** The `workspace_tree_orphan_sweep … mode=report_only` counts for both hosts are recorded on #13364 and #13388 (hash prefixes only).
- [ ] **AC-P3.** The D39 read is recorded on #13364: the first completed `ci-deploy` swap row for `soleur-web-2` after 2026-11-18T14:08:06Z, plus a later `soleur-web-platform` startup line.
- [ ] **AC-P4.** The count-only export read since 2026-11-05 is recorded on #13366 and #13390.
- [ ] **AC-P5.** `apply-sentry-infra.yml` applied the one new alert rule, `dsar_workspace_source_unavailable` (run conclusion `success`).
- [ ] **AC-P6.** Each host's heartbeat row is fresh, through the reconciler runbook's `ro_query`: `select host_key, now() - last_seen_at < interval '75 minutes' as fresh, (select rolbypassrls from pg_roles where rolname = current_user) as reader_bypasses_rls from public.workspace_tree_erasure_hosts order by 1`. FAIL unless `web-1` and `web-2` are both `fresh = true` and `reader_bypasses_rls` is `true`. The threshold is the 1 h refresh window plus two ticks: the heartbeat rewrites the row only once it is older than 1 h, on the next 5-minute tick, so a healthy host's row reaches 65 minutes; a 1-hour threshold would fail a healthy host for up to five minutes of every hour. The finalize roster guard depends on this table. Record it on #13364 with AC-P1.

## Domain Review

**Domains relevant:** Engineering, Legal, Product

Fresh sweep, 2026-12-02. No brainstorm preceded this plan:
- **Marketing, Sales, Finance:** none. No pricing, positioning or spend change.
- **Operations:** none. No new vendor, expense or tool. The one new Sentry alert rule sits on the existing plan.
- **Support:** none for this PR. The #13390 re-offer email may draw replies, and that operator act is tracked there.

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled every technical fork (Q1–Q7, S1–S3, T1, R-retry), as recorded in
`decision-challenges.md`. In summary:
- the work is split into three PR slices, and #13365 is carved out because a `ci-deploy.sh` merge auto-applies to both prod hosts;
- the per-host ledger, in-process reconciler and report-only sweep replace a synchronous fan-out;
- the export is built from the store unless this host holds the live lease, and it fails rather than ship a partial archive;
- the R5 gate takes a `predispatch_audit` input and is the first serve-only step;
- ledgers move to the shared root before `cleanup-merged` reaps a worktree;
- the auto-close scanner always scans both surfaces.

### Legal

**Status:** reviewed
**Assessment:** The CLO agent ruled L1–L7. In summary:
- the ledger disclosure and Art. 30 PA-39 land in this PR;
- every revert of a December 2 qualification waits for post-deploy evidence in a follow-up docs PR (A/B/C);
- this PR also corrects the transcript omission, adds the export temp-copy sentence and the encryption-posture exception row, and adds two R5 gate checks (counsel and findings A/B);
- #13364 and #13366 stay open (`Ref`), because issue closure is read as the legal disposition.

The drafted texts are in `clo-drafted-texts.md`.

### Product/UX Gate

**Tier:** advisory
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

No file under `components/`, `app/**/page.tsx` or `app/**/layout.tsx` is created or edited, so the
mechanical UI override does not fire. The tier is advisory because the export README and the failure
email are user-read copy.

CPO sign-off is **conditional**, and every condition is applied in this plan:
- **C1(a):** the R5 gate requires #13389 CLOSED, with no bypass. #13389 now blocks #12986 and its "Re-evaluate when" reads "met".
- **C2:** wording constraints for the export README and email (Phase 4 item 2c), plus the CTO retry ruling, so no partial archive is ever produced.
- **C3:** resolved by the CLO on 2026-12-02. The dialog sentence "Your account and conversations are deleted from our application" refers to the application's database records, which are deleted at once, so it needs no change in this PR. Re-read it at the L2 revert (docs PR-A).

Leaving the Delete Account flow without a user-facing change is accepted. Flagging a partial export
on the download screen is a CPO follow-up that is not needed for this PR.

## Test Scenarios

The scenarios are specified next to the code they test, and are not restated here:
- Phase 1 item 1 and Guards 1–2 (hook argv spellings);
- Guard 3 (ledger relocation);
- Phase 3 and Guards 5–6 (ledger, reconciler, sweep, transcript reap);
- Phase 4 (a)–(g) and Guard 7 (export source, retry, temp dir, reaper);
- Guard 4 rows 1–9 (R5 gate).

Each guard's mutation rows run as RED cases in its suite. AC-1 to AC-20 name the exact commands.

## Operator Holds

These are production acts the operator authorizes. This PR performs none of them:
- **the merge itself.** `web-platform-release.yml` fires on any push touching `apps/web-platform/**`. Merging #13387 therefore applies migrations 195, 196 and 197, deploys both web hosts, and turns the ledger write on, with no separate redeploy step. The PR body's first line states this, so the merge authorization is an informed one;
- the orphan-sweep reap arm, a separate reviewed PR under #13388 that the operator authorizes after the report-only counts. This PR ships no reap code;
- setting the `workspace-tree-erasure-reconciler-paused` runtime flag (an emergency stop; the reconciler is on at merge);
- the re-offer email to affected export accounts, on #13390;
- any `cf-lb-overlay.yml mode=serve` dispatch, on #12986, which stays blocked by #13365, #13388 and #13389 and by the R5 gate.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, holds only stub text, or omits the threshold fails `deepen-plan` Phase 4.6. This one is filled (`single-user incident`).
- **Merging is the production act.** `web-platform-release.yml` fires on any push under `apps/web-platform/**`, so the merge applies migrations 195, 196 and 197, deploys both hosts and enables the ledger write. The PR body's first line must say so.
- **Migration 195 and ADR-338 ordinals.** Both were free across every `origin/*` ref on 2026-12-02; the highest found are 189 and ADR-337. Re-run the all-refs check at the last rebase before merge.
- **Encryption-posture expiry.** The `inngest sdk_url` exception expires 2026-12-10. From that date `lint-encryption-posture.py` fails every PR, so AC-16 can go red for a reason outside this diff.
- **Deploy canary.** The canary runs this same server next to the outgoing container, with no host key and with `/workspaces` shared. Every new loop checks that its identity source is `web-host-key` before it claims, sweeps or reaps.
- **`pipeline-tally.sh` consumers.** `stop-hook.sh`, `run-health-emit.sh`, `write-budget-marker.sh` and merge-pr (`|| true`) all call it, so the tally is not changed. On a detached HEAD, `git rev-parse --abbrev-ref HEAD` prints `HEAD`, not an empty string, so an `-n` test alone fails open.
- **R5 gate timing.** The audit file must be on `main` and dated today (UTC), with `read_utc` no more than 12 h old. The CLO audit PR therefore merges on the same UTC day as the dispatch.
- **`cf-lb-overlay.yml` pins are exact key sets.** `run-name` and job-level `permissions` each need a pin edit plus a mutation row that removes them.
- **DSAR `failure_reason`.** The column is free text (mig 041), so `workspace_source_unavailable` needs no migration. The failure-email copy is selected by reason, so it needs a branch for the new value.
- **Better Stack shipping.** The vector shipper keeps only pino level 40 and above. Every count line the plan says reaches Better Stack is plain stdout or `warn`.
- **Unverified (CTO A-P2): co-member use of ex-solo trees.** Does a promoted co-member keep using an ex-solo tree? If yes, the existing step-3 local reap in `account-delete.ts` already affects it, and this PR does not change that. At work time, read `workspace-resolver.ts` for the promoted member's path. File an issue if the tree is shared.
- **Unverified (CTO T1): flag-off sessions.** Do flag-off sessions persist per-tenant files under the real `$HOME`? Verify before the CLO L1 wording claims "the record the agent keeps", and add any such path to `reapWorkspaceTenantArtifacts`.

## Rollback

#13387 lands as one squash commit. Each slice can be reverted alone with a path-limited revert. The
slices and their paths:

- **Hooks (#13373):** `.claude/hooks/pre-merge-auto-close-scan.sh`, `.claude/hooks/ship-kb-archive-gate.sh` and their `.test.sh` files.
- **Ship scripts (#13384):** `plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh`, `plugins/soleur/scripts/completion-floor.sh` and its test, `plugins/soleur/skills/ship/**`, `plugins/soleur/skills/one-shot/references/run-health-schema.md`.
- **App (#13364, #13366):** `apps/web-platform/server/**`, `apps/web-platform/test/**`, `apps/web-platform/scripts/workspace-tree-erasure-status*.sh`, `apps/web-platform/infra/sentry/**`, migrations 195, 196 and 197 with their down files, and `apps/web-platform/supabase/verify/195_*.sql`, `196_*.sql` and `197_*.sql`.
- **R5 gate (#13351):** `.github/workflows/cf-lb-overlay.yml`, `scripts/cf-lb-predispatch-audit-check*.sh`, `tests/scripts/test-cf-lb-overlay-gate.sh`, `scripts/test-all.sh`, the runbook.
- **Legal and records:** `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, `apps/web-platform/lib/legal/legal-doc-shas.ts`, `knowledge-base/legal/**`, `scripts/encryption-posture-ledger.json`.

Rolling back the app slice after migration 195 has run on prod goes in this order:

1. Revert the app code. The reconciler stops with the next deploy. The ledger tables stay; nothing reads them.
2. Do **not** run `197_*.down.sql`, `196_*.down.sql` then `195_*.down.sql` while any request row is open. Open rows are the Art. 17 record of unfinished erasures. Read the count (service role) first. Dropping the tables needs a recorded disposition from the CLO agent. The order (197, then 196, then 195, each only after the one before it exited 0) and the three tracking rows are in the reconciler runbook's Rollback section.
3. The L1 disclosure (DPD 10.3(k), PP 4.16, GDPR 3.18, PA-39) becomes false once the reconciler stops. Revert the legal slice in the same revert, or add a dated "suspended" note. The legal slice can never stay live without the app slice.
4. A revert of the app slice removes the migration files, their down files and verify/195-197 from `main` together; the applied schema stays. With the verify files gone, `verify-migrations` stops checking 195-197, and with the migration files gone, the migrate job never applies them again. The tables stay until the CLO-ruled down migrations run. Delete a tracking row only per the reconciler runbook's Rollback step 5: for a down that exited 0, after the revert removed that migration file. A tracking row deleted while its file is still on `main` makes the next release apply the migration again; a verify file left on `main` after its down ran fails `verify-migrations` and blocks every later deploy. Shared dev applied 195-197 too: the runbook's Rollback step 6 runs the same down files there, in the same order, deletes dev's tracking row of each that exited 0, and expects the dev drift probe to print `No dev-vs-main migration drift detected.`. A request that blocks `197.down.sql` while its owner's account still exists (an abandoned deletion) is never marked retained; the runbook lists it separately and removes it with a guarded, operator-authorized delete.
