---
title: Every fix round's receipt claimed more than it checked
date: 2026-12-08
category: workflow-issues
module: plugins/soleur/skills/ship, plugins/soleur/skills/review
tags: [review, fix-round, receipts, ready-gate, token-sweep, plugin-root-anchoring]
related_pr: 13707
related_issues: [13597, 13745, 13746, 13747, 13748, 13749, 13791]
---

# Learning: every fix round's receipt claimed more than it checked

## Problem

PR #13707 implemented seven ship/review retro proposals. After the full panel, each later review layer found new P2s inside the previous round's fix commits:

- verification pass: 4 new P2s;
- escalation panel (risk-tier item 4): 3;
- final verification seat: 1, a regression the lead introduced.

The recurring shape was not "a bug in the fix". It was **a receipt or instruction that claimed more than its mechanism established**:

- **Token-sweep receipt:** it wrote `ok head=<HEAD>`, but the suites ran on the working tree. An uncommitted fix could make HEAD pass.
- **Escalation attestation:** the note said every post-verification fix attests `--mode escalated`. That included the reduced round, which made reduced rounds chainable.
- **Eligibility check:** it read "only deletes words" from a whitespace-blind word diff. Un-indenting a rule read as eligible.
- **Batched CI wait:** the `pgrep -f` removal replaced one unrunnable step with another ("wait on the old one").
- **Watch counting:** that rewrite later gave up on a healthy slow run in any repo whose verdict reads `n/a`.

## Solution

- **Bind each receipt to the property it names.** The token sweep refuses a dirty tree before it runs. It writes its receipt only if HEAD did not move and no tracked file changed during the run. It fails closed when `git status` itself fails.
- **One gate owner.** `ci-head-verdict.sh ready-count --lane` is the only implementation of the ready gate. The doc's standalone block now calls it instead of repeating the predicate.
- **Route attestation by the check's verdict, not by the round's position:** `eligible` attests `reduced`, anything else attests `escalated`.
- **Let the producer's own clock bound a wait,** not a watch count. Re-arm while the verdict reads `pending-full` or a non-conflicting `no-run`. For `n/a` or `full-decided` with checks still pending, cap the re-arms.
- **Every refusal names an action the agent can take.** A `DUPLICATE MONITOR` after a silent end follows the script's own kill-and-arm line.

## Key Insight

For any new receipt, gate or instruction, ask "what does this line claim, and what did the code actually observe?" before asking "is the code right?" In every one of the eight late P2s, the code did what it said. The words around it (a receipt's name, a mode label, a remedy line) promised a stronger property, and the next reader trusted the words.

A second, mechanical insight: when the local test install is broken, the suite that would have caught the most (plugin-root-anchoring: 13 CI-red link sites here) is the one silently not run. Install first (`npm ci --ignore-scripts`), and make the sweep runner do the same.

## Session Errors

1. **/tmp over quota in the planning subagent (forwarded).** Recovery: output routed to /var/tmp. **Prevention:** logs already default to /var/tmp in the gate scripts; none needed.
2. **The planning subagent stalled once (forwarded).** Recovery: one writer kept, the duplicate stopped. **Prevention:** existing single-writer rule.
3. **The issue hook refused `gh issue create` with labels passed through a variable (forwarded and repeated).** Recovery: literal `--label` flags plus `--body-file`. **Prevention:** hook-enforced already; write labels literally.
4. **Weekly agent limit (429).** Recovery: inline work with honest inline-fallback attestation. **Prevention:** none in-repo; disclose coverage.
5. **The broken local vitest install hid 13 plugin-root-anchoring reds until `npm ci`.** Recovery: installed deps, fixed every site. **Prevention:** the w4 token-sweep runner and the ready heavy-guard line now install deps first (this PR).
6. **Converting a relative link to the `${CLAUDE_PLUGIN_ROOT}/` form made the pointing doc subject to the rule too (W4a/W4b cascade).** Recovery: plain backticked names in docs that do not carry the token. **Prevention:** link to a token-carrying doc by plain name from a doc that does not carry the token. Use the token form only inside a doc that already carries it.
7. **ship/SKILL.md and review/SKILL.md byte ceilings.** Recovery: trims, and moving text to references. **Prevention:** put new wording in references first; run `scripts/lint-skill-body-budget.py --base origin/main` after every SKILL.md edit.
8. **Merge conflict on `PROMOTED_FILES`.** Recovery: union of both sides, checked by a set comparison. **Prevention:** existing merge-tree check before the panel.
9. **The hook blocked a `grep` whose pattern contained the self-matching `pgrep -f` text.** Recovery: grep for `pgrep -[f]`. **Prevention:** when searching docs for a blocked command, bracket one character of it.
10. **ci-head-verdict was cut off at 590 s under load (rc 124).** Recovery: re-run with `timeout 1800` in the background. **Prevention:** run suites over 5 minutes in the background with a generous bound. An rc of 124 is "not measured", never a verdict.
11. **A report-only seat ran the committing `emit-review-trailer.sh`.** Recovery: the seat reset its own commits; the lead verified HEAD equalled upstream. **Prevention:** briefs name committing scripts explicitly as forbidden; mechanical refusal tracked in #13791.
12. **typescript-reviewer missing from the installed plugin.** Recovery: ran the seat from its definition file through a general-purpose agent; disclosed. **Prevention:** #13791 (run a missing seat from its definition, and record that).
13. **Fix commits reintroduced their class across three layers.** Recovery: escalation panel plus a final verification seat. **Prevention:** the Key Insight above. Grade every new receipt line, mode label and remedy line against what its mechanism observed.
14. **A `bun test -t 'a\|b'` filter matched no test, so one mutation run was vacuous.** Recovery: a control run with a single-word filter. **Prevention:** always pair a filtered mutation run with an unmutated control that shows `1 pass`.

## Tags

category: workflow-issues
module: ship, review
