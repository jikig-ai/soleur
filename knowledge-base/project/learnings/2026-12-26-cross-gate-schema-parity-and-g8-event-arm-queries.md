---
title: "Cross-gate Q4 schema parity, Guard G8 explicit event-arm queries, and read-only fix-round verification"
date: 2026-12-26
category: workflow-issues
module: web1-quiesce-replacement-gates
tags:
  - infra-gates
  - schema-parity
  - github-actions
  - review-fix-round
  - epic-14081
---

# Learning: Cross-gate Q4 schema parity, Guard G8 explicit event-arm queries, and read-only fix-round verification

## Problem

During Vehicle #2 (`feat-one-shot-14081-web1-quiesce-replacement-gates`, Ref #14081), parallel fix-round workers updated three coupled verification surfaces (`scripts/lib/command-manifest.py`, `tests/scripts/lib/web1-quiesce-gate.sh`, and `tests/scripts/lib/web-host-replace-gate.sh`) plus `.github/workflows/web1-host-quiesce.yml`:

1. **Cross-worker schema drift (`DIG-03-R`):** Each library passed its own isolated unit tests, yet a single canonical Q4 evidence payload could not pass all three consumers simultaneously (`web1_quiesce_verify_q4_offhost` rejected `b2_bundle_id`/`valid_until` and integer IDs; `web1_replace_gate_phase_f` rejected `stage == "q4_offhost_verify"`).
2. **Guard G8 vs `SEC-05` tension:** Replacing `?event=push` on `web-platform-release.yml/runs` with an unfiltered `?per_page=100` query satisfied `SEC-05` (no missed trigger arms) but failed `plugins/soleur/test/workflow-run-deploy-invariants.test.sh` Guard G8, which bans queries to `web-platform-release.yml/runs` that omit `event=`.
3. **Dead branch on `sources[]` null `total_count` (`FV-1`):** An unreachable `elif "sources" in src:` branch inside a loop over `sources[]` let `total_count: null` bypass fail-closed truncation validation.
4. **Fix-round verification load spike:** A write-enabled fix-round review subagent executed a full bash test battery concurrently with `pre-push-ratchet-lane.sh`, pushing host load to `175/16` and causing timeouts.

## Solution

1. **Aligned Q4 schema + 3-gate E2E contract test (`QG-4k..4m`):** Extended `Q4_OPTIONAL` in `tests/scripts/lib/web1-quiesce-gate.sh` (`b2_bundle_id`, `valid_until`, positive int or numeric string IDs), admitted `stage in {"q4_exit", "q4_offhost_verify"}` in `web1_replace_gate_phase_f`, and added `QG-4k..4m` in `tests/scripts/test-web1-quiesce-gate.sh` proving one identical canonical Q4 JSON object passes `web1_quiesce_verify_q4_offhost`, `web1_replace_gate_phase_f`, and `command-manifest.py grade --phase Q4 --expected-kind host_quiesce`.
2. **Explicit event-arm loop + active-status queries:** Iterated `for EVENT_ARM in push workflow_run workflow_dispatch schedule;` with `?event=${EVENT_ARM}&per_page=100` on `web-platform-release.yml/runs`, paired with active-status (`in_progress`, `queued`, `waiting`) queries and strict `total_count` truncation enforcement (`require_total=True`, zero dead branches).
3. **Strictly read-only fix-round verification seats:** Spawned fix-round 2 verifiers as read-only `research` subagents inspecting only the fix diff, keeping test execution centralized in the coordinator.

## Key Insight

Unit tests per gate library prove internal consistency, never cross-gate contract compatibility — whenever parallel workers edit a multi-consumer payload schema, add one end-to-end test that feeds the exact same canonical fixture through every consumer in sequence. Likewise, when a security fix removes a filter (`?event=push`) on a guarded GitHub API route, enumerate every allowed trigger arm explicitly (`event=${EVENT_ARM}`) so both completeness (`SEC-05`) and invariant guards (`G8`) pass together.

## Session Errors

1. **`workflow-file-size.test.ts` failed pre-commit on untracked `.github/workflows/web1-host-quiesce.yml`** — Recovery: tracked the new workflow file via `git add` before re-running (13/13 PASS). — **Prevention:** Stage newly created workflow files before running `git ls-files`-based census guards.
2. **`review-scan-gate.sh` timed out on large index files under host load (`67.81/16`)** — Recovery: ran targeted `review-scan-gate.sh` across the 10 core source/shell files (`unscannable=0`). — **Prevention:** Run targeted file lists under high load rather than scanning unrelated large registry scripts.
3. **`test-cf-lb-overlay-gate.sh` timed out at `timeout 240` under load** — Recovery: re-ran with `timeout 480` (639/639 PASS). — **Prevention:** Give 600+ case bash suites a `timeout 480` margin on contended hosts.
4. **Fix-round 1 `security-sentinel` executed a full bash suite and pushed load to `175/16`, stalling `pre-push-ratchet-lane.sh`** — Recovery: terminated both tasks and re-ran fix-round 2 verifiers strictly read-only on a quiet host. — **Prevention:** Spawn fix-round verification seats as read-only `research` subagents and explicitly instruct them not to execute full test suites.
5. **`workflow-run-deploy-invariants.test.sh` Guard G8 failed on unfiltered `web-platform-release.yml/runs?per_page=100`** — Recovery: queried explicit `event=${EVENT_ARM}` across `push`, `workflow_run`, `workflow_dispatch`, `schedule` plus active statuses (82/82 PASS, 5/5 mutants killed). — **Prevention:** Run the token-sweep / workflow-consumer guards immediately after editing `.github/workflows/*.yml`.
6. **Cross-worker Q4 schema mismatch (`DIG-03-R`) across `web1-quiesce-gate.sh`, `web-host-replace-gate.sh`, and `command-manifest.py`** — Recovery: aligned optional/stage fields and added 3-gate E2E tests `QG-4k..4m` (122/122 PASS). — **Prevention:** Require a single-fixture cross-gate E2E test whenever multiple gate libraries validate the same artifact schema.
7. **Test fixture helper/subcommand typos in first draft of fix-round 2 tests (`rd_ok.json`, `command-manifest.py jcs`/`digest`, `_cross_b2_sha`)** — Recovery: fixed to `root_disk_ok.json`, `command-manifest.py canonicalize`, and `jq -r '.bundle_sha256'` (122/122 PASS). — **Prevention:** Read existing fixture filenames and CLI subcommand help before appending regression cases to large test files.
8. **Typo in `web-hosts-generic.test.sh` path (`plugins/soleur/test/` vs `apps/web-platform/infra/`)** — Recovery: resolved path with `git ls-files '*web-hosts-generic*'` (87/87 PASS). — **Prevention:** Resolve test suite paths via `git ls-files` instead of guessing directory prefixes.

## Tags
category: workflow-issues
module: web1-quiesce-replacement-gates
