---
title: "fix(inngest): pre-destroy interlocks for the Inngest host dispatch paths"
type: fix
date: 2026-12-08
slug: inngest-host-dispatch-pre-destroy-interlocks
branch: feat-one-shot-inngest-replace-hygiene
issue: 13663
closes: [10544, 13360, 13204, 13535, 13663]
priority: p3-low
domain: engineering
lane: cross-domain
brand_survival_threshold: aggregate pattern
requires_cpo_signoff: false
---

# fix(inngest): pre-destroy interlocks for the Inngest host dispatch paths

## Enhancement Summary

**Deepened on:** 2026-12-08
**Agents (all model sonnet):** security-sentinel, observability-coverage-reviewer, test-design-reviewer, git-history-analyzer; plus the halts of deepen-plan 4.6 to 4.12 run mechanically (all pass; `lint-guard-contract.py` green, no PAT-shaped names, every cited issue verified live).

### Key improvements

1. The refusal path is hardened against its own inputs: captured tool stderr and registry-supplied strings never reach `::error::` unvalidated, per-command token scoping, a private `DOCKER_CONFIG`, an `env -i` run of the extracted `CHKEOF` body (see Deepen-Pass Corrections).
2. The id-pin and the recovery arm no longer contradict each other (modelled exactly on `bastion_replace_identity`).
3. The rehearsal downgrade is scoped to `all` under a dedicated variable, so the birth job and the deploy workflow can never downgrade.
4. The test design gains the missing high-consequence rows (apply-step `if` removed, wrong-selector stubs) and loses two brittle hardcodes.

### New considerations discovered

- The plan's `discoverability_test.command` trips the Phase 4.7 suite-shaped proxy (`tests/` path); the argue-down is recorded under Observability.
- A destroy-gate stub that keys on the last operand lets a wrong-config mutant (`-c dev`) stay green.

## Overview

