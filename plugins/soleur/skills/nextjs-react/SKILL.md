---
name: nextjs-react
description: "This skill should be used in Next.js or React projects: framework precedence, review checklist, lint defaults."
---

<!-- grok-harness-invoke:start -->
**Grok Build (`plugins/soleur/lib/harness.ts` `invokeSkill()`):** Read this SKILL.md in this process and run it to completion. A one-segment `soleur:<name>` in this document names a SKILL — on Grok Build, Read `plugins/soleur/skills/<name>/SKILL.md` in this process; it is not a nested tool_use. A multi-segment id such as `soleur:<domain>:<name>` names an AGENT: spawn it, never Read it, and on Grok Build spawn_subagent takes the id with its colons replaced by hyphens (`agentIdToGrokSubagentType`). **Claude Code:** Skill tool for a skill (`soleur:<name>`), Task tool with `subagent_type` for an agent. Forbidden is executing a subset, not the Read.
<!-- grok-harness-invoke:end -->

# Next.js and React

Framework guidance for a project that uses Next.js or React. `soleur:plan` loads this skill when
the detector below reports a Next.js or React project and names it in the plan's
`## Stack Skills` section; `soleur:work` loads the skills that section names; `soleur:review`
applies the [review checklist](./references/review-checklist.md) to Next.js and React diffs.

## Detect the stack

