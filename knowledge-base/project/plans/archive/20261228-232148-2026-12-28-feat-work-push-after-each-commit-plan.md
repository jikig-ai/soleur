---
title: "feat(work): push the feature branch after each incremental commit"
type: feat
date: 2026-12-28
slug: feat-work-push-after-each-commit
branch: feat-one-shot-14799-push-each-commit
issue: 14799
lane: cross-domain
priority: p2
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# Push the feature branch after each incremental commit

## Enhancement Summary

**Deepened on:** 2026-12-28, with the security-sentinel and learnings-researcher seats, after a plan review by architecture-strategist and code-simplicity-reviewer. The seat count is small on purpose: this is a small change.

1. One question to the remote now replaces three guesses from local copies: the default branch, the remote tip and the reason for a rejection.
2. The merge advice needs proof that the old remote commit was this branch's own, and it stops when the rewrite removed a secret.
3. The push ignores user settings that would also publish tags or submodules, and the output never repeats git's own error text.

## Overview

`soleur:work` commits per logical unit during Phase 2 and pushes nothing until `soleur:review`. The owner wants each commit on the remote as soon as it exists, so a long build phase does not live on one machine. This is instead of the postponed git-data backups: **Ref #14799**, never a closing keyword.

The change: one small script that pushes, one bullet in Phase 2 step 3 that calls it, and two corrections to places that assumed "nothing is pushed yet". All technical choices below are CTO rulings (R1 to R10), recorded in `knowledge-base/project/specs/feat-one-shot-14799-push-each-commit/decision-challenges.md`.

**For the owner, in plain words.** You get what you asked for: a push after every commit, with no waiting window. When several commits are made in a row, one push carries them all. A push that fails is reported in one line and the build goes on. Uncommitted work is still only on the machine. In a project without a secret-scan setup, commits go out unscanned, as they already do at review; the build tells you so, and it refuses files that usually hold passwords or keys, such as `.env`; a key inside an ordinary file still goes out. In other people's repositories each push can start their own CI, previews and notifications, which can cost them money, so there is a setting that turns it off. There is no automatic push in web platform sessions, because each one would ask you for an approval, nor on Grok Build, where a long local check must run before any push.

## Research Insights

**Premise validation.** #14799 is open and postponed. The lease rule for a first push lives in `soleur:one-shot` Step 0c, which cites #8050. PR #14833 is an open draft and edits only the test-gate paragraphs of `work/SKILL.md`. One premise did not hold: the secret scan is not slow. It took 1.8 s on 1 commit and 2.4 s on 43 commits, on a host at load 11. The 400 s in ship's text is its ceiling.

**Properties wanted.** P1: every commit of the build phase reaches the remote within one step. P2: nothing about the push can stop or lose work. P3: no secret is published that the existing scan would catch. P4: no other step misreads "already pushed" as "no work" or "nothing changed".

