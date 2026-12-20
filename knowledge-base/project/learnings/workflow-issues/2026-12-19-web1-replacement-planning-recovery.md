# Web-1 replacement planning recovery — 2026-12-19/20

## Context

Planning for `Ref #14081` initially combined a worktree-manager override with immutable web-1 replacement research. The override was rejected and reverted; scoped P1 #14419 now owns the complete resolver, physical-containment, degradation, ownership, and adversarial-matrix repair. Host replacement and the later listener/records change remain separate vehicles.

## What failed and what recovered it

- **Root inference was not containment.** The first override used a shared-root shortcut that was ambiguous for separate git dirs and could reach deletion outside the intended worktree. Recovery: revert `5dd8c2ca882b8ee7a7a0da6e4f59e7e23c3629dc` as `e99f77feb71dcc22489c40921b0081fa6bb8dd0a`; do not claim the original nested-create symptom is fixed until #14419 lands.
- **A green workflow label was not image evidence.** Run `50468646850` skipped release and deploy. Recovery: independently inspect the digest and bind it to actual release/deploy runs, then label the historical parent/LKG as pre-prerequisite evidence rather than a coherent recovery pair for new host-boot logic.
- **Bounded log windows can omit real rows.** Early Better Stack queries missed fractional-boundary records. Recovery: query the exact fractional start/end, isolate fields, include the latest row, and take per-holder unions without summing overlapping counts.
- **Cancelled does not always mean failed.** PR #14414's label triggered `secret-scan.yml` with cancel-in-progress. Recovery: inspect every same-name run and its history; replacement run `50531965313` succeeded on the same head after cancelled run `50531958041`.
- **A baseline increase needs provenance.** The new plan's credential declaration made targeted G1 fail at expected 122 versus actual 123. Recovery: verify PLACEMENT, TRUTH, and NO-SUBSTITUTE, add the reviewable comment, raise the baseline to 123, and rerun both the focused test and all 179 tests in the file.
- **Supersession must not break ruling form.** Three edited technical rows initially used a semicolon after the date and failed `technical-ruling-gate.sh`. Recovery: restore the required `Ruled by CTO agent, YYYY-MM-DD:` prefix, mark the older substance superseded in the body, and rerun the gate (19 rows passed).
- **Synthesized evidence cannot prove a provider.** Fixtures can exercise refusal and recovery selectors, but cannot prove Hetzner shutdown, detach, automount, format, or mount behavior. Recovery: require a separately approved real disposable populated-LUKS rehearsal on the exact pins with wire capture and failure injection before production; do not use the production apply as the initial proof.
- **Weight 0 is not workspace draining.** Edge weights do not terminate existing HTTP/WebSocket sessions or resolve live lease ownership. Recovery: pause new sessions, drain connections and leases with weights unchanged, prove zero-unflushed work, then change weights; restoration separately proves zero web-2-owned sessions/leases before repoint/unpause.
- **Hostname/state-only recovery can bypass safety.** Recovery: classify by fresh numeric server IDs plus live volume assignment, mount, and writer state; absent-create requires unassigned/delete-protected volume, no active writers, and coherent post-prerequisite configuration/image evidence; every destructive arm re-enters applicable Q/F/R gates.

## Operational boundary

These are planning and synthesized-rehearsal lessons only. No production mutation is authorized by this record. Every real disposable rehearsal or production command needs its own verbatim evidence bundle and separate explicit approval immediately before execution.
