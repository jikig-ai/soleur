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

## Checks added by the first fix round

Run on 2026-12-30 in a separate copy of the tree, one change at a time. The named test failed in every row. The row for a failed installation read
first survived; the assertion that catches it was added and the row ran again. These are product rules, not guards, so the first column names the ruling.

| Ruling | Mutation | Expected | Result | Failed / passed | Test that catches it |
|---|---|---|---|---|---|
| E1 | web access is decided before the reads that failed | RED | RED | 18 / 217 | `cc-github-push.test.ts`: "web access off (E1)" |
| E1 | a flag that fell back to on counts as read | RED | RED | 2 / 233 | `cc-github-push.test.ts`: "web access off (E1)" |
| E2 | only status 422 starts the installation check | RED | RED | 7 / 284 | `cc-dispatcher-real-factory.test.ts`: "the token was refused with a 401" |
| E2 | a 401 or 403 gets the text for a refused repository | RED | RED | 2 / 289 | `cc-dispatcher-real-factory.test.ts`: "the token was refused with a 401" |
| E3 | Settings names web access without asking GitHub | RED | RED | 8 / 227 | `cc-github-push.test.ts`: "GitHub is asked before the step is named" |
| E3a | a repository that GitHub refuses reads as `unavailable` | RED | RED | 3 / 232 | `cc-github-push.test.ts`: "not found -> 'github-refused'" |
| E3 | no answer from GitHub reads as `web-access-off` | RED | RED | 3 / 232 | `cc-github-push.test.ts`: "a throw -> 'unknown'" |
| E4 | the revocation event carries an Error first | RED | RED | 1 / 84 | `github-app-scoped-mint.test.ts`: "a non-204 reply reports to Sentry" |
| E5 | an unreadable repository is called a missing commit | RED | RED | 1 / 157 | `push-branch-pinned.test.ts`: "a pinned commit in a repository that host git refuses to open" |
| E5 | an unreadable branch sends no event | RED | RED | 2 / 156 | `push-branch-pinned.test.ts`: "without a pin a branch that cannot be read is refused" |
| E5 | the expired-access rule without shell access | RED | RED | 2 / 54 | `cc-dispatcher-gh-403-directive.test.ts`: "explains an expired token only where the shell can read" |
| C1 | a support session gets the ending of a passing failure | RED | RED | 2 / 289 | `cc-dispatcher-real-factory.test.ts`: "support, repository connected" |
| C1 | a failed installation read reads as no connection | RED | RED | 1 / 53 | `cc-dispatcher-held-line.test.ts`: "D40(2): no installation because the read failed" |
| D7 | the strict re-read starts after the token request | RED | RED | 2 / 52 | `cc-dispatcher-held-line.test.ts`: "the two waits overlap" |
| E5 | the read tools' text assumes a shell token | RED | RED | 1 / 290 | `cc-dispatcher-real-factory.test.ts`: "web access on, public repository, the mint failed" |

## Checks added by the second fix round

Run on 2026-12-30 on the working tree of the second fix round. The first run of "a 401 sends the Owner to GitHub" was GREEN; the test then got
an assertion for it, and the row shows the second run. The D7 row is the change that the round-1 row of the same ruling did not catch.

| Ruling | Mutation | Expected | Result | Failed / passed | Test that catches it |
|---|---|---|---|---|---|
| G1 | the effective installation is never asked for | RED | RED | 4 / 235 | `cc-github-push.test.ts`: "GitHub names the installation a conversation would use in place of the stored one" |
| G1 | the effective installation is resolved on every check | RED | RED | 1 / 238 | `cc-github-push.test.ts`: "GitHub names the same installation" |
| G1 | the effective installation has no part in the bound | RED | RED | 1 / 238 | `cc-github-push.test.ts`: "both questions share one bound" |
| G2 | Settings retries a 404 | RED | RED | 1 / 238 | `cc-github-push.test.ts`: "GitHub names the same installation" |
| G2 | the lookup ignores `retryOn404` | RED | RED | 1 / 74 | `github-app-repo-authz.test.ts`: "retryOn404: false: the first 404 is not-found, after one call" |
| G3 | a refused read-back promises a new conversation | RED | RED | 1 / 295 | `cc-dispatcher-real-factory.test.ts`: "GitHub refused the token (an answer with another scope)" |
| G3 | GitHub names no installation, but the ending does not say so | RED | RED | 3 / 293 | `cc-dispatcher-real-factory.test.ts`: "web access off, the queue on, the token refused (401) and GitHub names no installation" |
| G4 | a 404 reads as a passing failure | RED | RED | 1 / 295 | `cc-dispatcher-real-factory.test.ts`: "the token was refused with a 404 and nothing was checked" |
| G4 | a 401 sends the Owner to GitHub | RED | RED | 1 / 295 | `cc-dispatcher-real-factory.test.ts`: "the token was refused with a 401 and the lookup gives no answer" |
| G5 | host git's reason is dropped | RED | RED | 2 / 12 | `push-branch-pinned.test.ts`: "a pinned commit in a repository that host git refuses to open is not called absent" |
| G5 | only a refusal by host git counts as unreadable | RED | RED | 2 / 16 | `push-branch.test.ts`: "a pinned commitSha that git never answered for" |
| G5 | the cause is dropped | RED | RED | 2 / 16 | `push-branch.test.ts`: "a pinned commitSha that git never answered for" |
| H1 | an address that cannot be read gets the ending of a passing failure | RED | RED | 2 / 294 | `cc-dispatcher-real-factory.test.ts`: "a stored repository address that does not parse" |
| D7 | the strict re-read is awaited in place | RED | RED | 1 / 53 | `cc-dispatcher-held-line.test.ts`: "the two waits overlap" |
