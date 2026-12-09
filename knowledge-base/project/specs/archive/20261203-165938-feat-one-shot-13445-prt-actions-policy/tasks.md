# Tasks: codify the pull_request_target Actions event policies and guard them (#13445)

Plan: `knowledge-base/project/plans/2026-12-03-fix-pull-request-target-actions-policy-plan.md`

## Phase 0: Precondition (outside this plan)

- [x] 0.1 Confirm live P1 (20687) and P2 (20709) exist. This plan makes no POST, PUT, PATCH or DELETE.

## Phase 1: Setup and tests first (RED)

- [x] 1.1 Write `scripts/actions-event-policy.test.sh`. It contains the Guard 1 rows 1–22, H1–H3, H5 and H6, and the Guard 2 rows 1–8, 11, 12 and H1–H6. It uses a strict, stateful stubbed `gh` that refuses unmodeled argv, logs refusals, and treats `--input`/`-f`/`-F`/`--field`/`--raw-field` without `-X GET` as a write. The suite declares its own row total and fails on `0 passed`.
- [x] 1.2 Register the suite in `scripts/test-all.sh` with a single `run_suite` line, placed next to the `verify-marketplace-ruleset` line.
- [x] 1.3 Run the suite and confirm it is RED, because the target files are still absent.

## Phase 2: Core implementation (GREEN)

- [x] 2.1 Create `scripts/actions-event-policy-canonical.json`, with P1 and P2 matching the live policies byte for byte, including `"target": "actions"` (confirmed live at deepen).
- [x] 2.2 Create `scripts/lint-actions-event-policy.py`.
  - [x] 2.2.0 Enumerate with `os.scandir`: case-insensitive `.yml`/`.yaml`, dotfiles included. A symlink or a subdirectory containing YAML is exit 2. Parse with a SafeLoader subclass that rejects duplicate keys. A file with both a `"on"` key and a `True` key is exit 2.
  - [x] 2.2.1 Run the canonical schema checks against an explicit allowed-key list (including `target == "actions"`).
  - [x] 2.2.2 Run the cross checks both ways and check that the event sets are equal.
  - [x] 2.2.3 Exit 2 on a file that does not parse, is empty, or is not a mapping. Treat a missing `on` as no events.
  - [x] 2.2.4 End every failure with a remedy block that points to `infra/github/README.md#actions-event-policies`.
  - [x] 2.2.5 Add the anti-vacuity counts and the `OK:` line.
- [x] 2.3 Create `scripts/apply-actions-event-policy.sh`, with `--check`, `--apply` and exit 64 on bad flags.
  - [x] 2.3.1 Pin the API version to `2026-03-10` and read REPO from the canonical. Read the token from `GH_TOKEN` or `GH_TOKEN_FILE`, and require it to be non-empty. For each unverifiable case print one classified line (`token-empty`, `http=<code>`, `non-json`, `count-mismatch`, `internal`) and never the response bytes.
  - [x] 2.3.2 Add an EXIT trap and a `finish` helper. Any exit that is not finished reports `unverifiable` and exits 2.
  - [x] 2.3.3 Classify policies from the LIST response: `parent` comes from the list, and detail GETs run only for repository policies.
  - [x] 2.3.4 Normalize as follows: compare the whole objects, sort without de-duplicating, and treat a missing `exclude` as `[]`.
  - [x] 2.3.5 Have `--check` print the write that `--apply` would make. `--apply` must never write duplicate names, never delete unmanaged or parent policies, stop on a partial failure, and re-check at the end.
  - [x] 2.3.6 On mismatch, `PUT` the full canonical body to the policy (`PUT` is the only documented verb, confirmed at deepen).
- [x] 2.4 Run the suite to GREEN. Run the live-tree lint and expect `OK`. Run the read-only live `--check` and expect `verdict=clean`.

## Phase 3: CI wiring

- [x] 3.1 In the `ci.yml` `guards-ruleset` job, add the `actions-event-policy` and `actions-event-policy-selftest` steps after `marketplace-manifest-guard-probe`, plus the `member` line. Then run `lint-umbrella-aggregate.sh` and `required-checks-canonical-parity.test.sh`.
- [x] 3.2 Change `scheduled-terraform-drift.yml` `drift-check`:
  - [x] 3.2.1 Add a narrow-shape mint step (`administration:read`, `repositories: soleur`, `continue-on-error`).
  - [x] 3.2.2 Add a probe with `timeout-minutes: 3`. It writes the token to a 0600 file under `$RUNNER_TEMP`, runs under `env -i PATH HOME GH_TOKEN_FILE` with the verdict taken from rc, and sits directly before "Ensure infra-drift label exists".
  - [x] 3.2.3 Add a "Create or update Actions event policy issue" step (`id: actions_event_policy_issue`; its body includes the mint outcome), placed after the label step and before "Enforce token-drift result". It dedupes on the exact title and never offers `terraform apply` as the remedy.
  - [x] 3.2.4 Fold the policy failure into the label, email-prepare and email `if:`s. Build ALERT_TYPE and the subject from every cause. Include the escaped report, the mint outcome and the policy-issue outcome.
  - [x] 3.2.5 In the Sentry `ok` branch, add `(matrix.directory != 'infra/github' || steps.actions_event_policy.outcome == 'success')` (R12, tightened at deepen). Amend the stale comment above the check-in.
- [x] 3.3 Census G7f: change 4 to 5, add a dated comment, and update the prose.
- [x] 3.4 Add a step-order arm to `terraform-drift-step-order.test.sh`. It parses with PyYAML and adds the policy-issue step to the reporter loop. It checks each reporter `if:` as top-level `||` disjuncts, and runs the probe's `run:` block against a fake script that exits 0, 1, 2 and 127. Mutation-verify it for each variant of rows 9, 10 and 13.
- [x] 3.5 Run the census, step-order, sentry-leg, argv-bearer 04, terraform-target-parity and lint-workflows checks.

## Phase 4: Docs and records

- [x] 4.1 Add a one-line comment to each of the three workflows, pointing at the canonical. Re-run the lint.
- [x] 4.2 Add a section to `infra/github/README.md` (`#actions-event-policies`). It covers why this is not in Terraform, that any policy lifts the block repo-wide so the guard is the sole control, the order of operations for widening vs narrowing, the rollback DELETE, the `Hold: Operator-authorizes` line for `--apply`, and the revisit trigger.
- [x] 4.3 Add a short dated ADR-032 addendum via `soleur:architecture`, pointing to the README.
- [x] 4.4 Update the `model.c4` L771 and L866 descriptions and regenerate `model.likec4.json`. Run the c4 tests.
- [x] 4.5 Add `.github/CODEOWNERS` rows for the four files. Check that `grep -cE '^/scripts/.*actions-event-policy'` returns 4.
- [x] 4.6 Write the learnings note. Cover the repo-wide lift and the PyYAML `on` → `True` trap. Also cover how duplicate keys and a quoted `"on"` key can hide a trigger, and how `glob` skips dotfiles. Explain why the guard is the sole control.

## Phase 5: Ship-time follow-through

- [x] 5.1 (#13480) File a `deferred-scope-out` follow-up to migrate off `pull_request_target` (R3), with revisit triggers. Note `workflow_run` in it as a sibling revisit item.
- [x] 5.2 Put `Closes #13445` in the PR body, and render the decision-challenges table.
