---
module: Development Workflow
title: OpenRouter estimate scope double-counted shared work
category: workflow-issues
date: 2026-12-18
problem_type: workflow_issue
component: development_workflow
symptoms:
  - Initial 8–15 day estimate was presented as OpenRouter-only work
  - Best-case 1–3 day subset was presented as the full production delta
  - External legal waiting was conflated with internal compliance effort
  - Shared custody, egress, and observability work was initially treated as net-new
root_cause: missing_workflow_step
resolution_type: workflow_improvement
severity: medium
status: open
tags: [openrouter, estimates, reuse, byok, workflow]
---

# Troubleshooting: OpenRouter estimate scope double-counted shared work

## Problem

The first OpenRouter effort estimates treated shared hosted-OpenCode capabilities as net-new provider work, then swung to a best-case subset without labeling its assumptions. External vendor waiting was also conflated with internal legal/compliance effort. The corrected model separates provider onboarding, shared production enablement, internal compliance, and external waiting.

## Environment

- Module: Development Workflow / hosted OpenCode provider onboarding
- Stage: brainstorm and pre-plan estimation
- Platform: Linux, OpenCode harness
- Branch: `feat-openrouter-hosted-opencode`
- Evidence ref: `origin/main` at `5a8e1d872440`
- Issue / PR: #14404 / #14403
- Date: 2026-12-18

## Symptoms

- The initial 8–15-day range was presented as OpenRouter-only work.
- A later 1–3-day best case was presented as the full production delta.
- Secure custody, credential delivery, egress, and observability were initially listed as if they required new subsystems.
- “Legal = zero engineering” hid internal compliance work inside an external-waiting statement.

## What Didn't Work

**Attempted Solution 1:** estimate only the route-row and provider-configuration edit.

- **Why it failed:** the hosted route also needs a provider write path, model compatibility evidence, qualification records, and shared customer-production enablement. A route row alone is not a production provider.

**Attempted Solution 2:** treat the merged BYOK framework as either completely absent or completely production-ready.

- **Why it failed:** encrypted custody, leases, launcher env derivation, deny census, egress resolution, and audit shapes are reusable, but the engine is flag-off, customer data is refused, the env-shape approved set is empty, and reviewed egress evidence is empty. “Merged” and “production-enabled” are different states.

**Attempted Solution 3:** use the 1–3-day reuse-first subset as the production estimate.

- **Why it failed:** that subset assumes the existing write path, pinned binary, and env-shape gauntlet all pass without surprises. It excludes provider-specific production evidence and external gates.

**Attempted Solution 4:** describe legal/register work as zero engineering.

- **Why it failed:** vendor waiting contributes zero engineering days, but internal legal analysis, customer disclosures, processing records, and specialist review are real person-day effort.

## Session Errors

**[1] The session-start gate exceeded its 120-second foreground timeout.**

- **Recovery:** allowed the command to complete in the background and read the completed result.
- **Prevention:** use a bounded background invocation for long session maintenance and verify its final output before routing.

**[2] Session-start maintenance deferred 9 tmp-sweep candidates and reported retained quarantine entries.**

- **Recovery:** identified existing trackers #7004 and #8786 instead of filing a duplicate.
- **Prevention:** search existing maintenance trackers before creating follow-ups and keep host cleanup outside unrelated feature branches.

**[3] A broad `git grep` returned a huge minified fixture line.**

- **Recovery:** restricted subsequent searches to exact source and document paths.
- **Prevention:** bound search output and exclude minified fixtures when searching a ref or large tree. The additional skill-instruction proposal was skipped by the operator on 2026-12-18; the existing unbounded-output rule remains the enforcement.

**[4] `worktree-manager.sh --help` exited 1 as an unknown command.**

- **Recovery:** used the script’s printed usage and its documented `help` command form.
- **Prevention:** invoke `worktree-manager.sh help`, not `--help`.

**[5] Passing `origin/main` produced an `origin/origin/main` fetch warning.**

- **Recovery:** verified that the cached ref was the intended latest HEAD (`5a8e1d872440`) before using the worktree.
- **Prevention:** pass the from-branch form expected by the script or verify ref normalization and the resulting HEAD explicitly.

