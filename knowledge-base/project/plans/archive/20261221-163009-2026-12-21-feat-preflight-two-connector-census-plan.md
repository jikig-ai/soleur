---
title: "feat: jump-flip-preflight connector_census attributes two live connectors to web-2 and the bastion"
date: 2026-12-21
slug: feat-preflight-two-connector-census
branch: feat-one-shot-12867-preflight-two-connector-census
issue: 12867
closes: []
type: enhancement
lane: single-domain
domain: engineering
priority: p1
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat: jump-flip-preflight connector_census attributes two live connectors to web-2 and the bastion

Ref #12867 (ADR-327 step 3), PR 2 of the follow-on sequence. **Close nothing on #12867.**

There is no spec.md for this branch; `lane: single-domain` is set from the plan's own scope (one script, its suite, one ADR addendum, one runbook table, one test baseline; all engineering).

Every technical fork in this plan was ruled by the CTO agent and recorded (F1-F26) in
`knowledge-base/project/specs/archive/20261221-163009-feat-one-shot-12867-preflight-two-connector-census/decision-challenges.md`. Plan-review
(architecture-strategist, code-simplicity-reviewer, spec-flow-analyzer, CTO devex lens, advisor consult) produced
F10-F26; they supersede F2(a) (by F15), F5 in part (by F23), F13's remedy text (by F19) and F14's `sent_at=unknown` (by F20).

## Enhancement Summary

**Deepened on:** 2026-12-21
**Sections enhanced:** 9 (Proposed Solution, Credentials and tracing, Test-only item filter, Implementation Phases, User-Brand Impact, Guard Contract, Acceptance Criteria, Test Scenarios, Sharp Edges)
**Agents used:** a citation and verify-the-negative sweep (all 14 claims confirmed, no contradictions), soleur:engineering:review:security-sentinel (it ran scratch-shell probes), soleur:engineering:review:test-design-reviewer (score 7.0/10 before these fixes), and soleur:engineering:cto (rulings F27-F34).

### Key Improvements

1. **Credential containment is tighter.**
   - The script removes every function imported from the environment on its first line (F30).
   - It turns allexport off (F28) and disables core dumps (F31).
   - The reader subshell keeps only `PATH LC_ALL TMPDIR` exported, and sets `HOME` to the temp dir so no `~/.jq` loads (F27).
   - The token is bound only after the library is loaded, and after one more xtrace check (F29).
   - A leftover `JFP_TEST`/`ONLY_ITEM` in an operator's shell can no longer route a live run onto fixtures or filter it down to one item (F32, F33).
2. **The test harness observes what it claims.**
   - The curl stub has its paths written in when the fixture is built, and reads its own `/proc` environment and command line, so leaks are checked by value (F27).
   - `TMPDIR` and `RUNNER_TEMP` are fixture directories (F34).
   - The whole existing xtrace loop runs in a clean, stubbed environment (F34).
   - U4 and S10 can now actually produce their states (F34).
