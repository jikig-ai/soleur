# Verification: fix2-nextjs-react-skill

Evidence for the plan's AC2 and AC7, recorded so `soleur:ship` can fold it into the PR body.

## AC2: detector suite and mutation battery

`bash plugins/soleur/skills/nextjs-react/test/detect-nextjs-react.test.sh` →
`=== detect-nextjs-react: 38 passed, 0 failed (38/38 cases ran) ===` (after the review design pass removed `next_agent_rules` and its three cases).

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
| H-a | suite verdict without the `FAIL` check, against a broken detector | 1 | KILLED |

Row 15 first ran as "stdin branch disabled" and SURVIVED: the mutant was equivalent, because
`cat -- -` already reads stdin. The redundant branch was removed and the row re-targeted at the
read itself.

Axes not mutated: the error-path messages (asserted by substring, not mutated) and the
`next_bundled_docs` path string. The former row 16 (agent-rules loop limited to the root) was
dropped with the `next_agent_rules` key it tested.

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

`bun test plugins/soleur/test/review-nextjs-react-dimension.test.ts` → 7 pass, 0 fail. The suite
extracts and runs the real `conditionalDimensions` and `nextjsReactTrigger` from
`review.workflow.js`. After the review design pass the decision moved into code: the classify agent
copies the detector's last line into `nextjsReactLine` and `nextjsReactTrigger()` decides (a missing
or failed detector falls back to the extension half of the predicate). Mutations applied to the
workflow (restored byte-for-byte after each row): control rc=0; push line deleted; push gated on
`antiSlop`; the `triggers.nextjsReact = nextjsReactTrigger(…)` wiring line deleted; the trigger
ignoring a `false` verdict; ignoring a `true` verdict; fallback always true; fallback regex without
`.tsx`; `nextjsReactLine` removed from `required`; prompt bullet without `--changed-files`; lens given
an `agentType`; lens naming a missing checklist — all eleven KILLED (rc=1). The workflow body passes
the wrapped syntax check (`new AsyncFunction(src)` with `export` stripped).

## Review panel round (supersedes the counts above)

After the full review panel, the suites and batteries were re-run on the fixed tree.

- Detector suite: `=== detect-nextjs-react: 68 passed, 0 failed (68/68 cases ran) ===`. The 30 new
  rows close every surviving mutant the test-design seat named (D1-D17), plus the security seat's
  shapes (CRLF list, git-quoted path, newline directory name escaping the project) and the new
  relevance entries (lockfile, `.env*`, `.less`). Against the PANEL_SHA detector the new suite
  fails 7 rows; against the fixed one it passes all 68.
- Detector battery A (`mutate.py`, original rows re-anchored): rows 1-13, 15 and H-a KILLED. Row 14
  ("newline flattening removed") became an equivalent mutant once `declares_dep` moved to a bash
  regex (its `[[:space:]]` matches CR and LF), so the flattening was deleted and the row dropped.
- Detector battery B (`mutate_det3.sh`, against a scratch copy via `DETECTOR=`): control green; 22
  rows (D1, D2, D3, D4, D6, D7, D8, D9, D10, D11, D13, D14, D15, D16, D16b, D17, CR strip, quote
  strip, whitespace/control skip, NUL split, lockfiles, `.env`) all KILLED.
- Dimension suite: `bun test plugins/soleur/test/review-nextjs-react-dimension.test.ts` → 16 pass,
  0 fail. Workflow battery (`mutate_wf3.sh`, in place, restored byte-for-byte after each row):
  control green; 25 rows all KILLED, including the test-design seat's W1, W2, W4, W5, W7, W8, W9,
  W10 and W11, the PR-mode and stack=-pairing rules, first-occurrence parsing and the scope filter.
- Fix round (inline, LIGHT MODE): the agent-native and security fix-round findings were applied
  (strict four-line parse, directory-name allowlist under `LC_ALL=C`, symlinked `package.json`
  refused, 1 MiB read cap, self-edit guard, PR-mode fall-through). Detector suite 71/71 (3 new rows
  fail against PANEL_SHA); dimension suite 17/17. Supplemental batteries `mutate_wf4.sh` (11 rows)
  and `mutate_det4.sh` (3 rows): all KILLED except one equivalent mutant (bash expands `$()` inside
  an unquoted `[[ =~ ]]` regex word, so "admit `$()`" equals the original). Rows of `mutate_wf3.sh`
  that targeted the replaced parse/trigger code no longer land and are superseded by `mutate_wf4.sh`.
- Not mutated: D12 (stdin forced true) is covered by the stdin `false` row; D18 (empty
  `--changed-files` value) by its own error row.
