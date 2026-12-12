---
title: "feat: add read-only tunnel-connections subcommand and wire J-b2 connector census"
type: feat
date: 2026-12-12
slug: feat-cf-readonly-tunnel-connections-census
branch: feat-one-shot-13859-cf-tunnel-connections
issue: 13859
closes: 13859
priority: p3-low
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# feat: add read-only tunnel-connections subcommand and wire J-b2 connector census

*Spec lacks valid `lane:` — defaulted to `cross-domain` (TR2 fail-closed).*

## Enhancement Summary

**Deepened on:** 2026-12-12  
**Sections enhanced:** Technical Approach (`cloudflare-readonly.sh`, `jump-flip-preflight.sh`, `standing-delegation.md` / `components.test.ts`), Implementation Phases 1–3, Guard Contracts 1–3, Acceptance Criteria, Test Scenarios, References.  
**Review & verification passes executed:** SpecFlow Analyzer, Security & Shell Plan Reviewer (`security-sentinel` + `kieran-typescript-reviewer`), Architecture & Simplicity Plan Reviewer (`architecture-strategist` + `code-simplicity-reviewer`), Verify-the-Negative & Exact Static-Census Precedent Reviewer, plus live `/usr/bin/jq` and `fixture-scan.py` checks against the worktree.

### Key Improvements Applied
1. **Prevented `W4.15` mutation-anchor collision:** Spelled `sub_tunnel_connections()`'s `opened_at` filter as `strings | select(test(rfc))` so existing mutant `W4.15` (`'select(type == "string" and test(rfc))'`) retains its exact `cnt == 1` match in `sub_change_history()`.
2. **Secured CTO T5 `<= 540,000 ms` budget via `grp_proj_tunnel`:** Isolated `tunnel-connections` projection rows into selectable group `grp_proj_tunnel` (saving ~50 s across 80 existing `proj` mutants + new projection mutants; predicted suite runtime ~497 s vs 540 s ceiling / 600 s hard cap) with a concrete 16-mutant battery (`source` × 4, `xtrace` × 1, `wire` × 1, `token` × 2, `refuse` × 2, `proj_tunnel` × 6).
3. **Closed complete `cloudflare-readonly.test.sh` token & static-census inventory:** Added `"$TOK_T"` to all 5 inline token-leak loops (`check_wire` argv/stdin, `grp_token` analytics, `grp_env` curl-child, `status_cells` argv), added `CF_TUNNEL` to the jq/date ban regex, added both `"$TOK_T"` and `"198.51.100.1"` to `LEAK_NEEDLES` (14 -> 16 + `G2.A6`), documented exact `grp_source` deltas (`name_set` 67 -> 70, `default_forms` 14 -> 16, `CF_*` 9 -> 11), and shared `account | tunnel)` in `load_credential()`.
4. **Hardened `it_connector_census()` and prevented `fixture-relative-assert.test.sh` regressions:** Replaced dead `"$TMPD/cf_err"` redirect with `2> /dev/null` (preserving `8 == 8` baseline), placed `assert_fixture_dir "$r"` before the 3 new writes at the end of `mk_root()` (preserving `29 == 29` baseline), removed `[` `]` from `evidence=` (mangled by `emit()`), used `env -u ...` direct-exec with trailing-newline sentinel, enforced strict closed-key `jq -es` validation + `.opened_at // "none"` + fractional-second `rfc` regex + `reason=unknown` fallback, specified a brace-balanced `python3 -I` HCL block parser for `variables.tf`, and added `-u CF_API_TOKEN_TUNNEL_READ -u CF_API_TOKEN` to both `#7797` xtrace test `env` calls.
5. **Eliminated doc/test & Guard Contract drift:** Updated both copies of `"five GET subcommands"` in `standing-delegation.md` §9 (item 2 and `Credentials.`) plus all 3 pins in `components.test.ts`; replaced a migrated ADR rule ID citation with `plan/SKILL.md §2.10`; corrected Guard 1's self-mutation anchor (noting `cloudflare-readonly.test.sh` is verified outside `guard-vacuity-floor.test.sh`'s population and self-guarded via `W4.16`/`W6.24`–`W6.26`/`G2.A6`/`T4.6`); added D5 wrong-source, lock-vs-tf drift, `#7797` xtrace, and reverse-direction parity rows to Guards 2 and 3.

## Overview

Add a read-only `tunnel-connections` subcommand to `plugins/soleur/scripts/cloudflare-readonly.sh` targeting `GET /accounts/{account}/cfd_tunnel/{tunnel_id}/connections` under the wrapper's closed-set, closed-environment, empty-child-environment, xtrace-refusal, and dedicated-bound-token (`CF_API_TOKEN_TUNNEL_READ`) contract, with hermetic fixture-JSON unit and mutation tests in `plugins/soleur/test/cloudflare-readonly.test.sh` (no network). Wire `it_connector_census()` in `scripts/jump-flip-preflight.sh` (plus fixture rows in `scripts/jump-flip-preflight.test.sh`) so `--act jb2-merge` checks committed `tunnel_connector_holders` at `main`'s tip and reads `cloudflare-readonly.sh tunnel-connections` to return `ok`, `bad`, or `unverified` in accordance with the #12867 F5 connector-identity ruling. Update `plugins/soleur/skills/brainstorm-techniques/references/standing-delegation.md` §9, `plugins/soleur/test/components.test.ts`, and `knowledge-base/engineering/architecture/decisions/ADR-289-standing-delegation-and-production-envelope.md` in lockstep. Closes #13859 (Ref #12867 — never Closes #12867).

## Problem Statement

