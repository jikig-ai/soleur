---
title: "docs: record that the CI SSH key target moves with the jump flip (#12867)"
date: 2026-12-10
slug: docs-ci-key-moves-with-jump-flip
branch: feat-12867-ci-key-target
issue: 12867
type: docs
lane: single-domain
brand_survival_threshold: none
---

# docs: record that the CI SSH key target moves with the jump flip (#12867)

## Overview

Epic #12867 was read as four dialer PRs, the fourth being a "CI key target" PR under ADR-327's
"CI dial change" condition. Research showed that PR has no change to make, and the CTO ruled it
does not exist. This branch instead lands a docs-only correction so no later session plans it:

1. One sentence in ADR-327, after the "CI dial change" bullet, saying the CI SSH key target moves
   with `local.jump_holder` (the J-b2 flip), that no separate CI-key PR exists, and that web-1's
   remaining CI destinations leave in step 7 (#12871).
2. The stale provisioner count on the `github -> tunnel` edge in `model.c4` (28 -> 29), which the
   2026-12-06 DRIFT note above it already flags.

No Terraform, workflow, script or host change. Ref #12867 #9421 #12008 #13489 #13504 (never Closes).

## Research Insights

### Premise Validation (2026-12-10)

- Every CI SSH dial goes through the `ssh.` tunnel to `local.jump_holder`
  (`apps/web-platform/infra/tunnel.tf`, `jump_holder = "web-1"`, on main and on J-b1 #13763) via
  `.github/actions/cf-tunnel-ssh-bridge`. Callers: `apply-web-platform-infra.yml` (apply job,
  `vector_redeliver`), `apply-deploy-pipeline-fix.yml`, `git-data-cutover.yml`,
  `workspaces-luks-cutover.yml`, `workspaces-luks-verify.yml`, `jump-dial-probe.yml`.
- J-b2 (one line, `jump_holder = "bastion"`, per the J-b plan on `origin/feat-12867-jump-b-flip`)
  moves every CI first hop at once.
- The bastion already accepts the CI key on main: `bastion.tf` `jump_authorized_key =
  local.ci_ssh_pubkey`; `bastion-cloud-init.yml` authorized_keys line for `soleur-jump`.
- What still names web-1 after J-b2 is web-1's own configuration: its SSH provisioners
  (`server.tf`, `workspaces-luks.tf`), the workflow literals `WEB_HOST_PRIVATE_IP: "10.0.1.10"`
  (`git-data-cutover.yml`, `workspaces-luks-cutover.yml`, `workspaces-luks-verify.yml`) and
  `CUTOVER_HOSTS` (`cutover-inngest.yml`), and `terraform_data.root_authorized_keys`
  (`ci-ssh-key.tf`). ADR-327's "Sole path" bullet already assigns web-1's CI key removal to
  step 7.
- Count: `server.tf` holds 29 `terraform_data` resources with an SSH `connection` block (measured
  with a Python block split on `resource "terraform_data"`), matching
  `web-host-provisioner-parity.test.sh` `FLOOR_RESOURCES = 29`.

### Property List

- P1: A reader of ADR-327 learns that the CI SSH key target moves with the jump holder and that no
  fourth dialer PR exists.
- P2: The `github -> tunnel` edge states the provisioner count the parity test pins.

### Cut List

- Separate CI-key dialer PR -> P1 -> discharged by J-b2 (CTO ruling A).
- Re-pointing the three workflow literals before step 7 -> no property -> they target web-1 itself,
  which step 7 retires (CTO ruling B).

## Rulings this plan follows

- A. Ruled by CTO agent, 2026-12-10: there is no fourth "CI key target" dialer PR; J-b2
  (`jump_holder = "bastion"`) is the CI dial move, so ADR-327's "CI dial change" condition applies
  to J-b2, and to any later PR that changes what CI dials, on top of the jump conditions it already
  carries.
- B. Ruled by CTO agent, 2026-12-10: the places CI still dials web-1 directly go to step 7 (#12871)
  as explicit scope items, not to a PR before step 7; ADR-327, the #12867 body, the C-a plan row
  and #12871 each get wording so no session plans the phantom PR again.
- D. Ruled by CTO agent, 2026-12-10: delete the skeleton plan and keep this branch as a docs-only
  correction PR (ADR-327 sentence plus the `model.c4` count fix), which makes no production change
  and so needs no re-read under ADR-327's "No re-read" clause.
- Owner choice, 2026-12-10: "Drop it, docs PR" (session question on the USER-CHALLENGE).

## Files to Edit

- `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`
  — one sentence after the "CI dial change" bullet.
- `knowledge-base/engineering/architecture/diagrams/model.c4` — `github -> tunnel` edge count 28 -> 29
  (28 plus the probe), naming `disk_monitor_install_web2`; append a resolution line to the
  2026-12-06 DRIFT note (append-only, the note itself stays).

## Out-of-branch acts (same session, owner-approved option)

- Comment on #12867 recording ruling A and the PR list (J-a, J-b1, J-b2, J-c, C-a, C-b).
- Comment on #12871 naming the four web-1 literals and the parity-check extension
  (`web-hosts-generic.test.sh` covers only the plural `WEB_HOST_PRIVATE_IPS`).
- C-a plan row "CI key target" on branch `feat-12867-connector-registry-pr`: status "discharged by
  J-b2 (Ruled by CTO agent, 2026-12-10); no fourth dialer PR".

## Open Code-Review Overlap

None. Open `code-review` issues (limit 200) were searched for both file paths on 2026-12-10; no body names either.

## User-Brand Impact

**If this lands broken, the user experiences:** nothing; the diff is two documentation files.
**If this leaks, the user's data / workflow / money is exposed via:** nothing; no credential, host
or route changes.
**Brand-survival threshold:** none
- threshold: none, reason: docs-only edits to an ADR and a C4 description string; no code, infra or
  data path changes.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-327 (append one sentence under the dated condition list); no new ADR.

### C4 views

`model.c4` `github -> tunnel` description only: count corrected to the parity-test figure. No
element, actor or relationship is added or removed: the CI runner (`github`), the tunnel, the
bastion and web-1 are already modeled, and the `github -> bastion` edge already exists. Run
`apps/web-platform/test/c4-code-syntax.test.ts`, `c4-render.test.ts` and
`plugins/soleur/test/c4-count-parity.test.sh` after the edit.

### Sequencing

Lands before J-b2; J-b2 stays a one-line flip.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — documentation correction.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Then plan the CI key target PR (the fourth dialer PR from #12867, under ADR-327's \"CI dial change\")." | Whole plan | descoped — justification: CTO ruling A plus owner choice "Drop it, docs PR" |
| 2 | "Drop it, docs PR" | Files to Edit; Out-of-branch acts | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| ADR-327 sentence | "Drop it, docs PR" | asked |
| model.c4 count fix | "Drop it, docs PR" | asked |
| Issue comments and C-a row | "Drop it, docs PR" | asked |

### Split Assessment

- Subsystems touched: 1 — knowledge-base/engineering/architecture
- Planned files: 2 | Estimated changed lines: 6
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [x] ADR-327 carries one sentence, after the "CI dial change" bullet, stating the CI SSH key
      target moves with `local.jump_holder` (J-b2), no separate CI-key PR exists, and web-1's
      remaining CI destinations leave in step 7 (#12871).
- [x] `model.c4` `github -> tunnel` reads "29 server.tf terraform_data SSH provisioners (28 plus the
      read-only web_1_host_key_probe" and names `disk_monitor_install_web2`; the DRIFT note gains a
      dated resolution line and is otherwise unchanged.
- [ ] C4 syntax, render and count-parity suites pass.
- [x] `git diff --name-only origin/main...HEAD` lists only the two files above, the regenerated
      `model.likec4.json` (the c4-model-freshness gate requires it), this plan and its tasks file.
- [x] Comments posted on #12867 and #12871; the C-a plan row updated on its own branch.

## Test Scenarios

- `bun test apps/web-platform/test/c4-code-syntax.test.ts apps/web-platform/test/c4-render.test.ts`
  passes.
- `bash plugins/soleur/test/c4-count-parity.test.sh` passes.
- `bash plugins/soleur/test/c4-model-freshness.test.sh` passes (`model.likec4.json` regenerated with
  `plugins/soleur/scripts/render-c4-model.sh`; the edge description is a model input).
