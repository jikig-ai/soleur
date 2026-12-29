---
title: "My fix commits reopened the defect class in their own parsers, verdicts and resume lines"
date: 2026-12-11
category: logic-errors
module: review / fix-round-cap.sh (ADR-267 escalation cap)
tags: [fix-round, git-log-parsing, trailers, receipts, resume-line, off-by-one, review-cost]
issue: 13922
pr: 13935
---

# Learning: my fix commits reopened the defect class in their own parsers, verdicts and resume lines

## Problem

PR #13935 added `fix-round-cap.sh`, which counts escalated review panels from commit trailers and decides whether
another fix gets a full class panel or ONE verification seat. Fix round 1 (5 targeted seats) and round 2 (5 seats)
each found defects that the previous fix commit had introduced:

1. **A record splitter over `git log` text is forgeable from the commit subject.** The count ran
   `git log --format='%x1e%h%x09%s%n%(trailers…)'` and split on 0x1E and tab in awk. Git stores both bytes in a
   subject verbatim, so a commit message could open a fake record naming any "sha". It double-counted a real
   attestation and reached `git diff-tree "${sha}^1" "$sha"` as `--output=<path>`, which creates or empties a
   file (P1, reproduced in a sandbox).
2. **A verdict read before the round's own attestation exists counts only the earlier rounds.** The halt
   "`post_cap=2` or more and the round still finds a P1" fired at the THIRD post-cap round, not the second
   (ruling F6).
3. **The remedy line contained the token its consumer greps for.** The `resume:` line told the agent to "delete the
   three budget-capped lines above" — only two sat above it, and the line itself contains `budget-capped`, so
   one-shot's `grep -q budget-capped` re-halted the resumed run.

## Solution

- Commit ids come only from `git rev-list --first-parent <mb>..HEAD`, validated as 40- or 64-hex (a non-hex line is
  `unknown git-error`); subject and trailers are read per commit with `git log -1 … "$sha" --`; merges never count;
  a seated value needs `ran <= expected` and nothing after `agents` but `(missing: …)`.
- Every `git log` and `git diff-tree` call that takes a sha ends with `--` (the `rev-parse --verify` calls resolve a revision and need none). Measured: with a file named after the sha in the cwd,
  `git log -1 --end-of-options <sha>` and `git diff-tree <a> <b>` both exit 128 ("both revision and filename");
  the trailing `--` form exits 0. `--end-of-options` only stops option parsing; it does not resolve the
  revision-vs-path ambiguity.
- The halt reads `post_cap=1 or more` on a `capped` line ("this is at least the second post-cap round") and writes
  `post_cap=<m+1>`; an `escalate` line never halts on it.
- The resume line is three numbered steps that never carry the halt token, pinned by a test that asserts the
  template `not.toContain("budget-capped")`.
- Rows 16–20 in `fix-round-cap.test.sh` red on the pre-fix script (forged record, `--output=` sha, `-s ours`
  merge, unbounded values, empty range, same-named file).

## Key Insight

A fix commit's NEW receipts are a fresh attack and correctness surface, and they fail in the same three shapes every
time: (a) a parser that trusts bytes a user controls (subject text) for a field it should take from the tool
(`rev-list`), (b) a count read at a moment that excludes the event being counted (pre-round verdict), and (c) a
remedy line whose own text satisfies the condition it is meant to clear. Before pushing a fix that adds a verdict,
a marker or a remedy line, ask of each: where does each field come from, WHEN is it read relative to what it
counts, and does its own text match the consumer's predicate?

Cost discipline: the verification seat found one more P2 (the resume line's `<cap+1>` does not lift a cap the count
already exceeds). That case lies inside the already-stated stacked-branch residual, and any fix after the
verification pass escalates to a full 11-seat class panel, so it was recorded on the residual's tracking issue
(#13951) instead of fixed — the cheapest path the procedure allows.

## Session Errors

1. **Plan SKILL.md over its body budget (120,130 / 120,000 bytes).** Recovery: shortened the added clause. Prevention: run `lint-skill-body-budget.py --base <merge-base>` before committing a SKILL.md append (already in compound's route step).
2. **Local affected gate UNRESOLVED twice under load (186 unaccounted, timeouts, SIGTERM kills).** Recovery: ran each changed suite standalone; timed the slow row (P4f) against main's copy (2.2 s vs 2.1 s). Prevention: treat an UNRESOLVED gate as unmeasured, never as pass or fail; time a suspect row against `git show origin/main:<file>` before blaming the diff.
3. **`lint-shell-trace-credential-refusal` red: new `FIX_PANEL_KEY` not in the xtrace refusal.** Recovery: ddc5a26618. Prevention: run the lint with `--changed --base origin/main` after adding any `*_KEY=` assignment to an emitter (the lint is that refusal's test).
4. **Hook blocked `git commit` in the same command that created its directory or changed the plugin root (twice).** Recovery: split path creation and commit into separate Bash calls. Prevention: hook-enforced already; create scratch repos in one call, commit in the next.
5. **`seat-liveness.sh decide` reported every seat as crash.** Recovery: `sweep` each seat with `--exited true --exit-code 0 --stop-class completed --floor-passed true` before `decide`. Prevention: sweep with the completion flags as soon as each seat's notification arrives.
6. **Mutation-test command blocked by the unpushed-commits hook.** Recovery: ran the prepush secret scan and pushed, then mutated. Prevention: push the fix commit before a mutation battery that the hook reads as a merge-adjacent command.
7. **Pre-fix SUT harness failed: `test-helpers.sh` sources `lib/git-fixture-env.sh`.** Recovery: copied `plugins/soleur/test/lib/` into the scratch tree. Prevention: copy the whole `test/` helper dir when replaying a suite against an old SUT.
8. **Row 14 expected `shas=` oldest-first; `rev-list` (like `git log`) lists newest first.** Recovery: reordered the expected list. Prevention: derive expected sha lists from the same command order the SUT uses.
9. **`--end-of-options` did not fix the same-named-file ambiguity.** Recovery: trailing `--` on every sha-taking call. Prevention: probe both forms against a planted same-named file before choosing one (this learning records the result).
10. **Fix commit fe8ed0c3fc introduced a forgeable record parser (P1).** Recovery: 8dd699fb9c. Prevention: take ids from the tool (`rev-list`), never from parsed text; add a row with 0x1E/tab in a subject.
11. **Round-1 fix wrote a resume line that miscounted lines and carried the halt token (P2).** Recovery: 31ea5f680d. Prevention: pin the remedy template and assert it does not contain the consumer's grep token.
12. **Halt keyed on a pre-round verdict fired one round late.** Recovery: halt at `post_cap>=1`, write `<m+1>`. Prevention: state WHEN a verdict is read relative to the event it counts.
13. **Verification-pass P2 (resume `<cap+1>` vs count > cap).** Recovery: recorded on #13951 as covered by the stacked-branch residual. Prevention: phrase a cap-raise remedy from the observed count (`<n+1>`), not from the cap.
14. **`fix-round-cap.sh` printed `source=default`: this run's tally was armed by a pipeline-tally that predates `--max-escalations`.** Recovery: none needed (default 2 equals the intended cap). Prevention: one-off bootstrap; Step 0d arms it on runs after merge.
15. **`tail -2` on two files is a usage error.** Recovery: none needed. Prevention: one-off.

## Tags
category: logic-errors
module: review/fix-round-cap