`scripts/jump-flip-preflight.sh --act jb2-merge` (#12867, J-b1 PR #13763) checks 20 Class R preconditions before J-b2 moves `local.jump_holder` in `apps/web-platform/infra/tunnel.tf` from `"web-1"` to `"bastion"`. Today, 19 of those 20 items are automated and only `connector_census` (`it_connector_census`) is stubbed to `unverified`, preventing `--act jb2-merge` from ever printing `verdict=GO`. No Class R read-only path to Cloudflare's `/accounts/{account}/cfd_tunnel/{tunnel_id}/connections` endpoint exists in `plugins/soleur/scripts/cloudflare-readonly.sh`; existing CI readers (`.github/workflows/scheduled-inngest-health.yml`, `apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh`) use the broad write-capable `CF_API_TOKEN`, which `ADR-289` and `standing-delegation.md` §9 forbid in the Class R wrapper.

## Research Reconciliation — Spec vs. Codebase

| Spec / Issue #13859 Claim | Codebase & Live Reality (2026-12-12) | Plan Response |
|---|---|---|
| Issue #13859 asks for "printing one line per connector (client id, origin IP, colo, opened_at)" | `cloudflare-readonly.sh` uses a pinned 2-line output contract (`cloudflare-readonly: <subcommand> ok` + ONE single-line compact JSON projection; pinned in `cloudflare-readonly.test.sh` and `test-cf-old-login-token-remint-bootstrap.sh`). Furthermore, #12867 F5 (`ADR-327` 2026-12-07 addendum & comment `2026-12-10T16:34:11Z`) verified live that Cloudflare returns `origin_ip: null`, and `standing-delegation.md` §9 + `cloudflare-readonly.sh` + `LEAK_NEEDLES` (`203.0.113.77`) categorically forbid printing IPs. | **CTO T3 + CLO ruling (2026-12-12):** Preserve the 2-line contract with single-line JSON `{"subcommand":"tunnel-connections","connector_count":<n>,"connectors":[{"client_id":"<uuid>","colos":["<colo>",...],"opened_at":"<rfc3339-Z>|null","conn_count":<k>}]}` and structurally omit `origin_ip` (pinned by a synthesized non-null `origin_ip` fixture in `cloudflare-readonly.test.sh`). |
| Issue #13859 implies an existing bound token can read tunnel connections | Live `doppler secrets --only-names -p soleur -c prd_terraform` lists 11 `CF_API_TOKEN*` keys; none of the 5 tokens bound in `cloudflare-readonly.sh` carries `Cloudflare Tunnel: Read` (`cloudflare-old-login-token-remint.md` §4). Only `CF_API_TOKEN` has Tunnel scope, and `ADR-289` / `standing-delegation.md` §9 / `components.test.ts` forbid using `CF_API_TOKEN`. Neither `CF_API_TOKEN_TUNNEL_READ` nor `CF_TUNNEL_ID` is in `prd_terraform` yet. | **CTO T1 & T2 ruling (2026-12-12):** Bind `tunnel-connections` exclusively to new dedicated read-only `CF_API_TOKEN_TUNNEL_READ` and read `CF_TUNNEL_ID` (lowercase UUID) from env inside `load_credential tunnel`. Ship fail-closed (`exit 10 unverified - no-credential`) following the #10479 `CF_API_TOKEN_AUDIT` precedent; record credential mint + `CF_TUNNEL_ID` setup as `Operator-reserved:` outside this PR's code phases. |
| Brief asks `it_connector_census()` to verify "exactly one live cloudflared connector on web-2" | Cloudflare `/connections` returns `origin_ip: null`, and both `web-1` and `web-2` are in `hel1`, so neither IP nor colo distinguishes hosts (`scripts/tunnel-connector-census.sh`). Only CI holds `SENTRY_ACTIONS_RO_TOKEN` to read `project:bastion-identity` (`tests/scripts/lib/bastion-host-replace-gate.sh` `_bhrg_cg_sent_id`); no local Class R read exists for `bastion-identity`. On `main` pre-C-b, `tunnel-connector-holders.lock` is `1` and `variables.tf` `tunnel_connector_holders` default is `["web-2"]`. | **CTO T4 + CPO C3 ruling (2026-12-12):** `it_connector_census()` reads `tunnel-connector-holders.lock` and `variables.tf` at `main`'s tip (`_main_load`). When committed holders is `["web-2"]` (count 1) and live `connector_count == 1`, return `ok` stating honestly that attribution rests on F5 elimination against committed `tunnel_connector_holders=["web-2"]` (bastion connector off on `main`). When committed holders count > 1 (post-C-b), return `unverified` (local preflight lacks `SENTRY_ACTIONS_RO_TOKEN`). |

## Research Insights

### Premise Validation (Phase 0.6, 2026-12-12)

- **Issue #13859:** Verified `OPEN` via `gh issue view 13859 --json state,title,body,labels,comments`. Collision pre-check (`collision-precheck.sh 13859`) returned only PR #14043, verified via `gh pr view 14043` to be this branch's own draft PR (`feat-one-shot-13859-cf-tunnel-connections`, `isDraft: true`); no foreign collision.
- **Issue #12867:** Verified `OPEN` via `gh issue view 12867`; F5 ruling verified verbatim in comment `2026-12-10T16:34:11Z` and `ADR-327` 2026-12-07 addendum (`conns[].client_id`, never `result[].id`, never `origin_ip`).
- **Cited files on `origin/main`:** Confirmed `plugins/soleur/scripts/cloudflare-readonly.sh`, `plugins/soleur/test/cloudflare-readonly.test.sh`, `scripts/jump-flip-preflight.sh`, `scripts/jump-flip-preflight.test.sh`, `scripts/tunnel-connector-census.sh`, `apps/web-platform/infra/tunnel-connector-holders.lock`, `apps/web-platform/infra/variables.tf`, `plugins/soleur/skills/brainstorm-techniques/references/standing-delegation.md`, `plugins/soleur/test/components.test.ts`, and `knowledge-base/engineering/architecture/decisions/ADR-289-standing-delegation-and-production-envelope.md` all exist.
- **ADR corpus check:** `ADR-289` (addenda 2026-11-04, 2026-11-09, 2026-11-19) explicitly rejects binding `CF_API_TOKEN` in `cloudflare-readonly.sh` and establishes the exact widening pattern (CTO ruling + CLO ruling + dated ADR-289 addendum + `standing-delegation.md` §9 + `components.test.ts` lockstep pins, no C4 change).
- **Doppler `prd_terraform` key names (read-only `--only-names`):** Verified `CF_API_TOKEN_TUNNEL_READ` and `CF_TUNNEL_ID` are currently absent; `CF_ACCOUNT_ID` and `CF_ZONE_ID` are present.
- **Cloudflare API v4 schema (2026 web verification):** `GET /accounts/{account_id}/cfd_tunnel/{tunnel_id}/connections` returns `{success, errors, messages, result: [{id, run_at, conns: [{id, uuid, client_id, client_version, colo_name, origin_ip, opened_at, is_pending_reconnect}]}]}`.

### Mechanism Minimality (Phase 0.6b)

**Property List:**
1. `cloudflare-readonly.sh tunnel-connections` reads `GET /accounts/$CF_ACCOUNT_ID/cfd_tunnel/$CF_TUNNEL_ID/connections` with bound read-only `CF_API_TOKEN_TUNNEL_READ`, enforcing closed-env re-exec, empty-env child execution, xtrace refusal, no IP/body/credential leakage, counting only `.result[]` entries with `(.conns | length) > 0`, and requiring uniform lowercase UUID `conns[].client_id` per active entry.
2. Hermetic unit + targeted mutation tests in `plugins/soleur/test/cloudflare-readonly.test.sh` prove every invariant with zero network calls and stay within the 600 s suite weight cap (`<= 540 s` target).
3. `scripts/jump-flip-preflight.sh` `it_connector_census()` verifies committed `tunnel_connector_holders` at `main`'s tip (`_main_load`) and invokes `cloudflare-readonly.sh tunnel-connections` directly, emitting `ok`, `bad`, or `unverified` fail-closed, with full fixture coverage in `scripts/jump-flip-preflight.test.sh`.
4. `standing-delegation.md` §9, `components.test.ts`, and `ADR-289` stay in exact lockstep with the 8-subcommand / 6-token wrapper.

**Authority Greps & Cut List:**
- Checked `scripts/tunnel-connector-census.sh`, `apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh`, `scripts/lib/tunnel-config-read.sh`, and `tests/scripts/lib/bastion-host-replace-gate.sh`: none provides a Class R read-only tunnel connections CLI (all use `CF_API_TOKEN` or CI-only `SENTRY_ACTIONS_RO_TOKEN`).
- **Cut 1:** Multi-line plain-text output format -> Property 1 -> Existing 2-line JSON projection contract (`emit_ok`/`project`) covers structured consumption and preserves `cloudflare-readonly.test.sh` & `test-cf-old-login-token-remint-bootstrap.sh` pins.
- **Cut 2:** `origin_ip` / `origin_ip_present` projection -> Property 1 -> Omitted completely; F5 proved `origin_ip` is null live and `standing-delegation.md` §9 + CLO bar printing IPs.
- **Cut 3:** Second GET to `?name=soleur-web-platform&is_deleted=false` inside `cloudflare-readonly.sh` -> Property 1 -> `CF_TUNNEL_ID` env var in `load_credential tunnel` avoids a second curl call, preserves `ncalls == 1` and `row_sr_url_pin == 2`, and avoids response-derived URL selection.
- **Cut 4:** Local Sentry `bastion-identity` reader -> Property 3 -> Out of scope (`SENTRY_ACTIONS_RO_TOKEN` is CI-only and `standing-delegation.md` §9 forbids `--host-events`); post-C-b 2-holder state cleanly returns `unverified`.

### Key Repo & Learnings Constraints

- **`plugins/soleur/test/cloudflare-readonly.test.sh` censuses & pins:**
  - `SUBS=(ssl-mode config-entrypoint pagerules-ssl change-history tunnel-connections)` automatically propagates into `ALLSUBS` (7 -> 8), `NARMS` (8 -> 9), wire/status/env/shape/closed loops (+25 status cells, +7 closed-env rows).
  - Hardcoded static censuses to update: `cf_get_sites` (`4` -> `5`), `cf_get_args` (`want_tpl` adds `"$BASE/accounts/$CF_ACCOUNT_ID/cfd_tunnel/$CF_TUNNEL_ID/connections"`), `tokvar_names` (`5` -> `6`), `default_forms` (`14` -> `16`: adds `'${CF_API_TOKEN_TUNNEL_READ:+'` and `'${CF_TUNNEL_ID:-'`), `CF_*` names (`9` -> `11`: adds `CF_API_TOKEN_TUNNEL_READ` and `CF_TUNNEL_ID`), `name_set` (`67` -> `70`: adds `CF_API_TOKEN_TUNNEL_READ`, `CF_TUNNEL_ID`, `UUID_RE`), `grp_source` jq/date variable ban regex (add `CF_TUNNEL`), `CLOSED_ALLOWED_RE` (`14` -> `16`: adds `CF_API_TOKEN_TUNNEL_READ|CF_TUNNEL_ID`), `grp_xtrace` `for xv` loop (adds `CF_API_TOKEN_TUNNEL_READ`), `LEAK_NEEDLES` (adds BOTH `$TOK_T` and `"198.51.100.1"`, floor `14` -> `16`, update `G2.A6` anchor/floor), 5 inline token-leak loops (`check_wire` argv loop, `check_wire` stdin cross-token loop, `grp_token` analytics stdin check, `grp_env` curl-child check `any of six` -> `any of seven`, `status_cells` argv leak check), `grp_token` `for old` loop (`CF_TUNNEL_ID=$TUNNEL`), mutation labels `W6.10`/`W6.11`/`G2.A5` (keep `"token[$an]: only the four old tokens set -> exit 10"` unchanged or update `G2.A1` in lockstep), and exact floors (`REFUSE_ROWS`, `PROJ_FLOOR`, `TUNNEL_PROJ_FLOOR`, `MUT_TOTAL`, total `asserted`).
  - **Do NOT change / collision guards:** Keep `tool_uses == 10` (`sub_tunnel_connections` reuses `guard_body` + `project`, adding 0 new `jq`/`date` invocations), `< <(` count `== 9`, `LIMIT=50` / literal word `50` count `== 1`, `guard_body`'s jq invocation line (`W1.2`/`W1.2b`), `DOPPLER_PROJECT | DOPPLER_CONFIG | CF_ZONE_ID | CF_ACCOUNT_ID` on one line in `case "$ENV_N"` (pinned by `test-cf-old-login-token-remint-bootstrap.sh`), and avoid duplicating `select(type == "string" and test(rfc))` (the `cnt == 1` anchor of `W4.15` — spell `sub_tunnel_connections`'s timestamp filter as `strings | select(test(rfc))`).
  - **Runtime weight budget (`scripts/suite-durations.tsv`):** Currently `470,538 ms` vs `600,000 ms` hard cap (unexempted). Never hand-edit `suite-durations.tsv`. Isolate `tunnel-connections` projection rows in selectable group `grp_proj_tunnel` (added to the `SELECT=all` loop with `TUNNEL_PROJ_FLOOR` and `W4.16` updated) so existing 80 `proj` mutants skip `proj_tunnel` and new tunnel projection mutants run only `proj_tunnel` (~15 runs/mutant instead of 230 + 20k jq rows). Scope all 16 new mutants strictly to narrow groups (`source` × 4, `xtrace` × 1, `wire` × 1, `token` × 2, `refuse` × 2, `proj_tunnel` × 6 — zero new `all`/`status` mutants; predicted wall-clock ~497 s, well below CTO T5's `540,000 ms` ceiling).
  - **Note on `scripts/guard-vacuity-floor.test.sh`:** Verified `cloudflare-readonly.test.sh` is NOT in `guard-vacuity-floor.test.sh`'s population (`floor_lines_of` does not match `if want proj && [[ ... ]]` or `t ... test "$asserted" -ge`); its floors are self-guarded by its own mutation harness (`W4.16`, `W6.24`–`W6.26`, `G2.A6`, `launch negctl`, and new `T4.6`). Do not casually rewrite its floor syntax without verifying `guard-vacuity-floor.test.sh` ARM 2 `MAX_CONSTRUCT`.
- **`plugins/soleur/test/components.test.ts` pins:**
  - `CF_SUBCOMMANDS` (add `"tunnel-connections"`, sorted; `CF_COUNT_WORD` derives `"eight"` automatically), `PAIRS`, `REQUIRED[2]`, and polarity test all pin `"five GET subcommands"` (update BOTH occurrences of `"four configuration subcommands"` in `standing-delegation.md` §9 — item 2 AND `Credentials.` — plus all 3 pins in `components.test.ts`), `Credentials.` token slice (`bound.length` `5` -> `6` adding `CF_API_TOKEN_TUNNEL_READ` inside the parenthetical list before `");"`; do NOT backtick `CF_TUNNEL_ID` inside that slice!), `VENDOR_SENTENCE` (exact equality with `standing-delegation.md` §9 `Boundary.`), polarity test (no `\b(permits?|except|unless|but)\b` and no `"cannot write"` in §9), `CF_CLAUSE_HOSTS` (zero new bare dotted tokens such as `e.g.`, `result.conns`, `tunnel.tf` inside item 2's Cloudflare clause; write `/accounts/{account}/cfd_tunnel/{tunnel_id}/connections` rather than `...`), and wrapper-vs-runbook reason table parity (`/^#     `([a-z-]+)/gm` scans ALL `#` lines across the whole `cloudflare-readonly.sh` file — do NOT add 5-space-indented backticked `#` lines anywhere in the file).
- **`tests/scripts/test-cf-old-login-token-remint-bootstrap.sh`:**
  - `row_sr_url_pin` requires exactly 2 `?`-bearing `cf_get` URLs (`tunnel-connections` has NO `?`, so count stays 2).
  - `CONTRACT` pins `DOPPLER_PROJECT | DOPPLER_CONFIG | CF_ZONE_ID | CF_ACCOUNT_ID`, `guard_source`, 3 dispatcher arms, and `emit_ok`/`unverified` printf lines — keep all byte-identical.
- **`scripts/jump-flip-preflight.sh` & `.test.sh`:**
  - Single `JFP_TEST:-` check invariant (`grep -c 'JFP_TEST:-' "$SUT" == 1`) — reuse `$ROOT` seam, add executable stub `$r/plugins/soleur/scripts/cloudflare-readonly.sh` (`#!/usr/bin/env bash` + `chmod +x`) in `mk_root()`.
  - `fixture-relative-assert.baseline.txt` exact row-equality ceilings (`jump-flip-preflight.sh`: `8`, `jump-flip-preflight.test.sh`: `29`): do NOT add `> "$TMPD/..."` in `jump-flip-preflight.sh` (use `2> /dev/null`, preserving `8 == 8`); in `jump-flip-preflight.test.sh`, place `assert_fixture_dir "$r"` at the END of `mk_root()` immediately before the 3 new writes (preserving `29 == 29` without moving the 14 existing baselined writes), and guard any new `> "$FX/..."` helpers with `assert_fixture_dir "$FX"`.
  - `emit()` character allowlist (`tr -c 'A-Za-z0-9 .:@=/_+,()-' '_'`) rewrites `[` and `]` to `_` — never put square brackets in `evidence=` strings.
  - No phantom `<<WORD` tokens inside shell comments (breaks `guard-vacuity-floor.test.sh`, which DOES cover `jump-flip-preflight.test.sh`'s `MIN_CASES`).
  - **Merge workflow path check:** Audited `.github/workflows/*.yml` against all 7 planned files: zero infra Terraform apply or host-replace workflows match on `push` to `main`; post-merge `web-platform-release.yml`, `version-bump-and-release.yml`, and `deploy-docs.yml` match `plugins/soleur/**` paths (standard plugin/docs release flow; no `apps/web-platform/infra/*.tf` mutation).
  - Run `shellcheck -S warning`, `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main`, `bash scripts/guard-vacuity-floor.test.sh`, and `bash plugins/soleur/test/fixture-relative-assert.test.sh`.

### Open Code-Review Overlap

None (queried open `code-review` issues via `gh issue list --label code-review --state open --limit 200` + standalone `jq --arg` across all 7 planned files; 0 matches).

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform — no files under `apps/web-platform/` are edited in this plan)

## Hypotheses

*(Emitted per `plan` Phase 1.4 because the feature description references the CI SSH jump flip; this PR is a read-only Cloudflare wrapper + preflight feature, not an active network-outage diagnosis.)*

1. **L3 firewall allow-list:** Opt-out — no host firewall or SSH connectivity symptom is being diagnosed; this change adds a read-only HTTPS GET client (`cloudflare-readonly.sh`) and hermetic preflight logic (`jump-flip-preflight.sh`) verified against local fixtures (`plugins/soleur/test/c4-count-parity.test.sh` 13/13 pass; `doppler secrets --only-names` verified 2026-12-12).
2. **L3 DNS / routing:** Opt-out — no DNS or routing outage is under investigation; target host is fixed `api.cloudflare.com` (same `BASE` constant already verified by existing `cloudflare-readonly.sh` subcommands).
3. **L7 TLS / proxy layer:** Opt-out — HTTPS requests reuse the existing `cf_get` chokepoint (`/usr/bin/env -i "$CURL" --disable --noproxy '*' --max-redirs 0`, TLS cert verification on, TLS override env vars unset).
4. **L7 application layer:** Opt-out — no host service failure is being diagnosed; live `/cfd_tunnel/{tunnel_id}/connections` behavior (`origin_ip: null`, `.conns[].client_id`, `.conns | length > 0`) is already documented in `ADR-327` (2026-12-07 addendum) and `scripts/tunnel-connector-census.sh`.

## Proposed Solution & Technical Approach

### 1. `plugins/soleur/scripts/cloudflare-readonly.sh` — `tunnel-connections` Subcommand

1. **Header documentation:**
   - Update summary from "seven READ-ONLY Cloudflare checks ... four GET reads" to "eight READ-ONLY Cloudflare checks ... five GET reads" (keep `doppler run -p soleur -c prd_terraform -- plugins/soleur/scripts/cloudflare-readonly.sh` and zero `-- bash` lines intact).
   - Document `tunnel-connections` (`I. tunnel active connectors GET /accounts/{account}/cfd_tunnel/{tunnel_id}/connections`, 0 further arguments, bound to read-only `CF_API_TOKEN_TUNNEL_READ` plus `CF_ACCOUNT_ID` and `CF_TUNNEL_ID`; no fallback to `CF_API_TOKEN`; Records key `Cloudflare tunnel-connections (I) #13859`, figures `connector_count` and per-connector `client_id`, `colos`, `opened_at`, `conn_count`; `origin_ip` is never selected or printed).
   - **Header trap guard:** Do NOT introduce any 5-space-indented `#     \`<token>` line in the header (which `components.test.ts` parses against `origin-tls-strict-flip.md`).
2. **Xtrace refusal (`#7797`):**
   - Append `${CF_API_TOKEN_TUNNEL_READ:+x}` to the existing `case "$-" in *x*)` credential check (keeping `CF_API_TOKEN` included and `xtrace_names` equal to `{ tokvar_names; echo CF_API_TOKEN; }`).
3. **Closed-environment allowlist:**
   - Add a **new** `case "$ENV_N"` branch `CF_API_TOKEN_TUNNEL_READ | CF_TUNNEL_ID) : ;;` so the existing line `DOPPLER_PROJECT | DOPPLER_CONFIG | CF_ZONE_ID | CF_ACCOUNT_ID | CF_API_TOKEN_ZONE_SETTINGS | CF_API_TOKEN_RULESETS) : ;;` remains byte-identical (`test-cf-old-login-token-remint-bootstrap.sh` contract).
4. **Constants & `JQ_DEFS`:**
   - Append `tunnel-connections` to `SUBCOMMANDS=(ssl-mode config-entrypoint pagerules-ssl change-history tunnel-connections analytics-health analytics-edge-errors analytics-health-colo)`.
   - Add `UUID_RE='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'` beside `ID_RE`.
   - Add `def tcolo: if type == "string" and test("\\A[A-Za-z]{3}[0-9]{0,2}\\z") then . else "invalid" end;` to `JQ_DEFS`.
5. **Credential & ID validation (`load_credential`):**
   - Widen the `account)` arm to `account | tunnel)` so `CF_ACCOUNT_ID` validation is shared without duplicating lines (preserving validation order: `guard_source` -> `TOK` -> `CF_ACCOUNT_ID` -> `CF_TUNNEL_ID` and preventing future `cnt == 1` mutation-anchor collisions):
     - Inside `account | tunnel)`: validate `CF_ACCOUNT_ID` (unset -> `unverified "no-credential (CF_ACCOUNT_ID)" 10`; not `ID_RE` -> `die 64 "refused: CF_ACCOUNT_ID is not a 32-character hex id"`).
     - When `[ "$1" = tunnel ]`: validate `CF_TUNNEL_ID` (unset -> `unverified "no-credential (CF_TUNNEL_ID)" 10`; not `UUID_RE` -> `die 64 "refused: CF_TUNNEL_ID is not a lowercase UUID"`).
6. **Subcommand handler (`sub_tunnel_connections`) & dispatcher arm:**
   - Dispatcher: `tunnel-connections) TOKVAR=CF_API_TOKEN_TUNNEL_READ; load_credential tunnel; sub_tunnel_connections ;;` (0-arg check in the existing `case "${1:-}"` block automatically enforces `$# -eq 1`).
   - `sub_tunnel_connections()`:
     ```bash
     sub_tunnel_connections() {
       cf_get "$BASE/accounts/$CF_ACCOUNT_ID/cfd_tunnel/$CF_TUNNEL_ID/connections"
       guard_body '.success == true and (.result | type) == "array" and all(.result[]; type == "object" and (.conns == null or ((.conns | type) == "array" and all(.conns[]; type == "object")))) and all(.result[] | select((.conns | type) == "array" and (.conns | length) > 0); all(.conns[]; (.client_id | type) == "string" and (.client_id | test("\\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\z"))) and (([.conns[].client_id] | unique | length) == 1))'
       project '[.result[] | select((.conns | type) == "array" and (.conns | length) > 0) | {client_id: .conns[0].client_id, colos: ([.conns[] | (.colo_name | tcolo)] | unique), opened_at: ([.conns[].opened_at | strings | select(test(rfc))] | min_by(tkey)), conn_count: (.conns | length)}] | sort_by([.client_id, (.opened_at // "")]) | {subcommand: "tunnel-connections", connector_count: length, connectors: .}'
     }
     ```
   - Notice: `strings | select(test(rfc))` avoids colliding with `W4.15`'s `cnt == 1` anchor (`select(type == "string" and test(rfc))` in `sub_change_history`). Zero new `/usr/bin/jq` call sites (keeps `tool_uses == 10`), zero new `< <(` feeds (keeps count `9`), zero `?` query parameters (keeps `row_sr_url_pin == 2`), zero literal `50` tokens, zero `origin_ip` selection, deterministic sorting, and fail-closed on missing/malformed/disagreeing `conns[].client_id` (live-verified on `/usr/bin/jq` 1.8.2).

### 2. `scripts/jump-flip-preflight.sh` — `it_connector_census()`

1. **Header & xtrace guard:**
   - Update header `doppler run --only-secrets` invocation to include `DOPPLER_PROJECT,DOPPLER_CONFIG,CF_ACCOUNT_ID,CF_TUNNEL_ID,CF_API_TOKEN_TUNNEL_READ` alongside the Better Stack secrets, and update the `connector_census` header note to document that it invokes `plugins/soleur/scripts/cloudflare-readonly.sh tunnel-connections` (failing closed as `unverified` until `CF_API_TOKEN_TUNNEL_READ` and `CF_TUNNEL_ID` are in `prd_terraform`).
   - Add `${CF_API_TOKEN_TUNNEL_READ:+x}${CF_API_TOKEN:+x}` to the `#7797` xtrace refusal guard.
2. **`it_connector_census()` implementation (CTO T4, deepened against `emit()` & HCL edge cases):**
   - Load `main`'s tip via `_main_load` (on failure `_emit3 "$MAIN_ST"`).
   - Read `$MAIN_DIR/apps/web-platform/infra/tunnel-connector-holders.lock` (strip `#` comments and blank lines; require single line `^tunnel_connector_holders ([1-9][0-9]{0,3})$`, else `unv`).
   - Parse `variable "tunnel_connector_holders"` `default` set from `$MAIN_DIR/apps/web-platform/infra/variables.tf` with a small brace-balanced `python3 -I` block parser (consistent with `f7_set` and `_reh_load` in `jump-flip-preflight.sh`): track `{`/`}` nesting across the single `variable "tunnel_connector_holders"` block, strip `#`/`//`/`/* */` comments outside quoted strings, parse the single `default = [...]` list (supporting multi-line formatting and optional trailing commas), require every element to be a quoted string matching `^(bastion|web-[0-9]+)$`, and reject absent/empty/duplicate/non-string/multiple-default blocks as `unv`.
   - If lock count != parsed `variables.tf` holder count -> `bad "committed tunnel-connector-holders.lock (n=$lock_n) disagrees with variables.tf default ($holders_csv) at main=${MAIN_SHA:0:10}"`.
   - If `lock_n > 1` -> `unv "committed tunnel_connector_holders=$holders_csv (n=$lock_n) at main=${MAIN_SHA:0:10}: post-C-b local preflight lacks SENTRY_ACTIONS_RO_TOKEN for bastion-identity F5 attribution"`.
   - If single holder != `"web-2"` -> `bad "committed tunnel_connector_holders=$holders_csv at main=${MAIN_SHA:0:10}, want web-2"`.
   - Verify `[ -x "$ROOT/plugins/soleur/scripts/cloudflare-readonly.sh" ]` (else `unv`).
   - Direct-exec via `env -u` stripping Better Stack secrets, `CF_API_TOKEN`, and bash startup hooks (no `bash` wrapper, no `"$TMPD/cf_err"` file redirect — uses `2> /dev/null` keeping `fixture-relative-assert.baseline.txt` at `8`, with a trailing `.` sentinel so `$()` does not strip trailing blank lines):
     ```bash
     out="$(env -u SHELLOPTS -u BASH_ENV -u BASHOPTS \
       -u BETTERSTACK_API_TOKEN_READONLY -u BETTERSTACK_QUERY_HOST \
       -u BETTERSTACK_QUERY_USERNAME -u BETTERSTACK_QUERY_PASSWORD \
       -u BS_TOKEN -u CF_API_TOKEN \
       "$ROOT/plugins/soleur/scripts/cloudflare-readonly.sh" tunnel-connections 2> /dev/null; r=$?; printf '.'; exit "$r")" || rc=$?
     out="${out%.}"
     ```
   - Handle `rc` & stdout strictly:
     - If `rc != 0`: extract leading reason token from Line 1 only when matching `^cloudflare-readonly: tunnel-connections unverified - ([a-z-]+)($| \()` (never parenthetical text); for exit `64` use `refused-source-or-id`, for exit `78` use `xtrace`, otherwise fallback to `unknown`; emit `unv "cloudflare-readonly tunnel-connections rc=$rc reason=$reason"`.
     - If `rc == 0`: assert strictly 2 newline-terminated lines (`l1 == "cloudflare-readonly: tunnel-connections ok"`, non-empty `l2`, and no 3rd/blank line) and validate `l2` with closed-key `jq -es` (rejecting concatenated JSON `{...}{...}`, extra keys such as `origin_ip`, non-integer counts, empty `colos`, or non-RFC3339 timestamps — live-verified on `/usr/bin/jq` 1.8.2):
       `length == 1 and (.[0] | type == "object" and (keys | sort) == ["connector_count","connectors","subcommand"] and .subcommand == "tunnel-connections" and (.connector_count | type == "number" and . == floor and . >= 0) and (.connectors | type) == "array" and (.connectors | length) == .connector_count and all(.connectors[]; type == "object" and (keys | sort) == ["client_id","colos","conn_count","opened_at"] and (.client_id | type == "string" and test("\\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\z")) and (.colos | type == "array" and length >= 1 and all(.[]; type == "string" and test("\\A([A-Za-z]{3}[0-9]{0,2}|invalid)\\z"))) and (.conn_count | type == "number" and . == floor and . >= 1) and (.opened_at == null or (.opened_at | type == "string" and test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\\.[0-9]{1,9})?Z\\z")))))`. Any failure -> `unv`.
     - `connector_count == 0` -> `bad "live=0 expected=1 holder=web-2 main=${MAIN_SHA:0:10}: tunnel serves nothing"`.
     - `connector_count > 1` -> `bad "live=$n expected=1 holder=web-2 main=${MAIN_SHA:0:10} client_ids=$cids"`.
     - `connector_count == 1` -> extract `opened_at` with `.connectors[0].opened_at // "none"` (avoiding literal `"null"`) and emit `ok "live=1 expected=1 holder=web-2 (F5 elimination main=${MAIN_SHA:0:10}) client_id=$cid colos=$colos conns=$conns opened_at=$opened"`.

### 3. Governance Docs & Parity Tests (`standing-delegation.md`, `components.test.ts`, `ADR-289`)

1. **`plugins/soleur/skills/brainstorm-techniques/references/standing-delegation.md` §9:**
   - Item 2: Widen "seven subcommands" -> "eight subcommands" adding `` `tunnel-connections` ``; update "four configuration subcommands" -> `"five GET subcommands"` (exact phrase — zero negating words `\b(permits?|except|unless|but)\b`, zero `"cannot write"`, zero new bare dotted tokens such as `e.g.`, `result.conns`, `tunnel.tf`); describe `tunnel-connections` accurately (0 extra args, GET `/accounts/{account}/cfd_tunnel/{tunnel_id}/connections`, projects live connector count plus per-connector `client_id` UUID, `colos` matching `[A-Za-z]{3}[0-9]{0,2}`, `opened_at` UTC timestamp, and `conn_count`, never prints `origin_ip` or any IP).
   - `Boundary.`: Append the 2026-12-12 widening clause (`and to a tunnel-connections GET read by a CTO-agent ruling of 2026-12-12 on the mechanism and a CLO-agent ruling of 2026-12-12 that it stays Class R, both of which the owner reviews on the draft pull request`).
   - `Credentials.`: Update the second copy of `"four configuration subcommands"` -> `"five GET subcommands"`; add `` `CF_API_TOKEN_TUNNEL_READ` `` inside the parenthetical bound-token list before `");"` (outside the write-capable exception; note its scope is owner-described and not verified by this PR; keep "the tunnel id" unbackticked inside the slice so `components.test.ts`'s `^CF_[A-Z_]+$` extractor sees only the 6 bound token vars).
   - Item 4 push-bar sentence: **UNCHANGED** (stays strictly 2 paths).
2. **`plugins/soleur/test/components.test.ts`:**
   - Update `CF_SUBCOMMANDS` (8 sorted entries; `CF_COUNT_WORD` derives `"eight"`), `PAIRS` (both backtick list and `"five GET subcommands"`), `REQUIRED[2]` (`"five GET subcommands"`), polarity test loop (`"five GET subcommands"`), `Credentials.` expected 6-token list + `bound.length === 6`, and `VENDOR_SENTENCE` in lockstep.
3. **`knowledge-base/engineering/architecture/decisions/ADR-289-standing-delegation-and-production-envelope.md`:**
   - Add `13859` to frontmatter `related:`.
   - Append merge-conditioned `> **Superseded in part 2026-12-12 (Ref #13859, #12867):**` blockquote under the 2026-11-19 addendum.
   - Append `## Addendum 2026-12-12 (Ref #13859, #12867)` conditioned on PR merge, recording CTO rulings T1–T6, CLO Class R & GDPR Art. 4(1) ruling (including the structural `origin_ip` omission and non-reliance on Cloudflare returning `null`), the 4 draft-PR owner-review items, `status: adopting` unchanged, and no C4 change.

## Implementation Phases

### Phase 1: `cloudflare-readonly.sh` + Hermetic Tests & Targeted Mutations
- Edit `plugins/soleur/scripts/cloudflare-readonly.sh` to implement `tunnel-connections`, `UUID_RE`, `tcolo`, `account | tunnel)` in `load_credential`, `sub_tunnel_connections` (with `strings | select(test(rfc))`), xtrace guard update, closed-env allowlist update (new `case "$ENV_N"` line), and header updates (zero 5-space-indented backticked `#` lines anywhere in file).
- Update `plugins/soleur/test/cloudflare-readonly.test.sh`:
  - Add `tunnel-connections` to `SUBS`, `sargs`, `tok_of`, `tokvar_of`, `url_of`, `ok_body`, `TOK_T`, `TUNNEL`, `BASE_ENV`, `LEAK_NEEDLES` (add `$TOK_T` and `"198.51.100.1"`, floor `14 -> 16`, update `G2.A6`), `CLOSED_ALLOWED_RE` (14 -> 16), `grp_xtrace`, all 5 inline token-leak loops (`check_wire` argv/stdin, `grp_token` analytics, `grp_env` curl-child `any of seven`, `status_cells` argv), `grp_token` `for old` loop (`CF_TUNNEL_ID=$TUNNEL`), and static censuses (`cf_get_sites=5`, `cf_get_args`, `tokvar_names=6`, `default_forms=16`, `CF_*=11`, `name_set=70`, jq/date `CF_TUNNEL` ban, `W6.10`/`W6.11`/`G2.A5`).
  - Add `grp_refuse` / `grp_token` rows for `tunnel-connections` (extra CLI arg refused exit 64, `CF_TUNNEL_ID` missing exit 10, `CF_TUNNEL_ID` uppercase/32-hex/path-traversal/non-UUID refused exit 64) and a dedicated selectable group `grp_proj_tunnel` (wired into `SELECT=all` + `TUNNEL_PROJ_FLOOR` + `W4.16`) covering: counting trap (1 connector × 4 QUIC conns -> `connector_count=1, conn_count=4`; stale 0-conn / `null` / absent `.conns` excluded; empty `result: []` -> `connector_count=0`), F5 `client_id` validation (missing/malformed/uppercase/disagreeing `client_id`s in one entry -> `bad-response (shape)` exit 14), `tcolo` sanitizer (`hel01`, `hel0`, `HEL` accepted; `EXPR_CANARY` / `198.51.100.1` -> `"invalid"`), `opened_at` earliest `min_by(tkey)` with fractional seconds and all-null `opened_at` -> `null`, and **non-null synthetic `origin_ip` (`203.0.113.77` and `198.51.100.1`) proving zero leak in stdout/stderr**.
  - Add the 16 targeted mutants across fast groups (`source` × 4: `T1.1`–`T1.4`; `xtrace` × 1: `T2.1`; `wire` × 1: `T2.2`; `token` × 2: `T2.3`–`T2.4`; `refuse` × 2: `T3.1`–`T3.2`; `proj_tunnel` × 6: `T4.1`–`T4.6`, zero new `all`/`status` mutants) and update exact floors (`REFUSE_ROWS`, `PROJ_FLOOR`, `TUNNEL_PROJ_FLOOR`, `MUT_TOTAL`, total `asserted`).
- Verify `bash plugins/soleur/test/cloudflare-readonly.test.sh` passes 100% and finishes in `<= 540,000 ms` (flip to sibling mutation file only if `> 540,000 ms`).

### Phase 2: `jump-flip-preflight.sh` `it_connector_census()` + Fixture Suite
- Edit `scripts/jump-flip-preflight.sh`:
  - Update `#7797` xtrace guard (`CF_API_TOKEN_TUNNEL_READ`, `CF_API_TOKEN`) and header Doppler `--only-secrets` invocation.
  - Implement `it_connector_census()` per CTO T4 with brace-balanced `python3 -I` HCL block parser, `env -u ...` direct-exec (`2> /dev/null`, trailing-newline sentinel), strict closed-key `jq -es` validation, `.opened_at // "none"`, `reason=unknown` fallback, and bracket-free `evidence=`.
- Edit `scripts/jump-flip-preflight.test.sh`:
  - Place `assert_fixture_dir "$r"` at the end of `mk_root()` immediately before writing `apps/web-platform/infra/tunnel-connector-holders.lock`, `apps/web-platform/infra/variables.tf` (`tunnel_connector_holders`), and executable `plugins/soleur/scripts/cloudflare-readonly.sh` stub (`#!/usr/bin/env bash`, `chmod +x`, asserts `$# == 1 && $1 == tunnel-connections`, fails closed exit 10 when `$JFP_FX/cf_tunnel` absent or `$JFP_FX/fail_all`/`$JFP_FX/no_cf_cred` exists).
  - Wire passing `tunnel-connections` fixture into `base_jb2_merge`, flip `all_ok jb2-merge` to `GO 0 "ok=20 bad=0 unverified=0" "$JB2_ITEMS"`, and remove/replace the stale `jb2-merge: the connector census is the only unverified item` assertion immediately below it.
  - Ensure fail-closed loop (`fail_all` / missing CF creds) keeps `connector_census` `unverified` (never `ok`).
  - Add fixture rows for every verdict cell: `ok` (1 connector, web-2, F5 evidence; fractional-second `opened_at`; `opened_at: null` -> `opened_at=none`), `bad` (0 connectors, 2 connectors, lock/`variables.tf` count drift, committed single holder != `web-2`), `unverified` (committed 2-holder post-C-b `["web-2","bastion"]`, multi-line HCL parsing, missing/malformed lock or `variables.tf`, wrapper missing/not executable, wrapper exit 10/11/14/64/78/126, non-2-line / trailing blank line output, malformed JSON, multi-JSON single-line `{...}{...}`, extra key `origin_ip`, wrong subcommand, `connector_count != connectors|length`, invalid `client_id`, empty/invalid `colos`, non-positive `conn_count`), a D5 local-edit row proving `$MAIN_DIR` is read rather than `$ROOT`, plus `#7797` xtrace rows for `CF_API_TOKEN_TUNNEL_READ` and `CF_API_TOKEN` with `-u CF_API_TOKEN_TUNNEL_READ -u CF_API_TOKEN` added to both `env -u` calls.
  - Raise `MIN_CASES` to exact measured assertion count.
- Verify `bash scripts/jump-flip-preflight.test.sh` passes 100%.

### Phase 3: Governance Docs, ADR-289 Addendum, Parity & Repo-Global Gates
- Update `plugins/soleur/skills/brainstorm-techniques/references/standing-delegation.md` §9, `plugins/soleur/test/components.test.ts`, and `knowledge-base/engineering/architecture/decisions/ADR-289-standing-delegation-and-production-envelope.md`.
- Run all coupled suites and repo-global ratchets:
  - `bun test plugins/soleur/test/components.test.ts`
  - `bash tests/scripts/test-cf-old-login-token-remint-bootstrap.sh`
  - `bash plugins/soleur/test/cloudflare-readonly.test.sh`
  - `bash scripts/jump-flip-preflight.test.sh`
  - `bash scripts/guard-vacuity-floor.test.sh`
  - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
  - `bash .claude/hooks/grep-q-pipe-guard.test.sh`
  - `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main`
  - `shellcheck -S warning plugins/soleur/scripts/cloudflare-readonly.sh plugins/soleur/test/cloudflare-readonly.test.sh scripts/jump-flip-preflight.sh scripts/jump-flip-preflight.test.sh`

## Files to Edit

- `plugins/soleur/scripts/cloudflare-readonly.sh`
- `plugins/soleur/test/cloudflare-readonly.test.sh`
- `scripts/jump-flip-preflight.sh`
- `scripts/jump-flip-preflight.test.sh`
- `plugins/soleur/skills/brainstorm-techniques/references/standing-delegation.md`
- `plugins/soleur/test/components.test.ts`
- `knowledge-base/engineering/architecture/decisions/ADR-289-standing-delegation-and-production-envelope.md`

## Files to Create

None (unless Phase 1 measured runtime of `plugins/soleur/test/cloudflare-readonly.test.sh` exceeds `540,000 ms`, in which case CTO T5 flips to creating `plugins/soleur/test/cloudflare-readonly-tunnel-mutations.test.sh` and registering it in `scripts/test-all.sh` + `scripts/lib/test-affected-paths.sh`).

## Alternative Approaches Considered

| Alternative | Why Rejected |
|---|---|
| Bind `CF_API_TOKEN` (broad Terraform token) to `tunnel-connections` | Violates `ADR-289`, `standing-delegation.md` §9, `components.test.ts`, and `cloudflare-readonly.test.sh` ("`CF_API_TOKEN` is never used"); exposes write-capable Tunnel/Access/DNS permissions inside the Class R read wrapper (CTO T1). |
| Pass `<tunnel_id>` as positional CLI argument or resolve via second GET `?name=soleur-web-platform&is_deleted=false` | Positional arg introduces caller-supplied URL path segments on argv; second GET violates `standing-delegation.md` §9 (response text never selects a URL), breaks `ncalls == 1` in `cloudflare-readonly.test.sh`, and breaks `row_sr_url_pin == 2` in `test-cf-old-login-token-remint-bootstrap.sh` (CTO T2). |
| Emit multi-line plain text and/or print `origin_ip` | Breaks the pinned 2-line JSON contract (`cloudflare-readonly.test.sh`, `test-cf-old-login-token-remint-bootstrap.sh`), violates `standing-delegation.md` §9's categorical no-IP rule, and prints a field proven `null` live under F5 while creating an avoidable GDPR Art. 4(1) IP surface if Cloudflare's response changes (CTO T3, CLO). |
| Query Sentry `bastion-identity` locally from `jump-flip-preflight.sh` | `SENTRY_ACTIONS_RO_TOKEN` is a CI-only secret, and `standing-delegation.md` §9 prohibits `--host-events` under Class R; returning `unverified` on post-C-b 2-holder state fails closed cleanly without expanding credential scope (CTO T4). |

## User-Brand Impact

- **If this lands broken, the user experiences:** (1) A false `GO` on `scripts/jump-flip-preflight.sh --act jb2-merge` while an unexpected second or missing `cloudflared` connector is live, proceeding with the bastion SSH jump flip against an inconsistent tunnel plane and risking a deploy/SSH/registry outage affecting `app.soleur.ai`; OR (2) a credential-handling defect in `plugins/soleur/scripts/cloudflare-readonly.sh` running under `doppler run -p soleur -c prd_terraform`, exposing production Cloudflare credentials controlling `soleur.ai` / `app.soleur.ai`.
- **If this leaks, the user's [data / workflow / money] is exposed via:** Production Cloudflare credentials (`CF_API_TOKEN*` in `prd_terraform`) leaking through argv, stdout/stderr, xtrace, or helper child environments into agent transcripts/CI logs, OR origin host IP (`origin_ip`) leaking from `/cfd_tunnel/{tunnel_id}/connections` into stdout/PRs/issues, bypassing Cloudflare edge concealment of production hosts serving founder workflows.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Matches `ADR-289` (2026-11-04 / #12441 / #12846) precedent because `cloudflare-readonly.sh` executes under `doppler run -p soleur -c prd_terraform` holding live production Cloudflare credentials and `jump-flip-preflight.sh` gates the live production SSH jump cutover on `app.soleur.ai`.

*(Plan-time CPO sign-off obtained 2026-12-12 with conditions C1–C5 encoded in this plan; `soleur:engineering:review:user-impact-reviewer` is mandatory at review time per `plan/SKILL.md` §2.6 Step 3.)*

## Observability

```yaml
liveness_signal:
  what: "On-demand Class R preflight verdict lines (`cloudflare-readonly: tunnel-connections ok|unverified` and `SOLEUR_JUMP_PREFLIGHT v=1 act=jb2-merge item=connector_census result=ok|bad|unverified`) plus the existing 15-minute `scheduled-inngest-health.yml::connector_census` CI job"
  cadence: "per preflight invocation (on-demand before J-b2 merge); 15-minute background cadence via scheduled-inngest-health.yml"
  alert_target: "stdout verdict line for operator/CTO preflight; action-required GitHub issue on scheduled-inngest-health.yml connector anomalies"
  configured_in: "plugins/soleur/scripts/cloudflare-readonly.sh (sub_tunnel_connections) and scripts/jump-flip-preflight.sh (it_connector_census)"

error_reporting:
  destination: "stderr (exits 64 and 78 only, fixed value-free line) and stdout (`cloudflare-readonly: tunnel-connections unverified - <reason>` / `SOLEUR_JUMP_PREFLIGHT ... result=bad|unverified`)"
  fail_loud: "non-zero exit codes (10 no-credential, 11 auth/scope/1011, 14 API/shape/tool, 64 usage/refused, 78 xtrace) on cloudflare-readonly.sh; exit 1 STOP on jump-flip-preflight.sh whenever bad > 0 or unverified > 0"

failure_modes:
  - mode: "CF_API_TOKEN_TUNNEL_READ or CF_TUNNEL_ID absent in Doppler prd_terraform"
    detection: "cloudflare-readonly.sh exits 10 printing `cloudflare-readonly: tunnel-connections unverified - no-credential (<VAR>)`; jump-flip-preflight.sh prints `item=connector_census result=unverified` and `verdict=STOP` (exit 1)"
    alert_route: "stdout verdict line in preflight output (no silent pass)"
  - mode: "Zero live connectors or >1 live connectors before J-b2 flip"
    detection: "cloudflare-readonly.sh reports `connector_count != 1`; it_connector_census prints `item=connector_census result=bad` and `verdict=STOP` (exit 1); background 15-min census pages via action-required issue"
    alert_route: "stdout verdict line + scheduled-inngest-health.yml action-required issue"
  - mode: "Cloudflare API 401/403/400-1011/5xx or malformed/mismatched client_id body"
    detection: "cf_get/guard_body exits 11 or 14 with fixed value-free reason (`token-invalid`, `token-lacks-scope`, `account-owned-unsupported`, `bad-response (shape)`); it_connector_census maps to `result=unverified` and `verdict=STOP`"
    alert_route: "stdout verdict line (never misread as 0 connectors or ok)"
  - mode: "Post-C-b 2-holder state (`tunnel_connector_holders = [\"web-2\", \"bastion\"]`) or lock/variables.tf drift on main"
    detection: "it_connector_census reads main's tip via _main_load; drift emits `result=bad`, count > 1 emits `result=unverified` citing missing local Sentry bastion-identity read"
    alert_route: "stdout verdict line (verdict=STOP)"

logs:
  where: "Operator terminal stdout/stderr on local Class R runs; no persistent log file written on disk; GitHub Actions run logs for scheduled-inngest-health.yml"
  retention: "Session transcript only for local runs; 90 days in GitHub Actions for scheduled census"

discoverability_test:
  command: "bash plugins/soleur/scripts/cloudflare-readonly.sh --list"
  expected_output: "tunnel-connections"
```

## Architecture Decision (ADR/C4)

### ADR

Amend `knowledge-base/engineering/architecture/decisions/ADR-289-standing-delegation-and-production-envelope.md` (in-scope Phase 3 deliverable, never deferred):
- Add `13859` to YAML frontmatter `related:`.
- Append a merge-conditioned `> **Superseded in part 2026-12-12 (Ref #13859, #12867):**` blockquote under the 2026-11-19 addendum.
- Append `## Addendum 2026-12-12 (Ref #13859, #12867)` conditioned on PR merge, recording: (a) widening from 7 to 8 Class R Cloudflare subcommands (5 GET + 3 fixed POST), (b) dedicated read-only `CF_API_TOKEN_TUNNEL_READ` + `CF_TUNNEL_ID` (outside the 2026-11-04 write-capable exception; owner-described scope not verified by the PR), (c) closed 2-line JSON projection omitting `origin_ip` structurally, (d) CLO Art. 4(1) / ePrivacy / Art. 30 / DPA non-applicability ruling, (e) the 4 owner-review items on the draft PR, and (f) `status: adopting` unchanged.

### C4 views

**No C4 change** (backed by full read of `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}` and green `bash plugins/soleur/test/c4-count-parity.test.sh` — 13/13 assertions passed on 2026-12-12):
- **External human actors checked:** `founder` (already modeled; no new human role or access-relationship change).
- **External systems checked:** `cloudflare`, `doppler`, `github` (all already modeled; no new vendor or external system).
- **Containers / data stores checked:** `platform.plugin`, `platform.infra.tunnel` (no new container, no new persistent store).
- **Access relationships checked:** `ADR-289` (2026-11-03 & 2026-11-04 addenda) explicitly records that the C4 model deliberately draws no agent-read edges to Cloudflare; adding an 8th GET subcommand to the existing `plugins/soleur/scripts/cloudflare-readonly.sh` wrapper adds no new modeled edge, component, or embedded cardinality count in `model.c4`.

### Sequencing

The ADR-289 addendum lands in this PR conditioned on PR merge (per CLO Sharp Edge #8207); `status: adopting` stays unchanged per ADR-289's existing criterion.

## Guard Contract

### Guard 1 — `cloudflare-readonly.sh` `tunnel-connections` Request, Credential & No-IP Closure

**Property.** `tunnel-connections` sends exactly one HTTPS GET to `https://api.cloudflare.com/client/v4/accounts/$CF_ACCOUNT_ID/cfd_tunnel/$CF_TUNNEL_ID/connections` with only `CF_API_TOKEN_TUNNEL_READ` on curl stdin under a closed environment and empty child environments, counts only entries with `(.conns | length) > 0` carrying a uniform lowercase UUID `conns[].client_id`, and never emits `origin_ip`, raw body text, or any credential.

**Assembly.** Every `tunnel-connections` invocation flows through four structural chokepoints in `plugins/soleur/scripts/cloudflare-readonly.sh`: (1) the `#7797` xtrace refusal and closed-environment `compgen -e` / `env -u` re-exec block at top of file (documented residual: non-identifier env keys and first-bash startup vars `BASH_ENV`/`SHELLOPTS`/`PS4`/`LD_PRELOAD`), (2) the single `case "$SUB"` dispatcher and `load_credential` `account | tunnel)` (`ID_RE` + `UUID_RE`), (3) the single `cf_get` chokepoint (`/usr/bin/env -i "$CURL" --disable --noproxy '*' -X GET ... --config -`), and (4) `sub_tunnel_connections`'s `guard_body` + `project` jq pipeline (`JQ_DEFS` `tcolo`, `rfc`, `tkey`). Enforced by `plugins/soleur/test/cloudflare-readonly.test.sh` (`grp_source`, `grp_wire`, `grp_status`, `grp_env`, `grp_shape`, `grp_tools`, `grp_refuse`, `grp_token`, `grp_xtrace`, `grp_proj_tunnel`, `grp_closed`, mutation harness) and `tests/scripts/test-cf-old-login-token-remint-bootstrap.sh` (`row_sr_url_pin`, `CONTRACT`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `tunnel-connections` from dispatcher `case "$SUB"` (or tamper its `cf_get` URL template) | RED (`T1.1` / `T1.2` in `grp_source`) |
| 2 | Drop `${CF_API_TOKEN_TUNNEL_READ:+x}` from the `#7797` xtrace refusal list or add fallback to `CF_API_TOKEN` / another bound token | RED (`T1.3` / `T1.4` / `T2.1` / `T2.2` / `T2.3` in `grp_source`, `grp_xtrace`, `grp_wire`, `grp_token`) |
| 3 | Count `.result \| length` (stale zero-conn entry counted) or `map(.conn_count) \| add` (QUIC fan-out trap) instead of entries with `(.conns \| length) > 0` | RED (`T4.1` / `T4.2` in `grp_proj_tunnel`) |
| 4 | Add a second `.conns[]` entry inside one connector carrying a different `client_id` while `.conns[0].client_id` is a valid UUID, and weaken `guard_body` to check only `.conns[0].client_id` | RED (`T4.3` in `grp_proj_tunnel`) |
| 5 | Project `.conns[0].origin_ip` in `sub_tunnel_connections` (precondition holds: valid 200 JSON, valid UUID, valid colo; property fails: IP leaked) | RED (`T4.4` in `grp_proj_tunnel` + `leak_scan` against `LEAK_NEEDLES` containing `203.0.113.77` & `198.51.100.1`) |
| 6 | Drop `\| tcolo` sanitizer (raw `colo_name` canary emitted) or unanchor / widen `UUID_RE` to uppercase in `load_credential` | RED (`T4.5` in `grp_proj_tunnel`; `T3.1` / `T3.2` in `grp_refuse`) |
| 7 | Harness dispatch mutation: drop `proj_tunnel` from the run loop or drop a needle from `LEAK_NEEDLES` | RED (`T4.6` / `W4.16` / `G2.A6` / `W6.24`–`W6.26` self-mutation harness in `cloudflare-readonly.test.sh`) |

**Harness rows & Anchor:**
- **Suite mutation:** `cloudflare-readonly.test.sh`'s own self-mutation harness (`W4.16`, `W6.24`–`W6.26`, `G2.A6`, `launch negctl`, and new `T4.6` dropping `proj_tunnel` from the loop — note `cloudflare-readonly.test.sh` is verified outside `guard-vacuity-floor.test.sh`'s regex population and enforces its own self-mutated floors).
- **Non-canonical must-PASS input:** A 2-connector fixture with mixed colo shapes (`HEL`, `fra0`, `ams01`), fractional-second `opened_at` timestamps out of order, a stale 0-conn entry alongside 2 live connectors, and a non-null synthetic `origin_ip` (`198.51.100.1`) must pass with `connector_count=2`, sorted connectors, earliest `opened_at`, valid colos, and zero IP leakage.
- **Anchor:** `plugins/soleur/test/components.test.ts` cross-checks `SUBCOMMANDS`, dispatcher labels, `--list`, and `TOKVAR=` bindings against `standing-delegation.md` §9 independently of `cloudflare-readonly.test.sh`.

### Guard 2 — `jump-flip-preflight.sh` `it_connector_census()` Fail-Closed J-b2 Gate

**Property.** `scripts/jump-flip-preflight.sh --act jb2-merge` emits `item=connector_census result=ok` ONLY when `main`'s tip commits `tunnel_connector_holders = ["web-2"]` (lock == 1 and `variables.tf` == `["web-2"]`) AND direct execution of `cloudflare-readonly.sh tunnel-connections` exits 0 with a valid closed-key 2-line JSON projection reporting `connector_count == 1` and a valid UUID `client_id`; every unreadable, missing-credential, drifted, post-C-b multi-holder, zero-connector, or multi-connector state emits `bad` or `unverified` and forces `verdict=STOP`.

**Assembly.** Top-of-file `#7797` xtrace guard (covering `CF_API_TOKEN_TUNNEL_READ` and `CF_API_TOKEN`), single item function `it_connector_census()` in `scripts/jump-flip-preflight.sh` dispatched unconditionally from the `jb2-merge)` arm of `case "$ACT"`, reading `main`'s tip exclusively through `_main_load` (`$MAIN_DIR`) and reading live tunnel state exclusively by `env -u ...` direct-exec of `"$ROOT/plugins/soleur/scripts/cloudflare-readonly.sh" tunnel-connections`, emitting via `emit()` into `N_OK`/`N_BAD`/`N_UNV` and the final `verdict=GO/STOP` exit gate. Enforced by `scripts/jump-flip-preflight.test.sh` (all-ok row, fail-closed loop, dedicated `connector_census` rows, D5 local-edit row, `#7797` xtrace rows, and `MIN_CASES` floor verified by `scripts/guard-vacuity-floor.test.sh`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Return `ok` when wrapper exits non-zero (e.g. exit 10 `no-credential` or exit 14 `bad-response`) | RED (`fail closed` loop + dedicated non-zero wrapper rows) |
| 2 | Skip `_main_load` / `variables.tf` check and allow `ok` when committed holders on `main` is `["web-2", "bastion"]` (post-C-b 2-holder state), `["web-1"]`, or lock disagrees with `variables.tf`, OR read `$ROOT` instead of `$MAIN_DIR` (D5 violation) | RED (post-C-b `unverified` row, wrong-holder `bad` row, lock-vs-tf drift `bad` row, D5 local-edit row) |
| 3 | Accept `connector_count=1` when `connectors` array contains a 2nd entry (or `connector_count=2` after a compliant 1st entry), or accept extra keys (`origin_ip`) / concatenated JSON `{...}{...}` | RED (multi-connector `bad` row + count-mismatch / extra-key / multi-JSON `unverified` rows) |
| 4 | Treat empty/malformed/3-line wrapper stdout as `0` connectors (`bad`) instead of `unverified`, treat `0` connectors as `ok`, or omit `CF_API_TOKEN_TUNNEL_READ` from `#7797` xtrace guard | RED (malformed/3-line `unverified` rows, zero-connector `bad` row, `#7797` xtrace exit 78 row) |
| 5 | Harness dispatch mutation: drop `connector_census` from `jb2-merge` or neuter `MIN_CASES` | RED (`JB2_ITEMS` exact equality check + `guard-vacuity-floor.test.sh`) |

**Harness rows & Anchor:**
- **Suite mutation:** `scripts/jump-flip-preflight.test.sh` self-tests `pass`/`fail`/`eq`/`ok` at startup (refuses to continue if any helper fails to move counters) + `MIN_CASES` floor verified by `scripts/guard-vacuity-floor.test.sh`.
- **Non-canonical must-PASS input:** A live connector with 4 QUIC conns across 2 colos (`hel0`, `ams01`) and `opened_at: null` (optional timestamp absent), plus a second row with fractional-second `opened_at` (`2026-12-12T10:00:01.05Z`), while `main`'s tip has `tunnel_connector_holders 1` and multi-line `default = [\n  "web-2",\n]` must pass `connector_census` as `ok` (with `opened_at=none` on null).
- **Anchor:** `it_connector_census()` reads committed holders from `$MAIN_DIR` (extracted from `gh api repos/jikig-ai/soleur/commits/main`), never from the local working tree.

### Guard 3 — `components.test.ts` Lockstep Parity for Class R Subcommands & Bound Tokens

**Property.** The closed subcommand set (`8`), GET subcommand count (`five GET subcommands`), bound token variable set (`6`, excluding `CF_API_TOKEN`), polarity/host-token constraints, and Boundary vendor sentence in `standing-delegation.md` §9 stay byte-for-byte consistent with `plugins/soleur/scripts/cloudflare-readonly.sh` and `ADR-289`.

**Assembly.** `plugins/soleur/test/components.test.ts` `describe("Class R ...")` parses live bytes from `standing-delegation.md`, `cloudflare-readonly.sh` (`SUBCOMMANDS`, dispatcher labels, `--list`, `TOKVAR=`), `origin-tls-strict-flip.md`, and `ADR-289` directly on every `bun test` run.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `tunnel-connections` to `cloudflare-readonly.sh` without adding it to `standing-delegation.md` §9 item 2 or `CF_SUBCOMMANDS`, OR (reverse direction) add a phantom subcommand/token to `standing-delegation.md` §9 without adding it to `cloudflare-readonly.sh` | RED (`Cloudflare subcommand parity` / `Cloudflare Credentials clause` tests) |
| 2 | Add a 2nd `CF_*` token var (or backtick `CF_TUNNEL_ID` inside the `Credentials.` slice) without matching `TOKVAR=` | RED (`Cloudflare Credentials clause` test) |
| 3 | Introduce a negating word (`except`/`but`/`unless`), `"cannot write"`, or an unlisted dotted token (e.g., `tunnel.tf`, `result.conns`) inside item 2's Cloudflare clause | RED (polarity / `CF_CLAUSE_HOSTS` tests) |
| 4 | Dispatch / anti-vacuity: empty slice on `its eight subcommands` | RED (`expect(names.length).toBe(CF_SUBCOMMANDS.length)`) |

**Harness rows & Anchor:**
- **Suite mutation:** `components.test.ts` contains live probe assertions (e.g., synthetic 4th vendor probe and item-4 variant loops) proving extractors go red on additions.
- **Non-canonical must-PASS input:** Reordering `SUBCOMMANDS` array elements relative to alphabetical order still passes set-equality while preserving exact count `8`.
- **Anchor:** Cross-file derivation comparing `standing-delegation.md`, `cloudflare-readonly.sh` (static + live `--list` execution), and `ADR-289`.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Add a read-only `tunnel-connections` subcommand to `plugins/soleur/scripts/cloudflare-readonly.sh` (`GET /accounts/{account}/cfd_tunnel/{tunnel_id}/connections`, printing one line per connector: client id, origin IP, colo, opened_at — matching the closed-set shape and closed-environment / bound-token contract of the existing subcommands, no pass-through of path/query/method/token)" [issue #13859 + brief] | Phase 1 / `plugins/soleur/scripts/cloudflare-readonly.sh` (output format reconciled to 2-line JSON contract and `origin_ip` omitted per CTO T3, CLO, and #12867 F5) | mapped |
| 2 | "with fixture-JSON unit tests in its test suite (no network)" [issue #13859 + brief] | Phase 1 / `plugins/soleur/test/cloudflare-readonly.test.sh` | mapped |
| 3 | "AND wire `it_connector_census()` in `scripts/jump-flip-preflight.sh` (plus fixture rows in `scripts/jump-flip-preflight.test.sh`) so `--act jb2-merge` reads `tunnel-connections` and returns `ok` / `bad` / `unverified` (verifying exactly one live cloudflared connector on web-2 before J-b2 flips the CI SSH jump to the bastion, following the F5 ruling on #12867 about `conns[].client_id` and `origin_ip`)" [issue #13859 + brief] | Phase 2 / `scripts/jump-flip-preflight.sh`, `scripts/jump-flip-preflight.test.sh` | mapped |
| 4 | "Closes #13859 (Ref #12867 — never Closes #12867)" [brief] | Frontmatter (`closes: 13859`), Overview, AC-6 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `plugins/soleur/scripts/cloudflare-readonly.sh` | "Add a read-only `tunnel-connections` subcommand to `plugins/soleur/scripts/cloudflare-readonly.sh`" (ask 1) | asked |
| `plugins/soleur/test/cloudflare-readonly.test.sh` | "with fixture-JSON unit tests in its test suite (no network)" (ask 2) | asked |
| `scripts/jump-flip-preflight.sh` | "wire `it_connector_census()` in `scripts/jump-flip-preflight.sh`" (ask 3) | asked |
| `scripts/jump-flip-preflight.test.sh` | "plus fixture rows in `scripts/jump-flip-preflight.test.sh`" (ask 3) | asked |
| `plugins/soleur/skills/brainstorm-techniques/references/standing-delegation.md` | — | inferred — justification: `plugins/soleur/test/components.test.ts` fails CI unless §9 item 2, Boundary, and Credentials stay in exact lockstep with `cloudflare-readonly.sh`'s `SUBCOMMANDS` array and `TOKVAR=` bindings |
| `plugins/soleur/test/components.test.ts` | — | inferred — justification: pins `CF_SUBCOMMANDS`, `bound.length`, `VENDOR_SENTENCE`, and polarity against `cloudflare-readonly.sh` and `standing-delegation.md`; widening from 7 to 8 subcommands and 5 to 6 tokens breaks CI without updating these pins |
| `knowledge-base/engineering/architecture/decisions/ADR-289-standing-delegation-and-production-envelope.md` | — | inferred — justification: `plan/SKILL.md §2.10` (Architecture Decision Gate) requires amending ADR-289 in the same PR when widening the Class R Cloudflare wrapper (following 2026-11-09 #12441 and 2026-11-19 #12846 addenda) |

### Split Assessment

- Subsystems touched: 3 — `plugins/soleur`, `scripts`, `knowledge-base`
- Planned files: 7 | Estimated changed lines: ~500
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Functional Requirements

- [ ] **AC-1 (`cloudflare-readonly.sh` `tunnel-connections`):** `plugins/soleur/scripts/cloudflare-readonly.sh --list` includes `tunnel-connections` (8 total subcommands). Running `tunnel-connections` under `DOPPLER_PROJECT=soleur DOPPLER_CONFIG=prd_terraform` with valid `CF_ACCOUNT_ID` (32-hex), `CF_TUNNEL_ID` (lowercase UUID), and `CF_API_TOKEN_TUNNEL_READ` sends one `GET` to `https://api.cloudflare.com/client/v4/accounts/$CF_ACCOUNT_ID/cfd_tunnel/$CF_TUNNEL_ID/connections` via `cf_get`, prints `cloudflare-readonly: tunnel-connections ok` on line 1, and prints a single-line JSON object `{"subcommand":"tunnel-connections","connector_count":<n>,"connectors":[{"client_id":"<uuid>","colos":[...],"opened_at":"<rfc3339-Z>|null","conn_count":<k>}]}` on line 2 (`plugins/soleur/scripts/cloudflare-readonly.sh`: `sub_tunnel_connections`, `load_credential`, `SUBCOMMANDS`, dispatcher `case "$SUB"`).
- [ ] **AC-2 (Counting trap, F5 `client_id`, no-IP & closed-env security):** `sub_tunnel_connections` counts ONLY `.result[]` entries with `(.conns | length) > 0` (excluding stale 0-conn entries and not counting QUIC fan-out), rejects any active entry with missing/malformed/uppercase/disagreeing `conns[].client_id` as `bad-response (shape)` (exit 14), sanitizes `colo_name` with `tcolo` (`\A[A-Za-z]{3}[0-9]{0,2}\z`), computes earliest `opened_at` via `min_by(tkey)`, structurally omits `origin_ip` (verified against non-null synthetic `203.0.113.77` and `198.51.100.1`), binds `CF_API_TOKEN_TUNNEL_READ` with zero fallback to `CF_API_TOKEN`, includes `CF_API_TOKEN_TUNNEL_READ` in `#7797` xtrace refusal (exit 78), and allows only `CF_API_TOKEN_TUNNEL_READ` and `CF_TUNNEL_ID` on a new `case "$ENV_N"` line while keeping `DOPPLER_PROJECT | DOPPLER_CONFIG | CF_ZONE_ID | CF_ACCOUNT_ID` byte-identical (`plugins/soleur/scripts/cloudflare-readonly.sh`).
- [ ] **AC-3 (`cloudflare-readonly.test.sh` hermetic suite & budget):** `bash plugins/soleur/test/cloudflare-readonly.test.sh` passes 100% with zero network calls, updated static censuses (`cf_get_sites=5`, `tokvar_names=6`, `default_forms=16`, `CF_*=11`, `name_set=70`, `CLOSED_ALLOWED_RE=16`, `LEAK_NEEDLES=16` including `$TOK_T` & `198.51.100.1`, all 5 inline token-leak loops + jq/date `CF_TUNNEL` ban), isolated `grp_proj_tunnel` group + 16 targeted mutants across fast groups (`source`, `xtrace`, `wire`, `token`, `refuse`, `proj_tunnel`), updated anti-vacuity floors, and total wall-clock runtime `<= 540,000 ms` (`plugins/soleur/test/cloudflare-readonly.test.sh`).
- [ ] **AC-4 (`jump-flip-preflight.sh` `it_connector_census`):** `scripts/jump-flip-preflight.sh --act jb2-merge` reads `tunnel-connector-holders.lock` and `variables.tf` (via brace-balanced `python3 -I` block parser) at `main`'s tip (`_main_load`), direct-execs `"$ROOT/plugins/soleur/scripts/cloudflare-readonly.sh" tunnel-connections` via `env -u` (`2> /dev/null`, trailing-newline sentinel, no 2nd `JFP_TEST` check, `fixture-relative-assert.baseline.txt` unchanged at `8`), validates closed-key 2-line JSON with `jq -es`, returns `ok` iff committed holder is `web-2` (count 1) and live `connector_count == 1` with valid UUID `client_id` (bracket-free `evidence=` noting F5 elimination and `opened_at=none` on null), returns `bad` on `0` or `>1` connectors, lock/`variables.tf` drift, or unexpected single holder, and returns `unverified` on post-C-b multi-holder state (`n > 1`), missing/non-zero/malformed wrapper output (`reason=unknown` fallback), or unreadable `main` files. `#7797` xtrace guard covers `CF_API_TOKEN_TUNNEL_READ` and `CF_API_TOKEN`, and header `--only-secrets` includes `DOPPLER_PROJECT,DOPPLER_CONFIG,CF_ACCOUNT_ID,CF_TUNNEL_ID,CF_API_TOKEN_TUNNEL_READ` (`scripts/jump-flip-preflight.sh`).
- [ ] **AC-5 (`jump-flip-preflight.test.sh` fixtures & GO verdict):** `bash scripts/jump-flip-preflight.test.sh` passes 100% with `assert_fixture_dir "$r"` before the 3 new `mk_root()` writes (`fixture-relative-assert.baseline.txt` unchanged at `29`), `all_ok jb2-merge` flipping to `GO 0 "ok=20 bad=0 unverified=0"` (stale unverified-census assertion removed), fail-closed loop keeping `connector_census` non-`ok` on failing/missing creds, dedicated fixture rows for every `ok`/`bad`/`unverified` branch (including multi-line HCL, fractional-second & null `opened_at`, multi-JSON, trailing blank line, extra key `origin_ip`, D5 local-edit check) + `#7797` xtrace rows with `-u CF_API_TOKEN_TUNNEL_READ -u CF_API_TOKEN` on both `env -u` calls, and `MIN_CASES` raised to measured count (`scripts/jump-flip-preflight.test.sh`).
- [ ] **AC-6 (Governance lockstep, ADR-289 & PR hygiene):** `standing-delegation.md` §9, `components.test.ts`, and `ADR-289` (merge-conditioned 2026-12-12 addendum + `related:` + 2026-11-19 `Superseded in part` note) are updated in lockstep. `bun test plugins/soleur/test/components.test.ts`, `bash tests/scripts/test-cf-old-login-token-remint-bootstrap.sh`, `bash scripts/guard-vacuity-floor.test.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, `bash .claude/hooks/grep-q-pipe-guard.test.sh`, `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main`, and `shellcheck -S warning` all pass. PR body uses `Closes #13859` and `Ref #12867` (never `Closes #12867`), includes the 4 CLO owner-review items, and carries `semver:minor` (touching `plugins/soleur/`).

## Domain Review

**Domains relevant:** Engineering (CTO), Legal (CLO), Product (CPO — `single-user incident` sign-off; UX tier `NONE`)

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Ruled on Items T1–T6 (2026-12-12): bind `tunnel-connections` exclusively to new read-only `CF_API_TOKEN_TUNNEL_READ` (no `CF_API_TOKEN` fallback, fail closed exit 10 until operator mints); pass `CF_TUNNEL_ID` (lowercase UUID) via env in `load_credential tunnel` (0 CLI args, keeping `row_sr_url_pin == 2` and `ncalls == 1`); keep 2-line JSON projection omitting `origin_ip`, enforcing `.conns | length > 0` and uniform lowercase UUID `conns[].client_id` plus `tcolo` (`\A[A-Za-z]{3}[0-9]{0,2}\z`) and `min_by(tkey)` `opened_at`; wire `it_connector_census()` reading committed holders at `main`'s tip (`_main_load`) + direct-exec wrapper (returning `unverified` on post-C-b 2-holder state and on any wrapper error); cap new mutants at 12–16 narrowly scoped rows keeping `cloudflare-readonly.test.sh <= 540,000 ms`; confirm `brand_survival_threshold: single-user incident` and ADR-289 dated addendum with no C4 change.

### Legal (CLO)

**Status:** reviewed
**Assessment:** **APPROVED — `tunnel-connections` stays Class R** under `ADR-289`, conditioned on PR merge and owner review of 4 items on the draft PR. Zero GDPR Art. 4(1) personal data processed (`client_id` is daemon UUID, `colos` is edge PoP code, `opened_at` is daemon timestamp, `conn_count` is integer; `origin_ip` structurally omitted at jq boundary rather than relying on Cloudflare returning `null`). ePrivacy Art. 5(3), GDPR Art. 30, DPA/Chapter V, `docs/legal/*`, and `compliance-posture.md` require no changes. Mandatory wording constraints: condition the 2026-12-12 addendum and 2026-11-19 `Superseded in part` marker on PR merge, cite functions/constants rather than line numbers, match prose to exact implemented `tcolo` regex and JSON keys, pin non-null synthetic `origin_ip` omission in tests, and do not widen §9 item 4 push bar beyond the 2 existing files.

### Product / UX Gate

**Tier:** NONE (zero UI-surface files touched; `ui-surface-terms.md` override did not fire)
**Decision:** reviewed — **Plan-time CPO sign-off APPROVED WITH CONDITIONS (C1–C5)** (2026-12-12)
**Agents invoked:** soleur:product:cpo
**Skipped specialists:** none (UX wireframes/copywriter not applicable at Tier NONE)
**Pencil available:** N/A (no UI surface)

#### Findings

CPO confirmed `brand_survival_threshold: single-user incident` and `requires_cpo_signoff: true`, tightened the User-Brand Impact framing to include `origin_ip` exposure, and encoded conditions C1–C5 (fail-closed stdout verdicts separating `unverified` from `bad`, strict non-emission of `origin_ip` and secrets, honest F5 elimination claim boundary in `evidence=` and docs, plugin-user inertness + synced Doppler invocation header, and mandatory `soleur:engineering:review:user-impact-reviewer` at review time).

### GDPR Gate (Phase 2.7 Advisory, Trigger b — `single-user incident`)

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

- `GDPR-Art-6` / `GDPR-Art-5e` / `GDPR-Art-17` / `GDPR-Art-17-caller` / `GDPR-Art-9`: 0 findings (no database tables, columns, migrations, or user/PII surfaces touched).
- `GDPR-Chapter-V`: 0 findings (Cloudflare is already an existing disclosed processor in `compliance-posture.md`; `origin_ip` is structurally omitted so zero personal data crosses the API boundary; formally confirmed by `soleur:legal:clo` above).

## Operator-Reserved Post-Merge Prerequisites (Outside PR Code Scope)

*(Per `plan/SKILL.md` §2.8, no credential-minting or dashboard steps are part of the PR's Implementation Phases. Recorded here so the operator sees why `tunnel-connections` / `it_connector_census` remain fail-closed `unverified - no-credential` immediately after merge until provisioned.)*

- **`Operator-reserved:`** Mint dedicated read-only Cloudflare API token `CF_API_TOKEN_TUNNEL_READ` (`Account: Cloudflare Tunnel Read` on Soleur account `66d4f93f7397f196544e9fe84c3557c2` only) and store both `CF_API_TOKEN_TUNNEL_READ` and `CF_TUNNEL_ID` (non-secret UUID of `soleur-web-platform`) in Doppler `soleur/prd_terraform`. Until then, `cloudflare-readonly.sh tunnel-connections` exits 10 (`unverified - no-credential`) and `jump-flip-preflight.sh --act jb2-merge` stays safely `STOP` (`unverified`).

## Test Scenarios

### Unit Tests (`plugins/soleur/test/cloudflare-readonly.test.sh` — pyramid layer: `unit`)
- Given valid `CF_ACCOUNT_ID`, `CF_TUNNEL_ID`, `CF_API_TOKEN_TUNNEL_READ` and a 200 fixture with 1 active connector (4 QUIC conns, colos `hel01`/`ams01`, non-null synthetic `origin_ip: "203.0.113.77"`, out-of-order `opened_at` timestamps) plus 1 stale 0-conn entry, when `cloudflare-readonly.sh tunnel-connections` runs, then it exits 0, sends 1 GET to `/accounts/$ACCT/cfd_tunnel/$TUNNEL/connections` with `TOK_T` on stdin only, emits `connector_count=1`, `conn_count=4`, `client_id=<uuid>`, sorted `colos`, earliest `opened_at`, and zero `origin_ip` or token bytes in stdout/stderr.
- Given a 200 fixture with `result: []`, when `tunnel-connections` runs, then it exits 0 with `connector_count=0, connectors=[]`.
- Given a 200 fixture where an active entry has a missing, uppercase, non-UUID, or disagreeing `conns[].client_id`, when `tunnel-connections` runs, then it exits 14 with `cloudflare-readonly: tunnel-connections unverified - bad-response (shape)`.
- Given an extra CLI argument, uppercase/32-hex/path-traversal `CF_TUNNEL_ID`, or missing `CF_TUNNEL_ID`/`CF_API_TOKEN_TUNNEL_READ`, when `tunnel-connections` runs, then it refuses before curl (exit 64 for shape/arity, exit 10 for absent credential, zero curl calls, no fallback to `CF_API_TOKEN`).
- Given `bash -x` with only `CF_API_TOKEN_TUNNEL_READ` set, when `cloudflare-readonly.sh` runs, then it exits 78 before tracing any token value.
- Given planted unlisted env vars (`CLOSED_PLANT`), when `tunnel-connections` runs, then the closed-env re-exec strips every unlisted name and produces byte-identical curl argv, stdin, and stdout.
- Given HTTP 401/403/400-1011/404/429/500/503/curl-fail/invalid-JSON, when `tunnel-connections` runs, then all 25 status cells map to their exact exit codes and value-free reasons with zero leaks.

### Unit / Integration Tests (`scripts/jump-flip-preflight.test.sh` — pyramid layer: `unit`)
- Given `main`'s tip has `tunnel-connector-holders.lock` = `1` and `variables.tf` default `["web-2"]` and stub `cloudflare-readonly.sh tunnel-connections` returns 1 live connector, when `--act jb2-merge` runs, then `item=connector_census result=ok` (evidence cites `live=1 expected=1 holder=web-2`, F5 elimination, `client_id`, `colos`, `conns`, `opened_at`) and `verdict=GO ok=20 bad=0 unverified=0` (exit 0).
- Given stub returns `connector_count=0` or `connector_count=2`, when `--act jb2-merge` runs, then `item=connector_census result=bad` and `verdict=STOP` (exit 1).
- Given `main`'s tip has `tunnel_connector_holders` lock `2` and `variables.tf` `["web-2", "bastion"]` (post-C-b), when `--act jb2-merge` runs, then `item=connector_census result=unverified` and `verdict=STOP` (exit 1).
- Given lock count disagrees with `variables.tf` or single holder is `"web-1"`, when `--act jb2-merge` runs, then `item=connector_census result=bad` and `verdict=STOP`.
- Given stub exits 10/11/14/64/78, prints 3 lines, prints invalid JSON, disagrees on `connector_count` vs `connectors | length`, carries invalid `client_id`, or wrapper is missing/non-executable, when `--act jb2-merge` runs, then `item=connector_census result=unverified` and `verdict=STOP`.
- Given `bash -x` with `CF_API_TOKEN_TUNNEL_READ` or `CF_API_TOKEN` set, when `jump-flip-preflight.sh` runs, then it exits 78 without leaking the token to stderr.

### Parity & Repo-Global Gates (pyramid layer: `unit`)
- `bun test plugins/soleur/test/components.test.ts` (all Class R parity assertions pass for 8 subcommands / 6 tokens).
- `bash tests/scripts/test-cf-old-login-token-remint-bootstrap.sh` (`row_sr_url_pin` & `CONTRACT` pass).
- `bash scripts/guard-vacuity-floor.test.sh` (all floors constructible and firing).

## References

- Issue: #13859 (Closes #13859)
- Related epic / F5 ruling: #12867 (Ref #12867 — never Closes #12867), PR #13763 (J-b1), PR #13894 (C-a)
- Governing ADRs:
  - `knowledge-base/engineering/architecture/decisions/ADR-289-standing-delegation-and-production-envelope.md`
  - `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`
  - `knowledge-base/engineering/architecture/decisions/ADR-114-one-tunnel-many-connectors-ingress-must-be-origin-relative.md`
- Token scope & remint runbook: `knowledge-base/engineering/operations/runbooks/cloudflare-old-login-token-remint.md`
- Prior subcommand precedent: `knowledge-base/project/plans/archive/20261120-104525-2026-11-19-feat-analytics-health-colo-host-offset-plan.md` (#12846)
- Decision log: `knowledge-base/project/specs/feat-one-shot-13859-cf-tunnel-connections/decision-challenges.md`
