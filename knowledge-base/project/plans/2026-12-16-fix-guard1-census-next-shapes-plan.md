---
title: "review: Guard-1 census next shapes (destructured/element-access/member-assignment)"
type: fix
date: 2026-12-16
slug: guard1-census-next-shapes
branch: feat-one-shot-14187-guard1-census-next-shapes
issue: 14187
closes: 14187
priority: p3-low
domain: engineering
lane: cross-domain
brand_survival_threshold: none
requires_cpo_signoff: false
---

# review: Guard-1 census next shapes (destructured/element-access/member-assignment)

**Reviewed-Coverage: sequential-fallback** — this plan was produced inline on a depth-1 harness with no subagent spawn; planning research, domain sweep, plan review lenses, and the deepen-plan fan-out were executed sequentially by the planner and are disclosed as such, never as independent review.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Overview

Extend the Guard-1 direct-adapter AST census `findDirectCallSites` in `apps/web-platform/test/opencode-credential-gauntlet.test.ts` so three additional alias/call shapes for `createOpencodeCodeAdapter` are detected: destructured namespace/require bindings, member-assignment aliases whose initializer is a property or string-literal element access, and string-literal element-access callees. Add standing must-RED rows for each shape plus must-PASS controls for unrelated destructuring/element access. This is a test-only, defense-in-depth tripwire; the spawn-time branded-verdict re-check remains the runtime control that refuses a fabricated resolver verdict even if the census misses a shape.

## Enhancement Summary

**Deepened on:** 2026-12-16
**Sections enhanced:** halt-gate verification pass, AST prototype check, precedent diff, and precision updates to FR1/Phase 1
**Research agents used:** none spawned — `Reviewed-Coverage: sequential-fallback` (no Task/subagent tool on this depth-1 harness; research, prototype probe, reviewer lenses, and halt gates were executed inline and are disclosed as such, never claimed as independent review)

### Key Improvements

1. **Design verified against a throwaway AST prototype.** A temporary `/tmp/opencode` script using the installed `typescript` 5.9.3 `createSourceFile` API ran the planned visitor over all 17 fixture shapes (9 must-RED, 8 must-PASS) and matched every expected outcome: destructured namespace shorthand/renamed, direct `require(...)`, require-bound namespace, member-assignment property/element aliases, chained alias, single/double-quoted string-literal element-access callees, unrelated destructuring/element access, dynamic element access, destructuring without a call, allowed-path skipping, and the subdirectory basename probe. The probe was deleted after the run; no product code was written.
2. **Declaration-order independence tightened.** The prototype collected `namespaceSources` inside the same variable traversal that consumed it; if a destructuring declaration appeared before its require-bound namespace declaration, order would matter. FR1 and Phase 1 now require a dedicated namespace-source traversal before the destructuring/alias pass.
3. **Precedent diff recorded.** The sibling AST census in `apps/web-platform/test/approval/source-scan.ts` already models namespace-member and string-literal element-access detection; this plan's local helper mirrors its node-type approach while keeping the factory-specific helper inside the test file (see Risks & Mitigations).

### Halt-gate results (all pass)

- **4.6 User-Brand Impact:** heading present, non-empty bullets, valid threshold `none` with a non-empty scope-out bullet for the test-only path — pass.
- **4.7 Observability:** all five fields populated; `discoverability_test.command` starts with allowlisted `rg`, contains no SSH or suite-shaped token, finishes well inside the 15s cap; `expected_output` is the literal `isObjectBindingPattern` — pass.
- **4.8 PAT sweep:** zero matches — pass.
- **4.9 UI wireframe:** no UI-surface files in Files to Edit or Files to Create — skip/pass-through.
- **4.10 Encryption Posture:** no persistence or transport change — skip/pass-through.
- **4.11 Guard Contract:** `python3 scripts/lint-guard-contract.py <plan>` green (1 plan, 1 Guard Contract, 1 entry); adequacy read: Assembly names the recursive walk, the AST chokepoint, the resolved-set fixpoint, the call visitor branches, and the exact-path exemption (structural, not a member list); matrix is design-derived with own-dispatch row 4 and second-member row 5 — pass.
- **4.12 Scope Check:** exactly 1 unfenced `## Scope Check`; all three subsections present; 0 `unmapped` rows; inferred row carries a dependency/safety justification; `Recommendation: single PR`; no `status: BLOCKED` — pass.
- **4.13 Task Design:** no new autonomous task surface — skip/pass-through.
- **4.4 Precedent-Diff:** precedent read (`apps/web-platform/test/approval/source-scan.ts`); see Risks & Mitigations precedent note.
- **4.5 Network-Outage:** no trigger pattern in Overview/Problem — gate does not fire.
- **4.55 Downtime & Cutover:** no reboot, lock-taking DDL, or deploy/router operation — gate does not fire.

### Key verification findings

