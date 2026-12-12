# Tasks — `feat-one-shot-13859-cf-tunnel-connections`

**Plan:** `knowledge-base/project/plans/2026-12-12-feat-cf-readonly-tunnel-connections-census-plan.md`  
**Decisions:** `knowledge-base/project/specs/feat-one-shot-13859-cf-tunnel-connections/decision-challenges.md`  
**Issue:** Closes #13859 (Ref #12867 — never Closes #12867)  
**Lane:** `cross-domain` (defaulted per TR2 fail-closed; no `spec.md`)

---

## Phase 1: `cloudflare-readonly.sh` `tunnel-connections` + Hermetic Test & Mutation Suite

- [ ] **1.1** Edit `plugins/soleur/scripts/cloudflare-readonly.sh` to add the read-only `tunnel-connections` subcommand:
  - Update header summary (`eight READ-ONLY Cloudflare checks`, `five GET reads`) and document `tunnel-connections` (`I. tunnel active connectors GET /accounts/{account}/cfd_tunnel/{tunnel_id}/connections`, 0 args, `CF_API_TOKEN_TUNNEL_READ` + `CF_ACCOUNT_ID` + `CF_TUNNEL_ID`, `origin_ip` never selected or printed). Do NOT add any 5-space-indented `#     `<token>` lines anywhere in the file.
  - Append `${CF_API_TOKEN_TUNNEL_READ:+x}` to the `#7797` xtrace refusal guard.
  - Add `CF_API_TOKEN_TUNNEL_READ | CF_TUNNEL_ID) : ;;` on its **own** `case "$ENV_N"` line in the closed-environment allowlist (keeping `DOPPLER_PROJECT | DOPPLER_CONFIG | CF_ZONE_ID | CF_ACCOUNT_ID ...` byte-identical).
  - Append `tunnel-connections` to `SUBCOMMANDS=(...)`.
  - Add `UUID_RE='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'` beside `ID_RE` and `def tcolo: if type == "string" and test("\\A[A-Za-z]{3}[0-9]{0,2}\\z") then . else "invalid" end;` to `JQ_DEFS`.
  - Widen `load_credential` `account)` arm to `account | tunnel)` and validate `CF_TUNNEL_ID` when `[ "$1" = tunnel ]` (unset -> exit 10 `unverified "no-credential (CF_TUNNEL_ID)"`; non-UUID -> exit 64 `die 64 "refused: CF_TUNNEL_ID is not a lowercase UUID"`).
  - Add `sub_tunnel_connections()` using `cf_get "$BASE/accounts/$CF_ACCOUNT_ID/cfd_tunnel/$CF_TUNNEL_ID/connections"`, `guard_body` (active `.conns | length > 0` entries require uniform lowercase UUID `conns[].client_id`), and `project` (using `strings | select(test(rfc))` so `W4.15` stays `cnt == 1`, `min_by(tkey)` for `opened_at`, `tcolo` for `colos`, structurally omitting `origin_ip`), and wire `tunnel-connections)` in `case "$SUB"`.
  - Confirm `tool_uses == 10`, `< <(` count `== 9`, `LIMIT=50` / literal `50` count `== 1`, `guard_body` jq line untouched, and zero `?` query params in the new URL.

