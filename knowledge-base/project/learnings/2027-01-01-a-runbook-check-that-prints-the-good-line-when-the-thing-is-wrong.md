---
title: A runbook check that prints the good line when the thing is wrong
date: 2027-01-01
category: workflow-patterns
tags: [runbook, verification, review, credential-broker, review-seats]
issue: 11637
pr: 15092
---

# Learning: a runbook check that prints the good line when the thing is wrong

## Problem

PR #15092 wrote the steps that switch the credential broker on and off. Every read command had been run, the plan had gone through several rounds of
review, and all texts were green. The code review still found 11 P2. Five of them, and one P3, were the same defect: a step whose check could not fail, or
could not tell its cases apart.

| The check | Why it proved nothing |
|---|---|
| `SELECT 'entry', workspace_id = :'ws' ... WHERE workspace_id = :'ws'` | the first field is `t` for every row that the query can return |
| "`entry` shows the repositories you listed" | compares the operator's input with itself; the workspace's connected repository was never read |
| "ask for a push, then count the approval rows" | the push takes another tool, whose rows the query does not count: a working broker reads 0 |
| "the hosts must log `=0`, otherwise stop" | after an earlier switch-off without a release, `=1` is the normal state |
| daily check "the newest line is good" | says nothing for a day without a deploy, and a replaced host never logs the line |
| after the flip: both hosts log mirror 1 | also true when the wrong workspace was flipped |

Running the commands did not show it: each one worked, with a made-up id, in the state in which nothing is wrong.

## Solution

For each check, name the wrong state it is there for and write down what the command prints in that state. If that is the good line, or the same as in
a harmless state, the check needs another operand: print the value instead of the comparison, compare with a source that the operator did not type, or
read the state after the act. The table with the outcomes gets a last row, "anything else", and a time limit for each wait.

## Key Insight

"I ran every command" proves that a command works. It says nothing about whether its output changes when the thing it checks is wrong. That question
has to be asked for each check, and the answer is a line of output, not an argument.

A repair sentence has the same trap. The fix "the log script stops after 60 seconds: then try a later `L0`" was right for the step it was written
for and wrong for the two others that use the same query: there a later `L0` cuts off the line that proves the state.

## Session Errors

1. **Checks that could not fail** (five of 11 P2 and one P3). Recovery: other operands, a read-back before the release, a last row in the table.
   **Prevention:** the bullet in `plan-sharp-edges.md`, beside the one on scripts called read-only.
2. **A fix sentence written for one step and placed where it covers three.** Recovery: recorded as owed on #11637 with its replacement text.
   **Prevention:** before a sentence moves into the general rules of a runbook, read it once in each step that it then covers.
3. **Review seats that did not start with the canary.** The spawn prompt said "do the canary of item 1, then read the brief", and item 1 stands in the
   brief. Four seats reported that they opened the brief first and got a deny. Recovery: the fix-round prompts named the command. **Prevention:** the bullet in
   `risk-tier-and-fix-rounds.md`.
4. **The affected gate beside the panel.** It ran for more than an hour, slowed the seats, and its result was void once the fixes landed.
   Recovery: stopped; it runs on the final head. **Prevention:** the same bullet: the lead's gate runs after the fix commits of a round, never beside a panel.
5. **Too many checks at once.** `tsc`, 24 test files, the ratchet lane and a large suite together: two results lost to timeouts, and
   `scratch-residue` red in the gate, green alone (236 of 236). Recovery: smaller parts. **Prevention:** read `/proc/loadavg` before a second heavy job;
   treat a red suite on an overloaded host as open until it ran alone.
6. **Affected tests picked by hand missed two reviewed lists** (`census-git-push-sites`, the image-name list). Recovery: the run over the consumers of
   the changed files found them. **Prevention:** `git grep` for the changed file names in `test/` before the first commit.
7. **A search that included `.env.example`**, which the settings bar from reading. Recovery: the planned edit was dropped and recorded as owed.
   **Prevention:** leave `.env*` out of the path list of a repository-wide search.
8. **Refused commands:** two process searches that match themselves, a `cd` with a wildcard, and a push joined with a script that the commit hook could
   not read. Recovery: `pgrep -a <name>`, full paths, one purpose per call. **Prevention:** already enforced by the hooks.
9. **Mistakes in new tests:** a missing import, two names out of scope, four type errors. Recovery: fixed after the first run and after `tsc`.
   **Prevention:** none beyond running both before the commit.
10. **A session restart ended two background checks without a result.** Recovery: read as "not run" and started again. **Prevention:** none; each check
    writes its own exit code, so a missing line was not read as a pass.

## Tags

category: workflow-patterns
module: runbooks, soleur:review
