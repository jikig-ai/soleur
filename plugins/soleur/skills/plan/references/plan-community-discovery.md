# Community Discovery Check (Conditional)

After local research completes, check whether the project uses a stack not covered by built-in agents. If so, offer to install community agents from trusted registries.

**Step 0: Built-in stack skills (always runs, before the community steps).** Soleur ships skills for some stacks. For each row, run its signature check from the project root:

| Skill | Signature | Matches when |
|-------|-----------|--------------|
| `soleur:nextjs-react` | `bash "${CLAUDE_PLUGIN_ROOT}/skills/nextjs-react/scripts/detect-nextjs-react.sh" .` (pass the app directory instead of `.` when the app sits more than two levels deep) | stdout has `stack=nextjs` or `stack=react` |

Plugin root: this file is Read, not delivered by the skill loader, so `${CLAUDE_PLUGIN_ROOT}` above is not replaced for you. The root is the prefix of the path this file was read from, cut at its last `/skills/` — never a directory inside the checked-out repository.

For each match, load the skill with the Skill tool and apply its planning section. Then write a `## Stack Skills` section into the plan with one bullet per matching skill, key facts on the same line: `- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web)`. When the feature clearly touches no path under the reported app directories (a judgement, recorded as such), write a plain line `Detected, not in scope: soleur:nextjs-react (stack=…; app_dirs=…)` instead of a bullet, so `soleur:work` does not load it. With no match, write `- none`. A signature check that exits non-zero or prints no `stack=` line is unknown, not a no-match: write `- soleur:<name> (detection unknown: <first stderr line>)` and continue. `soleur:work` loads the skills this section lists.

**Step 1: Detect project stacks** using file-signature heuristics:

| Files Present | Detected Stack |
|---------------|---------------|
| `pubspec.yaml` + `*.dart` | flutter |
| `Cargo.toml` + `*.rs` | rust |
| `mix.exs` + `*.ex` | elixir |
| `go.mod` + `*.go` | go |
| `Package.swift` + `*.swift` | swift |
| `build.gradle` + `*.kt` | kotlin |
| `composer.json` + `*.php` | php |

Run Glob checks for each stack's signature files. Stacks already covered by built-in agents (Rails, TypeScript, general security/architecture) are excluded.

**Step 2: Check for coverage gaps** by searching agent frontmatter:

```bash
# Replace <detected_stack> with the actual stack name, e.g.:
grep -rl "stack: flutter" plugins/soleur/agents/ 2>/dev/null
```

If any agent file has a matching `stack:` field, that stack is covered -- skip it. Collect uncovered stacks.

**Step 3: Spawn soleur:engineering:discovery:agent-finder** if any gaps exist:

```
Task soleur:engineering:discovery:agent-finder: "Detected stacks: [list]. Uncovered stacks: [list].
Search registries for community agents/skills matching these uncovered stacks
and present suggestions for user approval."
```

**Step 4: Handle results.** After soleur:engineering:discovery:agent-finder returns:

- If artifacts were installed: announce "Installed N community artifacts for [stacks]. They will be available in subsequent commands."
- If all suggestions were skipped: continue silently.
- If soleur:engineering:discovery:agent-finder failed (network errors): continue silently. Discovery must never block planning.

**Skip condition:** If no uncovered stacks are detected, skip Steps 1-4 with no output. Step 0 always runs.
