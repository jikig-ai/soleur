# Tasks: codify the pull_request_target Actions event policies and guard them (#13445)

Plan: `knowledge-base/project/plans/2026-12-03-fix-pull-request-target-actions-policy-plan.md`

## Phase 0: Precondition (outside this plan)

- [ ] 0.1 Confirm live P1 (20687) and P2 (20709) exist. This plan makes no POST, PUT, PATCH or DELETE.

## Phase 1: Setup and tests first (RED)

- [ ] 1.1 Write `scripts/actions-event-policy.test.sh`. It contains the Guard 1 rows 1–18, H1–H3, H5 and H6, and the Guard 2 rows 1–8 and H1–H6. It uses a stubbed `gh`, declares its own row total, and fails on `0 passed`.
- [ ] 1.2 Register the suite in `scripts/test-all.sh` with a single `run_suite` line, placed next to the `verify-marketplace-ruleset` line.
- [ ] 1.3 Run the suite and confirm it is RED, because the target files are still absent.

## Phase 2: Core implementation (GREEN)

- [ ] 2.1 Create `scripts/actions-event-policy-canonical.json`, with P1 and P2 matching the live policies byte for byte.
  - [ ] 2.1.1 Settle the meaning of `target` from the REST reference, then record it or document why it is compared.
- [ ] 2.2 Create `scripts/lint-actions-event-policy.py` (PyYAML, parsing `on`/`True`).
  - [ ] 2.2.1 Run the canonical schema checks.
  - [ ] 2.2.2 Run the cross checks both ways and check that the event sets are equal.
  - [ ] 2.2.3 Exit 2 on a file that does not parse, is empty, or is not a mapping. Treat a missing `on` as no events.
  - [ ] 2.2.4 End every failure with a remedy block that points to `infra/github/README.md#actions-event-policies`.
  - [ ] 2.2.5 Add the anti-vacuity counts and the `OK:` line.
- [ ] 2.3 Create `scripts/apply-actions-event-policy.sh`, with `--check`, `--apply` and exit 64 on bad flags.
  - [ ] 2.3.1 Pin the API version to `2026-03-10`, read REPO from the canonical, and require a non-empty `GH_TOKEN`.
  - [ ] 2.3.2 Add an EXIT trap and a `finish` helper. Any exit that is not finished reports `unverifiable` and exits 2.
  - [ ] 2.3.3 Classify policies from the LIST response: `parent` comes from the list, and detail GETs run only for repository policies.
  - [ ] 2.3.4 Normalize as follows: compare the whole objects, sort without de-duplicating, and treat a missing `exclude` as `[]`.
  - [ ] 2.3.5 Have `--check` print the write that `--apply` would make. `--apply` must never write duplicate names, never delete unmanaged or parent policies, stop on a partial failure, and re-check at the end.
  - [ ] 2.3.6 Confirm the update verb from the REST reference.
- [ ] 2.4 Run the suite to GREEN. Run the live-tree lint and expect `OK`. Run the read-only live `--check` and expect `verdict=clean`.

## Phase 3: CI wiring

- [ ] 3.1 In the `ci.yml` `guards-ruleset` job, add the `actions-event-policy` and `actions-event-policy-selftest` steps after `marketplace-manifest-guard-probe`, plus the `member` line. Then run `lint-umbrella-aggregate.sh` and `required-checks-canonical-parity.test.sh`.
- [ ] 3.2 Change `scheduled-terraform-drift.yml` `drift-check`:
  - [ ] 3.2.1 Add a narrow-shape mint step (`administration:read`, `repositories: soleur`, `continue-on-error`).
  - [ ] 3.2.2 Add a probe under `env -i`, with the verdict taken from rc, placed directly before "Ensure infra-drift label exists".
  - [ ] 3.2.3 Add a "Create or update Actions event policy issue" step, placed after the label step and before "Enforce token-drift result". It dedupes on the exact title and never offers `terraform apply` as the remedy.
  - [ ] 3.2.4 Fold the policy failure into the label, email-prepare and email `if:`s. Build ALERT_TYPE and the subject from every cause, and include the escaped report.
  - [ ] 3.2.5 In the Sentry `ok` branch, add `steps.actions_event_policy.outcome != 'failure'` (R12).
- [ ] 3.3 Census G7f: change 4 to 5, add a dated comment, and update the prose.
- [ ] 3.4 Add a step-order arm to `terraform-drift-step-order.test.sh`. It parses with PyYAML, adds the policy-issue step to the reporter loop, and is mutation-verified for each variant of rows 9–10.
- [ ] 3.5 Run the census, step-order, sentry-leg, argv-bearer 04, terraform-target-parity and lint-workflows checks.

## Phase 4: Docs and records

- [ ] 4.1 Add a one-line comment to each of the three workflows, pointing at the canonical. Re-run the lint.
- [ ] 4.2 Add a section to `infra/github/README.md` (`#actions-event-policies`). It covers why this is not in Terraform, that any policy lifts the block repo-wide so the guard is the sole control, the order of operations for widening vs narrowing, the rollback DELETE, the `Hold: Operator-authorizes` line for `--apply`, and the revisit trigger.
- [ ] 4.3 Add a short dated ADR-032 addendum via `soleur:architecture`, pointing to the README.
- [ ] 4.4 Update the `model.c4` L771 and L866 descriptions and regenerate `model.likec4.json`. Run the c4 tests.
- [ ] 4.5 Add `.github/CODEOWNERS` rows for the four files. Check that `grep -cE '^/scripts/.*actions-event-policy'` returns 4.
- [ ] 4.6 Write the learnings note: the repo-wide lift, the PyYAML `on` → `True` trap, and the guard as the sole control.

## Phase 5: Ship-time follow-through

- [ ] 5.1 File a `deferred-scope-out` follow-up to migrate off `pull_request_target` (R3), with revisit triggers.
- [ ] 5.2 Put `Closes #13445` in the PR body, and render the decision-challenges table.
