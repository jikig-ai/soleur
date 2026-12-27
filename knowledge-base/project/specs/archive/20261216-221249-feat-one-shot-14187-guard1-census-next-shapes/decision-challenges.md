# Decision Challenges — feat-one-shot-14187-guard1-census-next-shapes

Planning for issue #14187 on a depth-1 OpenCode harness (no subagent spawn). The
technical rows below were ruled by `soleur:engineering:cto` on 2026-12-16
(T1/T2/T4 at plan time; T2-r after the review structural-enumeration seat).
No operator question was raised (all items are technical or taste, none is an
operator-only category).

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 destructuring source qualification: tracked namespace/require sources (`import * as`, `import = require`, `const ns = require`, direct `require`) versus source-agnostic flagging of every binding pattern keyed `createOpencodeCodeAdapter` | technical | Ruled by CTO agent, 2026-12-16: flag every ObjectBindingPattern binding keyed createOpencodeCodeAdapter source-agnostically; do not gate destructuring detection on tracked namespace/require sources - consistent with the existing name-based property-access posture, subsumes alias chains before destructuring, the exact factory key does not collide in server/, and the spawn-time branded-verdict re-check denies spawn regardless of census shape |
| T2 scope boundary for residual shapes (`.call`/`.apply`/`.bind`, dynamic computed keys, parenthesized callees, re-export indirection): leave out and record residual versus include in this change | technical | Ruled by CTO agent, 2026-12-16: leave these out of this test-only change and record them as named residuals beside the guard - the issue names three shapes and no residual bypasses the denySpawn/isOpencodeRouteVerdict runtime control |
| T2-r structural-enumeration residual scope (amends T2): close cheap syntactic shapes inline (assignment-expression aliases, parameter/nested ObjectBindingPattern bindings, initializer/callee wrappers, template-literal element access, new/tagged-template callees) and expand residual list for dataflow paths versus keep code unchanged with contract-only residual expansion | technical | Ruled by CTO agent, 2026-12-16: hybrid - close SE-1/SE-2/SE-3/SE-5/SE-6 inline in the test visitor (including parenthesized callees via the unwrap helper), and name remaining dataflow-shaped paths (holder indirection via object properties, array elements, class fields, for-of; destructuring-assignment ObjectLiteralExpression LHS; dynamic computed keys; .call/.apply/.bind; re-export indirection) in docstring and Guard Contract beside the spawn-time branded-verdict re-check - test-only one-file diff, runtime brand check verified intact at opencode-code-adapter.ts:379-382, opencode-route-config.ts:362, agent-engine-adapter-composition.ts:41; holder dataflow stays out |
| T3 brand-survival threshold `none` for a test-only AST census extension with no runtime, credential, or tenant-data surface change | taste | assumed: none - no user-facing artifact or exposure vector changes and the runtime brand re-check is unchanged |
| T4 depth-1 harness review: inline sequential-fallback review versus an independent plan-review/domain/CTO panel before implementation | technical | Ruled by CTO agent, 2026-12-16: proceed with inline sequential-fallback planning review disclosed as Reviewed-Coverage: sequential-fallback and rely on the pipeline session's Step 4 independent review seats - sanctioned depth-1 adaptation and the product diff is one test file |
