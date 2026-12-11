# Credential vend approval: copy deck

Sources: wireframes 24-28 in `screenshots/`, `apps/web-platform/lib/approval-copy.ts`, the brand guide (non-technical founder register), plan AC-A6, AC-A19 to AC-A21 and PR-3a item 3.

Placeholders are in `{braces}`. Text in backticks renders in a code font. Rules this deck follows:

- The title leads with the outcome. Warnings for force-push, branch deletion and DELETE are separate blocks, one per risk.
- Every decided state says what happened to the Owner's GitHub access: used once, not used, can't be used, or already released. No state says "pushed", "done", "sent" or "succeeded".
- Push and email notifications reuse the existing content-free strings. They never name the repository, branch, path or GitHub.
- Nothing here goes beyond what the request itself binds: one use, this exact action, this conversation, a 1-hour expiry, an Owner decides.

| Surface | State | String |
|---|---|---|
| Card | Pending, badge | Approval needed |
| Card | Pending, countdown chip (always amber: vend requests last 1 hour) | Expires in {m}m |
| Card | Pending, requester line (Owner viewing) | Requested by {email} / Requested by you |
| Card | Pending, sub-line under every vend title | Your agent is asking to use the GitHub access you connected to Soleur once, for exactly what is shown below. |
| Card | Pending, git push title, one branch updated | Push to `{branch}` in {owner/repo} |
| Card | Pending, git push title, one branch created | Create branch `{branch}` in {owner/repo} |
| Card | Pending, git push title, one branch deleted | Delete branch `{branch}` in {owner/repo} |
| Card | Pending, git push title, several branches | Push changes to {n} branches in {owner/repo} |
| Card | Git push, field label + helper: Repository | Repository. The project on GitHub this change goes into. |
| Card | Git push, field label + helper: Host | Host. The GitHub address your access is used at. |
| Card | Git push, field label + helper: Branch changes (was "Ref updates") | Branch changes ({n}). A branch is a named line of work. Each change moves a branch from one saved version (old) to another (new). The long codes are version IDs, shown in full because your approval covers exactly these. |
| Card | Git push, verb chips | UPDATES BRANCH / CREATES BRANCH / DELETES BRANCH |
| Card | Git push, force-push chip (beside UPDATES BRANCH on a non-fast-forward change; red) | FORCE-PUSH |
| Card | Git push, new-branch old value | (none) |
| Card | Git push, field label + helper: Capabilities | Capabilities. Technical settings git attaches to every push. Your approval covers them too. |
| Card | Git push, field label + helper: Push options | Push options. Extra instructions attached to this push, shown in full. |
| Card | Git push, empty capabilities or push options | none |
| Card | Git push, long list expand control | Show {n} more lines |
| Card | Pending, REST write title (verb from method: POST Create, PATCH Edit, PUT Replace, DELETE Delete) | {Verb} `{path}` in {owner/repo}. Superseded in part by CTO F52: POST is the only method the allowlist admits, so the verb is always Create. |
| Card | Pending, REST write title, upload host | Superseded by CTO F52: the uploads host is not on the allowlist (was "Upload a file to `{path}` in {owner/repo}"). |
| Card | REST, field label + helper: Request | Request. The action (method chip) and the GitHub address it changes, exactly as your agent will send them. |
| Card | REST, method chip helper | POST creates something new: a pull request or a comment. |
| Card | REST, field label + helper: Query | Query. Extra details added to the address. |
| Card | REST, Body | Not shown. Your approval covers only a body with this fingerprint: |
| Card | REST, Body footnote | A different body needs a new approval. |
| Card | Pending, info line (git push) | If you approve, your GitHub access can be used once, for these exact branch changes, in this conversation only. |
| Card | Pending, info line (REST) | If you approve, your GitHub access can be used once, for this exact request, in this conversation only. |
| Card | Pending, footer hint (git push / REST) | One-time · these exact branch changes / One-time · this exact request |
| Card | Pending, buttons | Deny / Approve |
| Card | Warning: force-push (title) | Overwrites the history of `{branch}` |
| Card | Warning: force-push (body) | This is a force-push. Instead of adding to the branch, it replaces what is on GitHub now. Work on this branch that your agent's version does not include will no longer be on the branch. |
| Card | Warning: force-push, history not confirmed (extra line in the force-push warning when `fast_forward` is `unknown`, CTO F51; copywriter sign-off owed, C4) | Soleur could not confirm this keeps the branch history, so it is shown as a force-push. |
| Card | Warning: branch deletion (title) | Deletes the branch `{branch}` |
| Card | Warning: branch deletion (body) | This removes the branch from {owner/repo}. Work that exists only on this branch will no longer appear in the repository. |
| Card | Warning: DELETE request (title) | Superseded by CTO F52: no DELETE request is admitted (was "Deletes `{path}` in {owner/repo}"). |
| Card | Warning: DELETE request (body) | Superseded by CTO F52: no DELETE request is admitted. |
| Card | Pending, member who requested it | You requested this. Waiting for an Owner's approval. |
| Card | Pending, member who did not request it | An action in this conversation is waiting for an Owner's approval. |
| Card + landing | Out of date (409), alert title | Your approval was not recorded |
| Card + landing | Out of date (409), alert body | This card is out of date: the request changed after you saw it, or this page is running an older version of Soleur. Your GitHub access was not used for this {push / request}. Reload to see the current request, then decide again. |
| Card + landing | Out of date (409), buttons | Deny / Reload request |
| Card + landing | Out of date (409), footer hint | Approve returns after a reload |
| Card | Out of date, older client bundle (existing `decideFailed`) | We couldn't confirm your decision. Reload to see this request's current state, then try again if it still needs you. |
| Card | Approved, badge | Approved · one use |
| Card | Approved, decider label | {Today 10:42} · by {you / name} |
| Card | Approved, title (git push / REST) | Approved. This push can use your GitHub access once. / Approved. This request can use your GitHub access once. |
| Card | Approved, line | Approved at {time}. Your GitHub access can be used once, for this exact {push / request}, when your agent retries it. This card does not report whether GitHub accepted it. |
| Card | Approved, not yet used, revoke hint | Changed your mind? Revoking stops your GitHub access from being used for this push, if it has not been used yet. The same push is then refused in this conversation for 1 hour. |
| Card | Approved, revoke button / pending label | Revoke approval / Revoking |
| Card | Approved, used | Your GitHub access was used once for this {push / request}. This card does not report whether GitHub accepted it. |
| Card | Approved, used, badge | Used once |
| Card | Approved, agent still waiting (not yet used) | The Approved title and line above. "Used" appears only once the row is consumed. |
| Card | Approved, agent stopped waiting (vend `approvedLate`) | Approved. Your GitHub access can be used once for this {push / request}. Your agent stopped waiting, so ask it to try the same {push / request} again in this conversation. |
| Card + landing | Approved, landing page (vend `approvedLateNeutral`) | Approved. If your agent is still waiting it will continue; if not, ask it to try the same {push / request} again in this conversation. |
| Card | Approved but unusable, badge | Superseded by CTO F32: no vend `unusable` state (was "Approved · can't be used"). |
| Card | Approved but unusable, line | Superseded by CTO F32: no vend `unusable` line. |
| Card | Revoke came too late (vend `revokeTooLate`) | Your revoke came too late: your GitHub access was already used once for this {push / request}. |
| Card | Denied, badge | Denied |
| Card | Denied, title | You denied this {push / request} |
| Card | Denied, line | Your GitHub access was not used for this {push / request}. The same {push / request} is refused in this conversation for 1 hour; after that your agent can ask again. |
| Card | Revoked, badge / title | Revoked / Approval revoked |
| Card | Revoked, line | Revoked at {time}. Your GitHub access can't be used for this {push / request}. The same {push / request} is refused in this conversation for 1 hour; after that your agent can ask again. |
| Card | Expired, badge / time label | Expired / Expired {day time} after 1 hour |
| Card | Expired, title | Nobody decided in time |
| Card | Expired, line | This request expired. Your GitHub access was not used for this {push / request}. Ask your agent again if you still want this {push / request}. |
| Card + landing | Already decided, badge | Already decided |
| Card + landing | Already decided, line (existing `alreadyDecidedLine`) | This request was already decided before your tap. Your decision was not recorded, and nothing changes for your agent. |
| Card + landing | Already decided, same decision (existing `alreadyDecidedSameLine`) | Another Owner recorded the same decision before your tap. Nothing changes for your agent. |
| Inbox | Needs you, git push title | Approval needed: push to {n} {branch / branches} in {owner/repo} with the GitHub access you connected to Soleur |
| Inbox | Needs you, REST title | Approval needed: {verb, lower case} `{path}` in {owner/repo} with the GitHub access you connected to Soleur |
| Inbox | Needs you, sub-line | {agent} · {conversation title} |
| Inbox | Needs you, hint (git push / REST) | Open to see the exact branch changes and decide / Open to see the exact request and decide |
| Inbox | FYI, expired | Approval expired: {push to {owner/repo} / {verb} `{path}`}. Your GitHub access was not used for this {push / request}. |
| Inbox | FYI, expired, sub-line | {agent} · {conversation title} · Ask your agent again if you still want this. |
| Inbox | FYI, approved but never used | You approved this, but your agent never asked again: {push to {owner/repo} / {verb} `{path}`}. Your GitHub access was not used for this {push / request}. |
| Inbox | FYI, approved but never used, sub-line | {agent} · {conversation title} · In your inbox only, no notification |
| Thread | Expiry nudge | This request expired. Your GitHub access was not used for this {push / request}. |
| Push notification | Request (existing, unchanged) | Approval needed / A request needs your decision. Open to review. |
| Push notification | Expiry (existing, unchanged) | Approval request expired / A request expired before it was decided. It ran nothing. |
| Email | Request (existing, unchanged) | Subject: Soleur: a request needs your decision. Body: A request from one of your agents in {workspace} needs your decision. Open Soleur to see exactly what it would do, then approve or deny. If you do nothing, it expires on {date time UTC} and the request runs nothing. CTA: Open request |
| Email | Expiry (existing, unchanged) | Subject: Soleur: a request expired without being run. Body: A request from one of your agents in {workspace} expired before it was decided. This request ran nothing. If you still want it done, ask your agent again in Soleur. CTA: Open Soleur |
| Email | Footnote (existing, unchanged) | You are receiving this because you are the Owner of {workspace}. Request details are left out of this email on purpose. |
| Agent | no-approval | This needs the workspace Owner's approval to use their GitHub access. An approval card is now in this conversation. Tell the user it is waiting for the Owner and stop; do not retry in a loop. Retry the exact same command only after the Owner decides. Do not amend, rebase or add commits: any change makes it a new request. |
| Agent | no-approval, after a used approval | The Owner's approval for this exact request was already used once. It does not cover a second attempt. If GitHub rejected the first attempt, do not retry it: tell the user what GitHub said and stop. Otherwise a new approval card is now in this conversation; tell the user it is waiting for the Owner and stop. Retry the same command unchanged only after the Owner decides. |
| Agent | pending | An approval for this exact request is still waiting for the workspace Owner. Tell the user and stop; do not retry in a loop. Retry the same command unchanged only after they decide. Do not amend, rebase or add commits: a new commit changes the request and needs a new approval. |
| Agent | pending, requester is a member | This is waiting for a workspace Owner. Only an Owner can approve it. Tell the user and stop; do not retry in a loop. Retry the same command unchanged only after they decide. Superseded (CPO P1, 2026-12-10): no producer; the pending row already names the Owner as the decider. |
| Agent | denied | Superseded by CTO F57: no producer answers `denied` (the retry reads `no-approval`, or `denied-recently` from the create). |
| Agent | denied-recently | The workspace Owner denied or revoked this exact request less than an hour ago, so no new approval card was shown. Their GitHub access was not used for this {push / request}. You can ask again after {time}. Ask the user what they want instead. |
| Agent | expired | Superseded by CTO F57: no producer answers `expired` (the retry reads `no-approval` and a new card is shown). |
| Agent | cap | This workspace already has 20 requests to use the Owner's GitHub access waiting for a decision, so no new card was shown. The Owner's GitHub access was not used for this {push / request}. Ask the user to decide the waiting requests in their inbox, then retry. |
| Agent | cap, conversation limit (AP429) | This conversation already has 5 requests to use the Owner's GitHub access waiting for a decision, so no new card was shown. The Owner's GitHub access was not used for this {push / request}. Ask the user to decide the waiting requests in their inbox, then retry. |
| Agent | approval-unavailable | The approval check did not answer in time. The Owner's GitHub access was not used for this {push / request}. Retry the same command once in a minute; if it fails again, tell the user. |
| Agent | cap, per-requester limit (AP432; deferred migration, PR-4 precondition) | You already have 10 requests waiting for the workspace Owner. The Owner's GitHub access was not used for this {push / request}. Ask the user to decide the waiting requests in their inbox before you ask again. |
| Agent | flag-off | Using the Owner's GitHub access is not turned on for this workspace. Their GitHub access was not used for this {push / request}. For a push, use the `github_push_branch` platform tool. |
| Agent | chain-dead | The connection this session uses to reach GitHub is down. The Owner's GitHub access was not used for this {push / request}. Do not retry in a loop; tell the user that changes to GitHub can't be made from this conversation and suggest starting a new one. Superseded by CPO P-d (2026-12-10): see the next row. |
| Agent | chain-dead (CPO P-d, 2026-12-10) | The connection this session uses to reach GitHub is down and does not come back in this session. The Owner's GitHub access was not used for this {push / request}. Do not retry in a loop. Tell the user that GitHub can't be reached with the Owner's GitHub access from this conversation right now. For a push, use the `github_push_branch` platform tool; to open a pull request, use the `create_pull_request` platform tool. If the user asks again later, retry the same command unchanged once: an approval the Owner already gave still covers it until 1 hour after it was requested. If that retry is refused the same way, suggest starting a new conversation, where the Owner must approve again. |
| Agent | session-restart-required | GitHub access settings for this workspace changed during this conversation. The Owner's GitHub access was not used for this {push / request}. Ask the user to start a new conversation, then retry there. For a push, use the `github_push_branch` platform tool. |
| Agent | graphql-refused | GitHub GraphQL requests can't use the Owner's GitHub access, so `gh pr create` is refused here. The Owner's GitHub access was not used for this {push / request}. To open a pull request, use the `create_pull_request` platform tool. Superseded by CPO P5 (2026-12-10): see the next row. |
| Agent | graphql-refused (CPO P5, 2026-12-10) | GitHub's GraphQL API can't be used with the Owner's GitHub access in this conversation, for reads or for writes, so commands such as `gh pr create`, `gh pr view` and `gh pr list` are refused here. The Owner's GitHub access was not used for this {push / request}. Do not retry through GraphQL. To read, use the REST API instead, for example `gh api repos/{owner}/{repo}/pulls`. To open a pull request, use the `create_pull_request` platform tool. |
| Agent | body-too-large | This request's body is larger than 3 MiB, the most one approval can cover. The Owner's GitHub access was not used for this {push / request}. Split the change into smaller requests. |
| Agent | internal | Something went wrong on Soleur's side while checking this request. The Owner's GitHub access was not used for this {push / request}. Retry once; if it fails again, tell the user. |
| Agent | not-allowlisted, outside-allowlist | This conversation can use the Owner's GitHub access only for its own repositories, and this {push / request} is not for one of them. This includes public repositories and GitHub dependencies such as `npm install github:...`. The Owner's GitHub access was not used for this {push / request}. Do not retry it with another URL, tool or command for the same repository: each is refused the same way. Tell the user which repository you needed and that it can't be reached from this conversation. |
| Agent | not-allowlisted, host-spelling | This {push / request} names a GitHub host in a form Soleur does not accept, such as with a port, a user name or a trailing dot. The Owner's GitHub access was not used for this {push / request}. Write the host exactly as `github.com`, `api.github.com` or `uploads.github.com`, with nothing added, and retry once. If it is refused again, tell the user. |
| Agent | session-restart-required, web-off, web access never seen on in this session | Agent web access is off for this workspace, so this conversation can't reach GitHub with the Owner's GitHub access. The Owner's GitHub access was not used for this {push / request}. Do not retry in a loop. Tell the user that a workspace Owner can turn on Agent web access in the workspace settings, then start a new conversation and retry there. For a push, use the `github_push_branch` platform tool. |
| Agent | settings read failed (flag-off/read-failed, flag-off/fell-back, approval-unavailable/web-read-failed) | Soleur could not read this workspace's GitHub access settings just now. The Owner's GitHub access was not used for this {push / request}. Retry the same command once in a minute; if it fails again, tell the user. |
| Agent | body-too-large, push | This push sends more than 3 MiB, the most one approval can cover. The Owner's GitHub access was not used for this push. Do not amend, squash or rebase to make it smaller. Push fewer new commits at a time, for example an earlier commit first with `git push origin <commit>:refs/heads/<branch>`, and tell the user each push needs its own approval. Or use the `github_push_branch` platform tool. If one commit alone is over 3 MiB, tell the user it can't be pushed from here. |
| Agent | approval-unavailable, hash-divergence (CPO P4) | Soleur could not match this {push / request} to the Owner's approval, so the approval was not used, even if the Owner's card shows it as approved. The Owner's GitHub access was not used for this {push / request}. Do not retry it: each retry is refused the same way. Tell the user the approval could not be used and that this needs a fix on Soleur's side. For a push, use the `github_push_branch` platform tool. |
| Agent | invalid-action, too-many-updates (push; CPO P6) | This push updates more than 100 refs at once, the most one approval can cover. The Owner's GitHub access was not used for this push. Do not retry it with `--tags`, `--all` or `--mirror`. Push only the branches and tags the user asked for, at most 100 refs per push, for example `git push origin <branch>` or `git push origin <tag1> <tag2>`, and tell the user each push needs its own approval. |
| Agent notice | chain-dead (F1; copywriter sign-off owed, C4) | Soleur notice: the connection this session uses to reach GitHub is down and does not come back in this session. If a recent `git` or `gh` command failed with a proxy error or HTTP 503, this is why. From now on the Owner's GitHub access can't be used in this session, and `git` and `gh` commands that reach GitHub will fail here, including reads such as `git fetch`. Do not retry them in a loop or try to work around the failure. Tell the user GitHub can't be reached with the Owner's GitHub access from this conversation right now. Use the platform tools instead: `github_push_branch` for a push, `create_pull_request` to open a pull request, and `github_read_pr`, `github_read_issue`, `github_list_pull_requests` or `github_read_ci_status` to read. If the user asks again later, retry the same command unchanged once: an approval the Owner already gave still covers it until 1 hour after it was requested. If that retry fails the same way, suggest starting a new conversation, where the Owner must approve again. |
| Agent notice | token-expiry (F1, R2, CPO Q3; copywriter sign-off owed, C4) | Soleur notice: this session has reached its limit of about 1 hour for using the Owner's GitHub access. If a recent `git` or `gh` command failed with a proxy error or HTTP 503, this is why. From now on the Owner's GitHub access can't be used in this session, and `git` and `gh` commands that reach GitHub will fail here, including reads such as `git fetch`. Do not retry them or try to work around the failure. Use the platform tools instead: `github_push_branch` for a push, `create_pull_request` to open a pull request, and `github_read_pr`, `github_read_issue`, `github_list_pull_requests` or `github_read_ci_status` to read. If the user needs `git` or `gh` with GitHub again, tell them about the 1-hour limit and suggest starting a new conversation, where any push needs a new approval. |
| Agent notice | web-off, flag-off, warm-reresolve (F1; the `session-restart-required` text with the session sentence; copywriter sign-off owed, C4) | GitHub access settings for this workspace changed during this conversation. From now on the Owner's GitHub access can't be used in this session. Ask the user to start a new conversation, then retry there. For a push, use the `github_push_branch` platform tool. |
| Agent notice | refused, default (F1, F2; copywriter sign-off owed, C4) | Soleur notice: this session has no GitHub access for `git` or `gh`, so commands that reach GitHub will fail here, including reads such as `git clone`, `git fetch` and `gh api`. The Owner's GitHub access can't be used from the command line in this session. Do not retry those commands or try to work around the failure. Use the platform tools instead: `github_push_branch` for a push, `create_pull_request` to open a pull request, and `github_read_pr`, `github_read_issue`, `github_list_pull_requests` or `github_read_ci_status` to read. If the user's request needs something these tools can't do, tell the user it can't be done from this conversation right now; otherwise you do not need to mention this. |
| Agent notice | refused, no connected repository (F1, CPO Q5, P-h variant b; copywriter sign-off owed, C4) | Soleur notice: this conversation is not connected to a GitHub repository, so `git` and `gh` commands that reach GitHub will fail here, including reads such as `git clone` and `gh api`. The Owner's GitHub access can't be used in this session. Do not retry those commands or try to work around the failure. If the user's request needs GitHub, tell the user this conversation is not connected to a GitHub repository; to work on one, the workspace owner selects Set Up Project in the Project section of the workspace settings, and then the user starts a new conversation. |

