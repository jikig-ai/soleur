<!-- Adapted from mastra-ai/skills skills/mastra/references/embedded-docs.md, remote-docs.md, model-selection.md and migration-guide.md (Apache-2.0, Copyright (c) 2026 Kepler Software, Inc.), https://github.com/mastra-ai/skills at commit 3f7ff836aa30afdb8f87cd63469ee3ce2833dfeb. Modified by Soleur: merged into one file and rewritten; the network-calling provider-registry script is replaced by a lookup in the registry file the package ships. See plugins/soleur/NOTICE. -->

# Looking up Mastra APIs

Mastra's packages ship their own documentation, matched to the installed version. Read it before
writing or changing Mastra code. None of these steps sends anything off the machine except the
last-resort public docs read, which is a plain page fetch.

## 1. Installed docs

```bash
ls node_modules/@mastra/
ls node_modules/@mastra/core/dist/docs/references/
grep -rl "createScorer" node_modules/@mastra/*/dist/docs/references/
```

Each package has `dist/docs/SKILL.md` (an index with one line per page) and
`dist/docs/references/<category>-<topic>.md`, where the category is `docs`, `reference`, `guides`
or `integrations`. Read `SKILL.md` first to find the page, then the page itself.

| Package | Covers |
| --- | --- |
| `@mastra/core` | `Mastra` instance, agents, tools, workflows, memory API, `runEvals`, datasets and experiments |
| `@mastra/evals` | Built-in scorers, Quick Checks, the Vitest integration |
| `@mastra/memory` | Memory, threads, semantic recall, observational memory |
| `@mastra/libsql`, `@mastra/pg` | Storage backends |
| `mastra` (CLI) | `mastra dev`, `build`, `start`, `lint`, `init`, `create`; its Telemetry section |

In a monorepo, look in the `node_modules` of the package that depends on Mastra; a hoisted copy
at the repo root may be a different version.

## 2. Installed types and source

`dist/docs/assets/SOURCE_MAP.json` maps every export to its type definition:

```bash
grep '"Agent"' node_modules/@mastra/core/dist/docs/assets/SOURCE_MAP.json
```

Then read the `.d.ts` file it names for the exact options and JSDoc. When the docs and the types
disagree, the types describe what the installed code accepts.

## 3. Public docs (packages not installed)

Start from the index at [mastra.ai/llms.txt](https://mastra.ai/llms.txt), which lists every page.
Most pages also exist as plain markdown when `.md` is appended to the page path. Public docs track
the latest release and may be ahead of the project's version: check `package.json` before relying
on a newly documented feature. Never put project code, names or error text into a docs URL.

## Model ids

Model ids are `provider/model`. The package ships the provider and model list it was built with:

```bash
node -p "require('./node_modules/@mastra/core/dist/provider-registry.json').providers.anthropic.models"
```

Each entry under `providers` lists `models`, `deprecatedModels` and the `apiKeyEnvVar` the agent
reads (for example `ANTHROPIC_API_KEY`); the id is `<provider key>/<model>`. Check an id against this
file instead of guessing from memory or calling a registry service. The docs' examples and the
registry can spell ids differently; the registry is what the runtime accepts. Mastra can refresh
this list over the network at dev time; `MASTRA_OFFLINE=1` stops that.

## Upgrades

1. Record the current versions: `npm ls @mastra/core @mastra/evals @mastra/memory`.
2. Read the migration page for the target version in the public docs index.
3. Upgrade all `@mastra/*` packages together; mixed versions are a common source of type errors.
4. Re-read the installed docs for every API the type checker now flags, and fix call sites from
   those docs, not from memory.
5. Run the type check, the unit tests and the eval suites (see
   [testing-agents.md](./testing-agents.md)).