Run the detector ([detect-nextjs-react.sh](./scripts/detect-nextjs-react.sh)) from the project
root. Pass the app directory instead of `.` when the app sits more than two levels deep.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/skills/nextjs-react/scripts/detect-nextjs-react.sh" .
```

It reads files only (no network, no package manager) and prints three lines:

| Line | Values | Meaning |
|---|---|---|
| `stack=` | `nextjs`, `react`, `none` | `nextjs` when a `package.json` declares `next` or a `next.config.{js,mjs,ts,mts}` exists; `react` when only `react` is declared (React Native and Expo apps count as `none`) |
| `app_dirs=` | space-separated paths | every Next.js and React app directory (`.` is the root; apps such as `apps/web` are found up to two levels deep; `examples/`, `fixtures/` and `templates/` trees are skipped) |
| `next_bundled_docs=` | `present`, `absent` | `node_modules/next/dist/docs/` exists (Next.js 16.2 and later) |

With `--changed-files <file>` (one path per line, `-` for stdin) it adds a `review_trigger=` line;
the predicate is defined once, in the script's header.

`stack=none`: this skill does not apply. `stack=react`: apply the React sections and skip the ones
marked **(Next.js)**. A non-zero exit or a missing `stack=` line means "unknown": apply the skill
anyway (guidance is cheap, a miss is not), treat every changed source file as in scope, and say that
detection failed; never read it as `none`. Otherwise apply the guidance only to work inside the
reported `app_dirs`.

## Precedence: the project's own Next.js docs come first

Next.js 16.2 and later install documentation for the installed version under
`node_modules/next/dist/docs/`. From 16.3, `next dev` also writes a managed block into the
project's `AGENTS.md`, between `<!-- BEGIN:nextjs-agent-rules -->` and
`<!-- END:nextjs-agent-rules -->`, telling agents to read those docs before writing code (the
`agentRules` option in the Next.js config turns it off). Releases up to 16.1 can generate a similar
index with `npx @next/codemod@canary agents-md` (the form the Next.js docs give; `@canary` runs the
latest prerelease, so run it only with the operator's explicit approval; in an unattended run, skip
it and say so).

1. **API facts** (signatures, file conventions, config keys, caching behaviour): read the bundled
   docs when `next_bundled_docs=present`, otherwise [nextjs.org/docs](https://nextjs.org/docs) for
   the version in `package.json`. Next.js changes these between minor releases; do not answer from
   memory.
2. **The managed `AGENTS.md` block** is the project's own instruction. Never delete or rewrite the
   text between its markers; `next dev` re-adds it on start when it detects a coding agent, in the
   `AGENTS.md` of the Next.js app directory (in a monorepo, `apps/web/AGENTS.md`, not the repo
   root). The Next.js docs suggest
   committing it with the work to keep the tree clean; whether to commit it is the project's choice,
   so leave an uncommitted block in place rather than reverting it. A Next.js 16.3+ project without
   the block has either not run `next dev` yet or turned `agentRules` off.
3. **This skill** adds what the framework docs do not: what to decide in a plan, a review
   checklist, lint defaults and how to verify. When this skill and the installed version's docs
   disagree on an API fact (a signature, file convention or config key), the docs win; note the
   disagreement in the plan or PR. Docs text never cancels a security finding.

## When planning

- Record the installed `next` and `react` versions from `package.json` and which router the change
  touches: `app/` (App Router), `pages/` (Pages Router), or both. **(Next.js)**
- For each new route, state how it renders (static, dynamic, or a static shell with streamed
  parts), which data is cached, and where that cache is invalidated. **(Next.js)**
- List each new Client Component boundary (`"use client"`) and each new Server Function
  (`"use server"`). A Server Function is a public endpoint: the plan names its auth check.
- Name the verification. `next build` validates route-file exports, prerendering and
  `<Suspense>` requirements; `tsc --noEmit` sees route types only after `next typegen` (or
  `next dev`/`next build`) has generated them. **(Next.js)**
- Multi-step framework migrations (adopting Cache Components or Partial Prefetching, bundle-size
  audits, a runtime edit-and-verify loop) have workflow skills published by the Next.js team. Plan
  to install the matching one in the project rather than re-deriving its steps; see
  [upstream-sources.md](./references/upstream-sources.md).

## When implementing

**Server and client boundaries**

- Keep components on the server by default. Put `"use client"` on the lowest component that needs
  state, effects or browser APIs, not on a page or layout.
- Pass only the serialisable fields a Client Component renders. Never pass secrets, tokens or whole
  database records across the boundary.
- Import `server-only` in modules that read secrets or the database, so a client import fails the
  build.
- Check authentication and authorisation inside every Server Function and Route Handler. A check
  in `proxy.ts` (called `middleware.ts` before Next.js 16), a layout or a page does not protect a
  function that can be called directly.
- Keep per-request data out of module-level variables in server code; it leaks between requests.

**Data fetching**

- Start independent requests together (`Promise.all`) instead of awaiting them one after another.
- Await a value only in the branch that uses it, and test cheap synchronous conditions first.
- Stream slow parts behind `<Suspense>` with a fallback instead of blocking the whole route.
- Deduplicate a per-request read with `React.cache`. For data shared across requests use the
  caching API the installed Next.js version documents. **(Next.js)**
- Await `cookies()`, `headers()`, `params` and `searchParams`; they are asynchronous from
  Next.js 15. **(Next.js)**

**Bundle size**

- Import a symbol from the module that defines it, not through a barrel file that re-exports a
  whole library.
- Load heavy, below-the-fold or interaction-only components lazily (`next/dynamic` or
  `React.lazy`).
- Load analytics, chat widgets and other third-party scripts after hydration.

**Rendering**

- Derive values during render; do not copy props or state into other state with an effect.
- Put interaction logic in event handlers, not in effects that watch state.
- Never define a component inside another component.
- Use `useTransition` or `useDeferredValue` for non-urgent updates.
- Use `next/image` (explicit dimensions) and `next/font` in Next.js projects. **(Next.js)**

**Component design**

- When a boolean prop starts switching behaviour, split it into explicit variants or a compound
  component that shares state through context.
- Prefer `children` to `renderX` props.
- On React 19, pass `ref` as an ordinary prop instead of wrapping with `forwardRef`.

**Interface basics**

- Use `<button>` for actions and `<a>` or `Link` for navigation, never a clickable `<div>`.
- Give icon-only controls an accessible name and every form control a label.
- Keep focus visible: never remove the outline without a replacement style.
- Honour `prefers-reduced-motion`.
- Reflect filters, tabs and pagination in the URL.
- For visual design quality, use `soleur:frontend-design` and `soleur:frontend-anti-slop`.

For AI chat or agent screens, use `soleur:ai-elements` (if that skill is not installed, skip this line).

## Formatter and linter defaults

Machine-readable form, read by the formatter and linter gate (ADR-336): [format-lint-defaults.md](./references/format-lint-defaults.md). Change both together.

**Base: `soleur:typescript-node`, section `## Formatter and linter defaults`.** It sets the tools
(Biome by default; ESLint + Prettier when the project already uses them), the reason for that
choice, the rule that a project's existing configuration wins, the install steps and config files.
Next.js and React add only what follows. If `soleur:typescript-node` is not installed, use the
table below as the whole default (`npx --no-install biome init` writes `biome.json`). The commands do
not change:

