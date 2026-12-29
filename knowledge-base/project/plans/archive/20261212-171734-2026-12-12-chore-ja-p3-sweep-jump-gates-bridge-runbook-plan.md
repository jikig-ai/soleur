---
title: "chore: J-a review P3 follow-up sweep (jump-holder gates, bridge, probe, runbook)"
type: fix
date: 2026-12-12
slug: chore-ja-p3-sweep-jump-gates-bridge-runbook
branch: feat-one-shot-13764-ja-p3-sweep
issue: 13764
closes: 13764
priority: p3
domain: engineering
lane: cross-domain
brand_survival_threshold: none
---

# chore: J-a review P3 follow-up sweep (jump-holder gates, bridge, probe, runbook)

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-12
**Sections enhanced:** Premise Validation, Research Reconciliation, Hypotheses, Files to Edit, Phases 1–5, Guard Contract, Scope Check, Acceptance Criteria, Test Scenarios, Dependencies & Risks
**Research & review agents used:** Repo Research Analyst, Learnings & Guards Researcher, CTO Technical Ruling (`soleur-cto`), Security & Guard Reviewer (`verify-the-negative` + `Network-Outage Deep-Dive`), Architecture & SpecFlow Reviewer, Observability & Test-Compatibility Auditor

### Key Improvements

1. **Caught 2 breaking sibling test suites not in the initial file list:** `apps/web-platform/infra/git-data-wipe-access.test.sh` (asserts exact `env:` dict equality on `Generate the jump ssh_config` AND exact equality between `teardown.sh` `${UPPER:-}` reads and `git-data-cutover.yml`'s `env -i` teardown line) and `apps/web-platform/infra/git-data-cutover-access.test.sh` (extracts/runs `bridge-generate.sh` under `env -i` and hardcodes `known_hosts` pin count `= 3` -> `2`).
2. **Eliminated 4 real-workflow false positives in `test-jump-holder-gate.sh` G6 and closed `git`/`rm` gaps in G3:** narrowed G6 (`terraform${IFS}apply`) to `^(?:terraform|tofu)(?:[$*?\[{]|_S_)` (0 false positives across all 115 workflows), replaced G3's `git` deny-list with a read-only subcommand allowlist (closing `pull`, `stash`, `checkout-index`, `read-tree`, `-c alias.*`, `git "$SUB"`), kept `TF` strict on G1, and routed G4 `eval` through `flat_commands(...)` first.
3. **Closed 5 Guard 2 regex/allowlist traps in `test-no-tofu-ssh.sh`:** kept `server.tf|1|` (not `2`), required `[^[:space:]"']+:` in `P_LPORTFWD` (eliminating schemeless `curl -L localhost:22` false positives), built `DIAL_PATHSPEC` and `OVR_PATHSPEC` independently from `BASE_PATHSPEC` (preventing 9 dial-only test files from silently escaping the override arm), accounted for self-matches in `test-no-tofu-ssh.sh`/`test-no-tofu-ssh-mutation.sh`, and raised `NO_TOFU_DIAL_MIN_FILES` to `6500` (7,290 files scanned).
4. **Hardened `teardown.sh` and `write-ssh-config.sh` boundary semantics:** dropped unnecessary `$RUNNER_TEMP/jhg-show.*` globbing from `teardown.sh`, wrapped `BRIDGE_SCRUB_FILES` splitting in `set -f`/`set +f` with explicit `! -L` warning, specified full `${{ github.workspace }}`/`${{ runner.temp }}` absolute paths in workflow `env:`, tracked `allowed_hosts_set=1` in `write-ssh-config.sh` so `--allowed-hosts ""` fails closed, and refused `--allowed-hosts` in Terraform and rehearsal modes.

### New Considerations Discovered

- `tests/scripts/lib/jump-holder-gate.sh:55-57` already parenthetically enumerates the non-verdict ABORT tokens on `origin/main`; only `"and a per-verdict remedy"` needs tightening so non-verdict ABORTs are not described as having a per-verdict remedy.
- `apps/web-platform/infra/tunnel.tf` has no `(bastion|web-[0-9]+)` regex copy (CTO Ruling D2 removed it); the 5 live production copies are `scripts/lib/jump-holder.sh:40`, `apps/web-platform/infra/variables.tf:251`, `.github/actions/cf-tunnel-ssh-bridge/action.yml:271`, `apps/web-platform/infra/scripts/jump-dial-probe.sh:207`, and `scripts/followthroughs/ssh-pq-kex-13771.sh:635,:644`.
- Updating `teardown.sh` (`::warning::` + `BRIDGE_SCRUB_FILES`) and `jump-dial-probe.sh` (`cause=`) requires updating 3 exact assertions + Row `S2` in `teardown.test.sh`, 8 exact failed-line assertions (`M1`, `M2`, `M5`, `M6`, `M7`, `E1`, `E2`, `E3`) in `jump-dial-probe.test.sh`, and 10 bash-mode rows in `bridge-run-bodies.test.sh`.

## Overview

Completes the mandatory pre-J-b2 follow-up sweep tracked under #13764 (Ref #12867; closes #13764, never #12867) after J-b1 (#13763) merged onto `main`:

1. **Bridge, probe, teardown, and parity hardening:** fix `ssh -G | awk '...; exit'` SIGPIPE hazards under `pipefail` in both arms of `jump-dial-probe.sh` (plus the holder-arm banner pipe); surface capped, sanitized `JUMP_DIAL_STDERR` as `cause=` on failed `SOLEUR_JUMP_DIAL` lines (updating `ssh-pq-kex-13771.sh` to match); pin `tls_private_key.ci_ssh` and its key-set siblings in both `test-jump-holder-gate.sh` and `jump-holder-role.tftest.hcl`; point `jump_hostkey_mismatch` at the bastion runbook section; name failures on bare `want=`/`targets=` assignments in `action.yml`; shred push-apply saved plans and plan/state JSONs via `teardown.sh` (`BRIDGE_SCRUB_FILES`) and `jump-holder-gate.sh`; enforce a bash-mode per-caller `allowed-hosts` allow-list; align `web-hosts-generic.test.sh` `WEB_HOST_PRIVATE_IP` parity to the generator's `web-1` row; cover all five production holder-lexer copies in `jump-holder.test.sh`; emit `::warning::` lines in `teardown.sh` for `forward_dropped_during_run`, `nat_rule_left=`, and `keyfile_path_invalid`.
2. **C2 jump-holder gate sweep residuals (`tests/scripts/test-jump-holder-gate.sh`):** close all six R3 gaps from #13764 Comment 3 (redirection between command word and `apply`, `\<newline>` continuation inside a word, cross-step shlex-dequoted Ruling 4 uncertainty with GNU long-option prefix matching and read-only `git` allowlist, `eval` nested quoting without whitespace, computed subcommand behind a wrapper, and `terraform${IFS}apply`).
3. **Review D7 `test-no-tofu-ssh.sh` Guard 2 gaps + mutation rows:** close all six pre-existing gaps (`-L` local forwards to private/loopback/fleet/var `:22`/`:ssh`, `-o Port=...` and space-form `-o "UserKnownHostsFile ..."`, `-W"${X}":22` and `-W host:ssh`, `--hostname=ssh.<domain>`, Terraform `connection {}` `bastion_host`, and replacing blanket `*.test.sh`/`test-*.sh`/`*.test.ts`/`*.tftest.hcl` exclusions with independent explicit allowlists `G2_DIAL_TESTS`/`G2_OVR_TESTS`) with one RED mutation row each in `tests/scripts/test-no-tofu-ssh-mutation.sh`.
4. **Runbook, evidence, and header text sweep:** filter `bastion-host.md` probe fences by `--created`/`--commit` head SHA, make "Reverting J-a" executable as written (with merged J-a squash SHA `5071817a3464a23c320ff9c2fb589772dba082e4`), document where the fresh-birth fingerprint is published, append a dated closing reading to `ja-evidence-r4.md`, and tighten `tests/scripts/lib/jump-holder-gate.sh` header text on non-verdict ABORT remedies.

Explicitly out of scope per CTO triage (2026-12-10): NAT wording in C4/ADR-327/ledger and "every web-2 resource is reached through the -L forward" (assigned to J-b2); `server-ip` mode flag (assigned to CI SSH key target PR); moving gate code out of `tests/scripts/lib/` (dropped); and the three post-step-3 design items (derive generator target table, `tunnel-config-read.sh` `exit 2`, duplicate git-data pin check), which are tracked in one new `Ref #12867` follow-up issue blocked by `#12867` per CTO Ruling T6.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform — note: this plan edits shell, YAML, HCL, and Markdown files only; no Next.js/React source code is touched)

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues & PRs:** `#13764` is `OPEN` (0 closed-by PRs); `#12867` is `OPEN`; J-b1 (`#13763`) is already merged on `origin/main` (`ee465b718d`); J-a (`#13684`) is merged on `origin/main` (`5071817a3464a23c320ff9c2fb589772dba082e4`). Both SHAs verified as ancestors of `origin/main` via `git merge-base --is-ancestor`.
- **Collision pre-check:** `collision-precheck.sh 13764` returned only our own draft PR `#14031` (`feat-one-shot-13764-ja-p3-sweep`). No competing open PR exists.
- **Cited files on `origin/main`:** Every cited target script, workflow, test, runbook, and archive evidence file exists on `origin/main` and was inspected directly on disk. One minor item (`tests/scripts/lib/jump-holder-gate.sh:55-57`) was partially addressed in an earlier fix round (it now parenthetically lists non-verdict ABORT tokens, while still saying `"and a per-verdict remedy"` — tightened cleanly in Phase 1.5); all other in-scope items remain unfixed on `origin/main`.
- **ADR corpus:** Checked `ADR-220`, `ADR-237`, `ADR-304`, `ADR-327`, `ADR-331`. No planned change contradicts an existing ADR decision; T1 explicitly preserves J-a R8 (one generated `ssh_config` per bridge run).
- **C4 completeness & count parity:** Inspected `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}` and ran `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS). No external actors, external systems, containers, or actor-to-surface edges change (NAT wording in `model.c4` is explicitly assigned to J-b2 by CTO triage 2026-12-10).
- **CLI verification (`#2566`):** Verified `gh run list --help` locally: `-w/--workflow`, `-e/--event`, `-c/--commit SHA`, `--created date`, `-L/--limit`, `--json databaseId,url,headSha,createdAt` are all live flags. Verified milestone `Post-MVP / Later` exists via `gh api repos/jikig-ai/soleur/milestones`.

### Property List & Cut List (Phase 0.6b)

**Property List (observable outcomes):**

1. Neither arm of `jump-dial-probe.sh` can lose a resolved target IP or banner to SIGPIPE under `set -uo pipefail`.
2. Failed `SOLEUR_JUMP_DIAL` lines carry a sanitized, length-capped `cause=` while PASS and skipped lines remain byte-identical and `ssh-pq-kex-13771.sh` parses both cleanly.
3. Renaming or moving `tls_private_key.ci_ssh` (or its key-set siblings) fails CI both statically (`test-jump-holder-gate.sh` A3) and under Terraform graph evaluation (`jump-holder-role.tftest.hcl`).
4. `jump_hostkey_mismatch` directs responders directly to `knowledge-base/engineering/operations/runbooks/bastion-host.md` (§"The jump holder" / §"The jump-dial probe").
5. Bare generator reads (`want=`, `targets=`) in `action.yml` fail with named `::error::` annotations rather than silent `set -e` aborts.
6. Saved Terraform plans and plan/state JSONs created while `TF_VAR_ci_ssh_private_key` is in env are shredded via `teardown.sh` (`BRIDGE_SCRUB_FILES`) and `jump-holder-gate.sh` (`shred -u`), without breaking `terraform-target-parity.test.ts`, `git-data-wipe-access.test.sh`, or Guard 7.
7. Bash-mode callers of `cf-tunnel-ssh-bridge` receive only the non-holder target `Host` blocks and `.known_hosts` pins declared in their `allowed-hosts` input, and fail closed on empty/unknown/duplicate/mismatched or Terraform/rehearsal-mode `allowed-hosts`.
8. `web-hosts-generic.test.sh` pins `WEB_HOST_PRIVATE_IP` to the generator's `web-1` row (so J-b2's holder flip to `bastion` stays a one-line flip); `jump-holder.test.sh` pins all five production `(bastion|web-[0-9]+)` copies; `teardown.sh` emits `::warning::` for the three abnormal cleanup conditions.
9. `tests/scripts/test-jump-holder-gate.sh` closes all six R3 static-scanner bypasses (G1–G6) with zero false positives on the real 115-workflow / 24-site tree.
10. `tests/scripts/test-no-tofu-ssh.sh` Guard 2 closes all six review D7 gaps, replaces blanket test-file exclusions with independent explicit zero-stale-hole allowlists (`G2_DIAL_TESTS`, `G2_OVR_TESTS`), and every gap is pinned RED by a dedicated mutation row in `test-no-tofu-ssh-mutation.sh`.
11. Runbook probe fences, J-a revert commands, fresh-birth fingerprint publication instructions, `ja-evidence-r4.md`, and `jump-holder-gate.sh` header text match current repo reality.

