---
title: Three of PR-3a's four ship blockers already had answers on file, and the fourth blocks every triggering deploy
date: 2026-12-08
category: workflow-issues
module: plugins/soleur/skills/ship, plugins/soleur/skills/review, .github/workflows/web-platform-release.yml
tags: [ship, github-actions-outage, startup_failure, net-issue-flow, semgrep, segfault, ulimit, live-verify, ubuntu-26.04, playwright]
issues: ["#11637", "#13692", "#13695", "#10082", "#13706"]
---

# Learning: PR-3a's four ship blockers, and where each answer already was

Ref #11637. PR-3a of the credential broker (#13692) was opened 2026-12-07T17:15Z and merged
2026-12-07T21:53Z (merge `4957c52df4`). Four things stopped or slowed its ship. For three of them the
repository already had the answer when the session hit the problem. It sat in a skill reference, in the
gate's own contract, or in a comment on an open issue.

## 1. GitHub Actions outage: `startup_failure` everywhere, `pull_request` events dropped

**What happened.** Workflows failed to start repo-wide on 2026-12-07. Measured afterwards with
`gh api "repos/{owner}/{repo}/actions/runs?created=2026-12-07&status=startup_failure"`, the repo had 52
`startup_failure` runs that day: 48 in the 19:00Z hour, 3 in the 20:00Z hour, and one isolated run at
09:46Z. The last was at 20:50Z. Four of them were on PR-3a's branch, plus one CodeQL run on
`refs/pull/13692/head`. The PR body records that two verify dispatches "failed to start during GitHub's
Actions outage". Events were dropped too: the PR's `ready_for_review` at 19:35:19Z produced no `ci.yml`
run at all (`gh api "repos/{owner}/{repo}/actions/workflows/ci.yml/runs?branch=<branch>&created=2026-12-07"`).

**Recovery, from the run records.** `gh pr ready --undo` then `gh pr ready` at 19:42Z, still inside the
burst, did produce `pull_request` runs (19:46Z, 19:47Z and 19:49Z, all on head `5009c9aa`), but all
three ended `cancelled`. The first green `ci.yml` run was at 20:04Z on a later head, `d659a4d8`, after
further pushes. So the re-fire works mid-burst in the sense that events arrive again; it is not by itself
what produced the green run.

**Already on file.** `plugins/soleur/skills/ship/references/ready-run-wait.md` documents this as the
"`--undo` then ready" recovery (`RECOVERY pointer reason=stalled|stale-row`). It also has a separate
re-fire procedure for a CLA check that hit `startup_failure` (close/reopen, or an empty commit on a
bot-prefixed branch); see `workflow-patterns/2026-11-17-merge-queue-ate-byte-headroom-and-cla-startup-failure-needs-reopen.md`.
Its warning to look at the Actions tab before undoing (an `--undo` cancels an in-flight ready run) applies
here too. On a repo-wide burst, the `startup_failure` query above, narrowed to the current hour, tells
you whether the cause is on GitHub's side before you spend a re-fire.

## 2. net-issue-flow counted another session's issue as this PR's filing

**What happened.** Another session filed #13695 at 18:39Z, while PR-3a was a draft. The issue: PR-3a's
migration 198 was already applied to the shared dev Supabase project, so `tenant-integration` went red on
`main` and on every PR based on it. The test that matched the new notify window existed only on PR-3a's
branch. The issue body names `#13692`. `net-issue-flow.sh` counts any issue that was created after the PR
**and** whose body cites `#N`, so it counted #13695 as filed by PR-3a. That made NET = +1, and the gate
blocked.

**Resolution.** PR-3a's own change resolved issue 13695: it landed the test and the migration together,
which is that issue's resolution option 1. Adding the close keyword for that issue to the PR body was
therefore the honest fix, not a workaround. The gate then counted it as closed as well as filed, and passed.

**Already on file.** The gate's contract (`net-issue-flow.sh` header, attribution arm 1) says this is how
it attributes filings. It cannot tell who filed an issue, only that its body cites the PR. The rule for a
foreign filing (close it only if this PR resolves it, else override; never edit the other issue) is now in
`plugins/soleur/skills/ship/SKILL.md`, after the net-issue-flow override section. That rule itself was
new in this PR; only the attribution mechanism was already on file.