- [ ] **1.2** Update `plugins/soleur/test/cloudflare-readonly.test.sh` censuses, token-leak loops, and hermetic fixtures:
  - Add `tunnel-connections` to `SUBS`, `sargs`, `tok_of`, `tokvar_of`, `url_of`, `ok_body`, `TOK_T`, `TUNNEL`, `BASE_ENV`, `CLOSED_ALLOWED_RE` (14 -> 16), `grp_xtrace` `for xv` loop.
  - Add BOTH `"$TOK_T"` and `"198.51.100.1"` to `LEAK_NEEDLES` (floor `14 -> 16`, update `G2.A6`).
  - Add `"$TOK_T"` to all 5 inline token-leak loops (`check_wire` argv loop, `check_wire` stdin cross-token loop, `grp_token` analytics stdin check, `grp_env` curl-child check `any of seven`, `status_cells` argv leak check), add `"CF_TUNNEL_ID=$TUNNEL"` to `grp_token` `for old` loop (keep `"token[$an]: only the four old tokens set -> exit 10"` label unchanged or update `G2.A1` in lockstep), and add `CF_TUNNEL` to `grp_source` jq/date variable ban regex.
  - Update exact `grp_source` static censuses: `cf_get_sites` (`4 -> 5`), `cf_get_args` (`want_tpl` 5 templates), `tokvar_names` (`5 -> 6`), `default_forms` (`14 -> 16`), `CF_*` (`9 -> 11`), `name_set` (`67 -> 70`), and mutation labels `W6.10`/`W6.11`/`G2.A5`.
  - Add `grp_refuse` / `grp_token` rows for `tunnel-connections` (extra CLI arg exit 64, missing `CF_TUNNEL_ID` exit 10, uppercase/32-hex/path-traversal/non-UUID `CF_TUNNEL_ID` exit 64).
  - Add selectable group `grp_proj_tunnel` (wired into `SELECT=all` loop + `TUNNEL_PROJ_FLOOR` + `W4.16`) testing: counting trap (1 connector × 4 QUIC conns -> `connector_count=1, conn_count=4`; stale 0-conn / `null` / absent `.conns` excluded; empty `result: []` -> `connector_count=0`), F5 `client_id` validation (missing/malformed/uppercase/disagreeing `client_id` -> exit 14), `tcolo` sanitizer (`hel01`/`hel0`/`HEL` accepted, `EXPR_CANARY`/`198.51.100.1` -> `"invalid"`), `opened_at` earliest fractional-second `min_by(tkey)` and all-null `opened_at` -> `null`, and non-null synthetic `origin_ip` (`203.0.113.77` and `198.51.100.1`) proving zero leak.

- [ ] **1.3** Add the 16 targeted `tunnel-connections` mutants in `plugins/soleur/test/cloudflare-readonly.test.sh` and verify runtime budget:
  - `source` × 4 (`T1.1`–`T1.4`), `xtrace` × 1 (`T2.1`), `wire` × 1 (`T2.2`), `token` × 2 (`T2.3`–`T2.4`), `refuse` × 2 (`T3.1`–`T3.2`), `proj_tunnel` × 6 (`T4.1`–`T4.6`, including `T4.6` suite mutant dropping `proj_tunnel` from the loop) — zero new `all`/`status` mutants.
  - Update exact floors (`REFUSE_ROWS`, `PROJ_FLOOR`, `TUNNEL_PROJ_FLOOR`, `MUT_TOTAL`, total `asserted`).
  - Run `bash plugins/soleur/test/cloudflare-readonly.test.sh` and measure wall-clock duration: verify 100% pass and `<= 540,000 ms` (never hand-edit `scripts/suite-durations.tsv`; only split to `plugins/soleur/test/cloudflare-readonly-tunnel-mutations.test.sh` + register in `scripts/test-all.sh` and `scripts/lib/test-affected-paths.sh` if measured duration exceeds `540,000 ms`).

---

## Phase 2: `jump-flip-preflight.sh` `it_connector_census()` + Fixture Suite

