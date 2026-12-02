---
title: "feat(infra): guarded cutover-inngest op=archive-stale-apps (archive the two stale Inngest app rows)"
date: 2026-12-02
slug: feat-inngest-archive-stale-apps-op
branch: feat-12742-ledger-c4
issue: 12742
closes: ""
type: feat
priority: p1-high
domain: engineering
brand_survival_threshold: aggregate pattern
requires_cpo_signoff: false
lane: cross-domain
---

# feat(infra): guarded `cutover-inngest.yml op=archive-stale-apps`

Ref #12742 (not Closes: the issue stays open for the owner's dispatch, the measurement, ledger row 6 and the C4 `inngest -> api` edge).

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed). (No `spec.md` exists for this branch.)

> **Amended 2026-12-02 (CTO review rulings Q1-Q5 on PR #13369; see "Amendment — CTO review rulings" under Technical
> Rulings).** The op is forward-only: the restore mode, `op=archive-stale-apps-restore` and the `restore_app_ids` input were
> removed. Text below that still describes restore is kept where it records the original ruling and is marked superseded;
> the implementation sections, Guard tables, acceptance criteria and test scenarios describe the shipped forward-only op.

## Enhancement Summary

**Deepened on:** 2026-12-02
**Sections enhanced:** 7 (hook script, hook entry, orchestrator, Observability, Encryption Posture, Guard 1, Test Scenarios,
Dependencies & Risks, AC11)
**Agents used:** plan-review panel (DHH, simplicity, CTO devex, Kieran, sharp-edges) with CTO rulings R1-R6; deepen pass:
observability-coverage-reviewer, security-sentinel, a verify-the-negative + attribution sweep (no contradictions; all cited
commits, issues, PRs and rule ids resolved live).

### Key Improvements

1. Server-supplied data is never trusted in shell: ids must be lowercase UUIDs, every count comparison runs in jq (bash
   arithmetic would evaluate `a[$(cmd)]` as root), and GraphQL variables are always built by `jq --arg`. (The restore half of
   this bullet went with the Q1 amendment.)
2. A death after a write is recoverable: the EXIT trap is installed before sourcing, carries `rc`/`line` and the ids already
   archived (`DELETED_IDS`), and stderr is kept out of the HTTP response.
3. A body signed for another hook cannot drive this one: no default mode, and the payload names the hook (`hook` field).
4. Observability lists every outcome (bad input, internal death, orchestrator timeout on a write) with its
   layer; `dependency_missing` still writes the marker.

### New Considerations Discovered

- Replay of a captured signed body and the single self-approving reviewer are disclosed residuals (Encryption Posture
  `does_not_defend`), matching every existing hook.
- On an orchestrator HTTP `000` during a write op, state is unknown: never re-dispatch apply; run the dry-run.
- The webhook trio reaches the run through `DOPPLER_TOKEN_DEPLOY_CHANNEL` and the `infra-credentials` loader, not by direct
  environment seeding.

## Overview

The dedicated Inngest host (hcloud 178644626, `10.0.1.40`) keeps three app rows in its durable Supabase Postgres backend:
`https://app.soleur.ai/api/inngest` (ok), `http://10.0.1.10:3000/api/inngest` (error) and `http://localhost:3000/api/inngest`
(error). Under `inngest start` (Poll=false) Inngest v1.45.1 pings every errored row on every 60 s tick, so the host still sends a
signed plaintext `PUT` to web-1 every minute. The rows never clear by themselves and a host replace cannot remove them (they live
in Postgres, not Redis). The binding CTO ruling on #12742 (comment 7344383702, 2026-12-02) prescribes a guarded, reviewer-gated
cutover op that archives exactly those two rows with `deleteApp(id)` (a soft delete), never `deleteAppByName`.

This PR builds that op and does **not** run it. After merge the dispatch waits for the owner's typed go and the `inngest-cutover`
reviewer approval (`gh workflow run cutover-inngest.yml --ref main -f op=archive-stale-apps`).

Deliverables:

1. A new web-host hook script `apps/web-platform/infra/inngest-archive-stale-apps.sh` (POST, HMAC-signed payload, no SSH) with
   two modes: `dry-run` (read, select, preconditions, no write) and `apply` (archive + re-read postcheck). Forward-only
   (amended, Q1): there is no restore mode.
2. Two ops in `.github/workflows/cutover-inngest.yml` + `scripts/cutover-inngest.sh`: `archive-stale-apps-dry-run`
   (ungated, `deploy-channel`) and `archive-stale-apps` (under `inngest-cutover`).
3. Registration and delivery at every site the existing web-host hooks use (infra-config push, hooks config, server.tf
   sibling, apply-deploy-pipeline-fix trigger list, ship trigger parity, vector allowlist, test maps), plus tests.
4. Runbook section in `knowledge-base/engineering/operations/runbooks/inngest-server.md` (op, verification, recovery).
5. ADR-100 addendum and a C4 relationship for the new write path (Phase 2.10 deliverables).
6. Housekeeping item 5 (`scripts/followthroughs/inngest-verify-clean-10390.sh`): already deleted on `main` by PR #11381
   (commit `101b34a974`); no file change. State it in the PR body and leave an audit comment on epic #10390.

## Research Reconciliation — Spec vs. Codebase

| Brief claim | Reality (verified) | Plan response |
|---|---|---|
| Item 5: delete `scripts/followthroughs/inngest-verify-clean-10390.sh` and its references | Deleted by PR #11381 (`git show --stat 101b34a974`). Remaining mentions are in a post-mortem, a learning and archived plans: point-in-time records. Epic #10390's body still says the deletion is "still owed". | No file change. PR body says so; a comment on #10390 cites `101b34a974` (CTO D11). |
| "Register the hook wherever the existing inngest probe hooks are registered" | `inngest-registry-probe.sh` is also in the Dockerfile, `.dockerignore`, `soleur-host-bootstrap.sh` and the bake list only because `inngest-consumer-probe.sh` sources it. A cutover hook like `inngest-doublefire-probe.sh` / `inngest-rearm-reminders.sh` is FILE_MAP-delivered plus the server.tf web-2 sibling. | Follow the doublefire-probe census (commit `957350d82d`): FILE_MAP, DEST_SPEC, push payload, hooks.json, server.tf triggers + web-2 sibling provisioner, apply-deploy-pipeline-fix paths, ship trigger parity, vector allowlist, provisioner-parity waiver. Not the image bake. |
| "The write op MUST run under `inngest-cutover` (add it to the environment ternary)" | `cutover-inngest-workflow.test.sh` pins `ENV_OPS == CRED_OPS` (arm-token ops ∪ Tier-B ops) and a literal `_G2_ENV_OPS="backup resume rollback"`. The archive op needs no Doppler/Tier-B credential (only the ambient webhook trio), so adding it breaks both pins. | Amend the guard to `ENV_OPS == CRED_OPS ∪ WEBHOOK_WRITE_OPS` (literal list), and update `_G2_ENV_OPS` / `_G2_LABELS` by hand (CTO D5). |
| "Rollback is `createApp(url)`" | `:8288/v0/gql` is reachable only from the private subnet; a runbook rollback with no mechanism would be an SSH fallback (`hr-no-ssh-fallback-in-runbooks`). | Originally: add `mode=restore` + gated `op=archive-stale-apps-restore` (CTO D4). Superseded by Q1: the op is forward-only; the archived rows are inert and recovery is dry-run then apply, so no rollback mechanism is needed. |
| "verify the exact GQL field names against the v1.45.1 schema" | v1.45.1 (and v1.53.0): `apps(filter: AppsFilterV1): [App!]!`; `App { id: ID!, name: String!, url: String, error: String, functionCount: Int! }`; `deleteApp(id: String!): String!`; `createApp(input: CreateAppInput!): App!` with `CreateAppInput { url: String! }`; `app(id: UUID!): App`. | Query and mutation strings pinned in the Research Insights below and in the test fixtures. |

## Research Insights

### Premise Validation

- #12742 is OPEN (P1). Draft PR #13369 is this branch. PR #13153 (CLI pin bump) is OPEN and touches `scripts/cutover-inngest.sh`
  (comment-only lines in the `doublefire-probe` and `verify` arms), the runbook, ADR-100 and `inngest-doublefire-probe.sh`; this
  plan does not edit `inngest-doublefire-probe.sh`. Expect a rebase conflict only where both append to the runbook or ADR-100.
- `scripts/followthroughs/inngest-verify-clean-10390.sh`: absent on `origin/main` (stale premise, see Reconciliation).
- Collision pre-check (`collision-precheck.sh 12742`): PR #13369 (this), PR #13153 (sequenced after the op per the CTO ruling
  §3). Foreign `test-all.sh` processes belong to other worktrees, not to #12742.
- Inngest source read at tag `v1.45.1` (and spot-checked at `v1.53.0`):
  - `pkg/coreapi/coreapi.go`: `/v0/gql` carries no auth middleware (only `/runs`, `/telemetry`, `/connect` do), so queries
    and mutations are both open on the private subnet. The hook adds no new network privilege; it adds an HMAC-gated path.
  - `pkg/coreapi/graph/resolvers/app_mutations.go`: `DeleteApp` parses the id and calls `Data.DeleteApp`; returns the id.
    `DeleteAppByName` deletes the FIRST app whose name matches: with every placeholder named `""` it is unsafe (forbidden).
    `CreateApp` normalizes the URL (`util.NormalizeAppURL`: `127.0.0.1`/`0.0.0.0` become `localhost`, default ports are
    stripped), derives `id = DeterministicAppUUID(url)`, `UpsertApp` (clears `archived_at`), then `deploy.Ping(url)` and returns
    `(app, err)` when the ping fails, so restoring the `10.0.1.10` row yields a GraphQL `errors` entry while the row IS restored.
  - `pkg/db/postgres/sqlc/queries.sql`: `DeleteApp` = `UPDATE apps SET archived_at = CURRENT_TIMESTAMP WHERE id = $1`;
    `GetApps` (the `apps` query) returns only `archived_at IS NULL` rows with no limit when the filter is nil;
    `GetAppByID` (the `app(id:)` query) has no `archived_at` predicate, so it resolves an archived row.
  - `pkg/devserver/service.go` `pollSDKs`: upserts every `--sdk-url` at process start, then each tick pings rows whose `error`
    is non-empty (`!Poll && error == "" → skip`). `cmd/start/start.go` sets neither `Autodiscover` nor `Poll`.
  - `pkg/coreapi/graph/resolvers/app.go`: `functionCount` = `len(GetFunctionsByAppInternalID(app.id))`.