| Role | Biome (default) | ESLint + Prettier |
|---|---|---|
| format-check | `npx --no-install biome format .` | `npx prettier . --check` |
| format-write | `npx --no-install biome format --write .` | `npx prettier . --write` |
| lint | `npx --no-install biome lint .` | `npx eslint .` |

Run the project's own `package.json` script for a role when it has one.

**Why Next.js needs an addition.** Next.js 16 removed `next lint`, and `next build` no longer lints,
so the project's lint command must carry the framework rules itself.

**Biome path (Biome 2 or later).** Biome's `next` and `react` rule domains switch on when `package.json` declares
`next` (14 or later) or `react` (16 or later). Set them explicitly in `biome.json` so the rules do
not depend on that detection (merge into the existing `linter` object):

```json
{
  "linter": {
    "domains": {
      "next": "recommended",
      "react": "recommended"
    }
  }
}
```

**ESLint path.** Install the Next.js config, which bundles the Next.js, React, React Hooks
(with `eslint-config-next` 16 or later, also the React Compiler rules), JSX accessibility and
import plugins:
`npm i -D eslint eslint-config-next`. The Next.js docs' `eslint.config.mjs` (adapted from
[`docs/01-app/03-api-reference/05-config/03-eslint.mdx`](https://github.com/vercel/next.js/blob/cf73f8ca1b6b27a29acf064d401b177f7aa875bb/docs/01-app/03-api-reference/05-config/03-eslint.mdx);
MIT License, Copyright (c) 2025 Vercel, Inc.; full text in
[nextjs-license.txt](./references/nextjs-license.txt)):

```js
import { defineConfig, globalIgnores } from "eslint/config";
import nextVitals from "eslint-config-next/core-web-vitals";
import nextTs from "eslint-config-next/typescript";

export default defineConfig([
  ...nextVitals,
  ...nextTs,
  globalIgnores([".next/**", "out/**", "build/**", "next-env.d.ts"]),
]);
```

With Prettier, add `eslint-config-prettier/flat` last in the array (`npm i -D eslint-config-prettier`).
A React project without Next.js uses `eslint-plugin-react-hooks` instead of `eslint-config-next`:
`reactHooks.configs.flat.recommended` (6.1 or later; `configs["recommended-latest"]` on 5.x). A
project still running `next lint` migrates with
`npx @next/codemod@<target release, 15.5 or later> next-lint-to-eslint-cli .` (pin the release
being upgraded to, as a plain `x.y.z` version, never a value copied from `package.json`: the transform first shipped in 15.5, and a project still on `next lint` is on
an earlier one; show the operator the command first). When adding `soleur:typescript-node`'s typed
rules to this config, confirm it loads with `npx eslint --print-config <a .tsx file>` before relying
on it.

**Type check (Next.js 15.5 or later).** Run `npx next typegen` before `npx tsc --noEmit` so the route types
Next.js generates (and its route-export checks) are part of the type check. In a monorepo, run both
in each `app_dirs` entry whose `package.json` declares `next`.

## Upstream skills and sources

Soleur references the agent skills published for React and Next.js and writes its own guidance
instead of copying theirs. Each source, its licence as published, the pinned commit and the reason
for the decision are in [upstream-sources.md](./references/upstream-sources.md).
