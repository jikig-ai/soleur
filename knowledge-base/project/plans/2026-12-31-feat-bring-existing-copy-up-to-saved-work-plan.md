---
title: "feat: bring an existing working copy up to the saved work at session start"
date: 2026-12-31
slug: feat-bring-existing-copy-up-to-saved-work
branch: feat-one-shot-15006-store-catch-up
issue: 15006
closes: 15006
draft_pr: 15091
type: feat
domain: engineering
priority: p2-medium
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
due: 2027-01-12
---

## Overview

Two web hosts serve users, and only a fresh clone fetches the user's saved work from the git-data store. A copy on one host can therefore be older than work saved from the other. While
`GIT_DATA_STORE_ENABLED` is on, a session start in a valid existing copy will fetch the saved work and fast-forward the copy to it. If that is not safe, nothing changes, the user sees the stale-work
card, and an alert fires. There is no switch: it is live when PR #15091 merges.

**What binds this plan.** Where they differ, the later one wins:

1. C1 to C7 and the two "also" items in [the review ruling](../specs/archive/20261228-222608-feat-12870-worktree-flush/cto-ruling-pr-1b-2-review.md) (below: "C1" to "C7");
2. Q1 to Q8, then R1 to R21, in [the CTO ruling for this PR](../specs/feat-one-shot-15006-store-catch-up/cto-ruling.md) (below: "Q…" and "R…");
3. [the CPO ruling](../specs/feat-one-shot-15006-store-catch-up/cpo-ruling.md) on the card's text, and [the CLO read](../specs/feat-one-shot-15006-store-catch-up/clo-plan-read.md) of the register text.

This plan does not repeat them. Read all four files before the first line of code. The first version at `4b863cd0d9` is a starting point only.

**Hold.** `WORKTREE_CARRY_UNSAVED` is absent in production and stays absent. Nothing in this PR sets it, gives it a default, or adds it to Doppler, Terraform, a workflow or a deploy script. `report` and
`true` each need the operator's own typed go.

## Research Insights

**Premise validation (2026-12-31).** #15006, #14806, #12870 and #14712 are open. PR #14944 merged on 2026-12-30; PR #15058 published the status-file sentence of section 5.3(a) on 2026-12-31. Only our
draft names #15006. `store-catch-up.ts` is not on `main`: this is a build, not a fix. No spec.md exists, so `lane` is `cross-domain`.

**Properties**

- P1. After a session starts, the copy shows the user's latest saved work.
- P2. Nothing the user edited, staged, added, deleted, ignored or undid is changed.
- P3. The card and the agent say only what is true, and we are alerted whenever the card shows.
- P4. No token goes to an address, and no program runs, because of the copy's own config.
- P5. The network part of a session start is bounded (45 s), blocks nobody else, and parallel starts do it once. The wait behind another writer in the same copy is not bounded, as today (R18).

**Cut:** a card variant of its own (CPO A), a new status file for the cause (Q5), a switch (C8), a record of an undo in the store (Q1; an issue instead), removing a stale lock (C7), the `deepened` tag (R21), a pinned locale (`buildScrubbedEnv` in `server/host-git.ts` already sets it), fingerprints on store reasons (R17).

