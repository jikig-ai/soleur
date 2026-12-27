---
title: "Widen oracle-review-required from hardcoded deruelle to repository admin/maintain roles"
branch: feat-one-shot-oracle-review-admin-maintainer
date: 2026-12-04
status: ready
---

# Plan: Widen `oracle-review-required` to Repository Admin and Maintainer Roles

## Overview

`scripts/ci-oracle-review.sh` (`oracle-review-required`, ADR-276 PR3b) currently hardcodes `REQUIRED_REVIEWER="deruelle"`. As a result, repository admins and maintainers (`agafox`, `alessandrolomanto`, and future team members) are blocked whenever a PR touches any of the 11 files in `scripts/ci-oracle-surface.txt` (e.g., PR #13268 adding `.soleur-format-lint.json` to `scripts/lib/test-affected-paths.sh`), requiring `@deruelle` to personally approve each PR.

Operator policy ruling (2026-12-04): widen both the author arm and the SHA-bound approval arm of `oracle-review-required` from hardcoded `deruelle` to any human repository collaborator with `admin` or `maintain` permission, resolved live via GitHub's collaborator permission API (`GET /repos/{owner}/{repo}/collaborators/{login}/permission`).

## User-Brand Impact

- **Artifact:** `oracle-review-required` merge gate (`scripts/ci-oracle-review.sh` + `.github/workflows/ci.yml`).
- **Vector:** Over-widening could allow untrusted contributors, bots, or write-only accounts to modify CI/test-oracle definitions without review; conversely, a broken GitHub API check could fail closed and block all oracle-touching PRs.
- **Threshold:** `single-user incident` (mitigated by strict fail-closed API/shape validation, explicit bot exclusion, mutation tests, and post-merge live verification against PR #13268).

## Design

1. **Permission resolution (`actor_is_trusted` in `scripts/ci-oracle-review.sh`):**
   - Reject `[bot]` logins immediately (`no`, zero API calls).
   - Validate login against `^[A-Za-z0-9][A-Za-z0-9-]*$` before URL interpolation (malformed -> `finish fail api`).
   - Memoize lookups case-insensitively inside `$work/perm-cache.tsv` (bash 3.2+ portable).
   - Query `GET repos/${REPO}/collaborators/${login}/permission` with 1 transient retry on non-404 errors:
     - HTTP 404 (`(HTTP 404)` / `"status": "404"`) -> definitively untrusted (`no`).
     - Any other non-zero exit (403, 5xx, timeout) -> fail closed (`finish fail api`).
   - Parse strictly with `jq`: require `type == "object"`, `.user.type` string, `.user.permissions.{admin,maintain}` booleans, `.role_name` string; trust ONLY when `.user.type == "User"` AND `(.user.permissions.admin == true or .user.permissions.maintain == true or .role_name == "admin" or .role_name == "maintain")`. Plain `write`, `triage`, `read`, `none`, and any non-`User` type return `no`.
2. **`pull_request` arm:**
   - Author arm: `actor_is_trusted "$author"` -> `yes` passes with `reason=author`.
   - Bound-approval arm: inspect distinct logins of `state == "APPROVED" and commit_id == $sha` reviews (skipping `user == null`, failing closed on malformed shapes); first trusted login passes with `approved=1`, `reason=approved`.
   - Stale-approval arm: inspect distinct logins of `state == "APPROVED"` reviews; first trusted login fails with `reason=stale-approval`.
   - Otherwise fail with `reason=review-required`.
3. **`merge_group` arm:** Unchanged (parity-pinned with `scripts/merge-queue-cla-verify.sh`).
4. **Docs & comments:** Update `.github/workflows/ci.yml` comments and append a dated amendment to ADR-276.

## Observability

- **liveness_signal:** `SOLEUR_ORACLE_REVIEW event=<e> oracle_diff=<0|1> author=<login> approved=<0|1> members=<n> verdict=<pass|fail> reason=<token>` emitted on every `pull_request` and `merge_group` run in `.github/workflows/ci.yml` (`oracle-review-required` check-run + job summary).
- **failure_modes_and_layers:**
  - Permission API 403/5xx/timeout -> `::error title=oracle-review-required::...` + `verdict=fail reason=api` (GitHub Actions check-run / CI annotations layer).
  - Malformed JSON / wrong field types -> `verdict=fail reason=api` (GitHub Actions check-run layer).
  - Untrusted / write-only / bot actor -> `verdict=fail reason=review-required` or `stale-approval` (GitHub Actions check-run layer).
- **alert_target:** Required status check `oracle-review-required` enforced by `CI Required` ruleset (`infra/github/ruleset-ci-required.tf`).
- **runbook:** `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` + ADR-276 amendment.
- **discoverability_test:**
  - `command`: `bash scripts/ci-oracle-review.test.sh` (local no-SSH verification) + post-merge `gh pr checks 13268` verifying `oracle-review-required` passes on `agafox`'s PR under live `GITHUB_TOKEN`.

## Acceptance Criteria

1. `scripts/ci-oracle-review.sh` no longer hardcodes `REQUIRED_REVIEWER="deruelle"` and resolves author/reviewer trust via `GET repos/${REPO}/collaborators/${login}/permission`.
2. Admin (`deruelle`) and maintainer (`agafox`, `alessandrolomanto`) authors pass with `verdict=pass reason=author`; non-admin/non-maintainer (`write`, `read`, `none`, `404`, `[bot]`, `user.type != "User"`) authors do not pass the author arm.
3. Non-admin/non-maintainer PRs approved at `PR_HEAD_SHA` by an admin or maintainer pass (`approved=1 verdict=pass reason=approved`); approvals on a stale SHA fail with `reason=stale-approval`; approvals by `write`/`read`/bots fail with `reason=review-required`.
4. Permission API 403/5xx/timeout and malformed JSON fail closed with `verdict=fail reason=api`.
5. `scripts/ci-oracle-review.test.sh` (including new unit + mutation rows), `scripts/ci-parked-hold.test.sh`, `plugins/soleur/test/changed-path-readers.test.sh`, and `plugins/soleur/test/fixture-relative-assert.test.sh` all pass locally and in CI.
6. ADR-276 carries a dated amendment documenting the role-based trust policy.
7. After merge to `main`, `oracle-review-required` passes live on PR #13268 (proving `GITHUB_TOKEN` works against the real GitHub permission endpoint).
