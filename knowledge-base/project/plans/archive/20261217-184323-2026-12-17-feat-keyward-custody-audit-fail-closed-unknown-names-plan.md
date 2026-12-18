---
title: "keyward custody audit: fail closed on unknown permission-group and role names"
date: 2026-12-17
slug: feat-keyward-custody-audit-fail-closed-unknown-names
branch: feat-one-shot-13783-keyward-custody-fail-closed
issue: 13783
closes: 13783
type: enhancement
priority: p2-medium
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
# Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).
lane: cross-domain
---

# keyward custody audit: fail closed on unknown permission-group and role names

## Enhancement Summary

**Deepened on:** 2026-12-17
**Sections enhanced:** 9 (Proposed Solution audit steps, the classification file, Docs and anchors,
Implementation Phases Phase 1, Guard Contract, Acceptance Criteria, Test Scenarios, Dependencies &
Risks, Sharp Edges)
**Agents used:** a verify-the-negative and post-edit self-audit pass, security-sentinel,
test-design-reviewer; attribution checks run inline (`gh issue/pr view`, `git merge-base
--is-ancestor`); jq semantics measured on jq 1.8.2 (Context7 quota was exhausted).

### Key Improvements

1. A refused name listing now exits 2 even with zero unknown names, and dispatch reads one `verdict`
   field with a default-2 `case`, so neither a 403 nor a jq error can reach a clean verdict.
2. Tests stop trusting copied constants: token groups are read from `keyward-mint.js` `SHAPES` and
   `infra/tokens.tf`, the real-file row covers the `roles` namespace and a stale variant that can
   fail, and every exit-2 row asserts its branch's message.
3. A `live_copy` helper makes the Guard 2 and file-absent rows real (fixture mode never calls
   `curl`, so an empty log proved nothing there).
4. Parse hardening: single JSON value, no optional jq operators on name paths, CI byte equality and
   printable-ASCII names, `(non-ASCII)` marking on unknown lines.

### New Considerations Discovered

- `set -e` is off inside `$(...)` and `if` conditions (measured), so every check in the fetch
  functions needs its own `|| die`.
- `CF_ACCOUNT_ID`'s `:?` is at the top level, not in `fetch_all`; the census test flags any new
  `$...account...`/`$...zone...` identifier.
- jq `has` is exact (prefix and case variants are false), array `contains(["Workers"])` is true by
  substring, `__proto__` is an ordinary key, and duplicate JSON keys keep the last value silently.
- The test's `DEPLOY` and `WATCH` fixtures do not match the real token groups.

## Overview

The keyward custody audit decides whether a Cloudflare holder can change the keyward Worker by matching
permission-group and role names against two hand-kept deny patterns. A name on neither pattern passes,
so a vendor rename or a new group is a silent pass. This plan replaces that with a three-way
classification (custody, known safe, unknown) held in a committed file, checked against the account's
live listings on every run, where an unknown name stops the audit with exit 2.

## Research Insights

### Premise Validation

- #13783 is OPEN; its draft PR #14322 is this branch (the collision pre-check's only PR hit). The
  pre-check also reported `test-all.sh` processes owned by another worktree
  (`feat-one-shot-14225-...`); they touch no keyward file and are unrelated.
- Epic #13620 is OPEN. O1 (#14249) and O3 (#14171) are OPEN and out of scope (operator-attended).
- Predecessor PR #13785 is MERGED (commit `f2a5765fa7`).
- **Stale premise:** the issue bullet "Record `total_pages` from page 1, and exit 2 if a later page
  reports a different value" is already on `main`. `fetch_all` pins both `total_pages` and
  `total_count` from page 1 (`if (( page == 1 )); then pages="$got"; count="$tc"`) and exits 2 on a
  later disagreement, and the test row "a page 2 that shrinks the page count exits 2" pins it. This
  plan descopes it as done and only re-uses `fetch_all` for the new paginated listing.
- **Stale premise:** "zone request-path products that run in front of the keyward custom domain".
  Since the ADR-341 amendment of 2026-12-09 (#13799) keyward has no custom domain and no zone: it is
  served only at `keyward.soleur-keyward.workers.dev` on a dedicated account. Cloudflare's zone
  products (Snippets, rules, routes) need a zone the account owns and cannot attach to
  `*.workers.dev`. The question becomes "which groups could add a zone or domain later", which the
  classification answers.
- Cited paths exist on `origin/main`: `apps/keyward/bin/keyward-custody-audit.sh`,
  `apps/keyward/bin/keyward-custody-audit.test.sh`, ADR-341.

### Property List

1. A permission-group or role name found on any holder (token policy, member role, member policy,
   user-group policy) that the committed classification does not class stops the audit (exit 2).
2. A name in Cloudflare's live listings that the classification does not class stops the audit
   (exit 2), even when no holder carries it.
3. A classified custody name on a non-allowed holder is flagged (exit 1); a classified safe name
   passes.
4. The exit-2 report names every unknown name in one run, so one PR classifies them all.
5. The decision on `Workers Tail Read` and on zone request-path groups is recorded and enforced by
   the classification, not by prose.
6. ADR-341 principle 5 states that unknown names fail closed.
7. (Already true on `main`) a listing that moves during the page walk exits 2.

### Cut List

- `total_pages` pin (issue bullet 1): property 7 is already bought by `fetch_all` on `main`
  (`f2a5765fa7`). Cut; no new code.
- A scheduled CI drift job comparing the file with the live keyward listing: buys property 2
  between deploys, but needs a standing credential on the keyward account, which ADR-341 refuses
  (the deploy token is never stored; the watch token has only Workers Scripts Read and Pages Read).
  Property 2 is bought at the point that matters, the deploy, by the audit itself. Cut.
- The two regexes `DANGER` and `DANGER_ROLE`: replaced by the file, not kept beside it (two copies
  of a guarded list disarm each other).
- Reading the deprecated `GET /roles` listing (plan-review, V4): property 2 for roles is not asked
  (ask 2 names the permission-group listing), held roles are bought by property 1, and an unheld role
  needs the founder to assign it, after which property 1 catches it. Cut.
- Deriving a page count from `total_count` when `total_pages` is absent (R14, cut by V3): loosens a
  pin on unmeasured documentation; the existing exit 2 already prints the shape it saw. Cut.
- Case-insensitive matching (V1): against an allowlist where unknown exits 2, folding case can only
  turn a stop into a pass; `keyward-mint.js` already resolves groups by exact name. Cut, with its
  case-collision and case-duplicate checks.
- A paste fragment, per-listing `entries=N` lines and a source cap in the exit-2 report (V8): the
  one-line-per-name report already carries everything the classification PR needs. Cut.
- Pre-seeding the file from `keyward-mint.js`'s in-page listing (V18): edits a sha256-pinned file
  that runs in the KEK-custody dashboard session, covers only the token namespace. Cut.

### Relevant files

- `apps/keyward/bin/keyward-custody-audit.sh`: `fetch_all` (pagination with page-1 pins), the
  `DANGER`/`DANGER_ROLE` regexes, and the jq program that builds `report` (`def dangerous`,
  `def named`, `def list`, `def grants`).
- `apps/keyward/bin/keyward-custody-audit.test.sh`: `case_` fixture harness
  (`KEYWARD_AUDIT_FIXTURE_DIR` with `tokens.json`, `members.json`, `user_groups.json`), the fake
  `curl` on `PATH` whose URL regex accepts `(tokens|members|iam/user_groups)` only, and the
  anti-vacuity floor `EXPECTED=60` directly above its `if` (the `scripts/guard-vacuity-floor.test.sh`
  slicer needs that shape; the file is in `PROMOTED_FILES`).
- `apps/keyward/bin/keyward-admin.ts`, block `console.error("== custody audit")`: passes an explicit
  env (`PATH`, `HOME` = fresh 0700 dir, `CF_AUDIT_TOKEN`, `CF_ACCOUNT_ID`,
  `KEYWARD_ALLOW_TOKEN_IDS`, `KEYWARD_CUSTODIANS_FILE`), so fixture variables cannot reach
  production; maps exit 1, 78 and "other" to `AdminError` messages.
- `apps/keyward/README.md` `## Custody` (the bullet "every deploy starts with
  `keyward-custody-audit.sh`" carries the exit-code meanings) and `## Deploy token lifecycle` (the
  `keyward-deploy-<yyyymmdd>` row).
- `apps/keyward/worker/test/account-census.test.js` scans `apps/keyward/bin/*.{ts,js,sh}` for 32-hex
  literals; a `.json` file is outside it, and the classification file carries no account id (its
  `source` names documentation URLs and a capture date only).
- `scripts/test-all.sh` registers the suite (`run_suite "apps/keyward/bin/keyward-custody-audit.test.sh"`);
  `scripts/suite-durations.tsv` measures it at about 2.4 s.
- `keyward-browser.sha256` pins only `keyward-mint.js` and `keyward-revoke.js`; this change does
  not touch it, and the deploy token's minted groups do not change (both listings are readable
  with Account API Tokens Read or Account Settings Read, which it already has, per the docs; not
  measured, R10).

### External facts (Cloudflare public docs, researched 2026-12-17)

- `GET /accounts/{id}/tokens/permission_groups`: one unpaginated array of `{id, name, category,
  is_selectable, scopes}`; Account API Tokens Read suffices.
  <https://developers.cloudflare.com/api/resources/accounts/subresources/tokens/subresources/permission_groups/methods/list/>
