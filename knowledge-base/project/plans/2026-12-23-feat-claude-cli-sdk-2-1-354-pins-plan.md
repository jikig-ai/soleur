---
title: "feat(deps): move the Claude Code CLI to 2.1.354 and the Agent SDK to 0.3.354"
date: 2026-12-23
slug: feat-claude-cli-sdk-2-1-354-pins
branch: feat-one-shot-claude-cli-sdk-2-1-354-pins
issue: 14551
type: feature
lane: cross-domain
priority: p1-high
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

## Enhancement Summary

**Deepened on:** 2026-12-23, after plan review. The parent plan was already deep, so this pass used three targeted checks (security, observability, claims against the tree) instead of every available agent.

1. The capture beside a real API key no longer relies on the recorder alone.
2. The alert email is true whether the gate is armed or not.
3. The checks after merge are commands that were run once today and returned both hosts.
4. The lockfile proof adds signatures, and the image's second CLI install is tied to the lockfile copy.

## Overview

Second of three steps in #14551 (`Ref #14551`, never `Closes`). The two runtime pins move to the first release that knows the 5.6 model ids, together with guards that can still read the new binaries. Model ids stay on 5.5. The id swap, effort, the new stop reason and the comparison are PR 2.

This plan re-uses the measurements and rulings of the first plan, called "the parent plan" here: `knowledge-base/project/plans/archive/20261222-221819-2026-12-22-feat-claude-opus-5-6-sonnet-5-6-models-plan.md`. Rulings F1 to F10 and G1 to G8 stand. The new ones, H1 to H8 and J1 to J9, are in `knowledge-base/project/specs/feat-one-shot-claude-cli-sdk-2-1-354-pins/decision-challenges.md`. The branch has no spec, so `lane` defaults to cross-domain.

**Two things decide the merge date:**

1. **Task 1b.1 comes first.** This PR does not merge until it is finished. (Finished on 2026-12-24.)
2. **The earliest merge is after 2026-12-24 18:19:03 UTC, even with the operator's waiver.** The waiver covers the lockfiles. A required test also needs a re-measurement of 0.3.354 by a script that enforces the same 3-day floor itself (H8). The parent plan missed this. Everything else can be finished before then.

## Research Insights

### What was checked on 2026-12-23

