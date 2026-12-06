# Decision challenges: fix2-formatter-linter-gate

Headless plan-review output (2026-11-26). Mechanical findings were applied to the plan. The rows below are Taste
items from the named panel that the plan did not adopt; the plan keeps its default and records the dissent so
`ship` can surface it.

## Decision Classes

<!-- lint-infra-ignore start -->
| # | Challenge | Class | Plan default | Dissent (source) |
|---|-----------|-------|--------------|------------------|
| 1 | For tools `setup` installed in the same run, have `check` pass only the changed files to the default commands, so day one on an old codebase is not red on untouched code; ship the one-time reformat as its own PR | taste | whole-project commands; `setup` formats once and the work skill commits that formatting as its own commit | CTO (devex lens) |
| 2 | Drop the exit 1 / exit 2 split (both block) | taste | keep the split, matching lint-ratchet.py and separating "fix the code" from "fix the environment" | DHH, code-simplicity |
<!-- lint-infra-ignore end -->
