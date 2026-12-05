# Decision challenges — feat-credential-broker-pr3-11637

Technical forks for PR-3 of #11637, ruled by the CTO agent under the operator's delegation (technical forks are not operator questions). The plan's Domain Review cites these rows.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| F1 PR split | technical | Ruled by CTO agent, 2026-12-04: split into PR-3a (approval surfaces, no proposer) and PR-3b (topology); the CLO re-screen gates PR-3b. |
| F2 injector placement | technical | Ruled by CTO agent, 2026-12-04: bake the binary into the app image from the pinned zot digest. |
| F3 hook custody | technical | Ruled by CTO agent, 2026-12-04: one hook per session, two secrets, socketpair binding, out-of-process watchdog at 1 s probe / 5 s kill. |
| F4 revocation point | technical | Ruled by CTO agent, 2026-12-04: revocation at the hook and chain, bound 35 s; the narrow allow is safe without #12906. |
| F5 measurement | technical | Ruled by CTO agent, 2026-12-04: session-level CI measurement lands in PR-3b. |
| F6 shown-hash enforcement | technical | Ruled by CTO agent, 2026-12-04: `shown_action_sha256` column, vend CHECK and a new `decide_approval` parameter. |
| F7 caps | technical | Ruled by CTO agent, 2026-12-04: caps and notify coalescing counted per class, limits and codes unchanged. |
| F8 canonical capabilities | technical | Ruled by CTO agent, 2026-12-04: capabilities a sorted set; push_options stay ordered. |
| F9 A-5 pair validity | technical | Ruled by CTO agent, 2026-12-04: the 12-02 mirror and verify runs are valid; #13549 not required; signing needs a newer signed pair before PR-3b. |
| F10 flag plumbing | technical | Ruled by CTO agent, 2026-12-04: the dispatcher reads the flag; the hook asks it over the socketpair. |
| F11 create path | technical | Ruled by CTO agent, 2026-12-04: `create_approval_request` refuses vend; a new service-role vend RPC creates vend rows. |
| F12 stale inputs | technical | Ruled by CTO agent, 2026-12-04: B-gate mechanisms and obligations 7/9/10/11/12 move to PR-3b; ADR-325 amended. |
| F13 vend RPC grantee | technical | Ruled by CTO agent, 2026-12-04: grantee stays `service_role`, but the hook holds no DB key; create-vend, list-live and consume go over the socketpair to the dispatcher, which supplies the binding. |
| F14 dead chain | technical | Ruled by CTO agent, 2026-12-04: terminal for the session, no respawn; live cards get `unusable`; agent gets `chain-dead`. |
| F15 approve echo | technical | Ruled by CTO agent, 2026-12-04: echo the row's `action_sha256`; no client recompute; a server-side view-completeness test instead. |
| F16 card to chat | technical | Ruled by CTO agent, 2026-12-04: the dispatcher emits the vend card through one shared emission function; the WS message gains `actionSha256`, required iff vend. |
| F17 deny stickiness | technical | Ruled by CTO agent, 2026-12-04: a rejected vend row blocks the same (conversation, hash) for 3600 s, `AP431`, reason `denied-recently`. |
| F18 per-member fairness | technical | Ruled by CTO agent, 2026-12-04: at most 10 pending vend rows per requester inside the class cap of 20, `AP432`. |
| F19 notify cap and TTL | technical | Ruled by CTO agent, 2026-12-04: write-once `notify_sent_at` caps suppression at 60 min (mig 199); vend TTL fixed at 3600 s, not settable. |
| F20 reachability | technical | Ruled by CTO agent, 2026-12-04: `push-discovery` kind without approval for the receive-pack info/refs GET and the `0000` probe POST, held on the CLO; `gh pr create` gets `graphql-refused`; over-cap bodies get `body-too-large`. |
| F21 consumed but failed | technical | Ruled by CTO agent, 2026-12-04: the approval stays spent; a retry raises a new card. |
| F22 signing first | technical | Ruled by CTO agent, 2026-12-05: the mirror-workflow signing step ships first as PR-3a0; its merge writes nothing to production; the signed pair matures during PR-3a review. |
| F23 Sentry rules placement | technical | Ruled by CTO agent, 2026-12-05: both vend Sentry rules move to PR-3b beside their emitter; PR-3a keeps only the 409 mapping and its reportSilentFallback op, so PR-3a's merge makes no Sentry write. |
| F24 throttles | technical | Ruled by CTO agent, 2026-12-05: AP431 stays in mig 198; re-ruling F18, AP432 moves to its own migration, a PR-4 precondition for multi-member workspaces, sized from B-2 data. |
| F25 housekeeping | technical | Ruled by CTO agent, 2026-12-05: re-ruling F19, notify_sent_at and the window fix fold into mig 198 and mig 199 is deleted; the other #11534 P3s, the rollback docs and the adapter consolidation go to a follow-up PR merged before any flip. |
| F26 hook transport | technical | Ruled by CTO agent, 2026-12-05: keep the unix-socket hook with mTLS, using separate per-session hook server and client roots (not the session CA), destroyed with the CA. |
| F27 guard batteries | technical | Ruled by CTO agent, 2026-12-05: Guards 1-2 join approval-guard1-mutation.test.sh under --check-anchors; Guard 3 moves to PR-3b; Guards 5-7 are not trimmed. |
| F28 card placement | technical | Ruled by CTO agent, 2026-12-05: the vend card and copy stay in PR-3a. |
| F29 classifier and discovery | technical | Ruled by CTO agent, 2026-12-05: the raw-request classifier and the push-discovery kind move to PR-3b; push-discovery stays held on the CLO. |
| F30 B-1 and B-11 | technical | Ruled by CTO agent, 2026-12-05: B-1 and B-11 become PR-3c, merged before PR-4 starts B-2; PR-3b ships a fail-closed B-1 seam that refuses until PR-3c. |
| F31 obligations 9-11 | technical | Ruled by CTO agent, 2026-12-05: obligation 10 is met by construction (baked binary, build-time digest check, ci-deploy enforce mode, constant spawn path), subject to CLO confirmation; obligations 9 and 11 stay in PR-3b. |
| F32 unusable cards | technical | Ruled by CTO agent, 2026-12-05: re-ruling F14, vend rows bind the conversation, so a live row stays usable by the conversation's next session within its TTL; no unusable marking. |
| F33 allow asking again | technical | Ruled by CTO agent, 2026-12-05: no Owner override of the deny block now; reopen if B-2 shows mistaken denies. |
| F34 early reasons | technical | Ruled by CTO agent, 2026-12-05: PR-3b reasons are not declared early in PR-3a (no dormant code). |
| F35 plan split | technical | Ruled by CTO agent, 2026-12-05: the PR-3b sections move now to their own plan file on branch feat-credential-broker-pr3b-11637, so PR-3a's archive step does not take them. |
