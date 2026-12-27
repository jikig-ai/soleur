# Tasks: review: Guard-1 census next shapes (destructured/element-access/member-assignment)

Plan: `knowledge-base/project/plans/2026-12-16-fix-guard1-census-next-shapes-plan.md`
Issue: #14187 (closes via `Closes #14187` in the PR body; PR #14276 is the auto-created draft vehicle)

## Phase 1: Setup

- [x] 1.1 Re-read `findDirectCallSites` and the Guard 1 define in `apps/web-platform/test/opencode-credential-gauntlet.test.ts`; confirm the baseline targeted run is green: `cd apps/web-platform && ./node_modules/.bin/vitest run test/opencode-credential-gauntlet.test.ts` (expected 13 passed).

## Phase 2: Core Implementation

- [x] 2.1 (CTO T1/T2-r amended) Extend `findDirectCallSites` in `apps/web-platform/test/opencode-credential-gauntlet.test.ts` with source-agnostic destructuring handling: for any `ObjectBindingPattern` (variable, parameter, or nested), resolve each `BindingElement` key from `propertyName` (including literal computed key) or `name` and add the local Identifier binding to the resolved alias set when the key is `createOpencodeCodeAdapter` (covers namespace import, `import ns = require(...)`, `const ns = require(...)`, direct `require(...)`, parameter/nested patterns, and alias chains without a separate namespaceSources traversal).
- [x] 2.2 Keep the identifier-initializer alias pass unchanged and make sure the destructuring pass runs before the alias fixpoint so aliases of destructured bindings resolve.
- [x] 2.3 Add member-assignment alias collection for variable initializers that are `PropertyAccessExpression` (`*.createOpencodeCodeAdapter`) or string-literal `ElementAccessExpression` (`*["createOpencodeCodeAdapter"]`); push these into the existing alias list so the fixpoint resolves chains.
- [x] 2.4 Add the `ElementAccessExpression` callee branch (string-literal argument text `createOpencodeCodeAdapter`) to the call visitor; keep existing identifier, property-access, and allowed-path behavior unchanged.
- [x] 2.5 Update the describe docstring to state the added shapes and the residual shapes (holder indirection via object properties/array elements/class fields/`for-of`; destructuring-assignment ObjectLiteralExpression LHS; dynamic computed keys; `.call`/`.apply`/`.bind`; re-export indirection) with the spawn-time branded-verdict re-check as the runtime mitigation.

## Phase 3: Testing

- [x] 3.1 Add planted must-RED rows: destructured namespace import shorthand, renamed namespace destructuring, direct `require(...)` destructuring, require-bound namespace destructuring, member-assignment alias via property access, member-assignment alias via string-literal element access, string-literal element-access callee (single and double quotes), and a chained alias through a member-assignment alias.
- [x] 3.2 Add must-PASS rows: unrelated namespace destructuring, unrelated string-literal element access, dynamic element access (`oc[key](...)`), destructuring without a call; keep the existing compliant route config, canonical allowed composition, allowed-basename subdirectory probe, and real-tree recursive scan rows.
- [x] 3.3 Run `cd apps/web-platform && ./node_modules/.bin/vitest run test/opencode-credential-gauntlet.test.ts`; expect green with test count greater than the 13-test baseline. (14 passed)
- [x] 3.4 Run `cd apps/web-platform && ./node_modules/.bin/tsc --noEmit` with adequate timeout (this planning session's 120s run hit timeout; if the local host is slow, rely on CI's required check and report the local timeout honestly). (passed, rc=0 on implementation)
- [x] 3.5 Confirm `git diff --stat -- apps/web-platform` touches only `apps/web-platform/test/opencode-credential-gauntlet.test.ts` (no production source, dependency, or lockfile changes).
- [ ] 3.6 Confirm `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-16-fix-guard1-census-next-shapes-plan.md` remains green and the PR body records the executed test result and `Closes #14187`.

## Phase 4: Review Fixes (CTO T2-r)

- [x] 4.1 Fix vacuous destructuring fixtures: renamed/local bindings on namespace/require/require-bound/source-agnostic rows; add string-key, parameter, nested, assignment-expression, wrapped/conditional, template-literal, new/tagged-template, parenthesized-callee, and reverse-order chain rows (CS-1/CQ-1/TD-1).
- [x] 4.2 Close SE-1/2/3/5/6 inline in `findDirectCallSites` per CTO T2-r (assignment-expression aliases, any `ObjectBindingPattern`, wrapper unwrapping, template-literal element access, new/tagged-template callees) and update docstring residual list.
- [x] 4.3 Refresh stale plan/spec prose after T1/T2-r rulings (session-state, decision-challenges preamble, plan provenance/residual notes, dead `isStringLiteral(el.name)` narrowing).
- [x] 4.4 Fix-round 2: pin `!`/`satisfies`/`<T>` wrappers, both conditional branches, logical/sequence aliases/callees, chained assignment, parameter-default aliases, static computed destructuring keys (SE-R1/R2/R3/R4, TD-4); dedup helper predicates; narrow docstring/walk wording to `.ts` and honest residuals; consolidate fixtures via local helpers.
