---
title: "jq floor() float serialization fail-open, Doppler --only-secrets pre-provisioning abort, and unclosed <<EOF literals in test suites"
category: security-issues
date: 2026-12-12
issue: 13859
tags:
  - jq
  - bash
  - doppler
  - guard-vacuity-floor
  - cloudflare-readonly
  - jump-flip-preflight
---

# jq `floor` float serialization fail-open, Doppler `--only-secrets` pre-provisioning abort, and unclosed `<<EOF` literals

## Problem

Three non-obvious defects surfaced during the 6-seat + fresh-eyes review of `#13859` (`cloudflare-readonly.sh tunnel-connections` and `jump-flip-preflight.sh` `it_connector_census()`):

1. **`jq`'s `type == "number" and . == floor` accepts JSON float-formatted integers (`0.0`, `2.0`), causing bash arithmetic under `set -uo pipefail` to fail open into a bare `else` branch.**
   - `jq -es '(.connector_count | type == "number" and . == floor and . >= 0)'` returned exit 0 on `{"connector_count": 0.0, ...}`.
   - Downstream, `jq -r '.connector_count'` emitted `"0.0"`. In bash (`set -uo pipefail`), `[[ "$n" == 0 ]]` was false, and `(( n > 1 ))` hit an arithmetic syntax error (returning status 1 without aborting because `set -e` was off), falling directly into the bare `else` branch and emitting `ok`! The same fail-open happened if `jq` failed and produced empty `""`.

2. **`doppler run --only-secrets <list>` hard-aborts before the wrapped script even starts when any listed secret is not yet provisioned.**
   - Adding unprovisioned post-merge secrets (`CF_TUNNEL_ID`, `CF_API_TOKEN_TUNNEL_READ`) to `jump-flip-preflight.sh`'s documented `doppler run --only-secrets ...` header command caused live `doppler run` to exit 1 (`Doppler Error: the following secrets you are trying to include do not exist in your config`), breaking all 6 preflight acts until post-merge provisioning — defeating the script's fail-closed `unverified` behavior.

3. **Unclosed `<<EOF` literals inside single-quoted fixtures or double-quoted test labels trip static shell-heredoc scanners (`guard-vacuity-floor.test.sh`'s `heredoc_lines_of`).**
   - Adding a test fixture for an unterminated HCL heredoc (`description = <<EOF` inside single quotes) and a test label containing `<<EOF/<<-EOT` caused `heredoc_lines_of`'s `awk` scanner to enter `inhd=1` and blank out the rest of the test file — hiding `MIN_CASES=504` and the floor check at the bottom of `scripts/jump-flip-preflight.test.sh`.

## Solution

1. **Pin canonical integer serialization in `jq -es` AND ban bare `else -> ok` in bash gates:**
   - Assert `(tostring | test("\\A(0|[1-9][0-9]*)\\z"))` (and `"\\A[1-9][0-9]*\\z"` for positive counts) in `jq -es`.
   - Validate `[[ "$n" =~ ^(0|[1-9][0-9]*)$ ]]`, replace bare `else` with explicit `elif [[ "$n" == 1 ]]` (checking every `jq` exit code and non-empty field), and always terminate with a fail-closed `else unv ...`.
2. **Use `--no-exit-on-missing-only-secrets` whenever a `--only-secrets` allowlist spans optional or post-merge-provisioned keys:**
   - `doppler run -p soleur -c prd_terraform --no-exit-on-missing-only-secrets --only-secrets ...` preserves the strict secret allowlist while letting the script start and fail closed per item.
3. **Never write raw `<<TAG` tokens outside a closed shell heredoc in `.test.sh` files:**
   - Assemble fixture heredoc markers with `printf '...%s%s...' '<<' 'EOF'` and use plain prose in test descriptions.

## Prevention

- Whenever a bash security/preflight gate branches on a JSON integer from `jq`, pair `tostring | test("\\A(0|[1-9][0-9]*)\\z")` with an explicit `elif [[ "$n" == <expected> ]]` + `else unv` (never a bare `else` for the passing arm), and add a `0.0` float-formatted fixture row.
- After editing any `.test.sh` that mentions heredocs, confirm `MIN_CASES` / floor lines remain visible to `guard-vacuity-floor.test.sh`'s `heredoc_lines_of` scanner.
