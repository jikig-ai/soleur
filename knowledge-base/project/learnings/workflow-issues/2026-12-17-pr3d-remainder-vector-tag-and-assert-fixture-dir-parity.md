---
title: "PR-3d Remainder PR 1: Vector Syslog Tag Allowlist, Canonical assert_fixture_dir Parity, and Synthetic Advisory IDs in Plan Prose"
date: 2026-12-17
category: workflow-issues
tags:
  - vector-admission
  - ci-deploy
  - fixture-dir-operand-assert
  - shellcheck
  - cve-safe-status
  - credential-broker
severity: low
refs:
  - "#11637"
  - "#13946"
  - "#14308"
---

# PR-3d Remainder PR 1: Vector Syslog Tag Allowlist, Canonical `assert_fixture_dir` Parity, and Synthetic Advisory IDs in Plan Prose

## Context

During implementation and pre-merge verification of PR `#14308` (Credential Broker PR-3d remainder PR 1: `PR-3d2` + `PR-3d3a` + `PR-3d3b Part 1`), three repo-global ratchets/CI checks caught concrete defects before merge.

## Session Errors & Root Causes

1. **`Validate Vector config + VRL fixtures` failed on `logger -t soleur-deploy` in `apps/web-platform/infra/ci-deploy.sh`:**
   - **Cause:** `broker_mirror_env_check` emitted both `logger -t soleur-deploy` and `logger -t "$LOG_TAG"`. Vector's `vector-admission` test (`apps/web-platform/test/infra/vector-admission.test.sh`) enforces exact parity between every `logger -t <tag>` literal in `apps/web-platform/infra/` and `vector.toml`'s source allowlist, which admits `ci-deploy` (`$LOG_TAG`), not `soleur-deploy`.
   - **Fix:** Removed the duplicate `logger -t soleur-deploy` call and kept `logger -t "$LOG_TAG" -p user.err "$msg" || true`. Verified `vector-admission.test.sh` (64/64) and CI `Validate Vector config` green.

2. **`fixture-dir-operand-assert.test.sh` (`inline definition drift`) and `SC2182` on copied `assert_fixture_dir()`:**
   - **Cause:** Copied `assert_fixture_dir()` from `apps/web-platform/infra/lib/apt-bounded.sh` (which carries an extra `"$1"` on the `/|//|/.)` `printf` arm without a `%s` format specifier) instead of `plugins/soleur/test/test-helpers.sh` (the canonical source pinned by `fixture-dir-operand-assert.test.sh`), and duplicated it in `plugins/soleur/test/scheduled-egress-injector-watch.test.sh` which already sourced `test-helpers.sh`.
   - **Fix:** Removed the duplicate definition in `scheduled-egress-injector-watch.test.sh` and replaced the copy in `scripts/egress-injector-watch.sh` with the byte-identical body from `plugins/soleur/test/test-helpers.sh`. Verified `fixture-dir-operand-assert.test.sh` (71/71) and `shellcheck -x` (0 warnings).

3. **`lint-cve-safe-status-live` flagged a synthetic test fixture advisory ID in plan prose:**
   - **Cause:** The deepened plan cited the synthetic test-fixture advisory ID beside status words ("redaction"), tripping `scripts/lint-cve-safe-status.py` (`pair-weak`, ADR-322).
   - **Fix:** Replaced the literal synthetic ID in plan prose with `"planted sentinel advisory ID"`. Verified `python3 -I scripts/lint-cve-safe-status.py` (`OK files_scanned=17028`).

## Prevention

- In `apps/web-platform/infra/ci-deploy.sh`, always log via `logger -t "$LOG_TAG"` (never invent a new `-t` tag without updating `vector.toml` and `vector-admission.test.sh`).
- Always source `plugins/soleur/test/test-helpers.sh` when available, or copy `assert_fixture_dir()` byte-for-byte from `plugins/soleur/test/test-helpers.sh` (never from secondary copies), and run `plugins/soleur/test/fixture-dir-operand-assert.test.sh` + `scripts/pre-push-ratchet-lane.sh` before marking a PR ready.
- In `knowledge-base/` plans and specs, describe synthetic vulnerability fixture IDs in prose rather than writing `CVE-YYYY-NNNNN` tokens beside status words.
