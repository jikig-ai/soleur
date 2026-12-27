---
title: "Guard census: pin the syntactic shape envelope and make every fixture discriminate"
date: 2026-12-16
category: testing
tags: [guard, ast-census, fixtures, mutation-testing, review]
issue: "#14187"
---

# Learning: Guard census shape envelope and fixture discrimination

## Problem

Extending the Guard-1 direct-adapter AST census (`findDirectCallSites` in
`apps/web-platform/test/opencode-credential-gauntlet.test.ts`) exposed three
repeatable traps:

1. **Vacuous must-RED fixtures.** Four destructuring fixtures called the factory
   under its original name, which the baseline `resolved` set already matched —
   so they passed even with the destructuring pass deleted. Only a renamed local
   binding exercised the new pass.
2. **Shape-envelope overclaim.** The docstring named wrappers the visitor did not
   unwrap (conditional callees, logical/sequence aliases, parameter defaults,
   chained assignment, static computed keys, `new`/tagged-template), and the
   structural-enumeration seat found each sibling as an unlisted path.
3. **Order-dependent fixpoint fixture.** One chained alias declared the first
   alias before the second, so dropping the `while (grew)` loop survived green.

## Solution

- Make each must-RED fixture use a renamed local binding (`createOpencodeCodeAdapter:
  makeOc`) so the asserted pass is the only thing that can satisfy it; keep the
  shorthand row as a labelled baseline control.
- Add a reverse-order chain fixture (`const n = m; const m = oc.createOpencodeCodeAdapter; n(...)`)
  to pin the fixpoint loop, plus one fixture per wrapper/branch variant
  (`as`/`!`/`satisfies`/`<T>`/conditional both branches/logical/sequence).
- Ask the CTO for a hybrid ruling: close the cheap syntactic shapes inline and
  name the remaining dataflow residuals (holder indirection via object
  properties/arrays/class fields/`for-of`, destructuring-assignment
  `ObjectLiteralExpression` LHS, dynamic computed keys, `.call`/`.apply`/`.bind`,
  re-export indirection) beside the runtime branded-verdict re-check.
- Consolidate the fixture rows behind `expectHit`/`expectClean` helpers and
  deduplicate the PropertyAccess/ElementAccess factory-member predicate.
- Keep the real-tree walk's `.ts`-only coverage honest in the Guard Contract
  rather than claiming "every server file".

## Key Insight

A static guard census is a tripwire with a stated shape envelope, not a dataflow
analysis. Each claimed shape needs a fixture where deleting the shape's code
turns the suite red; a fixture that passes through an earlier baseline path is
vacuous. When review finds sibling shapes of the same syntactic family, close
the cheap syntactic class inline and either close or name the dataflow class —
and keep a defensive mutation run over every fixture.

## Session Errors

- Planning `tsc --noEmit` exceeded its 120s tool timeout (`rc=124`); later
  implementation runs completed with `rc=0` on a less loaded host.
- `technical-ruling-gate.sh` failed initially on three `pending - assumed` CTO
  rows; one batched CTO spawn ruled T1/T2/T4, and a second ruled T2-r after the
  structural-enumeration seat.
- `typescript-reviewer` was in the plugin tree but not registered in this
  harness's subagent tool; ran a general seat applying its definition and
  disclosed the fallback.
- First review fixtures were vacuous on four destructuring rows, and the
  fixpoint chain fixture let a single-pass mutant survive; both were caught by
  the review seats and fixed.
- First fix-round docstring claimed conditional callee unwrapping that the code
  did not implement; fixed in fix round 2 with fixtures for both branches.
- The affected gate returned `AFFECTED_GATE_BUDGET_DEFERRED` (`rc=6`,
  `ran=- of=-`); targeted suite, `tsc --noEmit`, ratchet lane, and the
  verification seat's mutation matrix supplied local evidence, and CI is the
  authoritative gate.
- Collision precheck reported this branch's own draft PR #14276 and a foreign
  `test-all.sh` process in another worktree; disclosed, not a duplicate.

**Prevention:** For every new fixture row, delete the code path it claims to pin
and confirm the row reddens (a sandbox mutation run); pin ordering-sensitive
propagation with a reverse-order fixture; state only the shapes the code
actually handles and name dataflow residuals beside the runtime control.
