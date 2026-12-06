---
title: "fix: every project Soleur works on has a formatter and a linter, gated in work, review and ship"
date: 2026-11-26
slug: fix-formatter-linter-gate
branch: fix2-formatter-linter-gate
issue: ISSUE_PENDING
type: bug
lane: single-domain
brand_survival_threshold: aggregate pattern
---

# fix: every project Soleur works on has a formatter and a linter

Spec lacks valid lane: — defaulted to single-domain (no spec.md exists for this branch; the only relevant domain is Engineering).

## Enhancement Summary

**Deepened on:** 2026-11-26 (headless; plan v3)
**Sections enhanced:** Design (resolution, discovery, stack defaults, Soleur's repository, skill-side
contract, new Hardening), Guard Contract, Acceptance Criteria, Decisions, Research Insights.
**Agents used:** soleur:engineering:review:security-sentinel, soleur:engineering:review:test-design-reviewer,
soleur:engineering:review:agent-native-reviewer, soleur:engineering:review:architecture-strategist,
a verify-the-negative pass (general-purpose, standard tier); mechanical gates 4.6, 4.7, 4.8, 4.11,
4.12 run inline (all pass; 4.5, 4.55, 4.9, 4.10, 4.13 not triggered). The "run every agent" fan-out
was bounded to these four reviewers plus the verifier: the machine's shared limit of 20 concurrent
subagents across the parallel run refused larger batches earlier in this session.

### Key Improvements

1. Defaults move to one structured file per stack (`references/format-lint-defaults.md`) linked
   from the real stack sections, with a drift row; contents taken from the committed sections.
2. A changed gate command (declaration or lint/format script body) is a printed marker reviewed at
   review and ship, not an exit code, so work does not stall on a branch that edits the declaration.
3. Soleur's repository gets two declarations so web-platform ESLint runs only when that app changes.
4. Security hardening: walks bounded at the git root, process-group timeouts, secret-named env
   vars dropped for repository commands, child output sanitised, symlink-safe writes.
5. A single parseable RESULT line per project with a `next=` command for the agent.

### New Considerations Discovered

- The three stack-skill branches now have their sections; typescript-node's install is
  `npm i -D -E @biomejs/biome` and its commands use `npx @biomejs/biome`, so package.json script
  bodies need explicit keys (the bin is `biome`).
- `tests/scripts/test_lint_ratchet.py` counts `lint-ratchet.py` occurrences in work and review: the
  new skill text must not name that script.
- The shared `test-helpers.sh` does not scrub git location variables; the suite must.

## Overview

Projects built through the work command can end up with no formatter and no linter at all, leaving
the type checker as the only static gate. Formatting drifts, suppression comments appear for linters
the project never runs, and lines grow past any sane width. Nothing in `work`, `review` or `ship`
asks whether the project has a formatter or a linter, so the gap is invisible until a human reads
the code.

This plan adds one deterministic gate script, `plugins/soleur/scripts/format-lint-gate.py`, with
three subcommands:

- `detect` reports the formatter and the linter a project already has, and where each was found.
- `setup` keeps what a project has; when it has neither, it installs the defaults for the stack,
  read from the `## Formatter and linter defaults` section of the stack skill (`typescript-node`,
  `nextjs-react`, `mastra`); when the stack has no Soleur default it fails and names what is missing.
- `check` runs the project's format-check and lint commands and fails on any finding, on a missing
  tool, or on a declaration changed on the branch without explicit acceptance.

The work, review and ship skills each get one short, clearly headed section that calls it. Details
live in one reference file so the lifecycle SKILL.md bodies stay within their byte ceilings.

Closes #ISSUE_PENDING (item 9).

## Research Insights

**Premise validation.** The issue is not yet filed (read-only token), so there is no `#N` to check.
Cited paths: `plugins/soleur/scripts/lint-ratchet.py` exists on `origin/main` and its `auto` scope is
called from `work/SKILL.md` Phase 3 and `review/SKILL.md` (pinned by
`tests/scripts/test_lint_ratchet.py` › `TestSkillPointers`). The three stack skills do NOT exist on
`origin/main`; they are written on the parallel branches `fix2-typescript-node-skill-reviewer`,
`fix2-nextjs-react-skill` and `fix2-mastra-skill`. Re-checked 2026-11-26 during deepen: all three
branches have commits and a `## Formatter and linter defaults` section (typescript-node: Biome;
nextjs-react and mastra: additions on top of typescript-node). The gate is
therefore built against the contract (section heading `## Formatter and linter defaults`) and tested
against synthesized stack-skill fixtures; the real skills are merged in when committed.

**Property List (Phase 0.6b).**

1. P1 — A project Soleur starts work on ends the first work phase with a detectable formatter AND linter, or the work loop stops with a message naming which is missing.
2. P2 — A project that already has a formatter/linter keeps it; Soleur never replaces or duplicates it.
3. P3 — The defaults Soleur installs come from the stack skills only (one source of the choice).
4. P4 — A change with lint findings or unformatted files cannot pass the gate run before review and before ship.
5. P5 — Review reports a change to a project with no formatter or linter as a blocking finding.
6. P6 — A stack with no Soleur default fails loudly, naming what is missing; nothing passes silently.
7. P7 — Soleur's own repository, which has lint tooling but no code formatter, is recognised (its lint runs) and its missing formatter is reported, not hidden.

**Cut List (Phase 0.6b).**

- "Lint ratchet / baseline for existing findings" → P4 → `lint-ratchet.py` (ADR-290) already owns shrink-only baselines for ruff; the new gate does not re-implement baselines (Non-Goal).
- "Run formatter/linter from lefthook / CI in user repos" → P4 → the skill-level gate is the ask; `verification-scaffold` owns user-repo hooks/CI. Not added.
- "Translate install commands between package managers" → P1 → cut; a non-npm lockfile makes `setup` stop and ask the agent to run the equivalent install, then `--skip-install`.

**Repo findings.**