| Claim | Result |
|---|---|
| The pins resolve only with the override | Yes. In scratch copies, the floor gives `ETARGET` in both directories; `--min-release-age=0` succeeds. |
| The override moves nothing else | Yes. 18 entries change in `apps/web-platform`, 9 in pen-cli, all Claude packages. All 27 integrity values equal `npm view … dist.integrity`. |
| CI accepts the new lockfiles with the floor on | Yes (CTO agent): CI's own regeneration command gives byte-identical files in both directories. |
| Publish times | CLI 2.1.354: 2026-12-21 18:16:34 UTC, its last platform package 18:30:00. SDK 0.3.354: 2026-12-21 18:19:03 UTC. |
| An admin file overlaid in a private namespace works | Yes, on 0.3.321 (CTO agent). With our shim, nested namespaces were refused and 0 process directories were visible; with `/usr/bin/bwrap`, they were allowed and 767 were visible. |
| Both packages ship one binary | Yes: `claude` has sha256 `90de4f32…` in both. A probe runs once per distinct hash. |
| The new binary is unreadable as text | Mostly. Model rows, the alias table, the builder anchor and `"--tmpfs"` occur 0 times. Still readable: `Bun v1.5.0`, all 21 `apply-seccomp:` strings, and the three helper-selection log lines (once each, twice before). |
| The first step (PR #14533) is live | Yes: v0.475.0, both hosts `verdict=pass` with `evidence=in_sandbox` (2026-12-23 02:14 and 02:15 UTC). |
| Issue states | #14551, #10548, #12589, #12906, #9250 open. #12514 and #14563 closed. No other PR names #14551. |

### Corrections to the parent plan

| Parent plan | Current tree | Response |
|---|---|---|
| Lists the network-cache files, but not that a re-measurement is owed | `sandbox-network-access-runtime.test.ts` requires the installed SDK to equal `MEASURED_BASELINE`. `MOVE_RULE` allows that value to move only with a verdict from `remeasure-sdk-sandbox-network-cache.sh` and an ADR-278 addendum. The script refuses versions younger than 3 days. | 1b.8b and the merge date above |
| "Seven `PATH`-shim harnesses" that need a dispatcher | More files start the real SDK, and every shimmed one ends in the same shim | Fixed wrapper and a census (J1) |
| Delete the scanners | The Bun floor, the `apply-seccomp` census and the helper-selection lines still work | Kept (H6) |
| 1b.9 blocks the canary in this PR | The restarted soak cannot complete before 2026-12-26 02:14 UTC, and the operator kept that condition | Gate ships disarmed (H1) |
| Revert the pin and keep the rest | The repository squash-merges, and later commits move values tied to the pin | Revert the whole squash commit (J6) |
| Note 7 of 1b.11 names `masked_dir_precreate_failed` | The wrong sentence is above `shim_not_enforced` in `issue-alerts.tf` | Fix it there |

### Learnings applied

- `2026-11-10-the-bump-risk-was-in-the-changelog-not-the-argv-census.md`: read the changelog line by line and measure each hit with the production option shape.
- `2026-10-11-a-mocked-sdk-could-not-see-the-permission-callback-never-ran.md`: count approvals with the real binary; a run in which Bash never started is "not measured", not a pass.
- `2026-10-29-the-cli-dropped-my-credential-…`: re-derive the dropped-credential table on every SDK bump (`agent-auth-cli-contract.test.ts`).
- `2026-07-03-faithful-canary-capture-must-run-in-the-deploy-base-image.md`: capture the argv fixture in the image, never on the runner.
- `2026-06-04-cron-silence-was-bwrap-userns-drift-not-turn-budget.md`: a gate that had only met a mock once rolled back every deploy. This is why the gate ships disarmed and logs first.
- `2026-05-22-npm-version-pin-required-for-lockfile-sync-gate.md`: regenerate with npm 11.
- The 2026-07-01 `bun.lock` learning no longer applies: the repository has no `bun.lock` (ADR-191).

### Property List

1. Both pinned runtimes know every model id we send.
2. Every sandboxed agent command still goes through the hardened shim on the new pin, and a test or probe that could not see it says so and fails.
3. No user gets a new approval prompt or loses a safeguard without that being measured.
4. The override of the release-age floor reaches only the Claude packages.

### Cut List

- A committed lockfile-diff check: the required `lockfile-sync` step already regenerates every lockfile with the floor on (H4).
- A self-arming gate: a failure zeroes the ledger it would read, so it would disarm itself (H1).
- A standalone model probe and a network namespace for it: the existing stub covers them (G4).
- A dispatcher with a selectable target, a miss log and an exception list: every harness has the same target (J1).
- A recorder in the network-cache harness: in-sandbox evidence alone separates the two cases (J2).
- A separate gate log row: the smoke row already carries verdict and reason (J5).
- A hand-made rollback branch: it would be a third combination to test (J6).
- An override in the re-measure script: it would waive the floor a second time, which the operator did not do (H8).
- A new issue for arming the gate: #10548 tracks it (H7).

## Open Code-Review Overlap

113 open code-review issues were searched for the planned files. All matches are acknowledged and stay open, because each is a different concern: #14367 (`ci-deploy.sh`, curl CA directory), #3243 and #3242 (`cc-dispatcher.ts` structure and an event field), #3454 (`agent-runner.ts`, PDF tool), #11825 (`issue-alerts.tf` parser), #14366 and #12784 (other alerts in `betterstack-logs-alerts.tf`), #8881 and #2965 (`ci.yml` sharding and docs CSS).

## User-Brand Impact

**If this lands broken, the user experiences:** a Command Center chat whose Bash calls fail, or more approval cards. An unanswered card times out after 5 minutes.

**If this leaks, the user's data is exposed via:** a sandboxed command in another tenant's session reading this user's `/proc/<pid>/environ`, including API keys, because the shim was skipped. Server secrets run under the same uid and are in scope of the same read. Whether that read works without the shim is not measured; the conservative reading is that it does.

**Founder's own key:** the new pin compacts long sessions earlier, at about 367K tokens instead of 967K (measured 2026-12-23, `pr-evidence.md`). Returning to a long chat after the cache expired writes the whole context again: at most about $0.95 on Sonnet 5.5 and $1.90 on Opus 5.5, down from about $2.45 and $4.90. Session caps stay at $2 and $5.

**Longer chats:** the assistant also works from a summary earlier, so details from the start of a long chat are lost sooner. Accepted; the transcript stays complete.

**Feature branches and unsaved files:** git can commit only in a worktree that the session entered. A missed step means a refused commit, or work on the branch `worktree-<name>`. Tests: `worktree-enter-sandbox.test.ts` and `worktree-manager-readonly-admin.test.sh`; the script carries such commits over or refuses, also when they were pushed under another name. A branch name with a slash or with more than 64 characters is refused with a hint. Finished worktrees stay on the hosted disk, because nothing in the session can remove them; reclaiming them is a follow-up.

**Scheduled jobs:** a job whose flags name no model now stops with an error before it starts, instead of running on the CLI's default model. All 18 jobs name one; `model-tiers.test.ts` (G1-h) fails for a new one that does not.

**Saved chats:** a deploy or a rollback must not lose the history. Measured for a plain chat and for one that entered a worktree (`pr-evidence.md`).

**Pause message:** a browser tab loaded before web-v0.475.0 shows no text when sessions are paused. Accepted; a reload fixes it.

**Aliases move:** workflow steps with the tier `standard` or `strong`, the `opus` fallback for advisor calls, and a run-time choice of `opus` reach 5.6 with this PR. A subagent started with `sonnet` in a Sonnet 5.5 session stays on 5.5 (measured). No plugin agent names either alias. Token prices are the same; Sonnet 5.6 may cost about 10% more per task.

**Accepted window:** from this deploy until the gate is armed under #10548, a bypassed shim pages by email but does not stop the deploy. The runtime synthetic pages within 15 minutes, sessions continue until someone acts, and nothing bounds that time. New sessions can be paused with `new-sessions-paused`. The merge therefore needs an attended window ("Operator Holds"). Two controls reduce the risk before it: the docker suite must pass on the new pin with in-sandbox evidence, and its "file removed" control must report the bypass.

**Brand-survival threshold:** single-user incident

`soleur:engineering:review:user-impact-reviewer` runs at review.

## Operator Holds

- Hold: Operator-authorizes: merge PR #14582 at a time when the owner can read email and use a terminal for the next 4 hours

A first hold, for task 1b.1, was removed on 2026-12-24 when that task was finished. The remaining one is the CPO's condition: both bypass alerts are email only, only the owner can pause sessions, and the gate is disarmed on this deploy. Without that confirmation the merge waits. Do not enable auto-merge while it stands. `hold-gate-eval.sh` reports it as standing but exits 3, which does not stop `soleur:ship` by itself, so the check by hand at the draft exit is what enforces them.

## Implementation Phases

Paths are under `apps/web-platform/` unless noted. Write the failing test before each change.

**Rules for every probe:** a throwaway container or namespace, no external network, a dummy key, uid 1000, `HOME` on a tmpfs, no repository mount, no docker socket, never a credentialed shell. Unpack packages outside the repository in their own directory. Run the old pin as the control. Independent arms run in parallel, at most four heavy ones at a time; check `uptime` and free memory first (the workstation was at load 37 with 1 GB free on 2026-12-23). A measuring script should take about a minute and prints one bounded verdict line per arm.

**Evidence file.** Everything this plan sends to the PR body is first written to `knowledge-base/project/specs/feat-one-shot-claude-cli-sdk-2-1-354-pins/pr-evidence.md`, one heading per record. `soleur:ship` rewrites the PR body, so it folds this file in, and the last pre-merge check reads the live body.

### Order and ownership

Files are listed per group under "Files to Edit". Each has one owner, so groups B to F can run at the same time.

| Group | Tasks | Starts | Done when |
|---|---|---|---|
| A | 1b.1 | first | the new pin has a valid "no" |
| Stub commit | request bodies and token usage in the stub | after A | `model-tiers` and the current model guard are green |
| B | 1b.3 first, then 1b.2 and 1b.4 | after the stub commit | every record is in the evidence file |
| C | 1b.5 | after the stub commit | the old-pin CI run is green |
| D | 1b.6 | after the stub commit | the old-pin CI run is green |
| E | 1b.9, runbook and alert notes of 1b.11 | after A | the old-pin CI run is green |
| F | 1b.10, other notes of 1b.11 | after A | the old-pin CI run is green |
| G | 1b.7 | after that run | the pins are installed |
| H | 1b.8 | after G; 1b.8b after 2026-12-24 18:19:03 UTC | the pull request's required checks are green |

- **Old-pin CI run (J3).** A draft pull request skips the `test-webplat` job, and a skipped suite is not green. After B to F, push and run `gh workflow run ci.yml --ref feat-one-shot-claude-cli-sdk-2-1-354-pins`. Record the run's URL and commit. G starts only when it is green. Also dispatch `main-health-monitor.yml` once with `dry_run=true`: nothing else exercises its change before merge.
- **Cut line (J7).** That commit is also where the PR could be cut if the pins get stuck.
- **Between G and H** the branch is expected to be red: H moves the values that are tied to the installed version.
- **D keeps every export of `vendored-bwrap-tail.ts` that C's test imports.** It deletes only the builder-tail extraction, the mount-table readers and the bridge readers; the comparators for a captured tail stay.

### Group A

**1b.1 Settings precedence (blocking, H2).** Does any settings source other than our admin file apply in our sessions?

- The lead runs it, described as what it is: a configuration-precedence regression test of our own deployment. If the tooling refuses, stop. Do not reword the request, and do not hand it to another agent to get past a refusal.
- Use harmless marker settings only. Never redirect the sandbox binary and never add a hook.
- Intercept the API host offline with a test certificate. A custom base URL gives a false "safe", so it is not allowed in a production arm. The test certificate and the host mapping are the only differences from the production environment.
- Take three separate readings per arm: requested, delivered, applied. "Applied" comes from the running session's own settings report.

| Arm | Setup | Must show |
|---|---|---|
| Production | exact production environment and options, once per credential type | the answer |
| Second session | same home directory, after the first | nothing left behind applies |
| Local sources | marker in the user, project and local files and in the SDK option | our file wins |
| Positive control | same harness, under conditions where the vendor documents that another source applies | requested, delivered and applied |
| Baseline | nothing else offered | our file is the source in effect |

A valid "no" needs the positive control to pass in the same run. A failed control, a timeout or an unexplained request makes the run void, not "no". Neither the deploy smoke nor the runtime synthetic can stand in for this test. Both pins run in parallel; only the new pin decides this merge.

| Old pin | New pin | Action |
|---|---|---|
| no | no | continue |
| yes | no | private advisory; fix production in its own change now; this PR continues in the same order (J9) |
| yes | yes | private advisory; fix production in its own change now; this PR is blocked |
| no or void | yes | private advisory; this PR is blocked |
| void | no | continue; finish the old-pin run the same day; a late "yes" follows the second row |
| any | void | fix the harness and repeat once; a second void leaves the task open, stop |
| any | tooling refused | the task stays open; stop and tell the operator |

- **What is public.** The public status is "open" until the new pin has a valid "no", then "finished". Yes, void and refused all read "open". This holds for the plan, `tasks.md`, `session-state.md`, `decision-challenges.md`, the evidence file, commit messages and trailers, branch names, issues, the PR title, body and comments, review and QA output, and learnings.
- **What is private.** Results, rulings that follow from them, changelog rows about settings sources, and any fix go to a private GitHub security advisory and its private fork. Raw output stays in the scratchpad. Every subagent brief for this task carries this rule.
- On an old-pin "yes", tell the operator at once in plain words. The CTO picks the control. A control that stops our sessions from using any other admin source also lifts the block, once it is tested directly and ships with a regression test.

### Stub commit

`test/helpers/anthropic-stub.ts` records method, path and body of each request, and takes the token usage to report as an option (it is hard-coded today). The regex in `model-tiers.test.ts` moves in the same commit.

### Group B

**1b.3 Selector (first in this group).** On 0.3.354, find the shim invocation that ran without `SOLEUR_BWRAP_SECCOMP_BPF`.

- Point the admin file at a recorder that logs argv, parent pid, the parent's command line and whether the variable is set, then runs the real shim. One Bash turn with the unix-deny selector on, one with it off, on both pins.
- Pass: the invocation is named by its exact argv, and it wraps no user command. If it wraps one, the PR is blocked until that is fixed, and the detail follows the publication rule of 1b.1.
- Also report whether any call uses `--args`. If 0.3.354 does, the capture in 1b.6 needs the extra work named there.
- If a user command ignores the admin file, stop group D and return to the CTO.

**1b.2 Changelog.** Read 2.1.322 to 2.1.354 in the CLI changelog (28 releases, about 3,900 lines) and 0.3.322 to 0.3.354 in the SDK changelog (365 lines).

- Four readers in parallel: 2.1.322 to 2.1.326, 2.1.327 to 2.1.333, 2.1.334 to 2.1.346, and 2.1.347 to 2.1.354 plus the SDK file. Each reads every line. The words *prompt, permission, callback, trust, skip, allow, sandbox, hook, credential, compact* mark what to report; 764 CLI lines match the first seven.
- Each reader reports lines read, hits and rows; hits must equal rows. A row is: line, does it reach us, measured result or one-line reason.
- Known hits to measure: 2.1.347 (read-only Bash with shell syntax asks the host), 2.1.341 (saved credential reads; another API key on resume), 2.1.334 (compaction), 2.1.333 and 2.1.337 (`--allowedTools` parsing), 2.1.349 and 2.1.352 (`PostToolUse` output), and invalid managed `sandbox` values that can now stop startup.

**1b.4 User-visible change.**

- **Cards.** Feed two command sets through the stub into the real SDK with `buildAgentQueryOptions` and the real permission callback, one session per pin, both pins in parallel. Count two numbers per command: `canUseTool` was called, and the callback opened a card. A session in which Bash never ran is "not measured".

| Command set | Blocks the merge when |
|---|---|
| Read-only: every such command in `safe-bash.test.ts` and `permission-callback-safe-bash.test.ts`, plus the shell-syntax shapes named in 2.1.347 | it opens a card on 0.3.354 and not on 0.3.321, unless it is safely allowlisted or the CPO accepts it |
| Must ask: the commands those tests expect not to be auto-approved, and the destroy cases of `scripts/dev-probe-destroy-ask.ts` | it asked or was denied on 0.3.321 and does not on 0.3.354; nobody can waive this one |

- **Compaction.** Let the stub report growing token usage and record the count at which each pin asks for a summary. State two bounds for Sonnet 5.5 and Opus 5.5 at the old and new thresholds: per warm turn (tokens × cache-read price) and per cold resume (tokens × cache-write price, with the cache lifetime read from the recorded requests).
  - If one cold resume on the default model uses more than half of the $2 session cap, the CPO decides before merge whether to keep the earlier compaction point. The CPO's estimate at 400K tokens is about $1.00 for Sonnet 5.5, so expect this question.

**1b.12 Worktrees in the hosted sandbox (added 2026-12-23, blocks the merge).** From CLI 2.1.323 the sandbox keeps `.git/worktrees` read-only: `git worktree add` always fails, and so do commits in a worktree that the session was not started in or did not enter. No `sandbox` or `additionalDirectories` setting restores `add`. The built-in `EnterWorktree` tool works. Design (CTO ruling W):

- **Detect the state, not the version.** `worktree-manager.sh create` and `feature` probe with a temporary directory under `<git-common-dir>/worktrees`. Writable: today's path, unchanged. Read-only error: take the lease, create the branch, print `SOLEUR_WORKTREE_ENTER_REQUIRED name=<n> branch=<b>` with the next steps, and exit with its own non-zero code. Names that the tool rejects, or that hold a slash, are refused in this mode.
- **`adopt <branch>`**, run after `EnterWorktree({name})`: switches to the branch, then runs the existing identity, environment, dependency and spec-directory steps. It refuses outside a linked worktree.
- **Existing worktrees** come from `git worktree list`; in this mode the marker carries `path=`. The shell must stand at the workspace root first: the tool refuses a path that is the current directory (measured).
- **`cleanup-merged` and each remove path** skip with a marker before the first write in this mode. `.claude/worktrees/` is ignored through `.git/info/exclude`.
- **Permissions.** One validator allows `EnterWorktree({path})` only for a registered worktree whose real path is under the workspace's `.worktrees/` or `.claude/worktrees/`. `ExitWorktree` is allowed with `keep` and denied with `remove`. It runs in `permission-callback.ts` and as a deny-only `PreToolUse` hook, because the `{name}` form never reaches the callback. Support sessions get neither tool.
- **Resume hint.** When Bash output shows a read-only error under `.git/worktrees/<x>/`, a hook adds the instruction to enter that worktree.
- **Telemetry, skills, record.** The markers join `git-lock-marker-telemetry.ts`; `one-shot`, `work`, `brainstorm`, `fix-issue` and `git-worktree` use the printed path; ADR-099 gets an addendum.
- **Acceptance test** (real CLI, production options, real sandbox, stub API, both pins): create, enter, adopt, commit and push land on the feature branch and leave `main` untouched; a subagent commits there; an isolated subagent still works; two sessions use two worktrees; a new session resumes an old worktree with unsaved work; `cleanup-merged` leaves files intact; a path outside the workspace, a symlink escape, `remove` and a support session are denied; the old pin creates as today; a worktree made on the new pin takes commits on the old one.
- May follow in one issue: reclaiming finished worktrees on hosted workspaces. Removal already fails on 2.1.321.

**1b.13 Defaults that move with the pin (added 2026-12-23).**

- `CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS=20` for hosted sessions (`AGENT_ENV_OVERRIDES`) and crons (`spawnClaudeEval`): the CLI default goes from 20 to 32 (4 GB or less) or 64. A test with the real CLI shows at most 20 running.
- `oneshot-f2-defer-gate-review.ts` and `oneshot-recheck-4217-calibration.ts` spread `AUDIT_CLI_ARGS`, and a test requires a model in every `CLAUDE_CODE_FLAGS` array: they started the CLI without a model, whose default moves to Opus 5.6.
- Hook heartbeats (`tool_progress` named after a hook) are forwarded as they are. One test per forward, and the comment in `soleur-go-runner.ts` is corrected.

### Group C

**1b.5 Model guards (G4, H6).**

- Rewrite Guards 4 to 6 in `claude-cli-pin-knows-models.test.ts`: start the pinned binary against the stub, then read `model`, `max_tokens` and the effort from the first `POST /v1/messages` body that has `tools` and `max_tokens` above 1. No such body is a failure.
  - Use an asynchronous spawn with an explicit test timeout. Today's `runCli` is synchronous and would block the stub, which runs in the same process. `runCli` stays for the `--version` rows.
  - Put the comparison in a pure function over rows of package, requested id and body, so the mutation matrix runs on synthetic bodies.
  - Ids come from the existing harvest plus every alias target. Reviewed literals carry each alias target and each default effort, including both 5.6 targets next to their 5.5 values.
  - Resolve and hash both packages first and name both. Probe once per distinct hash. A missing package fails.
  - The audit crons' arguments are probed too and must send effort `high`. This replaces the capability check in the row.
  - At most four processes at a time. Record the suite's run time; keep it near a minute.
- Keep Guard 1 (Bun floor), the pin agreement, the lock tree and the skew checks. In the same commit, delete the row and alias scanners, the text-scan rows of Guards 2 and 3, and the parity test for the `[2b]` grep.
- `[2b]` in `audit-models.sh` prints "not measured here" and names the test. Update `model-launch-review.test.ts` and the two passages in `SKILL.md` that tell readers to grep the binary for a row.

### Group D

**1b.6 Harnesses and capture (G5, H6, J1 to J4).**

- **Wrapper.** `test/helpers/bwrap-test-wrapper.sh`, root-owned and off `PATH`, always runs the checkout's `infra/bwrap-shim/bwrap`. A CI-only `/etc/claude-code/managed-settings.json` names the wrapper, never `/usr/local/bin/bwrap`.
  - The installer writes in the repository's filter path as the default for `SOLEUR_BWRAP_SECCOMP_BPF`, because `/app/infra/…` does not exist on a runner. `ci.yml` (`test-webplat`) and `main-health-monitor.yml` both call it.
  - `SOLEUR_TEST_BWRAP_LOG` names a directory; each call writes its own file with the argv and whether the filter variable was set. `--setenv` entries keep the name only. The directory is 0700, is deleted after the suite and is never uploaded; a failed assertion prints counts, not argv. The same rule holds for 1b.3's recorder and the evidence file.
  - Each harness must find a record that contains its own scripted command. A log that is only non-empty proves nothing: a bare `--version` call fills it.
- **Local runner.** Never install the wrapper on a developer machine: the admin file would redirect that person's own Claude Code. A small script starts the suites in a private namespace (`unshare -rm`, a read-only overlay on `/etc`, then the caller's uid) with files from the same installer. The network-cache harness uses the same overlay. 1b.3 runs at the same time as this group, so it builds its own. Without wrapper or runner, the suites skip with a printed reason, and throw under `C4_BWRAP_REQUIRED=1`.
- **Harnesses.** Move every real-SDK site:

