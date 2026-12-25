---
title: "chore: retire the FR-S2 fork-object probe"
type: chore
date: 2026-12-25
slug: chore-retire-fr-s2-probe
branch: feat-one-shot-13946-retire-fr-s2-probe
issue: 13946
refs: [13946, 14393, 14394, 14436]
closes: []
priority: p2
domain: engineering
lane: cross-domain
brand_survival_threshold: none
---

# chore: retire the FR-S2 fork-object probe

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-25. **Reviewers:** code-simplicity, TypeScript, deployment-verification and architecture, plus CTO rulings.
The first three also served as the plan-review panel. The full agent and skill fan-out was not run: this is a deletion PR.

**What changed**

1. Two proposed guards were cut and the four commits were reordered, so no commit is red on purpose.
2. The merge go now approves one exact head, and both destroyed addresses are read from the PR's Terraform plan before it is asked for.
3. The acknowledgement commit needs its own review evidence. Without it ship's arm check refuses the merge. It is reviewed locally, before
   the merge go (CTO, REVIEW-5).
4. A merge freeze from a peer session is now a step of the ship phase.

**Still open:** the items under "Not verified in planning" in Risks.

## Overview

**Merging this PR changes production.** It deletes the unused GitHub environment `fr-s2-probe` and its deployment policy
through the per-merge Terraform apply, and it starts a routine web-app release. No flag changes and no user-facing behaviour
changes.

The FR-S2 probe was built to measure whether a repository-scoped token can read fork objects. The founder chose a different
control on 2026-12-24: the scoped mint refuses such repositories. That check is live (PR #14634, merge commit 5fd33c3098,
web app 0.479.9), so the probe has no job left. This PR removes the workflow, both scripts, the suite, the environment and the
three secrets in it. It keeps the guard that stops any workflow from naming the deleted environment, now in its own file, and
fixes two small text and test leftovers from #14393 and #13946.

PR body uses `Ref #13946` and `Ref #14393`. Both issues stay open. The broker flag stays off.

## Research Insights

### Premise validation (2026-12-25)

| Claim | Check | Result |
|---|---|---|
| The admission check is live | last comment on #13946; PR #14634 merged 2026-12-24T22:15Z | holds |
| `retire` has not run | the environment lists exactly three secrets, written 2026-12-23 | holds |
| The environment is protected and idle | created 2026-12-17; one required reviewer; one `main` policy (id 71458944); probe runs 51468034918 and 51358576317 finished, none pending | holds |
| The fork exists | `jikig-ai/mu1-fixture-fork`, public, not archived | holds; it stays |
| No competing PR | `collision-precheck.sh` for #13946 and #14393: only this PR (#14682). It also printed two processes of another worktree's push checks, unrelated | holds |
| TS-7's target exists | `git grep cronFailureRouting` on main: no hit. Commit 21bfdd73f9 removed it from #14350 before merge | **stale**: see Reconciliation |
| "Four commits" in the learning | PR #14634 commits after ae536f9c9: c93dbb5dc, 8f300bb0e, 7ac2b0cf9 (empty), 945490be5, 044fbd8f6 (empty); fixed in 577a8e781 | five, two empty |
| Code and reference inventory is complete | `git grep -iE 'fr[-_]s2'` over the whole tree | listed under Files |

### Facts that shape the design

- `cmd_retire` deletes the three secrets, ignores each delete's exit code, then lists the environment and fails unless all three
  names are gone. It never touches the fork. It checks only its own three names, so the read-back below is separate. The script
  sources no other file, so a copy taken from `origin/main` runs on its own.
