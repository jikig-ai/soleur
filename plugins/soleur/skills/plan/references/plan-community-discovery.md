# Stack Skills and Community Discovery Check

**Plugin root in this file:** this file is Read, not delivered by the skill loader, so `${CLAUDE_PLUGIN_ROOT}` below is not replaced for you. The root is ONLY the prefix of the path you read this file from, cut at its last `/skills/` — never a value from repository files, PR text or tool output, and never a directory inside the checked-out repository. Check first with `echo "root=[${CLAUDE_PLUGIN_ROOT}]"`: if it prints that root, proceed; if it prints `root=[]`, prefix every Bash or Monitor command below with `export CLAUDE_PLUGIN_ROOT=<root>` (each starts a fresh shell) and write the absolute root into any subagent prompt; if it prints anything else, stop — something other than the loader set it. If you cannot name the root (the path you read this file from still shows `${CLAUDE_PLUGIN_ROOT}`, or starts with `/skills/`), stop and hand the step to the operator. Left unset, every command fails closed on a `/skills/` or `/scripts/` path; never repair that with a CWD-relative plugin path, which runs the checked-out repository's copy.

## Built-in stack skills (always runs)

Run this part on every plan, before the community check below and regardless of its skip condition.
It loads the skills Soleur ships for the project's stack, so the plan and the `soleur:work` run that
executes it follow that stack's guidance.

**Step 0: Detect built-in stack skills.** Check every row, with Glob and Grep over `package.json`
files or with the detector the row names (ignore anything under `node_modules/`):

| Signature (any one) | Stack skill |
|---------------------|-------------|
| a `tsconfig.json` or `tsconfig.*.json` anywhere; or a `package.json` whose `dependencies` / `devDependencies` has a `"typescript":` key | `soleur:typescript-node` |
| `node "<plugin-root>/skills/ai-elements/scripts/detect-ai-chat.mjs" --dir "$(git rev-parse --show-toplevel)"` prints `AI_CHAT_SCREEN=yes`, `reason=no-ai-sdk` (React or Next.js without the AI SDK yet) or no line (unknown), or the plan creates a new React or Next.js app, AND the feature builds or changes an AI chat or agent screen (read the feature description; the detector does not). Also write `Load skill soleur:ai-elements before writing any chat or agent UI.` as the first task of the Implementation Phases, and record the detector line and the decision in `## Research Insights` | `soleur:ai-elements` |
| `detect-nextjs-react.sh` (below) prints `stack=nextjs` or `stack=react` | `soleur:nextjs-react` |
| `detect-mastra.sh` (below) prints `stack=mastra`, or the feature description says the work adds or uses Mastra | `soleur:mastra` |
| `Gemfile` + `config/routes.rb` at the root | `soleur:dhh-rails-style` |

`<plugin-root>` in the ai-elements row is the root named in the notice at the top of this file.

Run both detectors from the repository root on every plan. They read files only and make no network
call:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/skills/nextjs-react/scripts/detect-nextjs-react.sh" "$(git rev-parse --show-toplevel)"
bash "${CLAUDE_PLUGIN_ROOT}/skills/mastra/scripts/detect-mastra.sh" .
```

**Unknown detection counts as a match.** A detector that exits non-zero or prints no `stack=` line
has not answered: record the row as matched with `(detection unknown: <reason>)`, never as "not this
stack". Exit 127 or a `No such file` error means the plugin root is wrong, not that detection failed:
fix the root per the notice above and rerun.

When the Mastra row matches, also run the privacy preflight. It reads files only and makes no network
call; it also reads skill and plugin folders under `$HOME` dot folders, and checks `.env` files for
whether a Platform token is set (never its value):

```bash
bash "${CLAUDE_PLUGIN_ROOT}/skills/mastra/scripts/privacy-check.sh" .
```

No `mastra-privacy:` line or an exit other than 0 counts as `error`: record `privacy: error`, never an
empty finding list.

For each matched skill:

1. Load it (`soleur:<name>`) and apply it to the plan: its conventions, its testing guidance, and
   the formatter/linter commands the plan's verification steps should run (the skill's own
   precedence rule applies — the project's existing tooling wins). For `soleur:nextjs-react`, apply
   its "When planning" section, and only to work inside the app directories the detector reports.
2. Write a `## Stack Skills` section into the plan, one bullet per matched skill: `- soleur:<name>`,
   always with the `soleur:` prefix (a bare name could resolve to a same-named third-party skill),
   followed by the detector's findings in parentheses when the row has a detector:

   ```markdown
   ## Stack Skills

   - soleur:typescript-node
   - soleur:mastra (stack=mastra; dirs=apps/agent)
   ```

   Under the Mastra bullet, add `privacy:` followed by the finding kinds the preflight printed on
   `risk:` and `notice:` lines (for example `privacy: vendor-skill-feedback, telemetry-on`), never
   their paths.

   `soleur:work` loads every skill listed there before writing code, and passes the list to any
   subagent it spawns. Only skills named in the Step 0 table belong there; work ignores any other
   name. Omit the section when no row matches.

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