One hardening PR for the Inngest host dispatch paths in `.github/workflows/apply-web-platform-infra.yml` (job `inngest_host_replace`, the destroy-and-recreate of the sole scheduler host, and job `inngest_host`, the additive birth) and `.github/workflows/deploy-inngest-image.yml`. It closes five open issues. Every refusal runs before any destroy and emits `::error::`; every new line of logic lives in a script under `tests/scripts/lib/`, because the apply workflow is 481,299 bytes against a 488,000-byte per-file ceiling (ADR-231; the #8385 counter trips at 485,000) and the PR must come out net-negative in bytes.

| Issue | Mechanism | Where it lives |
|---|---|---|
| #10544 id-pin | new input `expected_inngest_server_id`, compared to the plan's `before.id` of `hcloud_server.inngest` and to a live Hetzner read; `confirm` already exists | `tests/scripts/lib/inngest-host-replace-gate.sh` (new function) + one input |
| #13360 surface before the go | `plan_only` extended to `inngest-host-replace`: a no-go rehearsal dispatch prints flag, recovery, live id and the exact command | existing preflight step + new bundle step + summary |
| #13204 version half | the version baked in the pinned bootstrap image (read with `crane config`) must equal `inngest_cli_version` in the applied ref | `tests/scripts/lib/inngest-replace-preflight.sh image` |
| #13204 zot half | descoped by CTO ruling, carried by #13758 | none in this PR |
| #13535 ledger scope | the pinned CLI build and arch must equal the `verified for Inngest vX.Y.Z linux <arch> only` sentence of ledger row 6; fail closed | `inngest-replace-preflight.sh scope`, called by the replace job, the birth job and `deploy-inngest-image.yml` |
| #13663 admitted names | extract and execute the boot isolation check's own `CHKEOF` heredoc body (it contains the `awk` line, the `jq` and `grep -v '^DOPPLER_'` stages and the floor) against the live `soleur-inngest/prd` names; refuse on a foreign name or the floor | `inngest-replace-preflight.sh names` |
| #13663 birth liveness | the replace job's first-probe liveness gate (and iid resolution) moves to one script both jobs call | `tests/scripts/lib/inngest-first-probe-gate.sh` |

## Research Reconciliation — Spec vs. Codebase

| Spec claim (brief or issue) | Reality | Plan response |
|---|---|---|
| #10544: "takes a confirm input" | `confirm` already exists; the replace job refuses anything but `REPLACE-INNGEST-HOST` in the step right before the credential load (pinned by `terraform-target-parity.test.ts` B10, which also pins `inputs.confirm` read exactly once and the confirm step's body and env) | Only the id-pin is new. The confirm step is not touched. |
| #13360: "surface ... before asking for the go, not after dispatch" | The inherited-done preflight exists (#8252) but runs inside the dispatched job, so the operator learns of `done` after the typed go | No new reader: extend `plan_only` so a rehearsal dispatch (read-only, no approval round, not in the reviewer-gated list) runs every preflight and prints the findings. CTO ruling F1. |
| #13204: "and when zot does not serve the pinned digest" | A zot read from a runner needs a CF-Access-gated pull credential inside the privileged job (new credential scope); `registry-pull-path-health.sh` records the ADR-169 independence rule against destroy gates that observe production zot | Descoped by CTO ruling F4; tracked as #13758; the replace summary prints the `mirror_only` backfill command. |
| #13535: preflight in `deploy-inngest-image.yml` | That job posts `deploy inngest ... vX.Y.Z` to the web host; it has no `packages: read` and no Doppler | CTO ruling M1: job-level `permissions: contents: read, packages: read`; it judges the dispatched tag's baked version AND `inngest.tf`'s. |
| #13663: "compare the two lists, names only" | The boot check (`cloud-init-inngest.yml`, heredoc `CHKEOF`) also FATALs when fewer than 6 admitted names exist (`exit(NR!=i||i<6)`) | The preflight executes that exact `awk` line, so the floor is included at zero drift cost. |
| #13663: birth path "does not wait for the first probe row" | Confirmed: `inngest_host` has no iid-resolution step and no liveness step; its job timeout is 20 min, the gate's window is 20 min | Birth job gains the same script call; its `timeout-minutes` rises to 40 (the replace job's pinned value). |
| "the pinned image's digest is in `cloud-init-inngest.yml`" | `IREF=ghcr.io/jikig-ai/soleur-inngest-bootstrap:v1.1.76@sha256:...` (and a `ZIREF` twin on zot) is the pin carrier; the Dockerfile in `build-inngest-bootstrap-image.yml` bakes `INNGEST_CLI_VERSION` and `INNGEST_CLI_SHA256` as image `ENV`; the package is PRIVATE, so `crane` needs a login | `image` reads the single `IREF` line, logs in with `GH_TOKEN`, and reads `.config.Env`. |
| Boot token reads `soleur-inngest/prd` | `inngest-host.tf:391` `inngest_doppler_config = "prd"`; the token is minted against `doppler_environment.inngest_prd` | Verified; the existing flip-read token reads the same config the boot check does. |

## Research Insights

**Premise Validation.** The five issues are open. `collision-precheck.sh` returned no open change naming any of them. Open PRs #13708, #13690, #13684 (also edits `scripts/encryption-posture-ledger.json`), #13557 (also edits `deploy-inngest-image.yml`), #10678 and #7390 touch the same workflow for unrelated scope: expect rebase conflicts, keep every hunk small and anchored. Cited artifacts exist on this tree: `tests/scripts/lib/inngest-host-replace-gate.sh`, the two by-name suites under `apps/web-platform/infra/`, the ledger row (index 6, selected by label prefix, never by index), `hop1ScopeViolations`, ADR-231 (byte budget), ADR-100.

**Property List** (what the ask buys; each is an observable outcome)

1. A dispatch carrying a stale or missing host id cannot replace a host generation the operator did not read (#10544).
2. An operator learns of an inherited `done` flag before being asked to type the go (#13360).
3. A replace never starts while the pinned image would boot a CLI build different from `inngest_cli_version` (#13204).
4. No dispatch boots a CLI build or arch outside ledger row 6's verified scope (#13535).
5. A replace never starts while Doppler holds a name the new host's boot check would FATAL on (#13663).
6. A birth that never emits is red, like a replace that never emits (#13663).
7. Every refusal precedes any destroy and is machine-findable by its `::error::` line.

**Cut List** (mechanism, property, what already covers it)

- A second typed-confirm token for the id-pin: property 1 is bought by the pin itself; `confirm` already is the typo-guard.
- A local pre-go script for the done flag (F1 option b): property 2 is bought by the rehearsal; a local script needs credentials the agent lacks and duplicates the reader.
- Moving the inline #8252 step into the bundle: property 2 is already served by that step and its 600-line suite pins it by name; moving it buys nothing and costs a test rewrite.
- A zot probe from the runner: property 3's zot half is bounded by the unit's retry and the `mirror_only` backfill; deferred to #13758.
- An #8385 split of the workflow: this PR is net-negative in bytes, below the trigger.

**Institutional learnings applied.**

- `knowledge-base/project/learnings/2026-12-04-a-precondition-that-lives-in-a-comment-does-not-gate-a-dispatch.md`: a precondition is enforced only where the actor's path reads it; the scope refusal keys on the same `verified for Inngest vX.Y.Z` string `hop1ScopeViolations` parses. After a ledger edit run `web-hosts-generic.test.sh` and `lint-encryption-posture.py` (a private-IP literal tripped a ratchet last time); post every read a ledger sentence cites as an issue comment first.
- `2026-07-23-terraform-destroy-guard-address-vs-physical-id-and-replace-recovery-arm.md`: an id-pin binds the physical object; keep a bare-create recovery arm (`before == null`) so a re-dispatch after a partial replace recovers.
- `2026-11-05-a-gate-suite-that-pins-the-step-body-cannot-see-the-wiring-and-twelve-seats-found-it.md`: the gate suite must pin position, key set and absence of `if`/`continue-on-error`/`shell`, from the parsed YAML, in its first version.
- `workflow-issues/replace-gate-review-defects-errexit-glue-templatefile-20261113.md`: a guard's instrument fault fails toward refuse; `set -euo pipefail` inside any `bash -s`; `${...}` in `cloud-init-inngest.yml` is HCL interpolation, so the extractor must not assume the file is plain shell.
- `2026-06-09-no-test-asserts-X-must-grep-workflow-step-names-in-ci-test-sh.md`: before renaming or deleting a step, `git grep -l "<exact step name>"` across `**/*.test.sh`, `plugins/**/test/**`, `apps/**/test/**`.
- Runbook `apply-web-platform-infra-job-rationale.md` §`git_data_host_replace` records the precedent that a `plan_only` dispatch downgrades an interlock refusal to a warning only when `PLAN_ONLY` is exactly `true`, with the verdict still printed and no `if:` on the gate step (census G5c).

**Overlap with open code-review issues.** See `## Open Code-Review Overlap`.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "#10544 inngest-host-replace takes a confirm input and pins the expected host id so a stale dispatch cannot replace the wrong generation" | Phase 2 (`expected_inngest_server_id`, `inngest_replace_identity`); the confirm input already exists | mapped |
| 2 | "#13360 surface an inherited cutover `done` flag before asking for the go, not after dispatch" | Phase 2 (`plan_only` rehearsal and rehearsal summary) | mapped |
| 3 | "#13204 refuse the replace while the version baked in the pinned image and inngest_cli_version in the applied ref disagree" | Phase 1 (`image` subcommand) | mapped |
| 4 | "(and when zot does not serve the pinned digest)" | none in this PR | descoped — justification: CTO ruling 2026-12-08 (credential scope in a privileged job, ADR-169 independence); bounded outage with a printed backfill command; carried by #13758 |
| 5 | "#13535 preflight that refuses a dispatch that can boot a CLI build outside encryption-posture ledger row 6's verified scope, failing closed" | Phase 1 (`scope` subcommand), Phase 3 (birth), Phase 4 (deploy-inngest-image), Phase 5 (row text) | mapped |
| 6 | "#13663 refuse the replace before the destroy when Doppler soleur-inngest/prd holds a secret name not admitted by cloud-init-inngest.yml (names only)" | Phase 1 (`names` subcommand) | mapped |
| 7 | "give the inngest_host birth path the same first-probe liveness gate the replace uses" | Phase 3 | mapped |
| 8 | "Every refusal runs before any destroy and emits ::error::" | Phase 1 (all refusals aggregated in one step ahead of the first terraform step); ACs 2 and 9 | mapped |
| 9 | "Any production dispatch needs the operator's typed go for the exact command" | Post-merge verification section (no dispatch in this PR's work phase) | mapped |
| 10 | "prefer putting new logic in gate scripts or libs that the workflow calls rather than inline YAML" | all phases; AC on the byte delta | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `inngest-replace-preflight.sh` (one script, subcommands `image`, `scope`, `names`) | "prefer putting new logic in gate scripts or libs that the workflow calls rather than inline YAML" | asked |
| `inngest-first-probe-gate.sh` and removal of the inline liveness and iid steps | "give the inngest_host birth path the same first-probe liveness gate the replace uses" | asked |
| `plan_only` for `inngest-host-replace` | "surface an inherited cutover `done` flag before asking for the go, not after dispatch" | asked |
| `inngest_replace_identity` in the gate lib | "pins the expected host id so a stale dispatch cannot replace the wrong generation" | asked |
| `birth` job timeout 20 to 40 minutes | "give the inngest_host birth path the same first-probe liveness gate the replace uses" | asked |
| drift test between the script's regexes and `hop1ScopeViolations` | "failing closed" | inferred — justification: two regex copies that can drift would make the refusal silently accept a build the ledger guard rejects (the contract rots) |
| ledger row sentence amendment | "preflight that refuses a dispatch that can boot a CLI build outside encryption-posture ledger row 6's verified scope" | inferred — justification: the row says "Nothing refuses a dispatch that boots a build outside this scope (#13535)"; leaving it false after the preflight lands is a false disclosure |
| `packages: read` on the replace job and on `deploy-inngest-image` | "refuse the replace while the version baked in the pinned image ... disagree" | inferred — justification: the pinned image is a PRIVATE GHCR package; reading its config needs the read permission |
| ADR-100 addendum, runbook sections, shard manifest regeneration | "Every refusal runs before any destroy" | inferred — justification: ADR-100 owns the host's dispatch contract; the shard manifest and runbooks are registration the suites and `wg-architecture-decision-is-a-plan-deliverable` require |

### Split Assessment

- Subsystems touched: 4 — `.github`, `tests`, `apps/web-platform`, `knowledge-base` (plus `scripts`, `plugins`: 6 roots)
- Planned files: 22 | Estimated changed lines: about 900 (two new scripts of about 250 lines, four suites, the rest edits)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the five asks share one dispatch surface, one script bundle and one byte budget; splitting would put two PRs through the same hot workflow file against six open PRs. If review finds the line count over 800 is real, the seam is `deploy-inngest-image.yml` + the `scope` subcommand's third consumer (Phase 4), which can ship second.

## User-Brand Impact

- **If this lands broken, the user experiences:** scheduled agents, reminders and crons stop firing for every user while the sole scheduler host is dark (a gate that wrongly refuses a needed replace, or one that fails open and lets a replace boot a build or a Doppler config the host rejects, leaves the scheduler down until a human recovers it; the 2026-12-02 and 2026-12-04 replaces cost minutes to hours).
- **If this leaks, the user's workflow is exposed via:** nothing user-held. The new reads touch secret NAMES only (never values; a name is not sensitive), the private bootstrap image's `Env` (version and sha, no secret), and a Hetzner server id. No credential is added to a job beyond `GITHUB_TOKEN` `packages: read`. The artifact the `scope` gate protects is user-held: the hop-1 transit privacy of every user's job traffic (ledger row 6). Its stated residual: a pin bump that edits the ledger sentence without the hop-1 re-take still passes it.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** the failure is a platform-wide scheduler outage, recoverable from the retained Redis volume and a one-dispatch resume, not a single user's data breach; it is therefore aggregate, not single-user.

## Architecture Decision (ADR/C4)

Detection fires on one item: a new cross-cutting invariant every dispatch that can boot the host must honor (refuse-before-destroy interlocks and a `plan_only` rehearsal for the replace). It is recorded as an addendum, not a new ADR.

### ADR

Amend `ADR-100-inngest-dedicated-single-host-singleton-control-plane.md` with a dated addendum: (1) the replace path has a no-go rehearsal (`plan_only`) and a pre-destroy interlock bundle (version-vs-image, ledger scope, admitted names, id-pin); (2) the zot-digest interlock is deliberately absent (CTO 2026-12-08, ADR-169 independence), tracked at #13758; (3) the birth path carries the first-probe liveness gate. Task: Phase 5, via `soleur:architecture`. No new ordinal, so no ordinal-collision sweep applies.

### C4 views

I read all three of `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}` for this section's grep targets and enumerated the feature's elements against them:

- external human actor: the founder approving per exact command (`founder -> doppler`, `founder -> github` edges, `model.c4` lines 685-686) is already modelled; no new human actor.
- external systems: GHCR (`ghcr = system`, `model.c4:577`), Doppler (`model.c4:538`), Hetzner compute (`model.c4:425`), the dedicated host container `inngest` (`model.c4:433`), GitHub (`model.c4:505`) are all modelled; the new runner-to-GHCR config read rides the existing GitHub-to-GHCR relationship.
- container or data store touched: none new (`inngestRedis` and `inngestPostgres` untouched).
- actor-to-surface access relationship: unchanged (no access widening; `GITHUB_TOKEN` `packages: read` is a CI-to-GHCR read, same edge).
- derived cardinalities: no cron monitor, heartbeat slug, workflow-count or edge-prose count changes; run `bash plugins/soleur/test/c4-count-parity.test.sh` and expect green. Conclusion: no C4 element or edge edit. The work phase re-runs the parity test as the evidence.

### Sequencing

The ADR addendum describes the shipped state; nothing is soak-gated.

## Infrastructure (IaC)

### Terraform changes

None. No `.tf` file is edited and no resource, provider, variable or `TF_VAR_` is added. The PR edits workflow YAML, scripts under `tests/scripts/lib/`, suites, the encryption-posture ledger row text and runbooks.

### Apply path

The change itself ships by merge (push-apply skips: `apply-web-platform-infra.yml` is in its own `paths`, so the squash commit body carries `[skip-web-platform-apply]`, as ADR-231's addenda record). The behaviour it hardens is the existing `terraform apply -replace` of `hcloud_server.inngest` (apply path b), whose downtime is minutes of dark scheduler; this PR changes none of that and adds refusals ahead of it.

### Host fan-out

No `terraform_data` SSH provisioner is touched; no fleet sibling classification applies.

### Distinctness / drift safeguards

The `deploy-inngest-restart` concurrency group is shared by four workflows (B9 row) and is not changed. Gate scripts are byte-pinned by their suites. `inngest-replace-preflight.sh` executes the boot check's own `awk` line from `cloud-init-inngest.yml`, so the admitted-name list has one source.

### Vendor-tier reality check

No vendor tier is involved; GHCR reads use the repository's own `GITHUB_TOKEN`.

## Encryption Posture

```yaml
at_rest: []   # no persistent store introduced; the PR reads existing registry metadata and Doppler names
in_transit:
  - connection: "GitHub Actions runner -> ghcr.io (crane config of the pinned soleur-inngest-bootstrap digest; docker/crane login with GITHUB_TOKEN)"
    enforced_at: tests/scripts/lib/inngest-replace-preflight.sh (image subcommand; crane speaks HTTPS to ghcr.io only)
    tls: "HTTPS, TLS 1.2 or newer, GHCR's public-CA certificate"
    cert_verification: "on"
    does_not_defend: "GitHub terminates TLS and sees the request (a disclosed processor); a compromised GITHUB_TOKEN with packages: read could read private package metadata; the read proves the image's declared Env, not that the bytes on zot match"
    disclosed_as: not-publicly-claimed
```

The Hetzner API read (`api.hetzner.cloud`, already used by `stock-preflight-gate.sh`) and the Doppler names read (existing flip-read token) are existing connections and unchanged in posture.

## Observability

```yaml
liveness_signal:
  what: the first SOLEUR_INNGEST_SERVER_PROBE row for the NEW host iid (replace and, newly, birth) read by scripts/inngest-host-state.sh --instance-id; the pre-destroy interlock verdict lines printed by the bundle step
  cadence: once per dispatch; poll every 60s for up to 1200s
  alert_target: the dispatching run turns red with ::error:: (GitHub notifies the dispatcher); the existing Better Stack probe heartbeat covers steady state
  configured_in: tests/scripts/lib/inngest-first-probe-gate.sh and the two job steps in .github/workflows/apply-web-platform-infra.yml
error_reporting:
  destination: GitHub Actions annotations and the job step summary (no Sentry: these are CI scripts, not a server runtime)
  fail_loud: "::error::[<tag>] ..." lines, one per refusal, tags image-version-mismatch, scope-out-of-ledger, scope-ledger-unreadable, foreign-secret-name, names-floor, id-pin-missing, id-pin-mismatch, instrument-fault
failure_modes:
  - mode: the pinned image bakes a CLI version different from inngest.tf
    detection: bundle step `image` refuses before any terraform step
    alert_route: red dispatch run with ::error::[image-version-mismatch]
  - mode: the pinned CLI build or arch is outside ledger row 6's verified scope, or the row cannot be read
    detection: bundle step `scope` refuses (replace, birth) or the deploy-inngest-image step refuses
    alert_route: red dispatch run with ::error::[scope-out-of-ledger] or [scope-ledger-unreadable]
  - mode: soleur-inngest/prd holds a name the boot isolation check would reject, or fewer than 6 admitted names
    detection: bundle step `names` executes the cloud-init awk line over the live names
    alert_route: red dispatch run with ::error::[foreign-secret-name] naming the offending NAMES (never values)
  - mode: a stale or missing id-pin
    detection: identity check in the plan step (digits-only pin, before.id and a live Hetzner read, all before the apply)
    alert_route: red dispatch run with ::error::[id-pin-missing] or [id-pin-mismatch]
  - mode: a freshly born or replaced host never emits
    detection: first-probe gate times out at 1200s
    alert_route: red dispatch run with the BOOT_STAGE read command in the step summary
logs:
  where: GitHub Actions job logs and step summary for the dispatch run
  retention: GitHub's run-log retention (90 days by default)
discoverability_test:
  command: bash tests/scripts/lib/inngest-replace-preflight.sh scope
  expected_output: scope=ok
```

## Files to Edit

- `.github/workflows/apply-web-platform-infra.yml` — add input `expected_inngest_server_id`; extend the `plan_only` description and the `apply_target` text; in `inngest_host_replace`: job `permissions` (`contents: read`, `packages: read`), one new step `Pre-destroy interlocks (#10544, #13204, #13535, #13663)` after the inherited-done step, plan step passes `PLAN_ONLY` and `EXPECTED_INNGEST_SERVER_ID` and calls the identity function, `if: inputs.plan_only != true` on the apply step, the iid and liveness steps replaced by one script call; in `inngest_host`: `scope` step after the strict-SSL preflight, one liveness step, `timeout-minutes: 40`.
- `.github/workflows/deploy-inngest-image.yml` — job-level `permissions`, one `scope` step before `Trigger deploy via webhook`.
- `tests/scripts/lib/inngest-host-replace-gate.sh` — new `inngest_replace_identity` (and `inngest_replace_rehearsal_report`); the existing `inngest_host_replace_gate` signature and behaviour unchanged.
- `tests/scripts/test-inngest-host-replace-gate.sh` — identity rows (match, mismatch, no-pin, bare-create recovery arm, non-numeric id, API disagrees).
- `apps/web-platform/infra/inngest-host-replace-liveness-gate.test.sh` — re-point from the inline body to the script (step name kept); add the birth-job rows.
- `plugins/soleur/test/terraform-target-parity.test.ts` — B10 `runs` assertion re-pointed at the script; new wiring rows for the bundle step (position, key set, no `if`, env names, permissions) in both jobs and for `deploy-inngest-image`; plan_only job lists if any enumerate jobs (verify with grep).
- `apps/web-platform/infra/inngest-host-replace-preflight.test.sh` — its `scan_viol` requires exactly one non-comment `secrets.DOPPLER_TOKEN_INNGEST_FLIP_READ` reference across `.github` (`VIOL:flip-read-ref-count`); the bundle step's `names` env adds a second, so the suite is edited to expect two and to pin that the second sits in the bundle step's env only.
- `tests/scripts/test-infra-privileged-tier-census.sh` — add `inngest_host_replace` to `PLAN_ONLY_JOBS` (G5a/G5b/G5c then cover the new rehearsal, and G5c's `interlock|preflight` name rule binds the bundle step: it must carry no `if:`); the census also reads scripts reached through `bash <path>`, so both new scripts are scanned (they use the flip-read token and `doppler run`).
- `.github/workflows/apply-web-platform-infra.yml` `Dispatch summary` step of the replace job (`if: always()`) — add `PLAN_ONLY` to its env and one "rehearsal, nothing applied" line, so a rehearsal never reports a bare `Status: success`. B10's reopen-after-failure loop `JSON.stringify`s the step and rejects `/secrets\.|terraform|doppler|infra-credentials/i`, so that wording stays out of the step's text and env.
- `apps/web-platform/test/seo-config-rules.test.ts` — drift row: the script's two regex literals and the arch derivation are semantically equivalent to `hop1ScopeViolations`'s, pinned by one shared fixture sentence (a shell `[0-9]` class is not byte-identical to the JS `\d`; the version-shape regex and the `cax*` derivation sit at the call site around lines 928-936, not inside the function).
- `scripts/encryption-posture-ledger.json` — row 6 `does_not_defend`: replace the sentence "Nothing refuses a dispatch that boots a build outside this scope (#13535) ..." with the refusal's name and path; keep the `verified for Inngest v1.53.0 linux amd64 only` sentence untouched.
- `apps/web-platform/infra/inngest-bootstrap-mirror-only.test.sh` — add the new script path to the hard-coded six-file `CRANE_SHA256` parity loop (about lines 614-630). The script carries a line-start assignment `CRANE_SHA256="<the pinned digest>"` (the anchor is `^\s*CRANE_SHA256(:|=)`), and guards the install with `command -v crane` so the unit-test stubs work. This is a seventh copy of the pin (the apply workflow already installs crane in two jobs that hold `packages: read`); the parity loop is what keeps the copies equal.
- `knowledge-base/engineering/operations/runbooks/inngest-server.md` — new section "The pre-destroy interlocks and the rehearsal" (refusal tags and their remedies, the rehearsal recipe, the `mirror_only` backfill command).
- `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md` — §plan_only (now covers `inngest-host-replace`), §inngest_host_replace (interlocks, id-pin, liveness relocation), §inngest_host (liveness).
- `knowledge-base/engineering/architecture/decisions/ADR-100-inngest-dedicated-single-host-singleton-control-plane.md` — dated addendum.
- `scripts/suite-shard-legs.tsv` — `python3 scripts/regenerate-shard-manifest.py --incremental --write` after the new suites are registered.

## Files to Create

- `tests/scripts/lib/inngest-replace-preflight.sh` — one script, subcommands `image`, `scope`, `names`, `all`; sourced-function seams for tests; header documents the refusal tags.
- `tests/scripts/lib/inngest-first-probe-gate.sh` — iid resolution plus the first-probe poll (`replace` and `birth` modes), moved from the two inline steps (not byte-for-byte: see Phase 3 for the directory and shell-mode seams).
- `apps/web-platform/infra/inngest-replace-preflight.test.sh` — stubbed `doppler`, `crane`, `curl`; the mutation matrix below; auto-registered by presence (`run-registered-suites.sh`).
- `knowledge-base/project/specs/feat-one-shot-inngest-replace-hygiene/tasks.md` — task breakdown (Save Tasks).

## Open Code-Review Overlap

- #10243 (review: nft comment correction on PR 8945) names `apps/web-platform/infra/cloud-init-inngest.yml`. **Acknowledge:** this PR only READS that file (the `IREF` line and the `awk` line); the nft comment correction is a different concern and stays open.
- No open code-review issue names any other planned file.

## Implementation Phases

### Phase 0 — RED first (`cq-write-failing-tests-before`)

Write the failing rows before any script: the new suite's refusal and must-pass rows, the identity rows, the wiring rows in `terraform-target-parity.test.ts`, the drift row in `seo-config-rules.test.ts`. Run each and see RED for the right reason (script absent), not a harness error.

### Phase 1 — the pre-destroy bundle, `tests/scripts/lib/inngest-replace-preflight.sh`

One script, executed as `bash tests/scripts/lib/inngest-replace-preflight.sh all` by the replace job and `... scope` by the birth job. `all` runs `scope`, `image`, `names` in that order, collects every refusal (prints each `::error::[tag] ...` line), prints a verdict block, then exits 1 if any refused. Under `INNGEST_PREFLIGHT_REHEARSAL` exactly the string `true` on a `workflow_dispatch` (D5) each refusal prints as `::warning::would refuse: [tag] ...` and the script exits 0 (the git-data precedent; the step has no `if:`). Header: refuses to run under xtrace when a credential is in scope (`case "$-" in *x*) ... exit 78`). All reads fail toward refusal (an instrument fault is `[instrument-fault]`, never a pass).

- `scope`: read `apps/web-platform/infra/inngest.tf` (`inngest_cli_version`, comment-stripped, exactly one assignment, shape `^v[0-9]+\.[0-9]+\.[0-9]+$`), derive the arch from the `inngest_server_type` default in `variables.tf` (`cax*` is arm64, else amd64; a Doppler `prd_terraform` `INNGEST_SERVER_TYPE` override changes the real type, so BOTH plan steps, replace and birth, re-run `scope --plan tfplan.json` after the plan, which re-derives the arch from the plan's `hcloud_server.inngest` `after.server_type` and refuses before any apply; the rule is the same row comparison, one extra call line per plan step), select ledger row 6 from `scripts/encryption-posture-ledger.json` by the label prefix `dedicated inngest host -> web-platform app sdk_url poll`, require exactly one hit and exactly one `verified for Inngest (v\d+\.\d+\.\d+) linux (amd64|arm64) only` sentence; refuse unless version and arch both equal it (`scope-out-of-ledger`, naming the missing hop-1 re-take and the ledger path); an unreadable row, zero or many hits or a missing sentence refuses (`scope-ledger-unreadable`). The checkout is the dispatch ref, which is main (the `infra-privileged` environment is main-only, #8209). The stricter rule than `hop1ScopeViolations` is deliberate: that guard tolerates a pin the row names with a tracker; a dispatch must not boot it. `deploy-inngest-image` calls `scope --image-tag vX.Y.Z`, which also reads the tag's baked version with the `image` reader and judges both.
- `image`: read exactly one `^\s*IREF=ghcr.io/jikig-ai/soleur-inngest-bootstrap:(v[0-9.]+)@(sha256:[0-9a-f]{64})$` line from `cloud-init-inngest.yml`; ensure `crane` (install it inside the script with the repository's pinned version and sha, the same literals as the existing spine); `crane auth login ghcr.io -u "$GITHUB_ACTOR" --password-stdin` from `GH_TOKEN`; `crane config <ref@digest>`; require `.config.Env` carries exactly one `INNGEST_CLI_VERSION=` and one `INNGEST_CLI_SHA256=`; refuse unless they equal `inngest_cli_version` and `inngest_cli_sha256` of `inngest.tf` (`image-version-mismatch` naming the two versions and the remedy: merge or wait for the auto-authored pin PR, `inngest-cli.provenance.md` step 7). Print the `mirror_only` backfill command in the step summary (the zot half's interim).
- `names`: needs `DOPPLER_TOKEN_INNGEST_FLIP_READ` (empty refuses). Read `doppler secrets --only-names --json -p soleur-inngest -c prd` (the same argv the #8252 step uses, `timeout 30`); extract from `cloud-init-inngest.yml` the WHOLE heredoc body between the line ending `<<'CHKEOF'` and the closing `CHKEOF` line (require exactly one such pair, indentation-tolerant: the lines sit at a 6-space YAML indent, so match `^[[:space:]]*` and dedent by that amount), and execute it with `bash -s` against a stub `doppler` placed first on a private `PATH`, whose `secrets --only-names --json` prints the names JSON read above (any other argv exits 64). That runs the real check, including its own `set -euo pipefail`, with no prefix-stripping and no line-count rule. The extracted body's exit status is the verdict (non-zero: foreign names or fewer than 6 admitted); its stdout carries `.foreign=<name>` fields, which the refusal prints (NAMES only). Names reach `::error::` lines, which are line-oriented, so every printed name is first clamped to `[A-Za-z0-9_]`, capped at 64 characters, with CR/LF stripped (`${v//[$'\n\r']/}` before the clamp); a name that does not survive the clamp prints as `<non-conforming>`. A mutation row feeds a name containing `\n::notice::PASS`. `set -euo pipefail` is inside the extracted shell, as in the heredoc.

### Phase 2 — id-pin and the rehearsal

1. Input `expected_inngest_server_id` (string, optional, description names the rehearsal as the way to read the id). The input count rises from 10 to 11 (limit 25).
2. `inngest_replace_identity <pin> <hetzner-servers-json-file> <before-id>` in the gate lib, modelled on `bastion_replace_identity`: the pin must first match `^[0-9]{1,12}$` (empty, `none` or anything else refuses `id-pin-missing`, and this check runs first, so it needs no bundle subcommand); the plan's `hcloud_server.inngest` `before.id` (string), the single live `soleur-inngest` server id from `GET /v1/servers?name=soleur-inngest` (via the `curl --disable --noproxy '*' -sS --config -` form `stock-preflight-gate.sh` uses, with the loader-exported `HCLOUD_TOKEN`), and the pin must be the same digits-only string; two servers named `soleur-inngest`, zero, a non-numeric id or an unreadable response refuse. A bare create (`before == null`, a partial replace that destroyed the host) passes only when the live read also finds none, preserving the re-dispatch recovery arm. Called from the plan step right after `inngest_host_replace_gate`; refuses with `[id-pin-mismatch]` and a line that no destroy has happened.
3. `plan_only`: `PLAN_ONLY` into the plan step env; after the gate passes, `inngest_replace_rehearsal_report tfplan.json` appends to `$GITHUB_STEP_SUMMARY` the live host id, the interlock verdicts and the exact real-dispatch command (`gh workflow run apply-web-platform-infra.yml -f apply_target=inngest-host-replace -f confirm=REPLACE-INNGEST-HOST -f expected_inngest_server_id=<id> -f reason=...`, which satisfies the B10 recipe sweep), then the plan step exits 0. The inherited-flag finding is not re-read: the #8252 step already printed it (and, for `done`, wrote its recovery block to the same summary) earlier in the same run. The apply step and the iid and liveness steps carry `if: inputs.plan_only != true`. Under `plan_only` the id-pin comparison is skipped (the rehearsal is how the id is learned) and the live id is printed.
4. The existing #8252 inherited-done step is not edited. Its `done` summary and warning already run in the rehearsal before any terraform step. The rehearsal summary adds the one thing it lacks: the id and the exact command.

### Phase 3 — the first-probe gate, shared

Move the bodies of `Resolve the new host's server id` and `Post-replace liveness gate - first probe row on the new iid (#12708)` into `tests/scripts/lib/inngest-first-probe-gate.sh <replace|birth>` (the script resolves the iid with `terraform show -json` under `doppler run`, exports it to its own poll, keeps `set +e`, the 1200 s deadline, the `env -u` seam stripping, `verdict_reads`, and `--instance-id`). The replace step keeps its name; `inngest_host` gets `Post-birth liveness gate - first probe row on the new iid (#13663)` after its apply step, and its `timeout-minutes` becomes 40. A birth that is a no-op re-dispatch resolves the existing host's iid and passes on its live rows.

The move is not byte-for-byte; five seams must be preserved or re-pinned (found by architecture review against the live files):

1. Directory and shell mode. The iid step runs in `working-directory: INFRA_DIR` under `set -euo pipefail`; the liveness step runs at the repo root under `set +e` and calls the relative `scripts/inngest-host-state.sh`. The script resolves `INFRA_DIR` from `$GITHUB_WORKSPACE`, runs `terraform show` inside a subshell `( cd "$INFRA_DIR" && ... )` and calls the poll by absolute path. A literal `set +e` stays after the resolve section (the liveness suite greps for it), and the literal `--instance-id "$INNGEST_NEW_IID"` and the variable name `INNGEST_NEW_IID` stay.
2. `GITHUB_ENV`. Nothing outside the two removed steps and the liveness suite reads `INNGEST_NEW_IID`, so the `GITHUB_ENV` write is dropped and the variable is script-local.
3. Env. The one step that calls the script carries `DOPPLER_TOKEN` in step env, as both removed steps did.
4. B10's doppler-legs assertion currently expects exactly one line, the `timeout 90 doppler run --only-secrets BETTERSTACK_...` leg, read from the step's `run`. It is re-pointed at the script file, and the expected list gains the `terraform show` doppler line the merged script carries.
5. The liveness suite and `inngest-host-replace-preflight.test.sh` pin step names and the key set; the replace step keeps its name, and the suites are re-pointed in the same commit.

The birth gate's probe row: `SOLEUR_INNGEST_SERVER_PROBE` is emitted by `inngest-bootstrap.sh` (line 1450) UNCONDITIONALLY, before any classification (its own header comment, ADR-117 / #6537), with `server_active` as a field, so a healthy host in the awaiting-resume state (#13534) still emits a row and the gate reads the row, not the server. The gate therefore does not turn that state red.

### Phase 4 — `deploy-inngest-image.yml`

Job-level `permissions: contents: read, packages: read`; one step `Scope preflight (#13535)` after `Validate tag` and before `Trigger deploy via webhook`, `env: GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}`, running `bash tests/scripts/lib/inngest-replace-preflight.sh scope --image-tag "$TAG"`. `persist-credentials: false` on the checkout stays.

### Phase 5 — disclosure and docs

Amend the ledger row sentence; run `lint-encryption-posture.py`, `web-hosts-generic.test.sh`, `seo-config-rules.test.ts`. Add the runbook sections and the ADR-100 addendum; post no new evidence comment (the row's measured claims are unchanged, only the "nothing refuses" sentence moves).

### Phase 6 — registration and the byte budget

Run `python3 scripts/regenerate-shard-manifest.py --incremental --write`. Measure `wc -c .github/workflows/apply-web-platform-infra.yml` before and after; the PR body carries both numbers and the delta. Measured baselines (2026-12-08, this tree) and per-item estimates, to be replaced by `wc -c` of the real edits at work time:

| Item | Bytes (estimate) | How measured or bounded |
|---|---|---|
| remove inline step `Resolve the new host's server id` | -1,010 | lines 2104-2120 of the pre-PR file, `sed -n '2104,2120p' ... \| wc -c` |
| remove inline liveness step body (kept as a one-line call, see below) | -3,484 | lines 2122-2177, same method |
| liveness script call, replace job | +330 | step name + env + one `run:` line |
| liveness script call, birth job | +340 | same shape, new name |
| new input `expected_inngest_server_id` | +420 | description about 300 bytes |
| `plan_only` and `apply_target` text | +160 | one sentence each |
| bundle step, replace job | +720 | name, 3 env lines, one `run:` line |
| `scope` step, birth job | +330 | name, one `run:` line |
| plan step: two env lines, identity call, rehearsal call | +380 | |
| two `if: inputs.plan_only != true` (apply step, liveness script call; the iid step is merged into the script) | +75 | |
| job `permissions` block on the replace job | +60 | |
| `Dispatch summary` env and one line | +140 | |
| `scope --plan` call line in the birth plan step | +110 | the replace call is inside the +380 row |
| Total | about -1,430 (-4,494 + 3,065) | acceptance is the measured delta at most 0 |

If the measured delta is positive, stop and report: the #8385 counter is 485,000 and the per-file ceiling 488,000.

## Guard Contract

### Guard 1 — ledger-scope refusal (`inngest-replace-preflight.sh scope`)

**Property.** No dispatch that can boot the Inngest CLI proceeds unless the pinned version and arch equal the single build named by ledger row 6's `verified for Inngest vX.Y.Z linux <arch> only` sentence, and an unreadable ledger refuses.

**Assembly.** The three dispatch consumers (`inngest_host_replace`, `inngest_host`, `deploy-inngest-image`'s `deploy`) all flow through the one subcommand; the inputs are `inngest.tf` (version, sha), `variables.tf` (server type), the plan's `after.server_type` (both jobs, via `scope --plan tfplan.json`) and the ledger row selected by label prefix.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `inngest_cli_version` in a fixture `inngest.tf` moved to a version not in the row | RED (`scope-out-of-ledger`) |
| 2 | the script's own dispatch: `scope` removed from `all` | RED (one suite row: `all` on the real tree prints `scope=ok image=ok names=ok` against stubs) |
| 3 | a SECOND row added after the compliant first whose label also starts with the prefix | RED (`scope-ledger-unreadable`, exactly-one-hit rule) |
| 4 | the verified sentence deleted from the row, or two sentences present | RED |
| 5 | arch flipped: fixture server type `cax11` while the row says amd64 | RED |
| 6 | the `scope` step removed from the `inngest_host` job (wiring row), or its `if:` set, or placed after the first terraform step | RED in `terraform-target-parity.test.ts` |

**Harness rows.** (a) The suite's own sed-mutation of the script (drop the exactly-one-hit check) must red the suite. (b) Must-PASS non-canonical input: a ledger whose row has extra prose before and after the verified sentence and a CRLF line ending, and an `inngest.tf` with the version assignment after a comment line quoting another version; both must pass.

**Anchor.** The stored value is the row sentence; the value and the pin are editable in one diff (a pin bump with a matching sentence edit passes). What outside the commit must move: the sentence's evidence comment on #12742 (the hop-1 re-take and the CLO read), which `hop1ScopeViolations` and the PR review already require by convention; the preflight proves the dispatch is consistent with the ledger, not that the ledger is true. Stated, not hidden.

### Guard 2 — admitted-name refusal (`names`)

**Property.** A replace never starts while `soleur-inngest/prd` holds a name the new host's boot isolation check would reject, or fewer than six admitted names.

**Assembly.** One source: the `awk` line in the `CHKEOF` heredoc of `cloud-init-inngest.yml`, executed (not copied). The reader is the existing read-only flip token against the same project and config the boot token reads (`inngest-host.tf:391`). Members of the admitted set drift; the chokepoint is the extraction, which must find exactly one such line.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | a fixture names list with one extra name (`INNGEST_TRACE_RETENTION_MAX_BATCHES_X`) | RED, refusal names it |
| 2 | the extraction target line removed from a fixture `cloud-init-inngest.yml` (guard's own dispatch) | RED (`instrument-fault`, never a pass) |
| 3 | a SECOND matching line added to the fixture file | RED (exactly-one rule) |
| 4 | a names list with five admitted names and nothing foreign (proves the extracted body, not a copy, carries the floor) | RED (floor 6) |
| 5 | the doppler stub returns empty, non-JSON, rc 1 and rc 124 | RED each, never a pass |
| 6 | a foreign name containing a newline and a `::notice::PASS` annotation | RED, one `::error::` line, the injected text absent from the output |

**Harness rows.** (a) Mutate the script copy to run the regex on `$0` unanchored: the suite reds. (b) Must-PASS: the real file's line against the live-shaped set of seven names, and a names list with `DOPPLER_PROJECT` extras (filtered by `grep -v '^DOPPLER_'`).

**Anchor.** None stored: the guard reads the authority at run time.

### Guard 3 — image-version refusal (`image`)

**Property.** A replace never starts while the version (and sha) baked in the pinned bootstrap image differs from `inngest_cli_version` (and sha) in the applied ref, and an unreadable image config refuses.

**Assembly.** The pin carrier `IREF` (exactly one line); the image `Env`; `inngest.tf`. The same reader serves `deploy-inngest-image` (tag-based) so there is one image reader.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `crane config` stub returns Env with an older version | RED (`image-version-mismatch`) |
| 2 | the reader's dispatch: `image` dropped from `all` | RED (same one `all` row) |
| 3 | Env carries two `INNGEST_CLI_VERSION=` entries, the second matching | RED |
| 4 | version matches, sha differs | RED |
| 5 | `crane` stub exits non-zero, or prints non-JSON | RED (`instrument-fault`) |

**Harness rows.** (a) Mutate the script copy to compare only the first Env entry: the suite reds. (b) Must-PASS: an Env with extra variables in a different order.

**Anchor.** The image digest is the anchor: it is content-addressed, so the comparison cannot be satisfied by editing a tag.

### Guard 4 — id-pin identity (`inngest_replace_identity`)

**Property.** A destroy proceeds only when the dispatch pin, the live Hetzner server and the plan's `before.id` name the same single `soleur-inngest` server.

**Assembly.** The three values compared as digit strings; one live read; the bare-create recovery arm. Called from one place (the replace plan step) after `inngest_host_replace_gate`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | pin differs by one digit | RED |
| 2 | live read returns two servers named `soleur-inngest` (a second member after a compliant first) | RED |
| 3 | the function's dispatch removed from the plan step (wiring row) | RED in `terraform-target-parity.test.ts` |
| 4 | pin empty or `none` outside `plan_only` | RED (`id-pin-missing`) |
| 5 | non-numeric live id | RED, printed as `<non-numeric>` |

**Harness rows.** (a) Mutate the function to compare the pin against itself: the suite reds. (b) Must-PASS: a bare create with a zero-server live read; a pin with surrounding whitespace is REFUSED (strict), asserted both ways.

**Anchor.** The live Hetzner read is outside the commit and outside the plan.

### Guard 5 — first-probe gate wiring (both jobs)

**Property.** Both `inngest_host_replace` and `inngest_host` end in the same first-probe gate, pinned to the new host's iid, within the job timeout.

**Assembly.** One script, two job steps, two `timeout-minutes` values.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `--instance-id "$INNGEST_NEW_IID"` removed in the script | RED |
| 2 | the birth step deleted, or the birth job's `timeout-minutes` back to 20 | RED |
| 3 | the replace step's `if: inputs.plan_only != true` removed (the gate would run in a rehearsal with no host) | RED |

**Harness rows.** (a) The existing mutation arm (delete the instance-id shape) is kept and re-pointed at the script. (b) Must-PASS: a script copy with extra comments.

**Anchor.** None stored.

## Deepen-Pass Corrections (normative; they override any earlier line they contradict)

Security (security-sentinel):

- D1. Run the extracted `CHKEOF` body as `env -i PATH="$STUB:/usr/bin:/bin" HOME="$PRIV" bash -s` from a fresh `mktemp -d` working directory, after a shape pin: the body is exactly `set -euo pipefail` plus one `doppler ... | jq ... | grep -v ... | awk -v re=... '...'` pipeline; any other command word, `system(`, `getline`, redirect or `$(` is `[instrument-fault]`. A one-line comment above `CHKEOF` in `cloud-init-inngest.yml` says CI executes the body.
- D2. Token scope: pass each token per command (`DOPPLER_TOKEN="$DOPPLER_TOKEN_INNGEST_FLIP_READ" timeout 30 doppler ...`), `unset` both after the real calls, run `crane` under `env -u DOPPLER_TOKEN_INNGEST_FLIP_READ`, and give `crane auth login` a private `DOCKER_CONFIG="$(mktemp -d)"` removed on a trap, so the GITHUB_TOKEN never lands in the runner's Docker config for the later apply.
- D3. Reduce the Doppler response at once to names (`jq -c 'keys|map({(.):null})|add'`) and discard the raw response; accept the body's stdout only if it matches `^(\.foreign=[A-Z0-9_]{1,64})*\.n_total=[0-9]+\.n_inngest=[0-9]+$`; never print captured stderr.
- D4. Every dynamic string printed in `::error::` or `::warning::` goes through one `emit()` helper (strips CR/LF and `::`). The baked version must match `^v[0-9]+\.[0-9]+\.[0-9]+$` and the sha `^[0-9a-f]{64}$`, else it prints `<non-conforming>` and counts as a mismatch. `[instrument-fault]` prints the stage name, exit code and the byte length of stderr, never the bytes. A mutation row feeds a hostile `Env` entry and stubs that write `ghp_...` and `token=...` to stderr.
- D5. The downgrade is honoured only inside `all`, read from a dedicated `INNGEST_PREFLIGHT_REHEARSAL` set only in the replace bundle step's `env:`, compared exactly to `true`, and requires `GITHUB_EVENT_NAME=workflow_dispatch`. A single-subcommand `scope` call (birth job, `deploy-inngest-image.yml`, `scope --plan`) never downgrades. `[instrument-fault]` is never downgraded. Rows: `PLAN_ONLY=true scope` exits 1; `True`, `"true "` and `1` still refuse.
- D6. Id-pin: copy `bastion_replace_identity` exactly. The pin matches `^[1-9][0-9]{0,11}$` (a leading zero is refused); the literal `none` is accepted only when `before` is null AND the live read finds zero servers, and is refused when `before` is non-null (this is the recovery arm, and it replaces the contradictory "digits first" wording above). The live read checks the exact server name and `labels.role`, never `?name=` alone. Re-read the live id immediately before the apply, in the Redis-volume-assert step, and refuse on change.
- D7. `crane`: always install the pinned, sha256-verified binary into a private `mktemp -d` and call it by absolute path (`curl --fail --proto '=https'`); the `command -v crane` shortcut is replaced by an explicit `CRANE_BIN` seam honoured only when `GITHUB_ACTIONS` is unset. `deploy-inngest-image.yml` resolves `crane digest` once and reads the config by digest; the by-tag race is accepted and stated (the webhook carries only the tag).
- D8. Confirm no other replace-job step depends on a broader default `GITHUB_TOKEN` scope than the new job `permissions` (the census and B10 show it); verify before landing.

Observability (observability-coverage-reviewer):

- D9. The `discoverability_test.command` (`bash tests/scripts/lib/inngest-replace-preflight.sh scope`) is not a suite: it reads three local files (`inngest.tf`, `variables.tf`, the ledger JSON), needs no network, `gh` or Doppler, and finishes in under a second; the `tests/scripts/lib/` path is the repo's gate-script home. The Phase 4.7 suite-shaped proxy is argued down here. `scope` derives the repo root from `BASH_SOURCE`, never `GITHUB_WORKSPACE`, and a suite row runs `env -i PATH=/usr/bin:/bin bash <script> scope` expecting `scope=ok`.
- D10. A missing, null or `after_unknown` `server_type` in `scope --plan` is `[instrument-fault]`, never a fallback to the `variables.tf` arch (mutation row: a plan without `after.server_type`).
- D11. Failure mode 5 (first-probe timeout): `alert_route` reads "red dispatch run carrying `::error::liveness gate: no SOLEUR_INNGEST_SERVER_PROBE row...` plus the `betterstack-query` command in the run log"; the existing step already emits that annotation. The bundle writes its verdicts to a `$RUNNER_TEMP` file that `inngest_replace_rehearsal_report` reads; the Dispatch summary says "N interlock(s) WOULD REFUSE a real dispatch" when any fired. The runbook section's first bullet is `gh run view --log` for the `::error::[tag]`, the second `betterstack-query.sh`; no SSH-class command. Whether `inngest_host` can run unattended on a push-apply (so a red birth run pages nobody) is an operator-class question recorded in `decision-challenges.md`.

Test design (test-design-reviewer):

- D12. Every stub (outer `doppler`, `crane config`, `crane auth login`, `curl`) accepts exactly its modelled argv and exits 64 otherwise, writes a refusal log the suite asserts empty, and has one mutation row per selector (`-c dev`, `-p` dropped, `crane manifest`, name query dropped).
- D13. Add wiring rows: the apply-step `if: inputs.plan_only != true` removed (a rehearsal would destroy the host), the bundle step moved after the plan step, the identity call moved after the apply step. Guard 2 rows are rewritten against the heredoc-pair contract (zero pairs, two pairs, a wrong dedent, a stub accepting `-c dev`), plus a must-pass row with exactly six admitted names (`i<6` against `i<=6`) and a must-refuse row with five. The real-tree row derives its expected version and arch from `inngest.tf` and `variables.tf` and compares to the ledger sentence's own capture, instead of hardcoding `v1.53.0 amd64`.
- D14. Guard 4 gets three one-value-differs rows (pin, `before.id`, live), a bare-create row with one live server (must refuse), and Guard 3 gets rows for a substring Env name (`X_INNGEST_CLI_VERSION=`), two `IREF` lines, a non-sha256 digest shape and `1.53.0` without the `v`, plus one row per OLDER and NEWER message branch. The two scenario rows labelled "integration" are unit tests and are relabelled.
- D15. AC verification invocations are the gates' own: `actionlint` and `shellcheck` with their default discovery, the full `terraform-target-parity.test.ts`, and the repo lints with `--changed --base origin/main`; "no operator checklist" becomes a grep for checkbox lines in the PR body. New suites get a `suite-durations.tsv` weight row if they fan out subprocesses.

History (git-history-analyzer):

- D16. Citations: #12722 (2026-11-13) is the provenance of the first-probe liveness gate and the foreign-secret naming in the isolation FATAL; #13153 (2026-12-02) bumped the CLI pin v1.45.1 to v1.53.0; #13531 (2026-12-04) narrows the job-scheduler TLS carve-out in the legal docs; the ledger row 6 scope sentence came from #13544 with its wiring guard in #13479. The id-pin precedent `bastion_replace_identity` came from #13111.
- D17. Files to Edit adds `apps/web-platform/infra/suite-shard-legs.tsv` and `scripts/suite-durations.tsv` (both written by `scripts/regenerate-shard-manifest.py`); expect trivial rebase conflicts with #13671 on the manifests and `terraform-target-parity.test.ts`.
- D18. The ledger edit replaces only the "Nothing refuses a dispatch that boots a build outside this scope (#13535)" clause and keeps the recorded 2026-12-04T05:51:57Z to 08:29:57Z incident window. The job-rationale §plan_only edit also corrects the stale list ("web_host_replace and git_data_host_replace"): `bastion_host_replace` honours it too.

## Refusal Messages: the repair and the transition state

- A refusal's most natural repair must not reopen it. `id-pin-mismatch` prints the pin, the plan id and the live id as data but never a ready-to-paste dispatch command (only the rehearsal summary prints one, so a repaired dispatch needs a fresh read and a fresh typed go for that exact command). `scope-out-of-ledger` says the remedy is the hop-1 re-take and the evidence comment, not editing the sentence; the suite proves the preflight still passes when the sentence is edited to match (the anchor limit named in Guard 1), so the message and the PR review, not the script, carry that line. A `plan_only` dispatch is the natural repair attempt for a refusal: it stops before any apply, so it cannot bypass a destroy refusal, and the downgrade requires `PLAN_ONLY` to equal the string `true` exactly.
- The confirm step is unconditional and pinned exactly by B10, so every `plan_only` dispatch of `inngest-host-replace` must still carry `confirm=REPLACE-INNGEST-HOST` (a rehearsal types the token but cannot destroy: the two apply-side steps, the apply step and the liveness script call, carry `if: inputs.plan_only != true`). The runbook recipe and the `plan_only` and `confirm` input descriptions say so, and the recipe puts `confirm=REPLACE-INNGEST-HOST` immediately after `apply_target=` (the B10 recipe sweep requires that order). Today `plan_only` is silently ignored for this target, so the description edit and the three `if:` guards land in the same commit; a half-applied state would let a dispatch labelled a rehearsal apply for real.
- Transition state: the refusals are written against the state production is in on merge. Measured now: the pin `IREF` is `v1.1.76`, whose tag tree carries `inngest_cli_version = "v1.53.0"` (`git show vinngest-v1.1.76:apps/web-platform/infra/inngest.tf`), the ledger row names v1.53.0 linux amd64, and `variables.tf` derives amd64, so all three comparisons hold on main today and the first post-merge replace is not refused. This is a tag-tree read, not the image config; the runtime `crane config` read is the authority. The `image-version-mismatch` message branches: when the baked version is OLDER than `inngest.tf` it says "wait for the auto-authored pin PR (`inngest-cli.provenance.md` step 7), then re-dispatch"; when NEWER it says the pin was reverted ahead of the image and names the previous-known-good pin section. It never prescribes deleting a tag.

## Test Scenarios

Pyramid layer in brackets; every scenario is `unit` (stubbed executables, parsed YAML) except the two real-file rows marked `integration`.

- Given the real repo, when `scope` runs, then it prints `scope=ok version=v1.53.0 arch=amd64` and exits 0. [integration]
- Given `inngest.tf` at `v1.54.0` and a row naming `v1.53.0`, when `scope` runs, then it exits 1 with `::error::[scope-out-of-ledger]` naming the hop-1 re-take. [unit]
- Given an unreadable or duplicated ledger row, when `scope` runs, then it exits 1 (`scope-ledger-unreadable`). [unit]
- Given a `crane config` Env with `INNGEST_CLI_VERSION=v1.45.1`, when `image` runs, then `[image-version-mismatch]` names both versions. [unit]
- Given the real `cloud-init-inngest.yml` and a names list with an extra name, when `names` runs, then the refusal names exactly that name and prints no value. [integration]
- Given `INNGEST_PREFLIGHT_REHEARSAL=true` and `GITHUB_EVENT_NAME=workflow_dispatch` (D5) and a refusing preflight, when the bundle runs, then each refusal prints as `::warning::would refuse:` and the exit is 0; with it unset, the same input exits 1 with `::error::`. [unit]
- Given a plan with `hcloud_server.inngest` `before.id` 123 and a live read of 124, when `inngest_replace_identity` runs with pin 123, then it refuses (`id-pin-mismatch`). [unit]
- Given the parsed apply workflow, when the wiring rows run, then the bundle step sits after the inherited-done step and before the first terraform step, has no `if`, `continue-on-error`, `shell`, `working-directory` or `uses`, and `inputs.confirm` is still read once. [unit]
- Given the real workflow file, when `wc -c` runs, then it is at most the pre-PR size. [unit]

Post-merge verification (needs the operator's typed go for the exact command; none runs in the work phase): one `plan_only` rehearsal dispatch of `inngest-host-replace` to confirm the summary prints the id and the exact command; no real replace is dispatched by this PR.

## Acceptance Criteria

<!-- founder-stated check: see plan-founder-check.md -->

- [x] AC1: `bash tests/scripts/lib/inngest-replace-preflight.sh scope` prints `scope=ok` on the real tree and exits 0; each of `image` and `names` has a suite row for refuse, must-pass and instrument-fault.
- [x] AC2: every refusal is an `::error::[<tag>]` line and runs before any destroy-capable step: the bundle step precedes the plan step, and the identity check and `scope --plan` run in the plan step, before the apply step. The parsed-YAML wiring rows derive destroy-capable steps (any step whose `run` or reached script holds `terraform apply` or `-replace`) rather than listing names, and assert the apply step is the only one.
- [x] AC3: `inngest_replace_identity` refuses on mismatch, missing pin, two live servers and non-numeric ids, and passes the bare-create recovery arm; `tests/scripts/test-inngest-host-replace-gate.sh` carries the rows.
- [x] AC4: `plan_only=true` with `apply_target=inngest-host-replace` stops before apply and writes the live host id and the exact real-dispatch command to the step summary; the apply step and the liveness script call carry `if: inputs.plan_only != true` (the iid step no longer exists); the `plan_only` input description and the job-rationale §plan_only name the new target.
- [x] AC5: the inline `Resolve the new host's server id` and the inline liveness body are gone; both jobs call `inngest-first-probe-gate.sh`; the replace step keeps the name `Post-replace liveness gate — first probe row on the new iid (#12708)`; `inngest_host` has the birth step and `timeout-minutes: 40`.
- [x] AC6: `deploy-inngest-image.yml` runs the `scope` step before `Trigger deploy via webhook` with `packages: read`; a wiring suite pins it.
- [x] AC7: ledger row 6 no longer says nothing refuses a dispatch; `seo-config-rules.test.ts` (including the new drift row), `lint-encryption-posture.py` and `web-hosts-generic.test.sh` are green.
- [x] AC8: `wc -c .github/workflows/apply-web-platform-infra.yml` after is at most the before value (481,299), recorded in the PR body; `plugins/soleur/test/workflow-file-size.test.ts` green.
- [x] AC9: no step added by this PR reads `inputs.confirm`; B10, B9 and B6 rows of `terraform-target-parity.test.ts` and the two by-name suites (`inngest-host-replace-preflight.test.sh`, `inngest-host-replace-liveness-gate.test.sh`) are green; `git grep` finds no remaining reference to a deleted step name.
- [x] AC10: every new suite is registered by presence and `suite-shard-legs.tsv` is regenerated incrementally; `bash plugins/soleur/test/c4-count-parity.test.sh` is green; the ADR-100 addendum exists.
- [x] AC10b: `actionlint` is clean on both edited workflows, and each new or changed `run:` body passes `bash -c` syntax extraction (never `bash -n` on the YAML); the gate scripts pass `shellcheck`.
  - Measured 2026-12-08: no new finding on any run: body. One new `[events]` finding: actionlint 1.7.7 (the CI pin) still caps workflow_dispatch at 10 inputs, and `expected_inngest_server_id` is the 11th. GitHub raised the cap to 25 on 2025-12-04 (github.blog changelog), and CI's actionlint step fails only on a hang (ci.yml, #7042), so it is recorded, not worked around.
- [ ] AC11: the PR body says `Closes #10544, #13360, #13535, #13663, #13204` and, for #13204, names #13758 as the carrier of the zot half (operator scope row in `decision-challenges.md`), carries the byte delta, and contains no operator checklist.

## Domain Review

**Domains relevant:** engineering, operations

### Engineering (CTO)

**Status:** reviewed
**Assessment:** seven forks and four missed forks ruled by the CTO agent on 2026-12-08 (see `decision-challenges.md`): rehearsal via `plan_only`, id-pin plus live read, `crane config`, zot half deferred, execute the cloud-init `CHKEOF` heredoc body, one bundle script, relocate the liveness body, no #8385 split. Net byte delta must be non-positive.

### Operations (COO)

**Status:** reviewed (planner assessment; no fresh COO spawn)
**Assessment:** the change adds refusals and a read-only rehearsal on an operator-run dispatch surface; no vendor, spend or account change. The operator-facing consequence is one rehearsal dispatch before the typed go.

### Legal, Product, Marketing, Sales, Finance, Support

**Status:** not relevant. The ledger edit rewrites one sentence of an internal, `not-publicly-claimed` row; it changes no published claim and no processing activity, so no CLO read is required (the hop-1 evidence and CLO read for v1.53.0 already exist, #12742 comments 7406037537 and 7406150498). No UI surface (Product/UX gate: none).

**GDPR gate:** no regulated-data surface (no schema, auth flow, API route or personal-data processing is touched; the new reads are secret names and a registry image's build metadata).

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6; this plan fills it.
- The B10 test pins the strict-SSL preflight as the step immediately after the credential load and the confirm step immediately before it. Insert nothing between them; the new bundle goes after the inherited-done step.
- The two by-name suites key on step names. Keep `Post-replace liveness gate — first probe row on the new iid (#12708)` and the #8252 step name byte-identical (the em dash included).
- `cloud-init-inngest.yml` is a Terraform template: the extractor reads it as text and must not assume `${...}` is shell. The awk program's `$0` is not a `${` sequence, so templatefile leaves it alone; the fixture for the second-matching-line mutation row must stay template-safe.
- Aggregating refusals means a rehearsal can show red and yellow together; the verdict block names the first refusing tag first so `gh run view` output stays findable.
- Do not dispatch anything from the work phase. The post-merge rehearsal needs the operator's typed go for the exact command.
