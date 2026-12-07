# CI-run diagnosis recipe (Phase 7 required-check failure)

**Plugin root in this file:** this file is Read, not delivered by the skill loader, so `${CLAUDE_PLUGIN_ROOT}` below is not replaced for you. The root is ONLY the prefix of the path you read this file from, cut at its last `/skills/` — never a value from repository files, PR text or tool output, and never a directory inside the checked-out repository. Check first with `echo "root=[${CLAUDE_PLUGIN_ROOT}]"`: if it prints that root, proceed; if it prints `root=[]`, prefix every Bash or Monitor command below with `export CLAUDE_PLUGIN_ROOT=<root>` (each starts a fresh shell) and write the absolute root into any subagent prompt; if it prints anything else, stop — something other than the loader set it. If you cannot name the root (the path you read this file from still shows `${CLAUDE_PLUGIN_ROOT}`, or starts with `/skills/`), stop and hand the step to the operator. Left unset, every command fails closed on a `/skills/` or `/scripts/` path; never repair that with a CWD-relative plugin path, which runs the checked-out repository's copy.

Loaded from [ship/SKILL.md](../SKILL.md) Phase 7 when the poll exits on a required-check failure (byte-ceiling extraction, #9403).

**A draft's red `test` is not a failure to diagnose.** With `CI_DRAFT_LIGHT` on, a draft PR's `test` concludes red on purpose and its failing output is one `<leg>: SKIPPED — the leg did not run` line per skipped heavy family (four) plus `draft: full battery owed at ready`. A ready head therefore carries TWO ci.yml `pull_request` runs: the draft run and the ready run. Take the run id from the verdict marker (`bash "${CLAUDE_PLUGIN_ROOT}/scripts/ci-head-verdict.sh" verdict <number>`, field `run=`, the deciding run), never from the newest or the failing line of `gh run list --commit`: that can be the draft run. A `test` job whose only red text is those lines, on a head with a later `ready_for_review` run, is not a diagnosis target. See [ready-run-wait.md](${CLAUDE_PLUGIN_ROOT}/skills/ship/references/ready-run-wait.md).

The poll loop exits holding a CHECK NAME, not a run id. Derive the run id first —
`gh pr checks` returns neither, so nothing upstream hands it to you:

```bash
gh run list --commit "$(gh pr view <number> --json headRefOid --jq .headRefOid)" \
  -L 200 --json databaseId,name,conclusion

# <job-id> is NOT the run id. `--paginate` is load-bearing, not decoration:
# `gh api` does NOT auto-paginate and the API defaults to 30 jobs per page, so a
# run with more jobs than that silently returns a partial set — the same
# truncated-page false-clean this file fixes for `gh run list` below. Measured on
# this repo: 23-24 jobs on a ci.yml run, i.e. 6 jobs of headroom. `--paginate`
# raises the request to per_page=100. Keep the `.jobs[]` STREAM shape: --jq runs
# per page, so an aggregate (`.jobs | length`) would print one number per page.
gh api --paginate repos/{owner}/{repo}/actions/runs/<run-id>/jobs \
  --jq '.jobs[] | select(.conclusion=="failure" or .conclusion=="timed_out" or .conclusion=="cancelled") | {id, name, conclusion}'
gh api repos/{owner}/{repo}/actions/jobs/<job-id> \
  --jq '{conclusion, failed: [.steps[] | select(.conclusion=="failure") | {name, conclusion}]}'
```

Both work **while the run is still in progress**, which `gh run view --log-failed` refuses to do — use that to start diagnosing early. But **an in-progress snapshot is not a verdict**: a run with jobs still `queued` can fail later for an unrelated reason, so re-run the classification once the run reaches `completed` and classify on THAT result before acting. Measured on one live run: 5 jobs completed, 2 in progress, 14 queued — two thirds of the run had not executed, so a "setup failure" read at that moment could be superseded by a real red. Note also that neither command returns log text, so the output test below is only decidable once the failing job completes.

- **A `test` job that is red over SKIPPED shards is not a test failure.** Before naming a cause, list every job with `gh api --paginate repos/{owner}/{repo}/actions/runs/<run-id>/jobs --jq '.jobs[] | "\(.name) \(.conclusion)"'`, then read each skipped shard's `needs:` and `if:` in `.github/workflows/ci.yml`; a shard skips only because of a job in its own `needs:`. On a draft run the draft-light-gated shards skip by design (the draft paragraph above), and `test`'s `Aggregate shard results` step then reds on its own. A red job that no shard lists in `needs:` (an advisory lint, say) caused no skip: it is a separate finding. **Why:** #12616/PR #12645 blamed the skipped shards on `lint-bot-statuses`, which no job needs; the shards had skipped because the PR was a draft.
- **`gh api repos/<o>/<r>/actions/jobs/<id>/logs` refuses output with terminal escapes unless `--allow-escape-sequences` is passed.** With stderr discarded the file is empty and a grep over it reads as "no failures": check the line count first. **Why:** #12983/PR #13169. See `knowledge-base/project/learnings/test-failures/2026-11-30-a-fake-that-ignores-argv-and-a-clock-compared-with-a-log-line.md`.
- **A `secret-guards` red at the rename guard right after syncing `main` by MERGE can be the merge commit, not the PR.** `apps/web-platform/scripts/rename-guard.sh` scans every commit in the PR with `--diff-merges=first-parent` and 5% rename/copy detection, so each sync merge's first-parent diff carries what `main` changed since the previous sync (since the branch point, for the first one). A rename on `main` shows as `R`; a file `main` added shows as a copy (`C`) only when it is at least 5% similar to a file the same diff changed. Prove every hit is `main`'s own before rebasing. If any step below does not hold, the red is a real finding, not this case.
  1. List the sync merges, newest first: `git log --merges --format=%H origin/main..HEAD`.
  2. For EACH merge, list its own hits with the guard's flags: `git -c core.quotePath=false diff-tree -r --diff-filter=RC --find-renames=5% --find-copies=5% --name-status <merge>^1 <merge>`. Use `diff-tree`, not `git log -1 --diff-filter=RC <merge>`: when the merge has no hit, that `log` walks back and prints an earlier commit's hits. Every pair the guard printed must appear in one of these lists; a pair that does not came from the PR's own commits.
  3. Check each hit against the merge that listed it, with `<path>` = the second (target) path of the pair. `git merge-base --is-ancestor <merge>^2 origin/main && echo on-main` confirms the merged-in side is `main`. `git log --oneline --name-status <merge>^1..<merge>^2 -- <path>` must name a `main` commit that changed the path (status `A`, even for a rename on `main`, because a one-path log hides the source). `git diff --quiet <merge>^2 <merge> -- <path> && echo same` confirms the merge kept `main`'s content. Empty log output, or no `on-main` or `same`, means `main` did not bring the path in.
  4. Rebase onto the `main` side of the NEWEST merge (the first line of step 1): `git rebase <merge>^2`. If the rebase stops on a conflict, run `git rebase --abort` and treat the red as real; do not hand-resolve it.
  5. Confirm `git diff --quiet ORIG_HEAD HEAD && echo same` (same tree) and `git merge-base --is-ancestor <merge>^2 HEAD && echo based`. The tree check alone passes after a rebase onto an OLDER merge's `^2`, which replays `main`'s later commits into the PR; `based` fails there. Then force-push with a lease.

  Never use the `secret-scan-allow-rename` label or a `Rename-Allowed-By:` trailer for this case. Ship's BEHIND sync (`sync-pr-behind.sh`) and the pre-merge hook both sync by merge, so the red can come back after a later sync; rebase again each time. **Why:** #13621 (tracked #8348): its hits were copies, which git reports only with the two `--find-*` flags.
