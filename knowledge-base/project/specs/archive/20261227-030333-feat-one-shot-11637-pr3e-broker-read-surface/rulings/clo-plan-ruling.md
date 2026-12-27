# CLO plan-time rulings and PR text, PR-3e (#11637), 2026-12-26

# CLO rulings for PR-3e (draft PR #14745)

**All seven design points are permitted for the dark merge and for State B, on the conditions below.** No operator decision is needed for the merge, and no public legal document changes. This is a v1 internal position, not outside counsel.

**Three corrections to the brief:**
- **`_method` readings.** The code has no "raw" reading. `isMethodOverrideQuery` reads a tolerant decode, that same text with `INVISIBLE_CHARS` removed, and the legacy decode. The invisible-character reading must stay (L2).
- **Notice wording.** "Including private ones" is only in s.1.4. The s.1.1 sentence is wrong for a different reason: it says every allowlisted repository gets the token.
- **Web access off.** `resolveBrokerPosture` returns `flag-unreadable` before it looks at web access. G as written would open the network for sessions whose web access is off (L7).

## Rulings

**L1: Ruled by CLO agent, 2026-12-26: A and B are permitted, and the C2/8.1 re-screen passes at design level.** Rationale: these requests are already decrypted today and then refused. Forwarding adds no recipient, credential or stored field. Deciding to forward is part of the vend decision under r10 and memo section 6. Conditions:
1. Forwarding is a closed list: GET/HEAD on the three hosts, plus the upload-pack POST. Any exception, unknown shape or `internal` result refuses.
2. These checks still refuse before any forward: host binding, framing, request-target, method override, stand-in outside `Authorization`, and the flag/web-access latch.
3. A test shows all five headers are absent upstream, in any case or `_` spelling and when duplicated, and that neither the token nor the stand-in is sent.
4. `uploads.github.com`, GraphQL, REST writes and receive-pack never forward.
5. The freeze table stays pinned to `87db69acd1`. Each changed row is listed by id with its old and new verdict. An unlisted change fails the test.
6. A forward writes no vend line and no new field. Any new field fires r3.

Record: memo section 17 and the attestation.

**L2: Ruled by CLO agent, 2026-12-26: the `_method` cut is permitted and replaces C1 for query values on GET/HEAD only.** Rationale: a server takes a method override from a parameter's name, not its value. Conditions:
1. All three existing readings stay, the invisible-character one included. A raw reading may be added.
2. Keys are found both ways: decode then split, and split on the raw `&`, `;` and first `=` then decode. A `_method` in a key under either way refuses.
3. These GETs still refuse: `_method=x`, `x[_method]=x`, `%5Fmethod=x`, `a%3D_method=DELETE`, `q=1%26_method=DELETE`, `_meth%EF%BB%BFod=x`, `_meth%E2%80%8Bod=x`.
4. These pass: `q=payment_method`, `ref=fix/request_method`, `path=app/models/payment_method.rb`.
5. The differential test stays. Every query the `e3e5bfe310` copy refuses is still refused, unless `_method` appears only in values under every reading.
6. Every other method keeps the old whole-text rule byte for byte. `decodePercentRunsLegacy` is not edited.

**L3: Ruled by CLO agent, 2026-12-26: D(1) is permitted.** Rationale: it is the same repository and the same token under GitHub's other name for it. Conditions:
1. The id comes only from the mint reply that passed readback, never from a request or a response.
2. It matches as an exact decimal string. Leading zeros, signs and encoded digits do not match.
3. GET/HEAD only, with the same read rules as the name form. That includes the cross-repository compare check, which then forwards without a credential.
4. An id that is not in the reply forwards without a credential.
5. The audit class is `read`. Ids are never logged.