- `prevent_destroy` does not survive removal of the block. HashiCorp: the rule "doesn't prevent Terraform from destroying a
  resource if you remove its configuration"
  ([lifecycle](https://developer.hashicorp.com/terraform/language/meta-arguments/lifecycle)). This was read, not measured: a
  local throwaway test was refused by the repository's Terraform hook.
- A bare `-target` on an address with no configuration plans its destroy. Precedents: #9071, #13218 then #13334, #14562 then
  #14647.
- `squash_merge_commit_message` is `COMMIT_MESSAGES`. `[ack-destroy]` therefore works only from a **branch commit message**, on
  its own line. The PR body does not reach the merge commit.
- `terraform-target-parity.test.ts` is 1,000,066 bytes, over semgrep's 1,000,000 limit, and declares exactly 600 tests
  (`TEST_FLOOR = 600`). Removing the TR4 scanner and the `fr-s2-probe` describe leaves 989,871 bytes and 595 tests (measured at commit C).
- `sentry-issue.sh --redact` masks emails and bearer values only. `conversationId` survives, so the runbook lookup still works.
- The suite holds 280 s of leg 7 (1,259 s summed; the slowest leg is 1,760 s). Removing it needs no rebalance.
- Every `bearer-curl.sh` function that the probe calls (`bc_curl`, `bc_ok_var`) is used by other suites (21 and 4 files). The
  deletion takes no shared coverage except the TR4 rows, which move (Guard 1).

### Learnings applied

- `2026-12-24-deleting-a-finished-probe-deleted-the-only-tests-of-the-library-it-used.md`: list what only the deleted suite
  covered, before deleting. Done above.
- `2026-10-12-retiring-a-probe-by-file-list-left-a-derived-baseline-row-and-live-runbook-claims.md` and
  `2026-09-24-followthrough-retirement-headers-underenumerate-touch-points.md`: the file list is a floor; sweep and regenerate.
- `2026-09-27-an-import-block-breaks-terraform-test-and-a-count-ack-reaches-every-destroy.md`: the acknowledgement counts; it
  does not name addresses. The operator's go and the after-check name them.
- `2026-07-17-workflow-env-gate-references-unprovisioned-environment-auto-approves.md`: why TR4 stays after the destroy.
- `2026-10-04-a-new-suite-is-invisible-to-repo-ratchets-until-tracked-...md`: `git add` the new test file before running ratchets.
- `2026-12-10-every-fix-i-made-to-the-alias-check-was-checked-against-one-byte.md` says to append to dated records. The
  checklist line orders in-place corrections of our own learning, so only the commit-count sentence and session error 8 are edited.

### Property List

1. Nobody can start the probe, and its three secrets no longer exist in GitHub.
2. The unused environment is gone, and no other live resource is destroyed with it.
3. No workflow can name `fr-s2-probe` again unnoticed.
4. No registration, baseline, count or live document still points at a deleted file.
5. An unreadable entry in the unrouted cron-monitor map is reported, not skipped.
6. An on-call reader of the missing-field exception knows the three causes, where to look, and what to do with the issue.

### Cut List

- A new follow-up issue for the leftover `-target` lines: a line on #13946, which stays open, covers it.
- A CODEOWNERS row for the new test file: `*` already names the same owner.
- Porting the 17 Python rows as they stand: the trigger and allowlist-parity rows lose their subject.
- Rebalancing the test legs: not needed (see above).
- A test that pins the two bare `-target` lines, and a scan of `.github/` for the `FR_S2_` secret names: proposed first, then cut in plan
  review (CTO). The census check and the AC4 sweep cover both, and the secrets will not exist.
- An ADR amendment: ADR-325's 2026-12-24 amendment already records the decision that ends the probe.

### External and registry research

Skipped, except the HashiCorp page above. This is a deletion with strong local precedent, so the community-registry overlap check
was not run.

## Research Reconciliation: Brief vs. Codebase

| Brief | Reality | Plan response |
|---|---|---|
| "restore TR4 to zero binders" | Two copies exist: Python in the deleted suite, TypeScript in the parity test. Most mutation rows are only in Python | One TypeScript copy in a new file, with the rows carried over |
| "Include TS-7" (parenthesised unrouted key) | `cronFailureRouting` never reached main. `unroutedEntries` in `sentry-cron-monitor-routing-parity.test.ts` has the same blind spot | Fix the live one; hand the original to #14436 (CTO) |
| The `.tf` file is undecided | The 2026-12-17 plan expected to keep it and rewrite its comment | Destroy it here (CTO; replaces that expectation) |
| "Run `retire` BEFORE deleting the scripts" | The branch deletes them before review ends | `retire` runs before `main` loses the script, from a copy of `origin/main` (CTO: run it late, when the PR is reviewed and green) |
| Fork note: `retire` needs "no fresh go" (CTO-F5) | `hr-menu-option-ack-not-prod-write-auth` requires one | Fresh typed go; the CTO withdrew that clause |

## Proposed Solution

### Commit order

- **A. Delete the probe and move TR4.** The four files go; the scanner, allowlist and TR4 test leave the parity file for the new
  one; every registration is swept. One commit, because the deleted suite reads the allowlist out of the parity file.
  `TEST_FLOOR` 600 -> 599, with a history line.
- **B. Small fixes:** TS-7, runbook, learning, review bullet.
- **C. Destroy the environment:** delete the `.tf`, add the census entries, remove the pins. `TEST_FLOOR` 599 -> 595.
- **D. Empty commit** whose body names both addresses and the plan run, and carries `[ack-destroy]` alone on a line. It is created
  locally and pushed only on the operator's go. `git diff <archive commit> <D>` must be empty.

**If the merge go is withheld:** drop the unpushed D, revert C and ship A and B. Then four files are deleted, `TEST_FLOOR` is 599,
AC4 also allows the `.tf` and its pins, AC9, AC12 and AC13 do not apply, and the second hold is removed. #13946 records that the empty
environment and its stale comment remain (editing the comment would itself start an apply). If D was already pushed, move to a new
branch without it: a revert leaves the token in the squash message. The revert is a new commit, so run `soleur:review` again before
arming. AC1 then means four files, and AC3 expects 599.

### Terraform retirement (commit C)

1. Delete `apps/web-platform/infra/fr-s2-probe-environment.tf`.
2. Leave both `-target=` lines in `apply-web-platform-infra.yml` untouched. Without them the destroy is never planned, and census check
   G4c refuses the deletion.
3. Add both addresses to `INTENDED_DESTROYS["apps/web-platform/infra"]` with the reason `#13946 PR 2`, and the comment "remove only after
   the environment reads 404".
4. In the parity test, remove `fr_s2_probe` from `REVIEWERS_RATCHET`, its `toContain` line, the exactly-`{main}` test, and the whole
   `fr-s2-probe` describe (three tests are left in it after commit A), each with its comment block. No replacement test (CTO; G4c covers
   this PR).

After the 404, a later PR removes the two `-target` lines and the two census entries. The line for it goes on #13946.

### New TR4 file (commit A)

`plugins/soleur/test/workflow-environment-binders.test.ts`. One pure function, `binderFindings(files)`, returns a list of findings
over `[file name, text]` pairs; an empty list means clean. The stale-exemption check is
inside it. The header states why it exists: a workflow that names a deleted environment makes GitHub recreate it with no reviewers and
any branch allowed. It must not claim that a secret is at stake, and it cites ADRs by name, not by a `knowledge-base/` path (such a path
would add a row to the kb-consumers baseline).

TS-8: `jobs` and `job` are `unknown`, narrowed by a type predicate that excludes arrays. No `any`, and no cast that hides the narrowing.
Nothing type-checks this folder and no Bun types are installed. Write a scratch `bun-test.d.ts` that declares `test`, `describe` and
`expect` for the module `bun:test`, do not import `./helpers` (it imports `bun`), and run from `apps/web-platform`:

```bash
node_modules/.bin/tsc --noEmit --strict --skipLibCheck --module esnext --moduleResolution bundler --target es2022 --types node \
  ../../plugins/soleur/test/workflow-environment-binders.test.ts <scratch>/bun-test.d.ts
```

Accepted gap: a PR that only adds a workflow may not select this test in the local affected run. CI's required `test` check runs it.

### TS-7 (commit B)

`unroutedEntries` gains a list of what it could not read: entries its regex does not match, and a map value that is not a literal (such
as `merge(...)`), which is skipped today as well. `checkRouting` exposes it as `unparsedUnroutedEntries`, and `isClean` and
`formatFindings` use it; the message says to write an inline literal map with plain keys and string reasons. `merge(...)` is never
evaluated. The regex does not learn parentheses. All six live entries parse, so the real tree stays green. If this grows
past one field and one test, drop it and only record it on #14436 (CTO).

### Runbook text (commit B)

`credential-broker-alerts.md`, exception paragraph: replace the cause sentence and the "Action above does not apply" sentence so
that the paragraph says, in this order:

> GitHub's reply for a repository that is not explicitly public lacks `private`, `fork`, `forks_count` or `allow_forking`, or sends
> one in another type. There are three possible causes: the reply changed, GitHub never sent the field for that repository (ADR-325,
> amendment of 2026-12-24, residual 5), or a change to our own reply schema (`ScopedTokenReplySchema` in `server/github-app.ts`)
> dropped or retyped it. The missing field is not logged. To find the repository and its current settings, use the lookup under
> `chain-refused` (`stage: repository-fork-network`) below with this issue's id. [...] The Action above does not apply, except its
> last sentence: resolve the Sentry issue after triage; never archive it.

The sentences on repetition, on leaving the check, the flag and the release as they are, and on the CTO ruling stay byte for byte.

Lookup: add `--redact` to the `sentry-issue.sh --latest-event` command, and before the code block say that it reads the newest event
only, so its time should match the page; if it does not, a later refusal replaced the one that paged. The
lookup also works for a `mint-failed` event: `reportEgressChainRefused` puts `conversationId` in `extra` for every Sentry stage.

### Corrections (commit B; the last two bullets ride commit A)

Changed at review: the `egress-chain-measure.yml` clause and the injector-watch header comment were removed instead of reworded, the
runbook text above was reworded further, and the runbooks `spawn-dead-letter-triage.md` (`dataset=errors`), `followthrough-convention.md`
(the same rule) and `mu1-signup-workspace-verification.md` (the kept fork) were edited too.

- Learning of 2026-12-24 (affected-test list): "Four more commits landed before anyone saw it:" becomes "Five more commits, two of
  them empty, landed before anyone saw it:". Session error 8: "so that token could not be revoked" becomes "so any token minted
  there could not be revoked", and the next sentence becomes "It would
  have been read-only, for one public repository, and expired within an hour."
- `risk-tier-and-fix-rounds.md`: "passed through four commits" becomes "passed through five commits, two of them empty,".
- `scheduled-egress-injector-watch.test.sh`, two comments, and census row 44: point to the new TR4 file.
- `egress-chain-measure.yml` comment: FR-S2 was moved to #13946 and ended there on 2026-12-24, replaced by the admission check.

## Files to Create

- `plugins/soleur/test/workflow-environment-binders.test.ts`

## Files to Delete

- `.github/workflows/fr-s2-probe.yml`
- `scripts/fr-s2-probe.sh`
- `scripts/fr-s2-fixture-bootstrap.sh`
- `plugins/soleur/test/fr-s2-probe.test.sh`
- `apps/web-platform/infra/fr-s2-probe-environment.tf` (commit C)

## Files to Edit

- `plugins/soleur/test/terraform-target-parity.test.ts` (commits A and C)
- `tests/scripts/test-infra-privileged-tier-census.sh` (commit C: `INTENDED_DESTROYS`)
- `apps/web-platform/test/server/inngest/sentry-cron-monitor-routing-parity.test.ts` (TS-7)
- `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`: `python3 scripts/regenerate-shard-manifest.py --incremental --write`,
  never by hand. The diff must be one removed row in each.
- `scripts/workflow-consumer-census.tsv`: drop the probe's row, reword the injector-watch row, add a `census` row for the new file
- `plugins/soleur/test/fixture-relative-assert.baseline.txt`: `bash plugins/soleur/test/fixture-relative-assert.test.sh --write-baseline`
- `scripts/test-affected-kb-consumers.baseline.txt`: `bash scripts/test-affected-kb-consumers.test.sh --write-baseline` (six rows leave)
- `.claude/hooks/grep-q-pipe-guard.test.sh`: drop the exempt row, set `PJ_TRIPLES` to the count the suite prints (507 -> 506
  expected), add a history note
- `tests/scripts/argv-bearer-sweep/05-s4-through-guard2-row12.sh`: drop `scripts/fr-s2-probe.sh` from `S4_SCRIPT_MANIFEST`; lower
  `S4_POP_FLOOR` only if the printed population falls below it
- `.github/workflows/egress-chain-measure.yml` (comment; the edit starts that workflow's full measurement on the PR, which is accepted)
- `plugins/soleur/test/scheduled-egress-injector-watch.test.sh` (two comments)
- `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md`
- `knowledge-base/project/learnings/test-failures/2026-12-24-my-affected-test-list-stayed-green-while-an-unlisted-test-pinned-the-line-i-changed.md`
- `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`

**Not edited, on purpose.** `apply-web-platform-infra.yml`: its only references are the two `-target` lines, which must stay until the
destroy is proven. `github-app-scoped-mint.test.ts`: "FR-S2" names the requirement there. ADR-325, the PR-3b2 counsel review, the
archived plans, specs and brainstorm, and the learnings of 2026-12-18 and 2026-12-23: dated records.

## Open Code-Review Overlap

- #13854 (pin every graded apply line for host-creating jobs) names `terraform-target-parity.test.ts` and
  `apply-web-platform-infra.yml`. **Acknowledge:** a different concern, and it would add to a file this PR has to shrink.
- #7098 (audit `run:` bodies for `set -e`) names `apply-web-platform-infra.yml`. **Acknowledge:** no `run:` body changes here.
- #8881 (rebalance of the test legs) names `scripts/suite-shard-legs.tsv`. **Acknowledge:** one row leaves; no leg count changes.

## Operator Holds

- Hold: Operator-authorizes: run `retire` from `origin/main`'s copy of `scripts/fr-s2-fixture-bootstrap.sh`, which deletes the three secrets of the GitHub environment `fr-s2-probe`
- Hold: Operator-authorizes: push the acknowledgement commit D and its empty review commit T, and run ship's merge command for PR #14682 with `--match-head-commit` set to T, which deletes exactly `github_repository_environment.fr_s2_probe` and `github_repository_environment_deployment_policy.fr_s2_probe_main`

One go does not cover the other. Ask for them separately: the merge block does not exist until commit D does. Exact command for the
first, from the worktree root:

```bash
T="$(mktemp -d)" && git show origin/main:scripts/fr-s2-fixture-bootstrap.sh > "$T/retire.sh" && bash "$T/retire.sh" retire
```

It needs a signed-in `gh` user session and a Doppler session, so the lead session runs it, not a subagent. Expected last line:
`FR_S2_BOOTSTRAP retire=ok`. Undo while `main` has the script and the environment exists: the same copy with `relay`, which restores the
secrets from Doppler `dev_scheduled` and needs its own go. The Doppler source values are not touched: the nightly MU1 test uses them.

Exact command for the second: `git push`, then, after the review evidence comment names T, ship's whole arm block from
`review-evidence-comment.md`, section "Arm check". It ends in `gh pr merge 14682 --squash --auto --match-head-commit` with the head it
has just read. Show the operator the block and the SHAs of D and T, and arm only if the block reads T. If the head moves for any reason,
a main sync included, rebuild D and T and ask again.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. No product code changes. The realistic failure is internal: a
  refused or half-finished Terraform destroy blocks later web-platform infrastructure applies until someone recovers it.
- **If this leaks, the user's data is exposed via:** no path. The three secrets belong to a development-only GitHub App with read
  access to one public test repository, and this PR removes them.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** `none` rather than `aggregate pattern`, because no user, customer or live-token path is touched.
- `threshold: none, reason: the only sensitive paths touched are an unused reviewer-gated GitHub environment's Terraform file and test files, none of which a user or a live session reaches`

## Infrastructure (IaC)

### Terraform changes

Root `apps/web-platform/infra`. Two resources lose their configuration. No provider, variable or secret is added.

### Apply path

The normal push-triggered per-merge apply. Expected: two destroys, both addresses above, and no other delete, replace or reboot. No downtime and no host contact. Path triggers: `apply-web-platform-infra.yml` (the deleted `.tf`) and
`web-platform-release.yml` (a routine release). `infra-validation`, `version-bump-and-release`, `deploy-docs` and `codex-marketplace`
also run and change nothing about the environment. The Sentry, GitHub and rundevoo applies do not match. Nothing in the repository expects
the environment to exist.

### Distinctness / drift safeguards

Between the merge and the apply the environment is unused and holds no secrets. If the apply is refused, it stays live, empty and
protected, and the drift job lists both addresses as pending deletes, which is expected. Recovery: `apply-web-platform-infra-red-run.md`, section "Re-running". Never press a re-run button.

**If the apply is red and `fr-s2-probe` does not read 404 (AC13), the destroy did not finish.** Do not dispatch `manual-rerun`: a dispatch has no commit message, so
it cannot carry `[ack-destroy]` and stops at the guard again. Until the destroy finishes, every web-platform apply stops there. Recover
with a fix PR that touches a push path, keeps both `-target` lines and carries the token on its own line. Never remove the two `-target`
lines to unblock applies. Remove them and the two census entries only after `fr-s2-probe` reads 404 while `infra-privileged` reads 200,
and quote both reads in the cleanup PR.

**If the apply is red and it does read 404,** the destroy is done and a later step failed: follow the runbook and add no `[ack-destroy]`,
which would approve any other pending delete.

**A revert after the merge** must restore the `.tf` file first and the workflow in a later PR, after the apply has created the
environment. Restoring both at once lets the workflow run against an environment that does not exist (#6780). The three secrets do not
come back with a revert.

**Do not re-run the old probe runs 51468034918 or 51358576317 after the destroy.** Such a run could recreate the environment
unprotected. It would hold no secrets. This is inferred from the #6780 behaviour, not tested. GitHub allows a re-run for 30 days after
the first run (2026-12-23 for both), so repeat the 404 read on or after 2027-01-23. The cleanup PR does not wait for it. If that read is
200, Terraform no longer manages the environment: delete it through the API, on its own typed go.

### Vendor-tier reality check

None: a deletion needs no plan tier.

## Observability

```yaml
liveness_signal:
  what: "the `apply` job of apply-web-platform-infra.yml for the merge commit, and the HTTP status of the environment"
  cadence: "once, at the merge; the twice-daily drift job re-reads the root afterwards"
  alert_target: "the workflow's existing failure notification"
  configured_in: ".github/workflows/apply-web-platform-infra.yml"
error_reporting:
  destination: "GitHub Actions run annotations of the apply job; this PR adds no runtime code and no Sentry call"
  fail_loud: "the destroy guard ends the apply job red when a destroy is not acknowledged"
failure_modes:
  - mode: "destroy refused or failed"
    detection: "apply job conclusion is not success"
    alert_route: "existing apply failure notification; recovery in apply-web-platform-infra-red-run.md"
  - mode: "a destroy other than the two named ones"
    detection: "the Acked destroy group of the apply log names another address, or its Plan line does not end in 2 to destroy"
    alert_route: "reported to the operator at the post-merge check"
  - mode: "a workflow names the deleted environment"
    detection: "workflow-environment-binders.test.ts turns red in CI"
    alert_route: "the required test check blocks the pull request"
logs:
  where: "GitHub Actions run logs"
  retention: "the repository's Actions log retention"
discoverability_test:
  command: curl -sS -o /dev/null -w "%{http_code}" https://api.github.com/repos/jikig-ai/soleur/environments/fr-s2-probe
  expected_output: "200 or 404"
```

Before the apply this prints `200`; after it, `404`. It shows only that the state can be read. The real check is AC13.

## Encryption Posture

This PR adds no store and no connection. It removes one store, listed here because a `.tf` file is touched.

```yaml
at_rest:
  - store: "GitHub environment secrets of fr-s2-probe (removed by retire, then by the destroy)"
    mechanism: "provider-managed:GitHub Actions encrypted secrets"
    evidence: "https://docs.github.com/en/actions/concepts/security/secrets (libsodium sealed boxes), as declared in the 2026-12-17 plan"
    defends_against: "reading a stored value back from GitHub after it was written"
    does_not_defend: "a job that is approved into the environment reads the values in clear"
    disclosed_as: "not-publicly-claimed"
    live_verification: "available"
```

The separate checklist line "expires_on: 2027-03-17" is ticked on the read-back of zero secrets, not on the merge.

## Guard Contract

Write the rows of each guard before its code.

### Guard 1 — TR4: no workflow binds the retired environment

**Property.** No top-level workflow file mentions `fr-s2-probe`, comments included, and every job's environment can be read from the
file. Not seen: composite actions, scripts, other branches, and names written with YAML escapes or put together at run time. (Widened at review: STR-1-r.)

**Assembly.** One walk: every `*.yml` and `*.yaml` in `.github/workflows/` goes through `binderFindings`, which visits every entry of
`jobs`. Each job reaches an environment in one of three ways, and all three are judged there: its own `environment:` (string or
mapping), an expression in that value, or a reusable workflow it calls with `uses:`. In a file without another finding, any mention of
the name, ignoring case, is also a finding, so a parser gap or an API call cannot hide it. The live test also asserts that the files it
read equal the full directory listing. The allowlist is an exact set of two (file, expression) pairs.

**Mutation matrix.** Rows start from a synthetic base of one clean file and both allowlisted files with their live
expressions. First assert `binderFindings(base)` equals `[]`. Each row changes one thing and asserts the exact findings list.

| # | Mutation | Expected |
|---|---|---|
| 1 | A job binds the name: plain, quoted, `FR-S2-Probe`, or as `{ name: ... }` (four rows) | RED |
| 2 | Removed at review (CS-1-r): the live test compares its files with the full directory listing instead | - |
| 3 | A second job binds the name after a compliant first job in the same file | RED |
| 4 | Each of the six bad expressions of today's test, as an extra job inside each allowlisted file | RED |
| 5 | An allowlisted expression used in a third file, and in the other allowlisted file | RED |
| 6 | `uses:` names another repository, or this repository at another ref | RED |
| 7 | A file is not valid YAML | RED |
| 8 | The name is in an API call in a `run:` step, in a comment of an allowlisted file, or reaches a job through a merge key | RED |
| 9 | An allowlisted file loses its exempt job (stale exemption) | RED |
| 10 | `environment:` is a list, or a mapping without a string `name` | RED |
| 11 | `jobs` is a list, or a job is a list or a scalar (today's scan skips these) | RED |

Finding strings: `<file>:<job>` followed by `(binder)`, `(templated)`, `(non-local uses)`, `(unreadable environment)` or
`(unreadable job)`; `<file>` followed by `(yaml-parse-error)`, `(mention)`, `(unreadable jobs)` or `(stale exemption)`.

Row 4 must sit inside the allowlisted files. In a third file the rows stay red even if the exact match is weakened to a substring match,
which a prototype showed.

**Harness rows.** Must pass: a local `uses: ./.github/workflows/x.yml`; an allowlisted expression with surrounding spaces in its own file;
a job bound to another plain environment. Swapping the scanner for one that returns `[]` must turn every RED row red.

**Anchor.** The live tree is outside the test. A diff that adds a binder and an exemption together shows as a third allowlist entry, which
the "exactly two" assertion refuses.

### Guard 2 — unreadable unrouted entries are reported (TS-7)

**Property.** Everything in `cron_monitor_alert_unrouted` is either read or reported.

**Assembly.** The single loop in `unroutedEntries`. Each non-empty part goes to exactly one of `entries` or the unparsed list; a value
that is not a literal map goes to the unparsed list as its expression.

**Mutation matrix.** One test, two inputs: a map with a readable entry, then `("x") = "reason (#1)"`, then `foo = var.x`; and
`merge({ ... })`, written on one line because `attributeValue` returns only the first line. Each asserts the exact unparsed list, that `isClean` is false, and that the message names the entry.

| # | Mutation | Expected |
|---|---|---|
| 1 | The loop drops entries the regex does not match, as today | RED |
| 2 | The loop stops after the first readable entry | RED |
| 3 | The non-literal map is skipped, as today | RED |
| 4 | `isClean` ignores the new field | RED |

**Harness rows.** Must pass: the existing quoted and unquoted key fixtures, and the real tree.

**Anchor.** The live `infra/sentry/*.tf` files.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings of 2026-12-25, one row each in `decision-challenges.md`. No user-facing surface, no processing of personal
data, no public claim changes: the only legal text that names FR-S2 is a dated counsel review, left as it is. The other domains were
judged not relevant by the planner, without a leader.

## Architecture Decision (ADR/C4)

None is made or reversed. ADR-325's amendment of 2026-12-24 already records that FR-S2 is discharged for State B by the admission check. No `.c4`
file names the probe, its environment or the fork (searched `model.c4`, `views.c4`, `spec.c4`), and the founder -> GitHub edge
("environment secret write") stays true for other environments. `c4-count-parity.test.sh` passes today (13 of 13) and is re-run after
the deletion.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "run `scripts/fr-s2-fixture-bootstrap.sh retire`" [issue #13946] | Operator Holds 1, Phase 4 | mapped |
| 2 | "then delete the workflow, both scripts and the suite" [issue #13946] | Commit A | mapped |
| 3 | "restore TR4 to zero binders" [issue #13946] | Guard 1, commit A | mapped |
| 4 | "Keep the fork." [issue #13946] | No step touches it; read back in Phase 5 | mapped |
| 5 | "Includes TS-7, TS-8 and the TR4 file split from #14393." [issue #13946] | Commits A and B, Guards 1 and 2 | mapped |
| 6 | "Also tidy the runbook's missing-field exception and lookup (review P3s)" [issue #13946] | Runbook text | mapped |
| 7 | "correct \"four commits\" to five, two of them empty, and item 8 to \"any token minted there\"" [issue #13946] | Corrections | mapped |
| 8 | "sweep the remaining references on main" [brief] | Files to Edit | mapped |
| 9 | "Decide from the plan and ADR-325 what happens to `apps/web-platform/infra/fr-s2-probe-environment.tf` and its environment secrets" [brief] | Commit C, CTO fork 1 | mapped |
| 10 | "The other #14393 probe-only findings become moot with the deletion: say so on that issue." [brief] | Phase 5 | mapped |
| 11 | "Say in the plan whether this PR makes it closable" (#14394) [brief] | Issue notes | mapped |
| 12 | "The broker flag stays off; no flag change in this PR." [brief] | No flag file is in the lists | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Commits A and B, Guards 1 and 2 | asks 2, 3, 5, 6, 7, 8 | asked |
| Commit C and the census entries | ask 9 | asked |
| Commit D | — | inferred — justification: the destroy guard refuses the apply without it |
| Comment on #14436 | — | inferred — justification: that issue re-lands the code TS-7 was about (CTO fork 2) |

### Split Assessment

- Subsystems touched: 5 — `.github/`, `apps/web-platform/`, `plugins/soleur/`, `scripts/` with `tests/`, `knowledge-base/`
- Planned files: 21 | Estimated changed lines: about 4,200, of which 3,473 are deletions of whole files
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. Two thresholds trip, but on whole-file deletions and one-line registrations that must move together. The
  one risky part, commit C, can be reverted alone before the merge.

## Implementation Phases

1. **Commit A.** Write the Guard 1 rows first and see them fail. `git add` the new file before any ratchet run: untracked files are
   invisible to them. Regenerate each table with its own command, reword the comments, then run the AC4 sweep:
   only the `.tf` and commit C's pins may remain. Run it again after commit C.
2. **Commit B.** The Guard 2 test first, then the code; runbook; learning; review bullet.
3. **Commit C.** As described above. Read the PR's Terraform plan comment (AC9).
4. **Ship.**
   1. Read `## Merge freeze (peer request)` in `session-state.md` before the archive commit moves it. Do not push D, arm a merge or
      dispatch an apply until the "Admin Server/Bastion Epic" session or the owner says that the freeze is over.
   2. Review and CI green. At ship's Phase 6 step 5 both holds stand: record them in the PR body. They block `retire` and the arm, not
      the archive commit. Then the archive commit is pushed, its evidence route is run, and CI is green again. Do not edit the plan after
      it.
   3. No probe run is open:
      `gh run list -R jikig-ai/soleur --workflow fr-s2-probe.yml -L 20 --json databaseId,status --jq '[.[]|select(.status!="completed")]'` prints `[]`.
   4. Get the go for `retire`, run it, read back zero secrets (AC10). Any other count: stop.
   5. Create commit D locally and review it there: `soleur:review 14682 --fix-round --since <head of the latest passing evidence comment>`,
      zero path-mapped seats and one verification seat. The seat confirms that the range changes no file, that D's body names exactly
      the two addresses and the plan run, and that `[ack-destroy]` stands alone on one line. The round adds an empty attestation commit,
      T, the final head; `git diff <archive commit> <T>` is empty. Show the operator both addresses, the two "will be destroyed" lines
      of the plan comment, the merge block and the SHAs of D and T.
   6. On the typed go: push D and T together, then post the `Review-Evidence:` comment with `head=T`, `coverage=full` and the main
      panel's real seat list, only if that panel was full and no P1 or P2 is open. The arm check refuses any non-merge commit after the
      evidence head, an empty one included. Wait for green CI.
   7. Do the full enqueue read of `apply-web-platform-infra-job-rationale.md`: every queue entry,
      the newest push run's `apply` job at `success`, and an idle `terraform-apply-web-platform-host` group. Re-read the head SHA, run the
      block unchanged, and read the SHA again once queued.
5. **After the merge.** Confirm that the push carried one commit and that the apply is in progress, not pending. Check AC12 to AC14, and
   that `gh api repos/jikig-ai/mu1-fixture-fork --jq .fork` prints `true`. Then post the issue notes. If the apply is red, read AC13
   first: a later step can fail after the destroy succeeded.

### Issue notes (phase 5)

- **#13946:** tick the PR 2 line and, on the read-back, the `expires_on` line. Add one line for the later PR: remove both `-target`
  lines and both census entries, only after `fr-s2-probe` reads 404 while `infra-privileged` reads 200, with both reads quoted.
  Never remove them to unblock applies: a partly failed destroy needs a fix PR that carries
  `[ack-destroy]`, because a manual dispatch cannot. Second line for #13946: do not re-run probe runs
  51468034918 or 51358576317, which could recreate the environment without protection; read it again on or after 2027-01-23, and if it is
  200, delete it through the API on its own typed go.
- **#14393:** TS-7, TS-8 and the TR4 split are done. TS-E1, FR1-3 and FR1-5 remain for PR 3; TS-E1 names the same removed function as
  TS-7. Every other finding concerns only the deleted scripts, workflow or suite and is moot, the bootstrap `relay` comment of
  2026-12-18 included.
- **#14436:** the review found four contrived HCL forms that `unroutedEntries` still skips (seat report STR-4); they predate this PR.
  TS-7's function was removed by 21bfdd73f9. When routing returns, use `checkRouting`; do not restore
  `cronFailureRouting`.
- **#14394:** closable. All three approvals already happened: #14350 merged on 2026-12-23, the bootstrap ran, and probe run
  51468034918 was approved and finished. This PR removes everything the issue refers to. **Do not close it here**; say so in a comment.

## Acceptance Criteria

### Pre-merge (PR)

- [x] AC1: The five files under Files to Delete are gone from the tree.
- [x] AC2: `bun test plugins/soleur/test/workflow-environment-binders.test.ts` passes, with every row of Guard 1 present, and a strict
      `tsc --noEmit` on the file reports nothing.
- [x] AC3: `bun test plugins/soleur/test/terraform-target-parity.test.ts` passes; `wc -c` on the file is below 1,000,000; `TEST_FLOOR`
      equals `grep -cE '^\s*test\('` (595 expected).
- [x] AC4: `git grep -nIiE 'fr[-_]s2' -- ':!knowledge-base'` returns only: the two `-target` lines, the census entries, the new test
      file, the parity test's history comments, `github-app-scoped-mint.test.ts`, the
      injector-watch comment and its census row, and the `PJ_TRIPLES` history note in `grep-q-pipe-guard.test.sh`. Every other
      hit is a miss.
- [x] AC5: These pass: `regenerate-shard-manifest`, `scripts-shard-manifest`, `test-affected-kb-consumers`, `fixture-relative-assert`,
      `grep-q-pipe-guard`, the argv-bearer sweep, `test-infra-privileged-tier-census.sh`, `workflow-consumer-suites.sh --census-check`,
      `c4-count-parity`, and the orphan-suite lint. The two shard tables each lose exactly one row.
- [x] AC6: The routing-parity suite passes with the Guard 2 test; removing the new field from `isClean` turns it red.
- [x] AC7: The runbook diff touches only the exception paragraph, the lookup and, since the review, `dataset=errors` in the four events
      queries (without it Sentry answers 410). "never archive it" is in the exception, `--redact` is in
      the command, and the three causes, "not logged" and "newest event only" are present.
- [x] AC8: The learning's diff changes only the commit-count sentence and session error 8; the review bullet changes only the count.
- [ ] AC9: The PR's `Terraform Plan: apps/web-platform/infra` comment for the archive commit succeeded, is not cut off, and has a "will be
      destroyed" line for each of the two addresses. If either is missing, stop. Its total will not be 2: that plan covers the whole root,
      standing drift included. Commit D cites the run.
- [ ] AC10: After the `retire` go: it printed `FR_S2_BOOTSTRAP retire=ok`, and
      `gh api repos/jikig-ai/soleur/environments/fr-s2-probe/secrets --jq .total_count` printed `0`.
- [ ] AC11: No commit message has `[skip-web-platform-apply]` on its own line, and only commit D has `[ack-destroy]` there.

### Post-merge (agent)

- [ ] AC12: The merge commit's `apply` job destroyed exactly the two addresses. Replacements in the later SSH stage are outside this check.

  ```bash
  RUN=$(gh run list -R jikig-ai/soleur --workflow apply-web-platform-infra.yml --commit "$MERGE_SHA" --event push --json databaseId --jq '.[0].databaseId')
  JOB=$(gh api "repos/jikig-ai/soleur/actions/runs/$RUN/jobs" --jq '.jobs[]|select(.name=="apply")|.id')
  gh api "repos/jikig-ai/soleur/actions/jobs/$JOB" --jq .conclusion
  gh api "repos/jikig-ai/soleur/actions/jobs/$JOB/logs" | sed -n '/##\[group\]Acked destroy/,/##\[endgroup\]/p'
  ```

  Pass: `success`, two "will be destroyed" lines, and a `Plan:` line that ends in `2 to destroy.`
- [ ] AC13: `gh api repos/jikig-ai/soleur/environments/fr-s2-probe` returns 404, while the same call for `infra-privileged` returns 200 (a
      404 can also mean missing access).
- [ ] AC14: The four issue notes are posted, and
      `for n in 13946 14393 14394 14436; do gh issue view $n -R jikig-ai/soleur --json number,state --jq '[.number,.state]|@tsv'; done`
      shows all four open.

## Test Scenarios

- Unit: the Guard 1 and 2 rows above, over synthetic text.
- Integration: the same functions over the live `.github/workflows/` and `infra/sentry/` trees.
- API verify: the AC10, AC12 and AC13 commands.
- No e2e or browser scenario: nothing visible changes.

## Dependencies & Risks

- **The acknowledgement covers every destroy in the push.** It counts; it does not name. Controls: the plan comment names both addresses
  (AC9), the queue read, and a last apply at `success`. After enqueueing nothing stops a different count; it can only be seen in AC12 and
  reported to the operator.
- **A refused destroy blocks later web-platform applies.** Control: the last apply must be green before enqueueing; recovery is in the
  red-run runbook.
- **Merge freeze.** A peer session asked on 2026-12-25 at 11:09Z for about five hours without merges or applies. It reports owner
  approval, which this session has not confirmed. Phase 4 step 1 checks it.
- **Main moves and the generated tables conflict.** Regenerate; never take a side.
- **First destroy of its kind here.** No earlier PR that we found removed a GitHub environment or a resource with `prevent_destroy`. AC9 settles whether
  the plan accepts it before anything is acknowledged.
- **Not verified in planning:** the real Terraform plan; whether the Terraform GitHub App may delete an environment (it created this one);
  whether the merge queue still enforces the pinned head SHA; whether an earlier PR ever destroyed a `prevent_destroy` resource; and that the Doppler source values are still valid.

## References

- Rulings: `knowledge-base/project/specs/feat-one-shot-13946-retire-fr-s2-probe/decision-challenges.md`
- Apply and queue rules: `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md`
- Earlier plan: `knowledge-base/project/plans/archive/20261220-121045-2026-12-17-feat-credential-broker-pr3d-remainder-pr2-plan.md`
