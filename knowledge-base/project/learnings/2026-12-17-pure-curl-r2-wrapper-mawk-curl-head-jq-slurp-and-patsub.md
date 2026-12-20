---
title: Pure-curl R2 wrapper traps — mawk {m,n} intervals, curl -X HEAD hangs, jq -e multi-JSON streams, and Bash 5.2 patsub_replacement
date: 2026-12-17
category: security-issues
module: scripts/r2-cla-evidence-move.sh, plugins/soleur/test/r2-cla-evidence-move.test.sh, apps/cla-evidence/infra/
tags: [r2, curl, mawk, jq, bash-5.2, security, review, epic-13199, issue-14141]
pr: 14284
issues: [13199, 14141]
---

# Learning: pure-curl R2 wrapper traps — `mawk` `{m,n}` intervals, `curl -X HEAD` hangs, `jq -e` multi-JSON streams, and Bash 5.2 `patsub_replacement`

## Problem

During Phase 1–3 implementation and 4-seat pre-cutover review of `scripts/r2-cla-evidence-move.sh` (`#13199` P6 / `#14141`), four subtle shell/tooling traps surfaced that pass cleanly under local GNU tools or permissive stubs but break on GitHub Actions `ubuntu-24.04` or real Cloudflare R2 endpoints:

1. **`mawk 1.3.4` on `ubuntu-24.04` does not support `{m,n}` regex intervals in `/usr/bin/awk`:** Local Arch/Linux hosts ship `gawk 5.4.1`, where `/<KeyCount>[0-9]{1,6}<\/KeyCount>/` matches normally. Ubuntu 24.04 CI runners ship `mawk 1.3.4` as `/usr/bin/awk`, where `{1,6}` is treated as a literal string, causing `KeyCount` parsing to silently return empty.
2. **`curl -X HEAD` waits for a `Content-Length` body on real HTTP/1.1 & HTTP/2 R2 endpoints:** Passing `-X HEAD` instead of `--head` (`-I`) tells `curl` to send a `HEAD` verb while still expecting a response body matching `Content-Length`, causing exit 18 (`CURLE_PARTIAL_FILE`) or hanging until `--max-time` (exit 28). A permissive fake `curl` stub masked this until review.
3. **`jq -e` without `-s` evaluates multi-JSON streams per document and returns only the last exit code:** Validating an object with `jq -e '<predicate>' "$file"` returns `0` on a concatenated stream `{malicious}\n{valid}`, letting a second trailing JSON object mask a failing first object.
4. **Bash 5.2+ `patsub_replacement` expands `&` in `${s//&amp;/&}` to the matched pattern:** With `patsub_replacement` enabled by default in Bash 5.2+, an unescaped `&` in the replacement string re-inserts `&amp;` verbatim instead of decoding XML entities in S3 `<NextContinuationToken>` or `<Key>` values.

## Solution

1. **Portably bound digits in `awk` + validate in Bash:** Replaced `/<KeyCount>[0-9]{1,6}<\/KeyCount>/` with `/<KeyCount>[0-9]+<\/KeyCount>/`, checked `if (length(kc) > 6) { kc = "" }` in `awk`, and verified `[[ "$kc" =~ ^[0-9]{1,6}$ ]]` in Bash.
2. **Use `--head` for HEAD requests and reject `-X HEAD` in test stubs:** Switched `s3_req()` HEAD invocations from `-X HEAD` to `--head` and made the fake `curl` stub in `plugins/soleur/test/r2-cla-evidence-move.test.sh` fail loudly if `-X HEAD` is ever passed.
3. **Require single-document slurp validation in `jq`:** Replaced `jq -e '<pred>'` with `jq -e -s 'length == 1 and (.[0] | <pred>)'` across `load_and_validate_cla_json()` and all three single-object validators in `validate_legacy_object()`, clamped `VALIDATE_SIGNER_VERDICT` fail-closed (`!= "signer"`), and added regression `CE14e` (multi-JSON stream rejection).
4. **Escape `&` in parameter expansion or avoid unescaped `&` under Bash 5.2+:** Escaped `\&` (or decoded XML entities without relying on `patsub_replacement` defaults) and pinned XML-unescaping coverage in the deterministic suite.

## Key Insight

- **Never use `{m,n}` interval expressions in `/usr/bin/awk` scripts that run on Ubuntu CI (`mawk 1.3.4`)** — use `[0-9]+` plus `length()` inside `awk` and exact bounds in Bash `[[ ... =~ ... ]]`.
- **Never use `curl -X HEAD`** — always use `--head` (`-I`), and make HTTP test stubs explicitly reject `-X HEAD` so the bug cannot regress silently.
- **Every security-relevant single-file `jq -e` validation must use `jq -e -s 'length == 1 and (.[0] | ...)'`** so concatenated JSON streams fail closed.
- **Never combine `--path-as-is` with `--aws-sigv4`:** real curl >= 8.x refuses the pair (`curl: (43) Cannot use sigv4 authentication with path-as-is flag`), so every signed request reads as `000`. Validate object keys and refuse `.`/`..` path segments in the request builder instead. A stub-curl suite cannot catch a refusal inside real curl; make the stub refuse the same pair.
- **When moving a `prevent_destroy = true` Terraform resource to a new account (`apps/cla-evidence/infra/`), guard `terraform state rm` with `terraform state show | grep <old_account_id>` before targeted `apply`** so Terraform neither attempts to destroy the live legacy bucket nor drifts state.

