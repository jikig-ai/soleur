---
title: "I walked each recovery row for one case, and three rows led the wrong way"
date: "2026-12-31"
category: integration-issues
module: knowledge-base/engineering/operations/runbooks/zot-registry-revert.md
problem_type: documentation_gap
component: documentation
symptoms:
  - "The not-serving row blamed web-2's own connector, which never appears in web-2's peer_sessions"
  - "The red-run row advised an import block that the deploy policy guard refuses with any acknowledgement"
  - "A reader told to look for Access's header was handed a curl call that hides headers"
root_cause: missing_validation
resolution_type: documentation_update
severity: medium
tags: [runbook, recovery-table, per-host, cloudflare-access, review-fix-rounds]
issue: 12868
pr: 15026
synced_to: ["soleur:review"]
---

# Learning: I walked each recovery row for one case, and three rows led the wrong way

## Problem

PR #15026 adds a verify step that names a `reason=` per hostname, and a runbook table with one row per reason. Earlier review
rounds had corrected the table. The next panel of eight still found three P2s in the recovery text, and none in the Terraform, the gates
or the script:

1. `not-serving` said that a connector missing from `peer_sessions` names the broken connector. web-2's own connector is counted in
   web-2's `self_sessions`, so a healthy web-2 always looked as if it had a broken one.
2. The red-run row advised adopting an existing Access app with an `import` block. The pinned provider imports it without `zone_id` and
   `domain`, so the guard this PR extends refuses that plan with any acknowledgement, and every later apply halts.
3. `unreachable` said to repair the origin or the connector. If the cause is a missing Access app, that repair puts an open hostname
   into service.

The fix commit then added a rule that depends on response headers, and linked a signed-read recipe that uses `curl -fsS`, which prints
none (#15068).

## Solution

- Each row now branches on the host where the evidence differs, and ends in a cleared cause, a PR or a CTO ruling.
- The unsafe order is written into the row: compare Access first, and stop there if it differs.
- The `import` advice is gone, with the reason it cannot work.

## Key Insight

A recovery table is code with no test. A row reads as correct when its author walks it for the case in mind. The defects sat in the
product the author did not walk: **reason × host × last answer**. Three questions found all of them:

1. **For each host the row can name, does the field it reads mean the same thing?** A field defined relative to "self" does not.
2. **Would the prescribed act pass this repo's own guards?** The PR that adds a guard is the likeliest place to prescribe what it refuses.
3. **Can the linked command print the value that the next sentence branches on?** Run it against a stand-in that returns each answer.

The verdict of a row must also say where it ends. "Check X" with no outcome for "X is fine" is a dead end at the worst moment.

## Session Errors

1. **The resume brief said #12867 was closed; it was open.** Recovery: read the issue, stopped and reported before acting.
   **Prevention:** already covered by `hr-before-asserting-github-issue-status`.
2. **A mutant did not land and its run read as a pass.** A `sed` pattern missed, and the suite stayed green. Recovery: the harness
   compared the file before and after, so the row printed `same`. **Prevention:** keep the landed check in every mutation loop; an exact
   replace that asserts the match count is better than `sed`.
3. **Two suites hit my time limit on a loaded machine (load above 100 on 16 cores).** Recovery: reran them alone in the background with a
   longer limit. **Prevention:** read the load first; a timeout is "no result", never a pass or a failure.
4. **I wrote five P3 fixes after the review cap, where the rule says to file them.** Recovery: saved the patch, restored the files, filed
   #15068. **Prevention:** read the rest of the `capped` paragraph in `risk-tier-and-fix-rounds.md` before the first edit after the
   verification seat.
5. **CI did not start on a pushed head because `main` had moved and the PR conflicted.** Seven checks
   were listed instead of about forty, none of them red. Recovery: compared the number of checks with the previous head, then merged `main`. **Prevention:** after a push, read
   `mergeable` before reading the checks; `ci-head-verdict.sh` already reports `reason=conflicting`.
6. **Hooks refused four commands** (a script piped to a shell, a PR read with unpushed commits, an issue without a milestone, a process
   search by full command line). Recovery: followed each hook's text. **Prevention:** all four are hook-enforced already.
