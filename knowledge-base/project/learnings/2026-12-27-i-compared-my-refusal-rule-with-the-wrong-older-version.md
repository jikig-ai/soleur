---
title: "I compared a rewritten refusal rule with one older version, and the other one held the regression"
date: 2026-12-27
category: security-issues
module: credential-broker
tags: [refusal-rule, normalisation, differential-test, baseline, stacked-pr, review-evidence]
related_issues: [11637, 13871, 13618, 13946, 14127]
related_prs: [14745, 14747]
---

# Learning: I compared a rewritten refusal rule with the wrong older version

## Problem

`neverForwards` in the credential broker's classifier refuses git push and Git LFS addresses, also in odd spellings
(an escaped blank, `;`, `?`, `#`, a control character). Two rewrites of its path reading each let something through:

1. The first cut each path segment at the first such mark. For `/a/b/c%3Bx.git/git-receive-pack` the cut removed `.git`, and the
   rule needs `.git` to match. An address refused before would have been forwarded. The CTO found it in the ruling.
2. The second read the path twice, plain and cut, and refused when either matched. With one mark that holds. With a mark in the
   `.git` segment and another in a later one (`...c%3Bx.git/git-receive-pack%20`), neither reading matches. The last reviewer
   found it.

No request got a token in either case: a forward goes without a credential.

## Solution

- The path is read plain and cut, and either match refuses. The gap with two marks is recorded on #13946 as a condition before the
  flag goes on, with a fix the reviewer ran: a cut segment keeps its `.git`.
- The other half of the work, landing on an open pull request (#14747), went through a trial branch: merge its head there, let
  the reviewers read the trial, then replay the same commits on the real branch after it merged and compare the trees.

## Key Insight

- **A rewritten rule has more than one "before".** I compared a million generated requests with the version from before the second
  review and reported "the new code only refuses more". True for that version. The commit right before mine refused addresses
  that mine forwards, and I had not compared with it. Compare with each version that stood in between, the direct parent
  first, and read the direction refused -> allowed on its own.
- **A normaliser can remove the thing the rule looks for.** When a rule matches on a marker (`.git`), the cut must keep the marker.
  "Try both readings" covers one defect at a time; the inputs that break it carry two.
- **Generate combinations, not single mutations.** One mark per address, in every position, stayed green. Two marks found the gap.
- **Replaying reviewed commits is checkable.** `git diff <trial head> HEAD` must list exactly the files of main's other commits.
  Then the reviewers' reading holds for the branch, and the evidence comment can say so.

## Session Errors

1. **The lenient-only rewrite could turn a refusal into a forward.** Recovery: two readings, with tests. **Prevention:** compare
   refused -> allowed against the direct parent before asking for a ruling (added to the review skill's fix-round rules).
2. **"Only refuses more" was measured against one of two earlier versions.** Recovery: the last reviewer compared three versions.
   **Prevention:** the same rule; name the compared commits in the claim.
3. **A mutation (dropping the regex flag `s`) stayed green.** Recovery: one row with an escaped line separator. **Prevention:** run
   one mutation per flag of a regex, not only per branch.
4. **`emit-review-trailer.sh` skipped on a detached HEAD.** Recovery: a named local branch. **Prevention:** create trial worktrees
   with a branch name.
5. **A hook refused three ordinary commands as if they queued a merge while commits were unpushed.** Recovery: scan and push first.
   **Prevention:** tracked in #14127.
6. **The filing gate refused an issue for a fix of a few lines.** Recovery: the points went into the comment on #13946.
   **Prevention:** none needed; the gate did its job.
7. **A message to an agent, sent together with other tool calls, got no permission verdict.** Recovery: sent alone. **Prevention:**
   send agent messages in a call of their own.
8. **A `comm` over an unsorted list printed a warning and an unreliable overlap.** Recovery: compared sorted lists later. **Prevention:**
   sort the joined list, not its parts.
9. **My conflict resolution left two rows of a Markdown table below three other sections.** The deck test reads rows anywhere in the
   file, and 32 reviewer reads passed over them; the Markdown lint found it. Recovery: rows moved into the table. **Prevention:**
   run `bash scripts/markdown-lint.sh --repo-sweep` (a few seconds) on a trial merge before reviewers read it.
10. **`PGOPTIONS="-c default_transaction_read_only=on"` did nothing through the Supabase pooler** (`transaction_read_only` read
    `off`). Only `SELECT`s ran. Recovery: `BEGIN TRANSACTION READ ONLY`, which read `on`. **Prevention:** use the explicit
    transaction and print the setting. `apps/web-platform/scripts/email-route-status.sh` relies on the same variable.

## Tags

category: security-issues
module: credential-broker