## Strings changed from the wireframes, and why

1. **Info line (24, 25, 26): removed "Your agent never receives your token."** It is a security claim the frozen legal text has to make first; the card restates only what the request binds (once, exact action, this conversation).
2. **Titles (24, 25): "Your agent wants to push to GitHub with your GitHub access" and "...change something on GitHub..." became outcome titles** ("Push to `main` in owner/repo", "Edit `{path}` in owner/repo"), per AC-A6. The bound action carries branch changes, not a commit count, so the title counts branches. If the canonical form gains a count, use "Push {n} commits to `{branch}` in {owner/repo}".
3. **Field labels: "Ref updates" became "Branch changes", and each field gained a one-line plain explanation** for a non-technical Owner. Capabilities helper: "Sent by git" became "Technical settings git attaches", which drops a banned outcome word.
4. **Countdown and expiry: "Expires in 23h 56m" and "Expired Wed 10:42 after 24h" became 1-hour values.** The vend RPC fixes `expires_at = now() + 3600 s`.
5. **Out of date (26): "Nothing was sent to GitHub" became "Your GitHub access was not used."** The new line names the access state and avoids "sent".
6. **Denied (27): "asking again with the same push is allowed" became "the same push is refused for 1 hour".** A deny blocks an identical request for 3600 s (AP431, `denied-recently`).
7. **Expired inbox row (28): removed "Saved for your agent. Asking again with the same push is allowed."** An expired request saves nothing.
8. **Never-used row (28): "Inbox only, no push" became "In your inbox only, no notification".** On a push card, "push" reads as a git push.
9. **Agent text at expiry (28): reason `approval-expired` became `expired`** (the `VEND_REASONS` name), and "The push was not sent" became "The Owner's GitHub access was not used."
10. **Revoke hint and approved line:** "the push succeeded" became "GitHub accepted it", and a **"Used once" state was added** for a consumed approval, which the wireframes leave implicit.
11. **Open question:** AC-A6 also lists branch creation as a separate warning. This deck follows the brief: three warnings, with branch creation shown only as the CREATES BRANCH chip.

