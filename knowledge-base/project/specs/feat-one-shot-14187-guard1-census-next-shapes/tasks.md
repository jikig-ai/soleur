# Tasks: review: Guard-1 census next shapes (destructured/element-access/member-assignment)

Plan: `knowledge-base/project/plans/2026-12-16-fix-guard1-census-next-shapes-plan.md`
Issue: #14187 (closes via `Closes #14187` in the PR body; PR #14276 is the auto-created draft vehicle)

## Phase 1: Setup

- [ ] 1.1 Re-read `findDirectCallSites` and the Guard 1 define in `apps/web-platform/test/opencode-credential-gauntlet.test.ts`; confirm the baseline targeted run is green: `cd apps/web-platform && ./node_modules/.bin/vitest run test/opencode-credential-gauntlet.test.ts` (expected 13 passed).

## Phase 2: Core Implementation

- [ ] 2.1 Extend `findDirectCallSites` in `apps/web-platform/test/opencode-credential-gauntlet.test.ts` with namespace/require source tracking: collect `import * as ns`, `import ns = require(...)`, and `const ns = require(...)` bindings in a standalone traversal that completes before the destructuring/alias pass.
- [ ] 2.2 Add the destructuring pass for `ObjectBindingPattern` declarations from tracked namespace sources or direct `require(...)` calls; resolve each `BindingElement` key from `propertyName` or `name` and add the local Identifier binding to the resolved alias set when the key is `createOpencodeCodeAdapter`.
- [ ] 2.3 Add member-assignment alias collection for variable initializers that are `PropertyAccessExpression` (`*.createOpencodeCodeAdapter`) or string-literal `ElementAccessExpression` (`*["createOpencodeCodeAdapter"]`); push these into the existing alias list so the fixpoint resolves chains.
- [ ] 2.4 Add the `ElementAccessExpression` callee branch (string-literal argument text `createOpencodeCodeAdapter`) to the call visitor; keep existing identifier, property-access, and allowed-path behavior unchanged.
- [ ] 2.5 Update the describe docstring to state the added shapes and the residual shapes (`.call`/`.apply`/`.bind`, dynamic computed keys, parenthesized callees, re-exports, namespace-alias chains before destructuring) with the spawn-time branded-verdict re-check as the runtime mitigation.

## Phase 3: Testing

- [ ] 3.1 Add planted must-RED rows: destructured namespace import shorthand, renamed namespace destructuring, direct `require(...)` destructuring, require-bound namespace destructuring, member-assignment alias via property access, member-assignment alias via string-literal element access, string-literal element-access callee (single and double quotes), and a chained alias through a member-assignment alias.
- [ ] 3.2 Add must-PASS rows: unrelated namespace destructuring, unrelated string-literal element access, dynamic element access (`oc[key](...)`), destructuring without a call; keep the existing compliant route config, canonical allowed composition, allowed-basename subdirectory probe, and real-tree recursive scan rows.
- [ ] 3.3 Run `cd apps/web-platform && ./node_modules/.bin/vitest run test/opencode-credential-gauntlet.test.ts`; expect green with test count greater than the 13-test baseline.
- [ ] 3.4 Run `cd apps/web-platform && ./node_modules/.bin/tsc --noEmit` with adequate timeout (this planning session's 120s run hit timeout; if the local host is slow, rely on CI's required check and report the local timeout honestly).
- [ ] 3.5 Confirm `git diff --stat -- apps/web-platform` touches only `apps/web-platform/test/opencode-credential-gauntlet.test.ts` (no production source, dependency, or lockfile changes).
- [ ] 3.6 Confirm `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-16-fix-guard1-census-next-shapes-plan.md` remains green and the PR body records the executed test result and `Closes #14187`.