- `GET /accounts/{id}/iam/permission_groups`: paginated (`page`, `per_page` 5 to 50), items
  `{id, name, meta{deprecated, eol_at, label, scopes, ...}}`; Account Settings Read suffices. These
  are the names member policies and user-group policies carry.
  <https://developers.cloudflare.com/api/resources/iam/subresources/permission_groups/methods/list/>
- `GET /accounts/{id}/roles`: paginated, deprecated since 2026-07-21 with no end-of-life date;
  Account Settings Read suffices. Member objects still carry `roles[].name`. The audit does not read
  this listing (V4); role names are classified where members carry them.
  <https://developers.cloudflare.com/changelog/post/2026-07-21-account-role-api-deprecated/>
- `Workers Tail Read` is the only Tail group; no `Workers Tail Write`/`Edit` exists, so the current
  `DANGER` entry `Workers Tail (Write|Edit)` matches nothing. Tail Read can open a live tail without
  deploy rights; tail events carry request URL, method, headers, `cf`, console logs and exceptions,
  and no documented bodies. <https://developers.cloudflare.com/workers/observability/logs/real-time-logs/>
- `Observability Write` / `Workers Observability Write` can create a telemetry destination that
  exports a Worker's logs and traces to any URL; `Logs Write` creates Logpush jobs. Neither is on
  today's lists.
  <https://developers.cloudflare.com/api/resources/workers/subresources/observability/subresources/destinations/methods/create/>
- "Workers Editor" is both a permission group (deploys existing Workers) and an account role
  (Playground per the roles page), so roles and permission groups are classified in separate
  namespaces. <https://developers.cloudflare.com/fundamentals/manage-members/roles/>
- Snippets and other zone products need a proxied zone the account owns; `workers.dev` is
  Cloudflare-managed. <https://developers.cloudflare.com/rules/snippets/>,
  <https://developers.cloudflare.com/workers/configuration/routing/workers-dev/>
- Residual noted, not in scope: the docs list no `total_pages` in `result_info`; the audit relies on
  it and the live API returned it on 2026-12-08 for the holder listings (the measured empty-listing
  shape). A full `iam/permission_groups` page without it exits 2 and prints the shape it saw
  (`seen: {total_pages,total_count,results}`), which is the measurement a later scoped PR cites (V3,
  V10).

### Institutional learnings applied

- `2026-12-08-keyward-custody-audit-empty-listing-and-name-drift.md`: the deny list fails open by
  construction; mutants caught only by message need message assertions.
- `2026-12-08-keyward-slice-a-three-reds-to-diagnose-outside-the-diff-first.md`: keep `EXPECTED=`
  on the line directly above the floor `if`; run `scripts/guard-vacuity-floor.test.sh`.
- `2026-03-10-jq-generator-silent-data-loss.md`: a join of holder names to the file must yield an
  explicit unknown, never drop the name.
- `2026-11-03-fixture-fields-must-match-the-wire-shape-and-jq-coalesce-swallows-false.md`: no `//`
  defaulting on fields the classifier reads.
- `2026-08-13-every-guard-i-shipped-was-satisfiable-by-a-guard-that-asserts-nothing.md`: must-PASS
  rows that differ from the canonical input in a permitted way (a safe name, one name listed twice
  under two ids, an unknown resource-group name).
- `security-issues/2026-09-15-the-anchor-was-read-from-the-object-it-protects-...md`: the committed
  file is the guarded object; the live listing is the independent anchor for completeness.
- `2026-05-20-manifest-authoring-must-snapshot-live-state-not-plan-time-memory.md`: build the file
  from a recorded live listing with its source and date.
- `2026-10-12-a-denylist-of-tool-names-is-a-bypass-list-...md`: close the set and compare by equality.

### Functional overlap

`soleur:engineering:discovery:functional-discovery` queried three registries; no community skill or
agent classifies Cloudflare permission groups. Nothing installed.

## Research Reconciliation — Spec vs. Codebase

| Issue claim | Reality on `origin/main` | Plan response |
|---|---|---|
| "Record `total_pages` from page 1, and exit 2 if a later page reports a different value." | Done by #13785 (`f2a5765fa7`): `fetch_all` pins `total_pages` and `total_count` from page 1 and checks the distinct-id count. | Descoped as done. The new paginated IAM listing reuses `fetch_all` unchanged and inherits the pins. |
| "zone request-path products that run in front of the keyward custom domain, such as Snippets" | keyward has no custom domain and no zone since #13799; it runs on `workers.dev` only, and zone products cannot attach to `workers.dev`. | Re-scoped to "which groups could add a zone, a domain, a route or a request-path rule later": all classified custody (ruling T7). |
| "`Workers Tail (Write\|Edit)` matches no real group." | Confirmed: `Workers Tail Read` is the only Tail group. | Dead entry removed with the regexes; `Workers Tail Read` classified custody (ruling T5). |
| "Read Cloudflare's live permission-group listing once per run" (one listing) | There are three name vocabularies: token permission groups, IAM permission groups (member and user-group policies) and roles (deprecated API, still on members). The token listing is unpaginated and holds more than 50 entries, so it cannot go through `fetch_all`. | Read the two permission-group listings (T2, narrowed by V4); the token listing gets its own single GET; role names are classified from members only. |
| "The `fix-keyward-audit-empty-listing` branch adds them" | Merged as #13785. | No action. |

## Problem Statement

`keyward-custody-audit.sh` decides custody with two regexes. Its own comment says it: "A name on
neither list reads as harmless: see #13783 for failing closed on unknown names instead." The
predecessor fix found Cloudflare's newer Workers groups (`Workers Editor`, `Individual Workers
Admin/Editor`, `Workers Namespace Admin/Editor`, `Workers CI Write`, `Developer Platform
Admin/Editor`) missing from both lists, so a holder of any of them passed. The research for this plan
found more gaps of the same class: `Observability Write`, `Workers Observability Write` and
`Logs Write` (each can export the Worker's telemetry to any URL), `Snippets Write` and other zone
request-path groups, and a dead `Workers Tail (Write|Edit)` entry that matches nothing. A longer
list does not close the class: the next rename opens it again. Deploy custody is KEK custody
(README `## Custody`), and this must land before the first real key is enrolled and before slice C
removes the Doppler path.

## Proposed Solution

Rulings T1 to T12, R1 to R13 and V1 to V25 are in
`knowledge-base/project/specs/feat-one-shot-13783-keyward-custody-fail-closed/decision-challenges.md`.
Round 3 (V) amends earlier rulings: exact-string matching replaces case folding (V1, reversing the
case clauses of T4, R4 and R12), R14 is cut (V3), the roles listing is not read (V4, narrowing T2),
the exit-2 report is one line per name (V8, reducing R2), and stale is one line (V2, compacting R8).
Each step below cites the ruling it implements.

### The classification file

New file `apps/keyward/bin/keyward-custody-names.json` (T1):

```json
{
  "source": "Cloudflare published documentation, captured <YYYY-MM-DD>: https://developers.cloudflare.com/fundamentals/api/reference/permissions/ and <other docs URLs>",
  "permission_groups": { "custody": ["Workers Scripts Write", "..."], "safe": ["Workers Scripts Read", "..."] },
  "roles": { "custody": ["Super Administrator - All Privileges", "..."], "safe": ["Minimal Account Access", "..."] }
}
```

- **What the audit checks in the file (V6):** it parses; `permission_groups` and `roles` each hold
  `custody` and `safe` arrays of non-empty strings, so the lookups build; no exact name sits in both
  classes of one namespace. Anything else in the file is ignored by the audit. The check runs before
  the first request. A failure exits 2.
- **What CI checks in the file (V6, devex 6):** a canonical-form row in the test suite (never in the
  audit, so formatting can never block a deploy): exactly the top-level keys `source`,
  `permission_groups`, `roles`; `source` a non-empty string; each array sorted and unique; byte
  equality `cmp <(jq --indent 2 . "$f") "$f"` (which also rejects duplicate keys, since jq keeps the
  last one silently) plus the single-value check; every name matching `^[ -~]+$` with no leading or
  trailing space (a look-alike or invisible character cannot hide a custody name moved to safe). The README gives the one jq command that writes the
  canonical form. Every classification PR then diffs as one line per name.
- One `permission_groups` namespace covers token policies, member policies and user-group policies;
  `roles` is separate because "Workers Editor" names both a deploy-capable permission group and a
  Playground role (T1). The same exact name in both namespaces is allowed.
- **Matching is exact (V1).** Lookups are objects keyed by the exact name and tested only with `has`
  (never `contains`, `inside`, `index`, `test` or `ascii_downcase`). A case variant of a classified
  name is a different, unknown name and exits 2.
