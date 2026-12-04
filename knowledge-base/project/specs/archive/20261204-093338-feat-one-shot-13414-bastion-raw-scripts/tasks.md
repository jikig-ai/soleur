# Tasks: bastion user_data raw-text scripts (#13414)

Plan: `knowledge-base/project/plans/2026-12-03-chore-bastion-user-data-raw-text-scripts-plan.md`

## Phase 1: Setup

- [x] 1.1 `git fetch origin`; confirm this branch still sits on `origin/feat-one-shot-13157-bastion-kernel-marker` (never edit or push that branch). If #13376's branch moved, `git merge origin/feat-one-shot-13157-bastion-kernel-marker`. If #13376 squash-merged, update this branch with the CTO merge recipe (ruling 2026-12-03): `PRE=$(git rev-parse HEAD)`; `UP=$(git merge-base $PRE <OID>)` with `<OID>` from `gh pr view 13376 --json headRefOid -q .headRefOid`; `T=$(git merge-tree --write-tree --merge-base=$UP origin/main $PRE)` must exit 0 (otherwise stop and resolve only the conflicts it reports); check `gh pr view 13500 --json baseRefName` and, if it is not `main`, `gh pr edit 13500 --base main` BEFORE pushing; `git merge origin/main`, resolving every conflicting file with `git checkout $T -- <file>` (never "ours", never a hand edit); before pushing, `git diff --name-only origin/main HEAD` equals `git diff --name-only $UP $PRE` and `git diff origin/main HEAD | git patch-id --stable` equals `git diff $UP $PRE | git patch-id --stable`; push; while draft the required `test` check is red by design ("draft: full battery owed at ready"), the evidence being test-bun plus infra-validation's deploy-script-tests-done and bastion-boot-rehearsal; then re-measure (T6).
- [x] 1.2 Record the pre-change BUDGET line from `bash apps/web-platform/infra/bastion.test.sh` (detached, rc to a file).

## Phase 2: Core Implementation

- [x] 2.1 RED first: `hb_render_ok` asserts no `encoding` key (`<path> encoding`) and byte identity (`<path> bytes`, naming the broken clip-chomping fact) for the three scripts; path-set equality (placed BEFORE the existing exact path-list assert) names a missing/extra `/usr/local/sbin/bastion-*.sh`; single-line messages (`bastion-egress.sh bytes: trailing blank line`, `heartbeat env mode`); env tuples use `.get("encoding")`; `yaml.safe_load` wrapped as `render unparseable`.
- [x] 2.1b RED first: terraform-free `script_bytes_ok` row on the three repo scripts (one final LF, no CR, no trailing blank line, unindented first line).
- [x] 2.2 RED first: convert the existing kernel-marker `tfpin` pin and its `tfpin_mut` row to `bastion_kernel_marker_sh = file(...)`. No new `tfpin` pins.
- [x] 2.3 Run `bastion.test.sh` detached; confirm RED for the expected reasons only (do NOT rename `tpl_inputs` yet).
- [x] 2.4 One commit: `bastion-cloud-init.yml` three entries to `content: |` + `${indent(6, bastion_<x>_sh)}` (one comment, no literal `${`, `%{` or `indent(6, bastion_`); `tpl_inputs` rename; `bastion.tf` keys/values + comment pointing at the BUDGET line.
- [x] 2.5 `bastion.test.sh`: zero-rule render and Row 7 read `w["content"]`; `hbr_mut` anchors; new rows (re-encoded slot, fourth-path entry, trailing-blank egress copy through an `hbr_src`-shaped driver, since `hbr_mut` always renders the real `$EGRESS_SH`; env-mode row anchored on the env path line); header comment.
- [x] 2.6 `bastion-runcmd-rehearsal.test.sh`: `render()` inputs; header sentence; static byte check in `do_renders` (runs under `BRH_STATIC_ONLY=1`); B1 `fact` sha256-compares each installed `/usr/local/sbin/bastion-*.sh` with the repo file, `ROW_CASES[B1]` 25 -> 26.
- [x] 2.7 `lib/bastion-lint.py`: `BASTION_FILES` fallback gains the two kernel-marker paths; no logic change.
- [x] 2.8 `terraform-target-parity.test.ts`: key/value regexes, `SCRIPT_VALUE`/`KM_SCRIPT_VALUE`, mutant rows incl. new "a script key bakes base64" row plus Guard 2 rows 4-6 as parity rows; move `expect(rows.length).toBe(53)` in the same change (no new `test(`).
- [x] 2.9 `host-state.test.sh` `km_census`: `-E` whitespace-class grep on the full fmt-aligned assignment; mutants re-keyed; wrong-value mutant.
- [x] 2.10 `scripts/lib/test-affected-paths.sh`: add `apps/web-platform/infra/bastion.tf` to the host-state path list.
- [x] 2.11 `cloud-init-user-data-size.test.ts`: re-base `BASTION_GZIP_BUDGET` (model + ~1.5 KB) and `BASTION_GZIP_FLOOR` (model - ~2 KB); failure message on the budget `expect`; comment with measured figure and date.
- [x] 2.12 ADR-327 "The stored budget." bullet: #13414 sentence with post-merge figures.

