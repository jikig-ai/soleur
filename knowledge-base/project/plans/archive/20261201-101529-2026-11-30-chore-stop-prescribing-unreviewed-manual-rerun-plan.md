---
title: "infra: stop prescribing manual-rerun in the apply failure email and delivery-gap script"
type: chore
date: 2026-11-30
slug: chore-stop-prescribing-unreviewed-manual-rerun
branch: feat-one-shot-13166-manual-rerun-text
issue: 13166
closes: 13166
priority: p2-medium
domain: engineering
lane: single-domain
brand_survival_threshold: aggregate pattern
detail_level: MINIMAL
qa: no-test-scenarios (text, tests and runbook only; no executable Browser or API step)
---

## Overview

Two alert texts hand the reader a paste-ready `apply_target=manual-rerun`. That dispatch runs a second
`-auto-approve` Terraform apply over SSH on live web hosts, with no saved plan and no destroy guard. Replace both with
the reviewed route that lives in `apply-web-platform-infra-red-run.md`, and update that runbook (its #12931 step 6
freeze row is obsolete; the ban on an unreviewed `manual-rerun` is not). Text, tests and runbook only: the dispatch
option, every `if:`, trigger and command stay as they are. `Closes #13166`; `Ref #12931` only.

Spec lacks valid lane: (no spec.md); `single-domain` set because every ruling is engineering.

## Enhancement Summary

**Deepened on:** 2026-11-30. Agents: CTO (rulings), learnings-researcher, kieran (applied the text in a scratch clone:
follower suite 707/707 and 25/25 mutants; only the two inverted parity tests red), code-simplicity. The wide fan-out was
skipped: a text-only change the brief asked to keep minimal. Community and functional-overlap agents were not run, and
`plan-sharp-edges.md` was read by targeted search, not in full.

1. Corrected one old string, the AC1 command, and a +42 byte overrun against AC4.
2. The runbook route now fits the green SSH-skipped run and an evicted run, not only a red one.
3. The S10 assertion uses a line anchor, because the new intro prose names `gh workflow run`.
4. `components.test.ts` reads `plan-sharp-edges.md`: run it before push (inconclusive under load).

## Research Insights

