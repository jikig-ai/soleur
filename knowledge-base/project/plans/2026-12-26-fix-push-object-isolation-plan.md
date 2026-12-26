---
title: "fix(approval): run the approved push from a private, complete object store"
type: fix
date: 2026-12-26
slug: fix-push-object-isolation
branch: feat-one-shot-14597-push-object-isolation
issue: 14597
closes: 14597
priority: p2
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# fix(approval): run the approved push from a private, complete object store

> Where this plan differs from the ADR-309 addendum of 2026-12-26, the addendum is right. The review of PR #14725 changed several points
> after this plan was written (rulings T39 to T71 and L5 to L10 in `decision-challenges.md`).

## Enhancement Summary

**Deepened on:** 2026-12-26
**Reviewed by:** CTO (38 rulings), CLO, CPO, architecture, TypeScript, simplicity, flow analysis, security, test design, observability, a claim check
against the code, and one advisor consult. The skill's "run every agent" step was narrowed to these
seats. A separate performance review and a data review did not run; Phase 0 measures the costs instead.

What the reviews changed:

1. Stop and session end now really end an approved push. The first version relied on a signal that does not fire on them.
2. "Nothing was pushed" is said when nothing was pushed. Today's sentence would have been untrue for every new refusal.
3. The copy needs one pass instead of two, and the limits cover memory, objects and two pushes at once.
4. The host's reap script changes in this PR, so the merge starts a second production write
   (`apply-deploy-pipeline-fix.yml`). See Operator Holds.