- Installed TypeScript 5.9.3 (`apps/web-platform/node_modules/typescript`) exports the planned guards (`isObjectBindingPattern`, `isBindingElement`, `isPropertyAccessExpression`, `isElementAccessExpression`, `isStringLiteral`, `isImportEqualsDeclaration`, `isExternalModuleReference`, `isCallExpression`); no new dependency is required.
- Archived review evidence (`review-seat-verification.md` §Q2 P2) and the current visitor body independently confirm the three missed node types; issue #14187 is open with no closing PR; #14165 is merged and #14182 is closed.
- Targeted baseline suite passes 13/13 in 8.94s; local `tsc --noEmit` exceeded 120s (`rc=124`), recorded as an honest timing limitation rather than a pass.
- `python3 scripts/lint-guard-contract.py` green; technical-ruling gate reports the three expected pending CTO rows, which the parent pipeline must resolve before `work`.

### Corrections applied during deepen

- FR1/Phase 1: namespace-source collection must run as its own traversal before the destructuring/alias pass, so declaration order cannot hide a require-bound namespace.
- Risks & Mitigations: added the sibling-precedent diff to `apps/web-platform/test/approval/source-scan.ts`.
- Added the requirement to keep the discoverability probe literal (`isObjectBindingPattern`) in sync with the visitor's chosen AST guard name.

## Research Insights

**Research agents used:** none spawned — `Reviewed-Coverage: sequential-fallback` (this depth-1 harness exposes no Task/subagent tool; premise validation, repo research, learnings sweep, the domain sweep, and the ADR-corpus mechanism check were executed inline by the planner).

**Plan review (inline):** simplicity, TypeScript, security, test-design, spec-flow, and user-impact lenses were applied inline to the draft; mechanical improvements folded before the plan checkpoint: require-bound namespace must-RED row, namespace-alias-chain residual named in the docstring and Guard Contract, and the decision-challenges rows for pending CTO rulings.

### Premise Validation (plan Phase 0.6)

