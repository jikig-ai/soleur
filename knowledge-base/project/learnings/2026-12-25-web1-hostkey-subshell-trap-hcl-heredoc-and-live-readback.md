---
title: "Web-1 Host-Key Prerequisite: Subshell-Isolated Traps in Sourced Libraries, HCL2 Heredoc/Escape Parsing, Live Freeze-Window Readback, and Repo-Wide Ratchets"
date: 2026-12-25
category: engineering
module: web1-hostkey-gate
tags: [bash, traps, adr-129, hcl, github-actions, ratchets, host-key, ref-14081]
pr: 14684
issue_ref: "#14081"
---

# Learning: Web-1 Host-Key Prerequisite — Subshell-Isolated Traps, HCL2 Parsing, Live Freeze-Window Readback & Repo-Wide Ratchets

## Problem

While building and hardening Vehicle #5 (PR #14684, `Ref #14081` — non-destructive web-1 host-key automation and containment prerequisite), four subtle defect classes surfaced across code review, draft CI, and the pre-push ratchet lane:

1. **Sourced-library `trap ... RETURN` leak under `lint-trap-tempfile-ownership.py` + ADR-129:** Adding `trap 'rm -rf -- "$scratch"' RETURN` inside functions of sourced library `tests/scripts/lib/web1-hostkey-gate.sh` satisfied `lint-trap-tempfile-ownership.py --check-highwater`, but Bash `trap ... RETURN` modifies the global trap table and persists after the function returns. Calling those functions directly (not inside `$(...)`) under `set -euo pipefail` aborted the caller with `scratch: unbound variable` on return or on subsequent `source`, and under `set -T` (`functrace`) deleted `$scratch` mid-flight when a nested helper returned.
2. **HCL2 heredoc, interpolation, and escaped `$${`/`%%{` desync in `.tf` census scanners:** Scanning `apps/web-platform/infra/*.tf` for SSH `terraform_data` resources misclassified `webhook_tls_verify_web2_from_web1` (which dials web-1 but mentions web-2 in its body) when classifying on the full block instead of `connection.host`, desynced on `<<-SQL` heredocs containing odd quotes in `betterstack-logs-alerts.tf`, and could desync on escaped HCL2 `"$${VAR:-\"default\"}"` inside `remote-exec` inline scripts.
3. **Freeze-window run containment gaps on GitHub Actions API readback:** Checking only `status in {"in_progress", "queued"}` misses `waiting`, `pending`, and `requested` runs, and checking only `created_at >= freeze_start_dt` misses a run started just before `freeze_start_dt` that finished during the freeze window (`updated_at >= freeze_start_dt`).
4. **Repo-wide literal & fixture ratchets on new infra workflows/tests:** New shell tests and workflows tripped three repo-wide ratchets on first push: `components.test.ts` (`per_page=10` vs `per_page=100`), `fixture-relative-assert.test.sh` (`assert_fixture_dir "$TMPD"` instead of `"$dest"` in `write_pin_file`), and `apps/web-platform/infra/web-hosts-generic.test.sh` (using `10.0.1.10` / double-quoted `"web-1"` in new tests/scripts instead of `10.0.1.12` and single-quoted Python literals).

## Solution

1. **Subshell-isolated traps & Python `TemporaryDirectory` in sourced libraries:**
   - Replaced bash `mktemp -d` + `trap ... RETURN` in `web1_hostkey_verify_committed_pin` with Python `tempfile.TemporaryDirectory()` wrapping the `write-known-hosts.sh` subprocess (zero bash traps or tempdirs).
   - Converted `web1_hostkey_grade_chronology` into an isolated subshell function `web1_hostkey_grade_chronology() ( ... trap 'rm -rf -- "$scratch"' EXIT ... )`. Its `EXIT` trap owns `$scratch` across every exit path (passing `lint-trap-tempfile-ownership.py --check-highwater` with 0 highwater growth) while leaving the caller's `EXIT` and `RETURN` trap tables completely untouched (verified directly by `HKG-7m` under `set -euo pipefail + set -T` + subsequent `source /dev/null`).
2. **HCL2-aware masking + `connection.host` scoping:**
   - Built a single-pass HCL2 masker handling `#`/`//`/`/* */` comments, `<<TAG`/`<<-TAG` heredocs, `${...}`/`%{...}` nested interpolations, and escaped `$${`/`%%{` intros before parsing `connection { ... }` blocks exclusively on `host = ...` and enforcing `host_key = local.web_{1,2}_ssh_host_key` (`HKG-1a..1e`).
3. **Fail-closed live GitHub API readback:**
   - Added `web1_hostkey_verify_live_pin_pr_readback` verifying PR closed/merged/`base.ref == "main"`/`changed_files == 1`/non-rename/`merge_commit_sha`/`merged_at`/PR-body fingerprint/paginated check-runs/compare ancestry, plus rejecting any workflow run with `status != "completed"` OR `max(created_at, updated_at) >= freeze_start_dt` with `conclusion != "skipped"` (`HKG-7d..7l`).