## Review edits (plan review, 2026-12-05)

CMO seat: approved badge and line no longer suggest the agent holds the token; `chain-dead` no longer reads as the GitHub Actions product; `denied-recently` gives the time the block lifts; DELETE and inbox REST titles name the path and repository. This deck overrides wireframes 24-28 wherever they differ (1 h expiry, denied wording).

Operator decision 2026-12-05 (brand): the first mention on each surface says "the GitHub access you connected to Soleur" (it is the workspace's GitHub connection, not the Owner's personal account); later mentions on the same surface say "your GitHub access".

CLO re-screen 2026-12-05 (AC-L11): "was not used" is scoped to this push or request (reads use the access without approval); the denied block is per conversation; `chain-dead` drops "protected"; "Your agent never receives your token" stays out until the C-4 production measurement.

CPO P1 (2026-12-10, review of PR #13848): five Agent rows added, chosen by subreason and session history, with the reasons unchanged (F85): `not-allowlisted` split by `outside-allowlist` (reads and writes) and `host-spelling`; `session-restart-required` / `web-off` when web access was never seen on in the session (the "changed during this conversation" row still applies when it turns off mid-session); one retry-once row for the three settings read failures; and a push row for `body-too-large` (the request row stays for requests). The "pending, requester is a member" row is superseded: no producer. On the git POST legs these texts reach the agent as `remote:` lines (CTO R1).

CPO P4-P7 (2026-12-10, fix round of PR #13848): `hash-divergence` and `too-many-updates` rows added (`too-many-updates` only when the update count is over `VEND_PUSH_MAX_UPDATES`; zero updates, a refused `fast_forward` push option and a parse failure keep the generic `invalid-action` text); `graphql-refused` replaced; every Agent row is printable ASCII, because git's GET leg sends no charset, and a test renders every agent text and checks it. Card, email and legal rows are unchanged. Ruling: `knowledge-base/project/specs/archive/20261210-132822-feat-credential-broker-pr3b-11637/rulings/review-2-cpo-ruling.md`.

Known pre-detection window (CTO R12; PR-3b2 Phase 1.5, measured 2026-12-11; not shipped text, no new agent row): while a hung transform hook is not yet marked dead, `git` prints nothing on stdout or stderr and waits with no timeout of its own (measured: `git ls-remote` silent until killed at 15 s; curl waits until its own `-m` limit). The chain watchdog's probe timeout is the only detector; the `chain-dead` notice follows at the next Bash call after detection. A hook that answers with a gRPC error instead gives `git` `remote: bad gateway` and `fatal: unable to access '...': The requested URL returned error: 502`. Evidence: `knowledge-base/project/specs/feat-credential-broker-pr3b2-11637/premise-probe-measurements.md`.
