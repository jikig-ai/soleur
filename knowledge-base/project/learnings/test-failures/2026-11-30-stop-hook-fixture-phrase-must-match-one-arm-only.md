---
title: A Stop-hook fixture phrase must match only the arm its row pins
date: 2026-11-30
category: engineering
tags: [hooks, stop-hook, unkept-promise, test-fixtures, mutation-testing]
symptoms: [a new allow/block row goes red on its first run, the row passes or fails for a reason other than the arm it names, a red row reaches a commit]
module: plugins/soleur/hooks
synced_to: []
component: testing_framework
problem_type: test_failure
resolution_type: code_fix
root_cause: fixture_overlap
---

# A Stop-hook fixture phrase must match only the arm its row pins

## What happened

`unkept-promise-hook.sh` judges the final sentence with several regex arms
(`PROMISE_RE`, `PENDING_RE`, `CONDITIONAL_RE`, the new `HYPOTHETICAL_RE`). A
mutation run left one survivor: removing the `PROMISE_RE` veto in the
conditional-mood arm changed nothing. The row added to kill it used the sentence
"Running the suite and then I'll merge what it finds would take an hour."
The words "it finds" also matched `PENDING_RE`, so the row blocked through a
different arm and failed on its first run. The red row was committed because the
command chain that ran the suite and then committed did not gate the commit on
the suite's exit code.

## Fix

- The fixture became "...then I'll merge the fix would take an hour.", which
  matches only the arm under test. The mutation battery then killed 32 of 32.
- Before adding a row, run the sentence through every arm's regex and confirm
  exactly one arm fires (or none, for an allow row).
- Gate a commit on the suite's own exit code: run the suite as its own command,
  read `$?`, then commit. A pipe such as `suite | tail` hides the suite's exit code.

## Why it matters

A row that passes or fails through the wrong arm does not pin the arm it names,
so a later edit to that arm goes unnoticed. That is the same gap the mutation
battery exists to find.
