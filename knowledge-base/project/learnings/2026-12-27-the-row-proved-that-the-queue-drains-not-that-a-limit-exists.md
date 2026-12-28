---
title: "The row proved that the queue drains, not that a limit exists"
date: 2026-12-27
category: test-failures
module: kb-open
tags:
  - vitest
  - concurrency
  - mutation-testing
  - test-design
---

# Learning: the row proved that the queue drains, not that a limit exists

## Problem

`readKbDir` opens at most 50 directories at one time. Its test made 300 directories, listed them all and checked the count. It was called "lists more directories than are open at one time", and it passed.

It also passed with the limit removed. 300 open directories are no problem on a test machine, so the row only showed that no listing gets lost. A second gap was next to it: when a listing failed and its slot was not given back, every row stayed green, although 50 such failures would have stopped all later listings.

## Solution

- Count what is open: wrap `fs.promises.open`, count up on open and down on `close`, and compare the highest number with the limit. A lower bound (`> 5`) shows that the wrapper saw anything at all.
- For the slot: 120 listings that fail, then one that must succeed, with a short timeout.
- Change one line of the helper at a time and run the rows. Nine such changes are red now.

## Key Insight

A test of a limit has to observe the limited quantity. "It still works with many" is true with and without a limit. The same holds for a call site: a helper with good tests says nothing about whether its callers use it, so each caller needs one row that only the helper can satisfy.

## Session Errors

- **A new row for the shared diagram route got 404 instead of 403.** It did not create the share. **Prevention:** copy the arrange part from the neighbouring row, then change one thing.
- **A report that I added in the fix round carried a raw workspace id.** For a founder's own workspace that is the user id. **Prevention:** look up how sibling reports name the id (`workspaceIdHash`) before writing a new one.

## Tags

category: test-failures
module: kb-open
