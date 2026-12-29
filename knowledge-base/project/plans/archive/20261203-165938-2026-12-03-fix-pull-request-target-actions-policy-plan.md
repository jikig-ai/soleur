---
title: "fix(ci): codify the pull_request_target Actions event policies and guard them (CLA checks unblocked)"
type: fix
date: 2026-12-03
slug: fix-pull-request-target-actions-policy
branch: feat-one-shot-13445-prt-actions-policy
issue: 13445
closes: 13445
priority: p1
domain: engineering
brand_survival_threshold: aggregate pattern
lane: cross-domain
---

# fix(ci): codify the pull_request_target Actions event policies and guard them

## Enhancement Summary

**Deepened on:** 2026-12-03
**Sections enhanced:** 9 (Canonical, Apply/check script, Static guard, Wiring, Guard Contract, Observability, Acceptance Criteria, Test Scenarios, Dependencies & Risks)
**Research and review agents used:** framework-docs-researcher (GitHub Actions policies REST, with a read-only live GET), security-sentinel, observability-coverage-reviewer, test-design-reviewer, a verify-the-negative and citation sweep (general-purpose). Plan review before it: DHH, Kieran, code-simplicity, CTO (devex).

### Key Improvements

1. **Two measured guard bypasses closed.** PyYAML keeps the last of two duplicate `on` keys, and a quoted `"on"` key coexists with the bare `on` (`True`) key. The lint now uses a duplicate-key-rejecting loader and exits 2 when both spellings appear. It enumerates with `os.scandir` because `glob` skips dotfiles.
2. **API facts settled from live data.** `target: "actions"` is part of each live policy and is now in the canonical. `PUT` is the only update verb and is sent with the full body. `source_type` is `Repository`, `Organization` or `Enterprise`, and `per_page` max is 100.
3. **The alerting cannot be skipped by a hang.** The probe has `timeout-minutes: 3`, and the Sentry `ok` branch requires `outcome == 'success'` on the infra/github leg. The issue and email steps report each other's outcome, and the token goes through a 0600 file rather than argv.
4. **Tests that can actually fail.** The `gh` stub is strict (refuses unmodeled argv and catches a hidden POST). The `--apply` destructive paths have rows. The probe's `run:` block is executed against a fake script. The reporter `if:`s are checked as top-level disjuncts.

### New Considerations Discovered

- Guard 2 detects but cannot prevent a canonical-only widening under the repo-wide lift. The same-diff residual covers the guard's own files, not only the canonical.
- `workflow_run` is a sibling privileged trigger that is out of scope, and is carried into the R3 follow-up issue body.
- Whether a repo-level detail GET works on an org-inherited id is undocumented, so the plan classifies `parent` from the LIST response.

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

Since 2026-12-02, GitHub's default on public repositories blocks the `pull_request_target` event unless a repository Actions policy allows it. The three workflows in this repo that declare that event (`cla.yml`, `cla-evidence.yml`, `dev-ledger-reconcile.yml`) have failed at startup since then. Two of them back required CLA checks, so every merge was blocked.

The parent session has already written the two policies live. That write was operator-authorized, happened outside this plan, and is a precondition for merge:

- P1, id 20687, `allow-pull_request_target-cla`
- P2, id 20709, `allow-pull_request_target-dev-ledger-reconcile`

This plan turns those live policies into committed, checked configuration:

1. A canonical JSON that is byte-equivalent to the live bodies.
2. An idempotent apply script with a read-only `--check` drift mode.
3. A **required** static CI guard that ties every `pull_request_target` workflow to the canonical. This is the load-bearing control: once any policy exists, GitHub no longer blocks a new `pull_request_target` workflow.
4. A twice-daily live `--check` folded into the existing infra/github drift leg.
5. Docs: the infra/github README, an ADR-032 addendum, two C4 edge descriptions, a learnings note, and one follow-up issue to migrate off `pull_request_target`.

## Root Cause (established 2026-12-03 — cited, not re-derived)