**[6] One legal-agent follow-up used a session ID that was not found.**

- **Recovery:** allowed the original legal assessment to complete and used its returned evidence.
- **Prevention:** copy session IDs exactly and verify the target session before sending a follow-up.

**[7] Early estimates double-counted shared platform work.**

- **Recovery:** separated the 3–5-day OpenRouter production increment from the 5–10-day shared OpenCode residual. The later unique-WBS review added the explicit 2–3-day synthetic package, making 10–18 days the provisional Phases 1–3 range before CTO T25 withdrew it and every component range; 8–15 days remains history only.
- **Prevention:** build a reuse matrix and estimate provider increment, shared enablement, internal compliance, and external waiting in separate buckets. Definition routing and constitution promotion were skipped by the operator on 2026-12-18.

**[8] “Legal = zero engineering” conflated external waiting with internal compliance.**

- **Recovery:** recorded 3–6 internal BYOK person-days and 6–12 Model 1 person-days plus review, with external waiting tracked separately.
- **Prevention:** never use vendor response time as a proxy for internal legal/documentation effort.

**[9] Pencil was initially unavailable.**

- **Recovery:** resumed the same design task when Pencil became connected.
- **Prevention:** check connector availability before declaring a hard-block and resume the existing task when the capability arrives.

**[10] A Pencil helper named `R` collided with the built-in Replace alias.**

- **Recovery:** verified rollback, renamed the helper to `Row`, and replayed the corrected block without a partial design.
- **Prevention:** avoid Pencil built-in aliases such as `R` for helper names and verify the document SHA after every rollback.

**[11] `xdg-open` timed out.**

- **Recovery:** verified the files on disk, supplied exact paths and key screens, and obtained explicit operator approval.
- **Prevention:** when a folder opener fails, verify artifacts independently and provide direct review paths rather than claiming the folder opened.

**[12] The first `git diff --check` did not inspect untracked documents.**

- **Recovery:** staged the intended files and ran `git diff --cached --check`.
- **Prevention:** stage only the intended new files before using the cached diff check for untracked content.

**[13] The initial checkout was a stale detached HEAD.**

- **Recovery:** used `origin/main` for research and created the feature worktree at the verified latest ref.
- **Prevention:** verify HEAD before repository claims or worktree creation; do not treat a stale checkout as current main.

**[14] Premature “Done.”/waiting messages and no-op `true` commands were emitted while work was pending.**

- **Recovery:** continued the actual workflow and used background completion notifications instead of no-op commands.
- **Prevention:** end a turn once with an accurate pending state; never emit completion messages before the deliverable or no-op shell calls while waiting. The additional skill-instruction proposal was skipped by the operator on 2026-12-18; OpenCode’s completion marker remains advisory.

**[15] The push reported 9 pre-existing default-branch Dependabot vulnerabilities.**

- **Recovery:** recorded the report as pre-existing and outside this documentation-only change; Dependabot already tracks it.
- **Prevention:** do not claim a docs PR introduced default-branch vulnerabilities or file a duplicate tracker.

**[16] The YAML validation probe raised `TypeError` because PyYAML parsed the ISO date as `datetime.date`.**

- **Recovery:** reran validation with `yaml.BaseLoader`, which preserves scalars as strings, and obtained `YAML validation: PASS`.
- **Prevention:** normalize date values to strings or use `BaseLoader` before applying string regex checks to YAML scalars.

**[17] Plan context loading found that the learning lacked constitution-required `title`/`category` frontmatter and a date-prefixed filename.**

- **Recovery:** added `title` and `category`, renamed the file to `2026-12-18-estimate-scope-double-count-hosted-opencode.md` with `git mv`, and updated its cross-references.
- **Prevention:** validate learning frontmatter and filename against both compound-capture’s schema and the project constitution before committing; this was fixed inline because it touches only this PR’s documentation.

**[18] The post-rename staging command included the old path and failed with a pathspec error.**