The underlying cause, an unmerged migration applied to shared dev before merge, is covered by
`2026-11-29-an-unmerged-migration-is-frozen-once-the-dev-lane-applied-it.md` and
`workflow-patterns/2026-07-03-dev-apply-during-work-broke-shared-tenant-integration-and-sibling-collision.md`.

## 3. Host semgrep crashed on every input, and the cause was the stack limit, not the version

**What happened.** The review scan gate refused with `semgrep-status`. On this host, semgrep 1.188.0
(installed into mise `python/latest` with a user-level pip install) printed `semgrep-core exited with -11!`
and "the engine was killed" on any input. The ship session got past it by running
`semgrep/semgrep:1.181.0` in docker.

**What was measured afterwards (2026-12-08):**

| Run | Result |
|---|---|
| host 1.188.0, one local rule, empty `.ts` file | rc 2, `semgrep-core exited with -11` |
| host **1.181.0** in a scratch venv, same input | rc 2, `-11`: **the version is not the cause** |
| docker `semgrep/semgrep:1.181.0`, same input | rc 0 |
| host 1.188.0 under `ulimit -s unlimited` | rc 0, `Ran 1 rule on 1 file` |
| host 1.188.0 under `ulimit -s` 32768, 65536 or 262144 (review seat, same day) | rc 0 |

The host's soft stack limit is 16384 KB, and the hard limit is unlimited. `-11` is SIGSEGV. That it is a
stack overflow is inferred from the table: raising only the stack limit makes it pass. Host 1.181.0 was
not re-run under a raised limit. A doubled limit is already enough, which matters for #10082: the gate
can raise the soft limit to a bounded value rather than `unlimited`. It is not the SIGKILL `-9` from
tmpfs pressure described in
`2026-12-03-eight-review-rounds-and-the-loop-had-no-total-cap.md`. Treat those two exit codes
separately.