- Re-appearance path (CTO D10, filed as #13371): `inngest-bootstrap.sh` defaults `SDK_URL=http://127.0.0.1:3000/api/inngest`;
  a boot without the rendered `sdk_url` would un-archive the localhost row. Production renders the public URL
  (`inngest-host.tf` `sdk_url`). The hourly `SOLEUR_INNGEST_SERVER_PROBE` row (`OnUnitActiveSec=1h` in `inngest-bootstrap.sh`)
  would show it in `sdk_app_url`.

### Property List (Phase 0.6b)

- P1: The dedicated host stops pinging `http://10.0.1.10:3000/api/inngest` and `http://localhost:3000/api/inngest`.
- P2: The public app row and every registered function are untouched (`registry_fns` unchanged).
- P3: No write happens unless the read is complete and every precondition holds; a refusal names its reason.
- P4: The write is reviewer-gated (`inngest-cutover`); the dry-run is not.
- P5: (amended, Q1) Every failure is recoverable without SSH by going forward (dry-run, then apply); there is no restore op,
  because the archived rows are inert and a lost public row is fixed by the SDK re-sync.
- P6: (amended, Q4: a post-merge condition, not a fact at merge) Every outcome is visible without SSH once vector.toml's
  Source 4 allowlist for the `inngest-archive-stale-apps` tag is live on web-1 (it arrives with the `apply-web-platform-infra`
  push apply, `terraform_data.journald_persistent{,_web2}`). Until then the run log is the only signal; runbook step 1 checks
  the dry-run's own marker before any write is approved. No GraphQL error text leaves the host.

### Cut List (Phase 0.6b)

- Third byte-identical copy of the `>>> inngest-link-env >>>` block → P6/transport → already covered by sourcing
  `inngest-registry-probe.sh` (the `inngest-consumer-probe.sh` precedent). Cut.
- A separate captured-target artifact for the archive list → P3 → covered by exact-URL + name + functionCount + error predicates
  on one fresh read, refused on any ambiguity. Cut.
- Image-bake delivery (Dockerfile, `.dockerignore`, bake list, `soleur-host-bootstrap.sh`) → P1 → the FILE_MAP push already
  delivers cutover hooks to running hosts; the bake path exists only for sourced probe libraries. Cut.
- Automatic rollback on a partial write → P5 → would re-ping the very URL being stopped and act without a reviewer (CTO D7). Cut.

### Relevant files (content anchors)

- `apps/web-platform/infra/inngest-registry-probe.sh` — `readonly LOG_TAG=`, `GQL_URL=`, the `>>> inngest-link-env >>>` block,
  `_pf_sanitize`, `_pf_scrub`, `LINK_CURL_PRE`/`LINK_CURL_TLS`, BASH_SOURCE guard at the tail (sourcing runs nothing).
- `apps/web-platform/infra/inngest-consumer-probe.sh` — the sourcing precedent (`. "${SCRIPT_DIR}/inngest-registry-probe.sh"`).
- `apps/web-platform/infra/inngest-bootstrap.sh` — `SDK_SYNC_GQL_QUERY`, the `sdk_sync` / `sdk_app_url` reduction (the
  verification reads these hourly fields).
- `apps/web-platform/infra/hooks.json.tmpl` — `"id": "inngest-rearm-reminders"` (POST + `pass-environment-to-command` mode).
- `scripts/cutover-inngest.sh` — `case "$OP" in`, the `capture)` arm (POST payload signing), `_sig_curl`, `_body_head`.
- `.github/workflows/cutover-inngest.yml` — `options:`, the `environment:` ternary, the run step `env:` map.
- `apps/web-platform/infra/cutover-inngest-workflow.test.sh` — `HOOK_IDS=(`, "Reviewer-gate membership (B-AC3", `ENV_OPS ==
  CRED_OPS`, `GUARD 2 (#9927 item 8)` with `_G2_ENV_OPS` / `_G2_LABELS`, the env completeness guard
  (`(?<![A-Za-z0-9_])CUTOVER_[A-Z_]+`).
- `apps/web-platform/lib/auth/resolve-origin.ts` — `[resolve-origin] Rejected origin:` is logged once per process
  ("repeats suppressed until restart"), which is why the measurement reads the first 5 minutes of a container start.

### Institutional learnings applied

- `best-practices/2026-06-17-webhook-combinedoutput-success-path-must-be-pure-json.md`: success path writes only JSON to stdout,
  nothing to stderr; summaries to `logger`.
- `best-practices/2026-06-17-synchronous-webhook-consumer-must-dump-response-body.md`: the orchestrator echoes the bounded,
  scrubbed body (`_body_head`) on non-200.
- `2026-07-08-inngest-cutover-authoring-review-and-observability-allowlist.md`: a `logger -t <tag>` line ships only if the tag is
  in vector.toml Source 4 `include_matches.SYSLOG_IDENTIFIER` (and the Source 1/2 exclude mirrors).
- `2026-07-18-web-1-root-doppler-unit-needs-home-and-dedicated-token-and-vector-toml-has-no-running-host-delivery.md`: vector.toml
  reaches hosts via `terraform_data.journald_persistent` and `journald_persistent_web2` (their `triggers_replace` hash
  vector.toml), applied by the SSH stage of the `apply-web-platform-infra.yml` push apply. Corrected by Q4: an earlier draft
  named `deploy_pipeline_fix`, whose triggers do not include vector.toml. That apply judges the whole plan, so unrelated drift
  can block it; runbook step 1 therefore checks the dry-run's marker before approval.
- `test-failures/2026-07-20-a-fixture-seam-above-the-code-under-test-makes-the-default-path-untestable.md`: the test seam is a
  `curl` stub on `PATH` (transport boundary), never an env fixture short-circuit above the guard code.
- `2026-07-27-a-check-that-cannot-report-is-indistinguishable-from-one-that-passed.md` and
  `best-practices/2026-07-03-pass-is-not-proof-three-vacuous-green-traps-in-infra-verification.md`: every refusal arm has a forcing fixture asserting exit code, reason token
  and ZERO recorded mutation calls; the suite asserts its own case count.
- `best-practices/2026-07-12-dry-run-fixture-must-derive-from-producer-source-not-fabricated-format.md`: fixtures are captured
  from the pinned v1.45.1 binary in Phase 0, not written from a source read.
- `security-issues/2026-07-23-new-tf-resource-in-target-scoped-apply-root-and-unprotected-env-autocreate.md`: the
  `inngest-cutover` environment is TF-provisioned with reviewers (`inngest-arm-write-token.tf`
  `github_repository_environment.inngest_cutover`, main-only policy); no new environment is introduced.

### CLAUDE.md / AGENTS.md conventions

`hr-no-ssh-fallback-in-runbooks`, `hr-menu-option-ack-not-prod-write-auth` (the reviewer approval is the prod-write ack),
`hr-observability-as-plan-quality-gate`, `cq-silent-fallback-must-mirror-to-sentry` (no silent fallback: every refusal is loud),
`cq-assert-anchor-not-bare-token`, `cq-cite-content-anchor-not-line-number`, `wg-use-closes-n-in-pr-body-not-title-to` (use
`Ref #12742`).

## Technical Rulings

Ruled by CTO agent, 2026-12-02 (persisted in `knowledge-base/project/specs/feat-12742-ledger-c4/decision-challenges.md`):

- D1: separate ungated `op=archive-stale-apps-dry-run` (deploy-channel); the write op is gated.
- D2: POST hook, HMAC over the JSON payload; `mode` must equal `dry-run`, `apply` or `restore` exactly, else refuse before any
  request to `:8288` (GET hooks sign the empty body, so a query parameter would be unsigned).
- D3: source `inngest-registry-probe.sh` for `GQL_URL` / link-env / scrubbers; use a distinct tag variable (`LOG_TAG` is readonly).
- D4: no-SSH rollback = `mode=restore` behind gated `op=archive-stale-apps-restore`, limited to the two allowlisted URLs, verified
  by re-read (row listed, not archived), never by the `createApp` response (id equality is reported, R2). **Superseded by Q1
  (below): the op is forward-only.**
- D5: amend the parity pin to `ENV_OPS == CRED_OPS ∪ WEBHOOK_WRITE_OPS` (literal list); the write mode is derived from `$OP`
  inside `_archive_call` (R3); update `_G2_ENV_OPS` and `_G2_LABELS` by hand.
- D6: zero stale rows with every public-row precondition passing → exit 0, `outcome=nothing_to_archive`.
- D7: partial write → stop, no automatic rollback, non-zero, `outcome=partial`, print archived ids/urls and the restore command.
- D8: refuse pre-write on `unexpected_app`, `duplicate_url`, `duplicate_public`, `public_row_empty`, `public_row_error`,
  `not_stale`, `owns_functions` (plus `not_placeholder` for a stale-URL row with a non-empty name).
- D9: both the top-level `functions` count and the public row's `functionCount` must match before vs after.
- D10: the loopback `SDK_URL` default is out of scope; follow-up #13371.
- D11: item 5 needs no code change; audit comment on #10390.

Refinement under D4 (planning, same evidence): the restore payload carries the archived **ids** (from the archive run's output);
the hook resolves each id with `app(id:)` (which returns archived rows) to its URL, so the URL is never typed by hand.

Plan-review forks, ruled by CTO agent, 2026-12-02 (same file):

- R1 (restore input): keep the `restore_app_ids` input and `app(id:)` resolution. Restore-by-fixed-URL cannot tell "archived"
  from "never existed" and could create a row that was never there. Every non-restore arm refuses a non-empty value
  (`restore_ids_unexpected`); restore trims spaces and refuses an empty list or a duplicate id (`bad_ids`).
- R2 (id equality): restore succeeds when each URL is listed exactly once, not archived, with the public row and both function
  counts unchanged. `id_match=yes|no` against the input id is reported; the orchestrator prints a `::warning::` on `no`. It is
  not a failure: `createApp` has already written, and whether `DeterministicAppUUID` is stable across CLI versions is
  unverified.
- R3 (Guard 2 shape): one combined case arm `archive-stale-apps|archive-stale-apps-dry-run|archive-stale-apps-restore)`; the mode
  comes from a `case "$OP"` table inside `_archive_call` whose default refuses. The guard asserts the table's write-mode keys
  equal `WEBHOOK_WRITE_OPS` and the ternary's archive members. `HM_NCOPY` in `tests/scripts/argv-bearer-sweep/02-s2a-hmac.sh`
  goes 19 → 20.
- R4 (exit codes): every failure is `exit 1` (the `inngest-rearm-reminders.sh` precedent); the body's fixed tokens are the only
  contract.
- R5 (mutation matrices): every Guard Contract row stays a permanent suite case (the `cutover-inngest-workflow.test.sh`
  precedent). Source mutants are applied with `sed` to a scratch copy inside the suite and must go RED.
- R6 (restore preconditions): restore drops `public_row_error` / `public_row_empty` and skips an id that is already listed as
  `already_active` (idempotent). It still needs a complete read, no `unexpected_app`, the public row present, and the postcheck.

R1, R2 and R6 (and the D4 refinement above) are moot under Q1. R3's combined arm is now
`archive-stale-apps|archive-stale-apps-dry-run)` and the HMAC copy count stays 20 (the one `_archive_call` POST).

### Amendment — CTO review rulings (2026-12-02, PR #13369)

Ruled by CTO agent, 2026-12-02 (recorded in `decision-challenges.md`, section "Review rulings"):

- Q1 (amends D4): the op is forward-only. Removed: hook `mode=restore`, `op=archive-stale-apps-restore`, the `restore_app_ids`
  input and its ternary term, the `app_ids` passthrough, the restore cases in both suites, the runbook restore step, and the
  restore-only reasons (`bad_ids`, `restore_ids_unexpected`, `restore_id_unresolved`, `restore_url_not_allowlisted`,
  `restore_failed`). `WEBHOOK_WRITE_OPS` = {`archive-stale-apps`}. Runbook step 4: "No restore op. The archived rows are
  inert. Recovery is dry-run then apply; a lost public row is fixed by the SDK re-sync."
- Q2: no reason -> next-action table in `_archive_call`; the `::error::` names status, reason and HTTP code and points at the
  runbook reason table (plus `archived=`).
- Q3: `_G2A_CENSUS_TABLE` keeps only `hook:inngest-archive-stale-apps=_archive_call`; every transport site must still classify
  as `$BASE/<HOOK_IDS member>`, a literal external host or a wrapper's `"$@"` (else UNCLASSIFIED, red). `HOOK_IDS` gains
  `deploy`, `deploy-status` and `infra-config-status`.
- Q4: runbook step 1 checks the dry-run's own Better Stack marker before approval; the HTTP 000 paragraph is a four-step read;
  P6 and the vector.toml learning bullet are corrected above.
- Q5: retire the hook after #13371 closes and a verified archive run (follow-up issue, filed by the orchestrator).
- Uncontested P3s applied with them: the HTTP-200 branch prints the hook's scrubbed JSON once (no per-field re-extraction, no
  `id_match` warning); the duplicate gate-membership rows were dropped (Guard 2 mutations 1 and 7 judge the `G2_ENV_SET ==
  _G2_ENV_OPS` row); the hook keeps one `DELETED_JSON` array, has no `_sanitize` (every marker field is closed) and no
  unreachable tail; the orchestrator timeout is `--max-time 60` with its arithmetic at the call site (apply worst case 40 s;
  ~100 s Cloudflare cutoff; the call's `--max-time` wins over `_sig_curl`'s 60 s default by last-occurrence); the Guard 3
  static backstop moved into `inngest-archive-stale-apps.test.sh`, so AC3 holds as written; a staleness mutation row (`x`)
  rewords the hook's schema-pin header and must turn `inngest-cli-staleness.test.sh` red.

### Amendment — review round 1 (2026-12-02, PR #13369)

Applied from the review panel at adb745173b; the text above is unchanged where it conflicts, and this note wins.

- New reason tokens (script `REASONS`, the suite's literal list and the runbook reason table together, 20 -> 24):
  `link_env_invalid` (the sourced link-env state is outside `default|http|https`; refused before any request),
  `duplicate_id` (a repeated id in the read, plus an `_apply` backstop that never sends `deleteApp` to the public row's id),
  `postcheck_unexpected_rows` (after the writes a row that is neither public nor stale, or a second public row) and
  `public_row_changed` (after the writes the public row is missing or has another id). Both postcheck shapes used to report
  `public_functions_changed`, which now means only that the public row's functionCount moved.
- Deviations from the sketch and Key Improvement 2: the confirmed-delete list is a pure-bash string (`DELETED_PAIRS`), not
  `DELETED_IDS` or a jq-built `DELETED_JSON`; `_on_exit` runs no jq. JSON is built only on the success and PARTIAL paths.
  The hook uses no `_pf_sanitize`/`_pf_scrub` (every marker field is closed) and re-asserts `set -Eeuo pipefail` after
  sourcing.
- A delete failure with nothing archived is `FAILED delete_failed`, not `PARTIAL`. A stopped apply whose re-read succeeds runs
  the same function-count comparison (`postcheck=<none|token>` on the line, `fns_after` in the marker).
- The FAILED marker carries `rc=<n> line=<n>`; every `_gql` curl starts `--disable --noproxy '*'`.
- `_archive_call`: one anchored parse of the first fixed-token line (prints `postcheck=`, `rc=`/`line=`, `archived=`); the
  HTTP 200 branch accepts only the mode's closed outcome set; a non-200 without the line is STATE UNKNOWN on apply and names
  `apply-deploy-pipeline-fix.yml` on a 404; the dry-run notice states the full approval rule (marker row present and
  `function_count == functions_total == registry_fns`) and the Better Stack command without its Doppler wrapper (a quoted
  Doppler run line would flip the file's trio-census tier; the full command is runbook step 1).
- Guard 2: a literal `https://deploy.soleur.ai/hooks/<id>` target is classified like `$BASE/<id>` (mutation 9); the census
  floor is exact (32 sites); mutations 1 and 7 edit the archive term at any position in the ternary.

### Amendment — review round 2 (2026-12-02, PR #13369)

Applied from the round-1 verification review at d71def72b2; this note wins where it conflicts. No reason token changed (24).
The runbook's re-delivery lever is the `redeploy-nonce` PR, never a manual `apply-deploy-pipeline-fix.yml` dispatch (it
pushes nothing without a planned `deploy_pipeline_fix` replacement); the Rejected-origin check filters on `Rejected origin:`
plus the IP. A delete failure whose re-read also fails prints `postcheck=postcheck_unreadable` (FAILED: no delete confirmed,
the failed row's state unknown). The duplicate-id backstop captures its jq value first (a jq failure is `internal`). The
hook suite pins a positive `line=` (ERR_LINE trap mutant); Guard 2 classifies any `/hooks/<id>` target (any scheme, host
case, port or variable host; mutations 10-12); the archive hook's trigger-rule is compared byte-for-byte to the canonical
single HMAC match (an `or` wrapper mutation is RED).

## Technical Approach

### Hook script `apps/web-platform/infra/inngest-archive-stale-apps.sh`

Shape:

```bash
#!/usr/bin/env bash
# header: purpose, CTO ruling ref, NEVER deleteAppByName, modes, outputs, exit codes, test seam = curl on PATH
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ -r "${SCRIPT_DIR}/inngest-registry-probe.sh" ] || { echo "inngest-archive-stale-apps: REFUSED mode=${INNGEST_ARCHIVE_MODE:-} reason=dependency_missing"; exit 1; }
. "${SCRIPT_DIR}/inngest-registry-probe.sh"     # GQL_URL, LINK_CURL_PRE/TLS, _pf_sanitize, _pf_scrub; runs nothing
readonly ARCHIVE_TAG="inngest-archive-stale-apps"
readonly PUBLIC_URL="https://app.soleur.ai/api/inngest"
readonly STALE_URLS=("http://10.0.1.10:3000/api/inngest" "http://localhost:3000/api/inngest")
readonly READ_Q='query ArchiveStaleAppsRead { apps { id name url error functionCount } functions { id } }'
readonly DELETE_M='mutation ArchiveStaleApp($id: String!) { deleteApp(id: $id) }'
```

- **Single transport chokepoint** `_gql <query> <variables-json> <max-time>`: `jq -nc` builds `{query, variables}` (injection-safe),
  `curl ${LINK_CURL_PRE[@]+"${LINK_CURL_PRE[@]}"} -s --max-time "$3" --connect-timeout 5 ${LINK_CURL_TLS[@]+"${LINK_CURL_TLS[@]}"}
  -X POST -H 'Content-Type: application/json' --data-binary "$body" "$GQL_URL"`. Every GraphQL request goes through it;
  `deleteApp` appears only in the `readonly` constant above. `_gql` **always returns 0**: it sets
  `GQL_RC` (curl's exit code) and `GQL_BODY`, so a timeout never kills the script under `set -e`. Every `jq` call sends stderr to
  `/dev/null` and is guarded (`|| …`).
- **No silent death:** the `EXIT` trap is installed BEFORE `. inngest-registry-probe.sh` (so a readonly collision at source
  time is caught too), with an `ERR` trap recording `LINENO`. If the script exits before writing its own outcome, the trap prints
  `inngest-archive-stale-apps: FAILED mode=<m> reason=internal rc=<n> line=<n>` plus `archived=` from
  `DELETED_JSON` (each row is appended the moment its `deleteApp` is confirmed), and writes the marker. `exec 2>/dev/null` after
  sourcing keeps bash runtime errors out of the HTTP response; the trap line is the only failure signal. The
  `dependency_missing` line (before the tag exists) also runs `logger -t inngest-archive-stale-apps
  'SOLEUR_INNGEST_ARCHIVE_STALE_APPS … outcome=refused reason=dependency_missing' 2>/dev/null || true`, keeping one marker per run.
- **Mode dispatch first:** `case "${INNGEST_ARCHIVE_MODE:-}" in dry-run|apply) ;; *) refuse bad_mode ;; esac` before any
  `_gql` call, with NO default mode (the sibling `inngest-rearm-reminders.sh` defaults; this hook must not, because one shared
  secret signs every hook and a body signed for another hook, such as `{}` or `{"mode":"capture"}`, must be refused). The payload
  also carries `hook:"inngest-archive-stale-apps"` (third `pass-environment-to-command` row, `INNGEST_ARCHIVE_HOOK`); any other
  value refuses `bad_mode`. (Amended, Q1: `restore` is now just another `bad_mode` value.)
- **Read + validate** (`_read_state`): one `_gql "$READ_Q"`. Refuse `read_failed` on `GQL_RC != 0` or an empty body; `gql_errors`
  on any non-empty top-level `errors` array (a partial answer); `malformed` unless `.data.apps` and `.data.functions` are arrays
  and every app has an `id` matching `^[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}$`, string `name`, string-or-null `url`,
  string-or-null `error`, integer `functionCount`. Every count comparison happens inside jq (`--argjson`), never in bash
  `(( ))` / `-eq`, because bash evaluates those operands as expressions (a server-supplied `a[$(cmd)]` would run as root).
- **Classify** (jq, one pass) every row into `public` (url == PUBLIC_URL), `stale` (url ∈ STALE_URLS) or `other`. Pre-write
  refusals (all before any mutation): `unexpected_app` (any `other`), `public_missing` (0 public), `duplicate_public` (>1),
  `public_row_error` (public `error` non-empty), `public_row_empty` (public `functionCount == 0` or `functions | length == 0`),
  `duplicate_url` (a stale URL on >1 row), `not_placeholder` (stale row `name != ""`), `owns_functions` (stale row
  `functionCount != 0`), `not_stale` (stale row `error` null or `""`).
- **dry-run:** emit marker + JSON `{mode:"dry-run", outcome:"would_archive"|"nothing_to_archive", selected:[{id,url}],
  public:{id,function_count}, functions_total}`; exit 0.
- **Variables are always built by jq:** `vars=$(jq -nc --arg id "$id" '{id:$id}')`; never a hand-written JSON string.
- **apply:** for each selected row, `_gql "$DELETE_M" "$vars" 10` and require `GQL_RC == 0`, `.data.deleteApp == id` and no
  `errors`. On the first failure stop and **re-read**: the archived set is derived from the actual state (selected ids no longer
  listed), never from the loop counter. A delete whose transport failed (`GQL_RC != 0`, e.g. curl exit 28 after the server
  wrote) whose re-read is unreadable is not listed (only the confirmed deletes are; the dry-run shows the rest). Output
  `PARTIAL`, exit 1. After the loop, re-read
  (`_read_state` again): require exactly one row (the public URL, same id), `functions | length` unchanged and public
  `functionCount` unchanged; else `POSTCHECK_FAILED reason=stale_remaining|functions_changed|public_functions_changed|
  postcheck_unreadable`, exit 1. Success: JSON `{mode:"apply", outcome:"archived"|"nothing_to_archive", archived:[{id,url}],
  public:{…}, functions_total_before, functions_total_after}`; exit 0.
- **restore:** removed (Q1). The op is forward-only.
- **Output contract** (webhook `CombinedOutput`): success = one pure JSON object on stdout, nothing on stderr. Non-success = one
  line of fixed tokens on stdout: `inngest-archive-stale-apps: <REFUSED|PARTIAL|POSTCHECK_FAILED|FAILED> mode=<m> reason=<enum>
  [rc=<n> line=<n>] [archived=<id>@<url>,…]`. `archived=` is printed whenever this run archived a row (`PARTIAL`, any
  postcheck failure, an internal death after a confirmed delete); never on a refusal or `nothing_to_archive`. Never a
  GraphQL message, a response body or a curl stderr. Exit 0 on success, 1 on everything else (R4).
- **Marker** (journald via `logger -t "$ARCHIVE_TAG"`, sanitized with `_pf_sanitize`): exactly one per run,
  `SOLEUR_INNGEST_ARCHIVE_STALE_APPS mode=<m> outcome=<o> reason=<enum|none> selected=<n> archived=<ids|none> fns_before=<n|na>
  fns_after=<n|na> public_fns=<n|na>`. Ids are UUIDs and URLs are the two fixed constants, so nothing untrusted is shipped.
- Bounds: read 10 s, each delete 10 s, `--connect-timeout 5`; worst case apply ≈ 4 calls × 10 s = 40 s, inside the
  orchestrator's `--max-time 60` (amended from 90 after Q1 removed restore's 80 s case) and Cloudflare's ~100 s origin timeout.
- After sourcing, restore this script's own shell options explicitly (`set -euo pipefail`) and do not reuse `LOG_TAG`.

**Reason table** (one closed list; the runbook carries the same three columns and the suite asserts every `reason=` token the
script can print appears in both the runbook and the suite):

| reason | meaning | next action |
|---|---|---|
| `bad_mode` | the request itself is wrong (or was signed for another hook); nothing was read | fix the dispatch and re-run |
| `dependency_missing` | `inngest-registry-probe.sh` is not beside the script | re-run `apply-deploy-pipeline-fix.yml` (it re-pushes infra-config), then the dry-run |
| `read_failed`, `gql_errors`, `malformed` | the state could not be read completely | `op=inventory`, then re-run the dry-run |
| `unexpected_app`, `public_missing`, `duplicate_public`, `duplicate_url` | the row set is not the expected three | stop; an engineer reads the dry-run output |
| `public_row_error`, `public_row_empty` | the public row is unhealthy (archive only) | fix the SDK sync first (next web deploy, or the runbook's PUT re-sync) |
| `not_placeholder`, `owns_functions`, `not_stale` | a stale-URL row does not look like a dead placeholder | stop; never archive it |
| `delete_failed` (`PARTIAL`) | a `deleteApp` failed; the rows archived so far are listed | re-run the dry-run, then apply for what it still lists |
| `stale_remaining` | a stale row is still listed after the deletes | re-run the dry-run, then apply for what it still lists |
| `functions_changed`, `public_functions_changed` | a function count moved between reads | check whether a web release ran; re-run the dry-run after it |
| `postcheck_unreadable` | the re-read failed | re-run the dry-run |
| `internal` (`FAILED`) | the script died before writing an outcome | read the Better Stack marker; re-run the dry-run |

### Hook entry (`apps/web-platform/infra/hooks.json.tmpl`)

Copy the `inngest-rearm-reminders` object: `"id": "inngest-archive-stale-apps"`, `execute-command`
`/usr/local/bin/inngest-archive-stale-apps.sh`, `"http-methods": ["POST"]`, `include-command-output-in-response` and
`-on-error` true, `pass-environment-to-command` `[{source: payload, name: mode, envname: INNGEST_ARCHIVE_MODE}, {source: payload,
name: hook, envname: INNGEST_ARCHIVE_HOOK}]` (the `app_ids` row went with Q1), `payload-hmac-sha256` on `X-Signature-256`. Add the script's `*_b64`
key to the `infra-config` hook's `pass-file-to-command` array.

Precedent diff (deepen 4.4, `"id": "inngest-rearm-reminders"` in `hooks.json.tmpl`): keep its `"command-working-directory": "/"`
and `"trigger-rule-mismatch-http-response-code": 403` verbatim; the only differences are the id, the command path, the env name
(`INNGEST_ARCHIVE_MODE` for `INNGEST_REARM_MODE`) and the extra `pass-environment-to-command` row for `hook`. adnanh/webhook
leaves an env var unset when the payload lacks the field, which is why the script reads `${INNGEST_ARCHIVE_HOOK:-}`.

### Orchestrator arms (`scripts/cutover-inngest.sh`)

One combined case arm `archive-stale-apps|archive-stale-apps-dry-run)` calling one helper
`_archive_call` (R3). The helper derives the mode from `$OP` through its own table, so no caller passes a mode:

```bash
case "$OP" in
  archive-stale-apps-dry-run) mode=dry-run ;;
  archive-stale-apps)         mode=apply ;;
  *) echo "::error::_archive_call: no mode for op=$OP"; exit 1 ;;
esac
```

- POST exactly like the `capture)` arm: `PAYLOAD=$(jq -nc --arg m "$mode" '{hook:"inngest-archive-stale-apps", mode:$m}')`, HMAC
  over `$PAYLOAD` with the canonical snippet (variable name `PAYLOAD`, the `|| SIG=""` tail), then `_sig_curl SIG -s --max-time 60
  -o <tmp> -w '%{http_code}' -X POST -H 'Content-Type: application/json' --data-binary "$PAYLOAD"
  "$BASE/inngest-archive-stale-apps"`. This adds the 20th canonical HMAC copy (`HM_NCOPY` 19 → 20 in
  `tests/scripts/argv-bearer-sweep/02-s2a-hmac.sh`; the S4 count in `05-s4-through-guard2-row12.sh` moves with it). Place the
  arm **outside** the `registry-probe)` … `rearm)` range that sweep scans as one block.
- 200 (amended, simplicity F4): one `::notice::archive-stale-apps <mode>: <the hook's JSON, compact and scrubbed>`; then for the
  dry-run the line "approve the write only if this matches the runbook's expected dry-run output", and for apply the read to
  run after the next hourly probe: `doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 2h
  --grep SOLEUR_INNGEST_SERVER_PROBE`.
- Non-200 (amended, Q2): extract the fixed-token line (`REFUSED|PARTIAL|POSTCHECK_FAILED|FAILED` + `reason=`) and emit
  `::error::op=$OP: $status reason=$reason (HTTP $CODE). Next action: the runbook reason table, <runbook anchor>.` plus
  `archived=` when present. No per-reason copy of the table. Without the line: the bounded `_body_head`. Exit 1.

### Workflow (`.github/workflows/cutover-inngest.yml`)

- Header op map: three lines for the new ops.
- `options:` add `archive-stale-apps-dry-run`, `archive-stale-apps` (no restore op, Q1; no `restore_app_ids` input).
- `environment:` → `(inputs.op == 'rollback' || inputs.op == 'resume' || inputs.op == 'backup' || inputs.op ==
  'archive-stale-apps') && 'inngest-cutover' || 'deploy-channel'`, with a
  comment block (#12742) explaining why the write op is gated with no credential ternary (their write rides the ambient
  deploy-channel webhook trio, which the `infra-credentials` loader resolves from `DOPPLER_TOKEN_DEPLOY_CHANNEL`, seeded on both
  environments per `deploy-channel-environment.tf`).

## Files to Create

- `apps/web-platform/infra/inngest-archive-stale-apps.sh` — the hook script (modes dry-run / apply).
- `apps/web-platform/infra/inngest-archive-stale-apps.test.sh` — behavioural suite with a `curl` stub on `PATH` (dispatches on the
  GraphQL operation name to fixture JSON, appends every request body to a call log) and a `logger` stub (the
  `run_probe_logcap` shape in `inngest-registry-probe.test.sh`).

## Files to Edit

- `apps/web-platform/infra/hooks.json.tmpl` — new hook object; `*_b64` key in the `infra-config` `pass-file-to-command` array.
- `apps/web-platform/infra/infra-config-apply.sh` — FILE_MAP row `INNGEST_ARCHIVE_STALE_APPS_SH_B64|/usr/local/bin/inngest-archive-stale-apps.sh|755|root:root`
  (next to the `INNGEST_REGISTRY_PROBE_SH_B64` row).
- `apps/web-platform/infra/infra-config-install.sh` — DEST_SPEC `["/usr/local/bin/inngest-archive-stale-apps.sh"]="755 root:root"`.
- `apps/web-platform/infra/push-infra-config.sh` — payload `"inngest_archive_stale_apps_sh_b64": "$(base64 -w0 < …)"` and the
  header comment's script list.
- `apps/web-platform/infra/server.tf` — `file("${path.module}/inngest-archive-stale-apps.sh")` in `triggers_replace` of both
  `terraform_data.deploy_pipeline_fix` and `terraform_data.deploy_pipeline_fix_web2`; on the web-2 sibling: `provisioner "file"`
  (next to the `inngest-doublefire-probe.sh` one), the `chown root:root` and `chmod 0755` lists, and the `sha256sum` verify line.
- `.github/workflows/apply-deploy-pipeline-fix.yml` — `paths:` entry under the #6178 probe block.
- `plugins/soleur/test/ship-deploy-pipeline-fix-gate.test.ts` — `TRIGGER_FILES` entry.
- `plugins/soleur/skills/ship/SKILL.md` — `DEPLOY_PIPELINE_FIX_TRIGGERS=(` entry and the `DPF_REGEX` alternation (no
  `description:` change; Phase 1.8 does not fire). **Byte budget:** measured 273834 bytes against the 273955 ceiling in
  `plugins/soleur/test/skill-body-budget.json` (121 free). The two additions (~90 bytes) leave ~31, under the 50-byte margin,
  and the sibling trigger-list bullet the doublefire precedent added would go over. Do not add that bullet; trim an equal
  number of bytes from nearby prose in the same section so at least 50 bytes stay free (never raise the ceiling).
- `tests/scripts/argv-bearer-sweep/02-s2a-hmac.sh` — `HM_NCOPY == 19` → `20` in `hm_audit_ok` (R3).
- `tests/scripts/argv-bearer-sweep/05-s4-through-guard2-row12.sh` — the S4 copy count that tracks the same HMAC copies (read the
  file at implementation time and move its count by one).
- `plugins/soleur/test/preflight-discoverability-test.test.ts` — `BASELINE_DECLARED_PROBES = 103` → `104` with the
  PLACEMENT/TRUTH/NO SUBSTITUTE comment (this plan declares a non-placeholder `credentials_required`).
- `apps/web-platform/infra/inngest-cli-staleness.test.sh` (`followers=(`) and `inngest-cli-staleness-mutation.test.sh` (its
  follower list) — add the new script and its test; both carry the canonical `inngest vX.Y.Z` claim in their headers (the
  script depends on the `apps` read and `deleteApp`, so a pin bump must re-verify it). The hook is also a required claim
  location, and mutation row `x` rewords its header and must go red.
- `apps/web-platform/infra/inngest-cli.provenance.md` — add the new script to the "Schema pinned for the GQL probes" row and the
  test to the companion-test row. #13153 edits this file too: keep both on rebase.
- `apps/web-platform/infra/vector.toml` — `"inngest-archive-stale-apps"` in Source 4 `include_matches.SYSLOG_IDENTIFIER` and in
  the Source 1 and Source 2 `exclude_matches` mirrors.
- `apps/web-platform/infra/web-host-provisioner-parity.test.sh` — ALLOWLIST waiver entry for
  `/usr/local/bin/inngest-archive-stale-apps.sh` (the #9151 FILE_MAP running-host-artifact reason).
- `scripts/lib/test-affected-paths.sh` — map the script to its test (next to the doublefire mapping).
- `apps/web-platform/infra/suite-durations.tsv` and `apps/web-platform/infra/suite-shard-legs.tsv` — rows for the new test.
- `.github/workflows/cutover-inngest.yml` — ops, input, environment ternary, env map, header.
- `scripts/cutover-inngest.sh` — `_archive_call` helper + three case arms.
- `apps/web-platform/infra/cutover-inngest-workflow.test.sh` — `HOOK_IDS` member; choice + case-arm asserts; reviewer-gate loop
  gains the two write ops and a NEGATIVE row for the dry-run op; `ENV_OPS == CRED_OPS ∪ WEBHOOK_WRITE_OPS`; `_G2_ENV_OPS` and
  `_G2_LABELS` literals; write-mode-literal scoping (Guard 2). (The `deleteAppByName` static backstop lives in
  `inngest-archive-stale-apps.test.sh`, Guard 3.)
- `knowledge-base/engineering/operations/runbooks/inngest-server.md` — new section "Stale app rows: `op=archive-stale-apps`
  (#12742)" after "Public sdk_url poll"; the post-replace bullet "This is read, not paged (deferred, #12742)" points to it.
- `knowledge-base/engineering/architecture/decisions/ADR-100-inngest-dedicated-single-host-singleton-control-plane.md` — addendum.
- `knowledge-base/engineering/architecture/diagrams/model.c4` — one new `hetzner -> inngest` relationship (below) and
  `model.likec4.json` regenerated with `scripts/regenerate-c4-model.sh`.

## Open Code-Review Overlap

2 open scope-outs mention these files:

- #2197 (billing `SubscriptionStatus` type, mentions `server.tf`) — **Acknowledge**: unrelated concern (billing throttle docs),
  this plan only appends hash/provisioner entries.
- #3216 (DPF regex canary review, mentions `ship-deploy-pipeline-fix-gate.test.ts`) — **Acknowledge**: its findings were
  resolved inline; this plan adds one `TRIGGER_FILES` member under the same parity test.

## Implementation Phases

0. **Capture fixtures (local only, never production).** Run the pinned `inngest v1.45.1` image locally (`inngest start` with a
   throwaway Postgres or the default SQLite, two unreachable `--sdk-url` values plus one reachable stub SDK) and capture the
   real bodies: the `apps`/`functions` read, a `deleteApp` response, an `errors` envelope, `app(id:)` on an archived row, and
   `createApp` when its ping fails. Check that the listed ids equal `DeterministicAppUUID(url)` for the placeholder rows. Commit
   the captured bodies as fixtures (synthesized ids only, `cq-test-fixtures-synthesized-only`). If Docker is unavailable, say so
   in the PR body and keep the source-read fixtures, marked as such.
1. **Tests first (RED).** Write `inngest-archive-stale-apps.test.sh` from the Guard Contract matrices below (fixtures from
   Phase 0) and the `cutover-inngest-workflow.test.sh` additions. Run both; every new case fails.
2. **Hook script (GREEN).** Implement the script until the suite passes; `shellcheck` clean.
3. **Registration.** All registration sites in Files to Edit; run `web-host-provisioner-parity.test.sh`,
   `infra-config-apply.test.sh`, `ship-deploy-pipeline-fix-gate.test.ts`, `apps/web-platform/test/infra/vector-admission.test.sh`,
   `journald-config.test.sh`, `test-pyramid-fixtures.test.sh`.
4. **Op wiring.** Workflow + orchestrator + workflow test; `actionlint .github/workflows/cutover-inngest.yml`,
   `shellcheck scripts/cutover-inngest.sh`, `bash apps/web-platform/infra/cutover-inngest-workflow.test.sh`,
   `bash tests/scripts/test-infra-privileged-tier-census.sh` (no change expected; it must stay green).
5. **Docs + architecture.** Runbook section; ADR-100 addendum; C4 edge + regenerate; `c4-code-syntax.test.ts`,
   `c4-render.test.ts`, `plugins/soleur/test/c4-count-parity.test.sh`.
6. **Housekeeping.** Confirm `git ls-files scripts/followthroughs | grep -c inngest-verify-clean-10390` prints `0`; post the #10390
   audit comment at ship time.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-100 with `## Addendum — 2026-12-02 (#12742) — stale app rows are archived by a gated op, never by name`: app rows
persist in the dedicated Supabase Postgres across host replaces; under `inngest start` every errored row is pinged each tick;
stale placeholder rows are removed only through `cutover-inngest.yml op=archive-stale-apps` (`deleteApp(id)`, soft delete,
reviewer-gated; forward-only after Q1, no restore op); `deleteAppByName` is
forbidden (it deletes the first match and every placeholder is named `""`); the known re-appearance path is the loopback
`SDK_URL` default (#13371). No new ADR: this extends ADR-100's control-plane decision, it does not reverse it.

### C4 views

Read all three model files (`model.c4`, `views.c4`, `spec.c4`). Enumeration:

- External human actor: none new (the owner dispatch is already modelled by `founder -> github` reviewer-gated dispatch edges).
- External system / vendor: none new (GitHub Actions, Cloudflare tunnel, Better Stack already modelled).
- Containers touched: `hetzner` (web hosts run the hook) → `inngest` (GraphQL on `:8288`), and `inngest -> inngestPostgres`
  (already modelled: "Config + run history").
- Relationship change: today `hetzner -> inngest` carries only the READ consumer probe (#7228). The new hook WRITES app rows.
  Add: `hetzner -> inngest "Archives the two stale app rows (deleteApp), reviewer-gated via
  cutover-inngest.yml (#12742)" { technology "curl POST /v0/gql (private net)" }`. Both elements are already
  in the views that render `hetzner -> inngest`, so no `views.c4` include change.
- Cardinalities: no count in `model.c4` changes (no cron monitor, heartbeat slug or terraform_data resource is added).
  `plugins/soleur/test/c4-count-parity.test.sh` passed 13/13 at plan time and must pass after the edit.

### Sequencing

The ADR addendum describes the shipped mechanism (true at merge). The live archive happens later on the owner's go; the
addendum states that the op exists and is gated, not that it has run.

## User-Brand Impact

- **If this lands broken, the user experiences:** at merge, a broken `hooks.json.tmpl` render or FILE_MAP row fails the
  `deploy_pipeline_fix` auto-apply, which delays the next web deploy (no user-visible change until fixed). At dispatch, a guard
  defect that archived the PUBLIC app row would stop function invocation for every user's scheduled work (agent runs,
  reminders, email triage) until the SDK re-syncs (the next web deploy, or the runbook's PUT re-sync; `UpsertAppByName`
  revives the named row). The runbook names the re-sync as the fix for a lost public row (there is no restore op, Q1).
- **What the merge itself changes in production:** merging pushes the new hook and script to web-1 and web-2
  (`apply-web-platform-infra.yml` on `apps/web-platform/infra/**` and `apply-deploy-pipeline-fix.yml` both fire). That adds an
  idle, HMAC-gated hook; it sends nothing to `:8288` until someone dispatches an op. The PR body states this in its first line.
  The merge also restarts services on both web hosts: `webhook.service` (the infra-config handler's self-restart after a
  `hooks.json` change, and `infra_config_handler_bootstrap` re-runs because `infra-config-apply.sh`/`infra-config-install.sh`
  changed), and `systemd-journald` plus `vector.service` (`terraform_data.journald_persistent{,_web2}` re-fire on
  `vector.toml`). Guards: the `hooks.json` parse gate (`HOOKS_PARSE_OK=0` keeps the previous table and skips the self-restart)
  and `vector validate` with the `vector.toml.prev` restore. Known restart/push race (77a219ef32): if the post-merge
  `apply-deploy-pipeline-fix.yml` run is red with `files_total` below the expected count, do NOT re-run it (no trigger hash
  changes, so it is a no-op); bump `redeploy-nonce` in `push-infra-config.sh` through a PR.
- **A write left pending holds the scheduler's restart lane:** the gated `op=archive-stale-apps` run waits for approval inside
  the `deploy-inngest-restart` concurrency group, which blocks `deploy-inngest-image`, `restart-inngest-server` (including the
  watchdog's automatic restart of a wedged scheduler) and `inngest-key-rotate`. Dispatch it only when ready to approve at
  once; reject it or `gh run cancel <id>` if not approving within minutes (runbook step 2).
- **If this leaks, the user's data is exposed via:** nothing user-owned flows through the hook: it reads app ids, URLs, names,
  error strings and counts, and ships only ids, the two fixed URLs, counts and enum tokens. No GraphQL error text leaves the
  host.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** the worst case is a fleet-wide scheduling pause, not one user's data exposure; it is
  prevented by exact-URL + name + functionCount + error predicates, a pre-write refusal on any unexpected row, a dry-run, and a
  human reviewer gate, and it is recoverable without SSH (dry-run then apply; SDK re-sync for the public row).

## Observability

```yaml
liveness_signal:
  what: "One SOLEUR_INNGEST_ARCHIVE_STALE_APPS journald marker per hook run (tag inngest-archive-stale-apps, shipped by vector.toml Source 4) plus the workflow run's ::notice::/::error:: annotation"
  cadence: "per dispatch (one-shot op; no schedule)"
  alert_target: "the dispatching run's failure status and its ::error:: line (GitHub Actions notification to the dispatcher); Better Stack row for after-the-fact reads"
  configured_in: "apps/web-platform/infra/vector.toml (Source 4 include_matches.SYSLOG_IDENTIFIER) and scripts/cutover-inngest.sh (archive-stale-apps arms)"
error_reporting:
  destination: "workflow run log (::error:: with reason token and runbook anchor) + Better Stack marker (outcome/reason enums)"
  fail_loud: true
failure_modes:
  - mode: "precondition refusal (unexpected_app, public_missing, duplicate_public, public_row_error, public_row_empty, duplicate_url, not_placeholder, owns_functions, not_stale)"
    detection: "hook exit 1 → webhook HTTP 500 body 'REFUSED reason=<enum>' → orchestrator ::error::; marker outcome=refused reason=<enum>"
    alert_route: "failed workflow run"
  - mode: "unreadable state (read_failed, gql_errors, malformed)"
    detection: "webhook response body 'REFUSED reason=<enum>' → orchestrator ::error:: in the workflow run log; marker via vector Source 4; no GraphQL text shipped"
    alert_route: "failed workflow run"
  - mode: "bad input (bad_mode) or dependency_missing"
    detection: "webhook response body 'REFUSED reason=<enum>' (or the orchestrator's own no-mode refusal) → ::error:: in the workflow run log; marker via vector Source 4"
    alert_route: "failed workflow run"
  - mode: "script died before writing an outcome (FAILED reason=internal)"
    detection: "EXIT-trap line in the webhook response body with rc/line and archived= from DELETED_JSON → ::error::; marker via vector Source 4"
    alert_route: "failed workflow run"
  - mode: "orchestrator timeout (HTTP 000) on a write op: hook may still be running"
    detection: "orchestrator ::error:: says state unknown: wait ~2 min, run the dry-run; the runbook's HTTP 000 read (Q4)"
    alert_route: "failed workflow run"
  - mode: "partial write (a deleteApp failed after an earlier one succeeded)"
    detection: "hook exit 1, body 'PARTIAL archived=<id>@<url>'; marker outcome=partial"
    alert_route: "failed workflow run; the ::error:: points at the runbook reason table (dry-run, then apply)"
  - mode: "postcheck failed (a stale row still listed, or a function count moved)"
    detection: "webhook response body 'POSTCHECK_FAILED reason=<enum>' → ::error:: in the workflow run log; marker outcome=postcheck_failed via vector Source 4"
    alert_route: "failed workflow run"
  - mode: "webhook path down (CF Access, tunnel, webhook.service) or hook not delivered (404)"
    detection: "orchestrator non-200 without the fixed-token line → ::error:: with bounded _body_head; isolate with op=inventory"
    alert_route: "failed workflow run"
  - mode: "a stale row re-appears later (loopback SDK_URL default, #13371)"
    detection: "vector Source 4 (SOLEUR_INNGEST_SERVER_PROBE hourly row): sdk_app_url lists the stale URL again"
    alert_route: "read, not paged (runbook verification step); follow-up #13371"
logs:
  where: "Better Stack Logs source 2457081 (journald → Vector Source 4) and the GitHub Actions run log"
  retention: "Better Stack plan retention; Actions run logs 90 days"
discoverability_test:
  # Post-dispatch check: the marker exists only after an op runs. The producer is op=archive-stale-apps-dry-run (it also emits
  # the marker). This pipeline dispatches nothing, so this check runs after the owner's first dispatch. Run it inside
  # `doppler run -p soleur -c prd_terraform --` (the script's own usage line); the verb stays `bash` for preflight Check 10.
  command: "bash scripts/betterstack-query.sh --since 24h --grep SOLEUR_INNGEST_ARCHIVE_STALE_APPS"
  expected_output: "SOLEUR_INNGEST_ARCHIVE_STALE_APPS"
  credentials_required: "BETTERSTACK_QUERY_* read-only from prd_terraform — the marker exists only in the Better Stack warehouse; no unauthenticated read reaches a journald row shipped off the web host"
```

## Encryption Posture

```yaml
at_rest: []  # no new persistent store; app rows already live in the dedicated Supabase Postgres (existing posture, ADR-100)
in_transit:
  - connection:        GHA runner (cutover-inngest.yml) -> https://deploy.soleur.ai/hooks/inngest-archive-stale-apps (Cloudflare Access + tunnel to web-1's webhook)
    enforced_at:       scripts/cutover-inngest.sh (_sig_curl: fixed https BASE, credentials on curl's stdin config, never argv)
    tls:               https (TLS 1.2+ at the Cloudflare edge; curl default verification)
    cert_verification: on
    does_not_defend:   a holder of the deploy-channel trio (WEBHOOK_DEPLOY_SECRET + the CF Access pair) can POST mode=apply directly and bypass the inngest-cutover reviewer gate; the gate binds only this workflow path (the same posture as every existing webhook write hook). A captured signed body can be replayed until the secret rotates (no hook in hooks.json.tmpl checks a timestamp or nonce; a replayed apply is a no-op on an empty set). The inngest-cutover gate has one reviewer and no prevent_self_review, so it is a typed confirmation by the dispatcher, not a second person's approval
    disclosed_as:      not-publicly-claimed
```

Notes: the private leg (web-1 → `10.0.1.40:8288/v0/gql`) is not a new connection: the hook sources `inngest-registry-probe.sh`
and uses its link-env resolution (http on the private subnet, or https to `10.0.1.40:8443` with the pinned CA once the #10136
link flag selects it), the same transport the registry, doublefire and consumer probes use.

## Guard Contract

### Guard 1 — no write before every precondition (hook script)

**Property.** `deleteApp` is called only for rows whose url is exactly one of the two stale URLs, with `name == ""`,
`functionCount == 0` and a non-empty `error`, and only after one complete, error-free read showed exactly one healthy, non-empty
public row and no other row.

**Assembly.** The chokepoint is `_gql` (the only `curl` call to `$GQL_URL` in the script); the only mutation strings are the
`DELETE_M` constant. Inputs: `INNGEST_ARCHIVE_MODE` (dispatch), the single `_read_state` response, the classify
pass, and the per-row loop that calls `_gql "$DELETE_M"`. The test observes the chokepoint through the `curl` stub's call log,
written AT CALL TIME, so order is observable.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Fixture with the public row removed | RED: exit 1, `reason=public_missing`, 0 mutation calls in the log |
| 2 | Stale `10.0.1.10` row with `functionCount: 1` | RED: `owns_functions`, 0 mutation calls |
| 3 | Second member after a compliant first: `10.0.1.10` row compliant, `localhost` row with `name: "soleur"` | RED: `not_placeholder`, 0 mutation calls (the first row is NOT archived) |
| 4 | Response with `errors: [{message:…}]` plus a complete-looking `data` | RED: `gql_errors`, 0 mutation calls, and the message text absent from stdout and the logger log |
| 5 | A fourth row `http://10.0.1.11:3000/api/inngest` | RED: `unexpected_app` |
| 6 | Own dispatch: `INNGEST_ARCHIVE_MODE` unset, `APPLY`, `apply ` (trailing space), `dryrun` | RED: `bad_mode`, ZERO curl calls of any kind |
| 7 | Reorder: move the classify/refusal block after the first `_gql "$DELETE_M"` | RED: case 2/3 log shows 1 mutation call at refusal time |
| 8 | Stale row with `error: null` | RED: `not_stale` |
| 9 | Public row with `error: "unreachable"` / `functionCount: 0` | RED: `public_row_error` / `public_row_empty` |

| 10 | Read times out (stub exits 28 on the read) | RED: `read_failed`, exit 1, one fixed-token line, 0 mutation calls (no silent `set -e` death) |
| 11 | Source mutant: `_gql` returns curl's exit code instead of 0 | RED: row 10 prints nothing / the EXIT trap's `reason=internal` instead of `read_failed` |
| 12 | App `id` not a lowercase UUID, or `functionCount` the string `"a[$(touch $TMP/pwned)]"` | RED: `malformed`, 0 mutation calls, `$TMP/pwned` absent |
| 13 | Payload `hook` missing or another hook's name; `mode` unset (a body signed for another hook) | RED: `bad_mode`, ZERO curl calls |

Source-mutant rows (7, 11, and Guard 3/4 mutants) are applied with `sed` to a scratch copy of the script inside the suite; each
must turn its target case RED, and the suite counts mutants separately from behaviour cases in its declared floor (R5).

Harness rows: (a) replace the `curl` stub with one that returns the canonical "before" fixture for EVERY request → Guard 4's
canonical apply case must go RED with exit 1 and `reason=stale_remaining`; (b) must-PASS non-canonical input: rows in reverse order with the public row last
and different function ids at the same count → archives both stale rows, exit 0; (c) must-PASS: only the `localhost` row left
(the other already archived) → archives one; (d) the suite asserts its own executed-case count equals the declared count.

**Anchor.** No stored value is compared; the predicates are literals in the script reviewed in this PR.

### Guard 2 — reviewer gate covers every write mode (workflow test)

**Property.** Every op that maps to the `apply` mode resolves to the `inngest-cutover` environment, and no other
request reaches the `inngest-archive-stale-apps` hook.

**Assembly.** (R3) The `environment:` ternary; the `_G2_ENV_OPS` and `WEBHOOK_WRITE_OPS` literals and the equality
`ENV_OPS == CRED_OPS ∪ WEBHOOK_WRITE_OPS`; the op→mode `case "$OP"` table inside `_archive_call` (parsed from the function body:
each `<op>) mode=<m> ;;` line, default arm must refuse). The guard asserts {ops whose mode is `apply`} ==
`WEBHOOK_WRITE_OPS`, the `#9927 G2` row asserts the ternary's op set == `_G2_ENV_OPS`, and the dry-run op maps to `dry-run`.
Census of transport sites (amended, Q3): every `curl` / `_sig_curl` / `_bearer_curl` invocation in `scripts/cutover-inngest.sh`
must classify as `$BASE/<id in HOOK_IDS>`, a literal external host or a wrapper's `"$@"`; anything else (a variable-built
`"$BASE/$hook"`, an id outside `HOOK_IDS`) lands in a red *unclassified* bucket. Owners are pinned only for the archive hook:
exactly one site, inside `_archive_call`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop `inputs.op == 'archive-stale-apps'` from the ternary | RED (the `G2_ENV_SET == _G2_ENV_OPS` row, re-run on the mutated copy) |
| 2 | Map `archive-stale-apps-dry-run` to `mode=apply` in the table | RED (write mode for an op outside `WEBHOOK_WRITE_OPS`) |
| 3 | Second member: add a table row `archive-stale-apps-force) mode=apply ;;` after the apply row, not in the ternary | RED (`write_set`, `rows`) |
| 4 | Own dispatch: the table's default arm sets a mode instead of refusing | RED |
| 5 | A raw `_sig_curl … "$BASE/inngest-archive-stale-apps"` outside `_archive_call` | RED (census: `census_misplaced`, `archive_sites`) |
| 6 | A `_sig_curl` whose target is `"$BASE/$hook"` with `hook=inngest-archive-stale-apps` | RED (unclassified bucket) |
| 7 | Add `archive-stale-apps-dry-run` to the ternary | RED (negative row via the `G2_ENV_SET == _G2_ENV_OPS` row: the dry-run stays ungated, CTO D1) |
| 8 | Floor: the parsed table has zero rows (function renamed) | RED (exactly 2 rows expected) |

Harness rows: must-PASS reordering of the ternary's `||` terms (judged by the same env-set extraction); must-PASS a comment naming `apply` inside the combined arm
(comments, including trailing ones, are stripped before the parse).

**Anchor.** `_G2_ENV_OPS` and `WEBHOOK_WRITE_OPS` are literals in the test, never derived from the workflow, so widening the
gate set needs a reviewed edit to the test as well as the workflow.

### Guard 3 — `deleteAppByName` never ships, and only allowlisted operations reach `:8288`

**Property.** No request the hook sends is a `deleteAppByName` (or any mutation other than `ArchiveStaleApp`).

**Assembly.** Behavioural (primary): the `curl` stub compares the request's `.query` byte-for-byte with the two query strings
written literally into the test file (not read from the script), and rejects anything else, any body containing `ByName`
included, logging `forbidden_op`; every case asserts zero `forbidden_op` entries. Static (backstop, amended): in
`inngest-archive-stale-apps.test.sh` (`case_g3_repo_static`), `git grep --untracked` minus `knowledge-base/**` and that suite,
comments included, must contain no `deleteAppByName` (AC3's command), with a non-vacuity row that the same grep finds the
prohibition text under `knowledge-base/`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `deleteAppByName(name: "")` to `DELETE_M` | RED (static and behavioural) |
| 2 | Build the name by concatenation (`"deleteApp""ByName"`) | RED (behavioural: query differs from the test's literal) |
| 3 | Change one character of `READ_Q` | RED (behavioural: byte comparison) |

Harness rows: must-PASS: the header comment "NEVER deleteAppByName" and a trailing `# never deleteAppByName` stay green.

**Anchor.** None; behaviour is checked on every run.

### Guard 4 — apply exits 0 only on a verified end state

**Property.** An `apply` run exits 0 only when a fresh re-read lists exactly one app (the public URL, same id) and both the
top-level `functions` count and the public `functionCount` equal their pre-write values.

**Assembly.** The second `_read_state` call after the delete loop and the comparison against the values captured by the first
read; the `curl` stub serves a separate "after" fixture for the second read.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | After-fixture still lists the `localhost` row | RED: exit 1, `reason=stale_remaining` |
| 2 | After-fixture `functions` one shorter | RED: `reason=functions_changed` |
| 3 | After-fixture public `functionCount` changed (second member after a compliant total) | RED: `reason=public_functions_changed` |
| 4 | After-fixture is an `errors` envelope | RED: `reason=postcheck_unreadable` |
| 5 | Own dispatch: delete the re-read call | RED: the call log must show 2 reads for a successful apply |
| 6 | Second `deleteApp` times out (stub logs the call, then exits 28) while the after-read shows that row archived | `PARTIAL` with BOTH ids in `archived` (derived from the re-read, not the loop counter); source mutant that reports "archived-so-far" from the counter goes RED |
| 7 | (removed, Q1) `restore_ids` on `functions_changed` or a refusal | moot: there is no rollback line; every postcheck failure lists `archived=` |

Harness rows: must-PASS: after-fixture with the public row's `error` refreshed to `null` and the same counts.

**Anchor.** The before-values come from the same run's first read, not from a stored file.

## Task Design

Not applicable: no new workflow file, schedule, Inngest function, timer or daemon is created. The three ops are
dispatch-only arms of the existing `cutover-inngest.yml`.

## Domain Review

**Domains relevant:** Engineering, Legal (informational)

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled the design forks D1-D11 (above). Key engineering risks: the parity pins in
`cutover-inngest-workflow.test.sh` (amended, not bypassed) and webhook body purity.

### Legal

**Status:** reviewed
**Assessment:** No legal artifact changes in this PR. The op is the remedy the CTO ruling sequences ahead of ledger row 6 and
the CLO wording item; when the owner dispatches it relative to the 2026-12-10 exception date is a schedule decision for the
owner, and the CLO rules on what a lapse would mean (CTO ruling §4). No CLO spawn: the plan produces no legal claim.

No Product/UX surface (no UI file in Files to Create/Edit).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "A web-host hook script modeled on `apps/web-platform/infra/inngest-registry-probe.sh` / `inngest-doublefire-probe.sh` (reach the dedicated host's :8288 GraphQL over the private subnet, via the existing /hooks channel, HMAC-signed, no SSH)" [brief] | Files to Create: `inngest-archive-stale-apps.sh`; hooks.json entry | mapped |
| 2 | "reads `apps { id name url functionCount error }` (verify the exact GQL field names against the v1.45.1 schema)" [brief] | `READ_Q`; Research Insights schema table | mapped |
| 3 | "selects ONLY rows whose url is exactly `http://10.0.1.10:3000/api/inngest` or `http://localhost:3000/api/inngest`, with `name == \"\"` and `functionCount == 0`" [brief] | classify pass; Guard 1 | mapped |
| 4 | "refuses (non-zero, named reason, no write) if the public `https://app.soleur.ai/api/inngest` row is missing, or any selected row owns functions, or the read is partial/malformed" [brief] | refusal enum; Guard 1 rows 1, 2, 4 | mapped |
| 5 | "calls `deleteApp(id)` per selected row. NEVER `deleteAppByName`" [brief] | `DELETE_M`; Guard 3 | mapped |
| 6 | "re-reads and asserts only the public row remains and the registered function count is unchanged; prints the archived ids/urls so `createApp(url)` rollback is possible" [brief] | postcheck; Guard 4; output `archived` + `restore_ids` | mapped |
| 7 | "emits SOLEUR_* markers to journald (allowlisted to Better Stack) for each outcome, never GQL error bodies" [brief] | marker; vector.toml; Guard 1 row 4 | mapped |
| 8 | "supports a dry-run (read + select + preconditions, no write)" [brief] | `mode=dry-run` | mapped |
| 9 | "Wire `op=archive-stale-apps` (and a dry-run form) into `.github/workflows/cutover-inngest.yml` + `scripts/cutover-inngest.sh`. The write op MUST run under the `inngest-cutover` environment" [brief] | workflow + orchestrator; Guard 2 | mapped |
| 10 | "Register the hook/script wherever the existing inngest probe hooks are registered and delivered (infra-config push, hooks config, vector allowlist), and add tests alongside the existing cutover-inngest workflow/hook tests (selection, refusal arms, no deleteAppByName, environment gating)" [brief] | registration Files to Edit; both test files | mapped |
| 11 | "Runbook: add the op, its verification (…) and rollback (`createApp` with each archived URL) to `knowledge-base/engineering/operations/runbooks/inngest-server.md`" [brief] | runbook section; recovery is dry-run then apply | mapped — amended by Q1: no restore op (the archived rows are inert) |
| 12 | "Housekeeping riding this Inngest PR: delete `scripts/followthroughs/inngest-verify-clean-10390.sh` (and any reference to it)" [brief] | — | descoped — justification: already deleted on `main` by PR #11381 (`101b34a974`); remaining mentions are historical records; audit comment on #10390 instead (CTO D11) |
| 13 | "do NOT dispatch it" / "never dispatch cutover-inngest … and never write to Doppler or production" [brief] | Implementation Phases contain no dispatch; Acceptance Criteria AC14 | mapped |
| 14 | "Use `Ref #12742` (not Closes)" [brief] | frontmatter `closes: ""`; PR body | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `inngest-archive-stale-apps.sh`, `hooks.json.tmpl` | asks 1-8 | asked |
| `inngest-archive-stale-apps.test.sh`, `cutover-inngest-workflow.test.sh` | ask 10 | asked |
| registration files (infra-config-apply/install, push-infra-config, server.tf, apply-deploy-pipeline-fix.yml, ship SKILL + parity test, vector.toml, provisioner-parity waiver, test-affected-paths, suite tsvs) | ask 10 "wherever the existing inngest probe hooks are registered and delivered" | asked |
| `cutover-inngest.yml`, `scripts/cutover-inngest.sh` | ask 9 | asked |
| runbook section | ask 11 | asked |
| `mode=restore` + `op=archive-stale-apps-restore` + `restore_app_ids` input | — | removed by Q1 (was inferred from ask 11 under CTO D4) |
| `ENV_OPS == CRED_OPS ∪ WEBHOOK_WRITE_OPS` amendment, `_G2_*` literals | — | inferred — justification: the existing parity pins go red when ask 9's gate is added; CTO D5 |
| ADR-100 addendum, C4 edge, `model.likec4.json` | — | inferred — justification: `plugins/soleur/skills/plan/SKILL.md` Phase 2.10 (architecture is a plan deliverable; new write relationship web host → Inngest) |
| follow-up #13371 | — | inferred — justification: `wg-when-deferring-a-capability-create-a` (CTO D10) |

### Split Assessment

- Subsystems touched: 6 — `apps/web-platform`, `.github`, `scripts`, `tests`, `plugins/soleur`, `knowledge-base`
- Planned files: 29 (2 create + 27 edit, counting the generated `model.likec4.json` and the captured fixtures as part of the
  suite) | Estimated changed lines: ~1,450
  (script ~350, its suite ~450, orchestrator ~180, workflow test ~120, runbook ~120, registrations ~60, ADR/C4 ~40, workflow ~30)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — justification: the files above the 22 of the first draft are one-line count pins
  (`02-s2a-hmac.sh`, `05-s4-…`, `preflight-discoverability-test.test.ts`, staleness followers, provenance) that go red the
  moment the script lands, so they cannot ship separately; the roots outside `apps/web-platform` are lockstep registries
  (`ship-deploy-pipeline-fix-gate.test.ts` parity, `test-affected-paths.sh`, the workflow and its parity test) that go red if
  split from the script, and the ADR/C4 + runbook must ship with the mechanism (`plugins/soleur/skills/plan/SKILL.md` Phase 2.10).
  The only separable seam would leave a merged hook with no op or an op with no hook.

## Acceptance Criteria

- AC1: `bash apps/web-platform/infra/inngest-archive-stale-apps.test.sh` passes, prints its executed behaviour-case count and
  source-mutant count, both equal to the declared floors, and covers every row of Guards 1, 3 and 4 including the harness rows;
  every source mutant is shown RED. The suite also asserts every `reason=` token the script can print appears in the runbook's
  reason table.
- AC2: `bash apps/web-platform/infra/cutover-inngest-workflow.test.sh` passes with the new asserts (Guard 2 rows, `HOOK_IDS`
  member, choice asserts for both ops, `_G2_ENV_OPS="archive-stale-apps backup resume rollback"`, `_G2_LABELS` including the
  two labels). (Amended, Q1: the restore op, its label and `CUTOVER_RESTORE_APP_IDS` are gone.)
- AC3: `git grep -l deleteAppByName -- ':!knowledge-base' ':!*inngest-archive-stale-apps.test.sh'` prints nothing (amended:
  the static backstop moved into that suite, so the workflow suite no longer names the token), and the set of named mutations
  in the script is exactly the one constant: `grep -oE "'mutation [A-Za-z]+" apps/web-platform/infra/inngest-archive-stale-apps.sh | sort -u | tr '\n' ' '`
  prints `'mutation ArchiveStaleApp ` (and `grep -c "'mutation "` prints `1`). (Amended, Q1: `RestoreStaleApp` is gone.)
- AC4: a dry-run never issues a mutation: the suite's dry-run cases assert 0 `ArchiveStaleApp` lines in the call log.
- AC5: on success stdout is one JSON object (`jq -e 'type=="object"'`) and stderr is empty; on refusal stdout is exactly one
  line matching `^inngest-archive-stale-apps: (REFUSED|PARTIAL|POSTCHECK_FAILED|FAILED) mode=[a-z-]+ reason=[a-z_]+` and contains
  no fixture error message; the exit code is 1 for every non-success.
- AC6: exactly one line matching `^SOLEUR_INNGEST_ARCHIVE_STALE_APPS mode=[a-z-]+ outcome=[a-z_]+ reason=` per run in the logger
  capture, tag `inngest-archive-stale-apps`, for every outcome; `grep -cE '^[[:space:]]*"inngest-archive-stale-apps",?$'
  apps/web-platform/infra/vector.toml` prints `3` (the Source 4 include and the Source 1/2 exclude mirrors) and
  `apps/web-platform/test/infra/vector-admission.test.sh` passes.
- AC7: the environment expression in `cutover-inngest.yml` gates `archive-stale-apps` and not
  `archive-stale-apps-dry-run` (amended, Q1: no restore op); `actionlint .github/workflows/cutover-inngest.yml` is clean.
- AC8: registration parity suites pass: `web-host-provisioner-parity.test.sh`, `infra-config-apply.test.sh`,
  `plugins/soleur/test/ship-deploy-pipeline-fix-gate.test.ts`, `journald-config.test.sh`, `test-pyramid-fixtures.test.sh`,
  `tests/scripts/test-infra-privileged-tier-census.sh`, `tests/scripts/argv-bearer-sweep/02-s2a-hmac.sh` and
  `05-s4-through-guard2-row12.sh` (20 HMAC copies), `inngest-cli-staleness.test.sh`, `inngest-cli-staleness-mutation.test.sh`,
  `plugins/soleur/test/preflight-discoverability-test.test.ts` (104), and `python3 scripts/lint-skill-body-budget.py` for `ship` with
  at least 50 bytes free.
- AC9: `shellcheck apps/web-platform/infra/inngest-archive-stale-apps.sh scripts/cutover-inngest.sh` is clean.
- AC10: this branch does not change `inngest-doublefire-probe.sh` or `inngest-registry-probe.sh` (`git diff --quiet
  "$(git merge-base origin/main HEAD)" HEAD -- apps/web-platform/infra/inngest-doublefire-probe.sh
  apps/web-platform/infra/inngest-registry-probe.sh`; merge-base, not `origin/main`, so a sibling merge such as #13153 cannot
  flip it).
- AC11: the runbook section exists with the read command for the resolve-origin check (`doppler run -p soleur -c prd_terraform
  -- bash scripts/betterstack-query.sh --since 15m --grep 'Rejected origin: http://10.0.1.10:3000'`) and the dry-run and write dispatch lines, the reason table, verification (next hourly
  `SOLEUR_INNGEST_SERVER_PROBE` row reads `sdk_sync=ok` and `sdk_app_url=https://app.soleur.ai/api/inngest!ok` only, with
  `registry_fns` unchanged; the first 5 minutes after the next web-1 container start show zero `[resolve-origin] Rejected
  origin: http://10.0.1.10:3000` rows), step 4 "No restore op" (amended, Q1: recovery is dry-run then apply), the dry-run's own
  Better Stack marker check before approval and the four-step HTTP 000 read (Q4), the `deleteAppByName` prohibition, the
  expected dry-run output word for word ("approve only if it matches"), the lost-public-row fix (SDK re-sync) and the #13371
  re-appearance note; CI's own invocation `python3
  scripts/lint-infra-no-human-steps.py --changed --base origin/main` passes.
- AC12: ADR-100 carries the 2026-12-02 addendum; `model.c4` carries the new `hetzner -> inngest` relationship;
  `model.likec4.json` is regenerated; `apps/web-platform/test/c4-code-syntax.test.ts`, `c4-render.test.ts` and
  `plugins/soleur/test/c4-count-parity.test.sh` pass.
- AC13: `git ls-files scripts/followthroughs | grep -c inngest-verify-clean-10390` prints `0`; the PR body states item 5 was
  already done by #11381.
- AC14: no step of this PR's pipeline dispatches (`gh workflow run`) `cutover-inngest.yml`, `inngest-host-replace`,
  `inngest-host` or any other production-mutating workflow, and nothing writes to Doppler. The PR body's first line states that
  the merge itself auto-applies the hook delivery to web-1/web-2 (idle until dispatched), and it uses `Ref #12742`.

## Test Scenarios

Hook suite (`inngest-archive-stale-apps.test.sh`), all through the `curl`/`logger` stubs:

1. dry-run, canonical (public + both stale) → `would_archive`, 2 selected, 0 mutations.
2. dry-run, no stale rows → `nothing_to_archive`, exit 0.
3. apply, canonical → 2 `ArchiveStaleApp` calls with the fixture ids, 2 reads, `archived` lists both.
4. apply, only `localhost` left → 1 call.
5. apply, nothing to archive (public preconditions pass) → exit 0, 0 calls; with the public row errored → `public_row_error`.
6. Guard 1 rows 1-9, Guard 3 rows, Guard 4 rows, each with exit code, reason token, mutation count and marker asserts.
7. apply, second `deleteApp` returns an `errors` envelope → exit 1, `PARTIAL reason=delete_failed`, first id listed only.
8-10. (removed, Q1) restore cases and `restore_ids_unexpected`; `mode=restore` is now a `bad_mode` case, 0 curl calls.
11. Missing `inngest-registry-probe.sh` beside the script → `dependency_missing`, 0 curl calls.
12. Timeouts: read (curl exit 28) → `read_failed`; every case prints exactly
    one fixed-token line (no empty body).
13. Death after a confirmed delete (a source mutant forces a `jq` failure after the first confirmed delete) → `FAILED
    reason=internal` line carries `archived=` for the first id; stderr is empty in the response.
14. (removed, Q1) restore URL constant.

Workflow suite: Guard 2 rows; the hook id exists in `hooks.json.tmpl` and the workflow targets `$BASE/inngest-archive-stale-apps"`;
the hook maps exactly `mode` and `hook` via `pass-environment-to-command`; `_archive_call` behaviour rows through a recording
`_sig_curl` stub (unknown op refuses with zero requests; the payload is `{hook,mode}`, signed over its exact bytes; `--max-time
60`; HTTP 200 prints the scrubbed JSON once; HTTP 000 on apply is "state unknown"; non-200 lines point at the runbook reason
table).

## Dependencies & Risks

- **Replay of a signed body** (security review P3-1): accepted residual, the same posture as every existing hook; disclosed in
  Encryption Posture `does_not_defend`. Adding a signed timestamp to one hook only would be a new pattern outside this PR's
  scope.
- **Orchestrator timeout on the write op:** apply's worst case (40 s) sits 20 s under `--max-time 60` (amended from 90 after
  Q1). On HTTP `000` the orchestrator never retries; it prints "state unknown, wait, then run the dry-run".
- **Rebase with #13153:** both touch the runbook and ADR-100 (append-at-end) and `scripts/cutover-inngest.sh` (comment lines only
  on its side). Resolve by keeping both.
- **Concurrent SDK re-sync** during `apply` (a web deploy) can move `functions` count between reads → `POSTCHECK_FAILED
  reason=functions_changed` after the rows were archived. Not harmful; the runbook reason table says
  to check for a running web release and re-run the dry-run after it. The op shares the
  `deploy-inngest-restart` concurrency group with the inngest deploy/restart workflows, not with web releases.
- **Gate bypass via the deploy-channel trio** (Encryption Posture `does_not_defend`): same posture as every webhook write hook;
  the environments are main-only, so a branch workflow cannot obtain the trio.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail
  `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- `inngest-registry-probe.sh` sets `readonly LOG_TAG` and `readonly FUNCTIONS_GQL_QUERY`: the new script must not assign either
  name after sourcing (a readonly reassignment aborts under `set -e` before any output, which reads as an empty webhook 500).
- Sourcing runs `_link_env_resolve` at source time; its `invalid` marker uses the registry tag. Do not "fix" that by copying the
  block.
- The webhook returns HTTP 500 for every non-zero exit; the orchestrator must classify by the body's fixed tokens, not by the
  status code.
- `_gql` must never return non-zero: under `set -euo pipefail` a curl exit 28 inside `$(…)` would kill the script with an
  empty body. The EXIT trap is the backstop, not the mechanism.
- The canonical HMAC snippet is pinned by `tests/scripts/argv-bearer-sweep/02-s2a-hmac.sh` (exactly N copies, `PAYLOAD` name,
  `|| SIG=""` tail). Copy it verbatim and bump the count; do not refactor the existing 19 copies.
- `plugins/soleur/skills/ship/SKILL.md` has ~121 bytes of budget; trim before adding.
- AC10 compares against the merge-base on purpose: #13153 edits `inngest-doublefire-probe.sh` and may merge first.