- **Recovery:** kept the rename already staged by `git mv` and staged only the new learning path and the cross-reference file.
- **Prevention:** after `git mv`, stage the destination path only; do not include the vanished source in a subsequent `git add` pathspec.

**[22] Domain review found stale 8–15-day claims and unestimated review/requalification work after the plan added a separate synthetic package.**

- **Recovery:** normalized Phases 1–3 to a provisional 10–18-day unique-package range and recorded exclusions and re-estimation triggers across plan/spec/brainstorm/issue/PR/learning, then CTO T25 withdrew that range and every component range; 8–15 remains labeled history only.
- **Prevention:** re-sweep every effort artifact after each WBS or review-scope change; name review, QA, design, and requalification as explicit estimate buckets rather than assuming they are included.
- **Triage:** corrected inline in this PR; no definition change requested.

**[23] The required design-delta `.pen` creation failed because Pencil MCP was unavailable, `PEN_CLI_KEY` was unset, and Node spawning returned `ENOENT`.**

- **Recovery:** preserved the original baseline, loaded `pencil-setup`, loaded the key from Doppler without printing it, passed the headless dependency check, and confirmed `tools.pencil.read_skill({})` succeeds. The UX lead committed the revised delta at `5f3d3cf0b92c5095f52a24e98215f984be417f95` with final SHA-256 `824033d4fa434c3b8946acec0209dfadfd000e0929a6a10747880786a5cd5b2a`, 11 frames, and 11 PNGs; the original SHA is unchanged.
- **Prevention:** verify connector, Node, and key-name health before authoring; never claim a delta exists without a confirmed save, frame count, SHA, and screenshots. Static images do not certify browser accessibility.
- **Triage:** connector and packaging recovered; the original and current delta are now historical/non-normative/do-not-implement. Operator/CPO review and independent browser verification remain withheld pending OD-02–OD-05 and CLO wording rather than declaring a hard-block.

**[24] The first unauthenticated settings probe printed `307` but exited 28 after timeout.**

- **Recovery:** investigated with a header probe and an exact HEAD probe; the latter returned `307` with exit 0. The plan uses that command only for route liveness, not OpenRouter behavior.
- **Prevention:** never cite a timed-out probe as healthy evidence; record exit status and limit the claim to what the probe measures.
- **Triage:** corrected inline; no definition change requested.

**[25] CTO T1–T8 and the file census materially expanded the WBS after the 10–18-day envelope was published.**

- **Recovery:** initially marked 10–18 days pre-CTO and unconfirmed, then CTO T25 formally withdrew that envelope and every component range. All phases are now UNESTIMATED pending an owner-per-work-package bottom-up estimate; no revised numeric range is approved.
- **Prevention:** re-estimate after binding technical rulings and file census, not before; never carry a headline range forward when the mechanism or file population changes, and never convert file count directly to days.
- **Triage:** corrected inline; final estimate remains an open planning gate.

**[26] The initial file map prescribed running-web-2 hot delivery before infrastructure review.**

- **Recovery:** the Terraform architect rejected that design. Removed the hot-trigger/resource edits and selected coherent image bake plus gated `web_host_replace`, with fresh-boot/probe/parity evidence and honest downtime/rollback. Added a separate one-time-key recovery gate for Phase 4.
- **Prevention:** route running-host configuration and initial-key automation through `engineering/infra/terraform-architect` before finalizing the file map; distinguish no manual SSH from immutable re-provisioning.
- **Triage:** corrected inline; any hot-delivery exception requires a separate written CTO reconciliation.

**[27] CTO readiness review found that the selected replacement job was not yet proof of a healthy boot.**

- **Recovery:** recorded a strict readiness hold. Added the workflow post-apply proof loop, strict host name/id/anchor verdicts, installed-file SHA/mode/owner checks, and skipped-read/identity mutations to the plan; best-effort trails and skipped exit 0 are explicitly insufficient. CTO T25 also withdrew every numeric estimate range.
- **Prevention:** distinguish selecting an existing workflow from proving its current output. Require strict identity/readiness evidence and mutation tests before any apply, and re-estimate after the proof-work scope is known.
- **Triage:** corrected inline in the plan; apply and all numeric estimates remain open gates.