## Session Errors

1. **`apps/cla-evidence/scripts/timestamp.test.sh` line 229 unbound variable (`local mode="$1" run_dir="$work/run-$mode"`) and `printf` format interpolation on JSON stub** — Recovery: split `local mode="$1"` and `local run_dir=...` onto separate lines and used `printf '%s\n' '...'`. — **Prevention:** Declare dependent shell `local` variables on separate lines and always pass `'%s\n'` to `printf` when emitting JSON strings.
2. **`apps/cla-evidence/scripts/timestamp.test.sh` line 19 `SC2182` and `fixture-dir-operand-assert.test.sh` inline helper drift** — Recovery: matched `plugins/soleur/test/test-helpers.sh:404` byte-for-byte. — **Prevention:** Copy guard-checked inline test helpers verbatim from `plugins/soleur/test/test-helpers.sh` and run `shellcheck` + `fixture-dir-operand-assert.test.sh` immediately.
3. **`knowledge-base/project/specs/feat-13199-p6-cla-evidence-r2-move/spec.md:65` tripped `lint-infra-no-human-steps.py` (`O-2 operator go ... verify`)** — Recovery: reworded to `O-2 authorization ... confirmation`. — **Prevention:** Run `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` after editing spec/plan/runbook prose in infra PRs.
4. **4-seat pre-cutover review caught `mawk` `{1,6}` regex, `curl -X HEAD`, `jq -e` multi-JSON stream bypass, cross-signer `comment_id` with phrase, `bootstrap-probe/*` on Soleur side, and missing Step 2 `state rm` guard** — Recovery: fixed all 19 review items in `e58d53456b`, added `CE14d`/`CE14e`/`CE14f` + `-X HEAD` stub rejection (`210/210` passing). — **Prevention:** Audit every new pure-curl/awk/jq shell wrapper against (a) `mawk` regex portability (no `{m,n}`), (b) `--head` instead of `-X HEAD` with stub enforcement, (c) `jq -e -s 'length == 1 and (.[0] | ...)'` for single-object validation, and (d) existing Terraform `prevent_destroy` state handoff before launching review.
5. **CLO counsel review polish (`compliance-posture.md` `## Legal Documents` table dates out of sync with `2026-12-17`; Step 4 `classify-signers` missing `--staged`)** — Recovery: synced table dates and added `--staged` flag in `3ce3149745`. — **Prevention:** Whenever updating `last_updated` in `compliance-posture.md`, grep all modified legal slugs in the same file's `## Legal Documents` table and sync their dates in the same edit.
6. **`CE14e` test initially referenced undefined `SIG1_JSON`** — Recovery: constructed `ok_sig` inline and re-ran `r2-cla-evidence-move.test.sh` (`210/210` passed). — **Prevention:** Run the targeted shell suite immediately after adding each new test case before bundling commits.
7. **`pre-push-ratchet-lane.sh` conditional `test-affected-kb-consumers` timed out at 900s under host load `16.80/16` (14/14 fast-tier members passed)** — Recovery: verified all 14 fast-tier members passed and relied on CI shard verification for the slow consumer check. — **Prevention:** Check host load before attributing a 900s ratchet timeout to a functional regression, and verify full CI shard completion on the PR.
8. **P6 H4 Step 4 item 1 (`probe-legacy --expect open`) failed `code=000 reason=probe-failed` on the operator host (curl 8.23.0): `s3_req()` passed `--path-as-is` with `--aws-sigv4`, which curl >= 8.x refuses with exit 43; CI's stub curl and older `ubuntu-24.04` curl never showed it.** No request left curl, so neither bucket changed. — Recovery: CTO ruling 2026-12-17 (option A) removed `--path-as-is`, added a fail-closed `reason=dot-segment-path` guard in `s3_req()`, made the stub refuse the pair (`TDF-3`), re-ran Step 0 item 4 on the new head, then re-ran H4. — **Prevention:** Before an irreversible cutover, run one real-curl smoke of the signed-request argv with dummy credentials (expect an HTTP code, never `000`) on the host that will run it.

## Tags
category: security-issues
module: scripts/r2-cla-evidence-move.sh, plugins/soleur/test/r2-cla-evidence-move.test.sh, apps/cla-evidence/infra/
