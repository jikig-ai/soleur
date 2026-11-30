# Decision challenges — feat-one-shot-12983-cf-load-balancing

Plan: `knowledge-base/project/plans/2026-11-29-infra-re-enable-cloudflare-load-balancing-plan.md`. Issue #12983.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| F1: `web2_lb_weight` default | technical | Ruled by CTO agent, 2026-11-29: flip the default to 0 in this PR with its pins, keep both explicit `-var` feeders - nothing is live so no weight changes, an accidental full-root create is drained, no standing drift. After a serve, a PR sets it back to 1. |
| F2: staging arms | technical | Ruled by CTO agent, 2026-11-29: `lb_enabled_gate` gains a third step calling `cf_lb_gate_arm_allowed`; all three staging arms refuse, teardown included - refuses before any credential; a surviving state entry would target the old zone or account. Follow-up: retire the root after #12931 Phase 5. |
| F3: endpoint budget | technical | Ruled by CTO agent, 2026-11-29: exact-2 origins pin with name-to-IP binding in `cf_lb_gate_ga`, no Terraform precondition - a precondition would error the whole drift plan when a host is added. |
| F4: validation after deletion | technical | Ruled by CTO agent, 2026-11-29: none - no unattended path applies an LB destroy; replace the `expect_failures` tftest with positive rows. |
| F5: soak probe | technical | Ruled by CTO agent, 2026-11-29: pin `CF_ACCOUNT_ID` to the Soleur account and floor the anchor at 2026-11-29T00:00:00Z, both NOT YET, before any network call - stale secrets or a stale `earliest=` could falsely close #11942. |
| F6: health policy | technical | Ruled by CTO agent, 2026-11-29: keep two dispatches (`ga-overlay`, then `ga-pool-update mode=drain`) - a policy API rejection must not half-apply the overlay. |
| F7: merge vehicle and hold predicate | technical | Ruled by CTO agent, 2026-11-29: `[skip-web-platform-apply]` in the squash body; step 6 is done only when the dispatched run is green and the first later drift run completes at exactly 8/1/6. |
| F8: ADR shape | technical | Ruled by CTO agent, 2026-11-29: amend ADR-329, ADR-068, ADR-321, ADR-143; no new ADR. |
| Partial-apply wedge of `ga-overlay` | technical | Ruled by CTO agent, 2026-11-29: grade the pool after-state on create or plain no-op - otherwise no arm recovers from a failed LB create. |
| P5-GH-SECRET order (the #12983 comment asks for rotation before re-enable) | technical | Ruled by CTO agent, 2026-11-29: satisfied by the F5 guard; rotation follows the merge on its own go - the probe cannot read the old account. |
| R1: `ga-overlay` dead end after an IP-changed partial apply | technical | Ruled by CTO agent, 2026-11-29: admit a plain pool update only beside an LB create, same after-pins - no other arm recovers. |
| R2: `cf_lb_gate_ga` content pins | technical | Ruled by CTO agent, 2026-11-29: pin affinity, pool enabled/monitor, ids and monitor shape now, one shared helper - first create on live ingress. |
| R3: gate-job byte pin | technical | Ruled by CTO agent, 2026-11-29: key allowlists with a mutation row per measured bypass, in this PR. |
| R4: soak window | technical | Ruled by CTO agent, 2026-11-29: require pool `created_on` at or before the anchor; absent is TRANSIENT; the re-anchor stays required. |
| R5: token | technical | Ruled by CTO agent, 2026-11-29: widen the default token, no alias; ADR-329 records the ADR-130 exception - a new no-default root variable fails every apply until provisioned. |
| R6: pre-dispatch scope check | technical | Ruled by CTO agent, 2026-11-29: `--expect-lb-scopes` plus an Edit readback of the saved token; no write probe. |
| R7: what the merge triggers | technical | Ruled by CTO agent, 2026-11-29: release/deploy and the registry dispatcher ignore the skip token; read-only pre-merge checks and `deliver=false` after. |
| R8: records | technical | Ruled by CTO agent, 2026-11-29: edit ADR-100, web-host-replace, inngest-server, ADR-321 addendum and stale comments; leave ADR-033 and origin-tls-strict-flip; comment on #12437. |
| Merge of PR #13169: soleur-5b's reply | operator (schedule) | Read 2026-11-29 (#12931 comment 7261294277): hold until step 6 is green and the freeze has lifted. Default: hold. |
| Ledger row in its own PR so spend is not understated during the hold (CPO) | operator (scope) | Default: stays in the one PR the brief names. |
| Merge of PR #13169 | operator (schedule) | Held by the owner until #12931 step 6 is done or soleur-5b posts that the timing is fine. Default: if that post does not account for the four LB creates in the step-6 drift check, the agent says so on #12931 and waits. |
| Widen `CF_API_TOKEN` with the two LB permissions | operator (production-mutating) | Needs the owner's typed go after merge. |
| `ga-overlay` and `ga-pool-update mode=drain` dispatches | operator (production-mutating) | Need the owner's typed go, one per command. |
| P5-GH-SECRET rotation | operator (production-mutating) | Needs the owner's typed go. |
| web-2 serve (#12986) | operator (production-mutating) | Out of this plan; waits on #13159 and its own go. |
| One PR although the split threshold (5 subsystem roots) is crossed | operator (scope) | The brief says "one reviewed PR"; default: one PR. |
| D1: web-2 as a weight-0 origin | technical | Ruled by CTO agent, 2026-11-29: keep it in the pool, with a disable-the-LB rule and one release sampled at 1/s before the quiet window is lifted - weight 0 is documented as no traffic, but in-pool retries and an all-unhealthy or cold pool are not. |
| D2: closed `ga-overlay` grader | technical | Ruled by CTO agent, 2026-11-29: closed after-state equality plus configuration references plus an exact HCL pin - the plan JSON cannot show a foreign literal beside the pool id. |
| D3: load balancer update entries | technical | Ruled by CTO agent, 2026-11-29: pin the routing fields on update entries in this PR - an update carrying rules or a foreign monitor passed. |
| D4: account and zone | technical | Ruled by CTO agent, 2026-11-29: pin both as constants with parity rows - the plan value under test cannot also be the expectation. |
| D5: pool health after the create | technical | Ruled by CTO agent, 2026-11-29: a post-create health poll in the `ga_overlay` job, and the runbook read stays - 90 `/health` samples cannot see an unhealthy pool. |
| D6: what the soak proves | technical | Ruled by CTO agent, 2026-11-29: read `pools/<id>/references` and require `app.soleur.ai` - it proves the reference, not that the LB is enabled, so a disable re-anchors `earliest=`. |
| D7: Plan-gate steps | technical | Ruled by CTO agent, 2026-11-29: byte-pin them on all four GA jobs - an unpinned handler let a refusing gate pass. |
| D8: quiet window | technical | Ruled by CTO agent, 2026-11-29: require the owner-only `new-sessions-paused` window from before step 4 until the D1 check - a request on web-2 can create a sole-copy workspace there. |
| D9: F4 re-read | technical | Ruled by CTO agent, 2026-11-29: F4 upheld, no validation - no unattended path destroys the LB. |
| D10: skip token and hold | technical | Ruled by CTO agent, 2026-11-29: put `[skip-web-platform-apply]` in a commit body and add the `parked` label - the squash takes commit messages, not the PR body (this corrects F7's "squash body"). |
| D11: full-apply abort wording | technical | Ruled by CTO agent, 2026-11-29: add an abort clause for the four addresses to every sanctioned human full apply - they now carry four creates. |
| Dissent on F4/D9 (history seat) | technical | Ruled by CTO agent, 2026-11-29: not taken, F4 and D9 stand - the seat asked for a validation refusing false, because a Doppler `CF_LOAD_BALANCING_ENABLED=false` makes a human untargeted plan destroy the four LB objects; no unattended path does. |
| Legal edits in this PR | technical | Ruled by CLO agent, 2026-11-29: no legal-file edit in this PR; legal hold and superseding marker in the runbook (marker wording corrected by the CLO agent 2026-11-30: it no longer says weight 0 routes no user traffic). The November 2026 serving history the register omits is #13173, which the dispatch waits on. |
| 6459 pool trigger | technical | Ruled by CLO agent, 2026-11-29: the 6459 pool trigger fires at a successful create, weight 0 included. |
