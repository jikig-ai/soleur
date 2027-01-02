---
title: "Opening a file for writing emptied it before my script read it"
date: 2026-12-31
category: workflow-issues
tags: [python, merge-conflict, scripted-edit]
pr: 14990
---

# Opening a file for writing emptied it before my script read it

## Symptom

During conflict resolution on PR #14990 (2026-12-31 UTC), a Python helper script ran `open(p, 'w').write(ours(p))` on a second conflicted file, where `ours(p)` reads `p` to extract the resolved text. `ours(p)` immediately raised `AssertionError` because it found no conflict markers. Because the enclosing shell command did not stop on Python's non-zero exit code, downstream test commands ran for ~10 minutes against a broken working tree before `git diff` revealed 779 deleted lines in `tests/scripts/test-argv-bearer-sweep.sh` (truncated to 0 bytes) and several misleading "stale join row" guard failures caused by the empty file. The file was restored from `HEAD` and re-resolved cleanly.

## Root Cause

1. **Evaluation order truncates before read:** Python evaluates the receiver `open(p, 'w')` before evaluating the argument `ours(p)`. Opening `p` in `'w'` mode truncated the file to 0 bytes before `ours(p)` opened it for reading.
2. **Inconsistent shortcut:** The same script had handled the first file safely (read, transform, verify, then write), and only took the chained one-liner shortcut on the second file.
3. **Unchained follow-up commands:** The shell continued into long test suites after Python exited non-zero, obscuring the real error behind downstream test failures.

## Prevention

- **Read and compute before opening for write:** Read the entire input into memory, compute and verify the replacement text, and open the target for writing last. Prefer writing to a temporary file and replacing atomically with `os.replace` (`mv`) rather than truncating in place with `"w"`.
- **Fail fast before running suites:** Join scripted edits and follow-up test commands with `&&` (or check the exit code immediately) so test runs never execute against a half-edited tree.
- **Inspect `git diff --stat` before long suites:** After any scripted conflict resolution or bulk edit on tracked files, check `git diff --stat` and file line counts before launching tests. A file with only deletions is the immediate signal of accidental truncation.

## Related

- Shell form of the same trap (`cmd > file` truncating before `cmd` runs): section 5 of [2026-09-20-every-instrument-that-answered-instead-of-failing.md](./2026-09-20-every-instrument-that-answered-instead-of-failing.md#5-the--in-cmd--file-truncates-before-cmd-runs).