**Already on file.** #10082 ("Required Semgrep review gate crashes before scanning files") already had,
at ship time, a comment posted 2026-12-07T19:47Z that measured the same stack-size dependence and
proposes the fix. (The issue's newest comment, 2026-12-08, is this session's re-measurement.) The fix: raise the soft stack limit in `review-scan-gate.sh` before it invokes semgrep,
and record the limit in the receipt. A search of open issues for the exact error string (`semgrep-core
exited with -11`, or the gate's `refuse semgrep-status`) finds it. Whether it would have saved the
docker detour depends on when the detour started, which was not recorded. Until #10082 lands, the local workaround is
`(ulimit -s unlimited && bash plugins/soleur/skills/review/scripts/review-scan-gate.sh <paths>)`; the
`&&` keeps the gate from running at the old limit on a host whose hard limit refuses the raise.

> **Correction 2026-12-08 (#10082 fix PR, #13738).** The 32768/65536/262144 row above does not
> reproduce, and the sentence after the table that says a doubled limit is enough is superseded.
> Same host, semgrep 1.188.0, soft limit set with `ulimit -S -s N`, hard limit unlimited: every
> finite N tested, 8192 through 4194304 KB, segfaults with `semgrep-core exited with -11`. Only
> `unlimited` passes. The workaround above also has a trap: a bare `ulimit -s N` sets the HARD limit
> too, so a later raise in the same shell fails with "Operation not permitted". Use `ulimit -S -s`.
> `review-scan-gate.sh` now raises the soft limit to `unlimited` (falling back to the hard limit)
> inside the subshell that runs semgrep. The plan's Research Reconciliation holds the measurement;
> `knowledge-base/project/specs/archive/20261208-215445-feat-one-shot-live-verify-runner-13706/ac9-evidence.md` holds the
> gate run and the negative control.

## 4. live-verify cannot run on the ubuntu-26.04 runner (#13706)

**What happened.** The `live-verify` job of `web-platform-release.yml` runs on `ubuntu-latest`, which now
resolves to `ubuntu-26.04`. There, Playwright 1.58.2 refuses with
`Playwright does not support chromium on ubuntu26.04-x64`. The gate records a
`CANT-RUN:no-result-line` result (the exact token is quoted in #13706) and marks the release run red, even though the deploy itself
succeeded (production served a descendant of the merge, and `/health` reported `supabase: connected`).

**On file, but never checked against the gate it blocks.** Unlike 1–3, this one blocks **every** deploy
whose diff touches a path listed in `apps/web-platform/scripts/live-verify/trigger-paths.txt`. Deploys
that do not trigger it stay green only because the harness is skipped. Two older learnings had already noted that Playwright does not
support ubuntu26.04 (`test-failures/2026-06-29-playwright-tohaveclass-auto-retries-poll-swap-is-noop.md`,
`best-practices/2026-06-17-column-relocation-sweep-multiline-and-injected-resolver-needs-direct-test.md`),
both for local or e2e runs, and `plugins/soleur/skills/qa/references/browser-preflight.md` covers it for
QA. Nobody connected that to a blocking post-deploy gate still on `ubuntu-latest`
until it fired. The fix is tracked in #13706.

## Key Insight

Before working around a blocking gate, look in three places that are cheap to check:

1. The owning skill's reference for that failure (the ship recovery table).
2. The gate's own contract header (the net-issue-flow attribution arms).
3. Comments on open issues that quote the exact error string.

In this ship, those three already held the answers to three of the four blockers. The fourth is the
reverse case: a known platform gap (Playwright on ubuntu26.04) recorded three times as a local or QA nuisance, and
never checked against the job that blocks deploys.

## Session Errors

Errors from the 2026-12-08 compound session, plus the ship session's forwarded ones.

1. **The ship session built a docker semgrep workaround before searching open issues.** #10082 already
   held the measured cause and fix, in a comment posted 19:47Z the same evening (whether before the
   detour began is not recorded). Recovery: the docker 1.181.0 run worked.
   **Prevention:** when `review-scan-gate.sh` refuses with `semgrep-status`, search open issues for the
   exact error line before building a workaround. Not routed into the review skill: that file had 6
   bytes of headroom under its ADR-229 ceiling. The durable route is #10082 (the gate raises the limit
   itself).
2. **An inherited framing, "semgrep 1.188.0 engine killed", read as a version regression.** Measured: host
   1.181.0 fails the same way, and `ulimit -s unlimited` fixes 1.188.0. Recovery: re-measured with a local
   rule on an empty file. **Prevention:** before recording a version as the cause, run the previous
   version on the same host. compound's Phase 0.5 inventory bullet on "a framing INHERITED from a sibling
   artifact" already asks for this.
3. **The first semgrep re-measurement used a registry rule with `--quiet`, which returned rc 2 and no
   reason.** Recovery: re-ran with a local rule file and without `--quiet`, which printed `-11`.
   **Prevention:** probe the engine with a local rule file, so that registry access and engine health are
   not tested in one command.
4. **The docker `semgrep/semgrep:1.188.0` comparison timed out at 200 s** (most likely the image pull), so
   docker 1.188.0 stays unmeasured. **Prevention:** none needed. The stack-limit measurement made it
   unnecessary.
5. **`worktree-manager.sh --help` is not a command** (`Unknown command: --help`; it prints usage anyway).
   One-off. **Prevention:** none needed. The usage text it prints is the help.
6. **The main checkout was a detached HEAD at a commit older than PR-3a's merge**, so the `credential-broker`
   wiring was not in it. Recovery: ran the flag-create dry-run from this branch's worktree, which is cut
   from `origin/main`. **Prevention:** the flag-create skill already says to substitute the worktree that
   holds the change. For `--flagsmith-only`, that means a tree containing the merged wiring.
7. **The forwarded ship-session stalls (sections 1, 2 and 4)** are recorded above with their recovery.
   **Prevention:** section 1 points at the existing recovery and its Actions-tab warning, section 2's
   foreign-filing rule is now in the ship skill, and section 4 is tracked in #13706.
8. **This learning's first draft stated claims beyond what was measured**: a recovery it called successful
   (the run records show the mid-burst runs cancelled), host 1.181.0 "passing under `unlimited`" (never
   run), and a wrong "newest comment". The review panel caught all three. **Prevention:** in a learning,
   attach the query to every timeline claim, as section 1 now does.
9. **Both SKILL.md additions broke the `lint-skill-body-budget` ceiling** (review by 685 bytes, ship by
   127), found only at ship's merge-base lint. Recovery: dropped the review bullet, cut the ship
   paragraph to fit. **Prevention:** before adding prose to a lifecycle SKILL.md, run
   `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"` to read the
   headroom.

## Tags

category: workflow-issues
module: ship, review, web-platform-release