**Premise validation.** #13166 OPEN, #12931 OPEN (stays open). Step 6 green: comment 7289711259, 2026-11-30T19:37:21Z
(run 46495755226, then drift run 46496774939 = exactly (a), 8/1/6). The comment itself says "A `manual-rerun` is still
an unreviewed live-host apply (#13166)". The only open PR naming #13166 is this branch's draft #13223. `origin/main` =
`d5897d4bb1` at planning time. The cited "2026-11-30 ruling that Re-run failed jobs and manual-rerun must be ignored"
was not found as its own #12931 comment; it is taken from the brief, agrees with 7289711259, and was re-ruled below.

**Properties.** (P1) No email, run-log error or issue body in scope prints a runnable infra dispatch or tells the reader
to press Re-run. (P2) Each one names the runbook section that carries the review. (P3) The runbook's route does not
depend on #12931. **Cut list:** generalizing the gate, editing other runbooks, changing the workflow's logic: none buys
P1 to P3 for the two named texts.

**Found while reading.**

- Two further texts in the same job depend on the removed command and become false: the `sweep_msg` and `action_msg` arms
  ("the re-run command below", "the command below"). The sync step's `::error::` ("Re-run with
  apply_target=manual-rerun.") is the line the new email sends the reader to; the CTO ruled it in.
- `# Bootstrap-cycle guard (#4195)` is pinned verbatim by `scripts/followthroughs/registry-clientip-alert-7530.test.sh`
  ("Re-fire" row) and must stay byte-identical.
- The workflow is 487,032 bytes; `workflow-file-size.test.ts` gates at 490,000.
- The repo squashes with `COMMIT_MESSAGES`: the skip token must be in a commit BODY on its own line; a PR-body line never
  reaches main (`knowledge-base/project/learnings/2026-09-23-a-correction-pr-carried-its-retired-wording-in-its-own-commit-body.md`).
- `cloudflare-account-migration.md` points at neither changed text. Its freeze bullet expires on its own terms and its
  step 6 dispatch is pinned by `tests/scripts/test-cf-account-migration-runbook.sh`. Untouched.
- `plugins/soleur/skills/plan/references/plan-sharp-edges.md` is on a push path of `web-platform-release.yml` and
  `deploy-docs.yml`: this merge starts an app release and a docs publish. Expected, and required by Done-when.

Community, functional-overlap and external research skipped: a text edit to repo-internal surfaces.

## Rulings

All by `soleur:engineering:cto`, recorded in `knowledge-base/project/specs/feat-one-shot-13166-manual-rerun-text/decision-challenges.md`.

1. **Skip token: yes.** Ruled by CTO agent, 2026-11-30: `[skip-web-platform-apply]` goes alone on its own line in a branch
   commit's message body, and the PR merges with no other push-path PR queued or armed - the diff delivers nothing to
   hosts, an unskipped merge runs the unguarded SSH stage beside the app release, and the 19:37Z drift plan pins nothing.
   The token is read from every commit of the push, so it would also suppress a co-merged PR's apply: merge alone.
   Dissent: "an infra merge applies" is the normal post-freeze state; rejected, the stage was exercised by 46495755226.
2. **Reviewed route.** Ruled by CTO agent, 2026-11-30: read the failed step, read a fresh drift plan, the owner reviews the
   list, then one reviewed fix PR or a dispatch on the owner's typed go naming the exact command - the command may be
   spelled only in the red-run runbook, behind those steps, marked `Operator-authorizes:`. Re-run failed jobs is
   prescribed nowhere for this workflow (it replays an old commit).
3. **Scope.** Ruled by CTO agent, 2026-11-30: the sync step's `::error::` is in (one line); the `#4195` comment and the
   ci-ssh comment are out; every other runbook stays untouched, overridden centrally by the runbook sentence "whatever
   another runbook or a log line says"; one P3 follow-up issue lists the rest.
4. **Merge safety.** Ruled by CTO agent, 2026-11-30: merge first and alone, before #13154 and #13169 (both edit this
   workflow); #13153 and #13154 also append to `plan-sharp-edges.md`, so expect end-of-file conflicts there.

## Files to Edit

1. `.github/workflows/apply-web-platform-infra.yml` (net byte change <= 0, measured on the final text; no apostrophe inside `sweep_msg`/`action_msg`)
2. `scripts/apply-delivery-gap.sh`
3. `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-red-run.md`
4. `plugins/soleur/skills/plan/references/plan-sharp-edges.md`
5. `plugins/soleur/test/terraform-target-parity.test.ts`
6. `plugins/soleur/test/apply-delivery-gap-follower.test.sh`

## Files to Create

None.

## Open Code-Review Overlap

#7098 names `apply-web-platform-infra.yml` (audit of `run:` bodies whose `set` omits `-e`). Acknowledge: a different
concern; it stays open.

## Implementation

### Phase 1 - tests first (RED)

`terraform-target-parity.test.ts`:

- "the email carries a RUNNABLE recovery command" and the recovery assertions of the suite's own AC2 email test are inverted and share one helper:
  every `./.github/actions/notify-ops-email` step of the parsed workflow (floor: exactly 2) has a `with.body` that lacks
  `gh workflow run`, `apply_target=` and `manual-rerun`, and contains `apply-web-platform-infra-red-run.md` and
  `do not re-run this yourself`. `ssh_skip_cause` stays asserted.
- Same test: `/Do not press\s*<strong>Re-run failed jobs/` matches; `/Actions/` stays.
- No `sweep_msg` or `action_msg` arm matches `/command below/`. AC7b's `will NOT clear it` assertion stays.
- The sync step's `run` lacks `manual-rerun`.
- Comment above `channelShouldFire`: "on the manual-rerun recovery path the email itself prescribes" becomes "on the
  `manual-rerun` path".