**L4: Ruled by CLO agent, 2026-12-26: D(2) is permitted, and the signed link is accepted for State B as residual R7.** Rationale: the link opens one object that the session may already read. Conditions:
1. CTO G2's exact shape applies. `upload`, any unknown key or any other operation is refused, never forwarded.
2. The audit class is `read`. Object ids and the `ref` are never logged.
3. The hook and Soleur's code do not read or store the reply. A test plants a signed URL in a reply and finds no part of it in any log.
4. Before any flag-on, one measurement with a Jikigai test repository records the lifetime and the reply's header names, never the URL. If a reply carries any credential beyond the per-object link, L4 re-opens.

**L5: Ruled by CLO agent, 2026-12-26: E is permitted.** Rationale: it is stricter than today, because a rule that fails to match sends a worthless value instead of a real token. Conditions:
1. The hook writes the stand-in only on a credentialed verdict.
2. The real token is not in the config file. It stays in its own 0600 file.
3. A test with a path rule removed shows that the token never leaves.
4. The rules and the hook's check read one source for repositories and ids (B-10).
5. The stand-in stays random per session and is never derived from the token.
6. B-9 is re-run on this mechanism.

Wording for items 8, 10 and 11 is under L10.

**L6: Ruled by CLO agent, 2026-12-26: all the hosts are permitted.** The two new hosts need a memo line and a notice line. npm and the log hosts need the notice line only. Public disclosure is not needed now, and Gate A-4 bars it. Rationale: these hosts hold files GitHub or npm already serve, and the gateway log gains no field. Conditions:
1. Exact names, no wildcard, in a constant separate from `GITHUB_INJECT_HOSTS`. A test shows the two lists do not overlap.
2. Admission is through `allowedDomains` only. The `SandboxNetworkAccess` arm still allows only the four inject hosts (memo section 13 item 5).
3. The two new hosts are open only while the chain is live, never with the flag off or in a refused session.
4. The security review that the comment above `ENTITLED_EGRESS_DOMAINS` requires is recorded.

**L7: Ruled by CLO agent, 2026-12-26: yes, `b1-refused` and `repository-fork-network` permit anonymous GitHub reads.** So do `mint-failed`, `spawn-failed` and `flag-unreadable`. Rationale: B-1 and B-11 gate decryption and the token, and neither happens here. An anonymous read cannot reach a private fork network. Conditions:
1. The network opens only if this dispatch read web access as on. `web-off`, `scope-empty`, and `flag-unreadable` with web access off or unread all stay closed.
2. No chain process, session CA, token or stand-in exists. The five credential names stay denied.
3. A chain that dies mid-session keeps its fixed refusal text and never falls back to a direct connection.
4. Refusals are still reported exactly as today.

**L8: Ruled by CLO agent, 2026-12-26: no memo trigger r1 to r10 fires. Three prior attestations re-open and are answered in the PR-3e attestation.**

| Trigger | Fires | Answer |
|---|---|---|
| r1 | No | No inject host is added. The new hosts are never decrypted. |
| r2, r5, r6 | No | No third party terminates, no model decides, no tenant is included. |
| r3 | No | No new persisted field. Handshake ids stay in memory. |
| r4 | No | No per-read row. |
| r7 | No | B-2 has not run. It must measure the versions deployed after this PR and #14436. |
| r8 | No | Added reads are the approval-free read class. Writes are unchanged. |
| r9 | No | The hook gains no secret. |
| r10 | No | Forwarding is one outcome of the vend decision. |
| t1 to t7 (2026-10-05 memo) | No | The host list is fixed by Jikigai, and the rollup gains no field. |
| pr3b1 trigger 2 | **Yes** | Refuses less and injects more: L1 to L4. |
| pr3b2 trigger 1 | **Yes** | Same, plus L5 to L7. |
| pr3b2 trigger 2 | Only if the refusal condition in `resolveBrokerPosture` changes | Do not change it. G changes only what a refused session can reach. |
| pr3b2 trigger 3 | Standing read | Both GHCR packages are read again as `private`. |
| pr3c trigger 1 | **Yes** | The internal notice changes (L9). Admission is not widened. |
| pr3c triggers 2, 3, 4 | No | Flag 0, no frozen text touched, no version bump. |
| #14595, #14596 | No, if `server/approval/` is untouched | Otherwise answer them in the attestation. |