## Phase 3: Testing

- [x] 3.1 Run detached, read each rc file: `bastion.test.sh`, `BRH_STATIC_ONLY=1 bastion-runcmd-rehearsal.test.sh`, `bastion-kernel-marker.test.sh`, `bun test terraform-target-parity.test.ts`, `bun test cloud-init-user-data-size.test.ts`, `host-state.test.sh`, `host-kernel-cadence-12008.test.sh`, `lint-guard-contract.py` on the plan.
- [x] 3.2 Confirm AC1 (stored >= 5,000 B below 26,508) and AC2 (`encoding: b64` count 2; `indent(6, bastion_` count 3).
- [x] 3.3 Push this branch only; CI `bastion-boot-rehearsal` passes on the PR head (B1 `fresh_boot_ready`).

## Phase 4: Stack hygiene and holds

- [x] 4.1 PR #13500 body: measured figures, `Closes #13414`, `Ref #12867` (never Closes #12867), "merge replaces no host; scheduled drift reports a must-replace on the bastion, expected".
- [x] 4.2 After #13376 squash-merges: update this branch with the CTO merge recipe (ruling 2026-12-03): `PRE=$(git rev-parse HEAD)`; `UP=$(git merge-base $PRE <OID>)` with `<OID>` from `gh pr view 13376 --json headRefOid -q .headRefOid`; `T=$(git merge-tree --write-tree --merge-base=$UP origin/main $PRE)` must exit 0 (otherwise stop and resolve only the conflicts it reports); check `gh pr view 13500 --json baseRefName` and, if it is not `main`, `gh pr edit 13500 --base main` BEFORE pushing; `git merge origin/main`, resolving every conflicting file with `git checkout $T -- <file>` (never "ours", never a hand edit); before pushing, `git diff --name-only origin/main HEAD` equals `git diff --name-only $UP $PRE` and `git diff origin/main HEAD | git patch-id --stable` equals `git diff $UP $PRE | git patch-id --stable`; push; while draft the required `test` check is red by design ("draft: full battery owed at ready"), the evidence being test-bun plus infra-validation's deploy-script-tests-done and bastion-boot-rehearsal; then re-measure (T6); re-run 3.1, refresh figures (size-test comment, ADR-327, PR body) from the measurement after the update.
- [x] 4.3 One-line note on PR #13428 (comment only): fourth script uses the raw `*_sh` pattern.
- [x] 4.4 File one issue (dedupe first) for the stale byte-identity claim in `cloud-init-git-data.yml`'s comment (do not edit that file: rung-2 evidence hash).
- [ ] 4.5 HOLD: PR stays draft until #13376 merged and its bastion replace read READY; merge only on the owner's typed go `gh pr merge 13500 --squash`; any bastion replace needs a separate typed go.