- [ ] **2.1** Edit `scripts/jump-flip-preflight.sh`:
  - Update header Doppler `--only-secrets` invocation to include `DOPPLER_PROJECT,DOPPLER_CONFIG,CF_ACCOUNT_ID,CF_TUNNEL_ID,CF_API_TOKEN_TUNNEL_READ`, and document `connector_census` invoking `cloudflare-readonly.sh tunnel-connections` (fail-closed `unverified` until provisioned).
  - Add `${CF_API_TOKEN_TUNNEL_READ:+x}${CF_API_TOKEN:+x}` to the `#7797` xtrace refusal guard.
  - Implement `it_connector_census()`:
    - Call `_main_load` (on failure `_emit3 "$MAIN_ST"`).
    - Parse `$MAIN_DIR/apps/web-platform/infra/tunnel-connector-holders.lock` (single non-comment line `^tunnel_connector_holders ([1-9][0-9]{0,3})$`, else `unv`).
    - Parse `variable "tunnel_connector_holders"` `default = [...]` from `$MAIN_DIR/apps/web-platform/infra/variables.tf` via a brace-balanced `python3 -I` block parser (strips `#`/`//`/`/* */` comments outside quotes, supports multi-line + trailing commas, validates `^(bastion|web-[0-9]+)$`, rejects duplicates/non-strings/multiple defaults as `unv`).
    - Emit `bad` on lock/`variables.tf` count drift or single holder != `web-2`; emit `unv` on `lock_n > 1` (post-C-b multi-holder lacking local `SENTRY_ACTIONS_RO_TOKEN`); keep all `evidence=` strings free of `[` and `]` (preserving `emit()` formatting).
    - Verify `[ -x "$ROOT/plugins/soleur/scripts/cloudflare-readonly.sh" ]` (else `unv`) and direct-exec via `env -u SHELLOPTS -u BASH_ENV -u BASHOPTS -u BETTERSTACK_API_TOKEN_READONLY -u BETTERSTACK_QUERY_HOST -u BETTERSTACK_QUERY_USERNAME -u BETTERSTACK_QUERY_PASSWORD -u BS_TOKEN -u CF_API_TOKEN "$ROOT/plugins/soleur/scripts/cloudflare-readonly.sh" tunnel-connections 2> /dev/null` with trailing `.` sentinel (no `"$TMPD/cf_err"` redirect, preserving `fixture-relative-assert.baseline.txt` count `8`; no 2nd `JFP_TEST` check).
    - On `rc != 0`, extract leading reason token anchored by `^cloudflare-readonly: tunnel-connections unverified - ([a-z-]+)($| \()`, mapping `64` -> `refused-source-or-id`, `78` -> `xtrace`, unmatched -> `unknown`, and emit `unv`.
    - On `rc == 0`, assert strictly 2 lines and validate Line 2 with closed-key `jq -es` (accepting fractional-second RFC 3339 Z `opened_at`, rejecting concatenated JSON, extra keys, empty `colos`, non-integer counts). Map `0` or `>1` connectors -> `bad`; `1` connector -> `ok` with `.connectors[0].opened_at // "none"` and F5 elimination evidence.

- [ ] **2.2** Edit `scripts/jump-flip-preflight.test.sh`:
  - Place `assert_fixture_dir "$r"` at the end of `mk_root()` immediately before writing `apps/web-platform/infra/tunnel-connector-holders.lock`, `apps/web-platform/infra/variables.tf` (`tunnel_connector_holders`), and executable `plugins/soleur/scripts/cloudflare-readonly.sh` stub (`#!/usr/bin/env bash`, `chmod +x`, validates `$# == 1 && $1 == tunnel-connections`, fails closed exit 10 when `$JFP_FX/cf_tunnel` absent or `$JFP_FX/fail_all`/`$JFP_FX/no_cf_cred` exists), preserving exact `29 == 29` baseline in `fixture-relative-assert.baseline.txt`. Guard any new `> "$FX/..."` helpers with `assert_fixture_dir "$FX"`.
  - Wire passing `tunnel-connections` fixture into `base_jb2_merge`, flip `all_ok jb2-merge` to `GO 0 "ok=20 bad=0 unverified=0" "$JB2_ITEMS"`, and remove/replace the stale `jb2-merge: the connector census is the only unverified item` assertion.
  - Add fixture rows for every `ok` (1 connector web-2, fractional-second `opened_at`, `opened_at: null` -> `opened_at=none`, multi-line HCL), `bad` (0 connectors, 2 connectors, lock/`variables.tf` drift, single holder `web-1`), and `unverified` (2-holder post-C-b `["web-2","bastion"]`, missing/malformed lock or `variables.tf`, missing/non-executable wrapper, exit 10/11/14/64/78/126, 3-line/trailing-blank-line output, malformed JSON, multi-JSON `{...}{...}`, extra key `origin_ip`, wrong subcommand, count mismatch, invalid `client_id`, empty/invalid `colos`, non-positive `conn_count`) branch, plus a D5 local-edit row proving `$MAIN_DIR` is read rather than `$ROOT`.
  - Add `CF_API_TOKEN_TUNNEL_READ` and `CF_API_TOKEN` to the `#7797` xtrace loop AND add `-u CF_API_TOKEN_TUNNEL_READ -u CF_API_TOKEN` to both `env -u` calls in the `#7797` block.
  - Raise `MIN_CASES` to exact measured count and verify `bash scripts/jump-flip-preflight.test.sh` passes 100%.

