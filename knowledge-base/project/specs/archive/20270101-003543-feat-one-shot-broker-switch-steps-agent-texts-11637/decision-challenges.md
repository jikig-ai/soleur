# Decision Challenges: credential broker, switch steps and agent texts

Ref #11637, Ref #13946. Broker off everywhere. Exact texts are in the plan
`knowledge-base/project/plans/2026-12-31-docs-broker-switch-steps-agent-texts-plan.md`. Nothing here is open for the owner.

| Item | Class | Ruling |
|---|---|---|
| A3 release after switch-off | technical | Ruled by CTO agent, 2026-12-31: no release; ADR-325 is right and the handover note is wrong - a stale mirror can then only refuse, and only when Flagsmith and the database fail together, while a release ends every open session on both hosts. Exception: before migration 216, 203 or 202 is reversed, or the list table is truncated or rewritten, a release made after the mirror went to 0 is needed. |
| A2 a green release without mirror 1, another exit code, a superseded release | technical | Ruled by CTO agent, 2026-12-31: start the release by hand right after exit code 0; one go covers one run, one repeat in total with its own go, only for a named cause, no go within 10 minutes means switch off in full - the flag must not stay on while the hosts are unproven. Any code but 0: treat the flag as on, read the state, run once more, then switch off (F7; no table of codes, because a hook refused the agent's read of the script and the state decides anyway). |
| CI when `main` moves between the check and the release | technical | Ruled by CTO agent, 2026-12-31: (G4, corrects the first ruling) check right before the flip; a newer commit counts if its CI run is green. Red, or unfinished 6 minutes after the release started: cancel and switch off. Once `migrate` has started never cancel, only switch off - it changes the production database. A run not listed after 5 minutes: switch off, no repeat. |
| G1 mirror lost at a later deploy | technical | Ruled by CTO agent, 2026-12-31: check the log lines once a day and at the start of a session on the broker; enough for the trial only. An alert is a condition for the final switch and is owed because of the infrastructure pause. |
| G2 database restore | technical | Ruled by CTO agent, 2026-12-31: flag off for every workspace before a restore, or at once after one - a listed workspace can read as not listed. |
| G3 first session | technical | Ruled by CTO agent, 2026-12-31: a check after "on", not a condition for it; an approval row within 15 minutes proves the chain, one correction and one more try, otherwise switch off that workspace. |
| F1 release before the flip (advisor) | technical | Ruled by CTO agent, 2026-12-31: no, ADR-325's order stays - the release also ends the sessions that started with the flag off and keep their unscoped token; until then the workspace has at worst today's access. |
| F2 when the ending for an unreadable setting applies | technical | Ruled by CTO agent, 2026-12-31: one open notice, no marker, no closed variant; only with public reads, a readable connected repository and no other cause - the stage is decided before repository and web access are looked at. |
| F3 where the dispatcher learns of the cap | technical | Ruled by CTO agent, 2026-12-31: `startBrokerChain` returns it from the record it already reads - no second lookup. |
| F4 closed cap notice | technical | Ruled by CTO agent, 2026-12-31: keep it, without a prompt section - the two sentences do not contradict each other. |
| F5 a further workspace while the broker is on | technical | Ruled by CTO agent, 2026-12-31: all steps, release included; if a host logs a wrong value switch off every workspace, otherwise only the new one. |
| F6 proof that the workspace is admitted | technical | Ruled by CTO agent, 2026-12-31: call the admission function read-only for every member in steps 3 and 4, notice version read from the code - without it a flip can refuse every session while both hosts log mirror 1. The writes for testers and notices are named, each with its own go; whether a notice was given is for the CLO agent. |
| B1 own cause or no ending | technical | Ruled by CTO agent, 2026-12-31: own cause `web-off` with an empty ending, last before `passing` - the web-access section always follows and gives cause and next step, and the other causes are not fixed by web access. |
| B3 how the notice learns of the cap | technical | Ruled by CTO agent, 2026-12-31: a marker on the refused record, no new stage - the paging alert matches the stage. No text or new test names the number of chains, because #15033 changes it. |
| B2 used approval on `pending`, `denied-recently`, `cap` | technical | Ruled by CTO agent, 2026-12-31: a conditional sentence, no migration - the store raises these answers before it computes whether an approval was used. |
| A5 undo with the flag off at `fix_state_unknown` | technical | Ruled by CTO agent, 2026-12-31: allowed, and the flag then stays off until a digest that passed is live; in every other case such a scan does not pass. |
| Runbook bullet "the switch-on order of ADR-325" | technical | Ruled by CTO agent, 2026-12-31: not edited here, marked done after #15033 merges - that draft inserts directly above it and a trial merge conflicted. |
| W1 wording for B1 | taste | Ruled by CPO agent, 2026-12-31: no new text, on condition of W7. |
| W2 wording for used approvals | taste | Ruled by CPO agent, 2026-12-31 (final wording of the day): one insert for a push and one for a request; `pending` has its own texts because a card is waiting. The request texts say what to do after an HTTP 4xx rejection and after an unclear read; the push texts forbid advice to bypass a protection rule or allow a blocked secret. The same sentence is owed in the push text for a used approval. |
| W3 wording for an unreadable setting | taste | Ruled by CPO agent, 2026-12-31: a copy of the refused text that suggests a new conversation, only where that can help: repository connected and readable, installation known, web access on. Otherwise today's texts stay. The vend text for a failed settings read stays. |
| W4 wording for `inbox_list` | taste | Ruled by CPO agent, 2026-12-31 (final): approval rows come without action, expiry and decision; the agent sends the user to the card, names several rows by `created_at`, and says that archived rows cannot be opened. Fields checked in `inbox-sources.ts`. |
| W5 wording of `flag-set-role` | taste | Ruled by CPO agent, 2026-12-31 (final): three texts - an own order, the read-back of members, and the incident rollback for the broker with a usable dry run. |
| W6 labels in the copy deck | taste | Ruled by CPO agent, 2026-12-31: new rows directly after the ones they replace, with a mark on the old rows. |
| W7 push line with web access off and the broker on | taste | Ruled by CPO agent, 2026-12-31: corrected here - it stands in the same prompt as the web-access section and advises against what that section recommends. With the broker off it stays byte for byte. |
| Copywriter sign-off | taste | Signed by the copywriter agent, 2026-12-31: the final eight texts, five as written, three with an edit that keeps the meaning. |
| Plan sign-off (threshold `single-user incident`) | operator (scope) | Ruled by CPO agent, 2026-12-31: approved with changes, all written into the plan. |
| `chain-cap` text | taste | Ruled by CPO agent, 2026-12-30, taken over word for word. |
| Comment in `issue-alerts.tf` | operator (scope) | Left out and recorded as owed: the owner's infrastructure pause covers that directory. |

## After the review of the pull request (2026-12-31)

These rows amend the ones above where they name them.

| Item | Class | Ruling |
|---|---|---|
| UI-1, amends G3: what the first session asks for | technical | Ruled by CTO agent, 2026-12-31: a comment on an existing issue, and the owner denies the card - it goes through the chain and files a `credential_vend` row; a push uses `github_push_branch`, which does not. |
| ARCH-1, amends G1: daily check | technical | Ruled by CTO agent, 2026-12-31: keep `L0` of the release that proved the broker, judge the newest line of every web host, and treat a host that was created or replaced since as unproven - a quiet day must not read as a failure, and a new host never logs the line. |
| ARCH-2: who holds the deploy lock | technical | Ruled by CTO agent, 2026-12-31: step 4 also waits for the six other workflows of the lock - they can hold it for up to 120 minutes; none runs on a schedule, so the sentence about 70 minutes goes. |
| ARCH-3, amends A2: limits and a last row | technical | Ruled by CTO agent, 2026-12-31: per run, `deploy` starts within 30 minutes and both jobs end within 60; anything else means switch off - otherwise a hanging job keeps the flag on for 90 minutes. |
| ARCH-4, amends A2: the script ends with another code | technical | Ruled by CTO agent, 2026-12-31: 10 minutes for the second `yes`, step 4 again in full; if the state shows that nothing changed, only the list entry goes. |
| UI-3: the owner does not answer | technical | Ruled by CTO agent, 2026-12-31: at most today's access meanwhile; start nothing new, switch off first when they are back; the deadlines for a vulnerable or unscanned image stand. |
| ARCH-6, ARCH-7, amend G2: after a restore | technical | Ruled by CTO agent, 2026-12-31: flag off, then one release if the time is before 216, and every old entry off the list. A3 stays: rewriting the list can wait for a release, a restore cannot. |
| PR-4, AN-5, narrow F4: cap text beside another cause | technical | Ruled by CTO agent, 2026-12-31: one value, `newConversationMayHelp` (before: `flagRetryMayHelp`), guards the cap text and the unreadable-setting text; without it the general text stays. |
| S-2, CQ-3, narrow the condition of W7 | technical | Ruled by CTO agent, 2026-12-31: the push line without the warning only for a refusal at `web-off` - at `flag-unreadable` nobody knows whether the broker is on, and the lost warning is the costlier mistake. The argument is now `brokerWebOff`. |
| D-1 dissent of the pattern seat on W3 and F2 | technical | Ruled by CTO agent, 2026-12-31: upheld, no change - "may" is true if the flag reads off, and otherwise the next conversation names cause and step. |
| AN-1, AN-3, AN-4, amend W2: used approvals | taste | Ruled by CPO agent, 2026-12-31: a bracket tells Soleur's own refusal from GitHub's, "Otherwise" begins the sentence after the insert, and a request text also covers an agent that can't tell what it did - each closes a way to a wrong statement. |
| DI-2, amends W4: details removed after 30 days | taste | Ruled by CPO agent, 2026-12-31: `inbox_list` says so - the card itself shows "Details removed per retention policy". |
| PR-1: text for the support channel | taste | Ruled by CPO agent, 2026-12-31: by default nothing is posted; the text stays for the case where the list cannot be read either - otherwise every customer would be told that GitHub access is broken. |

Not changed: ARCH-8 (an invalid limit gives the cap text too; only a test can set one), S-3 (the connection string in the arguments of `psql`, accepted in
the plan), TS-1 (the optional argument falls back to the general text on purpose), TS-2 and SAST-1 (older code, not touched here), PR-3b (the error text of the down file of migration 202 names the mirror
as the way back; owed, because an applied migration file is not edited here), PR-2 (a comment in `apps/web-platform/.env.example`; owed), UI-4 (a lost answer
plus a new conversation can repeat a change; older than this pull request; owed).
