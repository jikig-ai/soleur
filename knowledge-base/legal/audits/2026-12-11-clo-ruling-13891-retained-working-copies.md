---
title: "CLO ruling — PR #13975 (#13891): working copies retained at redeploy behind a backup-pending marker"
type: clo-ruling
date: 2026-12-11
issue: 13891
pr: 13975
attestation-authority: clo
status: "BLOCKED until M1 to M4 land in PR #13975; DISCHARGED on landing with no further CLO review, provided the text that lands matches the drafted wording (CLO-agent-ruled, Soleur-as-tenant-zero v1)"
signed_off_at: 2026-12-11
signed_off_by: "CLO agent (attestation authority for the Soleur-as-tenant-zero v1 posture; operator retains an optional veto)"
class: "operator (legal-risk)"
in_pr_conditions:
  - "M1 — Narrow the retention to the marked workspaces (a legal requirement, whatever the CTO rules). In a generation with markers, the reap keeps only `<gen>/worktrees/<workspaceId>` and `<gen>/worktrees/.soleur-markers/<workspaceId>` for each workspace that has a `backup-pending-*` marker, and in the same pass deletes everything else in the generation: all of `<gen>/claude`, every other workspace's working copy and marker directory, and every `.dsar-export-*` copy. Built as a list of what to keep, not a list of what to delete. Keeping the whole generation is allowed only on `probe_failed`, as a fail-closed fallback, and must then emit at `error` level. Harness tests: a retained generation contains no `claude` directory; it contains no unmarked workspace and no `.dsar-export-*`; the marked workspace and its marker directory survive. If the CTO's ruling keeps `<gen>/claude` or any unmarked working copy, this ruling stays BLOCKED."
  - "M2 — Make erasure reach retained copies. When a workspace is erased (account deletion with no remaining members, or whole-workspace deletion, on any host), its retained copy on that host is deleted no later than the next redeploy reap. The CTO chooses the mechanism (suggested: a tombstone written under the current `WORKTREE_ROOT` wherever `WORKTREE_ROOT/<id>` is reaped, honoured by the reap in every generation whether or not the workspace carries a marker, and deleted with the generation). Harness-tested. Cited in the register by function name, never by line number."
  - "M3 — Add a review bound. A retained generation older than 30 days, measured from its name's timestamp, emits `generation_retained_backup_pending` at `error` level even when fewer than 3 generations are retained. Art. 5(1)(e) does not require a fixed limit while the user's own unsaved work is retained for them, but it does require a defined end condition, and 'until the operator deletes it' is not one."
  - "M4 — Amend the register in place and the 10 published sentences. The PR's 2026-12-11 PA-2 amendment is rewritten in place (no Superseded markers) with the drafted replacements (1) to (3); the drafted public paragraph is inserted after each of the 10 occurrences of '...deleting them does not overwrite freed disk blocks on that encrypted volume.' (Privacy Policy Sections 5.7 and 11, Data Protection Disclosure Sections 4.2 and 6.4, GDPR Policy Section 2.2; canonical and mirror byte-identical), each with a Last Updated note; `apps/web-platform/lib/legal/legal-doc-shas.ts` re-pinned; then `scripts/lint-legal-mirror-drift-baseline.sh --base origin/main`, `apps/web-platform/scripts/check-tc-document-sha.sh` and the `legal-doc-consistency` test run."
follow_ups:
  - "F1 — The data export. A retained copy is not in the self-serve export; in the meantime it is provided on request, as M4's public wording promises. Trigger, whichever comes first: #13997 merges, the first Art. 15 request from a member of a workspace with a retained copy, or the first arms-length user."
  - "F2 — Flag for the CTO, not a legal blocker. An indeterminate membership check (`authorizeGitDataAccess`) writes no marker, so the next deploy deletes the only copy. If that ever happens to a real user's unsaved work, it is a loss-of-availability event to record in `breach-register.md`. The three-state check is recommended."
  - "F3 — Removed-member markers that stay on other hosts remain #13992, unchanged."
semver: "No TC_VERSION bump: the edited documents are the Privacy Policy, Data Protection Disclosure and GDPR Policy, pinned drift-only in `legal-doc-shas.ts`; the Terms and Conditions are not touched."
brand_survival_threshold: single-user incident
---

