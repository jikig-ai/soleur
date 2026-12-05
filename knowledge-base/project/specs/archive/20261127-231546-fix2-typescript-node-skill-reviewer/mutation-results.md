# Guard 1 mutation results — TypeScript reviewer selection

Run 2026-11-26 on sandbox copies (the worktree was never mutated). Each row restored from a pristine
copy and asserted the mutation landed (`cmp` against the pristine file) before running the suite.

Control: `fix-round-seats.test.sh` 54 passed, 0 failed (54 assertions); `review-tier-parity.test.ts`
13 pass.

| Row | Mutation | Suite | Result | First failing row |
|---|---|---|---|---|
| M1 | drop `tsx` from `TS_RE` | fix-round-seats | KILLED | TypeScript path components/button.tsx selects typescript-reviewer |
| M2 | TS arm adds nothing | fix-round-seats | KILLED | unmatched source emits EXACTLY code-quality + typescript + semgrep |
| M3 | path loop stops after the first path | fix-round-seats | KILLED | test file + migration yields BOTH (also the TS mixed rows) |
| M4 | `TS_RE` widened to match `.rb` | fix-round-seats | KILLED | Ruby diff does NOT select typescript-reviewer |
| M5 | edit only the workflow `hasTypeScript` regex | review-tier-parity | KILLED | MECHANICAL_SURFACE_RE copies byte-identical; hasTypeScript selects |
| M5b | delete the workflow `conditionalDimensions` dispatch | review-tier-parity | KILLED | hasTypeScript … gates the typescript dimension |
| M6 | TS arm sets `area=1` | fix-round-seats | KILLED | unmatched source emits code-quality floor |
| M7 | remove the `typescript)` `dim_to_leaf` arm | fix-round-seats | KILLED | dimension key 'typescript' normalizes to typescript-reviewer |
| H1 | harness: invert the Ruby-row assertion | fix-round-seats | KILLED | Ruby diff does NOT select typescript-reviewer |

Axes not mutated: the review SKILL.md block 14 prose (prose path, no executable test; it calls the
same script the suite tests).

## Review round additions (2026-11-27)

| Row | Mutation | Suite | Result |
|---|---|---|---|
| H-1 | drop the work Phase 1 `## Stack Skills` clause | stack-skills-handoff | KILLED |
| H-2 | point Step 0 at a non-existent skill | stack-skills-handoff | KILLED |
| H-3 | drop the fan-out `STACK SKILLS:` line | stack-skills-handoff | KILLED |
| H-4 | restore plan §1.5 "Skip if no uncovered stacks detected" | stack-skills-handoff | KILLED |
| H-5 | rename the `format-check` role row | stack-skills-handoff | KILLED |
| W-1 | comment out `if (t.hasTypeScript) dims.push('typescript')` | review-tier-parity (executing) | KILLED |
| W-2 | comment out the `typescript` DIMENSIONS entry | review-tier-parity (executing) | KILLED |