- `gh issue view 14187 --json state,title,labels,closedByPullRequestsReferences` — issue `OPEN`, labels `priority/p3-low`, `domain/engineering`, `chore`, `code-review`, no closing PR reference. Title and body match the brief.
- `gh pr view 14165 --json state,mergedAt` — `MERGED` (2026-12-15T03:39:30Z); it delivered the OpenCode cloud sandbox harness and the Guard-1 census body being extended. `gh issue view 14182` — `CLOSED` ("review: opencode sandbox harness — fix-round-2 residuals (PR #14165)"), which added the identifier-assignment and namespace-member shapes. Neither resolves #14187.
- Collision pre-check (`scripts/collision-precheck.sh 14187`) reported `PR #14276` and a foreign `test-all.sh` process owned by another worktree. `gh pr view 14276` confirmed it is this branch's own auto-created draft WIP PR (`headRefName: feat-one-shot-14187-guard1-census-next-shapes`, zero files); the foreign process is not a code collision. Both hits are disclosed here; no external duplicate vehicle exists.
- Cited file/symbol: `apps/web-platform/test/opencode-credential-gauntlet.test.ts` exists; `findDirectCallSites` is defined at the Guard 1 harness row 5 describe (the issue's `test/...` is shorthand for the app-local path). `createOpencodeCodeAdapter` is exported from `apps/web-platform/server/opencode-code-adapter.ts:502` and composed in `apps/web-platform/server/agent-engine-adapter-composition.ts:4,42`.
- Issue shape claim verified by reading `findDirectCallSites` (`opencode-credential-gauntlet.test.ts` Guard 1 describe): it tracks named-import bindings, identifier-initializer aliases, identifier callees (`resolved`), and property-access callees (`*.createOpencodeCodeAdapter`). It has no namespace-binding tracking, no binding-pattern handling, no property/element-access initializer alias collection, and no element-access callee branch — so the three stated shapes survive by node type.
- Archived review evidence confirms the source: `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/review-seat-verification.md` §Q2 [P2] and `review-seat-fix2-test-design-reviewer.md` "Not verified" name exactly the destructured namespace import, member-assignment alias, and `oc["createOpencodeCodeAdapter"]()` shapes; the runtime mitigation is the spawn-time brand re-check.
- ADR-corpus mechanism check: searched `knowledge-base/engineering/architecture/decisions/` for `AST census`, `direct-adapter census`, `opencode-credential-gauntlet`, `createOpencodeCodeAdapter`, and `credential gauntlet`. Only `ADR-030` matches generically; `ADR-349` records the OpenCode engine, Guard-1 resolver, and Guard-2 credential gauntlet but does not reject or constrain extending this test-only AST census. No rejected-alternative collision found.
- Baseline measurement on this branch: `cd apps/web-platform && ./node_modules/.bin/vitest run test/opencode-credential-gauntlet.test.ts` → 1 file passed, 13 tests passed, duration 8.94s. `cd apps/web-platform && ./node_modules/.bin/tsc --noEmit` exceeded 120s in this session (`rc=124`); no typecheck baseline is claimed.
- Stack detectors: `detect-nextjs-react.sh` → `stack=nextjs`, `app_dirs=apps/web-platform`, `next_bundled_docs=present`; `detect-mastra.sh .` → `stack=none`; TypeScript signature matched (`apps/web-platform/tsconfig.json`, `typescript` devDependency).

### Issue Premise Reconciliation — Issue vs Codebase

| Issue claim | Codebase reality | Plan response |
|---|---|---|
| Census lives in `test/opencode-credential-gauntlet.test.ts` | Actual path is `apps/web-platform/test/opencode-credential-gauntlet.test.ts`; the describe is "Guard 1 harness row 5 — direct-adapter census (AST, #14182)" | Edit the actual app-local test file; no other census copy exists |
| Three shapes survive by node type: destructured namespace import, member-assignment alias, element access | Verified in `findDirectCallSites`: only named imports, identifier initializer aliases, identifier callees, and PropertyAccess callees are handled | Add the three visitor extensions in FR1-FR3 plus must-RED rows in FR4 |
| Mitigation today: spawn-time branded-verdict re-check | Confirmed by archived review seats and `ADR-349`; the census is a tripwire, not the spawn gate | Keep the change test-only; record residual shapes and the runtime control in the docstring and Guard Contract |

### Property List (plan Phase 0.6b)

1. A direct call to `createOpencodeCodeAdapter` reached through a destructuring binding from a namespace import, a require-bound namespace name, or a direct `require(...)` call is detected.
2. A direct call reached through a member-assignment alias (`const m = oc.createOpencodeCodeAdapter`, `const m = oc["createOpencodeCodeAdapter"]`, and identifier chains built on them) is detected via the resolved-set fixpoint.
3. A direct call whose callee is a string-literal element access (`oc["createOpencodeCodeAdapter"](...)`) is detected.
4. Existing detection shapes (identifier, import alias, identifier alias, property-access, multiline, comment, subdirectory basename) and the exact-path allowed-module exemption remain intact; compliant non-canonical configurations and unrelated destructuring/element access stay green.

### Cut List (plan Phase 0.6b)

- **Production runtime change to the census or adapter** → buys nothing new for the spawn-denial property: the spawn-time branded-verdict re-check already refuses a direct-adapter path without a resolver-minted verdict. Cut; this change stays test-only per the issue.
- **`.call`/`.apply`/`.bind`, dynamic computed keys (`oc[key]`), parenthesized callees, and re-export indirection** → not part of the three shapes this issue names; the runtime brand re-check still mitigates a survivor. Cut from this diff and recorded as an explicit residual (decision T2 pending; see `decision-challenges.md`).
- **Replacing the AST visitor with a regex or line scanner** → the compiler parser already owns comments/multiline/literals; a lexer would reintroduce the arms race recorded in the 2026-10-30 learning. Cut.
- **Exporting a new helper from `server/` for the test** → would widen the production diff for a test-only need; keep the helper local to the test file. Cut.

### Relevant File Anchors (read at plan time)

- `apps/web-platform/test/opencode-credential-gauntlet.test.ts` — Guard 1 describe "direct-adapter census (AST, #14182)" with `findDirectCallSites` (imports `ts` from `typescript` at the top of the file); existing must-PASS/planted-bypass row and real-tree recursive scan row.
- `apps/web-platform/server/opencode-code-adapter.ts:502` — `export function createOpencodeCodeAdapter(`.
- `apps/web-platform/server/agent-engine-adapter-composition.ts:4,42` — allowed named import and composition reference.
- `apps/web-platform/package.json` — `test` is `vitest`, `test:ci` is `vitest run`, `typecheck` is `tsc --noEmit`; `typescript` devDependency is `^5.7.0` (installed 5.9.3); `apps/web-platform/tsconfig.json` exists.
- `apps/web-platform/vitest.config.ts` — app-local unit project; repo-wide suites list is separate. `opencode-credential-gauntlet.test.ts` reads only app-local `server/`, so it stays in the app-local project.
- `.github/workflows/web-platform-release.yml` — push to `main` with path filter `apps/web-platform/**`; a test-only change under `apps/web-platform/` will still match the release path filter after merge, so this plan does not claim "writes nothing to production" (no infra apply and no marketplace mirror are involved, but the existing release workflow path filter is not narrowed here).

### Institutional Learnings Applied

- `knowledge-base/project/learnings/2026-08-13-every-guard-i-shipped-was-satisfiable-by-a-guard-that-asserts-nothing.md` — must-PASS rows must differ from the canonical and RED rows cannot detect a guard that rejects everything; add unrelated destructuring/element-access must-PASS controls and a harness-mutation row.
- `knowledge-base/project/learnings/2026-08-10-a-guard-that-cannot-be-driven-red-is-vacuous-four-rounds-four-instances.md` — derive the mutation matrix from the design (including a row targeting the guard's own dispatch) rather than from finished code; a guard that cannot be driven RED is vacuous.
- `knowledge-base/project/learnings/2026-10-30-a-read-only-verifier-refused-the-store-its-producer-writes-and-its-census-was-a-lexer-arms-race.md` — a static census over a syntax grammar is always an arms race; state the shape envelope and residual contract honestly instead of claiming shape-completeness, and rely on the runtime property for closure.
- `knowledge-base/project/learnings/2026-12-15-seam-closure-enumerates-every-fabrication-path.md` — a named seam list is an enumeration, not a closure; keep the residual seam names (`.call`/`.apply`/`.bind`, dynamic keys, re-exports) visible beside the guard, and keep the runtime brand gate as the complementary control.
- Sharp-edge checks applied: use the package's vitest runner with `cd apps/web-platform`; use `./node_modules/.bin/tsc --noEmit` (never `npm run -w` since the root has no workspaces); a test-only `apps/web-platform/**` change still trips the release path filter; verify every cited repo path exists.

**Open questions (research not found):** none.

## Proposed Solution

Extend only `findDirectCallSites` and its test rows in `apps/web-platform/test/opencode-credential-gauntlet.test.ts`. Keep the TypeScript compiler API as the parser and keep the helper local to the test file.

### Functional Requirements

- **FR1 (namespace/require bindings + destructuring):** Track namespace source bindings and flag destructuring of the factory name from any namespace/require source:
  - `namespaceSources` collects identifier names bound by `import * as ns from "..."`, `import ns = require("...")` (`ImportEqualsDeclaration` with `ExternalModuleReference`), and `const ns = require("...")` in a dedicated traversal that completes before the variable/alias pass, so declaration order cannot hide a binding.
  - A variable declaration whose `name` is an `ObjectBindingPattern` (checked with `ts.isObjectBindingPattern`, matching the observability probe literal) qualifies when its initializer is an identifier in `namespaceSources` or a `require(...)` call expression.
  - For each `BindingElement`, compute the key from `propertyName` when present, else `name` (Identifier or StringLiteral); when the key text is `createOpencodeCodeAdapter`, add the local binding name (`element.name.text` when `element.name` is an Identifier) to the resolved alias set. This covers `const { createOpencodeCodeAdapter } = oc`, `const { createOpencodeCodeAdapter: m } = oc`, and direct `const { createOpencodeCodeAdapter } = require(...)`.
- **FR2 (member-assignment aliases in the fixpoint):** In the alias-collection pass, for a variable declaration whose `name` is an Identifier and whose initializer is a `PropertyAccessExpression` with `name.text === "createOpencodeCodeAdapter"` or an `ElementAccessExpression` whose `argumentExpression` is a `StringLiteral` with `text === "createOpencodeCodeAdapter"`, add `[aliasName, "createOpencodeCodeAdapter"]` to the alias list so the existing fixpoint resolves it. Keep identifier-initializer aliases and let the fixpoint iterate to closure, covering chains such as `const m = oc.createOpencodeCodeAdapter; const n = m; n(...)`.
- **FR3 (string-literal element-access callees):** In the call visitor, flag a `CallExpression` whose `expression` is an `ElementAccessExpression` with a `StringLiteral` `argumentExpression.text === "createOpencodeCodeAdapter"`, in addition to the existing identifier-callee and `PropertyAccessExpression` member-callee branches.
- **FR4 (must-RED and must-PASS rows):** Add standing rows for each new shape and update the describe docstring to state the covered shape envelope and residual shapes. Rows:
  - **Must-RED:** destructured namespace import shorthand; destructured namespace import renamed (`createOpencodeCodeAdapter: make`); destructured `require(...)` direct call; destructured require-bound namespace (`const oc = require('./opencode-code-adapter'); const { createOpencodeCodeAdapter } = oc; ...`); member-assignment alias via property access; member-assignment alias via string-literal element access; string-literal element-access callee (both `'` and `"` quote spellings exercise the same `StringLiteral` node); chained alias through a member-assignment alias.
  - **Must-PASS:** existing compliant route config and canonical allowed-path composition remain green; unrelated destructuring from a namespace (`const { other } = oc; other(...)`), unrelated element access (`oc["other"](...)`), a dynamic element access (`oc[key](...)`), and a destructuring without a call remain non-hits; allowed basename in a subdirectory and the real-tree scan remain green.
  - Keep changes additive; do not loosen existing expectations.

### Technical Requirements

- **TR1 (test-only):** Only `apps/web-platform/test/opencode-credential-gauntlet.test.ts` changes in the product tree; no `server/` or dependency changes.
- **TR2 (parser-owned shapes):** Use `ts.isObjectBindingPattern`, `ts.isBindingElement`, `ts.isPropertyAccessExpression`, `ts.isElementAccessExpression`, `ts.isStringLiteral`, `ts.isImportEqualsDeclaration`, `ts.isExternalModuleReference`, and `ts.isCallExpression` on the existing `ts.createSourceFile` output; no text regexes.
- **TR3 (honest envelope):** The describe docstring and plan state these three shapes as added coverage, not shape-completeness; residual indirection remains mitigated by the spawn-time branded-verdict re-check.
- **TR4 (exemption preserved):** Keep `ALLOWED_PATH = /(^|\/)server\/(opencode-code-adapter|agent-engine-adapter-composition)\.ts$/` exact-path behavior; do not broaden to a basename match.

### AST Extension Sketch (design intent, test-local)

```ts
const FACTORY = "createOpencodeCodeAdapter";
const namespaceSources = new Set<string>();
// collect: import * as ns; import ns = require(...); const ns = require(...)
const isRequireCall = (n: ts.Expression): boolean =>
  ts.isCallExpression(n) && ts.isIdentifier(n.expression) && n.expression.text === "require";
// destructuring pass: ObjectBindingPattern from namespaceSources/require call,
//   key from propertyName/name; add local Identifier binding to resolved.
// alias pass: PropertyAccessExpression or string-literal ElementAccessExpression
//   whose property is FACTORY, push [alias, FACTORY] into aliases before fixpoint.
// call pass: Identifier callee in resolved OR PropertyAccess callee name FACTORY
//   OR ElementAccessExpression callee with string-literal argument FACTORY.
```

## Implementation Phases

### Phase 1 — Extend the census visitor (FR1-FR3, TR1-TR4)

Edit `findDirectCallSites` in `apps/web-platform/test/opencode-credential-gauntlet.test.ts`:
1. Add a local `FACTORY` constant (or keep the existing literal centralized) and a standalone `namespaceSources` collection traversal covering `import * as`, `import = require(...)`, and `const ns = require(...)`; it must finish before the destructuring/alias pass.
2. Extend the next variable pass to collect `ObjectBindingPattern` destructuring from namespace/require sources and member-assignment aliases from property-access / string-literal element-access initializers into the alias collection.
3. Extend the call visitor with the string-literal element-access callee branch; keep the existing identifier and property-access branches.
4. Update the describe docstring to list the new shapes and the residual shapes (`.call`/`.apply`/`.bind`, dynamic computed keys, parenthesized callees, re-export indirection, and namespace-alias chains before destructuring), naming the spawn-time branded-verdict re-check as the runtime mitigation.

### Phase 2 — Add must-RED and must-PASS rows and verify (FR4)

1. Add the planted fixture rows listed in FR4 to the existing must-PASS/planted-bypass test and/or a new `it` within the same describe; keep the real-tree recursive scan row.
2. Run:
   - `cd apps/web-platform && ./node_modules/.bin/vitest run test/opencode-credential-gauntlet.test.ts` — expect green with test count greater than the 13-test baseline.
   - `cd apps/web-platform && ./node_modules/.bin/tsc --noEmit` — run from the package directory (this session's 120s baseline run hit its timeout; allow enough time or rely on CI's required check if the local host is slow).
3. Confirm `git diff --stat` touches only the test file (plus planning artifacts), and record the executed test result in the PR body's test plan.

## Files to Edit

- `apps/web-platform/test/opencode-credential-gauntlet.test.ts` — extend `findDirectCallSites` (namespace/require binding tracking, destructuring, member-assignment alias fixpoint, element-access callee) and add must-RED/must-PASS rows; update its docstring envelope note.

## Files to Create

- None.

## Alternative Approaches Considered

| Approach | Verdict | Why |
|---|---|---|
| Flag every `ObjectBindingPattern` binding named `createOpencodeCodeAdapter` regardless of source (source-agnostic) | Not chosen as default (T1) | The issue specifies namespace/require sources and asks to track namespace-import bindings; source-qualified handling avoids false positives on unrelated objects. If the CTO rules the broader false-positive-tolerant posture is preferable (matching the property-access branch's stated cost asymmetry), it is a one-branch simplification. |
| Regex/line-based census over `server/` | Rejected | The compiler AST already owns comments, multiline calls, and literals; a regex would reopen the lexer arms race documented in the 2026-10-30 learning. |
| Add `.call`/`.apply`/`.bind`, dynamic keys, and re-export tracking in this change | Rejected for this slice (T2) | The issue names exactly three shapes; expanding now grows the diff and the surface without a measured need, and the runtime brand re-check still denies spawn. Recorded as an explicit residual. |
| Add a production helper or change the spawn gate | Rejected | The issue is a test-only census extension; the runtime mitigation already exists and changing it is out of scope. |

## User-Brand Impact

- **If this lands broken, the user experiences:** no direct user-facing artifact — the failure is a red vitest check on a PR or a census tripwire that still misses one of the newly named shapes; the spawn-time branded-verdict re-check continues to refuse a direct-adapter bypass without a resolver verdict, so no session behavior changes.
- **If this leaks, the user's [data / workflow / money] is exposed via:** no new exposure vector — the change reads TypeScript source text in a test process only and touches no credential, tenant data, or runtime path.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** test-only AST census extension; the worst outcome is CI red or a surviving test-tripwire shape, while the runtime brand re-check remains the enforced control. This is `none`, not `single-user incident`, because no runtime or credential path changes.
- *Scope-out override:* `threshold: none, reason: the only product file is apps/web-platform/test/opencode-credential-gauntlet.test.ts, outside the sensitive-path regex; no server, infra, credential, or user-data surface is touched.`

**GDPR gate (Phase 2.7):** skipped — no schema, migration, auth, API route, or `.sql` surface; none of triggers (a)-(d) fires (no operator-session LLM processing, threshold is not single-user incident, no cron reading learnings/specs, no new artifact-distribution surface).

**Observability requirement note:** the only product file is an app-local test file, not production code or infrastructure; the schema below records the existing CI/test signal that verifies this guard rather than introducing a new runtime surface.

## Observability

```yaml
liveness_signal:
  what: "vitest opencode-credential-gauntlet suite exit status and AST census assertions (existing 13 tests plus new planted-shape rows)"
  cadence: "per push via the CI required test check; locally on demand"
  alert_target: "PR required test check failure and local terminal output"
  configured_in: "apps/web-platform/test/opencode-credential-gauntlet.test.ts Guard 1 harness row 5 describe; apps/web-platform/vitest.config.ts app-local project"
error_reporting:
  destination: "vitest stdout/stderr in the CI test job and local runs"
  fail_loud: "non-zero vitest exit code with the failing expectation naming the offending server path or missing planted-shape hit"
failure_modes:
  - mode: "a direct adapter call appears in server/ through one of the covered shapes"
    detection: "real-tree recursive scan expect(findDirectCallSites(files)).toEqual([]) fails and prints the offending path"
    alert_route: "CI required test check and local vitest failure"
  - mode: "a new shape branch is removed or bypassed in the visitor"
    detection: "the corresponding planted must-RED row expects the path hit and receives an empty array"
    alert_route: "CI required test check and local vitest failure"
  - mode: "the guard becomes vacuous (returns no hits for everything)"
    detection: "planted bypass rows for direct, alias, namespace, and new shapes all fail their expected-hit assertions"
    alert_route: "CI required test check and local vitest failure"
logs:
  where: "GitHub Actions test job log and the local vitest terminal output"
  retention: "GitHub Actions job log retention per repository settings; local output ephemeral"
discoverability_test:
  command: rg -o "isObjectBindingPattern" apps/web-platform -g "opencode-credential-gauntlet*"
  expected_output: "isObjectBindingPattern"
```

**Soak Follow-Through Enrollment:** not triggered — no acceptance criterion declares a post-deploy time-gated close criterion.

## Guard Contract

### Guard 1 — Guard-1 direct-adapter AST census shape coverage

**Property.** No TypeScript source file under `apps/web-platform/server/` except the two allowed modules contains a direct call to `createOpencodeCodeAdapter` reached by identifier, import alias, identifier-assignment alias, namespace/require destructuring binding, member-assignment alias (property or string-literal element initializer, including alias chains), property-access callee, or string-literal element-access callee.

**Assembly.** Every server file flows through the real-tree recursive `readdirSync` walk into `findDirectCallSites`; within each file the TypeScript compiler API AST is the single chokepoint (`ts.createSourceFile` traversal), all alias bindings flow through the `resolved`-set fixpoint, and every call is decided by the `CallExpression` visitor's identifier / `PropertyAccessExpression` / `ElementAccessExpression` branches. The only exemption is the exact-path `ALLOWED_PATH` regex applied before parsing; the test helper is local to the test file and every shape is derived from the AST node type, not a text regex.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete the `ElementAccessExpression` callee branch from the call visitor while keeping identifier and property-access branches | RED — the planted `oc["createOpencodeCodeAdapter"](...)` row returns no hit |
| 2 | Delete namespace/require binding collection and destructuring handling while keeping named-import handling | RED — the planted destructured namespace and require rows return no hit |
| 3 | Stop collecting property-access and element-access initializers into the alias list while keeping identifier initializer aliases | RED — the planted member-assignment alias rows return no hit |
| 4 | Replace the body of `findDirectCallSites` with `return []` (guard's own dispatch becomes vacuous) | RED — every planted bypass row (including the pre-existing direct call, alias, namespace, and new-shape rows) fails; the real-tree expectation alone would still pass, proving the planted rows are the dispatcher |
| 5 | Stop the alias fixpoint after a single pass (drop the `while (grew)` loop) | RED — the chained alias row (`const m = oc.createOpencodeCodeAdapter; const n = m; n(...)`) fails because the second member is missed after the compliant first alias resolves |

**Harness rows.**

- **Suite-side RED row:** changing any must-RED expectation (for example, expecting `[]` for `server/some-dispatch.ts` or for the new element-access fixture) makes the suite fail against the correct visitor, proving the suite does not pass by asserting nothing.
- **Non-canonical must-PASS row:** a namespace import with unrelated destructuring (`const { other } = oc`), unrelated string-literal element access (`oc["other"](...)`), and a dynamic element access (`oc[key](...)`) all return no hits; the compliant route-config file and the canonical allowed-path composition stay green, proving the visitor is not an accept-nothing/reject-everything stub.

**Anchor / complementary control.** This guard compares no stored value; its exemption is the exact-path allowlist and its complement is the runtime spawn-time branded-verdict re-check in the OpenCode adapter path, which refuses spawn without a resolver-minted verdict. Weakening the test alone does not grant a spawn capability; the residual untracked shapes (`.call`/`.apply`/`.bind`, dynamic computed keys, parenthesized callees, re-exports, namespace-alias chains before destructuring) are named beside the guard rather than claimed closed.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed (inline — sequential-fallback; this depth-1 harness spawns no subagent, so this assessment is the planner's carrying the CTO-lens questions: mechanism minimality, chokepoint correctness, rejected-alternative discipline; a CTO ruling consult is still owed on the recorded technical rows in `decision-challenges.md`)

**Assessment:** The minimal correct mechanism is a local extension of the existing AST visitor in the test file. The compiler parser already owns comments, multiline calls, and string literals, so adding node-type handling for the three skipped shapes is cheaper and more robust than a new regex or production hook. The fixpoint extension reuses the existing alias loop rather than adding a second resolver. The runtime spawn-time branded-verdict re-check remains the control for spawn denial; the census is intentionally a defense-in-depth tripwire with a stated shape envelope, not a claimed complete closure. Residuals are named (`.call`/`.apply`/`.bind`, dynamic keys, parenthesized callees, re-exports); no production code, dependency, infrastructure, or data-model change is needed. Phase 2.10 ADR/C4 gate is silent because this makes no architectural decision; Phase 2.8 IaC and Phase 2.11 encryption gates are silent because no resource, persistence, or transport surface is introduced.

### Product/UX Gate

**Tier:** none — Files-to-Edit/Create contain no UI-surface paths (no `*.tsx`, no `app/**/page|layout`, no `components/**`); the mechanical override does not fire and the semantic sweep finds no user-facing surface.

All 8 domains swept semantically (Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support): only Engineering is relevant. Operations note — no new infrastructure is provisioned (no Terraform, host, vendor, secret, or dashboard change). Legal note — the GDPR advisory above records no regulated-data surface. Marketing/Product/Sales/Finance/Support note — no user-facing capability, content, pricing, sales motion, support workflow, or financial record changes.

## Open Code-Review Overlap

Checked 107 open `code-review` issues (`gh issue list --label code-review --state open --json number,title,body`) against `apps/web-platform/test/opencode-credential-gauntlet.test.ts`, `opencode-credential-gauntlet`, and `findDirectCallSites`. Exact path and symbol matches: **None**; the bare-term search returns only #14187 itself (the target issue). No other open scope-out overlaps the planned file set.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "track namespace-import bindings and flag (a) destructuring of the factory name from any namespace/require source" | FR1 / Phase 1 / `findDirectCallSites` namespace-source and destructuring pass | mapped |
| 2 | "(b) variable-initializer PropertyAccess/ElementAccess whose property is the factory name (add the alias to the fixpoint set)" | FR2 / Phase 1 / alias collection into the existing fixpoint | mapped |
| 3 | "(c) ElementAccess callees with a string-literal factory name" | FR3 / Phase 1 / element-access callee branch | mapped |
| 4 | "Add must-RED rows for each shape." | FR4 / Phase 2 / planted must-RED and must-PASS rows in the test describe | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `findDirectCallSites` namespace/require tracking and destructuring handling (FR1) | "track namespace-import bindings and flag (a) destructuring of the factory name from any namespace/require source" | asked |
| Member-assignment alias collection into the fixpoint (FR2) | "variable-initializer PropertyAccess/ElementAccess whose property is the factory name (add the alias to the fixpoint set)" | asked |
| String-literal element-access callee branch (FR3) | "ElementAccess callees with a string-literal factory name" | asked |
| Planted must-RED fixture rows (FR4) | "Add must-RED rows for each shape." | asked |
| Must-PASS unrelated destructuring/element-access controls and harness-side mutation rows | — | inferred — the guard must not reject unrelated code or pass by asserting nothing; the non-canonical must-PASS and harness-mutation requirements come from the guard-contract anti-vacuity learnings (#7493, four-round vacuity learning) |
| Docstring envelope/residual note | — | inferred — the existing test/docstring would otherwise imply the census is shape-complete; the 2026-10-30 lexer-arms-race learning requires stating the contract and residual beside the guard |

### Split Assessment

- Subsystems touched: 1 — `apps/web-platform` (plus `knowledge-base/` planning artifacts)
- Planned files: 1 | Estimated changed lines: ~80-120
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] `findDirectCallSites` returns a hit for each planted must-RED shape: destructured namespace import shorthand, renamed destructured namespace import, direct `require(...)` destructuring, destructured require-bound namespace, member-assignment alias via property access, member-assignment alias via string-literal element access, string-literal element-access callee, and a chained alias through a member-assignment alias.
- [ ] Existing must-RED shapes remain detected: direct identifier call, multiline call, comment between callee and `(`, named-import alias, identifier-assignment alias, namespace property-access callee, and allowed-basename subdirectory probe.
- [ ] Must-PASS controls stay green: compliant route config, canonical allowed-path composition, unrelated namespace destructuring, unrelated string-literal element access, dynamic element access (`oc[key](...)`), and a destructuring without a call return no hit; the real-tree recursive scan still returns `[]`.
- [ ] `cd apps/web-platform && ./node_modules/.bin/vitest run test/opencode-credential-gauntlet.test.ts` passes and the test count is greater than the 13-test baseline.
- [ ] The describe docstring states the added shape coverage and names the residual shapes (`.call`/`.apply`/`.bind`, dynamic computed keys, parenthesized callees, re-exports, namespace-alias chains before destructuring) with the spawn-time branded-verdict re-check as the runtime mitigation.
- [ ] `git diff --stat` for product files touches only `apps/web-platform/test/opencode-credential-gauntlet.test.ts`; no production source, dependency, or lockfile changes.
- [ ] `scripts/lint-guard-contract.py` passes on this plan and the Guard Contract matrix lists at least the five design-derived RED rows including the guard's own dispatch and second-member fixpoint row.

## Test Scenarios

- **Unit (must-RED):** Given a non-allowed server file containing `import * as oc from './opencode-code-adapter'; const { createOpencodeCodeAdapter } = oc; const a = createOpencodeCodeAdapter(t, a2);`, when `findDirectCallSites` runs, then it returns that file path.
- **Unit (must-RED):** Given the renamed destructuring `const { createOpencodeCodeAdapter: makeOc } = oc; makeOc(t, a2)`, direct `const { createOpencodeCodeAdapter } = require('./opencode-code-adapter'); createOpencodeCodeAdapter(t, a2)`, and require-bound namespace `const oc2 = require('./opencode-code-adapter'); const { createOpencodeCodeAdapter } = oc2; createOpencodeCodeAdapter(t, a2)`, when the census runs, then each file path is returned.
- **Unit (must-RED):** Given `const m = oc.createOpencodeCodeAdapter; m(t, a2)`, `const m2 = oc["createOpencodeCodeAdapter"]; m2(t, a2)`, and the chain `const m = oc.createOpencodeCodeAdapter; const n = m; n(t, a2)`, when the census runs, then each file path is returned.
- **Unit (must-RED):** Given `oc["createOpencodeCodeAdapter"](t, a2)` (double-quoted spelling) and `oc['createOpencodeCodeAdapter'](t, a2)` (single-quoted spelling), when the census runs, then each file path is returned.
- **Unit (must-PASS):** Given unrelated destructuring `const { other } = oc; other(t, a2)`, unrelated element access `oc["other"](t, a2)`, dynamic element access `oc[key](t, a2)`, and a destructuring without a call, when the census runs, then it returns no hits.
- **Unit (must-PASS):** Given the existing compliant route config, canonical allowed-path composition, allowed-basename subdirectory probe, and the real `server/` tree walk, when the census runs, then the allowed modules are skipped and the real-tree scan returns `[]`.
- **Deterministic verification:** `cd apps/web-platform && ./node_modules/.bin/vitest run test/opencode-credential-gauntlet.test.ts` exits 0 with all tests passing (baseline 13 passed); `cd apps/web-platform && ./node_modules/.bin/tsc --noEmit` passes when given enough time on a non-contended host (or CI's required `test` check is the authoritative gate).

## Risks & Mitigations

### Precedent-Diff (plan Deepen Phase 4.4)

The sibling AST census `apps/web-platform/test/approval/source-scan.ts` already uses the TypeScript compiler API for a namespace/alias scan: it classifies `ImportDeclaration` namespace imports, tracks aliases, flags `PropertyAccessExpression` members, and flags `ElementAccessExpression` with a string-literal property (`ts.isElementAccessExpression(node) && stringValue(node.argumentExpression) === ident`). This plan mirrors that node-type approach and its `stringValue` idea in a local, factory-specific helper instead of exporting a new shared helper; the difference is that `source-scan.ts` is a broader import/read census for approval code, while `findDirectCallSites` stays a call-site-only tripwire for `createOpencodeCodeAdapter`. No novel pattern is introduced.

- **Shape-envelope overclaim:** the test docstring and comment must not call the census "shape-complete"; residual shapes (including namespace-alias chains before destructuring) are named and the runtime brand re-check is called out. Mitigation: FR4 docstring update and AC.
- **False positives:** destructuring qualification is limited to tracked namespace/require sources, and member-assignment matching requires the exact factory name; any false positive in a future rename is cheap (a rename) versus a missed bypass. If the CTO rules broader source-agnostic detection is preferable (T1), the destructuring branch simplifies further without changing tests.
- **Test-only release path filter:** a merge touching `apps/web-platform/test/...` still matches `.github/workflows/web-platform-release.yml`'s `apps/web-platform/**` path filter on main; this plan does not narrow that workflow and does not claim no production workflow runs. Mitigation: state the existing path-filter behavior truthfully in the PR body; no infra apply or marketplace mirror is touched.
- **Typecheck timing:** the local `tsc --noEmit` exceeded 120s in this planning session; the implementation should run it with a longer timeout or rely on CI's required check if host load is high, and must not claim a passing typecheck without a completed run.
- **Decision placeholders:** T1 (destructuring source qualification), T2 (residual shapes out of scope), and the harness-review row in `knowledge-base/project/specs/feat-one-shot-14187-guard1-census-next-shapes/decision-challenges.md` carry `pending - assumed`; the CTO consult is owed on these rows and the parent pipeline must replace them with `Ruled by CTO agent, 2026-12-16: ...` before `work`.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present)

## References

- Issue: #14187
- Related: PR #14165 (merged OpenCode cloud sandbox harness), issue #14182 (closed fix-round-2 residuals), PR #14276 (this branch's auto-created draft WIP vehicle)
- ADR: [ADR-349-opencode-vendor-neutral-sandbox-engine.md](../../engineering/architecture/decisions/ADR-349-opencode-vendor-neutral-sandbox-engine.md)
- Review evidence: [review-seat-verification.md](../specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/review-seat-verification.md)
- Learnings: [2026-08-13 guard satisfiability](../learnings/2026-08-13-every-guard-i-shipped-was-satisfiable-by-a-guard-that-asserts-nothing.md), [2026-08-10 vacuous guard](../learnings/2026-08-10-a-guard-that-cannot-be-driven-red-is-vacuous-four-rounds-four-instances.md), [2026-10-30 lexer arms race](../learnings/2026-10-30-a-read-only-verifier-refused-the-store-its-producer-writes-and-its-census-was-a-lexer-arms-race.md), [2026-12-15 seam closure](../learnings/2026-12-15-seam-closure-enumerates-every-fabrication-path.md)
- Decision record: [decision-challenges.md](../specs/feat-one-shot-14187-guard1-census-next-shapes/decision-challenges.md)
