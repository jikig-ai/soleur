# Verification: fix2-nextjs-react-skill

Evidence for the plan's AC2 and AC7, recorded so `soleur:ship` can fold it into the PR body.

## AC2: detector suite and mutation battery

`bash plugins/soleur/skills/nextjs-react/test/detect-nextjs-react.test.sh` →
`=== detect-nextjs-react: 41 passed, 0 failed (41/41 cases ran) ===`.

Mutation battery (2026-11-26): each row edits a copy of the detector under `/var/tmp`, asserts the
edit landed (anchor occurs exactly once, mutant differs from the source), and runs the suite with
`DETECTOR=<mutant>`. The control row runs the unmutated detector and must be green, or the battery
is void.

| # | Mutation | Suite rc | Result |
|---|---|---|---|
| 0 | control (unmutated) | 0 | GREEN |
| 1 | `declares_dep` always returns 1 | 1 | KILLED |
| 2 | `has_next_config` checks only `.js` | 1 | KILLED |
| 3 | enumeration stops at the root | 1 | KILLED |
| 4 | enumeration keeps only the first matching dir | 1 | KILLED |
| 5 | `node_modules` prune removed | 1 | KILLED |
| 6 | key regex loosened (unquoted) | 1 | KILLED |
| 7 | precedence inverted (React checked first) | 1 | KILLED |
| 8 | `stack=` line hardcoded to `nextjs` | 1 | KILLED |
| 9 | `in_app_dir` prefix without the trailing `/` | 1 | KILLED |
| 10 | `.tsx` removed from the review extensions | 1 | KILLED |
| 11 | `is_web_react` ignores `react-native` / `expo` | 1 | KILLED |
| 12 | `examples` prune removed | 1 | KILLED |
| 13 | workspace-tooling drop ignores router dirs | 1 | KILLED |
| 14 | newline flattening removed from `declares_dep` | 1 | KILLED |
| 15 | changed-files list replaced by `/dev/null` | 1 | KILLED |
| 16 | agent-rules check limited to the root | 1 | KILLED |
| H-a | suite verdict without the `FAIL` check, against a broken detector | 1 | KILLED |

Row 15 first ran as "stdin branch disabled" and SURVIVED: the mutant was equivalent, because
`cat -- -` already reads stdin. The redundant branch was removed and the row re-targeted at the
read itself.

Axes not mutated: the error-path messages (asserted by substring, not mutated) and the
`next_bundled_docs` path string.

## AC7: verbatim-overlap check

Upstream files fetched at the pinned commits (`vercel-labs/agent-skills` `5a37a63`:
`react-best-practices` SKILL.md + AGENTS.md, `composition-patterns` SKILL.md + AGENTS.md,
`web-design-guidelines` SKILL.md; `vercel-labs/web-interface-guidelines` `434b7f9` `command.md`;
`vercel/next.js` `cf73f8c`: the six `skills/*/SKILL.md`, `ai-agents.mdx`, `agentRules.mdx`,
`03-eslint.mdx`). Every run of 8 consecutive words (case-folded, punctuation-insensitive) in
`plugins/soleur/skills/nextjs-react/**` was compared against them.

Result: 6 shared 8-word runs, all inside the `eslint.config.mjs` snippet copied from the Next.js
docs `03-eslint.mdx` (MIT License, Copyright (c) 2025 Vercel, Inc.); the licence, copyright line and
source URL are written next to the snippet in `SKILL.md` and recorded in `upstream-sources.md`. No
other overlap.

## AC5: workflow dimension test and its mutation battery

`bun test plugins/soleur/test/review-nextjs-react-dimension.test.ts` → 5 pass, 0 fail. The suite
extracts and runs the real `conditionalDimensions` from `review.workflow.js`. Mutations applied to the
committed workflow (restored byte-for-byte after each row): control rc=0; push line deleted, push
gated on `antiSlop`, `nextjsReact` removed from `required`, prompt bullet without `--changed-files`,
lens given an `agentType`, lens naming a missing checklist — all six KILLED (rc=1). The workflow body
also passes the wrapped syntax check (`new AsyncFunction(src)`).
