---
title: An approval gate must list everything that runs the pushed code
date: 2026-12-29
category: workflow-patterns
module: plan
issue: 14893
related: [14934, 14935, 14926]
---

# Learning: an approval gate must list everything that runs the pushed code

## Problem

The plan for #14893 lets an agent push without a card and asks the owner to approve the merge. Seven reviewers read it, and its guards
listed the agent's own routes to a merge: tools, the credential broker, the shell token. The security review ran last, although the issue
asked for it. It found three gaps that nobody had named:

- A workflow in the customer's repository can hold `contents: write`. The agent changes a script that the workflow runs, pushes, and the
  workflow can merge without a card. In a static count of 200 public repositories, 14% had an explicit write token and 24% had no
  `permissions` block.
- Hosting services such as Vercel run the pushed code with their own keys, outside GitHub Actions.
- The secret scanner reports a real key as clean if the match contains "false" or the alphabet, because gitleaks' global allowlist drops
  it. Our own CI scan has the same gap (#14934).

## Solution

The CTO ruled: a repository whose workflow can merge keeps a card for every push; the setting warns about hosting services; the scanner uses
the default rules without the global allowlist. Phase 0.6 measures whether GitHub blocks such a merge.

## Key Insight

1. **"X cannot happen without approval" is a claim about every actor that runs the code, not only about the actor we gate.** After a push,
   CI and hosting services run the agent's code with their own credentials. List them before writing the guard.
2. **"Clean" is a claim about the scanner's exceptions too.** Plant a real-shaped value that contains an allowlisted word, not only a plain
   one.
3. **Run the security review in the first round when a plan changes who approves a write.** Here it came after seven other reviews, and its
   findings changed the setting, the cards, the partner conditions and the wireframes again.

## Session Errors

- **The security review ran last.** Recovery: CTO ruling, one more edit round, two more wireframe passes. **Prevention:** the bullet proposed
  for `plan-sharp-edges.md`.
- **The plan told the builder to copy migration 189, but migration 198 had changed what its loop finds.** Recovery: the database review
  caught it. **Prevention:** before naming a migration as a template, grep later migrations for the constraint or function it touches.
- **The plan cited a wrong merge-base commit.** Recovery: the check of claims against the code caught it. **Prevention:** run
  `git merge-base origin/main HEAD` when writing the line.
- **An issue body written and filed in one command was refused by the filing hook.** Recovery: wrote the file first. **Prevention:** none
  needed; the hook's message says what to do.
- **A `cd` into the scratch folder moved the shell to the main checkout.** Recovery: started each command with the worktree path.
  **Prevention:** pass scratch files as absolute paths.
- **Ten screen cases had no text until the fourth wireframe pass.** Recovery: the designer listed them; the CLO checked new texts.
  **Prevention:** ask the designer for "cases without a text" in the first pass.

## Tags

category: workflow-patterns
module: plan