- **The error.** The `startup_failure` annotation on run 47079195740 reads: *"GitHub restricts `pull_request_target` on public repositories by default. To allow the event trigger, configure an Actions policy."* GitHub began enforcing this default on public repos on 2026-12-02 ([docs §default policy](https://docs.github.com/en/actions/reference/security/securely-using-pull_request_target#default-policy-for-pull_request_target)).
- **No policy existed.** At diagnosis time the repo had zero Actions policies (`GET repos/jikig-ai/soleur/actions/policies?has_parents=true`, `X-GitHub-Api-Version: 2026-03-10` → `total_count: 0`).
- **The API.** REST `POST|GET|PUT|DELETE /repos/{owner}/{repo}/actions/policies[/{id}]` (deepen: `PUT` is the only documented update verb), API version `2026-03-10`. Writes need repo Administration write; GET needs Administration read.
- **Affected workflows.** Only three files declare the event. Verified by YAML-parsing every workflow's `on:` keys: `cla.yml {issue_comment, pull_request_target}`, `cla-evidence.yml {pull_request_target, issue_comment}`, `dev-ledger-reconcile.yml {workflow_dispatch, pull_request_target}`. Four other files (`apply-rundevoo-infra.yml`, `apply-sentry-infra.yml`, `merge-queue-cla-synthetics.yml`, `secret-scan.yml`) mention the token only in comments.
- **No Terraform path.** The `integrations/github` provider has no Actions-policy resource. It is locked at 6.12.1 in `infra/github/.terraform.lock.hcl` (`~> 6.10` in `versions.tf`); the latest is 6.13.0. The upstream PR integrations/terraform-provider-github#3725 closed unmerged on 2026-11-25.

## Research Reconciliation — Brief vs. Codebase

| Brief / ruling claim | Reality (verified) | Plan response |
|---|---|---|
| "wired as an explicit step in ci.yml's **guards** job" | `ci.yml` has no job named `guards`. It has `guards-ruleset` (required umbrella with an `aggregate` step, one `member` line per guard, linted by `scripts/lint-umbrella-aggregate.sh`) and `guards-advisory` (not required). | Two member steps go in `guards-ruleset`, plus one `member` line (CTO R6). `required-checks-canonical-parity.test.sh` compares only job contexts, not members, so it is not edited. Run it to confirm it stays green. |
| "**daily** live `--check` in the infra/github leg" | `scheduled-terraform-drift.yml` is fired **twice daily** (06:00/18:00 UTC) by Inngest (`cron-terraform-drift.ts`) via `workflow_dispatch`. Its `drift-check` matrix job has an `infra/github` leg bound to `environment: infra-privileged`. | The check runs on that leg at the workflow's cadence (twice daily). No new schedule. |
| "token minted via mint-infra-app-token with administration:read" | The composite takes any scoped `permissions` JSON and checks the grant. Census `tests/scripts/test-infra-privileged-tier-census.sh` G7f pins **exactly 4 callers** ("a fifth is a deliberate, dated edit") and requires the narrow shape: no `doppler-project`, `secrets.DOPPLER_TOKEN_INFRA_APP`. The infra/github leg authenticates Terraform through the `infra-credentials` loader, not through this composite. | A 5th narrow-shape caller, step-gated to the infra/github leg. The census bump 4→5 is a dated in-scope edit (CTO R7). The minted token goes only to the probe step's `GH_TOKEN` env, never to `$GITHUB_ENV` or the Terraform provider. |
| "pinned API version" | Every existing `X-GitHub-Api-Version` pin in the repo is `2022-11-28`. There is no `2026-03-10` precedent. | Only the new script pins `2026-03-10`, the version the endpoint answered on. Existing pins are not touched. |
| "per-workflow vs per-repo applicability is unverified" (R1 dissent) | **Measured:** `dev-ledger-reconcile.yml` started on `pull_request_target` (run 47081720184, 10:00:34Z, queued with a job, not `startup_failure`) while only the CLA-scoped P1 existed (created 10:00:22Z). Parent session confirmed. | The default block is lifted repo-wide once any policy exists. **The static CI guard is the sole control against a new `pull_request_target` workflow.** It is required and load-bearing (CTO R5). This is recorded in the learnings note, the README and the ADR addendum. |
| Issue body: "an org admin checks Settings → Actions … open a GitHub Support ticket" | The root cause is established, and the Actions-policy API fixes it at repo level. No org-admin action is needed. | Descoped (see Scope Check). |
| C4: "no new actor/system" | `model.c4` L771 (`github -> soleurMarketplace`) and L866 (`github -> doppler`) list the mint composite's callers as **closed lists**. A 5th narrow caller makes both incomplete. | Edit those two descriptions and regenerate `model.likec4.json`. No new element. |

## Research Insights

**Premise validation (Phase 0.6).**

- **Issue #13445** is OPEN with no closing PR. The collision pre-check hit only PR #13446, which is this branch's own draft (`WIP: feat-one-shot-13445-prt-actions-policy`), not a duplicate.
- **Cited files all exist on this branch** (`cla.yml`, `cla-evidence.yml`, `dev-ledger-reconcile.yml`, `scheduled-terraform-drift.yml`, `mint-infra-app-token`, `infra/github/*`). The cited `guards` job does not; see Reconciliation above.
- **Live state (read-only GETs only):**
  - P1 (20687) and P2 (20709) exist, `source_type: Repository`, `enforcement: active`, bodies exactly as in CTO R1.
  - After P1: `cla-check` and `cla-evidence` succeeded on PR #13446, `issue_comment` runs start, and `pull_request` CI starts. Zero `startup_failure` since.
- **ADR corpus.** ADR-032 (GitHub branch protection as IaC) is the governing decision. None of the grep hits (ADR-032, ADR-201, ADR-241, ADR-270 …) rejects a script-managed GitHub setting where the provider has no resource. The CLA ruleset DR script `scripts/create-cla-required-ruleset.sh` is the precedent: canonical JSON plus a script.

**Property list (Phase 0.6b).**

- P-a: the three `pull_request_target` workflows start, so the required CLA checks run and merges resume.
- P-b: the allowed policy set is recorded in the repo, reviewable, and re-appliable after loss or deletion.
- P-c: a workflow cannot gain `pull_request_target` without the canonical covering it, and the canonical cannot cover a file that doesn't declare it. Because of the repo-wide lift, this is the only thing that stops an un-reviewed `pull_request_target` workflow.
- P-d: a file's trigger set equals its policy's `allowed_events`. Adding a trigger (e.g. `merge_group`) can't be silently blocked by the policy, and the policy can't allow events the file doesn't use.
- P-e: a live policy edited, deleted or added outside this repo's reviewed path (including a parent-org policy) is detected and alerted without anyone looking.
- P-f: why this lives outside Terraform, and when to move it back, is written down where the next infra/github editor reads.

**Cut list (Phase 0.6b).**

- `terraform_data` + `local-exec` → would serve P-b, but CTO R2 rejected it (it runs the write with the apply credential and hides the API in HCL); the script covers P-b.
- Generic REST provider (`Mastercard/restapi`) in `infra/github` → would serve P-b and P-e. terraform-architect recommended rejecting it: a third-party provider in a root holding an App key with `administration:write`, no App auth, a token in state or plan output posted to a public issue, and weaker `-lockfile=readonly`. The script plus `--check` covers both properties.
- Auto-apply on merge → would serve P-b, but needs a standing `administration:write` token on `soleur` (CTO R2 "no auto-apply"). The manual `--apply` plus `--check` alerting covers it.
- Catch-all default-deny policy → would serve P-c, but CTO R5 rejected it (enumerating every event of ~100 workflows, undocumented wildcard). The required static guard covers P-c.
- A new scheduled workflow for the live check → the existing infra/github drift leg already has the credential tier, schedule, issue filer, email and Sentry heartbeat (P-e).

**Value-proposition measurement (0.6c).** Not applicable: no cost or performance saving is claimed.

**Relevant files (verified):**

- `.github/workflows/ci.yml`: `guards-ruleset` job (`guards-ruleset:` anchor; `aggregate` step with `member <name> '<scope>' '<ids>' '<conclusions>' '<outcomes>'`). Precedent member with a self-test: `marketplace-manifest-guard` + `-selftest` + `-probe`.
- `scripts/lib/umbrella-member.sh`: verdict arbiter, unchanged. `scripts/lint-umbrella-aggregate.sh`: every `- id:` must appear exactly once in a `member` line, and every member step `if:` must contain `!cancelled()`.
- `.github/workflows/scheduled-terraform-drift.yml`:
  - `drift-check` job: `environment: infra-privileged`, matrix row `infra/github`.
  - Precedent `dns_equality` step (`if: always() && matrix.directory == 'infra/rundevoo-run'`), whose `outcome == 'failure'` is folded into "Ensure infra-drift label exists", "Create or update drift issue", "Prepare email content", "Email notification (drift/error)" and the "Sentry check-in (final)" status.
  - "Terraform plan (drift detection)" is a name pinned by `terraform-target-parity.test.ts`; do not rename it.
  - "Enforce token-drift result" must stay last (`plugins/soleur/test/terraform-drift-step-order.test.sh`).
- `.github/actions/mint-infra-app-token/action.yml`: required `permissions` and `repositories`. The grant is checked against the App installation (`apps/web-platform/infra/github-infra-app-manifest.json` includes administration).
- `tests/scripts/test-infra-privileged-tier-census.sh`: G7f block (`g7f_n != 4`).
- `tests/scripts/argv-bearer-sweep/04-s3-workflow.sh`: a token in argv is forbidden, so `gh` reads `GH_TOKEN` from env.
- `scripts/test-all.sh`: `scripts/*.test.sh` is NOT auto-globbed. It needs one closed-shape `run_suite "<label>" bash scripts/<x>.test.sh` line (precedent: the `verify-marketplace-ruleset` registration). `scripts/lint-orphan-test-suites.sh` reds an unregistered suite.
- Stubbed-`gh` precedent: `scripts/actions-queue-health.test.sh` (a stub written under `$WORK/bin/gh`, `env -i PATH="$WORK/bin:/usr/bin:/bin"`, exact endpoint matching, a `calls.log`, `STUB-UNEXPECTED` on anything unmatched).
- YAML `on:` parsing precedent: `doc.get("on", doc.get(True))` (PyYAML reads `on` as boolean `True`) in `scripts/lint-workflow-local-action-checkout.py` and `tests/scripts/test-cf-account-migration-scope.sh`.
- Byte caps: `ci.yml` is 188,792 B and `scheduled-terraform-drift.yml` is 278,255 B. ADR-231's gate is 490,000 B, so both have headroom.

**Institutional learnings applied:**

- `2026-11-20-a-detector-step-whose-failure-keys-on-the-wrong-output-reports-ok.md`: a new drift probe's failure must reach every reporter (label, issue, email, Sentry status), or a probe-only failure reports `ok`. Hence the `dns_equality`-style fold-in and a step-order or fold-in assertion.
- `2026-09-25-gh-stub-must-mirror-real-cli-flags.md`: the `gh` stub accepts only the real flags the script uses (`api`, `-H`, `-X`, `--input`, `--jq`) and fails on anything else.
- `2026-07-05-drift-guard-first-run-live-probe-the-audited-resource.md`: the canonical mirrors the live bodies, verified by a read-only `--check` against live before merge.
- `2026-12-01-a-fail-closed-gate-must-census-the-callers-that-can-never-satisfy-it.md`: census the mint callers. Hence the G7f bump and the C4 caller-list edits.
- `2026-05-25-app-jwt-inline-mint-for-workflow-gh-api-administration-read.md`: an `administration:read` probe needs its own scoped mint. The composite now provides that, so no inline JWT is used.
- `2026-11-11-a-census-keyed-on-the-client-name-missed-every-call-split-across-lines.md` and `2026-10-06-a-line-anchored-extractor-cannot-see-a-prefixed-assignment.md`: the guard parses YAML and never greps for the trigger.
- `2026-07-19-…mutation-battery-went-vacuous…` and `2026-08-13-every-guard-i-shipped-was-satisfiable-by-a-guard-that-asserts-nothing.md`: must-PASS rows that are not the canonical, a row-count floor, and fail on `0 passed`.
- `2026-11-17-merge-queue-ate-byte-headroom-and-cla-startup-failure-needs-reopen.md`: `guards-ruleset` runs on `pull_request` and `merge_group`, so the member is unconditional (`'*'` scope).

**External:** GitHub docs, [securely-using-pull_request_target §default policy](https://docs.github.com/en/actions/reference/security/securely-using-pull_request_target#default-policy-for-pull_request_target). The default applies to public repos "that do not already have an applicable Actions event policy". "Applicable" is undefined there; the measurement above says repo-wide. The default "currently runs in evaluate mode", so GitHub can still change the semantics. That is why P2 stays (CTO R4).

**Functional overlap (1.5b):** none. Adjacent: trailofbits `agentic-actions-auditor` reviews workflow content, not the repo policy. Nothing installed.
**Community discovery (1.5):** no uncovered stack (bash, Python, GitHub Actions).

**CLI verification (#2566):** every `gh api` form used is `gh api [-X METHOD] -H "X-GitHub-Api-Version: 2026-03-10" <endpoint> [--input file]`. The live GETs in this session produced the response shapes quoted above (`<!-- verified: 2026-12-03 source: live gh api GET repos/jikig-ai/soleur/actions/policies and /20687, /20709 -->`). The update verb (PUT or PATCH) is **not yet verified**. The work phase confirms it against the REST reference for API version `2026-03-10` before writing the update arm, and the stub test pins whichever verb is documented.

## Proposed Solution

### Canonical — `scripts/actions-event-policy-canonical.json`

One object. The policy bodies are byte-equivalent on `name`, `target`, `enforcement`, `conditions` and `rules` to live ids 20687 and 20709 (deepen: a read-only live GET returned `target: "actions"`, `source_type: "Repository"` on both):

```json
{
  "repository": "jikig-ai/soleur",
  "policies": [
    {
      "name": "allow-pull_request_target-cla",
      "target": "actions",
      "enforcement": "active",
      "conditions": { "workflow_path": { "include": [".github/workflows/cla.yml", ".github/workflows/cla-evidence.yml"], "exclude": [] } },
      "rules": [ { "type": "restrict_action_events", "parameters": { "allowed_events": ["pull_request_target", "issue_comment"] } } ]
    },
    {
      "name": "allow-pull_request_target-dev-ledger-reconcile",
      "target": "actions",
      "enforcement": "active",
      "conditions": { "workflow_path": { "include": [".github/workflows/dev-ledger-reconcile.yml"], "exclude": [] } },
      "rules": [ { "type": "restrict_action_events", "parameters": { "allowed_events": ["pull_request_target", "workflow_dispatch"] } } ]
    }
  ]
}
```

### Apply / check script — `scripts/apply-actions-event-policy.sh`

- **Modes** (exactly one required). No argument, both modes, or an unknown flag prints usage and exits 64. There is no implicit write mode.
  - `--check`: read-only. This is the only mode any automation runs. For each `missing`/`mismatch` finding it also prints the write `--apply` would make (`would POST <name>` / `would update <id> <name>`), so no separate dry-run mode is needed (plan-review: DHH, CTO and simplicity all cut `--dry-run`).
  - `--apply`: writes. It is an **operator-authorized live write**: an agent never runs it on its own. A PR that needs it carries a `- Hold: Operator-authorizes: bash scripts/apply-actions-event-policy.sh --apply` line so the ship gate surfaces it.
- **Dependencies and requests.**
  - Uses `gh` and `jq`, with one `readonly API_VERSION=2026-03-10` constant sent as `-H "X-GitHub-Api-Version: …"` on every request.
  - `REPO` is read from the canonical's `repository` field.
  - Auth is `GH_TOKEN` from env, or `GH_TOKEN_FILE` (a mode-0600 file the script reads and exports, used by the workflow so the token never appears on any argv; security deepen P2). An empty token is exit 2 before any call, which also stops `gh` falling back to an ambient credential.
  - An `unverifiable` result prints one classified line, `actions-event-policy: unverifiable <class>` with class `token-empty`, `http=<code>`, `non-json`, `count-mismatch` or `internal`. It never echoes response bytes, because the line lands in a public issue (observability deepen P2).
- **Exit-code integrity (SpecFlow 1).** Exit 1 means drift and nothing else.
  - Every `gh` and `jq` invocation is checked explicitly, and any failure maps to exit 2.
  - An `EXIT` trap plus a `finish <verdict>` helper that sets a completion flag. Any exit without the flag prints `verdict=unverifiable` and exits 2. An `ERR` trap is not enough: a `set -u` unbound-variable abort exits 1 without firing it (Kieran, measured with `bash -c 'set -Eeuo pipefail; trap … ERR; f(){ echo "$nope"; }; f'` → 1).
  - The workflow derives the verdict from the exit code only (0 clean, 1 drift, anything else unverifiable). The printed `verdict=` line is for humans.
- **Read (SpecFlow 3).**
  - `GET repos/$REPO/actions/policies?has_parents=true&per_page=100`. Assert `total_count == (.policies | length)`; otherwise `unverifiable` (no silent truncation).
  - Classify `parent` (`source_type != "Repository"`) from the LIST response and skip its detail GET. A repo-path detail GET on an org policy id may 404 and would mask `parent` as `unverifiable`.
  - Then `GET …/policies/{id}` for each repository-sourced policy.
- **Normalize (SpecFlow 2).**
  - Compare the whole `name`, `enforcement`, `conditions` object and `rules` array (every parameter, not only the known keys) after sorting arrays: `include`, `exclude`, `allowed_events`, and `rules` by `type`.
  - `exclude` absent or `null` equals `[]`.
  - Arrays are sorted, NOT de-duplicated, so a repeated event is a `mismatch`.
  - Ignored fields: `id`, `node_id`, `created_at`, `updated_at`, `_links`, `source`, `source_type` (used only for `parent`).
  - `target` is compared. The canonical records `"target": "actions"`, the value both live policies return (deepen, live GET). The REST reference documents no other value.
- **Verdicts.** Exit 0 `clean`, 1 `drift`, 2 `unverifiable`. The last line is `verdict=<v>`, and each finding is one `actions-event-policy: <class> <name>: <detail>` line.
  - **`drift` classes:**
    - `missing`: a canonical name is absent live.
    - `mismatch`: same name, different normalized value.
    - `unmanaged`: a live repository policy name is not in the canonical.
    - `parent`: an org or enterprise policy, which also widens or narrows this repo. Reported, never ignored.
    - `duplicate-name`
  - Canonical names match only against `source_type == "Repository"` policies.
  - **`unverifiable`:** non-2xx, non-JSON, count mismatch, empty token, or any internal error.
- **`--apply` (SpecFlow 9).**
  - `missing` → `POST` the canonical body (`--input` tempfile under a `trap` cleanup).
  - `mismatch` → `PUT …/actions/policies/{id}` with the FULL canonical body. PUT is the only documented update verb (deepen, REST reference). Whether it replaces or merges is undocumented, so sending every field makes the answer irrelevant; the post-apply re-check proves the result.
  - A name in `duplicate-name` is **never written**.
  - `unmanaged` and `parent` are **never deleted automatically**. They are printed, and the run ends `drift`.
  - A write that fails partway stops immediately, prints the writes that already landed, and exits 2. Because the apply is idempotent, the fix is to rerun it.
  - After the writes, it re-runs the check and exits with that verdict.
- **Order of operations for a future canonical change** (README).
  - A **widening** change (a new `pull_request_target` workflow, a new event): `--apply` after review, before or with the merge. Otherwise the new trigger is blocked under per-workflow semantics, and `--check` reports drift until the merge.
  - A **narrowing** change: merge first, then `--apply`.
  - Either way, the twice-daily `--check` closes the window.
- **Rollback, documented in the header and README.** `gh api -X DELETE -H "X-GitHub-Api-Version: 2026-03-10" repos/jikig-ai/soleur/actions/policies/<id>`. Deleting one policy only drops its event restriction: while any policy remains, the block stays lifted repo-wide. Only deleting all of them re-blocks `pull_request_target` (and stops the CLA checks, so **merges stop again**), so it is a deliberate act. (Corrected at review, PR #13446: the earlier text said a delete returns its scope to blocked.)

### Static guard — `scripts/lint-actions-event-policy.py` (Python, PyYAML)

- **Inputs.** `--canonical` (default `scripts/actions-event-policy-canonical.json`) and `--workflows-dir` (default `.github/workflows`). Both can be overridden for fixtures.
- **Enumeration (security deepen P0).** `os.scandir` over the workflows dir, never `glob` (which skips dotfiles: measured, `glob('*.yml')` misses `.evil.yml`). It keeps every entry whose name ends in `.yml`/`.yaml` case-insensitively, dotfiles included. A symlink, or a subdirectory that contains any YAML file, exits 2 (fail closed; none exist today).
- **Parsing (SpecFlow 10, security deepen P0).**
  - Parses each file with a `yaml.SafeLoader` subclass whose mapping constructor raises on a duplicate key at any depth. Plain `safe_load` silently keeps the last value: measured, `on: pull_request_target` followed by `on: push` yields `{True: 'push'}`.
  - A document carrying both a `"on"` string key and a `True` key exits 2. Measured: `"on": push` plus `on: pull_request_target` yields `{'on': 'push', True: 'pull_request_target'}`, and `doc.get("on", doc.get(True))` alone would see only `push`.
  - Otherwise `on` is the single present key of the two, normalized from str, list or dict to a set of event names. A missing `on` is the empty event set.
  - A file that fails to parse, is empty, or whose top level is not a mapping exits 2 (fail closed, a named message, never a traceback).
- **Canonical schema checks** (exit 1):
  - `repository` is present.
  - Each policy name is unique and non-empty.
  - `enforcement == "active"`.
  - `conditions.workflow_path.include` is a non-empty list of exact `.github/workflows/<name>.ya?ml` paths: no `*`, `?`, `[`, `~ALL` or `**`.
  - `exclude == []`.
  - `rules` is exactly one `{type: "restrict_action_events", parameters: {allowed_events: [...]}}`, and `allowed_events` contains `pull_request_target`.
  - No unknown keys. The allowed keys are exactly: top level `repository`, `policies`; policy `name`, `target`, `enforcement`, `conditions`, `rules`; `conditions.workflow_path` with `include`, `exclude`; rule `type`, `parameters`; `parameters.allowed_events`. `target` must equal `"actions"`.
  - A path appears in at most one policy.
- **Cross checks** (exit 1):
  - The set of files whose parsed events include `pull_request_target` **equals** the union of `include`. Both directions are checked, each with its own message.
  - Each included file exists.
  - For each included file, its full event set **equals** its policy's `allowed_events` (CTO R2).
- **Every failure names the remedy (CTO devex).** Each violation line ends with a fix block:
  - Edit `scripts/actions-event-policy-canonical.json` so that file has its own policy whose `allowed_events` equals its full trigger set, or remove the path when the file no longer declares `pull_request_target`.
  - Then an operator runs `--apply`, which is an operator-authorized live write.
  - See `infra/github/README.md#actions-event-policies`.
  - The equality-mismatch message prints both sets and their symmetric difference.
- **Anti-vacuity.**
  - Parsed workflow count must be ≥ 1 and equal the scandir-enumerated count.
  - The `pull_request_target` file count must be ≥ 1.
  - It prints `OK: <N> workflow file(s) parsed, <M> declare pull_request_target, <P> polic(ies) checked`.

### Wiring

- **`ci.yml` `guards-ruleset`:**
  - Step `actions-event-policy` runs `python3 -I scripts/lint-actions-event-policy.py`.
  - Step `actions-event-policy-selftest` runs `bash scripts/actions-event-policy.test.sh`.
  - Both have `if: ${{ !cancelled() }}`, and both go after the `marketplace-manifest-guard-probe` step.
  - One aggregate line: `member actions-event-policy '*' 'actions-event-policy,actions-event-policy-selftest' '<conclusions>' '<outcomes>' || failed=1`.
- **`scheduled-terraform-drift.yml` `drift-check`.** The new steps sit **directly before** "Ensure infra-drift label exists" (SpecFlow 12), after the token-drift and tunnel-zone steps.
  - `id: actions_event_policy_token`, `if: always() && matrix.directory == 'infra/github'`, `continue-on-error: true` (the probe below turns a failed mint into `unverifiable`). It uses `./.github/actions/mint-infra-app-token` with `doppler-token: ${{ secrets.DOPPLER_TOKEN_INFRA_APP }}`, `installation-id: "166065653"`, `permissions: '{"administration":"read"}'`, `repositories: soleur` (narrow shape, no `doppler-project`).
  - `id: actions_event_policy`, `if: always() && matrix.directory == 'infra/github'`.
    - `timeout-minutes: 3`, like the `tunnel_zone` step, so a hang becomes a step `failure` rather than a job-level cancel that leaves the outcome `cancelled` (observability deepen P1).
    - Step env: `POLICY_TOKEN: ${{ steps.actions_event_policy_token.outputs.token }}`.
    - It writes the token to a mode-0600 file under `$RUNNER_TEMP` (`umask 077`) and runs `env -i PATH="$PATH" HOME="$HOME" GH_TOKEN_FILE="$tf" bash "${GITHUB_WORKSPACE}/scripts/apply-actions-event-policy.sh" --check > "${RUNNER_TEMP}/actions-event-policy.txt"`, then deletes the file. SpecFlow 8: the job env holds the AWS, App and Doppler values, and the probe sees only these three. Security deepen P2: the token never sits on the `env` argv. The token is masked by the composite and expires in 1 h, so no revoke call is added (cut: one more write path for a read-only token).
    - It captures rc, prints the report, writes `verdict` to `$GITHUB_OUTPUT` from rc alone (0 `clean`, 1 `drift`, anything else `unverifiable`), and exits with rc. An empty token is `unverifiable`, so a failed mint is a failure, never a pass (CTO R7).
  - **Own issue (SpecFlow 4/5).** A new step "Create or update Actions event policy issue", `id: actions_event_policy_issue`, `if: always() && steps.actions_event_policy.outcome == 'failure'`, `continue-on-error: true`. It sits after "Ensure infra-drift label exists" and before "Enforce token-drift result", which stays last.
    - Title `infra: Actions event policy drift (jikig-ai/soleur)` under label `infra-drift`. The exact-title dedupe is copied from the existing filer's `gh issue list … select(.title == …)` shape, and the issue text never says "terraform apply". Ruled by the CTO in plan review (R11); DHH and simplicity dissent (they would fold it into the existing filer), recorded as taste.
    - Body: the verdict, the mint step's outcome (`steps.actions_event_policy_token.outcome`), the report file (or "report unavailable" when absent), and policy-specific next steps: `--check` locally; `--apply` if the canonical is right; revert the canonical PR if live is right; rollback by DELETE. Never `terraform apply`.
    - The terraform drift issue title and body stay untouched. The "Ensure infra-drift label exists" `if:` gains `|| steps.actions_event_policy.outcome == 'failure'`.
  - **Email (SpecFlow 6).** "Prepare email content" and "Email notification (drift/error)" gain the same fold. `ALERT_TYPE` and the subject are built from every cause present (DNS probe, terraform exit code, policy verdict), joined with ` + `, never a single-cause `elif`. The HTML-escaped report, the mint step's outcome and the policy-issue step's outcome are added to the body, so an unreachable issue channel is visible in the email (the workflow's existing "issue channel is unreachable" pattern).
  - **Sentry (CTO R12, plan review; tightened at deepen).** `&& (matrix.directory != 'infra/github' || steps.actions_event_policy.outcome == 'success')` is added to the `ok` branch of the status expression, so ANY non-success of the probe on this leg (drift, unverifiable, or a cancelled/skipped probe) is `error`, while the other two legs, where the step does not run, stay unaffected. The comment above the check-in that says findings are not folded into `error` is amended to name `dns_equality` and this probe as the deliberate exceptions. This is exactly the `dns_equality` model R7 names, and a drift here can mean a widened policy, which reopens the pwn-request surface. Known limitation, recorded in Observability: three legs share the `scheduled-terraform-drift` slug, so a sibling leg's `ok` can resolve this leg's `error`. The issue and email are the durable channels.

### Docs and records

- **Workflow headers.** `cla.yml`, `cla-evidence.yml` and `dev-ledger-reconcile.yml` each get one line under the `on:` block: `# pull_request_target is allowed by a repo Actions policy — canonical: scripts/actions-event-policy-canonical.json (#13445); a trigger change here must change it too.`
- **`infra/github/README.md`.** New `## Actions event policies (not Terraform-managed, #13445)` section covering:
  - what the policies are and their live ids
  - why not Terraform (provider gap, rejected restapi and local-exec alternatives)
  - the repo-wide-lift finding, which is why the static guard is the sole control
  - apply, `--check` and rollback commands
  - the revisit trigger: `integrations/github` ships an Actions-policy resource, or GitHub ships a deny-list rule type
- **ADR-032 dated addendum** (2026-12-03): the bounded exception, a script-managed GitHub setting where the provider has no resource; the alternatives table; the revisit trigger.
- **C4:** edge descriptions at `model.c4` L771 and L866, then regenerate `model.likec4.json`.
- **Learnings note:** `knowledge-base/project/learnings/integration-issues/2026-12-03-github-pull-request-target-default-block-is-lifted-repo-wide-by-any-policy.md`.
- **Follow-up issue** (filed at ship, NOT by this plan): `deferred-scope-out`, "Migrate off pull_request_target: dev-ledger-reconcile first, CLA pair after a design ADR". Revisit triggers: GitHub flips the default from evaluate to enforce with per-workflow scope; a new `pull_request_target` need arises; the CLA action supports `pull_request` + `workflow_run`; or the guard fires on an admin-bypassed merge.

## Implementation Phases

### Phase 0 — Precondition (outside this plan, already met)

- Live P1 (20687) and P2 (20709) exist, created by the parent session. This plan performs **no** POST, PUT, PATCH or DELETE.
- Before merge, `GH_TOKEN=$(gh auth token) bash scripts/apply-actions-event-policy.sh --check` against live must print `verdict=clean` (read-only).

### Phase 1 — Tests first (RED)

1. Write `scripts/actions-event-policy.test.sh` with the full mutation matrix (Guard Contract below) and the stubbed-`gh` rows. Both target files are absent, so it runs RED.
2. Register it in `scripts/test-all.sh` with one closed-shape `run_suite "scripts/actions-event-policy" bash scripts/actions-event-policy.test.sh` line, next to the `verify-marketplace-ruleset` registration.

### Phase 2 — Canonical, lint, script (GREEN)

1. Create `scripts/actions-event-policy-canonical.json` (above).
2. Create `scripts/lint-actions-event-policy.py`. First confirm `python3 -I -c 'import yaml'` succeeds on `ubuntu-24.04`; the sibling `tests/scripts` suites already import yaml on that runner without a pip step.
3. Create `scripts/apply-actions-event-policy.sh`. The update verb is `PUT` with the full canonical body (confirmed at deepen).
4. Run the suite GREEN. Run `python3 -I scripts/lint-actions-event-policy.py` on the live tree (OK, 3 files, 2 policies). Run the read-only live `--check` (`verdict=clean`).

### Phase 3 — CI wiring

1. `ci.yml` `guards-ruleset`: the two member steps plus the `member` line. Run `bash scripts/lint-umbrella-aggregate.sh` and `bash plugins/soleur/test/required-checks-canonical-parity.test.sh`; both stay green.
2. `scheduled-terraform-drift.yml`: the mint step, the probe step, the policy-issue step, and the fold-in (label, policy-issue, email-prepare and email `if:`s, the Sentry `ok` branch, and the email text).
3. `tests/scripts/test-infra-privileged-tier-census.sh`: G7f `4 → 5`, with a dated comment line naming `scheduled-terraform-drift.yml::drift-check` (infra/github leg, narrow shape, #13445). Update the "live tree has exactly four callers" prose.
4. Extend `plugins/soleur/test/terraform-drift-step-order.test.sh` with an arm that loads the `drift-check` job with PyYAML (not `grep -A`, which a reflowed multi-line `if:` defeats). It asserts:
   - (a) the `actions_event_policy` step sits directly before "Ensure infra-drift label exists", its `if:` contains `always()` and `matrix.directory == 'infra/github'`, and its `run:` starts the script under `env -i`;
   - (b) the full clause `steps.actions_event_policy.outcome == 'failure'` is in the label, policy-issue, email-prepare and email `if:`s, and `(matrix.directory != 'infra/github' || steps.actions_event_policy.outcome == 'success')` is in the Sentry `ok` branch, and the probe step has `timeout-minutes`;
   - (c) "Create or update Actions event policy issue" is added as a fifth name to the suite's existing reporters-before-"Enforce token-drift result" loop;
   - (d) each reporter `if:` is split on its top-level `||`, and the full clause must be one disjunct (row 9);
   - (e) the probe's `run:` block is extracted and executed against a fake script exiting 0/1/2/127 (row 13).
   Mutation-check each Guard 2 row 9, 10 and 13 variant RED.
5. Run `bash tests/scripts/test-infra-privileged-tier-census.sh`, `bash plugins/soleur/test/terraform-drift-step-order.test.sh`, `bash plugins/soleur/test/terraform-drift-sentry-leg.test.sh`, `bash tests/scripts/argv-bearer-sweep/04-s3-workflow.sh`, `bun test plugins/soleur/test/terraform-target-parity.test.ts` and `bash scripts/lint-workflows.sh` (actionlint).

### Phase 4 — Docs, ADR, C4, learnings

1. One-line comments in the three workflow files. Re-run the lint: comments don't change the triggers.
2. `infra/github/README.md` section. ADR-032 addendum via `soleur:architecture`.
3. `model.c4` L771/L866 description edits. Regenerate `model.likec4.json`. Run `bun test apps/web-platform/test/c4-code-syntax.test.ts apps/web-platform/test/c4-render.test.ts` and `bash plugins/soleur/test/c4-count-parity.test.sh`.
4. Learnings note covering the repo-wide lift, the PyYAML `on` → `True` trap (plus the silent last-duplicate-key and quoted-`"on"` coexistence bypasses, and `glob` skipping dotfiles), and why the guard is the sole control.

### Phase 5 — Ship-time follow-through (by `soleur:ship`, not this plan)

- File the `deferred-scope-out` follow-up issue (R3) with its revisit triggers and the `Post-MVP / Later` milestone.
- The PR body carries `Closes #13445`, and the decision-challenges table renders.

## Files to Create

- `scripts/actions-event-policy-canonical.json`
- `scripts/apply-actions-event-policy.sh`
- `scripts/lint-actions-event-policy.py`
- `scripts/actions-event-policy.test.sh`
- `knowledge-base/project/learnings/integration-issues/2026-12-03-github-pull-request-target-default-block-is-lifted-repo-wide-by-any-policy.md`

## Files to Edit

- `.github/workflows/ci.yml` (`guards-ruleset`: 2 steps plus 1 `member` line)
- `.github/workflows/scheduled-terraform-drift.yml` (`drift-check`: 2 steps plus the reporter fold-in)
- `.github/workflows/cla.yml`, `.github/workflows/cla-evidence.yml`, `.github/workflows/dev-ledger-reconcile.yml` (one comment line each)
- `tests/scripts/test-infra-privileged-tier-census.sh` (G7f 4→5, dated)
- `plugins/soleur/test/terraform-drift-step-order.test.sh` (fold-in arm)
- `scripts/test-all.sh` (one `run_suite` line)
- `infra/github/README.md` (new section)
- `knowledge-base/engineering/architecture/decisions/ADR-032-github-branch-protection-as-iac.md` (dated addendum)
- `knowledge-base/engineering/architecture/diagrams/model.c4` (L771, L866 descriptions) and the regenerated `model.likec4.json`
- `.github/CODEOWNERS`: rows for `/scripts/actions-event-policy-canonical.json`, `/scripts/apply-actions-event-policy.sh`, `/scripts/lint-actions-event-policy.py` and `/scripts/actions-event-policy.test.sh` (`@deruelle`), with a comment naming #13445. Same convention as the rundevoo set-equality probe rows. The three workflow files are already covered by the `/.github/workflows/` umbrella row.

## Open Code-Review Overlap

98 open `code-review` issues were checked against every planned path (2026-12-03). One match:

- #7942 (two `*.mutation.sh` batteries in `plugins/soleur/test/` run in no gate) names `scripts/test-all.sh`. **Acknowledge:** this plan only adds one `run_suite` line for a `*.test.sh` suite, which `lint-orphan-test-suites.sh` already covers. The new battery is named `*.test.sh`, so it does not grow #7942's unregistered `*.mutation.sh` class. Folding #7942's fix in would widen this incident fix into an unrelated runner change.

## Technical Considerations

- **Security (attack surface enumeration).** Every way a workflow can run with base-repo secrets on fork-controlled input via `pull_request_target`:
  - (1) The three canonical files. Their own headers forbid checking out PR code; that is unchanged.
  - (2) A new workflow file that adds the trigger. Blocked pre-merge by the required guard. Because `pull_request_target` runs the base-branch copy, it cannot run before reaching `main`.
  - (3) Adding the trigger to an existing workflow. Same guard, `pull_request_target`-set equality.
  - (4) An org- or enterprise-level policy. The `parent` drift class of the live check.
  - (5) A live policy widened in the settings page. The `mismatch` and `unmanaged` classes of the live check report it, but under the measured repo-wide lift it does not widen which workflows may start on `pull_request_target` (the static guard decides that); the live check protects availability and the audit record (corrected at review, PR #13446).
  - (6) An admin bypass of required checks. Residual (CTO R5 dissent). The live check does not see workflow-side drift, but the next PR's guard run on `main`'s tree reds every PR until it is fixed, so the bypass is loud, not silent.
  - (7) `workflow_run` or `issue_comment` chains. Out of the event-policy scope, unchanged.
- **No new store.** In transit, the runner talks to `api.github.com` over TLS through `gh` with certificate verification, the same connection class the job already uses.
- **Performance.** The guard parses about 100 YAML files in well under 5 s. The live check is 3 GETs per run.
- **NFR.** None materially affected. The availability of the merge pipeline is restored.

## Infrastructure (IaC)

### Terraform changes

None. `infra/github/versions.tf` pins `integrations/github ~> 6.10`, and the lock is 6.12.1. Neither that nor 6.13.0 has an Actions-policy resource (integrations/terraform-provider-github#3725 closed unmerged 2026-11-25), so `infra/github/*.tf` is unchanged.

Rejected alternative: a generic REST provider (`Mastercard/restapi`) in `infra/github`.

- It puts third-party code in the process that holds the soleur-infra App key, which has `administration:write` on the required-check rulesets.
- It has no App auth, so a minted token would travel as a TF variable into state and plan output, and the drift leg posts plan output to a public issue.
- It weakens `-lockfile=readonly`.
- Hand-written HCL around raw JSON is less reviewable than one canonical file.

### Apply path

- **Who applies.** A session holding repo admin runs `scripts/apply-actions-event-policy.sh --apply`. It is idempotent: it creates or updates by name and verifies itself afterwards.
- **No automation writes.** There is no apply-on-merge and no `workflow_dispatch` writer, because a CI writer would need a standing `administration:write` token on `soleur` (CTO R2). For this incident the parent session has already applied before merge.
- **Blast radius (repo-scoped).**
  - Too broad: no new `pull_request_target` exposure under the measured repo-wide lift (the static guard is the control); it is reported as drift (corrected at review, PR #13446).
  - Too narrow (an event dropped from a covered path) blocks that event for that workflow: the CLA checks stop and merges stop, or dev-ledger-reconcile silently stops. Deleting ALL policies re-blocks `pull_request_target` and merges stop.
  - Rollback is `DELETE …/policies/{id}`. Deleting one policy only drops its event restriction while any other remains; only deleting all of them re-blocks `pull_request_target`.
- **Downtime:** none.

### Host fan-out

Not applicable: no `terraform_data` SSH provisioners.

### Distinctness / drift safeguards

- **Every PR and merge-queue run:** the required static guard (workflow ⇄ canonical equality).
- **Twice daily:** the live `--check` (canonical ⇄ live, including parent and unmanaged policies), folded into the infra-drift issue, email and Sentry heartbeat.
- **Every test run:** the offline stub suite pins the create, update and no-op paths and the API-version header.

### Vendor-tier reality check

No documented plan or tier limit for repository Actions policies was found, so this is unverified, not "unlimited". The live POSTs for P1 and P2 succeeded on this public org repo, so write entitlement is proven on the current plan. A future 403 or 404 that names feature availability is a hard stop: `verdict=unverifiable`, which files the issue and sends the email.

## Architecture Decision (ADR/C4)

### ADR

Amend **ADR-032** (GitHub branch protection as IaC) with a SHORT dated addendum, *2026-12-03: Actions event policies are script-managed*, via `soleur:architecture`. It gives the decision in a few lines and links `infra/github/README.md#actions-event-policies` as the single detailed source (plan review: DHH and simplicity flagged triple-writing). The pointed-to content:

- **Decision:** a GitHub repo setting the Terraform provider cannot manage lives as canonical JSON, an idempotent script and a scheduled live `--check`, plus a required static guard.
- **Alternatives:** restapi provider, `terraform_data`/local-exec, auto-apply on merge, catch-all policy, all rejected with reasons.
- **Revisit:** a provider resource, or a deny-list rule type.
- **Finding:** any policy lifts the default repo-wide.

This is not a new ordinal, so there is no ADR-ordinal collision risk.

### C4 views

All three model files were read in full (`model.c4` 1181 lines, `views.c4` 153, `spec.c4` 54). Enumeration:

- **External human actors:** `contributor` (L139–142) is modelled. It is the PR author whose `pull_request_target` runs this concerns. No new actor.
- **External systems:** `github` (L459–462, `#external`, covers GitHub Actions) is modelled. No new vendor.
- **Containers and data stores:** none added. The CLA evidence R2 store is described in `cloudflare` prose (L492) and is unchanged.
- **Access relationships:** a drift check reading its own repo's policies is GitHub→GitHub. LikeC4 rejects self-relations, so per the #8359/ADR-232 convention it goes in edge prose.
- **Descriptions falsified by this change:**
  - L866 `github -> doppler`: the closed list of App-token consumers ("two unattended… a third, weakness-miner") gains the drift job's infra/github leg as a narrow-source consumer.
  - L771 `github -> soleurMarketplace`: the parenthetical list of default-source callers gains the same.
- **Cardinalities:** no workflow file is added. `c4-count-parity.test.sh` must stay green and is run as evidence.
- After the edits: regenerate `model.likec4.json` and run the C4 syntax, render and count-parity tests. `views.c4` and `spec.c4` are unchanged.

### Sequencing

Not applicable: the decision is true at merge, because P1 and P2 are already live.

## Observability

```yaml
liveness_signal:
  what: the infra/github leg of scheduled-terraform-drift.yml runs `apply-actions-event-policy.sh --check` each fire; Sentry monitor `scheduled-terraform-drift` check-in is `error` when the probe fails (drift or unverifiable), exactly like dns_equality
  cadence: twice daily (06:00/18:00 UTC, Inngest-dispatched workflow_dispatch)
  alert_target: infra-drift GitHub issue "infra: Actions event policy drift (jikig-ai/soleur)" + ops email (notify-ops-email) on drift or unverifiable; Sentry monitor error on either (shared slug across three legs, so a sibling leg's ok can auto-resolve it — the issue and email are the durable channels)
  configured_in: .github/workflows/scheduled-terraform-drift.yml (drift-check job, steps actions_event_policy_token / actions_event_policy / "Create or update Actions event policy issue", email + Sentry expressions)

error_reporting:
  destination: infra-drift labelled issue "infra: Actions event policy drift (jikig-ai/soleur)" (gh issue create/comment, own title dedupe) and the ops email; Sentry monitor status error on any probe failure
  fail_loud: the probe step exits 1 (drift) or 2 (unverifiable) and prints `verdict=drift` / `verdict=unverifiable` plus one `actions-event-policy: <class> <name>: <detail>` line per finding; the static guard prints a named violation and exits 1 in the required guards-ruleset context

failure_modes:
  - mode: a live policy is edited, deleted, duplicated, or an unmanaged/parent-org policy appears
    detection: apply-actions-event-policy.sh --check classes mismatch/missing/duplicate-name/unmanaged/parent on the twice-daily infra/github leg
    alert_route: Actions event policy infra-drift issue + ops email + Sentry monitor error
  - mode: token mint fails or the App installation lacks administration read, or the API returns 403/404/non-JSON or a truncated list
    detection: probe exits 2 with verdict=unverifiable (empty GH_TOKEN is checked before any call; an EXIT trap with a completion flag maps any internal error, including a set -u abort, to 2)
    alert_route: Actions event policy infra-drift issue + ops email + Sentry monitor error
  - mode: a workflow gains or loses pull_request_target, or its trigger set diverges from its policy's allowed_events
    detection: lint-actions-event-policy.py in the required guards-ruleset context on every pull_request and merge_group
    alert_route: red required check blocks the merge; workflow run log (layer 6) of ci.yml guards-ruleset prints the named violation and its remedy block
  - mode: the pull_request_target workflows stop starting again (policy deleted / GitHub semantics change)
    detection: live --check reports missing; independently, required cla-check/cla-evidence contexts go missing on every PR
    alert_route: Actions event policy infra-drift issue + ops email + Sentry monitor error (layer 5); the startup_failure annotation in the workflow run log (layer 6); blocked PRs
  - mode: the probe hangs or is cancelled
    detection: probe step timeout-minutes 3 turns a hang into a step failure; the Sentry ok branch requires outcome == 'success' on the infra/github leg, so a cancelled or skipped probe is error too
    alert_route: Sentry monitor error (layer 5) + workflow run log (layer 6); issue + email on a timeout failure
  - mode: the policy-issue step fails (continue-on-error)
    detection: its outcome (id actions_event_policy_issue) is printed in the ops email body
    alert_route: ops email + Sentry monitor error (layer 5) + workflow run log (layer 6)
  - mode: the ops email step fails
    detection: the email step fails the run
    alert_route: the policy infra-drift issue + Sentry monitor error (layer 5) + red run in the workflow run log (layer 6)

logs:
  where: GitHub Actions run logs of scheduled-terraform-drift.yml (drift-check, infra/github leg) and ci.yml (guards-ruleset); the probe report is appended to the infra-drift issue body
  retention: Actions logs 90 days (repo default); the issue body is permanent

discoverability_test:
  command: python3 scripts/lint-actions-event-policy.py
  expected_output: "OK:"
```

The discoverability probe is the offline guard on purpose. It needs no credentials and runs well inside preflight Check 10's 15 s cap. Declaring `credentials_required` would also move the `BASELINE_DECLARED_PROBES` ratchet in `plugins/soleur/test/preflight-discoverability-test.test.ts` (currently 104), and that ratchet is not edited here. The live side is read with `GH_TOKEN=$(gh auth token) bash scripts/apply-actions-event-policy.sh --check` (prints `verdict=clean`), which needs repo Administration read.

## Encryption Posture

```yaml
at_rest: []   # no new persistent store; the canonical is a committed public file, the probe report goes to the existing infra-drift issue
in_transit:
  - connection: GitHub Actions runner (drift-check infra/github leg) -> api.github.com (REST /repos/jikig-ai/soleur/actions/policies)
    enforced_at: scripts/apply-actions-event-policy.sh (gh api; https only, gh default)
    tls: HTTPS, TLS 1.2+
    cert_verification: on
    does_not_defend: a leaked administration:read token being replayed within its 1h lifetime (read-only on soleur; scoped by the composite's grant check)
    disclosed_as: not-publicly-claimed
```

## User-Brand Impact

- **If this lands broken, the user experiences:** contributors' PRs on jikig-ai/soleur cannot merge, because the required `cla-check`/`cla-evidence` contexts never start (startup_failure), or a guard false-positive reds the required `guards-ruleset` on every PR.
- **If this leaks, the user's workflow is exposed via:** an over-broad policy, or an un-guarded new `pull_request_target` workflow, would let fork-PR-triggered runs execute with base-repo secrets (the R2 CLA-evidence credentials and contributor signature records). Exploiting it needs a malicious workflow reaching `main` past the required guard.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** the harm is to the contribution pipeline as a whole, a merge freeze for everyone. The secret-exposure path needs a second, independent failure (a malicious `pull_request_target` workflow merged past a required check), so no single user's data is exposed by this change alone. That makes it not `single-user incident`.

## Task Design

Not applicable: no new autonomous-task surface. The live check is a new **step** in the existing `scheduled-terraform-drift.yml` `drift-check` job, with no new workflow file, Inngest function, cron or daemon. Its issue dedupe reuses the existing exact-title shape (`gh issue list --label infra-drift` with `select(.title == …)`) under its own title, `infra: Actions event policy drift (jikig-ai/soleur)` (R11).

## Guard Contract

### Guard 1 — Workflow ⇄ canonical static guard (`scripts/lint-actions-event-policy.py`, required via `guards-ruleset`)

**Property.** The set of top-level workflow files whose parsed `on:` events include `pull_request_target` equals the union of the canonical's exact `workflow_path.include` paths. Each such file's full event set equals its policy's `allowed_events`. Every policy is `active`, has exactly one `restrict_action_events` rule, a non-empty exact-path include and an empty exclude.

**Assembly.** Two producers meet at one chokepoint:

- (a) every `*.yml`/`*.yaml` directly under `.github/workflows/`. GitHub reads only that directory, so it is the complete workflow population. Enumerated by `os.scandir` (dotfiles and any extension case included), not a list and not `glob`, and parsed with a duplicate-key-rejecting PyYAML loader (`on` or `True` key; str, list or dict forms).
- (b) every element of `policies[].conditions.workflow_path.include` and `policies[].rules[].parameters.allowed_events` in `scripts/actions-event-policy-canonical.json`.

The guard is the only reader of both. The live side is Guard 2's assembly.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `.github/workflows/new.yml` with `on: { pull_request_target: {} }` not in the canonical | RED (uncovered) |
| 2 | Empty workflows dir, or an enumeration that yields 0 files (guard's own dispatch: "0 parsed") | RED (anti-vacuity) |
| 3 | A compliant canonical-covered file plus a SECOND new uncovered `pull_request_target` file, listed after it | RED (names the second file) |
| 4 | Remove `cla-evidence.yml` from P1's include (file still declares the trigger) | RED (uncovered) |
| 5 | Canonical includes `.github/workflows/ci.yml` (declares no `pull_request_target`) | RED (covers non-declarer) |
| 6 | Add `merge_group:` to `cla.yml`'s `on:` | RED (event set ≠ allowed_events) |
| 7 | Add `workflow_dispatch` to P1 `allowed_events` | RED (allows unused event) |
| 8 | P1 include `["~ALL"]` / `[".github/workflows/*.yml"]` / `[]` / key `workflow_path` removed | RED (each, 4 rows) |
| 9 | P1 `exclude: [".github/workflows/x.yml"]` | RED |
| 10 | P1 `enforcement: "evaluate"` / `"disabled"` | RED (2 rows) |
| 11 | Same path in P1 and P2 includes | RED (duplicate coverage) |
| 12 | Duplicate policy name | RED |
| 13 | Second rule appended to P1 `rules` / rule type changed | RED (2 rows) |
| 14 | Workflow file with invalid YAML | RED exit 2 (fail closed) |
| 15 | `on: pull_request_target` (string form) uncovered; `on: [push, pull_request_target]` (list form) uncovered; uncovered `.yaml` extension | RED (3 rows: the parser sees every form) |
| 16 | Include path for a file that does not exist | RED |
| 17 | An empty workflow file, and a workflow whose top level is a YAML list | RED exit 2 with a named message, no traceback (2 rows) |
| 18 | A workflow with no `on:` key at all (must-PASS when uncovered) | GREEN (empty event set) |
| 19 | Uncovered `"on": pull_request_target` (quoted key) | RED (uncovered) |
| 20 | `"on": push` plus `on: pull_request_target` in one file; and `on: pull_request_target` followed by a second `on: push` | RED exit 2 (2 rows; security deepen P0) |
| 21 | Uncovered `.evil.yml` (dotfile); uncovered `x.YML`; a symlink in the dir; a subdirectory holding a `.yml` | RED (2 rows uncovered, 2 rows exit 2) |
| 22 | Canonical: unknown key; `repository` missing; empty policy name; `allowed_events` without `pull_request_target`; `target` not `"actions"` | RED (5 rows) |

**Harness rows:**

| # | Suite edit / must-PASS input | Expected |
|---|---|---|
| H1 | Must-PASS, not the canonical: include and `allowed_events` arrays reordered, and an extra unrelated non-`pull_request_target` workflow added | GREEN |
| H2 | Must-PASS, not the canonical: a workflow that mentions `pull_request_target` only in a comment and in a `run:` string | GREEN (no grep false positive) |
| H3 | Must-PASS: the live tree with the committed canonical | GREEN |
| H5 | Suite edit: delete all rows (0 executed) | suite FAILS (row-count floor equals the declared N; exit non-zero on 0 passed) |
| H6 | Must-PASS message check: every RED row asserts its own distinct message substring and the `infra/github/README.md#actions-event-policies` remedy pointer, not just the exit code | rows 4 and 5 are told apart; a guard that rejects everything fails H1–H3 |

**Anchor.** The guard compares two committed files. One PR can edit a workflow and the canonical together. That is intended (a reviewed policy change), and that PR's diff shows both. The integrity anchor outside the commit is the **live policy set**: Guard 2 compares the canonical against GitHub's state, which only an Administration-write holder can change. A PR that widens the canonical without a live write therefore goes `drift` within 12 h, and a live write without a canonical edit does the same.

### Guard 2 — Canonical ⇄ live drift check (`scripts/apply-actions-event-policy.sh --check`, twice daily on the infra/github leg)

**Property.** The repository's live Actions policy set (with parents) equals the canonical by name and by normalized value, with no extra, parent-sourced or duplicate policy. Any inability to establish this is a failure, never a pass.

**Assembly.** The single chokepoint is the `GET /repos/jikig-ai/soleur/actions/policies?has_parents=true&per_page=100` list, checked for completeness by `total_count == len(policies)`, plus one detail GET per listed id. The canonical side is Guard 1's file (b). Reporters: the `actions_event_policy` step's outcome feeds the label step, the policy-issue step, the email-prepare and email steps, and the Sentry status (any non-success on the infra/github leg, R12) in `drift-check`.

**Mutation matrix:**

| # | Mutation (stub fixture or workflow edit) | Expected |
|---|---|---|
| 1 | Live P2 absent | exit 1 `missing` |
| 2 | Stub returns 403 / non-JSON / `total_count: 3` with 2 items / empty `GH_TOKEN` / `jq` failing mid-run (own dispatch: cannot read means not clean, and an internal error is never exit 1) | exit 2 `unverifiable` (5 rows) |
| 3 | Live has P1, P2 and a SECOND, unmanaged `allow-everything` policy listed after the compliant ones | exit 1 `unmanaged` |
| 4 | Live P1 has `allowed_events` plus `pull_request` | exit 1 `mismatch` |
| 5 | Live LIST has an org policy (`source_type: Organization`) whose detail GET returns 404 in the stub | exit 1 `parent`, no detail GET issued for it |
| 5b | Live P1 gains an extra `conditions` key, or an extra rule parameter, or `exclude` absent (must equal `[]`), or a duplicated `allowed_events` entry | exit 1 `mismatch` for the first two and the last; `clean` for absent-exclude (3 RED + 1 PASS rows) |
| 6 | Two live policies named `allow-pull_request_target-cla` | exit 1 `duplicate-name` |
| 7 | `--check` run: the stub's calls.log contains any non-GET | suite FAILS (read-only property) |
| 8 | Any stub call missing `-H X-GitHub-Api-Version: 2026-03-10` | stub prints `STUB-UNEXPECTED` → suite FAILS |
| 9 | Workflow edit: drop the full `steps.actions_event_policy.outcome == 'failure'` clause from the label `if:`, the policy-issue `if:`, the email-prepare `if:` or the email `if:`; or drop the `outcome == 'success'` term from the Sentry `ok` branch; or turn the joining `||` into `&&` in any reporter `if:` | step-order/fold-in arm RED (6 rows). The arm splits each `if:` on its top-level `||` and asserts the full clause is one disjunct, so a substring that survives an `&&` rewrite does not pass (test-design deepen P1) |
| 10 | Workflow edit: probe step `if:` loses `always()`, or the probe is moved after "Ensure infra-drift label exists" (REORDER row), or the probe drops `env -i`, or drops `timeout-minutes` | step-order arm RED (4 rows) |
| 11 | Stub contract: the script drops `has_parents=true` or `per_page=100`, or sends `--input`/`-f`/`-F`/`--field`/`--raw-field` without `-X GET` during `--check` (a hidden POST) | the strict stub refuses unmodeled argv (exit 64 + `refusals.log`, asserted empty) → suite FAILS (3 rows) |
| 12 | `--apply` destructive paths: mismatch → exactly one `PUT` on the Repository-sourced id with the full canonical body; duplicate-name → zero writes, exit 1; unmanaged and parent present → zero DELETEs, exit 1; the P2 POST returns 500 → exit 2 and no later write | as stated (4 rows) |
| 13 | Probe `run:` block, extracted from the workflow and run against a fake script exiting 0 / 1 / 2 / 127 | step rc mirrors the script; `$GITHUB_OUTPUT` gets `verdict=clean` / `drift` / `unverifiable` / `unverifiable` (4 rows; a block rewritten to end `exit 0` goes RED) — test-design deepen P0 |

**Harness rows:**

| # | Suite edit / must-PASS input | Expected |
|---|---|---|
| H1 | Must-PASS, not the canonical byte-form: live returns the policies in reverse order with reordered arrays, `exclude: null`, and extra `id`/`node_id`/`_links`/timestamps/`source`/`source_type` | exit 0 `clean` |
| H2 | `--apply` against "P2 missing": exactly one POST whose `--input` body equals the canonical P2 body (compared after `jq -S`), then a re-check. The stub is stateful: a recorded POST makes the next LIST include P2 | exit 0 |
| H3 | `--apply` against clean: zero writes (idempotent); `--check` against missing prints `would POST allow-pull_request_target-dev-ledger-reconcile` and makes zero writes | calls.log has no POST/PUT/PATCH/DELETE |
| H4 | Flags: no argument, `--check --apply`, `--bogus` | exit 64, zero `gh` calls (3 rows) |
| H5 | Suite edit: 0 rows executed | suite FAILS (row-count floor) |
| H6 | Fault injection: a sandbox COPY of the script with one unset-variable reference injected after the LIST call (no test-only hook ships in the production script) | exit 2 `verdict=unverifiable`, never exit 1 |

**Anchor.** The live set is changed only by an Administration-write holder outside any commit. The canonical changes only through a reviewed PR that Guard 1 also checks. Neither side can move alone without one of the two guards going red.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Every `pull_request_target` workflow in this repo has failed at startup since 2026-12-03 ~07:54Z." [issue #13445] | Phase 0 precondition (live P1/P2, parent session) + canonical + Phase 2 live `--check` = `verdict=clean` | mapped |
| 2 | "**Next step:** an org admin checks Settings → Actions → General at the org level … If nothing changed, open a GitHub Support ticket that cites run 47079195740." [issue #13445] | — | descoped — justification: the root cause is established (GitHub's 2026-12-02 default block) and fixed at repo level by the Actions-policy API; no org-admin check or Support ticket is needed |
| 3 | "Unblock via two repo-level `restrict_action_events` policies scoped by `workflow_path`" [brief, CTO R1] | canonical JSON (P1, P2) | mapped |
| 4 | "Codify as idempotent script + canonical JSON (scripts/actions-event-policy-canonical.json; scripts/apply-actions-event-policy.sh with create/update-by-name and `--check` drift mode, pinned API version, rollback documented as DELETE)" [brief, CTO R2] | Files to Create 1–2; README rollback | mapped |
| 5 | "offline stubbed-gh test" [brief, CTO R2] | `scripts/actions-event-policy.test.sh` + `test-all.sh` registration | mapped |
| 6 | "a static CI guard … wired as an explicit step in .github/workflows/ci.yml's guards job" [brief, CTO R2] | `lint-actions-event-policy.py` + `guards-ruleset` member (the `guards` job does not exist, see Reconciliation) | mapped |
| 7 | "a daily live `--check` in the infra/github leg of .github/workflows/scheduled-terraform-drift.yml using a token minted via .github/actions/mint-infra-app-token with administration:read only" [brief, CTO R2] | drift-check mint + probe steps (twice daily, see Reconciliation) + census bump | mapped |
| 8 | "no terraform_data/local-exec; no auto-apply on merge" [brief, CTO R2] | Infrastructure (IaC) § apply path | mapped |
| 9 | "infra/github/README.md section (why not Terraform, revisit when provider ships a resource), one-line comments in the three workflow files pointing at the canonical, a learnings note" [brief, CTO R2] | Files to Edit (README, 3 workflows), learnings file | mapped |
| 10 | "File one `deferred-scope-out` follow-up issue to migrate off pull_request_target (dev-ledger-reconcile first; CLA pair after a design ADR), with revisit triggers." [brief, CTO R3] | Phase 5 (ship files it; this plan makes no GitHub write) | mapped |
| 11 | "Plan the guard as load-bearing (fail on any workflow declaring pull_request_target that the canonical doesn't cover) and record this in the learnings note and the infra/github README." [coordinator update] | Guard 1 rows 1/3/15; required member; README + learnings + ADR addendum | mapped |
| 12 | "The canonical JSON must be byte-equivalent to these (compare on name/enforcement/conditions/rules; ignore id/node_id/timestamps/_links/source fields)." [coordinator update] | canonical + Guard 2 normalization + Phase 2.4 live check | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `scripts/actions-event-policy-canonical.json` | asks 3, 4, 12 | asked |
| `scripts/apply-actions-event-policy.sh` | ask 4 | asked |
| `scripts/lint-actions-event-policy.py` | asks 6, 11 | asked |
| `scripts/actions-event-policy.test.sh` | ask 5 | asked |
| `scripts/test-all.sh` registration | — | inferred — justification: `scripts/lint-orphan-test-suites.sh` reds an unregistered `scripts/*.test.sh`, and without it the "offline stubbed-gh test" (ask 5) never runs |
| `.github/workflows/ci.yml` member | ask 6 | asked |
| `.github/workflows/scheduled-terraform-drift.yml` steps + fold-in | ask 7 | asked (the fold-in is the enforcement contract: learning 2026-11-20, a probe failure not reaching the reporters reports `ok`) |
| `tests/scripts/test-infra-privileged-tier-census.sh` G7f 4→5 | — | inferred — justification: census G7f fails CI with a 5th mint caller; ask 7 requires that caller (CTO R7) |
| `plugins/soleur/test/terraform-drift-step-order.test.sh` arm | — | inferred — justification: pins the reporter fold-in and the probe ordering (Guard 2 rows 9–10), otherwise the fold-in rots silently |
| 3 workflow comment lines | ask 9 | asked |
| `infra/github/README.md` section | asks 9, 11 | asked |
| learnings note | asks 9, 11 | asked |
| ADR-032 addendum | — | inferred — justification: plan Phase 2.10 (`wg-architecture-decision-is-a-plan-deliverable`); the change is a bounded exception to ADR-032 |
| `model.c4` L771/L866 + `model.likec4.json` | — | inferred — justification: plan Phase 2.10 C4 completeness mandate; the new mint caller falsifies two closed caller lists |
| follow-up issue (Phase 5) | ask 10 | asked |
| `.github/CODEOWNERS` rows | — | inferred — justification: ask 11 makes the guard "load-bearing", and its only bypass is a same-diff canonical edit (advisor, Phase 4.5), so the owner must be a requested reviewer on any change to the guard's inputs |

### Split Assessment

- Subsystems touched: 6 — `scripts`, `.github`, `tests`, `knowledge-base`, `infra`, `plugins/soleur`
- Planned files: 19 | Estimated changed lines: ~760 (test ~300, lint ~150, script ~150, drift workflow ~60, census ~5, step-order arm ~40, docs ~120)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. The root-count threshold trips only because every artifact of one control (canonical, guard, CI wiring, drift wiring, census, ADR/C4/docs) lives in a different conventional directory. Splitting would land a guard without its required wiring, or a canonical without its drift check, which is exactly the half-control state this plan exists to prevent. The other two thresholds are not met.

## Acceptance Criteria

<!-- founder-stated check: see plan-founder-check.md -->

**Pre-merge:**

- [ ] AC1: `bash scripts/actions-event-policy.test.sh` exits 0 and reports every Guard 1 row (1–22, H1–H3, H5, H6) and every Guard 2 row 1–8, 11, 12 plus H1–H6 executed. The suite declares its own row total and fails on a mismatch or on `0 passed`. Guard 2 rows 9, 10 and 13 live in `terraform-drift-step-order.test.sh` (AC8), which declares its own count.
- [ ] AC2: `python3 -I scripts/lint-actions-event-policy.py` on the branch tree prints `OK: <N> workflow file(s) parsed, 3 declare pull_request_target, 2 polic(ies) checked` and exits 0.
- [ ] AC3 (precondition check, not a code property): `GH_TOKEN=$(gh auth token) bash scripts/apply-actions-event-policy.sh --check` against live jikig-ai/soleur prints `verdict=clean` and exits 0. It is read-only and shows the committed canonical matches live ids 20687/20709 at merge time. A live edit by any admin can flip it with no diff change, so the script's behaviour itself is proven only by the stubbed rows in AC1 (cq-ac-must-not-depend-on-concurrent-sessions).
- [ ] AC4: `bash scripts/apply-actions-event-policy.sh` with no argument exits 64 and issues no `gh` call.
- [ ] AC5: `ci.yml` `guards-ruleset` contains steps `actions-event-policy` and `actions-event-policy-selftest`, each with `if: ${{ !cancelled() }}`, and the aggregate has exactly one `member actions-event-policy '*' …` line naming both ids. `bash scripts/lint-umbrella-aggregate.sh` and `bash plugins/soleur/test/required-checks-canonical-parity.test.sh` exit 0.
- [ ] AC6: `scheduled-terraform-drift.yml` has the narrow-shape mint step (`permissions: '{"administration":"read"}'`, `repositories: soleur`, `secrets.DOPPLER_TOKEN_INFRA_APP`, no `doppler-project`) and the probe step, both `if: always() && matrix.directory == 'infra/github'`. The full clause `steps.actions_event_policy.outcome == 'failure'` appears in the label, policy-issue, email-prepare and email `if:`s. `(matrix.directory != 'infra/github' || steps.actions_event_policy.outcome == 'success')` is in the `ok` branch of the Sentry `status`. The probe runs under `env -i` with `GH_TOKEN_FILE` (no token on any argv), has `timeout-minutes: 3`, and sits directly before "Ensure infra-drift label exists". The terraform "Create or update drift issue" step is unchanged.
- [ ] AC7: `bash tests/scripts/test-infra-privileged-tier-census.sh` exits 0 with G7f reporting 5 callers, and the dated comment names #13445.
- [ ] AC8: `bash plugins/soleur/test/terraform-drift-step-order.test.sh`, `bash plugins/soleur/test/terraform-drift-sentry-leg.test.sh`, `bash tests/scripts/argv-bearer-sweep/04-s3-workflow.sh`, `bun test plugins/soleur/test/terraform-target-parity.test.ts` and `bash scripts/lint-workflows.sh` all exit 0. The new step-order arm was mutation-verified RED for each Guard 2 row 9, 10 and 13 variant (a dropped full clause per reporter, a dropped `always()`, the probe moved after the label step, a dropped `env -i`).
- [ ] AC9: `scripts/test-all.sh` carries the `run_suite "scripts/actions-event-policy" bash scripts/actions-event-policy.test.sh` line, and `bash scripts/lint-orphan-test-suites.sh` exits 0.
- [ ] AC10: `cla.yml`, `cla-evidence.yml` and `dev-ledger-reconcile.yml` each carry the one-line canonical pointer. `git diff origin/main -- <file>` shows only that added comment line in each, so no trigger change.
- [ ] AC11: `infra/github/README.md` has the `## Actions event policies` section with the live ids, why not Terraform, the repo-wide-lift finding, the apply, check and rollback commands, and the revisit trigger. ADR-032 has the dated 2026-12-03 addendum. `bash scripts/check-adr-ordinals.sh` exits 0.
- [ ] AC12: the `model.c4` L771/L866 descriptions name the new narrow-source consumer, `model.likec4.json` is regenerated, and `bun test apps/web-platform/test/c4-code-syntax.test.ts apps/web-platform/test/c4-render.test.ts` plus `bash plugins/soleur/test/c4-count-parity.test.sh` exit 0.
- [ ] AC13: the learnings note exists and records the repo-wide-lift measurement (runs 47081720184 vs 20687 creation time), the PyYAML `on`→`True` trap, and "the static guard is the sole control".
- [ ] AC13b: `.github/CODEOWNERS` has `@deruelle` rows for the four `scripts/actions-event-policy*` / `*-actions-event-policy*` files. `grep -cE '^/scripts/.*actions-event-policy' .github/CODEOWNERS` returns 4, so a `#13445` comment line naming the files cannot inflate the count.
- [ ] AC14: the PR body has `Closes #13445`, and no step in this PR performs a POST, PUT, PATCH or DELETE against `/actions/policies` (grep of workflow diffs: the only workflow call is `--check`).

**Post-merge** (verified by `soleur:postmerge`, read-only):

- [ ] AC15: the next `scheduled-terraform-drift.yml` run's infra/github leg shows the `actions_event_policy` step `success` with `verdict=clean` and the mint step granted `administration: read`. If the grant check fails, fix the installation grant: the composite fails loudly, which by design files the infra-drift issue.
- [ ] AC16: on `main` after merge, the required `guards-ruleset` context is green on the next PR, and `cla-check`/`cla-evidence` start on `pull_request_target`.

## Test Scenarios

- **Guard 1 (unit, fixtures):** given a fixture tree with an uncovered `pull_request_target` workflow, when the lint runs, then it exits 1 and names the file. Every Guard 1 row counted in AC1 runs as a table row in `actions-event-policy.test.sh`.
- **Property (unit):** for any set of trigger forms (str, list, dict, `.yml`/`.yaml`, comment-only mention), the guard's `pull_request_target` detection equals the PyYAML-parsed key set. Never a text match.
- **Guard 2 (unit, stubbed `gh`; no network, no server):**
  - Given stub fixtures for clean, missing, mismatch, unmanaged, parent, duplicate, 403, non-JSON and truncated responses, when `--check` runs, then exit codes and verdicts match the matrix, and the calls log holds only GETs carrying the pinned API-version header.
  - Given "P2 missing", when `--apply` runs, then exactly one POST with the canonical body and a clean re-check.
  - Given clean, when `--apply` runs, then zero writes.
- **Workflow wiring (unit, static):** the step-order arm asserts ordering and the reporter fold-in (rows 9–10). The probe `run:` block is executed against a fake script (row 13).
- **Regression for #13445 (live, read-only, pre-merge):** `--check` → `verdict=clean`. On PR #13446, `cla-check` and `cla-evidence` start and succeed on `pull_request_target`, already observed by the parent session.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled seven technical forks (R1–R7 in `decision-challenges.md`): the policy design, the codification, the follow-up, keeping P2 after the repo-wide-lift evidence, no catch-all policy with the static guard as primary control, guard placement in the required `guards-ruleset`, and the live-check shape with the census bump. terraform-architect confirmed no Terraform path and rejected the restapi provider. Legal was considered and is not materially affected: the change restores the existing CLA enforcement unchanged and alters no legal document, evidence content or retention. Product, Marketing, Sales, Finance, Operations and Support have no implications (CI/infra-only, no user-facing surface).

## Dependencies & Risks

- **Precondition:** live P1 and P2 (met). Without them this PR's own required CLA checks cannot run.
- **GitHub semantics drift:** the default "runs in evaluate mode". If GitHub later scopes the lift per workflow, P2 already covers dev-ledger-reconcile (R4). If GitHub changes the API shape, `--check` goes `unverifiable` loudly.
- **Unverified at plan time:**
  - the update verb is now CONFIRMED as `PUT` (deepen, REST reference); full-replace vs merge stays undocumented, which the full-body PUT and the re-check make moot;
  - `administration:read` sufficiency and the installation grant (the composite's grant check fails the first run loudly, AC15);
  - PyYAML under `python3 -I` on the runner, confirmed in Phase 2.2.
- **Admin bypass** of the required guard is residual (CTO R5 dissent).
- **The guard runs from the PR's own tree (security deepen P1).** One diff can edit the canonical, `lint-actions-event-policy.py`, its test suite, or the `ci.yml` step. All four are in the same-diff residual below, the CODEOWNERS rows and the ADR-032 addendum. Guard 2 **detects** a canonical entry that is not live (`missing`, within 12 h) but does not **prevent** it: under the measured repo-wide lift the new workflow can already run by then.
- **Covered files are not content-checked (security deepen P2).** A later edit to `cla.yml` (for example checking out and running the PR head) passes Guard 1, because Guard 1 checks triggers, not steps. Recorded as a residual; a content guard is a separate control.
- **`workflow_run` (security deepen, advisory).** It runs in a similar privileged base-branch context, and `deploy-docs.yml`, `apply-delivery-gap-follower.yml`, `web-platform-release.yml` and `post-merge-monitor.yml` use it. It is out of the R1/R5 scope. At ship, mention it in the R3 follow-up issue body as a sibling revisit item (a `workflow_run` census guard checking `branches:` or `head_repository`); no separate issue is filed by this plan.
- **Same-diff approval (advisor, Phase 4.5).** A PR can add a `pull_request_target` workflow and its canonical entry together (or edit the guard, its test or its CI step in the same diff), and Guard 1 passes. That is the intended "reviewed policy change" path, so its only control is human review of a diff that visibly touches the canonical. The CODEOWNERS rows make the owner a requested reviewer. **Code-owner review is NOT ruleset-enforced on `jikig-ai/soleur`** (no `require_code_owner_review` in `infra/github/ruleset-*.tf`), so this stays a residual, recorded in the ADR-032 addendum. Turning on code-owner enforcement is a repo-wide governance change, out of scope here. The live check does not close this gap: a canonical entry that matches a live write is, by definition, not drift.
- **Equality vs subset (advisor, Phase 4.5).** The advisor proposed checking per-file events as a *subset* of `allowed_events` (with union equality per policy). CTO R2 explicitly rules equality ("a file's trigger set differs from its policy's allowed_events"), and that is kept. The consequence is narrower policies: two files with different event sets need separate policies. Today P1's two files have identical sets, so nothing changes now.
- **Token permission for this endpoint.** The root cause records "Administration read for GET". The work phase confirms it against GitHub's per-endpoint "Permissions required for GitHub Apps" table, per scoped call, before writing the mint step. The App manifest grants `administration` (write ⊇ read), so the composite's grant check passes. `infra-privileged` is main-only, so no pre-merge live run of the mint is possible. The first post-merge run (AC15) is the live proof, and a failure there is loud (`verdict=unverifiable` files the issue and sends the email).

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- PyYAML parses the bare key `on` as boolean `True`. Read `doc.get("on", doc.get(True))`, or every workflow looks trigger-less and the guard passes vacuously (Guard 1 row 2 catches the 0 case, and H3 catches "3 declare" falling to 0).
- Do not rename "Terraform plan (drift detection)", and keep "Enforce token-drift result" as the last step of `drift-check`.
- The minted token must not be exported to `$GITHUB_ENV`. The leg's Terraform provider must keep authenticating through the infra-credentials loader only.
- `gh api` against this endpoint without `-H "X-GitHub-Api-Version: 2026-03-10"` may 404 under the default version. The stub enforces the header on every call.
- The work phase must never run `--apply` against live: the live state is already correct, and AC3 is `--check`.
- **Placement inside `guards-ruleset`.** `required-checks-canonical-parity.test.sh` Test 12 pins `cve-safe-status` as the FIRST step after checkout, and `kb-archive` is documented as next. Insert the two new member steps after the `marketplace-manifest-guard-probe` step, never right after checkout. Before choosing the slot, run `git grep -nE 'marketplace-manifest-guard-probe|service-role-allowlist-gate' -- '*.test.*' 'tests/scripts/test-*'` to find any sibling suite that anchors on the neighbours.
- **The `gh` stub must replay the real contract.** That means the real flags (`api`, `-X`, `-H` repeatable, `--input`), a non-zero exit with a JSON error body on 4xx (`gh api` prints the body and exits 1), and no `--jq` unless the script uses it. A stub written from the script's own reading hides a bug that lives between that reading and the real tool (learning 2026-09-24 fakes, 2026-09-25 flags).
- **No `credentials_required` in the Observability block.** Adding one moves `BASELINE_DECLARED_PROBES` (104) in `plugins/soleur/test/preflight-discoverability-test.test.ts`. The offline lint is the discoverability probe instead.
- **Does merging this alone mutate production?** No. No workflow in this PR writes to `/actions/policies`. The drift workflow is `workflow_dispatch`-only (Inngest-fired) and runs `--check`, which is GET-only. The live policies already exist.

## References

- Issue #13445; draft PR #13446; failing run 47079195740; post-P1 run 47081720184.
- Live policy ids 20687, 20709 (`https://github.com/jikig-ai/soleur/settings/actions/rules/<id>`).
- ADR-032, ADR-241 (credential tiers), ADR-231 (workflow byte cap), ADR-033 (Inngest scheduling).
- integrations/terraform-provider-github#3725 (closed unmerged 2026-11-25).
