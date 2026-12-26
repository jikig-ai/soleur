# CLO third-round ruling, 2026-12-26 (K7, K8, and the final text that replaces round 2)

**K7 and K8 are both yes, and r3 does not fire.** K8 needs one short factual addition beyond the two K6 texts. The final text below replaces every round 2 version of the same passages.

## Rulings

**K7: Ruled by CLO agent, 2026-12-26: yes, the second closure in K1 condition 2 is dropped.** `scope-empty` opens whenever web access was read as on and an installation is known. Rationale: no token or decryption is involved, and the closure only protected a text that CPO Q8 row 2 now replaces. Conditions:
1. `scope-empty` stays closed with no known installation, or with web access off or unread.
2. `refusedNoRepository` is sent only to a closed session that carries the marker. Today `egress-chain-notice-hook.ts` checks only the stage and the marker, so it must change.
3. No text in the open session says that public GitHub repositories can't be reached. The prompt can still carry `GH_NO_NETWORK`, so the open section must come after it and replace that claim.
4. There is one test per Q8 row.

This triggers the flip in CTO N4. The `scope-empty` and `repoNotConnected` exclusion in N5 goes, and so does the "small loss" note for the PR body and #13946.

**K8: Ruled by CLO agent, 2026-12-26: r3 does not fire.** Rationale: gate B-4 already lists `method`, `host` and `status_code` for iron-proxy's audit line, and section 15 item 4 already names them on the scrubbed line. No field, path, query, header or body is added. r4 does not fire either, because no row is written. Conditions:
1. Read only the host, status and method keys from `audit`, by name, and only when the top-level key is absent. Ignore `audit` if it is not a plain object.
2. `path`, `action`, `error` and the `soleur_*` annotations are never read or logged. The exact-host check still applies, so any other value becomes `other`.
3. The 401 rule fires only when the scrubbed host is one of the four inject hosts, never on `other`.
4. `b3-real-output-scrub` is re-run on the new pin. It must see at least one line with an inject host, a status and a method, and still find no sentinel at any level.
5. The attestation records that the earlier run behind section 15 item 13(a) passed while real lines carried none of the three fields. Its leak result stands, because it scanned every raw line.

**Extra text needed:** the last two sentences of the item 4 marker, and the matching clause in section 17 item 2. The notice needs nothing more for K8, because it already names these fields and says that `warn` lines go to Better Stack.

**One more correction to my own text.** I wrote that the child line is "the only line" about a request sent without a credential. The injector's connection to GitHub also passes the egress gateway, which records the host and the workspace. The vend audit sentence and section 17 item 2 now say so.

## Final text: B-11 notice

**s.1.1, "Sessions without the injector":**

> - **Sessions without the injector.** The injector may be refused or may be unable to start. If Agent web access was on when the session started, Soleur then decrypts none of the GitHub traffic of its sandboxed commands and puts no GitHub token in its sandbox. Those commands can reach `github.com` and `api.github.com` directly, and `registry.npmjs.org` and GitHub's Actions log storage hosts through the egress gateway. Soleur gives them no credential, so they see what those hosts show to anyone who is not signed in. Two kinds of session reach none of these hosts: one in a workspace with no known GitHub App installation, and one whose injector was stopped before the session began.

**s.1.1, next bullet (unchanged from round 2):**

> - **Turning web access off during such a session.** Soleur decides what a session can reach when the session starts. If a Workspace Owner turns Agent web access off while a session without the injector is running, its commands lose the npm and log storage hosts, at the latest when the session handles its next message. They can still read public content on `github.com` and `api.github.com`, without a credential from Soleur, until that session closes. In a workspace enrolled in State B, a session started after that cannot reach them.

**s.1.2 item 3, vend audit bullet, added at the end:**

> A request sent without a credential writes no vend line. Two records can mention it: the egress gateway's record of the injector's connection (host and workspace), and the scrubbed child line described below, which production keeps only when Soleur logs it at `warn` level or above.

**s.1.2 item 3, scrubbed child output bullet.** Replace the clause that starts "paths, queries, URLs, bodies" and runs to the end of the bullet:

> paths, queries, URLs, bodies, tokens, and stand-ins are scrubbed before reaching journald, and lines below `warn` are logged at `debug` (not persisted in production), except that a line with status 401 for one of the four inject hosts is logged at `warn` with the same fields, and so reaches Better Stack for 90 days.

