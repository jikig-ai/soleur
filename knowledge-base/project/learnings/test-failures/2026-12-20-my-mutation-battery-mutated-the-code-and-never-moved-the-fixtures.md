---
title: My mutation battery mutated the code and never moved the fixtures
date: 2026-12-20
category: test-failures
module: scripts/pre-push-ratchet-lane.sh
tags: [mutation-testing, fixture-axes, awk, shell, ratchet-lane, duration-tables]
issue: 14399
pr: 14407
---

# Learning: a mutation battery is only as wide as the fixture axes it runs against

## Problem

#14399 widened `branch_bound` in `scripts/pre-push-ratchet-lane.sh` from one duration table to three
(`SUITE_DURATION_TABLES`: scripts, infra, heavy), read by one awk program that exits on the first exact
path and remembers the first label. I wrote fixtures (a)–(f) and a seven-row mutation battery. All seven
mutants went red, and the control was green.

The review panel then named four one-line mutations that left every fixture green while breaking the
contract:

- `...; else break; fi` in the table loop. No fixture put an absent table before a present one: in every
  fixture either scripts was the only table, or heavy was the absent one and came last.
- `&& FNR == NR` on the label clause. Every label row the fixtures used lived in the scripts table.
- Order `scripts, heavy, infra`. Only the scripts-before-infra pair was pinned, and the parity row compares
  sets, not order.
- Dropping `lv == ""`, so the last label wins. No fixture had a duplicate label.

A fifth was worse. Deleting `(( ${#_tbls[@]} > 0 )) || return 0` makes awk run with no file operand, and
awk then reads **stdin**. `branch_bound` runs inside `while IFS= read -r bf; do ... done < <(...)`, so its
stdin is the rest of the member list: awk silently swallows every remaining member, and they never run.
The no-table fixture had one member, so it stayed green.

## Solution

Fixtures that each sit on one previously empty axis: (g) no scripts table plus an infra row; (h) a label row
only in the infra table; (i) a duplicate label across scripts and infra, and a duplicate path across infra and
heavy; a second member in the no-table fixture. Plus a live-data invariant, (f2): no key appears in more than
one tracked table. That makes this reader and `scripts/workflow-consumer-suites.sh`, which reads first-wins in
glob order, agree by construction rather than by matching lookup order (CTO ruling, 2026-12-20). All six new
rows were driven red by their intended mutant against a control.

## Key Insight

My battery's mutants were drawn from the SUT's branches, and every one was scored through fixtures that sat on
the same few points of the input space. Before the battery, write the axes of the input space as a table and
check that each cell has a fixture. Here the axes were table position (absent first / middle / last), key kind
(path / label), the table that holds the row, and duplicates (none / path / label). Then mutate. A battery that
kills every mutant you thought of says nothing about cells no fixture occupies.

Second, smaller: any command that reads files named as operands (`awk`, `sed`, `cat`, `grep`) falls back to
stdin when the operand list is empty (`grep -r` instead searches the working directory). Inside a `while read` loop that is a silent data-loss bug, not an error.
Guard the empty list, and fixture it with at least two loop items.

## Session Errors

1. **Forwarded: five OpenCode resume canaries printed instead of being denied** (the adapter has no
   review-seat-guard binding). Recovery: resumed on Claude Code, where the canary was denied. Prevention:
   #14415, which makes the OpenCode adapter enforce the guard and report coverage truthfully.
2. **Forwarded: planning child hit the OpenCode usage limit; collision precheck exit 10; resume-gate
   extraction exit 2; the `.mcp.json` restore; late gate ordering in resume 1.** Recovery: each investigated
   and recorded in session-state.md. Prevention: the existing resume-gate-hygiene proposal
   (retro-14407-resume-gate-hygiene).
3. **A pre-push hook blocked Bash while a commit was unpushed, and again blocked `gh pr comment` before the
   trailer commit was pushed.** Recovery: secret scan, then push. Prevention: already hook-enforced. In the
   review tail, push the trailer commit before any `gh` call.
4. **R3's heavy-table rationale ("`run-all.sh` would run unbounded") was false.** `is_suite_file` rejects it.
   Recovery: appended corrections, with the decision kept on R4 parity. Prevention: for each causal claim a
   decision record adds, run the command that falsifies it before writing it (existing compound and review
   prose-claim rules).
5. **`pipeline-tally.sh status` is not a verb.** Recovery: `show`. Prevention: one-off.
6. **A self-matching `ps | awk` pipeline was blocked by a hook.** Recovery: `proc.sh list_runs`. Prevention:
   already hook-enforced.
7. **`rm -f $M/$k/rc` was blocked by the safety check, so the whole command (including a scratch-file write)
   never ran.** Recovery: dropped the redundant rm and wrote the script with the Write tool. Prevention: guard
   variables in rm targets as `"${M:?}"/"${k:?}"`, and never chain a file write behind an rm in one command.
8. **The affected gate was twice queued 22 and 32 minutes behind a sibling worktree's test-all lock and never
   started (rc 6, `budget-deferred`).** Recovery: CI's required `test` check is authoritative, as the gate
   contract says; nothing reported it as a pass. Prevention: covered by the gate contract. Check
   `scripts/test-all.sh --capacity` before launching, rather than waiting out the budget.
9. **The hand-copied mutation sandbox had no `hooks/pre-push`, so arm 24a–c failed in the control.**
   Recovery: compared each mutant against the control's failures. Prevention: allocate mutation sandboxes with
   `scripts/soleur-sandbox.sh new <seat>` as review/SKILL.md prescribes; never hand-copy a subset of the tree.
10. **My seven-row battery missed four contract violations and one data-loss path** (this learning).
    Recovery: fixtures (g), (h), (i), a second a30n member, (f2). Prevention: enumerate the fixture axes as a
    table before writing the battery (Key Insight).
11. **An edited comment line came out at 121 characters.** Recovery: shortened. Prevention: one-off.

## Tags

category: test-failures
module: scripts/pre-push-ratchet-lane.sh
