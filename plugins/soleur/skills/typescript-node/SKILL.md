---
name: typescript-node
description: "This skill should be used when writing or reviewing TypeScript/Node.js code: style, ESM layout, strict tsconfig, TSDoc, Biome formatter/linter."
---

<!-- grok-harness-invoke:start -->
**Grok Build (`plugins/soleur/lib/harness.ts` `invokeSkill()`):** Read this SKILL.md in this process and run it to completion. A one-segment `soleur:<name>` in this document names a SKILL — on Grok Build, Read `plugins/soleur/skills/<name>/SKILL.md` in this process; it is not a nested tool_use. A multi-segment id such as `soleur:<domain>:<name>` names an AGENT: spawn it, never Read it, and on Grok Build spawn_subagent takes the id with its colons replaced by hyphens (`agentIdToGrokSubagentType`). **Claude Code:** Skill tool for a skill (`soleur:<name>`), Task tool with `subagent_type` for an agent. Forbidden is executing a subset, not the Read.
<!-- grok-harness-invoke:end -->

# TypeScript and Node.js

Default guidance for writing, configuring and reviewing TypeScript that runs on Node.js or is bundled
for the web (Next.js, Vite). `soleur:engineering:review:typescript-reviewer` reviews changes against
this file.

**Precedence.** The project's own conventions win: its `CLAUDE.md`/`AGENTS.md`, its committed
`tsconfig.json`, formatter and linter configs, and its `package.json` scripts. Use this skill to fill
gaps and to set up a project that has none. Never add a second formatter or linter next to one the
project already uses.

Facts that age quickly carry a date and a source link. Re-check them when the date is old.

## Code style

