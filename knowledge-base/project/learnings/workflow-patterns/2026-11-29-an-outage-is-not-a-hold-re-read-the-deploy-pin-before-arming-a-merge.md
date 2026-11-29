---
title: An outage is not a hold - re-read the deploy pin right before arming a merge
date: 2026-11-29
category: workflow-patterns
module: web-platform-release
tags: [merge-queue, deploy, release, stale-premise, workflow_run]
related:
  - workflow-patterns/2026-11-09-a-merge-commit-may-never-carry-a-push-run-check-merge-group.md
  - workflow-patterns/2026-11-11-a-red-required-check-can-still-merge-enumerate-every-red-before-un-redding.md
---

# Learning: an outage is not a hold - re-read the deploy pin right before arming a merge

## Problem

PR #13136 (`7d736b7e59`) merged at 2026-11-28T23:40:48Z on the premise "prod is pinned, so this merge cannot deploy".
It deployed. The push release run 46202756114 (23:40:50Z) succeeded and started Web Platform Release run 46202944974:

| Attempt | Started | Result |
|---|---|---|
| 1 | 2026-11-28T23:43:14Z | cancelled by hand. `migrate` had succeeded (23:51:50Z, migrations 187 and 188, both additive); `verify-migrations`, `deploy`, `live-verify` and `verify-peer-deploy` were cancelled (23:51:50Z to 23:51:51Z) |
| 2 | 2026-11-29T00:19:09Z | re-run by the operator account; `deploy` succeeded at 00:21:03Z, run concluded success at 00:22:27Z |

All values read from the GitHub API at 2026-11-29T00:54Z. `app.soleur.ai/health` at the same time: `7d736b7e59`,
v0.415.1, `status: ok`. An earlier reading that night, between the two attempts, still showed `43234154a2`, v0.415.0.
So a brief written between the attempts ("the deploy never ran") was true when written and false an hour later.

## Why the premise was stale

The "pin" was never a hold. It was an outage: the zot mirror bridge (#12937) made every push release fail, and a failing
release cannot start a deploy. Nothing in the repository enforced it, so nothing announced that it had ended.

- #12937 closed at 2026-11-28T22:05:28Z, through the closing keyword of PR #13132 (merged 22:05:26Z).
- That closure was not the recovery. The release run created in the same second (46194870075) still failed (22:11:09Z).
- The next push release (46202756114, updated 23:47:45Z) succeeded. The outage lifted somewhere in between, silently.

The diff was in scope. `RELEASE_PATH_FILTER` in `.github/workflows/web-platform-release.yml` is `apps/web-platform/` and
`plugins/soleur/`, minus `plugins/soleur/docs/` and `plugins/soleur/test/`. #13136 touched
`apps/web-platform/test/cla-evidence/concurrency-group.test.ts`, `apps/web-platform/test/repo-wide-suites.ts` and two
files under `plugins/soleur/skills/`. "Only tests and prose" is not a path filter. The contrast the same night: `fe86b019d2`
touched only `plugins/soleur/test/` and paths outside the filter, and its release run 46205924518 skipped `migrate` and `deploy`.

## Solution

Right before arming a merge (not at plan time, not from the session's notes), read four facts and write down when:

1. The state of the issue that names the pin, if there is one (`gh issue view <N> --json state,closedAt`).
2. The conclusion of the newest push release run, and the state of any release run still in flight, including its attempt
   number (`gh run list --workflow web-platform-release.yml`).
3. The live `build_sha` from `https://app.soleur.ai/health`.
4. Whether the diff matches `RELEASE_PATH_FILTER`.

Fact 4 decides whether the merge can deploy. Facts 1 to 3 only say what would happen if it does.

## Key Insight

An outage is not a hold. A hold is a mechanism that refuses: name it, or assume the merge deploys. An issue's state proves
neither direction; here it was closed while releases still failed, and a keyword closed it. Cancelling a deploy run also
proves less than it looks: the cancelled attempt had already migrated, and a later attempt of the same run id finished the job.

## Prevention

- Re-read the four facts in the same step that arms the merge. A fact more than a few minutes old is a memory.
- When a diff must not deploy, keep it outside `RELEASE_PATH_FILTER` and check that by command, not by description.
- When reporting a run, give the attempt number. A run id alone does not identify an outcome.