**[28] Both pushes reported nine default-branch Dependabot vulnerabilities.**

- **Recovery:** verified alert #435 is a pre-existing critical Vite advisory (CVE-2026-140097) opened 2026-12-16, while the pushed commits change documentation only and no lockfile. Dependabot already tracks the issue.
- **Prevention:** check alert provenance and diff scope before attributing vulnerabilities to the PR; do not file a duplicate tracker.
- **Triage:** pre-existing and unrelated to this PR.

**[29] Two file operations used the mistyped root `jikog-ai` instead of `jikig-ai` and returned path-not-found errors.**

- **Recovery:** investigated the failed paths, confirmed no file changed, and reran against the exact worktree root `/data/git-repositories/jikig-ai/soleur/.worktrees/feat-openrouter-hosted-opencode`.
- **Prevention:** construct absolute paths from the verified worktree variable rather than copying the repository name manually.
- **Triage:** corrected inline; no definition change needed because the failure was visible.

**[30] A WBS edit assumed a blank separator before W42 and failed to match.**

- **Recovery:** read the current rows, found the actual separators were before W41 and W43, and removed only those blank lines so the package table remains continuous.
- **Prevention:** after a failed exact match, read the local context before retrying rather than assuming the document shape.
- **Triage:** corrected inline.

**[31] Cross-document verification found contradictory duplicate-settlement/delete/residency contracts, stale architecture-review status, missing acceptance links, and a mixed-category estimate headline.**

- **Recovery:** aligned the plan/spec/guards/WBS with T29–T35, restored single owners and contributor links, marked the architecture findings resolved by T26–T39, and labeled 25–46 as an arithmetic checksum while keeping D1–D10 categories separate; CTO subsequently withdrew that checksum and all v2.1 totals.
- **Prevention:** run contract, arithmetic, acceptance-registry, and provenance audits together before every planning commit; distinguish identical idempotent duplicates from ID/payload conflicts and inference eligibility from safe owner lifecycle.
- **Triage:** corrected inline; revised CTO/CFO/plan review remains pending.

**[32] Completion messages were emitted while planning work and validation remained active.**

- **Recovery:** resumed from the checkpoint/background result and continued the actual edits and gates instead of treating the work as done.
- **Prevention:** emit completion only when the deliverable is finished, otherwise give an accurate pending state; never issue no-op waits.
- **Triage:** recurring communication-discipline misstep; the earlier prevention is reaffirmed.

**[33] The first consolidated audit script crashed on a stray loop, and a guessed root Markdown binary path did not exist.**

- **Recovery:** removed the script defect and reran the complete audit to PASS; read `scripts/markdown-lint.sh` and used its pin-verified sibling binary instead of claiming the missing local binary was a lint result.
- **Prevention:** validate verification scripts before trusting their output and use the repository’s pinned invoker/manifests rather than guessed tool paths.
- **Triage:** corrected inline.

**[34] Direct Markdown/YAML checks found extra provenance-table blanks, bare issue/PR URLs, and D9 prose inside the encryption YAML fence with wording that implied D9 execution.**

- **Recovery:** made the provenance table continuous, converted URLs to links, moved the prose outside the fence, and limited D9 to row-content/recovery design while assigning actual ledger edits and failure injection to separately approved D10 work.
- **Prevention:** lint excluded planning documents directly with the pinned binary and parse every YAML fence before every planning commit.
- **Triage:** corrected inline; Markdown/YAML reruns pass on the working tree, with pushed-head recheck pending.

**[35] Live tracker verification found stale label assumptions and a CWV enrollment-contract mismatch.**

- **Recovery:** read both issue bodies and confirmed automated triage labels exist but no `follow-through` label/directive does; recorded that #14417 requests a tracker-named probe while the plan reuses `cwv-field-rum-9178.sh`.
- **Prevention:** verify issue bodies and directives, not only label presence, before claiming enrollment or reuse compliance.
- **Triage:** CTO T42 subsequently selected the shared versioned profile plus issue-required wrapper/suite; #14417 body/plan alignment and enrollment remain pending.