**Cut List (mechanisms cut before/during design):**

- Splitting `git-data-cutover.yml`'s `ssh_config` into two files (Option B of T1) → cut per CTO Ruling T1 (R8 single-config invariant + same-process trust boundary in `git-data-cutover.sh`).
- Adding a failed-apply fingerprint-print workflow step to `bastion-host-create.yml` (Option B of T5) → cut per CTO Ruling T5 (bastion is already born; docs-scoped item; avoids `test-bastion-host-replace-workflow.sh` churn).
- Adding runtime backend-key checks to 7 unrelated `OTHER_ROOTS` workflows (Option B of T3) → cut per CTO Ruling T3 (targeted job-level `job_unc` covers the static contract with zero false positives).
- Adding a `NO_TOFU_SKIP_GUARD2=1` escape hatch to `test-no-tofu-ssh.sh` (Option B of T4) → cut per CTO Ruling T4 (rewriting `A-pass`/`row 10`/`H-b` to `ssh_config` directive syntax avoids weakening the guard).
- Globbing `$RUNNER_TEMP/jhg-show.*` inside `teardown.sh` → cut during deepen-plan (`jump-holder-gate.sh:210,:215,:221` already cleans up `$js` on every return path and upgrades to `shred -u`; dropping `$RUNNER_TEMP` from `teardown.sh` keeps `W13-teardown-contract` and `teardown.test.sh` Row `S2` minimal and eliminates `nullglob`/`set -u` coupling).

### Relevant File Paths & Measured Baselines

