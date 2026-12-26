# Decision Challenges: #12158 arm-token revoke PR, step 2 of 3 (Ref #12158, Ref #10390)

Branch `feat-one-shot-12158-arm-token-revoke`, draft PR #14722. Written during planning, 2026-12-26. Still in force and not re-opened: the CTO rulings on #12158 (comments 7967544516, 7990127342,
8035344645, 8036471455), the record 8084129446, and the rows of the three archived files for PRs #14562, #14647 and #14686.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 Probe suite pins the declaration count | technical | Ruled by CTO agent, 2026-12-26: expect `resource declaration: 0` and fix the comment and both labels; the probe script stays as it is - fixture `only_decl` and mutant M3 still cover the third member. |
| T2 Closing #12229 | technical | Ruled by CTO agent, 2026-12-26: remove the `follow-through` label first, then close as completed, only after the log shows 2 destroyed; the PR says `Ref #12229` - a closing keyword would close it at the merge, before the apply. |
| T3 Census row 2j | technical | Ruled by CTO agent, 2026-12-26: drop it with the name; `A12-arm-token` is the broader guard; `DOPPLER_TOKEN_INNGEST_FLIP_READ` stays in the set on purpose. |
| T4 Preflight check on the arm key | technical | Ruled by CTO agent, 2026-12-26: keep the check and judge every file, with m38 putting both blocks back - it closes a recorded residual and lowers no floor. Dissent: removing it is less code. |
| T4b Shape of the re-add rows | technical | Ruled by CTO agent, 2026-12-26: amend - every file is judged and m38 and m61 stay, but the check matches the bare name, a `.tf.json` row (m62) is added and the floors are 125 and 115, because the two-spelling regex misses a `.tf.json` declaration, unquoted labels and a comment between labels, which the kept `-target` line could mint. Dissent: no tracked `.tf.json` names the token today, and the bare name also goes red on a trailing comment. |
| T5 Home of the 403 precedent | technical | Ruled by CTO agent, 2026-12-26: same file, under a fixed phrase; three 403 pointers go there, two shape references go to `doppler_token_web_arm`. |
| T6 Wording before and after the apply | technical | Ruled by CTO agent, 2026-12-26: say what the PR does and where the proof is; ADRs get dated appends only; runbook step 3b loses its recipe and keeps its dated notes - the command has no `-target` and would plan the whole root. |
| T7 Posture ledger row | technical | Ruled by CTO agent, 2026-12-26: one dated sentence in this PR, conditional on the logged destroy - the list of writers would be false after the apply; the CLO agent worded it. |
| T8 Rollback | technical | Ruled by CTO agent, 2026-12-26: revert the whole PR, which mints a new token on its own owner go; reverting #14686 alone does not work. |
| T9 Partial apply | technical | Ruled by CTO agent, 2026-12-26: read both providers first; the fix PR carries the ack again only if something survived - Terraform deletes the secret first, so "token only" is the likely half state. |
| T10 Proof of the revoke | technical | Ruled by CTO agent, 2026-12-26: the log and a names-only read at GitHub and Doppler; a failed read is not a pass. |
| L1 Article 30 register | technical | Ruled by CLO agent, 2026-12-26: one conditional sentence in PA-13 (g)(13), in this PR; no edit after the apply is needed. |
| L2 `compliance-posture.md` and the dated audit | technical | Ruled by CLO agent, 2026-12-26: no change - the first already points to the register, the second records what was true on its date. |
| L3 Notification, impact assessment, counsel | technical | Ruled by CLO agent, 2026-12-26: none needed for removing a credential. This is not a finding that the token was never misused. |
| S1 One PR although five subsystems are touched | technical | Ruled by CTO agent, 2026-12-26: accept, one PR - ruling 8035344645 already makes this delete its own step, and the census, preflight and probe edits are only true together with it; splitting would leave `main` red or its records false. Dissent: a few comment-only edits could land separately. |
| O0 Leaving draft | operator (production-mutating) | Open: a typed go for this one command. The merge hook holds it with the merge, and a draft's `test` check is red by design. It merges nothing. |
| O1 The merge | operator (production-mutating) | Open: a typed go quoting the exact `gh pr merge 14722 ... --match-head-commit <sha>`. |