`apply-delivery-gap-follower.test.sh`: in S10, after the `s10b` (infra-only) run, its body has no line
matching `^gh workflow run` (the intro prose names the words, so a bare substring would fail), `lacks` `manual-rerun` and
`has` `Follow Re-running in`; raise `FLOOR[S10]` to 10. Add one mutant `M25` on
`render_body` restoring the old `cmd=`, pinned `S10`; `MUTANT_FLOOR` 25 and `FLOOR[M]` 27. S1:live stays
as it is: its option check still protects the runbook fence and the "dispatch option unchanged" ask. S10b reads the
body file the same way S1 does (`body 1`, checked after `mk_case s10b` resets the case dir).

### Phase 2 - `apply-web-platform-infra.yml` text (GREEN)

(i) SSH-skipped email, cause paragraph: replace from `<code>absent</code> means` through `needs attention.` ("In every
case ..." stays):

```text
            <code>absent</code> means the secret is genuinely missing; <code>empty</code> means it
            exists but holds no value; <code>unreadable</code> means Doppler itself could not be
            reached or the workflow's <code>DOPPLER_TOKEN</code> is expired or mis-scoped: another
            apply would skip again, so fix the token first.
```

and replace its recovery `<p>` and `<pre>`:

```text
            <p><strong>Recovery: do not re-run this yourself.</strong> Do not press
            <strong>Re-run</strong> or <strong>Run workflow</strong>: both change live servers with
            no review. Give this email to your agent and ask it to follow
            <strong>Re-running</strong> in <code>apply-web-platform-infra-red-run.md</code>. It
            shows you the list of changes first, and acts only on your typed approval.</p>
```

(ii) Failure email: replace its recovery `<p>` and `<pre>`:

```text
            <p><strong>Recovery: do not re-run this yourself.</strong> Do not press
            <strong>Re-run failed jobs</strong>, and do not start it from the
            <strong>Actions</strong> tab: both change live servers with no review of what will
            change. If the uptime line above asks you to pause a monitor, do that first. Then give
            this email to your agent and ask it to follow <strong>Re-running</strong> in
            <code>apply-web-platform-infra-red-run.md</code>. It shows you the list of changes
            first, and acts only on your typed approval.</p>
```

(iii) Small edits (each old string occurs exactly once on main):

| Old | New |
|---|---|
| `and the re-run command below will NOT clear it` | `and re-running the workflow will NOT clear it` |
| `Read the run before re-dispatching: if it was` | `Read the run and do not re-run it: if it was` |
| `Read the run first: a re-dispatch will most likely fail in the same place, so the command below is a retry, not a diagnosis.` | `Read the run first and do not re-run it: a re-run will most likely fail in the same place, and it is a retry, not a diagnosis.` |
| `Re-run with apply_target=manual-rerun.` (the sync step's `::error::`) | `Do not re-run; follow Re-running in apply-web-platform-infra-red-run.md.` |
| comment: `which is the exact recovery command this job's own email prescribes — gating on push would` / `leave the retry with no channel.` | `an owner-approved dispatch — gating on push would` / `leave it with no channel.` |
| comment: `and the exact recovery command` (the `#7539` step's header) | `and the reviewed route` |

### Phase 3 - `scripts/apply-delivery-gap.sh` `render_body`

Intro `printf` and the `infra` branch; both deploy-fix branches stay byte-identical:

```bash
printf 'A dispatch from main applies the current head of main, which covers every listed push of that workflow. Run each `gh workflow run` line below; a line that starts with # is not a command:\n\n```\n'
```

```bash
cmd="# ${wf} (${sname}): no command printed, a dispatch changes live servers unreviewed. Do not press Re-run failed jobs. Follow Re-running in ${RUNBOOK}"
```

### Phase 4 - red-run runbook (keep the H1)

Header bullets:

```markdown
- **Dispatch target:** none to fire on sight. `manual-rerun` only through [Re-running](#re-running), on the owner's typed go
- **Confirm token:** none — `manual-rerun` takes only a `reason`, so the owner's review is its only gate
- **Irreversible:** treat as yes. Its SSH stage replaces `terraform_data.*` on live web hosts with no saved plan and no destroy guard
```

`## Re-running`, from its first line through the code fence:

````markdown
Do not press **Re-run failed jobs** (it replays an old commit) and do not dispatch `manual-rerun` on a red, SSH-skipped or evicted run alone,
whatever another runbook or a log line says. Both run the SSH stage: a second `-auto-approve` apply on live web hosts
with no saved plan and no destroy guard. Pause any heartbeat the email names first, then:

1. `Agent:` read the failed or skipped step (an evicted run has none) and state the cause.
2. `Agent:` read a `scheduled-terraform-drift` plan (06:00 and 18:00 UTC, posted on the drift issue #10835) created after that
   run ended and after the last apply of this root. Every line counts as
   "would run", except list (a) in [step 6](cloudflare-account-migration.md) (standing, not in this job's targets).
   Dispatching a drift run needs its own typed go.
3. The owner reviews that list. A push-path merge, an apply, a Doppler or provider change, or a newer drift run
   after it returns you to 2.
4. A cause in the code: land one reviewed fix PR; its merge runs the same SSH stage, so steps 2 and 3 come before it.
   Otherwise `Operator-authorizes:` the owner types a go naming this exact command; then read both stages of the run:

```bash
gh workflow run apply-web-platform-infra.yml --repo jikig-ai/soleur --ref main \
  -f apply_target=manual-rerun \
  -f reason='re-run after a non-green apply'
```
````

The CTO's text was adjusted after a scratch-clone test at deepen time: 42 bytes trimmed from the SSH-skipped email, the
route widened to green SSH-skipped and evicted runs (both send readers here), and #10835 named because two open issues
share that title. The mutex paragraph stays; its "It holds" becomes "A dispatch holds". Other edits:

- Intro "the recovery lever the email prescribes" becomes "prescribed".
- `re-running once Cloudflare settles is the documented remedy` becomes `the route above, once Cloudflare settles, is the remedy`.
- Email table, "What to do" row: `a re-dispatch is a retry, not a diagnosis` becomes `it never asks you to re-run`.
- Heartbeat row 1: `Nothing. Re-run when convenient.` becomes `Nothing for this line.`
- "Do NOT fire" table: delete the `Until #12931 Phase 3 step 6 is green` row; last row `Re-run by hand.` becomes `Run-level cancel: follow "Re-running" above. A dedicated dispatch target: its own runbook.`
- "What it is": `The body prints one dispatch command per workflow that has rows.` becomes `The body prints a dispatch command for deploy-fix rows only; infra rows point at "Re-running" above.`
- `evicted-before-start` row: `deploy-fix: run the printed command from main; it applies main HEAD, which covers every listed SHA. infra: follow "Re-running" above.`
- Kill-switch row: `The printed dispatch applies` becomes `A dispatch applies`.
- `success` row: final ``Then dispatch from `main`.`` becomes `Then: deploy-fix, dispatch from main; infra, "Re-running" above.`
- `Always dispatch with` becomes `Always dispatch deploy-fix with`.

### Phase 5 - `plan-sharp-edges.md`: append one bullet

```markdown
- **A runbook fence is a new shell: a plan that prescribes a gate as runbook fences must have each gate fence derive its own variables and read them as `"${D:?}"`, and must say what an empty value or an unreplaced placeholder makes the filter match.** An empty variable usually widens the filter, so the gate passes at rc 0. **Why:** #12931/PR #13156 — the owner-review fence used `$D` and `$U` from an earlier fence; empty, its filter became `startswith("D5-REOPEN-REVIEW drift=")` and matched a review of an older plan. See `knowledge-base/project/learnings/workflow-issues/2026-11-29-a-gate-that-lists-each-way-state-can-move-drew-a-sibling-every-round.md`.
```

### Phase 6 - commit, follow-up, merge

1. The main implementation commit's body carries `[skip-web-platform-apply]` on its own line, a blank line either side, not
   in the trailers, no CR.
2. PR body: `Closes #13166`, `Ref #12931` (no closing keyword for it anywhere, commit messages included), and "this
   merge starts an app release and a docs publish; no infra apply".
3. File one P3 issue, `Ref #13166`, to send the remaining printed prescriptions to "Re-running": in the workflow, the two
   `To arm now:` lines (web-host birth and replace) and the `DOPPLER_TOKEN_WRITE ... Re-run` error; the pinned pair (the
   `#4195` comment with `registry-clientip-alert-7530.sh`) and the ci-ssh comment; `ci-ssh-token-replace.md`, `inngest-server.md`
   (also says to re-run the failed push run), `cron-egress-blocked.md`, `inngest-luks-cutover-6894.md` (the `arm
   inngest_luks_wrong_volume` command only), `workspaces-luks-cutover-6604.md` (the `#8706` command), `vector-redeliver.md`,
   `origin-tls-canary.md`. Not included: texts already gated on the owner's go (the 6894 delivery route, `postmerge/SKILL.md`,
   `origin-tls-strict-flip.md`).
4. Before queueing, re-run after the last push (first read `1` or more, queue empty, every
   workflow prints `read` and no run row, no other push-path PR armed, no host-group run or key rotation in flight; anything else is a stop):

```bash
gh pr view 13223 --json commits --jq '[.commits[].messageBody | split("\n")[] | select(. == "[skip-web-platform-apply]")] | length'
gh api graphql -f query='{repository(owner:"jikig-ai",name:"soleur"){mergeQueue(branch:"main"){entries(first:10){nodes{state pullRequest{number}}}}}}'
git fetch --no-tags origin main
git grep -lE 'terraform-apply-web-platform-host|deploy-inngest-restart' origin/main -- .github/workflows | sed 's#.*/##' \
  | while read -r w; do gh run list --workflow "$w" -L 30 --json databaseId,status --jq '.[]|select(.status!="completed")' | sed "s#^#$w #"; echo "$w read"; done
```

5. After the merge (expected: `1` or more; `preflight success`, `apply skipped`, `notify-apply-failure skipped`; the push
   held only this commit). Watch `web-platform-release.yml` and `deploy-docs.yml`. If `apply` is running, do NOT cancel it:
   read both stages' plans to the end and post them on #12931.

```bash
S="$(gh pr view 13223 --json mergeCommit --jq .mergeCommit.oid)"; git fetch --no-tags origin main
git show -s --format=%B "${S:?}" | grep -cx '\[skip-web-platform-apply\]'
R="$(gh run list --workflow apply-web-platform-infra.yml --event push --commit "${S:?}" --json databaseId --jq '.[0].databaseId')"
gh run view "${R:?}" --json jobs --jq '.jobs[]|select(.name=="preflight" or .name=="apply" or .name=="notify-apply-failure")|"\(.name) \(.conclusion)"'
```

No production dispatch is needed by this PR.

## Guard Contract

### Guard 1 — no in-scope alert text prescribes an unreviewed infra dispatch

**Property.** The Recovery paragraph and subject of both ops emails, the three `apply` log lines and the infra row are pinned by equality; no ops email body of `apply-web-platform-infra.yml` and no infra row of the delivery-gap issue body prints a runnable dispatch, and each names the runbook.

**Assembly.** Every `notify-ops-email` step of the parsed workflow (the one sink that mails; exactly 2 today) plus the `sweep_msg`/`action_msg` tables interpolated into one of them, and `render_body`'s per-workflow `cmd` (the one printer of the issue's command block). Other printed prescriptions in the workflow are out of scope (Ruling 3; listed in Phase 6.3).

**Mutation matrix.**

| Edit | Must go RED |
|---|---|
| restore the `<pre>gh workflow run ... manual-rerun</pre>` in the SSH-skipped email | recovery equality / remainder ban |
| keep the first email compliant and restore the command in the second | same helper (both subjects) |
| drop the runbook name from the failure email | recovery equality |
| add a third `notify-ops-email` step, with a trailing slash in `uses` | subject set equality |
| interpolate a new step output in the SSH-skipped email | expression set equality |
| restore "the command below" in an `action_msg` arm | `cause` token ban |
| reword the tail of one of the three `echo` lines | full-literal `echo` pin |
| add a fourth `echo` naming a re-run in `apply` | `apply` echo ban |
| move the runbook fence out of `## Re-running`, or copy it in an `sh` fence | section pin / whole-file count |
| `M25`: print a dispatch on an infra row; `M26`: make that row depend on `N_MID`; `M27`: print the intro and fence with no command | S10 |
| harness: delete S10's new assertions | `FLOOR[S10]` |

**Harness must-PASS.** S3 and S1 (deploy-fix rows) still print their `gh workflow run apply-deploy-pipeline-fix.yml` line or the auto-redrive note unchanged.

## User-Brand Impact

- **If this lands broken, the user experiences:** an infra failure email that tells the operator to re-run, and five live-host resources replaced unreviewed; `app.soleur.ai` can drop for everyone.
- **If this leaks, the user's [data / workflow / money] is exposed via:** no new exposure; the bodies keep the existing interpolation allow-list (AC2/AC9 test).
- **Delay added:** recovery from a red run now waits for a reviewed plan: up to about 12 hours for the next scheduled drift run, or about 3 minutes plus the owner's typed go when a site is down.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** a site-wide drop would reach all users at once, but this diff only removes a prescription, so it is not a per-user incident.

## Observability

```yaml
liveness_signal:
  what: unchanged; the two ops emails and the delivery-gap issue keep their predicates, only their text changes
  cadence: per red or SSH-skipped apply run, and per follower reconcile
  alert_target: ops mailbox (Resend) and the apply-delivery-gap issue
  configured_in: .github/workflows/apply-web-platform-infra.yml and scripts/apply-delivery-gap.sh
error_reporting:
  destination: the red GitHub Actions run plus the ops email
  fail_loud: "unchanged; a missing RESEND_API_KEY fails the notify step"
failure_modes:
  - mode: the cause step breaks on the new text (an apostrophe inside a single-quoted message)
    detection: terraform-target-parity suite and actionlint before merge
    alert_route: CI red on the PR
logs:
  where: GitHub Actions run logs
  retention: about 90 days
discoverability_test:
  command: grep -c "do not re-run this yourself" .github/workflows/apply-web-platform-infra.yml
  expected_output: "2"
```

No new persistent store or connection, no new infrastructure, no architectural decision (ADR-318's redrive is unchanged).
Connectivity-layer gate: the overview names an SSH stage, but nothing here diagnoses a connection; no layer check applies.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "the failure email in .github/workflows/apply-web-platform-infra.yml (two places, near lines 1249 and 1650) and scripts/apply-delivery-gap.sh" | Phases 2, 3 | mapped |
| 2 | "Align both with ... apply-web-platform-infra-red-run.md, and update that runbook where it is conditioned on #12931 Phase 3 step 6" | Phase 4 | mapped |
| 3 | "check whether cloudflare-account-migration.md or other runbooks point at the changed text" | Research Insights, Phase 6.3 | mapped |
| 4 | "Keep the workflow's manual-rerun dispatch option and its logic unchanged" | AC3 | mapped |
| 5 | "add the dropped bullet to plugins/soleur/skills/plan/references/plan-sharp-edges.md" | Phase 5 | mapped |
| 6 | "get a CTO agent ruling on whether its squash body carries [skip-web-platform-apply] alone on its line before it merges" | Ruling 1, Phase 6 | mapped |
| 7 | "what the failure email/delivery-gap text should say instead" | Ruling 2, Phases 2 to 4 | mapped |
| 8 | "No other infra merge, host-group run or key rotation may be in flight when it merges" | Phase 6.4 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Files 1 to 4 | asks 1, 2, 5 | asked |
| Files 5, 6 | "text, tests and runbook only" | asked |
| sync step `::error::` one-liner | — | inferred — justification: CTO ruling 3; the new email sends the reader to exactly that printed line |
| follow-up issue | — | inferred — justification: `wg-when-deferring-a-capability-create-a`; the other prescriptions are deferred by "do not widen" |

### Split Assessment

- Subsystems touched: 4 — `.github`, `scripts`, `knowledge-base`, `plugins/soleur`
- Planned files: 6 | Estimated changed lines: ~120
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the issue's Done-when names all four roots and splitting doubles the push-path merges the brief wants to minimize (seam if ever needed: the sharp-edges bullet alone).

## Acceptance Criteria

### Pre-merge

- [x] AC1 `grep -c 'apply_target=manual-rerun' .github/workflows/apply-web-platform-infra.yml` prints `5` (8 today), and `grep -c 'manual-rerun' scripts/apply-delivery-gap.sh` prints `0`.
- [x] AC2 `bun test plugins/soleur/test/terraform-target-parity.test.ts plugins/soleur/test/workflow-file-size.test.ts plugins/soleur/test/stock-preflight-coverage.test.ts plugins/soleur/test/components.test.ts`, `bash plugins/soleur/test/apply-delivery-gap-follower.test.sh`, `bash scripts/followthroughs/registry-clientip-alert-7530.test.sh`, `bash tests/scripts/test-cf-account-migration-runbook.sh` all exit 0; `actionlint .github/workflows/apply-web-platform-infra.yml` prints nothing new against `origin/main`.
- [x] AC3 Parsed as YAML, `origin/main` and HEAD of the workflow are equal after removing: the two `notify-ops-email` `body` strings, the `cause` step's `run`, and the "Sync CF Access CI-SSH service token to Doppler" step's `run`. In those two `run` strings the diff is only the four table rows of Phase 2 (iii). Amended by ruling 8: the `run` of "Verify DOPPLER_TOKEN_WRITE present" and of "Arm web-host probe heartbeats" are removed too; each differs by one reworded message.
- [x] AC4 `wc -c` of the workflow is no larger than `origin/main`'s.
- [x] AC5 In the red-run runbook, `grep -c 'Until #12931'` prints `0`, and the only `gh workflow run apply-web-platform-infra.yml` fence sits in `## Re-running` after `Operator-authorizes:`.
- [x] AC6 `grep -c '^- \*\*A runbook fence is a new shell' plugins/soleur/skills/plan/references/plan-sharp-edges.md` prints `1`, and its cited learning path exists.
- [ ] AC7 Phase 6.4's first read prints `1` or more after the last push; `cloudflare-account-migration.md` is not in the diff.
- [x] AC8 Each Guard Contract mutation was driven RED once.

### Post-merge

- [ ] AC9 Phase 6.5's reads show the token in the squash body and `apply skipped`; the release and docs runs are read to the end. #13166 closed; #12931 still open.

## Domain Review

**Domains relevant:** Engineering

### Engineering (CTO)

**Status:** reviewed
**Assessment:** rulings 1 to 4 above. No Product/UX surface (the emails go to the operator), no legal, no regulated data.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, or omits the threshold, will fail `deepen-plan` Phase 4.6.
- `sweep_msg` and `action_msg` are single-quoted bash: an apostrophe in the new text breaks the step.
- The workflow's `#4195` comment is pinned verbatim by a follow-through test; do not "fix" it here.
- The token in a commit body also suppresses any other PR's apply in the same push: merge alone.
