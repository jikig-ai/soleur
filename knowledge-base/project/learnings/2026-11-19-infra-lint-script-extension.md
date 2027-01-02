---
module: workflow
date: 2026-11-19
problem_type: process_issue
component: tooling
symptoms:
  - "The infra-document lint command exited 127 because the named shell script did not exist"
root_cause: unverified_command_path
severity: low
tags: [lint, command-discovery]
---

# Discover the infra lint entry point before running it

The infra-document linter is `scripts/lint-infra-no-human-steps.py`, not a
same-named shell script. A guessed `.sh` invocation failed before it scanned
anything. Discover the path with `rg --files` and inspect `--help`; rerun the
actual linter against the changed documents and use its own exit status.
