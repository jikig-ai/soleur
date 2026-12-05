---
title: My closed-world guard exempted a directory that production executes
date: 2026-12-05
category: test-failures
module: apps/web-platform/infra (pr-plan-inert-tfvars suite), scripts/key-rotate.sh
tags: [guard-contract, closed-world, exemption, mutation-testing, review]
issues: ["#13461", "#11927", "#13599", "#13600"]
pr: "#13586"
---

# Learning: my closed-world guard exempted a directory that production executes

## Problem

PR #13586 added `apps/web-platform/infra/tests/pr-plan-inert.tfvars` (inert placeholder values for the
`pull_request` plan job) and a suite whose stated property was "only the PR plan step reads this file".
The suite searched tracked files for two needles (`-var-file` and the fixture's literal path) and exempted
"test-class" files by directory (`tests/`, `test/`). Its 48 assertions and its own mutation matrix were green.

The review panel's structural seat enumerated every path by which Terraform can read a variables file and
proved two bypasses in a sandbox, each leaving the suite green:

1. A `-var-file` glob appended to `tests/scripts/lib/*.sh`. Those files are not tests: apply workflows
   `source` or execute them. The directory exemption covered them.
2. `cat tests/*.tfvars > ci.auto.tfvars` in an apply workflow. It names neither needle, and Terraform
   auto-loads `*.auto.tfvars`.

Either would have pushed placeholder deploy-webhook credentials to production hosts on the next apply.

The same pattern recurred on the #11927 side: the "only soleur/dev copies" predicate was proven at the
guard, while the apply, the notify close arm and the F4 sentence could each be weakened to plain list
membership with all 670 assertions green.

## Solution

- Exempt test files by suffix (`*.test.*`, `*.spec.*`) plus a closed list of named files with exact hit
  counts. An unlisted hit, a changed count, or a listed file with no hits left is a violation.
- Add a third needle row (6d) for writes or copies into auto-loading names (`*.auto.tfvars`,
  `terraform.tfvars`, the `.json` forms) and for `tests/*.tfvars` globs, with its own closed list.
- Narrow the `knowledge-base/` exclusion to plans, specs and archives, so a runbook that prescribes
  the fixture is caught.
- Run `git check-ignore --no-index`. Without `--no-index` git skips tracked files, so the row could never fail.
- For each arm of a key-scoped predicate (guard, apply, notify close, F4), add a row that drives a
  mislisted key through that arm and goes red when the arm is weakened to membership.

Suite: 48 to 68 assertions (pr-plan-inert) and 670 to 685 (key-rotate). Each new row was shown red on a sandbox mutant.

## Key Insight

A guard whose name states a closed-world property ("only X reads Y") is checked against the paths you
thought of, not the paths that exist. Two places leak:

- An **exemption keyed on a directory** trusts that nothing production runs lives there.
- A **needle list** trusts that every read names the needle.

Enumerate the reads from the consumer's side (here: every way Terraform loads variables) and key exemptions
on file identity with counts. This extends the 2026-12-01 learning
(`2026-12-01-a-no-reference-guard-must-be-a-closed-allowlist-not-a-root-list.md`: close the allowlist; this one adds:
close the exemptions too) and the 2026-12-04 learning
(`2026-12-04-my-guard-named-a-property-and-checked-one-file.md`), which covered the Assembly of a guard
over one script.

## Session Errors

1. **The new guard suite proved a narrower property than its name (2 P1, found in review).** Recovery: row 6b
   rekeyed on suffix plus a counted list, new row 6d, sandbox mutants M14–M20. **Prevention:** plan
   sharp edge added (closed-world exemptions are keyed on file identity, and reads are enumerated from the consumer).
2. **The key-scoped predicate was pinned only at the guard (review P3 x4).** Recovery: rows D7.4–D7.8, C7.18j,
   C7.18i. **Prevention:** the same sharp edge covers it: every arm that re-checks a predicate needs its own mislisted-input row.
3. **`git check-ignore` without `--no-index` passes on a tracked file whatever the rules say.** Recovery:
   `--no-index` plus a mutant. **Prevention:** recorded here; any ignore-rule assertion on a tracked file uses `--no-index`.
4. **guard-vacuity-floor credited the suite's floor through an unrelated one-line `if …; then printf …; fi`
   that died with a syntax error after printing the sentinel.** Recovery: reshaped `stem_floor`; the
   classifier fix and a second affected suite are filed as #13599. **Prevention:** #13599.
5. **Shard manifests carried a new `generated-at` after an incremental regen.** `main` changed the generator
   (#13545) during review. Recovery: restored main's four header lines after merging main.
   **Prevention:** #13545's generator now keeps the stamp; regenerate after the final sync with main.
6. **The runbook used the past tense for a retirement this unmerged PR performs.** Recovery: "is retired by
   #13586". **Prevention:** write a PR-performed change as "by #N", never as a dated past event.
7. **A fix agent defined a test helper (`nrow_cc`) after its first use. The converted rows printed
   "command not found" and silently dropped out. A pre-existing row (D6.5e) was vacuous for the same reason.**
   Recovery: moved the definitions. **Prevention:** after editing a bash suite, grep its log for
   `command not found` before reading the pass count.
8. **B40b flaked under `pipefail` (`… | grep -qx` SIGPIPE), red in 3 of 9 runs.** Recovery: `grep -x … >/dev/null`.
   **Prevention:** an existing known class; never `grep -q` the tail of a pipeline under `pipefail`.
9. **The first scan-gate run was piped to `tail` and lost its verdict line.** Recovery: re-ran to a file.
   **Prevention:** existing rule (never pipe a command whose output is the verdict).
10. **`gate-or-skip.sh` printed `AFFECTED_GATE_REFUSED reason=runner-refused`.** Not a pass; CI was the gate,
    per the standing limits. **Prevention:** none needed (one-off environment refusal, reported as such).
11. **My QA file-existence check printed `ok` for a file that does not exist.** `ls $(empty)` lists the cwd and
    exits 0. Recovery: re-checked directly. **Prevention:** test existence with `[ -e "$f" ]` only.
12. **Forwarded from planning:** the fixture was first gitignored by `*.tfvars`, and the first draft cited
    wrong suite-only merges. Both were corrected in the plan. **Prevention:** none new (caught in deepen).
13. **`gh issue create` needed a literal `--body-file` path and the `meta/machinery` label.** Recovery: retried.
    **Prevention:** existing label convention; one-off.

## Tags
category: test-failures
module: apps/web-platform/infra