- **Policy** (recorded in the ADR-341 amendment; T5 to T8, R11, V13):
  - **custody:** anything that can deploy, edit, bind or route the Worker, mint tokens, manage
    members, edit Pages, write any zone or request-path product (`Zone Write`, `DNS Write`,
    `Workers Routes Write`, `Snippets Write`, rules, page rules, zone settings, custom domains),
    read or redirect the Worker's runtime telemetry (`Workers Tail Read`, Workers Observability
    Read/Write, `Observability Write`, `Logs Read`, `Logs Write`), or read, write, export or delete
    Durable Object storage or any Workers storage the Worker binds (the KEK lives in `KeywardDO`
    storage). Role-shaped names that member and user-group policies carry as permission groups
    (`Administrator`, `Super Administrator - All Privileges`, `Domain Administrator`) are custody in
    `permission_groups` too.
  - **safe:** reads that expose neither secrets, runtime telemetry nor Durable Object data.
    `Workers Scripts Read` and `Pages Read` (the watch token holds exactly these two and must never be
    flagged), `Account API Tokens Read` and `Account Settings Read` (the deploy token's read groups),
    zone read groups, billing and analytics. Reading Worker source is safe: the source is public in
    this repository and carries no secret.
  - Durable Object *namespace* listing (metadata, which `Workers Scripts Read` returns per
    `apps/keyward/infra/tokens.tf`) is not storage access, so the watch token stays safe.
  - **roles:** custody unless Cloudflare documents that the role grants none of the custody
    capabilities (T8). `Minimal Account Access` and Billing roles are safe, and Analytics is custody (RV5, amended at review); the role
    `Workers Editor`, `Administrator Read Only` and `Developer Platform Admin/Editor` are custody.
- **Fast-unblock rule (R3, V13):** any unknown name may be added to `custody` with no research,
  because that can only narrow access. A move to `safe` needs T8's documentation standard and a cited
  Cloudflare source in the PR; a Cloudflare rename of a watch-token or deploy-token group goes to
  `safe` with the rename's changelog as the cited source. A name held by a non-allowed holder flags
  that holder once it is custody (exit 1): narrow the holder or name the member in custodians first.
  The README, the ADR amendment and the exit-2 tail all say so.
- **Population (T9, R10):** from Cloudflare's published permission-group and role documentation plus
  every name the script and tests cite today. `source` names only the documentation URLs and the
  capture date: no account id and no claim of a live read. No live read of any Cloudflare account by
  an agent. The production file holds only names from recorded sources (R11); test rows that use
  placeholder names carry their own fixture `names.json`.

### The audit (`keyward-custody-audit.sh`)

Order of checks (R1, V14a): xtrace refusal (78), then `CF_ACCOUNT_ID`, then the file, then the
fetches, then the structural checks (including "every allowed token id is in the token listing"),
then classification, then the name-dependent checks.

1. **Locate the file** at `$HERE/keyward-custody-names.json`, with
   `HERE="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)" || die "..."`. In fixture
   mode only, `$KEYWARD_AUDIT_FIXTURE_DIR/names.json` replaces it when present (T10). No environment
   variable names the file: `keyward-admin.ts` passes an explicit env allowlist, so a deploy reads
   only the merged file.
2. **Exit 2 on every new failure, never 1 (V12).** Every jq, `cat` or read call on a new path ends in
   `|| die "<path or endpoint>: ..."`, for two reasons: a bare failure exits 1 under `set -e`, which
   `keyward-admin.ts` reports as "flagged holders"; and `set -e` is OFF inside `$(...)` and inside an
   `if` condition (measured: `x="$(false; echo after)"` sets `x=after`, even with
   `inherit_errexit`), so a bare check inside `fetch_one`, `fetch_all` or the partial-report capture
   does nothing. Every `: "${VAR:?...}"` (today `CF_ACCOUNT_ID` at the top level of
   `keyward-custody-audit.sh` and `CF_AUDIT_TOKEN` inside `fetch_all`, live mode only) becomes
   `[[ -n "${VAR:-}" ]] || die "..."`, because `:?` exits 1. No `local v=$(...)`: declare, then
   assign with `|| die` (`local` masks the failure to 0).
   **Fixture mode is decided once** at the top of the script; the same flag selects the fixture
   fetches and the `names.json` override. After the xtrace check, `KEYWARD_AUDIT_FIXTURE_DIR` and
   `CF_AUDIT_TOKEN` both set exits 2 (a stale exported fixture variable can never print a clean
   verdict while a live credential is loaded); `case_` runs with `env -u CF_AUDIT_TOKEN`.
3. **Validate the file** (V6) before any request: exactly one JSON value
   (`jq -n '[inputs] | length == 1' "$f" || die ...`, since jq accepts a stream of objects), then the
   lookups build, then no overlap.
4. **Read the two name listings** (T2 narrowed by V4):
   - `tokens/permission_groups` through a new `fetch_one`: one GET with the same hardened `curl`
     argv as `fetch_all` (`--disable --noproxy '*' --proto '=https' -sS --fail-with-body
     --max-time 30`, auth header from a process substitution) and no query string. It requires
     `success == true` and an array `result`, and fails when `result_info.total_pages` or
     `result_info.page` is present and not 1, or `total_count` or `count` is present and unequal to
     the raw result length (R6). Fixture: `token_permission_groups.json`.
   - `iam/permission_groups` through the unchanged `fetch_all` (page-1 pins, distinct-id check;
     V3). Fixture: `iam_permission_groups.json`.
   - Each listing must be non-empty (R5) and every item must carry a non-empty string name (the
     `named` message reads `listing <endpoint> item <id>`).
   - **Partial report (devex 3):** a failure on either name listing (refusal, unreadable page, empty,
     nameless or non-object item) does not stop the run at once. The run records it, classifies
     everything it did read, prints the unknown report headed by
     `custody-audit: partial report (listing <endpoint> unreadable: see the custody-audit line above)`
     (the header points at the `die`-style line already printed; stderr is never captured into a
     variable or a temp file), and exits 2 **whenever the listing-failure list is non-empty, even with
     zero unknown names**. A refusal
     also names the remedy (V17): "the deploy token lacks a read group: a keyward-mint.js deploy-group
     change with the keyward-browser.sha256 re-pin, in its own PR (README, Deploy token lifecycle)".
     Holder-listing failures (`tokens`, `members`, `iam/user_groups`) still exit 2 at once, as today.
5. **Structural checks stay first:** nameless group or role, missing arrays, a member with neither
   roles nor policies, empty members, and the allowed-token id presence check (V14a).
6. **Classify** in its own jq pass, before any name-dependent check (R1). Names come from exactly
   these paths (V11), and nowhere else:
   - listings: `.result[].name` (namespace `permission_groups`);
   - tokens, members and user groups: `.policies[].permission_groups[].name` (namespace
     `permission_groups`), deny policies included;
   - members: `.roles[].name` (namespace `roles`).
   `resource_groups[]` and token `resources` are never classified (resource names are user-chosen
   labels, not permissions). Every name path reuses the existing strict `list()`/`named()` accessors
   and uses no `?`, `//`, `objects`, `strings`, `values` or type-`select` on the path or its parents:
   each silently drops a malformed item (measured: `[null] | .[] | .name?` yields `null`, rc 0). Holder scope (R7): disabled and expired tokens, allowed tokens and named
   custodians are classified; rejected and removed members stay unread, as today.
7. **Unknown report (exit 2)** (R2 as reduced by V8, V16). When the unknown set is non-empty, print to
   stderr, then exit 2:
   - one line per (namespace, name), deduped and sorted:
     `custody-audit: unclassified <namespace> name <tojson name> (seen in: <sources>)`, sources
     `listing:<endpoint>`, `token:<id>`, `member:<id>`, `group:<id>` (ids rendered with `tojson`), all
     of them, sorted, each marked `(allowed)` when it is an allowed token or a named custodian; the
     line ends `(non-ASCII)` when the name holds any code point outside 32 to 126 (a bidi or
     look-alike name cannot then pass as a known one in a paste);
   - the remedy: "add each name to `custody` (no research needed), or to `safe` only with a cited
     Cloudflare source (ADR-341 amendment 2026-12-17). A name held by an unmarked source will FLAG
     that holder once classified custody (exit 1): narrow it or name the member in custodians first";
   - `custody-audit: no holder verdict rendered`. No `FLAG`, `ok`, stale or summary line prints on
     this run.
   - **Dispatch (security review):** the classification jq pass emits one `verdict` field
     (`unknown` \| `flag` \| `clean`); bash reads it with `v="$(jq -er '.verdict' <<<"$report")" ||
     die ...` and dispatches with `case "$v" in clean) exit 0;; flag) exit 1;; *) exit 2;; esac`. Never
     `if jq -e ...; then`, which reads a jq error as "false". The listing-failure list forces
     `unknown`.
8. **Flag** as today, with `dangerous` replaced by `has` in the namespace's custody lookup, and the
   token and user-group names on `FLAG` lines rendered with `tojson` (today they print raw
   user-chosen strings, so a `\r` or ANSI escape can overwrite a line; pre-existing, not fail-open). The
   "allowed token carries a custody group" proof runs after classification; its message becomes
   "carries no permission group classified custody (misclassified in keyward-custody-names.json, or
   names not parsed)".
9. **Stale** (T3, R8 as compacted by V2): `permission_groups` names classified in the file but absent
   from both listings and from every holder. When there are any, one stdout line after the `FLAG`
   lines: `stale permission_groups: <tojson sorted array>`. Roles get no stale check (no roles
   listing). Stale never changes the exit code and never prints on an exit-2 run.
10. **Summary line** on exit 0 and 1 only (V7):
    `scanned tokens=N members=N user_groups=N flags=N stale=N`.
11. Delete `DANGER` and `DANGER_ROLE`, and rewrite the header comment so it lists no permission names
    and no longer says "Names are matched case-insensitively".

### `keyward-admin.ts`

Keep the exit-code-only mapping and the current exit-2 prefix `custody audit exit ${status}: it could
not measure custody`. Move the message into a named helper beside the file's other repair helpers
(`inFlightRepair`, `ackRefusedNext`; they sit far apart, so "alongside" means the same module-level
style, not an adjacent line) rather than one long template literal. Text (R9, TS review,
devex 8), reusing the file's existing "update this checkout to origin/main" wording:

