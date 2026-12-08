---
title: "chore(infra): remove the temporary v0.415.0 zot recovery shim (#13134)"
date: 2026-12-08
slug: chore-remove-v0415-zot-recovery-shim
branch: feat-one-shot-13134-remove-v0415-shim
issue: 13134
closes: 13134
type: chore
priority: p2
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
lane: cross-domain
---

# chore(infra): remove the temporary v0.415.0 zot recovery shim

## Enhancement Summary

**Deepened on:** 2026-12-08
**Sections enhanced:** Phase 1 (T7-T9), Guard Contract, Observability, Phase 3, Research Insights
**Agents used:** soleur:engineering:cto (rulings F1-F6), soleur:engineering:review:dhh-rails-reviewer,
soleur:engineering:review:kieran-rails-reviewer, soleur:engineering:review:code-simplicity-reviewer,
soleur:engineering:review:test-design-reviewer, soleur:engineering:research:learnings-researcher

### Key Improvements

1. T7 matches the boot-hash definition and the templatefile argument with anchors bounded on both sides, so a
   prefixed or appended ternary cannot pass; T8's stub is strict (exit 64 on any other argv/stdin) and checks `$PWD`.
2. T9 sweeps `:(glob)` paths after joining continued lines, and each host job must hold exactly one non-echo console
   call, so a second call cannot hide from the floor.
3. Phase 3.1 now compares what main actually injects (`host_scripts_boot_hash`, default image) against the branch's
   `host_scripts_content_hash`; the earlier form compared a value with itself and could not fail.
4. The discoverability probe is a 1-command `git grep -c` with literal expected output (the suite form tripped the
   Check 10 suite and prose-output rejects), and the Observability YAML now parses.

### New Considerations Discovered

- `terraform init` under `/tmp` (tmpfs) failed with `disk quota exceeded`; use `$HOME/.cache`.
- Mutation row 6 can only go RED on a full run: `--affected` runs this suite only when one of its six declared paths
  changes (ruling F4 keeps the edges).
- A push-triggered apply could receive `image_name` through Doppler's tf-var transform rather than the
  `variables.tf` default; either way no running host changes, because `user_data` is `ignore_changes`.

## Overview

PR #13132 added an exact-digest exception to the web host boot-hash contract so web-2 could be rebuilt from the
v0.415.0 image while the zot mirror bridge was down (#12937). Its four removal conditions now hold. This plan
reverts the exception so every image is checked against the normal host-scripts tree hash again, which means a
`v0.415.0` pin is refused by the coherence preflight like any other stale image.

The change is a hand revert of the files #13132 touched (later commits touched the same files, so not
`git revert`), plus a replacement for the T7 test arm that pinned the shim. No running host changes: the only
consumer of the reverted local is `hcloud_server.web`'s `user_data`, which carries `ignore_changes = [user_data]`,
and for every image other than the shim digest the conditional already resolved to the tree hash.

## Convergence gate (cite verbatim in the PR body)

All four #13134 conditions were read on 2026-12-08:

1. Cloudflare tunnel restored: `verify-tunnel-ingress-origin.sh` passed 2026-11-29T21:08:57Z (comment 7262652848
   on the Cloudflare migration epic #12931).
2. Current release mirrored in zot with digest verified: v0.415.1 index
   `sha256:003d15ce4c97a33e6a8e13931ab2e1d3431c7795dba83efabd9ea2bbe31aaf32` (comment 7247752783).
3. web-2 replaced a second time onto v0.415.1: apply-web-platform-infra run 46203954064, zot-served fresh boot PASS
   (comment 7247907311).
4. Normal release fan-out resumed after convergence: deploy run 47962253894 (2026-12-08, sha 599422a01e),
   `verify-peer-deploy` success, peer 10.0.1.11 (web-2) reported v0.424.3 complete; apply-deploy-pipeline-fix last
   run 47857249596 success.

## Research Reconciliation — Brief vs. Codebase

| Brief claim | Reality (origin/main 599422a01e) | Plan response |
|---|---|---|
| Shim at `server.tf` ~385-405 | Comment block 382-400, locals 401-407, consumer `host_scripts_content_hash = local.host_scripts_boot_hash` at :495 | Delete 382-407; consumer back to `local.host_scripts_content_hash` |
| T7 arm at test ~122-195 | Confirmed (`t_recovery_shim_wired`, 122-196, called at :204) | Replace with three cases (T7-T9) plus a case-count floor |
| "any preflight/cloud-init wiring it pins" | T7 pins: server.tf locals, `host-image-coherence-preflight.sh:71` console call, the two workflow console calls (:4906, :5319), and cloud-init's boot recompute. cloud-init itself was not changed by #13132 | Revert the three console calls; keep the cloud-init checks (they are the boot side of the same contract) |
| Workflow text at ~793 and ~64 | Also two `::error::` hints at :4867 and :5284 name v0.415.0, and the break-glass hint at :795 names `local.host_scripts_boot_hash` | Revert all five sites |
| Runbook ~817-856 | `v0.415.0` at :817, :820, :856; digest at :821, :826 | Rewrite step 4 and two step-5 bullets per ruling F2 |
| Check whether the plan for web hosts stays no-op | `host_scripts_boot_hash` feeds only `hcloud_server.web` user_data (ignore_changes); no `triggers_replace` reads `host_scripts_*` or `var.image_name` | Value check is the primary gate; PR plan 0-change is secondary |

## Research Insights

### Premise Validation

- #13134 OPEN, no closing PR. #12937 CLOSED 2026-11-28. #12931 OPEN (epic; out of scope).
- `collision-precheck.sh 13134`: one hit, PR #13708, which is this branch's own draft PR. No foreign run.
- Shim present on origin/main: `git grep zot_bridge_recovery_v0415` hits `server.tf:401-405` and the test only.
- The design was already ruled once: R6 (CTO agent, 2026-12-07) in the archived
  `specs/archive/20261207-180814-feat-one-shot-zot-arc-10205-residuals/decision-challenges.md`, and the archived plan
  `plans/archive/20261207-180814-2026-12-07-chore-zot-registry-arc-10205-residuals-plan.md` §Phase 6 scoped this PR
  (PR-B). This plan carries that forward and adds rulings F1-F6 (2026-12-08).

### Property List

- P1: The boot hash injected into a new web host's user_data is independent of the image name, so a stale image
  (including v0.415.0) fails the boot check and the off-host preflight like any other.
- P2: The off-host preflight (standalone script and both dispatch jobs) compares against the same Terraform value
  that `hcloud_server.web` injects.
- P3: No live operator text (workflow input description, error hints, runbook) presents v0.415.0 as a usable image.
- P4: Merging changes nothing on web-1 or web-2.

### Cut List

- `host_scripts_boot_hash` local: bought image-dependence for the shim only; P1 needs it gone. Cut.
- `-var image_name=${PINNED}` on the three `terraform console` calls: needed only to select the shim branch; the tree
  hash does not read `var.image_name`. Cut. The `terraform plan`/`apply` calls keep their `-var image_name` (they
  set the image a host boots).
- `scripts/lib/test-affected-paths.sh` edges added by #13132: still needed, the replacement cases read the same six
  paths (ruling F4). Kept, no edit.

### Measured values

On a scratch copy of origin/main 599422a01e with a local-backend override and no credentials (Terraform 1.17.2,
`$HOME/.cache/soleur-tfval-13134/main`):

```text
terraform console -var image_name=ghcr.io/jikig-ai/soleur-web-platform:latest <<<'local.host_scripts_boot_hash'
"718feaffc30e58c7297312faba43b950e58d7b8f53bd741830bdfa087938674d"
terraform console -var image_name=ghcr.io/jikig-ai/soleur-web-platform@sha256:bc3e411c...42ccb4b <<<'local.host_scripts_boot_hash'
"8b7b79ba551310b835469e73d1d24945f360ceff35d8d749498a5245dda521a8"
terraform console <<<'local.host_scripts_content_hash'
"718feaffc30e58c7297312faba43b950e58d7b8f53bd741830bdfa087938674d"
```

The first `terraform init` under `/tmp` (tmpfs) failed with `disk quota exceeded` while unpacking the github
provider. Use a directory under `$HOME/.cache` with `TF_PLUGIN_CACHE_DIR` set.

### Code facts

- `apps/web-platform/infra/server.tf:378` `host_scripts_content_hash = sha256(join("", sort([for f in
  local.host_script_files : filesha256(...)])))`; `host_script_files` starts at :214.
- `server.tf:719` `ignore_changes = [user_data, ssh_keys, image, placement_group_id]` on `hcloud_server.web`
  (`for_each = var.web_hosts`, so both web-1 and web-2).
- `rg 'local\.host_scripts|var\.image_name' apps/web-platform/infra/*.tf`: the hash locals are read only at
  `server.tf:495`; `var.image_name` is read at :404 (shim), :486 (templatefile `image_name`) and `web-probe.tf:23`.
- Push paths: `apply-web-platform-infra.yml` (`apps/web-platform/infra/**` and its own path) and
  `apply-deploy-pipeline-fix.yml` (lists `apps/web-platform/infra/server.tf`) fire on merge.
  `validate-vector-config.yml` lists `apps/web-platform/infra/*.sh`, which does not match `infra/scripts/`. The
  `deploy_pipeline_fix` and `deploy_pipeline_fix_web2` `triggers_replace` hash `file(...)` inputs and
  hooks/webhook/ghcr-deny locals, none of which this PR edits (CTO read).
- Push-triggered applies pass no `image_name`; the default is `ghcr.io/jikig-ai/soleur-web-platform:latest`
  (`variables.tf:67-71`).
- PR-time plan: `infra-validation.yml` posts a sticky `terraform plan` comment for the web-platform root.
- Pre-shim text (from `852b086502^`): input description at :75 of that tree; hint tails at :4895 and :5312; crane
  hint used `:latest`.
- No ADR records the shim (`git grep -n 12937 knowledge-base/engineering/architecture/decisions` hits only
  ADR-329/331, which are about the tunnel). Removing it restores ADR-080's invariant; no ADR or C4 change.

### Citations verified live (2026-12-08)

```text
gh pr view 13132  -> MERGED  fix(infra): admit the v0.415.0 zot image for web-2 recovery
gh pr view 13708  -> OPEN    WIP: feat-one-shot-13134-remove-v0415-shim
gh issue view 13134 -> OPEN; 12937 -> CLOSED; 12931 -> OPEN; 13688, 6126, 6897, 2197 -> OPEN
gh run view 46198436203 -> Apply web-platform infra, success, 2026-11-28T22:47:55Z, 852b086502 (first replace)
gh run view 46203954064 -> Apply web-platform infra, success, 2026-11-28T23:56:10Z, 7d736b7e59 (second replace)
gh run view 46202756114 -> Web Platform Release, success, 2026-11-28T23:40:50Z (v0.415.1 mirrored)
gh run view 47962253894 -> Web Platform Release, success, 2026-12-08T01:24:16Z, 599422a01e
gh run view 47857249596 -> Apply deploy-pipeline-fix, success, 2026-12-07T15:41:58Z
gh run view 47940896148 -> Apply web-platform infra, success, 2026-12-07T23:05:48Z, 8971711fe3
comments 7262652848, 7247752783, 7247907311 -> on #12931, bodies match the convergence readings
git merge-base --is-ancestor 852b086502 origin/main -> true
```

### Institutional learnings applied

- `knowledge-base/project/learnings/2026-12-01-i-pinned-the-template-source-and-each-round-found-a-new-escape-until-i-pinned-the-parsed-render.md`
  and `2026-07-27-my-assertion-pinned-the-text-not-the-shell-that-runs-it.md`: T8 executes the preflight script
  with a stub `terraform` instead of grepping it.
- `knowledge-base/project/patterns/guard-pins-artifact-not-wiring.md`: the replacement pins the wiring (which local
  each consumer evaluates), not the digest/hash literals.
- `2026-07-19-my-own-mutation-battery-was-the-false-confidence.md`: run the mutation matrix below by hand, including
  rows you did not write first.
- `2026-07-26-cloud-init-comment-is-a-live-host-input-and-an-unreadable-vendor-limit-decays.md`: `ignore_changes =
  [user_data]` hides value changes from a plan, so the plan cannot be the primary gate.
- `2026-11-26-i-excused-a-live-value-because-the-plan-could-not-carry-it-and-never-checked-that-it-did-not.md`:
  before deleting the exception, assert no live input carries the excused digest.
- `2026-10-05-registering-a-suite-is-itself-a-runner-edit.md`: not editing `test-affected-paths.sh` keeps
  `--affected` scoped.
- `2026-09-25-workflow-fold-reference-sweep.md`: sweep every surface keyed on the edited strings.
- `2026-06-03-path-rename-sweep-exclude-own-migration-artifacts.md`: the residual grep excludes this plan, this
  feature's spec dir and the `knowledge-base/INDEX.md` line that indexes this plan.
- `2026-12-07-syncing-main-by-merge-reddened-the-rename-guard-and-my-ticked-acs-went-stale.md`: re-run each AC after
  any merge from main.

### Skipped research

- Community discovery / functional overlap: no new stack or capability; a revert of an incident shim.
- External research: none needed; every fact is in-repo or measured above.

## Implementation Phases

### Phase 1 - RED (tests first)

Rewrite `tests/scripts/test-host-image-coherence-preflight.sh`: delete `t_recovery_shim_wired` (T7) and add:

- **T7 `t_boot_hash_is_tree_hash` (static, comment-stripped `server.tf` and `cloud-init.yml`).**
  - comments are stripped only as whole `^\s*#` lines (a `#.*$` strip would cut `${#x}` in cloud-init);
  - the templatefile argument is bounded on both sides: the squashed text contains
    `host_scripts_content_hash = local.host_scripts_content_hash tunnel_token =`, so an appended ternary is RED;
  - the whitespace-collapsed `host_scripts_content_hash` local equals exactly
    `host_scripts_content_hash = sha256(join("", sort([ for f in local.host_script_files : filesha256("${path.module}/${f}") ])))`
    (`server.tf:378-380`) and is followed directly by the `}` that closes the `locals` block (true once 381-407 are
    deleted); a missing anchor is RED, so a ternary prefixed or appended to the definition, or a route through
    another local, cannot pass silently;
  - the identifiers `host_scripts_boot_hash` and `zot_bridge_recovery` do not occur;
  - the three existing cloud-init checks stay (rendered hash variable, boot-identical recompute, compare before
    installer).
  - Do not put the digest or the pinned hash literals in the test file; the one-time residual grep (AC2) covers them.
- **T8 `t_preflight_asks_for_tree_hash` (executed).** Put a stub `terraform` first on `PATH` that writes its argv
  and stdin to log files and prints the hash quoted, as real console output is. Write the literal `$MATCH_HASH` value
  and the log paths into the stub body when the stub is created (the stub is a child process; `MATCH_HASH` is not
  exported at test :44, and an empty stub answer would make the script die on an empty WANT). Add the stub dir to
  the existing `trap 'rm -rf "$SEED"' EXIT` rather than replacing it. Run the real preflight with
  `HOST_SCRIPTS_SEED_DIR="$SEED"`, `INFRA_DIR=<empty temp dir>`, no `HOST_SCRIPTS_WANT_HASH`, and
  `PINNED=ghcr.io/jikig-ai/soleur-web-platform@sha256:<64 hex>`, under
  `env -u HOST_SCRIPTS_WANT_HASH -u TF_VAR_image_name`. The stub is strict: it exits 64 unless argv is exactly
  `console -input=false` and stdin is exactly `local.host_scripts_content_hash`, and it logs `$PWD`. Assert rc 0,
  the logged `$PWD` equals `INFRA_DIR` (so dropping `cd "$INFRA_DIR" &&` is RED), and the logs exist and are
  non-empty (a missing stub must not pass).
- **T9 `t_console_sites_evaluate_tree_hash` (sweep).** Over `git ls-files ':(glob).github/**/*.yml'
  ':(glob).github/**/*.sh' ':(glob)apps/**/*.sh' ':(glob)scripts/**/*.sh'` (excluding this test file; without
  `:(glob)`, `scripts/**/*.sh` skips every top-level script), after joining backslash-continued lines, every line containing both `terraform console` and `local.host_scripts_` (the
  `local.` prefix keeps out the cloud-init render tests, whose `templatefile` maps pass `image_name=` and a
  `host_scripts_content_hash=` key)
  must name `host_scripts_content_hash`, must not name any other `host_scripts_*` local, and must not contain
  `image_name`. Accept the heredoc-string forms `<<<'local.x'` and `<<<"local.x"`. Floors on executable sites (lines
  with `<<<`): exactly one in the `web_host_create` job block (from `^  web_host_create:` to the next line matching the one
  job-key regex `^  [A-Za-z0-9_-]+:`, since keys such as `notify-apply-failure:` at :1453 carry `-`)
  and exactly one in `web_host_replace`; additionally each of those two job blocks contains exactly one
  `terraform console` line that is not an `echo` line, of any form (`<<<"$EXPR"`, a heredoc), so a second console
  call in the same job cannot hide from the floor. Any floor miss is RED. Hint and error lines that name both strings (workflow
  :795, :4908, :5321; script :63, :72) are swept for content but carry no `<<<`, so they do not count toward floors. The standalone script needs no floor here: T8
  executes it.
- **Case-count floor (iv).** Each of T7, T8 and T9 calls `_report` exactly once. After the case calls: `expected=9`; if `pass + fail != expected`, print
  `case-count floor: ran N of 9` and exit 1.

Run the suite on the unedited tree and record the RED output (T7, T8, T9 fail; T1-T6 pass), including each failed
assertion's detail: T8 must fail on the argv/stdin mismatch (stub exit 64), not on missing logs; T9 must fail on the
content check, not on a floor.

### Phase 2 - GREEN (hand revert)

1. Before deleting (one command), assert no live input carries the excused digest:
   `git grep -n 'bc3e411c3c3a'` returns only `server.tf:401`, the test file, the runbook, archive paths and this feature's own planning artifacts; no
   tfvars file or workflow default sets `image_name` to it.
2. `apps/web-platform/infra/server.tf`: delete lines 381-407 (the blank line, the comment block and the three
   locals) so `])))` is followed directly by `}` as in the pre-shim tree; set the
   templatefile argument back to `host_scripts_content_hash = local.host_scripts_content_hash`. Do not leave an
   alias local.
3. `apps/web-platform/infra/scripts/host-image-coherence-preflight.sh`: header (:12) back to "the SAME combined
   content-hash that Terraform applied (local.host_scripts_content_hash)"; the `HOST_SCRIPTS_WANT_HASH` doc (:37)
   names `local.host_scripts_content_hash` (keep the "Inputs/seams" wording #13132 added, which is true
   independently of the shim); step-2 comment (:62-65) restored word for word from `852b086502^` ("WANT = the applied combined content-hash
   (single source of truth: terraform console local.host_scripts_content_hash — do NOT ...");
   :71-72 becomes `terraform console -input=false <<<'local.host_scripts_content_hash'` (keep `-input=false`, which the pre-shim
   script lacked and T8 asserts; drop `-var`); the mismatch message (:112) names `local.host_scripts_content_hash`; the success line (:115) says
   "== applied ${WANT}".
4. `.github/workflows/apply-web-platform-infra.yml`:
   - :64 `image_tag` description: restore the pre-shim text (drop the "During the temporary #12937 ..." sentence).
   - :793 crane hint (ruling F1): `crane digest ghcr.io/jikig-ai/soleur-web-platform:<vX.Y.Z>` with the comment "the
     reviewed released tag the dispatch would pin; never :latest (ADR-080 stale-image trap)", then the existing
     crane install note.
   - :795 hint: "compare against 'terraform console local.host_scripts_content_hash'".
   - :4867 and :5284 hints: restore the pre-shim tails ("naming a released version built from the commit you are
     applying." and "naming the last known-good released version.").
   - :4896-4908 and :5309-5321: comments name `local.host_scripts_content_hash`; console calls become
     `terraform console -input=false <<<'local.host_scripts_content_hash'`; the empty-WANT error names it too.
     The `terraform plan`/`apply` lines (:4946, :5363) keep `-var="image_name=${PINNED}"`.
5. `knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md` (ruling F2):
   - step 4 dispatch block: `-f image_tag=<vX.Y.Z>`;
   - replace the recovery paragraph with: the tag names a released version built from the commit being applied
     (digest-pinned and coherence-preflighted by the job); before a re-run, prove zot serves the resolved digest from
     web-2's private-network vantage (keep the existing pull procedure, with the digest as `<resolved digest>`); a
     dated history note: the first replacement ran 2026-11-28 (run 46198436203) on an incident-scoped recovery image
     admitted by a temporary exact-digest exception (PR #13132); #13134 removed the exception, so that image is now
     refused by the preflight;
   - step 5: mark the mirror bullet done (Web Platform Release run 46202756114 mirrored v0.415.1) and the
     second-replacement bullet done (2026-11-28T23:56Z, run 46203954064, `image_tag=v0.415.1`), with "the recovery
     image's birth-frozen deploy/LUKS scripts" in place of the version token.
6. Re-run the suite: 9 passed, 0 failed. Then run `bash scripts/lint-orphan-test-suites.sh`, `shellcheck` on the two
   edited shell files, `actionlint .github/workflows/apply-web-platform-infra.yml`, `terraform fmt -check` and
   `terraform validate` (the latter from the scratch copy), and
   `bash scripts/test-all.sh --affected` (or the CI equivalent).

### Phase 3 - Merge gates (record outputs in the PR body)

1. **Primary - value check (ruling F6).** Scratch copies under `$HOME/.cache/soleur-tfval-13134/{main,branch}` via
   `git archive <ref> apps/web-platform/infra | tar -x -C <dir>`, a `zz_backend_override.tf` with
   `terraform { backend "local" {} }`, `TF_PLUGIN_CACHE_DIR=$HOME/.cache/soleur-tfval-13134/plugin-cache`,
   `terraform init -input=false -lockfile=readonly`. Then:
   - main (the merge base): `terraform console -input=false <<<'local.host_scripts_boot_hash'` with no `-var`
     (the push-apply's default `image_name`, which is what main injects today);
   - branch: `terraform console -input=false <<<'local.host_scripts_content_hash'` must print the same value;
   - branch with `-var image_name=<the v0.415.0 digest ref>`: still the same value (not `8b7b79ba...`), which is
     the evaluated form of ask 6.
   Unequal values block the merge. If main moved a host-script file since 599422a01e, compare against the re-measured
   merge-base value, not the literal `718feaff...`.
2. **Direct check.** No basename in `git diff --name-only origin/main...HEAD -- apps/web-platform/infra` appears in
   the literal `host_script_files = [` list (`server.tf:214`); a grep of the five diff paths against that list is
   enough, no `terraform init` needed.
3. **Secondary - PR plan.** The `infra-validation.yml` sticky plan comment shows no change for
   `hcloud_server.web["web-1"]`, `hcloud_server.web["web-2"]`, `terraform_data.deploy_pipeline_fix` and
   `terraform_data.deploy_pipeline_fix_web2`. Any change on those blocks the merge unless traced to pre-existing drift
   on main (compare against the latest push-apply plan, e.g. run 47940896148, which planned no changes).
4. After merge: read the push-triggered `apply-web-platform-infra.yml` and `apply-deploy-pipeline-fix.yml` runs for
   that merge sha and confirm no change on the four addresses above.

## What a merge does to production

First line of the PR body: "Merging this fires `apply-web-platform-infra.yml` (path `apps/web-platform/infra/**`
and its own path) and `apply-deploy-pipeline-fix.yml` (lists `apps/web-platform/infra/server.tf`). Neither changes
a host: the reverted local feeds only `hcloud_server.web` user_data, which is `ignore_changes`, and resolved to the
same tree hash for every image except the removed digest; the `deploy_pipeline_fix` triggers read none of the edited
values." The merge is the authorization for these routine applies; both runs are read after merge (Phase 3.4).

## Files to Edit

- `apps/web-platform/infra/server.tf`
- `apps/web-platform/infra/scripts/host-image-coherence-preflight.sh`
- `.github/workflows/apply-web-platform-infra.yml`
- `tests/scripts/test-host-image-coherence-preflight.sh`
- `knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md`

Explicitly not edited: `scripts/lib/test-affected-paths.sh` (ruling F4), `apps/web-platform/infra/cloud-init.yml`
(not changed by #13132), the 2026-11-29 learning (ruling F5), anything under archive paths, #6126, #6897, #13688.

## Files to Create

- `knowledge-base/project/specs/feat-one-shot-13134-remove-v0415-shim/decision-challenges.md` (planning)
- `knowledge-base/project/specs/feat-one-shot-13134-remove-v0415-shim/tasks.md` (planning)

## Open Code-Review Overlap

Queried `gh issue list --label code-review --state open --limit 200` (100 open) against every planned path on
2026-12-08:

- #2197 (billing `SubscriptionStatus` refactor; names `apps/web-platform/infra/server.tf`) - **Acknowledge**:
  unrelated to the host-scripts hash locals.

No other matches.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing on the live app. A wrong console expression in the
  preflight or the dispatch jobs would make the next `web-host-create` or `web-host-replace` abort at the preflight
  (fail-closed, before any destroy), delaying a host rebuild that may be happening during an outage.
- **If this leaks, the user's data is exposed via:** no new vector. No credential, store or connection changes.
- **Brand-survival threshold:** `none`
- `threshold: none, reason: the apps/web-platform/infra edits revert a boot-hash expression whose consumer is ignore_changes user_data, so no running host or user data path changes; the value check proves the resolved hash is unchanged.`

## Observability

```yaml
liveness_signal:
  what: 'the "host-image coherence preflight" step of the web_host_create and web_host_replace jobs prints `host-image-coherence-preflight: COHERENT` or an `::error::` COHERENCE MISMATCH line (layer 6, workflow run log); at boot, the cloud-init verify stage on a new host emits the fresh-boot Sentry event on a hash mismatch'
  cadence: 'per web-host-create / web-host-replace dispatch; per host boot'
  alert_target: 'failed dispatch run (layer 6); fresh-boot Sentry event and Better Stack boot trail (source 2457081) for a boot mismatch'
  configured_in: '.github/workflows/apply-web-platform-infra.yml (web_host_create, web_host_replace preflight steps); apps/web-platform/infra/cloud-init.yml (STAGE=verify)'
error_reporting:
  destination: 'GitHub Actions run log `::error::host-image-coherence-preflight:` lines; Sentry fresh-boot event for a boot-time mismatch'
  fail_loud: 'the preflight exits 1 before any terraform apply, so a mismatch never destroys or creates a host'
failure_modes:
  - mode: 'a console call evaluates a missing or wrong local after the revert'
    detection: 'T8/T9 in tests/scripts/test-host-image-coherence-preflight.sh (CI); at dispatch, an empty or malformed WANT fails the step with `::error::terraform console returned an empty local.host_scripts_content_hash` (layer 6)'
    alert_route: 'CI failure on the PR; failed dispatch run'
  - mode: 'the resolved boot hash changed for running images'
    detection: 'Phase 3.1 value check before merge; host-image coherence preflight on the next birth/replace (layer 6)'
    alert_route: 'merge blocked; dispatch fails before destroy'
  - mode: 'an operator pins v0.415.0 again'
    detection: 'the preflight reports COHERENCE MISMATCH (baked hash 8b7b79ba... vs the tree hash) (layer 6)'
    alert_route: 'failed dispatch run, nothing destroyed'
logs:
  where: 'GitHub Actions run logs for apply-web-platform-infra.yml; Sentry and Better Stack for host boots'
  retention: 'GitHub Actions 90 days; Sentry and Better Stack per project retention'
discoverability_test:
  command: 'git grep -c -F "<<<''local.host_scripts_content_hash''" -- .github/workflows/apply-web-platform-infra.yml apps/web-platform/infra/scripts/host-image-coherence-preflight.sh'
  expected_output: "apply-web-platform-infra.yml:2, host-image-coherence-preflight.sh:1"
```

## Encryption Posture

No store or connection is introduced or changed. The `.tf` edit removes three `locals` and re-points one
templatefile argument; it touches no volume, bucket, database, TLS setting or network path.

## Guard Contract

### Guard 1 — image-independent boot hash (T7-T9 plus the case-count floor)

**Property.** Every place that computes or compares the web host boot hash (the user_data injection, the standalone
preflight, and both dispatch jobs) uses `local.host_scripts_content_hash`, whose value does not depend on
`var.image_name`.

**Assembly.** One Terraform chokepoint (`server.tf` templatefile argument `host_scripts_content_hash`, fed by the
`host_scripts_content_hash` local) and three off-host comparison sites that read it through `terraform console`:
`host-image-coherence-preflight.sh` step 2, `web_host_create`'s preflight step and `web_host_replace`'s preflight
step. Operator-facing hint text that names a console expression (workflow :795) is in the same sweep. The boot-side
compare is `cloud-init.yml`'s `STAGE=verify` block.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Restore a `host_scripts_boot_hash` ternary on `var.image_name` and point the templatefile argument at it | RED (T7) |
| 2 | Keep the argument name but prefix `var.image_name == "x" ? "y" :` to the `host_scripts_content_hash` definition | RED (T7, exact-definition anchor missing) |
| 2b | Append `== "" ? var.image_name : sha256("")` after the definition's `])))` | RED (T7, definition not followed by `}`) |
| 2c | `web_host_replace` asks for `<<<'local.host_scripts_boot_hash'` with no `-var` (only the local name changes) | RED (T9 content check) |
| 2d | The script's stdin alone changes to `local.host_scripts_boot_hash` | RED (T8, stub exits 64) |
| 3 | Preflight script console back to `-var "image_name=${PINNED}" <<<'local.host_scripts_boot_hash'` | RED (T8 and T9) |
| 4 | `web_host_create` compliant, `web_host_replace` re-adds `-var "image_name=${PINNED}"` (second member after a compliant first) | RED (T9) |
| 5 | Delete the `t_console_sites_evaluate_tree_hash` call line (own dispatch) | RED (case-count floor) |
| 6 | Add a third console call in another workflow evaluating `local.host_scripts_boot_hash` | RED (T9) on full runs only: `--affected` runs the suite only when one of its six declared paths changes (ruling F4 keeps the edges as they are) |
| 7 | Rename the workflow job `web_host_replace` so the block lookup finds nothing | RED (T9 per-job floor) |

**Harness rows:**

| # | Mutation | Expected |
|---|---|---|
| H1 | Break T9's line matcher so it matches nothing (e.g. search for `terraform  console`) | RED (per-site floors) |
| H2 | Remove the stub from `PATH` in T8 (real or no terraform runs) | RED (T8 asserts non-empty argv/stdin logs) |
| H3 | A compliant console call written `<<<"local.host_scripts_content_hash"` (double quotes, permitted form) | PASS |
| H4 | A whole-line `#` comment in `server.tf` that mentions `host_scripts_boot_hash` historically | PASS (comment lines stripped; HCL `//` comments are not, by design) |
| H5 | A compliant console call split with a trailing `\` so `<<<'local.host_scripts_content_hash'` sits on the next line | PASS (continued lines joined) |
| H6 | A hint line that names `local.host_scripts_content_hash` and `terraform console` but has no `<<<` | PASS, and not counted toward the floors |

**Anchor.** The guard compares identifier wiring, not a stored value; there is no hash or count it certifies. The
case-count floor is a literal in the same file, so a PR that drops a case and lowers the floor passes; review of
the test diff is the anchor for that.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Remove the exact-digest `zot_bridge_recovery_v0415_*` exception from `apps/web-platform/infra/server.tf` and its T7 pinning arm" [issue #13134] | Phase 2.2, Phase 1 | mapped |
| 2 | "delete the exact-digest ... exception and its conditional ... so every image uses the normal host-scripts tree hash" [brief] | Phase 2.2-2.4 | mapped |
| 3 | "remove the T7 pinning arm ... and any preflight/cloud-init wiring it pins" [brief] | Phase 1, Phase 2.3-2.4 | mapped |
| 4 | "update the `v0.415.0` recovery-pin text in `.github/workflows/apply-web-platform-infra.yml`" [brief] | Phase 2.4 | mapped |
| 5 | "and the runbook `knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md` ... so they no longer present v0.415.0 as a usable image" [brief] | Phase 2.5 | mapped |
| 6 | "After the change, `image_tag=v0.415.0` must be refused like any other stale image." [brief] | T7-T9, Phase 3.1 (branch with the digest resolves to the tree hash) | mapped |
| 7 | "Verify the terraform plan for web hosts stays no-op for the hash change" [brief] | Phase 3.1-3.4 | mapped |
| 8 | "Grep the whole repo for `v0415` / `v0.415.0` / `bc3e411c3c3a` / `8b7b79ba5513` and resolve every live (non-archive) reference." [brief] | AC2 | mapped |
| 9 | "Close #13134 via `Closes #13134` in the PR body." [brief] | AC9 | mapped |
| 10 | "Convergence gate ... cite in the PR body" [brief] | §Convergence gate, AC8 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `server.tf` edit | asks 1-2 | asked |
| `host-image-coherence-preflight.sh` edit | ask 3 ("any preflight/cloud-init wiring it pins") | asked |
| `apply-web-platform-infra.yml` edit | asks 3-4 | asked |
| `test-host-image-coherence-preflight.sh` edit | asks 1, 3, 6 | asked |
| runbook edit | ask 5 | asked |
| T8 executed stub case | — | inferred — justification: ask 6 is a behavioural property; a text pin of the script cannot show what it asks Terraform (learning 2026-07-27) |
| Case-count floor | — | inferred — justification: the guard's own dispatch must be able to go red (Guard Contract row 5) |
| Phase 3.1 value check | ask 7 | asked |
| `decision-challenges.md`, `tasks.md` | — | inferred — justification: pipeline artifacts required by the one-shot planning contract |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform/infra`, `.github/workflows`, `tests/scripts` (plus one runbook)
- Planned files: 5 | Estimated changed lines: ~200
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge (PR)

- [x] AC1: `bash tests/scripts/test-host-image-coherence-preflight.sh` prints `=== 9 passed, 0 failed ===`, and the
  RED run from Phase 1 against the unedited tree is recorded in the PR body (T7, T8, T9 failing).
- [x] AC2: `git grep -n -I -E 'v0415|v0\.415\.0|bc3e411c3c3a|8b7b79ba5513|zot_bridge_recovery|host_scripts_boot_hash' -- ':!**/archive/**' ':(exclude,glob)**/*remove-v0415*' ':(exclude,glob)**/*remove-v0415*/**' ':!knowledge-base/project/learnings/workflow-patterns/2026-11-29-an-outage-is-not-a-hold-re-read-the-deploy-pin-before-arming-a-merge.md'`
  returns nothing. The two glob excludes match this feature's own plan and spec dir by slug, before and after
  archival; `knowledge-base/INDEX.md` is gitignored, so `git grep` never reads it.
  *Amended at work time (2026-12-08):* the command also excludes
  `':!tests/scripts/test-host-image-coherence-preflight.sh'`. T7 must name `host_scripts_boot_hash` and
  `zot_bridge_recovery` to assert their absence; with that exclude the grep returns nothing.
- [x] AC4: the two `terraform plan`/`apply` lines in the host jobs still carry `-var="image_name=${PINNED}"`
  (T9 covers the console lines).
- [x] AC5: Phase 3.1 value check recorded: main's `local.host_scripts_boot_hash` (default image) equals the branch's
  `local.host_scripts_content_hash`, and the branch value with the v0.415.0 digest as `image_name` is the same.
- [x] AC6: Phase 3.2 direct check recorded: no diff basename is in `host_script_files`.
- [ ] AC7: the `infra-validation.yml` plan comment shows no change for `hcloud_server.web["web-1"]`,
  `hcloud_server.web["web-2"]`, `terraform_data.deploy_pipeline_fix` and `terraform_data.deploy_pipeline_fix_web2`.
- [ ] AC8: the PR body cites the four convergence readings (§Convergence gate) and opens with the "What a merge
  does to production" line.
- [ ] AC9: the PR body contains `Closes #13134`.
- [x] AC10 (actionlint: no new findings; the 14 shellcheck info/warning findings are identical on origin/main, and CI runs
  actionlint only as the #7002 termination guard): `shellcheck` clean on the two edited shell files, `actionlint` clean on the workflow,
  `terraform fmt -check` clean on `server.tf`, `bash scripts/lint-orphan-test-suites.sh` passes, and
  `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` passes (the CI invocation at
  `ci.yml:584`, not a hand-listed path set).
- [x] AC10b (positive replacement, not only absence): the runbook's step-4 dispatch block contains
  `-f image_tag=<vX.Y.Z>`, its history note cites runs 46198436203 and 46203954064 and #13134, and the workflow
  `image_tag` description equals the pre-shim text from `852b086502^`.

### Post-merge

- [ ] AC11: the push-triggered `apply-web-platform-infra.yml` and `apply-deploy-pipeline-fix.yml` runs on the merge
  sha conclude success with no change on the four addresses in AC7.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** Ruled by CTO agent, 2026-12-08. Low risk: the change affects only the dispatch-time host-birth path,
and a merge leaves both running hosts alone. Merge fires `apply-web-platform-infra.yml` and
`apply-deploy-pipeline-fix.yml`; the `deploy_pipeline_fix` and `deploy_pipeline_fix_web2` triggers read no
`host_scripts_*` or `var.image_name`, so nothing is replaced. The latent risk is a wrong console expression at the
three off-host sites, which would only surface at the next birth/replace (likely during an outage) and fails closed.
Riskiest phase: the three console call sites; write T8/T9 first and see them fail on the current tree.

Product, Marketing, Legal, Operations, Sales, Finance, Support: no implications (internal infra revert, no user
surface, no cost, no legal record touched; the owner-only #13688 stays out of scope).

## Test Scenarios

- T1-T6 unchanged (coherent pass, mismatch abort, bare tag, bad digest, bad WANT, missing PINNED).
- T7 static wiring of `server.tf` + cloud-init recompute.
- T8 executed preflight asks Terraform for `local.host_scripts_content_hash` with no image variable.
- T9 sweep of every console site with per-site floors.
- Case-count floor: 9 cases ran.
- Mutation matrix rows 1-7 and harness rows H1-H4 run by hand once during work; record which went RED.

## Dependencies & Risks

- If main changes a host-script file before merge, the measured `718feaff...` value moves; Phase 3.1 compares
  merge base against branch, not the literal.
- `terraform init` needs disk for providers; `/tmp` tmpfs hit a quota. Use `$HOME/.cache`.
- `apply-web-platform-infra.yml` is ~5,000 lines; edit each site by its content anchor and re-run `actionlint`.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will
  fail `deepen-plan` Phase 4.6.
- Do not leave `host_scripts_boot_hash` as an alias of the tree hash "for compatibility": an alias keeps the
  image-dependent name and invites a future exception to reuse it (ruling R6).
- Do not drop `-var image_name` from the `terraform plan`/`apply` calls; only the three `console` calls lose it.
- Do not write the digest or the pinned hash into the new test; AC2 must stay clean outside the carve-outs.
- `ignore_changes = [user_data]` means the PR plan cannot show a boot-hash change; never cite the plan alone as
  evidence the value is unchanged.

## References

- Issue #13134; PR #13132 (commit 852b086502); #12937; epic #12931; draft PR #13708.
- Archived plan `knowledge-base/project/plans/archive/20261207-180814-2026-12-07-chore-zot-registry-arc-10205-residuals-plan.md` §Phase 6.
- Rulings: `knowledge-base/project/specs/feat-one-shot-13134-remove-v0415-shim/decision-challenges.md`.
- Plan review 2026-12-08: DHH, Kieran and code-simplicity reviewers; mechanical findings applied, DHH's cuts of
  the value check and floor declined on CTO rulings F3/F6 (dispositions in `decision-challenges.md`). The named-panel
  devex lens was covered by the Phase 2.5 CTO spawn on the same content.
- Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Review amendment — 2026-12-08 (#13708 review panel)

Supersedes the T7 and T9 descriptions above (Phase 1, Guard 1, the H-row matrix and "H1-H4" in the summary, which
meant H1-H6). The panel showed both cases were satisfiable while the defect was live: T7's substring checks passed a
trailing-comment carrier, a commented-out boot compare and `HOST_SCRIPTS_HASH="$GOT"`; T9's sweep passed a second
WANT read, `continue-on-error`, a deleted preflight call and a duplicate `-var image_name`.

- **T7 is line-exact** over raw `server.tf` and `cloud-init.yml` lines: the templatefile argument, the three-line
  definition, a literal-only `host_script_files` list, and the cloud-init assign/recompute/compare lines each exactly
  once and in order, with `HOST_SCRIPTS_HASH` on two code lines only. Its `check()` has a positive control.
- **T9 is per-job wiring** (`t_dispatch_jobs_wire_preflight`): in each dispatch job, exactly one console invocation
  and it is the line-exact `host_scripts_content_hash` read, the WANT hand-off and the preflight call once each, the
  step carries no `if:` or `continue-on-error:`, and `image_name=` occurs once. The repo-wide sweep is dropped
  (simplicity ruling): only three console sites exist, T8 executes the script's, and T9 pins the two jobs. Mutation
  row 6 (a console site in another workflow) is therefore out of this suite's reach; a call to the removed local
  still fails closed at run time.
- **Instrument self-test** for `_report` (ADR-193) before the cases.
- Re-run battery, 2026-12-08: 15 mutants (the panel's survivors plus helper mutants h1, h2) all RED, control 9/9;
  origin/main's shim tree RED on T7, T8 and T9; `CI=1 SOLEUR_SUBAGENT=1` 9/9.
- Task 2.6: the affected gate returned rc 6 (budget-deferred, no suite failed); CI is the authoritative run.

## Review amendment 2 — 2026-12-08 (#13708 fix rounds)

Extends the first amendment's scope to every plan line that still describes the sweep: Key Improvements item 2
(line 30), mutation rows 3 and 5 (row 3 is now T8 only; row 5's case is `t_dispatch_jobs_wire_preflight`), the
Test Scenarios line "T9 sweep of every console site", and the H-row matrix (H1 targeted the removed matcher; H3 now
goes RED). Task 1.1 points here. CTO ruling F3(iii) is superseded in `decision-challenges.md`.

Fix round 1's seats found the first rewrite still satisfiable: a `- if:` first step key, `set +e`, a reassigned
WANT or PINNED, the preflight moved after the apply, a `:latest` plan image, an `if:` on the apply, and cloud-init
control flow around the compare. Round 2 makes T9 pin the gating as well as the wiring (step order pin, preflight,
plan, apply; PINNED assigned once; the plan's image exactly `${PINNED}`; the preflight run block `set -euo pipefail`
first and the call last; the apply's `if:` absent or plan_only only) and T7 pin the render site and the three
adjacent cloud-init lines. Both test headers now state their contract limits (a second `.tf` render of cloud-init,
a third web-host job, an image injected through step `env:`), tracked in #13737. The instrument self-test exits 2.

Battery after round 2: 26 mutants (the panel's and both fix rounds' survivors, plus the `_report`/`check()` helper
mutants) RED, control 9/9.

## Review amendment 3 — 2026-12-08 (#13708 verification pass)

Correction to amendment 2's battery line: its 26 mutants were the lead's battery, not every survivor the fix-round
seats reported. The verification seat re-drove those survivors and found the run-block checks (first line, last line,
a list of banned spellings) still passed an image-keyed `exit 0`, a `trap 'exit 0' EXIT`, a guard that skips the call
and a re-sourced WANT. T9 now pins the preflight step's whole run block line for line, refuses a second `PINNED`
write to `GITHUB_ENV` and a step-`env:` `PINNED`, and reads quoted step keys; T7 counts `SEED=` and `GOT=` anywhere
on a code line. Battery after this round: 34 mutants (the lead's 26 plus the verification seat's 8) RED, control
9/9. The contract limits in both test headers are unchanged and tracked in #13737.


## Review amendment 4 — 2026-12-08 (#13708 escalated panel)

The third fix round escalated to a six-seat panel over the cumulative fix diff. It found the text-line T9 still
satisfiable by YAML spellings the line regexes did not read (`'if':`, `if :`, `'continue-on-error':`, `shell:`),
by PINNED rewrites in other spellings (`printf '%s=%s'`, `PINNED<<EOF`, `declare`), by `HOST_SCRIPTS_SEED_DIR` (the
preflight script's test seam, which it honours in production) in a step `env:`, and by an apply that drops the
saved `tfplan`; and T7 satisfiable by a `%{ if }` template directive around the verify block and a `/* */` block
comment around the definition.

- **T9 reads the parsed workflow** (`python3 -I` + `yaml.safe_load`, as sibling wiring suites do): the preflight
  step's key set and env are exact and its run block is pinned; the steps from pin to apply are a closed list with no
  `continue-on-error`, `shell:` or non-plan_only `if:`; every run line naming PINNED is on an allowlist; the only
  `GITHUB_ENV` write after the pin is the boot-trail stamp; no step or job env sets PINNED, `HOST_SCRIPTS_*` or
  `TF_VAR_image_name`; `HOST_SCRIPTS_SEED_DIR` appears nowhere in the workflow; the apply runs the saved `tfplan`.
- **T7** refuses a `/* */` block comment in `server.tf` and a `%{` directive inside the host-script extraction block,
  and its count failures print the lines they found.

Corrections to earlier amendments: amendment 2's list of superseded sections names Key Improvements item 2 (not a
line number), H4 and H5 also go RED now, and its contract limits omitted T7's "control flow wrapped around the
block"; amendment 3's "reads quoted step keys" held for double quotes only and is superseded by the parsed read.
The contract limits now stated in the headers: another `.tf` file that renders `cloud-init.yml` or defines the hash
local; shell control flow wrapped around the whole extraction block; a third job that creates web hosts. Tracked in
#13737.

Battery: 48 mutants (the lead's battery plus every survivor the verification and escalated seats reported, each
re-targeted at a dispatch job where its first spelling landed elsewhere) RED, control 9/9; origin/main's shim tree
RED on T7, T8 and T9; `CI=1 SOLEUR_SUBAGENT=1` 9/9.

## Review amendment 5 — 2026-12-08 (#13708 verification of the escalated round)

Corrections to amendment 4: its `%{` check caught only lines starting with `%{`, and its count messages printed
nothing (the regex matched a literal backslash). The verification seat also re-spelled the two remaining classes: a
mid-line `%{ if }` or a `${...}` ternary that redefines `exit` inside the extraction block, and a
`terraform -chdir=. apply` in the stamp step or a re-plan inside the apply step.

Class fixes: T7 refuses any template logic inside the extraction block (every `%{`, and every `${...}` that is not a
bare variable); T9 requires the job's only `terraform plan`/`apply` lines to be the plan step's and the apply step's,
and refuses `BASH_ENV` in any step. The count messages now print the lines found. The T9 header's limits also
include "edits outside these two jobs".

Battery (a scratch harness, not committed; recorded here so the counts can be re-derived from the listed classes):
54 mutants RED, control 9/9.

## Review amendment 6 — 2026-12-08 (#13708 second verification)

The second verification pass confirmed amendment 5's survivors RED and found that amendment 5's T7 check skipped
`#` lines, which `templatefile()` still renders (a `# %{ if }` wrap or a `# ${...}` ternary passed), and that "a bare
variable" admitted a new variable whose value server.tf computes. T7 now checks every line of the extraction block
and admits only the nine template variables the block uses today; T9 refuses `BASH_ENV` in workflow and job env too,
and matches `terraform plan|apply` over backslash-joined lines. The values server.tf passes for those nine variables,
and deliberate obfuscation (a split string literal, a PATH shim), are stated contract limits. Battery: 59 mutants RED,
control 9/9. This round was verified by the battery, not by a further seat.