**[36] The first workflow trigger-matrix script treated null YAML event keys as absent and produced unreliable PR/merge counts.**

- **Recovery:** corrected the script to test event-key presence separately from event configuration truthiness, reran it against all 39 combined PR/staged files, and independently read the tenant job’s event/diff branches. Final census: nine main-push workflows/351 rows, four PR workflows/156 rows, four merge-queue workflows/156 rows, zero feature-branch `on.push` matches.
- **Prevention:** distinguish key presence from truthiness and validate census scripts against direct workflow reads before publishing counts.
- **Triage:** corrected inline.

**[37] Two coordinated-revision grep patterns were invalid:** one used unsupported lookahead and another left `{{USER_BRAND_IMPACT}}` unescaped as a regex.

- **Recovery:** investigated both regex errors and reran with supported expressions and a literal placeholder search. Neither failed search changed a file or produced a valid compliance result.
- **Prevention:** validate regex syntax before a compliance sweep and use literal matching for placeholders/braces.
- **Triage:** corrected inline; recorded in `session-state.md` and the consolidated review record.

**[38] One decision-register edit used the mistyped root `jikog-ai` instead of `jikig-ai` and returned file-not-found.**

- **Recovery:** confirmed no file changed and reran against `/data/git-repositories/jikig-ai/soleur/.worktrees/feat-openrouter-hosted-opencode`.
- **Prevention:** construct every absolute path from the verified worktree root rather than copying the repository name manually; this recurs error 29.
- **Triage:** corrected inline; recorded in `session-state.md` and the consolidated review record.

**[39] A follow-up sweep repeated the unsupported-lookahead regex error in three parallel searches.**

- **Recovery:** all three searches failed before returning a valid result and changed no file. Switched the phase/stage check to Python or literal searches and added the missing seven-boundary spec contract found by direct content inspection.
- **Prevention:** do not use lookahead/lookbehind in the repository grep tool; use Python regex or literal matching.
- **Triage:** corrected inline; recorded in `session-state.md` and the consolidated review record.

**[40] `gh workflow view claude-code-review.yml --json name,path,state` failed because this `gh` version does not support `--json` for that subcommand.**

- **Recovery:** no state changed. Used read-only `gh api repos/jikig-ai/soleur/actions/workflows/claude-code-review.yml --jq '{name,path,state}'`, which returned `disabled_manually`.
- **Prevention:** check subcommand capabilities or use the read-only Actions REST endpoint rather than assuming CLI JSON flags.
- **Triage:** corrected inline; recorded in `session-state.md` and the consolidated review record.

**[41] The first structural validator reported 239 rather than 241 non-Phase-0 paths and two unmarked historical totals.**

- **Recovery:** investigation showed the validator excluded paths appearing in both Phase 0 and later PRs, while the declared census counts every applicable population; one learning line also needed an explicit later-withdrawn marker. Fixed the validator to count any non-Phase-0 occurrence, clarified the learning line, and reran with 265 total/241 non-Phase-0/265 provenance rows and zero failures.
- **Prevention:** test census scripts against cross-phase duplicate paths and require explicit historical markers.
- **Triage:** validator and document corrected inline; recorded in `session-state.md` and the consolidated review record.

**[42] Direct 12-file Markdown lint failed on plan list/heading blanks and eight malformed provenance rows.**

- **Recovery:** added required blank lines, repaired trailing pipes without changing the path set, and reran direct lint plus the structural validator with zero findings.
- **Prevention:** run the pin-verified binary directly on excluded planning documents and recheck map/provenance counts after formatting edits.
- **Triage:** corrected inline; recorded in `session-state.md` and the consolidated review record.

**[43] Infrastructure lint flagged plan line 26 because “manually disabled” appeared next to Terraform-apply discussion.**

- **Recovery:** replaced the prose with exact REST enum `disabled_manually` and reran all ten documents with `OK: no human-run infra steps`; no ignore region was added.
- **Prevention:** use exact machine-state enums in census prose and rerun infrastructure lint after workflow-census edits.
- **Triage:** corrected inline; recorded in `session-state.md` and the consolidated review record.

