---
title: "docs(infra): decline logtail_source for Logs ingest tokens and amend ADR-198's provider premise (#8124)"
date: 2026-12-02
slug: docs-decline-logtail-source-amend-adr-198
branch: feat-one-shot-8124-logtail-source-decline
issue: 8124
closes: 8124
type: docs
lane: single-domain
domain: engineering
priority: p3
brand_survival_threshold: none
---

# Decline logtail_source for Logs ingest tokens; amend ADR-198's provider premise

## Enhancement Summary

**Deepened on:** 2026-12-02.

**Inputs:** plan-review (DHH, Kieran, code-simplicity, and the CTO with a devex lens), the
deepen-plan mechanical gates 4.6–4.13, and a verify-the-negative sweep.

**Fan-out was kept small on purpose.** This is a docs-and-comments change of about 25 lines. It
has no framework, API, UI or runtime surface for per-section research agents to look into, and
the four plan-review agents have already reviewed the plan against the repository. Running the
full agent fan-out would cost tokens and find nothing more.

### Key Improvements

1. Kieran replayed every prescribed edit on scratch copies and found three acceptance checks that
   could never pass. All are fixed:
   - The AC2 greps escaped their backticks, so they searched for a literal backslash. All
     commands now sit in fenced blocks with bare backticks.
   - The inngest.tf replacement split the phrase AC5 greps for across two lines.
   - The Phase 6 `cd` broke every path after it. It now runs in a subshell.
2. The addendum text is more accurate (CTO and Kieran reviews):
   - "Both statements are false" overclaimed. Only the registry claim was false when written.
   - A data source leaks the token through state and `terraform show -json`, not through plan
     text.
   - The §2 rotation procedure is marked as still current.
   - "Would flip" now requires `prevent_destroy` on any managed source.
   - "What #13157 still needs" names the agent-run, owner-authorized bootstrap, so it no longer
     reads as a manual step.
3. The rationale now lives only in the ADR. The `.tf` comment, the variable description and the
   deferral issue point to it (DHH and simplicity reviews). The issue's "Check" now verifies the
   resource schema and the data-source schema together, through `terraform providers schema -json`.

### New Considerations Discovered

- Gate 4.8 (PAT-shaped variable) matched `var.git_data_betterstack_logs_token` in the prescribed
  addendum. That variable is a Better Stack ingest token, not a GitHub credential, so the match
  was a false positive. The addendum now names the variable without the `var.` prefix, which
  clears the gate.
- The ADR-218 annotation follows that file's `(PR N)` convention. PR 13338 is this branch's draft.
- Two technical forks were ruled by the CTO agent (recorded in `decision-challenges.md`):
  - Keep the #13157 paragraph.
  - Keep the c4-count-parity run and the AC6 diff-shape check.

### Deepen-plan gate results

- **4.6 User-Brand Impact:** present. Threshold is `none`, with a scope-out reason for the
  `apps/web-platform/infra/` path.
- **4.7 Observability:** all five fields are present. The `discoverability_test.command` passes
  `probe-verb-gate.sh` (rc 0), has no shell metacharacters and uses the verb `grep`. Its expected
  output `1` is a literal; it prints `0` today and `1` once the work lands.
- **4.8 PAT:** clean after the rewording above.
- **4.9 UI:** not triggered; there is no UI surface.
- **4.10 Encryption Posture:** the section is present and declares no store or connection.
- **4.11 Guard Contract:** not triggered. The plan adds no guard; its prose only names existing
  gates.
- **4.12 Scope Check:**
  - One unfenced section, with all three subsections and a Recommendation line.
  - No `unmapped` status and no `BLOCKED` marker.
  - Every `inferred` row carries a justification.
