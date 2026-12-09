---
title: "fix: close the web-host image-coherence gate gaps (#13737) and make the registry dispatch gate's no-watermark and non-ancestor arms fail closed (#11488)"
date: 2026-12-09
slug: fix-web-host-coherence-gaps-and-registry-dispatch-fail-closed
branch: feat-one-shot-13737-11488-coherence-and-dispatch-gates
issue: 13737
closes: [13737, 11488]
refs: [10205, 13691, 6712, 13708, 10650]
type: fix
lane: single-domain
priority: p3
domain: engineering
brand_survival_threshold: aggregate pattern
requires_cpo_signoff: false
---

# fix: web-host coherence gate gaps (#13737) + registry dispatch gate fail-closed arms (#11488)

## Enhancement Summary

**Deepened on:** 2026-12-09
**Sections enhanced:** 9 (Technical Rulings, Design A1/A3/B, Files to Edit, Phases 1-3, Guard Contract,
Acceptance Criteria, Test Scenarios, Sharp Edges)
**Agents used:** plan-review panel (DHH, Kieran, code-simplicity, CTO devex, SpecFlow), the Step 4.5
advisor, and the deepen panel (self-audit/verify-negative, test-design-reviewer, security-sentinel).
CTO rulings: R1-R6, the F7 re-ruling, and S1-S2.

### Key improvements
1. `behind` is decided by a second compare against `refs/heads/main` (R1, S2). The tip read and the
   run-attempt refinement are gone. The run-attempt check was wrong: a push queued behind a newer
   manual run is a legitimate first-attempt `behind`.
2. The watermark lookup emits an explicit `NONE` sentinel (measured: `gh --jq` prints nothing for an
   empty list). The stub runs the gate's own jq, so the `NONE` branch is really exercised under test.
3. The bridge-apply guard is a pure `bridgeApplyViolations()` with scoped clone mutants. The bridge
   step gets runtime refusals: a closed `TF_*` allow-set and Terraform's auto-loaded files (R3, S1).
   A derived, closed list of the non-`terraform_data` resources the closure reaches, each with its bound
   asserted (R4), surfaced a pre-existing reach to `hcloud_volume.workspaces_luks`.
4. The break-glass preflight line runs inside the chain's `doppler run` tf-var environment, without
   which web-1's only route would fail at step one. T9 is narrowed to an exactly-one anchor, so the
   line can clear the SEED seam (F7 re-ruling).
5. The verdict wording lets an operator recover without a technical call: safe-to-leave-red, an exact
   re-fire line, per-input compare results, and a two-reruns stop. `no-watermark` and
   `watermark-unreadable` also reach the owner issue (R5), without contributor text.

### New considerations discovered
- Census correction: 16 `terraform apply` commands, 15 graded on `tfplan`, one un-graded.
  `TEST_FLOOR` is a `>=` floor (425 against 429 actual), not an exact count.
- `*.tfvars` is git-ignored in `apps/web-platform/infra/`, so a `git status` check cannot see a planted
  `auto.tfvars`, and the glob refusal is required.
- Residuals go to the follow-up issue: a `TF_VAR_*` value overridden by an earlier step, `~/.terraformrc`,
  and an ungraded create/update of `hcloud_volume.workspaces_luks` (destroy is blocked by
  `prevent_destroy`).
