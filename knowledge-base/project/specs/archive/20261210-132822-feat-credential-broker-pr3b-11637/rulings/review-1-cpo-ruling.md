# CPO rulings, PR #13848 review (2026-12-10)

P1: APPROVED with two changes:
- The `requesterIsMember` row is DROPPED, not wired.
- The settings-read retry text covers all three read failures: `flag-off/read-failed`, `flag-off/fell-back` and `approval-unavailable/web-read-failed`. It applies to pushes and requests alike.

Reasons stay as F85 ruled them; only the text changes, chosen by subreason and session history. Write `{push / request}` the same way the existing rows do.

**Agent | not-allowlisted, outside-allowlist** (reads and writes)
> This conversation can use the Owner's GitHub access only for its own repositories, and this {push / request} is not for one of them. This includes public repositories and GitHub dependencies such as `npm install github:…`. The Owner's GitHub access was not used for this {push / request}. Do not retry it with another URL, tool or command for the same repository: each is refused the same way. Tell the user which repository you needed and that it can't be reached from this conversation.

**Agent | not-allowlisted, host-spelling**
> This {push / request} names a GitHub host in a form Soleur does not accept, such as with a port, a user name or a trailing dot. The Owner's GitHub access was not used for this {push / request}. Write the host exactly as `github.com`, `api.github.com` or `uploads.github.com`, with nothing added, and retry once. If it is refused again, tell the user.

**Agent | session-restart-required, web-off, web access never seen on in this session**
> Agent web access is off for this workspace, so this conversation can't reach GitHub with the Owner's GitHub access. The Owner's GitHub access was not used for this {push / request}. Do not retry in a loop. Tell the user that a workspace Owner can turn on Agent web access in the workspace settings, then start a new conversation and retry there. For a push, use the `github_push_branch` platform tool.

(When web access turns off mid-session, the existing `session-restart-required` row still applies. The CTO rules on whether the core latches on the first off it observes.)

**Agent | settings read failed** (`flag-off/read-failed`, `flag-off/fell-back`, `approval-unavailable/web-read-failed`)
> Soleur could not read this workspace's GitHub access settings just now. The Owner's GitHub access was not used for this {push / request}. Retry the same command once in a minute; if it fails again, tell the user.

**Agent | body-too-large, push** (the existing row stays for requests)
> This push sends more than 3 MiB, the most one approval can cover. The Owner's GitHub access was not used for this push. Do not amend, squash or rebase to make it smaller. Push fewer new commits at a time, for example an earlier commit first with `git push origin <commit>:refs/heads/<branch>`, and tell the user each push needs its own approval. Or use the `github_push_branch` platform tool. If one commit alone is over 3 MiB, tell the user it can't be pushed from here.

**Provisional push kind before step 3:** APPROVED. It needs no new text.

**Agent | pending, requester is a member:** DROP. Mark the deck row "Superseded (CPO P1, 2026-12-10): no producer; the pending row already names the Owner as the decider." Remove the dead branch and the `requesterIsMember` context field (grep for other users first).

**Optional, carried with the P2 follow-up (do not implement now):** `unclassified` on a read. Text:
> Soleur does not yet support this kind of GitHub download with the Owner's GitHub access, such as Git LFS files, release downloads or source archives. The Owner's GitHub access was not used for this request. Do not retry it through another URL; tell the user which file you needed.

Adding `subreason` to the JSON body is the CTO's call. My product preference is to land R1 (the git-visible push reply) in PR-3b1.

P2: AGREE, with one addition: the follow-up must BLOCK turning the flag on for any real workspace. Add these User-Brand Impact lines, and replace `#13871` with the follow-up issue number once it is filed:

- **[Updated 2026-12-10] Known PR-3b2 consequence (CPO P2), reads outside the allowlist:** with the flag on, a GitHub read of a repository outside the conversation's repositories is refused, not forwarded. That covers a public `git clone`, an `npm install github:…` or `pip install git+https://github.com/…` dependency, and a release download. All of these work today because production sends GitHub traffic direct. The agent is told the repository can't be reached from this conversation. Follow-up #13871: PR-3b2 decides whether off-allowlist reads are forwarded without the credential (CLO re-screen required). That decision is a precondition for turning the flag on for any workspace.
- **[Updated 2026-12-10] Known PR-3b2 consequence (CPO P2), own-repository reads with no read rule:** some reads of the conversation's own repository are refused as `unclassified` because no read rule matches. These are Git LFS downloads (batch API), release downloads, source archives, and API calls by repository id after a rename. The same follow-up #13871 decides whether each gets a read rule or the read-specific refusal text, before the flag is turned on.

P3: AGREE, all three. The REST-body line needs a tracking issue for showing the body: cite B-5's issue if one exists, otherwise file one.

- **[Updated 2026-12-10] Accepted scope-out (CPO P3), REST write body not shown:** an Owner approving a REST write, such as a pull request or a comment, sees the method, path, query and a fingerprint of the body, not the body itself (PR-3a B-5). One approval can publish text the agent chose through the workspace's GitHub connection, including on a public repository. The approval binds that exact body, so a different body needs a new approval. Showing the body is tracked in #13872.
- **[Updated 2026-12-10] Bounded residual (CPO P3), revocation window:** after an Owner turns off the flag or Agent web access, a running conversation can still use the GitHub access for up to 35 s (Guard 7: the 30 s flag cache in PR-3b2 plus the hook's deadlines). In that window a read can still carry the credential. A write still needs its own approved, unconsumed row. The leak line above ("a credential attached to a request after the flag or web access was turned off") means "after this window", not "at the instant of the change".
- **[Updated 2026-12-10] Known card inaccuracy (CPO P3), "Used once" without delivery:** if an approval is consumed and the session's latch then refuses the write (flag or web access turned off in between), the approval stays spent (F21/F96). The card shows "Used once" and "Your GitHub access was used once for this {push / request}", although nothing reached GitHub. The card already says it does not report whether GitHub accepted the write. Wording that separates "spent" from "delivered" stays an ADR-325 precondition before the card ships with the core.