5. Four limits stay open as issues: knowledge-base sync, a general Stop, the approver's role during the wait, and alerting. The review
   added three (#14749, #14750, #14751).

## Overview

When an Owner approves a push, the server runs git from a directory of its own, but git still reads the commits and files from
the workspace. The server checks the workspace first and reads it afterwards. Those are two separate moments.

This plan makes them one. The server first copies the objects into a private directory, then re-imports the approved commit by
content hash, then checks that nothing is missing, and only then starts the push. The push reads the private directory and
nothing else. The workspace can change at any time after the copy without changing what is sent.

Part of epic #9601. The PR body closes #14597 and only references the epic.

Spec lacks valid `lane:`; defaulted to cross-domain (TR2 fail-closed).

## Operator Holds

- Hold: Operator-authorizes: HARD STOP BEFORE MERGE. This PR changes how an approved push works on a path that is on in
  production. It is not merged and auto-merge is not armed without the operator's typed go.
<!-- lint-infra-ignore start: describes an automatic CI apply that the merge starts; prescribes no human step -->
- Hold: Operator-authorizes: the same go must name a second production write. Merging also starts an automatic Terraform apply that
  updates the deploy script on both web servers (`apply-deploy-pipeline-fix.yml`, because `infra/ci-deploy.sh` changes). A go that does
  not mention it does not cover it.
<!-- lint-infra-ignore end -->
- Hold: Operator-authorizes: a live probe of the production sandbox. It is not part of this work and must not be run.

## The three stop conditions

| Condition | Answer | Evidence |
|---|---|---|
| A migration | No | No file under `apps/web-platform/supabase/migrations/` in the file lists below. No table, function or policy is touched |
| A new secret | No | No Doppler key, no GitHub secret, no Terraform variable. The push uses the installation token it uses today |
| Changes live approval behaviour | **Yes** | The brief assumed the `approval-queue` flag is off in production. The repository says it is on: ADR-309, addendum 2026-11-09 ("the flag is ON in production") and addendum 2026-12-23, item (h), plus the operator's decision of 2026-12-23 on #9601 to leave it on. Production was not queried for this plan. The push tool is offered where the workspace also has web access granted, a connected repository and a readable default branch (`ccPushPreconditionVerdict` in `cc-github-push.ts`). There, an approved push takes the new path from the first deploy |

The result: the pipeline stops before the merge.

**The legacy push is not touched.** The new form is used only when the tool is built with `requireGrant: true`, which is the Concierge
(cc) path alone (`cc-github-push.ts`). The older runner builds the same tool with `requireGrant: false`. Its pushes, including one an
Owner approved there, still read the workspace as before. That limit goes into the ADR. The legacy form is the `else` branch in `pushBranch` and the `hardened === undefined` arm in
`gitWithInstallationAuth`. Its arguments and environment stay as they are, pinned by `test/git-auth.test.ts`,
`test/push-branch.test.ts` and `test/push-branch-pinned.test.ts`, which this PR does not edit (AC15).

## Measured, read from code, unverified

ADR-309 item 9b(b) left two facts open. This is what can be said about them now.

| Question | Read from code | Measured locally | Still unverified |
|---|---|---|---|
| Can the agent sandbox write `<workspace>/.git`? | Yes. The write list is the workspace path, with no exception for the object store (`allowWrite` in `agent-runner-sandbox-config.ts`). The push tool also depends on the agent committing there | Yes, for a local sandbox with the same filesystem layout as the committed argv: a commit and a new file under `.git/objects` both succeeded | The running production sandbox was not probed |
| Are workspace paths guessable? | A path is a fixed root plus a random UUID (`workspacePathForWorkspaceId`), and sibling workspaces are masked. The id is not treated as a secret: members of a workspace know it | Not measurable without a second workspace | Nothing in this plan depends on the answer |
| Is the server's own push directory hidden from the sandbox? | The mask covers the two workspace roots. The server's HOME is not on it | A directory under HOME was readable, not writable, from the local sandbox. One under a masked root was not visible | Production not probed |

**Decision that follows:** the object store is treated as writable by the agent, path secrecy is never counted as protection, and
the private copy goes under a masked root.

## Research Insights

### Premise Validation

- #14597 is open. Its only linked PR is this branch's draft, #14725. `collision-precheck.sh 14597` found nothing else.
- The mechanism is not one ADR-309 rejected. Residual 7(a) of the 2026-11-06 addendum names it as open.
- Stale premise: the flag state, corrected above.
- The issue names a per-tenant uid or a mount boundary as alternatives. Both were put to the CTO (T1).

### Property List

- P1. What an approved cc push sends is exactly the approved commit and what it refers to, down to the recorded shallow boundary.
- P2. Every object that is sent was named by the hash of its content, in a store the agent cannot write, before the push starts.
- P3. The push starts only when nothing that the approved commit refers to is missing from that store.
- P4. The process that holds the token gets no path into the workspace: not in arguments, environment, working directory or files.
- P5. The private copy is bounded in size, memory, time and number, does not hold up other users, and is removed.
- P6. The private copy is not visible to an agent, lies on the encrypted volume, and is reached by account erasure.
- P7. An approved push that has not started ends when the user of that conversation presses Stop, a member is removed, the account is erased, the repository
  is disconnected or changed, the lease is lost, or the session ends. A lost connection does not end it.
- P8. The Owner is told the truth: "nothing was pushed" when nothing was, and what to do next.
- P9. The legacy push and the knowledge-base sync behave as before.

### Cut List

- A per-tenant uid (issue's alternative, P1): changes the ownership of every workspace. Not needed for P1 to P4.
- A separate reader sandbox (issue's alternative, P1): a possible later item, only for parsing workspace packs further away.
- The object-store walk before the push (P1): it checks paths nothing reads any more. The copy never follows or copies what the walk
  refused; an object that exists only that way ends as `object_closure_incomplete`.
- Extra roots such as remote-tracking refs (upload size): more agent-written input for a rare saving (T15).
- A feature flag (P1): it would keep the old form selectable. Rollback is a revert (T12).
- A second full copy after a repack (P1): one pass in the right order covers it (T26).
- A size listing before the copy (P5): a second pass over up to 250 000 files for an estimate (T23).
- Limits per stage (P5): one deadline is enough; the stage is still recorded (T30).
- A type for the staging directory (P4): a module-private function is enough (T29).
- A special rule at boot (P5): it could remove another process's live run (T30).
- `git fetch` between the two directories instead of the pipe (P2): no size bound, and a grandchild that a direct kill misses (T25).

### Prototype results

Throwaway scripts on synthetic repositories. Same results on git 2.56.1 and in the published product image (git 2.47.3, Node
24.23, committed seccomp profile, no network). The AppArmor profile was not exercised.

| Case | Result |
|---|---|
| Shallow clone with loose commits; fully packed; remote moved ahead of the clone; unreachable leftovers | Pushed. The remote `fsck` is clean, no alternate was set, and the workspace had been moved away before the push |
| No shallow file in the private store | Refused at import, so the validated copy of that file is needed |
| Copy order packs, loose, new packs, with a repack at each of three points (three repack commands, approved commit with and without a ref; host git 2.56.1) | Complete in all 18 cases |
| A referenced object is missing | Refused at import |
| An object whose bytes do not match its name | Refused at import (tree) or at the completeness check (file) |
| A directory replaced by a link during the copy | Refused |
| `.git` replaced during the copy | The held descriptor still read the original; pushed correctly |
| A pipe in the pack directory; over the size limit | Refused |

### Cost

| Step, on a 260 MB depth-1 clone of this repository (the largest known shape) | Time |
|---|---|
| Copy | 0.6 to 0.8 s |
| Import by content hash | 12 to 16 s; 20 s in the product image with one CPU |
| Completeness check | 0.05 s |
| Packing the whole store for the upload, product image, one CPU | 2.7 s (bar set by the CTO: 30 s) |
| Copy of 20 000 loose files | 0.6 s in 10 ms slices; 12 s when awaited one by one |

Memory: `index-pack` 28 MB, `pack-objects` 258 MB (the mapped pack). Under the ruled limit of 512 MiB of data per child (host git
2.56.1): a 100 MB file stored as a delta imports from 256 MiB up and is cleanly refused at 128 MiB; 1 GB of zeros imports, because git
streams large files. The product image was not measured for this limit; Phase 0 does it. Disk: about twice the store until the first copy is removed.
Small repositories take well under a second. Production CPU speed and production workspace sizes were not measured.

**Upload size.** Measured in the product image, objects sent today against the new form: never fetched 105/105, fetched and merged
3/3, branch already pushed 3/3, **fetched but not merged 5/105**. In that last case git no longer knows the newer remote commit and
sends the whole base. The same full upload already happens today in the first case.

**Turn timer.** The runner ends a turn after 90 s of silence. A 64 s in-process tool, run offline with the pinned SDK (0.3.321),
sent a heartbeat at 30 s and at 60 s, and `soleur-go-runner.ts` re-arms on each one. The CLI's idle limit for tool calls skips
in-process servers (read from the pinned binary). Phase 0 repeats this at 720 s, the longest run, with a bar of 40 s between heartbeats, because the browser
reports a stuck agent after 45 s (`STUCK_TIMEOUT_MS`).

### Learnings applied

- `security-issues/2026-10-27-exported-containment-primitives-must-self-validate.md`: a `/proc/self/fd/<n>` path goes stale when the
  descriptor closes. Keep the parent open for every child open, and check names inside the function.
- `best-practices/2026-11-03-file-system-race-beyond-open-once-proc-fd-reopen-and-held-fifo-handle.md`: size, type and bytes come from
  the same descriptor.
- `test-failures/2026-06-08-onofollow-symlink-test-target-must-be-inside-workspace.md`: aim the link test at a target an earlier check
  would accept, or the flag under test never runs.
- `2026-12-13-bwrap-0-byte-alternates-anchor-and-cross-bundle-globalthis-locks.md`: per-process state goes on `globalThis` under
  `Symbol.for`, because the server and Next bundles load separate copies.
- `test-failures/2026-10-05-a-reader-that-exits-early-flipped-three-suites-and-the-stub-had-to-read-too.md`: test the case where the
  second child exits first. No learning covers this pair of git commands in Node, so it gets direct tests.
- `2026-10-05-new-consts-in-mocked-modules-break-test-factories.md`: new exports go in new modules, not in heavily mocked ones.
- `engineering/2026-12-03-kb-semantic-stage3-hosted-singleton-art17-prune-and-flagsmith-env-guard.md`: erasure never follows a link at
  any level.
- `security-issues/2026-10-08-file-tool-tier-outside-bwrap-isolation-boundary-is-the-cli-process.md`: the agent's file tools do not run
  in the shell sandbox. Their path check confines them to the workspace, so the new directory is outside for them too (AC12).

Functional overlap in community registries: none found (names and descriptions only; nothing installed).

### Conventions

CI is the test gate; local runs stay targeted (`--only` rows, single files). Test fixtures are synthesized. Commit messages and
documents name the property that is added and nothing else. No public security claim.

## Stack Skills

- soleur:typescript-node (no detector; `tsconfig.json` present)
- soleur:nextjs-react (stack=nextjs, app_dirs=apps/web-platform, next_bundled_docs=present). No client or route file changes, so
  only its server-side guidance applies

## Proposed Solution

All paths below are under `apps/web-platform/`. Rulings T1 to T38 and L1 to L4 are in `decision-challenges.md` of this feature's spec directory.

### 1. The order of an approved push

1. Validate the approved sha (40 lowercase hex). Unchanged.
2. Register the run, then wait for a place (section 5).
3. Open the workspace, `.git` and `objects`, each relative to the descriptor before it. Read `shallow` through the held `.git`.
4. Copy packs, then loose objects, then list the packs again and copy the new ones, into `stage.git`.
5. Check that the approved sha is a commit in `stage.git`.
6. Import: `pack-objects` in `stage.git` feeds `index-pack` in `push.git`. The hash of the content gives each object its name.
7. Reduce `push.git/shallow` to the entries that are commits in `push.git`. Check there that the approved sha is a commit and that
   `rev-list --objects` from it finds everything. Only then is the store sealed.
8. Remove `stage.git`. Give back the process-wide place and the promised bytes.
9. Check that the workspace is still connected to the same repository. Write the askpass script, which holds no token.
10. Mint the token, with the run's abort signal and a bound of 60 s.
11. Check once more that the run was not ended, mark it as started, and start the push child: `handle.commitSha` from `push.git`, no
    alternate. These three happen in one synchronous block, with no `await` between them.
12. In a `finally`: remove the run directory, give back everything the run still holds, drop it from the registry. Each step runs even if
    the one before it throws, and giving back twice does no harm.

Steps 3 to 9 share one deadline of 240 s. A run that is ended stops at once in steps 2 to 10. No end event cuts off a push that has started
by an end event, because its outcome would be unknown; the abort signal never reaches the push child. This order applies to the sealed
form only. The legacy form keeps its order and gets no new bound.

### 2. Handle and environment (`server/git-hardened-env.ts`)

- `SealedPushStore`: `{ gitDir, commitSha, alternateObjectDirectory?: never }` with a brand. Only one function creates it, after step 7.
- `assertSealedPushStore(value)`: the brand, a 40-hex `commitSha`, and the exact shape
  `<WORKTREE_ROOT>/.soleur-push/run-<workspace uuid>-<uuid>/push.git`. It refuses any object with an `alternateObjectDirectory` key.
- One private environment body with two thin wrappers. `buildSealedPushEnv` has no alternate parameter at all and does not pass
  `TMPDIR`. `buildIsolatedGitEnv` keeps its result byte for byte.
- `approvedPushRoot()` uses `path.join` on the raw `WORKTREE_ROOT`. It throws for a relative root and for `/`.
- `approvedPushRunName(workspaceId, uuid)`: the one name builder, lowercase.

### 3. The copy (`server/approved-push-copy.ts`, new, `fs` only)

- Directories open with `O_RDONLY | O_DIRECTORY | O_NOFOLLOW`, always as `/proc/self/fd/<parent>/<name>`, with the parent held open.
  Precedent for the form: `openContainedDir` in `server/inngest/functions/_cron-community-publication.ts`. It is not reused, because it
  creates missing directories and falls back to joined paths. Here a host without `/proc/self/fd` refuses as `setup_failed`.
- `.git` that is a file or a link refuses as `git_dir_not_plain`, before anything else is opened. Copied files are created exclusively,
  without following links, mode 0600.
- Files open with `O_RDONLY | O_NOFOLLOW | O_NONBLOCK`, then `fstat` must say "regular file". Size and bytes come from that descriptor.
- Only object names are copied: two hex digits plus 38 hex digits, and `[a-z]+-<40 hex>.pack` with its `.idx`. Everything else,
  including `info`, stays behind. The target name is built from the checked name.
- An entry that vanished between listing and opening is skipped. Order (packs, loose, new packs) makes one pass enough (T26).
- The loop yields after 10 ms of work, and a single read is at most 1 MiB.
- `ENOSPC` becomes `disk_reserve`; `ELOOP`, `ENOTDIR` and a wrong file type become `object_store_redirect`; any other error becomes
  `setup_failed`.
- Every descriptor closes in a `finally`. `shallow` keeps its rules: at most 64 KiB, 40-hex lines.

### 4. The store (`server/approved-push-store.ts`, new)

`prepareApprovedPushStore(run, { workspacePath, commitSha }, overrides?)` returns the sealed handle with
`dispose(): Promise<void>` and the figures for the log line. `overrides` exists for tests, as in `createIsolatedPushDir(ws, limits)`:
limits, clock, free-space reader, spawn, and a hook between opening a parent and opening its child (as `beforeOpen` in the precedent).

- Placement: mode 0700. The workspace uuid is the workspace directory's name; another shape refuses as `setup_failed`. Only
  `.soleur-push` is created, never the root. An existing one must be a real directory with the server's owner and mode 0700. There is no fallback to HOME or a temp directory.
- It keeps `assertEnvPathsSafe`. That function and `agentWritableRoots` move to a small leaf, `server/git-env-paths.ts`, and are
  re-exported from the old place, so suites that mock `git-isolated-push-dir.ts` do not change.
- The two children: `pack-objects --revs --stdout --threads=1 --window=0 -q` with the sha on stdin, and
  `index-pack --stdin --threads=1 --max-input-size=<copied bytes + 512 MiB>`. Both run under `PRLIMIT_BIN --data=536870912`, with
  `core.bigFileThreshold=32m` in both server-written configs.
- Success is exit code 0 without a signal on both, awaited on `close`. Both children and all streams have an `error` listener, and
  stderr is ignored. On the first failure, the deadline or an end event, both get SIGKILL, followed by a wait of at most 2 s.
- One module-private runner executes every token-free git command in both directories. It takes a plain path and is not exported.
  It omits `TMPDIR` and puts the memory limit on every command that runs in `stage.git`. `rev-list` always has `--quiet`; only its exit
  code is used.
- `spawn` is imported lazily, as in `git-isolated-local.ts`, because existing suites mock `child_process`.
- The sha that git resolves must equal the approved one, as today.
- After a failed import, `rev-list --objects --quiet` in `stage.git` tells "something is missing" from "the import did not work".

Limits live in one exported constant object that the tests import.

| Bound | Value |
|---|---|
| Bytes | 2 GiB, counted as read (an object found in both forms counts twice) |
| Objects | the count in the headers of the copied packs plus the loose files. The value comes from Phase 0: the count at which steps 3 to 9 take at most 120 s |
| Entries | 250 000 (today's value) |
| Free space | 1 GiB is kept. At the start and every 64 MiB of disk use (small files counted as blocks): free space minus, for every running copy, its bytes plus 512 MiB for the import stays at or above 1 GiB (T41) |
| Memory | 512 MiB of data per child that has no token |
| Time | 240 s for steps 3 to 9; 60 s for the token; the push keeps its 120 s. Longest run with the queue: 12 minutes, plus the removal of the directory (at most about two minutes: two attempts of 60 s) |
| At the same time | 2 per process until the first directory is removed (at most 240 s; after a failed preparation also the time the removal takes); 1 per workspace and 1 per requesting user until the run directory is gone; a wait of at most 300 s |

### 5. The run registry (`server/approved-push-runs.ts`, new, a leaf without `fs`)

One object on `globalThis` under `Symbol.for("soleur.approvedPushRuns")` holds the runs, the queue and the promised bytes. The run's
own uuid, the one in the directory name, is its only key: for the entry, the place, the promised bytes and the directory. User,
conversation and workspace are fields that end events match on. One event ends every run that matches. Each run has one abort handle.

- Queue: in order of arrival. A run whose workspace or user already has a place waits, but does not block others behind it. A run that
  is ended or times out leaves the queue at once.
- End events, each calling the registry from where the event really happens:

| Event | Where | Ends the run |
|---|---|---|
| Stop | `abort_turn` in `ws-handler.ts`, by user and conversation | yes |
| Session end for any reason except `disconnected` (turn cap, idle, re-clone, auth failure) | `handleCcCloseQuery` in `cc-dispatcher.ts` | yes |
| Connection lost for 30 s | `handleCcCloseQuery`, reason `disconnected` | **no** |
| Account erased | `abortAllUserSessions` | yes |
| Member removed, role changed, or ownership moved | `abortAllWorkspaceMemberSessions`, before its early return, matched on user **and** workspace | yes |
| Repository disconnected, workspace erased | `abortAllSessionsForWorkspace` | yes |
| Write lease lost | the lease-loss callback in `cc-dispatcher.ts`; a normal release does not | yes |
| Shutdown | SIGTERM block in `index.ts` | yes, and no new run starts |

- Why not the existing `AbortController`: in the cc path it is aborted only while a Bash question is open or when the lease is lost.
- Every end event passes a closed cause: `stop`, `session_end` (with the close reason), `account_erased`, `member_change`,
  `repo_disconnected`, `workspace_erased`, `lease_lost` or `shutdown`. The first one wins. It goes into the log line as `ended_by` with the
  `phase`, and into the event.
- An ended run throws `ApprovedPushEndedError`, which wins over every other reason. The tool says that the push was stopped before it
  started and, when the user can recognise it, why (T46). It reports `consumedAborted` once with `path: "handler"` and no id.
- The registry is per process. An event handled on another host reaches the run only through the repository check in step 9, which
  also checks membership.
- Known limit: the approver's Owner role is checked when the approval is consumed, as today. This change lengthens the time between
  that check and the push from seconds to at most about 10 minutes. An approver who loses the role in that time does not end the run;
  step 9 covers the requester only. Follow-up issue 3.
- Known limit: after a lost connection nobody receives the result in the chat. The log line is the only record.

### 6. The repository check before the token (`server/connected-repo-revalidate.ts`, new)

The check that the read tools use in `cc-dispatcher.ts` (`current`, `changed`, `unverifiable`) moves to this module and both use it.
`changed` refuses as `repo_changed`. `unverifiable` is tried once more after 2 s, then refuses as `repo_unverified`. No token is
minted on either. The push always starts its own read and never joins one that is already running. `unverifiable` comes with a closed
cause (`degraded`, `timeout`, `installation_null`, `threw:<error class>`); a rejected check counts as `unverifiable`.

### 7. Refusals and texts

One place reports refusals, as today (`cc-push / isolated-dir-refused`, closed `reason`; `prepare_timeout` also has a closed `stage`).

| Reason | New | What the Owner should be told to do |
|---|---|---|
| `sha_invalid`, `commit_absent` | no | Today's "not available" text |
| `git_dir_not_plain`, `object_store_redirect`, `shallow_invalid` | no; new text (T47) | The git directory is in a form the server cannot push from. Trying again will not help, contact support |
| `object_closure_incomplete` | yes | `git fetch --refetch --no-filter origin <branch>` for the branch being pushed if it is already on GitHub, otherwise for the branch the work is based on; then commit the uncommitted changes that belong to the work (git may refuse a commit before the fetch), move the commits onto `FETCH_HEAD` with `git rebase --autostash` or `git cherry-pick`, not with `git reset` (`--abort` after a conflict that cannot be resolved), compare the result with the former commit, and ask the user whether to request a new approval. If a step fails, or the push is refused again, no further approval: support (T45, T61) |
| `object_store_too_large` | no; now also for bytes | Names the limits. `git gc` can help with the number of files. If the repository itself is larger, trying again will not help |
| `disk_reserve` | yes | The server is short of space. Try again later |
| `prepare_timeout`, stage `queue` | yes | The server is busy with other pushes. Try again in a few minutes |
| `prepare_timeout`, stage `copy`, `commit`, `import` or `closure`, with any one limit more than half used | yes | The repository is too large for this. Trying again will not help |
| `prepare_timeout`, any other case | yes | Preparation took too long. Try once more, then contact support |
| `object_import_failed` | yes | A problem on the server or a damaged file in the workspace. Try once more, then contact support (T68) |
| `setup_failed`, `env_path_unsafe` | no | A problem on the server. Try once more, then contact support |
| `repo_changed` | yes | The connected repository changed. No new approval in this conversation; check the connection and start a new one (T44) |
| `repo_unverified` | yes | The connection could not be confirmed. Try again in a few minutes |
| `mint_failed` (push class, not a refusal reason) | yes | GitHub access failed. Try again in a few minutes. `http_403` and `http_404`: check the GitHub connection; after connecting again start a new conversation; if the connection looks right, try again in a few minutes. `http_401`: a problem on the server (T43, T60) |

- Every failure before the push child starts ends with a new sentence: nothing was pushed, the approval is spent although the card
  still says it was released, tell the user both in plain words. Unless the text before it has its own instruction about another approval
  (`sha_invalid`, `commit_absent`, the unusable git directory, `object_closure_incomplete`, `repo_changed`, `prepare_timeout` over half of a limit, an end by
  `repo_disconnected`), it goes on: another push needs a new approval, do not call this tool again unless the user asks (T62, T63).
- `PUSH_FAILED_APPROVAL_SPENT` ("may or may not have been pushed") stays only for failures after the push child has started.
  `gitWithInstallationAuth` sets that fact when it spawns; nobody infers it.
- Before the push child starts, every failure maps to a static text. No raw error message reaches the chat, because the directory name
  contains the workspace id.
- Events carry enough to act on: `setup_failed` an errno or closed word, `object_import_failed` the child (`pack` or `index`) and its exit
  code or signal, `mint_failed` a closed cause (`http_401`, `http_403`, `http_404`, `http_5xx`, `network`, `timeout`, `other`) with no error object. When a run is ended during the token
  request, "ended" wins over `mint_failed`.
- Each reason gets its own Sentry issue: refusals use the fingerprint `cc-push, op, reason, stage`, push failures `cc-push, op, class`.
- `commit_check_failed` and `commit_check_timeout` become `object_import_failed` and `prepare_timeout` with stage `commit`.
- The final wording lives in the constants, not in this plan.
- `tool-labels.ts` gets one label for the push tool, so the chat says that the approved commit is being prepared and pushed.

### 8. Changed modules

- `git-auth.ts`: a new option key `sealed` next to `hardened`. Both together refuse, and a present key with the value `undefined` refuses,
  before the mint. The function resolves the directory and the environment builder once, before the mint, and uses only those.
- `push-branch.ts`: `prepareIsolatedPush` is replaced for the cc push. The push names `handle.commitSha`. This file prints the one log
  line in its `finally`, refusals included. The `else` branch is not edited.
- `github-tools.ts`, `cc-github-push.ts`, `cc-dispatcher.ts`: user, conversation and workspace id and the repository check reach the tool
  through a union on `requireGrant`: with `true` they are required, with `false` they are `?: never`. The arm types are exported.
  `buildGithubTools` keeps passing `false`, so the older runner does not change.
- `git-isolated-push-dir.ts`: header corrected, two functions moved. No behaviour change; the knowledge-base sync keeps using it.

### 9. Cleanup (`server/approved-push-reaper.ts`, new)

- One pass at boot and one every 15 minutes, with the same rule: remove `run-*` that is older than 30 minutes and not in the registry.
  The longest possible run is 12 minutes plus the removal, about 14; that relation is stated next to the constant. No host-identity condition, because the
  first container of a host starts without one.
- SIGTERM, first and in one synchronous step before `abortAllSessions()` and `drainCcQueriesForShutdown()`: refuse new runs, end the
  preparing ones with the cause `shutdown`, print the log line of every run, and send `push-failed-after-consume` with class `shutdown` for
  each push that has started. A run's own `finally` then prints no second line. Later in the same block: wait at most 2 s for the
  children and remove the directories. The process exits after 8 s, so a started push may be cut off with it; its outcome is unknown
  and the event says so.
- Account erasure: `reapWorkspaceTenantArtifacts` ends the runs of that workspace, waits for them inside
  `REAP_DEADLINE_MS` (also for a push that has started, which is not cut off), then removes `run-<id>-*`,
  including a name a failed erasure set aside. `isWorkspaceBeingReaped` stops a new run from starting for that workspace. A repository
  disconnect ends the run; the directory goes in the run's own `finally`.
- After a redeploy, a new container has its own directory. There the remover is `reap_worktrees_generations` in `infra/ci-deploy.sh`.
  Two of its cases already delete `.soleur-push`; the `probe_failed` case now does too (T19).
- Both wait for the run to settle, not only for its children. If a directory is still there at the deadline, erasure reports failure, so
  the reconciler tries again. Erasure reports through a new
  `approved-push` label in `workspace-reap-error.ts`, so the existing alert for a failed erasure covers it.
- Every tick prints one line: `removed`, `errors`, `held_stale` (older than 30 minutes but still registered) and `skipped` (the previous
  pass still runs). `errors`, `held_stale` or two skips in a row raise the Sentry event `approved-push-reaper-pass`.
- All removal is asynchronous. A link is removed as a link and never followed, also when `.soleur-push` itself is one.

### Attack Surface Enumeration

Every reader of workspace git data in a push, and what this PR does with it.

| Reader | After this PR |
|---|---|
| The copy (server process, no git) | Reads through held descriptors, copies bytes, parses nothing |
| `pack-objects`, the commit check and the diagnosis in `stage.git` | Parse workspace packs, under the memory limit. No token, no workspace path, allowlisted environment |
| `index-pack`, `rev-list` in `push.git` | Read the stream, then their own output. No token |
| The `shallow` file | Text written in the workspace. Format-checked, then reduced to commits that exist in `push.git` before the token exists |
| The push child (token) | Reads only files `index-pack` wrote and files the server wrote. It still parses commits and trees that the agent authored; they are checked by hash |
| The gate's read of HEAD (`workspace-head.ts`) | Unchanged |
| The legacy push, also when an Owner approved it there | Unchanged, still reads the workspace |
| Knowledge-base sync | Unchanged; follow-up issue |

## User-Brand Impact

- **If this lands broken, the user experiences:** the Owner approves a push on the card and the branch does not appear on GitHub. The
  agent says the push could not be prepared and the approval is spent, so the Owner has to approve again.
- **If this leaks, the user's data is exposed via:** a leftover copy of repository files in the server's push directory, or a push that
  carries files the Owner did not approve to the workspace's own connected repository.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** one push with content the Owner did not approve breaks the promise of the approval card, so one
  user is enough. ADR-309 uses the same tier.

Other ways this can hurt one user, each with its answer in this plan:

- The Owner presses Stop and the push goes out anyway: the run registry, tested from the real event (AC9).
- The Owner is sent to GitHub to look for a push that never started: the new ending (AC10).
- The Owner's repository can never be pushed and each try costs an approval: the size text says that trying again will not help.
- The Owner locks the phone after approving: the push continues (AC9).
- The Owner presses Stop before the push starts: nothing is pushed, the approval is spent, and the text names Stop.
- A release or restart in the up to 10 minutes before the push starts: nothing is pushed and the approval is spent. The chat may get no
  message; the log line with outcome `shutdown` is the record. Accepted under "Risks & Mitigations".
- Two pushes of other users hold both places, or their copies hold the free space: the Owner is told that the server is busy or short of
  space and can try again later (`prepare_timeout` in the queue, `disk_reserve`; T24, T34).
- Every other end event (a session end, a member change, a disconnected repository, a lost lease) and every other refusal, also the ones
  that no new approval cures (missing content, an unusable git directory, a changed repository), also spends the approval without a push:
  the text names the reason when the user can recognise it, and the next step (the tables in sections 5 and 7).
- The advice for missing content rewrites commits that GitHub already has, and the next approval ends in a rejected push: the text names
  the pushed branch first, so commits on GitHub keep their ids. A real-git test covers it.
- The Owner approves a card for a protected branch or a forced push: it is refused as `input_invalid` after the approval, as before this
  change, and the text says why.
- The session ends after the approval is used and before the tool runs: the approval is spent and nothing is pushed, as before this
  change.
- A push that did start is rejected by GitHub or times out: the text says that the branch may or may not have been pushed (follow-up
  #14751). A restart that cuts it off leaves the outcome unknown, and the chat may get no message.
- GitHub does not give the server access: nothing is pushed, and the text says whether waiting or the connection settings help (T43).

What gets worse, stated plainly: a workspace with more than 2 GiB of objects, or a volume with little free space, can push today and
would be refused. A push from the largest known repository takes about 15 to 20 s longer. The worst case is 12 minutes: 300 s of
waiting, 240 s of preparation, 60 s for the token and 120 s of push, plus the removal of the directory (at most about two minutes).

## Observability

```yaml
liveness_signal:
  what: "one outcome line per approved push that passed the grant check, `approved_push`, and one `approved_push_started` line before the input is checked and the run registers, so a killed process shows as a start without an end; the outcome line has outcome (pushed, refused, ended, shutdown, push_failed), reason or class, size and object buckets, queue time, stage times and push time; and one `approved_push_reaper` line per pass"
  cadence: "per approved push; per 15 minutes for the reaper"
  alert_target: "Better Stack Logs source for the web hosts; Sentry issue for every refusal and for a stale directory"
  configured_in: "apps/web-platform/server/push-branch.ts and apps/web-platform/server/approved-push-reaper.ts"
error_reporting:
  destination: "Sentry web-platform via SENTRY_DSN, feature cc-push, ops isolated-dir-refused, push-failed-after-consume, isolated-dir-dispose-failed, approval-consumed-aborted; feature approved-push-reaper, op approved-push-reaper-pass"
  fail_loud: "a refusal is a Sentry event with a closed reason and an error result to the agent; nothing is pushed"
failure_modes:
  - mode: "the private copy cannot be made or imported (object_import_failed, setup_failed, disk_reserve, env_path_unsafe)"
    detection: "layer 2, Sentry event isolated-dir-refused with reason and errno, child or exit; layer 3, Vector to Better Stack for the line"
    alert_route: "Sentry web-platform issue stream"
  - mode: "the workspace content is not usable (object_closure_incomplete, commit_absent, git_dir_not_plain, object_store_redirect, shallow_invalid, sha_invalid) or the input is refused (input_invalid)"
    detection: "layer 2, Sentry event isolated-dir-refused with reason; layer 3, Vector to Better Stack for the line"
    alert_route: "Sentry web-platform issue stream"
  - mode: "preparation or the queue runs out of time (prepare_timeout)"
    detection: "layer 2, Sentry event isolated-dir-refused with stage queue, copy, commit, import, closure or repo_check; layer 3, Vector to Better Stack for the line"
    alert_route: "Sentry web-platform issue stream"
  - mode: "a repository that could push before is over a limit (object_store_too_large)"
    detection: "layer 2, Sentry event isolated-dir-refused; the size bucket shows that a store is over the limit, not by how much; layer 3, Vector to Better Stack for the line"
    alert_route: "Sentry web-platform issue stream"
  - mode: "the repository changed or cannot be confirmed (repo_changed, repo_unverified)"
    detection: "layer 2, Sentry event isolated-dir-refused with reason and the closed cause; layer 3, Vector to Better Stack for the line"
    alert_route: "Sentry web-platform issue stream"
  - mode: "GitHub access fails before the push (mint_failed)"
    detection: "layer 2, Sentry event push-failed-after-consume with class mint_failed and the closed cause; layer 3, Vector to Better Stack for the line"
    alert_route: "Sentry web-platform issue stream"
  - mode: "the larger first upload hits the 120 s limit"
    detection: "layer 2, Sentry event push-failed-after-consume with class timeout, and the push time in the line; layer 3, Vector to Better Stack for the line"
    alert_route: "Sentry web-platform issue stream"
  - mode: "a run is ended or the server stops"
    detection: "layer 2, Sentry event approval-consumed-aborted with ended_by and phase, and the line with outcome ended or shutdown (at a shutdown the line is the sure signal: the event is sent only when the removal ends in time); layer 3, Vector to Better Stack for the line"
    alert_route: "Sentry web-platform issue stream"
  - mode: "a directory is left behind"
    detection: "layer 2, Sentry event isolated-dir-dispose-failed when a push cannot remove its own directory (a removal that a shutdown cuts off is left to the reaper, after a redeploy to the host reap); approved-push-reaper-pass with errors or held_stale later; layer 3, Vector to Better Stack for the line"
    alert_route: "Sentry web-platform issue stream"
  - mode: "account erasure cannot remove a run directory"
    detection: "layer 2, Sentry event the existing op workspace-tree-erasure with the label approved-push, which has an alert rule; layer 3, Vector to Better Stack for the line"
    alert_route: "existing Sentry alert rule"
  - mode: "the host reap cannot delete a kept directory"
    detection: "layer 2, Sentry event the existing op workspaces-luks-drift from ci-deploy, which has an alert rule; layer 3, Vector to Better Stack for the line"
    alert_route: "existing Sentry alert rule"
logs:
  where: "container stdout, shipped by Vector to Better Stack Logs"
  retention: "the retention of that Logs source; Sentry default for events"
discoverability_test:
  command: grep -m1 -o approved_push_reaper apps/web-platform/server/approved-push-reaper.ts
  expected_output: approved_push_reaper
```

**Until follow-up issue 4 is done, these events are recorded in Sentry but page nobody.** The person who asked for the push sees each
failure in the chat. The two exceptions in the list have an alert rule today.

The lines and every new event carry no workspace id, path, branch, repository or commit. The grep only shows that the source has the line;
that it is printed is AC14. The fields tell the competing causes apart in one event: too big, too slow (and where), out of disk,
content missing, ended by a person, or git failed. Exit code 128 means missing content or the memory limit; the line does not tell them
apart (T69).

Both lines are plain text (`approved_push outcome=... stage=... {}` and `approved_push_reaper removed=... {}`), written with `process.stdout.write`, never through the logger. The
filter `app_container_warn_filter` in `infra/vector.toml` drops JSON lines below warning level and keeps lines that are not JSON. A
logger line at info level would never arrive. The closest precedent is `dsar_export_temp_reaper host=... removed=...`. The host field of
that line is left out here, because Vector adds the host. The closing ` {}` makes Vector's
grouping step end the row at once, so no later line is glued to it; a test pins it. The search term for pushes is
`approved_push outcome=`, which matches neither the start line nor the reaper's line. The sealed form does not write today's success log
with branch and repository.

## Encryption Posture

```yaml
at_rest:
  - store: "run directories under <WORKTREE_ROOT>/.soleur-push on hcloud_volume.workspaces_luks and hcloud_volume.workspaces (short-lived; no new volume)"
    mechanism: luks
    symmetric_key_bits: 256
    pqc_status: symmetric-256-grover-safe
    evidence: "scripts/encryption-posture-ledger.json, stores hcloud_volume.workspaces_luks and hcloud_volume.workspaces; container mount in apps/web-platform/infra/ci-deploy.sh, anchor WORKTREE_HOST_ROOT"
    defends_against: "a seized or returned disk, or a raw copy of the volume, holding the temporary repository objects"
    does_not_defend: "a process on the running host with the server's uid, which reads the opened volume; that is what placement under a masked root and removal after use are for"
    disclosed_as: not-publicly-claimed
    live_verification: available
in_transit: []
```

No new connection. The push goes to the same GitHub address over the same transport. The directory's old place, HOME on the container
layer, is also on an encrypted disk (ledger row `web_host.container_writable_layer`). The move is about who can read it, not about
encryption at rest.

## Task Design

```yaml
tasks:
  - task: approved-push-reaper (an interval inside the web server process)
    trigger: "server start, then every 15 minutes in the same process"
    services: "reads and deletes only run directories under <WORKTREE_ROOT>/.soleur-push; writes one stdout line; Sentry on an error or a stale directory"
    next: "nothing"
    human_reentry: "it needs no one; it stops with the process, and a revert of this PR removes it. An error reaches Sentry with a count and no path"
    dedupe: "each container has its own directory; inside one process a pass that is still running makes the next tick skip; a directory in the run registry is never touched; deleting a directory that is already gone counts as done"
    source_dedupe: "not a ticket source"
```

Why not an Inngest function, the default for scheduled work (ADR-033): the directory exists only inside one container, and an Inngest run
can land on any host. The DSAR export reaper has the same shape for the same reason.

## GDPR / Compliance

The gate applies: the change makes a new short-lived copy of workspace content. The CLO agent ruled on it (L1 to L4).

- **Register (L1).** One append-only amendment to `knowledge-base/legal/article-30-register.md` under PA-2, after the 2026-12-26
  amendment for #14696. Older text is not edited. It covers purpose, people, data, recipients, retention, security measures, export and
  the events that reopen it. The text is in the "Register text" section of this plan. PA-36, PA-38 and PA-39 do not change.
- **Public texts (L2).** No change to the Privacy Policy, GDPR Policy or DPD. Same data, purpose, host, processor and recipient.
- **Kept generations (L3).** Closed in this PR (T19). The public texts give a latest time for the deletion of a deleted workspace's
  copies, and this copy must not outlast it.
- **Conditions (L4).** No fallback location; lowercase id; erasure test with a link and with another workspace; no path or raw id in
  reports; every figure in the register text checked against the merged code; neutral wording and no public security claim.

This is an internal review of draft material, not legal advice.

### Register text

The text is in `knowledge-base/legal/article-30-register.md` under PA-2, "2026-12-26 AMENDMENT (#14597, PR #14725". The copy that stood here
was removed when rulings L5 to L7 changed it.

The sweep sentence differs from the CLO's draft, which described a removal at every server start. T30 changed that rule to age only.

## Architecture Decision (ADR/C4)

### ADR

A dated addendum to ADR-309, no new record (T18). It states:

- the decision, T1 to T38, and which alternatives were rejected or left for later;
- that it closes residual 7(a) of the 2026-11-06 addendum, and corrects 7(b): a killed server can now leave repository bytes, bounded by
  the reaper;
- the facts on item 9b(b) in the three classes of the table above, with the production probe still not run;
- the measurements, the upload cost, and that the network leg was not measured;
- the limits that remain: an approver who loses the Owner role during the wait does not end the run; the legacy runner's push still reads the workspace; the registry is per process; after a lost connection
  the result reaches only the log; staging still parses workspace packs in the server's namespace, without the token;
- the follow-up issues, and which flip items stay open. It discharges item 9b residual (a) and nothing else.

Forward pointers go at flip item 9b, at items 1, 3 and 7 of the 2026-11-06 addendum, and at the line in the 2026-12-23 addendum that
names #14597. ADR-338, which lists what erasure
removes, gets a dated pointer. Earlier text is not rewritten. The flip checklist is mirrored in
`knowledge-base/project/specs/archive/20261029-164429-feat-hitl-approval-queue/flag-create-handover.md`; the pointer goes there too.

### C4 views

One sentence changes. In `model.c4`, the description of `erasureReconciler` lists what erasure removes; the approved-push directories
join that list. `model.likec4.json` is regenerated with `plugins/soleur/scripts/render-c4-model.sh`.

Checked against `model.c4` (elements and the relations of the parts involved), `views.c4` and `spec.c4`: the human actor (`founder`,
the Owner), the external system (`github`), the containers (`webapp`, `engine.claude`), the stores (`workspacesVolume`,
`approvalStore`) and the relations `claude -> github`, `hetzner -> workspacesVolume` and `engine -> approvalStore` stay true. The new
directory is inside the web app container on a volume that is already modelled, so there is no new element, relation or view.
`c4-count-parity.test.sh` counts none of the changed text; it runs in CI.

### Sequencing

The ADR text is written in this PR and is true on merge.

## Guard Contract

Threat model for both guards: a later change to this code that drops a step by accident. They do not claim to resist an author who
edits the guard together with the code.

### Guard 1 — an approved cc push reads only the private, complete store

**Property.** For a push built with `requireGrant: true`, the process that holds the installation token is started only for a private store in
which every object reachable from the approved commit, down to the recorded shallow boundary, was named by the hash of its content;
that process has no path into the workspace; and no token is minted for a run that was ended or whose repository changed.

**Assembly.** (1) `github-tools.ts` has the only call of `pushBranch`. (2) `pushBranch` is the only caller of `gitWithInstallationAuth` with
the `sealed` key; the census records it as its own arm, next to the `hardened` arm of `kb-sync-publish.ts`. (3) One function in
`approved-push-store.ts` creates a sealed handle, after the completeness check. (4) `buildSealedPushEnv` is the only environment builder
for that child. (5) The copy module is the only reader of workspace object files for this push. (6) The registry is the only source of
end events, with the callers in the table of section 5.

**Mutation matrix.** Rows in `test/approval-guard1-mutation.test.sh`, one id each. The killing suite is a fast one in every row, because the
battery does not judge the real-git suite. Copy = `approved-push-copy.test.ts`, Store = `approved-push-store.test.ts` (stub children),
Env = `git-auth-hardened-env.test.ts`, Push = `push-branch-hardened.test.ts`, Runs = `approved-push-runs.test.ts`.

| # | Mutation | Killed in | Expected |
|---|---|---|---|
| APS1 | a directory opens without the no-follow flag | Copy | RED |
| APS2 | a file opens without the no-follow flag | Copy | RED |
| APS3 | a child opens by joined path instead of the held parent | Copy (hook) | RED |
| APS4 | the "regular file" check is removed | Copy | RED |
| APS5 | the name filter accepts any name | Copy | RED |
| APS6 | the sealed environment sets the alternate variable | Env | RED |
| APS7 | the store is sealed without an import | Store | RED |
| APS8 | the exit code of `pack-objects` is ignored | Store (exact reason) | RED |
| APS9 | the exit code of `index-pack` is ignored | Store (exact reason) | RED |
| APS10 | the completeness check is skipped | Store | RED |
| APS11 | the shallow file is not reduced to commits in `push.git` | Store | RED |
| APS12 | a handle with an alternate key is accepted | Env | RED |
| APS13 | a handle whose path ends in `stage.git` is accepted | Env | RED |
| APS14 | the token is minted before the handle check | `git-auth-hardened.test.ts` | RED |
| APS15 | the byte limit is lifted | Copy | RED |
| APS16 | the free-space reserve ignores the other running copy | Store | RED |
| APS17 | `object_closure_incomplete` and `object_import_failed` swap their text | Push | RED |
| APS18a | no removal after a failed preparation | Push | RED |
| APS18b | no removal after the push | Push | RED |
| APS19 | the check before the token request is removed | Push | RED |
| APS20 | the push names `HEAD` instead of the handle's commit | Push | RED |
| APS21 | the directory is placed under HOME | Env | RED |
| APS22 | the registry is kept in a module variable | Runs | RED |
| APS23 | the second pack listing is removed | Copy (hook) | RED |
| APS24 | `pushBranch` uses the old creator and the `hardened` key again | Push | RED |
| APS25 | a token is minted when the repository check says `unverifiable` | Push | RED |
| APS26a | a failure before the push child gets the "may or may not" ending | `github-tools-push-grant.test.ts` | RED |
| APS26b | the "started" fact is set before the mint | Env | RED |
| APS26c | an end event during the mint is ignored | Env | RED |
| APS27a | one workspace can take both places | Runs | RED |
| APS27b | one user can take both places | Runs | RED |
| APS28 | a place is not returned when removal throws | Push | RED |
| APS29 | the memory limit is dropped from a child's arguments | Store | RED |
| APS30 | the object limit is lifted | Store | RED |
| APS31 | a second run with the same user, conversation and workspace replaces the first in the registry | Runs | RED |
| APS32 | the process-wide place is held until the end of the push | Runs | RED |
| APS33 | the shutdown line is printed after the session drain, or twice | `server-index-boot-pin-line.test.ts` | RED |
| APE1 | Stop does not end the run | `server/ws-handler-approval.test.ts` | RED |
| APE2 | a session end does not end the run | `cc-dispatcher-checkpoint-on-disconnect.test.ts` | RED |
| APE3 | a lost connection ends the run | `cc-dispatcher-checkpoint-on-disconnect.test.ts` | RED |
| APE4 | account erasure does not end the run | Runs | RED |
| APE5 | member removal returns early before it ends the run | `abort-workspace-member-sessions.test.ts` | RED |
| APE6 | repository disconnect does not end the run | Runs | RED |
| APE7 | lease loss does not end the run | `cc-dispatcher-real-factory.test.ts` (needs a new harness for the lease callback) | RED |
| APE8 | a new run starts after SIGTERM | `server-index-boot-pin-line.test.ts` | RED |
| APE9 | a member event ends another member's run | `abort-workspace-member-sessions.test.ts` | RED |

The review of PR #14725 added these rows:

| # | Mutation | Killed in | Expected |
|---|---|---|---|
| APS34 | `push.git` names the workspace store as an alternate after the seal | Store | RED |
| APS35 | the process-wide place is not given back after the seal | Push | RED |
| APS36 | the server's own paths are not checked | Store | RED |
| APS37 | `.git` opens by joined path | Copy (hook) | RED |
| APS38 | a second caller of `pushBranch` | `census-git-push-sites.test.ts` | RED |
| APS39 | a second maker of a sealed handle | Store | RED |
| APS40 | a full disk during the import reads as a server problem | Store | RED |
| APS41 | the children are not first to go when memory runs out | Store | RED |
| APS42 | small files never reach a free-space check | Copy | RED |
| APS43 | the first import child is left waiting when the second cannot start | Store | RED |
| APS44 | the preparation deadline runs into the token request | Push | RED |
| APS45 | a shutdown replaces the first cause of an ended run | Push | RED |
| APS46 | an unusable git directory reads as an absent commit | Push | RED |
| APS47 | the dispatcher answers "current" without reading the connection | `cc-dispatcher-real-factory.test.ts` | RED |
| APS48 | the end event carries the workspace id | `github-tools-push-grant.test.ts` | RED |
| APS49 | a run directory is removed inside the server process | `approved-push-remove.test.ts` | RED |
| APS50 | a refusal by GitHub reads as "try again" | Push | RED |
| APS51 | refused input is not reported | Push | RED |
| APS52 | the process exits before the directories are gone | `server-index-boot-pin-line.test.ts` | RED |
| APS53 | the removal of the first directory ignores the end of the run | Store | RED |
| APE10 | a role change does not end the run | `member-rpc-caller-override-wrapper.test.ts` | RED |
| APE11 | the removal of a member does not end the run | `member-rpc-caller-override-wrapper.test.ts` | RED |
| APE12 | an ownership transfer does not end the run | `transfer-ownership-wrapper.test.ts` | RED |

The battery already stops when its own total differs from the declared one, so the guard on the guard exists.

### Guard 2 — no private copy outlives its use by more than the stated time

**Property.** Every `run-*` directory under `approvedPushRoot()` is removed at the end of its push. If the process stopped early, it is removed within 45 minutes by the
reaper of the same container, at the redeploy by the host reap, or by the erasure of its workspace, whichever is first. Exception: a copy in an earlier storage
generation whose redeploy failed (#14749). The reaper skips a
directory that a live run holds; shutdown and erasure end the run first and then remove. No removal follows a link.

**Assembly.** One root (`approvedPushRoot()`) and one name builder, used by the writer and by every remover: the `finally`, the reaper, the
SIGTERM block, `reapWorkspaceTenantArtifacts`, and `reap_worktrees_generations` in `infra/ci-deploy.sh` (the literal is pinned by
`ci-deploy-marker-literal-parity.test.ts`). Exception, already in the register: a failed delete or an unreadable directory on the host.

**Mutation matrix.**

| # | Mutation | Killed in | Expected |
|---|---|---|---|
| APR1 | the age check is removed | Reaper | RED |
| APR2 | the "a live run holds it" check is removed | Reaper | RED |
| APR3 | a link is followed on removal | Reaper | RED |
| APR4 | the reaper stops after the first entry (two stale entries, both must go) | Reaper | RED |
| APR5 | the erasure hook matches another workspace's id | Erasure | RED |
| APR6 | the erasure hook is not called for account erasure | Erasure | RED |
| APR7 | erasure removes the directory without ending the run first | Erasure | RED |
| APR8 | a new run may start while its workspace is being erased | Runs | RED |
| APR9 | `.soleur-push` is dropped from one case of the host reap (the row edits `marked`; the parity test compares all of them) | `ci-deploy-marker-literal-parity.test.ts` | RED |
| APR10 | erasure skips a copy that failed erasures set aside twice | Erasure | RED |
| APR11 | a shutdown removes the directory of a push that is still ending | Reaper | RED |

Reaper = `approved-push-reaper.test.ts`, Erasure = `workspace-tenant-artifacts-reap.test.ts`. The battery runs only vitest files, so the behaviour
of the host reap itself is tested outside it, in `worktrees-luks-deploy.test.sh` (fixture 7i).

**Constraint-first remediation.** What types can express is a type: the sealed form has its own key and refuses an alternate field at compile
time. The rows cover what types cannot express.

## Downtime & Cutover

No serving surface goes offline beyond an ordinary release. There is no Terraform resource change, no migration and no host replacement.
The web release swaps the container as every release does. The Terraform apply delivers the deploy script to each host and restarts no
app container, unless the host's seccomp profile has drifted from the committed one, which that workflow repairs with one swap. What a release does cost: an approved push that is still preparing ends, and its approval is spent (Risks).

Order between the two: the script and the app can arrive in either order. An older script with the new app keeps a leftover only after a
killed server and a later deploy whose probe fails. A newer script with the older app finds nothing to delete.

**Network path of that apply (read from the workflow file and run history, 2026-12-26).** The script reaches web-1 by HTTPS through the
Cloudflare Tunnel; the web-2 copy uses SSH through the same tunnel, not the public firewall. No firewall rule changes. The last four runs
on push (2026-12-18 to 2026-12-24) succeeded. Not verified: reachability of web-2 at merge time. If web-2 is down, the job fails before it
changes anything, and AC23 stays open.

## Test Architecture

- Copy, store, registry, environment and reaper each have a fast suite. The store suite uses stub children and the overrides.
- `test/approved-push-store-real-git.test.ts` (integration, real git, local bare remotes) holds the property tests of AC1 to AC5. Each
  has a control arm that runs the previous form on the same fixture and must show the difference, so a test that cannot fail is visible.
- End events are tested from the event itself (the WebSocket frame, `closeCcConversation`, the disconnect route's function), never by
  aborting a signal that the test made.
- One fixture helper gives every push suite a workspace with a UUID name and a private `WORKTREE_ROOT`.
- On a system without `/proc/self/fd` the Linux-only suites skip visibly. In CI a required variable turns the skip into a failure, as
  `LIKEC4_REQUIRED` does in `c4-render-tenant-config.test.ts`.
- Waits of 2 s, 240 s and 300 s use a fake clock. The 100 MB file is measured in Phase 0; CI uses a small delta and a lowered limit, and
  shows that the same fixture imports at the normal limit.
- The old `leftovers()` helper reads HOME and returns an empty list when the directory is absent, so it would pass without looking. It
  reads the new root, and the test first shows that the directory existed during the run.
- The shared fixture contains no git helper, so using it does not change which vitest project a suite belongs to.

## Implementation Phases

### Phase 0: Preconditions (no code)

1. Repeat the heartbeat measurement with a 720 s in-process tool in the product image, offline. Condition: no gap above 40 s. If it
   fails, set preparation to 60 s and the queue to 15 s, and record the refusal of large repositories in the ADR (T16).
2. Repeat the memory measurement in the product image. Condition: a 100 MB file stored as a delta imports within 512 MiB. If it fails,
   use 768 MiB and one import at a time (T27).
3. Measure a store at the byte, entry and object bounds together, in the product image with one CPU. The object limit is the count at which
   steps 3 to 9 take at most 120 s, half of the deadline. If that cannot be measured, take the largest count that was measured (T35).
4. Merge `origin/main`. Re-read the battery totals, the ADR addenda, the census rows and the register anchor.
5. Load `soleur:typescript-node`.

### Phase 1: Copy, import, seal (commit 1)

1. Fixture helper. Then the tests for environment, registry and copy; see them fail; then the modules.
2. The store suite with stub children: the second exits first, the first fails late, both hang, one never exits, the run is ended, the
   spawn fails. Then the real-git property tests. Then `approved-push-store.ts`.
3. Add the modules to `CENSUS_ONLY` in `host-git-consumers-real-git.test.ts` and new repo-wide suites to `repo-wide-suites.ts`.

### Phase 2: Switch the approved push (commit 2)

1. `git-auth.ts` with the `sealed` key, then `push-branch.ts` with the log line. Rewrite the affected cases in the hardened suites and
   add the census arm.
2. Run the untouched legacy suites.

### Phase 3: End events, repository check, texts (commit 3)

1. Tests from the real events, then the registry calls listed in section 5.
2. Move the repository check to its module, use it in both places.
3. The new ending, the reason texts and the tool label. Test the remedy for `object_closure_incomplete` once from start to end.
4. A test pins that the `approved_push` line is not JSON and carries no identifier.

### Phase 4: Cleanup and erasure (commit 4)

1. Reaper, erasure hook, SIGTERM order and wiring, each after its test.
2. `infra/ci-deploy.sh`: `.dsar-export-*)` becomes `.dsar-export-*|.soleur-push)` in both `case "$n"` arms, with the header comment, the two
   fixtures (7e2 and 7i) in `worktrees-luks-deploy.test.sh`, and the literal in the parity test. Only 7i can be red first; in the case of 7e2 a real `.soleur-push` is already deleted today.

### Phase 5: Battery (commit 5)

1. Re-anchor the rows whose text changed (`G1-ISO*`, `G1-HD*`). Delete a row only when its guard is gone, and say so in the row history.
2. Add the APS, APE and APR rows. Run them with `--only`, then `--check-anchors` over all rows.
3. Move every mirror of the totals together: the battery file (declared total, minimum, killed, checks, per-file floors),
   `.github/workflows/ci.yml`, `.github/workflows/main-health-monitor.yml`, `scripts/test-all-webplat-gate.test.sh`,
   `plugins/soleur/test/main-health-monitor-workflow.test.sh`, `plugins/soleur/test/scripts-shard-totality-mutations.sh`,
   `plugins/soleur/test/ci-webplat-mutations-skip.test.sh`. Every new judge file needs a floor.
4. Re-tile the three CI arms so that none comes near its 20-minute limit. Rows that move with `git-env-paths.ts` change their file field.

### Phase 6: Records and wording (commit 6)

1. ADR-309 addendum and pointers, the ADR-338 pointer, the archived handover pointer, the C4 sentence and its regenerated JSON, the
   Article 30 amendment.
2. Correct the two module headers that still say "unverified" or "not covered" (`git-hardened-env.ts`, `git-isolated-push-dir.ts`).
3. The wording leftovers of issue comment 8068206766:
   - `server/approval/grants.ts`, comment above `WORKFLOW_APPROVAL_SPENT`: the text suggested in the comment.
   - The archived 2026-12-25 plan: section 4, the sentence about refusals; the "different" and "not confirmed" bullets become pointers to
     the constant; AC16 says three issues (#14689, #14690, #14695).
   - The 2026-12-25 learning: "All fifteen quotes were corrected" becomes a sentence that is true, with the two later ones named.
4. File the follow-up issues (see Deferred Items) and link them in the PR body.

### Phase 7: Stop

Push, let CI run, finish review. Then stop before the merge (Operator Holds).

After the operator's go and the merge, the agent verifies that `apply-deploy-pipeline-fix.yml` is green for both hosts. If it is not, the
app change is still sound; the agent reruns the apply under the same go.

## Deferred Items

All four are filed in Phase 6 with the label and milestone the repository rules ask for, `Ref #14597`, `Ref #9601`. Issue text names the
wanted property and no more.

1. **"KB sync: move the isolated git directory off HOME and give it the private-copy form (follow-up to #14597)".** Due 2027-01-31, Phase 4
   milestone. The callers `kb-sync-publish.ts`, `session-sync.ts`, `workspace-sync.ts` and `kb-sync-held-refresh.ts` keep today's directory.
   First the placement, with the same reaper and erasure hook; then the form, after its cost per sync is measured.
2. **"Concierge: Stop does not end a running turn on the server".** Phase 4 milestone. This PR makes Stop end an approved push that has not
   started, and nothing else. A search on 2026-12-26 found no open issue for the rest; #9289 is about something else. Re-check before filing.
3. **"Approved push: re-check the approver's Owner role just before the token is minted".** The check at consume stays the moment of
   authorization. The issue carries the deciding user in the execution binding, checks the role in step 9, refuses with a closed reason and
   tests with an approver who is not the requester.
4. **"Page on failed approved pushes (cc-push)".** Due 14 days after the merge. Alert rules for `object_import_failed`, `setup_failed`,
   `disk_reserve`, `mint_failed` and class `shutdown`, in the shape of the `approval-queue` rules. Reasons a user causes do not page. It is
   separate because a change under `infra/sentry/` starts its own apply on merge (T36).

## Files to Create

- `apps/web-platform/server/approved-push-copy.ts`
- `apps/web-platform/server/approved-push-store.ts`
- `apps/web-platform/server/approved-push-runs.ts`
- `apps/web-platform/server/approved-push-reaper.ts`
- `apps/web-platform/server/approved-push-remove.ts`
- `apps/web-platform/server/connected-repo-revalidate.ts`
- `apps/web-platform/server/git-env-paths.ts`
- `apps/web-platform/test/approved-push-copy.test.ts`
- `apps/web-platform/test/approved-push-store.test.ts`
- `apps/web-platform/test/approved-push-store-real-git.test.ts`
- `apps/web-platform/test/approved-push-runs.test.ts`
- `apps/web-platform/test/approved-push-reaper.test.ts`
- `apps/web-platform/test/approved-push-remove.test.ts`
- `apps/web-platform/test/connected-repo-revalidate.test.ts`
- `apps/web-platform/test/helpers/approved-push-fixture.ts`

## Files to Edit

- `apps/web-platform/server/push-branch.ts`
- `apps/web-platform/server/git-auth.ts`
- `apps/web-platform/server/git-hardened-env.ts`
- `apps/web-platform/server/git-isolated-push-dir.ts`
- `apps/web-platform/server/github-tools.ts`
- `apps/web-platform/server/cc-github-push.ts`
- `apps/web-platform/server/cc-dispatcher.ts`
- `apps/web-platform/server/ws-handler.ts`
- `apps/web-platform/server/agent-session-registry.ts`
- `apps/web-platform/server/tool-labels.ts`
- `apps/web-platform/server/workspace.ts`
- `apps/web-platform/server/workspace-reap-error.ts`
- `apps/web-platform/server/index.ts`
- `apps/web-platform/server/approval/grants.ts`
- `apps/web-platform/infra/ci-deploy.sh`
- `apps/web-platform/infra/worktrees-luks-deploy.test.sh`
- `apps/web-platform/test/push-branch-hardened.test.ts`
- `apps/web-platform/test/push-branch-isolated-real-git.test.ts`
- `apps/web-platform/test/git-auth-hardened.test.ts`
- `apps/web-platform/test/git-auth-hardened-env.test.ts`
- `apps/web-platform/test/git-isolated-dispose.test.ts`
- `apps/web-platform/test/github-tools-push-grant.test.ts`
- `apps/web-platform/test/cc-github-push.test.ts`
- `apps/web-platform/test/cc-dispatcher-real-factory.test.ts`
- `apps/web-platform/test/abort-workspace-member-sessions.test.ts`
- `apps/web-platform/test/server/ws-handler-approval.test.ts`
- `apps/web-platform/test/cc-dispatcher-checkpoint-on-disconnect.test.ts`
- `apps/web-platform/test/server-index-boot-pin-line.test.ts`
- `apps/web-platform/test/approval/cc-push-gate-flow.test.ts`
- `apps/web-platform/test/approval/runner-census.test.ts`
- `apps/web-platform/test/approval/copy-deck.test.ts`
- `apps/web-platform/test/build-tool-label.test.ts`
- `apps/web-platform/test/workspace-tenant-artifacts-reap.test.ts`
- `apps/web-platform/test/workspace-tree-erasure-wiring.test.ts`
- `apps/web-platform/test/ci-deploy-marker-literal-parity.test.ts`
- `apps/web-platform/test/census-git-push-sites.test.ts`
- `apps/web-platform/test/host-git-consumers-real-git.test.ts`
- `apps/web-platform/test/repo-wide-suites.ts`
- `apps/web-platform/test/approval-guard1-mutation.test.sh`
- `.github/workflows/ci.yml` (battery range)
- `.github/workflows/main-health-monitor.yml` (battery range)
- `scripts/test-all-webplat-gate.test.sh`
- `plugins/soleur/test/main-health-monitor-workflow.test.sh`
- `plugins/soleur/test/scripts-shard-totality-mutations.sh`
- `plugins/soleur/test/ci-webplat-mutations-skip.test.sh`
- `knowledge-base/legal/article-30-register.md`
- `knowledge-base/engineering/architecture/decisions/ADR-309-durable-action-bound-approval-requests.md`
- `knowledge-base/engineering/architecture/decisions/ADR-338-per-host-workspace-tree-erasure-ledger.md` (one dated pointer)
- `knowledge-base/project/specs/archive/20261029-164429-feat-hitl-approval-queue/flag-create-handover.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json`
- `knowledge-base/project/plans/archive/20261225-151144-2026-12-25-feat-bind-workflow-approval-to-commit-plan.md`
- `knowledge-base/project/learnings/2026-12-25-a-plan-that-quotes-the-final-texts-is-stale-after-every-review-round.md`

## Open Code-Review Overlap

Checked on 2026-12-26 against 111 open `code-review` issues with the final file list. Six name a file this PR edits. None is about the
approved push, so all six are acknowledged and stay open.

- #3243 (split `cc-dispatcher.ts`): acknowledged. This PR moves the repository check out, which helps, but the split needs its own cycle.
- #3242 (raw tool name in the tool event): acknowledged. This PR adds one label and does not change the event.
- #3374 (`slot_reclaimed` frame) and #2191 (session timers in `ws-handler.ts`): acknowledged. This PR adds one call to the `abort_turn` case.
- #13490 (merge gates): acknowledged. It only mentions `tool-labels.ts`.
- #14135 (count in the reap message of `workspace.ts`): acknowledged. The new erasure label must not add to that count error; the test
  for the hook checks the message.

## Infrastructure (IaC)

No new infrastructure: no Terraform resource, no cloud-init, no secret, no new mount.

One existing host script changes: `infra/ci-deploy.sh`, two `case` arms in the reap. It is delivered by the existing workflow
`apply-deploy-pipeline-fix.yml`, which starts on the merge and applies to both web hosts. Nothing is dispatched or applied during this
work. The operator's go names it (Operator Holds). `[skip-deploy-fix-apply]` is not used on this merge.

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled on the design and on every technical finding of the plan review (T1 to T38 in
`decision-challenges.md`). A private copy with import by content hash is the only option in which the checked bytes and the sent bytes
are the same.

### Legal

**Status:** reviewed
**Assessment:** The CLO agent asked for a register amendment in this PR, no change to public texts, and that the host reap covers the new
directory now (L1 to L4). All are in this plan.

### Product/UX Gate

**Tier:** advisory
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo, soleur:product:spec-flow-analyzer
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

The CPO signed off with four conditions, which this plan meets as written: honest texts when nothing was pushed, Stop reaching the
preparation, a lost connection not withdrawing an approval, and complete compliance sections. No screen is added. One text label in the
chat changes. The flow analysis found 19 gaps; they are closed in sections 1 to 9 or listed as limits.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "remove the race instead of narrowing it" [brief] | Solution 1 to 4; Guard 1 | mapped |
| 2 | "First settle the unverified facts in ADR-309 item 9b(b)" [brief] | "Measured, read from code, unverified"; Phase 6 | mapped |
| 3 | "Say plainly in the plan what is measured, what is read from code and what stays unverified" [brief] | same table | mapped |
| 4 | "The design fork goes to the CTO agent" [brief] | `decision-challenges.md`, T1 to T38 | mapped |
| 5 | "how objects are gathered" [brief] | Solution 3 and 4 | mapped |
| 6 | "which process reads the hostile bytes" [brief] | Attack Surface Enumeration | mapped |
| 7 | "whether every object that is sent is verified by content hash in the private store, and whether reachability from the approved sha is complete, before the push starts" [brief] | Solution 1, steps 6 and 7 | mapped |
| 8 | "whether the alternate is gone at push time" [brief] | Solution 2 and 8; AC3 | mapped |
| 9 | "shallow-boundary handling; size, time and disk bounds; cleanup" [brief] | Solution 1, 3, 4 and 9 | mapped |
| 10 | "whether the legacy path stays byte-identical" [brief] | The three stop conditions; AC15 | mapped |
| 11 | "include the wording leftovers" [brief] | Phase 6, step 3 | mapped |
| 12 | "the plan must state explicitly, with evidence, whether any of these three is true" [brief] | The three stop conditions | mapped |
| 13 | "Copy the needed objects into the isolated directory before checking them, or a per-tenant uid or mount boundary" [issue #14597, in substance] | Solution 1; Cut List | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Copy and store modules, `push-branch.ts`, `git-auth.ts`, `git-hardened-env.ts` | asks 1, 5, 7, 8 | asked |
| Reaper, erasure hook, SIGTERM, `workspace.ts`, `index.ts` | "cleanup" | asked |
| Queue, promised bytes, memory limit | "size, time and disk bounds" | asked |
| `infra/ci-deploy.sh` and its tests | — | inferred — justification: CLO ruling L3 and CTO ruling T19; the public texts give a latest deletion time and this PR creates the copy |
| Run registry and end events (`ws-handler.ts`, `agent-session-registry.ts`, `cc-dispatcher.ts`) | — | inferred — justification: the wait after the approval can now last minutes, and the existing signal does not fire on Stop or session end (T20) |
| Repository check before the token | — | inferred — justification: the same wait; the repository can change in it (T21) |
| New ending, reason texts, tool label | — | inferred — justification: the new refusals would otherwise carry an untrue sentence (T22, CPO condition) |
| Directory off HOME | — | inferred — justification: it now holds repository files and HOME is not on the mask (T2) |
| `git-env-paths.ts` | — | inferred — justification: a new export in a mocked module breaks its suites |
| Battery rows and their mirrors, census rows | — | inferred — justification: the battery anchors on the text this change edits; its totals are pinned in seven files |
| ADR, handover pointer, C4, Article 30 | — | inferred — justification: ADR-309 names the residual this PR closes, so its text would be false on merge; CLO ruling L1 |
| Wording leftovers | ask 11 | asked |
| Four follow-up issues | — | inferred — justification: `wg-when-deferring-a-capability-create-a` |

### Split Assessment

- Subsystems touched: 6 — web-platform server, web-platform tests, web-platform infra script, CI workflows, plugin and repo test pins,
  knowledge base
- Planned files: 65 | Estimated changed lines: about 4500, two thirds of them tests
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. Ruled by CTO agent (T17, repeated with T20 to T30): a split would put an unused module, or a live path
  without its cleanup or its end events, on `main`. Six commits keep the review readable. Anything found later that does not break P1 to
  P9 becomes an issue

## Acceptance Criteria

### Pre-merge (PR)

- [ ] AC1. After the store is sealed, replacing the workspace's object store, and separately removing it, changes nothing: the push
  succeeds, the remote `fsck` is clean, and the set of objects received is identical. The same test on the previous form fails.
- [ ] AC2. For a change at each point of the copy, made through the test hook, the test names one outcome: `.git` replaced, the original
  content is pushed; `objects`, a two-digit directory or a pack replaced by a link, `object_store_redirect`. In every case the remote's
  new objects are a subset of what the approved commit referred to in the original store.
- [ ] AC3. The recorded arguments, environment, working directory and `push.git` files of the token-bearing child contain neither
  the raw nor the resolved workspace path, and `GIT_ALTERNATE_OBJECT_DIRECTORIES` is not set.
- [ ] AC4. An object whose bytes do not match its name, and a referenced object that is missing, each end in the exact
  reason (`object_import_failed` or `object_closure_incomplete`). No token is minted and the remote receives no byte. The same fixture without
  the damage pushes. One exception (T10, T28): a parent missing behind the recorded shallow boundary is refused by the remote.
- [ ] AC5. These still push: shallow clone with loose commits, fully packed store, remote moved ahead of the clone, unreachable leftovers, a
  100 MB file stored as a delta, and one repack at each of the three points of the copy, also when no ref points to the approved commit.
- [ ] AC6. Limits, each with a lowered value from the test: bytes, entries, objects, free space, memory, and the one deadline ending in each
  stage. Each gives its closed
  reason, leaves no directory and mints no token. Two copies that fit alone but not together: the second is refused as `disk_reserve`.
- [ ] AC7. Queue: a third push waits and then runs; a second push of the same workspace or the same user
  waits without blocking others; a run in the token request or the push does not hold a process-wide place; a run
  that is ended leaves the queue at once; a child that never exits and a removal that throws do not cost a place.
- [ ] AC8. After success, a failed push, a failed mint, every refusal and every end event, no `run-*` directory remains and no descriptor into
  the workspace or the run directory is open.
- [ ] AC9. For each end event in section 5, started from the real event: no token is minted, and the agent is told that the push was stopped before
  it started, with exactly one `consumedAborted` event that names the cause and carries no id (amended by T46). An end event during the token request stops the push too. Two runs with the same three ids are both ended. A lost connection and a normal lease release do not end the run. An
  end event after the push has started does not end the push.
- [ ] AC10. One assertion per reason: every failure before the push child starts says that nothing was pushed and names the next step.
  "May or may not have been pushed" appears only after the child has started. Following the `object_closure_incomplete` remedy works.
- [ ] AC11. When the repository was changed or disconnected, or cannot be confirmed twice, no token is minted.
- [ ] AC12. The run directory is under the root that `workspaceTenantDenyRoots()` returns for worktrees, and a file-tool path into it is
  refused for the agent. Never under HOME.
- [ ] AC13. Reaper and erasure: only what is older than 30 minutes and not held goes; account erasure ends the run, then removes
  `run-<id>-*` and nothing of another workspace; no link is followed; the host reap removes `.soleur-push` in the `probe_failed` case.
- [ ] AC14. Each approved push prints one `approved_push_started` line and exactly one outcome line, also for a refusal, an ended run and a
  shutdown, with the fields listed
  under Observability and without id, path, branch, repository or commit.
- [ ] AC15. The legacy push is unchanged: `test/git-auth.test.ts`, `test/push-branch.test.ts` and `test/push-branch-pinned.test.ts` pass without
  an edit in this PR.
- [ ] AC16. The knowledge-base sync suites pass without an edit to a `kb-sync-*`, `session-sync*` or `workspace-sync*` test file.
- [ ] AC17. The battery is green in CI with the new rows, and every mirror of its totals carries the same numbers.
- [ ] AC18. ADR-309 has the dated addendum with the Phase 0 results and the pointers; ADR-338 has its pointer; the C4 sentence and its JSON
  are updated; the Article 30 amendment is in place and each figure in it matches the code.
- [ ] AC19. The wording leftovers of comment 8068206766 are fixed, all three groups.
- [ ] AC20. The four follow-up issues of this plan and the three from the review (#14749, #14750, #14751) exist and are linked in the PR body.
- [ ] AC21. Against the merge base, the PR has no file under `supabase/migrations/`, no `.tf` file, no new environment variable, and under
  `infra/` only `ci-deploy.sh` and `worktrees-luks-deploy.test.sh`.
<!-- lint-infra-ignore start: describes an automatic CI apply that the merge starts; prescribes no human step -->
- [ ] AC22. The PR body closes #14597, references #9601 without closing it, says that the merge waits for the operator, says that the
  merge starts a Terraform apply to both web servers, and says that the new events page nobody until follow-up issue 4 is done.
<!-- lint-infra-ignore end -->

### Post-merge (agent, under the operator's go)

- [ ] AC23. `apply-deploy-pipeline-fix.yml` for the merge commit is green for both hosts.
- [ ] AC24. Within 30 minutes of the release, a read of Better Stack with `scripts/betterstack-query.sh` for `approved_push_reaper` returns a
  line from each web host.

## Test Scenarios

| # | Given | When | Then | Layer |
|---|---|---|---|---|
| 1 | a depth-1 clone with two new commits | the push is approved | the branch is on the remote at the approved sha, `fsck` clean | integration |
| 2 | scenario 1, sealed | the workspace store is removed before the push child starts | same result as 1 | integration |
| 3 | a store with one referenced file missing | the push is approved | refused with the remedy, nothing sent, no token | integration |
| 4 | a repack at each point of the copy | the copy goes on | the push succeeds without a second copy | integration |
| 5 | `index-pack` exits at once | `pack-objects` is still writing | both end, `object_import_failed`, no hang | unit |
| 6 | two pushes running | a third is approved | it waits and then runs; after 300 s it is refused with stage `queue` | unit |
| 7 | an import is running | the Owner presses Stop | no token, directory gone, spent text | unit |
| 8 | an import is running | the phone is locked for 30 s | the push goes out; the log line records it | unit |
| 9 | an import is running | the repository is disconnected | no token, `ended` | unit |
| 10 | a sealed store | the repository check cannot be answered twice | `repo_unverified`, no token | unit |
| 11 | a leftover directory of 31 minutes and one of 5 | the reaper runs | only the first is removed | unit |
| 12 | an account with a running preparation | erasure runs | the run ends, its directory is gone; another workspace's stays | unit |
| 13 | SIGTERM during an import, and during a push | the server stops | the import ends and is removed; the push is not cut off by the end event | unit |
| 14 | a push from the legacy runner | it runs | same arguments and environment as before | unit |

Property for every store generated in scenarios 1 to 4: the remote's new objects are a subset of the closure of the approved commit in the
original store.

## Alternative Approaches Considered

| Approach | Verdict |
|---|---|
| Import by git straight from the workspace store | Rejected (T1). It still opens workspace files by path, so it only makes the interval shorter |
| Fetch the base again from GitHub, import only the new objects | Rejected (T1). Needs the network, and still has to import local objects |
| Private copy plus completeness check, without the hash step | Rejected (T3). The remote checks hashes too, but only after the bytes have left |
| `git fetch` from staging into the private store | Rejected (T25). Prototyped in review with the same refusals, but it has no size bound |
| Per-tenant uid | Not needed for the property (T1) |
| A reader in its own sandbox | Possible later item (T1) |

## Risks & Mitigations

- **A push that works today is refused.** The limits are far above the largest known store. The log line shows real sizes, so the limits
  can be tuned from data.
- **Longer waits after the approval.** The turn timer is re-armed by heartbeats (measured to 64 s, Phase 0 extends it). The 45-minute turn
  limit is not changed and ends a run that has not started pushing.
- **A deploy during preparation spends an approval.** The Owner approves again. Accepted. The log line says `shutdown`.
- **More upload in one case.** Fetched but not merged, first push of the branch. Accepted with a trigger: the first `class=timeout` from this
  path reopens T15.
- **Workspace packs are still parsed in the server's namespace.** As today, but now without the token and with a memory limit.
- **Local development.** The default `WORKTREE_ROOT` usually does not exist on a developer machine, and a system without `/proc/self/fd`
  always refuses. Both are stated in the module header.
- **Precedent check.** Contained open: `openContainedDir` (differences stated in section 3). Memory limit: `PRLIMIT_BIN` in the C4 render and
  the egress hook. State shared between bundles: `Symbol.for("soleur.approvalWaiters")`. Reaper: `startDsarExportTempReaper`, without its
  host-identity condition. Bounded wait after SIGKILL: `REAP_HARD_STOP_GRACE_MS` in `workspace.ts`. **No precedent; the pattern is novel:**
  two git children connected by a stream in Node, and a free-space check with promised bytes. Review these two most closely.
- **Rollback.** A plain revert restores the previous push. Leftover directories go with the host reap at the redeploy that delivers it. The
  revert of `ci-deploy.sh` starts the same apply again.
- **The battery totals and the register anchor drift with `main`.** Phase 0 and Phase 5 re-read them.

## Sharp Edges

- `/proc/self/fd/<n>` is only valid while the descriptor is open. Keep the parent open until every child is open.
- In a pipe of two children, the reader can exit first. Without an `error` listener on the writer's stream the server process gets the error.
- `dispose` is asynchronous here and synchronous in the older module. An unawaited one gives the place back too early.
- `git gc` advice helps with the number of files, not with real size.
- A file of zeros does not test the memory limit: git streams files above 32 MiB. Use a delta and a lowered limit.
- The `User-Brand Impact` section must stay filled; `deepen-plan` Phase 4.6 stops on an empty one.

## References

- Issue #14597, epic #9601, draft PR #14725, wording comment 8068206766
- ADR-309, flip item 9b and the addenda of 2026-11-06, 2026-11-09 and 2026-12-23
- Rulings: `knowledge-base/project/specs/feat-one-shot-14597-push-object-isolation/decision-challenges.md`