Each re-opened record gets a `later_review` pointer: append on pr3b2 and pr3c, add the key on pr3b1.

**L9: Ruled by CLO agent, 2026-12-26: correct the notice in place and keep `b11-v1`.** Rationale: a version identifies the text someone received, and nobody has received one. A bump would also leave `b11-v1` stale in the published GDPR Policy, which Gate A-4 bars editing. Conditions:
1. On merge day, `credential_broker_b11_notices` is read in dev and prd and holds no row for a real person.
2. From the first delivery the text is frozen, and any later change needs `b11-v2`.
3. The first delivery records the git blob hash of the text sent.

**L10: Ruled by CLO agent, 2026-12-26: use dated `Superseded` markers under items 8, 10 and 11, plus a new section 17.** Rationale: section 15 is on main, so it is not edited in place.

**L11: Ruled by CLO agent, 2026-12-26: one compliance-posture comment is owed, and nothing in the register or the LIA.** Rationale: the stores do not change, and B-8 bars broker claims in the register until B-2 passes. The LIA's notice trigger is a bump beyond `b11-v1`, which does not happen.

*Must not change:*
- `docs/legal/**`, its mirrors, `legal-doc-shas.ts` and `TC_VERSION`
- `web-egress-disclosure.ts`
- DPA Schedule 4 item 18
- `article-30-register.md`
- the PA-43 LIA
- `b1-notice-version.ts` and migrations 202 and 203
- memo sections 1 to 14 and 16

*Owed elsewhere:*
- Row I7 of `public-security-claim-ledger.md` says "No broker built", which was already out of date before this PR. Add a line to #13946.
- #14436 must mark memo section 1 ("v0.56.0") and section 14 item 2 (pin equals the spike digest).
- ADR-325's 2026-12-11 amendment, item 6 ("sandbox GitHub egress closed"), needs a CTO marker.

**L12: Ruled by CLO agent, 2026-12-26: git-lfs is permitted.** Rationale: MIT asks only that its notice travels with copies, and the image is private and not distributed. Conditions:
1. A check on the built image finds the git-lfs copyright and licence file.
2. The version and licence are recorded in the PR.
3. The image package stays `private`. Making it public re-opens this, together with trigger 2 of the #13311 record.
4. The install adds no `filter.lfs` setting to any git config that sessions or host-side git load. The package's install script may add one by itself; I did not check. Without this condition the PR would change behaviour with the flag off.

**L13: Ruled by CLO agent, 2026-12-26: one attestation on the final head is a merge condition.** Rationale: ADR-311/325 and three open triggers require it.
- **File:** `knowledge-base/legal/audits/<sign-off YYYY-MM>-counsel-review-11637-pr3e.md`, plus the three `later_review` pointers.
- **Order:**
  1. #14436 is on main.
  2. This branch merges main.
  3. `egress-chain-measure.yml` is green on the final head with the new iron-proxy version.
  4. The CLO attests.
  5. The PR is marked ready.
- **It verifies:**
  - every condition in L1 to L12 against code and named tests
  - the freeze list row by row
  - the notice, markers and section 17 sentence by sentence against code
  - A-5 mirror and verify runs for the new pin
  - B-3 output scrub and core limits re-run on the new version
  - both GHCR packages private
  - Flagsmith off with no override, mirror 0 in dev and prd, PA-43 tables empty
  - no change to the files L11 protects
- **Re-opens it:**
  - any later commit that refuses less, injects more, forwards more, adds a host or field, or changes the notice or memo
  - an iron-proxy version other than the one measured
  - any flag, override or row before the #13946 gates close
  - any non-Jikigai workspace

  Commits that carry only the attestation and its pointers do not re-open it.

**L14: Ruled by CLO agent, 2026-12-26: none.** Rationale: R7 and R8 are within State B's accepted limits. Turning the flag on and delivering the notice stay separate, later operator acts.

## Text for the PR: B-11 notice

**Frontmatter**, after `date`:

