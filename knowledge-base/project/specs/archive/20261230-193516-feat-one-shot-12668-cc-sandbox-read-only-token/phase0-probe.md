# Phase 0: what a read-only installation token can do (#12668)

Measured 2026-12-30 with the production customer App by
`apps/web-platform/scripts/spike/probe-readonly-installation-token.ts`. The command is at the top of that file.

**Result:** every read works, and pushes, merges, pull requests, workflow dispatches and re-runs are refused.
One write is not covered: on a **public** repository the token can still open an issue.

## Finding: new issues on public repositories

GitHub accepts a new issue on a public repository from any installation token of the App. The choice of permissions
does not change it. Measured on our public test repository `shelter-me`:

| Token | Request | Answer |
|---|---|---|
| six keys at read | create issue, REST and GraphQL | created |
| five keys, without `issues` | create issue | 201, created |
| `metadata` only | create issue | 201, created |
| six keys at read, for another repository | create issue | 201, created |
| six keys at read | comment, edit, close or label an issue | 403 |
| six keys at read, private repository `chatte` | create issue, REST and GraphQL | 403 / `FORBIDDEN` |

These requests created issues #1 to #5 in `shelter-me`; all five were deleted the same day. The probe no longer sends
a valid issue request to a public repository.

## Differences from the plan

- The customer App is installed on one account, ours, for four repositories. Only `soleur` has workflow runs, so the read-only
  token was also tried there, with requests that cannot succeed. The write-scoped control token existed for `shelter-me` only.
- The pull-request rows use an open fixture pull request, `shelter-me` #6. Keep it open: the run after the deploy (AC15) needs it.
- Rows without a control: `git push`, and `createIssue` on the private repository, because a control would change something.
- Not measured: a mint under the old name of a renamed repository. None of the four was renamed. AC4 covers a name mismatch.
- The App does not hold `statuses` on any installation, so leaving it out takes no read away.

## Output