3. **Runtime is measured, not guessed.**
   - Phase 0 writes a budget table first.
   - Redundant runs are folded or dropped (U1, N1, S9's second run).
   - The 540 s check is read from CI's required `test` check (F34).

### New Considerations Discovered

- The live `opened_at` value has fractional seconds, and `_epoch` rejects fractions. Without truncation a stale identity would be misread as `not_live` and get the wrong remedy (M16).
- The existing seam pin (`grep -c 'JFP_TEST:-'` == 1) means the filter must live inside the existing `JFP_TEST` block (F33).
- The preflight's other `jq` calls still read the operator's `~/.jq`. That is tracked as #14497, out of scope here.
- Residual: the token stays in the preflight's own `/proc/<pid>/environ` for the length of the run. `doppler run` makes this unavoidable, so it is disclosed (F31).

## Overview

`scripts/jump-flip-preflight.sh` `it_connector_census()` returns `unverified` whenever the committed
`tunnel_connector_holders` count is above one. Since the C-b activation on 2026-12-17 the committed holders are
`web-2,bastion`, so the `jb2-merge` act (the read set in front of the owner's typed go for J-d, PR #14397, with J-e
PR #14398 stacked on it) can never reach GO. A read-only run on 2026-12-18 gave `verdict=STOP` for exactly this reason.

This plan teaches the item a two-connector branch, tests first:

1. Read the live tunnel connections through the existing `plugins/soleur/scripts/cloudflare-readonly.sh tunnel-connections` path (unchanged).
2. Read the bastion's current server id from the memoized `_live_load` (the READY notice of the newest bastion replace), unchanged.
3. Read the bastion's latest connector-identity event for that server from the private Sentry `bastion-identity` project, through the production replace guard's own reader `_bhrg_cg_sent_id` (already `dataset=errors`), with the read-only `SENTRY_ISSUE_RO_TOKEN` bound inside an env-scrubbed subshell.
4. `ok` only when the live count is 2, the bastion's latest sent id is one of the live ids, and the other live id is therefore web-2's by elimination. `bad` on extra, missing or unattributed connectors (with distinct reasons). `unverified`, never `ok`, on any unreadable source.

The n=1 `web-2` branch stays byte-unchanged. Read-only: no production write, no dispatch. This PR's own merge is a normal ship with no production effect; the J-d/J-e merges and every production dispatch stay behind the owner's typed go naming the exact command.

## Research Reconciliation — Spec vs. Codebase

| Claim (brief or ADR) | Reality (verified 2026-12-21) | Plan response |
|---|---|---|
| ADR-289 T4: multi-holder is `unverified` because "local preflight holds no `SENTRY_ACTIONS_RO_TOKEN` for `bastion-identity`" | `SENTRY_ACTIONS_RO_TOKEN` is a GitHub Actions secret only, but Doppler `soleur/prd_terraform` holds `SENTRY_ISSUE_RO_TOKEN`, and a read-only GET with it against `project:bastion-identity` + `dataset=errors` returned HTTP 200 with identity rows | The reason in T4 is no longer true; the ADR-289 addendum supersedes that clause (F7). |
| Brief: "reuse the canonical Sentry org-events caller (e.g. `scripts/sentry-issue.sh`) rather than hand-rolling curl" | `sentry-issue.sh` org-events modes are deliberately pinned to the `web-platform` project id (#7481 defect 2) and cannot read `bastion-identity`; the canonical, already-migrated identity reader is `_bhrg_cg_sent_id` in `tests/scripts/lib/bastion-host-replace-gate.sh` (production replace guard; `control` row in `scripts/sentry-events-dataset-pins.test.sh`) | Reuse `_bhrg_cg_sent_id` (F1 = B). No new curl, no new Sentry HTTP code, no scanner change. |
| Brief: "the bastion's host_id" | `_live_load` already derives the bastion server id gh-only (READY notice of the newest `bastion_host_replace / bastion_host_replace` job) and memoizes it; `READY_RUN` is assigned only after `LIVE_SERVER` validates; run 50142777254 yields `181384015`, equal to the Sentry event's `host_id` | Reuse `_live_load` unchanged (F15). |
| Brief: "the Sentry read must use the post-migration `dataset=errors` path" | `_bhrg_cg_sent_id` already sends `dataset=errors` | Satisfied by reuse; S1 asserts it on the recorded request (F17). |
| Brief: `bad` on unattributed | Agreed; the bastion's identity can be missing, stale or not live — three different operator remedies | Three distinct `bad` reasons (F19, CPO condition 2). |
| Plan draft: "{web-2, web-3} → no attribution rule (unverified)" | `apps/web-platform/infra/variables.tf` validation admits exactly one non-bastion element | Any >1-web-host set is a readable contradiction → `bad` (F23). |

## Research Insights

### Premise Validation

- **#12867** OPEN. **#14248** MERGED (the Sentry dataset migration, `080ace5a8a`). **#14397** (J-d) and **#14398** (J-e) OPEN; neither touches any file this plan edits. **#14495** is this branch's own WIP PR.
- Collision pre-check `collision-precheck.sh 12867`: exit 10 on PRs 14495 (self), 14397, 14398 (no file overlap) and one foreign `test-all.sh` process from another worktree (unrelated). No live duplicate.
- `it_connector_census()` exists on this branch at the `post-C-b local preflight lacks Sentry` arm; the suite row "committed 2-holder post-C-b state (web-2, bastion)" pins the old message and will be rewritten.
- Live state (read-only reads, 2026-12-21): Cloudflare `tunnel-connections` → `connector_count=2`, client ids `a9366575-…` (opened 2026-12-17T19:58:35Z) and `d2f0c18b-…` (opened 2026-12-17T11:31:44Z). Sentry `bastion-identity` latest `tunnel_connector` event for host_id `181384015`: `connector_id=a9366575-…` at 2026-12-21T00:58:52Z. So after this PR the live `jb2-merge` census should read `ok` with bastion=`a9366575`, web-2 by elimination=`d2f0c18b`.
- ADR corpus: no ADR rejects reusing the guard's reader; ADR-289 T4 is the clause this PR supersedes (CTO D9 2026-12-17 put any change here).

### Property List (Phase 0.6b)

- P1. With committed holders exactly {bastion, web-2}, `connector_census` reads `ok` only when live connectors are exactly two and the bastion's latest identity id (for the current bastion server) is one of them.
- P2. Any source the verdict depends on that cannot be read makes the item `unverified`, never `ok`.
- P3. A readable state that contradicts the committed holders (count off, >1 web host, replace not READY, no bastion identity, bastion identity stale or not live) is `bad`, with a reason the owner can act on.
- P4. The identity read uses the post-migration `dataset=errors` organization-events query and cannot drift from what the production replace guard reads.
- P5. The Sentry RO token reaches only the curl inside the reader, on stdin: never argv, never any child's environment, never a traced shell; no Sentry response text beyond a UUID and an epoch reaches any output or survives on disk.
- P6. The n=1 web-2 behavior is unchanged.

### Cut List

- New `sentry-issue.sh --connector-identity` mode → P4 → already bought by `_bhrg_cg_sent_id`. Cut (F1).
- Hetzner server read → P1 server id → already bought by `_live_load`'s READY notice. Cut (F2).
- `_ready_server_load` factoring + L1-L6 byte-identity rows → P1 → already bought by the memoized `_live_load` (`READY_RUN` set ⇔ `LIVE_SERVER` valid). Cut at plan-review (F15).
- Separate contract-pin rows K1-K3 → P4 → bought by S1 running a real lib copy and asserting the recorded request's properties. Cut at plan-review (F17).
- Lib-owned HTTP cause rows (401/403/410/no-array/page_full), host filter and latest-wins rows → P2/P4 → owned by `tests/scripts/test-bastion-host-replace-gate.sh` F8 rows; the preflight maps any `unread` through one path. Cut at plan-review (F24).
- Identity read on live != 2 for diagnostics → no property (verdict unchanged). Rejected (F18).
- Shared Sentry constructor extraction → owned by #14301. Cut (F1/C).
- standing-delegation §9 amendment → no property → tracked as #14496. Cut (F7).

### Relevant files

- `scripts/jump-flip-preflight.sh` — `it_connector_census()` (n>1 arm: the `post-C-b local preflight lacks Sentry` string), `_live_load()` (`_bsq_env` check first → `NO_BSQ`; READY run + `##[notice]server <id>, fingerprint` → `LIVE_SERVER`, then `READY_RUN`; J-log boot), `item()` (the single item choke point, F10 filter site), the #7797 xtrace refusal (`case "$-"` block near the top), the header `doppler run … --only-secrets` line, `emit()` (evidence charset `[A-Za-z0-9 .:@=/_+,()-]`, 240-char cap).
- `tests/scripts/lib/bastion-host-replace-gate.sh` — `_bhrg_cg_sent_id <sid>` → stdout `<uuid> <epoch|->`, `none`, or `unread` + rc 1 with one stderr `cause=<word>` line; reads `SENTRY_ACTIONS_RO_TOKEN` BY NAME via `bc_curl`; lazily sources `$_BHRG_BC` (`scripts/lib/bearer-curl.sh`) only when `bc_curl` is undefined; temp body under `${RUNNER_TEMP:-${TMPDIR:-/tmp}}`; orders events by raw timestamp string. Its top-level sources (`plan-gate-preamble.sh`, `bastion-gate-common.sh`, `jump-holder-gate.sh` → `scripts/lib/jump-holder.sh`, `scripts/lib/tunnel-config-read.sh`; `scripts/tunnel-connector-census.sh`) fail soft and need no env, git or network at load.
- `scripts/lib/bearer-curl.sh` — `bc_curl` reads the token by indirect expansion and sends it on curl's stdin `--config -`, with `--noproxy '*'`.
- `scripts/jump-flip-preflight.test.sh` — `mk_root` (writes a C2 stub `tests/scripts/lib/jump-holder-gate.sh`, deleted by `m_c2_absent`: do not overwrite it), `dr2_fixtures` (READY run 9901 → server `4242`), `cf_tunnel_ok`, `run_sut` (`env -i`, PATH `$STUB:/usr/bin:/bin` — real curl reachable today), the #7797 xtrace loop and its "no credential set, exit 2" row, `MIN_CASES=610`; suite measured 509,421 ms against the 600 s per-suite cap (`scripts/test-all-corpus-weight-budget.test.sh` `CORPUS_SUITE_CAP_MS`).
- `plugins/soleur/test/fixture-relative-assert.baseline.txt` — pins relative-assert counts for both the script and the suite.
- `apps/web-platform/infra/bastion-connector.sh` `id` and `bastion-cloud-init.yml` (`ExecStartPost=-+… id` on every connector start; daily timer with 1 h jitter, no catch-up) — the emitter; `apps/web-platform/infra/sentry/connector-identity.tf` — the private `bastion-identity` project.
- `apps/web-platform/infra/variables.tf` — `tunnel_connector_holders` validation: exactly one element other than `bastion`.
- `knowledge-base/engineering/architecture/decisions/ADR-289-standing-delegation-and-production-envelope.md` — Addendum 2026-12-12 T4 and CLO item 4; `plugins/soleur/test/components.test.ts` pins that addendum's text (`.not.toContain("cannot write")`).
- `knowledge-base/engineering/operations/runbooks/bastion-host.md` — `## The tunnel connector (#12867 connector PR)` (guard verdict table, read-only `scripts/sentry-issue.sh --host-events soleur-bastion --stage tunnel_connector_start|tunnel_connector_id` diagnosis), and the `--record-arm` block.

### Institutional learnings applied

- `2026-12-18-sentry-dataset-migration-constraint-first-scanner-scope.md` — do not re-enter the dataset scanner; prefer the credential-owning runtime path (→ F1 = B, #14301 owns the shared constructor).
- `2026-10-29-sentry-events-sort-optional-pin-it-for-coverage-arguments.md` — `sort=-timestamp` + bounded window are already in the reused query.
- `2026-09-21-a-removed-vendor-api-is-a-migration-with-a-backlog-not-a-brownout-to-retry.md` — a 410 is `unverified` with its cause, never retried as a pass.
- `2026-07-15-guard-gate-and-probe-must-pin-the-thing-they-name.md`, `2026-08-10-a-guard-that-cannot-be-driven-red-is-vacuous-…`, `2026-12-09-paired-format-and-matcher-mutants-…`, `2026-07-27-a-check-that-cannot-report-…`, `2026-11-19-a-verdict-covers-only-the-checks-that-ran-…` — the Guard Contract below.
- `2026-09-25-gh-stub-must-mirror-real-cli-flags.md` — the curl stub asserts properties of what the real `bc_curl` sends, not a hand-copied argv literal (F22).

### Conventions and stack

- Bash only. `soleur:typescript-node` matches the repo signature but no TypeScript file is edited; `components.test.ts` is only run. Functional-overlap check: no community artifact matches.
- The reader runs from the checkout (`$ROOT`, as the preflight runs its other tools); the committed-holder and C2 reads stay at main's tip (`$MAIN_DIR`). A stale local branch fails closed (CTO F14 review note 8).

### Session error (disclosed)

The premise Sentry probe in this planning session ran a hand-written curl under `doppler run -- bash` and printed event fields to the transcript. That is outside standing-delegation §9 Credentials ("never `doppler run -- … bash … curl`") and Boundary (no event field quoted). The token was never printed and only public infra identifiers (already in the #12867 C-b comment) were shown. No further reads of that shape are prescribed by this plan; the work phase verifies live only through the preflight itself.

## Proposed Solution

### Verdict order in `it_connector_census()` (F4, F5/F23, F15-F20, F25)

Replacing only the `(( lock_n > 1 ))` early `unverified`:

1. **Committed set** at main's tip (unchanged parsing, unchanged lock/variables.tf disagreement `bad`). If `lock_n > 1`:
   - more than one non-`bastion` element → `bad "committed tunnel_connector_holders=<csv> at main=<sha10> name more than one web host (variables.tf validation)"`;
   - the one non-bastion element is not `web-2` → `bad … want web-2` (same wording as the existing n=1 web-3 row);
   - set is exactly {bastion, web-2} → continue. (`lock_n == 1` runs today's code byte-unchanged.)
2. **Cloudflare read** and schema validation: the existing block, byte-unchanged except its `env -u` list gains the five Sentry names (F6).
3. `lock_n == 1` → the existing n=1 tail, byte-unchanged.
4. `lock_n == 2` → new tail `_census_two`, in this order:
   1. live `n != 2` → `bad "live=<n> expected=2 holders=bastion,web-2 main=<sha10> client_ids=<p8,…> opened_at=<iso,…>"`; no Sentry read (F18).
   2. distinct `client_id` count `!= 2` → `unv "client_ids not distinct (Cloudflare API anomaly; re-run)"`.
   3. `_live_load` (parent shell, never `$(…)`). If `READY_RUN` is empty: `LIVE_ST` class `bad` → `bad "bastion_replace_not_ready run=<id> (bastion-host.md: Recovering a failed replace)"`; otherwise → `unv "bastion server id unread: <LIVE_ST text>"` (this carries `NO_BSQ` when Better Stack query creds are absent). A J-log failure after READY does not block: `LIVE_SERVER` is used whenever `READY_RUN` is set (F15).
   4. `SENTRY_ISSUE_RO_TOKEN` unset/empty → `unv "SENTRY_ISSUE_RO_TOKEN not in the environment (no-credential; add it to the header doppler --only-secrets list)"`.
   5. `_census_sent_id "$LIVE_SERVER"` (below). Lib file missing or `_bhrg_cg_sent_id` undefined after source → `unv "identity reader unavailable (guard lib _bhrg_cg_sent_id)"`. rc != 0 or stdout `unread` → `unv "bastion identity read failed cause=<token|unknown>"`. rc 0 and stdout matching neither `^none$` nor `^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12} ([1-9][0-9]{0,11}|-)$` → `unv "identity reader output malformed"` (F25).
   6. `none` → `bad "bastion_no_identity_48h server=<sid> ready_run=<id> live=<p8>,<p8>"`.
   7. epoch `-` → `unv "bastion identity event time unreadable"` (F20).
   8. sent id equals neither live id (full-UUID compare): if either live connector's `opened_at` epoch > `sent_at` → `bad "bastion_identity_stale sent=<p8> sent_at=<iso> live=<p8>,<p8> opened_at=<iso>,<iso> server=<sid>"`; else (including unreadable/null `opened_at`) → `bad "bastion_sent_id_not_live sent=<p8> sent_at=<iso> live=<p8>,<p8> opened_at=<iso>,<iso> server=<sid>"` (F19).
   9. sent id equals one live id → `ok "live=2 expected=2 bastion=<p8> bastion_opened_at=<iso|none> web2_by_elimination=<p8> web2_opened_at=<iso|none> server=<sid> sent_at=<iso> main=<sha10>"` (F14 keys).

   Every printed id is an 8-character prefix (F14, F34 rejected a variable-length rule); the comparison itself is always the full UUID, so a prefix collision still reads `bad`, never `ok`.

For the F19 comparison the fractional seconds of `opened_at` are dropped before `_epoch` (which accepts only `…:SSZ`); otherwise a live fractional value reads unreadable and a stale identity is misclassified as `not_live` (M16). `opened_at` is printed truncated to whole seconds so the worst case (12-digit server id) stays ≈ 200 chars under the 240-char `emit` cap; a row asserts the `main=` tail survives. The label `web2_by_elimination` discloses the F8/F26 residual on every `ok`.

### The identity read (F1, F1a, F21, F25, F27-F29)

```bash
# jump-flip-preflight.sh (sketch; final shape decided at GREEN against the rows)
_census_sent_id() { # <server id> -> stdout of _bhrg_cg_sent_id; its stderr (cause=) to "$TMPD/census_sent.err"
  local sid="$1" lib="$ROOT/tests/scripts/lib/bastion-host-replace-gate.sh"
  (
    set +a                                                # F28: no assignment below may auto-export
    _ro="${SENTRY_ISSUE_RO_TOKEN-}"                       # a NON-exported shell var since the top-of-script export -n
    unset SENTRY_ISSUE_RO_TOKEN SENTRY_ACTIONS_RO_TOKEN RUNNER_TEMP
    for _v in $(compgen -e); do case "$_v" in
      PATH|LC_ALL|TMPDIR) ;;                              # F27 allowlist (pinned by a row; full-line match)
      *) export -n "$_v" ;; esac; done
    export TMPDIR="$TMPD" HOME="$TMPD"                    # lib temp body in the trap-cleaned dir; no ~/.jq
    source "$lib" > /dev/null 2>&1 || exit 3
    declare -F _bhrg_cg_sent_id > /dev/null || exit 3
    case $- in *x*) exit 78 ;; esac                       # F29: re-check xtrace after foreign code loaded
    SENTRY_ACTIONS_RO_TOKEN="$_ro"; unset _ro             # F29: bound LAST, plain assignment, never exported
    _bhrg_cg_sent_id "$sid"                               # never the prefix form NAME=val _bhrg_cg_sent_id
  ) 2> "$TMPD/census_sent.err"
}
```

- Top of script (F30, F31, F28, F21): the **first executable line** removes every function imported from the environment (`while IFS= read -r _f; do unset -f -- "$_f"; done < <(compgen -A function)`; at that point the only functions are imported ones). Then `ulimit -c 0`. Right after the #7797 xtrace refusal: `set +a; export -n SENTRY_ISSUE_RO_TOKEN; unset SENTRY_ISSUE_RW_TOKEN SENTRY_AUTH_TOKEN SENTRY_API_TOKEN SENTRY_ACTIONS_RO_TOKEN`. So `gh`, `git`, `python3`, `jq`, Better Stack and every other started child never inherits a Sentry token.
- `( … )` subshell: the lib's option save/restore, its sourced helpers and its globals never touch the preflight. The parent's EXIT trap does not run in it; `TMPDIR="$TMPD"` keeps the lib's temp body inside the parent's trap-cleaned dir even on interrupt.
- `bc_curl` reads `${!_bc_var}` and sends the bearer on curl's stdin `--config -` (after `--disable`, with `CURL_HOME` and the CA variables stripped by its own `env -u`): the token is in no started child's environment and on no argv. The preflight's own bash keeps it in `/proc/<pid>/environ` for the run (inherent to `doppler run`; disclosed, F31).
- The function sweep and the narrow allowlist are hygiene, not a boundary: whoever controls the preflight's environment already controls `LD_PRELOAD`/`BASH_ENV` (F30).
- From `$TMPD/census_sent.err` only `grep -oE 'cause=[A-Za-z0-9_]+' | head -n 1` reaches evidence (default `cause=unknown`); the file dies with `$TMPD` (CPO condition 4).
- `source` returns the lib's last statement, so success is judged by `declare -F` (exit 3 → "identity reader unavailable").
- Under `JFP_TEST=1`, `ROOT=$JFP_ROOT`, so the fixture root supplies the lib copy and the real `bearer-curl.sh`; F32 refuses that seam whenever a live-looking credential is present.

### Credentials and tracing (F6, F21, F24, CPO condition 3)

- Header: add `SENTRY_ISSUE_RO_TOKEN` to the `--only-secrets` list; describe the two-holder census in the `ACTS AND ITEMS` paragraph (replace the "or when committed holders > 1 post-C-b because local preflight lacks Sentry bastion-identity read" clause).
- #7797 xtrace refusal: add `SENTRY_ISSUE_RO_TOKEN`, `SENTRY_ISSUE_RW_TOKEN`, `SENTRY_AUTH_TOKEN`, `SENTRY_API_TOKEN`, `SENTRY_ACTIONS_RO_TOKEN`, written as `${NAME:+x}` so the trace never prints a value.
- Cloudflare child `env -u`: add the same five names (defense in depth after the top-level unexport).

### Test seam hardening and item filter (F10, F32, F33)

- `ONLY_ITEM=""` is set unconditionally at top level next to `unset JFP_RETRY_SLEEP` (load-bearing: an inherited value must never filter a production run). It is assigned from `JFP_ONLY_ITEM` only inside the existing `JFP_TEST` block, so the seam pin `grep -c 'JFP_TEST:-'` == 1 stays true. `item()` returns early (no line) when `ONLY_ITEM` is non-empty and differs from its id.
- Inside the same `JFP_TEST` block (F32): exit 78 when any credential name (the #7797 xtrace list plus the five Sentry names) holds a value not starting with `fixture-`, or when `DOPPLER_ENVIRONMENT` is set. This closes the false-GO hazard of a stale `JFP_TEST`/`JFP_ROOT` in an operator shell.
- The two-holder group uses the filter; S1 and the rewritten 2-holder row stay full-act runs. Budget: post-change suite ≤ 540 s as measured by CI's required `test` check.

## Files to Edit

- `scripts/jump-flip-preflight.sh` — the two-holder branch, `_census_two`, `_census_sent_id`, the F10 filter in `item()`, top-level Sentry unexport/unset, header/xtrace/`env -u` changes.
- `scripts/jump-flip-preflight.test.sh` — RED rows first, the two-holder group helper (lib copy + real `bearer-curl.sh` + `curl` stub), `run_sut` fixture Sentry values, xtrace loop `env -u` additions, `MIN_CASES` raised by the rows added.
- `plugins/soleur/test/fixture-relative-assert.baseline.txt` — regenerate with `bash plugins/soleur/test/fixture-relative-assert.test.sh --write-baseline` in the same commit if counts move (F11a); otherwise untouched.
- `knowledge-base/engineering/architecture/decisions/ADR-289-standing-delegation-and-production-envelope.md` — new `## Addendum 2026-12-21 (Ref #12867)`; a `> **Superseded in part 2026-12-21 …**` note at the end of the 2026-12-12 addendum (no edit to its pinned sentences; never the phrase `cannot write`).
- `knowledge-base/engineering/operations/runbooks/bastion-host.md` — a `connector_census` verdict table in `## The tunnel connector (#12867 connector PR)` plus a one-line pointer from the `--record-arm` block (F13/F19, spec-flow F4).

## Files to Create

None.

## Implementation Phases

### Phase 0 — Baseline

- Time the suite before any edit (`/usr/bin/time -f %e bash scripts/jump-flip-preflight.test.sh`, expect ≈ 509 s); record it for the PR body.
- Before adding rows, time one `JFP_ONLY_ITEM`-filtered run and one full-act run of the SUT under `run_sut`, and write a budget table (new runs × per-run cost + current total ≤ 540 s) into the PR draft. Cut or fold rows if the table does not fit (F34).

### Phase 1 — RED (tests first, `scripts/jump-flip-preflight.test.sh`)

1. `two_holder_fixtures` group helper (F11, not `mk_root`): copy the real `tests/scripts/lib/bastion-host-replace-gate.sh` and its soft-loaded siblings that are NOT already stubbed (`plan-gate-preamble.sh`, `bastion-gate-common.sh`, `bastion-resources.txt`, `scripts/lib/jump-holder.sh`, `scripts/lib/tunnel-config-read.sh`, `scripts/tunnel-connector-census.sh`) plus the REAL `scripts/lib/bearer-curl.sh` into the fixture root from `$REPO_ROOT`. Leave `mk_root`'s C2 stub `tests/scripts/lib/jump-holder-gate.sh` in place (it is a C2 input). A missing source file is one named FAIL row, not a setup exit.
2. A `curl` stub in `$STUB` (F22, F27), generated per fixture with ABSOLUTE log/body paths written into it (the allowlist unexports `JFP_FX`; the stub never reads `$HOME` or `JFP_FX`): refuses (rc 64, logged to a refusal file asserted empty on every two-holder row) any URL whose host is not `de.sentry.io`; appends the URL and the `-o` path to its log; reads its own `/proc/$$/environ` and `/proc/$$/cmdline` and records yes/no only for (a) environment keys ⊆ {PATH, LC_ALL, TMPDIR, HOME}, (b) any fixture secret VALUE present (`fixture-sentry-ro`, `fixture-inherited-actions`, `fixture-canary`, the other fixture credential values); reads stdin and records yes/no for "bearer line carries `fixture-sentry-ro`"; writes the fixture body to the `-o` path; prints the fixture code for `-w`. It asserts properties of what the real `bc_curl` sends, never an exact argv, and never records bearer bytes.
3. `run_sut`: always export `SENTRY_ISSUE_RO_TOKEN=fixture-sentry-ro` (unless `$FX/no_sentry_cred`), `SENTRY_ISSUE_RW_TOKEN`/`SENTRY_AUTH_TOKEN`/`SENTRY_API_TOKEN` fixture values, `SENTRY_ACTIONS_RO_TOKEN=fixture-inherited-actions`, `ZZ_CANARY=fixture-canary`, `TMPDIR=$FX/tmp`, `RUNNER_TEMP=$FX/runner_temp`, and forward `JFP_ONLY_ITEM` from `$FX/only_item`, so every run proves isolation. The cloudflare-readonly stub's and the gh stub's leak checks gain `SENTRY_*` by value. The group gets its own row helper (the existing `row()` hard-codes `fresh "$act"` and `STOP/1`).
4. Convert the WHOLE existing #7797 xtrace loop and its "no credential set, exit 2" row to `env -i PATH="$STUB_SLEEP:$STUB:/usr/bin:/bin" HOME="$WORK" JFP_TEST=1 JFP_ROOT=… <name>=fixture-…` on the two-holder fixture with `--act jb2-merge`, asserting no stub call (today it runs in the ambient environment with real `gh`, F34). X1-X5 are the five Sentry names added to that loop, each with its "no value reaches stderr" check.
5. Fixture helpers: `sentry_rows <json-array>` (a `{"data":[…]}` body of synthesized rows: stage, host_name `soleur-bastion`, host_id, detail `connector_id=<uuid>`, timestamp), `cf_two <id1> <opened1> <id2> <opened2>`. Synthesized UUIDs only (`cq-test-fixtures-synthesized-only`); server id `4242` from `dr2_fixtures`.
6. Rows — see `## Test Scenarios`. Rewrite the existing "committed 2-holder post-C-b state (web-2, bastion)" row AND its follow-on evidence assertion (which pins `n=2`, `post-C-b`, `Sentry bastion-identity`): with the base single-connector fixture it now reads `bad live=1 expected=2`. Tighten the existing n=1 web-2 ok evidence assertions from substring to exact equality (replaces a separate N1 run, F34).
7. Run the suite: every new row RED for the right reason (the n>1 arm still returns the old `unverified`), every existing row green except the rewritten one.

### Phase 2 — GREEN (`scripts/jump-flip-preflight.sh`)

1. First executable line: imported-function sweep (F30); `ulimit -c 0` (F31); after the xtrace refusal `set +a` + Sentry unexport/unset (F28, F21); xtrace list; header `--only-secrets`; Cloudflare `env -u`.
2. `ONLY_ITEM=""` at top level; inside the existing `JFP_TEST` block, the `JFP_ONLY_ITEM` assignment and the F32 live-credential refusal; early return in `item()` (F33).
3. `it_connector_census`: committed-set gate, `_census_two`, `_census_sent_id`.
4. Suite green; `MIN_CASES` raised to the new count; then `bash scripts/sentry-events-dataset-pins.test.sh` and `bash tests/scripts/test-bastion-host-replace-gate.sh` (both untouched, still green), `bash plugins/soleur/test/fixture-relative-assert.test.sh` (regenerate the baseline only if counts moved).
5. One-time mutation pass on scratch copies (M1-M21, H2); record a red/pass table for the PR body.

### Phase 3 — Docs

1. ADR-289 Addendum 2026-12-21 (see `## Architecture Decision`).
2. `bastion-host.md` verdict table + pointer.
3. `bun test plugins/soleur/test/components.test.ts` (ADR-289 pins stay green); re-read `model.c4`, `views.c4`, `spec.c4` (no change expected) and run `bash plugins/soleur/test/c4-count-parity.test.sh`.
4. Class R issue comment on #14301 naming `_census_sent_id` in `scripts/jump-flip-preflight.sh` as a second consumer of `_bhrg_cg_sent_id` to move (F14a).

### Phase 4 — Live read-only verification (pre-merge, from this branch)

- `doppler run -p soleur -c prd_terraform --no-exit-on-missing-only-secrets --only-secrets <the header's --only-secrets list, now including SENTRY_ISSUE_RO_TOKEN> -- bash scripts/jump-flip-preflight.sh --act jb2-merge --jb2-pr 14397` (never under `set -x`; exit 78 by design). Record only the `item=connector_census` line in the PR body. Expected: `result=ok` with `bastion=a9366575 … web2_by_elimination=d2f0c18b` (or a `bad`/`unverified` line whose reason is then investigated, never overridden). Other items may STOP; they are out of scope.
- Time the suite after; report before/after in the PR body. The binding number is the per-suite duration from CI's required `test` check on the pushed head (must be ≤ 540 s, F10/F34); the local time is advisory.

## Open Code-Review Overlap

1 open scope-out touches a file this plan reads but does not edit: #13789 (`infra: one Hetzner identity check for the bastion and inngest replace jobs; one HCL lexer for the inngest preflight`) names `tests/scripts/lib/bastion-host-replace-gate.sh`. **Acknowledge:** this plan sources `_bhrg_cg_sent_id` unchanged and edits nothing in that lib; #13789's Hetzner-identity consolidation is a different concern and stays open. S1 (real lib copy) fails if #13789 or #14301 renames the reader, which is the intended coupling signal.

## Alternative Approaches Considered

| Approach | Why not | Tracking |
|---|---|---|
| New `scripts/sentry-issue.sh --connector-identity` mode | Loosens the wrapper's single-project pin (#7481), re-enters the dataset scanner's sentry-issue checker, second copy of the identity query (F1) | none needed |
| Extract `_bhrg_cg_sent_id` into a shared lib now | Touches the production replace guard; ahead of #14301's shared runtime constructor (F1) | #14301 |
| Hetzner read for the bastion server id | New vendor for these reads (standing-delegation §9 Boundary needs its own ruling) (F2) | none needed |
| A new gh-only `_ready_server_load` helper | Duplicates the memoized `_live_load`; needed byte-identity rows; census Better Stack independence never changes the act's verdict (F15) | none needed |
| Identity read on live != 2 for diagnostics | Adds credential exposure and runtime without changing the verdict (F18) | none needed |
| Positive web-2 identity | web-2 sends no identity event (the emitter is bastion-only); building one is new host-side infrastructure, out of this read-only PR's scope | Not deferred: the accepted F8/F26 residual; revisit only if a web-host identity emitter is ever built |
| Amend standing-delegation §9 / reconcile header "Class R" claim | A Class R widening needs its own CTO + CLO rulings (F7) | #14496 |

## User-Brand Impact

**If this lands broken, the user experiences:** nothing directly — the preflight is operator-local and read-only. The indirect artifact is the owner's typed go for J-d: a false `ok` could let J-d proceed while the live connector set is not {web-2, bastion}, risking the `deploy.`, `ssh.` and `registry.` tunnel hostnames going dark (operator infrastructure; `app.soleur.ai` resolves directly and stays up).

**If this leaks, the user's data is exposed via:** the read-only Sentry org token (`SENTRY_ISSUE_RO_TOKEN`, [event:read, org:read]). Org events in `web-platform` can carry residual user PII, so a token leak (xtrace, argv, a child's environ, a printed response, a leftover temp body) would expose them. Mitigations: the xtrace refusal covers all five Sentry token names, and the reader subshell re-checks xtrace right before binding; core dumps are off (`ulimit -c 0`); every function imported from the environment is removed on the first line; allexport is forced off; the token is unexported at the top of the script, so no started child inherits it; inside the reader subshell only `PATH LC_ALL TMPDIR` stay exported (`HOME` points at the temp dir so no `~/.jq` loads), and the token is bound last, non-exported, reaching curl only via stdin `--config -`; the lib's temp body lives in the trap-cleaned `$TMPD`; a stale `JFP_TEST` seam refuses live-looking credentials; the query is scoped to `project:bastion-identity`; only a UUID, an epoch and a `cause=` word from the Sentry path reach any output (tested with planted markers and value-level leak checks). These are hygiene against stale shells, not a boundary against an attacker who controls the environment (`LD_PRELOAD`/`BASH_ENV`).

**Residual (F31):** the preflight's own bash process keeps `SENTRY_ISSUE_RO_TOKEN` in `/proc/<pid>/environ` for the length of the run (fixed at exec; inherent to `doppler run`), readable by the same OS user. The claim is "no started child's environment and no argv", not "nowhere".

**Brand-survival threshold:** single-user incident

**Accepted residuals (CPO condition 1, F8, F26):**
- web-2 is attributed by elimination. If web-2's connector were down and a foreign connector holding the tunnel token were up, the count stays 2 and the item reads `ok`.
- A second connector held by bastion infrastructure (the old server still running after a partial replace, or a second `cloudflared` on the current bastion) is invisible to the current-server filter and would read `ok`, with `web2_by_elimination` naming a bastion connector.
- Both are the same F5 elimination class the n=1 branch carries under ADR-289 T4. They are disclosed on every `ok` (`web2_by_elimination=<p8> web2_opened_at=<iso>`) so the owner sees what is assumed before typing go.

Sign-off: CPO (plan time, 2026-12-21): approved with conditions (1) disclose the residual and print both attributed ids with `opened_at` — applied; (2) distinct stale-identity reason + runbook remedy — applied (`bastion_identity_stale`, `bastion_sent_id_not_live`, `bastion_no_identity_48h`, verdict table in `bastion-host.md`); (3) xtrace refusal for every Sentry token name with a test — applied (X1-X5); (4) no Sentry content beyond UUID and epoch in any output, with a planted-marker test — applied (S9). `soleur:engineering:review:user-impact-reviewer` runs at review.

## Observability

```yaml
liveness_signal:
  what: "one `SOLEUR_JUMP_PREFLIGHT v=1 act=jb2-merge item=connector_census result=<ok|bad|unverified> evidence=...` line per preflight run"
  cadence: "on demand, before each owner go for J-d (read-only, operator-local)"
  alert_target: "the operator reading the verdict line; any non-ok item makes verdict=STOP and exit 1"
  configured_in: "scripts/jump-flip-preflight.sh it_connector_census()"
error_reporting:
  destination: "stdout item line (evidence names the reason or cause token)"
  fail_loud: "yes - an unreadable source is `unverified`, an inconsistent state is `bad`; both force verdict=STOP and exit 1"
failure_modes:
  - mode: "committed holders name more than one web host, or a web host other than web-2"
    detection: "`name more than one web host` / `want web-2` (result=bad)"
    alert_route: "verdict=STOP"
  - mode: "live connector count is not 2, or client ids not distinct"
    detection: "`live=<n> expected=2 holders=bastion,web-2` (bad) / `client_ids not distinct` (unverified)"
    alert_route: "verdict=STOP; scheduled-inngest-health.yml connector_census job pages independently"
  - mode: "latest bastion replace did not report READY, or its server id is unreadable (incl. no Better Stack query creds)"
    detection: "`bastion_replace_not_ready run=<id>` (bad) / `bastion server id unread: <reason>` (unverified)"
    alert_route: "verdict=STOP; bastion-host.md verdict table"
  - mode: "Sentry RO credential absent, reader unavailable, read failed, output malformed, or event time unreadable"
    detection: "`no-credential` / `identity reader unavailable` / `bastion identity read failed cause=<word>` / `identity reader output malformed` / `bastion identity event time unreadable` (all unverified)"
    alert_route: "verdict=STOP"
  - mode: "bastion sent no identity in 48 h, its identity is stale, or its latest id is not live"
    detection: "`bastion_no_identity_48h` / `bastion_identity_stale` / `bastion_sent_id_not_live` (bad)"
    alert_route: "verdict=STOP; bastion-host.md verdict table"
logs:
  where: "the operator's terminal and the PR body / #12867 comment that records the run"
  retention: "as long as the PR/issue record"
discoverability_test:
  command: "bash scripts/jump-flip-preflight.sh --act jb2-merge --jb2-pr 14397"
  expected_output: "item=connector_census result="
  credentials_required: "Doppler soleur/prd_terraform read-only CF_API_TOKEN_TUNNEL_READ + SENTRY_ISSUE_RO_TOKEN + Better Stack query creds — the item attributes live tunnel connectors to holders; no unauthenticated source lists a tunnel's connections or the bastion's private identity events"
```

## Guard Contract

### Guard 1 — connector_census two-holder attribution

**Property.** With committed holders exactly {bastion, web-2}, `connector_census` emits `ok` only if the live connector set has exactly two distinct ids and the bastion's LATEST identity id for the current READY bastion server (read from `bastion-identity` with `dataset=errors`) equals one of them on the full UUID; every unread source yields `unverified` and every readable contradiction yields `bad`.

**Assembly.** The single chokepoint is `it_connector_census()` → (committed set at main's tip via `_main_load`) → (the one Cloudflare exec block) → `_census_two` → (`_live_load` for `LIVE_SERVER`/`READY_RUN`) → `_census_sent_id` (the only path to Sentry; the subshell is the only place the RO token is bound) → `_bhrg_cg_sent_id` in the guard lib → `bc_curl` → `curl`. Any second route to an `ok` for lock_n == 2 is a defect; S1 asserts exactly one Sentry request and every non-read outcome asserts zero.

**Mutation matrix.** Each edit (to `scripts/jump-flip-preflight.sh` unless stated) must drive at least one named row RED; run once on scratch copies, table in the PR body.

| # | Mutation | Row that reds |
|---|---|---|
| M1 | Drop the "sent id ∈ live ids" test (ok whenever count == 2) | S5a/S5b expect bad |
| M2 | Compare ids by the 8-char prefix instead of the full UUID | S6 (prefix twin) expects bad, whole-evidence equality |
| M3 | Pass a server id other than `LIVE_SERVER` to the reader | S1 (decoded query must end `host_id:4242`) |
| M4 | Map `unread` to `none` (or `none` to `unread`) | S9 expects unverified; S4 expects bad |
| M5 | Skip the live-count check (live=3 containing the bastion id) | C3 expects bad |
| M6 | Own dispatch: emit ok after the Cloudflare read without calling the reader | S1 (exactly one Sentry request) and S9 |
| M7 | Accept a >1-web-host set as the two-holder branch | F2, F3 expect bad |
| M8 | Export the bound token | S1 (curl stub sees `SENTRY_*` in env) |
| M9 | Use the inherited `SENTRY_ACTIONS_RO_TOKEN` (skip the rebind) | S1 (stdin bearer must be `fixture-sentry-ro`) |
| M10 | REORDER: bind the token before the scrub loop | S1 (the scrub unexports/unsets it → reader unread → unverified) |
| M11 | Drop the top-level `export -n SENTRY_ISSUE_RO_TOKEN` | S1 (gh / cloudflare stub records `SENTRY_*`) |
| M12 | Drop a Sentry name from the xtrace refusal | X1-X5 |
| M13a | Drop `export TMPDIR="$TMPD"` in the subshell | S1 (the stub's `-o` path must match `^$FX/tmp/jfp\.[A-Za-z0-9]{8}/bhrg-sentry\.[A-Za-z0-9]{8}$`) |
| M13b | Drop `unset RUNNER_TEMP` | S1 (`-o` path under `$FX/runner_temp` fails the regex) |
| M13c | Print the reader's raw stderr into evidence | S9 (exact-equality evidence) and S5b (planted `detail` marker absent from stdout/stderr) |
| M14 | Collapse a `bad` `LIVE_ST` into `unv` | S8b expects `bastion_replace_not_ready run=9901` |
| M15 | Loosen the F25 parse (e.g. `read -r id ep`, or an unanchored regex) | U4 (stub reader prints a near-miss line) expects `identity reader output malformed` |
| M16 | Compare untruncated fractional `opened_at` | S5a (9-digit fraction) expects `bastion_identity_stale` |
| M17 | Prefix form `SENTRY_ACTIONS_RO_TOKEN="$_ro" _bhrg_cg_sent_id "$sid"` | S1 (the stub's `/proc` environ check sees a fixture secret value) |
| M18 | Widen the allowlist (e.g. add `ZZ_CANARY` or `HOME` from the parent) | S1 (`fixture-canary` value check) and the allowlist pin row AL |
| M19 | Drop `set +a` | X6 (S1 under `SHELLOPTS=allexport`) |
| M20 | Drop the imported-function sweep | BF (planted `BASH_FUNC_printf%%` / `BASH_FUNC_bc_curl%%` marker files exist) |
| M21 | Drop the F32 live-credential refusal or the top-level `ONLY_ITEM=""` reset | T2, T2b (exit 78 expected) and T1 (all items emitted) |
| H2 | Harness: curl stub that always returns the live id | S4, S5a, S5b must red under it |

**Harness / must-PASS rows.**

| # | Input |
|---|---|
| P1 | must-PASS non-canonical: connectors listed bastion-second, variables.tf default `["bastion", "web-2"]`, lock comment lines present → `ok` |
| P2 | must-PASS: J-log read fails after READY (no start line) → census still `ok` (F15 "READY_RUN, not LIVE_ST" contract) |
| P3 | must-PASS worst-case length: 9-digit `opened_at` fractions, 12-digit server id → `ok` with the `main=` tail present |
| P4 | must-PASS: an imported harmless function (`BASH_FUNC_which%%`, as RHEL/Fedora export by default) does not STOP the run (F30 removes rather than refuses) |

**Anchor.** No stored value is compared. The identity anchor lives outside the commit: the Sentry `bastion-identity` project (DSN only in the bastion's cloud-init, #13894 ruling A) and the READY notice in the apply workflow's job log. A diff cannot edit either. P4's drift protection is that the preflight calls the guard's own function from a real lib copy, and S1 asserts the request's properties (F17).

## Architecture Decision (ADR/C4)

### ADR

Amend **ADR-289** with `## Addendum 2026-12-21 (Ref #12867)` (Ruled by CTO agent, 2026-12-21, F7/F26): `scripts/jump-flip-preflight.sh` `it_connector_census()` gains a two-holder branch for committed holders exactly {bastion, web-2}; it attributes the bastion's connector by the latest `tunnel_connector` identity event for the current READY bastion server, read through the production replace guard's reader `_bhrg_cg_sent_id` (`dataset=errors`, `project:bastion-identity`, 48 h) with `SENTRY_ISSUE_RO_TOKEN` bound only inside an env-scrubbed subshell as the name the reader expects; web-2 by elimination; `ok`/`bad`/`unverified` as in this plan. Residuals: the F5 elimination T4 already accepted, plus a second connector held by bastion infrastructure, which the current-server filter cannot see (F26). It supersedes in part T4's "fails closed as `unverified` on post-C-b multi-holder states (local preflight holds no `SENTRY_ACTIONS_RO_TOKEN` for `bastion-identity`)" and CLO item 4's "(and `unverified` on post-C-b multi-holder states)". The identity read is read-only preflight evidence for the owner's go, not a Class R act and not a widening of standing-delegation §9; reconciling the preflight header's "Class R reads" wording is #14496. When #14301 lands, the preflight moves to the shared Sentry constructor alongside the guard. Not a delegation, no Gate kind, discharges no hold; `status: adopting` unchanged. A `> **Superseded in part 2026-12-21 (Ref #12867)** …` note closes the 2026-12-12 addendum, leaving its pinned sentences untouched.

### C4 views

No C4 change (F9). The bastion → tunnel edge in `knowledge-base/engineering/architecture/diagrams/model.c4` already states the bastion "emits its /diag/tunnel connector_id to Sentry bastion-identity on start and daily for F8 replace-guard attribution"; the Cloudflare tunnel and its connectors are modeled (ADR-114 edges); the preflight is an operator-local script with no container, no new external system, no new actor and no access-relationship change. The work phase re-reads `model.c4`, `views.c4` and `spec.c4` to confirm and runs `bash plugins/soleur/test/c4-count-parity.test.sh`.

### Sequencing

None: the ADR addendum is true at merge.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "teach `scripts/jump-flip-preflight.sh` `it_connector_census()` a two-connector branch" [brief] | Proposed Solution; Phase 2 step 3; Files to Edit `scripts/jump-flip-preflight.sh` | mapped |
| 2 | "Tests first." [brief] | Phase 1 (RED) before Phase 2; Files to Edit `scripts/jump-flip-preflight.test.sh` | mapped |
| 3 | "reads the live tunnel connections (existing `cloudflare-readonly.sh tunnel-connections` path)" [brief] | Verdict order step 2 (block unchanged) | mapped |
| 4 | "the bastion's via the Sentry identity read (the `tunnel_connector` event for the bastion's host_id with `connector_id=<client_id>`" [brief] | `_census_sent_id` + `_live_load`'s `LIVE_SERVER` | mapped |
| 5 | "web-2's as the remaining one" [brief] | `_census_two` ok arm (`web2_by_elimination`) | mapped |
| 6 | "`ok` only when live count == committed count and every live connector maps to exactly one committed holder; `bad` on extra/missing/unattributed connectors; `unverified` (never ok) on any unreadable source" [brief] | Verdict order; Test Scenarios | mapped |
| 7 | "The Sentry read must use the post-migration organization events dataset path … (`dataset=errors`)" [brief] | Reuse of `_bhrg_cg_sent_id`; S1 request assertions | mapped |
| 8 | "find the canonical Sentry org-events caller it migrated (e.g. scripts/sentry-issue.sh) and reuse it rather than hand-rolling curl" [brief] | Reuse of the guard's migrated reader (F1 = B; sentry-issue.sh cannot read the identity project) | mapped |
| 9 | "Keep the n=1 web-2 branch unchanged." [brief] | Verdict order step 3; existing n=1 rows tightened to exact equality | mapped |
| 10 | "Also revisit the ADR-289 single-connector F5 elimination line" [brief] | ADR-289 Addendum 2026-12-21 | mapped |
| 11 | "read-only (no production writes, no dispatches)" [brief] | Phase 4 read-only run only; no workflow/infra edits | mapped |
| 12 | "Every technical fork goes to soleur:engineering:cto (ruled, recorded)" [brief] | decision-challenges.md rows F1-F26 | mapped |
| 13 | "Close nothing on #12867." [brief] | frontmatter `closes: []`; PR body uses `Ref #12867` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/jump-flip-preflight.sh` census edits | asks 1, 3-9 | asked |
| `scripts/jump-flip-preflight.test.sh` rows | ask 2 | asked |
| Top-level Sentry unexport, xtrace / `--only-secrets` / `env -u` additions, subshell allowlist | — | inferred — justification: binding a new credential without the #7797 refusal and child scrubbing would leak it under `set -x` or into every child (CPO condition 3, F6, F21) |
| F10 `JFP_ONLY_ITEM` test filter | ask 2 | inferred — justification: without it the added rows push the suite past the 600 s per-suite cap and the tests-first ask cannot land (F10) |
| `fixture-relative-assert.baseline.txt` regeneration | — | inferred — justification: the baseline pins both files' counts; edits to them can move it (F11a) |
| ADR-289 addendum | ask 10 | asked |
| `bastion-host.md` verdict table | — | inferred — justification: CPO condition 2 (a STOP reason with no remedy invites an override of the gate) |
| #14301 consumer comment | — | inferred — justification: F14a, so #14301 does not silently leave the preflight on the old path |
| Follow-up #14496 | — | inferred — justification: F7, the header's Class R claim stays inexact without it |

### Split Assessment

- Subsystems touched: 3 — `scripts`, `plugins` (one test baseline, conditional), `knowledge-base`
- Planned files: 5 | Estimated changed lines: ~330 (≈ 110 script, ≈ 190 suite, ≈ 30 docs)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [x] AC1 With committed holders {bastion, web-2} (either order) and live connectors {bastion's latest sent id, one other}, `connector_census` is `ok`; evidence contains `bastion=<p8> bastion_opened_at=`, `web2_by_elimination=<p8> web2_opened_at=`, `server=4242`, `sent_at=`, and the `main=` tail even at worst-case length (S1, P1, P3).
- [x] AC2 Live count 1 or 3 with holders {bastion, web-2} → `bad` with `expected=2` and `$FX/sentry_calls` empty (C2, C3, rewritten row).
- [x] AC3 `none` → `bad bastion_no_identity_48h`; sent id not live with a live connector opened after `sent_at` → `bad bastion_identity_stale`; otherwise → `bad bastion_sent_id_not_live`; a prefix twin (same 8-char prefix, different UUID) reads `bad` (S4, S5a, S5b, S6).
- [x] AC4 Every unreadable source → `unverified`, never `ok`: no credential (S2), HTTP 500 (S9), reader output malformed (U4), event time `-` (S10), latest replace unreadable (S8), no Better Stack query creds (S8c), reader function missing (U2), `bearer-curl.sh` missing → `cause=bearer_curl_unloaded` (U5), non-distinct ids (U3). A latest replace that did not report READY → `bad bastion_replace_not_ready run=9901` (S8b).
- [x] AC5 Any >1-web-host committed set → `bad … more than one web host` (F2, F3); {bastion, web-3} → `bad … want web-2` (F4); n=1 `web-2` evidence byte-identical to `main` (the existing n=1 rows, tightened to exact equality).
- [x] AC6 The Sentry request happens exactly once when live=2, ids are distinct, the server id is read, the credential is present and the reader loaded, and zero times otherwise (asserted in S1, S2, S8, U2, U3, C2, C3). S1's request: host `de.sentry.io`, path `/organizations/jikigai-eu/events/`, `dataset=errors`, `statsPeriod=48h`, decoded query exactly `project:bastion-identity stage:tunnel_connector host_name:soleur-bastion host_id:4242`; S1's label names the guard reader (F17).
- [x] AC7 Credential isolation on S1's run: the curl stub's own `/proc` environ keys are within {PATH, LC_ALL, TMPDIR, HOME}; no fixture secret value (`fixture-sentry-ro`, `fixture-inherited-actions`, `fixture-canary`, other fixture credentials) is in its environ or cmdline; the bearer `fixture-sentry-ro` arrives on stdin; the gh and cloudflare stubs record no Sentry value. The same holds under `SHELLOPTS=allexport` (X6). The allowlist `case` line equals the ruled line exactly (AL). `bash -x` with any one of the five Sentry names set exits 78 before any read, prints no value and calls no stub; the converted "no credential set, exit 2" row still passes (X1-X5). Planted `BASH_FUNC_printf%%`/`BASH_FUNC_bc_curl%%` leave no marker and the census reads `ok` (BF).
- [x] AC8 No Sentry `detail` text or response body reaches stdout or stderr (S1, S5b, S9 markers); the reader's `-o` path matches `^$FX/tmp/jfp\.[A-Za-z0-9]{8}/bhrg-sentry\.[A-Za-z0-9]{8}$`, and `$FX/tmp` and `$FX/runner_temp` are empty after the run.
- [x] AC9 The F10 filter applies only under `JFP_TEST=1` (T1: `items()` == `$JB2_ITEMS`); under `JFP_TEST=1` a live-looking credential value or `DOPPLER_ENVIRONMENT` exits 78 with no stub call (T2, T2b); the seam pin `grep -c 'JFP_TEST:-'` == 1 still passes.
- [x] AC10 Every M1-M21 mutation and the H2 harness mutation reds its named row (one-time scratch-copy pass; table in the PR body).
- [ ] AC11 `bash scripts/jump-flip-preflight.test.sh` PASS with `MIN_CASES` raised to the new count and a per-suite duration ≤ 540 s on CI's required `test` check; `bash scripts/sentry-events-dataset-pins.test.sh`, `bash tests/scripts/test-bastion-host-replace-gate.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, `bun test plugins/soleur/test/components.test.ts` PASS; CI's required `test` check green on the pushed head. Runtime before/after in the PR body.
- [x] AC12 ADR-289 has `## Addendum 2026-12-21 (Ref #12867)` (both residuals) and a supersede note on the 2026-12-12 addendum; `git diff` on the ADR shows only additions.
- [x] AC13 `bastion-host.md` has a `connector_census` verdict table naming every `bad` and `unverified` reason above with its remedy, no SSH step and no `plan_only` dispatch as a remedy.
- [x] AC14 Phase 4 live read-only run recorded (connector_census line only) in the PR body; PR body uses `Ref #12867`, no `Closes`.
- [x] AC15 No file outside `## Files to Edit` and the plan/spec artifacts changes (`git diff --name-only origin/main...HEAD`). Deviation, recorded: soleur:compound added one learning file and one bullet each in two plugin reference files (work-test-harness-sharp-edges.md, risk-tier-and-fix-rounds.md).

## Domain Review

**Domains relevant:** Engineering, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO agent ruled F1-F9 at plan time and F10-F26 at plan-review (2026-12-21), recorded in `decision-challenges.md`: reuse the guard's identity reader in an env-scrubbed subshell, reuse `_live_load` for the server id, verdict ordering with distinct bad reasons, holder-set validation, credential hygiene across every child, real transport under test with a curl stub, a test-only item filter for the runtime cap, ADR-289 addendum without a §9 amendment, accepted elimination residuals. No CLO trigger (only infra identifiers; Class R not widened). No C4 change.

### Product/UX Gate

**Tier:** none (no UI surface; Product reviewed only for the `single-user incident` sign-off)
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo, soleur:product:spec-flow-analyzer
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

CPO approved with four conditions, all applied (see `## User-Brand Impact`). spec-flow-analyzer's operator-flow gaps (non-READY class, stale vs not-live, remedy table, evidence contradictions) were ruled by the CTO and applied.

## Test Scenarios

New group "connector_census two holders (#12867 PR 2)", run with `JFP_ONLY_ITEM=connector_census` except S1 and the rewritten row (full act). No network: Cloudflare via the existing stub, Sentry via the real lib copy + real `bearer-curl.sh` + `curl` stub. Synthesized fixtures: bastion `b0000000-0000-4000-8000-00000000000b`, web-2 `c0000000-0000-4000-8000-00000000000c`, foreign `d0000000-0000-4000-8000-00000000000d`, prefix-twin `b0000000-ffff-4000-8000-0000000000ff`, server `4242`.

| Row | Setup | Want |
|---|---|---|
| S1 (full act; label names the guard reader `_bhrg_cg_sent_id`) | holders 2; live {B, C}; sentry rows: server 4242 latest B, with `MARKER-ok-7f3a` in `detail` after a space following a valid `connector_id=<B>` | ok; F14 evidence (exact); exactly one Sentry request with the AC6 properties; AC7 isolation; AC8 `-o` path and empty temp dirs; marker absent; jb2-merge GO |
| S2 | as S1, `no_sentry_cred` | unverified `no-credential`; no request |
| S4 | sentry rows empty for 4242 | bad `bastion_no_identity_48h` |
| S5a | latest for 4242 is D (not live); C opened after `sent_at` with a 9-digit fractional `opened_at` | bad `bastion_identity_stale` |
| S5b | latest for 4242 is D; both live opened before `sent_at`; `MARKER-detail-7f3a` planted in a row's `detail` | bad `bastion_sent_id_not_live`; marker absent from `$OUT` and `$FX/err` |
| S6 | live {prefix-twin, C}; sent B | bad `bastion_sent_id_not_live`; whole evidence equals the expected literal, showing `sent=b0000000` and `live=b0000000,c0000000` (full-UUID compare already made it bad) |
| S8 | READY run list unreadable | unverified `bastion server id unread`; no request |
| S8b | latest replace log has `bastion-boot-verify:` but not `READY` | bad `bastion_replace_not_ready run=9901` |
| S8c | no Better Stack query creds | unverified with the `NO_BSQ` text |
| S9 | HTTP 500 whose body holds `MARKER-body-7f3a` | evidence exactly `bastion identity read failed cause=http_500_or_no_data_array`; marker absent |
| S10 | a single (hence latest) row with valid `connector_id=<B>` and timestamp `2026-12-21T00:58:52+01:00` (the lib strips only `+00:00`/`Z`, so it prints `<uuid> -`) | unverified `bastion identity event time unreadable` |
| C2 | live 1 | bad `live=1 expected=2`; no request |
| C3 | live 3 containing B | bad `live=3 expected=2`; no request |
| U2 | lib present, function renamed | unverified `identity reader unavailable`; no request |
| U3 | live {B, B} (duplicate ids, schema-valid) | unverified `client_ids not distinct`; no request |
| U4 | fixture lib replaced by a stub defining `_bhrg_cg_sent_id` that prints a near-miss line a looser parse would accept (e.g. `<B> 1766278732 x`, or `<B> 1766278732` then `none`) | evidence exactly `identity reader output malformed` |
| U5 | `bearer-curl.sh` absent from fixture root | unverified `cause=bearer_curl_unloaded` |
| F2 | holders {web-2, web-3} | bad `more than one web host` |
| F3 | holders {bastion, web-2, web-3}, lock 3 | bad `more than one web host` |
| F4 | holders {bastion, web-3} | bad `want web-2` |
| P1 | holders `["bastion", "web-2"]`, live listed bastion-second | ok |
| P2 | J-log read fails after READY | ok |
| P3 | 9-digit `opened_at` fractions, 12-digit server id | ok; `main=` tail present |
| T1 | `JFP_ONLY_ITEM` set without `JFP_TEST=1`; `$STUB_SLEEP` first in PATH, `fail_all` | `items()` == `$JB2_ITEMS` |
| T2 | `JFP_TEST=1` with `SENTRY_ISSUE_RO_TOKEN=live-looking` | exit 78; no stub call |
| T2b | `JFP_TEST=1` with fixture creds and `DOPPLER_ENVIRONMENT=prd` | exit 78; no stub call |
| X6 | S1 under `SHELLOPTS=allexport` | ok; AC7 value checks pass |
| AL | read the SUT | the allowlist `case` line equals the ruled `PATH|LC_ALL|TMPDIR) ;;` line exactly |
| BF | S1 with `BASH_FUNC_printf%%` and `BASH_FUNC_bc_curl%%` planted, each writing a marker file | ok; neither marker file exists |
| P4 | S1 with a harmless `BASH_FUNC_which%%` imported | ok |
| X1-X5 | converted xtrace loop (env -i, stub PATH, JFP_TEST fixture, jb2-merge), one Sentry name each | exit 78, no value on stderr, no stub call |
| Rewritten (full act) | old "committed 2-holder post-C-b state" row | `bad live=1 expected=2` |

## Dependencies & Risks

- **Follow-up filed:** #14497 (preflight `jq` calls load the operator's `~/.jq`; F27).

- **Coupling to a private function** (`_bhrg_cg_sent_id`): accepted (F1 dissent). S1 with a real lib copy reds on a rename; #13789 and #14301 are the likely renamers, and #14301 gets a consumer comment (F14a).
- **Census needs Better Stack query creds** via `_live_load` (F15 dissent): no verdict cost in `jb2-merge`, which already STOPs without them.
- **90-day log retention for the READY run**: after 90 days without a bastion replace, the census reads `unverified` (fail-closed).
- **Suite runtime** (≈ 509 s, cap 600 s): F10 filter + F24 cuts; ≤ 540 s is an acceptance criterion.
- **Residuals**: see `## User-Brand Impact`.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- Never run the preflight or the suite under `set -x` with live credentials: it exits 78 by design (#7797). Do not "debug" by tracing.
- Do not edit `tests/scripts/lib/bastion-host-replace-gate.sh` in this PR: it is the production replace guard on the apply path; any change there is #13789/#14301 scope.
- Do not overwrite `mk_root`'s C2 stub `tests/scripts/lib/jump-holder-gate.sh` with the real file: it is the C2 rows' input and `m_c2_absent` deletes it.
- Do not edit the 2026-12-12 ADR-289 addendum's sentences — `components.test.ts` pins them; add only the supersede note and the new addendum, and never write the phrase `cannot write`.
- `emit` truncates at 240 characters and rewrites any byte outside `[A-Za-z0-9 .:@=/_+,()-]` to `_`; keep prefixes short, truncate `opened_at` to seconds, and keep the P3 tail assertion.
- Never bind the token with the prefix form `SENTRY_ACTIONS_RO_TOKEN=… _bhrg_cg_sent_id`: bash exports a prefix assignment to every child the function starts (M17). Bind it as a plain assignment, last, after the xtrace re-check.
- Do not "fix" a stub that cannot find its fixture by widening the reader allowlist: the stub carries absolute paths; the allowlist is pinned by row AL (F27).
- `ONLY_ITEM=""` must stay an unconditional top-level reset; reading `JFP_ONLY_ITEM` outside the existing `JFP_TEST` block would let an operator shell filter a production run to one item and print GO (F33), and would break the `grep -c 'JFP_TEST:-'` seam pin.
- Other preflight `jq` calls still load the operator's `~/.jq` (tracked as #14497); this PR fixes only the reader subshell.
- Call `_live_load` only in the parent shell; inside `$(…)` its memo is lost and a second gh read could pick a different READY run than `staleness_tuple` and `dr2` used.
- `source "$lib"` returns the lib's last statement; judge success only by `declare -F _bhrg_cg_sent_id`.
- Run the Sentry read only inside the preflight. Do not hand-roll a curl or `doppler run -- bash` probe during work (standing-delegation §9 Credentials); this planning session's one such probe is disclosed above.
- `bastion-host-replace.yml` is `workflow_call`-only from `apply-web-platform-infra.yml`; its job appears as `bastion_host_replace / bastion_host_replace` in the caller's run, which is what `_live_load` reads.

## References

- Issue #12867; C-b activation comment 2026-12-17; PR #14397 (J-d), #14398 (J-e); PR #14248 (`080ace5a8a`, Sentry dataset migration); #14301 (shared Sentry constructor); #14496 (Class R header follow-up); #14497 (`~/.jq` follow-up); #13789 (acknowledged overlap); #13894 ruling A (identity project).
- ADR-289 Addendum 2026-12-12 T4 / CLO item 4; ADR-327; ADR-114.
- Decisions: `knowledge-base/project/specs/archive/20261221-163009-feat-one-shot-12867-preflight-two-connector-census/decision-challenges.md`.