The rules below are written for this skill; several follow the
[Google TypeScript Style Guide](https://google.github.io/styleguide/tsguide.html) (CC-BY 3.0) and the
[typescript-eslint rule docs](https://typescript-eslint.io/rules/) (MIT), which explain each rationale
at length.

**Types**

- No `any`. Use `unknown` at trust boundaries (JSON, `catch`, third-party callbacks) and narrow it
  with a type guard or a schema parser before use.
- Avoid `as` casts and the non-null `!`. When one is unavoidable, add a comment saying why it is
  safe. `as const` and `satisfies` are fine: they check, they do not override.
- `interface` for object shapes that may be extended; `type` for unions, tuples, mapped and
  conditional types.
- Model states as discriminated unions (`{ kind: "ok"; value: T } | { kind: "error"; error: E }`)
  and end every `switch` over the tag with a `const _exhaustive: never = x` default, so adding a
  variant fails the build.
- Prefer union string literals or `as const` objects to `enum`. Enums, namespaces with runtime code
  and constructor parameter properties are not erasable syntax: Node's built-in type stripping
  refuses them, and `erasableSyntaxOnly` flags them.
- Let inference type locals; annotate exported function parameters and return types so the public
  surface is stable and errors point at the right line.
- `readonly` on properties and `ReadonlyArray<T>` / `readonly T[]` for inputs a function must not
  mutate.

**Naming**

- `UpperCamelCase` for types, interfaces, classes and type parameters; `lowerCamelCase` for
  variables, functions and properties; `CONSTANT_CASE` only for module-level constants that are
  truly fixed. No `I` prefix on interfaces, no leading underscores to mean private.
- File names in `kebab-case.ts`. One main export per file is the norm, not a rule.

**Modules and exports**

- Named exports only. Default exports make renames silent and auto-imports inconsistent.
  Exception: files a framework or tool requires to default-export (Next.js `page`, `layout`,
  `loading`, `error`, `not-found` and `template` files; `*.config.*` files such as
  `eslint.config.mjs`). Review enforces this rule; Biome's `noDefaultExport` rule is not in its
  recommended preset, so turn it on per project if you want it linted.
- `import type` / `export type` for type-only symbols (enforced by `verbatimModuleSyntax`).
- Import Node built-ins with the `node:` prefix (`import { readFile } from "node:fs/promises"`).
- No `require`, no `namespace`, no `/// <reference>` in source files.
- Avoid barrel files (`index.ts` that re-exports a folder) inside an app: they defeat
  tree-shaking and create import cycles. A package's public entry point is the exception.

**Functions and control flow**

- `const` by default, `let` when reassigned, never `var`. `===` always, except `x == null` to test
  `null` and `undefined` together.
- Early returns over nested `if`. Small functions with one job.
- Throw `Error` objects (or subclasses), never strings. Narrow `catch (err)` (it is `unknown`)
  before reading properties; attach context with `new Error("…", { cause: err })`.
- Every promise is awaited, returned, or explicitly handled (`void promise.catch(report)`). An
  unhandled rejection crashes a Node process by default.
- Code that pipes one HTTP message into another needs an answer for each way either side can stop:
  finish in the request's `close` handler, and read `reply.complete` to tell a whole reply from a cut
  one. See `knowledge-base/project/learnings/integration-issues/2026-12-24-a-node-relay-ends-in-more-ways-than-its-happy-path-and-each-way-needs-its-own-answer.md`.
- Do not pass `async` functions where a `void` callback is expected (`array.forEach`, event
  emitters) — the rejection has nowhere to go. Use `for … of` with `await`, or `Promise.all`.
- Validate external input (HTTP bodies, env vars, files) once at the boundary with a schema
  library, and pass typed values inward.

**Suppressions**

- No `@ts-ignore` or `@ts-nocheck`. `@ts-expect-error` only in tests, with a reason.
- A lint suppression names the rule and gives a reason on the same line.

## Module layout

- Set `"type": "module"` in every `package.json`; write ESM. `.mts`/`.cts` (and `.mjs`/`.cjs`) are
  only for the rare file that must be the other format.
- Declare the public surface with `"exports"`; anything not listed is private
  (`ERR_PACKAGE_PATH_NOT_EXPORTED`). Put the `"types"` condition first and `"default"` last.
- Use `"imports"` subpath aliases (`"#lib/*": "./src/lib/*"`) for internal paths instead of
  tsconfig `paths`: Node resolves `#imports` natively, while `paths` is a compile-time-only alias
  that Node's type stripping ignores.
- Relative imports carry the real file extension under `module: nodenext` (`./util.js` when
  emitting, `./util.ts` when running `.ts` directly).
- Layout: `src/` for code, tests next to the code (`foo.test.ts`) or in `test/`, generated output in
  `dist/` (git-ignored). Keep `scripts/` for one-off tooling.

A Node service that runs its `.ts` files directly (no build step), laid out this way:

```json
{
  "name": "@acme/worker",
  "private": true,
  "type": "module",
  "imports": { "#lib/*": "./src/lib/*" },
  "engines": { "node": ">=22.18" },
  "scripts": {
    "start": "node src/index.ts",
    "typecheck": "tsc --noEmit",
    "lint": "biome lint .",
    "format:check": "biome format .",
    "format": "biome format --write .",
    "test": "node --test"
  }
}
```

A published library builds to `dist/` instead, and then every path in `"exports"` and
`"imports"` points into `dist/` (for example `"#lib/*": "./dist/lib/*"`), never into `src/`.

## Strictness settings

Start from `"strict": true` and add the flags below. Each one catches a class of bug the compiler
otherwise lets through.

| Flag | Why |
|---|---|
| `strict` | Turns on `strictNullChecks`, `noImplicitAny`, `strictFunctionTypes`, `useUnknownInCatchVariables` and the rest of the strict family; new strict checks join it over time. |
| `noUncheckedIndexedAccess` | `arr[i]` and `record[key]` become `T \| undefined`, so a missing element must be handled instead of crashing at runtime. |
| `exactOptionalPropertyTypes` | `prop?: T` means "absent", not "may be `undefined`"; stops `{ prop: undefined }` from silently overwriting defaults in spreads. |
| `noImplicitOverride` | An overriding method needs `override`, so renaming a base method cannot leave a dead override behind. |
| `noImplicitReturns` | Every code path of a function that returns a value returns one. |
| `noFallthroughCasesInSwitch` | A non-empty `case` cannot fall into the next one by accident. |
| `verbatimModuleSyntax` | Imports are kept or dropped exactly as written (`import type` is dropped), so single-file transpilers (Node type stripping, esbuild, SWC, Next.js) emit the same module graph as `tsc`. Implies `isolatedModules`. |
| `erasableSyntaxOnly` | Rejects enums, runtime namespaces and parameter properties — syntax Node's type stripping cannot remove. Use it for code Node runs directly. |
| `skipLibCheck` | Skips type-checking `.d.ts` files in `node_modules`; faster, and dependency typing bugs are not yours to fix. |
| `types: ["node"]` | Names the ambient type packages explicitly. TypeScript 6.0 and later default `types` to `[]`, so Node globals are missing without it (2026-11). |
| `noPropertyAccessFromIndexSignature` (optional) | Forces `obj["key"]` for index-signature keys so dynamic lookups stand out. Some teams find it noisy; adopt per project. |

**Module settings by target** (from the TypeScript handbook's
[choosing compiler options](https://www.typescriptlang.org/docs/handbook/modules/guides/choosing-compiler-options.html)):

- Code Node runs (servers, CLIs, scripts): `"module": "nodenext"`. Running `.ts` directly with
  Node's type stripping: add `"noEmit": true`, `"allowImportingTsExtensions": true`,
  `"erasableSyntaxOnly": true`.
- Bundled apps (Next.js, Vite): `"module": "esnext"`, `"moduleResolution": "bundler"`,
  `"noEmit": true`; the bundler emits.
- Published libraries: `"module": "nodenext"` (or `node18`), `"declaration": true`, and the oldest
  `target` the package supports.

`tsconfig.json` for code Node runs directly (type-checked with TypeScript 7.0.2, run with Node's
type stripping, 2026-11-26):

```json
{
  "compilerOptions": {
    "target": "es2024",
    "module": "nodenext",
    "types": ["node"],
    "strict": true,
    "noUncheckedIndexedAccess": true,
    "exactOptionalPropertyTypes": true,
    "noImplicitOverride": true,
    "noImplicitReturns": true,
    "noFallthroughCasesInSwitch": true,
    "verbatimModuleSyntax": true,
    "erasableSyntaxOnly": true,
    "allowImportingTsExtensions": true,
    "noEmit": true,
    "skipLibCheck": true
  },
  "include": ["src"]
}
```

For a bundled app, swap the module block for `"module": "esnext"`, `"moduleResolution": "bundler"`
and drop `allowImportingTsExtensions`/`erasableSyntaxOnly` unless the bundler needs them. For an
emitting library, drop `noEmit`/`allowImportingTsExtensions` and add `"declaration": true`,
`"rootDir": "src"`, `"outDir": "dist"` (TypeScript 7 requires an explicit `rootDir` here); `rewriteRelativeImportExtensions` rewrites relative `./x.ts` imports on emit but
rejects `#imports` that end in `.ts`.

Type-check with `tsc --noEmit` (`tsc -b --noEmit` when the root tsconfig has `references`). As of
2026-11, `typescript@latest` is 7.0 (the native port); it still installs the `tsc` command
([announcement](https://devblogs.microsoft.com/typescript/announcing-typescript-7-0/)).

## Documentation

- **README** per package or app: what it is (one paragraph), how to install and run it, the
  `package.json` scripts that matter (dev, build, test, lint, typecheck), required environment
  variables (names and purpose, never values), and where the docs and ADRs live.
- **ADR** for any decision a future reader would otherwise reverse by accident: choice of runtime,
  framework, module format, formatter/linter, validation library, or an unusual tsconfig flag. One
  file per decision (context, decision, alternatives considered, consequences); link it from the
  code it governs. In a Soleur project use `soleur:architecture`.
- **TSDoc** on every exported function, class, type and constant: a one-sentence summary first,
  then `@param name - …` for each parameter whose meaning is not obvious from its name and type,
  `@returns`, `@throws` for errors a caller should handle, `@example` for non-trivial APIs,
  `@deprecated` with the replacement, and `@remarks` for longer detail. Do not repeat the types in
  prose; the signature already states them. Tag reference: [tsdoc.org](https://tsdoc.org/).
- **Comments** explain why, not what. A workaround names the issue or upstream bug it works
  around.

## Formatter and linter defaults

Machine-readable form, read by the formatter and linter gate (ADR-336): [format-lint-defaults.md](./references/format-lint-defaults.md). Change both together.

**Default: [Biome](https://biomejs.dev/) for formatting, linting and import sorting, plus `tsc` for
type-checking.**

Why Biome (evidence checked 2026-11-26):

- One dev dependency and one config file do formatting, linting and import sorting; `biome ci` is a
  single read-only CI command. Fewer moving parts for an agent to set up and for a gate to call.
- It needs no `typescript` package, so it works with TypeScript 7 today. typescript-eslint 8.x
  supports only `typescript <6.1`
  ([peer range](https://registry.npmjs.org/typescript-eslint/latest)), so typed ESLint on a
  TypeScript 7 project has to stay on TypeScript below 6.1 (see the ESLint path below).
- Next.js 16 removed `next lint`; its
  [upgrade guide](https://nextjs.org/docs/app/guides/upgrading/version-16) says to use Biome or
  ESLint directly, and `create-next-app` offers both. Biome turns on its Next.js and React rule
  domains automatically from `package.json` dependencies.
- Cost: Biome's type-aware rules (`noFloatingPromises`, `noMisusedPromises`) use its own inference,
  cover only part of what typescript-eslint catches, and are still nursery rules. They are enabled
  as warnings below. A project that must *enforce* promise safety uses the ESLint path.

**When not to use the default.** Decide per package (in a monorepo, the nearest config to the
changed file wins, walking up to the repo root):

| Found | Toolchain |
|---|---|
| `biome.json` / `biome.jsonc` | Biome — keep it. (Biome and Prettier both configured: keep whichever the `package.json` scripts call.) |
| `eslint.config.*` or `.eslintrc*`, and a Prettier config (`.prettierrc*`, `prettier.config.*`, `"prettier"` in `package.json`) | ESLint + Prettier — keep both. |
| ESLint config, no Prettier config | ESLint — keep it; for formatting add Prettier (+ `eslint-config-prettier`), never Biome next to ESLint. |
| None of these | Biome (default), unless the project needs enforced typed rules: then ESLint + typescript-eslint `strictTypeChecked` + Prettier. |

**Commands.** For each role, run the project's matching `package.json` script if one exists
(`npm run lint`, `npm run typecheck`, …); for the check roles (`format-check`, `lint`, `typecheck`,
`ci`) a script counts only if it does not write (`--write`, `--fix`). Otherwise run the toolchain
command below. The `npx --no-install` form runs the locally installed binary and fails instead of
fetching a package (a bare `npx tsc` with no local TypeScript installs the unrelated `tsc` package);
with pnpm use `pnpm exec`, with Yarn `yarn`. A review seat runs none of these: it reads CI results
(see `soleur:engineering:review:typescript-reviewer`).

| Role | Biome (default) | ESLint + Prettier |
|---|---|---|
| install | `npm i -D -E @biomejs/biome typescript @types/node`, then replace the generated config with the `biome.json` below | `npm i -D eslint @eslint/js typescript-eslint prettier eslint-config-prettier "typescript@<6.1" @types/node` |
| config files | `biome.json` (below) | `eslint.config.mjs`, `.prettierrc.json`, `.prettierignore` |
| format-check | `npx --no-install biome format .` | `npx --no-install prettier . --check` |
| format-write | `npx --no-install biome format --write .` | `npx --no-install prettier . --write` |
| lint | `npx --no-install biome lint .` | `npx --no-install eslint .` |
| typecheck | `npx --no-install tsc --noEmit` | `npx --no-install tsc --noEmit` |
| ci | `npx --no-install biome ci . && npx --no-install tsc --noEmit` | `npx --no-install prettier . --check && npx --no-install eslint . && npx --no-install tsc --noEmit` |

Exit codes (Biome 2.6.9, measured 2026-11-26): `format` exits 1 when any file is unformatted and 0
after `format --write`; `lint` exits 1 on errors and 0 on warnings only (add `--error-on-warnings`
to fail on warnings); `ci` never writes. `biome check --write .` applies safe lint fixes, formatting
and import sorting in one pass.

`biome.json` for a TypeScript project (pin `$schema` to the installed version; `-E` pins the
package exactly):

```json
{
  "$schema": "https://biomejs.dev/schemas/2.6.9/schema.json",
  "vcs": { "enabled": true, "clientKind": "git", "useIgnoreFile": true },
  "files": { "ignoreUnknown": false },
  "formatter": { "enabled": true, "indentStyle": "space", "indentWidth": 2, "lineWidth": 100 },
  "linter": {
    "enabled": true,
    "rules": {
      "preset": "recommended",
      "nursery": {
        "noFloatingPromises": "warn",
        "noMisusedPromises": "warn"
      }
    }
  },
  "assist": { "enabled": true, "actions": { "source": { "organizeImports": "on" } } }
}
```

ESLint path (`eslint.config.mjs`; typed linting per the
[typescript-eslint guide](https://typescript-eslint.io/getting-started/typed-linting)):

```js
import js from "@eslint/js";
import { defineConfig } from "eslint/config";
import prettier from "eslint-config-prettier/flat";
import tseslint from "typescript-eslint";

export default defineConfig(
  { ignores: ["dist/", "coverage/"] },
  js.configs.recommended,
  tseslint.configs.strictTypeChecked,
  tseslint.configs.stylisticTypeChecked,
  // allowDefaultProject lets typed rules parse this config file, which no tsconfig includes.
  {
    languageOptions: {
      parserOptions: {
        projectService: { allowDefaultProject: ["*.mjs"] },
        // Needed when nested packages carry their own tsconfig.
        tsconfigRootDir: import.meta.dirname,
      },
    },
  },
  prettier,
);
```

Measured 2026-11-26 (ESLint 10.15, typescript-eslint 8.74, TypeScript 6.0.3, Prettier 3.10): this
config reports `@typescript-eslint/no-floating-promises` as an error and `eslint .` exits 1;
`prettier . --check` exits 1 until `prettier . --write` has run. On the ESLint path keep exactly
one TypeScript version that typescript-eslint supports (its peer range is `typescript >=4.8.4 <6.1.0`
as of 2026-11, hence `typescript@<6.1` above) for both `tsc` and ESLint, so the two never disagree
about types. Re-check this default when typescript-eslint ships TypeScript 7 support. Next.js projects add
`eslint-config-next`.

## Review checklist

The single rubric: `soleur:engineering:review:typescript-reviewer` grades changes against these
items. They also work as a self-check before commit.

1. No new `any`, unexplained `as`/`!`, `@ts-ignore`, or unscoped lint suppression.
2. Every promise is awaited, returned or handled; no `async` callback where `void` is expected.
3. External input is parsed at the boundary; `catch` values are narrowed before use. A refactor of
   `if (!x) x = y` to `x ?? y` keeps `""`, `0` and `false` and drops the fallback: keep `||` or parse first.
4. Discriminated unions end in an exhaustive `never` check; no new `enum`/`namespace` in code Node
   runs directly.
5. Named exports, `import type` for types, `node:` built-ins, extensions on relative imports under
   `nodenext`, no new barrel files.
6. `tsconfig` changes do not weaken strictness: no `"strict": false`, no removed strictness flag
   from the table above, no per-flag opt-out such as `"noImplicitAny": false`.
7. `package.json`: `"type": "module"`, `"exports"` lists the public surface, new dependencies land
   in the right workspace package, lockfile updated.
8. Exported API has TSDoc; README/ADR updated when behaviour, scripts, env vars or a tooling choice
   changed.
9. Formatter and linter pass with the project's toolchain (see the commands table).

## Sources and licences

Checked 2026-11-26; command exit codes were measured in scratch projects (Biome 2.6.9; ESLint 10.15,
typescript-eslint 8.74, TypeScript 6.0.3 and 7.0.2, Prettier 3.10, Node 24). Further sources:
[Node.js packages](https://nodejs.org/api/packages.html) (`type`, `exports`, `imports`),
[Node.js TypeScript support](https://nodejs.org/api/typescript.html) (type stripping and its limits),
[Node.js release lines](https://github.com/nodejs/release). The wording here is original; nothing is
copied. The Google TypeScript Style Guide is CC-BY 3.0; tsdoc.org prose carries no stated licence, so
it is linked, not quoted.
