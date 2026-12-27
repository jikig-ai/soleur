---
title: "ADR-032 — GitHub branch-protection ruleset as IaC"
status: accepted
date: 2026-05-16
plan: knowledge-base/project/plans/archive/20261013-014038-2026-05-16-feat-ci-required-ruleset-widening-via-terraform-plan.md
spec: knowledge-base/project/specs/archive/20261013-014038-feat-one-shot-pr-3888-ruleset-required-checks-widening/tasks.md
issue: 3888
supersedes: none
related:
  - ADR-006-terraform-remote-backend-r2.md
  - ADR-031-sentry-as-iac.md
---

# ADR-032 — GitHub branch-protection ruleset as IaC

## Status

Accepted (2026-05-16).

## Context

PR #3886 merged on 2026-05-16T13:59:41Z with the `lint fixture content` CI job
reporting `"conclusion": "FAILURE"` in the status-check rollup. The merge
proceeded because that job was not in the `CI Required` ruleset's
`required_status_checks` list (5 baseline entries: `test`,
`dependency-review`, `e2e`, `CodeQL`, `skill-security-scan PR gate`).

The ruleset itself was created via the GitHub UI (ruleset id 14145388) and
mutated ad-hoc; there is no IaC trail for the policy that gates merges to
`main`. AGENTS.md `hr-all-infrastructure-provisioning-servers` mandates
Terraform for branch protections, but no `infra/github/` Terraform root
existed. Closing the documented merge-through failure mode requires both
(a) widening the required-check set to cover the secret-scan family + the
non-secret-scan correctness gates (`lockfile-sync`,
`service-role-allowlist-gate`, `tc-document-sha-guard`), and (b) bringing
the ruleset into IaC so future widenings are PR-reviewable.

Eight further secret-scan and guard-script jobs run on every PR
unconditionally but are not currently required; any one of them could fail
and merge silently, as `lint fixture content` did on #3886.

## Decision

Adopt the `integrations/github` Terraform provider (pinned `~> 6.10` per
repo-local learning `2026-03-19-github-ruleset-stale-bypass-actors.md`)
and create a new `infra/github/` Terraform root with R2 backend
(`github/terraform.tfstate`). Adopt the existing ruleset 14145388 into
Terraform state via `terraform import`, then widen
`required_status_checks` from 5 to 14 entries:

- **Tier 1** (6 jobs, secret-scan + guard-script-fixture): `gitleaks scan`,
  `lint fixture content`, `allowlist-diff (.gitleaks.toml paths surface)`,
  `rename-guard (allowlist destinations)`,
  `waiver discipline (issue:#NNN trailer)`,
  `Bash fixture tests for guard scripts`.
- **Tier 2** (3 jobs, correctness gates from `ci.yml`): `lockfile-sync`,
  `service-role-allowlist-gate`, `tc-document-sha-guard`.

All 9 new jobs run unconditionally on every PR (verified via
`.github/workflows/secret-scan.yml`, `.github/workflows/pr-quality-guards.yml`,
and `.github/workflows/ci.yml` — none has a `paths:` filter that would
cause the job not to report). Failing to verify "runs on every PR" before
requiring a check produces a permanent-pending merge gate; this is the
single largest operational risk and is documented in the ADR-032 contract
clause below.

### Per-root location

`infra/github/` at the repo root, NOT under `apps/web-platform/infra/`.
Branch protection is a repo-level concern affecting every workstream
(plugin, web-platform, telegram-bridge, docs), so placing the state key
under a single app would mis-signal ownership for a future multi-app
reorg. State key is `github/terraform.tfstate` to namespace cleanly under
the shared `soleur-terraform-state` bucket.

### Authentication

