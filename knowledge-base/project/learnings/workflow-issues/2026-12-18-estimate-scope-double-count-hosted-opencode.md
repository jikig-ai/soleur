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

- **Recovery:** separated the 3–5-day OpenRouter production increment from the 5–10-day shared OpenCode residual and labeled 8–15 days as all-in engineering.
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

## Solution

Use a reuse-first estimate with four explicitly separated buckets:

| Bucket | Corrected planning range |
|---|---:|
| Flag-off synthetic prototype | **2–3 engineering days** |
| OpenRouter BYOK increment after shared enablement | **3–5 engineering days** |
| Best-case code/config/CI subset | **1–3 engineering days**, only when all assumptions pass |
| Shared OpenCode production residual | **5–10 engineering days** |
| All-in BYOK engineering from current `main` | **8–15 engineering days** |
| BYOK internal legal/compliance | **3–6 person-days** plus review |
| Model 1 internal legal/compliance | **6–12 person-days** plus specialist review |
| External legal/vendor waiting | Tracked separately; not engineering effort |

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
- Label best-case subsets with every assumption: one write path, pinned-binary compatibility, env-shape gauntlet success, and no proxy or binary bump.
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
