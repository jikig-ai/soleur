---
title: Test a Workflow port by running it under stubbed globals, not by pinning its source text
date: 2026-11-30
category: test-design
module: plan-review Workflow port (plugins/soleur/skills/plan-review/workflows/plan-review.workflow.js)
tags: [testing, workflow, mutation-testing, drift-guard, plan-review]
issues: []
---

# Test a Workflow port by running it under stubbed globals, not by pinning its source text

## Problem

The stack-gated plan-review panel shipped with the repo's usual Workflow-port guard: the pure
functions live in `lib/eng-panel.mjs`, a copy is inlined in the Workflow script, and a normalized
parity test checks that the two copies match. Every other workflow check was a regex over the
script's source (`computeEngPanel(stack)` appears, `scripts/detect-stack.sh` appears, an
`agentType:` line exists for each key).

Two review seats mutated copies of the tree. 18 of 24 one-line edits left the suites green. Examples:

- spawning a literal `['dhh-rails', 'kieran-rails', 'code-simplicity']` panel while `engPanel` was
  still computed and logged;
- re-binding `computeEngPanel` after its declaration (the extractor compares the first declaration;
  at runtime the last one wins);
- keeping the anchor alive inside a comment (`/* computeEngPanel(stack) */`);
- dropping `--plan` from the detect command, which made the script always answer for the repository
  root.

The parity guard proved that the tested copy matches the copy that runs. Nothing checked that the
running script uses that copy.

## Solution

Run the script. A Workflow script is a function body that uses the globals `args`, `agent`,
`parallel`, `phase`, `log` and `budget`. Remove `export` from `meta`, wrap the body in
`new AsyncFunction("args", "agent", "parallel", "phase", "log", "budget", src)`, and pass stubs.
The `agent` stub returns a canned result for the detect step and records every reviewer spawn.
Then assert on behaviour:

- the exact `agentType` list spawned for a Rails, a TypeScript, a mixed and an unknown stack, and
  for a failed probe;
- that every spawned `agentType` resolves to an agent file;
- the reviewer axes in the report;
- the exact command the detect prompt asks the agent to run;
- that the detect schema requires the field.

The harness is about 30 lines in `plugins/soleur/test/plan-review-eng-panel.test.ts`. It killed
every workflow-wiring mutant the reviewers found, plus the ones added afterwards. The final battery
was 36 mutants: all killed, and the control stayed green.

For prose pins in SKILL.md, remove HTML comments before matching. Pin each table row with an
anchored line, and write a negative pin as a per-line rule (for example, "no line names all three
agents"), not as one exact sentence.

## Key insight

A parity guard and a source regex test the text. A stub-runtime run tests what the script does. If
a Workflow port makes a decision, run it under stubs. Keep the parity guard only for the pure
function.