- `plugins/soleur/scripts/*.test.sh` is glob-registered by `scripts/test-all.sh` (`SUITE_GLOBS`); a new suite needs no `run_suite` edit, and an untabled label hashes onto a shard leg (`scripts/test-all.sh` › `_shard_selects()`), so no manifest row is needed.
- Lifecycle SKILL.md byte ceilings (`plugins/soleur/test/skill-body-budget.json`, merge-base anchored by `scripts/lint-skill-body-budget.py`, also a lefthook pre-commit command): headroom at `1ae2e00ca` is work 36 B, ship 69 B, review 888 B. New prose must be offset by moving existing text to reference files.
- Soleur's own lint tooling, measured green on `main` in this worktree: `bash scripts/markdown-lint.sh --repo-sweep` (1965 files clean, 15 s), `python3 plugins/soleur/scripts/lint-ratchet.py ruff --check` (0.2 s), `python3 plugins/soleur/scripts/lint-ratchet.py eslint-test-dirs --check` (2.9 s), `apps/web-platform` `./node_modules/.bin/eslint .` (0 errors, 180 warnings, 17 s). `ruff.toml` states "no formatter". No Prettier/Biome/dprint config is tracked anywhere.
- `CLAUDE_PLUGIN_ROOT` is substituted into skill text at load; it is unset in the Bash tool, so skill commands use the literal `${CLAUDE_PLUGIN_ROOT}` form like every sibling.

**External facts (framework-docs-researcher, official docs).** Biome reads `biome.json`/`biome.jsonc`; `biome format` without `--write` and `biome lint` exit non-zero on findings; `"formatter": {"enabled": false}` disables the formatter (same for `linter`). ESLint v9 flat configs `eslint.config.{js,mjs,cjs,ts,mts,cts}` (legacy `.eslintrc*`); `eslint .` exits 1 on errors, 0 on warnings only. Prettier configs `.prettierrc` (+ `.json/.yml/.yaml/.json5/.toml/.js/.ts/.mjs/.mts/.cjs/.cts`), `prettier.config.*`, package.json `"prettier"` key; `prettier --check` exits 1 when unformatted. oxlint `.oxlintrc.json(c)`. dprint `dprint.json` (+ dotted/jsonc variants), `dprint check`. Deno `deno.json(c)`, `deno fmt --check`, `deno lint`. Ruff `ruff.toml`, `.ruff.toml`, pyproject `[tool.ruff]`; `ruff format --check`, `ruff check`. Black `[tool.black]`, `black --check`. Flake8 `.flake8`, `setup.cfg`/`tox.ini` `[flake8]`. RuboCop `.rubocop.yml` (formats and lints; `rubocop` exits 1 on offenses), standardrb `.standard.yml`. golangci-lint `.golangci.{yml,yaml,toml,json}`. Go: `gofmt -l` lists unformatted files (exit status is not the signal — the output is). Rust: `cargo fmt --check`, `cargo clippy -- -D warnings`. Sources: biomejs.dev/reference/cli, eslint.org/docs/latest/use/configure/configuration-files, prettier.io/docs/configuration, docs.astral.sh/ruff, black.readthedocs.io, golangci-lint.run/docs/configuration/file, pkg.go.dev/cmd/gofmt, doc.rust-lang.org/clippy/usage.html.

**Institutional learnings applied.**

- `2026-07-20-the-lint-i-wrote-to-catch-a-fail-open-shipped-the-same-fail-open.md` — parse fenced blocks line by line with explicit fence state, never a fence-spanning regex.
- `2026-07-27-a-check-that-cannot-report-is-indistinguishable-from-one-that-passed.md` — every gate arm gets a RED fixture; a stub that is never invoked must not read as a pass (stubs log their argv and the test asserts the log).
- `2026-10-26-a-fail-open-fallback-regex-was-rewritten-three-times…` — a fallback heuristic over text keeps shipping new flaws; detection here is by exact config-file names only.
- `2026-07-22-a-drift-guard-pr-fails-open-in-the-guard-not-the-guarded-code.md` — assert on the parsed block, never a whole-file grep of SKILL.md.
- `2026-09-25-gh-stub-must-mirror-real-cli-flags.md` — stubs accept only the real flags they are called with and exit 64 otherwise.
- `2026-11-05-a-review-seat-simulating-an-inherited-git-dir…` — the shared `test-helpers.sh` does NOT scrub git location variables; the new suite scrubs `GIT_DIR`/`GIT_INDEX_FILE`/`GIT_WORK_TREE` itself and sets identity per fixture repo.
- `2026-10-06-plan-review-found-what-no-earlier-gate-could…` — lifecycle SKILL.md bodies are at their ceilings; new prose goes behind a one-line pointer.
- `2026-10-26-a-ratchet-that-reads-git-ls-files-ran-green-before-my-files-were-tracked.md` — run corpus ratchets (fixture-relative-assert, lint-shell-capture-exit) after `git add`.

**Functional overlap.** See Domain Review; no community skill was installed (operator away).

**CLAUDE.md / constitution conventions.** Shell tests `set -uo pipefail`, accumulate-then-exit, anti-vacuity floor on case count; python stdlib only; markdownlint on every new `.md`; lint-config overrides carry a rationale (constitution: "Linting configuration overrides … must include inline comments or a companion doc").

## Design

Revised after plan review (v2). The v1 design and the review panel's findings are summarised in
`## Plan Review Revisions`; this section is the contract `soleur:work` implements.

### Gate contract (exit codes, output)

`python3 format-lint-gate.py {detect|setup|check} [--root DIR] [--stack NAME] [--skip-install]`

| Exit | Meaning |
|---|---|
| 0 | pass (both tools present and, for `check`, every command green) |
| 1 | gate failure: a tool is missing, a command reported findings, a stack with no default, a partial setup refused |
| 2 | infrastructure: a configured tool or package manager is not installed, a timeout, an unparsable defaults block or declaration, git failure, bad arguments, Windows |

