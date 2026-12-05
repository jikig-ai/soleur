---
title: "infra(bastion): store the three bastion repo scripts as raw text in user_data (recover ~7 KB of the 32,768 B cap)"
type: chore
date: 2026-12-03
slug: chore-bastion-user-data-raw-text-scripts
branch: feat-one-shot-13414-bastion-raw-scripts
issue: 13414
closes: 13414
priority: p3-low
domain: engineering
lane: cross-domain
brand_survival_threshold: none
requires_cpo_signoff: false
---

# infra(bastion): store the three bastion repo scripts as raw text in user_data

## Enhancement Summary

**Deepened on:** 2026-12-03
**Sections enhanced:** 7 (Guard Contract Guards 1, 2 and 4; Phases 1-3; Scope Check; Research Reconciliation; Acceptance Criteria)
**Research agents used:** verify-the-negative / post-edit self-audit sweep (general-purpose), test-design-reviewer, terraform-architect, CTO (rulings T7, T8)

### Key Improvements

1. A booted-guest byte check (CTO T7): B1's existing docker boot `sha256sum`s each installed
   `/usr/local/sbin/bastion-*.sh` against the repo file. It is the only check of what real cloud-init
   writes; everything else parses with PyYAML.
2. A terraform-free static byte-facts row (CTO T8), so the likeliest regression (an editor adding a
   trailing blank line) fails with a precise message even where the render rows SKIP.
3. Every mutation row is now bound to a harness that can observe its expected message (`tail -1`
   single-line messages, path-set assert ahead of the exact path list, `hbr_src`-shaped driver for the
   source-copy rows) or labelled review-only.

### New Considerations Discovered

- `terraform-target-parity.test.ts` pins `rows.length` (53); new parity rows move it in the same change.
- terraform-architect confirmed against the files: no `${`/`%{` escaping needed (templatefile does not
  re-scan values); column 6 matches `content: |` at column 4; all three scripts start `#!/usr/bin/env
  bash`, have no CR, no tab-led line, no whitespace-only line, exactly one final LF; the git-data
  precedent (`modules/git-data-userdata/main.tf` + `cloud-init-git-data.yml`) is the same pattern minus
  its comment strip; `user_data` is not in `ignore_changes`, so the bastion shows must-be-replaced
  (owner-gated, never on merge).
- Precision fix: `betteruptime_heartbeat.bastion` is per-merge targeted; only the five host addresses
  are operator-applied.

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

The bastion's cloud-init template embeds its three repository scripts (the egress allowlist loader, the
heartbeat, and the kernel-marker emitter) as base64 strings inside a render that is itself gzip'd and
base64'd for Hetzner. Base64 inside gzip compresses poorly. This change embeds those three scripts as
plain literal-block text, the way the git-data template already does, while the two credential-bearing
env files stay base64. Measured at plan time, the stored user_data drops from 26,508 B to 19,552 B
(headroom 6,260 B -> 13,216 B) with byte-identical on-host scripts. The size budget, the byte-identity
pins, the Terraform value pins, two repo-wide census suites and the boot rehearsal's render inputs move
onto the new bytes.

**Stacking.** This branch was cut from `origin/feat-one-shot-13157-bastion-kernel-marker` at
`340817b510` (PR #13376, open, owned by another session). Draft PR #13500 has that branch as base. It
moves onto `main` (a `git merge origin/main`, Phase 5.2) and retargets after #13376 squash-merges. This session never pushes to or edits #13376's
branch, nor #13428's (`feat-one-shot-12867-host-edit-pr-b`).

**PR body contract.** `Closes #13414` and `Ref #12867` (never `Closes #12867`). Merge holds: #13376
merges first and its bastion replace reads READY. Merging this PR needs the owner's typed go naming the
exact `gh pr merge 13500 --squash`. Any bastion replace needs a separate typed go.

## Research Reconciliation — Spec vs. Codebase

| Brief / issue claim | Reality (verified 2026-12-03) | Plan response |
|---|---|---|
| Raw `content: \|` in templatefile() means `${` / `%{` in the scripts must be escaped | False for this pattern. templatefile() does not re-scan an interpolated VALUE. The scripts arrive as `file(...)` values through `${indent(6, var)}`; their 49 `${` and 2 `%{` pass through. Prototype: `yaml.safe_load` of the new render gives each `/usr/local/sbin/bastion-*.sh` byte-identical to the repo file, on terraform 1.17.2 and on CI's 1.10.5. | No escaping. Sharp edge kept: the template's OWN text (including comments) is still scanned, so new comments must not contain a literal `${` or `%{`. |
| "about 5 KB" recovered | Measured 6,956 B (fixture inputs): stored 26,508 -> 19,552 B; raw render 49,304 -> 44,568 B. | Published figures come from the post-merge measurement (CTO T6). |
| git-data's raw scripts are byte-identity-pinned by "the byte-identity arm in git-data-luks.test.sh" (that template's own comment) | Wrong. `git-data-luks.test.sh` A27 only greps for `indent(6, …)` and zero `encoding: b64`. The real byte comparison is B1 in `git-data-runcmd-rehearsal.test.sh`, and it compares against comment-stripped sources. | The bastion gets its own byte-identity pin in `hb_render_ok` (it already has one for the b64 form; it is converted, not invented). The stale git-data comment is a pre-existing finding filed as an issue at work time (task 6.3); not fixed here. |
| Merging "likely forces a bastion replace via push apply" | False. Every bastion host address (the five hcloud/tls ones; `betteruptime_heartbeat.bastion` is per-merge targeted but is not the host) is in `OPERATOR_APPLIED_EXCLUSIONS` (`plugins/soleur/test/terraform-target-parity.test.ts`) and `tests/scripts/lib/bastion-resources.txt`. Only `apply-web-platform-infra.yml` `apply_target=bastion-host-replace` replaces it. `scheduled-terraform-drift.yml` (no exclusion filter) reports `hcloud_server.bastion` as must-be-replaced until then; #13376 opens that same window. | Merge changes no running host. The replace is a separate owner-gated step and may be batched with PR B's replace (CTO T5). |
| The lint (`lib/bastion-lint.py`) must be updated | `files_of()` base64-decodes only when `encoding` is b64, so every lint mode already reads raw content. | No functional lint change; the existing EGRESS `sh`-mutation RED rows are the evidence it reads the raw script through the render. One fold-in: the `BASTION_FILES` fallback list gains `bastion-kernel-marker.sh` (CTO T2). |
| Consumers are the infra suites only | Two repo-wide consumers outside `apps/web-platform/infra/` pin the old `base64encode(file(...))` text: `plugins/soleur/test/terraform-target-parity.test.ts` and `plugins/soleur/skills/cve-exposure/test/host-state.test.sh` (`km_census` -> `NO-BASTION-BAKE`, read by `scripts/followthroughs/host-kernel-cadence-12008.test.sh`). A third, `plugins/soleur/test/cloud-init-user-data-size.test.ts`, carries a budget bracket sized for the old encoding. | All three are in Files to Edit. |

## Research Insights

### Premise Validation (Phase 0.6)

- #13414: OPEN, `type/chore`, `priority/p3-low`, `deferred-scope-out`. Its trigger fired: #12867 work (PR
  #13428) adds a fourth script to this template.
- PR #13376: OPEN, not merged, base `main`, head `feat-one-shot-13157-bastion-kernel-marker`, at
  `340817b510` with 0 commits beyond this branch's base (fetched 2026-12-03).
- PR #13500: OPEN draft, base `feat-one-shot-13157-bastion-kernel-marker`, head this branch; body already
  carries `Closes #13414` / `Ref #12867`.
- PR #13428: OPEN draft (PR B); its checklist lists "#13414 landed as its own PR" as a precondition.
- #12867: OPEN.
- Collision pre-check (`collision-precheck.sh 13414`, exit 10): PRs #13500 (this PR), #13376 (filed
  #13414 and references it as deferred) and #13428 (lists it as a precondition). None is a duplicate
  implementation. No foreign runs.
- `cloud-init-git-data.yml` and `modules/git-data-userdata/main.tf` confirm the raw-script pattern
  (`content: |` + `${indent(6, var)}` with a `file()`-backed value) on `origin/main` lineage.
- ADR corpus: no ADR rejects raw-text embedding. The #6982 note in `cloud-init-git-data.yml` records the
  same measured decision for git-data.

