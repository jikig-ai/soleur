# CLO ruling on the code review of PR #14745 (2026-12-26)

Given by the CLO agent as one batch, kept as delivered. "«old» → «new»" is a replacement; "+" keeps the old text and adds the new one after it.

**With the edits below, no finding blocks the merge.** This is not the attestation, which comes on the final head.

N = notice, M = memo, P = posture. Each «old» string in the N and M lists occurs once in its file.

## Rulings
- **L1** Ruled by CLO agent, 2026-12-26: accepted - without a forwarder the session is closed. N1, N2, M9, M10.
- **L2** Ruled by CLO agent, 2026-12-26: accepted - "most" stays true as the code refuses more. N3, M1, M2.
- **L3** Ruled by CLO agent, 2026-12-26: accepted - a gate that changes needs a marker. K1, M16.
- **L4** Ruled by CLO agent, 2026-12-26: accepted - s.1.2 promises exact fields. N4, N5, N7, M4.
- **L5** Ruled by CLO agent, 2026-12-26: accepted - one stated exception covers every sentence. N2, N11, M14.
- **L6, ARCH-2** Ruled by CLO agent, 2026-12-26: accepted for State B, amending my L6 condition 3 - fixed hosts, no credential. N8, N9, M7, M8. Align ADR item 6, the C4 edge and the `BROKER_LIVE_UNCREDENTIALED_DOMAINS` comment.
- **L7** Ruled by CLO agent, 2026-12-26: accepted for State B, blocks State C - see below. N15, N16, M15, K2.
- **L8** Ruled by CLO agent, 2026-12-26: accepted - two frozen tables. M11.
- **L9** Ruled by CLO agent, 2026-12-26: accepted - each superseded sentence gets its own marker. K3, M17.
- **L10** Ruled by CLO agent, 2026-12-26: accepted - the file holds more than the stand-in. N12, M18.
- **L11** Ruled by CLO agent, 2026-12-26: accepted - a failed read leaves the forwarder up. N10, M13.
- **L12** Ruled by CLO agent, 2026-12-26: accepted - a refused session still has access. N17, N19.
- **L13** Ruled by CLO agent, 2026-12-26: outside this PR - pre-existing; file the planned issue.
- **DI-1** Ruled by CLO agent, 2026-12-26: correct the texts, add no log line - it would record more about people. N6, N7, M4, K4 to K6.
- **Points 1, 2, 3, 5, 8** Ruled by CLO agent, 2026-12-26: as L5, L2, L8, "PR #14747" below, and this batch.
- **Points 4, 6, 7** Ruled by CLO agent, 2026-12-26: confirmed, memo text only - the code only refuses more. M2, M3.
- **Point 9** Ruled by CLO agent, 2026-12-26: drop the number - unmeasured. N18, M12.
- **401 limit** Ruled by CLO agent, 2026-12-26: text must state it. N13, M5, M19.
- **`refused-session-egress`** Ruled by CLO agent, 2026-12-26: r3 does not fire; the notice needs it - s.1.2 lists exact records. N14, M20.
- **`lfs-get` copy** Ruled by CLO agent, 2026-12-26: memo only - workspace content, not a record about a person. M6.

## L7
The toggle copy does not block State B. Its only readers there get the notice first, and Gate A-4 freezes it until B-2, which needs a flag-on. It blocks State C (Gate C-4). This replaces the CPO's "State B included". Record it in:
- N15, N16, M15, K2
- the plan's "To record on #13946" item 2: replace "that becomes false at flag-on (P5)" with "that is false at flag-on: accepted for State B (memo R6, notice s.1.4), blocks State C (Gate C-4)"
- a `decision-challenges.md` row: `| L7 stale toggle copy | technical | Ruled by CLO agent, 2026-12-26: accepted for State B, blocks State C - the notice corrects it first. Replaces the CPO's "State B included". |`

## Edits
«old» → «new». With "+", keep «old» and add the text after it, with a space.

