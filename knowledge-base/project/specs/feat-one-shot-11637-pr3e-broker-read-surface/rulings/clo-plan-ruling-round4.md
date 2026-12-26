# CLO fourth-round ruling, 2026-12-26 (K9 to K13, final text)

**K9 and K10 are permitted with the corrected text below. Nothing in K9 to K13 blocks the merge, provided git-lfs stays off PATH.**

## Rulings

**K9: Ruled by CLO agent, 2026-12-26: permitted, and my earlier wording was wrong.** Rationale: Soleur supplies no credential and decrypts nothing, and flag-off sessions with web access on have the same direct access today. The case goes into R8. Conditions:
1. No notice, memo or agent text calls this access read-only.
2. The sentence that writes need Owner approval is limited to sessions with a running injector.
3. The CPO decides whether the open agent text also says never to use a GitHub credential found in files or messages. I recommend it, because it is the only mitigation open to us here.

**K10: Ruled by CLO agent, 2026-12-26: permitted; R7 and the notice bullet now cover every signed link GitHub puts in a reply.** Rationale: such a link opens one file the session may already read. Conditions:
1. The L4.2 test also plants a signed address in a `Location` header and finds no part of it in any log.
2. The L4.4 measurement before flag-on also covers one Actions log link and one artifact link. Record host, lifetime and header names, never the link.

One correction to my text: I wrote that Soleur "does not read or keep" the link. That holds for the injector and the hook only. A command can print the link, and it is then part of the conversation.

**K11: Ruled by CLO agent, 2026-12-26: no sentence in the memo or the attestation list is false. One notice sentence is incomplete.** "Two kinds of session reach none of these hosts" leaves out sessions with web access off, so it is replaced below. Memo section 17 item 5 now states the npm and log-host loss. The operator row in the decision index and the exception named in the PR body mention GitHub reads only. Both must add the npm registry and the Actions log hosts. That stays non-blocking for this PR.

**K12: Ruled by CLO agent, 2026-12-26: the order is confirmed.**
1. The code review and its fixes finish first.
2. The workflow is green on that head, and the CLO attests it.
3. After that, only commits carrying the attestation and its pointers are allowed.
4. The workflow is also green on the last head. A re-run after an infrastructure failure does not re-open anything.
5. If main must be merged in after the attestation, the CLO compares the attested files first. If none of them changed, one dated line in the attestation is enough. Otherwise it re-opens.

**Gate B-9 is split:**
- **For this attestation:** the B-9 rows already in the workflow pass on the new pin with the `replace` mechanism. These are `hook-killed-latch`, `hook-hung-watchdog`, `channel-timeout` and the probe's `hook-refuses-client-cert`. No credentialed request may reach upstream in any of them.
- **For flag-on, recorded on #13946:** the B-9 measurement on the production host, together with B-2.

**K13: Ruled by CLO agent, 2026-12-26: yes, it would block.** R7 covers State B only, and L12.4 bars flag-off changes, so git-lfs on PATH would need its own ruling. Off PATH, with flag-off sessions unchanged, there is no objection.

## Final text: B-11 notice

**s.1.1, "Which repositories get the token":**

> - **Which repositories get the token.** Recognised reads of the session's own repository, if it is on the workspace's B-1 allowlist, receive the session-scoped installation token without creating an approval row. In a session with a running injector, writes to the four GitHub hosts (git push, REST writes, and, once Gate B-6 is satisfied, GraphQL mutations) require explicit Workspace Owner approval of that exact request.

**s.1.1, "Sessions without the injector":**

> - **Sessions without the injector.** The injector may be refused or may be unable to start. If Agent web access was on when the session started, Soleur then decrypts none of the GitHub traffic of its sandboxed commands and puts no GitHub token in its sandbox. Those commands can reach `github.com` and `api.github.com` directly, and `registry.npmjs.org` and GitHub's Actions log storage hosts through the egress gateway. Soleur gives them no credential, so by default they see what those hosts show to anyone who is not signed in. This access is not limited to reading. A command that uses a GitHub credential from another source, for example one found in a file, can read and write with that credential's rights, `git push` included. Soleur does not check, approve or record those requests to GitHub. Three kinds of session reach none of these hosts: one that starts with Agent web access off, one in a workspace with no known GitHub App installation, and one whose injector was stopped before the session began.

**s.1.1, "Turning web access off during such a session":**

> - **Turning web access off during such a session.** Soleur decides what a session can reach when the session starts. If a Workspace Owner turns Agent web access off while a session without the injector is running, its commands lose the npm and log storage hosts, at the latest when the session handles its next message. They can still reach `github.com` and `api.github.com` directly, as described above and without a credential from Soleur, until that session closes. In a workspace enrolled in State B, a session started after that reaches none of these hosts.