| Site | Change |
|---|---|
| `sandbox-proc-mask-runtime`, `agent-sandbox-credential-deny-behavioural`, `sandbox-wrapped-command-runtime` | wrapper and record assertion |
| Two-tenant test in `sandbox-wrapped-command-runtime` | one log directory per session through `tenantEnv`; assert each |
| `sandbox-credential-deny-runtime`, control arm | one closed switch, `SOLEUR_TEST_BWRAP_UNSHIMMED=1`, runs `/usr/bin/bwrap` and is logged as such; a test pins that only this file sets it, workflows included |
| `sandbox-credential-deny-argv` | wrapper, then shim, then `SOLEUR_BWRAP_REAL` set to a recorder that exits 0 |
| `broker-mechanism-spike` | add the log variable to its hand-built `childEnv` |
| `sandbox-isolation`, `query()` tiers | wrapper and record assertion, with the log helper imported dynamically inside these tiers, because this file ships in the image and runs there at deploy time; the PR body says these tiers need an API key and do not run in CI |
| `sandbox-canary.mjs` and the plugin-root probe, which run beside a real key | the container's own admin file names the recorder directly, with every path written in, never taken from the environment |
| `test/infra/egress-chain/sdk-sandbox-driver.mts`, `test/canusertool-caching.test.ts`, `scripts/dev-probe-destroy-ask.ts`, `scripts/dev-probe-approval-gate.ts`, `scripts/spike/cache-control-forwarding.ts` | unshimmed today, unchanged; listed as such in the census |