```yaml
corrected_on: 2026-12-26
correction_pr: 14745
```

**s.1.1, replace the "How it works" bullet:**

> - **How it works:** The sandbox trusts a per-session certificate authority (`CA`) generated for that single session and destroyed when the session ends. The injector decrypts the agent's request to one of those four hosts in memory. It passes the request over mutual TLS on a per-session unix socket to that session's dedicated approval hook, which runs in the same app container on the same host. The hook gives one of three answers:
>   - **Send with the token.** The injector attaches the session-scoped GitHub App installation token. This applies to recognised reads of the session's own repository, and to a write that a Workspace Owner has approved.
>   - **Send without a credential.** This applies to other `GET` and `HEAD` requests to `github.com`, `api.github.com` and `codeload.github.com`, and to git fetches from other repositories. The injector removes the `Authorization`, `Proxy-Authorization`, `Cookie`, `X-GitHub-OTP` and `Idempotency-Key` headers and adds no credential. GitHub receives the rest of the request, including any search terms in its address, and answers as it would answer anyone who is not signed in.
>   - **Refuse.** This applies to every other request, including GraphQL, a write without approval and a request to upgrade the connection to WebSocket.
>
>   For a request that is sent, the injector makes a fresh, verified TLS connection to GitHub. GitHub responses are decrypted in passing and re-encrypted to the agent's client; **no response body is read or stored**.

**s.1.1, replace the sub-bullet that begins "Reads of Jikigai-owned repositories on the workspace's B-1 allowlist":**

> - **File and package hosts.** In a session with a running injector, sandboxed commands can also reach `registry.npmjs.org`, GitHub's Actions log storage hosts, `github-cloud.githubusercontent.com` (Git LFS files) and `release-assets.githubusercontent.com` (release files). This traffic stays end-to-end encrypted, and Soleur adds no credential to it. The egress gateway records the host and the workspace, as it does for every host it serves.
> - **Which repositories get the token.** Recognised reads of the session's own repository, if it is on the workspace's B-1 allowlist, receive the session-scoped installation token without creating an approval row. Writes (git push, REST writes, and, once Gate B-6 is satisfied, GraphQL mutations) require explicit Workspace Owner approval of that exact request.
> - **Private repositories in a fork network.** If the repository is private and is a fork, has forks or allows forking, Soleur refuses the token and the session starts without the injector.
> - **Sessions without the injector.** If the injector is refused or cannot start while Agent web access is on, Soleur decrypts none of the session's GitHub traffic and puts no GitHub token in its sandbox. Sandboxed commands can then reach `github.com`, `api.github.com`, `registry.npmjs.org` and GitHub's Actions log storage hosts directly, and see only what GitHub shows to anyone who is not signed in.
> - **Git LFS links.** When the agent asks for a Git LFS file of the session's own repository, GitHub's reply contains a download link for that file. The link works without a token for a limited time that GitHub sets (about one hour). It reaches the sandbox. Soleur does not read or keep it.

**s.1.2 item 1, add as a last bullet:**

> - The hook also holds, in memory, the names and GitHub's numeric ids of the session's repositories. The injector's configuration file holds the session's credential stand-in, a random value that is not a token. That file has mode `0600`, sits in memory-backed storage outside the sandbox and is removed when the session ends.

**s.1.2 item 3, vend audit bullet, add at the end:**

> A request sent without a credential writes no vend line. It appears only in the scrubbed child line described below.

**s.1.4, replace everything after "superseded by this notice:**":**

> the session's own repository, if it is on the B-1 allowlist, can be read with a vended token. That includes a private repository, unless it is a fork, has forks or allows forking; the token is then refused (section 1.1). Other public GitHub content can be read without a credential. Pushes and other writes can proceed once a Workspace Owner has approved them.

**Revision history, add:**

