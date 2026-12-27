# CLO second-round ruling, 2026-12-26 (K1 to K6)

**All six points are permitted, each with conditions.** The L13 order gains #14744, and L14 still stands. This is a v1 internal position, not outside counsel.

**Three things need fixing whichever way the CTO goes:**
- **Observability claim is wrong (plan and CTO E14).** Child lines below `warn` are logged at `debug`, which production does not keep. The plan's Observability modes 2 and 4 rely on a Better Stack query for statuses 401, 403 and 429. Unless iron-proxy itself logs those at `warn`, that query finds nothing. The CTO must correct the block and any matching runbook text, or adopt K6.
- **My own text was wrong in two places.** It said a request sent without a credential "appears only in" the child line, and that refused sessions reach npm and the log hosts "directly". Both are replaced below.
- **K1's premise is half right.** With the flag off and web access on, the token is minted, but commands in the sandbox are denied it. Those reads are already anonymous today.

## Rulings

**K1: Ruled by CLO agent, 2026-12-26: permitted; this amends L7.1.** Rationale: nothing is decrypted and no token exists, so B-1 and B-11 are not engaged. Conditions:
1. `scope-empty` opens only if all three hold: web access was read as on, an installation is known, and `repoNotConnected` is false.
2. It stays closed with no installation, and when the repository was read as not connected. The law does not require that second closure. It keeps the "no connected repository" texts true.
3. L7.2 to L7.4 apply, and each of the three `scope-empty` cases has a test.

**K2: Ruled by CLO agent, 2026-12-26: permitted; the CTO may keep it closed.** Rationale: `disposeEgressChain` runs before the agent starts, so no agent traffic was decrypted. Conditions:
1. Disposal is called before the options are built. The session's environment holds no stand-in, askpass path or CA path.
2. The web access and installation conditions of K1 apply.
3. The chain directory stays denied to the sandbox.
4. The session's prompt no longer says that GitHub is unreachable. `factory-throw` selects no notice, so the prompt is the only text it gets.
5. A chain that ends after the agent starts still opens nothing (L7.3).

The token may outlive a failed revoke by up to 60 minutes. It never entered the sandbox, and section 15 item 10 already covers this.

**K3: Ruled by CLO agent, 2026-12-26: permitted as new residual R9 for State B.** Rationale: no credential or decryption is involved, and flag-off sessions behave the same way. Published texts say that switching off ends live access from the next dispatch. The forwarder and its token do end, but direct GitHub reads do not. Conditions:
1. The notice and memo state it, using the text below.
2. A session started after the switch-off stays closed while the flag is on.
3. Record on #13946: before any State C flag-on, either end the running session at switch-off, or correct the published sentences under gate C-5. Flag-off sessions raise the same accuracy question today, so give it its own issue. Gate A-4 bars fixing it in this PR.

**K4: Ruled by CLO agent, 2026-12-26: no objection.** Rationale: there is no personal data, and gate A-5 covers production references only. Conditions:
1. Use an official upstream release and record its sha256.
2. Do not commit or push the binary or any image that contains it, and do not reference it in configuration.
3. Decoys are random and never valid. Upstreams are local stubs, with no connection to GitHub.
4. The results count for no gate, for neither L13 nor B-2. If #14436 pins another version, they are only a hint.

**K5: Ruled by CLO agent, 2026-12-26: L3 still holds.** Rationale: `mintScopedInstallationToken` refuses any repository outside the allowlist before it returns. The compare check refuses on any `:` and needs no name. Conditions:
1. The ids come only from `minted.repositories`.
2. The handshake accepts 1 to 64 unique, positive safe integers. Anything else ends the chain.
3. A test shows that a reply naming a repository outside the allowlist yields no handshake.
4. The plan line "The core drops an entry whose name is not on the allowlist" is removed, because the readback now does that job.

**K6: Ruled by CLO agent, 2026-12-26: r3 does not fire, but the notice and memo texts change. I recommend adding nothing.** Rationale: the fields and the destination are already on the list, and a status code is neither a header nor a body. r4 does not fire either, because no row is written. The line would still put more session activity into Better Stack for 90 days. It also cannot separate a failed token from an ordinary anonymous 401. If the CTO adopts it:
1. It covers status 401 on the four inject hosts only, with the same fields and `child_level` unchanged.
2. The two K6 texts below land in this PR, before the attestation. Later, they re-open it.

## Replacement text: B-11 notice

**s.1.1, "Sessions without the injector" (whole bullet).** If K2 stays closed, drop ", or is stopped before the session begins".

> - **Sessions without the injector.** The injector may be refused, may be unable to start, or is stopped before the session begins. If Agent web access was on when the session started, Soleur then decrypts none of the GitHub traffic of its sandboxed commands and puts no GitHub token in its sandbox. Those commands can reach `github.com` and `api.github.com` directly, and `registry.npmjs.org` and GitHub's Actions log storage hosts through the egress gateway. Soleur gives them no credential, so they see what those hosts show to anyone who is not signed in. Two kinds of session reach none of these hosts: one in a workspace with no known GitHub App installation, and one refused because no repository is connected.

**s.1.1, new bullet directly after it:**

> - **Turning web access off during such a session.** Soleur decides what a session can reach when the session starts. If a Workspace Owner turns Agent web access off while a session without the injector is running, its commands lose the npm and log storage hosts, at the latest when the session handles its next message. They can still read public content on `github.com` and `api.github.com`, without a credential from Soleur, until that session closes. In a workspace enrolled in State B, a session started after that cannot reach them.