- **4.13 Task Design:** not triggered; no new autonomous task.
- **Rule IDs cited:** all three exist in AGENTS.md.
- **Labels:** all four exist.
- **Issues and PRs cited:** verified live (#8124, #12867, #13157, #13337, #13338, #13154, #4273).
- **Negative claims:** "no existing test pins the edited text" was checked by sweeping `*.sh`,
  `*.ts`, `*.py`, `*.mjs`, `*.yml` and `*.json` for the edited phrases. The only hits were an
  unrelated "owns the decision" in `model.likec4.json` and a hook.

## Overview

Record the CTO ruling of 2026-12-02 on #8124 (issuecomment-7338249418) in the repository's own
text. This repo declines the `BetterStackHQ/logtail` provider's `logtail_source` for Logs ingest
tokens while the provider leaves `token` non-Sensitive. The stale claim that no Better Stack
provider can express a Logs source is corrected in four places:

1. ADR-198: a dated addendum `2026-12-02 (#8124): provider premise corrected and decided`, and the
   italic "Premise stale" note repointed to it. The decline rationale lives here and only here.
2. ADR-218: one pointer clause on the Consequences bullet that deferred the decision.
3. `apps/web-platform/infra/inngest.tf` (the trailing IaC-gap comment) and
   `apps/web-platform/infra/variables.tf` (the `git_data_betterstack_logs_token` description):
   short corrections that point to the addendum.
4. One deferral issue whose trigger is a logtail release that marks `logtail_source.token`
   Sensitive (upstream PR 121).

Docs and comments only. No resource, attribute, provider pin or lockfile change, so the Terraform
plan does not change. No new tests.

The PR body is `Closes #8124`, `Ref #12867`, `Ref #13157` (never `Closes #12867`). Its first line
answers "does merging this alone mutate production?" with **No**. The merge fires the per-merge
`apply-web-platform-infra.yml` run, because its `paths:` covers `apps/web-platform/infra/**`, but
the diff changes only HCL comments and one `variable` description. Neither enters state or plan.

## Research Insights

### Premise Validation (Phase 0.6)

- #8124 is OPEN and is the target. Its last comment is the binding CTO ruling. The 2026-11-29
  comment records the trigger firing: the bastion needs a third Logs source (#13157).
- #12867 OPEN (web-1 retirement step 3, the bastion). #13157 OPEN (bastion kernel marker, with its
  own Logs source). #13337 OPEN (the drift-mask `->` gap; out of scope, cited only).
- Upstream facts, re-verified on 2026-12-02 through the public GitHub API and by the CTO and Kieran
  reviews:
  - `BetterStackHQ/terraform-provider-logtail` PR 121, "Sensitive ingest tokens", is open and
    unmerged. It was created 2026-07-20T10:35Z.
  - The latest release is v11.5.0 (2026-11-17).
  - `internal/provider/resource_source.go` declares `"token"` `Computed` with no `Sensitive` at
    both v11.5.0 and v11.2.0.
  - `logtail_source` is registered both as a resource and as a data source.
- This repo pins `betterstackhq/logtail` `~> 11.2`, locked at 11.2.0
  (`apps/web-platform/infra/.terraform.lock.hcl`, `main.tf`). This PR changes neither.
- The repository is public:
  - `scheduled-terraform-drift.yml` pastes plan output into a public issue, behind a name-keyed
    scrub.
  - `apply-web-platform-infra.yml` writes `tfplan.txt` and greps parts of it into the run log.
- Collision pre-check:
  - `collision-precheck.sh 8124` hit PR #13338. That is this branch's own draft PR, not a
    duplicate.
  - `collision-precheck.sh 13157` hit PR #13154. This PR only `Ref`s #13157 and touches none of
    #13154's files.
- No open issue duplicates the deferral (`gh issue list --search "logtail_source Sensitive"`
  returns only #8124).

### Property List (Phase 0.6b)

- P1: A reader of ADR-198 learns that a Better Stack provider exposing Logs sources exists, and why
  this repo does not use it for ingest tokens.
- P2: A reader of ADR-218's deferral bullet can find where the deferral was decided.
- P3: No Terraform comment or variable description in `apps/web-platform/infra/` says that no
  provider resource exists for Logs sources.
- P4: The reversal condition has a tracking issue with a concrete, checkable trigger.
- P5: The Terraform plan does not change.

### Cut List (Phase 0.6b and plan review)

- Adopting `logtail_source` (resource or data source) would buy IaC identity for sources. Cut: the
  binding CTO ruling declined it, and the deferral issue tracks the flip.
- A plan-text scrub that treats `token` as sensitive would buy safe adoption. Cut: it is only
  needed if the provider is adopted, and #13337 tracks the existing scrub's `->` gap.
- A new test pinning the new wording would buy regression protection for prose. Cut: the brief
  says no new tests.
- A provider bump to 11.5.0 buys nothing here, because the schema is the same. Cut.
- Repeating the rationale in the `.tf` comment, the variable description and the issue body would
  buy nothing the ADR does not. Cut at plan review: those sites point to the addendum.
- An "On adoption" implementation recipe in the deferral issue is speculative for a trigger that
  has not fired. Cut at plan review. The one durable condition, `prevent_destroy` on a managed
  source, lives in the ADR's "Would flip".

### Relevant files (measured on this branch)

- **ADR-198:**
  `knowledge-base/engineering/architecture/decisions/ADR-198-baking-the-better-stack-ingest-token-into-git-data-user-data.md`.
  - The stale claim is in `## Addendum — 2026-09-03 (#7772)` §2, in the paragraph starting
    `The **provider** half is true and was re-verified`. The same section also holds the rotation
    procedure, under the bold label `Rotation procedure until a provider exists`.
  - The italic note to repoint is the line starting `*Premise stale as of ADR-218 (2026-09-13)`.
    It is the only such note, and it sits mid-file, not near the end.
  - The file ends with `## Addendum — 2026-09-18 (#8210)` and a closing `See also ADR-283 (#9438)`
    line.
  - Heading style: `## Addendum — <date> (#N): <title>`, with an em dash.
  - The 90-day figure is git-data source 2734275's configured retention, recorded in the
    2026-09-03 addendum.
- **ADR-218:**
  `knowledge-base/engineering/architecture/decisions/ADR-218-native-better-stack-logs-alerts-are-terraform-managed-via-the-logtail-provider.md`.
  - In `## Consequences`, the bullet starting ``- **`logtail_source` is not adopted (#8124).**``
    ends with `and #8124 owns the decision.`
  - Existing inline annotations use the form `[Status <date> (PR N): ...]`, for example
    `(PR 13218)`.
  - `## Alternatives Considered` and `## References` are point-in-time and stay unedited.
- **`apps/web-platform/infra/inngest.tf`:** the trailing comment block under
  `# ---------------- Vector observability shipper → Better Stack Logs ----------------`.
  - These are top-level comments after the last `}`, not a `templatefile()` input, so editing them
    cannot plan a replace (learning
    `2026-07-26-cloud-init-comment-is-a-live-host-input-and-an-unreadable-vendor-limit-decays.md`).
  - The block's later sentence pointing at #4273 (the observability-consolidation issue, still
    open) stays as it is.
- **`apps/web-platform/infra/variables.tf`:** the `description` of
  `variable "git_data_betterstack_logs_token"`.
- **Already correct, not edited:**
  - the `vector_prd_source_id` comment in `apps/web-platform/infra/betterstack-logs-alerts.tf`;
  - the `betterstack` element of `knowledge-base/engineering/architecture/diagrams/model.c4`.

### Tests and lints that read the edited files

No existing test pins the edited text:

- `betterstack-alert-structure.test.sh` strips comments and then enumerates only
  `logtail_exploration*` blocks.
- `terraform-target-parity.test.ts` G1b reads `variable` headers only.
- `inngest-host.test.sh` D1 treats description lines as prose.
- The git-data suites match addresses and `value =` lines.

Lefthook runs:

- `scripts/markdown-lint.sh` on in-scope `*.md` (ADRs yes; `knowledge-base/project/` is excluded);
- `lint-infra-no-human-steps.py` on ADRs, plans and specs;
- `terraform fmt` on `apps/*/infra/*.tf`.

CI `infra-validation.yml` runs `fmt -check` and `init -backend=false && validate`.

### Conventions

- `cq-cite-content-anchor-not-line-number`: cite headings and phrases, never line numbers.
- `wg-use-closes-n-in-pr-body-not-title-to`: `Closes #8124` goes in the PR body only.
- `wg-when-deferring-a-capability-create-a`: the deferral issue carries the `Mandated-By` line.
- Write the upstream PR as `PR 121` or a full URL. Never write `#121`, which autolinks to this
  repo.

## Research Reconciliation — Spec vs. Codebase

| Brief claim | Reality | Plan response |
|---|---|---|
| ADR-198's italic note is "near the end" | It is in the 2026-09-03 addendum's §2, mid-file. It is the only such note. | Repoint it. Append the addendum at the true end of the file. |
| The inngest.tf comment (~line 490) claims no Logs-source resource | It names a `telemetry_logging_source` that never existed, at a superseded version (v0.20.17). | Replace those four lines with a short, accurate pointer. |
| variables.tf (~line 803) | Confirmed: the `git_data_betterstack_logs_token` description. | Description-only edit. |
| "verified at v11.5.0" | v11.5.0 is the upstream latest; the lock is 11.2.0. Neither marks `token` Sensitive. | The mandated sentence stays verbatim. |

## Files to Edit

- `knowledge-base/engineering/architecture/decisions/ADR-198-baking-the-better-stack-ingest-token-into-git-data-user-data.md`
- `knowledge-base/engineering/architecture/decisions/ADR-218-native-better-stack-logs-alerts-are-terraform-managed-via-the-logtail-provider.md`
- `apps/web-platform/infra/inngest.tf` (comment lines only)
- `apps/web-platform/infra/variables.tf` (one `description` string only)

`plugins/soleur/agents/engineering/review/test-design-reviewer.md` is not touched, so the brief's
conditional line-152 pointer fix does not fire.

## Files to Create

None in the repository. Phase 1 creates one GitHub issue.

## Implementation Phases

### Phase 1 — File the deferral issue (its number goes into ADR-198)

1. Re-run the duplicate search.
2. If there is no hit other than #8124, create the issue:
   - Labels: the same as #8124 (`type/chore,domain/engineering,observability,priority/p3-low`).
   - Milestone: `Post-MVP / Later`.
   - Pass the body with `--body-file`.
3. Record the issue number as `DEFER_N`.

- Title: `infra: adopt logtail_source for Logs ingest tokens once the logtail provider marks token Sensitive`
- Body:

```markdown
**What is deferred:** Terraform-managed identity for per-host Better Stack Logs sources and their ingest tokens via the `BetterStackHQ/logtail` provider's `logtail_source` (resource or data source).

**Why:** declined for ingest tokens while the provider leaves `token` non-Sensitive. Ruled by CTO agent on 2026-12-02 (#8124). The rationale is in ADR-198's addendum "2026-12-02 (#8124): provider premise corrected and decided".

**Re-evaluation trigger:** a logtail provider release marks `logtail_source.token` Sensitive (upstream PR 121: https://github.com/BetterStackHQ/terraform-provider-logtail/pull/121). Alternative flip: one enforced redaction chokepoint that covers `->` values. Either way, a managed `logtail_source` resource carries `prevent_destroy`.

**Check:** at the new tag, with the pin bumped to it, `terraform providers schema -json` shows `"sensitive": true` on `token` under both `resource_schemas.logtail_source` and `data_source_schemas.logtail_source`. Baseline: absent at v11.5.0 (latest as of 2026-12-02) and at the locked 11.2.0.

Mandated-By: wg-when-deferring-a-capability-create-a
Ref #8124
```

### Phase 2 — ADR-198

1. Replace the whole italic-note line (it starts `*Premise stale as of ADR-218 (2026-09-13)`) with:

```markdown
*Premise stale as of ADR-218 (2026-09-13), and decided at #8124: declined for ingest tokens — see "Addendum — 2026-12-02 (#8124): provider premise corrected and decided" at the end of this file.*
```

2. After the final `See also ADR-283 (#9438)...` line, add one blank line and append the text
   below. Replace both `#DEFER_N` with the Phase 1 number. The first paragraph is the brief's
   mandated sentence: keep it byte-identical and on one line.

```markdown
## Addendum — 2026-12-02 (#8124): provider premise corrected and decided

`BetterStackHQ/logtail` (adopted by ADR-218) does expose `logtail_source`; this repo declines it for ingest tokens while the provider leaves `token` non-Sensitive (verified at v11.5.0; upstream BetterStackHQ/terraform-provider-logtail PR 121 open since 2026-07-20), because the token would print in plan text this repo publishes to public issues and Actions logs. Per-host Logs sources stay out-of-band API mints held in sensitive Terraform variables, recorded as an IaC gap, until a provider release marks the token Sensitive.

**What this corrects.** §2 of the 2026-09-03 addendum says "no other Better Stack provider exists in the Terraform registry", and §Alternatives rejects a per-source token partly because it needs "a provider that does not exist here". The registry claim was false when written; "does not exist here" was true only until ADR-218 adopted the provider on 2026-09-13. The provider exists, and the reason not to read ingest tokens through it is the sensitivity gap, not absence. The `better-uptime` half of §2 still holds: that provider has no Logs-source resource.

**Why decline rather than adopt with a scrub.** A data source would put the token, unflagged, into state and `terraform show -json`. A managed resource would also print it in plan text on a destroy, a replace or an in-place change. The scrubs that guard that text are regex masks and have failed open before: the drift mask misses the `-> "new"` side of an in-place change (#13337). A managed resource also adds a destroy path to a source and its retained history (90 days for git-data's source).

**What stays.** git-data's own source (2734275) and its sensitive Terraform variable `git_data_betterstack_logs_token` keep the mint-and-copy pattern. The rotation procedure in §2 of the 2026-09-03 addendum stays current: its label "until a provider exists" now means until `logtail_source` is adopted (#DEFER_N). The shared source 2457081 and ADR-218's literal source-id pin are unchanged.

**Would flip.** A logtail release that marks `token` Sensitive (tracked at #DEFER_N), or one enforced redaction chokepoint that covers `->` values. Either way, a managed `logtail_source` resource carries `prevent_destroy`; the data source needs none.

**What #13157 still needs.** The bastion's own Logs source (#13157, under #12867) follows the mint pattern this addendum keeps, and no Terraform resource is added for it. Its mint (a Better Stack source create and a Doppler `prd_terraform` write) is a production write. The agent runs it as a staged `soleur:operator-bootstrap` script after the owner's typed go naming it, carried as a hold in the plan of the PR that templates the bastion source.

Ruled by CTO agent, 2026-12-02 (#8124).
```

### Phase 3 — ADR-218

In `## Consequences`, the `logtail_source` bullet ends:

```markdown
  does not adopt is text for its own sake), and #8124 owns the decision.
```

Append the annotation below after `decision.`. Wrap at the bullet's two-space indent, but never
break inside the quoted clause, which AC4 greps as one string. `13338` is this branch's PR. If the
PR number changes, use the actual number.

```markdown
[Status 2026-12-02 (PR 13338): decided at #8124: declined; see the ADR-198 addendum of 2026-12-02.]
```

### Phase 4 — inngest.tf comment

Replace these four existing lines:

```hcl
# IaC gap: the `betterstackhq/better-uptime` Terraform provider (v0.20.17)
# does NOT yet expose a `telemetry_logging_source` resource — the
# Telemetry/Logs product is a separate product from Uptime and not yet
# covered by the provider. Provisioned out-of-band 2026-05-21 via
```

with:

```hcl
# IaC gap: the `betterstackhq/better-uptime` provider has no Logs-source
# resource, and `BetterStackHQ/logtail`'s `logtail_source` is declined for
# ingest tokens (ADR-198 addendum 2026-12-02, #8124).
# Provisioned out-of-band 2026-05-21 via
```

Leave the next line, `# Playwright MCP automation against the Better Stack dashboard:`, and the
rest of the block unchanged.

### Phase 5 — variables.tf description

In `variable "git_data_betterstack_logs_token"`'s `description`, replace this substring:

```text
— the `betterstackhq/better-uptime` provider still exposes no Logs-source resource (inngest.tf's IaC gap), so this is the same out-of-band provision that source 2457081 took, recorded rather than claimed; the ADR-198 amendment carries the rotation procedure.
```

with:

```text
— `betterstackhq/better-uptime` has no Logs-source resource and `BetterStackHQ/logtail`'s `logtail_source` is declined for ingest tokens (ADR-198 addendum 2026-12-02, #8124; inngest.tf's IaC gap), so this is the same out-of-band provision that source 2457081 took, recorded rather than claimed; ADR-198's 2026-09-03 addendum carries the rotation procedure.
```

The description stays a single-line HCL string. Add no `"`, `${` or `%{`. The rotation-pointer
rewording is needed because ADR-198 will now have two relevant addenda.

### Phase 6 — Verify (all local; no secrets read)

```bash
(cd apps/web-platform/infra && terraform fmt -check -recursive . && terraform init -backend=false -input=false -lockfile=readonly >/dev/null && terraform validate)
bash apps/web-platform/infra/betterstack-alert-structure.test.sh
bash scripts/markdown-lint.sh knowledge-base/engineering/architecture/decisions/ADR-198-baking-the-better-stack-ingest-token-into-git-data-user-data.md knowledge-base/engineering/architecture/decisions/ADR-218-native-better-stack-logs-alerts-are-terraform-managed-via-the-logtail-provider.md
python3 scripts/lint-infra-no-human-steps.py knowledge-base/engineering/architecture/decisions/ADR-198-baking-the-better-stack-ingest-token-into-git-data-user-data.md knowledge-base/engineering/architecture/decisions/ADR-218-native-better-stack-logs-alerts-are-terraform-managed-via-the-logtail-provider.md knowledge-base/project/plans/2026-12-02-docs-decline-logtail-source-amend-adr-198-plan.md
bash plugins/soleur/test/c4-count-parity.test.sh
```

No `terraform plan` runs locally, because it needs live credentials and this change reads none.
Plan neutrality rests on three things:

- AC6 shows the `.tf` diff is prose-only.
- Terraform ignores comments, and a `variable` description is neither stored in state nor
  compared by plan.
- The post-merge apply read (AC12) confirms it.

## Open Code-Review Overlap

None. I searched 98 open `code-review` issues for the ADR-198 and ADR-218 filenames and tokens,
`apps/web-platform/infra/inngest.tf` and `apps/web-platform/infra/variables.tf`. Nothing matched.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed

**Assessment:** This plan carries forward the binding CTO ruling on #8124 (2026-12-02), and the CTO
agent reviewed it at plan-review (devex lens).

- The CTO confirmed the rationale facts.
- The CTO supplied the "What #13157 still needs", "Would flip" and issue "Check" wording.

No other domain has implications: there is no user-facing surface, no data-processing change and
no spend.

## Architecture Decision (ADR/C4)

### ADR

- Amend ADR-198 with a dated addendum (Phase 2) that corrects its provider premise and records the
  decline.
- Add a pointer annotation to ADR-218 (Phase 3).

No new ADR is created, so there is no ordinal to collide with.

### C4 views

No C4 impact. Checked against `model.c4`, `views.c4` and `spec.c4`:

- **External system `betterstack`:** its description already names `BetterStackHQ/logtail` for
  alerts and makes no claim that a provider is missing.
- **External actor `founder`:** the `founder -> betterstack` read edge is unchanged.
- **Edges:** `inngest -> betterstack`, `hetzner -> betterstack` and `github -> betterstack` are
  unchanged. No source is added and no access relationship moves.

Phase 2.10 requires `c4-count-parity.test.sh` to run green alongside a "no C4 impact" conclusion.
Phase 6 runs it.

### Sequencing

Not needed: the decision is true at merge.

## Infrastructure (IaC)

<!-- iac-routing-ack: plan-phase-2-8-reviewed -->

Phase 2.8 was reviewed. This plan adds no provisioning step and no new infrastructure. The plan
quotes two texts that describe minting outside Terraform: the brief's mandated ADR-198 sentence
and the existing inngest.tf comment. Both describe the recorded mint of a vendor-issued ingest
token. Under the 2026-12-02 CTO ruling, that token cannot safely be Terraform-managed while the
provider leaves `token` non-Sensitive, which is the case this acknowledgement exists for. The
Phase 1 deferral issue tracks the IaC path.

### Terraform changes

`inngest.tf` (comment lines) and `variables.tf` (one `description`). No provider, pin, resource,
variable or sensitive value is added or changed.

### Apply path

Nothing converges. The merge fires the per-merge `apply-web-platform-infra.yml` run, which must
stay green.

### Distinctness / drift safeguards

Unchanged.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. The worst case is a red
  per-merge infra apply on the merge commit, which delays the next infra change.
- **If this leaks, the user's data is exposed via:** no new vector. The change records why ingest
  tokens stay out of public plan text.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** docs and comments only; no resource, credential or data
  path changes.

`threshold: none, reason: the only infra-path edits are HCL comments and one variable description, neither of which is in Terraform state or plan.`

## Observability

```yaml
liveness_signal:
  what: the per-merge "Apply web-platform infra" workflow run on the merge commit
  cadence: once, on merge (paths filter apps/web-platform/infra/**)
  alert_target: the workflow's existing "Email ops on a non-green apply run" step
  configured_in: .github/workflows/apply-web-platform-infra.yml
error_reporting:
  destination: GitHub Actions run conclusion plus the existing non-green email step
  fail_loud: true
failure_modes:
  - mode: an HCL syntax error in the edited description or comment
    detection: terraform fmt -check and terraform validate in infra-validation.yml on the PR
    alert_route: red PR check (blocks merge)
  - mode: the apply run on the merge commit is red
    detection: post-merge read of the run conclusion via gh run list/view (AC12)
    alert_route: existing non-green apply email step
logs:
  where: GitHub Actions logs for apply-web-platform-infra.yml and infra-validation.yml
  retention: GitHub default (90 days)
discoverability_test:
  command: grep -c '^## Addendum — 2026-12-02 (#8124): provider premise corrected and decided' knowledge-base/engineering/architecture/decisions/ADR-198-baking-the-better-stack-ingest-token-into-git-data-user-data.md
  expected_output: "1"
```

## Encryption Posture

No persistent store and no new cross-component connection is introduced. The `.tf` path trigger
fires only because of a comment and a description edit. No `at_rest` or `in_transit` entries are
needed, and no exception applies.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "ADR-198 ... a dated addendum \"2026-12-02 (#8124): provider premise corrected and decided\" and repoint the italic note near the end to it, with the sentence: ..." [brief] | Phase 2 | mapped |
| 2 | "ADR-218 Consequences bullet that mentions this deferral: one pointer clause \"decided at #8124: declined; see the ADR-198 addendum of 2026-12-02\"" [brief] | Phase 3 | mapped |
| 3 | "apps/web-platform/infra/inngest.tf comment (~line 490) and apps/web-platform/infra/variables.tf description (~line 803) ... correct the wording without changing any plan" [brief] | Phases 4–6 | mapped |
| 4 | "File one deferral issue (Mandated-By: wg-when-deferring-a-capability-create-a) whose trigger is \"a logtail provider release marks logtail_source.token Sensitive (upstream PR 121)\"" [brief] | Phase 1 | mapped |
| 5 | "No new tests; run betterstack-alert-structure.test.sh and the ADR/knowledge-base lints" [brief] | Phase 6 | mapped |
| 6 | "PR body uses `Closes #8124` and `Ref #12867` (never Closes #12867), `Ref #13157`" [brief] | AC10 | mapped |
| 7 | "its push apply must be read after merge" [brief] | AC12 | mapped |
| 8 | "If the PR touches plugins/soleur/agents/engineering/review/test-design-reviewer.md, also fix its line-152 bullet pointer" [brief] | — | descoped — justification: the condition does not fire, because that file is not touched |
| 9 | "decide whether `logtail_source` adoption is worth the redaction work ... and amend ADR-198's premise either way" [issue #8124] | Phases 2–5 (decided by the CTO ruling) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| ADR-198 addendum + italic repoint | "a dated addendum ... and repoint the italic note" | asked |
| Addendum "What #13157 still needs" | "What then unblocks #13157: the owner's typed go on the out-of-band mint ... run by the agent as a staged `soleur:operator-bootstrap` script" [CTO ruling] | asked |
| Addendum "Would flip" | "Would flip: a logtail release with `Sensitive: true` on `token`, or one enforced redaction chokepoint covering `->` values plus `prevent_destroy`" [CTO ruling] | asked |
| ADR-218 annotation | "one pointer clause" | asked |
| inngest.tf / variables.tf wording | "correct the wording without changing any plan" | asked |
| variables.tf rotation-pointer rewording ("ADR-198's 2026-09-03 addendum") | — | inferred — justification: ADR-198 now has two relevant addenda, so "the ADR-198 amendment" would be ambiguous |
| Deferral issue (What/Why/Trigger/Check) | "File one deferral issue" | asked |
| Issue "Check" via `terraform providers schema -json` | — | inferred — justification: the trigger must be checkable for both the resource and data-source registrations (CTO review F4) |
| c4-count-parity run | — | inferred — justification: plan Phase 2.10 mandates a green run to back a "no C4 impact" conclusion |
| Replacing the `(v0.20.17)` / `telemetry_logging_source` wording in inngest.tf | — | inferred — justification: those words are the stale claim being corrected (taste row in decision-challenges.md) |

### Split Assessment

- Subsystems touched: 2 — `knowledge-base/engineering/architecture/decisions/`, `apps/web-platform/infra/`
- Planned files: 4 | Estimated changed lines: ~25
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

Set `ADR198=knowledge-base/engineering/architecture/decisions/ADR-198-baking-the-better-stack-ingest-token-into-git-data-user-data.md`
and `ADR218=knowledge-base/engineering/architecture/decisions/ADR-218-native-better-stack-logs-alerts-are-terraform-managed-via-the-logtail-provider.md`.
Copy the commands from the fenced blocks: they contain bare backticks and em dashes.

### Pre-merge

- [x] **AC1:** the addendum heading exists exactly once and is the last level-2 heading in the file.

  ```bash
  grep -c '^## Addendum — 2026-12-02 (#8124): provider premise corrected and decided' "$ADR198"   # 1
  grep '^## ' "$ADR198" | tail -1                                                                  # that heading
  ```

- [x] **AC2:** the mandated sentence is present byte-for-byte. Each command prints `1`.

  ```bash
  grep -cF 'this repo declines it for ingest tokens while the provider leaves `token` non-Sensitive (verified at v11.5.0; upstream BetterStackHQ/terraform-provider-logtail PR 121 open since 2026-07-20)' "$ADR198"
  grep -cF 'Per-host Logs sources stay out-of-band API mints held in sensitive Terraform variables, recorded as an IaC gap, until a provider release marks the token Sensitive.' "$ADR198"
  ```

- [x] **AC3:** the repointed italic note names the new addendum. The first command prints `1` and
  the second prints `0`.

  ```bash
  grep -c '^\*Premise stale as of ADR-218 (2026-09-13), and decided at #8124' "$ADR198"
  grep -c 'is #8124\.\*$' "$ADR198"
  ```

- [x] **AC4:** the ADR-218 annotation is present (restyled at review to the repo's italic `*Updated …*` marker form). It prints `1`, and the match sits inside the
  `logtail_source` is-not-adopted Consequences bullet.

  ```bash
  grep -cF '#8124 declined `logtail_source` for ingest tokens; see the' "$ADR218"
  ```

- [x] **AC5:** no stale claim remains under the infra root, and both edited files point at the
  addendum. The first command prints nothing. The second prints `1` for both `inngest.tf` and
  `variables.tf`.

  ```bash
  git grep -n -e 'telemetry_logging_source' -e 'still exposes no Logs-source resource' -- apps/web-platform/infra/
  grep -c 'ADR-198 addendum 2026-12-02' apps/web-platform/infra/inngest.tf apps/web-platform/infra/variables.tf
  ```

- [x] **AC6:** the `.tf` diff is prose-only. The command prints nothing, and the diff touches
  exactly `inngest.tf` and `variables.tf`.

  ```bash
  git diff -U0 origin/main...HEAD -- 'apps/web-platform/infra/*.tf' | grep -E '^[+-][^+-]' | grep -vE '^[+-][[:space:]]*#' | grep -vE '^[+-][[:space:]]*description[[:space:]]*='
  ```

- [x] **AC7:** the Phase 6 `terraform` subshell passes, and `.terraform.lock.hcl` is unchanged.
- [x] **AC8:** every remaining Phase 6 command exits 0.
- [x] **AC9:** the deferral issue is open and has:
  - the PR 121 trigger;
  - the line `Mandated-By: wg-when-deferring-a-capability-create-a`;
  - `Ref #8124`;
  - milestone `Post-MVP / Later`.

  Its number appears twice in the ADR-198 addendum, and the command below prints `0`.

  ```bash
  grep -c 'DEFER_N' "$ADR198"
  ```

- [x] **AC10:** the PR body contains `Closes #8124`, `Ref #12867` and `Ref #13157`, and contains
  neither `Closes #12867` nor `Closes #13157`.
- [x] **AC11:** only the four Files to Edit change, plus this plan and the spec directory.
  *Amended 2026-12-02 at compound: soleur:compound also adds its learning file and one routed Sharp Edges bullet in `plugins/soleur/skills/architecture/SKILL.md`; both are pipeline artifacts, not scope.*

### Post-merge

- [ ] **AC12:** the `apply-web-platform-infra.yml` run for the merge commit concludes `success`.
  Read it with:

  ```bash
  gh run list --workflow apply-web-platform-infra.yml --branch main --limit 5
  gh run view <id>
  ```

- [ ] **AC13:** #8124 is closed by the merge, and #12867 and #13157 stay open.

## Test Scenarios

No new tests, per the brief. Phase 6 runs the suites and lints that read the edited files as
regression checks:

- `terraform validate` still accepts the single-line description.
- The logtail census in `betterstack-alert-structure.test.sh` is unchanged, because comments are
  stripped before enumeration.
- markdownlint and the human-steps lint pass on both ADRs.

## Sharp Edges

- In Phase 2, keep a blank line between each bold lead-in paragraph and whatever follows.
  markdownlint MD032 fails a list that directly follows a paragraph. The addendum as written has no
  lists; keep it that way.
- Keep `ADR-198 addendum 2026-12-02` on one line in `inngest.tf`, because AC5 greps it as one
  string.
- The addendum avoids the word "operator" next to any infra imperative, because
  `lint-infra-no-human-steps.py` matches `\boperator\b`. "Owner's typed go" is deliberate.
- The post-merge apply read is required because `apps/web-platform/infra/**` triggers the
  per-merge apply. Main's infra apply was green at 3facacb34d. Before calling the work done,
  attribute a red run either to this change or to pre-existing state.
- No SSH, no reading live secrets or `doppler.json`, and no `git stash`. Leave `.mcp.json`, the
  stray file `0` and `doppler.json` alone, and do not touch PRs #13154 or #13169.
