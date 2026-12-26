---
title: My replacement was faster when it accepted and slower when it refused
date: 2026-12-25
category: performance-issues
module: apps/web-platform/server
tags: [realpath, symlink, review, measurement]
---

# Learning: my replacement was faster when it accepted and slower when it refused

## Problem

Several server checks resolved a path with `fs.realpathSync`. They were changed to take the real path from the kernel. One of them walked the path with `lstat` and stopped at the first symlink. It was rewritten as one kernel lookup plus a comparison. The tests stayed green, and ordinary paths got faster. For a path with links the new code did more work than the old one, because the old code had stopped early.

The same change needed three review rounds, because each round found one more walk of the same kind in another file.

## Solution

- The row check went back to the segment walk, with a limit on the number of segments.
- The walk of the search index and the note count each have one work limit, which all directories share.
- The search index checks what it opened, through the descriptor.
- `test/kernel-realpath.test.ts` lists every remaining synchronous use of Node's own function, with a reason.

## Key Insight

A check has two costs: one when it accepts and one when it refuses. Measure both before and after a rewrite. And search for the whole class (every loop with `lstat`, `readlink` or a recursive `readdir`) before the first review, not only for the function name that the first finding mentions.

## Session Errors

1. **The review started with too few seats.** The plan's threshold asks for eleven. — Recovery: the missing seats were started later. — **Prevention:** resolve the tier's seat list before the first spawn, for a small fix too.
2. **A depth limit was described as a limit on the work.** — Recovery: a second limit counts the entries. — **Prevention:** a comment names the quantity that the code really bounds.
3. **A test that keeps two copies equal compared two empty strings after a rename.** — Recovery: the row now asserts that the start marker was found. — **Prevention:** a comparison of extracted text also asserts that the text is there.
4. **`exec` in the last part of a shell pipeline replaced only the subshell, so a failing row left a process behind.** — Recovery: `exec cmd < <(true)`. — **Prevention:** make the row fail once and look for leftover processes.
5. **Vitest does not expand `%.20s` in a row title.** — Recovery: a short label column with `%s`. — **Prevention:** read the titles of the verbose run once.
