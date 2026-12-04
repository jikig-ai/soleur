---
title: "The edits I made to pass the lints changed what the text said, and a killed runner is not a verdict"
date: 2026-12-03
category: workflow
module: plugins/soleur/skills
tags: [format-fitting, body-budget, technical-ruling-gate, compaction, affected-gate, host-contention, review-fix-round]
issues: [13315, 13353, 9829, 12852, 6480]
---

# Learning: an edit made to satisfy a lint is a content edit, and a runner killed by the host is a missing measurement

Scope: this note records only what `2026-12-02-my-self-test-held-one-spelling-of-seven-and-the-narrower-exemption-reopened-the-hole.md` does not. That note explains why the guard in PR #13353 was hard to get right. This one explains where the rest of the session's time went.

## Problem

PR #13353 changed two test files and one SKILL.md bullet. It merged about 13.5 hours after the session started. Three costs had nothing to do with the guard's design.

1. **Lint-fitting edits after review changed meaning.** At ship, the body-budget lint put `work/SKILL.md` 601 bytes over its ceiling, and the technical-ruling gate rejected two table rows. The agent cut the routed bullet from 876 to 354 bytes, then removed its learning pointer, and escaped the rows' pipes as `\|`. The cut dropped the "hash-pin the prefix" step and left a pointer ("learning dated 2026-12-02") that matched 10 files. The escape turned a regex alternation in one ruling's grep command into a literal pipe, so the copied command checked nothing. These edits landed in one commit after the full panel (a7eab89ef5), so a separate targeted round had to review them, and its P3 findings came almost entirely from that commit. The fix was db28305ffe.
2. **Context.** The session hit 7 compactions. Five came within minutes of a lifecycle skill body of 279 KB or more being loaded. One one-shot loaded about 1.4 MB of skill bodies: review (476 KB) twice, work (358 KB), ship (279 KB) and preflight (121 KB). The second review load was for a fix round over four prose-only commits, and context compacted 48 seconds after it.
3. **A local gate that could not finish.** The host sat at load 60 to 70, and the test runner was killed three times. The branch stayed unpushed for about six hours after work finished. The operator suggested CI twice before the agent pushed. In the end the Infra Validation run on the PR was the only infra receipt.

## Solution

- Fit a routed bullet to its file's byte budget when compound writes it, while the learning's Solution list is still in view. Then check that every rule clause survived the fit.
- In a markdown table, escape a pipe only in prose. Rewrite a pipe inside a command or regex so it has none.
- Treat any commit made after the panel to satisfy a lint as a fix commit. ADR-267's targeted round reviews it, so keep that round cheap to enter (a slim entry instead of reloading the whole review body, tracked under #9829).
- A runner killed by host contention, with no red printed, is a missing measurement, not a failure. Push the branch, read the Infra Validation run on that SHA, and record it as the receipt. A red leg that is not also red on main still stops the pipeline.

## Key Insight

A byte ceiling or a cell-count check measures form. The edit that satisfies it still changes content, and it is usually made late, by the agent least likely to remember what the content was for. Fit the form where the content is written. When an escape would change what copied text does, rewrite the text instead of escaping it.

## Session Errors

These are not in the 2026-12-02 learning.

1. **Trimming the routed bullet to fit the body budget dropped a rule step and made its pointer ambiguous.** Recovery: db28305ffe restored the step and a unique pointer. **Prevention:** compound runs the budget lint when it routes the bullet.
2. **A `\|` escape in a ruling turned a regex alternation into a literal pipe.** Recovery: the command was rewritten with `(?!=)` under `grep -P`. **Prevention:** the gate's FAIL text separates prose from commands and regexes.
3. **The 476 KB review body was reloaded for a prose-only fix round, and two compactions followed within 7 minutes.** Recovery: none needed. **Prevention:** a slim fix-round entry (child of #9829).
4. **The capacity probe was not run before the gate on a host at load 60.** `work/SKILL.md` says to run it before launching. Recovery: none. **Prevention:** run the probe, and on a killed runner take the CI receipt path.
5. **After the out-of-memory kill, the operator was offered "wait for memory" or "restart with reaping off".** That was a technical fork, and the operator had to propose CI twice. **Prevention:** `hr-technical-fork-is-not-an-operator-question`, plus the killed-runner receipt path.
6. **A `ci-is-the-gate` token was written to session state, refused by `battery-owed.sh` for the infra surface, and removed.** **Prevention:** read the token's infra exclusion in the script header before writing it for an infra diff.

## Related

- `knowledge-base/project/learnings/2026-12-02-my-self-test-held-one-spelling-of-seven-and-the-narrower-exemption-reopened-the-hole.md`
- `knowledge-base/project/learnings/2026-03-15-skill-description-budget-prevents-context-compaction-loss.md`
- #9829 (split review and ship into on-demand references), #12852 (warn when a SKILL.md is left under 50 bytes of headroom), #6480 (make Infra Validation a required check)

## Addendum — 2026-12-03 (#13441 review)

> **Superseded 2026-12-03 (#13441):** the Solution bullet on a killed runner is narrower in the contract that implements it. The CI run is a receipt only for the suites it actually ran, on a run whose `headSha` is HEAD; any selected suite it skipped stays owed. Reds are compared per suite, never per leg, and a suite red on main too is pre-existing only with the same `FAIL` lines and a linked tracking issue. Follow `plugins/soleur/skills/ship/references/affected-gate-contract.md#rc-1-runner-signal-under-contention`, not the bullet's summary.
