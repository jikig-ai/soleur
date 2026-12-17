---
title: "Break-glass Terraform wrappers must delegate to doppler-read.sh tfapply post-R2-O4; jq // null and Bash 3.2 empty-array traps"
date: 2026-12-16
category: workflow-issues
module: web-platform-infra
tags:
  - terraform
  - break-glass
  - doppler
  - jq
  - bash-3-2
  - keyward
  - luks
---

# Learning: Break-glass Terraform wrappers must delegate to `doppler-read.sh tfapply` post-R2-O4; `jq` and Bash 3.2 traps

## Problem

While implementing `#14149` (mechanical refusal when a break-glass full `terraform apply` would replace or mutate `git-data` resources outside `apply_target=git-data-host-replace`), the initial implementation hit three subtle failure classes caught during the 7-seat review and targeted fix-round:

1. **Stale single-loader break-glass invocation (post-R2-O4):** Wrapping `break-glass-apply.sh` inside `doppler run -p soleur -c prd_terraform` fails immediately on `apps/web-platform/infra/variables.tf` (`cf_api_token_r2` and `cf_api_token_r2_soleur` have no defaults) and lacks the Tier-B + RW `AWS_*` state-backend credential chain required since `#13909`. Simultaneously, editing `scripts/lib/doppler-read.sh` directly would break four tightly pinned credential-tier test suites (`doppler-read.test.sh`, `test-infra-privileged-tier-census.sh`, `test-jump-holder-gate.sh`, `test-cf-account-migration-scope.sh`).
2. **Two `jq` filter traps in the fail-closed plan gate (`tests/scripts/lib/break-glass-git-data-gate.sh`):**
   - `(.field // null)` treats boolean `false` as falsy and silently coalesces it to `null`, masking malformed JSON fields.
   - `gsub("[\\u0000-\\u001f...]"; "?")` double-escaped the JSON string literal so Oniguruma received literal `u`, `0`, `1`, `f` inside the character class and corrupted normal diagnostic text containing those characters.
3. **Bash 3.2 empty-array expansion under `set -u`:** Expanding `"${APPLY_ARGS[@]}"` and `"${bash_opts[@]}"` when empty aborts on macOS Bash 3.2 even though Linux Bash 5 accepts it.

## Solution

1. **Delegate online Terraform phases to `scripts/lib/doppler-read.sh tfapply` without modifying `doppler-read.sh`:**
   - `apps/web-platform/infra/scripts/break-glass-apply.sh` runs `plan` and `apply` through `bash "${REPO_ROOT}/scripts/lib/doppler-read.sh" tfapply` (handling the 3-layer R2 + Tier-B + `prd_terraform` + RW `AWS_*` backend chain), while keeping offline `terraform show -json` direct inside `INFRA_DIR`.
   - All printed break-glass routes in `.github/workflows/{apply-web-platform-infra,apply-deploy-pipeline-fix,scheduled-terraform-drift}.yml` and the four operations runbooks invoke `bash apps/web-platform/infra/scripts/break-glass-apply.sh ...` directly without an outer `doppler run -p soleur -c prd_terraform`.
   - Expanded the protected resource set from 5 to all 11 `git_data` resources (host, volume, volume attachment, primary IP, server network, firewall, firewall attachment, random password, LUKS key secret, Doppler service token, Doppler config) per CTO ruling `T2-r`.
2. **Eliminate `jq` `// null` and regex double-escaping:**
   - Replaced `(.field // null)` checks with explicit `(has("field") | not) or (.field == null)` predicates.
   - Used single-backslash JSON escapes `gsub("[\u0000-\u001f\u007f\u2028\u2029]"; "?")` (keeping ASCII `\uXXXX` in source per `cq-regex-unicode-separators-escape-only`) and added unit assertions verifying literal `"u0128f"` passes uncorrupted.
3. **Guard every empty-capable array expansion for Bash 3.2 + `set -u`:**
   - Replaced `"${ARR[@]}"` with `${ARR[@]+"${ARR[@]}"}` for both `APPLY_ARGS` and `bash_opts`.

## Key Insight

Post-R2-O4, any new operator break-glass wrapper for `apps/web-platform/infra` must compose `scripts/lib/doppler-read.sh tfapply` as an opaque black-box delegator rather than calling raw `terraform` under `soleur/prd_terraform` or modifying `doppler-read.sh`. For fail-closed `jq` JSON plan gates, never use `// null` where boolean `false` is distinct from `null`, and always verify `gsub` character classes against literal `"u0128f"` inputs.