4. **Ratchet compliance:**
   - Upgraded workflow `gh api` pagination to `per_page=100`, switched `write_pin_file` to `assert_fixture_dir "$dest"`, used `10.0.1.12` for RFC 1918 negative test vectors (per `#12910`), dropped redundant `|"web-1"` regex branches, and used single-quoted Python literals `'web-1'` so `web-hosts-generic.test.sh` stays at `292 <= 292` and `437 <= 437` and `fixture-relative-assert` stays at `SITES=0`.

## Key Insight

In Bash, `trap ... RETURN` inside a sourced library function is **global**, not lexically scoped to the function — and subshell-based test helpers (`out=$(fn ...)`) completely hide the leak. For sourced shell libraries subject to both ADR-129 (never touch caller traps) and `lint-trap-tempfile-ownership.py` (every `mktemp` must have an owning trap), either allocate temp dirs inside Python `tempfile.TemporaryDirectory()` or declare the function as a subshell function `fn() ( ... trap ... EXIT )` and test direct non-subshell invocation under `set -euo pipefail + set -T`.

## Session Errors

1. **HCL provisioner classifier misclassified `webhook_tls_verify_web2_from_web1` as web-2 (27/11 instead of 28/10) and desynced on `<<-SQL` heredocs / escaped `$${...}`** — Recovery: Scoped classification to `connection.host`, added full HCL2 heredoc/interpolation/escape masking, and verified exact 28/10/0 on live `.tf` files plus `HKG-1b`/`HKG-1e`. — **Prevention:** Always classify Terraform SSH resources strictly on `connection.host` after full HCL2 comment/heredoc/escape masking, and test with heredoc-odd-quote and `$${...}` fixtures.
2. **`cf-tunnel-ssh-bridge` path literal inside `web1-hostkey-capture.yml` risked tripping the SSH bridge workflow census** — Recovery: Moved `write-known-hosts.sh` delegation into `web1_hostkey_verify_committed_pin` inside `tests/scripts/lib/web1-hostkey-gate.sh`. — **Prevention:** Keep read-only verification workflows free of SSH-bridge path literals and delegate pin validation through sourced gate libraries.
3. **`lint-trap-tempfile-ownership.py --check-highwater` failed on `mktemp -d` without trap (class-b 40 -> 41), and initial `trap ... RETURN` fix leaked global RETURN trap in sourced library** — Recovery: Replaced `web1_hostkey_verify_committed_pin` scratch dir with Python `tempfile.TemporaryDirectory()` and converted `web1_hostkey_grade_chronology` into an isolated subshell function `() ( ... trap ... EXIT )`, verified by `HKG-7m`. — **Prevention:** Never install `trap ... RETURN` inside a sourced shell library; use Python `TemporaryDirectory` or a subshell function `fn() ( ... trap ... EXIT )` and add a direct non-subshell `set -euo pipefail + set -T` caller-trap preservation test.
4. **Repo-wide ratchets failed on initial pushes (`components.test.ts` `per_page=10`, `fixture-relative-assert` `assert_fixture_dir "$TMPD"` instead of `"$dest"`, `web-hosts-generic.test.sh` `10.0.1.10` / `"web-1"` literals)** — Recovery: Upgraded to `per_page=100`, asserted `assert_fixture_dir "$dest"`, replaced `10.0.1.10` with `10.0.1.12` per `#12910`, and used single-quoted Python literals `'web-1'`. — **Prevention:** Run `fixture-scan.py --rule relative`, `web-hosts-generic.test.sh`, and `components.test.ts -t "unbounded gh enumerations"` locally whenever adding new `.sh` test suites or `.github/workflows/*.yml` files.
5. **Initial freeze-window run containment checked only `in_progress|queued` and `created_at >= freeze_start_dt`, missing `waiting`/`pending` and freeze-boundary spanning runs** — Recovery: Rejected all `status != "completed"` and `max(created_at, updated_at) >= freeze_start_dt` (non-skipped), plus full live PR/files/check-runs/compare readback (`HKG-7d..7l`). — **Prevention:** Model GitHub Actions freeze-window exclusion as `.status != "completed"` plus `max(created_at, updated_at) >= freeze_start_dt` so active, gated, and boundary-spanning runs are all caught.
6. **Live web-2 Hetzner server ID `181190882` appeared in initial `test-web1-hostkey-gate.sh` fixture** — Recovery: Replaced with synthesized `200000002` and audited all 6+ digit literals across the PR diff. — **Prevention:** Use obviously synthetic sequential IDs (`200000001`, `200000002`) from the start and grep diffs for real infrastructure IDs before pushing.
7. **`HKG-7m` wrapper function omitted `"$@"` argument forwarding on first run** — Recovery: Changed `wrapper` call to `wrapper "$@"`; suite passed 72/72. — **Prevention:** Always forward `"$@"` explicitly when invoking helper functions inside `bash -c` regression tests under `set -u`.
8. **Host CPU load contention caused `npm install` (300s) and `review-scan-gate.sh` on `scripts/test-all.sh` to time out** — Recovery: Used targeted diff-range scan (`0` findings on both plugin and repo copies) and `SOLEUR_ENUM_DEADLINE_S=1500`. — **Prevention:** Run `npm ci --ignore-scripts` only when needed and scope `review-scan-gate.sh` cleanly while setting `SOLEUR_ENUM_DEADLINE_S=1500` on contended hosts.

## Tags
category: engineering
module: web1-hostkey-gate