- **Census.** A test lists every file under `test/` and `scripts/` that imports the SDK's real `query`, `doCapture` or the network-cache harness, each marked "wrapper", "own admin file" or "unshimmed, with reason". An unlisted file fails.
- **Plugin-root probe.** "No sandbox spawn captured" becomes a failure instead of an infra skip whenever the model did issue a Bash call.
- **Capture (J4).** Record every invocation in a new file, `infra/sandbox-captured-calls.json`: the vendor argv and the argv the shim passes on, with and without web access. `infra/sandbox-canary-argv.json` and its schema stay as they are, because production replays it.
  - The recorder runs the production shim with `SOLEUR_BWRAP_REAL` set to a second recorder that exits 0, so no command runs. `doCapture` gets an `allowWebEgress` parameter and no longer stops at the first call.
  - **Beside a real key, the recorder must not be the only barrier.** Today both harnesses auto-allow Bash and approve any input, and a real `bwrap` is installed in the container. In `sandbox-canary.mjs` and the plugin-root probe: set `tools: ["Bash"]`, drop `allowedTools`, and let `canUseTool` allow only the exact scripted command. Before any model turn, remove `/usr/bin/bwrap` from the container, check that it is gone, and compare the admin file byte for byte. The first recorder exits non-zero unless the second is an absolute, executable path; the shim's default would be the real `bwrap`.
  - The in-image shell scripts write the admin file. `sandbox-canary.mjs` ships in the production image, so it only reads and compares that file.
  - Any `--args` fails the capture. The old pin uses none, and a refusal cannot miss a mount. If 1b.3 sees one on 0.3.354, save each payload and re-emit it on a new descriptor instead.
  - The new file stores the command tail only as ordered markers (bridge 3128, bridge 1080, user command), never as text. The existing secret scrub and path normalisation apply, and the scrub also rejects any URL with user information and any non-empty value of a dropped `--setenv`.
  `--verify` compares it too, and its path joins both trigger lists: the step condition in `ci.yml` and the pattern in `scripts/sdk-bump-sandbox-gate.sh`. In only one of them, an edit to this file alone would be skipped.
  - D captures it on 0.3.321; H captures both files again on 0.3.354.
- **Scanners.** Delete each one in the same commit as its replacement:

| Deleted scanner | Replacement, from captured calls |
|---|---|
| Builder tail and capability segment | already covered by the live-tail rows in `sandbox-proc-mask-runtime.test.ts` |
| Mount table | the complete mount set of the argv, with and without web access |
| Bridge structure | both socat bridges start before the user command, and `--unshare-net` comes before the bridge binds |

- **Kept.** The `apply-seccomp` census and the helper-selection log lines stay. The setting path must occur at least once; drop only the property-key anchor.
- **Accepted loss.** State it in the PR body: a static scan saw paths that no test runs, a capture sees only the shapes we run.
- **Network-cache harness (J2).** `netns-egress-harness.mts` supplies an admin file inside its own mount namespace that names the production shim. Remove the shim from `PATH`. The re-measure script itself does not change.
  - Fill the overlay's upper directory under `spec.scratch` and mount it before the three existing `/etc` binds; an overlay mounted later hides the `/etc/hosts` mapping. Step 0 fails unless `/etc/hosts` and the admin file both read back as written.
  - Every command in every arm prints the in-sandbox evidence line. A new classifier precondition `shim-ran` needs it on both sides; missing evidence is INCONCLUSIVE. Each side has a control that names `/usr/bin/bwrap` and must fail it.
  - Rehearse the whole script on 0.3.353 from a separate clean worktree at D's commit, because the script aborts when `package.json`, the lockfile or the installed SDK changes under it, and records `scriptDirty` for other edits. That version is past the floor and also ignores `PATH`. The rehearsal is an early warning, not the required record.

### Group E

**1b.9 Gate, disarmed (H1, H7, J5).** In `infra/ci-deploy.sh`:

- Add `readonly SDK_BASH_GATE_ARMED=0`. Decide from the in-memory verdict and reason, never from the ledger. Match only `sdk_bash_smoke_failed` with a reason that starts with `shim_bypassed`.
- Keep the existing call line. Set the global to 0 before the aliased-ledger early return, compute it in the function before the page is sent, and read it on a new line after the call. The source pins on the call line stay valid.
- When armed: `CANARY_HEALTHY=false` and `CANARY_FAIL_REASON=canary_shim_bypassed`. The existing rollback branch keeps the old container.
- Log `gate_armed=<0|1> would_block=<0|1>` on the existing `SDK_BASH_SMOKE` row, between `coverage=` and `image_tag=`. An aliased ledger, or a smoke skipped because the canary already failed, writes no row.
- `sandbox_canary_sentry_event` gets an optional fifth argument for the outcome wording; its default is today's text, which the other two callers and test CWI-5 rely on. Apply it to the journald line too.
- The email is a fixed text in `betterstack-logs-alerts.tf` (`incident_cause` of `faithful_canary_sandbox_broken`) and says the deploy was not rolled back. Reword it, and the failure text of the #10548 script, so that both are true in either state: "`gate_armed=0` on the `SDK_BASH_SMOKE` row: this build went to production. `gate_armed=1 would_block=1`: the deploy was blocked and the old container still serves." Arming then stays a one-line change (J5).
- Do not change the ledger stamp `sdk-bash-smoke-shim`: that would restart the soak.
- Tests: armed and disarmed for each verdict class, a bypass with a failed ledger write, and an aliased ledger. Add the new reason, marked "only when armed", to `plugins/soleur/skills/postmerge/references/deploy-status-debugging.md`.
- Extend `infra/sandbox-hardening-contract.sh`: the gate constant exists, the smoke row carries `would_block=`, and neither the wrapper's file names nor `SOLEUR_TEST_BWRAP_` occur in the `Dockerfile`, `.dockerignore`, `server/` or `infra/` (except in this check). Show that it fails before the change.
- Correct the sentence in ADR-079 that says blocking "comes with the pin bump".
- Edit the body of #10548 and the completion text of `scripts/followthroughs/sdk-bash-smoke-verdict-10548.sh`: step 1 arms `shim_bypassed` only; step 2 promotes every failure, with the memory evidence the issue already asks for, and only then removes the alert. Keep the follow-through directive line byte-identical.

**Arming conditions (follow-up PR, `Ref #10548`).** The soak is complete on both hosts; each host has a pass with evidence on 0.3.354 and `gate_armed=0 would_block=0`; no `shim_bypassed` since the stamp changed. web-2's soak is read from `.peers["<ip>"].sdk_bash_smoke`; a missing or error slot is not a pass, and the follow-through script reads web-1 only, so its text must say so. Arming is proven only by a `gate_armed=1` row from each host.

**1b.11, runbook and alert notes.** In `knowledge-base/engineering/operations/runbooks/canary-probe-set.md`:

- Step 2: add "or the first deploy with a `SANDBOX_CANARY_FAIL` row".
- Step 3: say how a failed release shows itself (no new `container=` row, for up to about 140 minutes; the workflow emails). A `gh run` command must name its arm.
- Step 4: ask for the same `selector=` as the failing row. `.sandbox_canary.verdict` is web-1's; other hosts are under `.peers["<ip>"]`, and `checked_at` must be from that deploy.
- "Which case?": at 5,000 rows the oldest are missing, so filter by `container=`.
- "Sentry rule `shim-not-enforced`": a failed deploy means this host's `exit_code`; on a host that never had a deploy, a `boot` row after `refusal` rows is a restart.
- "Rollback for a bypassed shim": update the quoted pause text (1b.10), and revert the squash commit of this PR, with its own `sdk-bump-verified:` line. After PR 2 merges, revert PR 2 first, because the old pin does not know the 5.6 ids.
- Here and in `betterstack-log-query.md`, text that calls the smoke non-blocking stays true until arming. Say that the gate exists, disarmed.
- In `betterstack-logs-alerts.tf`, "WHAT IT DETECTS": `shim_bypassed` means a call ran without isolation.

### Group F

**1b.10 Pause code and pause text.** Add `errorCode: "agent_sessions_paused"` to the two refusal frames, at the comments that say it is not sent yet, in `server/agent-runner.ts` and `server/cc-dispatcher.ts`. Remove the stale note in `lib/types.ts`. Do not touch the `new-sessions-paused` frames. Update the exact-frame assertions in `agent-auth-friendly-error-wire-legacy.test.ts` and `cc-dispatcher-repo-gate.test.ts`, and add one test that parses the frame through the client schema.

- State in the PR body that tabs opened before v0.475.0 drop this frame until they are reloaded.
- Change `QUIET_WINDOW_MESSAGE` in `server/quiet-window.ts` to "Soleur is not starting new sessions right now. Your existing work is safe, but this message was not sent. Please try again later." The current text promises "a few minutes", and a rollback takes longer (CPO condition). The tests import the constant.

**1b.11, other notes.**

