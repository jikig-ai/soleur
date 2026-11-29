# Decision challenges: feat-one-shot-13113-bastion-heartbeat

Plan: `knowledge-base/project/plans/2026-11-29-feat-bastion-better-stack-heartbeat-plan.md`

## Decision Classes

| Item | Class | Ruling |
|------|-------|--------|
| Q1. Where the heartbeat lives and which apply creates it | technical | Ruled by CTO agent, 2026-11-29: `uptime-alerts.tf`, per-merge `-target`, born paused, not in `bastion-resources.txt` - it must exist before any destroy, and parity forbids a list member in the per-merge apply |
| Q2. Does "widen the list and both gates" mean the list? | technical | Ruled by CTO agent, 2026-11-29: no list change; no-op passes, every other action is refused and pinned by fixtures, both ABORT lines gain a hint, a static test pins the `user_data` reference - `out_of_scope` already refuses them, as the registry gate does |
| Q3. URL delivery | technical | Ruled by CTO agent, 2026-11-29: baked into a 0600 root file, curl through stdin config, URL-shape precondition - registry precedent; the URL only spoofs beats |
| Q4. Beat semantics and numbers | technical | Ruled by CTO agent, 2026-11-29: `/fail` when stale; 60 s timer, period 60, grace 1200, threshold 2700 s, stamp in `/proc/uptime` seconds - withholding would look like host death. #12867 revisits grace |
| Q5. Is the first ping or the new hostname optional at boot? | technical | Ruled by CTO agent, 2026-11-29: ping is not a readiness check; the hostname is a mandatory row - an optional row breaks "a failed lookup never empties the set" |
| Q6. Kernel marker transport | technical | Ruled by CTO agent, 2026-11-29: role row printed `source-not-read`, no marker in this PR, tracked issue with the ratchet kept - the shared ingest token fails ADR-198 leg 3. Supporting fact read after the ruling: ADR-218 declines `logtail_source` (#8124), so a Terraform-managed own source is not available either |
| Q6b. The brief and the issue comment ask for the kernel marker and for BOTH census exemptions to go; the plan ships the role row, removes one exemption and tracks the rest | operator (scope) | Default in the plan: the CTO's narrowing (Q6), because the only transports available now break ADR-198 or ADR-218. To deliver the full ask instead, the owner authorizes a bastion-only Better Stack Logs source (minted out of band, as git-data's was), after which the emitter and a second-source reader are built here |
| Q7. Shared collector or bastion-own emitter | technical | Ruled by CTO agent, 2026-11-29: no emitter now; bastion-own with a parity test when it lands - a shared render couples web edits to bastion replaces |
| Q8. How the parity test resolves a replace route | technical | Ruled by CTO agent, 2026-11-29: choice-scoped resolution over parsed `run:` strings, one local `uses:` hop, `!=` refused - the bastion's `-replace` lives in its callee |
| Q9. `arming_pending` and the closing keyword | technical | Ruled by CTO agent, 2026-11-29: `{tracking_issue: 13113, expires: "2027-02-15"}`, `Ref #13113`, record PR closes it - Done-when needs a visible ping |
| Q10. Split the PR? | technical | Ruled by CTO agent, 2026-11-29: one PR - the rows depend on each other |
| Q11. Merge safety | technical | Ruled by CTO agent, 2026-11-29: safe once the freeze lifts, if the heartbeat is confirmed before any bastion dispatch and the #12879 AC13 rehearsal runs before the merge or after that confirmation |
| Q12. Cadence probe role set | technical | Ruled by CTO agent, 2026-11-29: `IGNORED_ROLES` now, tied to the ratchet by a test, flips with the marker issue or #12867 - REQUIRED needs an owner-set cadence |
| Q13. Encryption ledger | technical | Ruled by CTO agent, 2026-11-29: amend the same store row, same expiry, add one connection row - a baked URL trips its `reevaluate_when` |
| Merge freeze on `apps/web-platform/infra/**` (#12931) | operator (priority) | Not asked: the PR stays unqueued until the machine read in "Merge Hold" prints. An early exception is the owner's own call on #12931 |
