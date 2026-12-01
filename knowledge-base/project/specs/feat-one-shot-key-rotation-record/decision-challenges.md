# Decision record: feat-one-shot-key-rotation-record

Ref #11710, Ref #11927.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| R1 warning before the corrections: no rotation dispatch while the PR #13239 fix is not live | technical | Ruled by CTO agent, 2026-12-01: dated do-not-dispatch note first, exit condition a green deploy at a head containing the fix - a rotation would land the new value and then fail its redeploy |
| R2 the two premises of dispatch order item 2 | technical | Ruled by CTO agent, 2026-12-01: premise 1 is observed by outcome, premise 2 stays unobserved - the dev and Inngest runs show the first, no interrupted rehearsal exists for the second |
| R3 interrupted dev rehearsal as a precondition of a prd rotate | technical | Ruled by CTO agent, 2026-12-01: drop it and keep a named residual, never stage an interruption - prd rotations ran without one and a staged one leaves state half-applied on the unlocked shared R2 backend |
| R4 "the first dev rehearsal settles it" wording | technical | Ruled by CTO agent, 2026-12-01: still unverified, replace the wording - the contention case did not occur in the runs |
| R5 environment split | technical | Ruled by CTO agent, 2026-12-01: redeploy binds deploy-channel, correct the runbook and the matching ADR text - the workflow changed in 383dc19865 |
| R6 skip the production redeploy for dev keys (#11927) | technical | Ruled by CTO agent, 2026-12-01: yes in principle, later, on the first dev-key rotate_ok at a head containing the PR #13239 fix, as a new verdict rotate_ok_no_redeploy from a committed per-key column in scripts/key-rotate.sh, never a dispatch input - the shakedown of the migrated redeploy leg comes first |
| F-A the Inngest route is dispatched from runbooks/inngest-server.md, which the brief does not name | technical | Ruled by CTO agent, 2026-12-01: one dated pointer note above its command block covering rotate and converge, nothing else in that file - the brief's warning already names this route and the dispatch lines live there, so this is placement. Dissent: exceeds the literal file list |
| F-B1 ADR-317 F7 "named in exactly one step's env" | technical | Ruled by CTO agent, 2026-12-01: one sentence in the ADR-317 amendment - the trio is job-ambient after the loader, and the sentence was already false since the vector leg (#11920) |
| F-B2 stale header and step comments in key-rotate.yml and inngest-key-rotate.yml | technical | Ruled by CTO agent, 2026-12-01: no issue, fold into the next PR that edits those workflows - comment drift only, and this PR may not touch workflows |
| F-B3 step isolation of the trio inside redeploy | technical | Ruled by CTO agent, 2026-12-01: doc drift, no tracked issue - the steps run one script on one runner with a read-only token. Dissent: least-privilege erosion, flips if a third-party action or a write permission is added to key-rotate's redeploy |
| C1 the hold against the runbook's URGENT recovery rows | technical | Ruled by CTO agent, 2026-12-01: the hold has one exception, a recovery rotate when EVERY copy of the key is absent, owner go and reviewer click unchanged, its redeploy fails and a fresh rotate after the fix finishes it - an absent secret is worse than a failed redeploy. Dissent: an exception invites stretching, the all-absent limit is the guard |
| C2 dispatch order items 1 and 4, also false as history | technical | Ruled by CTO agent, 2026-12-01: fix both with a few dated words and do not claim the egress chain completed - leaving them contradicts the corrected items beside them |
| C3 ADR-307 "Unverified at merge time" (b), the dedicated-host reboot | technical | Ruled by CTO agent, 2026-12-01: one clause in the amendment recording it as observed by outcome, with the run that ended host_not_serving, and leave inngest-server.md for its next edit - the runs contradict (b). Dissent: the owner-go text in inngest-server.md is owner-ask text, fix it soon. Evidence note from the planner: the logs show two reboot POSTs (41411331535, 42208483875), the third run 41461246883 is a converge that sent none |
