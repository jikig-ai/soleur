# Tasks — J-a Review P3 Follow-Up Sweep (#13764)

Derived from finalized, deepened plan: `knowledge-base/project/plans/2026-12-12-chore-ja-p3-sweep-jump-gates-bridge-runbook-plan.md`
Branch: `feat-one-shot-13764-ja-p3-sweep` | Issue: `#13764` (`Closes #13764`, never `Closes #12867`; `Ref #12867`)

## Phase 1: Bridge, Probe, Teardown, and Follow-Through Hardening

- [x] **1.1** Fix SIGPIPE hazards and surface capped `cause=` in `apps/web-platform/infra/scripts/jump-dial-probe.sh`:
  - [x] **1.1.1** Capture `ssh -G` output into a local variable before `awk` in both `rehearse()` (`:167`) and holder arm (`:236`).
  - [x] **1.1.2** Initialize `first=""` before `:239` and replace `|| first=""` with `|| true` (matching `:170`).
  - [x] **1.1.3** Append `cause=${cause_val}` (sanitized `JUMP_DIAL_STDERR`, truncated to 160 chars, omitted when blank) ONLY on failed (`hostkey != ok && hostkey != skipped`) `SOLEUR_JUMP_DIAL` lines (`:226`, `:250`) and update header lines `:25-26` (CTO Ruling T2).
  - [x] **1.1.4** Update 8 exact failed-line assertions (`M1`, `M2`, `M5`, `M6`, `M7`, `E1`, `E2`, `E3`) and add >64 KB SIGPIPE (both arms) + `cause=` cap/absence tests in `apps/web-platform/infra/scripts/jump-dial-probe.test.sh`; bump `FLOOR`.
- [x] **1.2** Update `SOLEUR_JUMP_DIAL` parser in `scripts/followthroughs/ssh-pq-kex-13771.sh` & `.test.sh` (CTO Ruling T2):
  - [x] **1.2.1** Widen `target_re` (`:639`) with non-capturing `(?: cause=[A-Za-z0-9 .:@'()=/_+-]{1,160})?\Z` (preserving 5-tuple `mt.groups()` at `:672`).
  - [x] **1.2.2** Add regression rows in `scripts/followthroughs/ssh-pq-kex-13771.test.sh` (valid `cause=`, >160 chars, bad char `;`, unchanged PASS) and bump `MIN_CASES`.
- [x] **1.3** Implement `--allowed-hosts` in `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh` & `.test.sh` (CTO Ruling T1):
  - [x] **1.3.1** Add `--allowed-hosts <csv>` with explicit `allowed_hosts_set=0` boolean; refuse empty `""` (`allowed_hosts_empty`), duplicate flag, `--rehearsal-via` conflict (`allowed_hosts_rehearsal_conflict`), empty/duplicate/unknown/non-target tokens (`bastion`, `jump`), and `git-data` pin/allow-list mismatches.
  - [x] **1.3.2** Filter non-holder `Host` blocks (`:248-259`) and non-holder `.known_hosts` pins (`:274-283`) to `--allowed-hosts` when set, always keeping `Host jump <holder> <H_IP>` + holder pin + `Host *`.
  - [x] **1.3.3** Add unit + fail-closed refusal rows in `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.test.sh` (avoid double-quoted `"web-1"` literals) and bump `FLOOR`.
- [x] **1.4** Harden `.github/actions/cf-tunnel-ssh-bridge/action.yml`, update bash-mode callers, and update coupled bridge tests:
  - [x] **1.4.1** Add `allowed-hosts` input (`:109-143`); expose `SERVER_IP_INPUT` and `ALLOWED_HOSTS_INPUT` to `Generate the jump ssh_config` (`:352-378`); require non-empty `allowed-hosts` in bash mode (`::error::allowed_hosts_missing`), refuse non-empty `allowed-hosts` in Terraform mode (`::error::allowed_hosts_terraform_mode`), and pass `--allowed-hosts`.
  - [x] **1.4.2** Name failures on bare `want=` (`:217` -> `::error::write_ssh_config_failed`) and `targets=` (`:284` -> `::error::web_targets_unreadable`).
  - [x] **1.4.3** Point `jump_hostkey_mismatch` (`:414`) at `knowledge-base/engineering/operations/runbooks/bastion-host.md` ("The jump holder" / "The jump-dial probe").
  - [x] **1.4.4** Pass unquoted `allowed-hosts:` in all 6 bash-mode caller jobs: `git-data-cutover.yml` (`:527`, `:1251` -> `web-1,git-data`), `workspaces-luks-cutover.yml` (`:179`, `:381` -> `web-1`), `workspaces-luks-verify.yml` (`:212` -> `web-1`), `jump-dial-probe.yml` (`:102` -> `web-1,web-2,git-data`).
  - [x] **1.4.5** Update `.github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh` (10 bash-mode rows + new assertions + `FLOOR`), `apps/web-platform/infra/git-data-wipe-access.test.sh` (`:3188-3194` `env:` dict + `:3240-3245` `scw_gen`), and `apps/web-platform/infra/git-data-cutover-access.test.sh` (`:1558-1567`, `:1618-1620`, `:4308-4310`, `SC7` `:1595-1598` pin count `3 -> 2`).
