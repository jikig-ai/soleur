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

- **Bind each receipt to the property it names, and name what it does not see.** The token sweep refuses a dirty tree, attests HEAD only if HEAD did not move and no tracked file is left changed, and states its residuals (rule and residuals: the token-sweep block in `plugins/soleur/skills/ship/references/ready-run-wait.md`).
- **One gate owner.** `ci-head-verdict.sh ready-count --lane` is the only implementation of the ready gate. The doc's standalone block now calls it instead of repeating the predicate.
- **Route attestation by the check's verdict, not by the round's position:** `eligible` attests `reduced`, anything else attests `escalated`. This is agent-enforced: `emit-review-trailer.sh` does not re-check the verdict, and its header now says so.
- **Let the producer's own clock bound a wait,** not a watch count, and let the producer own which states are pending (rule: step 4 `TIMEOUT` in `plugins/soleur/skills/ship/references/ci-run-diagnosis.md`). A fix-round draft that re-split the verdict's `no-run` reasons in the doc was reverted for re-deciding what the script owns.
- **Every refusal names an action the agent can take.** A `DUPLICATE MONITOR` after a silent end follows the script's own kill-and-arm line.

## Key Insight

For any new receipt, gate or instruction, ask "what does this line claim, and what did the code actually observe?" before asking "is the code right?" In most of the late P2s (the token-sweep receipt, the escalation note, the "wait on the old one" remedy) the code did what it said. The words around it (a receipt's name, a mode label, a remedy line) promised a stronger property, and the next reader trusted the words. Two of the five shapes above were also mechanism bugs: the whitespace-blind word diff and the watch-count rewrite.

A second, mechanical insight: when the local test install is broken, the suite that would have caught the most (plugin-root-anchoring: 13 CI-red link sites here) is the one silently not run. Install first (`npm ci --ignore-scripts`), and make the sweep runner do the same.

## Session Errors

1. **/tmp over quota in the planning subagent (forwarded).** Recovery: output routed to /var/tmp. **Prevention:** logs already default to /var/tmp in the gate scripts; none needed.
2. **The planning subagent stalled once (forwarded).** Recovery: one writer kept, the duplicate stopped. **Prevention:** none in-repo; one-off (stop the duplicate before it writes).
3. **The issue hook refused `gh issue create` with labels passed through a variable (forwarded and repeated).** Recovery: literal `--label` flags plus `--body-file`. **Prevention:** hook-enforced already; write labels literally.
4. **Weekly agent limit (429).** Recovery: inline work with honest inline-fallback attestation. **Prevention:** none in-repo; disclose coverage.
5. **The broken local vitest install hid 13 plugin-root-anchoring reds until `npm ci`.** Recovery: installed deps, fixed every site. **Prevention:** the w4 token-sweep runner and the ready heavy-guard line now install deps first (this PR).
6. **Converting a relative link to the `${CLAUDE_PLUGIN_ROOT}/` form made the pointing doc subject to the rule too (W4a/W4b cascade).** Recovery: plain backticked names in docs that do not carry the token. **Prevention:** one-off; link to a token-carrying doc by plain name from a doc that does not carry the token (W4b reds the other form in CI).
7. **ship/SKILL.md and review/SKILL.md byte ceilings.** Recovery: trims, and moving text to references. **Prevention:** put new wording in references first; run `scripts/lint-skill-body-budget.py --base origin/main` after every SKILL.md edit.
8. **Merge conflict on `PROMOTED_FILES`.** Recovery: union of both sides, checked by a set comparison. **Prevention:** existing merge-tree check before the panel.
9. **The hook blocked a `grep` whose pattern contained the self-matching `pgrep -f` text.** Recovery: grep for `pgrep -[f]`. **Prevention:** one-off; bracket one character of a blocked command when grepping for it.
10. **The `plugins/soleur/test/ci-head-verdict.test.sh` suite was cut off at 590 s under load (rc 124).** Recovery: re-run with `timeout 1800` in the background. **Prevention:** run suites over 5 minutes in the background with a generous bound. An rc of 124 is "not measured", never a verdict.
11. **A report-only seat ran the committing `emit-review-trailer.sh`.** Recovery: the seat reset its own commits; the lead verified HEAD equalled upstream. **Prevention:** briefs name committing scripts explicitly as forbidden; mechanical refusal tracked in #13791.
12. **typescript-reviewer missing from the installed plugin.** Recovery: ran the seat from its definition file through a general-purpose agent; disclosed. **Prevention:** #13791 (run a missing seat from its definition, and record that).
13. **Fix commits reintroduced their class across three layers.** Recovery: escalation panel plus a final verification seat. **Prevention:** the item-4 bullet in `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` (grade every new receipt line, mode label and remedy line against what its mechanism observed), and the same question added to the step-5 verifier (this PR).
14. **A `bun test -t 'a\|b'` filter matched no test, so one mutation run was vacuous.** Recovery: a control run with a single-word filter. **Prevention:** the "filtered mutation run needs an unmutated control" bullet in `risk-tier-and-fix-rounds.md` §Briefing fix agents and seats (this PR).
15. **The escalated attestation's `Reviewed-Fix-Range` covered 8340dffd86, a commit no seat had read.** Recovery: three fresh seats read it (no P1/P2) before the next attestation. **Prevention:** existing item-4 rule (a range may not name a commit no seat has read); the lead broke it, not the rule.
16. **Two CI reds from fixture text: a pinned `$(gh …` token read as a call site by `lint-trap-tempfile-ownership.py`, and a fixture subject naming `markdownlint` read as a second invoker by `markdown-lint.test.sh` M7a.** Recovery: kept the token one shell word with an empty `''` after `$(` (a split lost the pin's adjacency); reworded the subject. **Prevention:** the work-skill ratchet list (`plugins/soleur/skills/work/references/work-subagent-fanout.md`) named the tempfile lint already and now names `scripts/markdown-lint.test.sh` too (this PR).

## Tags

category: workflow-issues
module: plugins/soleur/skills/ship, plugins/soleur/skills/review
