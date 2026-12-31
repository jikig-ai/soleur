---
title: Merge-only approval
issue: 14893
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-28-feat-merge-only-approval-plan.md
status: draft
---

# Tasks: Merge-only approval

The plan holds the detail, the file lists and the guard rows; this list holds the order. One pull request for each of Phases 1 to 8, each
from a fresh main with `Ref #14893`. **Phases 0 and 1 may start now. The rest waited for #12668, which is closed (2026-12-31).**

**At the start of every phase:** run the plan's "Before each phase" check, then write the failing tests first.
**At the end of every phase:** guard rows red and "must pass" rows green, type check, both flags off changes nothing (Phase 1 has no
flag), changelog line and `no-auto-ship` label as the plan says, and the CLO has read the pull request.

## Phase 0: Measure and record (no product code)

- [x] 0.0 Get the Owner's go-ahead for throwaway repositories, one of them public (given on 2026-12-29; ask again before deleting them)
- [ ] 0.1 Merge state with a failing commit status and with a required review
- [ ] 0.2 Merge queue, branch rules, bypass and auto-merge setting, read with the customer App; fill in both decision tables
- [ ] 0.3 Workflow changes: push, merge, and a branch that merged them
- [ ] 0.4 Push protection against an App push with a made-up secret
- [ ] 0.5 Write the new ADR as `proposed`, with the measurements (last)
- [ ] 0.6 Can a workflow merge, push or start another one under the partner's GitHub rules? Can the customer App read the default permission?

## Phase 1: Broker refusals (merged 2026-12-30: #14940, ef3b7823cf)

- [x] 1.1 Check whether #14908 is merged; base the work on it if it is
- [x] 1.2 Carry the default branch across the admission handshake
- [x] 1.3 Refuse the default branch, `main`, `master`, refs outside `refs/heads/`, deletes, several updates and push options (Guard 4 rows 1 to 5 and 7)
- [x] 1.4 Closed reasons; only `default-branch-unknown` emails; alert files and their test
- [x] 1.5 Tell the broker session (#11637) when it is merged

## Phase 2: Pull request tool (flag `merge-tool`, off)

- [ ] 2.1 Flag `merge-tool`, off everywhere
- [ ] 2.2 Optional `scope` on the token helpers; class `http_422`
- [ ] 2.3 Web pull request builder with a grant check; wrong base refused before a card
- [ ] 2.4 No branch name in logs or Sentry: scrubbed calls and breadcrumbs
- [ ] 2.5 Registration with its outcome line, prompt and census tests

## Phase 3: Merge tool and card (flag `merge-tool`, off)

- [ ] 3.0 Load skill soleur:ai-elements; get the current card texts from the copywriter and the CLO
- [ ] 3.1 Migration for the tool name, version and card hash: rule dropped by name, guard trigger, `decide_approval`, verify file 189; card and page send the hash
- [ ] 3.2 Read of the merge state and the GitHub rules (Guard 3)
- [ ] 3.3 Merge call, message written by the server, approval line, one re-read, no second merge
- [ ] 3.4 `github_merge_pull_request` through all seven ADR-309 steps
- [ ] 3.5 Card and messages (frames 01 and 02)
- [ ] 3.6 Census of GitHub write sites
- [ ] 3.7 ADR-309 tool list, C4 text, Article 30 amendment, CLO ruling on C3 as a file

## Phase 4: Event record

- [ ] 4.1 Migration for `agent_publish_event` and its functions, by the plan's "Rules for the functions and migrations"
- [ ] 4.2 Settle function and expiry-job step for merges
- [ ] 4.3 Retention, export, erasure and isolation tests
- [ ] 4.4 Merge tool writes its event; no event, no merge
- [ ] 4.5 `publish_sweep` line, five alerts with their tests, probe script and runbook
- [ ] 4.6 Article 30 entry, compliance row, encryption ledger, CLO review file, C4 store

## Phase 5: Scanner and CI check (nothing calls them)

- [ ] 5.1 gitleaks in the image, verified; CI job that runs the scanner tests in the built image
- [ ] 5.2 Base and object list
- [ ] 5.3 Prepare, run, judge, compare with the old version (Guard 2)
- [ ] 5.4 Rule file without the global allowlist, key rule without the END line, comparison with `.gitleaks.toml`, one made-up secret per promised format
- [ ] 5.5 Workflow check with its three classes (Guard 5)
- [ ] 5.6 Replay over at least 300 merges; sort the values; commit the note with counts only

## Phase 6: Setting and Stop (flag `uncarded-push`, off, hidden)

- [ ] 6.1 Flag `uncarded-push`, off everywhere
- [ ] 6.2 Migration for the setting and the branch rows (lock, unique indexes, stop without a branch); export, erasure and retention
- [ ] 6.3 Setting page with the Phase 7 name and text, and the merge-card check; one member only
- [ ] 6.4 Stop for the conversation: route and bar (frame 05)
- [ ] 6.5 Diagram tool off while the setting is on

## Phase 7: The real order, still with a card

- [ ] 7.0 Load skill soleur:ai-elements; get the current card texts from the copywriter and the CLO
- [ ] 7.1 Migrations 220 (conversation line, publishing approval, authorize) and 221 (validate the rule on `messages` alone)
- [ ] 7.2 Server-named branches, one GitHub read, ancestry, lease
- [ ] 7.3 Decision, notes, `origin` values and the restart table
- [ ] 7.4 Authorize, scoped token, push, settle; expiry-job steps for pushes and pull requests (Guard 1)
- [ ] 7.5 Publishing card, conversation line, "push stopped" message
- [ ] 7.6 Block read by every handler, open branches looked up for the whole workspace; broker refusals for the open branch and while paused (Guard 4 row 6)
- [ ] 7.7 Integration test in the built image, with a process killed after the push
- [ ] 7.8 ADR-309 grant contract and addendum (f), ADR-360 to `adopting`, encryption ledger date, Article 30 amendment, C4 text
- [ ] 7.9 Before the live test: every item in its row of "Before turning it on", with the Owner's go for the broker switch
- [ ] 7.10 Live test, recorded

## Phase 8: Without a card

- [ ] 8.1 The gate skips the card for a clean, authorized push under setting text 2; under text 1 the checks and the card stay
- [ ] 8.2 Second confirmation (text 2); confirming ends every open "Allow pushes" approval; `PUSH_DISCLOSURE` becomes conditional
- [ ] 8.3 ADR and C4 changes that become true now
- [ ] 8.4 Security review of this change alone
- [ ] 8.5 Open the two trackers: the trial, and enabling customers
