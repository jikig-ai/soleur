---
title: A precondition that lives in a comment does not gate a dispatch
date: 2026-12-04
category: workflow-issues
module: inngest dedicated host, encryption-posture ledger
tags: [inngest, ledger, hop-1, dispatch-gate, resume-brief, watchdog]
issues: ["#12742", "#13203", "#13517", "#13534", "#13535"]
pr: 13544
---

# Learning: a precondition that lives in a comment does not gate a dispatch

## Problem

Two comments on #13203 required a hop-1 certificate-failure re-take and a CLO read before **any** dispatch that could boot Inngest v1.53.0. At 04:29:47Z on 2026-12-04, `inngest-host-replace` (run 47266976435) booted v1.53.0 anyway, with a valid typed confirm. Nothing in the dispatch path reads comments.

Three things followed.

- **The server sat in `activating` for 3.5 hours.** The flag was `done`, inherited by the new host generation, so the server waited for an approved `cutover-inngest.yml op=resume`. That `op=resume` was dispatched at 04:36Z and approved at 08:09Z. In the meantime six release deploys (web-v0.419.10 to web-v0.420.0) were refused at the `inngest_link` self-gate; v0.419.11 and v0.420.0 later deployed on re-run.
- **The watchdog called the state "UNEXPLAINED"**, although the runbook documents it (#13534; the page was #13517).
- **Ledger row 6 overclaimed.** It read `cert_verification: on` from the PR #13479 merge (05:51:57Z) for a build nobody had measured, until the re-take ended at 08:29:57Z.

The resume brief for the next session still treated the flip as future work and the cutover run as unapproved. Both were stale.

## Solution

- Re-took hop 1 on the pinned v1.53.0 tarball, using the method of #12742 comment 7317031018 with only the `PIN` line and its comment line changed. In all six failure arms, 0 requests arrived (comment 7406037537). The CLO read accepted it (comment 7406150498).
- Read the post-replace state:
  - Hetzner server type `cpx22` x86.
  - The probe row's `sdk_app_url` reads only the public URL, `!ok`.
  - 0 `Rejected origin` rows for the private origin on the v0.420.0 web-1 container (started 09:20:27Z), with a positive control on the same container; the earlier v0.419.11 container (09:04Z) was not read on its own.
  - A names-only Doppler listing at 09:51:22Z shows no `SSL_CERT_*` name (#12742 comment 7407921261).
  - The CLO ruled the same evidence-not-control conclusion holds for the step-call leg, whose calls carry payloads (#12742 comment 7408001826).
- Edited row 6 to name **both** builds with their intervals plus an ordering sentence, without swapping one for the other.
- Filed #13535: a dispatch preflight that refuses a CLI pin outside row 6's `verified for Inngest vX.Y.Z` scope.

## Key Insight

A precondition is enforced only where the actor's path reads it. "Before any dispatch that can boot X" is a rule about a **workflow**, so it belongs in that workflow's preflight, keyed on the same string the ledger guard already parses (`hop1ScopeViolations`). In an issue comment it is a wish. Note the guard parses only the first `verified for Inngest vX.Y.Z` sentence, so the row names one current build there and keeps older builds as history.

Two corollaries from the same session:

- **Measure the window from when the claim existed.** An evidence gap starts when a claim first appears, not when the system state changed. Row 6 read `off` until the #13479 merge, so the overclaim window was 2 h 38 min, not the four hours since the replace.
- **Read the live state behind every item a resume brief names before acting on it.** Here that meant the run's approvals, the host's probe row and the epic's latest comments. The brief is a snapshot, and both facts it gave as current had already moved.

## Session Errors

1. **The resume brief's state was stale.** It treated the v1.53.0 flip as not started and run 47267770064 as unapproved. Both had happened. Recovery: read the run approvals and Better Stack before acting. **Prevention:** on any resume, read the live state of each run, host and flag the brief names before planning.
2. **`gh run view --json actor` is not a supported field.** Recovery: `gh api repos/.../actions/runs/<id> --jq .actor.login`. **Prevention:** one-off. Use `gh api` for actor and approval fields.
3. **Issue filing was refused three times by the filing gate.** The refusals were: no milestone or filing exit; a `$VARIABLE` in `--body-file`; then the user-impact exit used for a machinery finding. The first refusal also meant the heredoc never wrote the body file. Recovery: wrote the body with the Write tool, passed a literal path, used `--label meta/machinery`. **Prevention:** for a finding about a watchdog, guard or probe, write the body file first, pass its literal path, and use `meta/machinery` plus `--milestone`.
4. **A backgrounded poll loop was refused.** Recovery: Monitor. **Prevention:** already hook-enforced (`hr-monitor-not-run-in-background-for-polling`).
5. **A second Monitor was armed on the same target.** Recovery: stopped the older one. **Prevention:** already hook-warned (monitor-supersede).
6. **An unmeasured causal claim appeared in the hop-1 evidence comment.** It said "v1.53.0 retries a failed poll more slowly"; the CLO read refuted it from the run's own arms. **Prevention:** when a count differs from the baseline, state the difference and its scope. Never name a cause the run did not measure (`2026-08-06-i-shipped-two-unmeasured-causal-claims-inside-the-lint-that-forbids-them.md`).
7. **The CLO prompt framed the overclaim window as "about four hours".** That figure counted from the replace, not from when the row claimed `on`. **Prevention:** anchor an evidence-gap window on the merge time of the claiming change (see Key Insight).
8. **The first `Rejected origin` read was taken about 2 minutes after the container start.** Recovery: re-read through 09:33:59Z, about 13 minutes. **Prevention:** take a post-restart absence read only after at least 10 minutes, as the 2026-12-03 baseline did.
9. **The ledger edit added a web-1 private-IP literal and tripped the `web-hosts-generic.test.sh` ratchet** (318 > 317). Recovery: reworded to refer to "the errored private app row's origin". **Prevention:** run `web-hosts-generic.test.sh` and `lint-encryption-posture.py` after any ledger edit; both read the ledger.
10. **A stray `git stash list` was included in a command and was refused.** **Prevention:** one-off; the hook already enforces `hr-never-git-stash-in-worktrees`.
11. **The first draft of row 6 cited two reads (the post-restart `Rejected origin` read and a names-only Doppler read) to a comment that said "Not taken yet".** Four review seats caught it. Recovery: re-took both reads, posted them as #12742 comment 7407921261, and cited that. **Prevention:** post every read a ledger sentence cites as an issue comment before writing the sentence, and cite that comment's id; a read that exists only in a session transcript is not evidence.

## Tags

category: workflow-issues
module: inngest dedicated host, encryption-posture ledger