Both 1 and 2 block. The run's exit is the maximum over projects. A command that exits 126/127 or dies
by a signal counts as 2, and binaries are checked for existence before running (so a missing tool
never reaches the package manager's own exit code). Every line starts with `format-lint-gate:`; a
command's output is clipped to its last 60 lines. Timeout per command: `SOLEUR_FORMAT_LINT_TIMEOUT`
seconds (default 600).

### Resolution (per project directory, per role)

1. **Declaration** `.soleur-format-lint.json` in the project dir or an ancestor up to the git root
   governs completely. Keys: `format_check`, `format_write`, `lint` (a shell command string or a list
   of them, run with `sh -c` in the declaration's directory) and `exempt: {"formatter"|"linter":
   "<reason>"}`; `_comment` is allowed. A role with neither a command nor an exemption is MISSING.
   An exemption prints `EXEMPT — <reason>` on every run.
   **Gate-command change marker (v3; CTO F1 + devex 3, Kieran 8, sharp-edges 4, agent-native 1-3,
   architecture P2-2, security P2):** when the declaration, or the body of a resolved `lint` /
   `format:check` package.json script, differs from its merge-base copy (or the base has none),
   every run prints `GATE-COMMAND-CHANGED <file> <key>: <old> -> <new>` and the summary line
   carries `commands=changed:<keys>`. It does not change the exit code: work keeps looping on a
   branch that legitimately edits the declaration (this branch adds Soleur's). Review reports an
   added exemption or a removed or narrowed lint/format command as P1 and any other change as P3;
   ship copies every marker into a `## Gate command changes` PR-body section. The work skill never
   writes an exemption.
2. **package.json scripts** in the project dir, then ancestors: lint = `lint`; format check =
   `format:check`, `format-check` or `check:format`. A `format` script with no check variant and no
   recognised formatter config = formatter present but not checkable → exit 1 naming the script to
   add. Scripts run as `<pm> run <script>` in the script's directory (CTO F4); package manager from
   the nearest lockfile (`pnpm-lock.yaml` pnpm, `yarn.lock` yarn, `bun.lock`/`bun.lockb` bun,
   otherwise npm). The `packageManager` field is not read (one rule, one place).
3. **Config files** (project dir, then ancestors), only for roles step 2 left empty. JS projects:
   formatter biome, prettier (config files or the package.json `prettier` key); linter biome,
   eslint. Every detected tool of a role runs (Biome and Prettier both configured → both must pass).
   Biome counts per role unless the config sets `"formatter"`/`"linter"` `"enabled": false`. JS
   tool binaries come from `node_modules/.bin` (project dir, then ancestors); absent → exit 2 naming
   `<pm> install`. Python projects: ruff config (`ruff.toml`, `.ruff.toml`, pyproject
   `[tool.ruff]`) → linter `ruff check .`; formatter `ruff format --check .` only when the config
   has a `format` table. A ruff project that adopted the ADR-290 ratchet (`.lint-ratchet/ruff.baseline.txt`
   at the git root) uses `python3 <plugin>/scripts/lint-ratchet.py auto` as its lint command, and a
   `SKIP lint-ratchet(` line in its output is exit 2 ("not gated"), never a pass (CTO F6, Kieran 1).
4. **Toolchains with built-in tools:** `go.mod` → formatter `gofmt -l .` (any output fails) and
   linter `go vet ./...`; `Cargo.toml` → `cargo fmt --check` and `cargo clippy -- -D warnings`.

Every other tool family (black, flake8, rubocop, standardrb, golangci-lint, dprint, deno, oxlint) is
reached through the declaration, not detected (CTO devex 5, simplicity panel). The `detect` and
`setup` messages for a project with no detected tools name the declaration as the way to point the
gate at such tools.

### Project discovery (no `--root`)

- Otherwise the changed set is `git diff --name-only -M <merge-base>` (committed + staged +
  unstaged) plus untracked files; each maps to its nearest ancestor holding a project manifest
  (`package.json`, `tsconfig.json`, `pyproject.toml`, `setup.py`, `setup.cfg`, `requirements.txt`,
  `go.mod`, `Cargo.toml`, `Gemfile`, `deno.json`, `deno.jsonc`) or a declaration.
- A declaration found in an ancestor governs a project with no nearer declaration (a monorepo-wide
  declaration); the nearest declaration wins.
- Changed files under no project are printed as `not gated (outside any project)`.
- `gated_projects` empty and `repo_has_projects` (a tracked manifest exists) → PASS with the note
  `the change touches no project`; `repo_has_projects` false → exit 1 `stack unknown` (Kieran 3).
- No changed files at all → every directory holding a tracked manifest is a project.
- Merge base: `git merge-base HEAD <ref>` over `refs/remotes/origin/HEAD`, `refs/remotes/origin/main`,
  `refs/remotes/origin/master`, `refs/heads/main`, `refs/heads/master` (fully qualified, after
  lint-ratchet's `BASE_LADDER`); none → tracked files are the changed set and the declaration has
  no base copy (so it reads as changed).
- Every walk (declaration, scripts, configs, `node_modules/.bin`) stops at the git root, or at
  `--root` outside a repository; nothing above it is read or executed (security P1).
- git runs with `GIT_DIR`, `GIT_WORK_TREE`, `GIT_INDEX_FILE` and `GIT_COMMON_DIR` scrubbed, always
  with `-C <root>`.

### `setup [--root DIR]`

Default root: `--root`, else the git root.

1. Declaration present → print the resolution; exit 0 when both roles are satisfied, else 1.
2. Both roles present → exit 0 (`already has …`). Exactly one → exit 1 naming the missing role; never
   adds the stack default beside a different existing tool (CTO F2); the work reference's
   compatibility table tells the agent what to add.
3. Root has no project manifest → `DEFERRED: no project manifest in <root> yet`, exit 0. The work
   skill runs setup again with `--root <dir>` right after the task that creates the manifest, and
   `check` keeps failing while no project exists, so DEFERRED cannot end a run green.
4. Stack: `--stack`, else `@mastra/core` dependency → `mastra`, `next` dependency → `nextjs-react`,
   `package.json`/`tsconfig.json` → `typescript-node`; anything else → exit 1 "no Soleur default for
   this stack", naming what is missing and the declaration. Unknown `--stack` → exit 2.
5. Load the defaults block; a missing skill, section, block, key or `file=` fence → exit 2.
6. Non-npm lockfile and no `--skip-install` → exit 1 printing the block's npm command and asking for
   the equivalent with that package manager, then `--skip-install` (no translation grammar —
   simplicity panel over CTO F4's setup half).
7. Run each install command (argv via `shlex.split`, project dir); non-zero → exit 2.
8. Write each config file that does not exist (never overwrite). Add each missing package.json
   script (`lint`, `format`, `format:check`), preserving key order, indent and the trailing newline;
   an existing script with a different body is reported, never replaced. Re-running setup changes
   nothing.
9. Re-detect; both roles must now resolve, else exit 2 (defaults and detector disagree).
10. Run the new `format` script once so the first `check` is not red on formatting alone; print
    "commit the config and the formatting as their own commit".

### Stack defaults: one structured source the stack skills reference (v3)

The machine-readable defaults live in `plugins/soleur/skills/<stack>/references/format-lint-defaults.md`
(owned by this branch), and each stack skill's `## Formatter and linter defaults` section links to it
in one line (architecture P2-1: no prose-as-API, no config bodies loaded with the skill). The gate
resolves the skills directory from its own path, never from the gated repository (security P1). The
file holds one fenced block with info string `soleur-format-lint-defaults`:

```text
tools: <display name>
install: <npm command>
config_files: <name>[, <name>]
format_check: <command>
format_write: <command>
lint: <command>
lint_script / format_script / format_check_script: <package.json body>   # optional; default: the
                                                                          # command minus one leading npx/bunx
extends: <stack>            # optional, one level; inherit every key and file fence not set here
```

Config contents are fenced blocks tagged `file=<name>`; a fence tagged `file=<name> merge=json`
deep-merges its JSON onto the extended stack's file (nextjs-react adds Biome's `next`/`react`
domains this way, as its section states). Names are relative, no `..`, no absolute path. Unknown or
duplicate keys, a missing key, a missing fence, or a deeper `extends` → exit 2.

**Drift row (test, not runtime):** every `install`, `format_check`, `format_write` and `lint`
value in a stack's reference (each `&&`-separated part) must appear verbatim in that stack's section
prose, or in the extended stack's, and the section must link the reference. The section stays the
human statement of the choice; the reference is its machine form; the row ties them. Contents of
the three references come from the committed sections on the stack-skill branches (typescript-node:
Biome, `npm i -D -E @biomejs/biome`, `npx @biomejs/biome format .`/`format --write .`/`lint .`,
`biome.json` from its fence; nextjs-react: extends, merges the `next`/`react` domains; mastra:
extends, lint also runs `MASTRA_TELEMETRY_DISABLED=1 npx mastra lint`).

### Soleur's own repository (v3)

Two committed declarations, so the gate runs only what a change touches (architecture P1-1):

- Root `.soleur-format-lint.json`: `lint` = `bash scripts/markdown-lint.sh --repo-sweep`,
  `python3 plugins/soleur/scripts/lint-ratchet.py ruff --check`,
  `python3 plugins/soleur/scripts/lint-ratchet.py eslint-test-dirs --check` (~18 s, measured green
  on `main`); `exempt.formatter` with the reason (no code formatter; `ruff.toml` is lint-only;
  adopting one means reformatting thousands of files and is its own decision). It governs every
  project without a nearer declaration (`package.json` at the root, `packages/opencode-plugin`,
  `plugins/soleur/docs`, `spike`, ...).
- `apps/web-platform/.soleur-format-lint.json`: `lint` = `npm run lint` (ESLint flat config, 17 s);
  `exempt.formatter` with the same reason. Runs only when the change touches `apps/web-platform`.

A worktree without `apps/web-platform/node_modules` gets exit 2 naming the install; the work
reference's recipe runs `npm ci --ignore-scripts --prefix apps/web-platform` once, then stops and
reports if that fails.

### Skill-side contract

- The skill line is `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/format-lint-gate.py" check`; any
  non-zero exit blocks. A runtime without python3 (the hosted image) prints
  `SKIP format-lint-gate: python3 unavailable` from the skill guard: a disclosed skip, never a pass,
  which ship copies into the PR body (CTO F6; architecture P1-3 asked for the hosted outcome to be
  explicit).
- Every project ends with one parseable line (agent-native 5):
  `format-lint-gate: RESULT exit=<n> project=<dir> formatter=<OK|MISSING|EXEMPT|FAIL|ERROR>
  linter=<...> commands=<unchanged|changed:<keys>> next=<exact command or ->`.
- Untrusted head = `gh pr view <n> --json isCrossRepository` is true; then `detect` only, never
  `check` or `setup` (security P1, agent-native 6).
- A runner whose containment refuses the Bash call (a cron `--allowedTools` set without it) is
  also a block: the skill treats "the gate did not run" exactly like exit 2.
- Untrusted PR heads (fork PRs in review or a drain): `detect` only, never `check`, because `check`
  executes commands the repository defines (CTO F6).
- Work loop: after each task that changed files in a gated project run `check`; on Soleur's own
  repository that costs ~35 s per run (recorded, accepted: the issue asks for the loop).
- Exit-2 recipe (CTO devex 2): one documented remediation per message (install dependencies, add
  the missing tool), at most one retry, then stop: work prints its resume prompt, review files one
  P1 with the gate output, ship keeps the PR draft with the gate line in its body (agent-native 4).
- Pre-existing findings (agent-native 2): work Phase 1 runs `check` once before the first edit and
  keeps the output; findings in files the branch never touches are narrowed out through the
  declaration (marker, reviewed) or fixed in a separate commit; never silently ignored.

### Hardening (v3, security review)

- Commands run in their own process group; a timeout kills the group (no orphaned children).
- Repository commands get the session environment minus names matching
  `TOKEN|SECRET|PASSWORD|CREDENTIAL|API_KEY|PRIVATE_KEY`; the install command keeps the full
  environment (private registries need their tokens).
- Child output is clipped to 60 lines, stripped of control and ANSI characters, and indented with
  `  | ` so it can never forge a `format-lint-gate:` line; skills read the exit code, never the text.
- git runs with `-c core.fsmonitor=false -c core.hooksPath=/dev/null`, `--no-ext-diff`, the location
  variables scrubbed.
- `setup` writes config files with `O_CREAT|O_EXCL|O_NOFOLLOW` after checking the resolved parent
  stays inside the project; refuses a symlinked `package.json`; rewrites package.json through a temp
  file and `os.replace`; runs the format script only when it wrote that script itself; accepts an
  install whose argv[0] is `npm` with `i`/`install`/`add` only.

## Research Reconciliation — Spec vs. Codebase

| Claim | Reality | Plan response |
|---|---|---|
| The stack skills hold a `## Formatter and linter defaults` section | Not on `main`; parallel branches had no commits at plan time | Build against the contract with fixtures; merge each branch once committed; else NEEDS-MERGE |
| "Soleur's own repo already has lint tooling" | True (markdownlint sweep, two ratchets, web-platform eslint) but no code formatter | Declaration with explicit formatter exemption (D1) |
| Work/review/ship take small new sections | work and ship are within 36 B / 69 B of their byte ceilings | Move existing lint text to reference files in the same diff (net-negative bytes) |

## Files to Create

- `plugins/soleur/scripts/format-lint-gate.py` — the gate (stdlib only).
- `plugins/soleur/scripts/format-lint-gate.test.sh` — deterministic suite (fixtures + stub binaries).
- `plugins/soleur/skills/work/references/format-lint-gate.md` — the contract the three skills point at, plus the moved Soleur web-platform lint note.
- `plugins/soleur/skills/ship/references/merge-base-relative-lints.md` — the moved body of ship's Merge-Base-Relative Lints section (byte offset).
- `.soleur-format-lint.json` and `apps/web-platform/.soleur-format-lint.json` — Soleur's own declarations.
- `plugins/soleur/skills/{typescript-node,nextjs-react,mastra}/references/format-lint-defaults.md` — the structured defaults (after the stack-skill merges).
- `knowledge-base/engineering/architecture/decisions/ADR-336-formatter-and-linter-gate-for-every-project.md` — the decision record (ordinal provisional).

Also edited: `knowledge-base/engineering/architecture/diagrams/model.c4` (plugin description sentence) and the regenerated `model.likec4.json`.

## Files to Edit

- `plugins/soleur/skills/work/SKILL.md` — `**Formatter and Linter Gate.**` paragraph in Phase 1 (after Setup Environment); one loop line in Phase 2 Task Execution Loop; one command line in Phase 3 block; the web-platform `npm run lint` bullet moves to the reference file.
- `plugins/soleur/skills/review/SKILL.md` — one `**Formatter and linter gate (every review):**` line beside the lint-ratchet line.
- `plugins/soleur/skills/ship/SKILL.md` — `### Formatter and Linter Gate (mandatory)` in Phase 5.5; Merge-Base-Relative Lints keeps its commands inline and moves its rationale to the reference.
- After the prerequisite merges: `plugins/soleur/skills/{typescript-node,nextjs-react,mastra}/SKILL.md` — one link line to `references/format-lint-defaults.md` inside each defaults section.

## Open Code-Review Overlap

Not measured: `gh issue list --label code-review --state open` returned HTTP 401 (sandbox GitHub
credential). BLOCKED (token read-only): code-review overlap query. The coordinator re-runs it at PR
time; the touched files are `plugins/soleur/skills/{work,review,ship}/SKILL.md`,
`knowledge-base/engineering/architecture/diagrams/model.c4` and new files only.

## Non-Goals

- A new baseline engine for pre-existing findings (the gate composes with ADR-290's ratchet where a project adopted it; otherwise a red baseline fails and the work skill fixes it or narrows the command in a reviewed declaration — CTO F3).
- Defaults for Python, Ruby, Go, Rust, Deno or any stack beyond the three skills; those projects use what they have, and a project with nothing fails with a named gap.
- A code formatter for Soleur's own repository (exempted with reason in the declaration).
- Wiring the gate into user-repo hooks or CI (`verification-scaffold` owns that surface).
- Package-manager translation of install commands.
- Judging the quality of a project's own lint script (an `echo ok` lint script passes; review reads it).
- Detecting stray suppression comments in the script (review flags them; plan-review cut).
- Detecting black, flake8, rubocop, standardrb, golangci-lint, dprint, deno or oxlint (point the gate at them through the declaration).
- Windows (exit 2 with a message to run under WSL, where `os.name` is `posix`).
- Defaults for Python/Ruby: the reference names the usual tools (ruff; rubocop) for the agent to add by hand.

## User-Brand Impact

**If this lands broken, the user experiences:** a work run that stops on a false "no formatter/linter" verdict, or a `setup` that writes a config file or package.json scripts the user did not expect into their project; at worst, code shipped through Soleur keeps drifting in style because the gate passes when it should not.

**If this leaks, the user's workflow is exposed via:** nothing new leaves the machine — the gate runs the project's own commands locally; `setup` runs the stack's install command, which contacts the package registry the project already uses.

**Brand-survival threshold:** aggregate pattern

threshold: aggregate pattern, reason: the script writes only missing files and only missing package.json keys inside the user's own project, runs only commands the project or Soleur's stack skill defines, and touches no credential, auth, data or payment surface.

## Observability

```yaml
liveness_signal:
  what: "format-lint-gate: lines printed by every detect/setup/check run in the agent transcript"
  cadence: every work task, every review, every ship
  alert_target: the agent running the work/review/ship skill (exit 1/2 blocks the handoff)
  configured_in: plugins/soleur/skills/work/references/format-lint-gate.md
error_reporting:
  destination: stderr/stdout of the gate inside the operator's session
  fail_loud: true — exit 1 (gate) and exit 2 (infrastructure) both block; no silent skip arm exists
failure_modes:
  - mode: tool configured but binary not installed
    detection: exit 2 line "configured but not installed" naming the tool and the binary path searched
    alert_route: work/ship stop at the gate; the agent installs dependencies and re-runs
  - mode: stack defaults block missing or malformed in a stack skill
    detection: exit 2 line naming the skill path and the missing key
    alert_route: work stops; plugin defect surfaces in the transcript and in format-lint-gate.test.sh (real stack-skill rows)
  - mode: command hangs
    detection: exit 2 "timed out after Ns" (default 600 s, SOLEUR_FORMAT_LINT_TIMEOUT)
    alert_route: same as above
logs:
  where: the agent session transcript (plugin runs on the operator's own CLI; observability layer 7, no server component)
  retention: session transcript retention
discoverability_test:
  command: python3 plugins/soleur/scripts/format-lint-gate.py detect --root .
  expected_output: "EXEMPT"
```

## Architecture Decision (ADR/C4)

### ADR

Create ADR-336 (renumbered from the provisional ADR-331 at work time: the sibling branch `fix2-ship-local-merge-no-remote` claims 331; provisional ordinal; re-verify next-free against `origin/main` at ship) "Formatter
and linter gate for every project": the resolution order, the declaration file with visible
exemptions, defaults parsed from the stack skills' machine-readable block, exit-code contract, and
the declaration change guard, and the alternatives rejected (prose-only rule; a second copy of the
defaults in the script; a new baseline engine; auto-adding a second tool; running script bodies
directly; a stray-suppression scanner; detecting every tool family).

### C4 views

Context/Container description change only (CTO F5): amend the `plugin` system description in
`model.c4` (the paragraph that already records the plugin's user-machine write surfaces, ADR-254 /
ADR-264 / ADR-268) with one sentence: `scripts/format-lint-gate.py` (ADR-336) runs the commands a
user's repository declares and, in `setup`, installs the stack's formatter/linter devDependencies and
writes their config files and package.json scripts into that repository. No new element or edge:
(a) the human actor is `founder`, already modelled; (b) the package registry the user's project
installs from stays unmodelled, the same treatment `model.c4` gives PyPI for lint-ratchet (the
modelled `npmRegistry` is Soleur's own publish target); (c) no new container or store; (d) access
relationships unchanged. Regenerate `model.likec4.json` with `bash scripts/regenerate-c4-model.sh`
(needs the pinned likec4 CLI) and run `bash plugins/soleur/test/c4-count-parity.test.sh` plus
`apps/web-platform/test/c4-code-syntax.test.ts`.

### Sequencing

None; the decision is true when this PR lands.

## Guard Contract

### Guard 1 — format-lint-gate check

**Property.** A gated project whose formatter or linter is missing, or whose format-check or lint command exits non-zero, never yields exit 0; and a gate command changed against the merge base is never reported as `commands=unchanged`.

**Assembly.** Every verdict flows through one chokepoint, `gate_project()`, which takes the resolved
per-role tool lists from `resolve()` (declaration → package.json scripts → config files → toolchain
built-ins) and the declaration comparison; `main()` returns the maximum code over the projects
`discover()` yields, and `discover()` itself fails when the repository has no project at all.
Three entry routes reach the chokepoint: `check`, `detect` (resolution only) and `setup`'s final
re-detect.

**Mutation matrix.**

| # | Mutation (design-derived) | Expected |
|---|---|---|
| M1 | `gate_project()` treats a missing formatter as pass | RED: the no-tools fixture exits 0 |
| M2 | a lint command's non-zero exit is ignored | RED: the `LINT_ERROR` fixture exits 0 |
| M3 | dispatch: `main()` returns 0 when no project is discovered in a repo with no manifest | RED: the no-project fixture must exit 1 |
| M4 | second member: only the first discovered project is gated (monorepo, clean app first, failing app second) | RED |
| M5 | an exemption is honoured for a role the declaration does not exempt | RED: declaration with formatter exempt and no lint |
| M6 | the gate-command comparison is skipped (agent-committed exemption) | RED: an `exempt.linter` added on the branch must print `GATE-COMMAND-CHANGED` and `commands=changed:exempt` |
| M7 | second tool of a role: only the first config-detected formatter runs (Biome clean, Prettier failing) | RED |
| M8 | `SKIP lint-ratchet(` output read as a pass | RED: stub ratchet printing SKIP with exit 0 yields exit 2 |

**Harness rows.**

- Suite edit: make the stub `biome` exit 0 regardless of `LINT_ERROR` → the lint-red case must go RED (the stub is the discriminator; every stub logs its argv and the case asserts the log line).
- Must-PASS non-canonical inputs: a Prettier + ESLint project (not the defaults) with clean stubs passes; a Go module whose stub `gofmt -l` prints nothing passes; a project whose only change is outside any project passes with the note.
- Anti-vacuity: the suite requires `fails == 0 && CASES >= 40` (floor set to the case count at implementation, raised in the same edit as any new row).
- Skill pins: for each of work, review and ship, the suite asserts the full `format-lint-gate.py" check` command inside the named section; gutting the section body while keeping the heading reds.

**Anchor.** The gate-command marker compares against the merge-base copy, which the branch cannot
edit; acting on it is skill text (review P1, ship PR-body section), not a mechanical block, by
design (v3). The defaults' second copy is the section prose, tied to the reference by the drift row.

## Plan Review Revisions

Panel: soleur:engineering:review:dhh-rails-reviewer, soleur:engineering:review:kieran-rails-reviewer,
soleur:engineering:review:code-simplicity-reviewer, soleur:engineering:cto (devex lens), plus the
scoped advisor consult (plan Step 4.5), the SpecFlow analysis and the sharp-edges catalogue pass.
All applied findings are Mechanical (engineering correctness or simplification); the conflicts
between the simplification panel and the earlier CTO rulings are technical rulings, settled here
and recorded in Decisions.

| Finding | Source | Applied |
|---|---|---|
| Stray-suppression scan answers no property in P1–P7 and costs a diff parser | DHH 2, simplicity | **Cut** from the script; the review line asks the reviewer to flag a suppression comment for a linter the project does not run |
| Config table of ~12 families is lasting drift cost | DHH 6, simplicity, CTO devex 5 | **Trimmed** to biome/prettier/eslint, ruff, go/cargo built-ins; the rest via the declaration |
| `install+`/`config_files+`, drift row keep two copies and fail on first prose wording | DHH 3, simplicity, advisor | **Cut**; `extends` kept (one level) because the contract lets nextjs-react/mastra state only additions |
| Install translation contradicts the Cut List | DHH 4, simplicity, Kieran | **Cut**; non-npm lockfile stops with the command to adapt, then `--skip-install` |
| `setup` step 9 vs "runs format once" contradiction; `--no-format` | DHH 5, Kieran 2, simplicity | `setup` runs `format` once; no flag |
| `NEW-EXEMPTION` only prints; narrowing `lint` is unwatched; agent can commit its own exemption | CTO devex 3, Kieran 8, sharp-edges 4, DHH 7 | Replaced by one **DECLARATION-CHANGED** guard over the whole declaration, exit 1 unless `--accept-declaration-change` (ship only, with PR-body section); **superseded in v3** by the GATE-COMMAND-CHANGED marker (Deepen-plan Revisions) |
| Discovery contradictions (empty set, no changes, root without manifest) | Kieran 3, advisor | `repo_has_projects` vs `gated_projects` split; no changes → every tracked manifest dir |
| Merge base ladder takes branch tips / tags | Kieran 4, advisor | Fully-qualified refs incl. `refs/remotes/origin/HEAD` |
| Declaration command semantics/cwd | Kieran 5 | `sh -c` in the declaration's directory, stated |
| Several configs of one role | Kieran 6 | Every detected tool of a role runs |
| Package-manager rule stated twice | Kieran 7, sharp-edges 9 | Lockfile only, one place |
| lint-ratchet `SKIP` exits 0 | Kieran 1 | SKIP line → exit 2 |
| Missing binaries vs package-manager exit codes | Kieran 11 | Existence checked before running |
| Conventions: git env scrub, output clipping | Kieran 12 | Adopted; `timeout_seconds` dropped (env var only) |
| Exit 1 vs 2 split adds rules | DHH 8, simplicity | **Kept** (sibling lint-ratchet convention; messages differ: fix the code vs fix the environment); the extra cost is one `max()` |
| Cut project discovery, default to git root | DHH 1 | **Not applied**: a monorepo with a new app is exactly the reported case; simplicity panel keeps nearest-manifest discovery |
| Cut go/rust built-ins | simplicity | **Not applied**: CTO devex names Go and Cargo as real customers; six lines, two fixture rows |
| Cut lint-ratchet composition | simplicity | **Not applied**: CTO F6 ruling; a ratchet-adopted ruff project would otherwise fail on its own baseline |
| Run the gate once per phase instead of per task on Soleur (~35 s) | CTO devex 1 | Loop runs `check` after tasks that changed files; cost recorded, accepted (the issue asks for the loop) |
| Exit-2 recipe with bounded retries | CTO devex 2 | Work reference table, one retry, then stop and report |
| SKIP-PREREQ makes AC10 vacuous | sharp-edges 2, advisor | Real-skill row requires all three stack skills to parse; while a prerequisite is unmerged the suite fails that row and the report says NEEDS-MERGE |
| `npm` stub must execute `run <script>` | sharp-edges 1 | Stub reads the script from package.json and runs it with `node_modules/.bin` on PATH |
| Byte headroom ≥ 50 B after the diff | sharp-edges 3 | AC11 tightened |
| Skill lines unpinned | sharp-edges 5 | Pin rows added (Guard Contract harness rows) |
| `expected_output` matches every line | sharp-edges 6 | Now `EXEMPT` |
| Pure functions cheaper in pytest | Kieran 9 | **Not applied**: one bash suite drives the real CLI; the parser rows run through `setup`/`detect` |
| File count wrong; dated sibling observation | sharp-edges 12, 13 | Corrected below |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "At the start of work on a project without them, set them up with the defaults for its stack (from the TypeScript/Node.js, Next.js/React and Mastra skills)." [issue] | `setup`; defaults block parser; work Phase 1 paragraph | mapped |
| 2 | "In an existing project, use what it has." [issue] | resolution order 1–4; `setup` no-op/partial arms | mapped |
| 3 | "Run them in the `work` loop, and make them a gate before review and ship." [issue] | work Phase 2 loop line + Phase 3; ship Phase 5.5 section | mapped |
| 4 | "Review fails a change to a project without them." [issue] | review line (P5) | mapped |
| 5 | "The rule is in `work`, `review` and `ship`" [issue Done when] | three skill edits | mapped |
| 6 | "a test shows a project with no formatter or linter gets them set up, and a change with lint errors does not pass the gate" [issue Done when] | format-lint-gate.test.sh setup and lint-red rows | mapped |
| 7 | "do not hard-code a second copy of the choices" [brief] | defaults block parsed from the stack skill | mapped |
| 8 | "Decide and record behaviour for stacks with no Soleur default yet … and for Soleur's own repo" [brief] | no-default arm; `.soleur-format-lint.json`; ADR; decisions | mapped |
| 9 | "Put detection/setup/gate logic in a script with tests rather than prose only." [brief] | `format-lint-gate.py` + `.test.sh` | mapped |
| 10 | "Keep edits to `work`, `review`, `ship` SKILL.md in small clearly headed sections" [brief] | bold/heading-led sections + reference file | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| format-lint-gate.py / .test.sh | asks 1–4, 6, 9 | asked |
| work/review/ship edits | asks 3–5, 10 | asked |
| work/references/format-lint-gate.md | ask 10 | inferred — justification: byte ceilings (skill-body-budget.json) leave no room inline |
| ship/references/merge-base-relative-lints.md | — | inferred — justification: byte offset required by the ship ceiling (69 B headroom) |
| `.soleur-format-lint.json` | ask 8 | asked |
| GATE-COMMAND-CHANGED marker | — | inferred — justification: without it the declaration (ask 8) is an unwatched way to disable the gate (CTO, Kieran, sharp-edges) |
| ADR-336 | — | inferred — justification: plan Phase 2.10 makes a new cross-skill gate contract an ADR deliverable |
| model.c4 sentence | — | inferred — justification: CTO F5, the plugin description lists every user-machine write surface |
| stack-skill block edits | ask 7 | asked |

### Split Assessment

- Subsystems touched: 3 — `plugins/soleur/scripts`, `plugins/soleur/skills`, `knowledge-base/engineering`
- Planned files: 17 (7 created incl. tasks.md, 3 lifecycle skills, 3 stack skills, model.c4, model.likec4.json, the plan, a learning at compound) | Estimated changed lines: ~950 (script ~450, test ~300, docs ~200)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the size is one script and its test, which cannot ship apart (the issue's Done-when is the test).

## Acceptance Criteria

- [x] AC1 — `setup --root <fixture TS project with no tools>` (fixture stack skills) exits 0, calls the stubbed `npm install` once with the block's argv, writes every `config_files` entry with its fenced content, adds `lint`, `format`, `format:check` to package.json without touching other keys, and runs `npm run format` once.
- [x] AC2 — `check` on that project exits 1 with a `LINT_ERROR` marker in a source file (output names the lint run) and exits 0 without it.
- [x] AC3 — an `UNFORMATTED_MARKER` fails the format check (exit 1).
- [x] AC4 — a project with neither tool fails `check` with both roles MISSING; a project with only ESLint fails `setup` naming the missing formatter and writes nothing.
- [x] AC5 — a Python project with no tools fails `setup` with "no Soleur default" (exit 1).
- [x] AC6 — Soleur-shaped declaration (lint commands + `exempt.formatter`) committed on the base passes and prints `EXEMPT`; with no `lint` and no linter exemption it fails.
- [x] AC7 — a declaration added or changed on the branch, or a changed `lint` script body, prints `GATE-COMMAND-CHANGED` with old and new values and `commands=changed:` in the RESULT line, without changing the exit code; an unchanged one prints `commands=unchanged`.
- [x] AC8 — monorepo with a clean app and a failing app exits 1 naming the failing app; a change outside every project in a repo that has projects passes with the note; a repo with no manifest at all fails.
- [x] AC9 — `detect` on this worktree (Soleur's own repo) reports the declaration's lint and the formatter EXEMPT, exit 0, without running a command.
- [x] AC10 — for each of the three real stacks, `setup --stack <s> --skip-install` on a scratch TS project writes the reference's config files and scripts; every reference command appears in its section prose (drift row) and each section links its reference; a missing stack skill fails the row (NEEDS-MERGE while a prerequisite is unmerged).
- [x] AC11 — package manager from the lockfile: a `pnpm-lock.yaml` project runs `pnpm run lint` (stub argv logged); a non-npm lockfile makes `setup` stop with exit 1 unless `--skip-install`.
- [x] AC12 — a ruff project with `.lint-ratchet/ruff.baseline.txt` resolves its linter to `lint-ratchet.py auto` (detect output); a ratchet stub printing `SKIP lint-ratchet(` with exit 0 yields exit 2.
- [x] AC13 — exit mapping: a lint command exiting 127 yields 2; a command exceeding `SOLEUR_FORMAT_LINT_TIMEOUT` yields 2; one exit-1 and one exit-2 project yield 2; a missing `node_modules/.bin/biome` with a biome config yields 2 naming `npm install`; unknown `--stack` yields 2.
- [x] AC14 — `next` + `@mastra/core` dependencies select `mastra`; a second `setup` run changes no file; a repo with no manifest yields `DEFERRED` and exit 0 from `setup`; Biome + Prettier both configured run both.
- [x] AC15 — each of work, review and ship contains the gate command inside its named section (suite pin rows; heading found exactly once, body non-empty).
- [x] AC15b — hardening: a planted `node_modules/.bin/biome` above the git root is never run; a timed-out command's child process is gone after the run; a config-file target that is a dangling symlink is not written through; `detect` runs no command (a declaration whose lint creates a marker file leaves it absent, while `check` creates it); a fixture run with `GIT_DIR` pointing elsewhere still gates the fixture.
- [x] AC16 — `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"` passes with at least 50 B of headroom for work, review and ship, recorded per file; `tests/scripts/test_lint_ratchet.py` (TestSkillPointers) still passes.
- [x] AC17 — `bash scripts/test-all.sh --affected` green; markdownlint clean on new and edited markdown; `scripts/lint-orphan-test-suites.sh` clean after `git add`. (2026-11-30, final tree fee52f585: 349/353 selected suites ran; every suite this item touches is green; 7 red + 1 killed are outside the diff (missing util-linux `script`, `gitleaks`, a pty, hook-contract env) or come from merged nextjs-react content (context-sanitize disposition row); markdownlint and orphan-suite lint clean.)

## Test Scenarios

`plugins/soleur/scripts/format-lint-gate.test.sh` implements AC1–AC15 with fixtures under one
`mktemp -d` root (synthesized content only). Stubs, each logging its argv to a log the rows assert:
`npm`/`pnpm` (`install …` exits 0 and drops the `biome` stub into `node_modules/.bin`; `run <name>`
runs the package.json script with `node_modules/.bin` on PATH; anything else exits 64);
`node_modules/.bin/biome` (`format .` exits 1 when a file holds `UNFORMATTED_MARKER`, `format --write .`
removes it, `lint .` exits 1 on `LINT_ERROR`; other flags exit 64); `eslint`, `prettier`, `gofmt`,
`go` and a ratchet stub for the existing-tool rows. Mutation battery M1–M8 plus the harness rows is
run by hand at work time against scratch copies of the script and recorded in the PR body.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO (soleur:engineering:cto) — design sound, keep a separate script (a different job
from lint-ratchet.py, composed with it). Rulings: F1 keep Soleur's formatter exemption, guarded
mechanically (now the GATE-COMMAND-CHANGED marker); F2 fail and name a partial setup, with a
compatibility table in the work reference; F3 no baseline engine; F4 run scripts through the
lockfile's package manager; F5 amend the plugin description in `model.c4`; F6 compose with
`lint-ratchet.py auto`, block (never pass) when python3 is absent, `detect` only for untrusted PR
heads, timeouts, pinned versions in the defaults blocks, exit 2 on Windows. Devex panel: bounded
exit-2 recipe, declaration change guard, trim detection families; accepted as above.

**Functional overlap (soleur:engineering:discovery:functional-discovery):** no trusted community
artifact combines setup-at-start, Soleur's stack defaults and a review/ship gate; nearest are
megalinter (AGPL-3.0, CI-oriented, its own defaults — no code copied) and small MIT format-on-edit
plugins. Nothing installed. Build in Soleur.

No Product/UX surface: the change edits skills and adds a script; no UI-surface file is in the Files lists.

## Decisions Made Without the Operator

- D1 Soleur's own repo: a declaration with an explicit formatter exemption, printed on every run, rather than failing Soleur's own PRs or calling markdownlint a formatter.
- D2 Exactly one tool present: `setup` fails naming the gap instead of adding the default beside a different existing tool.
- D3 Defaults format: one structured source per stack, `skills/<stack>/references/format-lint-defaults.md` (fenced `soleur-format-lint-defaults` block, `file=` fences, `extends` one level, `merge=json`), linked from the stack section; a drift row ties its commands to the section prose.
- D4 Pre-existing findings fail the gate; no new baseline engine. Ratchet-adopted ruff projects are judged by `lint-ratchet.py auto` (a SKIP from it is exit 2 under the gate); any other narrowing goes through the declaration and prints GATE-COMMAND-CHANGED.
- D5 package.json scripts run through the lockfile's package manager (CTO F4).
- D6 Non-npm lockfile: `setup` stops with the command to adapt, then `--skip-install` (no translation grammar).
- D7 Stray-suppression detection left to review, not the script (plan-review cut).
- D8 C4: amend the plugin system description only (CTO F5).
- D9 Byte ceilings: work and ship stay net-negative by moving existing lint prose to reference files.
- D10 Untrusted PR heads: `detect` only, never `check`.
- D11 Windows unsupported (exit 2); python3 absent (hosted runtime) is a disclosed SKIP carried into the PR body, never a pass.
- D14 A changed gate command is a marker acted on by review (P1/P3) and ship (PR-body section), not an exit code: an exit code would stop every work loop on a branch that legitimately edits the declaration (v3 over v2).
- D15 Soleur gets two declarations (root; `apps/web-platform`) so web-platform ESLint runs only when that app changes.
- D12 Detection limited to the JS tools, ruff, Go and Cargo; every other family is pointed at through the declaration.
- D13 Exit 1 vs 2 kept (environment vs code failures) against the simplification panel.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6.
- The skill byte-budget lint runs in lefthook pre-commit; commit the reference-file moves in the same commit as the skill additions or the commit is refused.
- `tests/scripts/test_lint_ratchet.py` pins exactly one `lint-ratchet.py auto` call per skill; do not touch those lines.
- The stack-skill branches had no commits on 2026-11-26 when planning started; re-check with `git log main..<branch>` at each step instead of trusting this line.
