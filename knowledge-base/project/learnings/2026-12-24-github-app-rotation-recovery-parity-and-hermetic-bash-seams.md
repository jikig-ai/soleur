---
title: "GitHub App Tier-B rotation recovery paths, Gate-A active-set parity, and hermetic bash test seams"
date: 2026-12-24
category: operations
module: github-app-ops
tags: [github-app, key-rotation, webhook-redelivery, gate-a, bash-testing, hermetic-seams]
related_issues: [14426, 14427, 14430, 13980]
related_prs: [14628]
---

# Learning: GitHub App Tier-B rotation recovery paths, Gate-A active-set parity, and hermetic bash test seams

## Problem

While enrolling Tier-B customer GitHub App private-key rotation (`#14426`), dedicated ops `webhook-align` parity (`#14427`), and audited customer webhook redelivery (`#14430`) in PR `#14628`, the 12-seat review panel and local ratchet gates surfaced four recurring operational/testing failure shapes:

1. **Rollback and emergency-recovery deadlocks on staged rotation scripts:** Enforcing `prd_retired == live` and `candidate != retired` on `--stage rotate-key-install` protected normal Step 1→3 rotations, but inadvertently deadlocked both pre-Step-5 rollback (restoring the parked key) and post-Step-5 recovery (replacing a live key that was accidentally deleted on GitHub, leaving `prd_retired` absent or mismatched and `GET /app` returning `401`).
2. **Offline Gate-A parser divergence during `--supersedes` staging:** Validating all keys in `CUSTOMER_GITHUB_APP_BINDINGS` (including uncommitted staging entries) and running global `account_id`/`installation_id` collision checks across the whole Doppler map diverged from runtime `apps/web-platform/server/github/customer-bindings.ts` (`parseGateABindings`). During a DPA supersession where Doppler temporarily holds both old and new Record IDs for the same `account_id`, the stricter global check degraded the entire Gate-A set and skipped active customer deliveries.
3. **Sub-second `delivered_at` comparison and resume-watermark drift:** Truncating fractional seconds before comparing against `--until` admitted `.500Z` deliveries after `--until`, raw string ordering inverted `.500Z` vs `Z` (since ASCII `.` < `Z`), and emitting an unnormalized or planned-tail `last_queued_delivered_at` broke `--since` resumption after mid-batch failures or aborts.
4. **Hermetic bash test & linter traps:** Hardcoded wall-clock timestamps rot after 72 hours without a frozen-clock seam; `python3 -I - <<'PY'` inside a mock CLI or pipeline hijacks stdin (silently reading empty PEMs on `doppler secrets set < "$PEM_FILE"` or triggering `SC2259`); and passing a redirect target through a positional parameter (`$body_out`) triggers `fixture-scan.py --rule relative` unless anchored directly under `$WORK_DIR/<name>`.

## Solution

1. **Explicit, safety-gated recovery modes on `rotate-key-install`:** Added `--rollback-from-retired` (verifies `GET /app` `200` on the parked key and `soleur/prd` non-leakage before restoring into `soleur-github-app/prd`) and `--emergency-replace` (strictly gated on proving the current live key returns exact HTTP `401` with `retry_401=0`, while still enforcing `GET /app` `200` `slug=soleur-customer` on the replacement PEM and `soleur/prd` clean). Updated `infra-credential-tiers-8209.md` to reference those exact commands and added hermetic integration tests (`T23g`, `T23h`).
2. **Exact `parseGateABindings` parity in `parse_customer_gate_a_bindings` (`active-set`):** Validated `committed_ids` structure/uniqueness, ignored uncommitted Doppler keys, degraded per-record when a committed entry is missing or malformed (preserving valid siblings), and failed the whole Gate-A map closed only on whole-blob structural errors or collisions across committed entries while keeping `DOGFOOD_ACCOUNT_IDS` active (`T27d1`, `T27d2`).
3. **Nanosecond-precision timestamp tuples + contiguous `redelivered` watermark:** Parsed `(epoch_sec, frac_ns)` tuples uniformly across pagination, `CANDIDATE_IIDS` `max_2xx_key`, dedup, and oldest-first ordering; normalized `last_queued_delivered_at` to whole-second `YYYY-MM-DDTHH:MM:SSZ` computed strictly from the contiguous `redelivered` prefix in `results_by_idx` during `--apply`.
4. **Frozen-clock seam & clean stdin/tmpfs discipline:** Added `BOOTSTRAP_NOW_UTC` gated strictly behind `BOOTSTRAP_ALLOW_INSECURE_API_BASE=1`; moved mock Doppler Python code to a standalone file executed via `exec python3 -I "$MOCK_LOOP_DOPPLER_PY" "$@"`; switched piped Python blocks to `python3 -I -c '...'`; and anchored tmpfs redirects directly on `"$WORK_DIR/$body_name"`.