---

## Phase 3: Governance Docs, ADR-289 Addendum, Parity & Full Gate Verification

- [ ] **3.1** Update `plugins/soleur/skills/brainstorm-techniques/references/standing-delegation.md` §9:
  - Item 2: `"eight subcommands"` adding `` `tunnel-connections` ``, `"five GET subcommands"`, exact `/accounts/{account}/cfd_tunnel/{tunnel_id}/connections` description (zero `\b(permits?|except|unless|but)\b`, zero `"cannot write"`, zero bare dotted tokens).
  - `Boundary.`: Append the 2026-12-12 CTO + CLO widening clause conditioned on owner review on the draft PR.
  - `Credentials.`: Update second copy of `"four configuration subcommands"` -> `"five GET subcommands"`; add `` `CF_API_TOKEN_TUNNEL_READ` `` inside the parenthetical list before `");"` (keep "the tunnel id" unbackticked inside the slice).
  - Leave item 4 push-bar sentence UNCHANGED.

- [ ] **3.2** Update `plugins/soleur/test/components.test.ts` in lockstep:
  - `CF_SUBCOMMANDS` (8 sorted entries), `PAIRS` (backtick list + `"five GET subcommands"`), `REQUIRED[2]` (`"five GET subcommands"`), polarity test loop (`"five GET subcommands"`), `Credentials.` 6-token list + `bound.length === 6`, and `VENDOR_SENTENCE`.

- [ ] **3.3** Update `knowledge-base/engineering/architecture/decisions/ADR-289-standing-delegation-and-production-envelope.md`:
  - Add `13859` to frontmatter `related:`.
  - Append merge-conditioned `> **Superseded in part 2026-12-12 (Ref #13859, #12867):**` blockquote under the 2026-11-19 addendum.
  - Append merge-conditioned `## Addendum 2026-12-12 (Ref #13859, #12867)` recording CTO T1–T6, CLO Class R & Art. 4(1) ruling (structural `origin_ip` omission, non-reliance on `null`), the 4 draft-PR owner-review items, `status: adopting` unchanged, and no C4 change (cite functions/constants, never line numbers).

- [ ] **3.4** Run all coupled suites, linters, and repo-global ratchets:
  - `bun test plugins/soleur/test/components.test.ts`
  - `bash tests/scripts/test-cf-old-login-token-remint-bootstrap.sh`
  - `bash plugins/soleur/test/cloudflare-readonly.test.sh` (verify wall-clock `<= 540,000 ms`)
  - `bash scripts/jump-flip-preflight.test.sh`
  - `bash scripts/guard-vacuity-floor.test.sh`
  - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
  - `bash .claude/hooks/grep-q-pipe-guard.test.sh`
  - `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main`
  - `shellcheck -S warning plugins/soleur/scripts/cloudflare-readonly.sh plugins/soleur/test/cloudflare-readonly.test.sh scripts/jump-flip-preflight.sh scripts/jump-flip-preflight.test.sh`
  - `bash plugins/soleur/scripts/cloudflare-readonly.sh --list` (verify `tunnel-connections` listed — `discoverability_test`)
  - Ensure PR carries `Closes #13859`, `Ref #12867` (never `Closes #12867`), the 4 CLO owner-review items, `semver:minor`, and mandatory `soleur:engineering:review:user-impact-reviewer` at review time.
