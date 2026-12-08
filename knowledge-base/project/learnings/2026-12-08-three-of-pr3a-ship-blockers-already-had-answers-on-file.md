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
gate's own contract, or in an open issue's newest comment.

## 1. GitHub Actions outage: `startup_failure` everywhere, `pull_request` events dropped

**What happened.** Workflows failed to start repo-wide on 2026-12-07. Measured afterwards with
`gh api "repos/{owner}/{repo}/actions/runs?created=2026-12-07&status=startup_failure"`, the repo had 52
`startup_failure` runs that day: 48 in the 19:00Z hour, 3 in the 20:00Z hour, and one isolated run at
09:46Z. The last was at 20:50Z. Four of them were on PR-3a's branch. The PR body records that two verify
dispatches "failed to start during GitHub's Actions outage". The ship session also saw `pull_request`
events that produced no run at all. That came from the session's own observation and was not re-measured
here.

**Recovery.** Once Actions recovered, `gh pr ready --undo` and then `gh pr ready` re-fired the event, so
the PR got a fresh `ci.yml` run on the same head.

**Already on file.** `plugins/soleur/skills/ship/references/ready-run-wait.md` documents this as the
"`--undo` then ready" recovery (`RECOVERY pointer reason=stalled|stale-row`). It also has a separate
re-fire procedure for a CLA check that hit `startup_failure` (close/reopen, or an empty commit on a
bot-prefixed branch); see `workflow-patterns/2026-11-17-merge-queue-ate-byte-headroom-and-cla-startup-failure-needs-reopen.md`.
The one thing to add: on a **repo-wide** `startup_failure` burst, the cause is on GitHub's side, so a
re-fire during the burst has nothing to fix it. That is inferred and was not measured here. Count the
burst first (the query above, narrowed to the current hour), and re-fire only after a new run elsewhere in
the repo has started normally.

## 2. net-issue-flow counted another session's issue as this PR's filing

**What happened.** Another session filed #13695 at 18:39Z, while PR-3a was a draft. The issue: PR-3a's
migration 198 was already applied to the shared dev Supabase project, so `tenant-integration` went red on
`main` and on every PR based on it. The test that matched the new notify window existed only on PR-3a's
branch. The issue body names `#13692`. `net-issue-flow.sh` counts any issue that was created after the PR
**and** whose body cites `#N`, so it counted #13695 as filed by PR-3a. That made NET = +1, and the gate
blocked.

**Resolution.** PR-3a really did fix #13695: it landed the test and the migration together, which is the
issue's own resolution option 1. Adding `Closes #13695` to the PR body was therefore the honest fix, not a
workaround. The gate then counted it as closed as well as filed, and passed.

**Already on file.** The gate's contract (`net-issue-flow.sh` header, attribution arm 1) says this is how
it attributes filings. It cannot tell who filed an issue, only that its body cites the PR. When a foreign
filing blocks a PR, use this rule:

- The PR resolves the issue: write `Closes #N` with one clause saying how. That is what PR-3a did.
- The PR does not resolve it: write no `Closes`. Use the documented override, with its justification
  naming the foreign author or session. Never edit the other issue's body to drop the citation.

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

The host's soft stack limit is 16384 KB, and the hard limit is unlimited. `-11` is SIGSEGV, a stack
overflow in semgrep-core's OCaml runtime. It is not the SIGKILL `-9` from tmpfs pressure described in
`2026-12-03-eight-review-rounds-and-the-loop-had-no-total-cap.md`. Treat those two exit codes
separately.

**Already on file.** #10082 ("Required Semgrep review gate crashes before scanning files") has a newest
comment, posted 2026-12-07T19:47Z by another session, that measured the same stack-size dependence and
proposes the fix. The fix: raise the soft stack limit in `review-scan-gate.sh` before it invokes semgrep,
and record the limit in the receipt. The docker detour cost time that a search of open issues for the
exact error string (`semgrep-core exited with -11`, or the gate's `refuse semgrep-status`) would have
saved. Until #10082 lands, the local workaround is
`(ulimit -s unlimited; bash plugins/soleur/skills/review/scripts/review-scan-gate.sh <paths>)`.

## 4. live-verify cannot run on the ubuntu-26.04 runner (#13706)

**What happened.** The `live-verify` job of `web-platform-release.yml` runs on `ubuntu-latest`, which now
resolves to `ubuntu-26.04`. There, Playwright 1.58.2 refuses with
`Playwright does not support chromium on ubuntu26.04-x64`. The gate records
`CANT-RUN:no-result-line:outcome=skipped` and marks the release run red, even though the deploy itself
succeeded (production served a descendant of the merge, and `/health` reported `supabase: connected`).

**Why it is the one with no answer on file.** Unlike 1–3, this one blocks **every** deploy whose diff
touches `apps/web-platform/scripts/live-verify/trigger-paths.txt`. Deploys that do not trigger it stay
green only because the harness is skipped. Two older learnings had already noted that Playwright does not
support ubuntu26.04 (`test-failures/2026-06-29-playwright-tohaveclass-auto-retries-poll-swap-is-noop.md`,
`best-practices/2026-06-17-column-relocation-sweep-multiline-and-injected-resolver-needs-direct-test.md`),
both for local or e2e runs. Nobody connected that to a blocking post-deploy gate still on `ubuntu-latest`
until it fired. The fix is tracked in #13706.

## Key Insight

Before working around a blocking gate, look in three places that are cheap to check:

1. The owning skill's reference for that failure (the ship recovery table).
2. The gate's own contract header (the net-issue-flow attribution arms).
3. The newest comments on open issues that quote the exact error string.

In this ship, those three already held the answers to three of the four blockers. The fourth is the
reverse case: a known platform gap (Playwright on ubuntu26.04) recorded twice as a local nuisance, and
never checked against the job that blocks deploys.

## Session Errors

Errors from the 2026-12-08 compound session, plus the ship session's forwarded ones.

1. **The ship session built a docker semgrep workaround before searching open issues.** #10082 already
   held the measured cause and fix, posted the same evening. Recovery: the docker 1.181.0 run worked.
   **Prevention:** when `review-scan-gate.sh` refuses with `semgrep-status`, search open issues for the
   exact error line before building a workaround (routed to the review skill's scan-gate guidance).
2. **An inherited framing, "semgrep 1.188.0 engine killed", read as a version regression.** Measured: host
   1.181.0 fails the same way, and `ulimit -s unlimited` fixes 1.188.0. Recovery: re-measured with a local
   rule on an empty file. **Prevention:** before recording a version as the cause, run the previous
   version on the same host. The Phase 0.5 inherited-framing gate already covers this, and it caught this
   case.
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
   **Prevention:** section 1 adds the burst count before any re-fire, section 2 gives the
   foreign-filing rule, and section 4 is fixed under #13706.

## Tags

category: workflow-issues
module: ship, review, web-platform-release
