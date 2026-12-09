---
title: The opt-in was tested at both ends, and the env binding between them was not
date: 2026-12-06
category: test-failures
module: .github/actions/infra-credentials
tags: [composite-action, test-design, census, yaml, mutation-testing]
issues: ["#13199", "#13201"]
pr: "#13615"
---

# Learning: the opt-in was tested at both ends, and the env binding between them was not

## Problem

PR #13615 made the infra-credentials loader withhold the two account-wide R2 tokens unless a job
opts in (`r2-account-tokens: true`). Before the review it shipped 206 loader assertions and 525 census
assertions, all green, plus seven mutants. The review found three gaps that those suites could not
see:

1. **The wire.** The loader suite extracts the `run:` script and drives it with
   `R2_ACCOUNT_TOKENS_OPT_IN` already set. The census checks which workflow jobs pass which `with:`
   value. Neither checks the `load` step's `env:` line that connects the input to the variable.
   Changing it to `R2_ACCOUNT_TOKENS_OPT_IN: "true"` (every job opted in), or binding it to the other
   input, left both suites green. This is the same defect class as #7969/PR #8092 ("both endpoints
   pinned, wire unpinned"), and the review skill already names it. It recurred anyway, because the
   rule lives in review, not in work.
2. **Loader identity.** The census matched the loader with a substring (`"infra-credentials" in uses`)
   for opt-ins and an exact local-path regex for the one-step count. A remote pin
   (`owner/repo/.github/actions/infra-credentials@sha`), a `..`-spelled path, a renamed copy, or a
   wrapper nested one directory deeper all fell through one check or the other.
3. **Values that YAML had already converted.** `yaml.safe_load` turns `yes`, `on` and `True` into
   booleans, and the walker read them back as `"true"`. So the census accepted a value the loader
   itself refuses. `.strip()` also hid `' true'`.

## Solution

- Loader row r2.12 parses the `load` step's `env:` and requires the exact expressions
  `${{ inputs.r2-account-tokens }}` and `${{ inputs.github-app-runtime-token }}`. It then runs the same
  check against three single-line mutants of `action.yml` and requires each one to go red.
- The census has one `is_loader()`, built on the existing `g7f_target()` normaliser, and requires the
  canonical spelling `./.github/actions/infra-credentials`. It walks every composite at any depth
  under `actions/` from parsed YAML and refuses any non-loader step that takes an opt-in input. It
  reads opt-in values through a `SafeLoader` subclass with only the bool resolver removed, with no
  strip. Five new mutants, all red.
- Both opt-in inputs are now checked before any `$GITHUB_ENV` write (CTO D1). An alias holding an R2
  value is refused (D4), and key names are compared upper-cased in both export loops (D5).

## Key Insight

When a test drives a script with its environment pre-set, it has tested the script, not the
binding. Every `inputs.* -> env:` line in a composite action is a third component. Pin it by parsing
the step and asserting the exact expression, then mutate that line. And a census that reads YAML
through `safe_load` cannot check a value the consumer receives as a string, so read the raw scalar.

## Session Errors

1. **Planning subagent failed on an account-selection API error** (forwarded). Recovery: re-run.
   **Prevention:** none needed; transient.
2. **Discoverability check used `gh`, which the preflight allowlist rejects** (forwarded). Recovery:
   replaced by grep. **Prevention:** plan discoverability checks use repo-local reads only.
3. **A citation-check agent wrote temp copies outside the scratchpad** (forwarded). Recovery:
   deleted. **Prevention:** brief agents with the scratchpad path and a no-write rule.
4. **The ruling gate failed on seven bad-shape rows** (forwarded). Recovery: reshaped, PASS.
   **Prevention:** write every row as `Ruled by <owner>, <date>: <ruling> - <why>` from the start.
5. **The first review scan gate refused**: the census file hit the 30 s shellcheck bound under a load
   average of about 100. Recovery: rerun, `ok`. **Prevention:** none; the gate's refuse-then-rerun
   behaviour is correct under load.
6. **`/usr/bin/time` was missing.** Recovery: bash `SECONDS`. **Prevention:** do not assume GNU time.
7. **Stop hooks flagged unkept-promise closings.** Recovery: "Paused: ..." lines.
   **Prevention:** end a turn on a state, not on "I'll do X next".
8. **The env-wiring gap shipped through the work phase** (review P2). Recovery: r2.12 plus mutants.
   **Prevention:** a work-skill sharp edge (routed in this PR): pin every composite `inputs.* -> env:`
   binding.
9. **Census loader identity and YAML bool-coercion holes** (review P3). Recovery: `is_loader()`, the
   raw-scalar loader, and five mutants. **Prevention:** route any `uses:` identity test through the
   existing normaliser, never a substring.
10. **gar.1 failed on its first run**: `run_loader`'s `${6:-false}` turned an explicit `""` into
    `false`. Recovery: `${6-false}`. **Prevention:** a harness knob that tests "empty" must use `-`,
    not `:-` (the R2 knob already did).
11. **An edit-script anchor did not match** (the r2.8 pass string sat on the grep line). Recovery:
    re-anchored. The script refuses on any mismatch, so nothing landed half-applied.
    **Prevention:** keep the per-replacement count assertion.
12. **`actionlint` was killed at its 120 s timeout** (a shellcheck child was terminated under load).
    Workflows were unchanged in the fix round, so CI's run stands. **Prevention:** run actionlint with
    a 600 s bound on a loaded host.
13. **Five auto-compactions in one session.** **Prevention:** the resume prompt recommends a fresh
    session for ship.
14. **A third consumer of the binding broke in CI** (`test-scripts (8/12)`). The load drive in
    `tests/scripts/test-cf-account-migration-scope.sh` parses `action.yml`'s `env:` map with
    `inputs\.([a-z-]+)`, so the digit in `r2-account-tokens` made it fatal as an unknown form; 11
    checks never ran. The suite was not in the locally selected set. Recovery: `[a-z][a-z0-9-]*`,
    82/82. **Prevention:** when a composite action gains an input or an `env:` binding, run every suite
    that reads that `action.yml`: `git grep -l 'infra-credentials/action.yml' -- tests scripts
    apps/*/infra`, not only the suites named in the plan.
15. **The technical-ruling gate failed at ship on a "Ruled by lead" row.** Recovery: the row changed
    nothing, so it moved below the table as a note. **Prevention:** a wording check that changes
    nothing is a note, never a table row.
