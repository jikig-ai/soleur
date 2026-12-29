---
title: "A limit on a query's size does not limit what it expands to"
date: 2026-12-28
category: security-issues
module: apps/web-platform/server/credential-broker
issue: 14892
tags: [graphql, denial-of-service, memory, limits, credential-broker, planning]
---

# Learning: put the limit where the memory is used, and measure it on the build that ships

## Problem

The plan for checked GraphQL reads limited the request body to 64 KiB, 4,000 tokens and 4,000 fields. The check expands fragments in place and
prints a new query. A reviewer sent one long string in a fragment, spread ten times in a second one, and so on. The query kept every limit, printed
as 195 MB and used 489 MB in a test process. The proxy chain has 256 MiB and is not restarted in a session.

The memory figures had their own mistakes. They came from the ESM build of the parser, while the bundler ships the CommonJS one. They came from a
few queries, while V8 lets the heap grow as long as it may: 1,000-token queries took 49 MB after 400 rounds and 78 MB after 3,000.

## Solution

- The walk counts depth, selections and output bytes after expansion, and stops before anything is printed.
- The limit is 1,000 tokens, about three times what gh needs (at most 350).
- The memory test sends hundreds of queries at the limit, and the reviewer's query, through the real chain.
- `--max-semi-space-size=2` kept 3,000 rounds at 30 MB. It is the first lever if the chain's row exceeds its budget; lower limits are the second.

This is the plan's design. The rewriter is not built yet, so the figures come from a prototype on Node 26, not from the real hook on the image's Node 24.

## Key Insight

A limit protects a resource only at the point where that resource is used. For anything that expands (fragments, aliases, templates, archives),
limit the output while it is being built. And one round shows the cost of a request, not the peak of a process: measure the burst, on the shipped
bundle, with the process's own flags.

## Session Errors

1. **Limits were set from friendly input.** The plan used gh's own queries and a flat stress query. Recovery: the security review's query is now a
   planned test. **Prevention:** for each limit, write the smallest input that keeps it and costs the most.
2. **The wrong build was measured.** Recovery: measured again on the CommonJS bundle. **Prevention:** build the prototype with the options of the
   real bundle script.
3. **The measurement script miscounted tokens** (seven for a form that has eight), so it stopped with a parser error. Recovery: corrected and run
   again. **Prevention:** let the parser report its own token count.
4. **A command template could run text as code.** `gh api -f body="<text>"` runs what stands between backticks in a Markdown description. Recovery:
   the text comes from a file. **Prevention:** try a command template once with backticks and `$HOME` in each value.
5. **Binding CLO conditions, a licence notice and several pinned test files were missing after the review was applied.** Recovery: a separate check
   of the plan against the saved rulings. **Prevention:** save the rulings in the branch, and compare them line by line before closing the plan.
6. **Turns ended on named next steps.** Recovery: the stop hook, and the steps were done in the same session. **Prevention:** already enforced by
   `unkept-promise-hook.sh`.
7. **A commit was put in one command with a `$R` path**, so the secret-scan hook refused the whole command, including the file it would have
   written. Recovery: separate steps with literal paths. **Prevention:** already enforced by the hook; keep `git commit` in its own command.

## Tags

category: security-issues
module: apps/web-platform/server/credential-broker