# CLO ruling — working copies retained at redeploy (PR #13975, #13891)

Ruled by the CLO agent on 2026-12-11 under class `operator (legal-risk)`, on CTO ruling D1 of the PR #13975 review (a worktree generation that holds any `backup-pending` marker is not reaped at redeploy) and its refinement R4. Output is draft material, not legal advice. The ruling is also recorded as row L3 of `knowledge-base/project/specs/archive/20261213-154454-feat-one-shot-keyward-b3-git-data-unavailable-13891/decision-challenges.md`.

## Holding

Keeping one workspace's unsaved work through a redeploy is lawful: it is within PA-2's existing purpose, and deleting it would be accidental loss of personal data. But D1 as written kept much more than that work, beyond what any erasure path can reach, and made published sentences false on merge. **BLOCKED until M1 to M4 land in PR #13975. When they do, the ruling is DISCHARGED with no further CLO review, provided the text that lands matches the drafted wording.**

## What was verified in the code

- **Where retained data sits.** The reap helper `reap_worktrees_generations` (except mode, `apps/web-platform/infra/ci-deploy.sh`) works on `/mnt/data/worktrees`. It refuses to run unless that mount's source is `/dev/mapper/workspaces`, the LUKS volume, so the "encrypted volume" claim holds.
- **What a retained generation holds.** The reap kept the whole generation directory, which is bind-mounted as both `<gen>/worktrees` (every user's working copy, the markers, and any `.dsar-export-*` temporary copies) and `<gen>/claude` (every user's session transcripts). A retained generation was therefore a full copy of everyone's PA-2 conversation-resume records, not only their working copies.
- **Erasure did not reach it.** Account deletion (`deleteAccount` calling `removeUserGitDataMarkers` and `reapWorkspaceTenantArtifacts`), `reapWorkspace`, the orphan sweep and the self-serve export all resolve paths under the mounted `WORKTREE_ROOT` only.
- **Published sentences that became false on merge.** "The application deletes each server's working copies and conversation-resume records when it is redeployed" appears 10 times: Privacy Policy Sections 5.7 and 11, Data Protection Disclosure Sections 4.2 and 6.4, and GDPR Policy Section 2.2, canonical and mirror. Privacy Policy Section 4.16 (account deletion deletes working copies on every server) was also broken by D1 as written.
- **The PR's own PA-2 amendment was wrong in three places.** "Data safety does not depend on the markers" is false since D1 (the marker decides whether the only copy survives a redeploy); its residual sentence described only markers in a retained generation, not the working copies and transcripts around them; and its re-open trigger "anything other than the card or the directive reads it" was already met, because the reap reads the markers.

## Conditions and follow-ups

M1 to M4 (merge-blocking) and F1 to F3 (follow-ups with triggers) are stated in full in the frontmatter `in_pr_conditions` and `follow_ups`.

## Drafted wording (applied verbatim under M4)

- **Register** (`knowledge-base/legal/article-30-register.md`, the 2026-12-11 PA-2 amendment): replacement (1) for the "Data safety does not depend on the markers" sentence; replacement (2), the "Retained working copies" passage with its (b), (c) and (f) limbs, "Not covered" and "Qualifies (does not supersede)" clauses, citing the erasure mechanism by function name; replacement (3), the widened re-open triggers (the redeploy reap as a reader; the reap keeping more than the marked workspaces' working copies and marker directories other than on `probe_failed`; a retained copy mounted into or read by any running container; #13997 landing; #13992 closing without a cross-host cure).
- **Public notices**: one paragraph after each of the 10 sentences, stating the exception from December 11, 2026, its end conditions (saved to the repository store, deleted by us, or at the latest the first redeploy after the workspace or the account that alone owns it is deleted), the 30-day review, that conversation-resume records are not kept under it, and that a data export does not include such a copy but it is provided on request at `legal@jikigai.com`. Each document carries a Last Updated note naming its own affected sections: no new purpose, sub-processor, recipient, location or international transfer.

## Re-evaluation triggers

The register's PA-2 re-open triggers (replacement (3)), plus the F1 trigger. Any change to the reap's keep-list beyond the marked workspaces' working copies and marker directories, outside `probe_failed`, re-opens this ruling.
