---
title: GitHub's pull_request_target default block is lifted repo-wide by any Actions event policy
date: 2026-12-03
category: integration-issues
module: github-actions (Actions event policies; scripts/lint-actions-event-policy.py)
tags: [github-actions, pull_request_target, actions-policy, pyyaml, static-guard, terraform-provider-gap]
issue: 13445
---

# Learning: one path-scoped Actions policy lifts the `pull_request_target` block for the whole repo

## What happened

On 2026-12-02 GitHub started blocking `pull_request_target` on public repositories that have no Actions event
policy. From about 07:54Z on 2026-12-03 every `pull_request_target` workflow in jikig-ai/soleur (`cla.yml`,
`cla-evidence.yml`, `dev-ledger-reconcile.yml`) failed at startup. The runs end in `startup_failure`, and
the annotation on run 47079195740 reads:

> GitHub restricts `pull_request_target` on public repositories by default. To allow the event trigger, configure
> an Actions policy.

The repo had zero policies at the time (`GET repos/jikig-ai/soleur/actions/policies?has_parents=true` with
`X-GitHub-Api-Version: 2026-03-10` returned `total_count: 0`). Two of the three workflows back required CLA checks,
so no PR could merge. The fix was two repository policies, each one `restrict_action_events` rule scoped with
`conditions.workflow_path`: 20687 for the CLA pair and 20709 for `dev-ledger-reconcile.yml`.

## The surprise: the lift is repo-wide, not per path

`dev-ledger-reconcile.yml` started on `pull_request_target` (run 47081720184, 10:00:34Z, queued with a job, not
`startup_failure`) while only policy 20687 existed. 20687 was created at 10:00:22Z and its `workflow_path` covers
only `cla.yml` and `cla-evidence.yml`. So once any policy exists, GitHub no longer applies its default block to any
workflow in the repo, including a new one nobody reviewed.

GitHub's docs say the default applies to public repos "that do not already have an applicable Actions event
policy" and never define "applicable". They also say the default "currently runs in evaluate mode", so this can
change. That is why 20709 stays even though it is redundant today.

## Consequence: the static guard is the sole control

With the default lifted, GitHub stops nothing. The only thing that keeps an unreviewed `pull_request_target`
workflow off `main` is the required CI guard `scripts/lint-actions-event-policy.py`. It requires the set of workflows
that declare the event to equal the policies' `workflow_path.include` union, and each file's full trigger set to
equal its policy's `allowed_events`. Treat it as load-bearing: it is a required member of `guards-ruleset`, it has
its own mutation suite, and its input files have CODEOWNERS rows. The twice-daily live `--check` compares the
committed canonical with GitHub's state. It **detects** a canonical entry with no live policy within about 12 h, but
it cannot **prevent** that workflow from running in the meantime.

## Parsing traps the guard had to close (all measured)

- **PyYAML reads the bare key `on` as boolean `True`.** `doc.get("on")` returns nothing for every workflow, and a
  guard built on it sees no triggers and passes. Read `doc.get("on", doc.get(True))`, and assert that at least
  one file declares the event, so a vacuous parse goes red.
- **A duplicate key is kept silently, last one wins.** `on: pull_request_target` followed by `on: push` parses to
  `{True: 'push'}` under `safe_load`. Parse with a `SafeLoader` subclass whose mapping constructor raises on a
  duplicate key at any depth.
- **A quoted `"on"` coexists with the bare `on`.** `"on": push` plus `on: pull_request_target` parses to
  `{'on': 'push', True: 'pull_request_target'}`, and `doc.get("on", doc.get(True))` sees only `push`. A document
  with both keys must fail closed (exit 2).
- **`glob` skips dotfiles.** `glob('*.yml')` does not return `.evil.yml`. Enumerate with `os.scandir`, match the
  extension case-insensitively, and fail closed on a symlink or a subdirectory holding YAML.
- **Never grep for the trigger.** A comment or a `run:` string that names `pull_request_target` is not a trigger,
  and a reflowed key is still one. Parse the YAML.

## Why this is not in Terraform

`integrations/github` has no Actions-policy resource: not in the locked 6.12.1, not in the latest 6.13.0, and the
upstream PR (integrations/terraform-provider-github#3725) closed unmerged on 2026-11-25. The policies are a canonical
JSON (`scripts/actions-event-policy-canonical.json`) plus `scripts/apply-actions-event-policy.sh --check|--apply`.
The `--apply` mode is an operator-authorized live write. Rationale, rejected alternatives, commands and rollback are
in `infra/github/README.md#actions-event-policies`, and ADR-032 carries a dated addendum.

## Rule

- When GitHub adds a default deny that any policy lifts, measure whether the lift is per scope or global before
  you rely on the scope. Here it was global, so the scoped policy is documentation, and the real control has to
  live in CI.
- A guard that reads workflow triggers must parse with duplicate-key rejection, handle both the `on` and `True`
  keys and refuse when both are present, enumerate with `os.scandir`, and fail on zero matches.