**Revised 2026-05-25 (PR #4384):** migrated from PAT auth to App-installation
auth per `hr-github-app-auth-not-pat`. The current model uses the `soleur-ai`
App (id `3261325`, installation `122213433`) — see §"Required-check
inventory" below and `infra/github/main.tf`.

> **Superseded 2026-10-01 (#9360):** for CI applies, superseded by ADR-241 D5 (#8209): the
> soleur-infra App, installation `166065653`. `apply-github-infra.yml` no longer reads the
> soleur-ai pair.

The original PAT framing (kept for audit):

> Fine-grained PAT named `terraform-infra-github-rulesets`, scoped to the
> single repo `jikig-ai/soleur` with `Administration: Read+Write` only.
> Was stored in Doppler `prd_terraform/GH_RULESET_PAT` (NOT `GITHUB_TOKEN` —
> that name collides with the magic variable Actions populates). At apply
> time, `doppler run --name-transformer tf-var --` rewrote the env to
> `TF_VAR_gh_token`, which the provider consumed via the sensitive
> `gh_token` variable. The provider marked `token` sensitive, so the value
> never landed in state plaintext.

### Apply discipline

**Revised 2026-05-16 (PR #3903):** the original "operator-only" framing
below is superseded. Apply now runs automatically in CI on merge to
`main` via [`.github/workflows/apply-github-infra.yml`](../../../../.github/workflows/apply-github-infra.yml),
matching the boundary ADR-031 drew for `apps/web-platform/infra/sentry/`.
**The PR merge is the human attestation** per `hr-menu-option-ack-not-prod-write-auth`
— same satisfaction the rule accepts for Sentry cron-monitor terraform.
The original framing was a `/ship` Phase 7 misclassification
(`manual_because: oauth-consent-screen` conflated the one-time PAT mint
with the per-apply attestation); the systemic fix is tracked in #3910.

This revision tightens the "mirrors ADR-031" framing in two ways the
PR #3903 body must NOT overstate:

1. ADR-031 scoped the Sentry auto-apply to `-target=sentry_cron_monitor.*`
   because that root manages BOTH cron-monitors (auto-applied) AND
   issue-alerts (import-only). (As of ADR-031's original decision; #6589 later
   made the Sentry apply full-root and retired the `-target=` scoping — this
   ADR-032 reasoning stands on the general "single-resource root needs no
   scoping" point, which is unaffected.) `infra/github/` manages a single
   resource (`github_repository_ruleset.ci_required`) so the apply step does not
   need `-target` scoping — the full-root apply is the scoped apply by
   construction. Future additions to this root require revisiting the
   scoping decision.
2. ADR-031's apply ran from day one. ADR-032 originally rejected
   auto-apply, then this revision reverses that. The reversal is
   contained to this root and does NOT loosen the boundary anywhere
   else; `hr-menu-option-ack-not-prod-write-auth` continues to require
   single human attestation for any production-write that lacks a
   reviewed-PR-merge equivalent (e.g., DNS rotation, secret rotation,
   manual server restarts).

Defense-in-depth: CODEOWNERS pins `/infra/github/` and
`/.github/workflows/apply-github-infra.yml` to `@deruelle` so a leaked
`DOPPLER_TOKEN` alone is insufficient to push a ruleset change — the
malicious PR must first land a CODEOWNER-approved review.

The mandatory pre-apply gate (the `terraform show -json | jq` probe
asserting ALL THREE contract dimensions: actions, before_count,
after_count) is preserved — it now runs in CI as the destroy-guard step
inside the apply workflow, gated by `[ack-destroy]` in the merge commit
message for any plan with deletes. The probe shape is unchanged:

```text
{"actions":["update"],"before_count":5,"after_count":14}
```

`before_count` and `actions` are load-bearing because an `after_count`
of 14 alone passes for any 14-element collection, including one produced
by an unexpected `replace` instead of `update`. Any deviation (a
bypass-actor diff, condition tweak, integration_id phantom drift)
signals that the import surfaced unmanaged state the Terraform config
does not yet model — the workflow fails closed and an operator
reconciles by editing the config to match live state BEFORE applying,
never by applying the unreviewed diff.

**Kill switch:** include `[skip-github-apply]` on its own line in the
merge commit message to bypass the auto-apply for that merge.

#### Original framing (superseded — preserved for audit)

> Apply is operator-only. The auto-apply patterns in
> `apply-deploy-pipeline-fix.yml` and `apply-sentry-infra.yml` (which
> run `terraform apply -target=…` on push-to-main) do NOT apply here
> because the ruleset mutation is a write-to-prod-policy event
> requiring single human attestation per
> `hr-menu-option-ack-not-prod-write-auth`.

## Consequences

### Positive

- **Auditable trail.** Every future change to `required_status_checks`,
  `bypass_actors`, or `conditions` lands as a PR with a `terraform plan`
  in the comment thread. The `scheduled-terraform-drift.yml` matrix
  (existing) picks this root up automatically once `infra/github/`
  appears in the directory walk.
- **Reproducible posture.** A `terraform destroy` + `terraform apply`
  cycle recreates the ruleset byte-for-byte; the existing UI-only state
  was not reproducible.
- **Aggregation.** Future Tier-3 widenings (the deferred `smoke (*)`
  matrix rollup, the `Block *` family rollup, docs/perf gates) become
  per-PR edits to `ruleset-ci-required.tf` rather than untracked UI
  clicks.

### Negative

- **Job-name fragility.** The 16 `context` strings in
  `ruleset-ci-required.tf` are literal job `name:` fields. A workflow
  rename (e.g. `lint fixture content` → `lint-fixture-content`) silently
  un-requires the check until this resource is updated in the same PR.
  This ADR documents the contract: job-name renames must include a
  paired `infra/github/` update. A future hook could enforce this; not
  in scope here.
- **Provider rough edges (v6.x).** Issues #2317 (integration_id drift),
  #2467 (`required_check` Required-vs-API), #2504 (bypass_actors
  ordering drift), #2536 (OrganizationAdmin actor_id 1↔0), #2952
  (bypass_actors removal silently no-ops) touch this PR's surface. The
  `~> 6.10` pin is the floor per the cited repo-local learning; the
  Phase 2.3 plan-diff probe catches any of the above producing
  unexpected diff at import time.
- **PAT rotation cadence.** 90-day FGPAT expiry means a 4-times-per-year
  manual mint + Doppler rotation step. Calendar reminder at +75 days.
  A `scheduled-gh-token-expiry-check.yml` sibling to
  `scheduled-cf-token-expiry-check.yml` is a Tier-3 follow-up.
  **Superseded 2026-05-25 (PR #4384):** the PAT auth model was migrated
  to `app_auth` (`soleur-ai` App id `3261325`, installation `122213433`)
  per active `hr-github-app-auth-not-pat`. App credentials do not rotate
  operator-side — the rotation-cadence negative is closed. Re-introducing
  any `var.gh_token`-shape PAT variable is a regression.

### Required-check inventory (Tier 3 — added 2026-05-25 via PR #4384)

| Tier | Context | Workflow | jobs.\<name\> | integration_id |
| --- | --- | --- | --- | --- |
| 3 | `enforce` | `.github/workflows/legal-doc-cross-document-gate.yml` | `enforce` | 15368 (Actions) |

The `enforce` job posts on every PR (the `paths:` trigger filter was
removed in PR #4384 atomically with the required-status promotion); the
existing `surface_hit=false` short-circuit in the job body keeps non-DSAR
PRs at O(seconds). Bot PRs created via `GITHUB_TOKEN` (no workflow
re-trigger) carry the required `enforce` check via the
`bot-pr-with-synthetic-checks` composite action's `CHECK_NAMES` array
AND the two inline-synthetic workflows (`scheduled-content-publisher.yml`,
`scheduled-compound-promote.yml`); `scripts/lint-bot-synthetic-completeness.sh`
fails closed if a future inline-synthetic workflow omits `enforce`.

## Escape hatches

If any of the following triggers fire, revert the import + apply:

- **`terraform import` returns a non-transient schema-shape error not
  enumerated in `2026-03-19-github-ruleset-stale-bypass-actors.md` or
  provider issues #2317 / #2467 / #2504 / #2536 / #2952.** Transient
  failures (network, 502, rate-limit) do not trigger this hatch — retry
  with backoff. Action: keep the UI as source-of-truth, mark this ADR
  `status: rejected`, revert `infra/github/` and the
  `infra-validation.yml` extension.
- **Phase 2.3 plan-diff surfaces `bypass_actors` churn the operator
  cannot suppress.** Concretely: the operator has tried
  `actor_id = 0`, then `actor_id = 1`, then `actor_id = null` for the
  OrganizationAdmin block (in that order), and the plan still shows a
  non-empty diff on that block. Action: add
  `lifecycle.ignore_changes = [bypass_actors]` as the documented escape
  hatch (mirrors ADR-031's `ignore_changes` posture on imported Sentry
  rules); document the diff for the next provider upgrade.
- **A required-check entry produces a permanent-pending merge gate**
  (the job is not running on the PR for any reason). Action: remove
  the entry from `ruleset-ci-required.tf`, file a follow-up to
  investigate why the job didn't fire, re-add once root-caused.

## Validation gate

This ADR is validated by:

- **AC3:** `grep -c '^      required_check {' infra/github/ruleset-ci-required.tf` → `14`.
- **AC4 / AC5:** every new `context` string appears as a literal job
  `name:` field in `.github/workflows/{secret-scan,ci,pr-quality-guards}.yml`.
- **AC6 / AC7:** `terraform validate` passes for `infra/github/` under
  the extended `infra-validation.yml` matrix.
- **AC15 (post-merge):** `terraform plan` shows exactly the 9-addition
  diff (`before_count: 5, after_count: 14, actions: ["update"]`) with
  no other changes.
- **AC16 (post-apply):**
  `gh api repos/jikig-ai/soleur/rulesets/14145388 | jq '.rules[] | select(.type=="required_status_checks") | .parameters.required_status_checks | length'`
  returned `14` at PR #3886 adoption (now `16`; the #5780 `merge_queue` sibling
  makes positional `.rules[0]` unsafe — select-by-type is required, matching the
  apply-verify probe).

## Sharp Edges (added 2026-05-25 via PR #4384)

1. **Job-rename without paired Terraform edit silently un-requires the
   gate.** The `enforce` `context` string in `infra/github/ruleset-ci-required.tf`
   is the LITERAL `jobs.enforce:` job name at
   `.github/workflows/legal-doc-cross-document-gate.yml:36`, NOT the
   workflow display name (`Legal-doc cross-document gate`). A future
   rename of `jobs.enforce:` MUST include a paired Terraform edit in
   the SAME PR; same contract as the Tier-1 / Tier-2 entries documented
   in §Negative — Job-name fragility.
2. **PAT-auth supersession (`hr-github-app-auth-not-pat`).**
   `infra/github/main.tf` migrated from PAT auth (the eliminated
   `var.gh_token`) to `app_auth` in PR #4384 per the active hard rule.
   Re-introducing any `var.gh_token`-shape variable in any future PR is
   a regression. Sibling `apps/web-platform/infra/main.tf:72-79` is the
   reference pattern. The corresponding workflow change
   (`.github/workflows/apply-github-infra.yml` fetches `GITHUB_APP_ID +
   GITHUB_APP_PRIVATE_KEY` from Doppler `prd_terraform`, not the
   deprecated `GH_RULESET_PAT`) MUST stay aligned with the provider
   block — drift means apply-time `401 Unauthorized`.

   > **Superseded 2026-10-01 (#9360):** the workflow no longer fetches that pair; after #8209 O10
   > it is the eviction sentinel. CI authenticates as the soleur-infra App through the
   > infra-credentials loader (ADR-241 D5 and its 2026-10-01 Amendment-log entry).

## DHH dissent (kept for re-evaluation)

A DHH-style review would argue that one UI-only ruleset with 5 entries
on a solo-operator repo is not worth a 7-file Terraform root + 30-line
ADR. The decision rejected this because (a) the documented merge-through
failure (#3886) is itself the evidence that UI-only management produces
silent-policy-drift, (b) the deferred Tier-3 expansions (smoke rollup,
Block-family rollup, docs/perf gates) are roadmap-blocked behind an IaC
substrate, and (c) the cost is one-time scaffolding amortized across
every future widening. **Re-evaluate trigger:** if no Tier-3 widening
lands within 90 days AND no further merge-through events occur, the
dissent becomes the operative reframe and `infra/github/` can be
collapsed back to UI management with a `status: rejected` post-script
here.

## Amendment — 2026-06-29 (#5585): 15 → 16, first path-filtered required check

`required_status_checks` widened 15 → 16 by adding
`tenant-integration-required`. Count history: PR #3886 imported 5 → 14;
PR #4385 added `enforce` (→ 15) without updating the "14" wording in this
ADR's body or the `.tf` header (a pre-existing off-by-one — the live ruleset
and `.tf` both held 15 before #5585); #5585 makes it 16. The current-state grep
(`grep -c '^      required_check {' infra/github/ruleset-ci-required.tf`)
now returns `16`. The import-time figures recorded above (`before_count: 5,
after_count: 14`) are the historical PR #3886 adoption diff and are left
unchanged as that record.

**New pattern — always-run aggregator gate job for a path-filtered required
check.** The prior 14 checks all run unconditionally on every PR. The
dev-Supabase tenant-isolation suite (`.github/workflows/tenant-integration.yml`)
is path-filtered (it must not burn dev-Supabase rate budget on the ~95% of PRs
that don't touch the isolation surface), so it cannot be made required directly:
GitHub never reports a status context for a workflow filtered out by `on.paths`,
leaving a required check "Expected — Waiting" forever and blocking unrelated PRs.

The pattern that resolves this (mirrors `ci.yml`'s `detect-changes` + `test`
aggregator): the workflow always triggers (no `on.paths`); a cheap
`detect-changes` job decides whether the heavy suite runs; the heavy job is
gated `if: needs.detect-changes.outputs.tenant == 'true'`; and an always-run
`tenant-integration-required` job (`if: always()`) is the registered required
context. Its verdict is **fail-closed** — it passes only when
`detect-changes` succeeded AND the suite is `success` or `skipped`, so a
`detect-changes` failure (which marks the heavy job `skipped`) does NOT green
the gate. The verdict lives in `scripts/tenant-integration-gate-verdict.sh`
(unit-tested, five branches). `tenant-integration-required` is thus the first
**conditionally-skipped-but-required** check; the job-name contract (Negative
consequence above) applies — renaming the gate job silently un-requires it.

Bot/cron PRs (GITHUB_TOKEN, no CI trigger) satisfy it via the synthetic
check-run in `.github/actions/bot-pr-with-synthetic-checks/action.yml`
(`CHECK_NAMES`) and the `scripts/required-checks.txt` SSOT, identical to the
other integration_id-15368 checks.

**Anchor-surface coverage (the sharp edge of a path-filtered REQUIRED check).**
Once a path-filtered check is REQUIRED, a GREEN result is an *authoritative
certification* — "isolation verified" — not a silent skip. Its `detect-changes`
anchors must therefore cover the **surface the suite actually verifies**, not
merely the cheap-trigger `on.paths` it inherited. #5585 review (user-impact P1)
caught that the suite imports `@/lib/supabase/tenant` and exercises the
RLS-bypassing service-role client, yet `lib/supabase/`, `middleware.ts`, and the
shared `test/helpers/` fixtures were unanchored — a regression there would have
skipped to an authoritative GREEN. The anchors were widened to the isolation
surface (plus the extracted verdict script, anti-bypass) before merge.

Two boundaries are **deliberately left unanchored** and accepted:

- `app/api/**/route.ts` — anchoring all routes would run the heavy dev-Supabase
  suite on the majority of PRs, defeating the rate-budget purpose that is the
  entire reason for the shim. Route-level isolation relies on the now-anchored
  `lib/supabase/` clients + DB RLS policies (migrations, anchored).
- Bot/GITHUB_TOKEN PRs satisfy the check via a blind synthetic GREEN (suite never
  runs) — the standard repo-wide posture for all 16 checks. Accepted because the
  synthetic-posting bot workflows touch docs/metrics, not the isolation surface.

General rule for future path-filtered required checks: **the anchor set is part
of the security contract, not just a cost optimization** — audit it against the
verified surface, and document every accepted gap.

## Amendment — 2026-06-30 (#5780): adopt a GitHub merge queue for `main`

**Status of this sub-decision: adopting** (flip to `accepted` once the
post-enablement canary below passes). The parent ADR remains `accepted`.

> **2026-07-01 incident + correction (read first).** The first enablement
> (PR #5800) DEADLOCKED `main`: the merge queue requires the `CodeQL` status
> context (GHAS, integration_id 57789), but GitHub CodeQL **default setup does
> not run on `merge_group`** (only `push`/`pull_request`), so every queue entry
> stalled `AWAITING_CHECKS` on a CodeQL result that never posted. All 15 OTHER
> required contexts DID report on the temp ref — PR-1's wiring was correct; the
> sole gap was CodeQL-on-`merge_group`. Reverted via the kill-switch (remove the
> `merge_queue` rule) within ~14 min. The parenthetical "(CodeQL is
> default-setup)" in this amendment's original Phase-2 text was the load-bearing
> wrong assumption — default setup is **structurally incompatible** with a
> required-`CodeQL` merge queue.
>
> **Root cause is a GitHub platform limitation, NOT our config (corrected
> 2026-07-01 after investigation).** The real blocker is
> [`github/codeql-action#1537`](https://github.com/github/codeql-action/issues/1537)
> — *"GitHub merge queue builds don't report CodeQL status"* — **open since Feb
> 2023, last updated 2026-05-22, no ETA** (GitHub code-scanning maintainer,
> on-thread). CodeQL runs its analysis on `merge_group` but does **not** report
> the code-scanning **status context** on the temp ref. This is true for BOTH
> default AND advanced setup — so the earlier "migrate to advanced setup with
> `on: merge_group`" idea does **not** fix it (the analysis runs; the required
> `CodeQL` *status* still never posts). The most-endorsed comment on #1537 (15
> 👍): *"there is no way to select different required checks for the branch
> protection rules and those required by the merge queue"* — a ruleset's required
> checks apply to both direct-merge and the queue, so CodeQL cannot be
> required-for-PRs-but-exempt-in-queue. Every known workaround disables CodeQL
> for merge groups entirely.
>
> **Decision (2026-07-01): queue stays OFF; CodeQL stays a blocking required
> check.** The choice is binary and unavoidable:
>
> - **CodeQL required (blocks merge) ⇒ no merge queue** ← chosen. The BEHIND-race
>   starvation #5780 targeted is already mitigated by `/ship`'s auto-sync loop
>   (both PR #5800 and the kill-switch PR #5811 merged cleanly through it).
> - **Merge queue ⇒ CodeQL must be dropped from the ruleset's required checks**
>   (advisory only — still runs + raises code-scanning alerts, but no longer
>   blocks a merge). Rejected: trading a blocking SAST gate for marginally
>   smoother merges over the working auto-sync loop is a bad trade.
>
> An advanced-setup `codeql.yml` was prototyped in PR #5811 and removed in #5812
> (it also auto-disabled default setup, leaving main with no CodeQL producer —
> re-enabled default setup to recover). **Do NOT restore it as a "fix" — it does
> not solve #1537.** The ONLY correct re-adoption triggers are: (a) GitHub
> resolves `codeql-action#1537` (native merge-queue CodeQL status), OR (b) a
> deliberate decision to make CodeQL advisory (remove it from
> `required_status_checks`, then re-add the `merge_queue` rule — no CodeQL setup
> migration needed).
>
> **PR-1 observability workflows were removed after the revert (restore on
> re-adoption).** `merge-queue-stall-check.yml` and `merge-queue-cla-synthetics.yml`
> were deleted as dead weight once the queue was off (the stall probe polled a
> null queue every 30 min; the CLA synthetics only fire on `merge_group`, which
> never occurs without a live queue). They are preserved in git history and are
> part of the re-adoption checklist below — the forward-looking mentions of them
> in this amendment's Observability / canary sections describe that
> to-be-restored target state, not currently-live workflows. The standing
> `codeql-1537-revisit-watch.yml` (added post-revert) is the live watcher that
> pings issue #5840 when `codeql-action#1537` closes. PIR:
> `knowledge-base/engineering/operations/post-mortems/merge-queue-codeql-merge-group-deadlock-postmortem.md`.
> Generalized lesson: a plan recovered from disk after a subagent crash carries
> its "verify X before shipping" Phase-0 gates as UNVERIFIED claims — re-run the
> empirical probes, do not inherit them as done. Second lesson: verify a vendor
> capability against its own issue tracker (#1537) before designing a fix around
> it (`hr-verify-repo-capability-claim-before-assert`).

### Decision

Adopt a **GitHub merge queue** for `main`, modeled in this same IaC root via the
`integrations/github` provider's `merge_queue` rule block (a second rule sibling
to `required_status_checks` inside `github_repository_ruleset.ci_required`). The
block is supported on the locked provider **6.12.1** (schema re-probed at /work;
all 7 fields present), so the queue is declarative IaC — no provider bump, no
UI-only drift, no violation of `hr-all-infrastructure-provisioning-servers`.

**Problem it solves.** The `CI Required` ruleset sets
`strict_required_status_checks_policy = true` — a PR must be up-to-date with
`main` before it can merge. On an active day `main` merges faster than a
web-platform PR's CI converges (~8 min for the heavy jobs), so the PR is flipped
`BEHIND`, CI restarts, and it can never converge by manual `update-branch`.
Admin-merge (`gh pr merge --admin`) was the escape hatch but it *bypasses* the
very up-to-date guarantee the strict policy exists to provide. The queue
serializes merges and builds each candidate against the projected post-merge
state, so "up-to-date" is satisfied **by construction** — keeping the
strict-policy intent while removing the starvation and the need for routine
admin-merge.

### Chosen params + rationale

Set only the value-bearing decisions in `merge_queue {}`; leave
`max_entries_to_build` and `min_entries_to_merge_wait_minutes` at provider
default (inert at `max/min_entries_to_merge = 1`):

| Param | Value | Why |
| --- | --- | --- |
| `merge_method` | `SQUASH` | Matches the repo's existing `gh pr merge --squash`. |
| `grouping_strategy` | `ALLGREEN` | Safe default; per-candidate bisection benefit is mostly latent at merge-one-at-a-time volume but costs nothing. |
| `max_entries_to_merge` | `1` | Merge one candidate at a time (the no-batching decision for a bursty, low-volume repo). |
| `min_entries_to_merge` | `1` | Merge as soon as a single candidate is green (low latency). |
| `check_response_timeout_minutes` | `15` | **The one value that genuinely matters.** An under-set timeout *dequeues a green PR*, re-introducing the starvation we are fixing. 15 is a starting point premised on the ~8-min critical path; the `merge_group` build runs the FULL required suite, so re-derive from the observed slowest-required-check p95 (target `timeout >= 1.5x slowest`). |

### The hard precondition — `merge_group` wiring (PR-1, #5784)

The real work was not the Terraform block — it was the **`merge_group` wiring**,
landed in the sequenced predecessor PR-1 (#5784). A merge queue dispatches a
`merge_group` event against a temporary `gh-readonly-queue/main/*` ref. A
required check whose workflow never fires on `merge_group` leaves the queue entry
**permanently pending → the queue stalls forever** (the merge-queue analogue of
the `[skip ci]` / path-filter deadlock). PR-1 added `merge_group:` to all 7
producer workflows; the 8th producer, CodeQL, cannot report a `merge_group`
status at all **(the deadlock cause — see the 2026-07-01 incident note above;
`codeql-action#1537`)**. This is NOT fixable by switching CodeQL to advanced
setup — the code-scanning *status* is unreported on `merge_group` regardless of
setup mode, so the required `CodeQL` context can never post on a queue temp ref.
The queue is therefore incompatible with a required CodeQL check until GitHub
resolves #1537. PR-1 also fixed
the apply-verify `rules[0]` → `select(.type==…)` fragility, and added the
observability + CLA-synthetic workflows.

**Two-PR sequencing is load-bearing:** PR-1 (triggers + verify fix) merged
**first** (2026-06-30); PR-2 (this `merge_queue` block) merges **second** and
enables the queue. `merge_group` only ever fires *after* the queue is live on
`main`, so enabling and verifying cannot happen in the same merge.

### Generalized contract clause

ADR-032's existing "verify runs-on-every-PR before requiring a check" clause
(the §Negative / §Decision contract) **generalizes to "verify
runs-on-every-`merge_group` before relying on the queue."** A required context
that does not report on the queue's temp ref is the new permanent-pending
failure mode. This clause is the merge-queue analogue of the original
permanent-pending-gate risk and must be honored by any future required-check
addition.

### New failure mode + observability

- **Permanent-pending queue stall** (a required check missing `merge_group`):
  detected by the standing `merge-queue-stall-check.yml` probe (PR-1) — a
  GH-Actions cron (~30 min) that queries `mergeQueue.entries`, computes
  `now - enqueuedAt`, and files a `merge-queue-stall` issue on any entry past
  `check_response_timeout_minutes + buffer`. This is the active liveness signal,
  not operator-eyeballing.
- **`merge_queue` rule drift** (block removed/mangled outside Terraform — the
  provider has 6.x nested-block history): detected by `scheduled-terraform-drift.yml`'s
  `infra/github` matrix entry (added in PR-2, CTO B-2). `terraform plan` here
  also catches a *silently-disabled* queue (rule removed → no entries → the
  stall probe is blind, so it cannot see this case on its own).
- **Bot-PR synthetics** (CLA contexts can't run on `merge_group`): re-posted on
  the temp ref by `merge-queue-cla-synthetics.yml` (PR-1). **Trust model:** the
  synthetic is sound because (1) the queue *entry* gate already required the real
  CLA contexts green on the PR head before admission, and (2) the legal evidence
  record is written to R2 Object Lock at CLA *sign* time, not merge-group time —
  so the synthetic is a CI-gate signal on a throwaway ref, never a substitute for
  the evidence. `main` is gated by TWO rulesets (CI Required + CLA Required).

### Kill switch + DR / clobber notes

- **Kill switch:** remove the `merge_queue` block from `ruleset-ci-required.tf`
  and re-apply — reverts to pre-queue behavior. This is `0 destroy` (a rule-block
  removal, not a `required_check` removal), so the destroy-guard does NOT flag it
  — intended: the kill-switch must not be `[ack-destroy]`-gated.
- **Destroy-guard:** adding the `merge_queue` block is also `0 destroy` (no
  `required_check` removed); PR-2's first plan is `0 to add, 1 to change,
  0 to destroy` (in-place ruleset update). No regression fixture is added — the
  existing filter is provably safe for a rule *addition*.
- **DR-restore clobber (P1-3):** `scripts/create-ci-required-ruleset.sh` (the
  documented from-scratch restore path) now restores the `merge_queue` rule too,
  with a sync guard requiring its params to track the `.tf`. Omitting it would
  silently disable the queue after a from-scratch DR restore until the next TF
  apply.

### Admin-merge after the queue

A queue does **not** auto-remove admin bypass (`bypass_actors` is untouched;
admins can still `--admin` past the queue). Admin-merge is now the
**queue-bypass-of-last-resort**, not a routine workaround. Down-scoping
`bypass_actors` is out of scope for this PR and tracked as a possible follow-up.

### Vendor-tier note

GitHub merge queue requires Team/Enterprise for *private* repos (free on public
repos). `jikig-ai/soleur` is public, so the queue is available on the current
plan tier; the `terraform apply` enables it without a plan upgrade.

### Post-enablement canary (flip `adopting` → `accepted` when all pass)

These are post-merge verifications — the queue only fires `merge_group` after
the queue rule is re-applied:

- **Blocked by `codeql-action#1537` — this canary CANNOT pass while CodeQL is a
  required check.** CodeQL does not report a status context on `merge_group`
  (any setup mode), so a queued entry can never satisfy the required `CodeQL`
  check. Do not attempt re-enablement until EITHER GitHub resolves #1537, OR
  CodeQL is deliberately removed from `required_status_checks` (advisory mode).
  The remaining canary items below apply only after one of those preconditions
  holds.
- `apply-github-infra.yml` ran green on the re-enable merge; summary shows the
  required_status_checks count (17 as of #6049; was 16) via the
  `select(.type==…)` probe.
- Discoverability:
  `gh api repos/jikig-ai/soleur/rulesets/14145388 --jq '[.rules[] | select(.type=="merge_queue")] | length'`
  → `1` (App-auth token; asserts the rule is APPLIED, not that the queue drains).
- **Canary human PR:** a trivial PR enters the queue (not direct-merge), all 19
  required contexts (17 CI Required as of #6049 — was 16 — + 2 CLA Required:
  `cla-check`, `cla-evidence`) report on the `merge_group` temp ref incl.
  `CodeQL`, and it merges without stalling.
- **Canary bot PR:** a `weakness-miner.yml` bot PR flows through the
  queue without stalling (CLA synthetics cover its CLA contexts).
  (`rule-metrics-aggregate.yml` was the canary until #8377 retired it with the
  committed aggregate -- ADR-235.)
- **Stall probe live:** `merge-queue-stall-check.yml` has run ≥1 green cycle.
- **Ruleset drift:** `scheduled-terraform-drift.yml` `infra/github` plan is clean
  (`plan → apply → plan` shows no `merge_queue` drift).

## Amendment — 2026-07-05 (#6049): close + drift-proof the synthetic-check chain

**Problem.** `GITHUB_TOKEN`-created bot PRs (the `rule-metrics-aggregate` and
`weakness-miner` weekly crons) never trigger `pull_request` CI, so
`.github/actions/bot-pr-with-synthetic-checks` posts **synthetic** check-runs
(Checks API, `integration_id 15368`) to satisfy the required-check rulesets. Its
`CHECK_NAMES` had drifted to **6** hardcoded contexts (+ `cla-check` /
`cla-evidence`) while the live **CI Required** ruleset (#14145388) requires
**17** contexts — so every synthetic-check bot PR sat at `mergeState=BLOCKED`
forever (zero `ci/`-prefixed bot PRs had ever auto-merged; #6048 was
admin-merged as the documented interim). This was a **three-layer drift**:

| Layer | File(s) | Was | Now |
|---|---|---|---|
| IaC (what the ruleset requires) | `infra/github/ruleset-ci-required.tf` + `scripts/ci-required-ruleset-canonical-required-status-checks.json` | 16 contexts | **17** — `adr-ordinals` reconciled |
| Synthetic SSOT (what the bot posts) | `scripts/required-checks.txt` | 8 names | canonical filtered to `integration_id == 15368` (16) + CLA (2) |
| Action (posting site) | `.github/actions/bot-pr-with-synthetic-checks/action.yml` | 6 hardcoded + 2 CLA | **derived from the SSOT** |

**The closed drift-chain contract (now un-driftable):**

- `live ≡ canonical ≡ .tf` — `canonical ↔ live` enforced daily by the Inngest
  `cron-ruleset-bypass-audit` (async, next-day); `.tf ↔ canonical` enforced
  synchronously at PR time by `test-audit-ruleset-bypass.sh` T-rsc-9.
- `(canonical filtered to integration_id == 15368) ≡ required-checks.txt CI-subset`
  — enforced synchronously at PR time by the new file-vs-file
  `plugins/soleur/test/required-checks-canonical-parity.test.sh` (both ⊆ and ⊇,
  computed via `jq select(.integration_id==15368)`, NOT a `CodeQL` literal, so a
  future second non-15368 GHAS check is handled structurally).
- `required-checks.txt ≡ action CHECK_NAMES` — the action now **reads** the SSOT
  (the hardcode is gone); a composite→SSOT guard in the same parity test catches
  any future re-hardcode (the action is exempt from
  `lint-bot-synthetic-completeness.sh` by construction).

**`adr-ordinals` reconciliation.** The live ruleset already required
`adr-ordinals` (a `ci.yml` always-run gate job, `integration_id 15368`) but the
`.tf` + canonical JSON omitted it — a latent IaC-revert bug where the next
`apply-github-infra.yml` would have computed it unmanaged and **removed** it from
live. Reconciled here as a documented **no-op apply** (live already has it),
bumping the canonical count 16→17 (T-rsc-7 updated in lockstep).

**Content-safety ceiling (per the defense-relaxation rule).** Completing the
synthetic set fabricates greens for two *content* gates — `gitleaks scan` AND
`lint fixture content` — so the accidental "secret-bearing digest stalls"
protection is relaxed and MUST name a new ceiling. The action now **earns** both
over its own staged diff before creating the PR: a pinned real `gitleaks` run
(v8.24.2 + SHA256, pin-parity-asserted across all 4 install sites — the 4th,
.github/workflows/main-health-monitor.yml, added by #7307) plus
`lint-fixture-content.mjs`; any finding fails loud (no branch pushed, no PR, no
synthetics). Tier 1 (push-protection only) was **rejected** — it misses this
repo's custom `.gitleaks.toml` rules + the entire `lint fixture content` PII
class, exactly the shapes the learnings-clustering digest is most likely to
carry. A **safe-surface allowlist** (explicit enumeration of the two real
artifacts) rejects the `.gitleaks.toml`-allowlisted
`plans/`/`specs/`/`references/`/`learnings/` subtrees, where a real gitleaks run
would be blind and the earned-green would be a fabrication after all.

**Composite-action coverage guarantee.** `CHECK_NAMES` can no longer silently
diverge from the required set: the parity test's composite→SSOT grep fails CI on
any re-hardcode, and the SSOT itself is `@deruelle` CODEOWNERS-gated with an
auto-fabrication guard comment (adding a content-scoped name there is inert
unless the action can actually scan the bot diff for it).

**C4 impact:** none. Completeness read performed against `model.c4`, `views.c4`,
`spec.c4`: the bot is `github-actions[bot]` (an internal CI identity, not a
modeled person); `github = system "GitHub"` (`model.c4`) and the
`engine -> github "Git operations and CI"` edge already model this surface; the
change is an internal mechanic of that existing edge and falsifies no element
description. No new external actor/system, container/data-store, or
actor↔surface access relationship.

## Amendment — 2026-07-06 (#6072): the CLA Required ruleset joins this IaC root

This ADR's accepted decision — "the branch-protection ruleset is
Terraform-managed" — was authored with a Context naming only the **CI Required**
ruleset (id 14145388). It now **extends to a second ruleset**: the **CLA
Required** ruleset (id 13304872) is managed by the same `infra/github/` root via
`ruleset-cla-required.tf`, applied by the same `apply-github-infra.yml`
apply-on-merge path, and drift-guarded by the same daily
`cron-ruleset-bypass-audit` + the `T-cla-1`/`T-cla-1b` canonical↔`.tf` sync gates
(now pinned to the `.tf`, mirroring `T-rsc-9`). `scripts/create-cla-required-ruleset.sh`
is demoted to a **DR-only restore skeleton** mirroring
`scripts/create-ci-required-ruleset.sh` (it reads the two CLA canonical JSONs via
`jq --slurpfile`; the inline heredoc payload is retired). This is an **extension
of the accepted decision, not a new decision** — hence an amendment, no new ADR
ordinal.

**Enforced values unchanged.** The migration is declaration-surface only: the two
required checks (`cla-check`, `cla-evidence` @ integration_id 15368) and the three
bypass actors (OrganizationAdmin/pull_request, RepositoryRole:5/pull_request,
Integration:1236702/always — the CLA bot) are byte-identical to the former
imperative payload and to the live ruleset, so the first apply is a no-op
import-then-reconcile (verified live-vs-`.tf` at plan time). The compliance
posture the CLO reviewed in #6061 is unchanged.

**Divergences from `ruleset-ci-required.tf` (intended, documented in the `.tf`
header):** `strict_required_status_checks_policy = false` (CI is `true`); a third
bypass actor (the CLA bot Integration); two required checks (no GHAS/CodeQL
rollup, so the CLA `.tf` references no CodeQL integration id). The
OrganizationAdmin `actor_id = 0` HCL sentinel (provider issue #2536) normalizes to
the canonical's `null` in `T-cla-1b` (SE-1).

**C4 impact:** none. Same reasoning as the CI ruleset (already absent from the C4
model): the CLA ruleset is a GitHub-side CI/governance control on the existing
`engine -> github` build-plane edge, not a modeled runtime element. Checked
`model.c4` / `views.c4` / `spec.c4` — no `ruleset`/`branch protection` elements.
No new external actor/system, container/data-store, or access relationship.

## Amendment — 2026-09-14 (#8149): the queue stays off — capacity factor and reopener (iii)

The 2026-07-01 ruling above stands unchanged: `codeql-action#1537` is still
open (verified 2026-09-14 via `gh api repos/github/codeql-action/issues/1537
--jq .state`; last upstream comment 2026-05-22), so `CodeQL@57789` still
cannot post on a `merge_group` ref and the queue cannot be enabled without
making CodeQL advisory. This amendment does not restate the deadlock — see the
2026-06-30 amendment and the PIR it links — it records one factor the earlier
ruling did not have, a third reopener, and the wiring inventory as of this
date. What was done *instead* of a queue is in ADR-216's 2026-09-14 addendum.

**The capacity factor (new).** Even with #1537 resolved, a queue would add load
to the resource that already binds. A queue dispatches a full `merge_group` run
per candidate — ~57 declared jobs across the `merge_group`-wired producers — on
top of the `pull_request` run and the `push` run: three full runs per merged PR
instead of two. The organisation is on the GitHub Free plan (20 concurrent
hosted jobs), and `ci.yml`'s dispatch note records runner availability as the
binding constraint on 76% of `main` CI runs (29-run cohort). The brief that
motivated this re-evaluation diagnosed queue depth as the thing inflating
effective CI time; a merge queue would deepen it. The recorded
`check_response_timeout_minutes` of 15 (table above) was sized on an ~8-minute
critical path; the same dispatch note measured a **28-minute** maximum start
spread on a drained group (1708 s), so the timeout would have to be re-derived
above that before enablement or it dequeues green PRs — the starvation the
queue exists to remove.

**Re-adoption triggers, now three.** The 2026-07-01 list — (a) `#1537` closes
with native `merge_group` status reporting, or (b) a deliberate operator
decision to make CodeQL advisory — gains **(iii) an organisation plan change
that lifts the concurrent-job pool (Free 20 → Team 60)**, which removes the
capacity factor. (a) or (b) remains necessary; (iii) is what makes the queue
worth having once one of them holds. None of the three is a technical fork this
pipeline can take on its own.

**Watcher.** `codeql-1537-revisit-watch.yml` still polls `#1537` monthly. It
finds its tracking issue by the `merge-queue-revisit` **label** (#5840 today),
not by number — the 2026-06-30 text's "pings issue #5840" describes the current
resolution of that label, not a hardcoded id.

**Producer / `merge_group` inventory as of 2026-09-15.** No trigger work is
outstanding. Every producer of the 23 `@15368` contexts in ruleset 14145388 —
`ci.yml`, `pr-quality-guards.yml`, `secret-scan.yml`, `dependency-review.yml`,
`legal-doc-cross-document-gate.yml`, `tenant-integration.yml`,
`apply-sentry-infra.yml`, `skill-security-scan-pr-trailer.yml`,
`vendor-pin-verify.yml` — carries `merge_group:` (PR-1, #5784; the ninth
producer added by #8203, whose always-run aggregator is the required
context). The CLA ruleset's two producers (`cla.yml`,
`cla-evidence.yml`) do not, by design — the removed
`merge-queue-cla-synthetics.yml` covered them and is on the restore list above.
`CodeQL@57789` cannot. `infra/github/ruleset-ci-required.tf` still carries the
`merge_queue` block deliberately absent under its "Merge queue REVERTED"
comment; nothing in #8149 touches the ruleset.

## Amendment — 2026-09-15 (#8203): 23 → 24, third always-run aggregator

`required_status_checks` widened 23 → 24 by adding `vendor-pin-required`.
The current-state grep
(`grep -c '^      required_check {' infra/github/ruleset-ci-required.tf`)
now returns `24`; T-rsc-7's literal and the canonical JSON moved in lockstep.

**Third instance of the #5585 always-run aggregator pattern** (after
`sentry-destroy-required`, #6589).
`.github/workflows/vendor-pin-verify.yml` enforced the #8181
path+commit+blob NOTICE binding via a `paths:`-filtered `verify-upstream-blobs`
job whose context was never registered — so it could go red and the PR still
merged (#8203's title bug). The workflow now always triggers (no `on.paths`);
a cheap `detect-changes` job emits `vendor=true|false`; the
`verify-upstream-blobs` job is gated on that output; and the always-run
`vendor-pin-required` job (`if: always()`,
`scripts/vendor-pin-gate-verdict.sh`, unit-tested) is the registered required
context. `merge_group` is handled before the generic non-PR arm and emits
`vendor=false`, so the queue never re-runs upstream-network verification and
never leaves the context pending.

**Schema-keyed surface ⇒ literal per-bundle anchors.** The verified surface
is *schema-keyed*: a bundle is a skill NOTICE whose frontmatter parses and
declares `upstream` + `pinned-commit`. `detect-changes` anchors the literal
per-bundle paths (`plugins/soleur/skills/{gdpr-gate,legal-generate}/NOTICE`
plus `references/`), the parser and integrity script, the workflow file, and the
verdict pair — NOT a `plugins/soleur/skills/*/NOTICE` wildcard, because
`vendor-bundle-coverage.test.sh` TS4 greps the literal prefixes and because
#3492 warns that translating `paths:` globs into regexes silently
under-matches. A NEW bundle enrollment must extend the anchor set in the
same PR.

**Earned vs fabricated across BOTH synthetic paths.** The #5585 amendment
recorded a single synthetic path (the composite action's `CHECK_NAMES`).
Two distinct fabricators now exist and their dispositions differ:

1. *Composite action* (`bot-pr-with-synthetic-checks/action.yml`): derives
   `CHECK_NAMES` from `scripts/required-checks.txt`, so it WILL post a
   synthetic `vendor-pin-required` green on its PRs — sound by
   **unreachability** (`ALLOWED_PATHS` ∩ `plugins/soleur/skills/**` = ∅),
   the `rule-body-lint`/`sentry-destroy-required` shape.
2. *Inngest* `SYNTHETIC_CHECK_NAMES` (`_cron-safe-commit.ts`): deliberately
   does NOT contain `vendor-pin-required`. The content-vendor-drift cron is
   the one synthetic consumer whose PRs touch the vendored surface; it
   pushes with an App token that triggers real CI (#8166), so the check is
   **earned** by a real `verify-upstream-blobs` run. Adding the name would
   fabricate the binding result on exactly the diffs it gates.

The two-arm guard note lives in `scripts/required-checks.txt` beside the
entry; this paragraph is the decision record.

## Amendment — 2026-09-21 (#8450): a fourth variant — the in-job step gate

The `e2e` required context gains a path gate of a different shape than the
three always-run aggregators above (`sentry-destroy-required`,
`tenant-integration-required`, `vendor-pin-required`). Those gate a *job
behind a `needs:`-fed `if:`* with an always-run aggregator as the registered
context. `e2e` instead keeps its single job as the registered context and
gates *inside* it: a first `Classify e2e applicability` step
(`scripts/ci-e2e-classify.sh`, allowlist `knowledge-base/**` + root `*.md`)
emits `applicable`, and the heavy steps carry
`if: steps.detect.outputs.applicable == 'true'`.

**Why this variant and not the aggregator.** A separate `detect-changes` job
plus `needs:` edge was designed first and rejected on review: a failed
detector job would needs-skip `e2e`, and a skipped required check posts
GREEN — fabricating the certification on exactly the outage it must not
outlive (the fail-open this file's amendments keep closing). In-job
detection has no `needs:` edge to break: classifier failure exits the step
and reds the job — an honest red, never a fabricated skip. A job-level `if:`
on `e2e` itself was considered and explicitly rejected for the same reason:
it would green-skip with no verdict step.

**The residual this variant accepts (recorded, not hidden).** A green-skip
still occupies a runner slot for job setup + the Playwright container pull —
measured ~1–2 min of the ~4.2 min job. The gate saves the two `npm ci`
installs and the test run, not the slot acquisition. A future "optimize to
job-level `if:`" must not land for the reason above.

**Reopener (iii) bookkeeping.** The 2026-09-14 amendment names an org plan
change (Free 20 → Team 60) as reopener (iii) for the merge queue. #8450 is
that plan change's driver. This amendment does NOT flip the reopener — the
queue still needs (a) or (b) — but the capacity factor it cited is expected
to dissolve post-upgrade; a post-upgrade commit records the observed
deploy-arm tail and re-evaluates (iii) against the new pool. The queue stays
off until then; nothing here re-enables it.

## Amendment — 2026-09-22 (#8450, post-upgrade): reopener (iii) satisfied — capacity factor dissolved

The organisation plan change the 2026-09-14 amendment named as reopener
(iii) has occurred: `gh api orgs/jikig-ai --jq .plan.name` returns `team`,
verified 2026-09-22T10:19:56Z (`UPGRADE_NOT_BEFORE`, recorded as `earliest=`
on #8450's enrolled followthrough directive and in
`knowledge-base/project/specs/archive/20261013-051752-feat-8450-ci-concurrency/measurements.md` via
the ledger PR). The concurrent-job pool is now documented at 60 hosted
jobs, up from the Free plan's 20 that made capacity a binding factor.

**Observed post-upgrade data.** The upgrade did not translate into runner
assignment immediately. In the ~90 minutes following, the org ran
~8–10 hosted jobs against a 200+ deep run queue — far under the new 60-job
ceiling — consistent with scheduler-side under-assignment or entitlement
propagation lag, not with the plan number itself (no org-policy restriction
could be verified; the Actions policy API needs org-admin scope the CI
token lacks). ~94 superseded queued runs were cancelled as hygiene; the
queue drained to ~26–30 runs with 12–14 executing within ~80 minutes of
the flip. Deploy-arm tail measurement is in progress: the
`actions-queue-tail-8450` probe (enrolled on #8450 with
`earliest=UPGRADE_NOT_BEFORE`) requires ≥5 post-upgrade `workflow_run`
deploy-arm samples; the first five post-upgrade runs carried no usable core
deploy-job wait because `resolve-target` (#8494) correctly skipped
`migrate`/`deploy`/`live-verify` on diffs with no deployable surface — the
probe excludes resolve-target-only samples by design, so the p95 fills as
real deploys land.

**Re-evaluation of (iii).** Satisfied: the named plan change happened and
the capacity factor — "the organisation is on the GitHub Free plan (20
concurrent hosted jobs)" — no longer holds. Two qualifications accompany
the flip rather than dissolve it. First, the observed under-assignment is a
reminder that 60 is an entitlement, not a guarantee: a merge queue's 3×
run fan-out per merged PR would still bind whenever scheduler assignment
lags, so `check_response_timeout_minutes` must still be re-derived above
the measured start-spread before any future enablement, per the 2026-09-14
note. Second, (iii) removes only the capacity objection — (a)
`codeql-action#1537` native `merge_group` status reporting or (b) a
deliberate operator decision to make CodeQL advisory remains necessary,
and neither has occurred.

**The queue stays off.** #5840 remains the tracker. This amendment changes
only the bookkeeping: (iii) is now a closed precondition behind (a) or (b),
not an open blocker.

## Amendment — 2026-10-03 (#9454): advisory CodeQL adopted; the queue is re-adopted (ADR-270)

**Pointer.** [ADR-270](./ADR-270-merge-queue-with-advisory-codeql-and-post-merge-alert-gate.md)
(status `adopting`) exercises re-adoption trigger (b) of the 2026-07-01
amendment, "a deliberate decision to make CodeQL advisory", and supersedes, in
part, two rulings above: the 2026-07-01 decision "queue stays OFF; CodeQL stays a
blocking required check", and the 2026-09-14 capacity rejection (whose reopener
(iii) the 2026-09-22 amendment already recorded as satisfied). The dated bodies
above are left as written; read them as the record of why the queue was off, not
as the current state. Everything else in this ADR (the ruleset-as-IaC contract,
the required-check inventory, the DR script, the destroy-guard) stands.

The checklist items in the 2026-06-30 amendment's "Post-enablement canary" and
"The hard precondition" sections move to the canary in ADR-270 ("Canary
measurements"); the "Blocked by `codeql-action#1537`" bullet no longer applies
because CodeQL is removed from `required_status_checks`. The CI Required context
count is 23 after this change (the `CodeQL` row at integration id 57789 is gone),
and the `merge-queue-cla-synthetics.yml` and `merge-queue-stall-check.yml`
workflows listed above as "restore on re-adoption" are restored by the PR that
carries ADR-270, the stall threshold set to 45 minutes against the new 60-minute
`check_response_timeout_minutes`.

**Alternatives (updated).** The 2026-07-01 binary choice, restated with its
current disposition:

| Alternative | Disposition |
| --- | --- |
| CodeQL required (blocks merge), no merge queue | The state through 2026-10-03; replaced by the row below. |
| Merge queue, CodeQL advisory (removed from `required_status_checks`; `pull_request` scan kept; post-merge `codeql-main-alert-gate.yml`) | **advisory CodeQL, adopted by ADR-270.** |
| Advanced CodeQL setup with an `on: merge_group` trigger | Still rejected: it does not fix `codeql-action#1537` (the analysis runs; the status context never posts). Do NOT restore it as a fix. |
| Re-tighten (CodeQL required again with the queue) | Reserved for when `codeql-action#1537` closes: one Terraform diff (ADR-270 re-tighten recipe), watched by `codeql-1537-revisit-watch.yml`. |

## Addendum 2026-10-09 (ADR-276 S2, #9512): one named exception to the `e2e` job-level `if:`/`needs:` prohibition

The #8450 amendment above rejects a job-level `if:` or `needs:` on `e2e` (a failed detector job would needs-skip a required check, which posts green). ADR-276's S2 stage adds exactly one pair on `e2e` and on `test`: `needs: [push-dedupe]` and a condition that opens with the status function `!cancelled()` (`always()` for `test`) and names `merge_group` positively, so a failed or skipped `push-dedupe` never skips a required context on `pull_request` or `merge_group`; it is false only on an elided push to `main`. `plugins/soleur/test/ci-e2e-skip-anchors.test.sh` pins the one allowed pair; any other job-level `if:`/`needs:` on `e2e` is still refused. Whether a required context is evaluated on a direct push to `main` was not settled from the repository (the ruleset lists the contexts without an event scope); the elision is safe regardless, because it requires a green identical-SHA `merge_group` run.

## Addendum 2026-10-09 (ADR-276 S3, #9728): the required `test` aggregator is red by design on one event class

ADR-276's S3 stage makes the `test` aggregator conclude red, with the message `draft: full battery owed at ready`, in a `pull_request` run of a draft PR while the repository variable `CI_DRAFT_LIGHT` is `on` (Option R; the heavy families are skipped by a `draft-light` job and the aggregator exits 1 before its final check). It is never red on `merge_group` or `push`, and the `ready_for_review` run is always full. A required context is therefore not "pending or skipped-green" on any event: it reports, red, until the ready run's newer `test` row replaces it (the newest row per name decides, measured on the S3 entry-gate probe: BLOCKED while a newer row is pending, CLEAN once it is green). S2 left one named exception for `e2e`; this is the second class of deliberate red on a required context.

## Amendment — 2026-11-06 (#12089): the 16 small required guards consolidated into three umbrella contexts

The 16 small-guard contexts listed in the pre-amendment inventory were folded
into **three required umbrella contexts** — the lever-3 consolidation of the
CI-congestion-relief plan — reducing the CI Required context set from 23 to 10
(the two CLA contexts are untouched, so the file-level total across both
rulesets is 25 → 12):

| Umbrella context | Producer job | Folded members (former contexts / job names) |
| --- | --- | --- |
| `guards-ruleset` | `.github/workflows/ci.yml` job `guards-ruleset` (`name: guards-ruleset`) | `adr-ordinals`, `rule-body-lint`, `tc-document-sha-guard`, `marketplace-manifest-guard`, `service-role-allowlist-gate`, `credential-path-guard`, `lockfile-sync`, `grok-fidelity` |
| `quality-guards` | `.github/workflows/pr-quality-guards.yml` job `quality-guards` (`name: quality-guards`) | `enforce`, `markdown-lint`, `guard-script-fixture-tests` (context `Bash fixture tests for guard scripts`), `workflow-yaml-strict` (step `workflow-duplicate-keys`, added 2026-11-07, #12283) |
| `secret-guards` | `.github/workflows/secret-scan.yml` job `secret-guards` (`name: secret-guards`) | `scan` (`gitleaks scan`), `lint-fixture-content` (`lint fixture content`), `waiver-discipline` (`waiver discipline (issue:#NNN trailer)`), `rename-guard` (`rename-guard (allowlist destinations)`), `allowlist-diff` (`allowlist-diff (.gitleaks.toml paths surface)`) |

Each folded guard is a **member step** of its umbrella: it keeps its step
`name:`, its `env:`/conditions (job-level event conditions were pushed down
onto the member steps), and gains an `id:` (its kebab-case member name) plus
`if: ${{ !cancelled() }}` so one red member never hides its siblings. Each
umbrella ends in an `aggregate` step that prints every member's verdict and
exits non-zero iff any member failed — an all-skipped member on an event it
owes a verdict on is a failure, never a pass. Advisory folds land in the same
diff: `guards-advisory` (ci.yml) covers `sandbox-canary-capture-gate`,
`plugin-root-propagation-gate` and `harness-discovery` (the folded job's
`continue-on-error` moved to per-step `continue-on-error`, preserving the
run-conclusion guarantee `web-platform-release.yml` relies on);
`quality-advisory` (pr-quality-guards.yml) covers the eight advisory
Block-* members (five of them detect-gated) plus `constraint-gates` and
`auto-close-scan`.

**Paired-edit contract satisfied.** This ADR's Sharp Edge 1 requires that a
required-context rename and its producer land in the same PR. The rename was
atomic in one PR: the workflow producers (`guards-ruleset`, `quality-guards`,
`secret-guards` — each always-run on `pull_request`, `push` and `merge_group`,
with NO job-level event `if:`), the Terraform declaration
(`infra/github/ruleset-ci-required.tf`), the canonical JSON
(`scripts/ci-required-ruleset-canonical-required-status-checks.json`), the
synthetic-check SSOT (`scripts/required-checks.txt`, with per-member compound
#6049 justifications) and the wall-clock bounds TSV
(`scripts/required-check-wallclock-bounds.tsv`, re-seeded
`max(member bound) + Σ member p90_dur`, margin 0.30) all changed together. At
no commit does a required name lack a `merge_group` producer — the
pend-forever deadlock class the 2026-06-30 amendment records.

**Self-merge path (this PR's own landing).** While this PR is open the live
ruleset still requires the 16 old context names — which this branch's
workflows no longer produce — so the PR's head reports only the new umbrella
names and the old names stay Expected-forever. `gh pr merge --auto` would arm
an entry that can never dequeue (its merge_group candidate contains the new
workflows and produces only the new names; the entry ejects at the 120-min
timeout). The landing path is therefore `gh pr merge --admin` once the 10
reporting CI-required contexts (3 umbrellas + 7 unrenamed) are green —
cla-check/cla-evidence report via merge-queue-cla-synthetics and are
unaffected — the old-name
pending rows are expected-by-design, not a broken run. Note that
`plugins/soleur/scripts/admin-merge-ready.sh` exits not-ready on the ABSENT
old context names (it waits on required names that will never report), so the
self-merge runs as a raw `gh pr merge --admin` operator command outside the
skill gate. Post-merge,
`apply-github-infra.yml` applies the renamed set (~minutes) and the
transition-hazard recipe below covers in-flight queue entries.

**Transition hazard and re-queue recipe.** Entries already inside the merge
queue when this apply lands carry a stale required-context set: their
`merge_group` runs post `guards-ruleset`/`quality-guards`/`secret-guards`,
not the old names, so a queued entry evaluated against the OLD required list
pends on names that will never report. The hazard window is wider than the
queue snapshot at apply time: entries ENQUEUED between this PR's merge and
the `apply-github-infra.yml` run land under the OLD ruleset (still live until
the apply) while their `merge_group` candidate already contains the new
workflows — the same pend-forever shape, created post-merge. Re-check the
queue after the apply completes, not just before merging. The recipe is
symmetric for both directions: dequeue and re-enqueue the affected entries —
remove each entry from the queue and re-add it (`gh pr merge --auto` re-arm),
so its queue evaluation starts against the new context set. Entries whose
`merge_group` run was already green under the old set are unaffected; only
in-flight or freshly-enqueued candidates need the re-arm. Open PRs NOT in
the queue also report the old-name pending rows: they produce the new names
only after a re-run or an update-branch (their last check-suite predates the
rename), which is expected and clears on their next push.

**Full-revert recipe.** Revert the merge commit of this PR on `main`. The
`apply-github-infra.yml` path then restores the 16 old required contexts from
the reverted Terraform in the same apply, and the reverted workflows resume
producing the old names — a symmetric paired edit. Any merge-queue entries
queued under the umbrella names then face the mirror-image stale-context
problem; apply the symmetric re-queue recipe (dequeue, re-enqueue) so their
candidates are evaluated against the restored 16-name set.

**Context↔job inventory after this amendment** (CI Required, 10 contexts):
`test`, `e2e`, `guards-ruleset` (ci.yml); `dependency-review`,
`quality-guards` (pr-quality-guards.yml);
`skill-security-scan PR gate` (codeql.yml); `secret-guards` (secret-scan.yml);
`tenant-integration-required` (tenant-integration.yml);
`sentry-destroy-required` (apply-sentry-infra.yml);
`vendor-pin-required` (vendor-pin-verify.yml). The CLA Required ruleset
(`cla-check`, `cla-evidence`) is unchanged.

## Addendum 2026-11-07 (#12283, Ref #9927): `quality-guards` gains a fourth member, `workflow-yaml-strict`

The `quality-guards` umbrella (2026-11-06 amendment above) now has four member
guards: `enforce`, `markdown-lint`, `guard-script-fixture-tests` and
**`workflow-yaml-strict`** (step id `workflow-duplicate-keys`, run by
`.github/scripts/check-workflow-duplicate-keys.py`). The member is a strict
duplicate-key parse of every `.github/workflows/*.{yml,yaml}` and
`.github/actions/**/action.{yml,yaml}`. It exists because a merge candidate
whose `ci.yml` carried two `fetch-depth` keys in one `with:` mapping merged
cleanly in git, could not be loaded by GitHub Actions (a failed `push` run on
the queue temp ref, no `merge_group` run, the required `test` context never
reported) and stalled the queue for 175 minutes (#12283). `quality-guards`
already reports on `merge_group` and does not depend on `ci.yml` loading, so a
red member there ejects the candidate in minutes (except for a duplicate in the
host file itself, which takes tens of minutes; see the host-file residual below).

No required context is added or renamed and no ruleset, Terraform or canonical
JSON changes, so the Sharp Edge 1 paired-edit contract is not triggered; the
three-umbrella inventory table above changes only by its `quality-guards`
member list. The #6049 per-member disposition for the new member (CONTENT-SCOPED,
UNREACHABLE from the bot `ALLOWED_PATHS = {weakness-digest.md}`: the scan
surface is `.github/workflows` and `.github/actions`, intersection empty) is
recorded in `scripts/required-checks.txt`. The member's verdict reaches the
required context only through the `member workflow-yaml-strict` row of the
`aggregate` step, which `scripts/lint-umbrella-aggregate.sh` enforces.

### Review rulings on the guard (PR #12295, 2026-11-07)

- **Key identity.** GitHub compares mapping keys as case-insensitive strings on every mapping
  (actions/runner `TemplateReader.cs` builds an `OrdinalIgnoreCase` key set per mapping; verified
  2026-11-07 against lines 180 and 307 of that file), so the
  guard's identity for a scalar key is its text with ASCII letters folded to upper case: `Fetch-Depth`
  and `fetch-depth` collide, `on` and `"true"` do not, and the merge key `<<` is an ordinary key. The
  earlier residual limited to `with:` and `env:` input names was wrong and is withdrawn. The fold is
  ASCII-only (Python `upper()` would equate sharp-s with `SS`, which `OrdinalIgnoreCase` does not), so
  non-ASCII case variants and non-scalar keys remain a stated false-GREEN residual. Plain scalar keys
  that read as a YAML 1.2 core null, bool, int or float (`1`, `1.0`, `0xA`, `~`, `null`, `true`, an
  empty key) are converted to strings by GitHub before its duplicate check, so the guard does not
  compare them: each is itself a finding (quote it or rename it), no canonicalization is emulated, and
  `on`, `off`, `yes`, `no` (plain strings in YAML 1.2) are untouched. A lone numeric key is flagged
  although GitHub would accept it (deliberate over-strictness; the real tree has none).
- **File set.** The `yml` and `yaml` suffixes are matched case-insensitively; a dangling or unreadable
  entry named like a workflow is an unparseable finding (only directories are skipped). Composite
  actions outside `.github/actions` stay unscanned, with a suite tripwire row asserting none is tracked.
- **Host-file residual.** The guard cannot protect its own host file: a duplicate key in
  `pr-quality-guards.yml` stops `quality-guards` from reporting at all. The host file's own duplicate
  is caught by this script's real-tree row in `ci.yml` `test`, not by `quality-guards`; that residual
  reopens if `ci.yml`'s gate is narrowed. The latency differs from the other members: the red reaches
  `test` through the heavy leg (`timeout-minutes: 60`), so it arrives in tens of minutes, not minutes
  (still well under the 175-minute incident). No ruleset change and no new required workflow. A PR that
  edits the script, the step or the aggregate row is caught by review, not by the guard (the same trust
  model as the other three members); the CODEOWNERS rows added for the script and its suite are routing
  text only (the ruleset has no `require_code_owner_review`), not a second reviewer.
- **PyYAML.** PyYAML is assumed preinstalled on `ubuntu-latest`, not verified. The guard prints
  `pyyaml=<version>` on every summary line (that run output is the evidence), exits 2 if it is missing,
  and has no pip fallback.

## Amendment — 2026-11-08 (#12396): `parked-hold`, a server-side member step for the `parked` label

Status: the `parked` merge hold (the label, the `.claude/hooks/ship-operator-step-gate.sh` text matcher and the
drain-prs triage tier from #12197/#12342) was a best-effort local guardrail. This amendment adds the server-side
check. Ruled by CTO agent, 2026-11-08 (R1, T1 to T3 in the feature's decision record). Append-only.

- **Decision.** Two member steps join the `secret-guards` umbrella in `.github/workflows/secret-scan.yml`:
  `parked-hold` (runs `scripts/ci-parked-hold.sh`) and `parked-hold-selftest` (runs
  `scripts/ci-parked-hold.test.sh` against a stubbed `gh`, no `GH_TOKEN`, no network). Each carries the
  step-level condition `!cancelled() && (pull_request || merge_group)` exactly as `waiver-discipline` does,
  and each has its own `member ... 'pull_request,merge_group'` line in the `aggregate` step
  (`scripts/lint-umbrella-aggregate.sh` check (a) is satisfied; the lint gained the parsed key allow-list and the aggregate-shape rules, see the structural invariant below). No job-level
  `if:`. No Terraform, ruleset, canonical-JSON or `required-checks.txt` list change: the required context is
  still the umbrella `secret-guards`, so this PR applies nothing to production.
- **Why hosted in `secret-guards`.** `secret-scan.yml` already triggers on `labeled`/`unlabeled`; `ci.yml` does
  not, and adding the types there would re-run the whole suite on every label event under
  `cancel-in-progress`. A new top-level required context would need a ruleset apply, a canonical-JSON edit and a
  bot synthetic for no gain over a member of an existing umbrella. The semantic misfit (a label hold inside a
  secret scanner) is accepted and recorded in `scripts/required-checks.txt`.
- **Evaluation.** The labels are read LIVE (`gh api repos/<repo>/pulls/<n>`), never from the event payload
  (a re-run reuses a stale payload). Label names compare case-insensitively. The response body must name the
  expected PR number and carry a label array, or the check fails closed. One bounded retry (two attempts) so a
  single transient API 5xx does not stall the queue; a persistent failure, an unparseable body, a missing PR or a
  non-matching queue ref fails closed with a fixed annotation (never label text or a body). On `merge_group` the
  PR number comes from `github.event.merge_group.head_ref` with the `mg_arm` regex of
  `scripts/ci-oracle-review.sh`. Unlike `mg_arm`, the check does not enumerate queue entries: with SQUASH each
  position runs its own `merge_group` build, and each build judges the PR named by its own ref.
  The failure annotation is fixed text that tells a reader not to lift the hold (`PR #N is held for the operator
  (label parked). Do not remove the label, merge or arm auto-merge; the operator removes it. A draft PR is held
  anyway.`); the three "label state unreadable" annotations end `re-run the check (this is not a parked hold)`.
  Neither carries label text or a response body.
- **Structural invariant (member step keys and the aggregate).** `scripts/lib/umbrella-member.sh` `member()` reads
  each step's `conclusion`, and `continue-on-error: true` makes a failed step's conclusion `success` (the failure
  survives only in `outcome`, which `member()` prints but does not judge); a `shell:` template that never runs the
  command is a second one-key neutraliser. On either parked-hold step either would disarm the hold with the
  umbrella still green. It is pinned twice, from the PARSED workflow (PyYAML), not from a text match, so no YAML
  spelling of a key (bare, double-quoted, single-quoted, first key of a list item, flow mapping, job level) gets past
  it. `scripts/lint-umbrella-aggregate.sh` allow-lists the job keys and step keys of every umbrella (a required
  umbrella may carry no `continue-on-error`, `shell`, `defaults` or job-level `if`; a `uses:` must be an
  `owner/repo@<40-hex>` action, so a local composite action cannot hide a step); restricts each member step's
  `if:` to `!cancelled()` plus an allow-listed set of comparison atoms (a `&& false`, a trailing comment naming
  `!cancelled()` and a top-level `||` are rejected); requires every `member` call to match one strict shape whose
  4th and 5th arguments are exactly the `conclusion` and `outcome` expressions of the ids in the 3rd (a constant
  or another step's verdict is rejected); and requires the aggregate to be a fixed statement sequence ending in
  the `if [ "$failed" -ne 0 ]` tail (an early `exit`, a statement after the tail, `|| true` between the `||` links
  are rejected). `scripts/ci-parked-hold.test.sh` re-pins the two parked-hold steps and the job by the same
  parsed allow-list and feeds the lint one mutated copy of the workflows per rule (sections D and G, each
  mutation-proven in a sandbox copy). The lint also allow-lists the TOP-LEVEL keys of the three umbrella workflows
  (`name`, `on`, `permissions`, `concurrency`, `env`, `jobs`), so a workflow-level `defaults.run.shell` is rejected
  like the job-level one (measured: none of the three files carries a top-level `defaults:`); it rejects `BASH_ENV`,
  `ENV`, `SHELLOPTS`, `BASHOPTS`, `PS4`, `BASH_FUNC_*` and `GITHUB_*` names in any `env` mapping (workflow, job or
  step) of an umbrella, except the two `GITHUB_*` names the tree measured in use (`GITHUB_BASE_REF`,
  `GITHUB_REPOSITORY`) (a `BASH_ENV` file holding an EXIT trap turns the aggregate's `exit 1` into success);
  pins the aggregate step's `env` to exactly `EVENT_NAME: ${{ github.event_name }}`; rejects a step with both `uses`
  and `run`, and an empty `jobs:` (a clean annotated failure, not a traceback); and its census reads `*.yml` and
  `*.yaml`. The tree was swept: the only umbrella that uses `continue-on-error` is the advisory `guards-advisory`
  (several of its steps, the harness-discovery ones; the number is deliberately not written here, re-measure with
  the one-liner in the lint header; not a required context), which the lint exempts by name from that one key.
  `quality-advisory` is NOT exempt from it (it has none); it is allowed only its job-level `if`/`needs`.
  PyYAML is a dependency of the lint and of the suite that runs it in the `secret-guards` job: its presence on the
  runner (`ubuntu-24.04` for `secret-guards`, `ubuntu-latest` for `test-scripts`) is assumed, not installed or
  verified here, exactly as the required `workflow-duplicate-keys` member already assumes it. The assumption has
  precedent in the same `test-scripts` job: `git grep -n 'import yaml' scripts` finds
  `scripts/digest-oracle-guard.test.sh:55`, `scripts/ci-draft-light.test.sh:60` and
  `scripts/ci-push-dedupe.test.sh:67`, each of which hard-fails (exit 2) when `import yaml` fails. The lint prints
  `pyyaml=<version>` on success (that run output is the evidence), and a missing PyYAML fails the lint (exit 2)
  rather than skipping it; a missing PyYAML would also turn the required `parked-hold-selftest` member red, because
  section G of the suite runs the lint.
  Residuals this does NOT close: (i) a member group is an OR over its arms, so a dead arm next to a live sibling of
  the same member (for example `scan-install`, which runs on every event) stays green; (ii) the `run:` bodies of
  member steps are not inspected by the lint (the parked-hold steps' bodies are executed by section E of the
  suite, the others are not); (iii) a never-true event comparison inside an allow-listed `if:` atom cannot be
  detected; (iv) there is no check that `secret-guards` has a single producer.
- **What "server-side enforced" means.** The check binds auto-merge, the merge queue and every identity subject
  to the required checks, including Actions tokens and the `schedule` skill's `gh pr merge --squash --auto`.
  Draft status stays the first hold (`gh pr ready` flips it with no check; this check covers parked-and-ready).
  `admin-merge-ready.sh` grades every required context, so a parked PR is red there with no edit.
- **Stated residuals (not hidden).**
  1. Any identity with triage access can run `gh pr edit --remove-label parked`; that fires `unlabeled`, and the
     re-run is green. An allowlist of the last unlabeling actor (`issues/N/events`) was considered and left out
     as scope.
  2. The ruleset's bypass actors (OrganizationAdmin and Admin role, `pull_request` mode) are not bound: an
     admin-credentialed `gh pr merge --admin` passes. `admin-merge-ready.sh` is the shipped gate for that path.
  3. A `parked` label applied by an Actions actor with `GITHUB_TOKEN` fires no `labeled` run (a GitHub rule), so
     a parked bot PR keeps its fabricated-green `secret-guards` synthetic until its `merge_group` run. The only
     live bot-PR producer today (`weakness-miner.yml` through `bot-pr-with-synthetic-checks`) passes no labels.
     A later HUMAN label fires a real `labeled` run that supersedes the synthetic; for a `GITHUB_TOKEN`-created PR
     that is unverified, and the flip evidence is defined in `scripts/required-checks.txt`.
  4. Each queue entry is judged by its own `merge_group` build (queue grouping `ALLGREEN`,
     `max_entries_to_merge = 3`): a label added to an entry AFTER its build ran is not seen. Mitigation is dequeue
     per `plugins/soleur/skills/ship/references/merge-queue-dequeue.md`.
  5. CODEOWNERS rows for `scripts/ci-parked-hold.sh`, `scripts/ci-parked-hold.test.sh` and
     `scripts/lib/umbrella-member.sh` route review but are advisory until branch protection enforces code-owner
     review (the ruleset has no `require_code_owner_review`). A PR that removes the member is judged by its own
     weakened workflow file; that is the limit of any in-repo check, and review is the control.
  6. An unreadable GitHub API fails closed: a transient outage is cleared by a re-run, a prolonged one by an
     admin bypass.
  7. A seconds-wide window between the label write and the new check-run: until the `labeled` run reports, the
     previous green `secret-guards` run is still the latest, so an auto-merge that fires inside that window is
     not held.
  8. Renaming or deleting the `parked` label disarms the check: it matches the literal name, so a renamed label
     is no longer seen and a deleted one is gone. (The local hook also blocks `gh label delete|edit` on a
     checkout that carries it, which is defence in depth only.)
  9. A stacked PR whose base is not `main` is outside the ruleset (it targets `main` only), so neither the
     required context nor this check binds it.
- **ASSUMPTION to re-check (ADR-270 per-position build).** The decision not to enumerate queue entries rests on
  this premise: each `merge_group` entry pays its own cumulative build under `ALLGREEN`, and a grouped `head_ref`
  names only the deepest member. If `grouping_strategy` (or `max_entries_to_merge`) changes so that one build
  covers several entries, a lower entry's label is no longer judged by its own build and this check must
  enumerate the entries as `mg_arm` does. The queue-ref regex is parity-pinned to the one in
  `scripts/ci-oracle-review.sh` and `scripts/merge-queue-cla-verify.sh` by `scripts/ci-parked-hold.test.sh`.
- **Local hook.** `.claude/hooks/ship-operator-step-gate.sh` stays as defence in depth; its header and the
  drain-prs skill no longer call the hold best-effort-only but point at this check. The follow-through probe
  `scripts/followthroughs/parked-merge-hold-enforcement-12342.sh` (it re-evaluated this very route) is deleted.
- **Hook cost measured (item 5, 2026-11-08).** The hook with a PATH-stubbed `gh`, `gh pr merge <n> --squash`
  statements chained with `;`, median of five runs on a host at load average about 41 (so absolute numbers are
  inflated): 1 statement 218 ms, 10 statements 577 ms, 100 statements 4954 ms (about 47 ms per statement, one
  stubbed `gh pr view` per statement). The 100-statement run exceeds the 200 ms threshold ruled in T3, so the
  per-statement cost is tracked in #12449 rather than fixed here.
- **Accepted residual, 2026-11-10 (#12449).** Ruled by CTO agent, 2026-11-10: stated residual 2 (the ruleset's admin bypass lets an admin-credentialed `gh pr merge --admin` pass a parked PR) is accepted with no ruleset change, because every CODEOWNERS entry names one code owner, so a code-owner review rule would block every PR that identity authors (GitHub does not let an author approve their own PR) while the bypass stayed, and both agent merge paths are already gated by `admin-merge-ready.sh` and the local hook.

## Addendum 2026-11-29 (#13123): `guards-ruleset` gains a member, `kb-archive`

Ruled by CTO agent, 2026-11-29 (option 2b of the two routes in #13123). The KB-archive rule
(`wg-kb-artifacts-archived-in-pr`) had only the PreToolUse hook `.claude/hooks/ship-kb-archive-gate.sh`, which
reads command text, so `bash -c 'gh pr merge …'` or `gh api -X PUT …/merge` never reached it. Its postmerge
backstop compares a merge with itself and finds nothing (#12686). A client deny-list for indirection shapes was
rejected: the set of spellings is open. The required umbrella `guards-ruleset` now carries a member step
`kb-archive` that runs `scripts/ci-kb-archive-gate.sh` over the diff, so the spelling of the merge is irrelevant.

- **What it judges.** Added, modified and type-changed paths under `knowledge-base/project/{specs,plans,brainstorms}`
  outside each root's own `archive/` (and `specs/.gitkeep`), from `merge-base(base, head)` to the head. `pull_request`
  uses the PR head against `refs/remotes/origin/main`; `merge_group` uses the queue head against its base.
  `merge_group` always enforces; `pull_request` enforces unless the payload says `draft: true`, which prints a notice.
  An unreadable input fails and is never read as clean.
- **The one hatch** is the PR label `kb-archive-exempt`, read live with the job token (a job-level
  `pull-requests: read`; no other member `run:` step is given the token). The hook's `SOLEUR_SKIP_KB_ARCHIVE_GATE=1` does not bypass CI.
- **Hosting.** `guards-ruleset` is already required and pinned to the Actions app, runs on both events, and checks out
  full history. No ruleset, Terraform, canonical-JSON, synthetic-check or context-name change; the #6049 disposition
  (CONTENT-SCOPED, UNREACHABLE) is in `scripts/required-checks.txt`. It is the umbrella's first event-conditional
  member: the step `if:` names `pull_request` and `merge_group`, and the aggregate row carries the same scope, so a
  skip on either event fails the umbrella.
- **Two copies of one predicate.** The hook keeps its own census. `scripts/ci-kb-archive-gate.test.sh` drives both over
  the same commits and fails when they disagree; a shared library would give the fail-open hook a new dependency.
- **Residuals.**
  1. A ruleset bypass actor using raw `--admin` or the UI is not bound.
  2. A PR that edits the check, the program of an earlier step, or `scripts/lib/umbrella-member.sh` is judged by its own
     copy, and a new workflow file whose job is named `guards-ruleset` posts a second context of that name (the umbrella
     lint does not look for one; `probe-merge-group-coverage.sh` in the `test` check catches a literal duplicate name, not one built by an
     expression, and the PR's own copy of it runs). CODEOWNERS routes review and does not enforce it; `admin-merge-ready.sh` refuses edits under
     `.github/workflows/` and `.github/actions/`, not under `scripts/`.
  3. A label added after the `merge_group` build ran is not seen (dequeue and requeue), nor is one removed after an
     exempt build. The label is not bound to a sha: live rows pushed after labelling stay exempt.
  4. Whether a later entry's base excludes an exempt earlier entry is unverified if `max_entries_to_build` is raised
     above 1. Re-check this when that value changes.
  5. A draft run's green persists until a newer non-draft run reports, and a re-run of a draft run replays `draft: true`
     as the newest check run on that head. A check run belongs to a sha, so a second PR on the same head can reuse a
     draft or exempt PR's green. The `merge_group` build enforces in each case; an admin merge on that green does not.
  6. A pull request whose base is not `main` is compared with `origin/main`, so it inherits its parent branch's live
     rows (fails closed, as the hook does).
  7. Any identity with triage access can apply `kb-archive-exempt`. The exempt pass prints a warning and the rows.
  8. A run of `ci.yml` on an event outside the member's scope (today `workflow_dispatch`, and `push`, which runs only on main) posts a `guards-ruleset` whose
     `kb-archive` member is out of scope. On the PR head it is the newest check run, which `admin-merge-ready.sh` reads,
     and the queue still enforces. On the queue ref itself the per-sha concurrency group serialises it with the
     `merge_group` run; their order and which of the two the queue would count are unverified.
  9. The hook has no `--ignore-submodules=none` and resolves the short `origin/main` ref, so a gitlink under
     `ignore = all` or a tag named `origin/main` blinds it, and it skips a root that itself becomes a symlink, a file or
     a gitlink. Its code is unchanged by the ruling; the member covers all three.
  10. The census reads literal tracked paths. A symlink in place of `knowledge-base` or `knowledge-base/project` is not
      under the three pathspecs (the sibling member `cve-safe-status` fails the umbrella on both shapes), a path that
      differs only in case is a different path, and `specs/.gitkeep` is exempt by name whatever it contains.
  11. On `pull_request` a criss-cross history can give a merge base that already holds a live path the merge would
      re-add. The `merge_group` run judges the exact landing diff. The queue squashes, but nothing enforces a
      linear main: a bypass merge can add a merge commit (#12670 did).
- **Landing.** A pull request with live rows that is open when this lands keeps its earlier green until a new (not re-run)
  run; the queue build judges it with main's workflow and ejects it unless it is labelled, and an admin merge on the old green does not. #13006 and #12888 were the two
  non-draft ones measured on 2026-11-29.

## Addendum 2026-12-03 (#13445): Actions event policies are script-managed, a bounded AP-001 exception

**Bounded exception: a GitHub setting the provider cannot manage is script-managed.** Since 2026-12-02 GitHub blocks
`pull_request_target` on public repositories without an Actions event policy, and the required CLA checks stopped
starting. The `integrations/github` provider has no Actions-policy resource (locked 6.12.1, latest 6.13.0; upstream
PR #3725 closed unmerged 2026-11-25), so the two repository policies (ids 20687 and 20709) live as
`scripts/actions-event-policy-canonical.json`, the idempotent `scripts/apply-actions-event-policy.sh`
(`--check` | `--apply`), a twice-daily read-only `--check` on the `infra/github` leg of
`scheduled-terraform-drift.yml`, and the required static guard `scripts/lint-actions-event-policy.py` in
`guards-ruleset`. `--apply` is an operator-authorized live write; no workflow writes these policies. The exception
covers only a setting with no provider resource; everything with one stays in this root. It is registered as AP-029 in
`knowledge-base/engineering/architecture/principles-register.md` (a narrow AP-001 exception, AP-019 precedent).

> **Superseded 2026-12-04 (#13457):** the clause "a twice-daily read-only `--check` on the `infra/github` leg of
> `scheduled-terraform-drift.yml`". The policy GET needs Administration: write for a GitHub App token, so the probe got
> HTTP 403 on every run; it was removed. The `infra/github` leg now checks CLA run outcomes instead, and `--check` is a
> local maintainer tool. See the 2026-12-04 addendum below.

| Alternative | Verdict |
|---|---|
| `Mastercard/restapi` provider in `infra/github` | Rejected: third-party code beside the App key, token in state and posted plan output, weaker `-lockfile=readonly` |
| `terraform_data` + `local-exec` | Rejected: runs the write with the apply credential, hides the API in HCL |
| Auto-apply on merge | Rejected: needs a standing `administration:write` token |
| Catch-all default-deny policy | Rejected: enumerates every workflow's events, relies on an undocumented wildcard |

Measured: creating any policy lifts GitHub's default block for the whole repository, so the static guard is the sole
control against a new `pull_request_target` workflow. Residual: one diff can add such a workflow together with its
canonical entry (or edit the guard), and code-owner review is not ruleset-enforced on this repo.

**Revisit** when `integrations/github` ships an Actions-policy resource, or GitHub ships a deny-list rule type. Detail,
commands and rollback: `infra/github/README.md#actions-event-policies`.

## Addendum 2026-12-04 (#13457, #13520): the live policy probe is replaced by a CLA run-outcome check

Ruled by CTO agent, 2026-12-04 (recorded on #13520). The 2026-12-03 addendum put a read-only `--check` on the
`infra/github` leg of `scheduled-terraform-drift.yml`, minted with a read-only Administration grant. GitHub's
"Permissions required for GitHub Apps" page lists repository Administration **write** for
`GET /repos/{owner}/{repo}/actions/policies` and `.../{policy_id}`, so the first scheduled run after the policies PR
merged (run 47282951228, 2026-12-04 06:39 UTC) got HTTP 403 and reported `verdict=unverifiable`; a read-only `--check`
with an operator token returns `clean`. The probe could never pass as built.

**Decision.** Remove the probe (its App-token mint, check, issue filer and close steps) instead of widening the mint.
The `infra/github` leg runs `scripts/cla-startup-failure-check.sh` with the job's own `GITHUB_TOKEN` (`actions: read`,
no App token). It reads the `pull_request_target` runs of `cla.yml` and `cla-evidence.yml` and returns one verdict:

- `drift` when a run ended `startup_failure` in the last 26h, OR the newest completed `pull_request_target` run did;
- `no-evidence` when a watched workflow has no completed `pull_request_target` run, or none in 7 days;
- `unverifiable` when a read failed or a response was malformed (never read as clean);
- `clean` otherwise, and only when both workflows were evaluated.

Any non-clean verdict files or comments on `infra: CLA pull_request_target startup_failure check (jikig-ai/soleur)`
(label `infra-drift`), sends the ops email and sets the Sentry check-in to `error`; a `clean` run closes that issue.
`scripts/apply-actions-event-policy.sh` and the canonical JSON stay for local use (`--check` with a repo admin's
`gh auth token`; `--apply` stays operator-authorized).

**Why.** An admin-write token minted twice a day for a read with no security impact is the wrong trade. Any one
policy lifts GitHub's default block repo-wide (measured 2026-12-03), so the policies are not the boundary; the
required lint `scripts/lint-actions-event-policy.py` in `guards-ruleset` is. What the live state can break is
availability, and a refused CLA start (`startup_failure`) is that failure observed directly.

| Alternative | Verdict |
|---|---|
| Widen the drift mint to Administration: write | Rejected: a standing admin-write mint on `soleur` twice a day to read a setting that is not the boundary |
| Keep the probe with the read grant | Rejected: 403 on every run, a permanent `unverifiable` page |
| Fold the CLA signal into the generic `infra: drift detected in github` issue | Rejected: its remedy is `terraform apply` and it never auto-closes |

**Residual.** Policy configuration is no longer compared by automation: a change that leaves the CLA runs starting,
or a narrowed `dev-ledger-reconcile` policy (that workflow is not watched, #13528), is unseen until a local `--check`.

**Revisit** when the CLA workflows leave `pull_request_target` (#13480): remove the check step, its issue filer and
close arm, the three reporter `if:` disjuncts, the Sentry status term and the job's `actions: read`, and close any
open issue with the CLA title (the check's test pins its watched paths to the canonical, so that PR goes red until
it does). Also revisit if GitHub scopes the default block per policy: the policies would then become a boundary and
an automated configuration comparison would earn its admin-write cost.

**Review round, 2026-12-04 (PR #13526; ruled by CTO agent, appended rather than rewritten).** The check described
above gained these reads and arms before merge; it now makes 9 GETs per run:

- **R1, `issue_comment` window.** A third read per watched workflow: `issue_comment` runs that ended
  `startup_failure` in the last 26h are `drift`. `issue_comment` is covered by that window only, with no staleness
  or newest-run arm, because its runs follow PR comments, not every PR.
- **R2, `STALE_DAYS` 7 -> 2.** `no-evidence` now fires when a watched workflow has no completed
  `pull_request_target` run in 2 days (the longest gap over 60 days was 20.74h). The "none in 7 days" bullet above
  reads "none in 2 days" from this round on.
- **R7, workflow state.** One GET per watched workflow (`repos/{owner}/{repo}/actions/workflows/<file>`): a `state`
  other than `active` is `drift` (a disabled CLA workflow never starts); a failed or malformed read is
  `unverifiable`.
- **R8, `skipped`.** A newest completed `pull_request_target` run that concluded `skipped` is `drift`: a skipped
  required check counts as passing, so it would let unsigned PRs merge. `cancelled` stays clean.
- **R9, positive control.** One GET per run lists `cla.yml`'s `pull_request_target` runs with
  `status=startup_failure` and no date bound; zero results, or a result whose conclusion is not `startup_failure`,
  is `unverifiable`. It proves the undocumented `status=startup_failure` filter is still honoured. It goes loud
  (`unverifiable` on every run) once the historical `startup_failure` runs leave GitHub's run retention; how long
  GitHub keeps them listed is unverified.

Recovery steps for blocked PRs live in `infra/github/README.md#cla-startup-failure-recovery`.

**Fix round, 2026-12-04 (PR #13526; re-ruled by CTO agent on evidence from the review's fix round; appended, the
R2 and R8 bullets above stand as the record of the earlier ruling).** The check now makes 11 GETs per run:

- **R2', `STALE_DAYS` back to 7.** Three 2026 gaps with zero completed `pull_request_target` runs on both CLA
  workflows were measured (73h, 96h and 110h; only `GITHUB_TOKEN`-created bot PRs were opened, which trigger no
  workflows, so nobody was blocked). At 2 days each would have paged `no-evidence` several times; at 5 days the
  margin over the longest gap is about one 12h check. The R7 `state` read is the fast detector for a disabled
  workflow. Dissent: a suppression `state` does not show goes unseen for up to 7 days; flip back to 2 days with
  lower-severity labels if human PRs get no CLA run while `state` is `active`.
- **R8', `skipped` window.** One more read per watched workflow: `pull_request_target` runs that ended `skipped`
  in the last 26h are `drift` (every returned run must have concluded `skipped`, else `unverifiable`). The
  newest-run term stays. Reason: an `if:` that skips only fork PRs is hidden within minutes by the next bot run
  when only the newest run is read; zero `skipped` `pull_request_target` runs were ever recorded, so the window
  raises no false pages.

**Correction note, 2026-12-04.** The opening paragraph's "the first scheduled run after the policies PR merged (run
47282951228, 2026-12-04 06:39 UTC)" is inexact: that run was the first after the merge but was dispatched manually
by an operator (`workflow_dispatch`, actor a user, created 2026-12-04T06:38:56Z), not scheduled. Its result
(HTTP 403, `verdict=unverifiable`) stands. And "sets the Sentry check-in to `error`" needs a qualifier: the
check-in's monitor slug is shared by the sibling drift legs, so a sibling leg's `ok` can resolve this leg's
`error`; the CLA issue and the ops email are the durable channels (per-leg liveness is #13538).

## Addendum 2026-12-11 (#13851): Guard-2 pins `grouping_strategy=ALLGREEN` for `parked-hold` and `kb-archive`

The 2026-11-08 amendment (#12396, `ASSUMPTION to re-check (ADR-270 per-position build)`) relied on prose to prevent
flipping `merge_queue.grouping_strategy` to `HEADGREEN` while `scripts/ci-parked-hold.sh` stays single-PR on
`merge_group`; the `#13851` audit likewise established that `scripts/ci-kb-archive-gate.sh` (added in the 2026-11-29
addendum, whose Residual 4 flagged `max_entries_to_build > 1` as unverified) checks `kb-archive-exempt` on `MG_HEAD_REF`
only. Under `#13851` (CTO + CLO rulings, full evidence in
[ADR-270](./ADR-270-merge-queue-with-advisory-codeql-and-post-merge-alert-gate.md) Addendum 2026-12-11), `HEADGREEN`
was evaluated and declined, and Guard-2 (`_mq_guard2` in `tests/scripts/test-audit-ruleset-bypass.sh`, mutation rows
`T-mq-1.m16`/`m16b`/`m17`) now CI-enforces `grouping_strategy == "ALLGREEN"` across the Terraform root, DR skeleton,
and README table. Changing `grouping_strategy` requires editing Guard-2 deliberately after both
`scripts/ci-parked-hold.sh` and `scripts/ci-kb-archive-gate.sh` enumerate all group members (`position <= anchor_pos`,
with per-member exemption scoping for `kb-archive`) and fresh CTO + CLO sign-off per ADR-270 Addendum 2026-12-11.
Dated bodies above are left as written.

## Amendment — 2026-12-18 (#14320): the in-job step gate replaces detect → heavy → aggregator for three path-gated required checks

Append-only; nothing above is edited. Rulings: `knowledge-base/project/specs/archive/20261220-134350-feat-one-shot-14320-collapse-fast-path-required/decision-challenges.md`.

**What changed.** `sentry-destroy-required` (`apply-sentry-infra.yml`), `rundevoo-destroy-required`
(`apply-rundevoo-infra.yml`) and `vendor-pin-required` (`vendor-pin-verify.yml`) are no longer an
always-run aggregator behind `detect-changes` and a path-gated heavy job (`plan_pr` /
`verify-upstream-blobs`). Each is now one job, the registered context itself, with the steps in this order:

1. checkout (no `if:`, `persist-credentials: false`);
2. the detect step (`id: filter`), whose body is the former `detect-changes` body;
3. the heavy steps, each guarded by `steps.filter.outputs.<flag> == 'true'` (sentry and rundevoo also
   require `github.event_name == 'pull_request'`); the last one has `id: gate`;
4. an `if: always()` verdict step.

The verdict scripts (`scripts/{sentry,rundevoo}-destroy-gate-verdict.sh`,
`scripts/vendor-pin-gate-verdict.sh`) take three arguments (detect outcome, gate outcome, flag) and pass
exactly two cells: `(success, success, true)` and `(success, skipped, false)`. Every other value fails
closed, including an empty or missing flag. `tests/scripts/test-single-job-required-gates.sh` pins the
shape by exact equality.

**Preferred shape.** This is the #8450 in-job variant. It is now the preferred shape for a path-gated
required check whose heavy work needs **no** job-level concurrency or mutex. The detect → heavy →
aggregator shape stays for gates whose heavy job holds a mutex (`tenant-integration-required`, the
dev-Supabase lock).

**Guard polarity (correcting the #8450 text).** The #8450 amendment says the `e2e` heavy steps carry
`if: steps.detect.outputs.applicable == 'true'`. The shipped `e2e` steps in `ci.yml` actually carry
`!= 'false'`: an empty flag runs the heavy work. That sentence is stale. These three gates deliberately use
`== 'true'`. An empty flag then skips the credentialed steps, and the verdict reds on the
`(success, skipped, "")` cell. `!= 'false'` would only add a credentialed run before the same red. A
single polarity across the three also lets the structural suite pin each guard string exactly (CTO D4).

**Job-level `if:`.** On sentry and rundevoo the job `if:` is a pure event literal,
`github.event_name == 'pull_request' || github.event_name == 'merge_group'`. It has no `needs:` and no
data dependence. #8450 rejected a *detector-derived* job-level `if:`, because it can green-skip a
required check. An event literal skips only on `push` and `workflow_dispatch`, where the context gates
nothing. `vendor-pin-required` has no job `if:`.

**`env -i` on the verdict.** The sentry and rundevoo plan steps export backend and provider credentials
to `$GITHUB_ENV`. The verdict step therefore runs its PR-checkout script under
`env -i PATH="$PATH" HOME="$HOME" GITHUB_STEP_SUMMARY="${GITHUB_STEP_SUMMARY:-}"`, with only the three
outcome values passed as arguments (CTO D1). vendor-pin uses the same line for uniformity. The allow-list
scopes only the verdict step: the plan steps themselves still run PR-checkout Terraform with those
credentials, exactly as the retired `plan_pr` job did (the same-repo PR trust boundary is unchanged).

**Concurrency.** The workflow-level `concurrency:` block of the two apply workflows moved onto
`jobs.apply`, with a byte-identical group (`terraform-apply-<x>-infra-${{ github.ref }}`,
`cancel-in-progress: false`). Keeping a workflow-level block *and* a job-level block with the same group
name would self-deadlock: the run would hold the group while its own `apply` job waited for it. The
required jobs hold no group, so a merge-group or PR run still never queues behind a `main` apply.
`vendor-pin-verify.yml` has no `concurrency:` block at all (CTO F3). This deliberately drops the
job-level `vendor-pin-verify-${{ github.ref }}` group the retired verify job carried (#8203): that group
existed to serialize runs on one ref without cancelling one mid-flight, yet a `cancel-in-progress: false`
group still evicts all but one *pending* run, which posts `cancelled` on the required context (the
eviction recorded for `tenant-integration.yml` at #7986/#8048). The verify step is read-only, so concurrent runs on one ref cannot interfere, and no
group means no eviction at all. Superseded PR runs are still reaped
by `cancel-superseded-pr-runs.yml` (ADR-216).

**Anchor coverage is derived (#14395).** Since the step gate makes a narrow anchor a green check that
never ran the gate, `tests/scripts/test-single-job-required-gates.sh` (`l_assess()`) derives the files
each job reads and asserts each against the job's own detect regex. Its sources are listed in the
comment above `TOKEN`. In short:

- the job's own workflow file;
- path tokens in each step's run text and env/with values, except the filter step's own pattern;
- the scripts those tokens reach;
- working-directory and `uses: ./` trees, with their symlink targets and local terraform module and
  `templatefile()` paths;
- globs and NOTICE entries.

The anchor-surface rule above ("document every accepted gap") has two slots there:

- `L_EXCLUDE` holds a file the job only names inside a message (a quoted echo/printf argument or a
  `cat <<EOF` body). The row reds if the file is named anywhere outside a message, or nowhere.
- `L_ACCEPTED` holds a file the job reads but deliberately leaves unanchored, naming the required
  check that covers it. The row reds if the file stops being derived. Today it holds
  `incident/NOTICE`: TS6 of `vendor-bundle-coverage.test.sh` forbids enrolling it, and once it
  declares both `upstream:` and `pinned-commit:`, TS3 and TS4 there red the required `test` check.

**Not an ADR-276 stage.** This removes runner acquisitions inside three workflows. It changes no pool,
kill switch or census, so ADR-276 Decision 3(g) does not apply.

**Unchanged.** The context names, `infra/github/ruleset-ci-required.tf`,
`scripts/required-checks.txt`, the canonical required-status-checks JSON,
`scripts/required-check-wallclock-bounds.tsv` and ADR-276 Decision 4.

**Measured saving.** The BEFORE sample (2026-12-18, `decompose-check-latency-14041.sh --sample 30`,
saved in `knowledge-base/project/specs/archive/20261220-134350-feat-one-shot-14320-collapse-fast-path-required/latency-before.md`)
puts the tail-mean DAG wait of the six (context, surface) rows at 58-217 s. That wait is the hop this
change removes. The expected AFTER value is about 0 s, because on the fast path the required job is the
run's first and only non-skipped job. The follow-through probe
`scripts/followthroughs/required-check-single-hop-14320.sh` asserts that property on post-merge runs.
The comparable AFTER rows are recorded on its tracker issue with the same script and `--sample 30`.