**s.1.1, replaces the "Git LFS links" bullet:**

> - **Signed download links.** For some reads of the session's own repository, GitHub's reply contains a link that opens one file without a token for a limited time that GitHub sets. Examples are a Git LFS file (about one hour), an Actions log and an Actions artifact. The link reaches the sandbox. The injector and the approval hook do not store or log it. If a command prints it, it becomes part of the conversation, like any other command output.

**s.1.4, last sentence:**

> With Soleur's token, pushes and other writes can proceed only once a Workspace Owner has approved them.

**Revision history, second sentence:**

> Sections 1.1, 1.2 and 1.4 now describe requests sent without a credential, the file and package hosts, sessions without the injector, what turning web access off does to them, signed download links and the refusal for private repositories in a fork network (PR #14634).

## Final text: memo section 17

**Item 5:**

> 5. **Refused sessions.** This item applies only when web access was read as on at the start of the session and a GitHub App installation is known. When the chain is then refused at `b1-refused`, `mint-failed`, `spawn-failed`, `repository-fork-network`, `flag-unreadable` or `scope-empty`, sandboxed commands can reach `github.com`, `api.github.com`, `registry.npmjs.org` and the log storage hosts without a token from Soleur and without decryption. That includes a session with no connected repository. It is access to the hosts, not read-only access (R8), and it adds nothing to what the same session reaches today with the broker flag off. `web-off`, any refusal with no known installation, and any refusal with web access off or unread stay closed. At `web-off` that also closes the npm registry and the log storage hosts, which a flag-off session given a GitHub token reaches today whether or not web access is on. A chain that is disposed before the agent starts, or that ends after the agent has started, does not open this access.

**Item 7:**

> 7. **Residual R7, signed download links (accepted for state B).** For some credentialed reads of the session's own repository, GitHub's reply holds, in its body or its `Location` header, a link that opens one file without a token for a limited time set by GitHub. Examples are a Git LFS object (about one hour), an Actions log and an Actions artifact. The link reaches the sandbox, could be printed into the conversation or passed on, and can outlive the revocation of the token. The injector and the hook do not store or log it. It opens only a file the session may already read.

**Item 8:**

> 8. **Residual R8, content sent out and credentials from elsewhere (accepted for state B; extends R2).** An agent can put content into the address of a request to GitHub, or send it to one of the hosts of item 4, for example with an upload address made elsewhere. No person sees each request. While the chain is live, the bounds are the host list and, for the four inject hosts, the removed headers and gated writes. Requests to the hosts of item 4 are not judged, so a credential from elsewhere, such as an npm token, works there. In a session of item 5 the only bound is the host list. Its requests to `github.com` and `api.github.com` go directly: no hook judges them, no header is removed and no gateway line records them. A command that brings a GitHub credential from elsewhere can read and write there with that credential's rights, `git push` included, without a vend approval. Soleur supplies no such credential. Flag-off sessions with web access on have the same direct access today.

**Item 9:**

> 9. **Residual R9, web access turned off during a refused session (accepted for state B).** Web access is read when the session starts. If the Owner turns it off later, the forwarder and its gateway token end, at the latest at the session's next dispatch, and with them the npm and log storage hosts. `github.com` and `api.github.com` are on that session's `NO_PROXY` and are reached directly, so its commands can still send them requests, without a credential from Soleur, until the running session closes. Everything R8 says about a session of item 5 applies until then. Sessions with the broker flag off behave the same way today. While the flag is on, a session started after the switch-off is refused at `web-off` and stays closed.

**Item 10, replace the sentence that starts "Before any flag-on, the lifetime of an LFS link":**

> Before any flag-on, the storage host, the lifetime and the reply's header names are measured with a Jikigai test repository for one Git LFS link, one Actions log link and one Actions artifact link, and no link is recorded.

**Frontmatter key.** Replace "and anonymous GitHub access for refused sessions with web access on at session start and a known installation" with:

> and direct GitHub access without a token from Soleur for refused sessions with web access on at session start and a known installation

**Compliance-posture comment.** Replace "anonymous GitHub access for refused sessions" with:

> direct GitHub access without a token from Soleur for refused sessions

Everything else from round 3 stands, including section 17 item 2 and the section 15 item 4 marker. L14 stands: no operator decision is needed for the merge.

## Not verified

- **Behaviour in K9 and K10:** I ran nothing. That a command can push with its own credential follows from the direct route in code. The signed Actions links follow from the comment above `GITHUB_ACTIONS_LOG_ACCOUNTS`.
- **Other signed links:** I expect private source archives and private release files to work the same way, but did not check. The texts say "examples", so they hold either way.
- **Link lifetimes:** "about one hour" for LFS still rests on your earlier statement.
