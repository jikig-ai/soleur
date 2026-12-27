---
title: A name-based credential filter split git's environment config and broke every git call
date: 2026-11-30
category: integration-issues
module: plugins/soleur/scripts/format-lint-gate.py (child_env)
tags: [env, git, security-hardening, subprocess, testing]
issues: []
---

# A name-based credential filter split git's environment config and broke every git call

## Problem

A review round widened the gate's credential-name filter for repository commands from
`TOKEN|SECRET|PASSWORD|...` to include `KEY`. The suite stayed 79/79 green. Running the real
`check` on the branch then failed every declared Soleur lint: `git ls-files` printed
`error: missing config key GIT_CONFIG_KEY_0` and the markdown sweep enumerated 0 files.

Git reads configuration from the environment as a numbered family: `GIT_CONFIG_COUNT=n` plus
`GIT_CONFIG_KEY_0..n-1` and `GIT_CONFIG_VALUE_0..n-1`. The new pattern removed the `KEY_<i>`
members and kept `COUNT`, which git treats as a malformed config and refuses to start. The sandbox
sets this family (`include.path`), so it is present on every run here and absent from the fixtures.

## Solution

Treat the family as one unit: `GIT_ENV_CONFIG = ^GIT_CONFIG_(COUNT|KEY_[0-9]+|VALUE_[0-9]+|PARAMETERS)$`
passes whole, before the name filter applies. A suite row runs a declared `git rev-parse` with
`GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.abbrev GIT_CONFIG_VALUE_0=12` and requires exit 0.

## Key insight

A name filter over an environment assumes each variable stands alone. Some consumers read
variables as a set with a count, and removing part of the set is worse than removing all of it.
Before widening a name filter, list the multi-variable protocols in the environment it filters
(`GIT_CONFIG_*`, `GIT_CONFIG_PARAMETERS`, `npm_config_*`) and decide each family as a whole. The
hermetic suite could not see this, because its fixtures never inherit the operator's environment;
running the real command on the real branch (the QA step) found it in one run.