**[44] A two-dot `origin/main` comparison unexpectedly showed deployable files.**

- **Recovery:** verified that `origin/main` advanced independently from merge base `1921819ef80589a824c93931f58918fe2ce57fbf` to `5c27b395cd5dab30b586298fa2d16b107e3fe50c`; the triple-dot committed diff is the earlier 39 KB files and the merge-base-to-worktree population is 40 KB files with an empty deploy pathspec.
- **Prevention:** compute PR populations from the merge base plus staged work, never a two-dot comparison that mixes unrelated main-side changes.
- **Triage:** corrected inline and recorded both populations separately in `session-state.md` and the consolidated review record.

## Solution

Use a reuse-first estimate with explicitly separated buckets:

| Bucket | Withdrawn historical hypothesis — not a current estimate |
|---|---:|
| Flag-off synthetic prototype | **2–3 engineering days** |
| OpenRouter BYOK increment after shared enablement | **3–5 engineering days** |
| Best-case code/config/CI subset | **1–3 engineering days**, only when all assumptions pass |
| Shared OpenCode production residual | **5–10 engineering days** |
| Phases 1–3 engineering | **UNESTIMATED**; CTO T25 withdrew the 10–18-day envelope and every component range, and no revised numeric range is approved |
| BYOK internal legal/compliance | **3–6 person-days** plus review |
| Model 1 internal legal/compliance | **6–12 person-days** plus specialist review |
| External legal/vendor waiting | Tracked separately; not engineering effort |

**2026-12-19 addendum, reaffirmed 2026-12-20:** CTO T25 **withdrew** the 10–18-day envelope and every component range as confirmed estimates. Phases 1–3 are each **UNESTIMATED**, and no revised numeric range is approved. Required method: one owner and unique work package per capability/acceptance criterion, classified as existing unchanged, reuse with adaptation, net-new, or external dependency; estimate adaptation, integration, threat modeling, migrations, positive/negative tests, telemetry, operational evidence, and documentation; count shared suites once and later phases only their deltas; sum unique packages for engineering person-days and derive elapsed schedule from the critical path. Never convert file count directly to days. Design, review, QA/accessibility/browser verification, internal compliance, external waiting, full #9773, triggered requalification, and production rollout evidence are separate estimates; external waiting is elapsed time, not engineering effort. CTO T23 also holds apply until strict post-apply identity/readiness/file/probe checks are wired and mutation-tested. Draft `wbs-estimate.md` v2.1 now computes **99–190 engineering person-days**. Separate rows remain distinct: D1 design 3–5, D2 review 3–5, D3 QA/accessibility/browser 4–7, D4 internal legal/compliance 5–9, D5 rollout evidence 5–10 (D1–D5 subtotal 20–36), and D9 Phase 4 architecture 5–10 person-days. Their **25–46 arithmetic checksum** is not a unified schedule or approved estimate; D6 external waiting, D7 full #9773, D8 requalification, and D10 Model 1 implementation remain UNESTIMATED. CTO/CFO review is pending and no figure changes the UNESTIMATED status. **[SUPERSEDED by the 2026-12-20 final CFO/CTO disposition below.]**

**2026-12-20 final estimate and scope addendum — controlling:** CFO confirmed WBS v2.1’s arithmetic but rejected it as a complete estimate. CTO withdrew **99–190 engineering person-days**, its **15–29 / 59–108 / 25–53** phase sums, and the **25–46** checksum; every numeric range in the historical table and preceding addendum is withdrawn, not a current allowance. WBS v2.2 contains **45 packages and 38 acceptance IDs**, including W44 migration ownership, W45 strict-boot verification, Q05C, and Q12 support readiness. It requires quantity-based assumptions and PR-specific actual recalibration; **no replacement numeric total is approved**. PR B actuals are W01–W06 only, W42 actuals belong to PR C, and `evidence/actuals.md` is the single append-only ledger. Engineering, design, review, QA/accessibility/browser, compliance, external waiting, requalification, rollout, and D9/D10-RQ/D10-IMP estimates remain separate. External-counsel spending is **US$0 for now**. Public financial-claim remediation is reserved **OD-08** and is not silently included.