**Cut list.** A time window (P1 is worse with it), a side ref for backups (extra cleanup, not the feature branch), `[skip ci]` (a squash body carrying it can skip main's CI), a cheaper partial scan (the full one takes 2 s), a git `pre-push` hook (#11126 owns it).

**What a push to a draft PR triggers.** Only `pull_request` and `pull_request_target` workflows; no workflow runs on a plain push to a branch other than main. `CI_DRAFT_LIGHT` is `on`, so the heavy test families are skipped until the PR is ready. "Cancel superseded PR runs" and the per-PR cancel groups stop the older head's runs.

**Measured cost** (GitHub API, 2026-12-26 to 2026-12-28):

| Case | Jobs | Runner-minutes |
|---|---|---|
| Push left standing, plugin or docs diff | 29-38 | 23-45 |
| Push left standing, web platform or infra diff | 50-57 | 105-160 |
| Push replaced within about 5 minutes | 4-16 | 2-9 |
| Push replaced within 5-12 minutes | 17-37 | 14-44 |

38 PRs merged in that window held 444 commits and 300 pushed heads. 156 commits were never a pushed head: 125 of them were followed by another commit or push in under 5 minutes, 13 in 5-10, 13 in 10-30, 5 later. Pushing all 156 costs roughly 2,000 extra runner-minutes in two days, about 10% more. Commits made in a row share one push. That is a middle estimate: with the highest figure of each row it is about 23%. All of this was measured in this repository only. In a repository whose CI has no cancel group, every push costs a full CI run; `SOLEUR_DISABLE_WORK_PUSH=1` turns the push off. A commit stayed on one machine for 2 minutes at the median, 20 at the 90th percentile, and 1,783 at worst. The worst case is the one the owner wants gone.

**What scans a commit today.** In this repository the hook `.claude/hooks/git-commit-secret-scan.sh` and the `gitleaks-staged` pre-commit command. In a user's repository: nothing, unless they ran `soleur:verification-scaffold`; the plugin's own hooks hold no secret scan. So the push script runs `prepush-secret-scan.sh` itself.

**Sibling texts checked.**

| Text | Assumption | Outcome |
|---|---|---|
| Phase 4 Entry-Guard in `work/SKILL.md` | commits beyond `origin/<branch>` prove work was done | false after this change: fixed (R4) |
| `plugins/soleur/scripts/affected-tests.sh`, `affected_resolve_base` | `@{upstream}` is the branch's base | false once the branch is pushed; can report `NO_TESTS_AFFECTED` for untested code: fixed (R9) |
| `pipeline-tally.sh`, `ci_cycles` | each push to the PR head counts | exception written beside the definition (R5) |
| `soleur:review` push step | has something to push | harmless: "Everything up-to-date" exits 0; it still counts one cycle, the run on that head |
| `ship-unpushed-commits-gate.sh`, ship Phase 6.4 | counts unpushed commits, blocks above 0 | fine: 0 passes |
| `soleur:one-shot` Step 0c | first push may be rejected (#8050) | unchanged; the script never uses that lease push |
| `soleur:test-fix-loop`, parallel and team fan-out references | they commit, or the lead commits; none pushes | unchanged; the bullet covers every commit `work` makes. `reset --hard <initial-sha>` returns to a commit that may already be pushed, so it causes no divergence |
| `work-test-harness-sharp-edges.md`, "Before the first push, run the census suites" | the first push is a deliberate moment | harmless: that advice exists to get an early CI answer, and the PR is still a draft; unchanged |
| `standing-delegation.md` section 9, item 4 | before the first push of a branch, each workflow's trigger block is read | the bullet says not to run the script under Class R (R10) |
| Web platform (`cc-github-push.ts`, `vend-agent-text.ts`) | every push needs the Owner's approval, also a plain `git push` | the script skips there (R6) |

**Tried in a scratch repository.** After a rebase the push is rejected as non-fast-forward. A path-limited comparison ignores the empty init commit and the plan commits, and sees the first real unit. A plain merge of the old remote tip can bring back a deleted file (CTO's test), so the advice is `git merge -s ours`.

## User-Brand Impact

- **If this lands broken, the user experiences:** a build that commits but whose branch on GitHub is behind, or a "tests passed" that tested nothing (the R9 case).
- **Also when it works as designed:** each push can start the user's own CI, previews and paid runs, and can notify people who watch the repository. Work in progress is visible to everyone who can read the repository, also from a build that stops before review. `SOLEUR_DISABLE_WORK_PUSH=1` turns the push off, the README says so, and the build relays the first line it prints. Branches named `staging`, `production`, `prod` or `gh-pages` are never pushed.
- **If this leaks, the user's data is exposed via:** a secret in a commit that reaches the remote before review. The scan runs first and blocks on a finding. Where the scan cannot run (no gitleaks, no committed config) the commit is published unscanned, as `soleur:review` already does today, only earlier; a newly added `.env`, `.pem`, `.key` or private SSH key file is refused. A key inside an ordinary source file still goes out in that state. In a public repository anyone can read and copy a pushed commit; deleting it later does not undo that, so a leaked key must be replaced. Customer data in a committed file is not checked for.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** raised from `aggregate pattern` at review (CTO, 2026-12-28); CPO read the same day: signed off, its text changes applied. One user with a published key is one incident, and a build that stops before review now has its commits on the remote, which it did not before.

## Implementation

### Phase 1: failing tests

1. `plugins/soleur/test/push-after-commit.test.sh` (new, picked up by the existing glob). It uses a local bare repository as `origin`, `git_fixture_env`, and a stub scan placed in a copied plugin tree. The hosted-path prefix is the one value the suite overrides, by editing its copy of the script. It covers the rows in the Guard Contract, and it extracts the Phase 4 guard's `bash` block from `work/SKILL.md` and runs it.
2. One group of rows in `plugins/soleur/scripts/affected-tests.test.sh` for R9.

### Phase 2: the script

`plugins/soleur/skills/work/scripts/push-after-commit.sh`, no arguments (any argument prints one `[work-push] usage` line and does nothing). It always exits 0 and prints exactly one line, starting with `[work-push]` and then `pushed`, `skipped`, `NOT PUSHED`, `up to date` or `usage`.

1. **Skip, in this order:** not a work tree; hosted session (`GIT_INSTALLATION_TOKEN` set, or the script's own directory, resolved with `pwd -P`, is under `/app/`; the second test is the one that always holds, because some hosted sessions remove the token); Grok (`GROK_HOME` or `GROK_AGENT` set while `CLAUDECODE`, `OPENCODE` and `VIBE_SESSION` are all unset); detached HEAD; no `origin`; more than one push URL on `origin`; branch is `main` or `master`. Read the branch name from `git symbolic-ref -q HEAD` and strip `refs/heads/`.
2. **Ask the remote once:** `git ls-remote --symref <origin's push URL> HEAD refs/heads/<branch>` (1.0 s measured), matching ref names exactly. It gives the live default branch and the real remote tip; git never refreshes a local `origin/HEAD`, and the fetch URL can be another repository.
   - No answer, or no default branch in it: `NOT PUSHED`.
   - Branch is the default branch: skip.
   - Tip equals HEAD: up to date.
   - No tip, but `refs/remotes/origin/<branch>` exists: skip, the remote branch was deleted and a push would bring it back.
   - Tip is not in the local object store, or is not an ancestor of HEAD: go to step 5, no scan and no push.
3. **Scan:** note the HEAD SHA, then run ship's `prepush-secret-scan.sh --no-fetch --base refs/remotes/origin/<default>` with `SOLEUR_PREPUSH_SCAN_TIMEOUT=60`.
   - 0: continue only when the receipt's `head=` equals the noted SHA.
   - 43: continue with `(secret scan not run: <reason>)` on the line, but only with a `reason=` in the receipt. Do not compare `head=`; it is `none` when gitleaks is missing. `reason=base-unresolvable` is `NOT PUSHED: run git fetch origin`, because gitleaks is there and one fetch makes the scan work.
   - Every other code, 127 included: `NOT PUSHED`.
   - Findings: the line says "not published yet" only when the scan's error output says `No finding commit is on origin` and the remote tip is absent or equal to `refs/remotes/origin/<branch>` (the scan reads only that local copy, which a single-branch clone does not keep); otherwise "treat as published, rotate it first". When a remote tip exists, it adds "rewrite only commits after <tip>", because the scan's own remedy resets further back than that.
4. **Push:** `git push --no-follow-tags --recurse-submodules=no origin <sha>:refs/heads/<branch>`, 60 s limit. The two options stop a user's git settings from also publishing tags or submodule commits. No force option, no leading `+`, no `--no-verify`, no `-u` (it sets no upstream with a SHA source). Take the exit code from the command itself, never through a pipe. On failure, ask the remote again: tip equals the SHA means `pushed`. Otherwise `NOT PUSHED: refused, offline or timed out (a pre-push hook can also cause this)`.
5. **The remote has other commits:** give the merge advice only when the branch reflog has an entry for that tip whose text starts with `commit`, and HEAD is not an ancestor of the tip. The line then says: this branch was amended or rebased after a push; run `git merge -s ours --no-edit <tip-sha>` once, then this script again; if the rewrite removed a secret or private data, do not merge, stop and report. In every other case it says that the remote has commits this branch did not make, and to look before pushing. A pull, a reset and a fast-forward rebase also write the reflog, so an entry that does not start with `commit` proves nothing. The script never merges.

**Every remote call** gets stdin from `/dev/null`, `GIT_TERMINAL_PROMPT=0`, `-o BatchMode=yes` appended to the user's own `GIT_SSH_COMMAND` or `core.sshCommand`, and a time limit where `timeout` or `gtimeout` exists (15 s for the reads). Copy the `TO_CMD` pattern of `prepush-secret-scan.sh`, which also covers hosts with neither.

**What the line may contain:** fixed texts, the branch name through the allowlist filter `san` that the scan script uses, and a SHA that matches `^[0-9a-f]{40,64}$`. Never git's error text or a URL: both can carry a credential, and a server's `remote:` text would reach the agent as if it were an instruction.

The script stays compatible with bash 3.2 and creates no temporary files.

### Phase 3: `work/SKILL.md`

The file has 13 bytes left under its ceiling (359,189), and the ceiling cannot be raised in the same PR. The net change must be 0 bytes or less, so that PR #14833 and this PR fit in either order.

1. **Step 3, "Incremental Commits":** insert this bullet and a blank line before the `**Heuristic:**` line:

````markdown
   - **After every commit this skill makes (this step, UX `wip:`, batch and integration commits), push it:** `bash "${CLAUDE_PLUGIN_ROOT}/skills/work/scripts/push-after-commit.sh"` ([script](../scripts/push-after-commit.sh); Bash `timeout: 240000`), once after the last of several. It always exits 0. Relay a `NOT PUSHED` line, and the first `secret scan not run` line, then go on. If it names a `git merge -s ours` command, run that once and call it again, unless the rewrite removed a secret: then stop and report. Once pushed, never amend, rebase or force-push: add a commit. Never call `github_push_branch` for this, and do not `incr ci_cycles`. Under Class R (standing-delegation.md section 9) do not run it; item 4 governs that push.
````

2. **Phase 4 Entry-Guard:** replace the whole section, "Form rationale" included, up to the next heading:

````markdown
#### Phase 4 Entry-Guard

Before emitting `## Work Phase Complete` (one-shot mode) or chaining into the post-implementation pipeline (direct mode), assert the branch changes something beyond its planning files. An empty diff hands review agents nothing to analyze. Compare with the default branch, never `origin/<branch>`: Phase 2 pushes each commit. Run BEFORE the Invocation Mode branch so both paths are covered.

```bash
BRANCH=$(git rev-parse --abbrev-ref HEAD)
if [[ -z "$BRANCH" || "$BRANCH" == "HEAD" ]]; then
  echo "[work-phase-4-guard] detached HEAD — checkout a feature branch before chaining to review." >&2
  exit 1
fi
BASE=""
for r in origin/HEAD origin/main origin/master main master; do
  git rev-parse --verify --quiet "$r^{commit}" >/dev/null && { BASE=$r; break; }
done
if [[ -z "$BASE" ]] || ! CHANGED=$(git diff --name-only "$BASE...HEAD" -- ':/' ':(top,exclude)knowledge-base/project/plans' ':(top,exclude)knowledge-base/project/specs' ':(top,exclude)knowledge-base/project/brainstorms' ':(top,exclude)knowledge-base/product/design'); then
  echo "[work-phase-4-guard] cannot compare with the default branch (base='${BASE}') — not checked, continuing." >&2
elif [[ -z "$CHANGED" ]]; then
  echo "[work-phase-4-guard] nothing changed vs ${BASE} beyond planning files — run Phase 2 step 3, then this guard again." >&2
  exit 2
fi
```

Exit 2 means pause and commit; the commit is an explicit action between two probes. Still 2 after it: HALT and do NOT emit "## Work Phase Complete", unless the plan's Files to Edit/Create names an exact path under an excluded directory and that path is in the unfiltered diff.
````

Measured on today's file, the two edits together give 359,168 bytes, 8 fewer than now. The guard block was run in two worktrees: on this branch with only its init commit it returned 2, and on a fully pushed feature branch, from a subdirectory, it returned 0. Three points are deliberate. The paths are anchored to the repository root, because the shell may stand in a subdirectory. A comparison that cannot be made is reported and does not halt. The exit for a planned deliverable needs the exact path from the plan, because "some file exists there" would let every planned branch pass (R4a).

Do not touch the test-gate paragraphs (from "Operator CI directive mid-run" through the "lead still owns this gate's verdict" block).

### Phase 4: the two assumptions elsewhere

1. `affected_resolve_base` in `plugins/soleur/scripts/affected-tests.sh`: skip `@{upstream}` when it is the current branch's own remote copy (`origin/<current branch>`), and fall through to `origin/HEAD`. Skip the same ref in the merge-base loop at the end of that function, which would otherwise pick it as the newest; with no ref left the existing rc 4 `no-base-ref` applies. `--base` still wins. Update the base-order comment.
2. `plugins/soleur/scripts/pipeline-tally.sh`: one clause at the `ci_cycles` definition: except the backup pushes of `push-after-commit.sh`, which the run does not wait on.
3. Register the new suite: `python3 scripts/regenerate-shard-manifest.py --incremental --write` updates `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`.

## Files to Create

- `plugins/soleur/skills/work/scripts/push-after-commit.sh`
- `plugins/soleur/test/push-after-commit.test.sh`

## Files to Edit

- `plugins/soleur/skills/work/SKILL.md`
- `plugins/soleur/scripts/affected-tests.sh`
- `plugins/soleur/scripts/affected-tests.test.sh`
- `plugins/soleur/scripts/pipeline-tally.sh` (comment only)
- `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv` (one row each)

## Open Code-Review Overlap

None. No open `code-review` issue names `work/SKILL.md`, `one-shot/SKILL.md`, `pipeline-tally.sh` or `affected-tests.sh`. PR #14833 is the only open PR that touches `work/SKILL.md`, in other lines.

## Observability

```yaml
liveness_signal:
  what: "the one [work-push] line after each commit in the session output"
  cadence: "per commit, or per run of commits made in a row"
  alert_target: "the agent, which relays a NOT PUSHED line to the person running the build"
  configured_in: "plugins/soleur/skills/work/scripts/push-after-commit.sh"
error_reporting:
  destination: "session output only: this runs on the user's own machine, with no server process and no Sentry project"
  fail_loud: "[work-push] NOT PUSHED: <cause and next step>"
failure_modes:
  - mode: "push refused, offline or timed out"
    detection: "the NOT PUSHED line, after asking the remote whether the commit arrived"
    alert_route: "relayed in the session; the next commit's push carries the missed commits; review's push stays as the backstop"
  - mode: "secret scan finds something or cannot finish"
    detection: "the NOT PUSHED line carries the scan's verdict"
    alert_route: "relayed in the session; the commit stays local and can be rewritten"
logs:
  where: "session transcript"
  retention: "as long as the user keeps the transcript"
discoverability_test:
  command: "bash plugins/soleur/skills/work/scripts/push-after-commit.sh --help"
  expected_output: "[work-push] usage"
```

## Guard Contract

### Guard 1 — push script refusals

**Property.** The script never updates the default branch, never rewrites a remote branch, never publishes a commit the scan rejected, and never returns non-zero.

**Assembly.** One script with one `git push` call; every refusal exits before it. The commit pushed is the SHA noted before the scan. The only caller is the bullet in step 3.

**Threat model.** accidental drift.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the default-branch check, the remote's default being `develop` | RED: `develop` moved on the remote |
| 2 | Remove only the `main`/`master` names, default is `develop`, current branch is `main` | RED |
| 3 | Add `--force` or a leading `+`; the stub scan pushes someone else's commit to the remote while it runs, so the early test cannot catch it | RED: that commit was replaced |
| 4 | Treat scan code 1, 44 or 127 as "continue" (the stub prints a valid receipt each time) | RED: the remote moved |
| 5 | Move the push before the scan (reorder) | RED: with a scan that reports findings, the remote moved |
| 6 | Push the current HEAD instead of the scanned SHA; the stub scan adds a commit while it runs | RED: the unscanned commit is on the remote |
| 7 | Let the push status become the exit code | RED: the offline row expects 0 |
| 8 | Accept any reflog entry for the merge advice | RED: a tip that came in by a pull, was dropped by a reset and followed by a new commit, gets the advice |
| 9 | Compare `head=` on code 43 too | RED: the real scan script without gitleaks blocks every push |
| 10 | Read the default branch from the local `origin/HEAD` | RED: the default changed to `trunk` on the remote, and `trunk` moved |
| 11 | Drop `--no-follow-tags` | RED: with `push.followTags=true`, an annotated tag is on the remote |
| 12 | Drop the `/app/` test | RED: a copy of the script under a stand-in root for `/app/`, token unset, pushes |
| 13 | Print git's error text | RED: a rejecting server hook's `remote:` text is in the output |
| 14 | Drop the format check of the default branch's name | RED: an answer that names `main:refs/heads/planted`, or a replace ref for HEAD, changes the local refs |

Must pass: a second push after a first compliant one; the real scan script with no gitleaks on PATH; an amend after a push, which gives the merge advice, and the push after that merge; a remote tip that was never fetched, which gets the "look before pushing" line; a branch name with slashes; `CLAUDECODE` set together with `GROK_HOME`. The stub scan accepts only `--no-fetch` and `--base` and exits 64 on anything else, like the real one. Harness rows: a stub scan that is never called must turn the suite red (count its calls), and the suite must fail when it ran zero rows.

### Guard 2 — Phase 4 Entry-Guard

**Property.** Work passes only if the branch changes something reviewers can read, whether or not it was pushed.

**Assembly.** The `bash` block of the Entry-Guard in `work/SKILL.md`, extracted and run by the suite.

**Threat model.** accidental drift.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Restore `origin/<branch>..HEAD` | RED: pushed work halts |
| 2 | Drop any one path exclusion | RED: a branch with only the init commit and a file in that directory passes |
| 3 | Treat an unresolved base as an empty list | RED: a repository without a remote, whose trunk is named `trunk`, halts |
| 4 | Replace `:/` with `.` | RED: run from a subdirectory, committed work halts |
| 5 | Extract an empty block (harness) | RED: the suite requires a non-empty block |

Must pass: work that is committed and fully pushed; work that is not pushed; a documentation-only change elsewhere under `knowledge-base/`.

### Guard 3 — affected-tests base

**Property.** The set of changed files does not shrink because the branch was pushed.

**Assembly.** `affected_resolve_base`, the only place the adapter arm picks a base.

**Threat model.** accidental drift.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Restore the unconditional `@{upstream}` arm | RED: pushed code plus one stray `.md` gives `NO_TESTS_AFFECTED` |
| 2 | Drop the `@{upstream}` arm entirely | RED: a branch that tracks `origin/release` must still use it |
| 3 | Let `@{upstream}` win over `--base` | RED: `--base` must win on a branch that tracks `origin/release` (extend the existing row D8) |
| 4 | Keep the branch's own remote copy in the merge-base loop | RED: same false result when the default is `develop` and `origin/HEAD` is unset |

Must pass: a branch with no upstream.

### Added at review (2026-12-28)

The review found states that the three tables did not cover. The amended rules are in `decision-challenges.md` ("Amendments at review"); where they differ from the text above, they win. So do the script and its header, where Phase 2 above says "always exits 0" or names `base-unresolvable`. Each line below was broken once on a copy and turned its suite red.

- Guard 1: every traced run refuses; the switch; four Grok markers; deploy branch names; a second push URL and a read mirror (`insteadOf`); a push URL that is another repository; `git replace`; a branch switch between two reads; no prompt from ssh; time limits on the read, the push and on a host without `timeout`; the merge advice looks at every commit it would drop, merges included; the base of the scan is the remote's live commit, fetched when it is missing; the file-name refusal when no scan ran; "not published" needs a scan that could tell.
- The bullet in `work/SKILL.md` that calls the script.
- Guard 3: a pushed child branch, a detached HEAD at the pushed commit, and the same branch on another remote are not the base.

**Named limits, accepted:**

- Guard 2 passes a branch without own work when it is stacked on an unmerged parent, when the default is `develop` beside an old `origin/main` with `origin/HEAD` unset, and after a default branch was renamed while `origin/HEAD` is stale. An unresolved base is not checked. A second empty probe also exits 2, and the text decides the halt; nothing reads the exit codes.
- Guard 3 still refuses on a default branch named neither `main` nor `master` when `origin/HEAD` is unset; `--base` is the way out.
- The scan does not read merge commits or commit messages. A pre-push hook that needs more than 60 seconds makes every push fail, and the line says so. A user with a read mirror gets no push. `remote.pushDefault` is not read: the push goes to `origin`, like every other push of this plugin.
- Without `timeout` and `gtimeout` the limits need `perl`; without that too, the caller's limit is the bound. The scan has no `perl` arm, so there it has no limit of its own. After a `perl` cut-off, processes a pre-push hook started can keep running.
- Without a scan, the refusal goes by file name only. `prod.env`, `.netrc`, `.git-credentials` and `terraform.tfstate` pass; `.env.test` and a public `ca.pem` are refused.
- A deploying branch with another name, such as `live` or `release/*`, is pushed. `SOLEUR_DISABLE_WORK_PUSH=1` is the way out.
- A PR whose auto-merge is already on can merge between two commits of a build. Turn auto-merge off before building on it.
- After a rebase that copies a colleague's commit, the script reports and does not advise. The advised `git fetch --prune` can remove the last local pointer to a colleague's commit that was fetched but never merged. Reusing a branch name from an old `main` gets the merge advice.
- Guard 3 still selects too few tests when `main` itself follows another remote and was pushed to a fork, when a pushed child branch lies between the base and HEAD, and when an upstream under another name holds HEAD. CI's full run on the ready PR covers these.
- A brand-new remote without any commit names no default branch, so the script reports that and never makes the first push: push the default branch once to start. Until then the commits are only on this machine.
- In a clone of a shallow repository, `git fetch --unshallow origin` cannot bring the missing history, so the refusal for a shallow clone repeats.
- A server that lies about its default branch or this branch's tip, or someone altering an unencrypted connection to it (`http://`, `git://`), can switch off the secret scan and the file-name check. SSH and HTTPS remotes with normal host checks are exposed only to the server itself, which would also be the one to receive the commits.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "push the feature branch to its remote after each incremental commit" | Phases 2 and 3.1 | mapped |
| 2 | "A failed push [...] never blocks or loses the commit or the build" | Phase 2, always exit 0, one line | mapped |
| 3 | "Never force-push" | Phase 2 step 4, Guard 1 row 3 | mapped |
| 4 | "Skip cleanly when the repository has no remote or the branch is the default branch" | Phase 2 steps 1 and 2 | mapped |
| 5 | "Respect the existing secret scan before a push" | Phase 2 step 3 | mapped |
| 6 | "Weigh the CI cost" | Research Insights, R1 | mapped |
| 7 | "Check what sibling texts assume" | sibling table, Phases 3.2 and 4 | mapped |
| 8 | "an approval card per commit would be wrong there" | Phase 2 step 1, R6 | mapped |
| 9 | "stay out of those lines (the test-gate paragraphs)" | Phase 3, last line | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Push script and bullet | "one small instruction change plus its test" | asked |
| Phase 4 Entry-Guard | "N == 0 is normal after a push and must not halt" | asked |
| `ci_cycles` clause | "the `ci_cycles` tally" | asked |
| `affected-tests.sh` base | — | inferred — justification: CTO ruling R9; without it this feature makes a false "no tests affected" routine in users' repositories |

### Split Assessment

- Subsystems touched: 2 — `plugins/soleur`, `scripts`
- Planned files: 8 | Estimated changed lines: 400, most of it the new suite
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

<!-- no-test-scenarios: the change has no browser or API flow; `push-after-commit.test.sh` and a dry run of the instruction in a throwaway repository cover it -->

## Acceptance Criteria

- [x] AC1: `bash plugins/soleur/test/push-after-commit.test.sh` passes, and every mutation and must-pass case of Guards 1 and 2 is covered by at least one row.
- [x] AC2: `bash plugins/soleur/scripts/affected-tests.test.sh` passes with the Guard 3 rows.
- [x] AC3: every mutation in the three tables was applied once on a copy and turned its suite red; the PR body says so in one sentence.
- [x] AC4: `wc -c < plugins/soleur/skills/work/SKILL.md` is at most 359,176 (today's size), and `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"` passes.
- [x] AC5: `git diff origin/main...HEAD -- plugins/soleur/skills/work/SKILL.md` has hunks only in "Incremental Commits", "Phase 4 Entry-Guard" and, since the review, two wordings that told the builder to rebase or reset commits that are now published (Phase 0.5 item 6 and the Push Protection note).
- [x] AC6: `work` itself uses the new step in this PR: after a commit on this branch, `git ls-remote origin refs/heads/feat-one-shot-14799-push-each-commit` shows the SHA that the `[work-push] pushed` line printed.
- [x] AC7: the PR body says `Ref #14799` with no closing keyword, and carries the "For the owner, in plain words" paragraph.
- [ ] AC8: the affected gate passes, and CI's required `test` check passes on the pushed head.

## Domain Review

**Domains relevant:** engineering

Security review at deepen-plan, 2026-12-28: 7 findings, all applied; the CTO confirmed the three that change a ruling (R2a, R3a, R8a) and corrected details in each.

Plan review, 2026-12-28: architecture (10 findings, all applied) and simplicity (7 findings, 5 applied; the two wording trims that the CTO's rulings keep were not).

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings R1 to R10 of 2026-12-28, with refinements R2a, R3a, R4a and R8a. Seven defaults kept with changes, one replaced (R3), one item added (R9). Dissent recorded: if R9 is refused, do not ship the per-commit push to users' repositories.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty or omits the threshold fails `deepen-plan` Phase 4.6.
- The queue was 110 runs deep when this was measured. If queue wait clearly rises after merge, the CTO's fallback is at most one push per 10 minutes.
- The merge advice discards the remote side's content by design. That is why it needs a `commit` entry in the reflog, and why it is wrong after removing a secret.