The round 2 revision-history sentence stands unchanged.

## Final text: memo

**Section 15, marker under item 4:**

> > **Superseded 2026-12-26 (#11637; takes effect on the merge of PR #14745, PR-3e), as to "Lines below warn are logged at debug, which production does not persist":** a line below warn with status 401 for one of the four inject hosts is logged at warn, with the same fields and its own `child_level`. It is kept in the host journal and in Better Stack (90 days). From the same merge, the scrubber also reads `host`, `status` and `method` from the `audit` object in which the injector writes them. Before it, the scrubbed line of a real request carried none of the three, although this item names them. No field is added.

**Section 17, last sentence of the opening paragraph:**

> No earlier text is edited other than by the markers under section 15 items 4, 8, 10 and 11 and the frontmatter key `addendum_2026_12_26`.

**Section 17 item 2:**

> 2. **Records.** A forward writes no vend line and no approval row. The egress gateway records the injector's connection by host and workspace, as for every host it serves. The only other line about a forward is the scrubbed line of section 15 item 4, which production does not keep when it is logged below warn level; a status 401 on an inject host is logged at warn. From the merge of this PR that line carries the host, status and method that item 4 names, on refusals too (see the marker there). The B-4 list gains no field.

**Section 17 item 5:**

> 5. **Refused sessions.** This item applies only when web access was read as on at the start of the session and a GitHub App installation is known. When the chain is then refused at `b1-refused`, `mint-failed`, `spawn-failed`, `repository-fork-network`, `flag-unreadable` or `scope-empty`, sandboxed commands can reach `github.com`, `api.github.com`, `registry.npmjs.org` and the log storage hosts without a token from Soleur and without decryption. That includes a session with no connected repository. `web-off`, any refusal with no known installation, and any refusal with web access off or unread stay closed. A chain that is disposed before the agent starts, or that ends after the agent has started, does not open this access.

**Section 17 item 9 (unchanged from round 2):**

> 9. **Residual R9, web access turned off during a refused session (accepted for state B).** Web access is read when the session starts. If the Owner turns it off later, the forwarder and its gateway token end, at the latest at the session's next dispatch, and with them the npm and log storage hosts. `github.com` and `api.github.com` are on that session's `NO_PROXY` and are reached directly, so its commands can still send them requests, without a credential from Soleur, until the running session closes. That includes content placed in an address (R8). No gateway line records these requests. Sessions with the broker flag off behave the same way today. While the flag is on, a session started after the switch-off is refused at `web-off` and stays closed.

**Frontmatter key:**

```yaml
addendum_2026_12_26: "PR-3e of #11637 (PR #14745), conditioned on its merge (void if unmerged) and describing production only from the first flag-on: requests forwarded without a credential, reads by repository id and Git LFS downloads with the credential, a stand-in replaced by path-scoped rules, uncredentialed file and package hosts, and anonymous GitHub access for refused sessions with web access on at session start and a known installation; the _method refusal narrowed to query keys on GET and HEAD; the scrubbed injector line read from the injector's audit object, and logged at warn for status 401 on an inject host, with no new field; residuals R7, R8 and R9 added; section 15 items 4, 8, 10 and 11 marked. No trigger in section 9 fires. Conclusion unchanged. See section 17."
```

## Final text: compliance-posture comment

- Replace "markers under section 15 items 8, 10 and 11" with "markers under section 15 items 4, 8, 10 and 11".
- Replace "residuals R7 and R8" with "the scrubbed injector line now carrying its declared host, status and method and logged at warn for status 401 on an inject host (no new field), residuals R7, R8 and R9".

## Unchanged from round 2

These still apply as given:
- the section 15 item 8 marker sentence from K5
- the addition to section 17 item 10, and the renumbering of items 9 to 11
- the L13 order, with #14744 first
- L14: no operator decision is needed for the merge

The attestation also checks K7 and K8.

## Not verified

- **Child lines in the CI runs:** I did not open the two logs that CTO N10 cites. `scrubChildLine` does read only top-level keys, and memo section 1 records the same `audit` nesting from the spike.
- **Refusal lines at `warn`:** this is the CTO's finding, and I did not measure it. If it is wrong, delete ", on refusals too" from section 17 item 2.