## Session Errors

1. **`jq` `any(protected_pairs[]; ($e | entry_matches(.[0]; .[1])))` exited 5 (`Cannot index object with number (0)`).** — Recovery: Bound `. as $pair` before switching context to `$e`. — **Prevention:** Bind outer loop tuple elements to `$pair` before rebinding `.` inside `jq` `any(...)` expressions.
2. **`jq` `// null` alternative operator coalesced boolean `false` to `null` in structural plan validation.** — Recovery: Replaced with explicit `(has("field") | not) or (.field == null)`. — **Prevention:** Never use `// null` in fail-closed JSON validators when `false` must fail validation rather than coalesce to `null`.
3. **`jq` `sanitize_diag` double backslash (`\\u0000`) corrupted literal `u`/`0`/`1`/`f` characters in diagnostics.** — Recovery: Switched to single-backslash JSON `\uXXXX` escapes and added unit assertions on literal `"u0128f"`. — **Prevention:** Test every `jq` regex character-class sanitizer with an input containing literal `"u0128f"` and control bytes.
4. **Bash 3.2 `set -u` crash on empty `"${APPLY_ARGS[@]}"` and `"${bash_opts[@]}"`.** — Recovery: Replaced with `${ARR[@]+"${ARR[@]}"}` during targeted fix-round. — **Prevention:** Always write `${ARR[@]+"${ARR[@]}"}` for any array that can be empty in `set -u` shell scripts.
5. **Initial `shellcheck` notices (`SC1091`, `SC2329`, `SC2016`) on new shell scripts.** — Recovery: Added targeted `# shellcheck` directives and verified `shellcheck` exit 0. — **Prevention:** Run `shellcheck` immediately after writing any shell library or wrapper before committing.
6. **`fixture-relative-assert` failed (`SITES=38` -> `1` -> `0`) on `mktemp -d "${TMPDIR:-/tmp}/..."` and unguarded helper operands.** — Recovery: Switched tests to bare `mktemp -d` and validated operands with canonical `assert_fixture_dir`. — **Prevention:** Run `python3 plugins/soleur/test/lib/fixture-scan.py --rule relative` on new shell test files before review.
7. **`grep-q-pipe-guard.test.sh` `PJ_TRIPLES` count shifted 476 -> 477 due to stub `doppler` in new test file.** — Recovery: Added the single text-only exempt `PRODUCER_JOIN` row and updated `PJ_TRIPLES=477`. — **Prevention:** Run `.claude/hooks/grep-q-pipe-guard.test.sh` whenever a new test stubs `doppler` or references workflow files.
8. **`test-affected-kb-consumers.test.sh` surfaced 2 one-hop baseline rows after updating `grep-q-pipe-guard.test.sh`.** — Recovery: Regenerated `scripts/test-affected-kb-consumers.baseline.txt` via `--write-baseline` (32/32 pass). — **Prevention:** Run `scripts/test-affected-kb-consumers.test.sh` whenever modifying `grep-q-pipe-guard.test.sh` or adding `knowledge-base/` paths in test suites.
9. **`terraform-target-parity.test.ts` timing assertion (`G2`) flaked under concurrent local CPU load (634/635).** — Recovery: Confirmed unrelated to diff (inngest scanner benchmark) and verified separately. — **Prevention:** Avoid running timing-sensitive scanner benchmarks concurrently with parallel subagents or heavy test suites.
10. **Stray untracked file `24` left in worktree root from local command redirection.** — Recovery: Caught by fresh-eyes verification pass and deleted (`rm -f 24`). — **Prevention:** Check `git status --short` before every review attestation commit.
11. **Initial T1/T2 plan assumed outer `soleur/prd_terraform` loader and 5 protected resources rather than `doppler-read.sh tfapply` delegation and 11 `git_data` resources.** — Recovery: Escalated review dissents to CTO (`T1-r`, `T2-r`), refactored wrapper to delegate to `doppler-read.sh tfapply`, expanded protected set to 11 resources, and added HCL resource-parity assertions. — **Prevention:** Verify live `variables.tf` required vars and `git grep` all `git_data` resources in `apps/web-platform/infra/*.tf` during planning.

## Tags
category: workflow-issues
module: web-platform-infra