- [x] **1.5** Harden `.github/actions/cf-tunnel-ssh-bridge/teardown.sh`, `tests/scripts/lib/jump-holder-gate.sh`, and push-apply plan/JSON shredding:
  - [x] **1.5.1** Prepend `::warning::` to `nat_rule_left=` (`:66`), `forward_dropped_during_run` (`:119`), and `keyfile_path_invalid` (`:151`) in `teardown.sh`.
  - [x] **1.5.2** Add optional `${BRIDGE_SCRUB_FILES:-}` handling in `teardown.sh` (split under `set -f`/`set +f`, explicit `! safe_path "$sf" || [[ -L "$sf" ]]` -> `::warning::scrub_file_path_invalid`, else `scrub "$sf"`), and document in `teardown.sh` & `action.yml` headers.
  - [x] **1.5.3** Forward `BRIDGE_SCRUB_FILES="${BRIDGE_SCRUB_FILES:-}"` in `.github/workflows/git-data-cutover.yml:1568-1570`'s `env -i` teardown (keeping `W13-teardown-contract` green).
  - [x] **1.5.4** Add `env: BRIDGE_SCRUB_FILES:` with full absolute `${{ github.workspace }}` / `${{ runner.temp }}` paths on teardown steps in `.github/workflows/apply-web-platform-infra.yml` (`:1352`, `:6820`; verify `< 490,000` bytes) and `.github/workflows/apply-deploy-pipeline-fix.yml` (`:728`), and upgrade `rm -f` at `apply-deploy-pipeline-fix.yml:941,:1285,:2559` to `shred -u ... 2>/dev/null || rm -f ...`.
  - [x] **1.5.5** Update `.github/actions/cf-tunnel-ssh-bridge/teardown.test.sh` (`S2`, `D1`, `V7`, `L1`, `BRIDGE_SCRUB_FILES` valid/glob/symlink/empty rows, `FLOOR`).
  - [x] **1.5.6** Upgrade `$js` cleanup in `tests/scripts/lib/jump-holder-gate.sh:210,:215,:221` to `shred -u -- "$js" 2>/dev/null || rm -f -- "$js"` and tighten header lines `:55-57`.

## Phase 2: Parity & C2 Address Pin Tests

- [x] **2.1** Update `apps/web-platform/infra/web-hosts-generic.test.sh:309-318` so `WEB_HOST_PRIVATE_IP` workflow copies are compared against `write-ssh-config.sh --print-web-targets`'s `web-1` row instead of `$JUMP_IP`.
- [x] **2.2** Add 5 wire assertions to `scripts/lib/jump-holder.test.sh` pinning `(bastion|web-[0-9]+)` across `scripts/lib/jump-holder.sh:40`, `apps/web-platform/infra/variables.tf:251`, `.github/actions/cf-tunnel-ssh-bridge/action.yml:271`, `apps/web-platform/infra/scripts/jump-dial-probe.sh:207`, and `scripts/followthroughs/ssh-pq-kex-13771.sh:635,:644`; bump `MIN_CASES` (`27 -> 32`).
- [x] **2.3** Pin C2 CI SSH key addresses:
  - [x] **2.3.1** Add `run "c2_ci_ssh_key_address_pin"` (`command = plan`, `target = [tls_private_key.ci_ssh, doppler_secret.deploy_ssh_private_key]`) to `apps/web-platform/infra/tests/jump-holder-role.tftest.hcl`.
  - [x] **2.3.2** Extend Anchor A3 in `tests/scripts/test-jump-holder-gate.sh:1313-1318` to pin all three `JUMP_GATE_CI_*_ADDR` constants against `ci-ssh-key.tf` and assert zero module copies under `apps/web-platform/infra/modules/`.

## Phase 3: C2 Sweep Residuals (`tests/scripts/test-jump-holder-gate.sh`)

