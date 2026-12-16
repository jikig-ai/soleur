# Decision Challenges — feat-one-shot-14187-guard1-census-next-shapes

Planning for issue #14187 on a depth-1 OpenCode harness (no subagent spawn). The
technical rows below carry `pending - assumed` placeholders per
`technical-ruling-delegation.md`: the `soleur:engineering:cto` consult is owed
and the parent pipeline must replace each placeholder with
`Ruled by CTO agent, 2026-12-16: <decision> - <rationale>` before `work`.
No operator question was raised (all items are technical or taste, none is an
operator-only category).

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 destructuring source qualification: tracked namespace/require sources (`import * as`, `import = require`, `const ns = require`, direct `require`) versus source-agnostic flagging of every binding pattern keyed `createOpencodeCodeAdapter` | technical | Ruled by CTO agent, 2026-12-16: flag every ObjectBindingPattern binding keyed createOpencodeCodeAdapter source-agnostically; do not gate destructuring detection on tracked namespace/require sources - consistent with the existing name-based property-access posture, subsumes alias chains before destructuring, the exact factory key does not collide in server/, and the spawn-time branded-verdict re-check denies spawn regardless of census shape |
| T2 scope boundary for residual shapes (`.call`/`.apply`/`.bind`, dynamic computed keys, parenthesized callees, re-export indirection): leave out and record residual versus include in this change | technical | Ruled by CTO agent, 2026-12-16: leave these out of this test-only change and record them as named residuals beside the guard - the issue names three shapes and no residual bypasses the denySpawn/isOpencodeRouteVerdict runtime control |
| T3 brand-survival threshold `none` for a test-only AST census extension with no runtime, credential, or tenant-data surface change | taste | assumed: none - no user-facing artifact or exposure vector changes and the runtime brand re-check is unchanged |
| T4 depth-1 harness review: inline sequential-fallback review versus an independent plan-review/domain/CTO panel before implementation | technical | Ruled by CTO agent, 2026-12-16: proceed with inline sequential-fallback planning review disclosed as Reviewed-Coverage: sequential-fallback and rely on the pipeline session's Step 4 independent review seats - sanctioned depth-1 adaptation and the product diff is one test file |