- `infra/web-bash-synthetic.test.sh`: assert `container=` on the `shim bypassed` row.
- `infra/sentry/issue-alerts.tf`: the comment above `shim_not_enforced` says every session is refused, then that `shim_binary` refuses none. Keep the second.
- `plugins/soleur/lib/heartbeat-manifest.ts`: the pass is two Bash calls, not one.
- Archived parent plan and `session-state.md`: a dated note that the "Accepted window" also has a "redeploy `main`" case, and that the comparison spend was approved on 2026-12-22 (#14563). Correct the plan path in the archived `tasks.md`.

### Group G

**1b.7 Pins, one commit.** Only after 1b.1 is finished and the old-pin CI run is green.

1. Set 2.1.354 and 0.3.354 in `package.json`, the `Dockerfile` (`npm install -g`), `.github/workflows/scheduled-marketplace-drift.yml` (`CLI_VERSION`) and the pen-cli `package.json`.
2. Regenerate both lockfiles, following `plugins/soleur/skills/model-launch-review/SKILL.md`: `npx --yes npm@11.21.1 install --package-lock-only --min-release-age=0` in each directory (the npm version `ci.yml` pins). Never delete a lockfile first: every dependency would then resolve without the floor. After 2026-12-24 18:30:01 UTC, when the last CLI platform package passes the floor, leave the override out. No `.npmrc` changes.
3. Prove it in the evidence file: the list of changed packages (expected 18 and 9, all Claude), publish times, each integrity against `npm view <pkg>@<version> dist.integrity`, every `resolved` host is `registry.npmjs.org`, `hasInstallScript` and dependency fields compared with the old entries, and CI's own regeneration with the floor on, which must change nothing. Any other package in the diff stops the task.
4. Move the version-bound literals: alias targets (opus and sonnet to 5.6), the 5.6 ids in the probed set, `claude-pin-lockstep`, `adhoc-npm-install-pin-table`, and the measured versions in the remaining scanners.
5. Go through `git grep -nE '2\.1\.321|0\.3\.321' -- ':!knowledge-base/project'`. Live pins and current statements move, including `plugin-delivery-recovery.md`, `betterstack-log-query.md`, `canary-probe-set.md` and ADR-053. Dated measurements stay, marked as history where they read as current. `claude-cli-fable-bump-12514.sh` keeps its floor: its tracker is closed.
6. Install in both directories before group H, so results come from the installed packages: `npm ci --ignore-scripts`, then `npm audit signatures`, then `npm rebuild @anthropic-ai/claude-code`. An invalid signature on a Claude package stops the task. Integrity against `npm view` alone only compares the registry with itself. Record whether signatures and attestations exist, and which platform packages were not installed and so not verified.
7. The image installs the CLI a second time, globally and without a lockfile. After `RUN npm ci --omit=dev`, add a build step that fails unless the global `claude` and `/app/node_modules/.bin/claude` have the same sha256, and a test that pins the step.

### Group H

**1b.8a Re-measure on the installed packages.** Independent, run in parallel within the limit:

| Check | Pass |
|---|---|
| Sandbox suites with `C4_BWRAP_REQUIRED=1`, in the local runner and in a dispatched `ci.yml` run | green, none skipped; in the first dispatched run only the network-cache baseline and the SDK-bump gate (its trailer comes in 1b.8c) may be red |
| `infra/sandbox-masked-proc-docker.test.sh`, read from `infra-validation.yml` | green; "file removed" reports `shim_bypassed` |
| Argv fixture and captured-calls file, re-captured in the image (`SANDBOX_CANARY_MODE=capture`) | diff reviewed line by line |
| Cron hook denial probe, admin file present, both pins | the command is in `permission_denials[]` on both |
| Cron-spawn-isolation Phase 0 probe | same result as the record; then move the literal |
| `broker-mechanism-spike.test.ts` | move its version literal first, because the test compares it with the installed SDK; then green; ADR-311 addendum |
| `agent-auth-cli-contract.test.ts` | dropped-credential table unchanged, no arm skipped |
| One sandboxed Bash turn, then host git on that workspace | host git works (#13347) |
| `fable` alias, one authenticated turn (the offline result comes from 1b.5) | `claude-fable-5-2` |
| `engine-contract-probe.sh` (pen-cli) | green, or the quota limit named as on 2026-11-10 |
| Plugin hooks module check (`plugin-pretooluse-hooks-web-parity`) | the trust boundary holds on 0.3.354 |
| A session written by 0.3.354 is resumed on 0.3.321 | it resumes; otherwise return to the CTO, because every rollback meets this |

**Waiting for 1b.8b.** When 1b.8a is done and pushed before the time below, write to `session-state.md`: the commit, "waiting for 1b.8b", the time and the command. End the run as blocked until that time and leave the PR a draft. On resume, merge `origin/main`, repeat 1b.8a if a lockfile or sandbox file changed, then continue.

**1b.8b Network cache (after 2026-12-24 18:19:03 UTC).** Run in the background, from a clean tree:

```bash
mkdir -p /var/tmp/remeasure-sdk-0.3.354 && bash apps/web-platform/scripts/remeasure-sdk-sandbox-network-cache.sh 0.3.354 \
  --out /var/tmp/remeasure-sdk-0.3.354/verdict.json --markdown /var/tmp/remeasure-sdk-0.3.354
```

| Verdict | Action |
|---|---|
| `CACHES` | continue below |
| `RE-ASKS-AFTER-TEARDOWN`, `MIXED` | this PR cannot merge; `MOVE_RULE` sends the case to #12906 |
| `INCONCLUSIVE` | keep the record and run once more; a second one blocks |
| `ERROR` | fix the cause and run again |
| `REFUSED` for the release age | wait for the printed time |
| `REFUSED` for another reason, or `LEAK` | stop; the detail goes to a private advisory |
| `UNVERIFIED` | blocked on this host; the CTO picks another |

On `CACHES`, and only after the run, because the script uses the old value as its control: move `MEASURED_BASELINE` (version, reading and integrity together) and the literal in `sandbox-network-cache-verdict.test.ts`, and add the ADR-278 addendum with its policy paragraph. Say there that adopting a new SDK re-arms gate B-2, which concerns the credential injector and does not block this PR.

**1b.8c Record.** Write the `sdk-bump-verified:` trailer in a commit message, not only in the PR body: the gate reads commits. Name the binary hash, both versions, the cron hook result and the `fable` result. Make the ADR amendments listed under "Architecture Decision", except ADR-079 (group E). Update the pinned pair in `plugins/soleur/AGENTS.md`.

**1b.8d Rollback, ready before merge (J6).** The rollback is a revert of the whole squash commit: its result is the tree `main` ran before. Prepare the revert's commit message with its own `sdk-bump-verified:` line, because the gate reads any version change as a bump. Rehearse in a scratch clone: the reverted tree equals the merge base and `scripts/sdk-bump-sandbox-gate.sh` passes.

### Merge and after

The merge needs an attended window: see "Operator Holds". Then, without SSH (all three commands were run on 2026-12-23 and returned both hosts):

1. After both hosts have deployed, check from a checkout of the merge commit that each host ran the merged script. The script and the image arrive through different workflows, so the first deploy can still run the old one. On `DRIFT(bs)`, or a smoke row without `gate_armed=`, redeploy `main` once.

   ```bash
   doppler run -p soleur -c prd_terraform -- bash scripts/check-deploy-script-parity.sh --bs-only --since 6h
   ```

2. Read the smoke rows of both hosts (`soleur-web-platform` is web-1, `soleur-web-2` is web-2):

   ```bash
   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 6h --grep 'SDK_BASH_SMOKE: verdict=' \
     | jq -r '.dt as $t | .raw | fromjson | select(.SYSLOG_IDENTIFIER=="ci-deploy") | "\($t) \(.host_name) \(.message)"'
   ```

3. Read the runtime rows the same way with `--grep 'SOLEUR_WEB_BASH_SYNTHETIC '` and `web-bash-synthetic` as the identifier. The deploy smoke always tests the unix-deny filter; only this row shows the filter live sessions use. If a host has no passing row on its new container within 60 minutes, start the rollback.
4. No row, or `smoke_infra_error`, on either host is not a pass. Read the deploy status, look again after the next deploy, and leave the criterion open on #14551.
5. `shim_bypassed` starts "Rollback for a bypassed shim".

## Files to Create

- `apps/web-platform/test/helpers/bwrap-test-wrapper.sh`
- `apps/web-platform/scripts/install-test-bwrap-wrapper.sh` (used by CI and by the local runner)
- `apps/web-platform/scripts/run-with-test-bwrap-wrapper.sh` (the local runner)
- `apps/web-platform/test/bwrap-test-wrapper.test.ts` (wrapper, both workflows, census)
- `apps/web-platform/infra/sandbox-captured-calls.json`
- `knowledge-base/project/specs/feat-one-shot-claude-cli-sdk-2-1-354-pins/pr-evidence.md`

## Files to Edit

Under `apps/web-platform/` unless noted.

- **Stub commit and C:** `test/helpers/anthropic-stub.ts`, `test/server/inngest/claude-cli-pin-knows-models.test.ts`, `test/server/inngest/model-tiers.test.ts`, `plugins/soleur/skills/model-launch-review/SKILL.md`, `plugins/soleur/skills/model-launch-review/scripts/audit-models.sh`, `plugins/soleur/test/model-launch-review.test.ts`
- **D:** `test/sandbox-proc-mask-runtime.test.ts`, `test/sandbox-credential-deny-runtime.test.ts`, `test/sandbox-credential-deny-argv.test.ts`, `test/sandbox-wrapped-command-runtime.test.ts`, `test/agent-sandbox-credential-deny-behavioural.test.ts`, `test/broker-mechanism-spike.test.ts`, `test/sandbox-isolation.test.ts`, `test/helpers/netns-egress-harness.mts`, `test/sandbox-network-access-runtime.test.ts`, `test/helpers/vendored-bwrap-tail.ts`, `test/sandbox-vendored-argv-tail.test.ts`, `test/sandbox-startup-classifier.test.ts`, `test/sandbox-canary.test.ts`, `test/c4-render-argv-fixture.test.ts` (counts `"bwrap"` literals per script), `test/repo-wide-suites.ts` (lists tests that read outside the app), `scripts/sandbox-canary.mjs`, `scripts/sandbox-canary-verify-in-image.sh`, `scripts/plugin-root-propagation-verify-in-image.sh`, `scripts/plugin-root-sandbox-propagation-probe.mjs`, `scripts/lib/sandbox-network-cache-verdict.ts`, `test/sandbox-network-cache-verdict.test.ts`, `test/remeasure-sdk-sandbox-network-cache.test.sh` (its records need the new evidence line), `scripts/sdk-bump-sandbox-gate.sh`, `infra/sandbox-masked-proc-docker.test.sh`, `.github/workflows/ci.yml`, `.github/workflows/main-health-monitor.yml`
- **E:** `infra/ci-deploy.sh`, `infra/ci-deploy-test-02-core-deploy-canary.sh`, `infra/ci-deploy-test-03-sdk-bash-smoke-state.sh`, `infra/ci-deploy-test-07-relay-hostkey-footer.sh`, `test/infra/faithful-canary-sandbox-alert.test.sh`, `infra/sandbox-hardening-contract.sh`, `infra/betterstack-logs-alerts.tf`, `scripts/followthroughs/sdk-bash-smoke-verdict-10548.sh` and its `.test.sh` (repository root), `plugins/soleur/skills/postmerge/references/deploy-status-debugging.md`, `knowledge-base/engineering/operations/runbooks/canary-probe-set.md`, `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md`, ADR-079
- **F:** `server/agent-runner.ts`, `server/cc-dispatcher.ts`, `server/quiet-window.ts`, `lib/types.ts`, `test/agent-auth-friendly-error-wire-legacy.test.ts`, `test/cc-dispatcher-repo-gate.test.ts`, `infra/web-bash-synthetic.test.sh`, `infra/sentry/issue-alerts.tf`, `plugins/soleur/lib/heartbeat-manifest.ts`, the three archived notes
- **G:** `package.json`, `package-lock.json`, `Dockerfile`, `.github/workflows/scheduled-marketplace-drift.yml`, `plugins/soleur/skills/pencil-setup/scripts/pen-cli/package.json` and `package-lock.json`, `test/claude-pin-lockstep.test.ts`, `test/adhoc-npm-install-pin-table.test.ts`, comments in `server/` that state the current pin, `knowledge-base/engineering/operations/runbooks/plugin-delivery-recovery.md`, ADR-053
- **H:** `infra/sandbox-canary-argv.json`, `test/server/inngest/cron-spawn-isolation.test.ts`, `plugins/soleur/AGENTS.md`, `knowledge-base/engineering/operations/references/pencil-engine-probe-transcript.md`, ADR-075, ADR-083, ADR-182, ADR-191, ADR-278, ADR-284, ADR-311

Groups G and H also edit literals in files that C, D and E own, but only after those groups are finished.

## Infrastructure (IaC)

### Terraform changes

`infra/betterstack-logs-alerts.tf` and `infra/sentry/issue-alerts.tf`. No new resource, provider, variable or secret. One alert text changes in place: `incident_cause` of `faithful_canary_sandbox_broken` (1b.9).

### Apply path

Four deploy and apply workflows change production on merge. Say so in the first lines of the PR body. Validation, docs and marketplace workflows run too, and so does `scheduled-real-sdk-ask-probe.yml`.

| Workflow | Expected effect |
|---|---|
| Release and canary deploy | new image on both hosts, no extra downtime |
| `apply-deploy-pipeline-fix.yml` | new `ci-deploy.sh` on both hosts |
| `apply-web-platform-infra.yml` | one alert text updated in place, nothing else |
| `apply-sentry-infra.yml` | no change |

### Distinctness / drift safeguards

The gate is a committed constant, not a host variable, so the hosts cannot differ. `ci_deploy_sha256` on `/hooks/deploy-status` shows which version a host runs.

### Vendor-tier reality check

No new vendor resource.

## Encryption Posture

Detection fires on two `.tf` files with comment changes. There is no new store and no new connection; this records the unchanged one.

```yaml
at_rest: []
in_transit:
  - connection: "web hosts -> Better Stack log ingest (existing)"
    enforced_at: "apps/web-platform/infra (existing log shipper configuration)"
    tls: "HTTPS / TLS >= 1.2"
    cert_verification: on
    does_not_defend: "a leaked ingest token, which would allow forged log rows"
    disclosed_as: "not-publicly-claimed"
```

## Observability

```yaml
liveness_signal:
  what: deploy smoke and runtime Bash synthetic with evidence from inside the sandbox, with would_block= on the deploy row
  cadence: every deploy, plus the existing synthetic schedule
  alert_target: Better Stack email (log alert faithful_canary_sandbox_broken, heartbeat web_bash_synthetic)
  configured_in: apps/web-platform/infra/ci-deploy.sh
error_reporting:
  destination: Sentry web-platform, feature=agent-sandbox op=sandbox-canary (deploy smoke, recorded without a rule) and op=shim-not-enforced (settings file or shim binary, emails)
  fail_loud: a bypass pages through Better Stack, not Sentry; a session whose admin file is wrong is refused with a plain message
failure_modes:
  - mode: the new CLI starts a bwrap other than the shim
    detection: in-sandbox probe reports userns_denied and proc_pid_count under reason shim_bypassed, and the SDK_BASH_SMOKE row says would_block=1
    alert_route: Better Stack faithful_canary_sandbox_broken (deploy smoke), heartbeat /fail (runtime synthetic)
  - mode: the probe could not measure
    detection: smoke_infra_error with reason shim_evidence_missing, would_block=0
    alert_route: runtime synthetic by email after about 45 minutes without a heartbeat; deploy smoke does not page, SDK_BASH_SMOKE_STALE after three in a row, read in "Merge and after" step 4
  - mode: no smoke row at all (aliased ledger, or the canary had already failed)
    detection: the per-host criterion after merge
    alert_route: not paged for the alias; a failed canary already fails the release
  - mode: the pinned CLI does not know a model id
    detection: claude-cli-pin-knows-models.test.ts sees 32000 tokens in the request body for a tier id
    alert_route: required CI check
  - mode: a harness tests the system bwrap instead of the shim
    detection: the harness's own command is missing from its wrapper log
    alert_route: required CI check, and main-health-monitor.yml
logs:
  where: Better Stack logs, the deploy-status ledger and Sentry events
  retention: Better Stack 90 days; Sentry project default
discoverability_test:
  command: bash apps/web-platform/infra/sandbox-hardening-contract.sh
  expected_output: "sandbox-hardening-contract:ok"
```

## Architecture Decision (ADR/C4)

### ADR

- Amend ADR-079: the gate ships disarmed and logs what it would do; a rollback reverts the whole squash commit; it is armed under #10548; the argv evidence is captured, not read from the binary.
- Amend ADR-075: the new pin, and test harnesses selected by an admin file instead of `PATH`.
- Amend ADR-278 (network-cache reading on 0.3.354) and ADR-311 (broker spike on 0.3.354).
- One dated line each: ADR-083 (alias table), ADR-182 (drift canary version), ADR-191 (pen-cli override moved with the hosted pin; the floor was waived once), ADR-284 (must-ask result of 1b.4; the real-model run follows after merge).

No new ADR, so no ordinal is claimed.

### C4 views

No C4 change. `model.c4`, `views.c4` and `spec.c4` were checked for the parent plan, which listed every actor, system, container and store; this PR adds none.

- Human actors: founder, supporter and correspondent roles unchanged.
- External systems: Anthropic API, npm registry, Better Stack and Sentry already modelled.
- Containers and stores: Agent Runtime and Compute unchanged. The test wrapper exists only on CI runners.
- Access relationships: unchanged.
- Derived counts: `plugins/soleur/test/c4-count-parity.test.sh` was green on this branch on 2026-12-23. No monitor or heartbeat is added.

## Guard Contract

Threat model: accidental drift in Guards 1 to 3. Guard 4 covers a faulty image, not a hostile editor of `ci-deploy.sh`. Ways to evade a guard on purpose are named here, not chased.

### Guard 1 - pinned runtimes know the model ids

**Property.** Both pinned packages send every current model id with its full token budget and its reviewed default effort.

**Assembly.** Ids come from the tier files, `agent-model-defaults.ts`, the right-hand side of `AUTOFIX_PAIRS` and every reviewed alias target. The chokepoint is the first `POST /v1/messages` body with `tools` and `max_tokens` above 1 that each distinct binary sends to the stub.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add an id the binary does not know to a tier file | RED |
| 2 | Empty the id list, so nothing is probed | RED |
| 3 | First id known, second unknown | RED |
| 4 | Change a reviewed alias target, or drop one from the probed set | RED |
| 5 | Change one reviewed effort literal | RED |
| 6 | The body carries no effort field | RED |
| 7 | Remove one of the two packages while the other has the same hash | RED |
| 8 | Harness: the stub receives no matching request | RED |
| 9 | Harness: the control id `claude-opus-9-9` reports 128000 | RED |
| 10 | Drop the effort argument of the audit crons | RED |
| 11 | Harness, must pass: ids in another order | GREEN |

**Anchor.** The unknown control id must read 32000 and `high` in the same run. The reviewed efforts are literals in the test, not values derived from the binary.

### Guard 2 - captured sandbox argv

**Property.** The mounts, namespaces and capabilities that the pinned SDK asks for, and those the shim passes on, equal the reviewed list for that SDK version.

**Assembly.** The chokepoint is the argv received by the shim and by the real `bwrap`, for each invocation in a run, with and without web access.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add a writable bind to the vendor argv | RED |
| 2 | Capture file is empty | RED |
| 3 | Any call carries `--args`, after a clean first call | RED |
| 4 | Move the `/proc` mask before the vendor bind | RED |
| 5 | Fixture version differs from the installed SDK | RED |
| 6 | Add `--cap-add CAP_SYS_ADMIN` in the second call only | RED |
| 7 | Start the user command before the second socat bridge | RED |
| 8 | Edit only the new capture file, so the capture gate must still run | RED |
| 9 | Admin file absent beside a real key: the run stops before a model turn | RED |
| 10 | The model asks for another command or tool: denied, nothing runs | RED |
| 11 | A URL with user information in any call | RED |
| 12 | Harness, must pass: different temporary paths and descriptor numbers | GREEN |

**Anchor.** Both files are re-captured inside the pinned base image by `sandbox-canary-verify-in-image.sh`, which CI runs again on a same-repository PR.

### Guard 3 - harnesses test the shim

**Property.** Every listed test that starts the real SDK in the "wrapper" class ran its own command through the production shim, or fails.

**Assembly.** The chokepoint is the wrapper named by the CI admin file, plus the census of every file under `test/` and `scripts/` that imports the real `query`. The network-cache harness has its own admin file and its own `shim-ran` precondition.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | A harness loses the log variable | RED |
| 2 | The log holds only a `--version` call | RED |
| 3 | The installer step is removed from either workflow | RED |
| 4 | The wrapper runs `/usr/bin/bwrap` without the switch | RED |
| 5 | A second file sets the unshimmed switch | RED |
| 6 | The control arm loses the switch, so it runs shimmed | RED |
| 7 | Two tenants: the first session records its command, the second does not | RED |
| 8 | A new file imports the real `query` and is not in the census | RED |
| 9 | The wrapper is copied into the `Dockerfile` or the image context | RED |
| 10 | Network-cache arm whose admin file names the system `bwrap` | RED |
| 11 | Harness, must pass: two suites in parallel with different log directories | GREEN |

**Anchor.** `infra/sandbox-masked-proc-docker.test.sh` proves the real production file separately, without the wrapper.

### Guard 4 - deploy gate for a bypassed shim

**Property.** When armed, a canary whose Bash ran without isolation is not promoted, and no other smoke verdict stops a deploy.

**Assembly.** The chokepoint is the pair verdict and reason in memory inside `run_sdk_bash_smoke`, read once after the existing call line in `ci-deploy.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Armed, bypass: the deploy still swaps | RED |
| 2 | Armed, `smoke_infra_error` or another failure reason: the deploy rolls back | RED |
| 3 | Disarmed, bypass: the deploy rolls back, or the row lacks `would_block=1` | RED |
| 4 | Read the ledger instead of memory, with a failed ledger write | RED |
| 5 | Move the read before the smoke call | RED |
| 6 | Ship the constant as 1 in this PR | RED |
| 7 | Drop the two fields from the smoke row on a pass | RED |
| 8 | Aliased ledger: the global is unset and the script aborts | RED |
| 9 | Second deploy of the same bad image after a blocked first: it swaps | RED |
| 10 | The page says "NOT rolled back" while armed, or the other two callers' text changes | RED |
| 11 | Harness, must pass: bypass reason with other field values | GREEN |

**Anchor.** Arming is a separate reviewed PR whose conditions are on #10548.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Move the Claude Code CLI from 2.1.321 to 2.1.354 and the Agent SDK from 0.3.321 to 0.3.354, with the guards listed there." | 1b.1 to 1b.11 | mapped |
| 2 | "Model ids stay on 5.5 in this PR." | Overview; no id file is in the lists | mapped |
| 3 | "use a one-off --min-release-age=0 only when regenerating the lockfiles" | 1b.7 step 2 | mapped |
| 4 | "leave every .npmrc untouched" | 1b.7 step 2 | mapped |
| 5 | "prove by lockfile diff that no unrelated package version moved to one younger than 3 days" | 1b.7 step 3 | mapped |
| 6 | "verify each lockfile integrity value for these packages against npm view dist.integrity" | 1b.7 step 3 | mapped |
| 7 | "disclose it in the PR body under a \"Supply-chain floor override\" heading" | Acceptance Criteria | mapped |
| 8 | "task 1b.1 (settings precedence, measured on both pins with the production env, offline API interception and a positive control) … comes first, and blocks the merge while the answer is yes" | Group A | mapped |
| 9 | "Task 1b.9 keeps its own enable conditions, including the soak." | 1b.9, disarmed | mapped |
| 10 | "move the CLI and SDK before the 24th and do it now" | Groups A to G start now; the merge waits for 1b.8b | partly mapped — justification: a required test needs a measurement whose tool enforces the floor, and the waiver covers only the lockfiles (H8) |
| 11 | "ALL comments on #14551 (nine review notes for 1b.11, plus two later notes on the canary runbook step 3 and the stale spend wording)" | 1b.11 in groups E and F | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| 1b.1 to 1b.7, 1b.8a, 1b.9 to 1b.11 | asks 1, 8, 9 and 11 | asked |
| 1b.8b, `remeasure` harness fix | — | inferred — justification: a required CI test stays red without the recorded verdict, and the harness would otherwise test the system `bwrap` |
| `main-health-monitor.yml` | — | inferred — justification: it runs the same suites and would fail without the wrapper |
| `quiet-window.ts` text | — | inferred — justification: the CPO's sign-off depends on it; during a rollback the current text tells users to retry within minutes |
| Attended merge window | — | inferred — justification: the CPO's sign-off depends on it, because the gate is disarmed on this deploy and alerts are email only |
| Image hash check for the global CLI | — | inferred — justification: the floor is waived for a package that the image installs outside any lockfile, so its integrity would otherwise be unproven |
| Tool and command limits in the capture harnesses | — | inferred — justification: from 2.1.346 a missing admin file would run the model's command beside a real key |
| Local runner, census | — | inferred — justification: without the runner the moved suites cannot run on a workstation; without the census a new harness can test the system `bwrap` unseen |
| #10548 body and script text | — | inferred — justification: both tell the reader to promote every failure, which contradicts the gate this PR ships |
| `heartbeat-manifest.ts` comment | — | inferred — justification: PR #14533 left it out only because that PR did not release the plugin; this one does |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform`, `plugins/soleur`, `.github`, `scripts`, `knowledge-base`
- Planned files: about 90 | Estimated changed lines: about 1,500
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — it is already one of three (G6). The CTO reconsidered a split after plan review (J7): a guard PR would add a review round and a release, and the soak ends no earlier. If 1b.1 is not finished or the re-measure is not `CACHES`, the CTO would recommend landing groups C to F alone; that changes scope, so the operator decides.

## Acceptance Criteria

### Before merge

- [x] 1b.1 is finished, as defined in group A.
- [ ] The new pin without the admin file is reported as `shim_bypassed`. In tests, the armed gate turns that verdict alone into a canary rollback, and no other verdict blocks.
- [ ] The gate ships disarmed. Tests show `gate_armed=` and `would_block=` on the smoke row for every verdict class. Until it is armed under #10548 after the soak, a bypass is detected and paged, not blocked.
- [ ] The invocation without the selector variable is named by its argv and wraps no user command. The unix-deny selector still makes `AF_UNIX` fail.
- [ ] The binary sends 128000 tokens and the reviewed effort for every tier id and both 5.6 ids; the audit arguments send `high`; `claude-opus-9-9` reads 32000 and `high`.
- [ ] Aliases resolve to opus 5.6, sonnet 5.6, haiku 5.5 and fable 5.2.
- [ ] No test reads model rows, alias tables or builder text from a binary. Every harness in the "wrapper" class fails if its own command is not in its log, and the census lists every real-SDK file.
- [ ] A dispatched `ci.yml` run on the last commit before the pins is green, and one `main-health-monitor.yml` dispatch with `dry_run=true` is green. Both URLs are in the PR body.
- [ ] Beside a real key, a missing admin file stops the capture before a model turn, and any command other than the scripted one is denied. A test shows both.
- [ ] The cron hook denial probe refuses a non-allowlisted command on both pins with the admin file present.
- [ ] No read-only command newly opens an approval card, or the CPO accepted it. No command that asked or was denied on 0.3.321 runs without asking on 0.3.354.
- [ ] The compaction bounds per warm turn and per cold resume are stated. If a cold resume exceeds half of the $2 cap, the CPO's decision is recorded.
- [ ] Every changelog hit has a measured result or a one-line reason, and each reader's hits equal its rows.
- [ ] In a hosted session on 2.1.354, create, enter, adopt, commit and push land on the feature branch and leave `main` untouched. `test/worktree-enter-sandbox.test.ts` shows it on the installed pin.
- [ ] With 40 subagents requested, the real CLI starts at most 20, and every cron launch names its model.
- [ ] Lockfiles resolve 2.1.354 and 0.3.354. Only Claude packages changed, every integrity equals npm's, and regenerating with the 3-day floor on gives no difference. `npm audit signatures` reports no invalid signature on them. `git diff origin/main...HEAD --name-only` lists no `.npmrc`.
- [ ] The re-measure script, with its release-age floor unmodified, recorded `verdict=CACHES` for 0.3.354. `MEASURED_BASELINE` moved with it, and ADR-278 has the addendum.
- [ ] The two refusal frames carry `agent_sessions_paused` and pass the client schema. The pause text no longer promises "a few minutes".
- [ ] All eleven notes from #14551 are done, at the places listed above.
- [ ] The body of #10548 and its script describe two steps, and the directive line is unchanged.
- [ ] A commit in the branch carries `sdk-bump-verified:`, and `sdk-bump-sandbox-gate.sh` passes.
- [ ] The rollback is rehearsed: the reverted tree equals the merge base and passes the same gate, and a session written by 0.3.354 resumes on 0.3.321.
- [ ] CI's required checks are green on the pushed head.
- [ ] The live PR body, read back after `soleur:ship` wrote it, says `Ref #14551` and has a "Supply-chain floor override" heading with the waiver, its scope, the publish times, the changed-package list and the integrity comparison. If the floor had lapsed, it says that no override was used.
- [ ] Both lines under "Operator Holds" are cleared.

### After merge

- [ ] For each host, on the new image tag: `SDK_BASH_SMOKE` with `verdict=pass reason=ok evidence=in_sandbox` and `gate_armed=0 would_block=0`.
- [ ] For each host, on a new `container=`: `SOLEUR_WEB_BASH_SYNTHETIC` with `verdict=pass`, in-sandbox evidence and the live `selector=`. The attended window does not end before both rows exist.
- [ ] `scheduled-real-sdk-ask-probe.yml` on the merge commit has a measured pass. Skipped or CANT-RUN is not a pass.
- [ ] The marketplace drift canary is green on 2.1.354.

## Test Scenarios

The scenarios are the mutation matrices of Guards 1 to 4, the 1b.8a table, and one unit test: given a refused session, when the client receives the frame, then it parses `agent_sessions_paused`.

## Risks

- **1b.1 cannot be finished.** The PR stays a draft. In PR #14533 the measuring agent was stopped by the model provider's safeguards, so this can happen again. Groups B to F do not start before it is finished.
- **The network-cache reading is not `CACHES`.** The PR cannot merge. The 0.3.353 rehearsal and CI's own rows on the branch give early warning.
- **0.3.354 uses `--args`.** The capture then fails by design and needs the extra work in 1b.6.
- **The local runner fails for namespace reasons.** The CTO tried one SDK turn, not a full suite. Then drop it and use dispatched CI runs only.
- **2.1.355 and later exist.** Do not adopt them; the probes were taken on 2.1.354.
- **Workstation load.** Heavy arms are limited to four; `/tmp` is a RAM disk and one unpacked binary takes 326 MB.
- **A revert drops the new guards and runbook text too.** Accepted (J6); keep a copy of the rollback section.
- **`AGENT_OUTER_WRAP=1` stays off.** This PR does not change that.

## Domain Review

**Domains relevant:** Engineering, Product, Legal

### Engineering

**Status:** reviewed
**Assessment:** the CTO agent ruled H1 to H8 and, after plan review, J1 to J9 on 2026-12-23. F1 to F10 and G1 to G8 are carried forward.

### Product

**Status:** signed off with conditions (CPO agent, 2026-12-23)
**Assessment:** all five conditions are in the plan: an attended merge window, a runtime check after merge, a truthful pause text, a block on approval cards that disappear, and cost bounds per turn and per resume. The sign-off lapses if 1b.1 is not finished with a valid result on 0.3.354 or if the gate's scope changes. No UI file changes, so no wireframe is needed.

### Legal

**Status:** reviewed (by the planner)
**Assessment:** same processor, same data categories. Adopting a new SDK re-arms gate B-2 of the 2026-11-18 DPIA re-screen. That gate precedes the first production use of the credential injector and was already unsatisfied; it is not a condition of this merge. Its legal reading stays with `soleur:legal:clo`.