> custody audit exit N: it could not measure custody, so nothing was checked. If
> "custody-audit: unclassified" lines are above, paste them into a session that prepares the
> classification PR for apps/keyward/bin/keyward-custody-names.json; check every name went to
> custody, merge, then update this checkout to origin/main. Otherwise fix the API, token scope or
> listing it names. Then revoke this attempt's tokens with keyward-revoke.js, mint a new deploy token
> and re-run (README, Custody; Deploy token lifecycle).

`apps/keyward/worker/test/admin-cli.test.js` is edited unconditionally (test first): the exit-2 row
asserts the prefix, `keyward-custody-names.json` and `keyward-revoke.js`; a new row asserts an exit
code other than 1, 2 and 78 (for example 127) still renders `custody audit exit 127: it could not
measure custody`.

### Docs and anchors

- ADR-341: principle 5 gains "Unknown permission-group or role names fail closed (exit 2)."; a new
  `## Amendment 2026-12-17: custody names fail closed (#13783)` records the policy (T1 to T8, R11,
  V13), exact matching (V1), the fast-unblock rule (R3), the two emergency branches (V15), and the
  residuals: custodians' own user tokens stay unlisted (#13784); the audit runs only at deploy; role
  names are checked only where held (V4), and if Cloudflare drops `roles` from member objects the
  structural "neither roles nor policies" check still exits 2 (V19); resource-group and `resources`
  scope is ignored, so a narrowed custody grant still flags (V11); any later page-count fallback is
  scoped to name listings and needs end-of-walk evidence not derived from `total_count` (V10); the
  U1 reopen trigger (two consecutive attended deploys that each exit 2 only on names Cloudflare added
  since the last reconciliation); an unpaginated `tokens/permission_groups` response truncated with no
  `result_info` at all is undetectable (R6 checks only fields present), and held names still catch
  what a holder carries. Frontmatter `amended_by` gains the #13783 entry.
- README `## Custody`: replace "Names match case-insensitively." and rewrite the audit bullet:
  three-way classification, the file, exact matching,
  exit 2 for unknown names, the one `stale` line (no action needed; pruning a non-floor stale name is
  safe because a returning name is unknown; a floor name is never pruned for being stale; a rename of
  a floor group adds the new name to custody and swaps it into the test floor array in the same PR),
  the fast-unblock rule, the recovery cycle, paste only the `custody-audit:` lines (they carry token
  and member ids) into a session, the classification PR body, commit messages and `source` carry
  names only (never the `seen in` sources), and the canonical-form jq command. The two emergency branches
  (V15): "Suspected custody compromise: `lock --lock-key`." and "Blocked keyward fix (availability):
  put the custody-only classification in the fix PR itself; never lock for this (after slice C a lock
  stops git-data unlock for every user)." The post-slice-C break-glass "fresh deploy" text notes the
  audit runs there too, and that a custody-only classification PR is safe to merge under incident
  pressure.
- README `## Deploy token lifecycle`: the row naming what a refusal means lists both name listings
  (V17).
- README enrollment and slice C text (devex 5, R13): "first production enrollment and slice C wait
  until a deploy's audit exits 0; the receipt is that run's `scanned ...` summary line plus the
  deployed commit SHA."
- `.github/CODEOWNERS`: `/apps/keyward/bin/keyward-custody-names.json @deruelle`, beside the keyward
  host rows, with the same "documentation only until branch protection requires code-owner review"
  caveat those rows carry.

## Implementation Phases

### Phase 1: Tests first (RED)

1. Extend `case_` in `keyward-custody-audit.test.sh` to write `token_permission_groups.json`,
   `iam_permission_groups.json` and an optional `names.json`. Default listings (V14c): a baseline
   (the names the `DEPLOY`, `WATCH` and `OWNER` fixtures use, plus one IAM baseline name) joined with
   the case's holder names, so R5 does not break existing exit-0 rows. **Holder-site unknown rows
   write listings that leave the unknown name out** (held but unlisted), so only the holder check
   can catch it. `case_` gains several required substrings plus a `NOT=` list of forbidden ones, and
   runs with `env -u CF_AUDIT_TOKEN`. Every exit-2 row asserts the message of the branch it targets,
   not only `rc=2`: with partial reports and `|| die`, almost every failure exits 2.
1a. **`live_copy <names-file|absent>`** (test-design review): copies `keyward-custody-audit.sh` into
   `$T/lc.N/`, places the given file beside it as `keyward-custody-names.json` (or none), and runs it
   in live mode with the fake `curl` on `PATH`. Every Guard 2 row, the file-absent row and the
   unset-`CF_ACCOUNT_ID` row run through it, asserting `rc==2`, an empty `$FX/log`, and a message
   naming the file and the defect. (In fixture mode `curl` is never called, so "empty log" there
   proves nothing; and the production path is `$HERE`-relative, so "file absent" needs a copy.)
   Live-mode rows read the production file, so their listing and holder names come from it via jq or
   they run through `live_copy`.
2. **The real-file row generates its fixtures from `apps/keyward/bin/keyward-custody-names.json`
   with jq at test time** (devex 1): listings from `.permission_groups.custody + .permission_groups.safe`
   only; one member per `roles.custody` name (each a named custodian) and one per `roles.safe` name
   (not a custodian); expect exit 0 and `flags=0`. A stale variant drops one generated name from both
   listings and asserts `stale=1` and `stale permission_groups: ["<that name>"]` (`stale=0` alone is
   true by construction). No committed fixture copies the file and no count of its names appears as a
   literal, so a classification PR is JSON-only.
2a. **`real_file_checks <path>`** wraps every file check: canonical form, floor, no placeholder
   names, token groups (2b), and the real-file audit run. It runs on the committed file and on a copy
   with a made-up custody name inserted by the README's canonical jq command (the test reads that
   command from the README rather than restating it); both must pass.
2b. **Token groups read from source** (test-design review): a row extracts the `rehearsal`,
   `deploy` and `minter` arrays from `SHAPES` in `apps/keyward/bin/keyward-mint.js` and the watch
   token's groups from the URL-encoded `name` values of the
   `cloudflare_account_api_token_permission_groups_list` data blocks in
   `apps/keyward/infra/tokens.tf` (`Workers%20Scripts%20Read`, `Pages%20Read`), and asserts every
   `* Read` name is in `permission_groups.safe` and every other name is in `custody`. A control row
   runs the same check on a copy with one mint group renamed and must fail naming it. (The test's
   `DEPLOY` fixture holds `Workers Scripts Write` and `Workers Routes Write`, not the real deploy
   groups, and `WATCH` holds only `Workers Scripts Read`; they are not the source of truth.)
3. Rows using names absent from the real file (`Analytics` as a permission group, `Workers Routes Read`, `Workers CI Read`,
   `Developer Platform Content Read-Only`, `Domain DNS`) get a fixture `names.json` (R11), never an
   entry in the production file. (Superseded at review, PAT-1 and PAT-7: `Workers Routes Read`,
   `Workers CI Read` and `Domain DNS` are real Cloudflare names and are now in the production file.
   `Domain DNS` is a custody role.)
4. Update the two ad-hoc rows (`$T/broken`, `$T/nogroups`) and the live fixture set `$FX` to write
   the two listing fixtures, and assert their messages, not only `rc=2`.
5. Extend the fake `curl` URL regex (today `(tokens|members|iam/user_groups)\?per_page=50&page=N`
   with fixture file `${BASH_REMATCH[1]//\//_}.${BASH_REMATCH[2]}.json`): `tokens/permission_groups`
   with no query string gets its own filename rule (`tokens_permission_groups.json`), and
   `iam/permission_groups?per_page=50&page=N` joins the paged rule. `fetch_one` keeps the fake's exact
   12-argument shape, the no-query URL as argument 12. The fake logs the URL before any check, so the
   live row asserts `grep -cxF "https://api.cloudflare.com/client/v4/accounts/$ACCT/tokens/permission_groups"
   "$FX/log"` equals 1 (V14d: assert through the log, not an exit code). An instrument row calls the
   fake directly with the full argv and `?per_page=50&page=1` on `tokens/permission_groups` and
   asserts a non-zero exit with its refusal line. Add a refusal mode (curl exit 22, body
   `{"success":false,"errors":[{"code":9109}]}`) per endpoint.
6. Flip `case-variant-role-flagged` and `case-variant-group-flagged` (under the
   `# --- case-insensitive names ---` header in `keyward-custody-audit.test.sh`) from exit 1 `FLAG` to
   exit 2 `unclassified`, and rename the header (V1).
7. Add the rows in `## Test Scenarios`, and the canonical-form row (V6).
8. Raise `EXPECTED=60` to the new passing-row count, with the literal on the line directly above its
   `if`. Add a comment at the floor array: adding a floor name edits the array, the floor count, and
   `EXPECTED` if a row is added.
9. Run the suite: the new rows fail against the current script. Record each row's expected failure
   reason; the floor, canonical-form and real-file rows fail on `main` only because the file does not
   exist yet, and the admin-cli exit-127 row already passes (it pins the helper refactor and also
   asserts a recovery-text fragment). The admin-cli exit-2 row asserts sentence fragments (for example
   `check every name went to custody`), not bare tokens a negated sentence would also satisfy.

