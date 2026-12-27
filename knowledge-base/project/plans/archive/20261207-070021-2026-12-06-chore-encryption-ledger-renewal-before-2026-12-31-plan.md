---
title: "chore(encryption-posture): renew the two 2026-12-31 ledger exceptions, re-home the git-data key residual, and enforce the 90-day ceiling"
type: chore
date: 2026-12-06
slug: chore-encryption-ledger-renewal-before-2026-12-31
branch: feat-one-shot-encryption-ledger-renewal-2026-12
issue: 8620
closes: none
priority: p1
domain: engineering
brand_survival_threshold: aggregate pattern
lane: cross-domain
---

# chore(encryption-posture): renew the 2026-12-31 ledger exceptions and re-home the git-data key residual

## Enhancement Summary

**Deepened on:** 2026-12-06
**Sections enhanced:** 6 (Phase 1, Phase 2a/2d, Phase 3, Guard Contract, Consumer census, Acceptance Criteria)
**Agents used:** plan-review panel (DHH, Kieran, code-simplicity, CTO devex) before the deepen pass;
deepen pass: citation and negative-claim verifier (general-purpose), `soleur:engineering:review:test-design-reviewer`.
Halt gates 4.6, 4.7, 4.8, 4.10, 4.11, 4.12 pass; 4.5, 4.55, 4.9, 4.13 do not trigger.

### Key Improvements

1. Guard matrix rows now go RED for the reason they name: anchor-missing vs file-missing, a real
   outside-root file for the hermetic row, provider-managed rows for the "names the second row" case,
   a schema-valid connection builder, and `1 failing checks` on every row.
2. MB-11's span is re-scoped deliberately (it holds the unresolved FAIL today), TS-18's single FAIL
   is counted with `grep -c` and mutation-tested, and the cert-off duplicate gets its own cases.
3. Commit order puts the ledger fix first, with a split rule at 2026-12-17; `TZ=UTC` on the
   exact-90-day renewal.

### New Considerations Discovered

- Run 38140050880 (cited five times in the current ledger) now answers HTTP 404, like 40954446982.
- Run 34836141887 concluded `failure`; the new text names both 2026-09-14 runs without "born by".
- `scripts/lib/test-affected-paths.sh` has no dedicated test; the derive suites cover it.
- Every Article 30 amendment marker uses a colon after `(#N)`; the PA-36 marker now matches.

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