### Property List (Phase 0.6b)

- P1. The STORED user_data (bastion.tf's `base64gzip()` of the render) is materially smaller, so the next
  bastion script (PR B's `bastion-hostkey-proof.sh`) fits with margin.
- P2. The bytes cloud-init writes to `/usr/local/sbin/bastion-{egress,heartbeat,kernel-marker}.sh` stay
  byte-identical to the repo files.
- P3. The two credential-bearing env files (heartbeat URL, Logs token) stay base64 in 0600 files and
  appear exactly once in the render.
- P4. The boot rehearsal boots the new stored bytes and reaches `fresh_boot_ready`.
- P5. A later edit cannot silently re-encode a script, swap a script slot, mis-indent a slot, or feed a
  `base64encode(file())` value into an `indent()` slot (which would install base64 text as the script).
- P6. The size early-warning bracket and the BUDGET row describe the new bytes; the plan-time cap
  precondition is unchanged.

### Cut List (Phase 0.6b)

- New lint mode for the encoding policy -> P5 -> already covered by `hb_render_ok` (bastion.test.sh) plus
  the parity test's value pins and the converted kernel-marker `tfpin` pin (CTO T2, R1).
- Comment-stripping the scripts (git-data's `rationale_strip`) -> P1 -> P1 is met without it (13 KB
  headroom); it would break P2's "repo bytes" identity (CTO T4).
- A hard headroom floor in bastion.test.sh's BUDGET row -> P6 -> the tf precondition is the cap and the
  tightened TS bracket is the early warning (CTO T3).
- A dedicated bastion replace right after merge -> P4 -> the replace job re-runs the rehearsal before any
  destroy; batching with PR B is safe (CTO T5).
- (plan review) New `tfpin` value pins for the egress and heartbeat scripts -> P5 ->
  `terraform-target-parity.test.ts` already value-pins all three (CTO R1).
- (plan review) A headroom print in the BUDGET row -> P6 -> the row prints stored and cap (CTO R2).
- (plan review) An `indent(4, …)` mutant row -> P5 -> an unparseable render already fails every row
  that parses it (probed; CTO R5).
- (plan review) Measured figures in the bastion.tf comment -> AC8 -> the BUDGET line prints them on
  every run (CTO R6).
- (plan review) A shared `tpl_inputs` bash library for the two bastion suites -> P5 -> a static byte check
  in the rehearsal's `do_renders` (CTO R8).

### Value measurement (Phase 0.6c)

Command (scratch copy of the template with the three slots rewritten, fixture inputs mirroring
`bastion.test.sh` `tpl_inputs`): `printf 'length(base64gzip(templatefile("<tpl>", <inputs>)))\n' |
terraform -chdir=<empty> console`. Old 26,508; new 19,552 (terraform 1.10.5 and 1.17.2 agree). The
baseline `bash apps/web-platform/infra/bastion.test.sh` on this branch head: `bastion: PASS (272
assertions, 0 failed)`, BUDGET line `raw render 49305 B, stored (base64gzip) 26508 B, cap 32768 B`.
Round trip (`base64 -d | gunzip` of the stored form plus one newline equals the console body) holds on
both terraform versions. Failure shapes probed: `indent(4, …)` instead of 6 makes the render unparseable
(`yaml` ScannerError "while scanning a simple key"); a script with a trailing blank line loses it to `|`
clip chomping (bytes differ). Both are caught by the byte-identity pin.

### Script byte facts (all three)

No CR; no tab-led lines; no trailing-whitespace lines; exactly one trailing LF; shebang on line 1.
Non-ASCII bytes only in comments (egress L2, heartbeat L2, kernel-marker L2/12/66/100/108/128).
`${` counts 23 / 12 / 14; `%{` counts 0 / 1 / 1. Heredocs in the egress script are fine inside a block
scalar.

### Consumer inventory (file: anchor — change)

- `apps/web-platform/infra/bastion-cloud-init.yml`: the three `/usr/local/sbin/bastion-*.sh` entries
  (`encoding: b64` + `content: ${bastion_*_b64}`) -> `content: |` + `      ${indent(6, bastion_*_sh)}`.
- `apps/web-platform/infra/bastion.tf`: `bastion_egress_b64`, `bastion_heartbeat_b64`,
  `bastion_kernel_marker_b64` keys and their `base64encode(file(...))` values; the `(#13157) The whole
  render` comment.
- `apps/web-platform/infra/bastion.test.sh`: `tpl_inputs`; the zero-rule render (`egress floor: a render
  with zero rule rows`, re-encodes the egress script); the Row 7 ruleset extraction (decodes it);
  `hb_render_ok` (`base64.b64decode(w["content"]) == open(src, "rb").read()`); `hbr_mut` rows "the egress
  slot carries another file", "the script slot carries another file", "the emitter slot carries another
  file"; `tfpin` (`one(r'^\s*bastion_kernel_marker_b64\s*=…`) and `tfpin_mut` "the kernel-marker key bakes
  the collector"; header comment block (the BUDGET echo line is unchanged, CTO R2).
- `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`: `render()` inputs (`bastion_egress_b64=
  base64encode(file("%s"))` …) and the header's "bastion-egress.sh base64-embedded" sentence. The HB404
  row's env decode stays (env stays b64). ANCHORS block untouched (no anchor names a script slot).
- `apps/web-platform/infra/lib/bastion-lint.py`: no functional change; `BASTION_FILES` fallback gains
  `apps/web-platform/infra/bastion-kernel-marker.sh` and `apps/web-platform/infra/bastion-kernel-marker.test.sh`.
- `plugins/soleur/test/terraform-target-parity.test.ts`: the `for (const s of ["heartbeat", "egress"])`
  key/value regexes (`bastion_${s}_b64 … base64encode(file(...))`), the kernel-marker block's regexes,
  `SCRIPT_VALUE` / `KM_SCRIPT_VALUE`, and the "9 …" mutant rows (one hardcodes `bastion_heartbeat_b64`).
- `plugins/soleur/skills/cve-exposure/test/host-state.test.sh`: `km_census` bastion arm (grep for
  `base64encode(file("${path.module}/bastion-kernel-marker.sh"))` -> `NO-BASTION-BAKE`) and its comment;
  the two Guard-2 mutants keyed on `bastion_kernel_marker_b64`.
- `plugins/soleur/test/cloud-init-user-data-size.test.ts`: `BASTION_GZIP_BUDGET = 28_000`,
  `BASTION_GZIP_FLOOR = 15_000` and the comment citing 26,508 B. Its model already expands
  `${indent(N, name)}` and `file()`-backed values.
- `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`:
  the "The stored budget." bullet (49.3 KB raw / 26.5 KB stored).
- Unaffected (checked): `bastion-kernel-marker.test.sh` (runs the script file directly);
  `plugins/soleur/test/heartbeat-reprovision-parity.test.ts` (pins the timer-enable line);
  `host-kernel-marker-delivery.test.sh`; `scripts/followthroughs/host-kernel-cadence-12008.test.sh` (reads
  only the `NO-BASTION-BAKE` token from the census arm); `tests/scripts/lib/bastion-host-replace-gate.sh`
  and `scripts/lib/bastion-boot-verify.sh` (no encoding or hash of the render); the rehearsal's image
  cache keys (package lists and recipe files, not the template). No hash of bastion sources or render is
  pinned anywhere (unlike git-data's rung-2 evidence hash).

### CI surfaces

- `infra-validation.yml` runs on `pull_request` with `paths: apps/*/infra/**` and no branch filter, so it
  runs on this stacked PR. Its `bastion-boot-rehearsal` job (`bash
  apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`, terraform 1.10.5) is what proves P4 in CI.
  `bastion-host-create.yml` and `bastion-host-replace.yml` run the same suite before any create or destroy.
- `TERRAFORM_VERSION: "1.10.5"` in `infra-validation.yml` and `apply-web-platform-infra.yml`.

### Institutional learnings applied

- `best-practices/2026-07-14-cloud-init-templatefile-escaping-and-ci-deploy-payload-testing.md`: a bare
  `%{` or `${` in the template TEXT (comments included) breaks or rewrites the render. Applies to the new
  explanatory comment only, never to the interpolated script values.
- `2026-03-20-terraform-base64encode-cloud-init-deduplication.md`: `indent()` does not indent line 1; the
  slot must sit at column 6 under `content: |`.
- `best-practices/2026-07-07-cloud-init-user-data-cap-is-measured-on-the-gzipped-render.md` and
  `2026-07-03-base64gzip-hetzner-user-data-and-discrimination-test-must-exercise-sut.md`: measure through
  terraform's own `base64gzip()`; keep the ADR-080 decode chain unchanged.
- `test-failures/2026-10-06-which-files-feed-user-data-with-no-ignore-changes-decides-whether-a-mechanical-edit-is-a-host-replace.md`:
  this edit plans a replace of `hcloud_server.bastion` (`ignore_changes = [ssh_keys]` only).
- `test-failures/2026-12-03-a-new-host-artifact-is-enumerated-by-repo-census-guards-its-own-suites-never-run.md`:
  run the repo-wide census suites locally, not only the bastion suites.
- `test-failures/2026-12-01-i-pinned-the-template-source-and-each-round-found-a-new-escape-until-i-pinned-the-parsed-render.md`
  and `test-failures/2026-08-04-my-guard-certified-a-string-in-a-file-not-the-render-that-boots.md`: pin
  the parsed render, not the template source.
- `test-failures/2026-07-29-every-guard-i-fixed-this-session-was-narrower-than-the-claim-it-carried.md`:
  the expected bytes come from the repo file, never from the artifact under test.

### CLAUDE.md / AGENTS.md conventions in play

`hr-prod-host-config-change-immutable-redeploy` (a user_data change ships as a replace, never an in-place
edit); `hr-no-ssh-fallback-in-runbooks`; `hr-never-git-stash-in-worktrees`; `wg-use-closes-n-in-pr-body-not-title-to`;
`hr-menu-option-ack-not-prod-write-auth` (merge and replace each need the owner's typed go);
`cq-assert-anchor-not-bare-token` (census grep on the full assignment, not the bare file name).

## Problem Statement / Motivation

After #13376 the bastion's stored user_data is 26,508 B of Hetzner's 32,768 B cap (6,260 B headroom).
PR B (#13428) adds a fourth script to the same template. One more emitter the size of the kernel marker
costs about 5.7 KB stored, which would leave almost nothing. The precondition in `bastion.tf` fails the
plan before any destroy when the cap is hit, so the failure mode is a blocked change, not a broken host.
The cause is encoding, not content: base64 hides repetition from gzip, so a script costs 0.80-0.98 stored
bytes per source byte as base64 and 0.54-0.66 as raw text.

## Proposed Solution

Mirror git-data's #6982 pattern for the three scripts only:

```yaml
# apps/web-platform/infra/bastion-cloud-init.yml (each of the three entries)
  - path: /usr/local/sbin/bastion-egress.sh
    content: |
      ${indent(6, bastion_egress_sh)}
    owner: root:root
    permissions: '0755'
```

```hcl
# apps/web-platform/infra/bastion.tf (templatefile map)
    bastion_egress_sh        = file("${path.module}/bastion-egress.sh")
    bastion_heartbeat_sh     = file("${path.module}/bastion-heartbeat.sh")
    bastion_kernel_marker_sh = file("${path.module}/bastion-kernel-marker.sh")
```

The env entries (`bastion_heartbeat_env_b64`, `bastion_kernel_marker_env_b64`) are untouched: a raw
newline in a vendor-returned value would become root cloud-config. The outer `base64gzip()`, the cap
precondition and `ignore_changes = [ssh_keys]` are untouched.

## Technical Considerations

- **No re-scan of values.** templatefile() interpolates `file()` content once; a `${`/`%{` inside a
  script is data. The template's own text is still scanned: the new comment explaining the choice must
  describe the slot without writing a literal `${` or `%{` (git-data's comment has the same constraint).
- **Byte identity depends on four script facts** (one trailing LF, no trailing blank lines, first line
  not indented, no CR). The `hb_render_ok` byte pin is what enforces them; it compares against
  `open(src, "rb").read()`, so a script edit that breaks one goes red at PR time.
- **Plan output.** The provider stores user_data as a hash and the render is already sensitive-tainted
  (DSN, token); plan text is unchanged in shape.
- **terraform console display.** Neither 1.10.5 nor 1.17.2 escapes `${` or `%{` in the heredoc display,
  and the existing BUDGET round-trip row compares the console body with the decoded stored bytes, so a
  display difference on a future terraform bump would go red rather than pass silently.
- **Performance.** Rendering cost is unchanged; the stored payload shrinks 26%.
- **Security.** Base64 never protected the scripts (public repo code). The credential posture of the
  env files is unchanged (see Encryption Posture).
- **NFRs.** None of `knowledge-base/engineering/architecture/nfr-register.md`'s entries move: no new
  surface, latency or data path.

## Implementation Phases

### Phase 0 — Preconditions (before any source edit)

1. `git fetch origin` and confirm `origin/feat-one-shot-13157-bastion-kernel-marker` is still the base
   this branch sits on (`git merge-base --is-ancestor origin/feat-one-shot-13157-bastion-kernel-marker HEAD`).
   If #13376's branch moved, `git merge origin/feat-one-shot-13157-bastion-kernel-marker` (never edit
   or push that branch). If #13376 has already squash-merged, update this branch with the CTO merge recipe (ruling 2026-12-03): `PRE=$(git rev-parse HEAD)`; `UP=$(git merge-base $PRE <OID>)` with `<OID>` from `gh pr view 13376 --json headRefOid -q .headRefOid`; `T=$(git merge-tree --write-tree --merge-base=$UP origin/main $PRE)` must exit 0 (otherwise stop and resolve only the conflicts it reports). Check `gh pr view 13500 --json baseRefName` and, if it is not `main`, `gh pr edit 13500 --base main` BEFORE pushing. Then `git merge origin/main`, resolving every conflicting file with `git checkout $T -- <file>` (never "ours", never a hand edit). Before pushing, `git diff --name-only origin/main HEAD` must equal `git diff --name-only $UP $PRE`, and `git diff origin/main HEAD | git patch-id --stable` must equal `git diff $UP $PRE | git patch-id --stable`. Push. While the PR is draft the required `test` check is red by design ("draft: full battery owed at ready"); the evidence is test-bun plus infra-validation's deploy-script-tests-done and bastion-boot-rehearsal. Then re-measure (T6) and refresh every published figure.
2. Record the pre-change BUDGET line from `bash apps/web-platform/infra/bastion.test.sh` (detached, rc to
   a file) as the baseline.

### Phase 1 — RED first (cq-write-failing-tests-before)

Edit the pins before the template so the suites go red on the old encoding:

1. `bastion.test.sh` `hb_render_ok`: assert each script entry has no `encoding` key and
   `w["content"].encode() == open(src, "rb").read()`; keep the env asserts (`encoding == "b64"`); the
   path-set equality below is Guard 1 row 3. Diagnostics (CTO R9): the set of
   `/usr/local/sbin/bastion-*.sh` paths in the render must equal the loop's paths, and the error names the
   missing or extra path ("add it to the script list, tpl_inputs, the rehearsal render() and the parity
   test"); a byte mismatch names which clip-chomping fact broke (no final LF, trailing blank line, CR,
   indented first line) before printing `<path> bytes`.
   Use `e.get("encoding")` / `k.get("encoding")` in the env tuples so a dropped key fails with the
   "env mode" message, not a `KeyError` (Kieran). Wrap `yaml.safe_load` so an unparseable render fails
   with the single-line message `render unparseable` (the `hbr_mut` verdict reads `tail -1`). Give the
   no-`encoding` check its own message `<path> encoding`, separate from `<path> bytes`.
2. `bastion.test.sh` `tfpin`: convert only the existing kernel-marker value pin
   (`one(r'^\s*bastion_kernel_marker_b64\s*=…`) to `bastion_kernel_marker_sh = file("${path.module}/bastion-kernel-marker.sh")`.
   The egress and heartbeat values are already value-pinned by `terraform-target-parity.test.ts`; no new
   `tfpin` pins (CTO R1).
3. Do NOT rename `tpl_inputs` here: a renamed map against the still-b64 template makes terraform
   reject the render, `render()` calls `harness` and the suite exits 2 instead of going RED (Kieran).
   The `tpl_inputs` rename lands in Phase 2 with the template, in one commit.
4. Run `bastion.test.sh` detached; confirm it is RED for the expected reasons (`<path> encoding` /
   `<path> bytes` on the still-b64 template, the converted `tfpin` pin) and for nothing else.

### Phase 2 — The change

1. `bastion-cloud-init.yml`: rewrite the three script entries; add one comment above the first explaining
   the measured choice (#13414; scripts raw, the credential env files base64, bastion-egress.env raw by design; values are not re-scanned; byte identity
   pinned by `bastion.test.sh` `hb_render_ok`), with no literal `${`/`%{` and no literal
   `indent(6, bastion_` in it (either would break AC2's counts; Kieran). Update the header line
   that lists the rehearsal's scope if it names base64. Per CTO F5 (2026-12-03), the same comment
   carries one sentence listing, by file and symbol (never line number), the sites that change
   together for a new bastion script: the `bastion.tf` map entry `bastion_<x>_sh = file(...)`,
   `bastion.test.sh` `hb_render_ok` and `tpl_inputs`, the rehearsal's `render()` map and B1 sha256
   fact, and the `terraform-target-parity.test.ts` value pins.
2. `bastion.test.sh` `tpl_inputs`: new key names and `file("%s")` values (same commit as 1 and 3).
3. `bastion.tf`: rename the three keys to `*_sh`, values to `file(...)`; update the `(#13157) The whole
   render` comment to record the #13414 encoding split, pointing at `bastion.test.sh`'s BUDGET line for
   the live figures instead of quoting numbers (CTO R6).

### Phase 3 — Bring every other consumer onto the new bytes

1. `bastion.test.sh`: zero-rule render and Row 7 extraction read `w["content"]` directly; the three
   `hbr_mut` slot-swap rows use the new anchors (`${indent(6, bastion_egress_sh)}` etc.); `tfpin_mut`
   "the kernel-marker key bakes the collector" uses `file("${path.module}/bastion-kernel-marker.sh")`;
   add the new mutant rows from Guard 1 (re-encoded slot; fourth `/usr/local/sbin/bastion-extra.sh` path; trailing-blank copy of `bastion-egress.sh`
   through the existing `EGRESS_SH` parameter); the BUDGET echo is unchanged (CTO R2); header comment
   updated. No `indent(4, …)` row: probed at plan time, it makes the render unparseable, which every
   row that parses the render already reports (CTO R5).
2. `bastion-runcmd-rehearsal.test.sh`: `render()` inputs; header sentence ("the three scripts embedded as
   raw text, the credential env files (heartbeat, kernel-marker) base64"); one static `chk` in `do_renders` after the real render: each parsed
   `/usr/local/sbin/bastion-*.sh` equals its repo file and has no `encoding` key, so a base64 value left
   in a raw slot in this suite's own input map fails before any boot (CTO R8). It runs under
   `BRH_STATIC_ONLY=1`. B1 boot (CTO T7): add one `fact` (the existing `fact() { X sh -c … }` /
   `X() { docker exec "$C" "$@"; }` helpers in `gather()`) that runs `sha256sum` on each installed
   `/usr/local/sbin/bastion-*.sh`; the parent compares each against the repo file's sha256 and fails on a
   missing or extra path; `ROW_CASES[B1]` 25 -> 26. No new boot. This is the only check of the bytes
   real cloud-init writes (PyYAML is the only parser elsewhere).
3. `lib/bastion-lint.py`: `BASTION_FILES` fallback gains the two kernel-marker paths; no logic change.
4. `plugins/soleur/test/terraform-target-parity.test.ts`: key/value regexes for `bastion_${s}_sh =
   file(...)` (heartbeat, egress) and `bastion_kernel_marker_sh`; `SCRIPT_VALUE`/`KM_SCRIPT_VALUE`;
   the "9 …" mutant rows, including the hardcoded second-key row and a new "a script key bakes base64"
   row (the only new value-pin row, CTO R1). Env regexes unchanged. Add rows to the existing mutant
   arrays, never a new `test(`: the file's suite-level cardinality floor counts `^\s*test\(` lines and
   must move in the same change if one is added.
5. `plugins/soleur/skills/cve-exposure/test/host-state.test.sh`: `km_census` bastion arm greps the full
   assignment, comment-stripped by `nctf`, per `cq-assert-anchor-not-bare-token`. It must be `-E` with
   whitespace classes, because bastion.tf's map is `terraform fmt`-aligned
   (`bastion_kernel_marker_sh        = file(...)`) and a fixed-string grep would miss the live line
   (Kieran): `grep -cE '^[[:space:]]*bastion_kernel_marker_sh[[:space:]]*=[[:space:]]*file\("\$\{path\.module\}/bastion-kernel-marker\.sh"\)[[:space:]]*$'`.
   Comment updated; mutants keyed on `bastion_kernel_marker_sh`; add a mutant pointing the value at
   `host-kernel-marker.sh`.
5b. `scripts/lib/test-affected-paths.sh`: add `apps/web-platform/infra/bastion.tf` to
   `AFFECTED_PLUGINS_SOLEUR_SKILLS_CVE_EXPOSURE_TEST_HOST_STATE_TEST_SH_PATHS` (it lists only
   `bastion-cloud-init.yml`, but `km_census` reads `bastion.tf`), so a bastion.tf-only change runs the
   census in CI (Kieran).
6. `plugins/soleur/test/cloud-init-user-data-size.test.ts`: run once to read the model's bastion value,
   then `BASTION_GZIP_BUDGET` = model + ~1,500 B and `BASTION_GZIP_FLOOR` = model - ~2,000 B (rounded to
   100 B); confirm the floor still fails with the egress script slot removed; update the comment with the
   terraform-measured stored figure and date; give the budget `expect` a failure message: "early-warning
   bracket, not the cap: re-base BASTION_GZIP_BUDGET/FLOOR from bastion.test.sh's BUDGET line (model
   +1.5 KB / -2 KB)" (CTO devex F1, R3).
7. ADR-327 "The stored budget." bullet: append the #13414 sentence with post-merge raw/stored figures
   (keep the earlier figures as history).

### Phase 4 — Verify (detached runs, rc files read)

Run each detached with stdout/stderr to a log and `$?` to an rc file in the session scratchpad, then read
the rc files:

- `bash apps/web-platform/infra/bastion.test.sh`
- `BRH_STATIC_ONLY=1 bash apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh` locally if the archive
  is reachable; the full boot runs in CI (`bastion-boot-rehearsal`) and is the authority for P4.
- `bash apps/web-platform/infra/bastion-kernel-marker.test.sh`
- `bun test plugins/soleur/test/terraform-target-parity.test.ts`
- `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts`
- `bash plugins/soleur/skills/cve-exposure/test/host-state.test.sh`
- `bash scripts/followthroughs/host-kernel-cadence-12008.test.sh`
- `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-03-chore-bastion-user-data-raw-text-scripts-plan.md`

### Phase 5 — Stack hygiene and PR

1. Push this branch only. Update PR #13500's body: measured figures, the merge hold text, `Closes #13414`,
   `Ref #12867`. Keep it draft while #13376 is open.
2. After #13376 squash-merges: update this branch with the CTO merge recipe (ruling 2026-12-03): `PRE=$(git rev-parse HEAD)`; `UP=$(git merge-base $PRE <OID>)` with `<OID>` from `gh pr view 13376 --json headRefOid -q .headRefOid`; `T=$(git merge-tree --write-tree --merge-base=$UP origin/main $PRE)` must exit 0 (otherwise stop and resolve only the conflicts it reports). Check `gh pr view 13500 --json baseRefName` and, if it is not `main`, `gh pr edit 13500 --base main` BEFORE pushing. Then `git merge origin/main`, resolving every conflicting file with `git checkout $T -- <file>` (never "ours", never a hand edit). Before pushing, `git diff --name-only origin/main HEAD` must equal `git diff --name-only $UP $PRE`, and `git diff origin/main HEAD | git patch-id --stable` must equal `git diff $UP $PRE | git patch-id --stable`. Push. While the PR is draft the required `test` check is red by design ("draft: full battery owed at ready"); the evidence is test-bun plus infra-validation's deploy-script-tests-done and bastion-boot-rehearsal. Then re-measure (T6): re-run Phase 4, and refresh every published figure
   (ADR-327, size-test constant comment, PR body) from the measurement after the update.
3. Post a one-line note on PR #13428 (comment only, no push to its branch): its fourth script uses the
   raw `*_sh` pattern; the parity value pins fail a `_b64` script key.

### Phase 6 — Follow-through items for the work session

1. Merge: only on the owner's typed go naming `gh pr merge 13500 --squash`, after #13376 merged and its
   bastion replace read READY.
2. Replace: none in this PR's scope. The next owner-authorized `bastion-host-replace` (possibly PR B's)
   carries these bytes; its job re-runs the rehearsal before any destroy.
3. File one issue (dedupe first) for the pre-existing stale comment in `cloud-init-git-data.yml` that
   names a byte-identity arm in `git-data-luks.test.sh` which does not exist.

## Files to Edit

- `apps/web-platform/infra/bastion-cloud-init.yml`
- `apps/web-platform/infra/bastion.tf`
- `scripts/lib/test-affected-paths.sh` (host-state suite path list gains `bastion.tf`)
- `apps/web-platform/infra/bastion.test.sh`
- `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`
- `apps/web-platform/infra/lib/bastion-lint.py`
- `plugins/soleur/test/terraform-target-parity.test.ts`
- `plugins/soleur/test/cloud-init-user-data-size.test.ts`
- `plugins/soleur/skills/cve-exposure/test/host-state.test.sh`
- `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`

## Files to Create

None.

## Open Code-Review Overlap

None. The 100 open `code-review` issues were checked against every path above (and the bare names
`bastion-cloud-init`, `bastion.test.sh`, `ADR-327`) on 2026-12-03; no body names one.

## Infrastructure (IaC)

### Terraform changes

`apps/web-platform/infra/bastion.tf` only: three templatefile map entries change key and value. No new
resource, provider, variable or secret. `TF_VAR_bastion_betterstack_logs_token` and the Sentry DSN are
read exactly as today.

### Apply path

(b) `terraform apply -replace` of `hcloud_server.bastion`, through `apply-web-platform-infra.yml`
`apply_target=bastion-host-replace`, owner typed go, and not part of this PR. The bastion holds no
persistent state and its host key is in Terraform state (no-op through the replace gate). Expected
downtime about 3 minutes (run 46196464336). Blast radius: the bastion alone, which has no caller in step
2. The per-merge apply never targets it.

**What merging this alone does to production** (derived from every workflow whose trigger can see the
changed files, 2026-12-03): `apply-web-platform-infra.yml` fires on push for
`apps/web-platform/infra/**`, and its per-merge apply excludes every bastion address
(`OPERATOR_APPLIED_EXCLUSIONS`, `tests/scripts/lib/bastion-resources.txt`); `infra-validation.yml`
validates and rehearses only. `bastion-host-create.yml` and `bastion-host-replace.yml` name
`bastion.tf` / `bastion-cloud-init.yml` but are `workflow_call` callees of the dispatch-only
`apply_target` jobs, not push-triggered. No other workflow names a changed file (the SHAPE row in
`bastion.test.sh` enforces "no other workflow's push trigger wakes on a tracked bastion file"). So the
merge mutates no running host.

**Every path that boots this payload:** (1) `bastion-host-replace` and (2) `bastion-host-create`, both
running `bastion-runcmd-rehearsal.test.sh` on the stored bytes before any create or destroy; (3) an
operator-local untargeted `terraform apply` (the OPERATOR_APPLIED_EXCLUSIONS break-glass), which no
workflow gates. Path 3 still meets the plan-time cap precondition and boots bytes the PR's CI
rehearsal already booted; the runbook's rule that the bastion changes only through the dispatch jobs
stands, and this PR adds no new route.

### Host fan-out

None. One `hcloud_server`, no `for_each`, no `terraform_data` SSH provisioner.

### Distinctness / drift safeguards

- `lifecycle.ignore_changes` stays `[ssh_keys]`: any template byte plans a replace, intended.
- Between merge and the next replace, `scheduled-terraform-drift.yml` reports `hcloud_server.bastion`
  must-be-replaced. #13376 already opens that window; this PR changes the user_data hash on the same
  line. The PR body says so, so drift triage reads it as expected.
- No dev bastion; `dev != prd` does not apply. Encrypted R2 backend unchanged.

### Vendor-tier reality check

None: no vendor resource changes.

## Observability

```yaml
liveness_signal:
  what: "bastion Better Stack heartbeat soleur-bastion-prd (betteruptime_heartbeat.bastion) on the host; for this change at PR time, the infra-validation bastion-boot-rehearsal job and bastion.test.sh's BUDGET line"
  cadence: "heartbeat every 60 s on the host; rehearsal and suites on every PR push touching apps/*/infra/** and before every bastion create or replace"
  alert_target: "Better Stack heartbeat alert to the operator; a red required check on the PR; infra-validation's push-to-main failure email"
  configured_in: "apps/web-platform/infra/uptime-alerts.tf; apps/web-platform/infra/bastion-cloud-init.yml (runcmd); .github/workflows/infra-validation.yml (bastion-boot-rehearsal)"
error_reporting:
  destination: "Sentry, via the DSN baked into the runcmd _emit helper (var.sentry_dsn, TF_VAR_sentry_dsn from Doppler prd_terraform)"
  fail_loud: "Sentry event fresh_boot_not_ready_<stage> (fatal) on a bad boot; at plan time the precondition error 'bastion user_data is N B base64gzip'd against Hetzner's 32,768 B cap'"
failure_modes:
  - mode: "a script lands on the host with bytes different from the repo file (mis-indented slot, re-encoded slot, trailing-blank script)"
    detection: "bastion.test.sh hb_render_ok byte-identity pin on the parsed render; the rehearsal boot reaches fresh_boot_ready only if all three scripts run"
    alert_route: "PR check red (infra-validation)"
  - mode: "a base64encode(file()) value fed into an indent() slot (base64 text installed as the script)"
    detection: "terraform-target-parity.test.ts value pins on bastion.tf itself (plus bastion.test.sh's converted kernel-marker tfpin pin); the rehearsal's do_renders byte check for its own map"
    alert_route: "PR check red"
  - mode: "stored user_data over 32,768 B"
    detection: "bastion.tf precondition fails the plan before any destroy; cloud-init-user-data-size.test.ts bracket warns about 1.5 KB earlier"
    alert_route: "replace job red; PR check red"
  - mode: "the cadence census reads a stale bake pattern and reports NO-BASTION-BAKE on the live tree"
    detection: "host-state.test.sh km_census rows and scripts/followthroughs/host-kernel-cadence-12008.test.sh tie case"
    alert_route: "PR check red"
  - mode: "after the replace, a script fails at boot or at runtime"
    detection: "Sentry fresh_boot_not_ready_egress_load / heartbeat_first_beat / kernel_marker_first_post events; the heartbeat stops beating"
    alert_route: "Sentry issue and Better Stack heartbeat alert to the operator"
logs:
  where: "GitHub Actions job logs of infra-validation (bastion-boot-rehearsal, deploy-script-tests) and the kept rehearsal work-dir artifact on failure; on the host, Sentry boot-stage events and the bastion's Better Stack Logs source for the kernel marker"
  retention: "GitHub Actions logs and artifacts 90 days; Better Stack Logs source 90 days"
discoverability_test:
  command: grep -c -e 'indent(6, bastion_' apps/web-platform/infra/bastion-cloud-init.yml
  expected_output: "3"
```

## Encryption Posture

```yaml
at_rest:
  - store: bastion.baked_credentials_on_host (unchanged by this PR)
    mechanism: plaintext-exception
    evidence: apps/web-platform/infra/bastion-cloud-init.yml write_files /etc/soleur/bastion-heartbeat.env and /etc/soleur/bastion-kernel-marker.env (encoding b64, 0600 root) beside the Terraform host key in ssh_keys; the three /usr/local/sbin scripts this PR moves to raw text are public repository source and carry no secret
    defends_against: a non-root process on the bastion reading the env files (0600 root; the metadata endpoint dropped for non-root users and denied to the heartbeat and marker units by IPAddressDeny)
    does_not_defend: root on the bastion; a Hetzner-side read of user_data or of a disk snapshot; base64 is a transport encoding and never protected the scripts or the env values
    disclosed_as: not-publicly-claimed
    live_verification: unavailable:no inbound path to the bastion by design (no SSH); the rehearsal asserts file modes at boot
in_transit: []
```

No new store and no new connection. The existing exception for `bastion.baked_credentials_on_host`
(tracking #12867, expires 2027-02-15, recorded in the #13157 plan) carries over unchanged; this PR
changes the encoding of non-secret content only, so no new `exception` block is needed.

## Guard Contract

Where each guard runs (the four layers in bastion.test.sh's header): the parity and size TypeScript tests
run in the required `test` check. bastion.tf's raw-script precondition on `hcloud_server.bastion` (CTO
ruling A, 2026-12-04) is the authoritative layer: it reads the real render on prod inputs at every plan
that reaches the bastion, including the create/replace dispatch, before any destroy or create (an unknown
render, a birth plan's new host key, defers it to the create). `bastion.test.sh` and the whole rehearsal
(`bastion-boot-rehearsal`) are advisory at merge (infra-validation.yml, not a required check); the WHOLE
rehearsal, every static check and every boot row, also runs in the bastion-host-create/replace dispatch,
whose apply job needs it, before any create or destroy.

### Guard 1 — on-host script bytes equal the repo files, scripts raw, env files base64

**Property.** In the parsed render, each of `/usr/local/sbin/bastion-egress.sh`,
`/usr/local/sbin/bastion-heartbeat.sh` and `/usr/local/sbin/bastion-kernel-marker.sh` has no `encoding`
key and content byte-identical to its repo file, and each of the two env files has `encoding: b64` and
decodes to exactly its expected line(s).

**Assembly.** One chokepoint: `hb_render_ok` in `apps/web-platform/infra/bastion.test.sh`, fed the render
that `render()` produces from `tpl_inputs` (the same map the BUDGET and EGRESS rows render). Its "exact
path list" assertion closes the `write_files` set, so a new or duplicated script entry cannot join
without failing; its script loop is a literal three-tuple over (path, source) pairs, and the set of
`/usr/local/sbin/bastion-*.sh` paths in the render must equal the tuple's paths. Second chokepoint: the
rehearsal renders through its own `render()` input map, so `do_renders` carries the same byte check on
its own render (CTO R8); `tfpin`'s key-set equality ties `tpl_inputs` to bastion.tf by key only.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | template: the egress slot interpolates `bastion_heartbeat_sh` | RED "bastion-egress.sh bytes" |
| 2 | template: `encoding: b64` re-added above the raw heartbeat `content: \|` | RED "bastion-heartbeat.sh encoding" (the bytes still match; only the encoding check sees it) |
| 3 | own dispatch: the template gains a fourth `/usr/local/sbin/bastion-extra.sh` entry not in the script tuple | RED naming the extra path (path-set equality, CTO R9; this assert runs BEFORE the existing exact path-list assert at the "the written paths" site, so `hbr_mut`'s `tail -1` reads the path name) |
| 4 | second member: egress and heartbeat compliant, the kernel-marker slot interpolates `bastion_heartbeat_sh` | RED "bastion-kernel-marker.sh bytes" |
| 5 | a copy of `bastion-egress.sh` ending in a blank line, rendered through `EGRESS_SH` and compared against that copy | RED with one single-line message `bastion-egress.sh bytes: trailing blank line` (the diagnosis is inside the assert message, not a preceding line, because `tail -1` is all the verdict reads) |
| 6 | template: the heartbeat env entry loses `encoding: b64` (the `mutate` anchor includes the `/etc/soleur/bastion-heartbeat.env` path line, since `encoding: b64` alone is not unique) | RED `heartbeat env mode` (renamed from `env mode`, which is a substring of `kernel-marker env mode`) |
| 7 | rehearsal: its `render()` map feeds `base64encode(file(...))` to `bastion_egress_sh` | RED in `do_renders`' static byte check, before any boot (review-only: `mrow` edits only the template) |
| 8 | static, terraform-free: a copy of `bastion-egress.sh` with a CR, a trailing blank line, a missing final LF or an indented first line | RED naming the broken fact (new `script_bytes_ok` row in bastion.test.sh; runs even when terraform is absent and the render rows SKIP) |
| 9 | B1 boot (real cloud-init): one guest script's bytes differ from the repo file, or a `/usr/local/sbin/bastion-*.sh` is missing or extra | RED in the B1 `fact` that `sha256sum`s each installed script against the repo file's sha256 (CTO T7) |

Drivers: rows 1, 2, 3, 4 and 6 run through `hbr_mut`. Row 5 and the Must-PASS copy cannot (`hbr_mut` always renders the real `$EGRESS_SH`); they use a driver shaped like the existing `hbr_src`: `render "$TPL" "$copy"`, then `EGRESS_SH="$copy" hb_render_ok` (test-design review).

(`indent(4, …)` in a slot is not a row: probed at plan time, it makes the render unparseable
("while scanning a simple key"), which every row that parses the render already reports; CTO R5.)

**Harness rows.** Review-only (no harness edits the Python embedded in `hb_render_ok`; Kieran): the
byte comparison replaced by `True` would leave rows 1, 4 and 5 uncaught, and the encoding check replaced
by `True` would leave row 2 uncaught; each is a separate assert with its own message, so neither can
mask the other. Must-PASS, not the canonical: a copy of
`bastion-egress.sh` with one appended comment line, rendered with `EGRESS_SH` pointing at the copy and
compared against the same copy, passes (proves the comparison reads the source file, not a frozen value).

**Anchor.** The expected bytes are the repo files themselves, read at test time; no stored digest exists
to edit alongside them.

### Guard 2 — bastion.tf feeds each script slot its own file, raw

**Property.** In `bastion.tf`'s templatefile map there is exactly one
`bastion_<x>_sh = file("${path.module}/bastion-<x>.sh")` line, over exactly one key, for each of egress,
heartbeat and kernel_marker, and the two env keys keep their `base64encode(...)` values.

**Assembly.** The value pins live in `plugins/soleur/test/terraform-target-parity.test.ts` (the
`for (const s of ["heartbeat", "egress"])` block and the kernel-marker block over its own map
extraction): the single chokepoint for all three values (CTO R1). `bastion.test.sh` `tfpin` keeps its
one pre-existing kernel-marker value pin (converted, not extended) and its key-set equality with
`tpl_inputs`.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | `bastion_egress_sh = base64encode(file("${path.module}/bastion-egress.sh"))` | RED |
| 2 | `bastion_heartbeat_sh = file("${path.module}/bastion-egress.sh")` | RED |
| 3 | second member: egress and heartbeat compliant, `bastion_kernel_marker_sh = file("${path.module}/host-kernel-marker.sh")` | RED |
| 4 | own dispatch: a second `bastion_egress_sh = file(...)` line after the real one | RED (count 2) |
| 5 | the real egress line deleted and kept only as `# bastion_egress_sh = file(...)` | RED (comment-stripped count 0) |
| 6 | `bastion_kernel_marker_env_b64` value changed to `file(...)` | RED |

All six rows are parity-test mutant rows: rows 1, 4, 5 and 6 are the four new ones (row 1 is the
"a script key bakes base64" row), and rows 2 and 3 are pre-existing rows re-keyed to `_sh`; row 3 is also
the converted `tfpin_mut` "the kernel-marker key bakes the collector" (which checks only that the row
goes red, not why — recorded, acceptable). Adding the four rows moves the file's
`expect(rows.length)` from 53 to 57 in the same change (58 after the review round's computed-key row: a
map line whose key is not a bare identifier is a violation), as well as (if any `test(` is added) the
suite-level `test(` cardinality floor.

**Harness rows.** RED: the parity check's script regex replaced by one matching any value makes rows 1-3
report "not caught" through the mutant array's expected-message match (review-only: no runner swaps the
regex). Must-PASS: the live bastion.tf, already `terraform fmt`-aligned (`bastion_egress_sh        = file(...)`),
passes the live-tree test.

**Anchor.** bastion.tf is read directly; the kernel-marker value is pinned in both the TypeScript and the
bash suite, so weakening one shows as a disagreement in the same diff.

### Guard 3 — the cadence census sees the bastion emitter baked

**Property.** `km_census` reports `NO-BASTION-BAKE` exactly when comment-stripped `bastion.tf` has no
live `bastion_kernel_marker_sh = file("${path.module}/bastion-kernel-marker.sh")` assignment.

**Assembly.** The bastion arm of `km_census` in `plugins/soleur/skills/cve-exposure/test/host-state.test.sh`
(one `nctf "$d/bastion.tf" | grep -cE …` site); `scripts/followthroughs/host-kernel-cadence-12008.test.sh`
consumes only the token.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | the bake line commented out with `#` | RED (`NO-BASTION-BAKE`) |
| 2 | second member: the value points at `host-kernel-marker.sh` | RED (`NO-BASTION-BAKE`) |
| 3 | own dispatch: the live (fmt-aligned) tree | clean (no token) |

**Harness rows.** RED: the grep pattern replaced by one that matches nothing makes the live-tree row emit
`NO-BASTION-BAKE` (row 3 fails). Must-PASS: the live tree, whose `=` is fmt-aligned with extra spaces
(a `grep -F` on `bastion_kernel_marker_sh = file(` fails this row, which is why the pattern is `-E`).

**Anchor.** The census reads `bastion.tf` directly; Guard 2 pins the same line in the parity test and
`tfpin`.

### Guard 4 — the bastion size bracket tracks the new encoding

**Property.** The node-model stored size of the bastion render lies inside
[`BASTION_GZIP_FLOOR`, `BASTION_GZIP_BUDGET`], both re-based on the post-merge model value (budget
about +1.5 KB, floor about -2 KB), and under `HETZNER_CAP`.

**Assembly.** The one `test("bastion host base64gzip'd user_data is under the Hetzner cap (#13157)")` arm
in `plugins/soleur/test/cloud-init-user-data-size.test.ts`, which reads the templatefile map from
`bastion.tf` through `renderedGzipB64LenStripped`; the #7695 walker requires this arm to exist.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | `bastion-egress.sh` reverted to base64 (template entry + tf value; about +2.4 KB stored) | RED over budget |
| 2 | the egress script slot removed from the template | RED under floor |
| 3 | own dispatch: the model returns 0 (map extraction finds no templatefile) | RED (throws or under floor) |
| 4 | second member: heartbeat and kernel-marker reverted after a compliant egress (about +3.3 KB) | RED over budget |

(Reverting the heartbeat script alone adds only about 1.28 KB stored, under the ~1.5 KB slack, so it is
not a row; Kieran.)

All four rows are review-only work checks: no mutant runner exists for the size test.

**Harness rows.** Review-only. RED: the budget constant raised back to 28,000 makes row 1 pass, which the plan's AC
forbids (the constant is reviewed in the diff). Must-PASS: a one-line comment added to
`bastion-heartbeat.sh` stays inside the bracket.

**Anchor.** The terraform-measured stored figure in bastion.test.sh's BUDGET line (printed every run) is
the authority the bracket is set from; the PR body quotes both numbers.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. The bastion has no caller in ADR-327
  step 2 and merging changes no running host. A broken render would fail the next bastion replace
  (rehearsal or boot-verify red, the old host kept or powered off before any traffic depends on it), and
  delay #12867's step 3, which moves the SSH jump onto the bastion.
- **If this leaks, the user's data / workflow / money is exposed via:** no new vector. The scripts are
  public repo code; the two credential-bearing env files keep their base64, 0600, appear-once posture,
  pinned by Guard 1 row 6 and the existing "elsewhere" asserts.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** `none` and not `single-user incident`, because no user traffic
  or user data crosses the bastion until step 3, and every failure mode here is caught before a destroy.
- `threshold: none, reason: the touched apps/web-platform/infra/ files change only how three public scripts are encoded inside the user_data of a host with no caller yet, and the merge replaces no running host.`

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** Ruled by CTO agent, 2026-12-03. Low-risk change to how user_data encodes the scripts;
on-host behaviour identical and headroom roughly doubles. Most of the work is pins across about seven
consumer files, some of which grep the old `base64encode(file(...))` text. Production impact is limited
to the replace the owner already gates, and the rehearsal covers the new bytes before any destroy.
Risks named: the `km_census` grep must move with the bake or it emits `NO-BASTION-BAKE` on the live tree;
PR #13428 must adopt the `*_sh` pattern; byte identity relies on the clip-chomping facts the pin
enforces; the template's own text near the slots is still interpolated; drift triage must expect the
changed hash until the batched replace.

Product, marketing, legal, finance, sales, operations and support: not relevant (infrastructure encoding
change with no user-facing surface, cost, vendor or data-processing change).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "store the bastion's three repo scripts (bastion-egress.sh, bastion-heartbeat.sh, bastion-kernel-marker.sh) as raw `content: \|` text in apps/web-platform/infra/bastion-cloud-init.yml instead of base64 inside the base64gzip user_data" [brief] | Phase 2; Files to Edit `bastion-cloud-init.yml`, `bastion.tf` | mapped |
| 2 | "(env files stay base64)" [brief] | Phase 2; Guard 1 row 6; Encryption Posture | mapped |
| 3 | "recovering about 5 KB of the 32,768 B Hetzner cap" [brief] | Research Insights value measurement; AC1 | mapped |
| 4 | "Update the BUDGET, lint (lib/bastion-lint.py) and rehearsal pins so the rehearsal boots the new bytes." [brief] | Phases 1 and 3; Guards 1, 2, 4; `bastion-lint.py` fold-in; AC3-AC5 | mapped |
| 5 | "The PR body uses `Closes #13414` and `Ref #12867` (never Closes #12867)." [brief] | Phase 5.1; AC9 | mapped |
| 6 | "#13376 must merge first and its bastion replace read READY" [brief] | Phase 6.1; AC10 | mapped |
| 7 | "merge needs the owner's typed go naming the exact `gh pr merge <N> --squash`, and any bastion replace needs a separate typed go" [brief] | Phase 6.1-6.2; Infrastructure (IaC) Apply path; AC10 | mapped |
| 8 | "No SSH, no git stash, run test suites detached and read exit-code files." [brief] | Phase 4 | mapped |
| 9 | "The three repo scripts are raw text in bastion-cloud-init.yml." [issue #13414] | Phase 2; AC2 | mapped |
| 10 | "The BUDGET, lint and rehearsal pins are updated, and the rehearsal boots the new bytes." [issue #13414] | Phases 1, 3, 4; AC3-AC6 | mapped |
| 11 | "Do not push to or modify #13376's branch" [brief] | Overview Stacking; Phase 0; Phase 5.1 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `bastion-cloud-init.yml` | asks 1, 9 | asked |
| `bastion.tf` | asks 1, 9 | asked |
| `bastion.test.sh` | asks 4, 10 | asked |
| `bastion-runcmd-rehearsal.test.sh` | asks 4, 10 ("rehearsal pins so the rehearsal boots the new bytes") | asked |
| `lib/bastion-lint.py` | ask 4 ("lint (lib/bastion-lint.py)") | asked |
| `terraform-target-parity.test.ts` | — | inferred — justification: it pins the old `base64encode(file(...))` script values in bastion.tf; without the edit CI goes red on the change ask 1 requires |
| `cloud-init-user-data-size.test.ts` | ask 4 ("Update the BUDGET") | asked |
| `host-state.test.sh` | — | inferred — justification: its `km_census` grep for the old bake text would emit `NO-BASTION-BAKE` on the live tree, which the 12008 follow-through reads as "the bastion does not bake the marker" |
| ADR-327 figure update | — | inferred — justification: the ADR states the old stored and raw figures; leaving them makes the recorded architecture misstate the budget |
| `scripts/lib/test-affected-paths.sh` | — | inferred — justification: `km_census` reads `bastion.tf`, which the host-state suite's affected-path list omits, so a later bastion.tf-only edit would skip the census in CI (Kieran plan review) |
| Phase 5.3 note on PR #13428 | — | inferred — justification: the new value pins fail a `_b64` fourth script; the brief says #13414 must land before PR B |
| Phase 6.3 issue for the stale git-data comment | — | inferred — justification: `wg-when-an-audit-identifies-pre-existing` requires filing a found pre-existing defect |

### Split Assessment

- Subsystems touched: 4 roots — `apps/web-platform`, `plugins/soleur`, `scripts`, `knowledge-base` (`scripts/` is a one-line path-list edit; `knowledge-base` is one ADR sentence)
- Planned files: 10 | Estimated changed lines: ~220 (after the plan-review cuts)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the 4-root count is reached only by a one-line CI path list and one ADR sentence, both of which must move with the change; splitting would leave CI red or the ADR wrong between PRs.

## Acceptance Criteria

### Pre-merge (this PR)

- [x] AC1. `bash apps/web-platform/infra/bastion.test.sh` passes and its BUDGET line reports a stored size
      at least 5,000 B below the pre-change 26,508 B (plan-time measurement 19,552 B).
- [x] AC2. `grep -c -e 'encoding: b64' apps/web-platform/infra/bastion-cloud-init.yml` prints `2` (the two
      env files; the new comment must not quote that literal) and the discoverability_test
      (`grep -c -e 'indent(6, bastion_' …`) prints `3` (plan time: `5` and `0`). Each slot sits at column 6
      under `content: |`. No new template comment contains a literal `${` or `%{`.
- [x] AC3. `hb_render_ok` asserts no `encoding` key and byte identity against the repo file for all three
      scripts, and `encoding: b64` for both env files; Guard 1 mutation rows 1-9 and its harness rows
      behave as tabled.
- [x] AC4. `terraform-target-parity.test.ts` pins all three script values as
      `file("${path.module}/bastion-<x>.sh")` and `tfpin`'s converted kernel-marker pin matches; Guard 2
      rows 1-6 are RED and the realignment row passes; the parity file's `rows.length` count and `test(` cardinality floor are
      unchanged or moved in the same change.
- [x] AC5. `lib/bastion-lint.py`'s existing modes are unchanged in logic (plus the `script-bytes` mode, CTO
      ruling B, 2026-12-04), its `BASTION_FILES` fallback lists the two kernel-marker paths, and the EGRESS
      `sh`-mutation RED rows stay RED through the raw render.
- [ ] AC6. CI's `bastion-boot-rehearsal` job passes on the PR head (the rehearsal seeds the new stored
      bytes; B1 reaches `fresh_boot_ready`).
- [x] AC7. `terraform-target-parity.test.ts`, `cloud-init-user-data-size.test.ts`, `host-state.test.sh`,
      `host-kernel-cadence-12008.test.sh` and `bastion-kernel-marker.test.sh` pass locally (detached, rc
      files read); `BASTION_GZIP_BUDGET` / `FLOOR` are re-based on the measured model value per Guard 4.
- [ ] AC8. Every published figure (size-test constant comment, ADR-327, PR body; the bastion.tf comment
      quotes none and points at the BUDGET line) comes from a
      run on the final (post-merge if #13376 merged) head.
- [ ] AC9. PR #13500 body carries `Closes #13414` and `Ref #12867`, never `Closes #12867`, and states that
      merging replaces no running host and that the drift report will show the bastion replace line.
- [ ] AC10. PR #13500 stays draft until #13376 has merged and its replace read READY; the merge runs only
      on the owner's typed go naming `gh pr merge 13500 --squash`.

### Post-merge (owner-gated)

- [ ] AC11. The next owner-authorized `bastion-host-replace` run (this PR's bytes, alone or batched with PR
      B) passes its rehearsal and boot-verify, and Sentry receives `fresh_boot_ready` from the new host.

## Test Scenarios

- Given the new template, when `bastion.test.sh` renders it through `terraform console`, then each
  script in the parsed render equals its repo file byte for byte and has no `encoding` key. (integration)
- Given a template whose egress slot interpolates the heartbeat key, when `hb_render_ok` runs, then it
  fails naming "bastion-egress.sh bytes". (unit)
- Given a copy of `bastion-egress.sh` ending in a blank line, when it is rendered through `EGRESS_SH`
  and compared with itself, then the comparison fails and names "trailing blank line". (unit)
- Given `bastion.tf` with `base64encode(file(...))` in a `*_sh` key, when the parity test runs, then it
  is RED. (unit)
- Given the rehearsal's own render map feeding base64 to a raw slot, when `do_renders` runs (also under
  `BRH_STATIC_ONLY=1`), then its static byte check fails before any boot. (integration)
- Given the live tree, when `km_census` runs, then no `NO-BASTION-BAKE` is printed; given the bake line
  commented out or pointed at `host-kernel-marker.sh`, then it is printed. (unit)
- Given the new render, when the stored form is decoded (`base64 -d | gunzip`), then it equals the
  console body plus one newline. (integration)
- Given the new stored bytes seeded as NoCloud, when real cloud-init boots them in the pinned
  ubuntu:24.04 image, then the boot reaches `fresh_boot_ready` and the first heartbeat and marker post
  reach their stubs. (e2e, `pyramid-justified: the property is "cloud-init on Ubuntu writes and runs these
  bytes"`, which only a real boot shows; the suite already exists)
- Regression: the BUDGET round-trip, egress-floor, HOSTKEY, SETTLE and SHAPE rows still pass unchanged.

## Success Metrics

- Stored bastion user_data at or below about 19.6 KB (from 26.5 KB), headroom at or above about 13 KB.
- PR B's fourth script fits under the cap with at least 8 KB to spare after it lands.

## Dependencies & Risks

- **Dependency:** PR #13376 merging (owned by another session). Risk: later #13376 review rounds edit the
  same pin lines in `bastion.test.sh`, `terraform-target-parity.test.ts` or `host-state.test.sh`;
  mitigation: `git merge origin/feat-one-shot-13157-bastion-kernel-marker`, re-run Phase 4, re-measure (CTO T6).
- **Risk:** PR #13428 lands a `_b64` fourth script after this; mitigation: the Phase 5.3 note, and the
  value pins fail it loudly.
- **Risk:** a future terraform bump changes `terraform console` display escaping; mitigation: the BUDGET
  round-trip row compares console body with the decoded stored bytes and goes red.
- **Risk:** the drift report is read as an incident; mitigation: PR body and the existing #13376 window.
- **Scoped advisor consult (Phase 4.5), applied:** the pin-heavy Phase 3 is the rework risk while
  #13376 is still in review. Implement all phases now (CI's rehearsal on the stacked PR is the early
  proof), but before every push run `git fetch` and compare `origin/feat-one-shot-13157-bastion-kernel-marker`
  with this branch's base; if it moved, `git merge origin/feat-one-shot-13157-bastion-kernel-marker` first and re-run Phase 4 rather than patching anchors by
  hand. Not applied: one shared script-key list read by the bash, Python and TypeScript suites (the two
  independent suites are Guard 2's anchor), and a separate trailing-newline lint (the `hb_render_ok`
  byte pin already fails at unit level, before any boot).

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6.
- templatefile() scans the template's comments: write the explanatory comment without a literal `${` or
  `%{` (describe "the indent interpolation of the file value" in words).
- `|` clip chomping keeps exactly one trailing newline: a script that gains a trailing blank line, loses
  its final LF, or starts with an indented line no longer round-trips. The byte pin catches it; do not
  "fix" the pin by stripping.
- The census grep must match the full assignment, not the bare file name: `file("…/bastion-kernel-marker.sh")`
  is a substring of `base64encode(file("…/bastion-kernel-marker.sh"))`.
- `\bbastion_heartbeat\b`-style regexes are why the keys carry `_sh`: a bare `bastion_heartbeat` key
  would prefix `bastion_heartbeat_env_b64` under a prefix or fixed-string match.
- Never edit or push `feat-one-shot-13157-bastion-kernel-marker` or `feat-one-shot-12867-host-edit-pr-b`;
  taking #13376's branch is a `git merge origin/feat-one-shot-13157-bastion-kernel-marker` into this branch only.

## References & Research

- Pattern: `apps/web-platform/infra/cloud-init-git-data.yml` (`git-data-bootstrap.sh` entry and its
  #6982 note), `apps/web-platform/infra/modules/git-data-userdata/main.tf` (`file()`-backed values).
- Decode chain: ADR-080; budget: ADR-327 "The stored budget." bullet.
- Related: #13157 / PR #13376 (base64gzip, kernel marker), #13428 (PR B), #12867 (step 3), #12941
  (rehearsal), #13113 (heartbeat), #6982 (git-data raw scripts).
- Rulings: `knowledge-base/project/specs/feat-one-shot-13414-bastion-raw-scripts/decision-challenges.md`.

## Operator Holds

- Hold: Operator-authorizes: merge PR #13500 with `gh pr merge 13500 --squash` — the owner's typed go naming that exact command, given only after #13376 has merged (done 2026-12-04) and its bastion replace reads READY.
- Hold: Operator-authorizes: replace the bastion onto these bytes via `apply-web-platform-infra.yml` `apply_target=bastion-host-replace` (alone, or batched with PR B #13428's replace; CTO T5 rules batching safe) — a separate typed go naming that dispatch.