> - **`b11-v1`, corrected 2026-12-26 before any delivery (PR #14745 / `#11637`):** Sections 1.1, 1.2 and 1.4 now describe requests sent without a credential, the file and package hosts, sessions without the injector, Git LFS links and the refusal for private repositories in a fork network (PR #14634). Nobody had received `b11-v1` when this correction was made, so the version token does not change. After the first delivery, any change needs a new version. Draft pending external counsel review.

## Text for the PR: memo section 15 markers

**Under item 8:**

> > **Superseded 2026-12-26 (#11637; takes effect on the merge of PR #14745, PR-3e), as to "The handshake's only fields are" and the list that follows, and as to item 2's list of what the hook holds from the handshake:** the handshake also carries GitHub's numeric id of each allowlisted repository, taken from the mint reply that passed readback. An id is not a key and is never logged. The hook writes the stand-in into `Authorization` only when its verdict is to attach the credential. The injector's configuration file also holds the stand-in (item 11). The stand-in still grants nothing on its own. See section 17.

**Under item 10:**

> > **Superseded 2026-12-26, as to "The chain does not spawn unless the selection is `selected`, every repository is on the allowlist and no permission exceeds that set":** since the merge of PR #14634 on 2026-12-24 there is one more condition. The mint is refused, and a revoke of the token is attempted once, when a repository in the reply is not explicitly public and is a fork, has forks or allows forking, or when a field needed for that check is missing. The session then gets no chain and no GitHub token in its sandbox (ADR-325, amendment of 2026-12-24).
> >
> > **Superseded 2026-12-26 (#11637; takes effect on the merge of PR #14745, PR-3e), as to "Its secrets rules match host and method, not path, so the repository bound is the hook's check and the token's own scope":** the secrets rules match host, method and path, and the paths are those of the session's own repositories, by name and by numeric id. They replace the stand-in in `Authorization` with the token and do nothing to a request that does not carry it. The repository bound is the hook's check, the path rules and the token's own scope. If a path rule failed to match, GitHub would receive the stand-in, which is not a valid token. "A refused session gets no GitHub token in its sandbox" stands. What such a session can reach without a token is in section 17 item 5.

**Under item 11:**

> > **Superseded 2026-12-26 (#11637; takes effect on the merge of PR #14745, PR-3e), as to "The injector holds the session CA key, the token, the upstream-only credential and the hook client key":** the injector also holds the session's credential stand-in, in its mode-0600 configuration file in the chain directory. The stand-in is not a key. The token is not in that file. See section 17.

## Text for the PR: memo frontmatter and section 17

```yaml
addendum_2026_12_26: "PR-3e of #11637 (PR #14745), conditioned on its merge (void if unmerged) and describing production only from the first flag-on: requests forwarded without a credential, reads by repository id and Git LFS downloads with the credential, a stand-in replaced by path-scoped rules, uncredentialed file and package hosts, and anonymous GitHub access for refused sessions with web access on; the _method refusal narrowed to query keys on GET and HEAD; residuals R7 and R8 added; section 15 items 8, 10 and 11 marked. No trigger in section 9 fires. Conclusion unchanged. See section 17."
```

> ## 17. Addendum, 2026-12-26: requests without a credential, wider reads and refused sessions (PR-3e of #11637, PR #14745)
>
> Ruled by CLO agent, 2026-12-26. Appended. It takes effect on the merge of PR #14745, is void if that PR does not merge, and describes production only from the first flag-on. No earlier text is edited other than by the markers under section 15 items 8, 10 and 11 and the frontmatter key `addendum_2026_12_26`.
>
> 1. **Three verdicts.** The hook attaches the credential, forwards without one, or refuses. It forwards a `GET` or `HEAD` to `github.com`, `api.github.com` or `codeload.github.com` that is not a credentialed read of the session's own repository, and git's upload-pack request for another repository. The headers `Authorization`, `Proxy-Authorization`, `Cookie`, `X-GitHub-OTP` and `Idempotency-Key` are removed first. Writes without approval, pushes without approval, GraphQL and WebSocket upgrades are refused. Any error refuses. For r10 and section 6, "the vend decision" includes the decision to forward without a credential.
> 2. **Records.** A forward writes no vend line and no approval row. It leaves only the scrubbed line of section 15 item 4. The B-4 list gains no field.
> 3. **Wider credentialed reads.** The credential is also attached to `GET` and `HEAD` requests that name an allowlisted repository by the numeric id in the mint reply, and to the Git LFS batch request for the session's own repository with the operation `download`.
> 4. **Uncredentialed hosts.** While the chain is live, sandboxed commands can also reach `registry.npmjs.org`, the GitHub Actions log storage hosts, `github-cloud.githubusercontent.com` and `release-assets.githubusercontent.com`. The last two are new for sandboxed commands. Traffic to these hosts passes the forwarder and the gateway and is never decrypted. They are not inject hosts, so r1 does not fire.
> 5. **Refused sessions.** When web access is on and the chain is refused at `b1-refused`, `mint-failed`, `spawn-failed`, `repository-fork-network` or `flag-unreadable`, sandboxed commands can reach `github.com`, `api.github.com`, `registry.npmjs.org` and the log storage hosts without a token and without decryption. `web-off`, `scope-empty`, and any refusal with web access off or unread stay closed. A chain that dies during a session does not open this access.
> 6. **Refusals narrowed.** On `GET` and `HEAD`, a `_method` in a query value no longer refuses. A `_method` in a query key still does, in every reading. This replaces counsel condition C1 of PR #13848 for query values on those two methods only. The verdict changes against commit `87db69acd1` are listed row by row in the freeze test.
> 7. **Residual R7, signed download links (accepted for state B).** The reply to a Git LFS download holds a link that opens one object without a token for a limited time set by GitHub, about one hour. It reaches the sandbox, could be passed on, and can outlive the revocation of the token. It opens only an object the session may already read.
> 8. **Residual R8, content sent out (accepted for state B; extends R2).** An agent can put content into the address of a request that is forwarded to GitHub, or send it to one of the hosts of item 4, for example with an upload address made elsewhere. No person sees each request. The bounds are the host list, the removed headers and gated writes.
> 9. **Owed.** Section 12's draft wording and Q-1 must be re-derived to cover items 1, 3, 4, 5 and 7 before use. The Gate B-8 amendments must cover items 1 to 5. Gate B-2 must measure the versions deployed after PR #14745 and the re-pin of #14436. Before any flag-on, the lifetime of an LFS link and the header names in the LFS reply are measured with a Jikigai test repository.
> 10. **Notice.** The B-11 notice is corrected in place as `b11-v1`, because nobody had received it. Gate A-4 holds: no public document, toggle text, DPA item 18 or register row changes.
> 11. **Conclusion unchanged.** Section 5's answers for states A, B and C, the section 6 ruling, the gates and the re-open triggers stand. No trigger in section 9 fires. The merge is conditioned on the CLO attestation of PR-3e on the final head.

## Text for the PR: compliance posture

Set `last_updated: 2026-12-26` and add as the first comment:

```html
<!-- 2026-12-26: #11637 PR-3e (Ref #13946; PR #14745 — conditioned on merge; void if unmerged; dark: FLAG_CREDENTIAL_BROKER=0 in dev and prd, zero Flagsmith overrides, PA-43 tables empty) — DPIA re-screen memo section 17 and markers under section 15 items 8, 10 and 11: requests forwarded to GitHub without a credential, wider credentialed reads, uncredentialed file and package hosts, anonymous GitHub access for refused sessions, residuals R7 and R8. B-11 internal notice corrected in place as `b11-v1` before any delivery, including the fork-network condition of PR #14634. No register, LIA, `docs/legal/*`, mirror, `LEGAL_DOC_SHAS`, `TC_VERSION`, toggle-copy or DPA change. No new sub-processor or transfer. Internal CLO-agent ruling; draft material for counsel review, not legal advice. -->
```

## Not verified

I relied on your statements for the flag state, the empty tables, that nobody received the notice, and the one-hour link lifetime. The attestation reads the first three again. If the lifetime measures differently, correct "about one hour" in the notice and in R7. I ran no tests, and the PR has no code yet.