### Phase 2: The classification file

1. Build `keyward-custody-names.json` from the published documentation (T9, R10) under the policy
   above, recording URLs and the capture date in `source`, in canonical form.
2. The custody floor must be present (T10, R11, V13): permission groups `Workers Scripts Write`,
   `Workers Editor`, `Workers Admin`, `Account API Tokens Write`, `Account Settings Write`,
   `Pages Write`, `Workers Tail Read`, `Workers Observability Write`, `Observability Write`,
   `Logs Write`, `Zone Write`, `DNS Write`, `Workers Routes Write`, `Snippets Write`,
   `Administrator`, `Super Administrator - All Privileges`, `Domain Administrator`; roles `Super
   Administrator - All Privileges`, `Administrator`, `Workers Editor` (20 pairs), plus each
   Durable Object storage group found in the published list at population time. If none is
   published, the ADR amendment records that, and the floor stays at 20.
3. `Workers Scripts Read` and `Pages Read` must be in `permission_groups.safe` (watch token), and
   `Account API Tokens Read` and `Account Settings Read` too (deploy token's read groups).

### Phase 3: The audit (GREEN)

Implement `## Proposed Solution` audit steps 1 to 11. Keep every existing exit-2 path. Run the suite
until green, then `bash scripts/guard-vacuity-floor.test.sh` (the suite is in `PROMOTED_FILES`).

### Phase 4: Caller, docs, ADR, ownership

1. `admin-cli.test.js` rows first, then the `keyward-admin.ts` helper; run the keyward worker tests
   that include `admin-cli.test.js` and `account-census.test.js`.
2. README `## Custody`, `## Deploy token lifecycle`, enrollment and slice C text; ADR-341 principle 5,
   amendment and frontmatter; CODEOWNERS row.

### Phase 5: Verify

`bash apps/keyward/bin/keyward-custody-audit.test.sh`, `bash scripts/guard-vacuity-floor.test.sh`,
the keyward worker tests covering `admin-cli.test.js` and `account-census.test.js`,
`bash plugins/soleur/test/c4-count-parity.test.sh`, `npx markdownlint-cli2` on the changed markdown,
and CI's required `test` check on the pushed head. Re-measure the suite and update its row in
`scripts/suite-durations.tsv` (about 2.4 s today; estimate 4 to 5 s).

### Phase 6: Ship-time follow-through (R13, devex 4 and 5)

1. Post an unchecked precondition comment on #14171 (O5, first production enrollment) and on Epic
   #13620 (which tracks slice C; no separate slice C issue exists): both wait until a keyward deploy's
   audit exits 0, cited by that run's `scanned ...` summary line and the deployed commit SHA.
2. Comment on #14249 (O1): the first attended deploy after this merge is expected to exit 2 once,
   with an example `custody-audit: unclassified ...` line and the recovery cycle; two cycles if a
   name listing is refused.

## Files to Edit

- `apps/keyward/bin/keyward-custody-audit.sh`
- `apps/keyward/bin/keyward-custody-audit.test.sh`
- `apps/keyward/bin/keyward-admin.ts` (the exit-2 message helper)
- `apps/keyward/worker/test/admin-cli.test.js` (exit-2 assertion and a new other-code row)
- `apps/keyward/README.md` (`## Custody`, `## Deploy token lifecycle`, enrollment and slice C text)
- `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md`
- `.github/CODEOWNERS`
- `scripts/suite-durations.tsv` (the suite's re-measured row)

## Files to Create

- `apps/keyward/bin/keyward-custody-names.json`

## Open Code-Review Overlap

1 open scope-out touches these files: #3321 (CODEOWNERS coverage for the
`knowledge-base/project/learnings/` subtree). **Acknowledge:** different concern (learnings
ownership); this plan adds one unrelated row and leaves #3321 open.

## Alternative Approaches Considered

| Approach | Why not |
|---|---|
| Extend the two regexes again | Fails open on the next rename by construction; the issue exists to end this. |
| Classify only names seen on holders (no live listing) | Misses a new group until someone holds it; the issue asks for the stop "even before anyone holds it". |
| Block only on held unknowns, report listing-only unknowns (advisor) | Contradicts the issue's stated direction; the CTO found no technical reason to override it (U1). Recorded as an `operator (scope)` row. |
| Separate token and IAM namespaces | Doubles the file; a shared namespace can only tighten a name (T1). |
| Read only the token permission-group listing (V5) | The IAM listing is the only check independent of the holder parse for member and user-group policies; rejected. |
| Read the deprecated roles listing | Books a deploy outage on a date Cloudflare picks; held roles are already classified (V4). |
| Case-insensitive matching | Can only turn a stop into a pass under fail-closed (V1). |
| Derive a page count from `total_count` (R14) | Loosens a pin on unmeasured docs; a too-small `total_count` hides a truncated walk (V3, V10). |
| Exit 2 on stale entries | Blocks deploys whenever Cloudflare retires a group, protecting nothing (T3). |
| A scheduled CI drift job against the live keyward listing | Needs a standing keyward-account credential, which ADR-341 refuses. Cut. |
| Populate or measure through the founder's keyward dashboard session, or a main-account ops token | The session is KEK custody; the ops-token read is outside the agent credential rules and measures the wrong token (T9, R10). |
| Pre-seed from `keyward-mint.js`'s in-page listing | Edits a sha256-pinned file in the KEK-custody session and covers the token namespace only (V18). Flips if two consecutive first-attempt deploys each exit 2 only on token-namespace names. |
| A `--list-unclassified` mode | Duplicates the exit-2 report outside the gate's control flow (T9). |

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-341 (T12): principle 5 gains "Unknown permission-group or role names fail closed (exit
2)."; a dated amendment records the classification policy, exact matching, the fast-unblock rule, the
emergency branches and the residuals listed under `### Docs and anchors`. No new ADR.

### C4 views

No C4 change. Checked at plan time against `model.c4`: the founder (external human actor),
Cloudflare (external system holding keyward on the dedicated account) and the edge `founder ->
cloudflare "Operates keyward on its dedicated account (ADR-341): the attended Terraform deploy ..."`,
which is where the audit's read-only GETs travel, are already modeled. The change adds no actor,
system, container, data store or access relationship, and moves no count `model.c4` embeds.
`plugins/soleur/test/c4-count-parity.test.sh` runs in Phase 5.

### Sequencing

The ADR amendment lands in this PR and describes the shipped state.

## User-Brand Impact

- **If this lands broken, the user experiences:** in the fail-open direction, a Cloudflare holder of
  a new or unlisted group (for example a Workers Observability destination writer, or a Workers group
  Cloudflare adds next month) passes the custody audit, and the deploy proceeds while that holder can
  redeploy keyward or export its telemetry; once keys are enrolled, that holder can read the KEK that
  unlocks the git-data volume holding every user's repositories. In the fail-closed direction, an
  attended keyward deploy stops with exit 2 until a classification PR merges. That exposes nothing
  (confidentiality), but after slice C, when git-data unlocks only through keyward, a blocked keyward
  fix extends any git-data unlock outage for every user by the time one classification PR takes to
  merge (availability). The fast-unblock rule (R3) keeps that to one JSON-only PR, which can ride in
  the fix PR itself (V15). Residual: that unblock needs GitHub to be able to merge, because deploy
  requires HEAD to equal `origin/main`. (Amended at review, UI-2: an unknown name costs one JSON-only
  PR, but a response-shape failure costs a reviewed code PR to `keyward-custody-audit.sh`. Those are a
  member without a `roles` array (RV1), a `result_info` that does not cover the listing, or a missing
  page count. If Cloudflare drops the deprecated `roles` field from member objects, every deploy
  stops until that code PR merges, and after slice C that extends any git-data unlock outage for the
  time a reviewed code PR takes.)
- **If this leaks, the user's data is exposed via:** a deploy of altered Worker code that reads every
  label's KEK, which derives the LUKS passphrase of the git-data store (users' private repositories),
  a telemetry destination that exports the Worker's logs and traces, or a Durable Object storage
  reader.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** one missed custody holder after enrollment exposes every
  user's repository data at once, so a single incident is brand-ending; the change itself only
  tightens an attended, pre-enrollment gate.

CPO sign-off is required at plan time (`requires_cpo_signoff: true`) and was given with conditions
(see `## Domain Review`); `soleur:engineering:review:user-impact-reviewer` runs at review time.

## Observability

The audit is an attended deploy step whose verdict is its exit code and its stdout/stderr in the
founder's terminal; it has no daemon or cron, and this change adds no production process.