- `apps/web-platform/infra/scripts/jump-dial-probe.sh`: SIGPIPE pipes at `:167`, `:236`, `:239`; `SOLEUR_JUMP_DIAL` emissions at `:226`, `:250`; holder regex at `:207`.
- `apps/web-platform/infra/scripts/jump-dial-probe.test.sh`: `FLOOR=107` (`:530`); 8 exact failed-line assertions (`M1:271`, `M2:280`, `M5:302`, `M6:308`, `M7:313`, `E1:329`, `E2:331`, `E3:333`) to update with `cause=`.
- `scripts/followthroughs/ssh-pq-kex-13771.sh`: strict `\Z`-anchored `target_re` at `:633-641`; `mt.groups()` 5-tuple unpack at `:672`; `malformed_marker_line` reject at `:683-684`; holder regex at `:635,:644`. `ssh-pq-kex-13771.test.sh`: `MIN_CASES=22` (`:780`).
- `.github/actions/cf-tunnel-ssh-bridge/action.yml`: `want=` at `:217`, `targets=` at `:284`, holder regex at `:271`, `write-ssh-config.sh` invocation at `:352-378`, `jump_hostkey_mismatch` at `:413-416`.
- `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh`: `TARGETS` at `:63-67`, arg parser at `:114-128`, `rehearsal` at `:146-155`, `emit_config` at `:233-270`, `pin` loop at `:272-283`.
- `.github/actions/cf-tunnel-ssh-bridge/teardown.sh`: `safe_path` at `:45-49`, `nat_rule_left=` at `:66`, `forward_dropped_during_run` at `:119`, `scrub` at `:144-148`, `keyfile_path_invalid` at `:151`.
- `.github/actions/cf-tunnel-ssh-bridge/{bridge-run-bodies.test.sh,teardown.test.sh,write-ssh-config.test.sh}`: floors `67`, `27`, `100`; `teardown.test.sh` exact assertions at `S2:163-166`, `D1:231`, `V7:295`, `L1:311`; `bridge-run-bodies.test.sh` 10 bash-mode rows (`b1`, `u1..u5`, `x1`, `g1..g3`).
- `apps/web-platform/infra/git-data-wipe-access.test.sh`: `W13-teardown-contract` at `:981-1004` (asserts exact `${UPPER:-}` read parity between `teardown.sh` and `git-data-cutover.yml`'s `wipe` `env -i` teardown); `WS-copy-parity` at `:934-936`; exact `Generate the jump ssh_config` `env:` dict check at `:3188-3194`; `scw_gen` under `env -i` at `:3240-3245`.
- `apps/web-platform/infra/git-data-cutover-access.test.sh`: `_g2_run` (`:1558-1567`), `_sc_gen` (`:1618-1620`), `:4308-4310`, and Row `SC7` (`:1595-1598`, pin count `3 -> 2`).
- `.github/workflows/apply-web-platform-infra.yml`: **487,804 bytes** (490,000-byte cap in `plugins/soleur/test/workflow-file-size.test.ts` — 2,196 B headroom); `ssh-stage.tfplan` at `:1146` (`terraform-target-parity.test.ts:13222` forbids any line after `terraform apply`, `pinnedStepViolations` does NOT pin teardown); `webplat-tfstate.json` at `:1281`; `apply` teardown at `:1352`; `vector_redeliver` `tfplan`/`vector-redeliver-plan.json` at `:6734,:6752` and teardown at `:6820`.
- `.github/workflows/apply-deploy-pipeline-fix.yml`: bridge at `:331`, teardown at `:728`, `tfplan`/`tfplan.json`/`tfplan.txt` at `:364,:391,:414`, `repush` at `:941,:963,:969`, reclaim at `:1280-1286`, `drift.tfplan`/`drift-plan.json` at `:2534,:2551,:2559`.
- `apps/web-platform/infra/web-hosts-generic.test.sh`: `WEB_HOST_PRIVATE_IP` parity at `:309-318`; ratchets `IP_CEIL=292` (measured `289`) and `KEY_CEIL=430` (measured `419`); `MIN_CASES=87` (`:437`).
- `apps/web-platform/infra/tests/jump-holder-role.tftest.hcl`: mocks `doppler` (`:77`) and `tls` (`:84-93`).
- `scripts/lib/jump-holder.test.sh`: `MIN_CASES=27` (`:219`); 5 production `(bastion|web-[0-9]+)` copies (`scripts/lib/jump-holder.sh:40`, `apps/web-platform/infra/variables.tf:251`, `.github/actions/cf-tunnel-ssh-bridge/action.yml:271`, `apps/web-platform/infra/scripts/jump-dial-probe.sh:207`, `scripts/followthroughs/ssh-pq-kex-13771.sh:635,:644`).
- `tests/scripts/lib/jump-holder-gate.sh`: header claim at `:55-57`; `JUMP_GATE_CI_*_ADDR` constants at `:68-72`; `$js` cleanup at `:210,:215,:221`.
- `tests/scripts/test-jump-holder-gate.sh`: `TF` `:119-120`, `APPLYISH` `:213`, `logical_lines` `:266-284`, `deq_applies` `:449-467`, `LINKCOPY`/`links_or_copies`/`dir_uncertain` `:511-537`, job loop `:727-759`, A3 anchor `:1313-1318`, floors `MIN_SITES=24`, `MIN_RED=46`, `MIN_CASES=290`.
- `tests/scripts/test-no-tofu-ssh.sh`: Guard 2 allowlist `:185-211`, patterns `:214-227`, Guard 7 `:290-359`, Guard 8 `RH_TESTS` `:369-379`. New dial universe = 7,290 files (`NO_TOFU_DIAL_MIN_FILES` raised `4000 -> 6500`).
- `tests/scripts/test-no-tofu-ssh-mutation.sh`: Guard 1 PASS rows `:245-263`, Guard 2 rows `:272-327`.

### Institutional Learnings Applied

- `2026-10-01-a-grep-q-in-a-pipefail-chain-made-the-trigger-miss-its-own-bug-class.md`: capture producer output first before early-exiting `awk`/`head` under `pipefail`.
- `2026-09-23-my-verdict-rode-on-a-pipeline-status-and-my-test-deleted-the-option-that-inverts-it.md`: test SIGPIPE under `set -euo pipefail` with >64 KB producer output.
- `2026-09-28-an-ssh-drop-without-a-pty-is-sigpipe-and-my-cleanup-trap-read-it-as-success.md`: run every suite returned by `git grep -l <basename>` when editing shared scripts (`git-data-wipe-access.test.sh` and `git-data-cutover-access.test.sh` caught via this check).
- `2026-09-19-a-sibling-merge-took-the-apply-workflow-over-githubs-byte-limit-and-nothing-in-repo-said-so.md`: keep `apply-web-platform-infra.yml` under 490,000 bytes (currently 487,804 B).
- `2026-12-08-a-sweep-that-grows-one-pattern-per-finding-never-closes.md`: measure every `test-jump-holder-gate.sh` broadening against all 115 real workflows and pair exemptions with must-PASS controls.
- `2026-12-09-a-terraform-only-stub-let-a-review-seat-reach-prd-doppler.md`: keep `curl`, `doppler`, and `terraform` stubbed in `test-jump-holder-gate.sh`.

## Research Reconciliation — Spec vs. Codebase

| Issue / Brief Claim | Measured Reality on `origin/main` | Plan Response |
|---|---|---|
| "The probe drops the dial's sanitized cause (`JUMP_DIAL_STDERR`) from its `SOLEUR_JUMP_DIAL` lines." | `scripts/followthroughs/ssh-pq-kex-13771.sh:633-641,683-684` end-anchors `target_re` at `kex=...\Z` (5-tuple unpack at `:672`); `jump-dial-probe.test.sh` has 8 exact failed-line assertions (`M1/M2/M5/M6/M7/E1/E2/E3`). | Per CTO Ruling T2: emit `cause=<sanitized, <=160 chars>` ONLY on failed (`hostkey != ok && hostkey != skipped`) lines when non-empty/non-blank, keep `(?: cause=...)?` non-capturing in `ssh-pq-kex-13771.sh:639`, and update the 8 failed-line assertions in `jump-dial-probe.test.sh`. |
| "Shred push-apply saved plan and plan JSON with the bridge's files." | `terraform-target-parity.test.ts:13222` forbids any line after `terraform apply` inside the SSH-stage step; `teardown.sh:43-49` requires absolute paths and `git-data-wipe-access.test.sh:981-1004` (`W13-teardown-contract`) pins exact `${UPPER:-}` parity between `teardown.sh` and `git-data-cutover.yml`'s `wipe` `env -i` teardown. | Shred `$js` via `shred -u` inside `jump-holder-gate.sh:210,:215,:221`; add ONLY optional `BRIDGE_SCRUB_FILES` to `teardown.sh` (with `set -f`/`set +f` + explicit `! -L` warning); forward `BRIDGE_SCRUB_FILES="${BRIDGE_SCRUB_FILES:-}"` on `git-data-cutover.yml`'s `wipe` `env -i` teardown; pass full `${{ github.workspace }}`/`${{ runner.temp }}` absolute paths on teardown `env:` in `apply-web-platform-infra.yml` (~300 B) and `apply-deploy-pipeline-fix.yml`; update `teardown.test.sh` Row `S2` and `test-no-tofu-ssh.sh` Guard 7 `NEED`. |
| "Bash mode: ... per-caller `Host` allow-list." | `git-data-wipe-access.test.sh:3188-3194` pins exact `env:` dict equality on `Generate the jump ssh_config`; `git-data-cutover-access.test.sh:1558-1620,4308-4310` extracts/runs it under `env -i` and hardcodes `SC7` pin count `= 3`; `write-ssh-config.sh` rehearsal mode (`--rehearsal-via web-2`) relies on `web-1`/`web-2` target pins. | Per CTO Ruling T1: add `allowed-hosts` input (`action.yml`) + `--allowed-hosts` (`write-ssh-config.sh` with `allowed_hosts_set=1` fail-closed empty check; refuse in Terraform and rehearsal modes); update all 6 bash-mode caller jobs, 10 rows in `bridge-run-bodies.test.sh`, `git-data-wipe-access.test.sh`, and `git-data-cutover-access.test.sh` (`SC7` pin count `3 -> 2`). |
| Comment 1: "The holder lexer `(bastion\|web-[0-9]+)` has four copies ... in `tunnel.tf`, `scripts/lib/jump-holder.sh`, `action.yml`'s resolve step and `jump-dial-probe.sh`." | `tunnel.tf` has NO regex (CTO Ruling D2 removed it); the Terraform regex lives in `apps/web-platform/infra/variables.tf:251`, and a 5th production copy lives in `scripts/followthroughs/ssh-pq-kex-13771.sh:635,:644`. | Pin all 5 production copies (`jump-holder.sh:40`, `variables.tf:251`, `action.yml:271`, `jump-dial-probe.sh:207`, `ssh-pq-kex-13771.sh:635,:644`) in `scripts/lib/jump-holder.test.sh`. |
| Comment 3 proposed Ruling 4: "exempt an other-root apply only when no step before it in the job writes `$GITHUB_ENV` or `$BASH_ENV`, or runs ln, cp, mv, rsync, rm, tar or git" | Audit of all 9 real `OTHER_ROOTS` jobs (12 applies): 12/12 write `AWS_*` to `$GITHUB_ENV`, 2/9 run read-only `git`, 3/9 run `rm -f /tmp/...`, 0/9 run `ln`/`cp`/`mv`/`rsync`/`tar` or reference `CDPATH`/`BASH_ENV`. Also naive G6 (`TFNAME` + `COMPUTED`) hits 4 real workflow lines. | Per CTO Ruling T3 + deepen-plan audit: track `job_unc` across steps `0..si` on `CDPATH`/`BASH_ENV`, `ln`/`cp` (`-s`/`--sym*` + `-r/-R/-a`/`--rec*`/`--arc*`), `mv`/`rsync`/`tar`, a strict read-only `git` subcommand allowlist (past global options, rejecting `-c alias.*`), and `rm` outside literal `/tmp/` or `$RUNNER_TEMP/`; narrow G6 to `^(?:terraform|tofu)(?:[$*?\[{]|_S_)` (0 real false positives). |
| Guard 2 gap 6: "Replace `*.test.sh` / `test-*.sh` exclusions in guard 2 with an explicit allowlist (matching guard 8)." | `test-no-tofu-ssh-mutation.sh:245-263` (`A-pass`, `row 10`, `H-b`) plant `-o` into `scripts/zz-*.test.sh`; `OVR_PATHSPEC=("${DIAL_PATHSPEC[@]}")` would silently exempt 9 dial-only test files from the override arm; `test-no-tofu-ssh.sh` and `test-no-tofu-ssh-mutation.sh` self-match once `test-*.sh` is un-excluded; `server.tf:2581` uses `<web-2-private>` so its count stays `1`. | Per CTO Ruling T4 + deepen-plan audit: build `DIAL_PATHSPEC` and `OVR_PATHSPEC` independently from shared `BASE_PATHSPEC`; replace all 5 blanket test globs with `G2_DIAL_TESTS` and `G2_OVR_TESTS` (disk-existence + `>=1` hit each); keep `server.tf\|1\|` and bump `action.yml\|6\|`; require `[^[:space:]"']+:` in `P_LPORTFWD`; rewrite `A-pass`/`row 10`/`H-b` to `ssh_config` directive syntax; raise `NO_TOFU_DIAL_MIN_FILES` to `6500`. |
| "`tests/scripts/lib/jump-holder-gate.sh` header: 'Every ABORT names the verdict', but unreadable-plan has none." | `jump-holder-gate.sh:55-57` already parenthetically lists the non-verdict tokens, but ends `"and a per-verdict remedy"` (non-verdict ABORTs carry a failure-specific message, not a per-verdict remedy). | Tighten `jump-holder-gate.sh:55-57` to distinguish verdict ABORTs (verdict + per-verdict remedy) from pre-verdict/binding ABORTs (code + diagnostic message). |

## Open Code-Review Overlap

None — queried all 102 open `code-review` issues against every planned file path; zero matches.

## Hypotheses

Triggered by `SSH`/`timeout`/`kex` keywords per `hr-ssh-diagnosis-verify-firewall` (`plan-network-outage-checklist.md`). This plan is a static CI-tooling, guard, and runbook hardening sweep — not a live network outage diagnosis — so each layer records a verified opt-out with concrete artifacts in L3 -> L7 order:

1. **L3 — Firewall allow-list:** Opt-out verified — no live Hetzner firewall or `var.admin_ips` outage is being diagnosed; `apps/web-platform/infra/bastion.tf` and `apps/web-platform/infra/firewall.tf` are untouched on branch (`git status -sb` clean).
2. **L3 — DNS / routing:** Opt-out verified — no DNS or Cloudflare Tunnel routing change is in scope; `tunnel.tf` `local.jump_holder` remains `"web-1"` (`bash scripts/lib/jump-holder.test.sh` passed 27/27 assertions on `origin/main`).
3. **L7 — TLS / proxy layer:** Opt-out verified — no HTTPS/CDN endpoint symptom or change; `cloudflared access tcp` hostname construction in `action.yml:333` is unchanged.
4. **L7 — Application / SSH client layer:** Opt-out verified (no live outage and no host-side `sshd_config` or systemd unit edits — `journalctl -u ssh` is N/A); scope is confined strictly to CI-side SSH client config generation (`write-ssh-config.sh`), bridge action/teardown (`action.yml`, `teardown.sh`), read-only probe script (`jump-dial-probe.sh`), static security guards (`test-jump-holder-gate.sh`, `test-no-tofu-ssh.sh`), and operational runbooks (`bastion-host.md`, `ja-evidence-r4.md`), verified by local unit/integration suites.

## CTO Technical Rulings (2026-12-12)

Persisted in `knowledge-base/project/specs/feat-one-shot-13764-ja-p3-sweep/decision-challenges.md`:

- **T1 (bash-mode `Host` allow-list):** Ruled by CTO agent, 2026-12-12: Option A — single generated `ssh_config` with required bash-mode `allowed-hosts` input on `action.yml` and `--allowed-hosts` flag on `write-ssh-config.sh` (filtering non-holder `Host` blocks AND `.known_hosts` pins; always keeping `Host jump <holder> <H_IP>` + `Host *`; failing closed on empty/unknown/duplicate/mismatched targets and in Terraform/rehearsal modes).
- **T2 (`SOLEUR_JUMP_DIAL` `cause=`):** Ruled by CTO agent, 2026-12-12: Option A — emit `cause=<sanitized JUMP_DIAL_STDERR, <=160 chars>` ONLY on failed (`hostkey != ok && hostkey != skipped`) per-target/jump `SOLEUR_JUMP_DIAL` lines when non-empty/non-blank, and widen `scripts/followthroughs/ssh-pq-kex-13771.sh:639` `target_re` to accept optional non-capturing `(?: cause=[A-Za-z0-9 .:@'()=/_+-]{1,160})?\Z`.
- **T3 (cross-step Ruling 4 uncertainty):** Ruled by CTO agent, 2026-12-12: Option A — job-level persistent `job_unc` across steps `0..si` in `test-jump-holder-gate.sh` firing on `CDPATH`/`BASH_ENV` (step `env:` or dequoted run text), shlex-dequoted `ln` (`-s`/`--sym*`), `cp` (`-s`/`-r`/`-R`/`-a`/`--sym*`/`--rec*`/`--arc*`), `mv`, `rsync`, `tar`, non-read-only `git` subcommands past global options (rejecting `-c alias.*` and computed subcommands), and `rm` outside literal `/tmp/` or `$RUNNER_TEMP/` (rejecting `..`, `//`, globs).
- **T4 (Guard 2 explicit test allowlist):** Ruled by CTO agent, 2026-12-12: Option A — replace all five blanket test globs (`*.test.sh`, `test-*.sh`, `*/test-*.sh`, `*.test.ts`, `*.tftest.hcl`) in `test-no-tofu-ssh.sh` Guard 2 with independent explicit `G2_DIAL_TESTS` / `G2_OVR_TESTS` allowlists enforcing disk-existence and `>=1` hit per entry; rewrite `A-pass`/`row 10`/`H-b` in `test-no-tofu-ssh-mutation.sh` to `ssh_config` directive syntax and add a Guard 2 RED mutation row planting a raw dial in an un-allowlisted `scripts/zz-helper.test.sh`.
- **T5 (fresh-birth fingerprint publication):** Ruled by CTO agent, 2026-12-12: Option A — runbook-only update in `bastion-host.md` naming where the fingerprint is published on normal/replaced bastions (`Record the bastion pin` / tracking issue) and how the agent reads and publishes it from Terraform state on a fresh birth (zero edits to `bastion-host-create.yml`).
- **T6 (`#13764` closure & post-step-3 items):** Ruled by CTO agent, 2026-12-12: Option A — file one consolidated follow-up GitHub issue (`Ref #12867`, `--add-blocked-by 12867`, milestone `Post-MVP / Later`) for the three CTO-deferred post-step-3 design items, and close `#13764` on merge via `Closes #13764` (never `Closes #12867`).

## Files to Edit

1. `apps/web-platform/infra/scripts/jump-dial-probe.sh` — read `ssh -G` into a variable before `awk` in both `rehearse()` (`:167`) and holder arm (`:236`); fix `:239` banner pipe (`first=""` + `|| true`); append sanitized, <=160-char non-blank `cause=` on failed `SOLEUR_JUMP_DIAL` lines (`:226`, `:250`) and update header contract (`:25-26`).
2. `apps/web-platform/infra/scripts/jump-dial-probe.test.sh` — update 8 exact failed-line assertions (`M1`, `M2`, `M5`, `M6`, `M7`, `E1`, `E2`, `E3`) for `cause=`; add SIGPIPE-under-pipefail regression tests (>64 KB `ssh -G` output in both arms), `cause=` absence on `ok`/`skipped`/blank-stderr, and 160-char cap; bump `FLOOR`.
3. `scripts/followthroughs/ssh-pq-kex-13771.sh` — widen `target_re` (`:639`) with non-capturing `(?: cause=[A-Za-z0-9 .:@'()=/_+-]{1,160})?\Z` (preserving 5-tuple `mt.groups()` at `:672`).
4. `scripts/followthroughs/ssh-pq-kex-13771.test.sh` — add test rows proving failed `SOLEUR_JUMP_DIAL` lines with `cause=` classify as `non_pass_or_count_mismatch` (not `malformed_marker_line`) and overlong/disallowed-char `cause=` rejects as `malformed_marker_line`; bump `MIN_CASES`.
5. `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh` — add `--allowed-hosts <csv>` flag (`:114-128`) with explicit `allowed_hosts_set=1` boolean (refuse empty `--allowed-hosts ""`, duplicate `--allowed-hosts`, `--rehearsal-via` conflict `allowed_hosts_rehearsal_conflict`, unknown/duplicate CSV tokens, non-targets `bastion`/`jump`, and `git-data` pin/allow-list mismatches); filter non-holder `Host` blocks (`:248-259`) and non-holder `.known_hosts` pins (`:274-283`) to `--allowed-hosts` (always emitting `Host jump <holder> <H_IP>` + holder pin + `Host *`).
6. `.github/actions/cf-tunnel-ssh-bridge/action.yml` — add `allowed-hosts` input (`:109-143`, required in bash mode -> `::error::allowed_hosts_missing`, refused if non-empty in Terraform mode -> `::error::allowed_hosts_terraform_mode`); pass `SERVER_IP_INPUT` + `ALLOWED_HOSTS_INPUT` to `Generate the jump ssh_config` (`:352-378`) and forward `--allowed-hosts`; name failures on bare `want=` (`:217`) and `targets=` (`:284`) with explicit `::error::` annotations (`write_ssh_config_failed` / `web_targets_unreadable`); point `jump_hostkey_mismatch` (`:414`) at `knowledge-base/engineering/operations/runbooks/bastion-host.md` (§"The jump holder" / §"The jump-dial probe"); document `BRIDGE_SCRUB_FILES` in header `:53-61`. Avoid introducing new Guard 2 keywords in comments.
7. `.github/actions/cf-tunnel-ssh-bridge/teardown.sh` — emit `::warning::` on `nat_rule_left=` (`:66`), `forward_dropped_during_run` (`:119`), and `keyfile_path_invalid` (`:151`); add optional `${BRIDGE_SCRUB_FILES:-}` handling split under `set -f`/`set +f` with explicit `if ! safe_path "$sf" || [[ -L "$sf" ]]; then echo "::warning::scrub_file_path_invalid (not shredded)"; else scrub "$sf"; fi` (no `RUNNER_TEMP` globbing); document `BRIDGE_SCRUB_FILES` in header `:13-28`.
8. `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.test.sh` — add tests for `--allowed-hosts` filtering (`Host` blocks + `.known_hosts` pins, `holder=web-1` and `holder=bastion`), fail-closed refusals (empty `""`, duplicate flag, unknown/duplicate CSV token, `bastion`/`jump`, `git-data` mismatch, `--rehearsal-via` conflict); avoid double-quoted `"web-1"` literals; bump `FLOOR`.
9. `.github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh` — update 10 bash-mode rows (`b1`, `u1..u5`, `x1` -> `web-1`; `g1..g3` -> `web-1,git-data`); add tests for `allowed_hosts_missing` (bash mode), `allowed_hosts_terraform_mode` (Terraform mode), bare `want=`/`targets=` named failures, and `jump_hostkey_mismatch` `bastion-host.md` pointer; bump `FLOOR`.
10. `.github/actions/cf-tunnel-ssh-bridge/teardown.test.sh` — update `S2` (`:163-166`) to include `BRIDGE_SCRUB_FILES`; update `D1` (`:231`), `V7` (`:295`), `L1` (`:311`) for `::warning::`; add `BRIDGE_SCRUB_FILES` valid shred, glob-injection rejection (`"/tmp/*"`), symlink `::warning::`, and empty no-op tests; bump `FLOOR`.
11. `apps/web-platform/infra/git-data-wipe-access.test.sh` — update exact `Generate the jump ssh_config` `env:` dict assertion (`:3188-3194`) to include `SERVER_IP_INPUT` and `ALLOWED_HOSTS_INPUT`, and pass both in `scw_gen` (`:3240-3245`); verify `W13-teardown-contract` (`:981-1004`) passes with `BRIDGE_SCRUB_FILES` forwarded in `git-data-cutover.yml`.
12. `apps/web-platform/infra/git-data-cutover-access.test.sh` — pass `SERVER_IP_INPUT` and `ALLOWED_HOSTS_INPUT=web-1,git-data` in `_g2_run` (`:1558-1567`), `_sc_gen` (`:1618-1620`), and `:4308-4310`; update `SC7` (`:1595-1598`) pin count `3 -> 2` (and assert `web-2` is absent from `.known_hosts`).
13. `.github/workflows/git-data-cutover.yml` — pass `allowed-hosts: web-1,git-data` (unquoted) in `cutover` (`:527`) and `wipe` (`:1251`); forward `BRIDGE_SCRUB_FILES="${BRIDGE_SCRUB_FILES:-}"` in `wipe`'s `env -i` teardown (`:1568-1570`) so `W13-teardown-contract` and Guard 7 stay green.
14. `.github/workflows/workspaces-luks-cutover.yml` — pass `allowed-hosts: web-1` (unquoted) in `preflight` (`:179`) and `cutover` (`:381`).
15. `.github/workflows/workspaces-luks-verify.yml` — pass `allowed-hosts: web-1` (unquoted) in `verify` (`:212`).
16. `.github/workflows/jump-dial-probe.yml` — pass `allowed-hosts: web-1,web-2,git-data` (unquoted) in `probe` (`:102`).
17. `.github/workflows/apply-web-platform-infra.yml` — add `env: BRIDGE_SCRUB_FILES:` with full absolute paths (`${{ github.workspace }}/apps/web-platform/infra/ssh-stage.tfplan` + `${{ runner.temp }}/webplat-tfstate.json` on `apply` teardown `:1352`; `${{ github.workspace }}/apps/web-platform/infra/tfplan` + `${{ runner.temp }}/vector-redeliver-plan.json` on `vector_redeliver` teardown `:6820`), keeping total size strictly `< 490,000` bytes (~300 B added).
18. `.github/workflows/apply-deploy-pipeline-fix.yml` — add `env: BRIDGE_SCRUB_FILES:` with full `${{ github.workspace }}/apps/web-platform/infra/tfplan{,.json,.txt}` on teardown (`:728`); upgrade `rm -f` on `tfplan-repush.json` (`:941`), `tfplan*` (`:1285`), and `drift.tfplan`/`drift-plan.json` (`:2559`) to `shred -u ... 2>/dev/null || rm -f ...`.
19. `apps/web-platform/infra/web-hosts-generic.test.sh` — base `WEB_HOST_PRIVATE_IP` parity (`:309-318`) on `write-ssh-config.sh --print-web-targets` `web-1` row instead of `$JUMP_IP`.
20. `apps/web-platform/infra/tests/jump-holder-role.tftest.hcl` — add `run "c2_ci_ssh_key_address_pin"` (`command = plan`, `target = [tls_private_key.ci_ssh, doppler_secret.deploy_ssh_private_key]`, asserting `tls_private_key.ci_ssh.algorithm == "ED25519"` and `doppler_secret.deploy_ssh_private_key.{name,project,config}`).
21. `scripts/lib/jump-holder.test.sh` — add wire assertions pinning all five production `(bastion|web-[0-9]+)` copies (`scripts/lib/jump-holder.sh:40`, `apps/web-platform/infra/variables.tf:251`, `.github/actions/cf-tunnel-ssh-bridge/action.yml:271`, `apps/web-platform/infra/scripts/jump-dial-probe.sh:207`, `scripts/followthroughs/ssh-pq-kex-13771.sh:635,:644`); bump `MIN_CASES` (`27 -> 32`).
22. `tests/scripts/lib/jump-holder-gate.sh` — upgrade `$js` cleanup (`:210,:215,:221`) to `shred -u -- "$js" 2>/dev/null || rm -f -- "$js"`; tighten header wording (`:55-57`) to distinguish verdict ABORTs (verdict + per-verdict remedy) from pre-verdict/binding ABORTs (code + diagnostic message).
23. `tests/scripts/test-jump-holder-gate.sh` — extend anchor A3 (`:1313-1318`) to pin `JUMP_GATE_CI_KEY_ADDR`, `JUMP_GATE_CI_SECRET_ADDR`, `JUMP_GATE_CI_AUTHKEYS_ADDR` against `ci-ssh-key.tf` and assert zero module copies under `apps/web-platform/infra/modules/`; close all six R3 residuals (G1–G6) with deepened precision; update R3 header note; add RED + must-PASS regression rows and bump `MIN_CASES` / `MIN_RED`.
24. `tests/scripts/test-no-tofu-ssh.sh` — implement all six review D7 Guard 2 fixes (with independent `BASE_PATHSPEC` -> `DIAL_PATHSPEC` / `OVR_PATHSPEC`, required `[^[:space:]"']+:` in `P_LPORTFWD`, `action.yml|6|` and `server.tf|1|`, `NO_TOFU_DIAL_MIN_FILES=6500`, `G2_DIAL_TESTS`/`G2_OVR_TESTS` existence + `>=1`-hit checks, and `BRIDGE_SCRUB_FILES` in Guard 7 `NEED`).
25. `tests/scripts/test-no-tofu-ssh-mutation.sh` — rewrite `A-pass`, `row 10`, `H-b` (`:245-263`) to `ssh_config` directive syntax (CTO Ruling T4); add RED mutation rows `G2-D7-1`..`G2-D7-6` (covering `-L`, `-o Port=`, `-o "UserKnownHostsFile ..."`, `-W"${HOST}":22`, `-W web-2:ssh`, `--hostname=ssh.`, `.tf` `bastion_host =`, un-allowlisted `scripts/zz-helper.test.sh`, and stale zero-hit `G2_DIAL_TESTS` entry) plus must-PASS controls (`curl -L https://example.test`, `curl -L localhost:22`, `bastion_host_ssh`).
26. `knowledge-base/engineering/operations/runbooks/bastion-host.md` — filter both probe fences (`:533-538`, `:570-576`) by `--created ">=${SINCE}" --commit "$HEAD_SHA"`; make "Reverting J-a" (`:622`) executable as written with `5071817a3464a23c320ff9c2fb589772dba082e4`; document fresh-birth fingerprint publication (`:444-460`) per CTO Ruling T5.
27. `knowledge-base/project/specs/archive/20261209-175649-feat-one-shot-12867-jump-a/ja-evidence-r4.md` — append `## Closing reading (2026-12-12)` recording J-a completion (`5071817a3464a23c320ff9c2fb589772dba082e4`), fix-round-4 saved-plan gating + `ci_key_rotation_bound`, and live `FILES=115 SITES=24` (24/24 `gated`).

## Files to Create

None.

## Implementation Phases

### Phase 1: Bridge, Probe, Teardown, and Follow-Through Hardening

- **1.1 `apps/web-platform/infra/scripts/jump-dial-probe.sh` & `.test.sh`:**
  - Capture `g="$(ssh -G -F "$rcfg" "$t" 2>/dev/null)" || g=""` (`:167`) and `g="$(ssh -G -F "$CFG" "$t" 2>/dev/null)" || g=""` (`:236`) before `awk '$1 == "hostname" { print $2; exit }' <<<"$g"`.
  - Initialize `first=""` before `:239` and use `|| true` (matching `:170`) so SIGPIPE from `head -n 1` cannot clear a valid `SSH-2.0-` banner.
  - At `:226` and `:250`, when `jhk`/`thk` is neither `ok` nor `skipped`, compute `cause_val="${JUMP_DIAL_STDERR:0:160}"`; if `[[ -n "${cause_val// /}" ]]`, append space + `cause=${cause_val}` after `kex=`. Update header lines `:25-26`.
  - Update the 8 exact failed-line assertions (`M1`, `M2`, `M5`, `M6`, `M7`, `E1`, `E2`, `E3`) in `jump-dial-probe.test.sh` and add SIGPIPE (>64 KB `ssh -G` output in both arms), `cause=` absence on `ok`/`skipped`/blank-stderr, and 160-char cap rows; bump `FLOOR`.
- **1.2 `scripts/followthroughs/ssh-pq-kex-13771.sh` & `.test.sh`:**
  - At `:639`, widen `target_re` with non-capturing `(?: cause=[A-Za-z0-9 .:@'()=/_+-]{1,160})?\Z` (keep 5-tuple `mt.groups()` at `:672`).
  - Add regression cases in `ssh-pq-kex-13771.test.sh` (valid `cause=` on FAIL -> `non_pass_or_count_mismatch`, >160 chars or `;` -> `malformed_marker_line`, unchanged PASS) and bump `MIN_CASES`.
- **1.3 `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh` & `.test.sh`:**
  - Add `--allowed-hosts <csv>` with explicit `allowed_hosts_set=0` flag (`:114-128`). Refuse duplicate `--allowed-hosts`, empty value (`allowed_hosts_empty`), `--rehearsal-via` conflict (`allowed_hosts_rehearsal_conflict`), empty/duplicate CSV tokens, unknown or non-target tokens (`bastion`, `jump`), `git-data` in `--allowed-hosts` without `--git-data-pin`, and `--git-data-pin`/`--git-data-key` without `git-data` in `--allowed-hosts`.
  - When `allowed_hosts_set == 1`, filter non-holder target blocks (`:248-259`) AND non-holder pins (`:274-283`) to the allow-set; always emit `Host jump <holder> <H_IP>` + holder pin + `Host *`.
  - Add unit + refusal rows in `write-ssh-config.test.sh` (using unquoted/single-quoted `web-1` or `web-3` so `KEY_CEIL=430` is untouched) and bump `FLOOR`.
- **1.4 `.github/actions/cf-tunnel-ssh-bridge/action.yml`, Bash-Mode Callers, and Bridge Test Suites:**
  - Add `allowed-hosts` input (`:109-143`, default `''`). In `Generate the jump ssh_config` (`:352-378`), expose `SERVER_IP_INPUT: ${{ inputs.server-ip }}` and `ALLOWED_HOSTS_INPUT: ${{ inputs.allowed-hosts }}`: in bash mode (`SERVER_IP_INPUT` non-empty) require non-empty `ALLOWED_HOSTS_INPUT` (`::error::allowed_hosts_missing`) and pass `--allowed-hosts "$ALLOWED_HOSTS_INPUT"`; in Terraform mode (`SERVER_IP_INPUT` empty) fail closed if `ALLOWED_HOSTS_INPUT` is non-empty (`::error::allowed_hosts_terraform_mode`).
  - At `:217` (`want=`) and `:284` (`targets=`), capture exit status (`|| want=""` / `|| targets=""`) and emit named `::error::write_ssh_config_failed` / `::error::web_targets_unreadable` before downstream comparisons.
  - At `:414`, append `See knowledge-base/engineering/operations/runbooks/bastion-host.md ("The jump holder" / "The jump-dial probe").` to `jump_hostkey_mismatch`.
  - Pass unquoted `allowed-hosts:` in all 6 bash-mode caller jobs (`git-data-cutover.yml:527,:1251` -> `web-1,git-data`; `workspaces-luks-cutover.yml:179,:381` -> `web-1`; `workspaces-luks-verify.yml:212` -> `web-1`; `jump-dial-probe.yml:102` -> `web-1,web-2,git-data`).
  - Update `bridge-run-bodies.test.sh` (10 bash-mode rows + new assertions + `FLOOR`), `git-data-wipe-access.test.sh` (`:3188-3194` `env:` dict + `:3240-3245` `scw_gen`), and `git-data-cutover-access.test.sh` (`:1558-1567`, `:1618-1620`, `:4308-4310`, `SC7` `:1595-1598` pin count `3 -> 2`).
- **1.5 `.github/actions/cf-tunnel-ssh-bridge/teardown.sh`, `jump-holder-gate.sh`, and Plan/JSON Shredding:**
  - Prepend `::warning::` to `nat_rule_left=` (`:66`), `forward_dropped_during_run` (`:119`), and `keyfile_path_invalid` (`:151`).
  - Add optional `${BRIDGE_SCRUB_FILES:-}` handling in `teardown.sh`: split under `set -f` / `set +f` (preventing glob expansion prior to `safe_path`), check `if ! safe_path "$sf" || [[ -L "$sf" ]]; then echo "::warning::scrub_file_path_invalid (not shredded)"; else scrub "$sf"; fi`.
  - Forward `BRIDGE_SCRUB_FILES="${BRIDGE_SCRUB_FILES:-}"` on `git-data-cutover.yml:1568-1570`'s `env -i` teardown (keeping `W13-teardown-contract` green) and add `BRIDGE_SCRUB_FILES` to `test-no-tofu-ssh.sh:305` Guard 7 `NEED` and `teardown.test.sh:163-166` Row `S2`; update `teardown.test.sh` `D1`/`V7`/`L1` and add `BRIDGE_SCRUB_FILES` valid/glob/symlink/empty rows + bump `FLOOR`.
  - Add `env: BRIDGE_SCRUB_FILES:` with full absolute paths (`${{ github.workspace }}/apps/web-platform/infra/...` and `${{ runner.temp }}/...`) on the `Tear down cloudflared SSH bridge` steps of `apply-web-platform-infra.yml` (`:1352`, `:6820`, keeping total size `< 490,000` B) and `apply-deploy-pipeline-fix.yml` (`:728`), and upgrade `rm -f` at `apply-deploy-pipeline-fix.yml:941,:1285,:2559` to `shred -u ... 2>/dev/null || rm -f ...`.
  - In `tests/scripts/lib/jump-holder-gate.sh`, upgrade `$js` cleanup (`:210,:215,:221`) to `shred -u -- "$js" 2>/dev/null || rm -f -- "$js"` and tighten header lines `:55-57`.

### Phase 2: Parity & Pin Tests

- **2.1 `apps/web-platform/infra/web-hosts-generic.test.sh`:** derive `GEN_WEB1_IP` from `write-ssh-config.sh --print-web-targets` `web-1` row (fail-loud via `harness` if empty) and compare `WEB_HOST_PRIVATE_IP` workflow copies against `$GEN_WEB1_IP` (`:309-318`).
- **2.2 `scripts/lib/jump-holder.test.sh`:** add 5 wire assertions pinning `(bastion|web-[0-9]+)` across `scripts/lib/jump-holder.sh:40`, `apps/web-platform/infra/variables.tf:251`, `.github/actions/cf-tunnel-ssh-bridge/action.yml:271`, `apps/web-platform/infra/scripts/jump-dial-probe.sh:207`, and `scripts/followthroughs/ssh-pq-kex-13771.sh:635,:644`; verify file readability at `:64`; bump `MIN_CASES` (`27 -> 32`).
- **2.3 C2 Address Pin (`jump-holder-role.tftest.hcl` + `test-jump-holder-gate.sh` A3):**
  - Add `run "c2_ci_ssh_key_address_pin"` (`command = plan`, `target = [tls_private_key.ci_ssh, doppler_secret.deploy_ssh_private_key]`) in `apps/web-platform/infra/tests/jump-holder-role.tftest.hcl` asserting `tls_private_key.ci_ssh.algorithm == "ED25519"` and `doppler_secret.deploy_ssh_private_key.name == "DEPLOY_SSH_PRIVATE_KEY" && doppler_secret.deploy_ssh_private_key.project == "soleur" && doppler_secret.deploy_ssh_private_key.config == "prd_terraform"`.
  - Extend Anchor A3 in `tests/scripts/test-jump-holder-gate.sh:1313-1318` to pin `JUMP_GATE_CI_KEY_ADDR`, `JUMP_GATE_CI_SECRET_ADDR`, and `JUMP_GATE_CI_AUTHKEYS_ADDR` against `ci-ssh-key.tf` and assert zero `resource "tls_private_key" "ci_ssh"` declarations under `apps/web-platform/infra/modules/`.

### Phase 3: C2 Sweep Residuals (`tests/scripts/test-jump-holder-gate.sh`)

Close all six R3 gaps cleanly in `$SWEEP` (`:87-785`) and add RED + must-PASS regression rows:

- **G1 (redirection before `apply`):** Keep `TF` (`:119-120`) strict (fail-closed everywhere); interleave `-options` and redirection tokens (`\d*(?:>>?|<>|<<<?|<&|>&|&>>?)` attached or spaced target) in `APPLYISH` (`:213`) and `deq_applies` (`:458`).
- **G2 (`\<newline>` inside a word):** In `logical_lines` (`:274-276`), compute `s = line.rstrip()`, check odd trailing backslash count `(len(s) - len(s.rstrip("\\"))) % 2 == 1`, set `buf = s[:-1]`, and join as `line = buf + raw`.
- **G3 (cross-step Ruling 4 uncertainty, CTO Ruling T3):** In the job loop (`:727-759`), carry monotonic `job_unc = False` across steps `0..si` via `step_persists_uncertain(lines, senv)`:
  - `CDPATH` or `BASH_ENV` in `senv` or in quote-stripped run text (`re.sub(r"""["'\\]""", "", line)`), catching `CDP""ATH` and `$GITHUB_ENV` lines writing either;
  - shlex-dequoted commands at code positions: `ln` (`-s` or `--sy*` prefix or unparseable), `cp` (`-s`/`-r`/`-R`/`-a` or `--sy*`/`--rec*`/`--arc*` prefix or unparseable), any `mv`, `rsync`, or `tar`;
  - `git` walked past global options (`-C`, `-c`, `--git-dir`, `--work-tree`, `--namespace`, `--config-env`, `--super-prefix`; reject `-c` containing `alias.` or unparseable args): allow ONLY read-only subcommands (`{"diff", "fetch", "merge-base", "rev-parse", "status", "log", "show", "ls-files", "ls-tree", "cat-file", "describe", "rev-list"}`), marking any other or computed subcommand uncertain;
  - `rm` (stop option parsing at `--`; fail closed on unparseable args or 0 target args): require every target arg to match `r"(?:/tmp|\$RUNNER_TEMP|\$\{RUNNER_TEMP\})/[A-Za-z0-9._/-]+"` with `".."` not in `arg.split("/")`, `"//"` not in `arg`, and not ending in `"/"`.
- **G4 (`eval` nested quoting without spaces):** In `deq_applies` (`:449-467`), when `w == "eval"` at `j` (with `depth < 2`), pass `" ".join(ws[j+1:])` through `flat_commands(...)`, split each sub-command with `shlex.split` (fallback `APPLYISH` on quote-stripped text on `ValueError`), recurse with `depth + 1`, and `break` out of the outer loop to prevent double-counting.
- **G5 (computed subcommand behind wrapper):** Drop `at_command(ws, j)` when `tfw` is true (`:459`) — verified 0 false positives across all 115 workflows.
- **G6 (`terraform${IFS}apply`):** Treat any single non-whitespace word matching `re.match(r"^(?:terraform|tofu)(?:[$*?\[{]|_S_)", b)` as an unreadable apply (`n += 1`) — verified 0 false positives across all 115 workflows.
- Update R3 header comment (`:205-211`) to mark G1–G6 closed and state the remaining static-scanner boundary. Add RED + must-PASS rows for G1–G6 and update `MIN_CASES` / `MIN_RED`.

### Phase 4: Review D7 Six Guard 2 Gaps (`test-no-tofu-ssh.sh` + `test-no-tofu-ssh-mutation.sh`)

- **4.1 Six Guard 2 fixes in `tests/scripts/test-no-tofu-ssh.sh`:**
  1. **`-L` local forwards (`P_LPORTFWD`):** `(^|[[:space:]\"'(])-""L[[:space:]]*[^[:space:]\"']+:[\"']?(10\\.0\\.1\\.[0-9]{1,3}|127\\.0\\.0\\.1|localhost|web-[0-9]+|git-data|bastion|\\$\\{?[A-Za-z_][A-Za-z0-9_]*\\}?)[\"']?:(22|ssh)([^A-Za-z0-9_-]|$)` — required colon before host eliminates schemeless `curl -L localhost:22` false positives; bump `action.yml` `5 -> 6` and keep `server.tf` at `1` in `DIAL_ALLOWLIST`.
  2. **`-o Port=` and space-form `-o` overrides (`P_OVR`):** `-""o[[:space:]]*[\"']?(strict""hostkeychecking[=[:space:]]+(no|accept-new|off|false)|port[=[:space:]]+[0-9]+|(user""knownhostsfile|global""knownhostsfile|host""keyalgorithms|known""hostscommand)[=[:space:]]+)` (case-insensitive).
  3. **`-W"${X}":22` and `-W host:ssh` (`P_WVAR` / `P_WSSH`):** widen `P_WVAR` to `-""W[[:space:]]*[\"']?\\$\\{?[A-Za-z_][A-Za-z0-9_]*\\}?[\"']?:(22|ssh)([^A-Za-z0-9_-]|$)` and add `P_WSSH` `-""W[[:space:]]*[\"']?[A-Za-z0-9._-]+[\"']?:ssh([^A-Za-z0-9_-]|$)` (preserving exact `DIAL_ALLOWLIST` counts `git-data-cutover.sh|1|` and `jump-dial-probe.sh|2|`).
  4. **`--hostname=ssh.` (`P_CFSSH`):** widen `[[:space:]]+` to `[=[:space:]]+`.
  5. **Terraform `connection {}` `bastion_host` (`P_TF_BASTION`):** scan `*.tf` and `*.tftest.hcl` for `(^|[^A-Za-z0-9_])bastion_""host[[:space:]]*=` (0 allowed hits, word-bounded so `bastion_host_ssh` never matches).
  6. **Independent explicit test allowlists (`G2_DIAL_TESTS`, `G2_OVR_TESTS`):** construct `BASE_PATHSPEC=(-- . ':(exclude)knowledge-base/**' ':(exclude)*.md')` + `DIAL_EXEMPT`; derive `DIAL_PATHSPEC` (excluding `G2_DIAL_TESTS`) and `OVR_PATHSPEC` (excluding `OVERRIDE_EXEMPT` + `G2_OVR_TESTS`) **independently** so dial-only test files remain scanned by the override arm. Verify every entry in `G2_DIAL_TESTS` and `G2_OVR_TESTS` exists on disk AND produces `>=1` hit on its own arm (stale zero-hit entry is RED). Account for `test-no-tofu-ssh.sh` / `test-no-tofu-ssh-mutation.sh` self-matches cleanly and raise `NO_TOFU_DIAL_MIN_FILES` from `4000` to `6500` (measured universe: 7,290 files).
  7. **Guard 7 `NEED` (`:305`):** add `BRIDGE_SCRUB_FILES` so `env -i` teardown steps cannot drop it.
- **4.2 Mutation harness updates (`tests/scripts/test-no-tofu-ssh-mutation.sh`):**
  - Rewrite `A-pass`, `row 10`, `H-b` (`:245-263`) to `ssh_config` directive syntax (CTO Ruling T4).
  - Add RED mutation rows `G2-D7-1` (`-L 127.0.0.1:2232:10.0.1.11:22`), `G2-D7-2a` (`-o Port=2222`), `G2-D7-2b` (`-o "UserKnownHostsFile /tmp/kh"`), `G2-D7-3a` (`-W"${HOST}":22`), `G2-D7-3b` (`-W web-2:ssh`), `G2-D7-4` (`--hostname=ssh.example.test`), `G2-D7-5` (`bastion_host = "10.0.1.70"` in a `.tf` file), `G2-D7-6` (raw dial in un-allowlisted `scripts/zz-helper.test.sh`), `G2-D7-6b` (zero-hit stale entry in `G2_DIAL_TESTS`), plus must-PASS controls (`curl -L https://example.test`, `curl -L localhost:22`, `bastion_host_ssh` in `.tf`).

### Phase 5: Docs, Runbook, Evidence, and Post-Step-3 Tracking Issue

- **5.1 `knowledge-base/engineering/operations/runbooks/bastion-host.md`:**
  - Probe fences (`:533-538`, `:570-576`): capture `SINCE="$(date -u +%Y-%m-%dT%H:%M:%SZ)"` and `HEAD_SHA="$(gh api repos/{owner}/{repo}/commits/main --jq .sha)"` before `gh workflow run`, then filter `gh run list --workflow jump-dial-probe.yml --event workflow_dispatch --created ">=${SINCE}" --commit "$HEAD_SHA" -L1 --json databaseId,url`.
  - "Reverting J-a" (`:622`): make executable as written with branch `revert-ja-13684`, merged squash SHA `5071817a3464a23c320ff9c2fb589772dba082e4`, `git push -u origin revert-ja-13684`, and `gh pr create --title "revert(infra): revert J-a jump-holder (#13684)" --body "Ref #12867"`.
  - "Capturing the bastion pin, and a birth" (`:444-460`): document where the fingerprint is published on normal/replaced bastions (`Record the bastion pin` run summary / `::notice title=bastion-pin::` + tracking issue) and on a fresh birth (where the precondition fails before `Record the bastion pin`, so the agent reads it from Terraform state via the `doppler run -p soleur -c prd_terraform --only-secrets AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY --` wrapper, refreshing outputs first if needed, posts it on the birth tracking issue, and notes plainly that on a fresh birth this checks state self-consistency rather than an independent CI-published value).
- **5.2 `knowledge-base/project/specs/archive/20261209-175649-feat-one-shot-12867-jump-a/ja-evidence-r4.md`:**
  - Append `## Closing reading (2026-12-12)` summarizing completion of all 18 previously-`PENDING` rows in J-a (#13684, `5071817a3464a23c320ff9c2fb589772dba082e4`), the fix-round-4 switch to saved-plan gating + `ci_key_rotation_bound`, and live `FILES=115 SITES=24` (24/24 `gated`).
- **5.3 Post-step-3 follow-up issue (CTO Ruling T6):**
  - File ONE GitHub issue (`Ref #12867`, `--add-blocked-by 12867`, `--milestone "Post-MVP / Later"`) tracking the three CTO-deferred post-step-3 design items (`derive generator target table`, `tunnel-config-read.sh exit 2`, `duplicate git-data pin check`) with re-evaluation trigger "after `#12867` step 3 closes".

## Alternative Approaches Considered

| Alternative | Why Rejected |
|---|---|
| Split `WEB_HOST_SSH` and `GIT_DATA_SSH` into two separate `ssh_config` files in `git-data-cutover.yml` | Rejected by CTO Ruling T1 — breaks J-a R8 single-config invariant and adds teardown/test churn without creating a real trust boundary. |
| Emit `cause=` on every `SOLEUR_JUMP_DIAL` line including healthy `ok` lines | Rejected by CTO Ruling T2 — pollutes healthy logs with expected keyless `Permission denied` stderr and churns PASS-line assertions across parsers. |
| Flag every `$GITHUB_ENV`, `git`, or `rm` in earlier steps + add runtime backend-key checks to 7 other-root workflows | Rejected by CTO Ruling T3 — empirical audit proved 12/12 real `OTHER_ROOTS` applies write `AWS_*` to `$GITHUB_ENV` and 3/9 run `rm -f /tmp/...`; runtime checks drag 7 unrelated workflows into a pre-J-b2 P3 sweep. |
| Add a failed-apply fingerprint-print step to `bastion-host-create.yml` | Rejected by CTO Ruling T5 — bastion is already born, item is docs-scoped, and touching `bastion-host-create.yml` churns 2,100-line workflow pin tests and triggers workflow-change live-dispatch obligations. |
| Glob `$RUNNER_TEMP/jhg-show.*` inside `teardown.sh` | Cut during deepen-plan — `jump-holder-gate.sh` already cleans up `$js` on every return path (upgraded to `shred -u`), and adding `RUNNER_TEMP` to `teardown.sh` unnecessarily widens `W13-teardown-contract` and `teardown.test.sh` Row `S2`. |
| Leave the 3 post-step-3 design items untracked when `#13764` closes | Rejected by CTO Ruling T6 — violates deferral tracking discipline; one consolidated issue blocked by `#12867` preserves visibility. |

## User-Brand Impact

- **If this lands broken, the user experiences:** No direct end-user artifact — all modified surfaces are internal CI SSH bridge actions, static CI guard tests, follow-through scripts, and operator runbooks. A broken bridge or apply workflow would delay internal infrastructure deployments rather than expose customer workflows.
- **If this leaks, the user's data / workflow / money is exposed via:** No customer data path is touched; CI runner secret hygiene is tightened (shredding saved Terraform plans and plan/state JSONs carrying `TF_VAR_ci_ssh_private_key`, restricting bash-mode SSH hosts per caller).
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Pure internal CI/infra hardening, static security guards, and operational runbook updates with zero customer-facing UI, API, auth, or tenant data exposure.
- `threshold: none, reason: All edited paths under .github/, apps/web-platform/infra/scripts/, scripts/, tests/, and knowledge-base/ are CI-only infrastructure tooling, static guards, and internal operator runbooks with zero customer-facing surface.`

## Observability

```yaml
liveness_signal:
  what: "CI jump-dial-probe.yml SOLEUR_JUMP_DIAL lines, cf-tunnel-ssh-bridge jump_up / teardown ::warning:: annotations, and test-no-tofu-ssh / test-jump-holder-gate CI gates"
  cadence: "per-PR (CI guards) and per-workflow-dispatch / per-merge push-apply (bridge & probe)"
  alert_target: "GitHub Actions check status and workflow run annotations (layer 6: ::error:: / ::warning:: annotations and workflow run log)"
  configured_in: ".github/workflows/jump-dial-probe.yml, .github/actions/cf-tunnel-ssh-bridge/action.yml, .github/actions/cf-tunnel-ssh-bridge/teardown.sh"

error_reporting:
  destination: "GitHub Actions workflow annotations and step summaries (layer 6: ::error:: / ::warning:: annotation / workflow run log)"
  fail_loud: "jump-dial-probe.sh emits SOLEUR_JUMP_DIAL ... verdict=FAIL with capped sanitized cause= on failed hops and exits 1; action.yml emits named ::error:: annotations (write_ssh_config_failed, web_targets_unreadable, allowed_hosts_missing, allowed_hosts_terraform_mode, jump_hostkey_mismatch with runbook pointer); teardown.sh emits ::warning:: on forward_dropped_during_run, nat_rule_left=, keyfile_path_invalid, scrub_file_path_invalid"

failure_modes:
  - mode: "jump-dial-probe.sh target dial failure or SIGPIPE on ssh -G"
    detection: "SOLEUR_JUMP_DIAL target line carries hostkey!=ok and cause=<sanitized stderr> and verdict=FAIL (exit 1)"
    alert_route: "layer 6: ::error:: annotation / workflow run log in jump-dial-probe.yml"
  - mode: "cf-tunnel-ssh-bridge hostkey mismatch or generator read failure"
    detection: "action.yml fails closed with ::error::jump_hostkey_mismatch (pointing at bastion-host.md) or ::error::write_ssh_config_failed / ::error::web_targets_unreadable"
    alert_route: "layer 6: ::error:: annotation / workflow run log in caller workflow"
  - mode: "teardown.sh encounters dropped forward, leftover NAT rule, or invalid keyfile/scrub path"
    detection: "teardown.sh emits ::warning::forward_dropped_during_run, ::warning::nat_rule_left=<rule>, ::warning::keyfile_path_invalid, or ::warning::scrub_file_path_invalid"
    alert_route: "layer 6: ::warning:: annotation / workflow run log in caller workflow"
  - mode: "C2 apply sweep bypass or raw SSH dial / TOFU regression"
    detection: "tests/scripts/test-jump-holder-gate.sh or tests/scripts/test-no-tofu-ssh.sh exits 1 on PR CI"
    alert_route: "layer 6: required CI check failure in GitHub Actions PR checks"

logs:
  where: "GitHub Actions workflow run logs and GITHUB_STEP_SUMMARY (no host-side log changes)"
  retention: "GitHub Actions default 90 days"

discoverability_test:
  command: "bash -c 'grep -qF \"cause=\" apps/web-platform/infra/scripts/jump-dial-probe.sh && grep -qF \"::warning::\" .github/actions/cf-tunnel-ssh-bridge/teardown.sh && grep -qF \"bastion-host.md\" .github/actions/cf-tunnel-ssh-bridge/action.yml && printf \"ok\\n\"'"
  expected_output: "ok"
```

## Guard Contract

### Guard 1 — C2 Apply Sweep & Address Pin (`tests/scripts/test-jump-holder-gate.sh` + `apps/web-platform/infra/tests/jump-holder-role.tftest.hcl`)

**Property.** Every `terraform apply` of `apps/web-platform/infra` in `.github/workflows/*.yml` — including redirected, line-continued, `eval`-quoted, wrapper-computed, `${IFS}`-joined, and cross-step-uncertain forms — is preceded by blocking `ci_key_rotation_gate` and `ci_key_rotation_bound` on the same saved plan, and `tls_private_key.ci_ssh` (plus its key-set siblings) remains pinned at its root resource address.

**Assembly.** Structural chokepoints: (1) `$SWEEP` Python YAML + shlex/line scanner in `tests/scripts/test-jump-holder-gate.sh` enumerating every `.github/workflows/*.yml` file (enforced by `MIN_SITES=24` and `H1` neutered-gate replay over `MIN_RED`); (2) Anchor A3 in `tests/scripts/test-jump-holder-gate.sh` pinning all three `JUMP_GATE_CI_*_ADDR` constants to `apps/web-platform/infra/ci-ssh-key.tf` and rejecting module copies; (3) `run "c2_ci_ssh_key_address_pin"` in `apps/web-platform/infra/tests/jump-holder-role.tftest.hcl` evaluated by `terraform test`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Plant `terraform 2>/dev/null apply tfplan` or `terraform ap\` + newline + `ply tfplan` in a workflow targeting `apps/web-platform/infra` without C2 gate | RED |
| 2 | Run `$SWEEP` against an empty workflow directory (0 files / 0 sites, targeting dispatch floor `MIN_SITES=24`) or neuter `ci_key_rotation_gate` (H1 replay) | RED |
| 3 | Add a compliant `OTHER_ROOTS` apply in step 2 after an earlier step 1 runs `ln --sym`, `git pull`, or `CDP""ATH=...` (second-member / cross-step Ruling 4 mutation) | RED |
| 4 | Plant `eval terraform '"apply"'`, `nice terraform "${SUB:-apply}"`, or `terraform${IFS}apply` in a workflow | RED |
| 5 | Rename `tls_private_key.ci_ssh` or move it into `apps/web-platform/infra/modules/` | RED |

### Guard 2 — No Raw Dial & No-TOFU Guard 2 (`tests/scripts/test-no-tofu-ssh.sh` + `tests/scripts/test-no-tofu-ssh-mutation.sh`)

**Property.** Outside the generator (`write-ssh-config.sh`), `teardown.sh`, `jump-dial.sh`, exact-count `DIAL_ALLOWLIST`, and independent explicit zero-stale-hole test allowlists (`G2_DIAL_TESTS`, `G2_OVR_TESTS`), no file in the repository carries a raw SSH dial (`-L` with required colon to private/loopback/fleet/var `:22`/`:ssh`, `-W` including quoted-var and `:ssh`, `--hostname=ssh.`, `bastion_host =` in `.tf`/`.tftest.hcl`, proxy/alias/NAT/login forms) or a command-line `-o` override (including `-o Port=` and space-form `-o "UserKnownHostsFile ..."`).

**Assembly.** Structural chokepoint: `git ls-files --cached --others --exclude-standard` + `git grep` in `tests/scripts/test-no-tofu-ssh.sh` built from shared `BASE_PATHSPEC` into independent `DIAL_PATHSPEC` (`G2_DIAL_TESTS`) and `OVR_PATHSPEC` (`OVERRIDE_EXEMPT` + `G2_OVR_TESTS`), every allowlist entry verified to exist on disk AND have `>=1` hit on its own arm, gated by `DIAL_MIN_FILES=6500` / `CENSUS_MIN_FILES` floors and verified end-to-end by `tests/scripts/test-no-tofu-ssh-mutation.sh` (including `H-a` stubbed-guard check).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Plant each of the six review D7 spellings (`-L 127.0.0.1:2232:10.0.1.11:22`, `-o Port=2222`, `-o "UserKnownHostsFile /tmp/kh"`, `-W"${HOST}":22`, `-W web-2:ssh`, `--hostname=ssh.example.test`, `.tf` `bastion_host = "10.0.1.70"`) in a new file | RED |
| 2 | Run Guard 2 over an empty git repository (0 files scanned, targeting `DIAL_MIN_FILES` dispatch floor) or neuter the guard (`H-a`) | RED |
| 3 | Keep all allowlisted test files compliant and plant a raw SSH dial in a second, un-allowlisted `scripts/zz-helper.test.sh` file, or add a zero-hit stale entry to `G2_DIAL_TESTS` | RED |

### Guard 3 — Bash-Mode Per-Caller `Host` Allow-List & Holder/IP Parity (`write-ssh-config.sh` + `action.yml` + `jump-holder.test.sh` + `web-hosts-generic.test.sh`)

**Property.** Every bash-mode caller of `cf-tunnel-ssh-bridge` receives an `ssh_config` and `.known_hosts` containing only `Host jump <holder> <H_IP>`, the targets explicitly listed in its `allowed-hosts` input, and fail-closed `Host *`; all five production holder-lexer copies share `(bastion|web-[0-9]+)`; and workflow `WEB_HOST_PRIVATE_IP` copies match the generator's `web-1` row.

**Assembly.** Structural chokepoints: `write-ssh-config.sh` (`--allowed-hosts` validation with `allowed_hosts_set=1` + `emit_config` + `pin` loop) invoked solely by `action.yml` (`Generate the jump ssh_config` step) and exercised by `write-ssh-config.test.sh`, `bridge-run-bodies.test.sh`, `git-data-wipe-access.test.sh`, and `git-data-cutover-access.test.sh`, paired with `scripts/lib/jump-holder.test.sh` and `apps/web-platform/infra/web-hosts-generic.test.sh` (`MIN_CASES`/`FLOOR` + `passes+fails==cases` accounting).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Invoke `write-ssh-config.sh --allowed-hosts web-1` and assert `ssh -G -F <cfg> web-2` falls through to `Host *` (no `ProxyJump`, no `web-2` line in `.known_hosts`) — mutating the filter to emit `web-2` turns `write-ssh-config.test.sh` and `git-data-cutover-access.test.sh` (`SC7`) red | RED |
| 2 | Truncate test execution below `FLOOR` / `MIN_CASES`, pass `--allowed-hosts ""`, or invoke `action.yml` bash mode with empty `ALLOWED_HOSTS_INPUT` (dispatch / missing-input check) | RED |
| 3 | Pass `--allowed-hosts web-1,bogus` (valid first member followed by invalid second member) or diverge any one of the five `(bastion|web-[0-9]+)` copies | RED |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #13764] `apps/web-platform/infra/scripts/jump-dial-probe.sh` (`ssh -G ... \| awk '...; exit'` under pipefail): read `ssh -G` into a variable first, so awk's early exit cannot SIGPIPE ssh." | Phase 1.1 (`jump-dial-probe.sh:167,:236,:239`, `jump-dial-probe.test.sh`) | mapped |
| 2 | "[issue #13764] `.github/actions/cf-tunnel-ssh-bridge/action.yml`: the bare `want=\"$(... \| awk ...)\"` and `targets=\"$(... \| sort \| paste)\"` assignments under the composite's `bash -e` should name their failure." | Phase 1.4 (`action.yml:217,:284`, `bridge-run-bodies.test.sh`) | mapped |
| 3 | "[issue #13764] C2 matches the resource address, not the key material, so renaming `tls_private_key.ci_ssh` or moving it into a module passes the gate. Pin the address in a test that fails on a rename." | Phase 2.3 (`jump-holder-role.tftest.hcl`, `test-jump-holder-gate.sh` A3) | mapped |
| 4 | "[issue #13764] The push-apply SSH stage's saved plan and plan JSON carry `TF_VAR_ci_ssh_private_key` in clear outside teardown's inventory. They live on an ephemeral runner, but they should be shredded with the bridge's files." | Phase 1.5 (`teardown.sh`, `jump-holder-gate.sh`, `apply-web-platform-infra.yml`, `apply-deploy-pipeline-fix.yml`, `git-data-cutover.yml`, `teardown.test.sh`, `git-data-wipe-access.test.sh`) | mapped |
| 5 | "[issue #13764] Bash mode: the host argument alone picks web-1, web-2 or git-data. `WEB_HOST_SSH` can now reach git-data. Consider a per-caller `Host` allow-list." | Phase 1.3–1.4 (`write-ssh-config.sh`, `action.yml`, 4 bash-mode workflows, `write-ssh-config.test.sh`, `bridge-run-bodies.test.sh`, `git-data-wipe-access.test.sh`, `git-data-cutover-access.test.sh`; CTO Ruling T1) | mapped |
| 6 | "[issue #13764] The probe drops the dial's sanitized cause (`JUMP_DIAL_STDERR`) from its `SOLEUR_JUMP_DIAL` lines." | Phase 1.1–1.2 (`jump-dial-probe.sh`, `jump-dial-probe.test.sh`, `ssh-pq-kex-13771.sh`, `ssh-pq-kex-13771.test.sh`; CTO Ruling T2) | mapped |
| 7 | "[issue #13764] `jump_hostkey_mismatch`'s annotation names no runnable next step. Point it at the runbook section." | Phase 1.4 (`action.yml:414`, `bridge-run-bodies.test.sh`) | mapped |
| 8 | "[issue #13764] The C4 `github -> tunnel` edge, the ADR-327 addendum and the ledger say the bridge \"NATs the holder's public IP to the jump listener\". ... The C4 text \"every web-2 resource is reached through the -L forward\" also needs a re-read against J-b." | — | descoped — justification: Assigned to J-b2 by CTO triage (2026-12-10, #13764 Comment 4) and explicitly excluded by brief |
| 9 | "[issue #13764] The runbook's probe fence: `gh run list -L1` right after `gh workflow run` can return the wrong run. Filter by `--created`/head SHA." | Phase 5.1 (`bastion-host.md:533-538,:570-576`) | mapped |
| 10 | "[issue #13764] \"Reverting J-a\": make the steps executable as written (branch name, `gh pr create` line)." | Phase 5.1 (`bastion-host.md:622`) | mapped |
| 11 | "[issue #13764] On a fresh birth, nothing gives the agent the published fingerprint. Name where it is published." | Phase 5.1 (`bastion-host.md:444-460`; CTO Ruling T5) | mapped |
| 12 | "[issue #13764] `ja-evidence-r4.md` still reads \"PENDING (next round)\" for 18 rows. Append a dated closing reading." | Phase 5.2 (`ja-evidence-r4.md`) | mapped |
| 13 | "[issue #13764] `tests/scripts/lib/jump-holder-gate.sh` header: \"Every ABORT names the verdict\", but unreadable-plan has none." | Phase 1.5 (`jump-holder-gate.sh:55-57`) | mapped |
| 14 | "[issue #13764] Design (advisory; for J-b/J-c): `server-ip` mode flag; derive generator target table; gate code under `tests/scripts/lib/`; `tunnel-config-read.sh` `exit 2`; duplicate git-data pin check." | Phase 5.3 (follow-up issue for 3 post-step-3 items per CTO Ruling T6) | descoped — justification: CTO triage (2026-12-10, #13764 Comment 4) assigned `server-ip` to CI SSH key target PR, dropped moving gate code out of `tests/scripts/lib/`, and deferred the 3 design items until after step 3 (tracked in one new blocked-by-`#12867` issue per T6) |
| 15 | "[issue #13764 Comment 1] `web-hosts-generic.test.sh` `WEB_HOST_PRIVATE_IP` parity row vs generator web-1 row; holder lexer `(bastion\|web-[0-9]+)` coverage in `jump-holder.test.sh`; `teardown.sh` `::warning::` lines for `forward_dropped_during_run`/`nat_rule_left=`/`keyfile_path_invalid`." | Phase 1.5 (`teardown.sh`, `teardown.test.sh`), Phase 2.1 (`web-hosts-generic.test.sh`), Phase 2.2 (`jump-holder.test.sh`) | mapped |
| 16 | "[issue #13764 Comment 3] C2 sweep residuals in `tests/scripts/test-jump-holder-gate.sh` (P2 redirection before apply, backslash-newline inside word, cross-step Ruling 4 uncertainty; P3 eval nested quoting, computed subcommand behind wrapper, `terraform\${IFS}apply`)." | Phase 3 (`test-jump-holder-gate.sh`; CTO Ruling T3) | mapped |
| 17 | "[issue #13764 Comment 6 / Review D7] Six pre-existing gaps in `tests/scripts/test-no-tofu-ssh.sh` guard 2 + one mutation row each in `tests/scripts/test-no-tofu-ssh-mutation.sh` (`-L`, `-o Port=` / space-form `UserKnownHostsFile`, `-W\"\${X}\":22` / `-W host:ssh`, `--hostname=ssh.`, Terraform `bastion_host`, explicit test allowlist)." | Phase 4 (`test-no-tofu-ssh.sh`, `test-no-tofu-ssh-mutation.sh`; CTO Ruling T4) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/infra/scripts/jump-dial-probe.sh` & `.test.sh` | asks 1, 6 | asked |
| `scripts/followthroughs/ssh-pq-kex-13771.sh` & `.test.sh` | — | inferred — justification: Required dependency of ask 6 (CTO Ruling T2); `ssh-pq-kex-13771.sh:639` strictly end-anchors `SOLEUR_JUMP_DIAL` at `kex=...\Z` and rejects any `cause=` line as `malformed_marker_line` without this update |
| `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh` & `.test.sh` | ask 5 | asked |
| `.github/actions/cf-tunnel-ssh-bridge/action.yml` & `bridge-run-bodies.test.sh` | asks 2, 5, 7 | asked |
| `.github/actions/cf-tunnel-ssh-bridge/teardown.sh` & `teardown.test.sh` | asks 4, 15 | asked |
| `apps/web-platform/infra/git-data-wipe-access.test.sh` & `git-data-cutover-access.test.sh` | — | inferred — justification: Required test-compatibility updates for asks 4 and 5; `git-data-wipe-access.test.sh:3188-3194` pins exact `Generate the jump ssh_config` `env:` dict equality and `:981-1004` enforces `W13-teardown-contract`, while `git-data-cutover-access.test.sh:1558-1620` invokes the extracted generator step under `env -i` and pins `SC7` known_hosts count (`3 -> 2`) |
| `.github/workflows/{git-data-cutover,workspaces-luks-cutover,workspaces-luks-verify,jump-dial-probe}.yml` | asks 4, 5 | asked |
| `.github/workflows/{apply-web-platform-infra,apply-deploy-pipeline-fix}.yml` | ask 4 | asked |
| `apps/web-platform/infra/web-hosts-generic.test.sh` | ask 15 | asked |
| `apps/web-platform/infra/tests/jump-holder-role.tftest.hcl` | ask 3 | asked |
| `scripts/lib/jump-holder.test.sh` | ask 15 | asked |
| `tests/scripts/lib/jump-holder-gate.sh` | asks 4, 13 | asked |
| `tests/scripts/test-jump-holder-gate.sh` | asks 3, 16 | asked |
| `tests/scripts/test-no-tofu-ssh.sh` & `test-no-tofu-ssh-mutation.sh` | ask 17 | asked |
| `knowledge-base/engineering/operations/runbooks/bastion-host.md` | asks 9, 10, 11 | asked |
| `knowledge-base/project/specs/archive/20261209-175649-feat-one-shot-12867-jump-a/ja-evidence-r4.md` | ask 12 | asked |
| Phase 5.3 follow-up issue for 3 post-step-3 deferred items | ask 14 | inferred — justification: Required by CTO Ruling T6 and `plan/SKILL.md` §6 Deferral tracking check so closing `#13764` does not orphan the 3 post-step-3 design items |

### Split Assessment

- Subsystems touched: 5 — `.github`, `apps/web-platform`, `scripts`, `tests`, `knowledge-base`
- Planned files: 27 | Estimated changed lines: ~750
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — although 5 subsystem roots and 27 files exceed the advisory thresholds (`>= 4` roots, `> 25` files, due to the 2 sibling test suites `git-data-wipe-access.test.sh` and `git-data-cutover-access.test.sh` coupled directly to `action.yml`/`teardown.sh`), CTO triage on `#13764` (2026-12-10 Comments 4, 5, and 6) explicitly ruled that all remaining pre-J-b2 sweep items + D7 Guard 2 gaps ship together in one consolidated sweep PR off `main` before J-b2's flip, and splitting the 2 coupled test suites away from the `action.yml`/`teardown.sh` edits would break CI.

## Acceptance Criteria

### Functional Requirements

- [ ] `apps/web-platform/infra/scripts/jump-dial-probe.sh`: both `ssh -G` calls (`rehearse()` and holder arm) capture output into a variable before `awk`, the holder-arm banner read preserves valid banners across SIGPIPE, and failed (`hostkey != ok && hostkey != skipped`) `SOLEUR_JUMP_DIAL` lines append `cause=<sanitized JUMP_DIAL_STDERR, <=160 chars>` when non-empty/non-blank while PASS/skipped lines remain byte-identical.
- [ ] `scripts/followthroughs/ssh-pq-kex-13771.sh`: `target_re` accepts optional non-capturing valid `cause=` on `SOLEUR_JUMP_DIAL` lines (preserving 5-tuple `mt.groups()`) and rejects malformed/overlong `cause=`; `ssh-pq-kex-13771.test.sh` passes.
- [ ] `.github/actions/cf-tunnel-ssh-bridge/action.yml`: bare `want=` and `targets=` assignments emit named `::error::` annotations on failure; `jump_hostkey_mismatch` points to `knowledge-base/engineering/operations/runbooks/bastion-host.md` (§"The jump holder" / §"The jump-dial probe"); bash mode requires `allowed-hosts` (`allowed_hosts_missing`), Terraform mode refuses non-empty `allowed-hosts` (`allowed_hosts_terraform_mode`), and `--allowed-hosts` is forwarded to `write-ssh-config.sh`.
- [ ] `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh`: `--allowed-hosts <csv>` tracks `allowed_hosts_set=1`, filters non-holder `Host` blocks and `.known_hosts` pins, fails closed on empty/duplicate/unknown/mismatched targets and `--rehearsal-via` conflict, and all 6 bash-mode workflow jobs pass their exact minimal unquoted target lists (`workspaces-luks-*`: `web-1`; `git-data-cutover`: `web-1,git-data`; `jump-dial-probe`: `web-1,web-2,git-data`).
- [ ] `.github/actions/cf-tunnel-ssh-bridge/teardown.sh`, `tests/scripts/lib/jump-holder-gate.sh`, `apply-web-platform-infra.yml`, `apply-deploy-pipeline-fix.yml`, and `git-data-cutover.yml`: push-apply saved plans and plan/state JSONs are shredded via absolute-path `BRIDGE_SCRUB_FILES` (split under `set -f`/`set +f` with explicit `! -L` warning) and `shred -u`; `teardown.sh` emits `::warning::` for `forward_dropped_during_run`, `nat_rule_left=`, `keyfile_path_invalid`, and `scrub_file_path_invalid`; `apply-web-platform-infra.yml` stays strictly `< 490,000` bytes; `terraform-target-parity.test.ts`, `git-data-wipe-access.test.sh`, and `git-data-cutover-access.test.sh` pass.
- [ ] C2 address pin: `jump-holder-role.tftest.hcl` (`c2_ci_ssh_key_address_pin`) fails if `tls_private_key.ci_ssh` or `doppler_secret.deploy_ssh_private_key` is renamed or moved into a module; `test-jump-holder-gate.sh` A3 pins all three `JUMP_GATE_CI_*_ADDR` constants and asserts zero module copies.
- [ ] Parity & coverage: `web-hosts-generic.test.sh` pins `WEB_HOST_PRIVATE_IP` to the generator's `web-1` row (with `IP_CEIL=292` and `KEY_CEIL=430` green); `scripts/lib/jump-holder.test.sh` pins all five production `(bastion|web-[0-9]+)` copies.
- [ ] C2 sweep residuals (`tests/scripts/test-jump-holder-gate.sh`): all six R3 gaps (G1–G6) are closed and verified RED on synthetic bypass fixtures while the real tree stays green (`FILES=115 SITES=24`, 0 violations).
- [ ] Review D7 Guard 2 (`tests/scripts/test-no-tofu-ssh.sh` + `tests/scripts/test-no-tofu-ssh-mutation.sh`): all six gaps are closed (including independent `DIAL_PATHSPEC`/`OVR_PATHSPEC` with explicit `G2_DIAL_TESTS`/`G2_OVR_TESTS` replacing all five blanket test globs, `NO_TOFU_DIAL_MIN_FILES=6500`, `action.yml|6|`, `server.tf|1|`), with one dedicated RED mutation row per gap plus must-PASS controls.
- [ ] Docs/text: `bastion-host.md` probe fences filter by `--created`/`--commit`, "Reverting J-a" is executable as written with `5071817a3464a23c320ff9c2fb589772dba082e4`, fresh-birth fingerprint publication is documented, `ja-evidence-r4.md` carries a dated closing reading, and `tests/scripts/lib/jump-holder-gate.sh` header text accurately distinguishes verdict vs pre-verdict/binding ABORTs.
- [ ] One consolidated follow-up GitHub issue (`Ref #12867`, `--add-blocked-by 12867`, `--milestone "Post-MVP / Later"`) tracks the three post-step-3 deferred design items; PR body uses `Closes #13764` (never `Closes #12867`).

### Non-Functional Requirements

- [ ] `apply-web-platform-infra.yml` stays under the 490,000-byte gate (`plugins/soleur/test/workflow-file-size.test.ts`).
- [ ] `apps/web-platform/infra/web-hosts-generic.test.sh` literal ratchets (`IP_CEIL=292`, `KEY_CEIL=430`) stay green with zero unapproved ceiling bumps.
- [ ] All modified shell scripts pass `shellcheck` with zero new warnings.

### Quality Gates

- [ ] Every touched and coupled test suite passes locally with updated anti-vacuity floors (`MIN_CASES`/`FLOOR`/`MIN_RED`): `jump-dial-probe.test.sh`, `ssh-pq-kex-13771.test.sh`, `write-ssh-config.test.sh`, `bridge-run-bodies.test.sh`, `teardown.test.sh`, `git-data-wipe-access.test.sh`, `git-data-cutover-access.test.sh`, `jump-holder.test.sh`, `web-hosts-generic.test.sh`, `test-jump-holder-gate.sh`, `test-no-tofu-ssh.sh`, `test-no-tofu-ssh-mutation.sh`, `test-vector-redeliver-wiring.sh`, `terraform-target-parity.test.ts`, `workflow-file-size.test.ts`, and `terraform -chdir=apps/web-platform/infra test -filter=tests/jump-holder-role.tftest.hcl`.
- [ ] Markdown lint passes on `bastion-host.md` and `ja-evidence-r4.md`.

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO (`soleur:engineering:cto`) issued binding technical rulings T1–T6 on 2026-12-12 covering bash-mode `allowed-hosts` single-config design (preserving J-a R8), failed-only `cause=` on `SOLEUR_JUMP_DIAL` with `ssh-pq-kex-13771.sh` parser sync, cross-step Ruling 4 job-level `job_unc` scope with zero false positives on real `OTHER_ROOTS` jobs, explicit zero-stale-hole Guard 2 test allowlists + `ssh_config` PASS-row rewrite, runbook-only fresh-birth fingerprint publication, and consolidated post-step-3 follow-up issue tracking.

No other domains (Product, Marketing, Operations, Legal, Sales, Finance, Support) are relevant — zero UI surfaces, zero vendor/spend/legal changes.

## Test Scenarios

- **Unit (`jump-dial-probe.test.sh`):** Given an `ssh` stub whose `-G` output exceeds 64 KB under `set -uo pipefail`, when `jump-dial-probe.sh` runs both holder and `via-web-2` rehearsal arms, then every target IP resolves without SIGPIPE; when a target fails with non-blank `JUMP_DIAL_STDERR`, the emitted `SOLEUR_JUMP_DIAL` line ends with `cause=<sanitized <=160 chars>`; when a target passes (`hostkey=ok`, including `M4` `banner=absent`), is `skipped`, or has blank stderr, no `cause=` field is emitted.
- **Unit (`ssh-pq-kex-13771.test.sh`):** Given a `SOLEUR_JUMP_DIAL` log with `hostkey=unreachable kex=unknown cause=ssh connect timed out`, when `ssh-pq-kex-13771.sh` grades it, then it classifies as `non_pass_or_count_mismatch` (not `malformed_marker_line`); given `cause=` exceeding 160 chars or containing `;`, it rejects as `malformed_marker_line`.
- **Unit (`write-ssh-config.test.sh`, `bridge-run-bodies.test.sh`, `git-data-wipe-access.test.sh`, `git-data-cutover-access.test.sh`):** Given `--allowed-hosts web-1` with `holder=web-1` and `holder=bastion`, when `write-ssh-config.sh` writes the config, then `web-2` and `git-data` are absent from both `ssh_config` and `.known_hosts` while `Host jump` and `web-1` resolve cleanly; given empty `""`, unknown/duplicate target, `git-data` mismatch, or `--rehearsal-via` conflict, generation fails closed; given bash mode without `allowed-hosts` or Terraform mode with `allowed-hosts`, `action.yml` fails closed; given failing `write-ssh-config.sh`, named `::error::` lines print; given `hostkey_mismatch`, `action.yml` prints `bastion-host.md`.
- **Unit (`teardown.test.sh`):** Given `forward_dropped_during_run`, failed `iptables -D`, and invalid `CI_SSH_KEYFILE`, when `teardown.sh` runs, then each emits a `::warning::` line; given `BRIDGE_SCRUB_FILES` with a regular file, a symlink, and a glob (`"/tmp/*"`), the regular file is shredded while the symlink and glob each emit `::warning::scrub_file_path_invalid` without touching anything.
- **Unit (`jump-holder.test.sh` & `web-hosts-generic.test.sh`):** Given the committed tree, all five production `(bastion|web-[0-9]+)` copies match identically, and all `WEB_HOST_PRIVATE_IP` workflow copies equal `write-ssh-config.sh --print-web-targets` `web-1` row.
- **Integration (`jump-holder-role.tftest.hcl`):** Given mocked providers in `apps/web-platform/infra`, `terraform test -filter=tests/jump-holder-role.tftest.hcl` passes `c2_ci_ssh_key_address_pin` on `tls_private_key.ci_ssh` and `doppler_secret.deploy_ssh_private_key`.
- **Integration (`test-jump-holder-gate.sh`):** Given synthetic workflows for each of G1–G6 (redirection before `apply`, `ap\<newline>ply`, step-1 `ln --sym`/`git pull`/`CDP""ATH`/`rm /etc/x` before step-2 other-root apply, `eval terraform '"apply"'`, `nice terraform "${SUB:-apply}"`, `terraform${IFS}apply`), the sweep flags every one RED, while the real `.github/workflows/` tree passes with `FILES=115 SITES=24` and 0 violations; Anchor A3 verifies all three `JUMP_GATE_CI_*_ADDR` constants and zero module copies.
- **Integration (`test-no-tofu-ssh.sh` & `test-no-tofu-ssh-mutation.sh`):** Given the unmutated repo, `test-no-tofu-ssh.sh` passes; given each of the six D7 mutations (`G2-D7-1`..`G2-D7-6` + stale allowlist entry `G2-D7-6b`), the guard exits non-zero naming the planted file/entry; given `curl -L https://example.test`, `curl -L localhost:22`, `bastion_host_ssh` controls, and `ssh_config`-form Guard 1 PASS controls, the guard passes.

## Dependencies & Risks

- **Push-apply trigger on merge (`apply-web-platform-infra.yml:21,34`):** Because this PR edits files under `apps/web-platform/infra/**` and `.github/workflows/apply-web-platform-infra.yml`, merging to `main` will automatically trigger the per-merge `apply-web-platform-infra.yml` push-apply workflow. No Terraform resources change (`plan` will be a no-op on infra resources, exercising the updated `cf-tunnel-ssh-bridge` and `teardown.sh` live on the SSH stage). Verify the push-apply run finishes green after merge (`wg-after-a-pr-merges-to-main-verify-all`).
- **`apply-web-platform-infra.yml` byte budget:** Currently 487,804 / 490,000 bytes (2,196 B headroom). Keep edits to two compact `env: BRIDGE_SCRUB_FILES:` blocks (~300 B total) and verify `bun test plugins/soleur/test/workflow-file-size.test.ts`.
- **Literal ratchets in `web-hosts-generic.test.sh`:** `IP_CEIL=292` (measured `289`) and `KEY_CEIL=430` (measured `419`). Use unquoted `web-1` in workflow YAML (`allowed-hosts: web-1`) and unquoted/single-quoted `web-1` or `web-3`/`10.0.1.12` in new test fixtures so neither ratchet increments.
- **Anti-vacuity floors & coupled suites:** Every touched shell test suite enforces exact or minimum `MIN_CASES`/`FLOOR`/`MIN_RED` counts (`jump-dial-probe.test.sh:530`, `ssh-pq-kex-13771.test.sh:780`, `bridge-run-bodies.test.sh:883`, `teardown.test.sh:356`, `write-ssh-config.test.sh:956`, `jump-holder.test.sh:219`, `web-hosts-generic.test.sh:437`, `test-jump-holder-gate.sh:1759,:1793`, `test-no-tofu-ssh.sh:181-182`), plus exact-dict / `W13-teardown-contract` pins in `git-data-wipe-access.test.sh` and `git-data-cutover-access.test.sh`. Run every coupled suite before committing.

## References

- Issue: `#13764` (Closes `#13764`; Ref `#12867`, never Closes `#12867`)
- Prior PRs: J-a `#13684` (`5071817a3464a23c320ff9c2fb589772dba082e4`), J-b1 `#13763` (`ee465b718d`), C-a `#13894`
- Decisions: `knowledge-base/project/specs/feat-one-shot-13764-ja-p3-sweep/decision-challenges.md`
- Architecture: `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`, `ADR-237-ssh-host-keys-are-pinned.md`