- Live checks run on 2026-12-09:
  - a watermark exists (`4b01b43…`), and its range to `main` touches no render input;
  - every cited issue/PR state;
  - the labels exist;
  - `4a1230f244` (#9352) is on `main`.

## Overview

One bundled PR under the zot epic #10205. The epic stays open: the PR body says `Ref #10205`, never
`Closes`, and the session closes the epic after merge.

**Part A (#13737)** closes four pre-existing gaps around the web-host image-coherence gate. All four
were already on `main` before PR #13708, whose review panel found them:

1. The second `terraform apply` in the per-merge `apply` job (step `Terraform apply (SSH-provisioned
   resources, over the bridge)`) runs outside the graded saved plan. Nothing pins its flag set.
2. `fresh-host-bootstrap-recovery.md` step 3 recreates a host with a plain, unpinned `terraform apply`.
3. `host-image-coherence-preflight.sh` silently trusts `HOST_SCRIPTS_WANT_HASH` / `INFRA_DIR` left in an
   operator shell, and accepts `sha256("")` (`e3b0c442…b855`) on both sides.
4. Several `image_tag` sentences are stale.

**Part B (#11488)** changes the `gate` step of `registry-host-replace-dispatch.yml`. Its two remaining
arms that are not driven by the changed-file list (no watermark; a watermark that is not an ancestor
of the head) stop defaulting to `deliver=true`. Today either arm can destroy and recreate the fleet's
sole image-pull path when the render inputs are byte-identical, and a transient `gh run list` error
alone is enough to trigger it.

**#13691 stays open by design.** This PR does not change `apps/web-platform/infra/cloud-init-registry.yml`:
any byte change there replaces the production registry host. The PR body mentions #13691 only to say it
stays open, never with `Closes`/`Fixes`.

## Research Reconciliation — Spec vs. Codebase

| Brief / issue claim | Reality on `origin/main` 65d3caa867 | Plan response |
|---|---|---|
| Item 1: the bridge apply is "safe today only because its `-target` list names `terraform_data`" and a `-target` "that reaches `hcloud_server.web`" must be refused | All 28 bridge targets ALREADY reach `hcloud_server.web` by Terraform's `-target` dependency inclusion: each one's `connection { host = hcloud_server.web["web-1"\|"web-2"].ipv4_address }`. The bound that holds today is a different one: the main plan, which is graded, also reaches `hcloud_server.web`, runs first, and HALTs on any host create, destroy or reboot-forcing update. The server also carries `ignore_changes = [user_data, ssh_keys, image, placement_group_id]`. | The static guard refuses any flag that NAMES a non-`terraform_data` address, plus `-replace`/`-destroy`/any flag outside a closed set. It also pins the bound the plan relies on: the main plan still reaches `hcloud_server.web`, and the bridge step's `if:` stays the implicit-success form (Ruling F6). |
| Item 3: "refuse the empty-content hash" | Confirmed on both sides: `local.host_scripts_content_hash = sha256(join("", sort([...])))` is `e3b0…` for an empty file list, and the script's GOT pipeline over an empty seed dir is also `e3b0…`. Both match, so the script prints COHERENT. | Refuse `e3b0…` on WANT and on GOT, each with its own reason (failing tests first). |
| #13737 comment: "the script itself should still refuse [its test seams] outside tests" | `HOST_SCRIPTS_WANT_HASH` is not test-only. Both production jobs pass it explicitly (`HOST_SCRIPTS_WANT_HASH="$WANT" PINNED="$PINNED" INFRA_DIR="$PWD"`, pinned verbatim by T9's `PREFLIGHT_RUN`). | No hard refusal. Instead: print where each input came from, label the SEED seam as a test seam, and clear inherited seams in the break-glass line (Ruling F7). The ruled-out option is recorded on the follow-up issue. |
| Item 4: "`workspaces-luks-provision.sh` has been baked in since v0.415.0 or earlier" | The Dockerfile COPY landed in `4a1230f244` (#9352, 2026-10-01). Release tags are `web-v0.x`. | Wording cites #9352, not a tag. |
| #11488: arm 1 is "first run ever, 90-day retention, or the run-list API unreadable" | One branch folds a transient API error into the same `deliver=true` as "none exists": `BEFORE_SHA` is blanked before the branch reads it. | Split into two reasons, `watermark-unreadable` and `no-watermark` (Ruling F4). |
| #11488: arm 2 covers "`diverged` or `behind`, or unreadable" | `main` has a `non_fast_forward` rule (CTO-verified with `gh api rules/branches/main`). So `behind` means the head is already contained in a newer watermark. That happens when an old run is re-run (the verdict text recommends `gh run rerun`) or when a push run is queued behind a newer manual run. Delivering then would roll the host BACK. A re-run keeps its original `created_at` (run 48265291762, attempt 2: created 08:54:02Z, started 09:20:03Z), so a green stale re-run never becomes the newest watermark. A rewound `main` is the case to refuse. | `behind` gets its own arm: a second `watermark...main` compare decides which case it is (R1). `diverged` shares the blob compare. An unknown status fails closed (Rulings F1-F3). |
| #13737 is "four items" | The issue's comments add items 6, 7 and 8 plus a list of T7/T9 contract limits. Two test-header lines say "Tracked in #13737" (`tests/scripts/test-host-image-coherence-preflight.sh`, the T7 and T9 headers). | Before `Closes #13737` takes effect, file ONE follow-up issue carrying them verbatim and re-point both header lines to it (Ruling F8). |

## Research Insights

### Premise Validation

I checked every cited issue (`gh issue view`): #13737, #11488, #13691, #10205 and #6712 are all OPEN.
#13708 is MERGED (2026-12-08T23:46Z), so its post-merge headers are what this PR edits. Every cited path
exists on `origin/main`: the two workflows, the preflight script and its suite, both runbooks, the
verdict suite, the shared `gh` stub and `terraform-target-parity.test.ts`. The premises hold. Two
scoping facts came out of the reconciliation table above: #13737's comment items, and the `behind`
rollback hazard.

**Collision pre-check:** `collision-precheck.sh` reported #13826, which is this branch's own
auto-created draft PR (not a duplicate). The `test-all.sh` processes it flagged belong to another
worktree (`credential-broker-housekeeping-11637`). One real overlap: **open WIP PR #13684**
(`feat-one-shot-12867-jump-a`) edits `apply-web-platform-infra.yml`,
`apply-web-platform-infra-job-rationale.md` and `terraform-target-parity.test.ts`, so expect a textual
conflict, most likely on that suite's test-count floor constant `TEST_FLOOR` (425 on main, while the
file declares 429 `test(` calls, so it is a `>=` floor, not an exact count). Phase 7 sync: rebase,
re-derive the count with `grep -cE '^\s*test\(' plugins/soleur/test/terraform-target-parity.test.ts`, and
re-run the suite.

### Property List (Phase 0.6b)

- P-A1: No `terraform apply` in `apply-web-platform-infra.yml` that skips the graded saved plan can
  name, replace, or destroy anything other than an SSH-provisioned `terraform_data` resource.
- P-A2: An operator following `fresh-host-bootstrap-recovery.md` cannot recreate a web host on an
  unpinned image.
- P-A3: The coherence preflight never reports COHERENT when either side hashed nothing, and every run
  says where WANT, INFRA_DIR and GOT came from.
- P-A4: Every `image_tag` sentence tells the truth about who reads the input and which version to name.
- P-B1: The registry dispatch gate never delivers on a push unless it has proved that a render input
  changed between a readable watermark and the head.
- P-B2: Every gate refusal tells the operator the correct non-destructive recovery for its reason.

### Cut List (Phase 0.6b)

- Making the bridge step a runtime `plan -out` + jq grade + `apply <plan>` → P-A1 → **cut** (Ruling F6).
  The static closed-flag guard plus the main plan's graded HALT already bound it. A runtime change would
  alter the apply path that runs on every infra merge and spend headroom in a workflow that is 479,385 B
  against its 490,000 B gate.
- A test-only marker that the preflight requires before honouring `HOST_SCRIPTS_SEED_DIR` → P-A3 →
  **cut** (Ruling F7). It is one more variable a shell can carry stale. Provenance output plus
  `env -u` in the break-glass line is the control.
- A non-replacing "re-baseline" dispatch input for the no-watermark case → P-B1 → **cut** (Ruling F4).
  It would let an operator assert, with no evidence, that the host is current.
- Live-host comparison of the registry user_data for the no-watermark arm (#11488's "different
  mechanism") → P-B1 → **cut**. Failing closed with a reason-specific recovery covers the property.
  The live read is a new mechanism with its own credential surface.
- Folding #13737 item 8 (a census of every job that creates web hosts, in
  `web-host-escrow-preflight-census.test.ts`) → **re-homed** to the follow-up issue (Ruling F8). It
  overlaps #6712.

> **Superseded 2026-12-09 (Phase 0 CONCUR gate, code-simplicity-reviewer DISSENT):** item 8 and item 6
> are folded INTO this PR, not re-homed. Item 8 is about 20 lines in `censusViolations` (a step
> running `host-image-coherence-preflight.sh` before the first terraform step in every census-found
> job); #6712's remainder is the operator break-glass chain, which no workflow census can see, so
> F8's overlap reason does not hold. Item 6 is a recursive `INFRA/**/*.tf` scan asserting exactly one
> `cloud-init.yml` render site and one `host_scripts_content_hash` definition. The #13737 wording
> nits 2 and 3 are also inlined. The follow-up issue shrinks to the true contract limits (item 7,
> obfuscation, template-variable values, mixed if-valuations, `SEED`/`GOT` rebinding, HCL
> semantics) plus the bridge residuals with owners named.
>
> **Superseded 2026-12-09 (same gate):** the durable-watermark deferral (Phase 0 step 3) is
> **cut**, not filed. Its premise was wrong: GitHub's 90-day retention applies to logs and
> artifacts, not to run records. Measured: run records from 2026-02-27 (about 285 days) are still
> listed, and the lookup has no time window, so `no-watermark` means no successful main run exists
> in the retained run history, which on this workflow's cadence is close to "first run ever". It
> also reports itself through Ruling R5 (owner issue). A cron (Ruling R6) stays rejected. Every
> "90-day" / "after 90 days of silence" reading in this plan about the watermark is superseded by
> this note; the `logs.retention` field below is about logs and stays.
>
> **Superseded 2026-12-09 (review, #13737):** the evidence in the note above is not reproducible
> for this workflow. Measured read-only (`gh run list --workflow registry-host-replace-dispatch.yml
> -L 1000`): 47 runs, oldest retained run 2026-08-16T22:28:56Z, 115 days old, none from
> 2026-02-27. A 115-day-old run record is still listed, past the 90-day log retention, so the
> conclusion stands and the deferral stays cut.
>
> **Superseded 2026-12-09 (review, #13737), the rejected schedule option:** Ruling R6 said to record
> the rejected `schedule` trigger on the durable-watermark deferral issue. That issue was never
> filed (the note above cut it), so the record lives HERE: a `schedule` (cron) trigger on
> `registry-host-replace-dispatch.yml`, to keep a fresh watermark in the run history, is a
> **rejected option**. A cron must never be able to replace the sole image-pull host. Recovery
> from `no-watermark` stays a deliberate `workflow_dispatch` re-fire. Re-evaluate only if a durable
> watermark (a repo variable or tag written after a proven delivery) is proposed again.

### Relevant files (anchors, not line numbers)

- `.github/workflows/registry-host-replace-dispatch.yml`, step `id: gate`: the watermark lookup
  (`BEFORE_SHA="$(gh run list`), the no-watermark branch (`# No watermark: first run ever`), the
  ancestry branch (`THE WATERMARK MUST BE AN ANCESTOR`), the cap arm (`blob_at() {`, defined INSIDE
  `if [[ "${n_files:-0}" -ge 300 ]]`). Verdict step: the `GATE_UNPROVEN` arm (`KIND="gate-unproven"`)
  and `UNPROVEN_ARM` handling in the `REFIRE` tail.
- `plugins/soleur/test/registry-host-replace-dispatch-verdict.test.sh`: the gate rows K1-K9 and R0-R4,
  the verdict rows V1-V16b, and the anti-vacuity floor `if [[ "$PASS" -lt 64 ]]`.
  `plugins/soleur/test/lib/registry-gate-gh-stub.sh` is the shared REFUSING stub, also used by
  `apps/web-platform/infra/registry-render-delta.test.sh` (the terraform render rows).
- `scripts/registry-delivery-change.sh` (the `change` step helper). It already degrades a
  `diverged`/`behind` range to `unproven`, so attribution reads `(attribution unproven: compare status
  diverged)`. The CTO's attribution risk (risk 1) is therefore already handled. The work phase verifies it
  with the existing C5 row; it is not a code change.
- `.github/workflows/apply-web-platform-infra.yml`:
  - step `Terraform plan (allow-list, non-SSH resources only)`, the graded main plan;
  - step `Terraform apply (SSH-provisioned resources, over the bridge)`, the unpinned apply;
  - the `host_creates` HALT `PINNED-IMAGE CHAIN` echo lines, whose break-glass preflight line runs
    `PINNED="\$PINNED" bash apps/web-platform/infra/scripts/host-image-coherence-preflight.sh`;
  - the `web_host_key` / `image_tag` input comments and descriptions;
  - the two `could not read a running version from ${HEALTH_URL}` errors in the `Resolve known-good
    image digest off-host (freeze $PINNED)` step of `web_host_create` and `web_host_replace`.
- `plugins/soleur/test/terraform-target-parity.test.ts`: `bridgelessRangeForJob`,
  `terraformDataTargets`, `collectSshProvisioned`, `extractJobBlock`, `extractStep`, the exact
  test-count floor constant, and `parseYaml` (already imported).
- `apps/web-platform/infra/scripts/host-image-coherence-preflight.sh` (114 lines) and
  `tests/scripts/test-host-image-coherence-preflight.sh` (T1-T9, the `PREFLIGHT_RUN` pin, the
  case-count floor).
- Runbooks: `fresh-host-bootstrap-recovery.md` (§Recover step 3 and the `Mutable-:latest race`
  paragraph), `apply-web-platform-infra-job-rationale.md` (§web_host_key, §image_tag),
  `web-host-birth.md` (header paragraph), `web-host-replace.md` (the `Add -f image_tag=vX.Y.Z`
  paragraph), `registry-host-replace-dispatch.md` (the #10650 paragraph, the `gate-unproven` table
  row, §Re-fire after a refusal).
- ADR-169 (`what authorizes destroying the sole pull path`), amendment `2026-08-16 (#7555)` and its
  `Note 2026-09-28 (#7582)`.

### Institutional learnings applied

- `2026-12-08-a-wiring-test-that-reads-text-is-beaten-by-every-spelling-the-parser-accepts.md`: the
  bridge guard parses the workflow as YAML and asserts CLOSED lists (allowed flags, allowed env keys).
  It never builds a denylist of spellings.
- `2026-09-25-gh-stub-must-mirror-real-cli-flags.md`: the new stub routes (`compare/<watermark>...refs/heads/main`,
  run-list outputs) mirror the exact argv the gate sends, and everything else stays refused.
- `2026-08-13-making-a-red-gate-green-arms-everything-it-was-silently-gating.md`: no downstream step
  newly arms. Every new arm either exits 1 (the deliver-gated steps skip; the `always()` verdict files)
  or writes `deliver=false` (unchanged consumers).
- `2026-10-28-my-new-runbook-sentence-about-the-gate-was-false…`: every new runbook and ADR sentence is
  re-derived against the gate body it describes, in the work phase's review pass.
- `best-practices/2026-09-14-a-registry-that-carries-its-own-hash-certifies-itself.md`: the empty-hash
  constant in the preflight tests is computed (`printf '' | sha256sum`) AND asserted equal to the
  literal, so the fixture cannot drift into vacuity.
- Precedent for the empty hash: `apply-deploy-pipeline-fix.yml`'s comment at
  `sha256("") = e3b0c442…` (#7095). A shape check cannot tell "hashed the payload" from "hashed
  nothing".

### Related issues

#10205 (epic, stays open), #13691 (stays open, untouched file), #6712 (overlap: after this PR the
only coherence-unguarded route left is the break-glass chain for a fresh **web-1**, because both
dispatch jobs refuse web-1. #6712 stays open; the follow-up issue cross-references it and a comment
is posted on #6712), #13708 (origin of #13737), #10650 (the cap arm this generalises), #7098
(acknowledged overlap, below).

### CLAUDE.md / AGENTS conventions in play

`cq-write-failing-tests-before` (RED rows land before each fix), `cq-cite-content-anchor-not-line-number`,
`hr-no-ssh-fallback-in-runbooks` (the recovery runbook stays SSH-free), `wg-when-deferring-a-capability-create-a`
(the follow-up issue), `wg-use-closes-n-in-pr-body-not-title-to`, `cq-test-fixtures-synthesized-only`.
Workflow byte budget: `apply-web-platform-infra.yml` is 479,385 B against a 490,000 B gate
(`plugins/soleur/test/workflow-file-size.test.ts`). Item 4 is net-neutral wording, and any new
rationale prose goes to the job-rationale runbook.

## Technical Rulings

Ruled by the CTO agent on 2026-12-09. Full rows are in
`knowledge-base/project/specs/feat-one-shot-13737-11488-coherence-and-dispatch-gates/decision-challenges.md`.

- **F1 `behind` (re-ruled at plan review as R1):** make a second compare,
  `compare/<watermark>...refs/heads/main` (S2), asking "is the watermark still in main's history?". `main` is `ahead`
  or `identical` → the watermark contains the head and is current: `deliver=false`, exit 0, no blob
  reads. Any other status, or a failed read, → `unproven=ancestry`, exit 1. This replaces the earlier
  head≠tip read, which SpecFlow showed fails on a rewind followed by a push. The run-attempt
  refinement is dropped: a first-attempt `behind` is legitimate when a push run is queued behind a
  newer manual run.
- **F2 `diverged`:** use the shared `blob_at` compare of the three render inputs at the watermark and
  the head. Identical → `deliver=false`. Differing → the existing by-value / render / wiring arms
  decide. Unreadable → `unproven=ancestry`, exit 1. `blob_at` moves above both callers.
- **F3 missing or unknown `status`:** `unproven=ancestry`, exit 1, with no blob reads.
- **F4 no watermark:** `gh` rc≠0, or any answer other than the `NONE` sentinel or 40-hex (empty,
  `null` and garbage included) → `unproven=watermark-unreadable`, exit 1 (a re-run recovers). rc 0 with
  `NONE` →
  `unproven=no-watermark`, exit 1. Its verdict says the only way forward is a deliberate
  `workflow_dispatch` re-fire, which replaces the host behind the preflight and then becomes the
  watermark. No re-baseline input.
- **F5 reason set:** the closed set `cap | ancestry | watermark-unreadable | no-watermark`. The verdict
  arm keys on any non-empty `unproven`, with WHY/STATE text per reason. An unknown value gets a generic
  `gate-unproven` text that prints the raw value, never `gate-failed`. A static row pins the set on
  both sides.
- **F6 bridge apply:** a static guard only, in `terraform-target-parity.test.ts`. It reuses that file's
  extraction and derived SSH set, and also pins the bound (the main plan still reaches
  `hcloud_server.web`; the bridge `if:` stays implicit-success). No runtime change.
- **F7 preflight:** provenance lines for WANT, INFRA_DIR and GOT (SEED labelled TEST SEAM); refuse
  `e3b0…` on both sides; the break-glass line gains
  `env -u HOST_SCRIPTS_WANT_HASH -u INFRA_DIR -u HOST_SCRIPTS_SEED_DIR`, wrapped in the chain's
  `doppler run` tf-var environment. No hard seam refusal. *Plan-review F7 re-ruling (Kieran P0):* T9
  asserts that `HOST_SCRIPTS_SEED_DIR` appears nowhere in the workflow. T9 is narrowed to a strict anchor:
  it removes the exact token `-u HOST_SCRIPTS_SEED_DIR`, asserts that exactly ONE occurrence was
  removed, then runs today's "nowhere in the rest of the file" check. Clearing the seam is the
  opposite of setting it. The final-line TEST SEAM label (exit 0) is a second layer.
- **F8 closing #13737:** sound once one follow-up issue carries items 6/7/8 and every T7/T9 contract
  limit verbatim, with named owners, and both header lines point at it. Item 8 is not folded.

Plan-review rulings, by the CTO agent on 2026-12-09. Full rows are in decision-challenges.md.

- **R1:** `behind` is decided by a second compare, `watermark...main` (this supersedes F1's tip read and
  the run-attempt refinement).
- **R2:** keep both VS and the generic verdict arm.
- **R3 + S1 (deepen):** the static `TF_CLI_ARGS` env scan is replaced by runtime refusals in the
  bridge step: a closed `TF_*` allow-set (`TF_VAR_*` plus `TF_IN_AUTOMATION`) and Terraform's
  auto-loaded file names. A static pin checks that both lines exist.
- **S2 (deepen):** the second compare uses `refs/heads/main`, not the bare `main`, so a tag named
  `main` cannot be resolved instead.
- **R4:** a derived, closed list of the non-`terraform_data` resources the bridge closure reaches, each
  with its bound asserted.
- **R5:** `no-watermark` and `watermark-unreadable` also post to the owner issue.
- **R6:** no `schedule` trigger.
- **F7 re-ruling:** keep `-u HOST_SCRIPTS_SEED_DIR`, and narrow T9 to an exactly-one anchor.

## Design

### Part A item 1: the bridge-apply guard (static)

> **Superseded 2026-12-09 (implementation, #13737):** measured against the live tree, two points
> below were wrong:
> - **(d)'s reached list has four members, not two.** The bridge targets also reference
>   `doppler_service_token.web_probes` and `doppler_service_token.workspaces_luks`. The bound for
>   both is that the graded main plan targets them directly.
> - **The `TF_*` allow-set also admits exactly `TF_STATE_AWS_ACCESS_KEY_ID` and
>   `TF_STATE_AWS_SECRET_ACCESS_KEY`.** `.github/actions/infra-credentials` exports them under those
>   names, and Terraform reads neither. Without them, every merge's bridge apply would refuse.
>
> Also measured: the pinned `hashicorp/setup-terraform` exports no `TF_*` name, and the target
> floor is the measured 28, not 20.

A new `describe("the un-graded bridge apply cannot reach past terraform_data (#13737)")` in
`plugins/soleur/test/terraform-target-parity.test.ts`. It READS the workflow the way GitHub does
(`parseYaml`), with closed lists:

1. **Assembly: every un-graded apply, not one step by name.** Across every job and step of
   `apply-web-platform-infra.yml`, collect each logical `run:` line, joined over backslash
   continuations and split on `;`, `&&`, `||` and `|`, that invokes `terraform apply` or
   `terraform destroy` as a command, after stripping optional leading `if`, `!`, `then`, or a
   `doppler run … --` prefix. A `destroy` is always un-graded. Most of the 17 applies in the file are written
   `if ! terraform apply … tfplan …; then`, so a "first word" rule would miss them. Exclude `echo`/
   `printf` string content and comments. An apply whose positional argument is a saved plan file
   (`tfplan`) is graded. Every other apply is un-graded. Census at plan time (2026-12-09): 16 applies,
   15 graded on `tfplan`, exactly one un-graded (the bridge step), no `terraform destroy`. The un-graded set must have exactly one member,
   and it must sit in the `apply` job after that job's graded `terraform apply … tfplan`. Find the
   member through its un-graded apply, NEVER through its `if:` text, because three steps of the
   `apply` job share that exact `if:` string.
2. **Closed flag set** on that member, from shell-style tokens:
   `-auto-approve`, `-input=false`, `-var="ssh_key_path=${CI_SSH_PUB}"`, and
   `-target=terraform_data.<name>` (bare or quoted) where `<name>` is in the derived
   `collectSshProvisioned()` set. Any other token after `terraform apply` is a failure, naming it:
   `-replace…`, `-destroy`, `-refresh-only`, a non-`terraform_data` `-target`, a `module.` path, a
   `-target` naming an unknown resource, or a positional plan argument. The only suffix allowed is
   `2>&1 | tf_redact_random_ids`. A floor: at least 20 targets (measured 28; floor derived, not a
   round number).
3. **No flag or config injection by environment or file (Rulings R3, S1).** The bridge step's first
   lines, placed before `doppler run`, do two things:
   - Refuse any exported `TF_*` name outside the closed allow-set `^TF_VAR_[A-Za-z0-9_]+$` plus exactly
     `TF_IN_AUTOMATION`, printing the offending names:
     `bad="$(compgen -e | grep '^TF_' | grep -vE '^(TF_VAR_[A-Za-z0-9_]+|TF_IN_AUTOMATION)$' || true)"; [[ -z "$bad" ]] || { echo "::error::non-TF_VAR TF_* exported — refusing the un-graded apply: ${bad//$'\n'/ }"; exit 1; }`.
     This covers `TF_CLI_ARGS*`, `TF_CLI_CONFIG_FILE`, `TF_DATA_DIR`, `TF_WORKSPACE` and `TF_LOG*`.
   - Refuse Terraform's auto-loaded files in `INFRA_DIR`: `terraform.tfvars`, `terraform.tfvars.json`,
     `*.auto.tfvars`, `*.auto.tfvars.json`, `override.tf`, `override.tf.json`, `*_override.tf` and
     `*_override.tf.json`. They are matched by glob, because `*.tfvars` is git-ignored
     (`apps/web-platform/infra/.gitignore`), so `git status` cannot see them. Also require
     `git status --porcelain -- .` to be empty apart from `tfplan`, for edits to tracked files.
   The runtime check sees every exported `TF_` name; `TF_VAR_` VALUES are not checked. A static scan
   cannot see `$GITHUB_ENV` writes made by composite actions. Doppler's `--name-transformer tf-var`
   makes its secrets `TF_VAR_*`. Residuals recorded on the follow-up issue: an earlier step overriding
   a `TF_VAR_*` value (because of `--preserve-env`), and `~/.terraformrc`. The static guard pins only
   that both refusals exist in the bridge step, ahead of the apply. No non-`TF_VAR_` `TF_*` name is
   exported in the `apply` job today (CTO grep over the workflow and `.github/actions`). The one
   unverified case: if `hashicorp/setup-terraform` exports a `TF_` name, the post-merge bridge apply
   goes red. That is loud and destroys nothing, and AC-PM2 catches it.

   > **Superseded 2026-12-09 (escalated review):** the design above is not the shipped one.
   > The refusals run as one pinned script, APPLY_PRELUDE in `terraform-target-parity.test.ts`,
   > byte-identical in the main `Terraform apply` step (first, before the graded apply: ruling E1) and
   > in the bridge step (a recheck). The static guard pins that script line for line, not "both
   > refusals exist". The allow-set adds `TF_STATE_AWS_ACCESS_KEY_ID` and `TF_STATE_AWS_SECRET_ACCESS_KEY`,
   > and `TERRAFORM_CONFIG` is refused too. There is no `tfplan` exemption: any non-empty `git status`
   > refuses. Further refusals: a `*.tf` not in the commit (`git ls-files --others`, which no ignore rule
   > hides), an assume-unchanged or skip-worktree flag, and a non-default workspace. Each git or terraform
   > read that fails refuses with its own "re-run" message. Both apply lines' words are pinned, the
   > main apply's arguments exactly. Around the script, closed key sets (`plugins/soleur/test/lib/pinned-step.ts`)
   > hold the step, the job (no `container:`, `services:` or `defaults:`) and the workflow, and the
   > INFRA_DIR value.
4. **The bound the guard relies on (Ruling F6).**
   - (a) In the main plan step `Terraform plan (allow-list, non-SSH resources only)`, at least one
     `-target` resolves to a resource whose `.tf` body references `hcloud_server.web`. Today these are
     `hcloud_firewall_attachment.web` (`server_ids`) and `cloudflare_record.app` (`dns.tf`). That is how
     hcloud_server.web changes reach the graded HALT.
   - (b) The bridge step's `if:` is exactly `steps.ssh_token_gate.outputs.ssh_apply_skip != 'true'`:
     no `always()`, `!cancelled()` or `failure()`.
   - (c) No `continue-on-error` on any `apply`-job step ordered before the bridge step.
   - (d) **Closed list of non-`terraform_data` resources the bridge targets reach (Ruling R4).** Derive,
     from the `.tf` bodies of every bridge target, the set of non-`terraform_data` resource addresses
     they reference. It must EQUAL the literal `{hcloud_server.web, hcloud_volume.workspaces_luks}`,
     and each member asserts its bound. `hcloud_server.web`: (a) above, since the main plan reaches it
     through `hcloud_firewall_attachment.web`'s `server_ids` and `cloudflare_record.app`. `hcloud_volume.workspaces_luks`: its
     `lifecycle` keeps `prevent_destroy = true`. Any new member is RED. Residual: the bridge closure
     can still CREATE or update the volume ungraded. It cannot destroy it. This is recorded on the
     follow-up issue.

The header comment of the new describe records what is NOT guarded, so later reviews know the line:
Terraform's `-target` dependency closure is bounded by (4), not by this guard; and a deliberately
split string or a `PATH` shim. Raise `TEST_FLOOR` to the measured `grep -cE '^\s*test\('` count
after the change (429 on main + the new tests, NOT 425 + the new tests), with a one-line changelog
entry. Add a one-line comment above the bridge step in the workflow naming the describe (about
90 B), so an editor of the step finds its guard (CTO devex review).

### Part A item 2: recovery runbook step 3

Rewrite `fresh-host-bootstrap-recovery.md` §Recover step 3 (inside the existing `lint-infra-ignore`
block) so a recreate goes only through a pinned route:

- **A host in state other than web-1** (e.g. web-2): `apply_target=web-host-replace` with
  `web_host_key=<key>`, `confirm=REPLACE-<key>` and
  `image_tag=<a released version built from the commit you are applying>`. Runbook:
  `web-host-replace.md`.
- **A host declared in `var.web_hosts` but absent from state:** `apply_target=web-host-create` with
  `confirm=BIRTH-<key>` and the same `image_tag` rule. Runbook: `web-host-birth.md`.
- **web-1:** both dispatch jobs refuse it by name. The only route is the break-glass PINNED-IMAGE CHAIN
  printed by the apply job's `host_creates` HALT (digest → `env -u … host-image-coherence-preflight.sh`
  → SENTRY_DSN check → `terraform apply -var image_name="$PINNED"`). Cite #6712.

Both dispatch routes resolve a digest pin, run the coherence preflight, and grade the plan. Keep the LB
sentences (`web2_lb_weight`, the overlay resources, the #13173 legal condition), scoped to the
break-glass chain where the operator reads the plan themselves. Replace the
`Mutable-:latest race` paragraph: the dispatch routes and the break-glass chain all boot a digest, so
the race applies only to a plain unpinned apply, which this runbook no longer prescribes. Keep the
stage table's `unpinned` row as the explanation. Remove "Digest-pinning … tracked in #5933" as the
fix (#5933 stays open for its other items).

<!-- lint-infra-ignore start: review record of runbook wording changes; it quotes the runbook, it does not prescribe an infra step -->
> **Superseded 2026-12-09 (review, #13737; AN-3, AN-7, history F1):** three points above changed in
> the runbook. (1) The `image_tag` rule is "a released version whose baked host-scripts match the
> commit you are applying (the preflight refuses one whose do not); during an outage prefer the last
> known-good release". "Built from the commit" was false: the preflight compares the baked
> host-scripts hash only. (2) web-1 has **no** supported route: #9421 is open (checked 2026-12-09),
> a rebuilt web-1 fails closed at the provisioner's `discriminate` arm, and an agent escalates on
> #9421 instead of running the break-glass chain for web-1. The chain stays the operator-local route
> for a non-web-1 host. (3) "Never a plain `terraform apply`" reads "never an unpinned or
> unpreflighted apply", and both dispatch bullets carry the required `-f reason='<why>'`.
<!-- lint-infra-ignore end -->

### Part A item 3: the preflight

In `host-image-coherence-preflight.sh`:

- Record INFRA_DIR's source (`environment` vs `default`) BEFORE the line that fills in the default
  (`INFRA_DIR="${INFRA_DIR:-…}"`). Recording it after would report "from the environment" on every run.
- Paths in provenance lines (INFRA_DIR, HOST_SCRIPTS_SEED_DIR) are printed with `printf '%q'`, so a
  path containing a newline or `::` cannot forge a workflow annotation.
- After WANT resolves, print exactly one provenance line:
  - `WANT source: HOST_SCRIPTS_WANT_HASH (injected by the caller's environment)`, or
  - `WANT source: terraform console local.host_scripts_content_hash in INFRA_DIR=<abs path> (INFRA_DIR <from the environment|default: the script's ../>)`.
- After GOT resolves, print one GOT provenance line: `GOT source: docker cp from <PINNED>`, or
  `GOT source: HOST_SCRIPTS_SEED_DIR=<dir> (TEST SEAM — not the pinned image's bytes)`.
- Define `EMPTY_SHA256=e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`.
  - After the WANT shape check: if WANT equals it, `die` "WANT is sha256 of empty content: the applied
    host_script_files list hashed nothing".
  - After the GOT shape check: if GOT equals it, `die` "GOT is sha256 of empty content: the pinned
    image baked no host-scripts (or the extraction copied nothing)".
  - Both checks sit BEFORE the GOT≠WANT comparison, so a both-empty pair can never reach COHERENT.
    The WANT check alone already blocks both-empty. The GOT check gives a single empty GOT its own
    reason instead of a generic mismatch.
  - The GOT check runs AFTER the extraction temp dir is cleaned up, so a refusal never leaks it.
- The final line states the sources on its own, because under stress the operator reads only that
  line: `COHERENT (WANT from <env|terraform console>, GOT from <PINNED digest>) — safe to -replace`.
  Under the SEED seam it reads `COHERENT (TEST SEAM: HOST_SCRIPTS_SEED_DIR — says nothing about the
  pinned image; do NOT apply)`. Exit stays 0, because the suite drives the COHERENT path through that
  seam (Ruling F7: no hard refusal). No test or workflow greps the COHERENT string today (checked
  with `git grep -n COHERENT`).
- Update the header's Inputs block. Document that `HOST_SCRIPTS_WANT_HASH` is the production seam
  (the two dispatch jobs) and that an operator shell must not carry it. The break-glass line clears it.

In `apply-web-platform-infra.yml`, the `host_creates` HALT break-glass echo line becomes:
`(cd apps/web-platform/infra && doppler run -p soleur -c prd_terraform --name-transformer tf-var -- env -u HOST_SCRIPTS_WANT_HASH -u INFRA_DIR -u HOST_SCRIPTS_SEED_DIR PINNED="\$PINNED" bash scripts/host-image-coherence-preflight.sh)`.
Clearing the seam forces the `terraform console` branch. Per the script's own header, that branch
needs the canonical Doppler tf-var environment and an initialised root, which is the same root and
config the chain's later `terraform apply` line uses. Without the wrapper, web-1's only route would
fail on its first step. That is about 150 B, well inside the headroom. Leave the production jobs' run blocks byte-identical,
because T9 pins them.

### Part A item 4: image_tag wording (net-neutral bytes in the workflow)

| Site | Today | After |
|---|---|---|
| workflow comment above `web_host_key` | `For apply_target=web-host-create ONLY (#6730).` | `For apply_target=web-host-create and web-host-replace (#6730, #6969).` |
| workflow comment above `image_tag` | same `ONLY` line | same correction |
| `image_tag` description | "…will not carry the baked fresh-boot LUKS provisioner…" | Drop the LUKS clause, which has been baked since #9352 (2026-10-01). Say: required when web-1's `/health` cannot be read (fleet down) or when the host must boot a release other than the running one; name a released version built from the commit you are applying (the coherence preflight refuses any other). |
| `web_host_create` error (`could not read a running version`) | example "(a fresh web-2 needs the baked workspaces-luks-provision.sh)" | Drop the stale example, keep "files the RUNNING version does not". |
| `web_host_replace` error | "naming the last known-good released version" | "naming a released version built from the commit you are applying. It is still digest-pinned and coherence-preflighted." |
| rationale §web_host_key, §image_tag | "web-host-create ONLY"; "…the case when the host being birthed IS web-1" | Both jobs read the inputs. web-1 is refused by both, so the circular-read case is "the fleet is down", not "birthing web-1". |
| `web-host-birth.md` header paragraph | "including `web-1`"; "Birthing `web-1` needs `-f image_tag`… Pass the last known-good released version" | web-1 is refused by name (the PINNED-IMAGE CHAIN is the only web-1 route). `image_tag` names a released version built from the commit you are applying. |
| `web-host-replace.md` `Add -f image_tag=vX.Y.Z` paragraph | "when you need a specific version" | Add the same version rule. |

> **Superseded 2026-12-09 (review, #13737; CQ-7, AN-2, user-impact 1):** every "built from the
> commit you are applying" / "the coherence preflight refuses any other" wording in the table above
> was false. The preflight compares the baked host-scripts hash only, so many releases pass it and
> it does not catch a bad app build. The runbooks and the rationale §image_tag now say "a released
> version whose baked host-scripts match the commit you are applying (the coherence preflight
> refuses one whose do not); during an outage prefer the last known-good release". The rationale
> also carries the #6964 circularity note. When this note was written, three workflow sites still
> carried the old wording (the `image_tag` input description and the two `could not read a running
> version` errors in `apply-web-platform-infra.yml`); they were outside this doc fix's file set.

### Part B: the registry dispatch gate

The watermark lookup captures the raw `--jq` output BEFORE any shape check, then classifies it:

```bash
# registry-host-replace-dispatch.yml, step id: gate (sketch, not final text)
wrc=0
WM_RAW="$(gh run list --workflow="$SELF" --branch main --status success --limit 50 \
  --json headSha,createdAt \
  --jq 'if length == 0 then "NONE" else (sort_by(.createdAt) | last | .headSha) end' 2>/dev/null)" || wrc=$?
BEFORE_SHA=""; WM_STATE=unreadable
# An explicit NONE sentinel: "no runs" must not be confused with an empty or "null" answer.
# (MEASURED 2026-12-09: the old jq printed NOTHING, rc 0, on an empty list; a list whose entries
# lack headSha prints "null".) Empty, "null" and garbage are all UNREADABLE.
if [[ "$wrc" -eq 0 && "$WM_RAW" == "NONE" ]]; then WM_STATE=none
elif [[ "$wrc" -eq 0 && "$WM_RAW" =~ ^[0-9a-f]{40}$ ]]; then WM_STATE=ok; BEFORE_SHA="$WM_RAW"; fi
[[ "$WM_STATE" == ok ]] && echo "watermark=${BEFORE_SHA}" >> "$GITHUB_OUTPUT"
# manual arm UNCHANGED: deliver=true, exit 0 (before any refusal below)
# none        -> unproven=no-watermark          + ::error:: + exit 1
# unreadable  -> unproven=watermark-unreadable  + ::error:: + exit 1
```

After the compare call (its rc≠0 arm is unchanged: `gate-failed`), the status decides:

| `status` | Arm | Outcome |
|---|---|---|
| `ahead`, `identical` | unchanged file-list path (`files` array check, the cap arm, downstream arms) | as today |
| `behind` | a second compare, `gh api "repos/${GITHUB_REPOSITORY}/compare/${BEFORE_SHA}...refs/heads/main" --jq .status` (measured 2026-12-09: returns `ahead`) (`out="$(…)" \|\| rc=$?` form) | `ahead`/`identical` → `deliver=false`, exit 0; the sentence names the newer watermark. Anything else, or a failed read → `unproven=ancestry`, exit 1 |
| `diverged` | shared blob compare (`changed_by_blob`) over the three inputs; skip the file list | unreadable → `unproven=ancestry`, exit 1. Otherwise `changed` = the differing inputs, which flow into the SAME `tpl_changed/tf_changed/vars_changed` downstream as the cap arm. None differ → `deliver=false` with an ancestry-specific sentence |
| anything else, including missing | none | `unproven=ancestry`, exit 1, no blob reads |

`blob_at` and a new `changed_by_blob <reason>` helper (the loop, `unread`, `WHY_FILE`, and the
`unproven=<reason>` + `::error::` + exit 1) move above both callers. The cap arm calls it with `cap`,
keeping its `::error::` text byte-for-byte so K6-K6e stay green. The diverged arm calls it with
`ancestry`, using an `::error::` that names the status and the non-replacing recovery. Every refusal
writes `unproven=` BEFORE `exit 1`. **Closed tokens (deepen security review):** both compare statuses
are validated against `^[a-z_]{1,32}$` before any echo or `$GITHUB_OUTPUT` write, and anything else
maps to `malformed`, which falls to the ancestry refusal. The per-input results written for the verdict
are the closed tokens `identical|differs|unreadable|not_compared`, and the verdict step re-validates
them before printing. `changed_by_blob` is ALWAYS called in the parent shell and
sets globals. Capturing it as `$( changed_by_blob … )` would turn its `exit 1` into a subshell exit:
`unproven=` would be written, the step would continue to `deliver=false`, and the run would go GREEN.
Move `INFRA`/`TF`/`VARS` (today defined after the status check) above the lookup, and create
`WHY_FILE` inside the helper. Under `set -u`, a `diverged` arm placed at the status check would
otherwise abort on an unbound variable: rc 1 with no `unproven` gives a `gate-failed` verdict.
Re-derive the timeout comment: the worst case is 6 reads × 3
attempts with sleeps of 1+2 s, still far inside the step's `timeout-minutes: 5`. The job ceiling sum
is unchanged.

**Verdict step:** the arm becomes `GATE_OUTCOME == failure && -n GATE_UNPROVEN`, with a `case` on the
reason:

| reason | WHAT / WHY | STATE / REFIRE tail |
|---|---|---|
| `cap` | today's text, unchanged (V16 stays green) | today's |
| `ancestry` | the watermark is not an ancestor of the head (force-push, rewound main, or an unreadable compare status), and the render inputs could not be proven identical. The body prints each input's compare result (`identical`, `differs`, `unreadable` or `not compared`), so the recovery follows from what is shown | UNPROVEN, not stale. Any input `unreadable` → `gh run rerun <id>`. If it is still unreadable after two re-runs, the watermark commit is unreachable and re-running cannot fix it. Any input `differs` → a deliberate re-fire, which replaces the host |
| `watermark-unreadable` | the run-list API could not be read, so there is no watermark to compare against | UNPROVEN. `gh run rerun <id>` recovers a transient read. If two re-runs fail, it is not transient (e.g. the workflow was renamed): stop re-running |
| `no-watermark` | no successful run of this workflow exists on main within run retention, so nothing proves what the host carries | Opens with "Leaving this red is safe: the current registry host keeps serving; every later push will also go red." **Only** a deliberate re-fire moves forward: the exact `gh workflow run registry-host-replace-dispatch.yml --ref main` line, plus the plain-words risk (image pulls for app.soleur.ai pause while the host is rebuilt). It replaces the host behind the preflight and becomes the watermark. Re-running cannot help |
| anything else | generic `gate-unproven` text printing `md_esc`'d raw reason | generic |

The REFIRE/transient tail is keyed on the reason too. Today `UNPROVEN_ARM=1` appends "For a
transient cause, re-run the run instead", which contradicts the `no-watermark` text, so that sentence
must not appear on `no-watermark` (V19 asserts its absence).

The marker stays `<!-- registry-delivery run=… kind=gate-unproven attempt=… -->`, so the runbook's jq
reader is unchanged. The reason appears in the body. *(Note, review round 2, FQ-6: the marker now also
ends `reason=<token>`, a closed token (`reason=${UNPROVEN_ARM:-none}`); the readers capture only run and
kind, so they are still unchanged.)* **Targeting (Ruling R5):** on a push, the change
step still attributes an unproven range to `github.sha`'s PR, and it clears `TARGETS` only on
`workflow_dispatch`. So without a change, a `no-watermark` verdict would become a comment on an
already-merged PR. For `no-watermark` and `watermark-unreadable`, which are standing conditions not
caused by the push, the verdict ALSO posts to the deduped `action-required` owner issue: it comments on
the open one, or creates it (the V4 path). For these two reasons the body OMITS `SUMMARY_MD` (the
contributor commit subjects) on both the owner-issue post and the PR comment. "Delivering:" would be
false, and `md_esc` does not neutralise `[x](../url)` links or `#N` cross-references on a new surface. Row V21 covers this: a push with a derived PR and
`unproven=no-watermark` → PR comment AND an owner-issue post.

**Runbook and ADR:** `registry-host-replace-dispatch.md` replaces "The delivery paths that are not
list-driven (… no watermark, a watermark that is not an ancestor …) still deliver" with the four-reason
behaviour. The `gate-unproven` table row lists the reasons and their recoveries. §Re-fire after a
refusal gains a `no-watermark` paragraph. ADR-169 gets a dated note (see the ADR section).

## Files to Edit

- `.github/workflows/registry-host-replace-dispatch.yml`: gate step (lookup split, behind / diverged /
  unknown arms, shared `blob_at` + `changed_by_blob`) and verdict step (reason-keyed `gate-unproven`).
- `plugins/soleur/test/registry-host-replace-dispatch-verdict.test.sh`: new RED rows (N*, A*, V17-V21,
  the reason-set pin) and a floor bump.
- `plugins/soleur/test/lib/registry-gate-gh-stub.sh`: the `run list` route stops echoing
  `$STUB_WATERMARK` verbatim. It now runs the gate's OWN `--jq` program through real `jq` over
  `STUB_RUNLIST_JSON` (default: `[{"headSha":"$STUB_WATERMARK","createdAt":"…"}]`, so existing rows and
  `registry-render-delta.test.sh` are unchanged), and refuses any argv outside the modelled flags
  (`--workflow`, `--branch main`, `--status success`, `--limit`, `--json`, `--jq`). N1 = `[]` (jq prints
  `NONE`), N1b/N3b = entries with no `headSha`, N3 = a garbage `headSha`. Without this, the `NONE`
  branch would never run under test (deepen test-design review). New knobs: `STUB_RUNLIST_RC`,
  `STUB_MAIN_STATUS` (unset → the route refuses; `FAIL` → rc 1), and an exact route for
  `api repos/<r>/compare/<STUB_WATERMARK>...refs/heads/main --jq .status`, evaluated through the same jq
  mechanism, so it prints a bare `ahead` exactly as real `gh` does. The route is ordered BEFORE the
  generic `*/compare/*` case, which refuses unexpected argv. A5 asserts that the stub log shows
  `compare/W...refs/heads/main` exactly once.
  Every new knob is off by default, so `registry-render-delta.test.sh` is unaffected.
- `knowledge-base/engineering/operations/runbooks/registry-host-replace-dispatch.md`
- `knowledge-base/engineering/architecture/decisions/ADR-169-what-authorizes-destroying-the-sole-pull-path.md`:
  a dated note.
- `.github/workflows/apply-web-platform-infra.yml`: the break-glass echo line (item 3), the
  `web_host_key`/`image_tag` comments + description, and two error strings (item 4).
- `apps/web-platform/infra/scripts/host-image-coherence-preflight.sh`
- `tests/scripts/test-host-image-coherence-preflight.sh`: T10-T16, the narrowed T9 anchor, and the case-count floor; re-point
  the two `Tracked in #13737` header lines to the follow-up issue.
- `plugins/soleur/test/terraform-target-parity.test.ts`: the new describe and the floor constant.
- `knowledge-base/engineering/operations/runbooks/fresh-host-bootstrap-recovery.md`
- `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md`
  (§web_host_key, §image_tag)
- `knowledge-base/engineering/operations/runbooks/web-host-birth.md` (header paragraph)
- `knowledge-base/engineering/operations/runbooks/web-host-replace.md` (image_tag paragraph)

## Files to Create

None in the repository. One GitHub issue gets created (work Phase 0): the follow-up for #13737's
residual items.

## Implementation Phases

Run only the targeted suites below. The full battery is not run locally without asking the operator.

### Phase 0: follow-up issues (before any `Closes #13737` is written)

1. `gh issue create` the follow-up, titled something like `infra: coherence-gate residuals re-homed
   from #13737 (items 6-8, T7/T9 contract limits)`. Labels: `type/chore`, `domain/engineering`,
   `priority/p3-low`, `deferred-scope-out`; milestone from `knowledge-base/product/roadmap.md`. The body
   quotes items 6/7/8 and every contract limit from the #13737 comments VERBATIM. Owners:
   - item 6 → `plugins/soleur/test/cloud-init-user-data-size.test.ts`
   - item 8 → `plugins/soleur/test/web-host-escrow-preflight-census.test.ts`, cross-referencing #6712
   It also records Ruling F7's ruled-out hard seam refusal and why, and sets re-evaluation criteria.
2. Comment on #6712: after this PR, both dispatch jobs run the preflight, so the remainder is the
   break-glass chain for a fresh web-1. Link the follow-up.
3. File one deferral issue: `registry dispatch: a durable delivery watermark that survives run
   retention`. It comes from the advisor consult: with fail-closed `no-watermark`, the only way
   forward after 90 days of silence is a host-replacing re-fire. A repo variable or tag written only
   after a proven delivery would remove that. Why deferred: it changes watermark semantics for every
   arm and adds a write permission. The no-replace "prove the live host" seed has no evidence
   source (Hetzner does not return a server's user_data). A monthly `schedule` trigger is recorded as
   a REJECTED option (Ruling R6): a cron must never be able to replace the sole pull path.
   Re-evaluation criterion: the first
   `no-watermark` verdict observed, or the next change to the watermark lookup. Labels: `type/chore`,
   `domain/engineering`, `priority/p3-low`, `deferred-scope-out`. Ref #11488, #10205.

### Phase 1: Part B, RED first (Part B lands in its own commits, so it can be reverted alone)

1. Extend the shared stub (knobs above). Re-run the unmutated verdict suite: still green.
2. Add the rows below. They must be RED against today's gate:
   - N1 `NONE`, rc 0 → `no-watermark`; N1b an empty answer, rc 0 → `watermark-unreadable`;
     N3b the literal `null` → `watermark-unreadable`
   - N2 rc 1 → `watermark-unreadable`
   - N3 garbage → `watermark-unreadable`
   - N4 manual + `NONE` → still `deliver=true` (control, must PASS before and after)
   - A1-A4 diverged (identical → false, asserting `blob_reads == 6` AND the ancestry-specific
     sentence / by-value deliver with `render_changed` / unreadable → `ancestry` / template differs →
     render arm)
   - A5 behind & watermark...main `ahead` → false, zero blob reads; A5b same with `identical` → false
   - A6 behind & watermark...main `behind` or `diverged` (rewound main) → `ancestry`
   - A7 the second compare fails (rc 1), and A7b answers a status outside the four → `ancestry`
   - A8/A9 missing or unknown status → `ancestry`, zero blob reads
   - V17 `ancestry` (per-input results printed), V18 `watermark-unreadable` (the two-reruns stop
     line), V19 `no-watermark` (safe-to-leave-red + the exact re-fire line, and the transient re-run
     sentence ABSENT), V20 an unknown reason → generic text printing the raw value. Each row asserts its
     own text is PRESENT, and absence checks are added only on top of that.
   - VS reason-set pin. Collect every `unproven=<lit>` the gate writes AND every
     `changed_by_blob <lit>` call argument. Assert that the helper holds the ONLY non-literal
     `unproven=` write, that the union equals the closed set, that each member has a verdict `case`
     arm (and vice versa), and that the generic arm exists (Ruling R2: keep both).
   - V21 R5 targeting (above).

   Run `bash plugins/soleur/test/registry-host-replace-dispatch-verdict.test.sh` and record the RED
   count in the commit message.
   **Mutation runner (G1-G8, and P1-P8 in Phase 2):** apply each mutant to a throwaway copy made by
   `scripts/soleur-sandbox.sh` (or a `mktemp -d` copy of the touched files). First run the pristine
   copy as an instrument control, which must give rc 0. A mutant counts as caught only when rc is 1
   AND the named row appears in the FAIL lines; rc ≥ 2 means the instrument broke. Record the table in
   the PR body.
3. Implement the gate and verdict changes. Then run:
   - the verdict suite (green; `PASS -lt 64` raised to the new measured count), then
     `bash scripts/guard-vacuity-floor.test.sh`, which builds that floor's mutant;
   - `bash apps/web-platform/infra/registry-render-delta.test.sh` (needs terraform; local terraform
     1.17.2 is present, but the suite pins its own expectations, so use `TF` per its header if it
     requires 1.10.5);
   - `bash scripts/lint-workflow-issue-write-scope.test.sh`;
   - `actionlint` on the workflow, if it is available locally.
4. Runbook + ADR-169 note. Re-derive every sentence against the gate body.

### Phase 2: Part A item 3, RED first

1. Add these rows, RED against today's script and workflow:
   - T10: WANT = GOT = `e3b0…` (empty seed dir) → non-zero exit AND the WANT empty-content `die`
     text. Today it is COHERENT, exit 0.
   - T11: WANT = `e3b0…`, non-empty GOT → exit non-zero with the WANT empty-content `die` text. Today it
     fails as a generic mismatch, so the row asserts the TEXT.
   - T12: non-empty WANT, empty seed → the GOT empty-content `die` text.
   - T13: the `WANT source:` line for both arms (env seam; console arm via a stub `terraform` on PATH),
     plus the INFRA_DIR `default` vs `environment` source.
   - T14: the `GOT source:` line and the final line's sources. Under the SEED seam the final line
     carries `TEST SEAM … do NOT apply`.
   - T15: the break-glass echo line, read from the parsed workflow's `apply` job, carries
     `env -u HOST_SCRIPTS_WANT_HASH -u INFRA_DIR -u HOST_SCRIPTS_SEED_DIR` inside the
     `doppler run … tf-var --` wrapper.
   - T9 narrowed (F7 re-ruling): strip exactly one `-u HOST_SCRIPTS_SEED_DIR` token (assert count == 1),
     then the existing `"HOST_SCRIPTS_SEED_DIR" not in raw` check runs on the rest.
   - The fixture constant `EMPTY=$(printf '' | sha256sum | cut -d' ' -f1)` is asserted equal to the
     literal.
   - T16 cleanup: run the docker path with a stub `docker` (it logs argv and refuses anything other
     than `create`/`cp`/`rm`) against an image holding no host-scripts, with `TMPDIR` set to a fresh
     directory. Assert the empty-GOT refusal, that the argv log shows `create`, `cp` and `rm` (a positive
     control that the temp dir was really made), and that `TMPDIR` is empty afterwards.
   - The case-count floor is EXACT (`-ne`): raise `expected=9` to the measured number of `_report`
     cases (9 + T10-T16 + the EMPTY constant check + the narrowed-T9 count), one `_report` per case.
2. Implement the script and the echo line. Run `bash tests/scripts/test-host-image-coherence-preflight.sh`
   (green; T7/T8 untouched; T9 narrowed as above and otherwise unchanged) and `shellcheck` on the script.

### Phase 3: Part A item 1

1. Write ONE pure function, `bridgeApplyViolations(parsedWorkflow, tfTexts)`, which returns a list
   of named violations. The live tree must give `toEqual([])`. The mutation battery parses the workflow
   ONCE, deep-clones per mutant, and applies each M-row to the cloned bridge step (or the cloned
   `.tf` text map for M9/M10). That scopes each mutant to its target, because a text `replace` would
   land on the first graded apply. Each mutant asserts `toEqual([<its own named violation>])`. Add an
   extractor census row: the raw count of `terraform` … `apply` tokens outside echo/comment lines equals
   the extractor's count, which catches `terraform -chdir=… apply` forms the extractor might miss.
   Use plain `test(` calls, not `test.each`, because `TEST_FLOOR`'s `^\s*test\(` grep does not count
   `test.each` cases.
2. `bun test plugins/soleur/test/terraform-target-parity.test.ts`: green, with `TEST_FLOOR` equal to the
   measured count.

### Phase 4: Part A items 2 and 4 (docs + wording)

1. Rewrite the runbooks and rationale sections, and edit the workflow wording.
2. Run `bun test plugins/soleur/test/workflow-file-size.test.ts`, `python3 scripts/lint-infra-no-human-steps.py`
   on the touched runbooks, and the markdownlint the repo runs for `knowledge-base/` (if available).
   Then `git grep -n 'web-host-create ONLY\|last known-good released\|fresh-boot LUKS provisioner'`
   over the touched files must print nothing.

### Phase 5: the two header re-points + PR body

Point both `Tracked in #13737` lines at the follow-up number. The PR body uses `Closes #13737`,
`Closes #11488`, `Ref #10205`, a `#13691 stays open by design` line, and a `## Changelog`. It states
plainly that #13737 item 1's literal wording ("refuses any target reaching hcloud_server.web") cannot
hold, because every bridge target reaches it through its `connection` block. The guard instead refuses
any flag that NAMES a non-`terraform_data` address, and pins the closed, derived list of resources the
closure reaches, together with each one's bound.

## Open Code-Review Overlap

1 open scope-out touches these files: #7098 (audit the 56 `run:` bodies whose `set` omits `-e`).
**Acknowledge:** a different concern. This PR adds no new `run:` body, and the edited gate body keeps
its `set -uo pipefail` (it runs under GitHub's `bash -e` wrapper, as #7098 documents). #13737 itself
also matched; this PR closes it.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "add a static test that pins its target set (terraform_data only) and refuses -replace / any target reaching hcloud_server.web" [brief] | Design §Part A item 1; Phase 3; `terraform-target-parity.test.ts` | mapped |
| 2 | "route it through web-host-create / web-host-replace or the pinned break-glass chain" [brief] | Design §Part A item 2; `fresh-host-bootstrap-recovery.md` | mapped |
| 3 | "print where WANT came from and refuse the empty-content hash (failing test first)" [brief] | Design §Part A item 3; Phase 2; preflight script + suite | mapped |
| 4 | "stale image_tag wording (web-host-create ONLY vs web-host-replace also reads it; stale LUKS-provisioner claim in the input description; replace job's \"last known-good released version\" error wording vs the preflight's \"released version built from the commit you are applying\")" [brief] | Design §Part A item 4 table; Phase 4 | mapped |
| 5 | "the no-watermark and non-ancestor (diverged/behind/unreadable) arms still default to deliver=true. Correctness fix: write a FAILING test first." [brief] | Design §Part B; Phase 1 | mapped |
| 6 | "share the cap arm's blob_at compare with the ancestry arm, key the verdict on a reason cap/ancestry; the no-watermark arm has no ref to compare, so it must fail closed rather than deliver" [brief] | Design §Part B (shared `blob_at`, reason set, no-watermark refusal) | mapped |
| 7 | "Update the runbook and gate-unproven wording to match." [brief] | `registry-host-replace-dispatch.md`; verdict `case` | mapped |
| 8 | "do NOT change cloud-init-registry.yml … do NOT use Closes/Fixes for it. Mention in the PR body only that it stays open by design." [brief] | AC-B9, Phase 5 | mapped |
| 9 | "do NOT close #10205 from the PR" [brief] | Phase 5 (`Ref #10205`) | mapped |
| 10 | "Closes #13737" / "Closes #11488" [brief] | Phase 5 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| registry gate + verdict edits | asks 5-7 | asked |
| stub knobs | — | inferred — justification: the RED rows of ask 5 cannot be expressed through the refusing stub without them (learning 2026-09-25: stubs mirror real argv) |
| runbook + ADR-169 note | ask 7 ("Update the runbook") | asked (ADR note: inferred — justification: ADR-169 records which arms may destroy the sole pull path, so a semantic change it does not record leaves the ADR false; plan Phase 1 step 4) |
| bridge describe in parity suite | ask 1 | asked (runtime TF_*/auto-load prelude: inferred — justification: Rulings R3/S1, a static flag pin is bypassable through exported TF_* names and auto-loaded files) |
| preflight script + T10-T16 | ask 3 | asked; the T15 / break-glass `env -u` line is inferred — justification: Ruling F7, which closes the shell-inheritance half of ask 3 on the one caller that does not pass WANT |
| recovery runbook | ask 2 | asked |
| workflow wording, rationale, birth/replace runbooks | ask 4 | asked (`web-host-birth.md` / `web-host-replace.md`: inferred — justification: they carry the same stale "last known-good" / "web-1" image_tag sentences ask 4 names) |
| follow-up issue + header re-points | ask 10 ("Closes #13737") | inferred — justification: closing #13737 would orphan the residuals its comments track and the two "Tracked in #13737" headers (`wg-when-deferring-a-capability-create-a`, Ruling F8) |
| #6712 comment | brief: "mention it only if your research shows overlap" | asked |

### Split Assessment

- Subsystems touched: 5 — `.github`, `plugins/soleur`, `apps/web-platform`, `tests`, `knowledge-base`.
  This is over the 4-root threshold.
- Planned files: 15 | Estimated changed lines: ~700 (tests ~380, gate ~120, script ~30, docs ~170)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: **single PR**, as the brief asks ("One bundled PR"). Part B lands in its own
  commits so it can be reverted alone.

## User-Brand Impact

- **If this lands broken, the user experiences:** for Part B, either a registry user_data change that is
  not delivered (red run + verdict issue; the old image-pull host keeps serving), or, in the defect
  being fixed, an unneeded destroy-and-recreate of the sole image-pull host. That opens a window where
  deploys of `app.soleur.ai` cannot pull images. For Part A, a fresh web host that boots dark (never
  serves, held at LB weight 0), or an unpinned recreate an operator follows from a stale runbook.
- **If this leaks, the user's workflow is exposed via:** nothing new. No credential, user data or
  secret crosses a new boundary. The preflight prints hashes and paths only; the gate prints SHAs and
  reasons.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** every failure mode degrades deploy or host-birth
  availability for the whole platform and is loud (red runs, verdict issues, a dark host held out of
  the pool). None exposes or corrupts one user's data, so not `single-user incident`.
- *Added 2026-12-09 (review, #13737, user-impact 1-3):*
  - **An outage caused by a bad newest release:** pin `image_tag` to the last known-good release
    whose baked host-scripts match the commit being applied. The coherence preflight compares the
    host-scripts hash only; it does not catch a bad app build, so it will pass the bad release too.
    If the bad release also changed host-scripts, the preflight refuses the last known-good release
    too (its baked host-scripts no longer match main): revert the bad commit on main (or re-release
    from a fixed main), then dispatch.
  - **Recovering from `no-watermark`** is a deliberate `workflow_dispatch` re-fire that rebuilds
    the registry host: a planned pause in image pulls for `app.soleur.ai` deploys. Schedule it
    outside a release window.
  - **A bridge refusal** (the un-graded bridge apply's runtime `TF_*` / auto-load / dirty-tree /
    hidden-flag / workspace checks). Per ruling E1 these refusals run first in the main
    `Terraform apply` step, before the graded apply, so a refusal applies nothing; the bridge step
    keeps a copy as a recheck. Until it clears it holds back the merge's WHOLE apply: every graded
    target (e.g. Cloudflare/DNS, Doppler service tokens, Better Stack monitors and heartbeats, hcloud firewalls) and the bridge deliveries (the LUKS
    unlock token install, the cosign trusted root, the registry config, web-host hardening). A stray
    `TF_*` Doppler key therefore reds every merge's apply until it is removed, so an urgent DNS fix
    merged meanwhile waits. The `[skip-web-platform-apply]` token only greens a merge's run: it skips
    the apply and does not perform it, so deliveries wait for the fix PR's merge. The failing step is `Terraform apply`. It is loud and non-destructive. A bridge failure for other reasons (SSH, the tunnel) can
    still leave a rotation half-applied, as it could before this PR.

## Observability

```yaml
liveness_signal:
  what: "every push run of registry-host-replace-dispatch.yml ends green with deliver=true|false, or red with a gate-unproven verdict naming its reason"
  cadence: "per push touching a render input or the workflow (several per week, measured from gh run list)"
  alert_target: "the verdict step's comment on the delivering PR / tracker, or the action-required owner issue"
  configured_in: ".github/workflows/registry-host-replace-dispatch.yml (verdict step, if: always())"
error_reporting:
  destination: "GitHub Actions ::error:: annotation + the verdict comment/issue (kind=gate-unproven, reason in body)"
  fail_loud: true
failure_modes:
  - mode: "no successful prior run (retention aged out)"
    detection: "gate exit 1 with unproven=no-watermark"
    alert_route: "action-required owner issue (deduped onto the open one)"
  - mode: "run-list or compare-status read failure"
    detection: "gate exit 1 with unproven=watermark-unreadable|ancestry"
    alert_route: "verdict comment / owner issue"
  - mode: "preflight sees an empty-content hash"
    detection: "host-image-coherence-preflight.sh ::error:: 'sha256 of empty content', non-zero exit in the web_host_create/web_host_replace run"
    alert_route: "the dispatch run goes red before any terraform apply (existing apply-failure channel)"
  - mode: "a future edit widens the bridge apply"
    detection: "terraform-target-parity.test.ts red in CI before merge"
    alert_route: "PR check"
logs:
  where: "GitHub Actions run logs + step summaries (gh run view --log)"
  retention: "GitHub default run retention (90 days)"
discoverability_test:
  command: "grep -o 'unproven=no-watermark' .github/workflows/registry-host-replace-dispatch.yml"
  expected_output: "unproven=no-watermark"
```

> **Superseded 2026-12-09 (review, #13737, architecture A5):** the first failure mode above,
> "no successful prior run (retention aged out)", reads as **"no successful main run in the
> retained run history"**. Run records are not removed at 90 days (oldest retained run of this
> workflow: 2026-08-16, 115 days old; see the Cut List supersession note), so on this workflow's
> cadence the mode is close to "first run ever". Only an exact `NONE` answer with rc 0 reaches it;
> an empty or `null` answer is `watermark-unreadable`. The `logs.retention` value is about logs
> and stays.

## Architecture Decision (ADR/C4)

### ADR

**Amend ADR-169** with a dated note under `Amendment 2026-08-16 — merge-to-main now authorizes a
volume-preserving registry replace (#7555)`: `> **Note 2026-12-09 (#11488):** …`. The note records
that the push arm no longer delivers on a missing, unreadable or non-ancestor watermark. It lists the
four `unproven` reasons. It states that `behind` is `deliver=false` only when a second compare
shows the watermark still in `main`'s history, because the watermark then contains the head and
delivering would roll the host back. Otherwise `behind` is `ancestry`. It states that the manual re-fire
arm is unchanged and is the only route forward from `no-watermark`. No new ADR: this narrows the
authorization the 2026-08-16 amendment granted. It does not create a new decision. (Status: amended in
place; the ordinal is not new, so no collision gate applies.)

### C4 views

No C4 impact. What was checked at plan time: every element declaration in `model.c4` (the
`= actor|system|container|component` lines: `founder`, `github`, `infra.hetzner`, `infra.bastion`,
`zotRegistry`, `ghcr`, `sigstore`, …). Also every edge among `github`, `hetzner` and `zotRegistry`:
`github -> hetzner` (the Hetzner control-plane API), `hetzner -> zotRegistry` (pulls, consumer probe),
`github -> zotRegistry` (the restore path), and `tunnel -> zotRegistry`. The enumeration: (a) external
human actors: no new one. `founder` already dispatches and reads verdicts. (b) external systems:
GitHub, Hetzner, zot and GHCR are unchanged, with no new vendor. (c) containers and stores: none
added. (d) access relationships: unchanged. The gate narrows WHEN an existing GitHub-driven
registry replace fires, not who or what it connects. `views.c4` (164 lines) and `spec.c4` (54 lines)
define views and styles only, and this PR changes no element they include. **Work-phase task:** read
the three files in full once more and confirm no element description is falsified. The candidate is
any description claiming the dispatcher "delivers on every merge", which `grep -n 'dispatch' model.c4`
locates. The derived cardinalities are backed by a green
`bash plugins/soleur/test/c4-count-parity.test.sh` run on this branch (2026-12-09: `ALL TESTS PASSED`).

### Sequencing

The ADR note lands in this PR, with the gate change it describes.

## Guard Contract

### Guard 1 — un-graded bridge apply flag closure

**Property.** No `terraform apply` in `apply-web-platform-infra.yml` that skips a saved, graded plan can
carry a flag outside {`-auto-approve`, `-input=false`, `-var="ssh_key_path=${CI_SSH_PUB}"`,
`-target=terraform_data.<SSH-provisioned name>`}, or run with an exported non-`TF_VAR_` `TF_*` name or a
Terraform auto-loaded file in `INFRA_DIR` (runtime refusals, pinned present). The non-`terraform_data` resources its dependency closure reaches form a closed,
derived list, and each member's bound stays wired: the graded main plan reaches `hcloud_server.web`,
and `hcloud_volume.workspaces_luks` keeps `prevent_destroy`.

**Assembly.** Every logical `run:` line, in every job and step of the parsed workflow, whose command is
`terraform apply` (the chokepoint is the terraform CLI invocation, not a step name); the bridge
step's runtime `TF_*`-name and auto-loaded-file refusal lines; the derived `collectSshProvisioned()` set from
`apps/web-platform/infra/*.tf`; the bridge targets' `.tf` bodies (for the reached-resource list); the
main plan step's `-target` set resolved to `.tf` bodies.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| M1 | add `-replace='hcloud_server.web["web-2"]'` to the bridge apply | RED (flag outside the closed set) |
| M2 | add `-target=hcloud_server.web` after a compliant `-target=terraform_data.…` (second member after a compliant first) | RED |
| M3 | add `-destroy` | RED |
| M4 | add `-target=terraform_data.not_declared_anywhere` | RED (not in the derived SSH set) |
| M5 | add a second step in another job: `terraform apply -auto-approve -target=terraform_data.fail2ban_tuning` | RED (un-graded set has 2 members; the guard's own dispatch) |
| M6 | delete the bridge step's `TF_*` allow-set refusal line, or move it after the apply | RED each |
| M11 | runtime: run the bridge step's refusal prelude (extracted from the parsed step) under `bash -e` with `TF_CLI_CONFIG_FILE=/tmp/x` exported | exit 1 naming `TF_CLI_CONFIG_FILE`. Control: only `TF_VAR_a` and `TF_IN_AUTOMATION` exported → exit 0 |
| M12 | runtime: run the same prelude in a temp INFRA_DIR containing `x.auto.tfvars` (then `y_override.tf`) | exit 1 each. Control: a temp dir holding only `main.tf` and `tfplan` → exit 0 |
| M9 | add a reference to `hcloud_volume.workspaces_sibling` in a temp copy of a bridge target's `.tf` body | RED (the reached list grows) |
| M10 | drop `prevent_destroy = true` from `hcloud_volume.workspaces_luks` in a temp `.tf` copy | RED (the member's bound) |
| M7 | change the bridge `if:` to `always() && steps.ssh_token_gate.outputs.ssh_apply_skip != 'true'` | RED |
| M8 | delete every main-plan `-target` whose resource references `hcloud_server.web` | RED (the bound) |

**Harness rows.** H1: an extractor that returns zero un-graded applies (simulate a step rename that
hides it) → RED through the "exactly one member" assertion and the ≥20-target floor, never a vacuous
pass. H2 (must-PASS, not the canonical): the real workflow with the bridge `-target` lines reordered and
quoted (`-target='terraform_data.x'`) → PASS. H3 (must-PASS): a synthetic new SSH-provisioned
`terraform_data` added to a temp copy of the `.tf` set and to the bridge list → PASS.

**Anchor.** The allowed flag set lives in the test, and the target universe is DERIVED from the `.tf`
files. A single diff that adds `-target=hcloud_server.web` to the workflow cannot also make it pass
without editing the test's literal flag set, which a reviewer sees in the same PR.

### Guard 2 — preflight refuses empty-content hashes and states provenance

**Property.** `host-image-coherence-preflight.sh` exits non-zero whenever WANT or GOT equals
`sha256("")`, before the comparison. Every run prints exactly one WANT, INFRA_DIR and GOT provenance
statement. The break-glass caller clears inherited seams.

**Assembly.** The script's WANT resolution (env seam vs `terraform console`), its GOT resolution (SEED
seam vs `docker cp`), the comparison; the single non-production caller (the `host_creates` HALT
break-glass echo line). The two production callers are pinned by T9 and unchanged.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| P1 | delete the WANT empty check | T11 RED (falls to the generic mismatch text). T10 stays green, because the GOT check catches both-empty |
| P2 | delete the GOT empty check | T12 RED |
| P3 | move both empty checks AFTER the `GOT != WANT` compare-and-exit (reorder, not delete) | T11/T12 RED (a single empty side hits the mismatch exit first) |
| P4 | drop the `WANT source:` line, or print it only on the console arm | T13 RED |
| P5 | drop `-u HOST_SCRIPTS_WANT_HASH` from the break-glass line | T15 RED |
| P6 | delete the `-u HOST_SCRIPTS_SEED_DIR` token | T15 RED (and T9's exactly-one count) |
| P7 | add `HOST_SCRIPTS_SEED_DIR=x` anywhere else in the workflow (second mention, after a compliant first) | T9 RED |
| P8 | record INFRA_DIR's source AFTER the default is filled in | T13's `default` arm RED |

**Harness rows.** The fixture constant `EMPTY=$(printf '' | sha256sum | cut -d' ' -f1)` is asserted
equal to the literal `e3b0c442…b855` (a drifted fixture → harness RED). Must-PASS: T1, a non-empty
seed with the matching hash → exit 0, with provenance lines present.

### Guard 3 — registry gate never delivers a push without a proven change

**Property.** On a `push` event, the gate writes `deliver=true` only after a readable watermark whose
range or blob compare proves a render input changed. A missing, unreadable, non-ancestor or unknown
watermark relation exits 1 with `unproven=<reason in the closed set>`, or writes `deliver=false`
(`behind` with the watermark still in `main`'s history, or identical blobs).

**Assembly.** Every `echo "deliver=…"` / `unproven=…` write in the `gate` body (the chokepoint is
`$GITHUB_OUTPUT`). The verdict step's `GATE_UNPROVEN` dispatch. The shared stub's routes (what the gate
may ask).

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| G1 | restore `deliver=true; exit 0` in the no-watermark branch | N1 RED |
| G2 | collapse the lookup back to `[[ =~ ]] \|\| BEFORE_SHA=""` (rc≠0 becomes `none`) | N2 RED (wrong reason) |
| G3 | restore `deliver=true; exit 0` for `diverged` | A1 RED |
| G4 | treat `behind` like `diverged` (blob compare) | A5 RED (blob reads > 0) and A6 RED |
| G5 | skip the second compare (behind → always false) | A6 RED |
| G6 | write `unproven=` AFTER `exit 1` (reorder) | N1/A3 RED (no unproven output read) |
| G7 | add a new reason `unproven=foo` in the gate with no verdict arm | VS RED |
| G8 | the verdict `case` loses the `no-watermark` arm (falls to generic) | V19 RED (re-fire wording) |
| G9 | drop the `NONE` branch of the lookup's jq (back to `sort_by … \| last \| .headSha`) | N1 RED (an empty list prints nothing, so it becomes `watermark-unreadable`) |
| G10 | drop `--status success` from the lookup | the stub refuses the argv, so every push row is RED |

**Harness rows.** The stub's `$STUB_ERR` assertion after every gate run (an unexpected request → RED).
The stub's `compare/<watermark>...refs/heads/main` route answers only when `STUB_MAIN_STATUS` is set, so any
non-`behind` row that asks it is refused (the second compare is reachable only from the behind arm). Must-PASS: N4 (manual dispatch still delivers), K1 (cap arm
unchanged), and R0 (a rename of an unrelated file).

## Acceptance Criteria

### Pre-merge (PR)

- AC-A1: `bun test plugins/soleur/test/terraform-target-parity.test.ts` passes. `TEST_FLOOR` equals
  `grep -cE '^\s*test\(' plugins/soleur/test/terraform-target-parity.test.ts` after the change. Each of
  M1-M12 drives the new describe RED, demonstrated in the suite's own mutation battery.
- AC-A2: `fresh-host-bootstrap-recovery.md` §Recover contains no bare `terraform apply` outside the
  break-glass chain's `-var image_name="$PINNED"` form. Step 3 names `web-host-replace`,
  `web-host-create` and the PINNED-IMAGE CHAIN, and cites #6712 for web-1.
- AC-A3: `bash tests/scripts/test-host-image-coherence-preflight.sh` passes with T10-T16. T10 was RED
  against the pre-change script: both sides `e3b0…` exited 0.
- AC-A4: `git grep -n 'web-host-create ONLY\|last known-good released\|fresh-boot LUKS provisioner' -- .github/workflows/apply-web-platform-infra.yml knowledge-base/engineering/operations/runbooks/`
  prints nothing.
- AC-A5: `bun test plugins/soleur/test/workflow-file-size.test.ts` passes (`apply-web-platform-infra.yml`
  < 490,000 B).
- AC-A6: the two `Tracked in #13737` lines name the follow-up issue number, and that issue exists and
  quotes items 6/7/8 plus every contract limit.
- AC-B1: `bash plugins/soleur/test/registry-host-replace-dispatch-verdict.test.sh` passes. The commit
  that adds N1/N1b/N2/N3/N3b, A1-A9 (with A5b/A7b), V17-V21 and VS records that they were RED on the pre-change gate.
- AC-B2: `bash apps/web-platform/infra/registry-render-delta.test.sh` passes (shared-stub compatibility).
- AC-B3: the gate never writes `deliver=true` on a push when the watermark lookup returns rc≠0 or
  an empty, `null`, garbage or `NONE` answer (N1/N1b/N2/N3/N3b).
- AC-B4: `behind` writes `deliver=false` with zero blob reads ONLY when `compare/<watermark>...refs/heads/main` is
  `ahead`/`identical` (A5/A5b). Otherwise it writes `unproven=ancestry` (A6/A7/A7b).
- AC-B5: every `unproven=` value the gate writes, literal or through a `changed_by_blob <lit>`
  argument, is in {cap, ancestry, watermark-unreadable, no-watermark}. Each has a verdict `case` arm,
  and the generic arm exists (VS).
- AC-B10: before merge, `gh run list --workflow=registry-host-replace-dispatch.yml --branch main --status success --limit 1 --json headSha`
  returns one run (a watermark exists, so the merge run cannot refuse with `no-watermark`). And
  `gh api repos/jikig-ai/soleur/compare/<that headSha>...<PR head> --jq '[.files[].filename]'` lists
  none of the three render inputs.
- AC-B6: the K1-K9 / R0-R4 / V16 rows are unchanged and green (cap behaviour preserved byte-for-byte in
  its `::error::`).
- AC-B7: `registry-host-replace-dispatch.md` no longer says the no-watermark or non-ancestor paths
  "still deliver". ADR-169 carries the 2026-12-09 note.
- AC-B8: the C5 change-step row still passes: a diverged delivery's attribution reads
  `attribution unproven`.
- AC-B9: `git diff --name-only origin/main...HEAD` lists none of
  `apps/web-platform/infra/cloud-init-registry.yml`, `apps/web-platform/infra/zot-registry.tf` or
  `apps/web-platform/infra/variables.tf`. The merge push therefore runs the dispatcher as a
  registration-only `deliver=false` and never replaces the registry host.
- AC-X1: the PR body has `Closes #13737` and `Closes #11488` (body, not title), `Ref #10205`, one line
  saying #13691 stays open by design (no `Closes`/`Fixes`/`Resolves` before `#13691`), the item-1
  wording statement from Phase 5, and a `## Changelog`.

### Post-merge

- AC-PM1: the merge's push run of `registry-host-replace-dispatch.yml` concludes `success` with
  `deliver=false`. Read it with
  `gh run list --workflow=registry-host-replace-dispatch.yml --limit 1 --json conclusion,headSha`
  and the gate's `deliver=false` output. The exact sentence depends on the watermark...merge range,
  which may include other merged PRs, so either `deliver=false` sentence is accepted.
- AC-PM2: the merge's push run of `apply-web-platform-infra.yml` concludes `success`. The bridge step's
  flags are unchanged, so it applies exactly as before.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings F1-F8 (2026-12-09) shape the design. Static guard only for the bridge
apply. Provenance over seam refusal in the preflight. Four-reason fail-closed gate, with `behind`
resolved by a second `watermark...main` compare (plan-review rulings R1-R6). #13737 closes behind a
verbatim follow-up. CTO risks 1-4 are folded: attribution is already handled by the helper, issue dedup goes via the owner issue, the
timeout comment is re-derived, and every new arm has a fixture row.

No Product, Marketing, Legal, Finance, Sales, Operations or Support implications: an internal CI-gate
and operator-runbook change with no user-facing surface, no new vendor, no data processing and no
cost. Product/UX Gate: NONE (no UI-surface file in either Files list).

## Test Scenarios

The RED-first scenarios are the rows named in the phases and the Guard Contract. Additional checks:

- A diverged range whose `files` array is absent still reaches the blob compare (the `files` check
  applies to `ahead`/`identical` only). A new row asserts it.
- Every refusal row (N*, A* with an `unproven` outcome) also asserts: rc = 1, `unproven=` present,
  and NO `deliver=` line in the gate's output. This catches the `$( changed_by_blob )` subshell trap,
  which G6 alone does not.
- A3 asserts `unproven=ancestry` AND its `::error::` text, not only rc 1, so a `set -u` abort
  (rc 1, no reason) cannot pass as A3.
- N3b: a run list whose entries lack `headSha` (the stub answers `null`) → `watermark-unreadable`.
- Preflight: INFRA_DIR unset → its provenance says `default`. On an empty-GOT refusal through the
  docker path (stubbed `docker`), the extraction temp dir is removed.

## Sharp Edges

- `terraform-target-parity.test.ts` carries a `TEST_FLOOR` (`>=`; 425 on main vs 429 actual).
  Re-derive it from the measured count after every rebase, because open PR #13684 edits the same file.
- The cap arm's `::error::` text is asserted by K6-K6e. Keep it byte-identical while moving `blob_at`.
- `gh run list --jq 'sort_by(.createdAt) | last | .headSha'` prints NOTHING (rc 0) on an empty list
  (measured 2026-12-09 with `--branch no-such-branch-xyz`), not the string `null`. A non-existent
  workflow gives rc 1. So the lookup's jq emits an explicit `NONE` for an empty list. Every other
  non-40-hex answer is `watermark-unreadable`.
- Never call `changed_by_blob` (or any helper that exits) inside `$( )`.
- Every `gh` call in the gate uses the `out="$(…)" || rc=$?` form. A bare `x=$(gh …)` under the
  runner's `bash -e` aborts the step as `gate-failed`.
- The stub refuses unknown requests, and the gate discards `gh` stderr. A row is only valid when
  `$STUB_ERR` is empty after it.
- Do not edit the production jobs' preflight run blocks: T9 pins them line for line.
- The verdict marker format is read by the runbook's jq. Keep `kind=gate-unproven` and put the reason
  in the body.
- `diverged` + identical render-input blobs → `deliver=false`, and that green run becomes the next
  watermark at a SHA the host was never "delivered". That is correct for the same reason as the cap
  arm: the three inputs are byte-identical, so their render, by-value variables and wiring text are
  identical too. The residual is what the runbook's "What it still cannot see" already names (the
  live Hetzner catalog, a terraform/provider version change), and it is unchanged by this PR.
- Runbook edits stay inside the existing `<!-- lint-infra-ignore -->` blocks where they prescribe
  dispatches, and never add an SSH step (`hr-no-ssh-fallback-in-runbooks`).
