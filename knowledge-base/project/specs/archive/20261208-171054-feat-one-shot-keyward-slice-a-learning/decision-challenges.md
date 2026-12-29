# Decision Challenges: feat-one-shot-keyward-slice-a-learning

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| A. Evidence bar for lesson 3's causal claim ("transient upstream heartbeat, not a code defect") | technical | Ruled by CTO agent, 2026-12-08: use the hedged wording. The failure is correlated with an independent upstream serving outage. A same-SHA re-run passed after the incident closed, so the PR's code is not the cause. What caused the outage is not established here. The flat "transient upstream, not a code defect" claims more than the evidence shows. Timing note, labelled as an inference: with `period = 60` / `grace = 30`, the last heartbeat ping was about 06:29:06Z, roughly 12 s before the deploy job began at about 06:29:18Z. That suggests the upstream failed first, but how Better Stack measures a miss was not verified. [Updated 2026-12-08, deepen-plan: verified. Better Stack's API docs say a heartbeat "opens an incident when your cron job or service doesn't request its URL within the specified period plus grace seconds", so the timing is documented behaviour; the ruling is unchanged.] Prescribed rule: re-run the release once, on the same SHA, after the `[ci/betterstack-incident] soleur-inngest-server-prd` mirror issue auto-closes. A second failure points to a real cause. The rule NEVER applies to an `inngest_link` flag flip deploy, where the runbook's "do not re-flip on `phase=request` alone" holds. For an ordinary release this does not conflict with the runbook: the incident closing is new evidence that the cause cleared ("fix the cause … then redeploy"). |
| B. Framing of lesson 1 | technical | Ruled by CTO agent, 2026-12-08: use the three-step diagnosis order. (1) Check main's own tenant-integration run: red on a docs-only push means shared-dev state, not your diff. (2) Read that run's `in-flight` ledger warnings. (3) Match the failing test's subject to an in-flight migration name to find the owning PR. Cross-link the 2026-07-03 learning. Precise wording: ADR-061's per-ref classifier (`dev-ledger-parity.sh` `classify-missing`) **detected it as a warning on main's run but does not block by design**, and the 2026-07-03 prevention is advisory, so the class recurred. Avoid "did not prevent". State that the fix for shared state was the owning PR merging (#13692), not a change on the affected branch. Docs-only: the learning must not describe any new check as being in force. |
| C. Learning file location (root of `learnings/` vs a category subdirectory) | taste | Follow the 2026-12-07 keyward sibling: date-prefixed at the root of `knowledge-base/project/learnings/`, unless `soleur:compound`'s schema mapping places it in a subdirectory. AC1 counts both. |
| D. Ship vehicle: reuse WIP draft PR #13720 vs open a new PR | taste | Reuse #13720. It is this branch's existing draft PR. |

## Addendum — 2026-12-08, review of PR #13720

Four review seats dissented from Items A and B; the CTO agent re-ruled each (all AMEND). The rows
above are kept as ruled; these supersede them where they differ.

| Dissent | Ruling |
|---|---|
| D1. Item A's "so the PR's code is not the cause" restates "not a code defect" | Superseded: "the same-SHA re-run passed after the incident closed, so the failure did not reproduce on the same code". `not the cause` joins the banned phrases. |
| D2. "independent upstream serving outage" overstates a timer-only heartbeat on our own host | Superseded: "correlated with a missed `inngest_prd` heartbeat"; the beat shows the host, timer or outbound path failed, not serving. AC8 now greps `correlated with a missed`. |
| D3. Item A's "deploy job began at about 06:29:18Z" | Superseded: job start 06:28:59Z, first host contact (Deploy via webhook) 06:29:21Z; the inferred last ping (about 06:29:06Z) falls between them. |
| D4. Item B's "the 2026-07-03 prevention is advisory, so the class recurred" | Superseded: same class, different path. Migration 198 reached dev through #13692's own CI run under `ALLOW_UNMERGED_DEV_APPLY=1`; the incident meets ADR-061's "reconsider" trigger. Reopening ADR-061 is tracked separately, not in this learning. |

Correction to D3, fix-round review: the job's first call to one of our hosts was the "Pre-rerun lock probe" step at 06:29:18Z (the web host's `deploy-status` hook), not "Deploy via webhook" at 06:29:21Z. The inferred last ping (about 06:29:06Z) precedes both, so D3's conclusion stands.