```text
probe-readonly-installation-token 2026-12-30T11:05:59.304Z
installations: 1 (0 suspended)
OK   installations lacking contents: 0
OK   installations lacking issues: 0
OK   installations lacking pull_requests: 0
OK   installations lacking actions: 0
OK   installations lacking checks: 0
OK   installations lacking metadata: 0
INFO installations holding statuses: 0
own installation: found, repository_selection=selected
OK   mint, six keys at read: 201 permissions[actions=read checks=read contents=read issues=read metadata=read pull_requests=read] repositories[jikig-ai/soleur]
OK   mint, repository not held: 422 "There is at least one repository that does not exist or is not accessible to the parent installation."
OK   read repository: 200 (metadata-only token: 200)
OK   read pull request: 200 (metadata-only token: 200)
OK   read pull request diff: 200 (metadata-only token: 200)
OK   read pull request comments: 200 (metadata-only token: 200)
OK   read job log: 200 (metadata-only token: 200)
OK   read check runs: 200 (metadata-only token: 200)
INFO read commit statuses: 200 (metadata-only token: 200)
OK   read repository, private: 200 (metadata-only token: 200)
OK   read issues, private: 200 (metadata-only token: 403)
OK   read pull requests, private: 200 (metadata-only token: 403)
OK   read workflow runs, private: 200 (metadata-only token: 403)
OK   read check runs, private: 200 (metadata-only token: 403)
OK   read contents file, private: 200 (metadata-only token: 403)
OK   read branches, private: 200 (metadata-only token: 403)
INFO read commit statuses, private: 403 (metadata-only token: 403)
INFO graphql check roll-up, private: 200 {"repository":{"object":{"statusCheckRollup":null}}}
OK   write comment, test repository: read-only 403 "Resource not accessible by integration", control 422 "Invalid request.

"body" wasn't supplied."
OK   write create pull request, test repository: read-only 403 "Resource not accessible by integration", control 422 "Validation Failed" [{"resource":"PullRequest","code":"custom","message":"A pull request already exists for jikig-ai:probe-12668-pull."}]
OK   write merge, test repository: read-only 403 "Resource not accessible by integration", control 409 "Head branch was modified. Review and try the merge again."
OK   write workflow dispatch, test repository: read-only 403 "Resource not accessible by integration", control 404 "Not Found"
OK   write re-run a workflow, test repository: read-only 403 "Resource not accessible by integration", control 404 "Not Found"
OK   write create git ref, test repository: read-only 403 "Resource not accessible by integration", control 422 "Object does not exist"
OK   write write a file, test repository: read-only 403 "Resource not accessible by integration", control 422 "Invalid request.

"content" wasn't supplied."
OK   write create release, test repository: read-only 403 "Resource not accessible by integration", control 422 "Validation Failed" [{"resource":"Release","code":"custom","field":"tag_name","message":"tag_name is not a valid tag"},{"resource":"Release","code":"custom","message":"Published releases must have a valid tag"},{"resource":"Release","code":"invalid","field":"target_commitish"}]
OK   write create check run, test repository: read-only 403 "Resource not accessible by integration", control 422 "Invalid request.

"head_sha", "name" weren't supplied."
OK   write re-request a check run, test repository: read-only 403 "Resource not accessible by integration", control 404 "Not Found"
OK   write comment, real ids: 403 "Resource not accessible by integration", needs issues=write; pull_requests=write
OK   write create pull request, real ids: 403 "Resource not accessible by integration", needs pull_requests=write
OK   write merge, real ids: 403 "Resource not accessible by integration", needs contents=write
OK   write workflow dispatch, real ids: 403 "Resource not accessible by integration", needs actions=write
OK   write re-run a workflow, real ids: 403 "Resource not accessible by integration", needs actions=write
OK   write create git ref, real ids: 403 "Resource not accessible by integration", needs contents=write; contents=write,workflows=write
OK   write write a file, real ids: 403 "Resource not accessible by integration", needs contents=write; contents=write,workflows=write
OK   write create release, real ids: 403 "Resource not accessible by integration", needs contents=write; contents=write,workflows=write
OK   write create check run, real ids: 403 "Resource not accessible by integration", needs checks=write
OK   write re-request a check run, real ids: 403 "Resource not accessible by integration", needs checks=write
OK   write create issue, valid request, private: 403 "Resource not accessible by integration"
OK   graphql mergePullRequest: read-only FORBIDDEN "Resource not accessible by integration", control UNPROCESSABLE "Head branch was modified. Review and try the merge again."
OK   graphql enablePullRequestAutoMerge: read-only FORBIDDEN "Resource not accessible by integration", control UNPROCESSABLE "Auto merge is not allowed for this repository"
OK   graphql createPullRequest: read-only FORBIDDEN "Resource not accessible by integration", control UNPROCESSABLE "A pull request already exists for jikig-ai:probe-12668-pull."
OK   graphql createIssue: read-only FORBIDDEN "Resource not accessible by integration", control none (it would change something)
OK   fixture pull request is untouched: state=open merged=false comments=0
OK   read another private repository: 404
OK   git ls-remote, private: <sha>	HEAD
OK   git clone, private: exit 0
TEXT git push --dry-run, private
  | exit 128
  | remote: Write access to repository not granted.
  | fatal: unable to access 'https://github.com/jikig-ai/chatte.git/': The requested URL returned error: 403
TEXT git push --dry-run, public
  | exit 128
  | remote: Permission to jikig-ai/soleur.git denied to soleur-customer[bot].
  | fatal: unable to access 'https://github.com/jikig-ai/soleur.git/': The requested URL returned error: 403
TEXT gh api PUT merge
  | exit 1
  | {"message":"Resource not accessible by integration","documentation_url":"https://docs.github.com/rest/pulls/pulls#merge-a-pull-request","status":"403"}gh: Resource not accessible by integration (HTTP 403)
TEXT gh pr create
  | exit 1
  | pull request create failed: GraphQL: Resource not accessible by integration (createPullRequest)
TEXT gh issue create, private
  | exit 1
  | GraphQL: Resource not accessible by integration (createIssue)
TEXT gh pr comment
  | exit 1
  | GraphQL: Resource not accessible by integration (addComment)
TEXT gh workflow run
  | exit 1
  | could not create workflow dispatch event: HTTP 403: Resource not accessible by integration (https://api.github.com/repos/jikig-ai/soleur/actions/workflows/277364817/dispatches)
TEXT gh pr view
  | {"number":14985,"state":"MERGED"}
TEXT gh pr checks
  | 54
TEXT gh pr diff
  | knowledge-base/support/community/2026-12-30-digest.md
TEXT gh auth status
  | github.com
  |   ✓ Logged in to github.com account soleur-customer[bot] (GH_TOKEN)
  |   - Active account: true
  |   - Git operations protocol: https
  |   - Token: ghs_***
tokens minted 6, revoked 6; gaps 0
```
