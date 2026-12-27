---
title: An early return inside a read loop prints "Broken pipe" only where SIGPIPE is ignored
date: 2026-12-24
category: test-failures
module: plugins/soleur/skills/cf-token-scope
tags: [sigpipe, process-substitution, flaky-test, bash, regression-test]
issue: 13380
pr: 14664
---

# Learning: an early return inside a read loop prints "Broken pipe" only where SIGPIPE is ignored

## Problem

Test D10 of `cf-token-scope.test.sh` compares two dry runs byte for byte. It failed now and
then in the merge queue and never on a laptop, with no change to the code it tests.

## Root cause

```bash
while IFS= read -r r; do
  [[ "${r##*|}" == "settings-json" ]] && return 0   # closes the pipe under the writer
done < <(mig_write_rows "$1")
return 1
```

`return` on the first match closes the read end while the writer may still have rows to print.
What the writer does next depends on a setting the script does not control:

- SIGPIPE at its default: the writer dies silently.
- SIGPIPE ignored (inherited from the parent, as some CI runners do): bash's `printf` survives
  and prints `printf: write error: Broken pipe` on stderr.

There is no `pipefail` involved and the return value is right either way, so the known
`producer | grep -q` checks do not see it. Of the existing tests, only those that read
combined output strictly do: a byte compare (D10) or a line-order check (M10).

Measured, all on one development machine: with `trap '' PIPE`, 4 of 300 dry runs of the old script
differed in one batch, 1 of 400 in two others and 0 of 600 in a fourth; with the default, 0 of 300.
The batches ran under different load, which probably explains the spread; that was not isolated.
The two red CI logs do not show the differing bytes, so the link to them is inferred.

## Solution

Read to the end and return a flag:

```bash
local r rc=1
while IFS= read -r r; do
  if [[ "${r##*|}" == "settings-json" ]]; then rc=0; fi
done < <(mig_write_rows "$1")
return "$rc"
```

The test forces the race instead of repeating it: under `trap '' PIPE`, a stub writer prints one
row, then the matching row, sleeps 0.3 s, then prints a last row. The test then runs `wait` before
it reads the captured stderr. Without the `wait`, a stderr file is read before the late write lands
and the broken helper passes (0 of 5 caught without it, 5 of 5 with it). D10 also prints a diff
when it fails, so the next failure shows the differing lines.

## Key Insight

Reproduce a CI-only flake with the runner's inherited signal state, not only with its load:
`( trap '' PIPE; cmd )`. And put the interesting row between two others in a regression fixture.
Our first fixture had it first, and a helper that judged by the first row but still read the rest
passed all 682 checks.

## Session Errors

1. **The first regression fixture could not fail a helper that judges by the first row and reads the rest.** Recovery: the match now
   sits between two other rows, and four broken or rewritten helpers were tried against the test.
   **Prevention:** on every "scan all rows" test try three mutants: stop after the first row,
   judge by the first row but read the rest, and last row wins. Only the middle one got through here.
2. **The commit message said only D10 could go red.** The M10 row-order check reads combined output
   too. Recovery: corrected in the PR body. **Prevention:** grep the suite for every reader of
   combined output before writing "only".
3. **The PR body gave a failure rate without saying it depends on load.** Recovery: reworded.
   **Prevention:** quote a race's rate with its condition, and say when a rerun gave another figure.

## Related

- [The pipefail form of this class](2026-07-18-pipefail-grep-q-early-match-sigpipe-flakes-drift-guards.md)
- [A reader that exits early flipped three suites](2026-10-05-a-reader-that-exits-early-flipped-three-suites-and-the-stub-had-to-read-too.md)