## Key Insight

- **Walk every runbook rollback and emergency-recovery branch as a state machine against the script's own preconditions before merging:** If a guard protects the happy path by requiring state invariant `X`, every documented emergency exit must either satisfy `X` or provide a narrowly gated break-glass flag whose precondition is provably checked at runtime (e.g., exact HTTP `401` on the broken live key).
- **Offline ops parsers that consume split committed+Doppler runtime configs must match the runtime parser's failure-isolation semantics, not the stricter pre-commit staging validator:** Pre-activation verification (`verify-binding`) checks global staging hygiene, whereas runtime/replay consumers (`active-set`) must tolerate legitimate uncommitted supersession keys and isolate single-record faults.

## Session Errors

1. **`SHELLOPTS=xtrace bash "$SUT"` failed with `SHELLOPTS: readonly variable`** — Recovery: Invoked via `env SHELLOPTS=xtrace bash "$SUT"` (and `env SHELLOPTS=braceexpand ...`). **Prevention:** Always use `env SHELLOPTS=...` rather than bare shell variable assignment when testing `SHELLOPTS` inheritance in bash tests.
2. **`shellcheck` `SC2221`/`SC2222` on redundant `*/..|/..` case pattern in `ops-github-app-webhook-align.sh`** — Recovery: Dropped redundant `/..` branch (covered by `*/..`). **Prevention:** Keep path-guard `case` arms minimal (`*/../*|*/..`) and run `shellcheck -x` immediately after scaffolding new scripts.
3. **`fixture-dir-operand-assert.test.sh` flagged inline `assert_fixture_dir` drift (`SC2182` stray `"$1"`)** — Recovery: Copied the canonical helper byte-for-byte from `plugins/soleur/test/test-helpers.sh`. **Prevention:** Copy `assert_fixture_dir` verbatim from `plugins/soleur/test/test-helpers.sh` whenever creating a new `*.test.sh` suite.
4. **`fixture-relative-assert.test.sh` flagged `: > "$body_out"` and pre-`mktemp` reassignment** — Recovery: Passed relative `body_name` and redirected to `"$WORK_DIR/$body_name"`, eliminating all baseline sites (`2 -> 0`). **Prevention:** Anchor every scratch-file redirect directly under a `mktemp -d`-assigned `$WORK_DIR/...` variable rather than an indirection parameter.
5. **Mock `doppler` heredoc (`python3 -I - ... <<'PY'`) hijacked stdin on `doppler secrets set < "$PEM_FILE"`** — Recovery: Wrote Python logic to `$TMP/loop_doppler.py` and invoked `exec python3 -I "$MOCK_LOOP_DOPPLER_PY" ...`. **Prevention:** Never use `python3 - <<'PY'` inside mock CLIs or piped commands that must read `sys.stdin`; use an external script file or `python3 -I -c '...'`.
6. **`shellcheck` `SC2259` on `} | python3 -I - "$INST_CACHE_FILE" <<'PY'`** — Recovery: Switched to `python3 -I -c '...' "$INST_CACHE_FILE"`. **Prevention:** Same rule as item 5 — never combine a pipe with a heredoc on `python3 -`.
7. **`lint-shell-capture-exit.py` `[S3]` flagged `local py_rc=$?` after a `python3 <<'PY'` under `set -e`** — Recovery: Attached `|| return 1` directly to the heredoc opener line (`python3 ... <<'PY' || return 1`). **Prevention:** Run `lint-shell-capture-exit.py` locally after editing bash functions that may run both under `set -e` and on the LHS of `||`.
8. **Transient network timeout during `git push` (`Connection timed out after 300042 milliseconds`)** — Recovery: Retried `git push`, which succeeded in 14s. **Prevention:** One-off network flake; retry push cleanly without altering commits.
9. **12-seat review panel caught P1 rollback/emergency deadlock, `active-set` supersession parity gap, vacuous `T24f` checks under unparked state, and missing `BOOTSTRAP_NOW_UTC` clock seam** — Recovery: Fixed all P1, P2, and P3 findings inline across `5d3ea751ce` and `7b54943567`, verified by a 6-seat targeted fix round + fresh-eyes verification pass (`VERIFICATION PASS: CLEAN`). **Prevention:** Walk every documented rollback/emergency runbook path as a state machine against script preconditions, pin offline parser parity against runtime TypeScript tests, and add a test-seam-gated frozen clock for any time-window CLI before opening review.

## Tags
category: operations
module: github-app-ops
