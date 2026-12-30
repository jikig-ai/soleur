# Guard Contract: every mutation, run (#12668)

Run on 2026-12-30. Each row changes one place in a separate checkout of this branch, runs the named test file (vitest, filtered to the
guard's tests), and restores the file. RED means at least one test failed; GREEN means all of them passed. Guards 1 to 3 ran on commit
`d7536c3310`; the merge of `main` after it changed none of their files. Guard 4 ran with the approval battery.

## Guard 1: the shell's credential is requested read-only

| # | Mutation | Expected | Result | Failed / passed | Test that catches it |
|---|---|---|---|---|---|
| 1 | one level at write | RED | RED | 1 / 5 | `cc-dispatcher-real-factory.test.ts`: "AC1: connected repo → mints one read-only token for that repository and threads it as ghToken (#12668)" |
| 2a | no `repositories` | RED | RED | 1 / 5 | `cc-dispatcher-real-factory.test.ts`: "AC1: connected repo → mints one read-only token for that repository and threads it as ghToken (#12668)" |
| 2b | no `expectRepository` | RED | RED | 1 / 5 | `cc-dispatcher-real-factory.test.ts`: "AC1: connected repo → mints one read-only token for that repository and threads it as ghToken (#12668)" |
| 3 | retry without permissions after a failure | RED | RED | 4 / 2 | `cc-dispatcher-real-factory.test.ts`: "AC4: a mint that fails with an HTTP refusal is mirrored (op:mint-gh-token), and the dispatch continues without a token or a wider retry" |
| 4 | a second, unscoped mint | RED | RED | 1 / 5 | `cc-dispatcher-real-factory.test.ts`: "AC1: connected repo → mints one read-only token for that repository and threads it as ghToken (#12668)" |
| 5a | `GITHUB_TOKEN` not excluded | RED | RED | 1 / 0 | `agent-env.test.ts`: "a stored GITHUB_TOKEN is dropped beside the minted GH_TOKEN: it can write, the minted one cannot (#12668)" |
| 5b | `github` provider not excluded | RED | RED | 1 / 0 | `agent-runner-tools.test.ts`: "#12668: a stored GitHub token is never decrypted, injected or named in the prompt; other tokens still arrive" |
| 5c | the `delete` is conditional | RED | RED | 1 / 5 | `cc-dispatcher-real-factory.test.ts`: "T2d: command_center does not get the stored GITHUB_TOKEN either: it would undo the read-only token (#12668)" |
| 6 | harness: no installation in the fixture | RED | RED | 1 / 0 | `cc-dispatcher-real-factory.test.ts`: "AC1: connected repo → mints one read-only token for that repository and threads it as ghToken (#12668)" |
| 7 | must pass: another repository and installation | GREEN | GREEN | 0 / 1 | `cc-dispatcher-real-factory.test.ts` |

## Guard 2: a read-only request never yields a wider token

| # | Mutation | Expected | Result | Failed / passed | Test that catches it |
|---|---|---|---|---|---|
| 1 | no check | RED | RED | 14 / 8 | `github-app-token-scope.test.ts`: "a read-only request answered with one key at write throws, revokes, reports and caches nothing" |
| 2 | check after `tokenCache.set` | RED | RED | 12 / 10 | `github-app-token-scope.test.ts`: "a read-only request answered with one key at write throws, revokes, reports and caches nothing" |
| 3 | only the first level is read | RED | RED | 1 / 21 | `github-app-token-scope.test.ts`: "a read-only request answered with an extra key at write throws, revokes, reports and caches nothing" |
| 4 | missing or empty permissions accepted | RED | RED | 4 / 18 | `github-app-token-scope.test.ts`: "a read-only request answered with no permissions throws, revokes, reports and caches nothing" |
| 5 | no revoke | RED | RED | 13 / 9 | `github-app-token-scope.test.ts`: "a read-only request answered with one key at write throws, revokes, reports and caches nothing" |
| 6 | the owner of the repository is not compared | RED | RED | 2 / 20 | `github-app-token-scope.test.ts`: "refuses a same-named repository of another owner" |
| 7 | `expectRepository` not in the cache key | RED | RED | 1 / 21 | `github-app-token-scope.test.ts`: "a token cached without the check is never served to a request with it, and the case does not split the cache" |
| 8 | must pass: mixed and unscoped requests with write in the reply | GREEN | GREEN | 0 / 3 | `github-app-token-scope.test.ts` |

## Guard 3: server git other than push is read-only

| # | Mutation | Expected | Result | Failed / passed | Test that catches it |
|---|---|---|---|---|---|
| 1 | unscoped for every verb | RED | RED | 7 / 1 | `git-auth.test.ts`: "clone: contents at read" |
| 2 | a list of read verbs, write otherwise | RED | RED | 2 / 6 | `git-auth.test.ts`: "a verb nobody listed: contents at read" |
| 3 | read for `push` | RED | RED | 1 / 7 | `git-auth.test.ts`: "push: the installation's own permissions" |
| 4 | `workspace.ts` mints unscoped before the clone | RED | RED | 1 / 0 | `workspace-auth-preflight.test.ts`: "200 maps to 'ok' and proceeds to clone" |
| 5 | harness: nothing is minted | RED | RED | 8 / 0 | `git-auth.test.ts`: "clone: contents at read" |
| 6 | must pass: hardened and plain `fetch` | GREEN | GREEN | 0 / 10 | `git-auth.test.ts` |

## Guard 4: the approved push carries the named branch's commit

Rows of `apps/web-platform/test/approval-guard1-mutation.test.sh`, which runs them on every pull request too.

| # | Mutation | Battery row | Expected | Result | Test that catches it |
|---|---|---|---|---|---|
| 1 | read HEAD instead of the branch | G1-PB1 | RED | RED | `approval/gate-deps.test.ts`: "a branch committed in a linked worktree binds ITS commit" |
| 2 | fall back to HEAD when the branch is missing | G1-PB2 | RED | RED | `approval/gate-deps.test.ts`: "a missing branch is branch_not_found and never falls back" |
| 3 | follow a ref file that is a symlink to another ref inside `.git` | G1-PB3 | RED | RED | `approval/workspace-head.test.ts`: "symlink to ANOTHER REF INSIDE .git" |
| 4 | skip `packed-refs` | G1-PB4 | RED | RED | `approval/workspace-head.test.ts`: "a packed-only branch resolves from packed-refs" |
| 5 | skip the name checks (all, protected names only, format only) | G1-PB5, PB6, PB7 | RED | RED | `approval/gate-deps.test.ts`: "local main, master and .x refs exist" |
| 6 | treat an unreadable `packed-refs` as "no such branch" | G1-PB8 | RED | RED | `approval/workspace-head.test.ts`: "a branch the reader cannot rule out is a refusal" |
| 7 | must pass: HEAD is already on the named branch | - | GREEN | GREEN | `approval/gate-deps.test.ts`: "a HEAD that is already on the named branch" |

## Checks added by the review

Run on 2026-12-30 in a separate copy of the tree that held the review's fixes, one change at a time. The named test failed in every row.
After these fixes seven battery rows ran again, because their anchors moved: G1-X8, G1-X9, G1-CCR2, G1-PB1, G1-PB2, G1-IC1 and G1-IC5, all killed. G1-X8 puts HEAD back
into the push and fails two tests, one with an approved commit and one without, so it also stands for the mutant that ruling D2 asked for; the table keeps its 571 rows.

| Guard | Mutation | Expected | Result | Failed / passed | Test that catches it |
|---|---|---|---|---|---|
| 1 | the older runner passes `ghToken` | RED | RED | 25 / 0 | `agent-runner-tools.test.ts`: "#12668: a stored GitHub token is never decrypted, injected or named in the prompt; other tokens still arrive" |
| 1 | another variable joins the service-token set | RED | RED | 1 / 50 | `agent-env.test.ts`: "the service-token variables of the older runner are exactly these (#12668)" |
| 2 | an extra permission name at read is refused | RED | RED | 2 / 26 | `github-app-token-scope.test.ts`: "an extra permission name at read is accepted and cached" |
| 3 | the sealed form takes any verb | RED | RED | 1 / 66 | `git-auth-hardened-env.test.ts`: "the sealed form only pushes: any other verb refuses before the mint" |
| 3 | a second server file sets `GIT_INSTALLATION_TOKEN` | RED | RED | 1 / 75 | `host-git-consumers-real-git.test.ts`: "only git-auth.ts puts an App token in the environment of a host git child" |
| 4 | the push tool sends the commit of HEAD, not the grant's | RED | RED | 2 / 16 | `approval/cc-push-gate-flow.test.ts`: "a worktree commit is the one on the card, in the grant and in the push; the root's HEAD is in none of them" |
| 4 | a runner names `headSha` | RED | RED | 1 / 21 | `approval/runner-census.test.ts`: "neither runner handles the approved commit itself" |
| 4 | without a grant, push HEAD | RED | RED | 3 / 4 | `push-branch-pinned.test.ts`: "without a pin the named local branch is pushed, never HEAD" |
| 4 | the commit check runs plain `git` | RED | RED | 1 / 6 | `push-branch-pinned.test.ts`: "the check of an absent commit starts no program that the workspace's git config names" |