**Measured with real git (2.56.1, and 2.47.3 as in the app's image)**

| Case | Result |
|---|---|
| `merge --ff-only` over an uncommitted deletion | exit 0, the file comes back. C1 has to catch it before the merge |
| Edited, untracked, ignored or unmerged file in the way | exit 1, `would be overwritten by merge`; a directory with untracked files: `would lose untracked files in them` |
| `.git/index.lock` present | also exit 1, so the exit code alone proves nothing (Q2) |
| `refs/heads/<b>.lock` present | exit 128, but the files are already the new ones and the branch has not moved. A later run succeeds |
| `MERGE_HEAD` present | exit 128 |
| `branch.<b>.mergeoptions=--squash` | exit 0, files changed, branch not moved. `--no-squash --commit` prevents it |
| A tag with the branch's name | `rev-parse --abbrev-ref HEAD` and `symbolic-ref --short` both print `heads/<b>`; `symbolic-ref -q HEAD` prints `refs/heads/<b>` |
| `rev-parse -q --verify refs/heads/<b>@{<count>}` | complete log 128, cut log 0; a missing log prints nothing and exits 0 with `log -g` |
| `ls-remote --heads` with a name that is gone | exit 0, lists the others. `fetch` with that name exits 128 |
| `fetch` without `--no-auto-maintenance` | starts `git maintenance run --auto`; with it, none |
| `core.ignoreStat=true` and a deleted file | `diff-files --diff-filter=D` prints nothing; the merge exits 0 and the file is back (R6) |
| A leftover `MERGE_AUTOSTASH`, `merge --ff-only --no-autostash` | exit 0, conflict markers in the user's file, a new stash entry (R5) |
| `refs/remotes/git-data/<b>` is a symbolic ref | the fetch does nothing, prints nothing, exits 0. The copy would count as `current` (R8) |
| `log.showSignature=true` | `git log -g` runs `gpg.program` from the copy's config; `--no-show-signature` prevents it (R7) |
| A clean filter in the config | `git status` runs it; `diff-files`, `ls-files -u` and `diff-tree -r` do not (R7) |

**Learnings that apply:** state shared by both server bundles goes on `globalThis` with `Symbol.for`, tested with `vi.resetModules()` (`2026-12-13-bwrap-0-byte-alternates-anchor-and-cross-bundle-globalthis-locks.md`).
A refused shallow fetch can exit 0, so assert that the ref landed (`test-failures/2026-10-27-shallow-fetch-red-trigger-is-a-shallow-store-not-a-deep-ref.md`). A negative row has to fail for its own reason
(`test-failures/2026-10-10-a-negative-row-passed-for-the-wrong-reason-four-times-in-the-guard-built-to-contain-mutants.md`). Published prose is compared with the final code, not with the plan
(`2026-05-23-legal-disclosure-prose-must-be-grep-validated-against-actual-migration.md`).

**Facts about today's code**

- `runWorkspaceLocalGit` kills with SIGKILL. No git call in the repo has a SIGTERM-then-SIGKILL ladder; C7 needs one, for the merge only.
- `MERGE_CONFIG_PINS` is exported by `server/connected-repo-git.ts`. `hostGitInvocation` closes hooks, fsmonitor, attributes file and lazy fetch. It does not close `filter.*`.
- `resolveRepoUrl` in `server/kb-sync-remote.ts` gives the address that C2 needs. `assertNoUrlRewrite` is in `server/git-data-url-guard.ts`.
- `emitOnMessagePath` in `server/git-data-availability.ts` passes no fingerprint; `reportSilentFallback` accepts one.
- Two locks guard a copy: `withWorkspacePermissionLock` (on `globalThis`) and `withWorkspaceGitLock` in `server/connected-repo-git.ts`, which `session-sync.ts` and `workspace-sync.ts` use. The second one is a map in its module, so the
  two server bundles do not share it today (R4).
- On the leader path `syncPull` runs after this step and commits changed `knowledge-base/` files (R3).
- `cappedTimeout` in `server/kb-sync-remote.ts` already divides a shared time budget. `erasedDuringSave` in `server/git-data-replication.ts` is the pattern for R10.
- `test/git-data-ssh-connect-bound.test.ts` asserts that the shortest timeout in `git-data-client.ts` is 30 s and wants each one as a literal or an upper-case constant of that file.
- `workspaceStoragePromptDirective` in `server/workspace-storage-notice.ts` builds the agent text for both runners.
- The pre-push check neither pushes nor rescues a local branch that is strictly behind its stored one. It keeps `overlay-pending` in that case.
- Only log lines of level WARN and above leave the host (`infra/vector.toml`).

## Research Reconciliation: Spec vs. Codebase

| Claim | Reality | Plan |
|---|---|---|
| C7: a merge that exits 1 is `copy_behind` | A lock file also exits 1 | Q2 replaces the rule |
| C6: one agent text for `copy_behind` | Untrue for a filter key and for an incomplete reflog | Q2 cause, Q8 texts |
| C7: "one info line" | An info line never leaves the host | Q7 |
| Register part B, Addendum 5 | Names the wrong PR; its marker sentence is too wide; "never overwrites" was false for a deletion, which C1 now refuses; it does not name `cause` or the info events | Corrected with the CLO, Phase 6 |
| ADR-068 bullet: writes only `refs/remotes/git-data/*` and the branch | The deepen also writes `refs/remotes/origin/*`, and the fetch prunes | Corrected, Phase 6 |
| Issue: 5.3(a) sentence is part of "done" | Published on 2026-12-31 | Nothing to do |

## User-Brand Impact

- **If this lands broken, the user experiences:** the chat page or the knowledge base page showing a file they had deleted or undone, a half-written working copy, or old files with no card.
- **If this leaks, the user's code is exposed via:** a GitHub token sent to an address from the copy's own config, or one member's copy moved to another member's saved commits.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** the step writes into the only place that holds a user's unsaved work, so one wrong write is one user's loss.

The CPO agent approved the card's text on 2026-12-31 with conditions (`cpo-ruling.md`). Every condition is an acceptance criterion below. `user-impact-reviewer` runs at review.

## Design

New `apps/web-platform/server/store-catch-up.ts` exports `bringCopyUpToSavedWork(copy)`. It never throws and returns its outcome. Both dispatchers call it directly after `touchLastSession`, inside the same
`dir-valid` test, and wait for it before the clone step, the card and the agent text. `copy` carries `userId`, `workspaceId`, `workspacePath` and a function that resolves the GitHub installation, because only a
deepen needs it.

State lives in `apps/web-platform/server/store-catch-up-state.ts`, so that `workspace-storage-notice.ts` can read the cause without loading the git code. One object on
`globalThis[Symbol.for("soleur.storeCatchUp")]` holds, per workspace and user: the running promise, the last outcome with its end time and cause, the copy's `.git` inode and birth time, the pair that did not compare, the
time of the last alert that was sent, a killed merge, and the saved version last reported as undone (C4, Q5, Q8, R12, R13, R19). It also holds one network queue per copy (R18). A reset function for tests is exported.

**Order of one run**

*Without a workspace lock, in the copy's network queue:*

1. Store off: return before anything else. Being erased or provisioned: stop. Remember the erasure tombstone and the identity of `.git` (R10).
2. Delete a symbolic ref under `refs/remotes/git-data/` (R8). Fetch the saved work: 25 s, the flags of C5 and Q4, R9, no tags, no rescue heads. A store without this user's work is not a fault
   (`isFirstSessionStoreMiss`): the marker is left alone, no event.
3. Read the branch (C5) and resolve the stored branch to a 40-hex commit id. From here on only that id is used, never the ref name. Detached, unborn or no stored branch: `not_compared`.
4. Compare. If neither contains the other, in this order: the tip is in the branch's reflog: `undone` (R1); a local rescue branch already holds the tip: `copy_diverged` without a new alert (R14); else deepen once
   (C2, Q4) and compare again.
5. The copy has everything: `current`. Still neither: `copy_diverged`. Both end here, without a lock.

*Only when the copy is behind: permission lock first, then the git lock with a 15 s wait (R4). No network from here on.*

6. The checks of R10 again. Read branch and HEAD again and compare them with the id from step 3 (R18).
7. Reflog, with `--no-show-signature` (C1, Q6b, R7). An undo of the tip: `undone`.
8. Unfinished operation (R5), then uncommitted deletion (R6): `copy_behind`, `local_change`.
9. Git's own lock files, up to 2 s (Q3). Then the checks of R10 once more, then the filter keys (C3), because every wait widens the gap to the merge.
10. Merge: the pins of C3, `--ff-only --no-squash --commit --no-overwrite-ignore --no-autostash <40-hex id>`, 120 s, SIGTERM, SIGKILL after 5 s.
11. `forwarded` only if HEAD is still on the branch and the branch equals the id (Q3).

*Then the marker (never without the checks of R10) and the event:*

| Outcome | Card marker | Event | Cause |
|---|---|---|---|
| `current`, `forwarded` | cleared, under the two conditions of C5. If it stays for one of them: one WARN line (R16) | `forwarded`: info event (Q7) | |
| `undone` | cleared, under the conditions of R2 | `undo_kept`, only when HEAD is an ancestor of the tip (R1), once per copy and version (R19) | |
| `not_compared`, no saved work | left alone. The last cause is dropped (R12) | none | |
| `copy_behind` | set | alert | `local_change`, `filter_config` or `undo_unknown` |
| `copy_diverged` | set | alert, except under R14 | |
| `copy_update_failed`: a failed local git call, a lock, a killed merge | set | alert | |
| store fetch failed | set | alert with today's `reason`. A refused membership or a host-key fault stays with its own report | |

Steps 2 to 9 never run `git status` and never call `mergeInProgress`, which does (R7). One helper answers "does a config key match this pattern, included files too" for the filter keys and for `http.*`.

**Readings of the rulings, for a reviewer to challenge**

- Only a copy that is behind takes the two locks. R18 asks for the second comparison under the locks; for every other outcome nothing is written to the copy, and a git lock that is busy for 15 s would give an up-to-date
  copy a false card.
- The 45 s of C4 are one budget for steps 2 to 5, counted from the start of the run in the queue.

## Implementation Phases

Tests come first in each phase. Real git in a temporary folder wherever git decides the result; a fake only for time, alerts and parallel starts.

### Phase 1: fetch, branch reading and locks

- `server/git-data-client.ts`: split `fetchFromGitData` into a shared core and two callers, the fresh clone (unchanged) and `fetchStoreHeads` for a live copy. Each caller has its own timeout constant.
  `test/git-data-ssh-connect-bound.test.ts` then expects 25 s as the shortest, which is still longer than the 20 s dead-peer window; correct the comment in `server/git-auth.ts` that says 30 s.
- `server/host-git.ts`: "no lazy fetch" becomes an option (R9).
- `server/connected-repo-git.ts`: the map of `withWorkspaceGitLock` moves to `globalThis` (R4).
- `server/ensure-workspace-repo.ts`: read the branch with `symbolic-ref -q HEAD` and strip `refs/heads/`. Keep today's behaviour for a detached copy. Correct the stubs in its two test files. `workspace-sync.ts` and
  `_cron-safe-commit.ts` also use the old form; the ruling does not name them, so they stay.
- The deepen of C2 and Q4 goes into `store-catch-up.ts`, with `resolveRepoUrl` and `cappedTimeout`. Ask `ls-remote` for `refs/heads/<name>` and accept exact names only: a bare `main` also matches `feature/main`. The
  deepen of a fresh clone does not change.

### Phase 2: the step

- `server/store-catch-up-state.ts` and `server/store-catch-up.ts`, steps 1 to 11 and the table.
- `server/workspace-local-git.ts`: an optional SIGTERM-then-SIGKILL ladder. The default stays SIGKILL (`test/server/workspace-local-git.test.ts` pins it and gets the rows for the ladder).

### Phase 3: alerts and events

- `server/git-data-availability.ts`: a new `reportCopyNotCurrent({ reason, cause?, userId })`: same op, own message, fingerprint `["git-data-unavailable", <reason>]`, phase `session_start`. Its type requires `cause` for
  `copy_behind` and forbids it otherwise. `reportGitDataUnavailable` and the reason type of the classifier do not change (R17).
- Both info events go out like the alerts of that file: isolation scope, breadcrumbs and user cleared (R19).
- `infra/sentry/issue-alerts.tf`: only the comment that lists the reasons. `infra/sentry/README.md`: the section on this alert ("each op is one Sentry issue", "at most one email per op issue", the list of triggers).
- `test/sentry-git-data-unavailable-alert-op-contract.test.ts`: the new caller, and one row that no rule matches `forwarded` or `undo_kept`. Other census tests that turn red get a row with a reason; never loosen a count.

### Phase 4: both dispatchers

- `server/agent-runner.ts`: call the step and wait for it. Skip `syncPull` after `copy_behind`, `copy_diverged` and `copy_update_failed`; `syncPush` stays (R3).
- `server/cc-dispatcher.ts`: the same call, never for the support persona (`mode.runRepoLifecycle`). When the write lease is refused, drop the shared result (R11).
- Order (catch-up, clone step, card, agent text): one more row in the source census of `test/workspace-storage-notice-dispatch.test.ts`. Other dispatcher tests change only if they turn red.

### Phase 5: what the user and the agent read

- `components/chat/chat-copy.ts`: the approved body, word for word. Update `test/chat-surface-workspace-storage-notice.test.tsx`.
- `server/workspace-storage-notice.ts`: the present `stale_workspace` text becomes the "other causes" text of Q8; one constant for the local-change text and one for the bridge, both in the CPO's
  wording (second ruling, 2 and 3). The bridge appears only with `overlay-pending` and a rescue branch, not with `backup_failed`. `DIRECTIVE_COMMON` and
  `backup_failed` do not change.
- `knowledge-base/product/design/chat/git-data-unavailable-notice.pen` (frames `RXXoE`, `AwGyI`), its implementation brief, and line W1 of `knowledge-base/support/templates/git-data-unavailable-tester-message.md`.
- `knowledge-base/engineering/operations/runbooks/alpha-tester-onboarding.md`, "Storage outage messages": it sends the outage template whenever this alert mails; a copy reason is not an outage.

### Phase 6: records, then the CLO

- `knowledge-base/legal/article-30-register.md`: part B and the five additions of `clo-plan-read.md`, brought up to date as listed in "Legal" below.
- ADR-068, ADR-358, ADR-348, both runbooks, `model.c4` and the header of `server/git-data-markers.ts`, as listed in "Architecture Decision".
- Then the CLO agent reads the final register text against the final code, along section 5 of its plan-time read. Both reads go into the audit file as a new addendum. A later change of either needs another read.

### Phase 7: the issue for Q1

- File it with `gh issue create`, title and body from `cto-ruling.md` and `undo-issue-body.md`, milestone "Phase 4: Validate + Scale", labels `type/bug`, `priority/p3-low`, `domain/engineering`. Its number goes into ADR-358
  and into the register text. The issue says that `undo_kept` is removed when it is closed (R19).

## Files to Create

- `apps/web-platform/server/store-catch-up.ts`
- `apps/web-platform/server/store-catch-up-state.ts`
- `apps/web-platform/test/store-catch-up-real-git.test.ts` (from `4b863cd0d9`, corrected)
- `apps/web-platform/test/store-catch-up.test.ts` (sharing, time, events, causes)

## Files to Edit

Server (all under `apps/web-platform/`): `server/agent-runner.ts`, `server/cc-dispatcher.ts`, `server/ensure-workspace-repo.ts`, `server/git-data-client.ts`, `server/git-data-availability.ts`,
`server/workspace-local-git.ts`, `server/workspace-storage-notice.ts`, `server/connected-repo-git.ts`, `server/host-git.ts`, `server/git-auth.ts` (comment), `server/git-data-markers.ts` (header),
`components/chat/chat-copy.ts`, `infra/sentry/issue-alerts.tf` (comment), `infra/sentry/README.md`.

Tests (all under `apps/web-platform/test/`): `ensure-workspace-repo.test.ts`, `ensure-workspace-repo-ancestry-real-git.test.ts`, `git-data-client.test.ts`, `git-data-availability.test.ts`,
`git-data-ssh-connect-bound.test.ts`, `git-data-url-guard-entry-points-real-git.test.ts`, `server/workspace-local-git.test.ts`, `connected-repo-git.test.ts`,
`sentry-git-data-unavailable-alert-op-contract.test.ts`, `census-git-push-sites.test.ts`, `chat-surface-workspace-storage-notice.test.tsx`, `workspace-storage-notice-dispatch.test.ts`. Only if they turn red:
`host-git-consumers-real-git.test.ts`, `git-data-key-wiring.test.ts`, `git-data-host-key-pin.test.ts`, and the session-start tests of both dispatchers.

Records: `knowledge-base/legal/article-30-register.md`, `knowledge-base/legal/audits/2026-12-29-clo-ruling-14806-unsaved-copies-across-deploy.md`,
`knowledge-base/engineering/architecture/decisions/ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md`, `…/ADR-358-unsaved-work-snapshots-in-git-data.md`,
`…/ADR-348-ws-workspace-state-notice-server-state-frame-re-sent-on-session-start.md`, `knowledge-base/engineering/architecture/diagrams/model.c4`,
`knowledge-base/engineering/operations/runbooks/unsaved-copies-at-a-redeploy.md`, `…/git-data-luks-cutover-5274.md`, `…/alpha-tester-onboarding.md`, the `.pen`, its brief and the tester template of Phase 5.

## Open Code-Review Overlap

Checked on 2026-12-31. `agent-runner.ts`: #14879, #3454, #3242. `cc-dispatcher.ts`: #14878, #3243, #3242. `issue-alerts.tf`: #11825. All acknowledged: they concern other parts of these files, and this PR adds
one call to each dispatcher and one comment to the alert file.

## Guard Contract

### Guard 1 — No merge into a copy that holds something the merge would undo

**Property.** The catch-up changes a working copy or its branch only when nothing the user edited, staged, added, deleted, ignored or undid would change, and no program from the copy's config would run.

**Assembly.** One function in `store-catch-up.ts` runs the merge, and it is the only `merge` call in that file. Every path to `forwarded` goes through steps 6 to 11 of the design, in that order, under both locks. The tests assert the
bytes of every file, the index, the branch and the reflog before and after, not only the outcome.

**Threat model.** Accidental drift for the user's own files. For the copy's config, deliberate: whoever can write into the copy can write it. Accepted and recorded in ADR-358: a filter added between the check and the
merge (D26(3)), and another conversation that edits a file during the merge.

**Mutation matrix.**

| # | Change that must turn the tests red |
|---|---|
| M1 | Remove the reflog check: a commit the user took back returns |
| M2 | Remove the deletion check, or ask `diff-files` instead of the disk: a deleted file returns with exit 0 (the second only with `core.ignoreStat=true`) |
| M3 | Remove `--no-overwrite-ignore`, or `--no-autostash` with `merge.autostash=true`: an ignored or edited file changes |
| M4 | Read only `.git/config` for filters: one in an included file runs |
| M5 | Move the filter check before the lock wait: a filter that appears during the wait runs |
| M6 | Return `forwarded` on exit 0 without comparing the branch with the tip |
| M7 | Return before the merge in every case: the plain "copy is behind" row fails (checks the guard's own dispatch) |
| M8 | Stop at the first deleted path: a second one that the tip touches returns |
| M9 | Drop `MERGE_AUTOSTASH` from the list of R5: conflict markers appear in the user's file |
| M10 | Drop `--no-show-signature`: a planted `gpg.program` runs |
| M11 | Take only the permission lock: a sibling's parked edits are merged under |
| M12 | Do not read branch and HEAD again under the locks: after a branch switch between the two phases, the wrong branch moves |

**Harness rows.** H1: replace the byte comparison with the outcome alone; M2 must still turn red through its own row. H2: a copy with an edited, a deleted and an ignored file that the tip does not touch must be
fast-forwarded, with those three unchanged. H3: the comparison itself uses bytes, mode and link target of every file, and `ls-files --stage` for the
index, because `git status` rewrites the index file; the helper of the first version decodes text and skips links.

## Observability

```yaml
liveness_signal:
  what: "Sentry info event, feature store-catch-up, op forwarded, tag host, extra duration_ms"
  cadence: "per copy that was brought up to the saved work"
  alert_target: "none; it is read by the runbook section, and proves that the step works on each host"
  configured_in: "apps/web-platform/server/store-catch-up.ts"
error_reporting:
  destination: "Sentry web-platform project (SENTRY_DSN), and the same line at error level in Better Stack"
  fail_loud: "op git-data-unavailable with reason copy_behind, copy_diverged or copy_update_failed; rule sentry_alert.git_data_unavailable mails the operator"
failure_modes:
  - mode: "a change of the user, a filter key or an unreadable reflog stops the fast-forward"
    detection: "reason copy_behind, tag cause local_change, filter_config or undo_unknown, sent by the server process that ran git"
    alert_route: "operator mail"
  - mode: "the two histories cannot be compared"
    detection: "reason copy_diverged; a failed deepen adds a WARN line with the git error's name and exit code"
    alert_route: "operator mail"
  - mode: "the merge was killed, a lock file stayed, or the branch did not reach the tip"
    detection: "reason copy_update_failed; WARN line that names which of the three, with the exit code or signal"
    alert_route: "operator mail"
  - mode: "the store cannot be reached"
    detection: "reason store_offline, store_frozen, host_unreachable or other, as today"
    alert_route: "operator mail"
  - mode: "session starts become slow"
    detection: "duration_ms of forwarded only; above 10 s at p95 the wait is redesigned (Q6c)"
    alert_route: "none; read with the runbook section before WORKTREE_CARRY_UNSAVED is set"
  - mode: "the card stays although the copy is up to date"
    detection: "WARN line with reason rescue_branch or other_branch_behind (R16)"
    alert_route: "none; the runbook has a row for each"
  - mode: "a user took back saved work"
    detection: "info event op undo_kept with user_id_hash"
    alert_route: "none; it is the measure for the issue of Q1"
logs:
  where: "Better Stack (container WARN and above), Sentry"
  retention: "as set for both today; no new store"
discoverability_test:
  command: bash scripts/betterstack-query.sh --since 24h --grep git-data-unavailable --limit 5
  expected_output: "git-data-unavailable"
  credentials_required: "Better Stack read connection (Doppler soleur/prd_terraform) - the reasons are only in private logs, and no public endpoint shows them"
```

## Architecture Decision (ADR/C4)

### ADR

All three are amendments in this PR; no new ADR.

- **ADR-358:** the header note and the sentence "Only a fresh clone fetches the saved work today"; a new paragraph on the step, its order of checks and its outcomes; D26(3) extended by the gap between the filter check
  and the merge; accepted: a fast-forward can run while another conversation works in the same copy; accepted: Q6(a), Q6(c), and the residuals named in R10, R13, R15 and R18;
  Q1 with the number of its issue.
- **ADR-068:** the second bullet, "Loading the saved work", in the addendum of 2026-12-30. It names all refs that are written: `refs/remotes/git-data/*` (pruned), `refs/remotes/origin/*` when more history is fetched, and
  the checked-out branch. It also records the time between this fetch and the write lease in `cc-dispatcher.ts` (R11).
- **ADR-348:** the marker can also be written at a session start in an existing copy, and the agent text depends on the cause and on a rescue branch.

### C4 views

`model.c4` (elements and all edges that touch `gitDataStore`, `github` and `sentry`), `views.c4` and `spec.c4` were read. People: the founder and the beta tester start sessions; both exist. External systems: GitHub (deepen)
and Sentry (alerts); both exist, with edges. Store: `gitDataStore`, reached by `claude -> gitDataStore` over the same private connection. No element, edge or access right is added. One description becomes incomplete: the
`claude -> gitDataStore` edge gets a sentence that a session start in an existing copy also fetches the user's saved work. Run the C4 tests afterwards.

### Sequencing

True as soon as the PR is deployed. Nothing is staged.

## Infrastructure, encryption, tasks

No new server, secret, store, connection, or scheduled task. The step uses the existing connections to the store and to GitHub. `issue-alerts.tf` changes in a comment only; its workflow applies on merge and plans no change.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Each of C1 to C7 ships with its named tests." [brief] | Phases 1 to 5; "Test Scenarios" | mapped |
| 2 | "ensure-workspace-repo.ts must stop reading the branch with `rev-parse --abbrev-ref HEAD`" [brief] | Phase 1 | mapped |
| 3 | "the ADR-358 note that a fast-forward can run while another conversation works in the same copy" [brief] | Architecture Decision | mapped |
| 4 | "register part B, the second ADR-068 bullet, the ADR-358 paragraph and the runbook section are in that PR, and the CLO has read the final text" [issue #15006] | Phase 6 | mapped |
| 5 | "the CPO has approved the card's text for a copy with a local file in the way" [issue #15006] | `cpo-ruling.md`, Phase 5 | mapped |
| 6 | "it is deployed on both web hosts" [issue #15006] | Post-merge criteria | mapped |
| 7 | "Decide in this PR whether a session's end should record an undo in the store, or open an issue for it with a measured size." [issue #15006] | Q1, Phase 7 | mapped |
| 8 | "section 5.3(a) of the Data Protection Disclosure names the status files" [issue #15006] | — | descoped — justification: published on 2026-12-31 by PR #15058; the brief says not to redo it |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phases 1 to 5 | asks 1 to 3 and 5 | asked |
| Phase 6 | asks 3 and 4 | asked |
| Phase 7 | ask 7 | asked |
| `cause` tag, lock wait, `ls-remote`, agent text per cause | — | inferred — justification: CTO ruling Q2 to Q5 and Q8; without them the texts are false or the deepen fails on real repositories |
| second lock, network queue, checks of R5 to R10, `syncPull` skip | — | inferred — justification: CTO ruling R3 to R18; the plan review showed a loss or a false card without each |
| `store-catch-up-state.ts` | — | inferred — justification: the agent text needs the cause without loading the git code |
| ADR-348, `model.c4`, second runbook, `.pen`, brief, tester template | — | inferred — justification: each states something that this change makes untrue |

### Split Assessment

- Subsystems touched: 5 — web server, chat text, Sentry comment, legal and architecture records, design and support files
- Planned files: 43 | Estimated changed lines: 1,700
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. The issue asks for the records in the same PR, and the register text applies from its merge. The code alone is about 10 files.

## Acceptance Criteria

### Before the merge

- [ ] Every row of "Test Scenarios" exists as a test and passes. The PR body lists M1 to M12 and H1 with the test that each one turned red.
- [ ] The real-git tests also pass in a container that prints `git version 2.47.3`.
- [ ] The full test suite and `tsc` pass; every census that changed has a new row with a reason.
- [ ] The card's title and body, and the three agent texts, equal the rulings: `cpo-ruling.md` for the card, the local-change text and the bridge, `cto-ruling.md` Q8 for "other causes". If one has to change, the CPO decides again.
- [ ] CPO conditions 1 to 6 hold, each with a named test. Condition 4 is one test from the file in the way to the card that is gone, with the new chat inside 60 s.
      Condition 4b is one test for a `knowledge-base/` file on the leader path: one turn, both versions kept, the bridge text, the agreed merge, a clean save, card gone.
- [ ] `git grep -n 'abbrev-ref' apps/web-platform/server/ensure-workspace-repo.ts` finds nothing.
- [ ] The register text, ADR-068, ADR-358, ADR-348, the three runbooks, the Sentry README and `model.c4` are changed. The CLO agent has read the final register text against the final code, and its answer is in the audit file.
- [ ] The runbook has a section "A session start that could not load the saved work": each reason and cause, each WARN reason of R16, who resolves a card that stays, Q6(a), stale lock files (the next deploy starts a fresh
      copy; what to do for a carried one), a killed merge (half-written `knowledge-base/` files may have been committed and pushed to GitHub; the whole version is in the saved work or on
      the rescue branch), how to read `forwarded` per host and `duration_ms`.
- [ ] The issue for Q1 was filed with `User-Impact:` and `Fix-Size:`, and its number is in ADR-358.
- [ ] `git diff origin/main...HEAD -- apps .github scripts | grep '^+.*WORKTREE_CARRY_UNSAVED'` prints nothing.
- [ ] In `git diff origin/main...HEAD -- apps/web-platform/infra/sentry/issue-alerts.tf` every changed line is a comment.
- [ ] The PR body has `Closes #15006`, and `Ref` for #14806 and #12870.

### After the merge

- [ ] Both web hosts run a build that contains the merge commit: the release run's `verify-peer-deploy` job for this or a later commit is green and not skipped, and `https://app.soleur.ai/health` reports a `build_sha` that
      contains it. If not, reopen #15006.
- [ ] One day after the deploy, a comment on #15006 has the Sentry counts of `forwarded` per host and of the three reasons. Zero is a valid count: `forwarded` needs a user who worked on both hosts.

## Test Scenarios

| Ruling | Rows |
|---|---|
| C1, R1, R2, R6 | tip in the log: nothing changes, no card, one `undo_kept`; amended saved commit, then a new chat: no deepen, card, alert or event; outage marker, undo, new chat: no card, also with the undo on another branch; another commit of `head..tip` in the log: `copy_diverged`; empty log; cut log; uncommitted deletion with, and without, a change to that file in the tip; the same with `ignoreStat`, assume-unchanged, the `S` bit alone, a real sparse copy, and a deletion on both sides |
| C2, R8, R9 | a changed `remote.origin.url`, an `insteadOf`, an `http.proxy` and a promisor remote never receive the token or a request, for `ls-remote` and for the fetch; the ref landed; a refusal is a failed deepen; a symbolic ref to the user's branch: it does not move, and the copy is then brought up to date |
| C3, R7 | a filter in the config, and in an included file, never runs; Git LFS is refused; `gpg.program` with `log.showSignature` never runs; the late-edit case (same size, same second) survives |
| C4, R12, R18, R20 | four parallel starts, two of them from a second copy of the module (shown to be different objects): one fetch, also for `local_change`, which has no 60 s reuse; no retry within 60 s and the card stays; an unchanged diverged copy deepens once; a failed deepen is tried again after 60 s; a run that throws does not block the next; the 45 s hold; the locks are free during a fetch that hangs; two members at once each get their own tip; a commit made between the phases is respected |
| C5, R16 | a tag named like the branch; detached, unborn, no stored branch: marker untouched, no old cause left; another local branch strictly behind: marker stays, one WARN line; a rescue branch: the same; two members, one fetch does not leave the other's tips |
| C6, Q8, R14, R15 | each cause has its text; an empty map and a new clone at the same path give the other text; no marker, no text; the bridge only with marker and rescue branch; two new chats with that branch give no second alert; `backup_failed` unchanged; a repeat alert within 60 s is suppressed, and a retry every 50 s still alerts again |
| C7, R13, R17 | a store outage still alerts after a copy reason; three fingerprints, none for a store reason; a killed merge is `copy_update_failed`, also at the next chat; one stub git that ends on SIGTERM, one that ignores it and leaves a lock, which stays |
| Q2, R5 | each git message; an absent tip object; each unfinished operation, with the parked edits still reachable; a lock is not a `local_change` |
| Q3, R4 | each lock file; one released within 2 s; `mergeoptions=--squash`; a branch lock that appears after the check; a sibling pull holds the git lock with parked edits: no merge, `copy_update_failed` after 15 s; an up-to-date copy does not wait for that lock |
| Q4 | a branch gone from GitHub while `feature/<same name>` exists; a branch that exists only here; more than 20 names; no maintenance process |
| Q6 | a branch deleted and made again; a normal new branch still fast-forwards; a copy made by the fresh-clone step still fast-forwards |
| Q7, R19 | the whole event of both ops: no breadcrumb, no user, the exact keys; a second start sends no second `undo_kept`; a host lookup that throws does not change the outcome |
| R3 | leader path, a `knowledge-base/` edit and a deletion in the way: not committed at the start; after the turn both histories are in the store |
| R10 | an erasure that starts and ends during the fetch: no marker; a disconnect during the fetch; an erasure during a slowed merge: no project file 1 s after both end, or the erasure reports a failure |
| R11 | lease refused, then a retry inside 60 s: a new fetch |
| Flag off | returns at once also while a lock is held; no git call, marker or event |

**How to test.** Fake only the clock (`toFake: ["Date"]`); faking `setTimeout` also stops the 2 s poll and the SIGKILL step. Reset the state map between rows, because it survives `vi.resetModules()`. Use the existing transport helper:
the local git runner forbids every protocol, `file://` included.

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Q1 to Q8 and R1 to R21 in `cto-ruling.md`. Q1 is an issue, not part of this PR.

### Legal (CLO)

**Status:** reviewed on the plan (`clo-plan-read.md`); the final read is Phase 6
**Assessment:** acceptable with its R1 to R3, which are accepted (CTO R10, R19). The published pages need no edit.

### Product/UX Gate

**Tier:** blocking (the UI rule matches `components/chat/chat-copy.ts`)
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo, soleur:product:spec-flow-analyzer
**Skipped specialists:** none. No new screen or component: the CPO ruled that the existing frames `RXXoE` and `AwGyI` in `knowledge-base/product/design/chat/git-data-unavailable-notice.pen` get the new text, and no
new wireframe is needed.
**Pencil available:** yes, existing file

## Legal

The GDPR gate's path rule matches no file here; it applies because of the threshold. No new column, vendor or transfer, so none of its checks fires. **This is not legal review.**

The register text is in `clo-plan-read.md`, sections 1 and 2. The CTO's second ruling changed the design after that read. Correct these places before the final read:

- "refuses … if a merge is unfinished": now also a cherry-pick, a revert, a rebase or a parked change (R5);
- an undo that is followed by new commits is also left alone without a notice, and sends no event (R1); an undo can now remove the marker (R2);
- `forwarded` no longer says whether more history was fetched (R21);
- no second alert while a rescue branch already holds the saved version (R14);
- the note in memory also holds a killed merge and the time of the last alert (R12, R13);
- a further fixed agent text exists (R14), and the local-change text speaks of teammates (R15);
- on the leader path the connected repository is not pulled after a refusal (R3).

## Risks and Sharp Edges

- A killed merge can leave half-written files. That is why the limit is 120 s and the signal is SIGTERM first. Later starts report `copy_update_failed` until the copy is current again or replaced; a restart of the process forgets that (R13).
- Neither workspace lock is re-entrant. The step must not call anything that takes one, and always takes them in the order permission, git.
- The step runs before the first answer of the agent. The chat page treats 45 s without a sign of life as stuck (`STUCK_TIMEOUT_MS`). The usual case is one short fetch.
- "Nothing was changed" is asserted by bytes and refs, not by the outcome's name.
- Store reasons keep one Sentry issue per op, so the all-clear of `git-data-luks-cutover-5274.md` stays true. Its list of reasons gets the three new ones, with a link to the new runbook section.
