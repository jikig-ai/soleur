---
title: My suites were green on a bash CI does not run, and each self-test I wrote read the product it was meant to be independent of
date: 2026-11-30
category: test-failures
module: apps/web-platform/infra test suites
tags: [bash, mutation-testing, self-test, guard-vacuity, review-loop, ci-parity]
pr: 13208
issue: 12659
---

# My suites were green on a bash CI does not run

## Problem

PR #13208 hardened five bash suites. 120 mutation rows, five green suites and two green ratchets all came from bash 5.3.
CI runs 5.2.21, where `"$(f "${V/'    K=$('/…}")"` does not parse: `unexpected EOF while looking for matching`. Two rows
returned an empty string and `kernel-currency` had been red in CI for three commits. `bash -n` on 5.2 said nothing, because
the failure is in the command substitution's run-time parse. Four review seats of the first fix round and the lead read the
same lines and passed them; a verifier that opened the CI leg's log found it.

## Root cause

A local result is a result about the local interpreter. Nothing in the loop asked which bash the judge runs, and the CI legs
were known to be red for other reasons (#13170, #12787), so red read as "main's".

The other findings of the three fix rounds share one shape: a check that consulted the thing it was meant to be independent of.

- `fixture`'s self-test used the live `variables.tf` as its must-fail input. A real defect in that file satisfied the
  operand, so the suite printed `INSTRUMENT BROKEN` and exited before its remaining rows.
- A `verdict` self-test summed both counters after two calls. An inverted verdict moves both by one as well.
- Mutants were anchored on product values (`latitude = 0`, a later runcmd item, the first `validation {` in the file), so a
  legitimate edit elsewhere broke the mutant and reported a guard failure.
- A test row holding a literal `<<EOT` made `guard-vacuity-floor` read the rest of the suite as a heredoc body, floor included.
- Conditional items were rendered as neither/one/both. Nesting the connector inside the other conditional passed, because
  production's combination (connector only) was the one not rendered.

## Solution

- Copy the judge's interpreter out of its image and run the suite under it:
  `docker create ubuntu:24.04`, `docker cp <id>:/usr/bin/bash <dir>/bash`, then `PATH=<dir>:$PATH <dir>/bash suite.test.sh`.
- Put a mutation operand with an unpaired quote or `$(` in a plain variable and substitute `"${V/"$a"/"$b"}"`.
- Give a self-test operands no product file can produce, and check the counters after each call.
- Anchor a mutant on text the guard itself already requires, or append at a structural end; count a non-landing as a failure.
- Spell a heredoc opener in test data as `\x3c\x3c`, and a regex for it as `<{2}`.
- Render every combination of independent flags, or say which one is not rendered.

## Key insight

Ask of each green result which interpreter, which input and which combination produced it, and compare each with what the
judge uses. Read every red CI leg's log even when the leg is known to be red on main: "known red" hid a second failure.

## Session Errors

1. **Suites verified on bash 5.3 only.** Recovery: bash 5.2 extracted from the CI image. **Prevention:** before reporting a bash
   suite green, run it once under the CI image's bash; a hardening plan for bash suites names that version. Null guardrail: the
   CI leg itself covers the class; what is unwired is reading its log while other legs are red.
2. **A literal `<<EOT` hid a suite's floor from `guard-vacuity-floor`.** Recovery: escaped spelling. **Prevention:** rerun
   `scripts/guard-vacuity-floor.test.sh` before the commit of any round that adds test data, not after it. Covered by that suite.
3. **A retry was added on a guessed cause.** Three 40 s tries replaced one 120 s bound; sampling `/proc/<pid>` later showed the
   console paging in its own binary under memory pressure, where each kill discards progress. **Prevention:** sample `wchan` and
   RSS of a stalled process before choosing between a retry and a longer bound.
4. **A "short" run was not short.** The battery's `-k` filter ran before extra rows were appended, so 78 rows ran after a
   low-memory stop had asked for no restart. **Prevention:** print the selected row count and stop before running when it exceeds
   the intended set; apply a filter last.
5. **A stale battery ran for ten minutes** because the script that edited it failed first and the next command ran anyway.
   **Prevention:** chain the edit and the run with `&&`.
6. **A `.py` linter was started with `bash`,** which runs `import` as ImageMagick and blocks. **Prevention:** start a script by its
   extension's interpreter.
7. **Stage and commit sent in one parallel batch.** A hook blocked the first call and the commit ran on an empty index (rc 1).
   **Prevention:** send the commit only after the staging result.
8. **`git push` was refused once** by the remote with a bare `(failed)`. Recovery: the remote head was compared, then one retry passed.
   **Prevention:** one-off; compare `git ls-remote` with HEAD before retrying.
9. **`rm -rf` of a scratch copy was blocked** because it holds a `.git` (a compound command, and a protected shape).
   **Prevention:** make scratch copies without `git init`, or let the script that created the copy remove it.
10. Forwarded from planning: terraform console exceeded 90 s twice under load (retry passed); deepen-plan fan-out was scaled down,
    with no advisor consult. **Prevention:** one-off, host load.

Residue round, 2026-12-01:

11. **A mutant fixture was not valid Terraform.** It reddened its guard anyway (an extra `}` is also an unequal brace count), so the
    row's name described a shape the fixture did not hold. **Prevention:** pipe a mutated `.tf` text through `terraform fmt -` once
    and require rc 0 before naming the shape.
12. **A floor over a loop counted members, not which.** Replacing one member by a copy of another stayed green at the full count.
    **Prevention:** collect the members handled and compare the list.
13. **A wrong expected number (75) sat in two records** after new rows landed. **Prevention:** write the order rule ("measure"), and
    re-read every record that names the number when a floor moves.
14. **A mutation copy without `.git` gave a red control** (the suite reads `git ls-files`); the rows were voided and re-run.
    **Prevention:** `git init && git add -A` in the copy, control first. A commit sent with a variable path was refused by the commit
    hook; one-off.

## Not done here

PR #13208 may touch only the five suites and `knowledge-base/**`, so no skill file is edited. Route-to-definition candidate:
one bullet in `plugins/soleur/skills/work` (bash suites are verified under the CI image's bash before a green claim).

## Tags

category: test-failures
module: apps/web-platform/infra