**s.1.2 item 3, vend audit bullet (replaces my earlier addition):**

> A request sent without a credential writes no vend line. The only line about it is the scrubbed child line described below, which production keeps only when it is at `warn` level or above.

**Only if K6 is adopted.** In the scrubbed child output bullet, replace "and lines below `warn` are logged at `debug` (not persisted in production)" with:

> and lines below `warn` are logged at `debug` (not persisted in production), except that a line with status 401 for one of the four inject hosts is logged at `warn` with the same fields, and so reaches Better Stack for 90 days

**Revision history, second sentence:**

> Sections 1.1, 1.2 and 1.4 now describe requests sent without a credential, the file and package hosts, sessions without the injector, what turning web access off does to them, Git LFS links and the refusal for private repositories in a fork network (PR #14634).

## Replacement text: memo

**Section 15 item 8 marker, first sentence after the bold lead:**

> the handshake also carries, as numbers without names, GitHub's numeric ids of the repositories in the mint reply that passed readback, which refuses any repository outside the allowlist.

**Section 17 item 2:**

> 2. **Records.** A forward writes no vend line and no approval row. The only line about it is the scrubbed line of section 15 item 4, which production does not keep when it is below warn level. The B-4 list gains no field.

**Section 17 item 5.** If K2 stays closed, drop the third sentence.

> 5. **Refused sessions.** This item applies only when web access was read as on at the start of the session and a GitHub App installation is known. When the chain is then refused at `b1-refused`, `mint-failed`, `spawn-failed`, `repository-fork-network` or `flag-unreadable`, or at `scope-empty` because the repository setting could not be read or parsed, sandboxed commands can reach `github.com`, `api.github.com`, `registry.npmjs.org` and the log storage hosts without a token from Soleur and without decryption. The same applies when a chain went live and was disposed before the agent started, because the session's files could not be written. `web-off`, `scope-empty` with no known installation or with no connected repository, and any refusal with web access off or unread stay closed. A chain that ends after the agent has started does not open this access.

**Section 17, new item 9.** Renumber the old items 9, 10 and 11 to 10, 11 and 12.

> 9. **Residual R9, web access turned off during a refused session (accepted for state B).** Web access is read when the session starts. If the Owner turns it off later, the forwarder and its gateway token end, at the latest at the session's next dispatch, and with them the npm and log storage hosts. `github.com` and `api.github.com` are on that session's `NO_PROXY` and are reached directly, so its commands can still send them requests, without a credential from Soleur, until the running session closes. That includes content placed in an address (R8). No gateway line records these requests. Sessions with the broker flag off behave the same way today. While the flag is on, a session started after the switch-off is refused at `web-off` and stays closed.

**Section 17 item 10 (old item 9), add at the end:**

> Before any state C flag-on, either a running session ends when web access is turned off, or the published sentences on turning it off are corrected under gate C-5.

**Frontmatter key.** If K2 stays closed, drop "and for sessions whose chain was disposed before the agent started,".

```yaml
addendum_2026_12_26: "PR-3e of #11637 (PR #14745), conditioned on its merge (void if unmerged) and describing production only from the first flag-on: requests forwarded without a credential, reads by repository id and Git LFS downloads with the credential, a stand-in replaced by path-scoped rules, uncredentialed file and package hosts, and anonymous GitHub access for refused sessions, and for sessions whose chain was disposed before the agent started, with web access on at session start; the _method refusal narrowed to query keys on GET and HEAD; residuals R7, R8 and R9 added; section 15 items 8, 10 and 11 marked. No trigger in section 9 fires. Conclusion unchanged. See section 17."
```

**Only if K6 is adopted.** Add this marker under section 15 item 4, add "4" to the marked items in the frontmatter key, in section 17's opening paragraph and in the compliance-posture comment, and add this same exception to section 17 item 2:

> > **Superseded 2026-12-26 (#11637; takes effect on the merge of PR #14745, PR-3e), as to "Lines below warn are logged at debug, which production does not persist":** a line below warn with status 401 for one of the four inject hosts is logged at warn, with the same fields and its own `child_level`. It is kept in the host journal and in Better Stack (90 days). No field is added.

**Compliance-posture comment:** replace "residuals R7 and R8" with "residuals R7, R8 and R9".

## Order and operator decision

**The L13 order stands, with one new first step:**
1. PR #14744 is on main.
2. #14436 is on main.
3. This branch merges main.
4. `egress-chain-measure.yml` finishes green on the final head with the new iron-proxy version, with every expected row run. A cancelled, skipped or partial run does not count.
5. The CLO attests.
6. The PR is marked ready.

The attestation also checks K1 to K6.

**L14 stands: no operator decision is needed for the merge.** R9 is within State B. Setting the mirror to 1 stays a separate, later operator act. From then on, `flag-unreadable` can affect every production workspace.

**Plan lines to update:**
- the "Refused, open" conditions
- the `scope-empty` row in the reads table
- Guard 4 row 5
- the refused-session test scenario
- the Observability block
- the C1 row of the decision index

## Not verified

- **PR #14744:** I could not read it. A repository hook blocks `gh pr` commands while commit `7db427e4b0` is unpushed, and I did not push. Its contents are as you stated.
- **Workflow state:** the ten latest runs I listed were cancelled or unfinished, with no success among them. I did not check the 2026-12-21 date.
- **Direct GitHub path after switch-off (K3):** this rests on code and comments, not on a test. Add a session row that turns web access off mid-session and tries both GitHub and npm.
- **iron-proxy's log level for an answered request:** I did not measure it. The replacement texts hold either way.
