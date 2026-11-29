---
title: A gate that lists each way state can move drew a sibling finding every round until it stated one invariant
date: 2026-11-29
category: workflow-issues
tags: [review, runbook, fix-round, terraform-apply, cloudflare, shell-fences]
issue: 12931
pr: 13156
---

# A gate that lists each way state can move drew a sibling finding every round until it stated one invariant

## Problem

PR #13156 rewrote step 6 of the Cloudflare account-migration runbook: the reopen dispatch that runs five
replaces on live web hosts (its stage 2) with no pause and no destroy guard on that stage. The owner's plan review is its only gate. Each
review round found another way for something to change between the reviewed plan and the dispatch: a merge whose
skip token missed, `main` moving, a dispatch that ran a job other than `apply`, a re-run that keeps `createdAt`,
a second apply workflow, a forged plan comment, a Doppler edit.

## Solution

One invariant, ruled by the CTO agent: from the reviewed drift run's creation to the dispatch, no apply of this
root, no merge on the paths it reads, no Doppler or provider change that feeds it. One read covers every workflow
that names the apply concurrency group (derived with `git grep`, not typed), by `updatedAt` after the drift run.
The per-run job reads, two date bounds and a run-id exemption went. What no read covers is listed as "Not covered".
The CTO also set the stopping rule for the last pass: wording reopens only for an unreviewed write to a live host
or a command that fails open.

## Key Insight

When two rounds in a row find siblings of one shape ("state moved and this read missed it"), the defect is the
enumeration. State the property over the whole interval, derive the list it quantifies over, name the residuals,
and agree the stopping rule before the next round.

Two companions from the same PR:

- **A runbook fence is a new shell.** The owner-review fence used `$D` and `$U` from an earlier fence. Empty, its
  filter became `startswith("D5-REOPEN-REVIEW drift=")` and matched a review of an older plan, rc 0. Each gate
  fence now derives its own variables and reads them as `"${D:?}"`. An unreplaced `<T>` placeholder also failed open:
  `updatedAt>="<T>"` is false for every row (digits sort before `<`), so the loop printed no row, which is the pass.
- **An expected-red row is a claim about a run.** "Still red on its standing items" was written from the plan's
  contents. A plan with changes ends that workflow green (exit 2 is a warning); several seats read one run and refuted
  it. The row would have excused a red that the gate must stop on.

## Session Errors

1. The first commit changed text that test row R3 pins; only the sibling suite had run. **Prevention:** run every suite that mentions a changed file before committing. [recurring, covered by the affected gate]
2. A line-numbered `sed` missed the FLOOR constant. **Prevention:** edit by pattern with an exactly-one-match assertion. [one-off]
3. A census stub parsed `bash -c` as `-c config`, so its stop cases were vacuous. **Prevention:** assert each case's own reason, then mutate. [one-off]
4. Mutation M38 stayed GREEN once under load about 50; cause unproven. **Prevention:** none proposed; disclosed in the PR body. [one-off]
5. Suites, the secret scan and `cloudflare-readonly` hit timeouts at load 20 to 130 and gave no verdict. **Prevention:** a timeout is never a pass; read `uptime` first and prefer the ready-for-review CI run, as the operator suggested. [recurring, no new rule]
6. A peer session was guessed as the author of two issue comments; three sessions denied it. **Prevention:** a shared GitHub login names no session; say "author unknown". [one-off]
7. `fix-round-seats.sh` was called with `--reporting`, which does not exist. **Prevention:** read a script's usage line before its first call. [one-off]
8. `git rev-parse --short` with two revisions failed several times in compound commands. **Prevention:** one revision per call. [one-off]
9. Section 9 cited browser rules that forbid the step they governed. **Prevention:** read the cited rules against the step being written. [one-off]
10. Step 6's first read covered one job of a run while its rule named all jobs. **Prevention:** run the command on a run that should fail it. [recurring, fixed here]
11. The expected-reds row was asserted without reading a run's conclusion. **Prevention:** cite the run id for every claim about a workflow's colour. [recurring, fixed here]
12. The invariant rewrite dropped "a newer drift run is a re-review" (seats caught it), and its uncommitted draft dropped the drift run list (row R2 caught it). **Prevention:** diff a rewritten gate against the old one rule by rule. [recurring, fixed here]
13. The owner-review fence failed open with empty variables. **Prevention:** see Key Insight. [recurring, fixed here; routing to `plan-sharp-edges.md` is deferred, see 18]
14. A process search by full command line was blocked by the hook (twice, once as quoted prose in a heredoc), and `list_runs` was called without its pattern. **Prevention:** hook-enforced already; write such prose with the Write tool. [one-off]
15. A baseline clone checked out a stale local `main` (363 assertions, not 557), so it proved nothing. **Prevention:** resolve the baseline from a fetched remote ref and print its sha. [one-off]
16. A jq filter check evaluated two `--jq` lines and failed. **Prevention:** extract one named line. [one-off]
17. The local affected gate was started on heads that then changed, so it was stopped several times, and one left an `AGENTS.test-*.md` file in the worktree. **Prevention:** start the gate on the final head only; check `git status` after stopping one. [recurring, no new rule]
18. The routed bullet edited `plugins/soleur/**`, a push path of `web-platform-release.yml`, and of `deploy-docs.yml`, so a runbook PR would have started an application release. The freeze bans applies, not releases, so no rule forbade it; it was avoided because nothing needed it mid-migration. Found by matching the final diff against every push trigger before ship; the bullet was removed and waits for step 6 green. **Prevention:** in a freeze, re-run the trigger match after compound, not only after review. [recurring, no new rule]
19. The step 6 block pinned in the runbook test held a bare `git fetch origin main`; `battery-tag-authorship` reads a heredoc line as a command and failed the shard in the ready CI run. The affected gate that would have run it locally had been stopped. **Prevention:** write `git fetch --no-tags` in any command pinned inside a suite. [recurring, enforced by that suite]