Two exceptions in `scripts/encryption-posture-ledger.json` expire on 2026-12-31:
`hcloud_volume.rehearsal` (tracked #6897) and `git_data.baked_credentials_on_host` (tracked #8620).
`scripts/lint-encryption-posture.py --repo-sweep` prints a `::warning::` from 2026-12-17
(`EXPIRY_WARN_DAYS = 14`) and FAILs from 2027-01-01. It runs through the `test` aggregator, so an
expiry turns every PR in the repo red.

This plan carries out the rulings already made on 2026-12-06. It does not reopen them:

- **CTO ruling q1-q3**, #8620 comment
  [7455177067](https://github.com/jikig-ai/soleur/issues/8620#issuecomment-7455177067).
- **Owner decision "Keep it, record it"** (permanent acceptance, which also records the CLO posture
  ruling), #8620 comment
  [7455216936](https://github.com/jikig-ai/soleur/issues/8620#issuecomment-7455216936).
- **Stronger design** (tang + clevis) is tracked in #13620 and is OUT of scope. So is narrowing the
  token's access (#6167).

The row `git_data.baked_credentials_on_host` mixes two risks. This plan splits them:

1. **The token-reaches-key residual moves to `hcloud_volume.git_data_luks`.** The baked Doppler token
   can fetch `GIT_DATA_LUKS_KEY`. That residual becomes a permanent `does_not_defend` entry with no
   expiry, recorded with the owner's acceptance. `disclosed_as` is corrected to the privacy-policy
   anchor.
2. **The plaintext row keeps an exception for the write-only credentials only**: the Better Stack
   ingest token and the Sentry DSN. The exception is renewed to 2027-03-06, and SUPERSEDED markers
   record what has changed since the row was written.
3. **`hcloud_volume.rehearsal` is renewed** with corrected text and a new `reevaluate_when`.

New CTO rulings made while planning (recorded in the decision-challenges file) add three things:

- a Layer A arm that fails closed when any `disclosed_as` anchor does not resolve;
- the 90-day `expires_on` ceiling that ADR-140 says Layer A enforces. Today it does not.
- a refresh of the stale host-birth text in `hcloud_volume.git_data_luks`.

The CTO also capped the rehearsal expiry at 2027-03-06, which is inside the owner's 2027-03-31 limit.

No infrastructure, workflow, credential or `docs/legal/*` file changes. There is no prod apply and
no workflow dispatch, and no secret is read. `doppler.json` is never opened.

## Research Reconciliation — Spec vs. Codebase

| Brief claim | Reality (verified 2026-12-06) | Plan response |
|---|---|---|
| Rows numbered 5, 8, 21 | 0-based indices in `stores[]`: 5 = `hcloud_volume.git_data_luks`, 8 = `hcloud_volume.rehearsal`, 21 = `git_data.baked_credentials_on_host` | Address rows by `store` name, never by index (the #8626 rebase can shift indices) |
| "the repo's existing Superseded-marker convention for ledger cells — find it in the ledger and lint" | The current ledger and the lint have NO `Superseded` token. The convention lives in ledger history (#8514 / 7f7d9c3d9b, f1e4cf2cb1): an inline `SUPERSEDED YYYY-MM-DD (#N): <what the earlier text said and why it no longer holds>`, plus, for a trigger that fired: "The superseded trigger, kept because a reader of the old text needs to know it lapsed rather than was forgotten: '<old text>'". The KB uses `**[Superseded YYYY-MM-DD (#N), as to "<quote>": …]**` (article-30-register, runbooks). The lint parses no marker. | Use the ledger-history form, placed in the cell it supersedes (learning 2026-11-18: a note on top does not reach the cell a reader acts on). The lint is not taught to parse markers. |
| Run 40954446982 = 2026-10-29 rebuild | `gh api .../actions/runs/40954446982` now answers **HTTP 404**. The run is documented on #11194 comment [6508446609](https://github.com/jikig-ai/soleur/issues/11194#issuecomment-6508446609): real `git-data-host-replace`, `plan_only=false`, success 21:03Z-21:07Z, empty-id boot reached boot-complete | Cite the run with "documented on #11194 comment 6508446609; run record now answers HTTP 404" |
| Run 41180737686 = 2026-10-31 rebuild | Verified: `Apply web-platform infra`, dispatch, success 2026-10-31T07:28Z, job `git_data_host_replace` success. The runbook `git-data-luks-cutover-5274.md` § "Rehearsal 2 record" says "LUKS volume preserved" | Cite as-is |
| No later rebuild | Run 41883725355 (2026-11-04) ran `git_data_host_replace` with **apply skipped** (plan only). No other November dispatch ran a non-skipped git-data replace/create job (checked all 31 dispatches 2026-11-01..12-06) | Record 41883725355 as plan-only on row 5 (CTO Q4) |
| 2026-11-05 cutover | `git-data-cutover.yml` runs 42040718425 ("git-data redeploy", 13:59Z) and 42042079868 ("git-data flip", 14:08Z), both success. The privacy policy says "since November 5, 2026" | Cite the flip run 42042079868 |
| Privacy policy claims LUKS for the repository store since 2026-12-02 | Verified: `docs/legal/privacy-policy.md` "Encrypted workspace storage" bullet (one occurrence), introduced by d5703982b5 (#13348, 2026-12-02). It also says "the passphrase is reachable through a credential held on the server that uses it" | `disclosed_as` = `docs/legal/privacy-policy.md:Encrypted workspace storage` (same string as `hcloud_volume.workspaces_luks`) |
| "extend to 2027-03-31" (rehearsal) | ADR-140 (`expires_on (≤90 days from acceptance), enforced by Layer A`) and the schema's `exception` description both cap at 90 days. 2027-03-31 is 115 days out. The lint enforces no ceiling. | CTO Q1: 2027-03-06, inside the owner's outer limit. Recorded as a decision challenge for owner visibility. |
| luks-row `disclosed_as` gets verified | `check_at_rest` returns before any `disclosed_as` check for `luks` and `provider-managed` rows, and `check_connection` resolves `disclosed_as` only when `cert_verification` is off. The new citation, and the existing `workspaces_luks` and `Encryption in transit` citations, are verified by no gate. | CTO Q3: add the resolution arm for every row (Guard 1) |

## Research Insights

**Premise validation (Phase 0.6).**

- **Issues and PRs.** #8620, #6897, #13620, #11433 and #6167 are OPEN. #11194 is CLOSED (its record
  is used as evidence only). #8626 is an OPEN draft, last updated 2026-11-07.
- **Collision pre-check.**
  - #8626 (known, flagged by the brief) edits the ledger around host rows. It is a possible rebase
    conflict only.
  - #13428 (draft, `feat-one-shot-12867-host-edit-pr-b`, active today) edits
    `bastion.baked_credentials_on_host` `evidence`/`live_verification` and adds two connections. Its
    hunk starts about 3 lines after row 21's `exception` block, so a textual conflict is possible.
    Whichever PR merges second rebases. Neither PR's rows overlap.
  - Foreign `test-all.sh` processes belong to that #13428 worktree. They are not duplicates.
- **Cited files and symbols exist on this branch:**
  - `apps/web-platform/infra/git-data-luks-reopen.sh` fetches the key with
    `doppler run --only-secrets GIT_DATA_LUKS_KEY --no-fallback`.
  - ADR-198 has "Addendum — 2026-09-18 (#8210): leg (2) is accepted BY DESIGN for the boot reopen".
  - `cloud-init-git-data.yml` bakes `/etc/default/git-data-betterstack`, `/etc/default/git-data-doppler`
    and `sentry_dsn` (in the 0755 `git-data-emit`).
- **Baseline.**
  - `python3 scripts/lint-encryption-posture.py --repo-sweep` → `24 stores, 16 connections, 0 unledgered, 0 failing checks -> PASS`.
  - With `--today 2026-12-20` it prints two `::warning::` lines (rehearsal and baked_credentials, 11 days).
  - With `--today 2027-01-01` it reports 2 failing checks.
  - `bash scripts/lint-encryption-posture.test.sh` → `PASS=139 FAIL=0 TOTAL=139` (35 s wall).

**Property List (Phase 0.6b).**

- P1: on 2027-01-01 the sweep passes with no exception expired (no repo-wide merge freeze).
- P2: the token-reaches-key residual is recorded in the LUKS volume row's `does_not_defend`, the
  cell where the ledger's LUKS rows record their residuals (none of the sibling LUKS rows names this
  baked-token class today; `hcloud_volume.workspaces_luks` has the same gap, CLO note below). It has
  no expiry and carries the owner's dated acceptance.
- P3: `git_data.baked_credentials_on_host`'s exception covers only the write-only credentials, and
  its text no longer contradicts the current host and cutover facts.
- P4: `hcloud_volume.rehearsal`'s text matches reality: no prod plaintext store, cutover limb fired.
  Its `reevaluate_when` points at #11433 and at non-synthetic data.
- P5: each public-claim citation in the ledger is checked against the published text by a gate
  (CTO Q3).
- P6: no exception can be renewed past 90 days without the gate noticing, as ADR-140 already claims
  (CTO Q3/Q5).

**Cut List (Phase 0.6b).**

- New ledger field for owner acceptance (`accepted_by` or similar) → P2 → already covered by prose in
  `does_not_defend`. The schema's `exception` description records that `accepted_by` was DELETED per
  R3, and the schema has `additionalProperties: false`. Cut.
- Lint parsing of SUPERSEDED markers → no property needs it (markers are for human readers). Cut.
- An exception on `hcloud_volume.git_data_luks` → forbidden by the ruling ("No expiring exception on
  row 5"), and the schema only allows `exception` with `plaintext-exception`/`cert_verification: off`
  by convention. Cut.
- ADR-140 amendment or ADR-198 addendum → CTO Q5: not needed once the ceiling check lands. ADR-198
  line 18/483 already records leg (2) as accepted by design. Cut.

**Consumer census (brief constraint: "check any other consumer that parses these rows").**

| Consumer | What it reads | Effect of this change |
|---|---|---|
| `scripts/lint-encryption-posture.py` (+ `.test.sh`) | whole ledger + schema | The subject of this PR |
| `scripts/lint-encryption-posture.test.sh` WC-30 | real ledger, `--today "$TODAY"` (2026-07-24) | Breaks under the ceiling arm (real expiries are more than 90 days after 2026-07-24). Fix in Phase 3. |
| `apps/web-platform/test/seo-config-rules.test.ts` (2 sites) | `connections[]` only | No `connections[]` edit. Unaffected. |
| `scripts/followthroughs/registry-luks-live-8386.sh` | `hcloud_volume.registry` `live_verification` | Untouched row. Unaffected. |
| `scripts/lib/inngest-probe-row.test.sh` | allowlist entry "prose in a ledger entry" | Census of a marker string. Do not add the Inngest probe marker to new prose. |
| `scripts/lint-betterstack-emitter-read.sh` (selects on the ledger path) | `git ls-files` census for `betterstack-query.sh` invocation shapes / `SELECT` / transport seams | Do not write those tokens into new ledger prose. |
| `scripts/lib/test-affected-paths.sh` `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS` | path index; lists `docs/legal/privacy-policy.md` but NOT `docs/legal/data-protection-disclosure.md` (already resolved by the plaintext arm for `web_host.container_writable_layer`) | Add the DPD path and refresh the comment ("disclosed_as citations are resolved against the real tree"), because Guard 1 widens resolution to every row |
| Article 30 / legal sync (`generate-article-30-register.sh`, `lint-art30-reverification.sh`, `check-pa-22.sh`, `check-tom4-rls-posture.sh`) | none read the ledger (`grep encryption-posture` → no hit; tom4's "ledger" hits are DB WORM ledgers) | Unaffected. The `records` field appears only on `inngest_redis_luks` and `supabase.inngest`, which are untouched. |
| `.gitleaks.toml` | ledger `non_store_types` comment | Unaffected |
| `workspaces-plaintext-hold-9348.sh`, `web-hosts-generic.test.sh`, `list-runs.ts`, `variables.tf`, `cloud-init-registry.yml`, `semgrep-custom-rules.yaml` | name the ledger path in an echo, prose or a comment; none parses it (deepen verification, 2026-12-06) | Unaffected |
| `.github/workflows/ci.yml:779` | runs `--repo-sweep` | Runs the new arms |

**Institutional learnings applied.**

- `2026-10-12-a-ledger-renewal-restated-the-plans-unmeasured-claims-as-facts.md`: label every added
  sentence as measured, policy or as recorded. Run the ruling gate on its own line and read its rc.
- `2026-09-18-my-supersession-pointer-named-the-wrong-bracket.md` and
  `2026-11-18-a-supersession-note-on-top-does-not-reach-the-line-a-reader-acts-on.md`: put each
  SUPERSEDED marker in the cell it supersedes, next to the sentence, anchored on row-unique text.
- `2026-11-06-a-ledger-of-readings-went-stale-inside-its-own-review.md`: re-run the citing commands
  (run views, anchor grep) just before ship.
- `2026-11-13-merge-bypass-audit-and-battery-gate-followups-12699.md`: compare every `expires_on`
  against today.
- `2026-11-30-my-closed-guards-pinned-counts-and-one-sample-per-axis.md`: one fixture per variant
  (store mechanism × connection, first and second member).
- Prior renewal plan (archived 2026-10-12): run the lint from the worktree, never the bare root (7
  false FAILs there). `live_verification` must match `^(available|unavailable:.+)$`.

**CLAUDE.md / AGENTS conventions.**

- `cq-cite-content-anchor-not-line-number`: cite by content anchor, never by line number.
- `hr-never-run-commands-with-unbounded-output`.
- `cq-write-failing-tests-before`: the lint arms are TDD. Fixtures come first and are proven RED.
- `cq-test-fixtures-synthesized-only`.

## Proposed Solution

### Phase 0 — Commit order and split rule (CTO devex review, 2026-12-06)

The merge-freeze fix is the Phase 2 ledger edit, not the lint arms. Commit Phase 2 (2a-2c) FIRST, as
its own commit that passes the CURRENT lint (`--repo-sweep` and `--today 2027-01-01` both PASS). Then
commit Phase 1 (lint arms, test-first) and Phase 2d.

**Split rule.** If this PR has not merged by 2026-12-17 (the day the 14-day `::warning::` starts),
split it: ship `scripts/encryption-posture-ledger.json` as it stands at this PR's head, together with
the PA-36 (g) amendment, as a new PR (`Ref #8620`, `Ref #6897`), and keep the lint arms here. Do NOT
ship the Phase 2a-2c commit eb7a47f540 alone: the review found its row 5 and row 21 wording false
(CTO T1/T2). Before opening the split PR, run main's lint on it with `--repo-sweep` and with
`--repo-sweep --today 2027-01-01`. (Amended on the #13621 review, 2026-12-06.)

### Phase 1 — Lint arms, test-first (`scripts/lint-encryption-posture.py`, `scripts/lint-encryption-posture.test.sh`)

Write the Guard Contract matrices below into the test file as cases BEFORE editing the lint. Run the
suite and see the new cases RED, then implement.

1. **Guard 1 — every non-`not-publicly-claimed` `disclosed_as` resolves.** Add a helper
   `check_disclosed_as_resolves(label, disclosed, repo_root, fails)` built on the existing
   `resolve_disclosed_as`. Call it at the TOP of `check_at_rest` (before the `mech == "luks"` early
   return, so every mechanism is covered) and at the top of `check_connection` (before the
   `cert_verification == "off"` branch, so `on` rows are covered).
   - Remove the duplicate unresolved-anchor `FAIL` from `check_disclosed_as_not_encrypted` and from
     the cert-off branch of `check_connection`. Each still runs its content regex when the region
     resolves, so one row emits exactly one "does not resolve" line.
   - **Published-mirror resolution (CLO, 2026-12-06).** Users read the published copy, not the
     canonical one. When the cited path is `docs/legal/<file>` and
     `plugins/soleur/docs/pages/legal/<file>` exists, the anchor must also resolve there, or FAIL
     with `disclosed_as <value> does not resolve in the published mirror plugins/soleur/docs/pages/legal/<file>`.
     All three live citations resolve in both copies today (privacy-policy: 1 and 1; DPD: 2 and 2).
     The mirror lookup goes through the same hermetic path check. Normalise the cited path
     (`PurePosixPath` / `os.path.normpath`) BEFORE testing the `docs/legal/` prefix, so a spelling
     such as `docs/legal/./privacy-policy.md` cannot skip the mirror check.
   - Keep the FAIL text `does not resolve` byte-identical, because TS-18 asserts it.
   - Wrap the canonical FAIL condition INSIDE the helper body in `# MUTATION-TARGET: MB-14 start/end`,
     and the published-mirror FAIL condition in `# MUTATION-TARGET: MB-16 start/end` (paired with
     Guard 1 case 8). Keep the early `not-publicly-claimed` return (or a docstring) OUTSIDE both
     marker spans, so the function body is never empty after a deletion: an empty body fails
     `py_compile` and the row would report "must still compile" instead of a real result. Never wrap
     the `def` line (the mutant would crash with a NameError, not miss a FAIL) or one call site (the
     other would stay covered and the mutant would survive half the property).
   - **Re-scope MB-11 on purpose (deepen verification, 2026-12-06).** Today MB-11's span in
     `check_disclosed_as_not_encrypted` starts right after `disclosed = ar.get("disclosed_as", "")` and
     holds the `not-publicly-claimed` early return, the `resolve_disclosed_as` call, the "does not
     resolve" FAIL and the `LUKS|encrypt` content regex. Removing the duplicate unresolved FAIL edits
     that span. After the edit, MB-11 wraps the content-regex FAIL only (the early return and the
     resolve call stay outside it, so the body never empties), and MB-11 must still regress TS-17.
   - **`run_mutation_sed` variant (Kieran review).** `run_mutation` can only delete a marker span, so
     Guard 1 matrix row 7 (reorder the call below the luks return) and Guard 2 matrix row 6 (90 → 91)
     cannot run on it. Add `run_mutation_sed <mb> <sed-program> <repo> <ledger>`, which applies an
     arbitrary sed program to `$SUT` and keeps the same three checks as `run_mutation`: the baseline
     must FAIL (rc 1), the mutant must compile, and the mutant must exit 0. Share the checks with
     `run_mutation` (factor the tail into one function) instead of copying them.
2. **Guard 2 — `expires_on` at most 90 days out.**
   - Add `EXCEPTION_MAX_DAYS = 90` (comment: ADR-140 R3, "≤90 days from acceptance"; the sweep date
     stands in for acceptance because the schema has no acceptance-date field, by R3's deletion of
     `accepted_by`).
   - In `check_exception_block`'s not-in-the-past branch, FAIL when
     `(expires_on - today).days > EXCEPTION_MAX_DAYS` with
     `FAIL: <label> exception.expires_on <date> is <n> days out (> 90 from this sweep's date; ADR-140 R3 horizon cap) -> set expires_on on or before <today + 90>`.
     The message prints the latest allowed date, so the fix needs no arithmetic (CTO devex F4). The
     sweep date is `date.today()` on the runner, which is UTC on GitHub-hosted runners; the docstring
     says so. One test case pins the printed latest-allowed date under a fixed `--today` (for
     `TODAY=2026-07-24` it prints `2026-10-22`).
     The message says "horizon": the arm caps how far out a date may sit, not how long a residual
     has been accepted in total. Rolling renewals pass by design, and each renewal is a reviewed PR.
     The docstring states the same.
   - This is the single chokepoint for both store and connection exceptions. Wrap it in
     `# MUTATION-TARGET: MB-15 start/end`, inside MB-9's span, which stays intact.
   - Update the module docstring checks list (items d/e) and the schema's `exception` description,
     so "enforced by Layer A" names the real arm.
3. **Fixture-date migration** (required by Guard 2). The existing fixtures use
   `"expires_on": "2099-01-01"` four times, with `TODAY="2026-07-24"`: the TS-6 ledger
   (`LEDGER_TS6`), the TS-7 ledger (`LEDGER_TS7`), the TS-17 ledger (`LEDGER_TS17`) and the MB-1
   decoy row. Under the ceiling each one FAILs. That breaks the mutation rows that run on them,
   because the mutant must exit 0: MB-4 runs on `LEDGER_TS6`, and MB-1 and MB-11 run on the decoy
   and TS-17 fixtures. Without the migration, MB-4, MB-1 and MB-11 go red.
   - Move each to `2026-09-01` (39 days after `TODAY`). Move TS-7b's `--today 2098-12-25` to
     `--today 2026-08-25` (still "expires in 7 day(s)"). TS-7c stays a far-from-expiry control
     (39 days > 14).
   - WC-30 (real ledger, real tree) moves from `--today "$TODAY"` to a date DERIVED FROM THE REAL
     LEDGER: the earliest `expires_on` across `stores[].at_rest.exception` and
     `connections[].in_transit.exception`, computed in the suite with `python3 -c` (scoped consult,
     2026-12-06).
     - Whenever the CI sweep passes on the real date, that date satisfies both the not-past check
       (min ≥ it) and the ceiling (every expiry is at most 90 days after the real date, hence after
       the minimum).
     - It never puts the wall clock into the suite, so the suite cannot go red by itself on an
       expiry day; the required `--repo-sweep` stays the only real-time gate.
     - A fixed date cannot do this as rows are renewed.
     - If the ledger has no exception at all, `min()` of an empty list raises. Fall back to `$TODAY`
       in that case, and put the chosen date in the case label (e.g. `WC-30 … (--today 2027-01-31)`)
       so a failure names the date it ran at (CTO devex F3).
     - Comment the reason at the call site, and say that `::warning::` lines are EXPECTED at the
       derived date (the earliest expiry is 0 days out, inside the 14-day warning window). WC-30
       asserts the rc and `0 failing checks`, not the absence of warnings.
     - Residual: an attestation `retrieved_on` within 90 days of the 365-day staleness limit could
       FAIL WC-30 at the derived date before the real sweep fails; it would fail the real sweep
       within the same window anyway.
   - Census the other real-ledger cases first: `grep -n 'REPO_TRUE_ROOT\|encryption-posture-ledger.json' scripts/lint-encryption-posture.test.sh`
     (2026-12-06: only WC-30 at the `LEDGER_REALFLIP` block and the `--check-templates` call, which
     reads no dates). Move any other date-sensitive real-ledger case the same way.
   - Re-grep after the edit: `grep -c '2099-01-01' scripts/lint-encryption-posture.test.sh` must be 0.
4. **Path index.** In `scripts/lib/test-affected-paths.sh`, add `"docs/legal/data-protection-disclosure.md"`,
   `"plugins/soleur/docs/pages/legal/privacy-policy.md"` and
   `"plugins/soleur/docs/pages/legal/data-protection-disclosure.md"` to
   `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS`. Update the comment above it ("currently
   docs/legal/privacy-policy.md" → the canonical and published copies of both files). The file has no dedicated test
   (deepen verification, 2026-12-06). Run the derive suites that source it:
   `bash scripts/test-affected-derive.test.sh` and `bash scripts/test-affected-derive-cache.test.sh`.

### Phase 2 — Ledger edits (`scripts/encryption-posture-ledger.json`)

Edit by `store` name. Keep the file's existing 1-space JSON indentation and key order, and avoid any
whole-file reformat. Rewrite only the cells named below. Every added sentence says whether it is
measured (with source), policy, or "as recorded, not re-measured". Proposed text follows. `soleur:work`
may tighten wording but not drop a fact, a citation or a marker.

**2a. `hcloud_volume.git_data_luks`** (no `exception` key is added):

- `does_not_defend`: keep the current first sentence ("a leaked credential, an app-layer read on the
  unlocked host, or exfiltration via a compromised git-data process") and append:
  > "ALSO, by design since the ADR-198 Addendum of 2026-09-18 (#8210): the Doppler service token baked into the git-data host's user_data (/etc/default/git-data-doppler at 0600 root, and readable by root from the Hetzner metadata endpoint) fetches GIT_DATA_LUKS_KEY at every boot through apps/web-platform/infra/git-data-luks-reopen.sh (`doppler run --only-secrets GIT_DATA_LUKS_KEY --no-fallback`), so this volume's encryption does NOT defend (i) a joint seizure of the host's root disk (or a root-disk snapshot) together with this volume while that token is still valid, or (ii) root on the running host. The disclosed_as anchor's 'does not by itself resist a compromise of that server' is read to include seizure of that server's system disk while the credential is valid (CLO, 2026-12-06). Residual risk accepted by the owner on 2026-12-06 (#8620 comment 7455216936, after the CTO ruling in comment 7455177067), no expiry; re-evaluated if #13620 (network-bound unlock) lands, if the Doppler token's scope changes (#6167), at the first arms-length user, or on any compromise of the git-data host. Recorded here in does_not_defend rather than under an exception, where the ledger's LUKS rows record their residuals. Moved here on 2026-12-06 from git_data.baked_credentials_on_host, which carried it under an expiring plaintext exception."
  - Wording ruled by the CLO agent on 2026-12-06: no "permanently" in the ledger. Articles 24(1) and
    32(1)(d) expect review, and #13620 is open. The owner's word "permanent" stays on record through
    the cited comment.
- `disclosed_as`: `not-publicly-claimed` → `docs/legal/privacy-policy.md:Encrypted workspace storage`.
  - This is the exact string `hcloud_volume.workspaces_luks` uses.
  - The cited bullet already says the repository-store volume is LUKS-encrypted and that "the
    passphrase is reachable through a credential held on the server that uses it" (qualified
    2026-12-02, #13173 / PR #13348).
- `live_verification` (CTO Q4): keep the `unavailable:` prefix and "no per-volume host posture probe
  on the git-data host yet … tracked #6897", and add:
  > "SUPERSEDED 2026-12-06 (#8620): the host births this cell named (2026-09-14, runs 34836141887 and 34861860722) are no longer the current host; the host was replaced on 2026-10-11 (rotate run 38140050880; the run record now answers HTTP 404), 2026-10-29 (git-data-host-replace run 40954446982, documented on #11194 comment 6508446609; the run record now answers HTTP 404) and 2026-10-31 (run 41180737686); dispatch 41883725355 on 2026-11-04 was plan-only (apply skipped). boot_complete luks_mounted=yes stays a point-in-time device claim per boot."
  - "Volume preserved" may be written ONLY for a replace whose record says so. The 2026-10-31 record
    does (runbook § "Rehearsal 2 record": "LUKS volume preserved"). Check the 2026-10-11 and
    2026-10-29 records (#11194 comment 6508446609; the 2026-10-12 plan or ADR-239 amendment for
    38140050880) before claiming it, and otherwise omit it.

**2b. `git_data.baked_credentials_on_host`:**

- `defends_against`: in the nftables sentence, replace "not re-measured after the 2026-10-11 rebirth"
  with "not re-measured on the hosts born 2026-10-11, 2026-10-29 or 2026-10-31". The sentence already
  says "Measured at #7772 on the prior host image", so do not repeat "#7772".
- `does_not_defend`: after its last sentence ("…the baked token that can fetch GIT_DATA_LUKS_KEY is
  listed for the git-data host in #8620"), add:
  > "SUPERSEDED 2026-12-06 (#8620): the residual that sentence names, the baked doppler_token deriving GIT_DATA_LUKS_KEY, is no longer carried by this row's exception; it is recorded without expiry in hcloud_volume.git_data_luks does_not_defend, as a residual risk the owner accepted on 2026-12-06 with no expiry (#8620 comment 7455216936)."
- `live_verification`: keep `unavailable:` and "no on-host posture probe exists; related #6167", and
  add:
  > "SUPERSEDED 2026-12-06 (#8620), as to 'reborn 2026-10-11': the host was replaced again on 2026-10-29 (git-data-host-replace run 40954446982, documented on #11194 comment 6508446609; run record now HTTP 404) and 2026-10-31 (run 41180737686), and since the git-data cutover of 2026-11-05 (git-data-cutover flip run 42042079868) this host holds users' repositories, so this root disk now sits beside user data."
- `exception.justification`: append after the sentence "GIT_DATA_LUKS_KEY fails that test and is
  deliberately NOT baked.":
  > "SUPERSEDED 2026-12-06 (#8620, CTO ruling q3 in comment 7455177067), as to scope: this exception now covers the write-only credentials only, the Better Stack ingest token (git-data's own source 2734275) and the Sentry DSN, each plaintext by construction and passing ADR-198's capability test, the same basis as bastion.baked_credentials_on_host. The baked Doppler token (/etc/default/git-data-doppler) stays listed in evidence because it sits on this disk, but it is outside this exception: its reach to GIT_DATA_LUKS_KEY is recorded in hcloud_volume.git_data_luks does_not_defend."
- `exception.reevaluate_when`: replace with (CTO Q2):
  > "#6167 or #13620 merges (that PR updates this row), or any apply that replaces the git-data host (the PR or issue carrying that apply records it in this row), or expires_on, whichever comes first. The superseded trigger, kept because a reader of the old text needs to know it fired rather than was forgotten: 'the next git-data host rebuild window, or 2026-12-31, whichever is first' fired on 2026-10-29 (run 40954446982, documented on #11194 comment 6508446609) and on 2026-10-31 (run 41180737686), and neither firing was recorded here; a rebuild is a workflow run, not a merge, so the trigger now rests on merges and on the apply's own record."
  - The old text's Doppler-token clause is not quoted a second time here. The `does_not_defend` and
    `justification` markers above already record where it moved (simplicity review).
- `exception.expires_on`: `2026-12-31` → `2027-03-06` (CTO Q2; 90 days from 2026-12-06).
- `exception.tracking_issue`: stays `#8620` (open).

**2c. `hcloud_volume.rehearsal`:**

- `exception.justification`: after "It mirrors the PROD plaintext store BY DESIGN.", insert:
  > "SUPERSEDED 2026-12-06 (#6897), as to 'mirrors the PROD plaintext store': production has booted with an empty git_data_volume_id since 2026-10-29 (#11449, host replace run 40954446982, documented on #11194 comment 6508446609), so there is no production plaintext store to mirror; the volume now mirrors only the plaintext arm the git-data cloud-init template still carries until #11433. It holds no personal data: it is created empty for one boot and destroyed empty."
  Keep the rest of the cell.
- `exception.reevaluate_when`: replace with:
  > "#11433 merges (that PR deletes this row), or any rehearsal attaches a volume holding non-synthetic data, or expires_on, whichever comes first. The superseded trigger, kept because a reader of the old text needs to know it lapsed rather than was forgotten: '#11433 retires the plaintext git_data_volume_id arm … or the GIT_DATA_STORE_ENABLED cutover completes' — the cutover limb fired on 2026-11-05 (git-data-cutover flip run 42042079868) and the row was not retargeted then. Renewed 2026-12-06 to 2027-03-06: the owner's outer limit was 2027-03-31 (#8620 comment 7455216936); ADR-140's 90-day ceiling set the earlier date."
- `exception.expires_on`: `2026-12-31` → `2027-03-06` (CTO Q1: ADR-140 cap, inside the owner's
  2027-03-31 outer limit; CLO 2026-12-06: no owner decision needed, record the outer limit, done
  above).
- `exception.tracking_issue`: stays `#6897` (open).

**2d. `knowledge-base/legal/article-30-register.md` PA-36 (g) TOMs** (CLO recommendation,
2026-12-06; internal register, not a public legal doc). The register's encryption-at-rest item says
encryption at rest is ACTIVE from 2026-09-25, but it lacks the on-host credential limitation that
the three public documents carry since 2026-12-02. Append one dated marker, in the register's own
convention (`**[2026-12-06 AMENDMENT (#8620): …]**`, colon after `(#N)` as every existing marker has it; the form PA-14 uses, e.g. `[2026-11-05 AMENDMENT (#8624)]`), to that item in the PA-36 `(g) TOMs (Art. 32)`
cell:

> "**[2026-12-06 AMENDMENT (#8620): as to encryption at rest, the passphrase is reachable through a credential held on the git-data host (the baked Doppler token fetches GIT_DATA_LUKS_KEY at every boot, ADR-198 Addendum 2026-09-18), so the at-rest encryption does not by itself resist root on that host or a seizure of its system disk while the credential is valid. Residual risk accepted by the owner on 2026-12-06 (#8620 comment 7455216936), no expiry; re-evaluated if #13620 lands, if the token's scope changes (#6167), at the first arms-length user, or on any compromise of the host. Ledger: scripts/encryption-posture-ledger.json hcloud_volume.git_data_luks does_not_defend.]**"

- Locate the item by content anchor (the sentence ending "encryption at rest is ACTIVE for this
  store's serving device from that date"). Never locate it by line number.
- Run `bash scripts/lint-legal-registers.sh` and its `.test.sh`, and
  `bash scripts/lint-art30-reverification.sh`. A hit there is a manifest-predicate event; read its
  message and do not edit the manifest to silence it.
- Before writing, check how the register spells its amendment markers and match the exact form:
  `rg -o '\[20[0-9-]+ AMENDMENT \(#[0-9]+\)' knowledge-base/legal/article-30-register.md | sort | uniq -c | head`.

### Phase 3 — Verification (local; no network beyond `gh` reads)

1. Validate the JSON:
   `python3 -c "import json;json.load(open('scripts/encryption-posture-ledger.json'))"`.
2. Run the sweep from the worktree root: `TZ=UTC python3 scripts/lint-encryption-posture.py --repo-sweep`.
   Expected: `0 failing checks -> PASS` and no `::warning::` line.
3. Run the sweep at the forward dates:
   - `--today 2026-12-20`: expect no warning for rehearsal or baked_credentials.
   - `--today 2027-01-01`: expect PASS.
   - `--today 2027-01-20`: expect PASS (rc 0) with exactly two `::warning::` lines, both for the
     zot-registry connections (2027-01-31, 11 days, tracked #10136, not owned here). Do not use a
     later date: at 2027-02-20 the bastion row (2027-02-15) and both zot connections are past expiry
     and the sweep FAILs with rc 1 for rows this PR does not own (Kieran review, CTO devex F2).
4. Run the lint's suite: `bash scripts/lint-encryption-posture.test.sh`. Expect `FAIL=0`, with TOTAL
   above 139 by the new case count.
5. Run the sibling census suites: `bash scripts/lib/inngest-probe-row.test.sh` and
   `bash scripts/lint-betterstack-emitter-read.test.sh`. Both must pass.
6. Run `bash scripts/lint-orphan-test-suites.sh` if present, plus the `test-affected-paths` selftest
   if present.
7. Check the anchors:
   - `grep -c 'Encrypted workspace storage' docs/legal/privacy-policy.md` → `1`.
   - `grep -c 'Encryption in transit' docs/legal/privacy-policy.md` → `1`.
8. Re-read the citations just before ship: `gh run view 41180737686`, `gh run view 42042079868`,
   `gh api repos/jikig-ai/soleur/issues/comments/6508446609 --jq .body | head -5`.

The guard-contract lint and the technical-ruling gate run in `soleur:ship`'s own checklist (run the
ruling gate on its own line and read its rc; never pipe it). They are not repeated here.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. A broken ledger or lint turns
  the required `test` check red for every PR (a merge freeze). A too-lenient lint arm would let a
  future row claim a public disclosure that no longer exists in `docs/legal/privacy-policy.md`.
- **If this leaks, the user's data is exposed via:** no new exposure. The change records an existing
  one: root on the git-data host, or a joint seizure of its root disk and LUKS volume while the
  baked Doppler token is valid (and possibly after it is revoked, if a first-boot Doppler fallback
  file is still on that disk; not measured, #13634), reads users' repository copies (held there
  since 2026-11-05).
  Recording it accurately is the point. Mis-recording it (for example, leaving it under an expiring
  exception that silently lapses, or citing `not-publicly-claimed` while the privacy policy claims
  LUKS) misleads the next reviewer.
- **Brand-survival threshold:** `aggregate pattern`.
- **Threshold decision (challengeable):** the PR adds no store, credential or reach. The exposure
  it records (root on the git-data host, or a copy of that host's system disk taken together with
  its LUKS volume) exists today and is already qualified in the public documents (#8624, #13173).
  The PR does change how that exposure is governed: it removes the residual's 2026-12-31 deadline by
  moving it from an expiring plaintext exception to an owner acceptance with no expiry and named
  re-evaluation triggers. That change is the owner's decision (#8620 comment 7455216936), which this
  PR records; it is not a choice the PR makes on its own. The review panel ran at
  `single-user incident` depth, user-impact seat included, so this label does not narrow the review.
  (Wording per CLO ruling L1 on the #13621 review, 2026-12-06.)

## Encryption Posture

No new store or connection. The three existing rows read as follows after the change:

```yaml
at_rest:
  - store: hcloud_volume.git_data_luks
    mechanism: luks
    evidence: unchanged (cloud-init-git-data.yml luksFormat/luksOpen content anchors; random_password.git_data_luks + doppler_secret.git_data_luks_key)
    defends_against: unchanged (seized/RMA'd or snapshot-imaged volume without the passphrase)
    does_not_defend: leaked credential; app-layer read on the unlocked host; compromised git-data process; (i) joint seizure of root disk and volume while the baked Doppler token is valid; (ii) root on the running host (residual risk accepted by the owner 2026-12-06, no expiry, #8620; re-evaluated on #13620, #6167, first arms-length user, or host compromise)
    disclosed_as: docs/legal/privacy-policy.md:Encrypted workspace storage
    live_verification: "unavailable:no per-volume host posture probe on the git-data host yet; tracked #6897 (+ SUPERSEDED host-birth note)"
  - store: git_data.baked_credentials_on_host
    mechanism: plaintext-exception
    evidence: unchanged (three baked items listed; Doppler token listed but outside the exception)
    defends_against: file-read-only primitive by the non-root git account; non-root metadata read (as recorded at #7772, not re-measured)
    does_not_defend: code execution as root; the 0755 sentry_dsn copy; a root-file-read primitive; rotation needs a host replace
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:no on-host posture probe exists; related #6167 (+ SUPERSEDED rebuild/cutover note)"
  - store: hcloud_volume.rehearsal
    mechanism: plaintext-exception
    evidence: unchanged (rung2-rehearsal/rehearsal.tf, format = ext4)
    defends_against: nothing at the volume layer
    does_not_defend: at-rest recovery of the detached device (created empty, destroyed empty, no personal data)
    disclosed_as: not-publicly-claimed
    live_verification: unchanged ("unavailable:n/a by construction ...")
in_transit: []   # no connection row is edited
exception:
  - row: git_data.baked_credentials_on_host
    justification: write-only credentials only (Better Stack ingest token, Sentry DSN), ADR-198 capability test, same basis as bastion.baked_credentials_on_host
    tracking_issue: "#8620"
    reevaluate_when: "#6167 or #13620 merges, or any apply replacing the git-data host, or expires_on"
    expires_on: 2027-03-06
  - row: hcloud_volume.rehearsal
    justification: mirrors the plaintext arm the git-data template still carries until #11433; no personal data
    tracking_issue: "#6897"
    reevaluate_when: "#11433 merges (delete the row there), or any rehearsal attaches non-synthetic data, or expires_on"
    expires_on: 2027-03-06
```

## Observability

The deliverable is a CI-gated data file and a CI lint. No runtime surface changes.

```yaml
liveness_signal:
  what: the required `test` aggregator's encryption-posture step (python3 scripts/lint-encryption-posture.py --repo-sweep) on every PR and merge-group run
  cadence: per-run
  alert_target: red required check on the PR / merge queue; ::warning:: annotation 14 days before any expiry
  configured_in: .github/workflows/ci.yml (the step running --repo-sweep) and scripts/lint-encryption-posture.py EXPIRY_WARN_DAYS / EXCEPTION_MAX_DAYS
error_reporting:
  destination: GitHub Actions check annotations and job log (FAIL lines on stderr)
  fail_loud: "FAIL: <row> exception.expires_on ... is in the past" / "... days out (> 90 from this sweep's date; ADR-140 R3 horizon cap) -> set expires_on on or before <date>" / "disclosed_as ... does not resolve" / "... does not resolve in the published mirror ..."
failure_modes:
  - mode: an exception reaches expires_on unrenewed
    detection: --repo-sweep FAILs on the real date; ::warning:: from 14 days before
    alert_route: red required check on every PR (merge freeze), visible to the operator in the PR UI
  - mode: a privacy-policy edit removes or renames a cited anchor
    detection: Guard 1 FAILs "does not resolve" on the PR that edits the legal doc (the CI sweep runs on every PR, no paths filter)
    alert_route: red required check on that PR
  - mode: a renewal sets expires_on more than 90 days out
    detection: Guard 2 FAILs on that PR
    alert_route: red required check on that PR
logs:
  where: GitHub Actions job logs for ci.yml
  retention: the repository's Actions log retention
discoverability_test:
  command: jq -r '[.stores[].at_rest.exception.expires_on?, .connections[].in_transit.exception.expires_on?] | map(select(. != null)) | min' scripts/encryption-posture-ledger.json
  expected_output: "2027-01-31"
```

## Guard Contract

### Guard 1 — disclosed_as resolves for every row

**Property.** Every `disclosed_as` value in the ledger other than the literal `not-publicly-claimed`,
on any store row of any mechanism and on any connection row with either `cert_verification` value,
resolves to an existing `path:anchor` inside the repository, or the sweep FAILs naming that row.

**Assembly.** Two dispatch chokepoints, both in `run_sweep`.

- `for row in ledger["stores"]` → `check_at_rest(row, …)`. The helper runs before the mechanism
  dispatch, which has four arms: `luks`, `provider-managed:`, `plaintext-exception`,
  `app-layer-envelope:`. The luks rows are also visited by `check_luks_row`, which does not touch
  `disclosed_as`.
- `for conn in ledger["connections"]` → `check_connection(conn, …)`. The helper runs before the
  `cert_verification == "off"` branch.

For a `docs/legal/<file>` citation, the published mirror `plugins/soleur/docs/pages/legal/<file>` is
part of the assembly whenever it exists. Resolution goes through the single function
`resolve_disclosed_as`. That function is hermetic (it
refuses a path outside `repo_root`) and uses substring `find` on the anchor. A third container type
added to the ledger later would be outside the assembly. It is named here as a known boundary.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Fixture: a `luks` row (otherwise passing TS-1-style fixture) with `disclosed_as: docs/legal/privacy-policy.md:No Such Anchor Xyzzy`; the fixture tree WRITES `docs/legal/privacy-policy.md` without that anchor (anchor-missing, not file-missing) | RED (`does not resolve`), `1 failing checks` |
| 2 | Fixture: a `provider-managed:` row with an unresolvable anchor | RED |
| 3 | Fixture: a schema-valid connection (built by a new `mk_connection_ledger`) with `cert_verification: on` and an unresolvable anchor | RED, `1 failing checks` |
| 4 | Fixture: two `provider-managed:` rows in the `REPO_LCF` tree, the FIRST with a resolvable anchor and the SECOND unresolvable (not two luks rows: a second luks row also FAILs `check_luks_row`, which would match the needle for the wrong reason) | RED; needle `<second-store> disclosed_as … does not resolve`, `1 failing checks` |
| 5 | Fixture: write `$TMPDIR_TEST/outside.md` CONTAINING the anchor, outside the fixture repo root, and cite `../outside.md:<anchor>` | RED (hermetic refusal → unresolved; the file exists and holds the anchor, so only the `relative_to` refusal can make it RED) |
| 6 | Lint: delete the MB-14 block (canonical FAIL condition) → cases 1-4 | each flips to PASS (mutation battery MB-14 asserts regression) |
| 7 | Lint: move the helper call in `check_at_rest` BELOW the `if mech == "luks": return` line (reorder, not delete; runs through `run_mutation_sed` with the sed range limited to `/^def check_at_rest/,/^def /`, because `if mech == "luks":` also occurs in `run_sweep`; `run_mutation_sed` asserts the mutant differs from `$SUT` with `cmp -s`, as `run_mutation_inverse` does) | case 1 PASS → suite RED (the reorder row: the property is about which rows the window covers) |
| 8 | Fixture: anchor present in `docs/legal/privacy-policy.md`, absent from `plugins/soleur/docs/pages/legal/privacy-policy.md` (the mirror exists) | RED (needle `published mirror`; the mirror message also contains `does not resolve`), `1 failing checks` |
| 9 | Lint: delete the MB-16 block (mirror FAIL condition) → case 8 | flips to PASS (MB-16 regression) |
| 10 | Fixture: TS-18 (plaintext row, unresolvable anchor) after the refactor | `grep -c 'does not resolve'` = 1 (the duplicate FAIL is gone); plus `run_mutation "MB-14/TS-18"` flips it to PASS, which holds only if the plaintext path no longer emits its own copy |
| 11 | Fixture: a cert-OFF connection with an unresolvable anchor, and a second with a resolvable anchor whose text asserts secure transport (written BEFORE the refactor, both green before and after) | first: exactly one `does not resolve`; second: RED `asserts secure transport` |

**Harness rows.**

| # | Suite edit | Expected |
|---|---|---|
| H1 | Swap case 1's ledger for the canonical passing fixture (expected rc stays 1) | suite RED |
| H1b | Committed control: case 1's fixture with only `disclosed_as` changed to an anchor the written `privacy-policy.md` contains | PASS (rc 0); the committed twin of H1 |
| H2 | Must-PASS: a luks row citing a DIFFERENT real anchor in the fixture tree (e.g. a `data-protection-disclosure.md` fixture anchor), not the canonical `Encrypted workspace storage` | PASS (rc 0, `0 failing checks`) |
| H2b | Must-PASS: the anchor present in BOTH the canonical file and its mirror; and a second run with no `plugins/soleur/docs/pages/legal/` directory at all | both PASS (rules out an implementation that FAILs whenever a mirror exists) |
| H2c | Must-PASS: a cert-on connection citing `not-publicly-claimed`, run before rows 3/11 | PASS (proves the connection fixture is schema-valid, so rows 3/11 go RED at the guard, not at schema validation) |
| H3 | Must-PASS: the real ledger on the real tree (WC-30 and the CI sweep), with three resolvable non-canonical citations (privacy-policy ×2 anchors, DPD ×1) | PASS |

**Anchor.** No stored value is compared. The thing protected is the published text in
`docs/legal/**` and its mirror in `plugins/soleur/docs/pages/legal/**`. The guard runs on every PR:
ci.yml's `encryption-posture` job runs `--repo-sweep` on the full checkout with no paths filter
(the job's own comment: "The full checkout (no paths filter) is load-bearing"), and it is required
through `test`. So a legal-doc edit that breaks a cited anchor reddens on that PR whatever files it
touches. A weakening requires editing the lint (visible in review; MB-14 and MB-16 redden on
deletion) or the legal doc. The Phase 1.4 path entries keep the suite's own read-set honest for
`test-affected-paths` selection; they are not what makes the guard run.

### Guard 2 — exception expires_on within 90 days

**Property.** No store or connection exception in the ledger carries an `expires_on` more than 90
days after the sweep date, or the sweep FAILs naming that row (ADR-140 R3, "≤90 days from
acceptance").

**Assembly.** One chokepoint: `check_exception_block(label, container, today, fails)`. It is reached
from `check_at_rest` (plaintext-exception arm) and from `check_connection`
(`cert_verification == "off"`). An `exception` key on a row whose mechanism is neither (for example
a luks row) is NOT reached. That is a known boundary, inherited from the existing past-date check,
and stated here so it is not read as covered.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Fixture: store exception `expires_on` = TODAY + 91 days | RED (`days out (> 90`) |
| 2 | Fixture: schema-valid connection (cert off, `mk_connection_ledger`) exception = TODAY + 91 | RED, `1 failing checks` |
| 3 | Fixture: two store exceptions, the first at TODAY + 30 and the second at TODAY + 91 | RED; needle `<second> exception.expires_on 2026-10-23 is 91 days out` |
| 4 | Fixture: exception at TODAY + 90 exactly | PASS (boundary; proves `>` not `>=`) |
| 5 | Lint: delete the MB-15 block → case 1 | flips to PASS (MB-15 regression) |
| 6 | Lint: change `EXCEPTION_MAX_DAYS = 90` to `91` (through `run_mutation_sed`) | case 1 PASS → suite RED |
| 7 | Fixture: store exception at TODAY + 91 under `--today 2026-07-24` | the FAIL line contains `on or before 2026-10-22` (pins the printed latest-allowed date) |

Boundary dates (TODAY + 30/45/90/91 and the printed latest-allowed date) are computed from `$TODAY`
in the suite with `python3 -c`, not hard-coded, so moving `TODAY` cannot silently break the pair.
Every new case passes `--today` explicitly; without it the lint falls back to `EP_TODAY` or the wall
clock.

**Harness rows.**

| # | Suite edit | Expected |
|---|---|---|
| H1 | Revert the fixture-date migration (put back `2099-01-01` in TS-7) | TS-7 RED: the migration is load-bearing, not cosmetic |
| H2 | Must-PASS: an exception at TODAY + 45 on a connection row (non-canonical: not a store, not at the boundary) | PASS |

**Anchor.** The stored value is `EXCEPTION_MAX_DAYS`. A single diff can raise it and set a far
`expires_on`. The outside anchors are ADR-140's text ("≤90 days") and the schema description, which
a reviewer reads. Matrix row 6 makes such an edit redden case 1 unless the test file is edited in
the same diff, where the review diff shows it.

## Domain Review

**Domains relevant:** Engineering, Legal

### Engineering

**Status:** reviewed
**Assessment:** CTO agent rulings Q1-Q5 (2026-12-06, recorded in decision-challenges.md):

- rehearsal `expires_on` capped at 2027-03-06;
- baked_credentials `expires_on` 2027-03-06, with a merge-based `reevaluate_when` and the Doppler
  token kept in evidence, outside the exception;
- add the disclosed_as resolution arm and the 90-day ceiling in this PR;
- refresh row 5 `live_verification`;
- no ADR write once the ceiling lands.

### Legal

**Status:** reviewed (CLO agent, 2026-12-06)
**Assessment:** Approve, with changes folded in:

- (a) No public legal doc changes; the 2026-12-02 qualification (#13173) already covers this.
  Recommended and folded in: a dated AMENDMENT on Article 30 PA-36 (g), which was narrower than the
  published text (Phase 2d).
- (b) The privacy-policy anchor on the LUKS row is accurate. Required: the row says the anchor's
  "compromise of that server" includes seizure of its system disk while the credential is valid
  (Phase 2a). Required: the lint resolves the published mirror as well (Guard 1).
- (c) No "permanently" in the public ledger. Use "residual risk accepted by the owner 2026-12-06
  (#8620 comment 7455216936), no expiry; re-evaluated if …" (Phase 2a).
- (d) The rehearsal cap 2027-03-31 → 2027-03-06 needs no owner decision. Record the outer limit
  (Phase 2c).
- Noted, not in this PR: `hcloud_volume.workspaces_luks` `does_not_defend` has the same on-host
  credential gap (web-1's root-disk token, the #8624 class). It stays on open #8620, which covers
  every host root disk. Ship posts a comment on #8620 naming the row. No new issue is needed.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "`hcloud_volume.git_data_luks` (row 5): extend `does_not_defend` to name (i) a joint seizure of the root disk and the volume while the baked Doppler token is still valid and (ii) root on the running host" | Phase 2a `does_not_defend` | mapped |
| 2 | "Record the owner's permanent acceptance dated 2026-12-06, citing the #8620 comment, and point at #13620 as the tracked narrowing." | Phase 2a `does_not_defend` text | mapped |
| 3 | "Correct `disclosed_as`: it reads `not-publicly-claimed` … cite `docs/legal/privacy-policy.md:Encrypted workspace storage`" | Phase 2a `disclosed_as` | mapped |
| 4 | "No expiring exception on row 5." | Phase 2a (no `exception` key); Cut List | mapped |
| 5 | "`git_data.baked_credentials_on_host` (row 21): add Superseded markers … under the sentence that names the key" | Phase 2b justification / does_not_defend / reevaluate_when markers | mapped |
| 6 | "record that its \"next git-data host rebuild window\" trigger fired on 2026-10-29 (run 40954446982) and 2026-10-31 (run 41180737686) unrecorded, and that the store has held user data since the 2026-11-05 cutover" | Phase 2b `reevaluate_when` + `live_verification` | mapped |
| 7 | "Renew its exception for at most 90 days (ADR-140 cap) on the write-only credentials only (Better Stack ingest token, Sentry DSN …)" | Phase 2b justification + `expires_on` 2027-03-06 | mapped |
| 8 | "`hcloud_volume.rehearsal` (row 8, #6897): extend to 2027-03-31." | Phase 2c `expires_on` 2027-03-06 | mapped (CTO Q1 cap inside the owner's outer limit; surfaced as decision challenge) |
| 9 | "Superseded marker on \"mirrors the PROD plaintext store BY DESIGN\" … record that the GIT_DATA_STORE_ENABLED cutover limb fired 2026-11-05" | Phase 2c justification + reevaluate_when | mapped |
| 10 | "New reevaluate_when: #11433 merges (delete the row in that PR) or any rehearsal attaches a volume holding non-synthetic data." | Phase 2c `reevaluate_when` | mapped |
| 11 | "Public legal docs need NO change" | No `docs/legal/*` or published `plugins/soleur/docs/pages/legal/*` in Files to Edit (the internal Art. 30 register gets a CLO-recommended marker, Phase 2d) | mapped |
| 12 | "Keep #6167 token narrowing out of scope." | Non-goals | mapped |
| 13 | "Coordination: open draft PR #8626 … note it as a possible rebase conflict only." | Dependencies & Risks | mapped |
| 14 | "no prod apply, no workflow dispatch, no credential change; never read secrets or open doppler.json" | Overview; Phase 3 uses read-only `gh` only | mapped |
| 15 | "The plan must require running `python3 scripts/lint-encryption-posture.py --repo-sweep` and the lint's own test suite locally" | Phase 3 steps 2-4; AC4-AC5 | mapped |
| 16 | "must check any other consumer that parses these rows (grep … including Article 30 / legal-doc sync checks)" | Research Insights consumer census; AC9 | mapped |
| 17 | "Persist every decision as a row of the `\| Item \| Class \| Ruling \|` table in knowledge-base/project/specs/<branch>/decision-challenges.md" | Files to Create: decision-challenges.md | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `scripts/encryption-posture-ledger.json` edits (2a-2c) | asks 1-10 | asked |
| Row 5 `live_verification` refresh | — | inferred — justification: CTO Q4 ruling; the row is already edited by ask 1 and its host-birth facts are falsified by the same rebuilds ask 6 records, so leaving them beside a new owner acceptance would make the row wrong |
| `scripts/lint-encryption-posture.py` Guard 1 | — | inferred — justification: CTO Q3 ruling; ask 3 adds a public-claim citation that no gate verifies (the lint skips `disclosed_as` for luks rows), so a later privacy-policy edit would break it silently |
| `scripts/lint-encryption-posture.py` Guard 2 | "Renew its exception for at most 90 days (ADR-140 cap)" | inferred — justification: CTO Q3/Q5; ADR-140 says Layer A enforces the cap the ask cites, but no code does; without it ADR-140 needs an amendment |
| `scripts/lint-encryption-posture.test.sh` cases + fixture-date migration | "the lint's own test suite" | inferred — justification: TDD for the two arms (`cq-write-failing-tests-before`); the migration is forced by Guard 2 (2099 fixtures would fail it) |
| `scripts/encryption-posture-ledger.schema.json` description | — | inferred — justification: the schema text says "enforced by Layer A (<=90 days)"; keep it true and name the arm |
| `scripts/lib/test-affected-paths.sh` DPD + published-mirror paths | — | inferred — justification: Guard 1 resolves these files on every run; without the path entries an edit to them would not select the suite (the guard's anchor) |
| Guard 1 published-mirror resolution | — | inferred — justification: CLO ruling (b), 2026-12-06; users read `plugins/soleur/docs/pages/legal/*`, so a canonical-only check passes while the published page drifts |
| `knowledge-base/legal/article-30-register.md` PA-36 (g) AMENDMENT | — | inferred — justification: CLO recommendation (a), 2026-12-06; the internal register was narrower than the published text after this re-recording; the brief's "Public legal docs need NO change" is honoured (the register is internal) |
| `knowledge-base/project/specs/<branch>/decision-challenges.md` | ask 17 | asked |

### Split Assessment

- Subsystems touched: 2 — `scripts`, `knowledge-base`
- Planned files: 8 | Estimated changed lines: about 260 (ledger about 30 cell edits, lint about 40,
  tests about 150, schema/paths about 6, KB artifacts)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Files to Edit

- `scripts/encryption-posture-ledger.json`: rows `hcloud_volume.git_data_luks`,
  `git_data.baked_credentials_on_host`, `hcloud_volume.rehearsal` (Phase 2).
- `scripts/lint-encryption-posture.py`: Guard 1 helper + call sites, Guard 2 ceiling, docstring
  (Phase 1).
- `scripts/lint-encryption-posture.test.sh`: new cases (Guard matrices), MB-14/MB-15 mutation rows,
  fixture-date migration, WC-30 `--today` (Phase 1).
- `scripts/encryption-posture-ledger.schema.json`: `exception` description names the enforcing arm
  (Phase 1.2).
- `scripts/lib/test-affected-paths.sh`: DPD + published-mirror paths + comment in
  `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS` (Phase 1.4).
- `knowledge-base/legal/article-30-register.md`: one dated AMENDMENT marker in PA-36 (g) (Phase 2d).

## Files to Create

- `knowledge-base/project/specs/feat-one-shot-encryption-ledger-renewal-2026-12/decision-challenges.md`
- `knowledge-base/project/specs/feat-one-shot-encryption-ledger-renewal-2026-12/tasks.md`

## Open Code-Review Overlap

None. Checked 2026-12-06 against open `code-review` issues for `scripts/encryption-posture-ledger.json`,
`scripts/lint-encryption-posture.py`, `scripts/lint-encryption-posture.test.sh` and the substring
`encryption-posture`.

## Non-Goals

- tang + clevis network-bound unlock (#13620), token-reach narrowing (#6167), root-disk encryption
  (#8620's broader scope). All tracked; none deferred by this plan.
- Any `docs/legal/*` edit (CLO: already disclosed).
- Any prod apply, workflow dispatch, Doppler/credential change.
- Teaching the lint to parse SUPERSEDED markers.
- Deleting `hcloud_volume.rehearsal` (that happens in #11433's PR).

## Dependencies & Risks

- **#8626** (draft, stale since 2026-11-07, `feat-ledger-root-disk-scope-and-record-anchors`) edits
  the ledger around host rows. This is a possible rebase conflict only, not a duplicate. Whoever
  merges second rebases. No action on #8626 here.
- **#13428** (draft, active) edits `bastion.baked_credentials_on_host` and adds two connections.
  Adjacent hunks may conflict textually. Rebase if it merges first. If this PR merges first, its new
  arms run on #13428's ledger: its two new connections carry `disclosed_as: not-publicly-claimed`,
  and the bastion row's `expires_on` 2027-02-15 sits inside the ceiling. Neither is broken.
- **Ceiling vs sweep date.** Guard 2 measures from the sweep's date, not from an acceptance date
  (the schema deliberately has no `accepted_by`/acceptance field, R3). A renewal PR that sits open
  for weeks is judged again on each CI run, which is stricter, never laxer.
- **WC-30's date is derived from the ledger** (its earliest `expires_on`; superseded 2026-12-07: the LATEST `expires_on` minus 90 days, see the AC6 amendment), so the suite never reads
  the wall clock. A ledger in which the gap between the earliest and latest expiry exceeds 90 days
  cannot pass the real sweep either.
- **Runs 40954446982 and 38140050880 answer HTTP 404.** The first citation leans on #11194 comment
  6508446609 as its durable record. The second is already cited five times in the current ledger;
  the new text marks it "run record now answers HTTP 404" rather than adding a new dependency on it.

## Acceptance Criteria

- [x] AC1 — `jq -r '.stores[] | select(.store=="hcloud_volume.git_data_luks") | .at_rest | has("exception"), .disclosed_as' scripts/encryption-posture-ledger.json`
  prints `false` and `docs/legal/privacy-policy.md:Encrypted workspace storage`.
- [x] AC2 — that row's `does_not_defend` contains each of: `joint seizure`, `root on the running host`,
  `7455216936`, `#13620`, `2026-12-06`, `git-data-luks-reopen.sh`, `no expiry`, `system disk`, and
  does NOT contain `permanent` (CLO wording ruling). Check with one `jq … | grep -c`
  per token, each `>= 1`.
- [x] AC3 — `expires_on` is `2027-03-06` for both `git_data.baked_credentials_on_host` and
  `hcloud_volume.rehearsal` (jq select by `store`). `grep -c '"expires_on": "2026-12-31"' scripts/encryption-posture-ledger.json`
  → `0`.
- [x] AC4 — `TZ=UTC python3 scripts/lint-encryption-posture.py --repo-sweep` exits 0 with
  `0 failing checks -> PASS`, and with `--today 2027-01-01` also exits 0. (`TZ=UTC` because
  2027-03-06 is exactly 90 days from 2026-12-06; a machine whose local date lags UTC on that day sees
  91 days and FAILs. CI runners are UTC.)
- [x] AC5 — `bash scripts/lint-encryption-posture.test.sh` ends `FAIL=0`, TOTAL > 139. It includes
  passing rows for Guard 1 matrix 1-5, 7, 8, 10 and 11, Guard 2 matrix 1-4, 6 and 7, the MB-14,
  MB-15 and MB-16 regressions, the existing MB-1, MB-4 and MB-11 regressions (still green after the
  fixture migration), and the committed harness rows Guard 1 H1b/H2/H2b/H2c and Guard 2 H2. The
  one-time harness edits (Guard 1 H1, Guard 2 H1) are run once and recorded in the PR body. Matrix rows 7 (Guard 1) and 6 (Guard 2) run through
  `run_mutation_sed`.
- [x] AC6 — `grep -c '2099-01-01' scripts/lint-encryption-posture.test.sh` → `0`. WC-30's `--today`
  is derived from the real ledger's earliest `expires_on`, with a comment explaining why.
- [x] AC7 — row 21's `exception.justification` and `reevaluate_when` each contain `SUPERSEDED 2026-12-06`.
  `reevaluate_when` contains `40954446982`, `41180737686` and `6508446609`. `justification` names
  `Better Stack ingest token`, `Sentry DSN`, and says the Doppler token is outside the exception.
- [x] AC8 — row 8's `exception.justification` contains `SUPERSEDED 2026-12-06` adjacent to
  `mirrors the PROD plaintext store`. `reevaluate_when` contains `#11433`, `non-synthetic` and
  `42042079868`.
- [x] AC9 — the sibling census suites pass on the final diff: `bash scripts/lib/inngest-probe-row.test.sh`
  and `bash scripts/lint-betterstack-emitter-read.test.sh`. Any file that `rg -l 'encryption-posture-ledger\.json' --glob '!knowledge-base/**'`
  lists and the 2026-12-06 census table does not is classified before ship.
- [x] AC10 — `scripts/lib/test-affected-paths.sh` lists all three new paths under
  `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS`: `docs/legal/data-protection-disclosure.md`,
  `plugins/soleur/docs/pages/legal/privacy-policy.md` and
  `plugins/soleur/docs/pages/legal/data-protection-disclosure.md`.
- [x] AC11 — `git diff --name-only origin/main...HEAD` shows no `docs/legal/`,
  `plugins/soleur/docs/pages/legal/`, `apps/`, `.github/` or `doppler` path. The only
  `knowledge-base/legal/` path is `article-30-register.md`.
- [x] AC12 — `article-30-register.md` PA-36 carries exactly one `2026-12-06 AMENDMENT (#8620)`
  (`rg -c '2026-12-06 AMENDMENT \(#8620\)' knowledge-base/legal/article-30-register.md` → `1`).
  `bash scripts/lint-legal-registers.sh` exits 0, and `bash scripts/lint-art30-reverification.sh`
  exits 0 or reports only a trigger event the PR body records.
- [x] AC13 — decision-challenges.md has one row per ruling, with the owner acceptance as
  `operator (legal-risk)` linking comment 7455216936.
- [x] AC14 — the PR body cites #8620 comments 7455177067 and 7455216936 and #6897. It uses `Ref #8620`
  and `Ref #6897` (neither issue closes here). It notes #8626 and #13428 as possible rebase conflicts.
  It records that the DPD anchor `writes a temporary copy of your workspace files to that same system disk`
  occurs twice in each copy (the first match resolves; not unique; left unfixed per the CTO, 2026-12-06),
  and it carries the `#8620` comment naming the `hcloud_volume.workspaces_luks` alignment (CLO note).

## Test Scenarios

- Given today's tree, when `--repo-sweep` runs, then PASS with no warning (unit, the CI sweep).
- Given `--today 2027-01-01`, when the sweep runs, then PASS: no merge freeze (unit).
- Given a luks row with an unresolvable anchor, when the sweep runs, then FAIL `does not resolve`
  (unit, Guard 1 #1).
- Given a connection with `cert_verification: on` and a bogus anchor, then FAIL (unit, Guard 1 #3).
- Given two luks rows with the second bogus, then the FAIL names the second (unit, Guard 1 #4).
- Given an exception 91 days out, then FAIL. At exactly 90, PASS (unit, Guard 2 #1/#4).
- Given the MB-14/MB-15 blocks deleted, then the paired fixtures flip to PASS (mutation battery).
- Regression: TS-17 (plaintext row whose anchor asserts encryption) still FAILs with
  `asserts encryption`. TS-18 still FAILs with `does not resolve` exactly once.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold fails `deepen-plan` Phase 4.6. It is filled here.
- Run the lint from the worktree root, never from the bare repo root (7 false FAILs there).
- `live_verification` must keep the `unavailable:` prefix. Append SUPERSEDED prose after it, never
  before.
- The JSON uses 1-space indentation. Edit cells in place, and never `json.dump` the whole file (it
  reflows 82 KB and buries the diff).
- New ledger prose must not contain `betterstack-query.sh`, `SELECT`, or the Inngest probe marker
  (sibling censuses read the ledger path).
- `git grep` over the whole repo exceeds 120 s here. Use `rg` with path limits.
- TS-18's expected substring `does not resolve` must stay byte-identical after the refactor.
- MB-11's span is re-scoped by this PR (it holds the unresolved FAIL today). After the edit it must
  surround only the content-regex FAIL, or MB-11 stops regressing TS-17.
- Do not describe a guard in the PR body or the ADR before its test is green (learning 2026-10-12).

## Review Revisions (2026-12-06, #13621 review panel)

The sections above record the design as planned. The 12-seat review changed it as follows. The rulings are in `knowledge-base/project/specs/feat-one-shot-encryption-ledger-renewal-2026-12/decision-challenges.md`.

- **Row 5 (`hcloud_volume.git_data_luks`):**
  - `does_not_defend` no longer limits the joint-seizure leg to "while that token is still valid". It also covers a root-disk image that holds the first-boot Doppler fallback file (#13634), and cites `git-data-luks-reopen.service` ExecStart for the fetch.
  - `disclosed_as` anchors the qualifier sentence "the passphrase is reachable through a credential held on the server that uses it, so the at-rest encryption does not by itself resist a compromise of that server", not the bullet heading.
  - The arms-length trigger cites #13635.
- **Row 21 (`git_data.baked_credentials_on_host`):** the exception covers the plaintext presence of every credential baked into user_data, including the host SSH private key and the Doppler token. It no longer covers "the write-only credentials only". The token's reach stays on row 5 and #6167.
- **Append-only restorations:** row 21 `defends_against` and `reevaluate_when`, and row 8 `reevaluate_when`, now keep their earlier text verbatim under a dated SUPERSEDED marker.
- **PA-36 (g) amendment:** reworded per the CLO's L5 ruling.
- **ADR-140:** a 2026-12-06 addendum supersedes the 2026-10-10 sentence "disclosed_as is not graded for a luks row".
- **Guard 1 now FAILs:**
  - an empty `disclosed_as`;
  - an anchor under 8 characters;
  - a citation outside `docs/legal/`, including the mirror path and non-normalised spellings;
  - a missing mirror file when the mirror directory exists;
  - an exception block on a row that needs none.
- **Guard 1 encryption check:** it now reads every occurrence of the anchor, in both the canonical file and the mirror.
- **Dates:** an impossible date is a FAIL line, not a traceback.
- **WC-30:** the date is now derived as the latest expiry minus 90 days.
- **Test suite:** 196 cases, up from 169 (185 after the panel fixes; 196 after fix round 1).
- Test ids: G1-H2 was dropped as a duplicate of G1-H1b; the second G1-H2b is now G1-H2d; new controls are named G1-H<n> after the case they control; G1-18 is unused; the reorder probe is G1-7a.
- **AC11, amended 2026-12-07:** the review added comment-only edits to `.github/actions/bot-pr-with-synthetic-checks/action.yml` and `scripts/required-checks.txt` (the sweep-surface comments now name the published mirrors). AC11's "no `.github/` path" no longer holds for that one comment-only file; no behaviour changes. The PR body records it.
- **AC1, amended 2026-12-07:** `disclosed_as` now anchors the qualifier sentence itself (CLO L3), so the second line prints `docs/legal/privacy-policy.md:the passphrase is reachable through a credential held on the server that uses it, …`, not `…:Encrypted workspace storage`. `has("exception")` still prints `false`.
- **AC5, amended 2026-12-07:** the committed Guard 1 harness rows are G1-H1b, G1-H2b, G1-H2c and G1-H2d. G1-H2 was dropped as a duplicate of G1-H1b (CTO T6), so read "H1b/H2/H2b/H2c" as that set.
- **AC6, amended 2026-12-07:** WC-30's `--today` is the latest `expires_on` minus 90 days, not the earliest `expires_on` (see the WC-30 line above). No wall clock, and no `2099-01-01`.
- **AC7, amended 2026-12-07:** after CTO T2, row 21's exception covers the PRESENCE of every baked credential, the Doppler service token included. Only the token's REACH stays outside it, on row 5 and #6167. Read AC7's "the Doppler token is outside the exception" as "the token's reach is outside the exception".
