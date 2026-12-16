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
| T1 destructuring source qualification: tracked namespace/require sources (`import * as`, `import = require`, `const ns = require`, direct `require`) versus source-agnostic flagging of every binding pattern keyed `createOpencodeCodeAdapter` | technical | pending - assumed: source-qualified per the issue wording (track namespace-import bindings and flag destructuring from namespace/require sources), which avoids false positives on unrelated objects while covering the named shapes; namespace-alias chains before destructuring remain a named residual. CTO consult owed |
| T2 scope boundary for residual shapes (`.call`/`.apply`/`.bind`, dynamic computed keys, parenthesized callees, re-export indirection): leave out and record residual versus include in this change | technical | pending - assumed: leave out of this test-only change and name as residual beside the guard; the spawn-time branded-verdict re-check remains the runtime mitigation. CTO consult owed |
| T3 brand-survival threshold `none` for a test-only AST census extension with no runtime, credential, or tenant-data surface change | taste | assumed: none - no user-facing artifact or exposure vector changes and the runtime brand re-check is unchanged |
| T4 depth-1 harness review: inline sequential-fallback review versus an independent plan-review/domain/CTO panel before implementation | technical | pending - assumed: proceed with inline sequential-fallback review and disclose it in the plan for this small test-only change; CTO consult owed on T1, T2 and T4 before work |