**N**
N1. «access was on when the session started, Soleur then» → «access was on and working when the session started, Soleur then»
N2. «Three kinds of session reach none of these hosts: one that starts with Agent web access off, one in a workspace with no known GitHub App installation, and one whose injector was stopped before the session began.» → «A session reaches none of these hosts if Agent web access is off or cannot start, if its workspace has no known GitHub App installation, or if its injector was stopped before the session began. There is one exception: if Soleur cannot read the setting that turns the broker on, and the server's own default is off, the session runs as sessions do without the broker.»
N3. «This applies to other `GET` and `HEAD` requests to» → «This applies to most other requests that only read (`GET` and `HEAD`) on»
N4. «The egress gateway records the host and the workspace, as it does» → «The egress gateway records each connection (section 1.2 item 3), as it does»
N5. «bypass both forwarder and gateway).» + «For each connection the gateway logs the time, host, resolved address, workspace, decision and reason, status, bytes sent, duration and internal client address, never a path or content. Better Stack keeps this for 90 days. If the workspace's egress summary is on, the database keeps it for about 30 days (PA-37).»
N6. «one line written per vended request, **reads included**» → «one line for each approved write that is sent with the token; a read writes none»
N7. «A request sent without a credential writes no vend line. Two records can mention it: the egress gateway's record of the injector's connection (host and workspace)» → «Reads with the token and requests sent without a credential write no vend line. Two records can mention them: the egress gateway's record of the injector's connection (next bullet)»
N8. «In a session with a running injector, sandboxed» → «In a session that started with the injector, sandboxed»
N9. «Soleur adds no credential to it.» + «If the injector stops during the session, these hosts stay reachable while Agent web access is on, and requests to the four GitHub hosts get only a fixed message from Soleur.»
N10. «at the latest when the session handles its next message.» → «normally when the session handles its next message. If Soleur cannot read the setting then, this happens at a later message or when the session closes.»
N11. «a session started after that reaches none of these hosts.» → «a session started after that reaches none of these hosts, apart from the exception above.»
N12. «a random value that is not a token.» → «a random value that is not a token, the same names and ids, and the password with which the injector signs in to Soleur's own forwarder.»
N13. «is logged at `warn` with the same fields, and so» → «is logged at `warn` with the same fields, at most once in 5 minutes for each host and method, and so»
N14. «- `spawn-step-failed` (» → «- `refused-session-egress` (`conversationId`, `stage`, and yes or no for GitHub access without a token; host journal only), `spawn-step-failed` (»
N15. «and *"private repositories can't be read"*.» → «and *"private repositories can't be read"*, that `gh` is unavailable, and that a session whose web access can't start keeps its usual access to the connected repository.»
N16. «can be read without a credential. With» → «can be read without a credential. `gh` works for many requests. A session whose web access can't start gets no GitHub access in its sandbox, apart from the exception in section 1.1. With»
N17. «agent sessions simply fail closed and do not start the credential broker.» → «a session does not start the credential broker; section 1.1 says what it can still reach.»
N18. «file (about one hour), an» → «file, an»
N19. «Sections 1.1, 1.2 and 1.4 now» → «Sections 1.1, 1.2, 1.4 and 2.7 now»

**M**
M1. «It forwards a `GET` or `HEAD` to `github.com`, `api.github.com` or `codeload.github.com` that is not a credentialed read of» → «It forwards most `GET` and `HEAD` requests to `github.com`, `api.github.com` and `codeload.github.com` that are not credentialed reads of»
M2. «upload-pack request for another repository.» + «It refuses an uncredentialed `GET` or `HEAD` if it has a body or a content encoding, or if its address is on the Git LFS API, is a git endpoint other than the exact address of fetch discovery, names no repository on `codeload.github.com`, or names the session's own repository on `api.github.com` or `codeload.github.com` and matches no rule.»
M3. «`Idempotency-Key` are removed first.» + «With the credential, the client's `Authorization` is replaced and the other four are removed too, and a `GET` or `HEAD` with a body is refused.»
M4. «The egress gateway records the injector's connection by host and workspace, as for every host it serves.» → «A credentialed read writes none either (marker under section 2). The egress gateway logs the injector's connection with the fields it logs for every host (register PA-2), never a path.»
M5. «a status 401 on an inject host is logged at warn. From» → «a status 401 on an inject host is logged at warn, at most once in 5 minutes per host and method for one chain. From»
M6. «with the operation `download`.» + «The image's download script keeps one copy of each file in the repository's own `.git` directory and reuses it.»
M7. «While the chain is live, sandboxed commands» → «In a session that started with a live chain, sandboxed commands»
M8. «the gateway and is never decrypted.» + «After the chain ends, at a flag-off too, they stay reachable until web access or the session ends; the inject hosts then get the fixed text (section 15 item 11). Accepted for state B: the list is fixed and Soleur adds no credential.»
M9. «read as on at the start of the session and a GitHub» → «read as on at the start of the session, its egress forwarder runs and a GitHub»
M10. «with web access off or unread stay closed.» → «with web access off or unread, or without a running forwarder, stay closed.»
M11. «The verdict changes against commit `87db69acd1` are listed row by row in the freeze test.» → «The verdict changes are listed row by row in `verdict-freeze.test.ts`, against the frozen tables of commits `87db69acd1` and `ce197d96cf`.»
M12. «object (about one hour), an» → «object, an»
M13. «at the latest at the session's next dispatch, and» → «at the latest at the session's next dispatch that can read the setting, or when the session closes, and»
M14. «While the flag is on, a session started after the switch-off is refused at `web-off` and stays closed.» → «While the flag reads on, a session started after the switch-off is refused at `web-off` and stays closed. If the flag cannot be read, section 15 items 10 and 14 apply.»
M15. «to cover items 1, 3, 4, 5 and 7 before use.» → «to cover items 1 to 5 and 7 before use. The stale toggle copy does not block state B (R6); it blocks state C (gate C-4).»
M16. «ruling, the gates and the re-open triggers stand. No» → «ruling, the gates (B-10 as marked) and the re-open triggers stand. No»
M17. «, and as to item 2's list of what the hook holds from the handshake:**» → «:**»
M18. «holds the session's credential stand-in, in its mode-0600» → «holds the session's credential stand-in and the names and ids of its repositories, in its mode-0600»
M19. «the same fields and its own `child_level`.» → «the same fields and its own `child_level`, at most once in 5 minutes per host and method for one chain.»
M20. «The B-4 list gains no field.» + «For a refused session the dispatcher logs `refused-session-egress` at info: conversation id, stage and a boolean. It is no hook, router or proxy field, so r3 does not fire.»

**M (both places) and P:** «section 15 items 4, 8, 10 and 11» → «section 2, Q-1, gate B-10, R3, R6 and section 15 items 2, 4, 8, 10 and 11»

**New markers in M**, each directly under its passage. K1 and K3 start `> **Superseded 2026-12-26 (#11637; takes effect on the merge of PR #14745, PR-3e), as to `; the others start `> **Superseded 2026-12-26, as to `.
- K1, gate B-10: «"`secrets` rule hosts" and "a CI test fails if any list differs from the others":** the `secrets` rules name three of the four hosts, not `uploads.github.com`, with paths of the session's own repositories only. A CI test pins that. The rest of B-10 stands. See section 17.»
- K2, R6: «what is stale:** the copy also says that `gh` is unavailable and that a session whose web access can't start keeps its usual access. Notice section 1.4 corrects all four statements. The acceptance holds for state B and ends at state C (gate C-4).»
- K3, section 15 item 2: «"From the handshake it also holds" and its list:** the hook also holds the repository ids named in the marker under item 8.»
- K4, section 2, after its last marker: «"One `SOLEUR_EGRESS_VEND` marker is written per vended request, **reads included**":** the vend line is written only for an approved write sent with the credential. A read writes none. See section 17 item 2.»
- K5, R3: «"Per-request `SOLEUR_EGRESS_VEND` markers":** see the last marker under section 2.»
- K6, Q-1, after its marker: «"For every request, reads included, log entries":** see the last marker under section 2.»

## PR #14747
**Yes to both: `b11-v3` and section 18**, if #14747 merges first. A merged version is never edited, and the first PR to merge takes the number (L7 of that PR). My L9 "correct in place" holds only while main still carries `b11-v1`. If we merge first, they renumber.

At the merge:
1. **Before merging main,** rename section 17 → 18 in our own text only (M with its markers, P, ADR, attestation notes). The key becomes `addendum_2026_12_26_11637`.
2. **Notice:** take their file, then apply our s.1.1, 1.2, 1.4 and 2.7 text. Set `b11-v3` wherever they have `b11-v2` as the current version, and in `B11_NOTICE_VERSION`. Set `issue: 11637`, `pr: 14745`; drop `corrected_on` and `correction_pr`.
3. **History:** keep their v1 and v2 entries. Replace our "corrected" entry with `b11-v3` (merge date, PR #14745): our "Sections 1.1, 1.2, 1.4 and 2.7 now describe..." sentence, then "Takes effect on the merge of PR #14745. Draft pending external counsel review."
4. **M item 11:** «The B-11 notice becomes `b11-v3`, because a merged version is not edited. The LIA and PA-43 change in the version token only. Gate A-4 holds: no public document, toggle text or DPA item 18 changes.» P says the same.
5. **LIA and PA-43:** add dated version-token markers where #14747 put its own. This lifts my L11 bar for that only.

## Not verified
- No tests run; no live flag, table or log read.
- If we stay on `b11-v1`, "nobody had received" needs a dated statement from whoever would deliver it.
- A push guard blocked my first shell read. I pushed nothing and used the Read tool.

## Second batch (fix round 1)

### CLO ruling, second batch: PR #14745, 2026-12-26

**Four notice edits now, and one pointer to add at the attestation. The notice stays `b11-v1`. None of these points blocks the merge.** This is not the attestation, which still comes on the final head.

#### Rulings

- **LC-1** Ruled by CLO agent, 2026-12-26: accepted, with wider wording than proposed - the code confirms the finding, and s.1.4 is false in a second case too. Edits A, B, C.
- **LC-2** Ruled by CLO agent, 2026-12-26: the `later_review` pointer alone, added at the attestation, and it must name the wrong words - a signed body stays as signed, but the error must be findable. Edit E.
- **DI-F2** Ruled by CLO agent, 2026-12-26: accepted - s.1.2 promises exact records, and the limit starts again with each injector. Edit D.
- **FIX1-PAT-2** Ruled by CLO agent, 2026-12-26: keep `conversationId`, no text change - the notice names the field correctly, and a rename changes nothing for the people concerned. Your message correction needs no text change, because no legal text quotes the message.
- **Unusual push and Git LFS addresses** Ruled by CLO agent, 2026-12-26: no legal sentence needs a change for the push and LFS refusals - they make memo s.17 item 1 true, and the notice's "most other requests" still holds. One condition is below.

#### What I checked in the code

**LC-1**
- `resolveBrokerPosture` returns `OFF` when the flag read fails or falls back and the mirror is 0. The `brokerPosture.kind === "off"` branch in `cc-dispatcher.ts` then mints the token.
- Your condition "web access is off or cannot start" is right. With web access working, `WEB_EGRESS_ENV_DENY_CENSUS` keeps the token from sandboxed commands.
- The token is minted with no repository limit, so it can cover other repositories of the same installation. Edit A says so.
- **Second case:** `edit_c4_diagram` commits with Soleur's token from the server, and its tier in `tool-tiers.ts` is `auto-approve`. "With Soleur's token, pushes and other writes can proceed only once..." is therefore false in an ordinary session as well. Edits B and C limit the two sentences to sandboxed commands. Memo s.15 item 14 already covers this tool, so the memo does not change.

**LC-2**
- At the signed head `3e75b6535a`, the only place that decides a vended line was already after the approval is consumed. "Reads included" was wrong when signed, so "a record true on its date" is not available as a reason.

#### Edits

Edits A to D are in `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`.

**A (s.1.1, "Sessions without the injector")**
- Old: `the session runs as sessions do without the broker.`
- New: `the session runs as sessions do without the broker. If web access is then off or cannot start, its sandbox can hold a GitHub token from Soleur. That token is not limited to the session's own repository, and commands can push with it without a Workspace Owner's approval.`

**B (s.1.1, "Which repositories get the token")**
- Old: `In a session with a running injector, writes to the four GitHub hosts (git push,`
- New: `In a session with a running injector, writes that sandboxed commands send to the four GitHub hosts (git push,`

**C (s.1.4, last sentence)**
- Old: `With Soleur's token, pushes and other writes can proceed only once a Workspace Owner has approved them.`
- New: `Apart from that exception, sandboxed commands can push or make other writes with Soleur's token only once a Workspace Owner has approved them. This does not cover Soleur's own tools that run outside the sandbox: the tool that edits architecture diagrams saves to the repository without that approval.`

**D (s.1.2 item 3, scrubbed output)**
- Old: `at most once in 5 minutes for each host and method, and so reaches Better Stack for 90 days.`
- New: `at most once in 5 minutes for each host and method while one injector runs (a session can have more than one, one after another), and so reaches Better Stack for 90 days.`

**E (at the attestation only, not now)**
File: `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3c.md`, frontmatter key `later_review`. Leave the body as it is.
- Old: `(2026-12-25, PR #14681 (#14595); trigger 1 above is answered there for that merge)"`
- New: `(2026-12-25, PR #14681 (#14595); trigger 1 above is answered there for that merge); knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3e.md (PR #14745 (#11637); trigger 1 above fires on the merge of that PR and is answered there. It also corrects the words 'reads included' in the credential-vend vended bullet of this audit: that line is written only after an approval is used, so a read writes none)"`
- If the attestation file gets another name, use that name. The attestation itself must state the same correction.

The memo, the `compliance-posture.md` comment and the notice's revision history need no change. The history entry already names sections 1.1, 1.2 and 1.4.

#### Condition on the address refusal

Memo s.17 item 1 says the hook refuses any git endpoint "other than the exact address of fetch discovery". Today a `GET` for fetch discovery with an unusual number of path parts, such as `/x.git/info/refs?service=git-upload-pack`, also goes on without a credential. Do one of these:

1. **Preferred:** refuse all of git's own endpoints with an unusual number of parts, fetch included. No text changes.
2. **If fetch discovery stays forwarded,** change the memo, `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`:
   - Old: `is a git endpoint other than the exact address of fetch discovery`
   - New: `is a git endpoint other than fetch discovery with its exact query`

#### Notice version

**It stays `b11-v1`.** `origin/main` as fetched in this worktree still carries `b11-v1`, and the notice says nobody had received it. If PR #14747 merges first, my earlier ruling applies: the version becomes `b11-v3`, and edits A to D go into that text.

#### Not verified

- I ran no tests and read no live flag, table or log.
- That nobody has received `b11-v1` rests on the repository's own statements. The attestation still needs the dated confirmation I asked for.
- I did not see the new refusal code, only your description of it.
- This is an internal ruling on draft material, not external legal advice.