- [x] **3.1** Close **G1** (redirection before `apply`): keep `TF` strict; interleave `-options` and redirections (attached or spaced target) in `APPLYISH` and `deq_applies`.
- [x] **3.2** Close **G2** (`\<newline>` inside a word): update `logical_lines` (`:274-276`) with `s = line.rstrip()`, odd-backslash test, `buf = s[:-1]`, `line = buf + raw`.
- [x] **3.3** Close **G3** (cross-step Ruling 4 uncertainty, CTO Ruling T3): add monotonic `job_unc` across steps `0..si` covering `CDPATH`/`BASH_ENV` (step `env:` + quote-stripped run text), shlex-dequoted `ln` (`-s`/`--sy*`), `cp` (`-s`/`-r`/`-R`/`-a`/`--sy*`/`--rec*`/`--arc*`), `mv`, `rsync`, `tar`, read-only `git` subcommand allowlist past global options (rejecting `-c alias.*` and computed subcommands), and strict `/tmp/` / `$RUNNER_TEMP/` `rm` scoping.
- [x] **3.4** Close **G4** (`eval` nested quoting without spaces): in `deq_applies`, pass `" ".join(ws[j+1:])` through `flat_commands(...)` then `shlex.split` per sub-command and `break` out of the outer loop.
- [x] **3.5** Close **G5** (computed subcommand behind wrapper): drop `at_command(ws, j)` when `tfw` is true (`:459`).
- [x] **3.6** Close **G6** (`terraform${IFS}apply`): match `not re.search(r"\s", w) and re.match(r"^(?:terraform|tofu)(?:[$*?\[{]|_S_)", b)` in `deq_applies`.
- [x] **3.7** Update R3 header note (`:205-211`), add RED + must-PASS regression rows for G1–G6, verify real tree (`FILES=115 SITES=24`, 0 violations), and bump `MIN_CASES` / `MIN_RED`.

## Phase 4: Review D7 Six Guard 2 Gaps (`test-no-tofu-ssh.sh` + `test-no-tofu-ssh-mutation.sh`)

- [x] **4.1** Update `tests/scripts/test-no-tofu-ssh.sh`:
  - [x] **4.1.1** Add `P_LPORTFWD` (with required `[^[:space:]"']+:` colon before target host and fleet/IP/var + `:22`/`:ssh`); bump `action.yml` `5 -> 6` and keep `server.tf` at `1` in `DIAL_ALLOWLIST`.
  - [x] **4.1.2** Extend `P_OVR` with `port[=[:space:]]+[0-9]+`, space-form `[=[:space:]]+` on all 4 host-key options, and `stricthostkeychecking[=[:space:]]+(no|accept-new|off|false)`.
  - [x] **4.1.3** Widen `P_WVAR` for quoted vars + `:ssh` and add `P_WSSH` (`-W "host":ssh` / `-W host:ssh`); widen `P_CFSSH` to `[=[:space:]]+`.
  - [x] **4.1.4** Add word-bounded `P_TF_BASTION` (`(^|[^A-Za-z0-9_])bastion_host[[:space:]]*=`) scanning `*.tf` and `*.tftest.hcl` (0 allowed hits).
  - [x] **4.1.5** Replace all five blanket test globs with independent `BASE_PATHSPEC` -> `DIAL_PATHSPEC` (`G2_DIAL_TESTS`) and `OVR_PATHSPEC` (`OVERRIDE_EXEMPT` + `G2_OVR_TESTS`) with disk-existence + `>=1` hit checks (CTO Ruling T4); raise `NO_TOFU_DIAL_MIN_FILES` to `6500`; add `BRIDGE_SCRUB_FILES` to Guard 7 `NEED`.
- [x] **4.2** Update `tests/scripts/test-no-tofu-ssh-mutation.sh`:
  - [x] **4.2.1** Rewrite `A-pass`, `row 10`, and `H-b` (`:245-263`) to `ssh_config` directive syntax (CTO Ruling T4).
  - [x] **4.2.2** Add RED mutation rows `G2-D7-1`, `G2-D7-2a`, `G2-D7-2b`, `G2-D7-3a`, `G2-D7-3b`, `G2-D7-4`, `G2-D7-5`, `G2-D7-6`, `G2-D7-6b` plus must-PASS controls (`curl -L https://example.test`, `curl -L localhost:22`, `bastion_host_ssh`).

## Phase 5: Docs, Runbook, Evidence, Follow-Up Issue, and Verification

- [x] **5.1** Update `knowledge-base/engineering/operations/runbooks/bastion-host.md`:
  - [x] **5.1.1** Filter both probe fences (`:533-538`, `:570-576`) by `--created ">=${SINCE}" --commit "$HEAD_SHA"`.
  - [x] **5.1.2** Make "Reverting J-a" (`:622`) executable as written with branch `revert-ja-13684`, squash SHA `5071817a3464a23c320ff9c2fb589772dba082e4`, `git push`, and `gh pr create`.
  - [x] **5.1.3** Document fresh-birth fingerprint publication (`:444-460`) per CTO Ruling T5.
- [x] **5.2** Append `## Closing reading (2026-12-12)` to `knowledge-base/project/specs/archive/20261209-175649-feat-one-shot-12867-jump-a/ja-evidence-r4.md`.
- [x] **5.3** File one consolidated follow-up GitHub issue (`Ref #12867`, `--add-blocked-by 12867`, `--milestone "Post-MVP / Later"`) for the three post-step-3 deferred design items per CTO Ruling T6.
- [x] **5.4** Run full verification battery (all 16 test suites + `terraform test` + `shellcheck` + `markdownlint` + `workflow-file-size.test.ts`).
