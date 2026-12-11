---
title: A docs PR asserted what a suite covers, and how small a later PR is, without reading the suite's assertions
date: 2026-12-11
category: workflow-issues
module: knowledge-base/engineering/architecture (ADR-327), apps/web-platform/infra/web-hosts-generic.test.sh
tags: [review, adr-327, "#12867", docs, premise-validation, amendment-wording, parity-test]
issue: "#12867"
---

# Learning: a claim about what a suite covers is a measurement

## Problem

The docs-only branch `feat-12867-ci-key-target` recorded the CTO ruling that no separate "CI key target" dialer
PR exists. It made three claims nobody had measured:

1. The plan said "J-b2 stays a one-line flip" (`jump_holder = "bastion"`).
2. A comment posted on #12871 said `web-hosts-generic.test.sh` "covers only the plural `WEB_HOST_PRIVATE_IPS`".
3. The ADR-327 amendment said the "CI dial change" condition "binds J-b2". That condition's exception reads "in
   place of the jump drain, its own revert PR". J-b2 is the jump PR, so the amendment could be read as swapping
   J-b2's full drain conditions for the weaker revert-PR rule.

Claims 1 and 2 were false. The suite also pins the three singular `WEB_HOST_PRIVATE_IP` workflow literals to
`local.jump_ip` ("the bastion PR must split the roles"), so flipping the holder alone turns it red. Claim 3 was
an ambiguity that four of five review seats flagged independently.

## Solution

- ADR-327: a dated amendment ("Amended 2026-12-10 (#12867, ruled by CTO agent)") says J-b2 carries the condition
  "in addition to the jump PR's own: its revert PR is its jump drain PR, which keeps every drain requirement". It
  uses "CI's first SSH hop" (true of the code today: the bridge derives `Host jump` from `jump_holder`) in place of
  "key target", whose authorization does not move. The destination inventory is replaced with a pointer to #12871.
- Plan: J-b2 is the flip plus a re-pin of the singular-literal parity check to web-1's address. `CUTOVER_HOSTS` is
  a deploy-webhook list, not an SSH destination.
- Corrections posted: #12871 issuecomment-7629183986 (the destination list) and #12867 issuecomment-7629185505
  (J-b2 must re-pin the check).

## Key Insight

"Suite X covers only Y" and "the later PR is a one-line change" are claims about a FILE's assertions. Grep the
suite for the value the later PR changes (here `WEB_HOST_PRIVATE_IP`, `jump_ip`) before writing either, and before
posting either to an issue, where a correction costs another comment.

When an amendment applies a condition to the very PR that the condition's exception is written against, say
"in addition to" explicitly. Otherwise the exception reads as a substitution and narrows that PR's gate.

## Session Errors

1. **Scratchpad directory missing, so a merge log redirect failed (MERGE_RC=1, no MERGE_HEAD).** Recovery: `mkdir -p`
   and re-run. **Prevention:** `mkdir -p "$SCRATCH"` in the same command as any redirect into it.
2. **`git rev-parse --short HEAD origin/<branch>` (and `... HEAD FETCH_HEAD`) exited 128, "Needed a single
   revision", twice.** `--short` implies `--verify`, which takes one revision. Recovery: `git ls-remote origin
   refs/heads/<branch>` against `git rev-parse HEAD`. **Prevention:** one `rev-parse --short` per ref; verify a
   push with `git ls-remote`.
3. **`emit-review-trailer.sh --risk-tier 'none (docs-only)'` refused (rc 2).** Recovery: `--risk-tier none`.
   **Prevention:** pass the enum literal only (`none` | `single-user incident` | `aggregate pattern`).
4. **The plan premise "J-b2 stays a one-line flip" and a posted #12871 claim ("covers only the plural") were
   false.** Recovery: corrected the plan; posted corrections on #12871 and #12867. **Prevention:** plan
   sharp-edge bullet (routed in this PR): grep the suite for the changed value before asserting its scope or a
   later PR's size.
5. **The ADR amendment could be read as narrowing J-b's drain gate.** Recovery: "in addition to" wording.
   **Prevention:** Key Insight above. When an amendment extends a condition to the PR its exception names, state
   the conjunction.
6. **The plan prescribed `bun test` for vitest suites.** Recovery: `npx vitest run`. **Prevention:** already in
   the review skill (`bun test` under apps/web-platform finds 0 files); read the file's imports before naming a
   runner.
7. **markdownlint MD032 in the plan (no blank line before the threshold list item).** Recovery: blank line.
   **Prevention:** run `markdownlint-cli2` on new plan files before the first commit.
8. **The plan's test acceptance box and task 2.1 disagreed (one ticked, one not).** Recovery: split the box into
   local (passed) and CI (pending). **Prevention:** tick a test box only for suites that ran; name the deferred
   ones on their own line.
9. **The shell cwd reset to the main checkout after a `cd` into `~/.claude`.** Recovery: re-`cd` into the
   worktree. **Prevention:** use absolute paths, not `cd`, for reads outside the worktree.
10. **The git-history seat wrote a stray `/data/tmp/server.tf` via a mis-counted relative path (it removed the
   file itself).** **Prevention:** seat briefs say "read pinned content with `git show <sha>:<path>`; write only
   under the scratchpad".
11. **The quality seat could not run `c4-model-freshness.test.sh`: the seat prefix sets HOME to
   `/dev/null/soleur-seat`, so `npx likec4` fails with ENOTDIR.** Recovery: the lead had already run it (pass).
   **Prevention:** the lead runs npx-based suites; seat briefs list only suites with no npm cache need.
12. **Session start skipped (`.mcp.json` dirty in the main checkout, differs from HEAD).** Pre-existing local
   state; left untouched. **Prevention:** none needed; the gate reported it.
13. **The plan's ruling letters run A, B, D; ruling C could not be recovered from the transcripts.** Recovery:
   a note that the plan records only the rulings it applies. **Prevention:** when quoting a lettered reply, copy
   every letter or renumber at write time.

## Tags

category: workflow-issues
module: ADR-327, web-hosts-generic.test.sh
