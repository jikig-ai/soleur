# Stack Skills and Community Discovery Check

## Built-in stack skills (always runs)

Run this part on every plan, before the community check below and regardless of its skip condition.
It loads the skills Soleur ships for the project's stack so the plan, and the `soleur:work`
run that executes it, follow that stack's conventions.

**Step 0: Detect built-in stack skills** with Glob and Grep over `package.json` files, or the detector a
row names (ignore anything under `node_modules/`):

| Signature (any one) | Stack skill |
|---------------------|-------------|
| a `tsconfig.json` or `tsconfig.*.json` anywhere; or a `package.json` whose `dependencies` / `devDependencies` has a `"typescript":` key | `soleur:typescript-node` |
| `node "<plugin-root>/skills/ai-elements/scripts/detect-ai-chat.mjs" --dir "$(git rev-parse --show-toplevel)"` prints `AI_CHAT_SCREEN=yes`, `reason=no-ai-sdk` (React or Next.js without the AI SDK yet) or no line (unknown), or the plan creates a new React or Next.js app, AND the feature builds or changes an AI chat or agent screen (read the feature description; the detector does not). Also write `Load skill soleur:ai-elements before writing any chat or agent UI.` as the first task of the Implementation Phases, and record the detector line and the decision in `## Research Insights` | `soleur:ai-elements` |
| `bash "<plugin-root>/skills/nextjs-react/scripts/detect-nextjs-react.sh" "$(git rev-parse --show-toplevel)"` prints `stack=nextjs` or `stack=react`, or exits non-zero other than 127 (unknown counts as a match) | `soleur:nextjs-react` |
| `Gemfile` + `config/routes.rb` at the root | `soleur:dhh-rails-style` |

`<plugin-root>` is the prefix of the path this file was read from, cut at its last `/skills/` (this
file is Read, so `${CLAUDE_PLUGIN_ROOT}` is not substituted here). It must be an absolute path; if
you cannot name one, skip this row and say so. A `No such file` error or exit 127 means the path is
wrong, not that detection failed: fix `<plugin-root>` and rerun.

For each matched skill:

1. Read its `SKILL.md` and apply it to the plan: module layout, strictness settings, tests, docs,
   and the formatter/linter commands the plan's verification steps should run (the skill's own
   precedence rule applies — the project's existing tooling wins). For `soleur:nextjs-react`, apply
   its "When planning" section, and only to work inside the app directories the detector reports.
2. Write a `## Stack Skills` section into the plan, one bullet per matched skill, `- soleur:<name>`
   (here, a TypeScript Next.js app):

   ```markdown
   ## Stack Skills

   - soleur:typescript-node
   - soleur:nextjs-react
   ```

   `soleur:work` loads every skill listed there before writing code, and passes the list to any
   subagent it spawns. Only skills named in the Step 0 table belong there; work ignores any other
   name. Omit the section when no signature matches.

## Community discovery (conditional)

After local research completes, check whether the project uses a stack not covered by built-in agents. If so, offer to install community agents from trusted registries.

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

**Skip condition (community steps 1–4 only):** If no uncovered stacks are detected, skip steps 1–4 with no output. The built-in stack-skills step above still runs.
