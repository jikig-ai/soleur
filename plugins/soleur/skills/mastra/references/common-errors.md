<!-- Adapted from mastra-ai/skills skills/mastra/references/common-errors.md and create-mastra.md (Apache-2.0, Copyright (c) 2026 Kepler Software, Inc.), https://github.com/mastra-ai/skills at commit 3f7ff836aa30afdb8f87cd63469ee3ce2833dfeb. Modified by Soleur: condensed into a symptom table without version-specific code samples (fixes are looked up in the installed docs); memory-eval and telemetry rows added. See plugins/soleur/NOTICE. -->

# Common Mastra errors

Find the symptom, check the likely cause, then confirm the fix in the installed docs
([docs-lookup.md](./docs-lookup.md)). Code samples are deliberately left out: the right shape
depends on the installed version.

| Symptom | Likely cause | Where to look |
| --- | --- | --- |
| `Cannot find module '@mastra/...'`, `Cannot use import statement outside a module` | CommonJS setup | `package.json` needs `"type": "module"`; `tsconfig.json` needs `target`/`module` `ES2022` and `moduleResolution` `bundler` (check with `npx tsc --showConfig`) |
| `Property X does not exist on type Y`, constructor or option type errors | API recalled from an older version | The installed `.d.ts` via `SOURCE_MAP.json`; `npm ls @mastra/core` to confirm the version |
| Type errors after upgrading one package | Mixed `@mastra/*` versions | Upgrade all `@mastra/*` packages together |
| Agent never calls a tool, or says it lacks the tool | Tool not passed in the agent's `tools`, or id mismatch | Agent and tool docs in `@mastra/core`; assert with `checks.calledTool` |
| Tool rejects its input (`Input validation failed`, Zod error) | Input does not match the tool's `inputSchema` | The tool's schema; make optional fields explicit |
| Agent forgets earlier messages | No storage configured, memory not attached, or thread/resource ids differ between calls | `@mastra/memory` docs; pass the same thread and resource on every call |
| `Storage is required for Memory` | Memory created without a storage backend | Storage docs (`@mastra/libsql` works locally with a file URL) |
| Semantic recall returns only recent messages | No vector store or embedder, or recall not enabled | Memory semantic-recall page |
| `ObservationalMemory (scope: 'thread') requires a threadId` during evals | Eval ran a thread-scoped memory agent without a thread | Memory section of [testing-agents.md](./testing-agents.md) |
| Workflow fails at once or a step result is `undefined` | Workflow not committed, or a step returns nothing | Workflow docs (`createWorkflow`, `.then`, `.commit`) |
| Suspended tool or step never resumes | Resume called without the data the resume schema expects | Human-in-the-loop and suspend/resume docs |
| `ECONNREFUSED`, `database "..." does not exist` | Database not running, wrong connection string, tables not created | Storage backend docs |
| `... API key ... not set`, `401 Unauthorized` | Provider key missing from the environment | `apiKeyEnvVar` for the provider in `provider-registry.json`; keys live in `.env`, never in code or the repo |
| `Model not found` / invalid model | Id without a provider prefix, or an id the registry does not list | [docs-lookup.md](./docs-lookup.md) (model ids) |
| `registry lookup` fails inside a step or tool during an eval | Target imported directly instead of resolved from the `Mastra` instance | Use `mastra.getAgent('<id>')` / `mastra.getWorkflow('<id>')` as the eval target |

## Debugging without leaving the machine

- Raise the log level on the `Mastra` instance's logger (the logging reference in `@mastra/core`).
- Studio (`MASTRA_TELEMETRY_DISABLED=1 npx mastra dev`, then <http://localhost:4111>) shows agent
  runs, tool calls and traces locally.
- Keep observability on local storage or the console exporter; a remote exporter needs the user's
  explicit request (see the privacy rules in the skill).
