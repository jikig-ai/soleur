# Session State — Immutable web-1 Replacement

Branch: `feat-one-shot-14081-web1-immutable-replacement`
Worktree: `/data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14081-web1-immutable-replacement`
Issue: `Ref #14081` (delayed qualified closure; do not auto-close)
Related: `Ref #6964`, `Ref #14409`, `Ref #14367`, `Ref #14419`, `Ref #14397`
PR: draft #14414
Last pushed head before this planning update: `e99f77feb71dcc22489c40921b0081fa6bb8dd0a`

## Current status

**DESIGN AND SYNTHESIZED REHEARSAL ONLY; PRODUCTION HOLD.** No apply, detach, destroy, replace, release, dispatch, triggering merge, disposable-cloud rehearsal, guest/action/API mutation, or recovery command has been authorized or executed by this planning work.

The controlling technical direction is Q → F(detach) → R. S and forget-based corrected B are withdrawn. The latest CTO review is HOLD for design refinement only. CPO sign-off is withheld. CLO conditional pass covers read-only design, implementation, and synthesized rehearsal only.

## Completed evidence and artifacts

- Rejected shared-root override `5dd8c2ca882b8ee7a7a0da6e4f59e7e23c3629dc` was reverted in `e99f77feb71dcc22489c40921b0081fa6bb8dd0a`; the reverted manager matches `main` and its baseline suite passed 66/66. Scoped P1 #14419 owns the complete repair.
- Read-only evidence records old web-1 `123931471`, volume `106443278`, web-2 `181190882`/`107059048`, placement group `1739811`, historical parent `74482ae721b54d04e3b4f629c430b0e5a0dfd7ae`, and historical LKG digest `sha256:7a92a7e70b2ae7b25b846ba2c058d087ccdef3ede1f4e20eaf7a9161417f2982`.
- Committed connector holders are `["web-2", "bastion"]`; identity and trailing-window health evidence are recorded in `research-insights.md`. Empty, stale, fractional-boundary, and skipped-run evidence was classified honestly rather than treated as healthy.
- External provider research and 3/3-registry community discovery are complete. No community artifact was installed.
- The plan now requires Q1 pause/freeze → Q2 connection/lease drain with weights unchanged → Q3 zero-unflushed proof before weight transition → Q4 clean unmount/cryptclose and actual guest off; F explicit attachment delete and unassigned readback; R same-volume replacement with no additional detach and `shutdown_before_deletion=false`.
- The plan distinguishes synthesized guard evidence from the required real, separately approved disposable Hetzner populated-LUKS rehearsal on the exact pins. It also requires numeric-ID/live-assignment/mount/writer recovery classification, exact non-Terraform command allowlists and phase digests, coherent post-prerequisite recovery configuration/image evidence, provisioner parity, and explicit stale-apex abort handling.

## Checks on the current uncommitted planning head

- `bun test plugins/soleur/test/preflight-discoverability-test.test.ts`: **179 pass, 0 fail**; G1 baseline is 123 with the new PLACEMENT/TRUTH/NO-SUBSTITUTE comment.
- `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-19-feat-web1-immutable-replacement-plan.md`: **pass**, 3 guard entries.
- `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch`: **pass**, 19 rows. An intermediate formatting failure caused by three semicolon ruling prefixes was corrected and rerun green.
- Frontmatter assertions: **pass** (`issue: 14081`, expected refs, no `closes`, `single-user incident`, CPO sign-off required).
- Workflow YAML parse: **123 files passed**.
- `git diff --check`: **pass**.
- Stack detection: `rails=no`, `typescript=yes`, `source=plan`.

These are planning-artifact checks only. They do not satisfy AC0–AC15, provider semantics, production readiness, or any production authorization gate.

## Errors and recovered workarounds

- The first shared-root override was rejected for separate-git-dir ambiguity, symlink/deletion containment, ownership, degradation, and inadequate tests. It was reverted rather than hardened inline; #14419 remains the only repair vehicle.
- Early Better Stack queries missed fractional-boundary rows. The evidence was re-read over the exact fractional window and per-holder unions were used without summing counts.
- Run `50468646850` was not accepted as LKG evidence because release and deploy skipped. The historical digest was independently inspected and tied to actual release/deploy runs; it is now explicitly labeled pre-prerequisite evidence, not a coherent recovery pair for the new arm.
- PR #14414's cancelled secret-scan run was classified as label-triggered supersession, not a failed scan; the replacement run succeeded on the same head.
- Several shell calls used a misspelled worktree path and failed before execution. Subsequent commands use the absolute environment path.
- A volumes query initially treated returned IDs as objects; the follow-up query addressed each volume ID separately.
- The first targeted G1 run was intentionally red at 122 versus the new genuine 123rd declaration. The baseline and provenance comment were added, then the focused and full suites passed.
- Three technical-ruling rows initially failed form validation because their dates were followed by semicolons. The prefixes were corrected to the required colon form and the gate passed on rerun.

## Open blockers and reserved decisions

- Real disposable Hetzner populated-LUKS proof on Terraform 1.10.5/hcloud 1.63.0, including wire-level effective no-automount/no-format/no-automatic-mount behavior, actual off, explicit detach/unassigned readback, same-ID reattach, attachment lag within 300 seconds, and failure injection at every boundary.
- Continuous fleet write freeze; fail-closed zero customer HTTP/WebSocket/raw-relay/exec/webhook-peer sessions and zero live lease holders before weight changes; fleet-wide zero-unflushed evidence; restoration proof of zero web-2-owned sessions/leases before repoint/unpause. Weight 0 and elapsed time alone never pass.
- Fresh numeric-ID/live volume assignment/mount/writer recovery evidence and a coherent post-prerequisite config-SHA/image-digest pair or byte-compatibility proof. Historical parent/LKG alone is insufficient.
- Complete 28-web-1/10-web-2 provisioner delivery/fresh-boot parity before serve; exact argv/readback allowlists and distinct F/R configuration-workflow-plan digests for every mutation channel.
- Tested data recovery/restore path or explicit documented risk acceptance; maintenance/communication approach; host-destruction accountability and evidence-retention review; DSAR/erasure continuity; fresh web-2 traffic/owner legal classification.
- Server type/cost/HA, any jump/tunnel-holder change and #14397 collision handling, any third LB endpoint, CPO/user-impact/GDPR review, and every exact production or cloud-mutating command remain unapproved.
- #14419's complete resolver/containment/matrix repair is not implemented. The later maximum-11-file listener/records PR remains separate and must preserve `soleur-wait-ready port 9000 webhook_bound || exit 1`, `DENIED_PORTS = (9000, 9443)`, existing TLS client transport, and `disclosed_as: "not-publicly-claimed"`.

## Next authorized work

Complete the remaining domain/SpecFlow/user-impact/plan-review panels on the pushed planning head, apply only mechanical findings, rerun targeted gates, and update draft PR #14414 with the evidence bundle. Only after plan approval may synthesized Q/F/R and recovery rehearsals run. Any real disposable rehearsal or production command requires a new verbatim command and separate explicit approval immediately before execution.