The final technical addenda also require candidate/validation/inference grants, distinct `credentialId`/`credentialVersion`/`encryptionEnvelopeVersion`/`contentScopeId`, the six-export `opencode.broker.v1` Unix-socket broker, corrected cap arithmetic, no automatic upstream retries, three host-local outbox orderings, W41/W18 independent telemetry/quota paths, and report-only strict proof that never drains rotation. The original and current design artifacts are historical/non-normative/do-not-implement. Reserved decisions **OD-01–OD-13** and fresh revised reviews remain open; no `work` is authorized.

The reusable capabilities are encrypted key storage, tenant-scoped leases, model pass-through, launcher credential derivation, sandbox deny-census generation, the existing gauntlet structure, exact-host egress enforcement, settings eligibility enumeration, and route-decision event shapes.

The OpenRouter-specific residual is provider registration and validation, one key write path, route/model compatibility evidence, provider qualification records, egress/register evidence, and observability fixtures. Shared OpenCode production residuals are not recharged to OpenRouter.

**Code changes:** none in this learning capture; the feature branch contains planning documents, taste-profile reinforcement, and verified design artifacts only.

**Commands and checks used:**

```bash
# Read current evidence rather than the stale detached checkout.
git show origin/main:apps/web-platform/server/opencode-route-config.ts
git grep -n "createOpencodeByokProviderForUser" origin/main -- apps/web-platform/server

# Verify issue and PR state before citing them.
gh issue view 14404 --json number,title,state,body,url
gh pr view 14403 --json number,title,state,isDraft,body,url,headRefName

# Verify design artifact identity and count.
sha256sum knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.pen
find knowledge-base/product/design/hosted-opencode/screenshots -maxdepth 1 -type f -name '*.png' | wc -l

# Check newly staged documents, including previously untracked files.
git diff --cached --check
```

No real credentials or customer data were used.

## Why This Works

1. **Root cause:** the estimate did not begin with a reuse boundary or separate work buckets, so shared capabilities and external waiting were assigned to the wrong scope.
2. **Why the solution works:** each bucket now has an owner and a precondition. Provider onboarding is estimated only after shared enablement; shared residuals are estimated independently; internal compliance is counted as person-day effort; external waiting is elapsed time only.
3. **Underlying issue:** “framework exists” was ambiguous between merged code and production-enabled provider. The corrected model tests the actual consumer path and current deny gates before assigning effort.

## Prevention

- Start estimates with a table of `capability | reused evidence | provider-specific residual | shared residual`.
- Label best-case subsets with every assumption: one write path, pinned-binary compatibility, env-shape gauntlet success, and no proxy or binary bump. CTO T3 later rejected the production env-shape assumption, so that subset is historical only.
- Re-estimate after binding CTO/CLO/IaC rulings and the final file census; route running-host configuration and one-time-key automation through the Terraform architect before publishing effort or delivery paths.
- Separate engineering days, internal legal/compliance person-days, external counsel allowances, and external elapsed waiting.
- Verify current deny gates and the actual consumer path before calling a merged framework production-ready.
- Keep live brainstorm/spec paths stable through planning; defer archival until after ship Phase 6.

## Related Issues

- See also: `../2026-11-05-a-new-tool-was-built-for-a-case-the-existing-one-already-handled-and-the-measurement-method-changed-the-mechanism.md` — composite figures must not double-count overlap.
- See also: `../2026-07-27-instrument-misreports-own-coverage-and-subagent-counts-are-claims.md` — counts and coverage claims must be re-derived.
- Existing maintenance trackers: #7004 and #8786.
- Feature issue / draft PR: #14404 / #14403.
- Brainstorm: `knowledge-base/project/brainstorms/2026-12-18-openrouter-hosted-opencode-brainstorm.md`.
- Spec: `knowledge-base/project/specs/feat-openrouter-hosted-opencode/spec.md`.
- Design verification: `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.md`.
