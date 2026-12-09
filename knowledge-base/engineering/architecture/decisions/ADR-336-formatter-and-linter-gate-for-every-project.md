---
title: Formatter and linter gate for every project
status: active
date: 2026-11-27
issue: ISSUE_PENDING
supersedes: null
related: [290, 229]
---

# ADR-336: Formatter and linter gate for every project

## Context

Projects built through `soleur:work` could end up with no formatter and no linter; the type checker
was the only static gate. Formatting drifted, suppression comments appeared for linters the project
never ran, and lines grew without bound. Nothing in `work`, `review` or `ship` asked whether a
project had a formatter or a linter, so the gap was visible only to a human reading the code.

The stack skills `typescript-node`, `nextjs-react` and `mastra` each state their formatter and linter
defaults in a `## Formatter and linter defaults` section. Soleur's own repository has lint tooling
(a markdownlint sweep, two ADR-290 ratchets, the web-platform ESLint flat config) but no code
formatter. The lifecycle SKILL.md bodies sit at their byte ceilings (ADR-229).

## Decision

1. **One deterministic script owns the rule:** `plugins/soleur/scripts/format-lint-gate.py` with
   `detect` (resolve, run nothing), `check` (run every resolved command) and `setup` (keep what a
   project has; install the stack defaults when it has neither). Exit 0 pass, 1 gate failure,
   2 infrastructure; the run's exit is the maximum over projects; 126/127 and signal deaths are 2.
   Each project ends with one `RESULT` line carrying `next=` for the agent.
2. **Resolution order per project and role:** the nearest committed declaration
   `.soleur-format-lint.json` (commands and stated exemptions; it governs completely), then
   package.json scripts run through the lockfile's package manager, then config files (Biome,
   Prettier, ESLint; ruff, composed with `lint-ratchet.py auto` when a ratchet baseline exists),
   then the go and cargo built-ins. Every other tool family is pointed at through the declaration.
   Walks never leave the git root.
3. **One source for the defaults:** `skills/<stack>/references/format-lint-defaults.md` holds a
   fenced `soleur-format-lint-defaults` block (`extends` one level) and `file=`-tagged config
   fences (`merge=json` deep-merges onto the extended stack's file). Each stack section links it;
   `format-lint-gate.py defaults --stack <s>` fails when a command it sets is not stated in the
   section prose. The script never carries a copy of the choices and resolves the skills from its
   own path, never from the repository it gates.
4. **Partial setups fail and name the gap.** `setup` never adds the stack default beside a
   different existing tool; the work reference's compatibility table says what to add. A stack
   with no Soleur default fails naming what is missing. A repository with no project fails.
5. **A changed gate command is a marker, not an exit code.** When a declaration or a resolved
   `lint`/`format:check` script body differs from the merge base, every run prints
   `GATE-COMMAND-CHANGED` and `commands=changed:<keys>`. Review reports an added exemption or a
   narrowed command as P1; ship copies the lines into the PR body. An exit code would stop every
   work loop on a branch that legitimately edits the declaration.
6. **Soleur's own repository** carries two declarations (root; `apps/web-platform`) with the
   formatter exempted and the reason stated, printed on every run.
7. **Skill wiring:** `work` (setup at Phase 1, check in the task loop and at Phase 3), `review`
   (gate failure = P1; `detect` only for a fork head because `check` executes repository commands)
   and `ship` (mandatory gate in Phase 5.5) each carry one short headed section pointing at
   `skills/work/references/format-lint-gate.md`. Existing lint prose moved to reference files keeps
   all three under their ADR-229 ceilings.

This ADR extends ADR-290 in one respect: under the gate, a `SKIP lint-ratchet(` from the ratchet
is exit 2 (nothing was linted), where `lint-ratchet.py auto` alone exits 0.

## Alternatives Considered

| Alternative | Why not |
|---|---|
| A prose-only rule in the three skills | Not checkable; the issue asked for a script with tests |
| Defaults copied into the script | A second copy of the stack choices; drifts from the skills |
| Parsing the stack sections' prose directly | Prose is not an API; config bodies would load with every skill |
| Auto-adding the default next to an existing different tool | Double linting or conflicting style rules (Biome beside ESLint) |
| A new baseline engine for pre-existing findings | Duplicates ADR-290; the reviewed declaration is the narrowing path |
| Running package.json script bodies directly | Breaks pre/post hooks, nested `npm run`, workspace bins |
| An exit code for a changed declaration | Stops every work loop on the branch that adds Soleur's own declaration |
| A stray-suppression scanner in the script | Answers no stated property; left to review |
| Detecting every tool family | Lasting maintenance cost; the declaration covers the long tail |
| Failing Soleur's own repository, or calling markdownlint a formatter | Blocks every Soleur PR, or misstates what markdownlint is |

## Consequences

- Every Soleur work run on a TS/JS project without tooling gains Biome (or the stack variant) and
  three package.json scripts, plus one formatting commit.
- Soleur's own PRs pay ~18 s per gate run, plus ~17 s when `apps/web-platform` changes.
- A project with unusual tooling needs a declaration; a stack with no default needs one by hand.
- Python and Windows: the gate needs python3 (a disclosed SKIP where it is absent) and refuses on
  Windows (exit 2; WSL works).