```yaml
liveness_signal:
  what: "keyward-admin deploy prints `== custody audit`, then either the summary line `scanned tokens=N members=N user_groups=N flags=N stale=N` (exit 0 or 1) or `custody-audit: no holder verdict rendered` (exit 2) on every attended deploy"
  cadence: "per attended deploy"
  alert_target: "the founder's terminal; a non-zero exit stops the deploy (AdminError)"
  configured_in: "apps/keyward/bin/keyward-admin.ts (deployCore, `== custody audit`)"

error_reporting:
  destination: "stderr of keyward-admin deploy; no Sentry (the audit runs only on the founder's machine, and ADR-341 keeps the deploy token off every shared surface)"
  fail_loud: "exit 2 with one `custody-audit: unclassified <namespace> name ...` line per unknown name (or a `partial report` header naming the unreadable listing), the remedy and `no holder verdict rendered`, then keyward-admin's `custody audit exit 2: it could not measure custody` AdminError with the recovery cycle"

failure_modes:
  - mode: "Cloudflare adds or renames a permission group or role"
    detection: "the next deploy's audit reads the live listings or the holder, finds the name unclassified, exits 2 and names it"
    alert_route: "deploy refuses; the founder sees the names, their holders and the file to edit"
  - mode: "the classification file is malformed or contradicts itself"
    detection: "jq validation before any request; exit 2 naming the key or name; CI's canonical-form and real-file rows fail first"
    alert_route: "CI required check; at deploy, deploy refuses"
  - mode: "a custody name is moved to safe or deleted in a PR"
    detection: "the custody-floor check in keyward-custody-audit.test.sh goes red in CI's test-scripts job"
    alert_route: "CI required check on the PR"
  - mode: "a name listing is refused, empty, truncated or unreadable"
    detection: "a partial report naming the endpoint, Cloudflare's error and the remedy, then exit 2"
    alert_route: "deploy refuses"

logs:
  where: "the founder's terminal scrollback for the deploy; GitHub Actions logs for the test suite"
  retention: "terminal session; GitHub Actions log retention for CI"

discoverability_test:
  command: "jq -r .source apps/keyward/bin/keyward-custody-names.json"
  expected_output: "developers.cloudflare.com"
```

The probe's output contains `developers.cloudflare.com` (a substring of the `source` sentence).

## Guard Contract

### Guard 1 — unknown names fail closed

**Property.** No run of the audit exits 0 or 1 while any permission-group or role name it read (from
a name listing or from any holder) lacks a class in the committed file.

**Assembly.** One chokepoint: the classification jq pass that every name flows through before any
name-dependent check. Its inputs are exactly: `.result[].name` of `fetch_one tokens/permission_groups`
and `fetch_all iam/permission_groups`; `.policies[].permission_groups[].name` of every token
(disabled, expired and allowed included), member and user group, deny policies included; and
`.roles[].name` of every member. `resource_groups[]` and token `resources` are not inputs. The exit-2
branch on a non-empty unknown set sits before the "carries custody" proof and before the flag render.
A failure to read a name listing also exits 2 (partial report).

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Default an unmatched name to `safe` in the lookup (`// "safe"`) | RED (unknown-holder rows) |
| 2 | Drop the exit-2 branch on a non-empty unknown set (dispatch) | RED (every unknown row) |
| 3 | Report only the first unknown | RED (two-unknowns row asserts both names) |
| 4 | Skip the listing names (classify holder names only) | RED (one unknown-unheld row per listing) |
| 5 | Skip holder names (classify listing names only) | RED (held-but-unlisted rows) |
| 6 | Skip member policy names, user-group names, deny policies, disabled or expired tokens, allowed tokens, or custodian members | RED (one held-but-unlisted row each) |
| 7 | Classify roles in the `permission_groups` namespace | RED (fixture row: a role name present only in `permission_groups.safe`, held as a member role, expects exit 2) |
| 8 | Evaluate flags before unknowns | RED (unknown plus flagged holder row expects exit 2 and no FLAG line) |
| 9 | Check only `.result[0]` of each listing | RED (known-then-unknown rows in both listings) |
| 10 | Run the "carries custody" proof before classification | RED (renamed deploy-token group row expects `unclassified`, not `names not parsed`) |
| 11 | Test membership with `contains`, `test` or `ascii_downcase` | RED (holder name `Workers` exits 2; case-variant row exits 2) |
| 11b | Look up token-policy names in the `roles` namespace | RED (a name only under `roles.*`, held in a token policy, expects `unclassified permission_groups`) |
| 12 | Walk names recursively (`.. \| .name?`) | RED (must-PASS row with an unknown resource-group name expects exit 0) |
| 13 | Treat a refused name listing as empty and continue to a verdict | RED (refusal rows with every other name classified expect exit 2, `partial report`, `no holder verdict rendered` and no `scanned` line) |
| 14 | Dispatch with `if jq -e ...` so a report that fails to parse reads as clean | RED (row with a holder whose `permission_groups` is `null` expects exit 2) |
| 15 | Read name paths with `?`, `objects`, `strings` or a type-`select` (malformed items dropped) | RED (listing `result: [null]`, `["Workers Scripts Write"]`, `[5]`; policy `permission_groups: [null]`) |
| 16 | Test membership with `startswith` or `$holder \| test($classified)` | RED (holder `Workers Scripts Write (legacy)` exits 2) |

**Harness rows.** The real-file row (listing fixtures generated from the committed file at test
time, only allowed holders) must exit 0 with `stale=0`; with the wrong file every listed name is
unknown, so exit 0 proves the real file was read. Must-PASS non-canonical rows: a safe name held by a
non-allowed token, one exact name listed twice under two ids, an unknown resource-group name, a stale
entry, and an appended custody name in a copy of the real file; each exits 0.

**Anchor.** The file and the guard live in one repository, so one PR can weaken both. What must also
move: the custody-floor check (same repository, so consistency, not integrity), the CODEOWNERS row
(documentation until branch protection requires code-owner review), and the live Cloudflare listings,
which no PR controls: a name deleted from the file but still listed is unknown at the next deploy.
Deploy runs only merged `origin/main` with a clean tree, so only reviewed bytes are read.

### Guard 2 — classification file integrity

**Property.** The audit refuses (exit 2), before any request, any classification file whose lookups
cannot be built or that gives one exact name two classes in one namespace.

**Assembly.** One jq validation block run on the file before the first `curl`; inputs are the fixed
path or, in fixture mode only, `names.json`. Formatting and key-set checks are CI-only (V6) and are
not part of this guard.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Skip the custody/safe overlap check | RED (overlap row) |
| 2 | Skip validation entirely (dispatch) | RED (invalid-JSON row expects exit exactly 2 and an empty fake-curl log) |
| 3 | Validate `permission_groups` only, not `roles` | RED (overlap-in-roles row, after a compliant first namespace) |
| 4 | Accept a non-string or empty element | RED (number row; empty-string row) |
| 5 | Accept a stream of two JSON values | RED (two-object file row via `live_copy`) |

### Guard 3 — custody floor

**Property.** Every name in the floor list stays in `custody` of its namespace in the committed file.

**Assembly.** A test-file array of `(namespace, name)` pairs (20, plus any Durable Object storage
group added in Phase 2) checked against the real file with jq, with its length asserted equal to the
fixed count, plus one behavioural row per namespace (V9): a non-allowed token holding a floor group,
and a member holding the role `Workers Editor`.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Move `Workers Tail Read` from custody to safe in the file | RED (floor check) |
| 2 | Delete `Logs Write` from the file | RED (floor check) |
| 3 | Move the role `Workers Editor` to safe while the group stays custody | RED (floor check, second namespace; role behavioural row) |
| 4 | Empty the floor array (dispatch) | RED (length check) |

