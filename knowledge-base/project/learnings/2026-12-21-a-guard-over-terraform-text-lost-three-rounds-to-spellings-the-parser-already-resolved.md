---
title: A guard over Terraform text lost three rounds to spellings the parser already resolved
date: 2026-12-21
category: security-issues
module: apps/factory-orchestrator/infra
tags: [terraform, guard, plan-json, lexer, threat-model, review-escalation]
issue: 14326
pr: 14442
---

# Learning: a guard over Terraform text lost three rounds to spellings the parser already resolved

## Problem

ADR-352 puts the factory runner in the same Terraform root as the orchestrator. The routine
apply chokepoint (`runner-apply.sh steady`) must refuse any plan in which a non-runner resource
reaches a runner-defined name or the runner's credentials. The first design enforced this with a
static window over the `.tf` text (`runner-closed-sets.sh`): a regex for references to runner
names, an allowlist of provider blocks, and a list of forbidden constructs.

Two escalated 13-seat class panels each defeated that window with a new spelling, none of which
changes what Terraform evaluates:

- a reference split by a comment or by whitespace around `.` / `[` (`hcloud_server . runner`);
- a runner name assembled by split interpolation (`"${"run"}ner"`) or left `unknown` until apply;
- a credential read with `filebase64("/proc/self/environ")`, which names no runner identifier at all;
- a provider argument redirected while the block's *name* still matched the allowlist.

Every fix closed a spelling. The next round found another, which is the documented signature of a
heuristic that should be deleted rather than patched.

## Solution

A CTO ruling (2026-12-21, option 2 amended) moved authority to Terraform's own parser:

1. `steady` walks `configuration.root_module` in the plan JSON: every non-runner resource,
   `count` / `for_each`, nested block, output, module call and `provider_config`, reading the
   `expressions.*.references[]` arrays Terraform emits after parsing. A reference to a
   runner-defined address refuses with `reason=runner_reference`, except for five exact
   `REF_ALLOW` pairs. A non-runner hostname-bearing attribute that is unknown at plan time
   refuses with `reason=unknown_hostname`. Comments, whitespace and interpolation are already
   resolved at that layer, so those spellings have nothing to bypass.
2. The static window became defence in depth. A canonicalising lexer strips comments and
   collapses whitespace before matching, and a `${}`-aware substring check catches split names.
   File-reading functions and `/proc` text are refused unless they appear in an exact
   `FILE_CALL_ALLOW` (path + line). The full comment-stripped provider and terraform block bodies
   are pinned in `PINNED_BLOCKS`.
3. The threat model is written down as *accidental regression*. Residual R-confinement is named:
   a deliberate, obfuscated `.tf` edit can read any credential Terraform holds. The boundary for
   that case is a reviewed PR plus an attended credentialed plan. The root split that would remove
   the residual is tracked as #14500, with a dissent trigger to adopt it before A1.

The capped verification seat graded the result against that stated model: 0 P1. Its P2/P3s went
to #14501. The `core::` namespaced file functions are among them, as is the point that `steady`
cannot see locals, validation or import blocks, so the ADR must not overstate it.

## Key Insight

When a guard's property is "X does not reach Y" over a language with a real parser, bind the
guard to the parser's output (here, plan JSON `references[]`), not to the source text. A text
window is always a sample of the grammar's spellings. Each review round finds the next spelling,
and the defect class does not converge. State the threat model the guard is graded against, and
name the residual it does not cover. Otherwise every reviewer grades it against "deliberate
adversary" and every round escalates.

## Session Errors

1. **Session-hold hook false-positive on "merge" inside an inline command (plan phase).** Recovery: reworded the command. **Prevention:** already hook-scoped; put prose that mentions merging in a file, not an inline command string.
2. **Ratchet lane MERGE_CONFLICT at 7031135f40.** Recovery: merged origin/main and recounted `PJ_TRIPLES` (main 502 + 2 = 504). **Prevention:** run `git merge-tree --write-tree origin/main HEAD` before each ratchet lane, not only before the panel.
3. **Ratchet lane ABORT (budget) twice: `test-affected-kb-consumers` TIMEOUT under host load.** Recovery: ran the member directly (32/0). **Prevention:** a TIMEOUT member under load is UNRESOLVED, not red; re-run it alone before reading the lane verdict.
4. **Checked-out scan-gate copy refused `unscannable-timeout-high-load`.** Recovery: re-ran, got `ok`. **Prevention:** the token already distinguishes load from findings; re-run on that token, never treat it as clean.
5. **`gh issue create` blocked for a missing `--milestone`.** Recovery: added `--milestone "Post-MVP / Later"`. **Prevention:** hook-enforced (guardrails:require-milestone); always pass a milestone.
6. **`gh issue create` blocked: body passed via an inline heredoc.** Recovery: wrote the body with the Write tool and used `--body-file`. **Prevention:** hook-enforced; write issue bodies to a file first.
7. **Combined commit+scan+push+`gh pr view` command blocked by the unpushed-commit hook.** Recovery: split into commit+scan, then push. **Prevention:** hook-enforced; keep push in its own call.
8. **Verification batch exceeded the 600 s foreground limit.** Recovery: it finished in the background, all passing. **Prevention:** split a multi-suite battery into calls that each fit under 600 s.
9. **The text-level runner guard was bypassed in three consecutive review rounds.** Recovery: CTO ruling; `steady` bound to plan-JSON references; the text window kept as defence in depth. **Prevention:** plan sharp-edge bullet (routed): a reachability guard over Terraform binds to plan-JSON `configuration` references.

## Tags

category: security-issues
module: apps/factory-orchestrator/infra