An in-suite control row runs the floor check on a copy with `Workers Tail Read` moved to `safe` and
must fail naming the pair, so the floor check is shown to redden without a one-time mutation run.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "known custody group or role: flag it; known safe or read-only: pass it; unknown: exit 2 (\"could not measure\")." [issue #13783] | Audit steps 6 to 8; Guard 1 | mapped |
| 2 | "Read Cloudflare's live permission-group listing once per run and compare it with a classification file committed in the repo." [issue #13783] | `keyward-custody-names.json`; audit steps 3 and 4; Guard 2 | mapped |
| 3 | "A name Cloudflare adds then stops the run, even before anyone holds it." [issue #13783] | Audit step 6 (listing names); Guard 1 row 4 | mapped |
| 4 | "ADR-341 principle 5 gains one line: \"unknown permission-group or role names fail closed (exit 2)\"." [issue #13783] | ADR-341 edit | mapped |
| 5 | "Record `total_pages` from page 1, and exit 2 if a later page reports a different value." [issue #13783] | — | descoped — justification: already on `main` (#13785, `f2a5765fa7`); the IAM listing reuses `fetch_all` unchanged |
| 6 | "`Workers Tail (Write\|Edit)` matches no real group. Decide whether `Workers Tail Read` ... counts as custody" [issue #13783] | Regexes deleted (step 11); T5; custody floor | mapped |
| 7 | "Consider zone request-path products that run in front of the keyward custom domain, such as Snippets." [issue #13783] | T7; custody floor (`Snippets Write`, `Zone Write`, `DNS Write`, `Workers Routes Write`) | mapped |
| 8 | "Operator-attended O1 (#14249) and O3 (#14171) are out of scope and must not be run." [brief] | No deploy, mint, revoke or live Cloudflare read in this plan | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `keyward-custody-names.json` | asks 1–2 | asked |
| `keyward-custody-audit.sh` | asks 1–3, 6 | asked |
| `keyward-custody-audit.test.sh` | — | inferred — justification: the guard contract and the anti-vacuity floor rot without rows that drive each property red |
| `keyward-admin.ts` exit-2 helper | — | inferred — justification: today's text says "API, token scope or unparsable names"; without the unknown-name branch and recovery cycle the founder gets the wrong remedy (R9) |
| `admin-cli.test.js` | — | inferred — justification: the new exit-2 text ships untested otherwise (TS review) |
| README `## Custody`, `## Deploy token lifecycle`, enrollment and slice C text | — | inferred — justification: they state the audit's exit-code meanings, refusal causes and enrollment preconditions, which this change alters (R3, R13, V15, V17) |
| ADR-341 edit | ask 4 | asked |
| `.github/CODEOWNERS` row | — | inferred — justification: anchor for the guarded file (Guard Contract, Anchor; T10) |
| Custody floor (Guard 3) | — | inferred — justification: the only in-repo check that a custody name was not moved to safe (T10, R11, V9) |
| Stale line | — | inferred — justification: T3 and V2, the only signal that a docs-seeded entry is dead, without blocking deploys |
| Partial report on a name-listing failure | — | inferred — justification: devex 3, keeps the first reconciliation to one mint and revoke cycle instead of two or three |
| CI canonical-form row | — | inferred — justification: V6, moves formatting out of the deploy path and keeps classification PRs to one diff line per name |
| `exit 1` paths converted to `die` (V12) | ask 1 ("unknown: exit 2") | asked |
| `scripts/suite-durations.tsv` row | — | inferred — justification: the suite's measured duration changes |
| Phase 6 comments on #14171, #13620, #14249 | — | inferred — justification: R13 and devex 4; ask 1's fail-closed property is only proven by a passing deploy before enrollment |

### Split Assessment

- Subsystems touched: 4 — `apps/keyward`, `knowledge-base`, `.github`, `scripts`
- Planned files: 9 | Estimated changed lines: about 700 (the JSON file carries several hundred names)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. The 4-root threshold trips only because of one measured-duration row in
  `scripts/suite-durations.tsv` and one CODEOWNERS line; splitting either out would ship a PR that
  describes state the other has not yet created.

## Acceptance Criteria

- [x] `git grep -n -e 'DANGER' -e 'DANGER_ROLE' -- apps/keyward/bin/keyward-custody-audit.sh` prints nothing, and `git grep -n -i 'case-insensitiv' -- apps/keyward/bin/keyward-custody-audit.sh apps/keyward/README.md` prints nothing.
- [x] A held-but-unlisted unknown name on each holder site (token policy, disabled token, expired token, allowed token, member role, member policy, custodian member's policy, user-group policy, deny policy) exits 2, and stderr names it with its namespace.
- [x] An unheld unknown name in each of the two name listings exits 2.
- [x] Two unknown names in one run are both printed; the same unknown on three holders prints one line listing all three sources, the allowed one marked `(allowed)`.
- [x] An unknown name beside a flagged holder exits 2, prints `no holder verdict rendered`, and no `FLAG`, stale or summary line.
- [x] An allowed token whose only group is unknown reports `unclassified`, not `names not parsed`; an absent allowed token id beside an unknown name reports the absent id.
- [x] A case variant of a classified name (for example `workers scripts write`) exits 2 as `unclassified`.
- [x] A holder name `Workers` exits 2; an unknown resource-group name on a member and a user-group policy exits 0.
- [x] `Workers Tail Read`, `Observability Write`, `Workers Observability Write`, `Logs Write`, `Snippets Write`, and the group `Workers Editor` each flag a non-allowed token holder (exit 1); the role `Workers Editor` flags a member (exit 1).
- [x] A token holding exactly `Workers Scripts Read` and `Pages Read` is not flagged; a member with `Minimal Account Access` is not flagged.
- [x] A file that fails the audit's check (invalid JSON, missing `roles`, non-array class, number or empty-string element, overlap in either namespace) exits exactly 2 and the fake `curl` log stays empty; the file absent in live mode exits 2 naming the path.
- [x] The CI canonical-form row fails on an unsorted array, a duplicate, an extra top-level key, or an empty `source`, and passes on the committed file.
- [x] Unset `CF_ACCOUNT_ID`, and unset `CF_AUDIT_TOKEN` in live mode, each exit exactly 2; a name listing body that is not JSON exits exactly 2.
- [x] `fetch_one` exits 2 (partial report) on `success:false`, `total_pages: 2`, `page: 2`, `total_count` unequal to its length, or `count` unequal to its length; an empty listing in either name listing exits 2.
- [x] A full `iam/permission_groups` page without `total_pages` exits 2 and prints the `seen:` shape.
- [x] A refusal (curl exit 22, error 9109) on each name listing exits 2 with `partial report`, the endpoint, `9109` and the mint-group remedy, and still prints an unknown name carried by the other listing; with every other name classified it still exits 2 with `no holder verdict rendered` and no `scanned` line; stderr never contains the token.
- [x] A non-object or null listing item, and a holder policy with `permission_groups: null` or `[null]`, each exit 2.
- [x] `KEYWARD_AUDIT_FIXTURE_DIR` and `CF_AUDIT_TOKEN` both set exits 2.
- [x] The CI canonical-form row also fails on a duplicate key, a two-value file, and a non-printable-ASCII name; an unknown name with a non-ASCII code point prints `(non-ASCII)`.
- [x] One exact name listed twice under two ids exits 0.
- [x] A stale entry prints one `stale permission_groups:` line after the `FLAG` lines and leaves the exit code unchanged (rows at exit 0 and exit 1).
- [x] The live path calls `tokens/permission_groups` exactly once with no query string (exact-URL count in the fake's log equals 1), serves it more than 50 entries without `result_info`, and the audit does not exit 2 for it.
- [x] The floor check finds every floor pair in `custody` of its namespace and asserts the array's fixed length.
- [x] The real-file row generates its listings from the committed file and exits 0 with `stale=0`; appending a made-up name to `permission_groups.custody` in a copy keeps it at exit 0, so a classification PR needs no change outside the JSON file.
- [x] The production file contains no name used only by tests, and its `source` contains `developers.cloudflare.com` and no 32-hex account id. (Amended at review, PAT-1 and RV2: `Domain DNS` and `Analytics` are real Cloudflare role names, so both are now in the file in both namespaces; they are no longer placeholders.)
- [x] `EXPECTED=` equals the new passing-row count, sits directly above its `if`, and `bash scripts/guard-vacuity-floor.test.sh` passes.
- [x] `admin-cli.test.js`'s exit-2 row asserts the prefix `custody audit exit 2: it could not measure custody`, `keyward-custody-names.json` and `keyward-revoke.js`; an exit-127 row asserts `custody audit exit 127: it could not measure custody`; the suite passes.
- [x] ADR-341 principle 5 contains "Unknown permission-group or role names fail closed (exit 2)."; the amendment and the `amended_by` entry exist.
- [x] README `## Custody` describes the three-way classification, the file, exact matching, exit 2 for unknown names, the stale line, the fast-unblock rule, and both emergency branches (`lock --lock-key` for suspected compromise; the custody-only classification in the fix PR for a blocked fix).
- [x] README states the enrollment and slice C precondition (a deploy's audit exits 0).
- [x] Every group in `keyward-mint.js` `SHAPES` and the watch token's groups in `apps/keyward/infra/tokens.tf`, read from those files at test time, are classified; the control copy with a renamed group fails. (Amended at review, DS-1: the earlier "`* Read` in `safe`" rule contradicted the custody reads that T5 and T8 put in custody, such as Logs Read and Workers Tail Read.)
- [x] `.github/CODEOWNERS` has the row for `keyward-custody-names.json`.
- [x] `bash plugins/soleur/test/c4-count-parity.test.sh` passes; no `.c4` file changes.
- [x] No deploy, mint, revoke or read of any Cloudflare account is performed by this work (O1 and O3 untouched).

## Domain Review

**Domains relevant:** Engineering, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings T1 to T12, R1 to R13 and V1 to V25 recorded in
`knowledge-base/project/specs/feat-one-shot-13783-keyward-custody-fail-closed/decision-challenges.md`;
the advisor's "block only on held names" proposal is recorded as `operator (scope)` row U1 with the
issue's direction applied. Plan-review panel (2026-12-17): code-simplicity-reviewer,
architecture-strategist, typescript-reviewer, spec-flow-analyzer (re-validation) and the CTO on a
devex lens. Conflicting findings went to the CTO as V1 to V19; mechanical findings (account id in
`source`, untested exit-2 text, the message helper, exit-1 paths) were applied.

### Product/UX Gate

**Tier:** none (no UI surface; Product is relevant only for the `single-user incident` sign-off)
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo, soleur:product:spec-flow-analyzer
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

- **CPO plan-time sign-off: APPROVED WITH CONDITIONS** (2026-12-17). Threshold `single-user incident`
  confirmed. Conditions, all folded: the fail-closed sentence in `## User-Brand Impact` names the
  post-slice-C availability cost; the fast-unblock rule (R3) is in the solution, README and ADR; the
  O5 and slice C ordering (R13) is a Phase 6 ship task and a README precondition; S1 (merge order vs
  O1) stays an operator schedule call.
- **Spec-flow (plan time and re-validation):** encoded at these locations: check order and the
  pre-classification allowed-id check (audit preamble, step 5); held-but-unlisted rows (Phase 1.1);
  per-listing unheld rows (Test Scenarios); `|| die` and exit-1 paths (step 2, AC); recovery cycle
  (`keyward-admin.ts`, AC); empty listings (step 4, AC); `fetch_one` checks (step 4, AC); ad-hoc row
  updates (Phase 1.4); fixture-only placeholder names (Phase 1.3, AC); floor (Phase 2.2, Guard 3);
  holder scope incl. expired tokens and custodians (step 6, Guard 1 row 6, AC); substring-safe
  membership (Guard 1 row 11); stale (step 9, AC); nameless listing items (step 4); file validation
  (Guard 2, AC); allowed-token message (step 8); discoverability (Observability); refusal remedy
  (step 4, AC); JSON-only unblock (Phase 1.2, AC); emergency branches (Docs, AC); enrollment
  precondition (Docs, Phase 6, AC); ids in pasted output (Docs). Reduced by CTO ruling: the paste
  fragment, the source cap and `entries=N` lines (V8); case collisions (V1); the roles listing (V4).

## Test Scenarios

All rows are `unit` layer (fixture mode or the fake `curl` on `PATH`; no network).

- Given a token holding `Brand New Workers Thing Write` that no listing carries, when the audit runs, then exit 2 and stderr names it under `permission_groups` with source `token:<id>`.
- Given the same held-but-unlisted shape on a disabled token, an expired token, the allowed token, a member role, a member policy, a custodian member's policy, a user-group policy and a deny policy, then exit 2 each.
- Given an unknown name held by nobody in `token_permission_groups.json`, and in `iam_permission_groups.json` (one row each), then exit 2.
- Given a known name followed by an unknown one in each name listing, then exit 2.
- Given two unknown names, then both appear; given one unknown on three holders including the allowed token, then one line with three sources and one `(allowed)` mark.
- Given an unknown name and a non-allowed token holding `Workers Scripts Write`, then exit 2, `no holder verdict rendered`, and no `FLAG` or summary line.
- Given the allowed token holding only an unknown group, then stderr has `unclassified` and not `names not parsed`; given an allowed token id absent from the token listing and an unknown name elsewhere, then the absent-id message.
- Given a holder name `Workers` (a prefix of custody names), then exit 2 as unknown; given `workers scripts write` on a token, then exit 2 as unknown.
- Given a role name present only in `permission_groups.safe` of a fixture `names.json`, held as a member role, then exit 2.
- Given a member policy and a user-group policy whose `resource_groups[]` carry a name in no listing and not in the file, then exit 0.
- Given a non-allowed token holding a floor permission group, then exit 1 with a `FLAG` line; given a member holding the role `Workers Editor`, then exit 1.
- Given the watch token's groups (`Workers Scripts Read`, `Pages Read`), then exit 0; given `Minimal Account Access` and one exact name listed twice under two ids, then exit 0.
- Given a stale entry, then one `stale permission_groups:` line after the `FLAG` lines with exit 0, and with exit 1 when a flag is present; given a stale entry and an unknown, then no stale line.
- Given `names.json` with invalid JSON, missing `roles`, a non-array class, an overlap in `roles`, a number element or an empty string, then exit exactly 2 and an empty fake-curl log.
- Given the file absent in live mode, then exit 2 naming the path; given xtrace with a token and a malformed file, then exit 78; given unset `CF_ACCOUNT_ID`, then exit 2 and an empty fake-curl log; given unset `CF_AUDIT_TOKEN` in live mode, then exit 2.
- Given a copy of the committed file with keys reordered, an unsorted array, a duplicate or an empty `source`, then the CI canonical-form row fails; given the committed file, it passes.
- Given an empty listing (each of the two), then exit 2; given a nameless item in each listing, then exit 2 with `listing <endpoint> item <id>`.
- Given the real committed file and listing fixtures generated from it, with only allowed holders, then exit 0 with `stale=0`; given a copy with one appended custody name, then exit 0.
- Live path: `tokens/permission_groups` served once with no query string, 60 entries and no `result_info`; `iam/permission_groups` over two pages; the existing two-page token walk; expect the existing flag and no exit 2. A query string on `tokens/permission_groups` writes the fake's refusal line, which the row asserts is absent.
- Live path: `tokens/permission_groups` answering `success:false`, `total_pages: 2`, `page: 2`, `total_count` or `count` unequal to its length, or a body that is not JSON, then exit 2.
- Live path: a full `iam/permission_groups` page without `total_pages`, then exit 2 printing `seen:`.
- Live path: each name listing refused (curl exit 22, body with error 9109) while the other listing carries an unknown name, then exit 2, `partial report`, the endpoint, `9109`, the mint-group remedy, and the other listing's unknown name.
- Live path: each name listing refused while every other name is classified, then exit 2, `partial report`, `no holder verdict rendered`, no `scanned` line, and no token in the output.
- Given a listing `result` of `[null]`, `["Workers Scripts Write"]` or `[5]`, or a holder policy with `permission_groups: null` or `[null]`, then exit 2.
- Given a holder `Workers Scripts Write (legacy)`, then exit 2 `unclassified`; given a name only under `roles.*` held in a token policy, then exit 2 `unclassified permission_groups`.
- Given `KEYWARD_AUDIT_FIXTURE_DIR` and `CF_AUDIT_TOKEN` both set, then exit 2.
- Given (via `live_copy`) a two-value names file, then exit 2 and an empty fake-curl log.
- Controls: the same holders minus the unknown name print `FLAG`, stale and summary lines (so their absence on the exit-2 row means something); ordering is checked with the glob `*"FLAG "*"stale permission_groups:"*"scanned "*`; the floor check fails on a copy with `Workers Tail Read` in `safe`; the token-groups check fails on a copy with a renamed mint group.
- Regression: every existing row (pagination pins, empty user-group listing, nameless names, missing arrays, xtrace refusal) still passes; `case-variant-role-flagged` and `case-variant-group-flagged` now expect exit 2 `unclassified`; the two ad-hoc rows assert their messages.

## Dependencies & Risks

- **The first deploy after merge will likely exit 2** (CTO, S1). The file is built from documentation;
  the first attended deploy prints every name the keyward account lists that the docs missed. Expect
  one exit-2 cycle, two if a name listing is refused. Each cycle costs a mint and a revoke (R9)
  because `deploy` unlinks every token file it has read on every exit path after the read, and
  requires HEAD equal to `origin/main`. Any queued deploy (O1, #14249) waits on the classification PR; merge order relative
  to O1 is the operator's schedule call (S1). Phase 6 forecasts this on #14249.
- **O5 and slice C wait for a passing audit** (R13): Phase 6 and the README carry the precondition.
- **Deploy token scope** for both name listings is documented, not measured (R10). A refusal exits 2
  with a partial report naming the endpoint and the mint-group remedy; that change follows in its own
  PR with the `keyward-browser.sha256` re-pin.
- **IAM listing pagination shape**: the documented `result_info` has no `total_pages`. If the live
  shape lacks it on a full page, the audit exits 2 and prints the shape. No fallback is planned (R14
  cut); if one is ever added, V10 binds it.
- **Every new Cloudflare group blocks every deploy until classified**, emergency fixes included. The
  fast-unblock rule keeps that to one JSON-only PR, which can ride in the fix PR itself (V15). The
  advisor's narrower variant is open to the operator as U1, with a recorded reopen trigger.
- **A rename of a deploy-token group** makes `keyward-mint.js` refuse before the audit runs; that
  remedy lives in the mint, not in this file.
- **Pressure to move names to `safe`** during an unblock: CODEOWNERS and the R3 wording are the only
  guards; a reviewer must read every pasted name.
- **Residuals unchanged:** custodians' own user API tokens are not listed (#13784); zones and custom
  domains are watched hourly by the watcher, not by this audit.

## Stack Skills

- soleur:typescript-node (the repository has `tsconfig.json` files; the only TypeScript edit is the
  exit-2 message helper in `apps/keyward/bin/keyward-admin.ts`)
- soleur:nextjs-react (detector: `stack=nextjs`, `app_dirs=apps/web-platform`; no file in this plan
  is under that directory, so it does not apply to this work)

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- `tokens/permission_groups` is unpaginated and longer than 50 entries: routing it through
  `fetch_all` makes every live run exit 2 ("missing" total_pages on a full page).
- The natural repair for an unknown name is "add it". The exit-2 text must steer that repair to
  `custody`; a move to `safe` needs a cited source (R3).
- Membership is an exact-key lookup-object `has`, never `contains`, `inside`, `index`, `test` or a
  lowercased key: those match substrings, patterns or case variants.
- `: "${VAR:?}"` exits 1 and `local v=$(...)` masks a failure to 0: neither may appear on a new path.
- Name extraction uses the three exact paths; a recursive `.name` walk classifies resource-group
  labels and blocks every deploy.
- Any later page-count fallback is scoped to name listings, never the holder listings, and needs
  end-of-walk evidence not derived from `total_count` (V10).
- Keep `EXPECTED=` directly above its `if`; the vacuity-floor slicer only follows adjacent
  assignments.
- Never add an environment variable that names the classification file: `keyward-admin.ts` builds
  the audit's env from an allowlist and the fixed path is the anchor.
- Holder-site unknown rows must leave the name out of every listing, or the listing check alone turns
  them red and the holder check is never tested.
- The `discoverability_test` probe cannot run until the file exists (it is created in Phase 2).
- `account-census.test.js` flags any `$...account...` or `$...zone...` identifier in
  `keyward-custody-audit.sh` other than `CF_ACCOUNT_ID`, jq `--arg` names included: name new
  variables without those words.
- `set -e` is off inside `$(...)` and `if` conditions: every check in `fetch_one`, `fetch_all` and the
  partial-report capture ends in `|| die` or an explicit `return 1`.
- Never dispatch the exit code with `if jq -e ...`: read one `verdict` field with `jq -er ... || die`
  and `case` it, defaulting to 2.
- No `?`, `objects`, `strings`, `values` or type-`select` on a name path or its parents.
- `fetch_one` must match the fake `curl`'s 12-argument shape exactly, or every live row fails at the
  fake, not at the audit.
