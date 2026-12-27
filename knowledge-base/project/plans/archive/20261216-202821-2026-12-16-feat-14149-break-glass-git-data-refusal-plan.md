---
title: "feat: Mechanical refusal for break-glass full apply touching git-data resources (#14149)"
type: feat
date: 2026-12-16
slug: feat-14149-break-glass-git-data-refusal
branch: feat-one-shot-14149-break-glass-git-data-refusal
issue: 14149
closes: [14149]
priority: p2
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# feat: Mechanical refusal for break-glass full apply touching git-data resources (#14149)

## Enhancement Summary

**Deepened on:** 2026-12-16
**Sections enhanced:** 7 (Research Insights, Architecture Decision, Guard Contract, Technical Approach, Acceptance Criteria, Domain Review, Test Scenarios)
**Research & review agents used:** CTO Technical Ruling (`cto.md`), Learnings & Parity Researcher (`research`), CPO Domain Reviewer (`cpo.md`), SpecFlow & Bash Edge-Case Analyzer (`spec-flow-analyzer.md`), Security & Realism Reviewer (§4.45 verify-the-negative + lint/census realism)

### Key Improvements

1. **Closed Terraform JSON `import {}` / `moved {}` / unaddressed-entry / deposed-instance gaps (SpecFlow P0 #1, #5, #11):** Extended `is_non_mutating` to require `.change.importing` null and `.previous_address` absent/equal to `.address`, extended the 5-resource matcher to check `.previous_address` and module-prefixed addresses, added an explicit non-empty string `.address` precondition, and added a deposed-instance fixture (`live no-op` + `deposed delete`).
2. **Closed env-injection and CLI-flag bypasses (SpecFlow P0 #2, #6; Security #1):** Replaced the draft hybrid flag list with a closed positive CLI allow-list (blocking `-input*`, `-json*`, `-refresh-only*`, `-detailed-exitcode*`, `-state*`, `-backup*`, `-generate-config-out*`, `-no-color=*`, `--`, empty `""`, unknown flags, and bare positionals) and added pre-flight refusal of `TF_CLI_ARGS*` (exit `2`) and `TF_LOG*` (exit `78`).
3. **Eliminated Bash strict-mode and signal-handling bugs (SpecFlow P0 #3, #4, P1 #7–#10; Security #1–#3):** Single-statement `pipe_rc=("${PIPESTATUS[@]}")` snapshot, portable `mktemp -d` with signal-re-raising/exiting cleanup traps (`EXIT`/`INT`/`TERM`/`HUP`), `</dev/null` on all `terraform` calls to protect piped confirmation, `terraform show -json` stderr redaction, symlink-safe `BASH_SOURCE[0]` resolution, `case "$-"` placed immediately after `set -uo pipefail` (0 preceding commands for `lint-shell-trace-credential-refusal.py` Rule A), and sourced-only `0644` mode for `break-glass-git-data-gate.sh`.
4. **Hardened incident-stress refusal messaging (CPO Condition C1):** `break_glass_git_data_gate` ABORT text explicitly forbids bypassing via raw `terraform apply` and accurately differentiates per-resource recovery routes (`git-data-host-replace` for the server, destructive `git-data-host-rotate` caveat requiring `served_repos=0` for the volume/passphrase, and per-merge apply / reviewed `removed {}` block for `hcloud_primary_ip.git_data_v4`).
5. **Verified zero parity/census regressions (§4.45):** Confirmed no conflict with `test-host-image-coherence-preflight.sh` (T15), `web-host-escrow-preflight-census.test.ts`, `terraform-target-parity.test.ts`, `test-infra-privileged-tier-census.sh` (`G1k`), `test-trio-baseline-census.sh`, `test-jump-holder-gate.sh`, `grep-q-pipe-guard.test.sh` (`PJ_TRIPLES`), `c4-count-parity.test.sh`, or `lint-infra-no-human-steps.py`, and pinned exact `ADR-341` `amended_by:` frontmatter + EOF amendment conventions.

### New Considerations Discovered

- `ADR-341` carries a 5-item `amended_by:` frontmatter list that every prior dated amendment updates alongside the appended `## Amendment YYYY-MM-DD` section.
- `scripts/test-all-corpus-weight-budget.test.sh` (M4) requires running `python3 scripts/regenerate-shard-manifest.py --incremental --write` whenever a new `run_suite` is added to `scripts/test-all.sh`; `scripts/test-affected-kb-consumers.test.sh` requires `knowledge-base/engineering/operations/runbooks/web-host-birth.md` in `AFFECTED_TESTS_SCRIPTS_BREAK_GLASS_GIT_DATA_REFUSAL_PATHS`.
- `hcloud_volume_attachment.git_data_luks` is outside CTO T2's 5-resource set; noted explicitly as a residual in the `ADR-341` amendment alongside direct raw-`terraform apply` / `doppler-read.sh tfapply` invocation.

## Overview

The web-platform Terraform root (`apps/web-platform/infra`) documents a local untargeted break-glass apply path in `.github/workflows/apply-web-platform-infra.yml` (the `PINNED-IMAGE CHAIN` block inside `apply`'s `host_creates` HALT), `.github/workflows/apply-deploy-pipeline-fix.yml` (the `ROUTING` block inside `host_creates` HALT), and `knowledge-base/engineering/operations/runbooks/web-host-birth.md` (§ 4). Because `hcloud_server.git_data` deliberately carries no `lifecycle.ignore_changes` on `user_data` (`apps/web-platform/infra/git-data.tf`), any pending edit to `cloud-init-git-data.yml` causes an untargeted full apply to plan a destroy-and-recreate of `hcloud_server.git_data` — running outside `apply_target=git-data-host-replace` without the keyward window, B-3 check, asset checksum check, or root-key arm (`scripts/lib/git-data-keyward-preconditions.sh` and `tests/scripts/lib/git-data-host-replace-gate.sh`).

PR #14129 (keyward slice B-2, CTO ruling D-9(i)) added prose abort clauses to both workflow HALT texts and opened #14149 for the mechanical refusal (D-9(ii)).

This plan delivers the mechanical refusal as:
1. A sourced, fail-closed plan-grading library (`tests/scripts/lib/break-glass-git-data-gate.sh`, mode `0644`, enrolled in `tests/scripts/lib/plan-gate-preamble.sh`) that refuses any non-`no-op`/non-`read` action — plus `import` (`.change.importing`) and `moved` (`.previous_address`) — on five protected git-data resources: `hcloud_server.git_data`, `hcloud_volume.git_data_luks`, `hcloud_primary_ip.git_data_v4`, `random_password.git_data_luks`, and `doppler_secret.git_data_luks_key` (CTO ruling T2, CPO Condition C1).
2. A zero-TOCTOU break-glass apply wrapper (`apps/web-platform/infra/scripts/break-glass-apply.sh`, executable) that enforces `xtrace` / `TF_LOG*` / `TF_CLI_ARGS*` refusals and a closed positive CLI flag allow-list, plans to a private `mktemp -d` file (`umask 077`, signal-safe cleanup), exports redacted plan JSON, enforces `break_glass_git_data_gate` **before** any confirmation prompt or mutation, short-circuits safely on validated zero-changes plans, requires exact `yes` confirmation on stdin, applies the exact graded plan file with `tf_redact_random_ids` output filtering, and carries zero bypass env vars or flags (CTO rulings T1, T3).
3. Updated break-glass texts in `.github/workflows/apply-web-platform-infra.yml`, `.github/workflows/apply-deploy-pipeline-fix.yml`, and `knowledge-base/engineering/operations/runbooks/web-host-birth.md` (§ 4) invoking `break-glass-apply.sh` instead of raw `terraform apply`, plus an additive amendment to `ADR-341` (frontmatter `amended_by:` + EOF `## Amendment 2026-12-16`) recording D-9(ii) and its residuals (CTO ruling T4).
4. A hermetic, mutation-tested suite (`tests/scripts/test-break-glass-git-data-refusal.sh`) registered in `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, and `scripts/suite-shard-legs.tsv`.

## Research Insights

### Premise Validation (Phase 0.6)

- **Issue #14149 (`gh issue view 14149`):** `state: OPEN`, labels `priority/p2-medium`, `domain/engineering`, `deferred-scope-out`. Premise holds.
- **Cited PR #14129 (`gh pr view 14129`):** `state: MERGED` (`feat-one-shot-keyward-b2-git-data-host-enroll-13890`). Both D-9(i) prose abort clauses exist on `main` at `.github/workflows/apply-web-platform-infra.yml` (anchor `PINNED-IMAGE CHAIN`, `abort if it replaces hcloud_server.git_data`) and `.github/workflows/apply-deploy-pipeline-fix.yml` (anchor `ROUTING — do NOT re-run`, `abort if it replaces hcloud_server.git_data`).
- **Collision pre-check (`collision-precheck.sh 14149`):** Returned PR #14275 (`WIP: feat-one-shot-14149-break-glass-git-data-refusal`, `isDraft: true`, `headRefName: feat-one-shot-14149-break-glass-git-data-refusal`) — this branch's own draft PR; zero foreign collisions.
- **Empirical Terraform probe (Terraform CLI against local scratch dir):**
  - `lifecycle.precondition { condition = var.allow }` evaluates on **no-op plans**, failing with `Error: Resource precondition failed` even when the resource has zero diff. Keying a precondition on `var.allow_git_data_replace = false` would break untargeted PR plans (`infra-validation.yml`), scheduled drift plans (`scheduled-terraform-drift.yml`), per-merge `-target=hcloud_primary_ip.git_data_v4` (`apply-web-platform-infra.yml::apply`, pinned by `GD7-1`), and legitimate break-glass applies where git-data is unchanged (forcing the caller to pass `allow_git_data_replace=true` on every break-glass apply and defeating the guard).
  - `lifecycle { prevent_destroy = !var.allow }` fails `terraform validate` (`Variables may not be used here`). Static `prevent_destroy = true` on `hcloud_server.git_data` breaks `apply_target=git-data-host-replace`; static `prevent_destroy = true` on `hcloud_volume.git_data_luks` breaks `apply_target=git-data-host-rotate`. `hcloud_primary_ip.git_data_v4` already carries `prevent_destroy = true` (`apps/web-platform/infra/git-data-primary-ip.tf`, anchor `resource "hcloud_primary_ip" "git_data_v4"`).
- **ADR corpus grep (`ADR-341`):** `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md` (anchor `Amended 2026-12-14 (review, D-8, D-9, D-10)`) explicitly records D-9(ii) as an open follow-up mechanical refusal; no ADR rejects the wrapper architecture.
- **Workflow size headroom:** `.github/workflows/apply-web-platform-infra.yml` is 457,310 bytes vs the 490,000-byte ceiling in `plugins/soleur/test/workflow-file-size.test.ts` (~32.7 KB headroom).

### Mechanism Minimality (Phase 0.6b)

**Property List:**
1. Any break-glass apply invoked via the repo's printed break-glass command mechanically refuses before prompting or applying when the plan mutates, imports, or moves `hcloud_server.git_data`, `hcloud_volume.git_data_luks`, `hcloud_primary_ip.git_data_v4`, `random_password.git_data_luks`, or `doppler_secret.git_data_luks_key`.
2. The exact plan bytes graded by the refusal gate are the bytes applied on confirmation (zero plan-to-apply TOCTOU).
3. Unchanged git-data resources (`["no-op"]` / `["read"]`), per-merge applies, PR plans, drift checks, `git-data-host-replace`, `git-data-host-rotate`, and `git-data-host-create` remain unaffected.
4. Unreadable, malformed, unclassifiable, unaddressed, or unknown-verb plan JSON fails closed (never passes silently).
5. All printed break-glass invocations (`apply-web-platform-infra.yml`, `apply-deploy-pipeline-fix.yml`, `web-host-birth.md` § 4) route through the guarded wrapper and remain parity-checked by CI.

**Cut List (mechanisms cut before design/work):**
- `lifecycle.precondition` keyed on `var.allow_git_data_replace` → falsified empirically (fires on no-ops; breaks PR/drift/per-merge/unchanged break-glass plans; cut under CTO ruling T1).
- Static `prevent_destroy = true` on `hcloud_server.git_data` / `hcloud_volume.git_data_luks` → breaks `git-data-host-replace` / `git-data-host-rotate`; `hcloud_primary_ip.git_data_v4` already carries `prevent_destroy = true` on `origin/main` (cut under CTO ruling T1).
- Routing `scripts/lib/doppler-read.sh tfapply` into `break-glass-apply.sh` → `doppler-read.sh tfapply` is a generic passthrough (`apply`, `import`, `state`, saved-plan recovery) pinned verbatim by `scripts/lib/doppler-read.test.sh`, `tests/scripts/test-infra-privileged-tier-census.sh` (`DTF_PASSTHROUGH`), and `tests/scripts/test-jump-holder-gate.sh` (cut under CTO ruling T1; residual disclosed in ADR-341 per T4).
- Separate new Doppler loader inside `break-glass-apply.sh` → `apps/web-platform/infra/scripts/break-glass-apply.sh` runs inside the caller's Doppler environment (parallel to `host-image-coherence-preflight.sh`), avoiding credential-census duplication (CTO ruling T1).

### Verify-the-Negative Summary (deepen-plan §4.45)

All 11 local negative claims verified `confirms` against worktree source files (1 external GitHub API claim `not-applicable`):
- `apps/web-platform/infra/git-data.tf` confirms `ignore_changes = [ssh_keys]` only (no `user_data`, no `prevent_destroy`); `git-data-luks.tf` confirms no `lifecycle` block on `hcloud_volume.git_data_luks`; `git-data-primary-ip.tf` confirms `prevent_destroy = true` on `hcloud_primary_ip.git_data_v4`.
- `tests/scripts/test-host-image-coherence-preflight.sh` (T15), `plugins/soleur/test/web-host-escrow-preflight-census.test.ts`, `plugins/soleur/test/terraform-target-parity.test.ts`, `tests/scripts/test-infra-privileged-tier-census.sh` (`G1k`), `tests/scripts/test-trio-baseline-census.sh`, and `tests/scripts/test-jump-holder-gate.sh` all confirmed zero conflict with editing the break-glass echo/prose lines and adding `break-glass-apply.sh` + `break-glass-git-data-gate.sh`.
- Zero `|\s*terraform\b` pipes exist in any referenced workflow/lib file, confirming stubbing ONLY `terraform` in `tests/scripts/test-break-glass-git-data-refusal.sh` produces `+0` `PJ_TRIPLES`.
- `python3 scripts/lint-infra-no-human-steps.py` confirmed exit `0` on `web-host-birth.md`, `ADR-341`, and this plan.

### Key Codebase References & Institutional Learnings

- **Fail-closed plan gate preamble (`tests/scripts/lib/plan-gate-preamble.sh` & `tests/scripts/test-plan-gate-preamble.sh`):** Every `tests/scripts/lib/*gate*.sh` file declaring `local plan_json` MUST invoke `plan_gate_assert_readable` at statement start (`^\s*plan_gate_assert_readable`), plus `plan_gate_assert_classifiable` and `plan_gate_assert_numeric`. Naming the gate `tests/scripts/lib/break-glass-git-data-gate.sh` (mode `0644`, no shebang, `# shellcheck shell=bash`) and declaring `local plan_json="${1:-}"` enrolls it automatically in `test-plan-gate-preamble.sh` and keeps it outside `lint-shell-trace-credential-refusal.py`'s `is_executed_unit` gate.
- **Negative action filter (`knowledge-base/project/learnings/2026-10-30-gate-allow-sets-bound-which-resources-not-what-they-say.md`):** Allow strictly `["no-op"]` and `["read"]` with no `.change.importing` and no `.previous_address` rename; refuse everything else (create, update, delete, forget, replace, import, moved, empty, or unknown verbs).
- **Dual resource matching (`tests/scripts/lib/git-data-host-replace-gate.sh`, `git_data_host_post_apply_assert`):** Match BOTH `(.type == $t and .name == $n)` OR `.address` / `.previous_address` exact, indexed (`$r + "["`), and module-prefixed (`"." + $r` / `"." + $r + "["`) forms so `count`/`for_each`/module refactors, `moved` renames, and minimal fixtures are all caught.
- **Random-ID output redaction (`tests/scripts/lib/tf-redact-random-ids.sh`):** Pipe `terraform plan`, `terraform show -json` stderr, and `terraform apply` output through `tf_redact_random_ids` preserving exit status via a single-statement `pipe_rc=("${PIPESTATUS[@]}")` snapshot.
- **Xtrace refusal (`scripts/lint-shell-trace-credential-refusal.py`, `scripts/lib/doppler-read.sh`, `knowledge-base/project/learnings/security-issues/parent-shell-xtrace-token-assignment-20261201.md`):** Place `case "$-" in *x*) ... exit 78 ;; esac` IMMEDIATELY after `set -uo pipefail` (0 commands before it per `PROLOGUE_MAX_CMDS = 0`), followed immediately by the `SHELLOPTS=*xtrace*` exit `78` check and `TF_LOG*` exit `78` / `TF_CLI_ARGS*` exit `2` checks.
- **Adjacent test invariants:**
  - `tests/scripts/test-host-image-coherence-preflight.sh` (T15) pins exact equality of the `host-image-coherence-preflight.sh` echo line in `apply-web-platform-infra.yml` and `web-host-birth.md` § 2 — DO NOT modify that line or § 2.
  - `.claude/hooks/grep-q-pipe-guard.test.sh` (`PJ_TRIPLES`, `PATTERN_V2`): Do NOT use `| grep -q` or `| grep -m` in any new script/test; in `tests/scripts/test-break-glass-git-data-refusal.sh`, stub ONLY `terraform` (never `jq`, `grep`, `awk`, `doppler`, `tf_redact_random_ids`) and prefix all test helper functions (`_bg_*`).
  - `scripts/lint-orphan-test-suites.sh`, `scripts/test-affected-kb-consumers.test.sh`, and `scripts/test-all-corpus-weight-budget.test.sh`: Register `tests/scripts/test-break-glass-git-data-refusal.sh` in `scripts/test-all.sh`, declare `AFFECTED_TESTS_SCRIPTS_BREAK_GLASS_GIT_DATA_REFUSAL_PATHS` in `scripts/lib/test-affected-paths.sh` (9 files, self-including `"scripts/lib/test-affected-paths.sh"`, `"tests/scripts/lib/tf-redact-random-ids.sh"`, and `"knowledge-base/engineering/operations/runbooks/web-host-birth.md"`), and run `python3 scripts/regenerate-shard-manifest.py --incremental --write` to update `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`.

## Open Code-Review Overlap

Checked open `code-review`-labeled GitHub issues (`gh issue list --label code-review --state open --limit 200`) against every planned file:

- `apply-web-platform-infra.yml`: **#13854** (pinning graded apply lines and workflow-level keys for host-creating jobs in other workflows) and **#7098** (`set -e` audit across 56 workflow `run:` bodies). **Acknowledge** — orthogonal concerns (CI job step bodies and cross-workflow host-creating pins, whereas this PR edits only the printed break-glass fallback line inside `host_creates` HALT). Both remain open.
- `apply-deploy-pipeline-fix.yml`: **#13542** (webhook dual-secret and Access pair holders). **Acknowledge** — unrelated concern; this PR edits only the `ROUTING` HALT line naming the break-glass wrapper. Remains open.
- All other planned files (`web-host-birth.md`, `ADR-341`, `break-glass-apply.sh`, `break-glass-git-data-gate.sh`, `test-break-glass-git-data-refusal.sh`, `test-all.sh`, `test-affected-paths.sh`): **None**.

## User-Brand Impact

- **Target user impact (worst case, silent or loud):** If this guard fails open silently (or is bypassed because the printed break-glass text still runs raw `terraform apply`), a break-glass full apply with a pending `cloud-init-git-data.yml` edit destroys and recreates `hcloud_server.git_data` without the keyward enrollment window, B-3 availability guard, or asset checksum checks — or mutates/destroys `hcloud_volume.git_data_luks`, `hcloud_primary_ip.git_data_v4`, or the LUKS passphrase (`random_password.git_data_luks` / `doppler_secret.git_data_luks_key`). Every connected user's bare git repositories either go offline (unpaired host / lost IPv4 pin / unmounted store) or become permanently unopenable (rotated passphrase against retained LUKS header).
- **If this lands broken, the user experiences:** Unexpected git push/pull outage across every user workspace on `app.soleur.ai`, or irreversible loss of access to all encrypted workspace repositories on the LUKS volume if a break-glass apply strands the LUKS header or replaces the host unpaired.
- **If this leaks, the user's source code / infra credentials are exposed via:** Unredacted `terraform show -json` plan artifacts left on disk with world-readable permissions, `TF_LOG*` debug dumps, or `random_id`/`.change.before` secret material echoed to terminal scrollback/logs (mitigated by `umask 077`, canonicalized private `mktemp -d` outside `REPO_ROOT` with signal cleanup traps, immediate deletion of plaintext `tfplan.json` and `show.err` before waiting on stdin confirmation, `xtrace` + `TF_LOG*` refusal exit 78, `tf_redact_random_ids` piping on plan/show-stderr/apply, and control-char-sanitized address/action/count-only gate output). **Explicit residuals (CTO T1-r, T2-r, T4):** (a) direct raw `terraform apply` / `scripts/lib/doppler-read.sh tfapply apply` bypassing `break-glass-apply.sh`; (b) standalone `-target`/`-replace` on SSH-key / host-address companion resources (`tls_private_key.git_*`, `doppler_secret.git_*_ssh_*`, `doppler_secret.git_data_ssh_host*`, while untargeted full-apply mutations of `tls_private_key.*` still force `hcloud_server.git_data` replacement and are refused); (c) intentionally excluded per-merge Better Stack heartbeat resources and write-only `doppler_secret.git_data_betterstack_logs_token`; (d) `SIGKILL` or hard crash during confirmation/apply can leave the `0700` `$PLAN_BIN` under `TMPDIR`.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** A single unguarded break-glass replace or LUKS passphrase/volume mutation hits the sole production git-data store holding every user's source repositories, which is an immediate brand-survival event rather than an aggregate pattern.
- **Review-time gate:** `soleur:engineering:review:user-impact-reviewer` will be invoked during review per `requires_cpo_signoff: true`.

## Observability

```yaml
liveness_signal:
  what: "CI parity and behavioral suite tests/scripts/test-break-glass-git-data-refusal.sh plus plan-gate-preamble drift gate tests/scripts/test-plan-gate-preamble.sh verifying break-glass refusal wiring, action predicates, TOCTOU protection, and printed-text parity"
  cadence: "per-PR and every push to main via required GitHub Actions test check (scripts/test-all.sh)"
  alert_target: "PR merge block (required check red) and main-health-monitor GitHub issue + Sentry alert on main failure"
  configured_in: "scripts/test-all.sh (run_suite tests/scripts/break-glass-git-data-refusal) and .github/workflows/ci.yml"

error_reporting:
  destination: "stderr diagnostic on refusal (local operator terminal, exit 1, 2, or 78) and CI required-check failure annotation on wiring drift"
  fail_loud: "break_glass_git_data_gate prints 'break_glass_git_data_gate: ABORT — ...' to stderr naming each offending resource address and planned action, forbidding raw terraform apply bypass, and routing each resource class to its sanctioned path (apply_target=git-data-host-replace for hcloud_server.git_data; never mutate volume/passphrase in break-glass; per-merge apply or reviewed removed{} for hcloud_primary_ip.git_data_v4), exiting non-zero before any confirmation prompt or terraform apply"

failure_modes:
  - mode: "Unparseable, missing, null-resource_changes, unaddressed, or unclassifiable plan JSON (e.g., empty actions [], missing .address, or scalar .change) reaches the gate"
    detection: "Layer: plan-gate preamble (tests/scripts/lib/plan-gate-preamble.sh plan_gate_assert_readable + plan_gate_assert_classifiable) plus explicit non-empty string .address check in break_glass_git_data_gate; verified continuously by tests/scripts/test-plan-gate-preamble.sh"
    alert_route: "Immediate non-zero ABORT on stderr before confirmation prompt; drift caught by CI required check"
  - mode: "Break-glass plan replaces/mutates/imports/moves hcloud_server.git_data or touches hcloud_volume.git_data_luks, hcloud_primary_ip.git_data_v4, random_password.git_data_luks, or doppler_secret.git_data_luks_key"
    detection: "Layer: jq negative-action + import/moved predicate in tests/scripts/lib/break-glass-git-data-gate.sh matching both (.type+.name) and exact/indexed/module .address/.previous_address"
    alert_route: "Immediate non-zero ABORT on stderr naming offending address(es) and action(s), forbidding raw terraform apply bypass, and naming sanctioned route (ADR-341); terraform apply never invoked"
  - mode: "Caller passes non-allowlisted CLI flags (-auto-approve, -out, -destroy, -chdir, -input*, -json, -refresh-only, -detailed-exitcode, -state*, -backup*, --, positional plan file), sets TF_CLI_ARGS* / TF_LOG*, or runs under bash -x / SHELLOPTS=xtrace"
    detection: "Layer: pre-flight env and strict positive CLI allow-list guard in apps/web-platform/infra/scripts/break-glass-apply.sh before terraform plan runs"
    alert_route: "Immediate exit 78 (xtrace or TF_LOG*) or exit 2 (refused flag/arg or TF_CLI_ARGS*) on stderr before terraform is invoked"
  - mode: "Workflow HALT text or web-host-birth.md §4 drifts back to raw terraform apply"
    detection: "Layer: static wiring parity assertions in tests/scripts/test-break-glass-git-data-refusal.sh reading apply-web-platform-infra.yml, apply-deploy-pipeline-fix.yml, and web-host-birth.md"
    alert_route: "CI required check failure (blocks merge to main)"

logs:
  where: "Local terminal stdout/stderr of break-glass-apply.sh (plan, show stderr, and apply output filtered through tf_redact_random_ids; gate emits addresses/actions/counts only; temp dir under mktemp -d deleted on EXIT/INT/TERM/HUP) and GitHub Actions CI logs for test-break-glass-git-data-refusal.sh"
  retention: "Local terminal scrollback (ephemeral; temp plan files deleted immediately on exit); GitHub Actions CI logs retained 90 days"

discoverability_test:
  command: "grep -q 'break-glass-apply.sh' .github/workflows/apply-web-platform-infra.yml && grep -q 'break-glass-apply.sh' .github/workflows/apply-deploy-pipeline-fix.yml && bash -n apps/web-platform/infra/scripts/break-glass-apply.sh && printf 'ok\n'"
  expected_output: "ok"
```

## Encryption Posture

This PR introduces **no new persistent data store and no new cross-component network connection** (no `.tf`, migration, `cloud-init`, or `docker-compose` edits). It adds a local Terraform plan-refusal wrapper protecting the existing LUKS-at-rest git-data volume (`hcloud_volume.git_data_luks`) and its passphrase pair (`random_password.git_data_luks`, `doppler_secret.git_data_luks_key`) against unguarded break-glass mutation. The existing ledger row in `scripts/encryption-posture-ledger.json` is preserved unchanged:

```yaml
at_rest:
  - store: "hcloud_volume.git_data_luks (existing store — no new store introduced; guarded against break-glass mutation)"
    mechanism: "luks"
    evidence: "apps/web-platform/infra/cloud-init-git-data.yml (`cryptsetup luksFormat --batch-mode --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file -` and `cryptsetup luksOpen --key-file - \"$DEV\" git-data`), keyed by random_password.git_data_luks + doppler_secret.git_data_luks_key (apps/web-platform/infra/git-data-luks.tf); registered in scripts/encryption-posture-ledger.json"
    defends_against: "a seized/RMA'd or snapshot-imaged git-data block volume: unreadable without the Doppler/keyward-held passphrase"
    does_not_defend: "a leaked credential, an app-layer read on the unlocked host, root on the running host, or joint seizure of the host root disk with the volume while the baked Doppler token or /tmp/.doppler fallback remains valid (accepted residual in scripts/encryption-posture-ledger.json and ADR-341)"
    disclosed_as: "docs/legal/privacy-policy.md:the passphrase is reachable through a credential held on the server that uses it, so the at-rest encryption does not by itself resist a compromise of that server"
    live_verification: "unavailable:no per-volume host posture probe on the git-data host yet (boot_complete reports luks_mounted=yes as a point-in-time boot claim); tracked #6897"
in_transit:
  - connection: "local break-glass-apply.sh -> Hetzner / Doppler / R2 APIs via existing Terraform CLI (no new connection introduced)"
    enforced_at: "apps/web-platform/infra/main.tf (existing HTTPS provider and S3/R2 backend endpoints)"
    tls: "HTTPS TLS 1.2+ (Go standard library / Terraform provider defaults)"
    cert_verification: "on"
    does_not_defend: "compromised local workstation, malicious local CA trust store, or raw terraform apply bypassing break-glass-apply.sh (disclosed in ADR-341 amendment)"
    disclosed_as: "not-publicly-claimed"
```

## Architecture Decision (ADR/C4)

### ADR

- **Amend `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md` (in-scope deliverable, CTO ruling T4):** Add `- "#14149 (2026-12-16) — break-glass full-apply mechanical refusal (D-9(ii)); see ## Amendment 2026-12-16"` to YAML frontmatter `amended_by:` and append `## Amendment 2026-12-16: break-glass full-apply mechanical refusal (D-9(ii), #14149)` at EOF (purely additive, preserving the existing 2026-12-14 entry intact). Record:
  1. The delivered mechanical refusal (`apps/web-platform/infra/scripts/break-glass-apply.sh` + `tests/scripts/lib/break-glass-git-data-gate.sh`, guarding `hcloud_server.git_data`, `hcloud_volume.git_data_luks`, `hcloud_primary_ip.git_data_v4`, `random_password.git_data_luks`, and `doppler_secret.git_data_luks_key`, wired into `apply-web-platform-infra.yml`, `apply-deploy-pipeline-fix.yml`, and `web-host-birth.md` § 4).
  2. Why HCL `lifecycle.precondition` and static `prevent_destroy` were rejected (empirical no-op evaluation failure; breaks `git-data-host-replace` / `git-data-host-rotate`).
  3. The explicit residuals: (a) invoking raw `terraform apply` or `scripts/lib/doppler-read.sh tfapply apply` directly instead of the printed wrapper command still relies on the prose abort clause and static `prevent_destroy = true` on `hcloud_primary_ip.git_data_v4`; (b) a standalone mutation touching only `hcloud_volume_attachment.git_data_luks` while all 5 guarded resources remain `no-op` is outside T2's 5-resource set.

### C4 views

- **No C4 impact.** Read all three model files in full (`knowledge-base/engineering/architecture/diagrams/{spec.c4,views.c4,model.c4}`) and ran `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS):
  - **External human actors checked:** `founder`, `emailSender`, `publicReader`, `supportUser`, `betaContact`, `contributor` — unchanged (`founder` already models local Terraform/break-glass operation).
  - **External systems/vendors checked:** `cloudflare`, `doppler`, `github`, `sentry`, `betterstack`, `ghcr`, `zotRegistry`, and all other `#external` elements — unchanged (no new vendor, endpoint, or credential tier).
  - **Containers / data stores checked:** `platform.infra.gitDataStore`, `platform.infra.hetzner`, `platform.infra.bastion`, `platform.infra.tunnel`, `platform.webapp.*`, `platform.plugin.*` — unchanged.
  - **Access relationships & embedded counts checked:** `founder -> doppler/github/cloudflare`, `github -> gitDataStore/hetzner/cloudflare/doppler`, `gitDataStore -> cloudflare/doppler`, plus all `c4-count-parity` cardinalities (skills 114, agents 70, Resend emitters 16, Sentry cron monitors 30, SSH provisioners 29) — zero counts or edges change.

### Sequencing

Immediate on merge — no deferred rollout or follow-up ADR issue.

## Guard Contract

### Guard 1 — Break-glass git-data plan refusal gate (`break_glass_git_data_gate`)

**Property.** No saved Terraform plan JSON passes `break_glass_git_data_gate` when any entry matching `hcloud_server.git_data`, `hcloud_volume.git_data_luks`, `hcloud_primary_ip.git_data_v4`, `random_password.git_data_luks`, or `doppler_secret.git_data_luks_key` (by `type+name` or exact/indexed/module `.address` or `.previous_address`) carries any `.change.actions` other than strictly `["no-op"]` or `["read"]`, carries a `.change.importing` block, carries a `.previous_address` rename, or when the plan JSON is unreadable/unclassifiable/unaddressed.

**Assembly.** Single structural chokepoint: `break_glass_git_data_gate` in `tests/scripts/lib/break-glass-git-data-gate.sh` (sourced-only, mode `0644`), which unconditionally delegates document/entry validation to `plan_gate_assert_readable` and `plan_gate_assert_classifiable` (`tests/scripts/lib/plan-gate-preamble.sh`, swept repo-wide by `tests/scripts/test-plan-gate-preamble.sh`), verifies non-empty string `.address` on every `resource_changes[]` entry, evaluates one closed-set jq negative-action + import/moved predicate over all `.resource_changes[]` entries across the 5 protected `(type, name)` pairs, validates numeric counter output via `plan_gate_assert_numeric`, and prints only addresses, action verbs, and counts to stderr on ABORT (never `.change.before` or `.change.after`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Replace the negative-action + import/moved predicate with a positive `{create,update,delete}` list, then pass a plan with `["forget"]` on `hcloud_volume.git_data_luks` or an `import` (`actions: ["no-op"]`, `importing: {"id":"1"}`) on `hcloud_primary_ip.git_data_v4` | RED |
| 2 | Remove or comment out the `plan_gate_assert_readable` / `plan_gate_assert_classifiable` call (dispatch-vacuity mutation), then pass `{"resource_changes": null}` or an entry with `"actions": []` | RED |
| 3 | Add a compliant `["no-op"]` `hcloud_server.git_data` entry FIRST followed by a mutating SECOND protected entry (e.g. `hcloud_primary_ip.git_data_v4` `["update"]`, a deposed `hcloud_server.git_data` `["delete"]`, or indexed `hcloud_volume.git_data_luks[0]` `["delete","create"]`) when the filter stops at the first matching resource | RED |
| 4 | Drop the `(.type == $t and .name == $n)` or `.previous_address` branch, then pass `module.git_data.hcloud_volume.git_data_luks` (`update`) or a `moved` block (`previous_address: "hcloud_server.git_data"`, `address: "hcloud_server.other"`, `actions: ["no-op"]`) | RED |
| 5 | Drop one of the 5 protected resources (e.g., `random_password.git_data_luks` or `hcloud_primary_ip.git_data_v4`) from the protected list, then pass a plan mutating only that resource | RED |

### Guard 2 — Break-glass apply wrapper & printed-text wiring (`break-glass-apply.sh`)

**Property.** Every break-glass apply invocation printed by `.github/workflows/apply-web-platform-infra.yml`, `.github/workflows/apply-deploy-pipeline-fix.yml`, and `knowledge-base/engineering/operations/runbooks/web-host-birth.md` (§ 4) routes through `apps/web-platform/infra/scripts/break-glass-apply.sh`, which enforces xtrace/`TF_LOG*`/`TF_CLI_ARGS*` refusals and a closed positive CLI allow-list, grades the saved plan before confirmation or apply, never prints raw secret values, and applies only the exact graded plan file after literal `yes` confirmation.

**Assembly.** Structural chokepoint: `apps/web-platform/infra/scripts/break-glass-apply.sh` is the single executable wrapper invoked by all three break-glass command/routing sites (`.github/workflows/apply-web-platform-infra.yml` `host_creates` HALT `PINNED-IMAGE CHAIN`, `.github/workflows/apply-deploy-pipeline-fix.yml` `host_creates` HALT `ROUTING`, and `knowledge-base/engineering/operations/runbooks/web-host-birth.md` § 4). Internally the wrapper enforces a linear fail-closed pipeline: `case "$-"` xtrace check -> `SHELLOPTS` / `TF_LOG*` / `TF_CLI_ARGS*` checks -> strict positive CLI flag allow-list -> symlink-resolved `INFRA_DIR` & lib source check -> private `mktemp -d` (`umask 077`, `chmod 700`, signal-exiting cleanup traps) -> `terraform plan -no-color -input=false -out="$PLAN_BIN" "$@" </dev/null` (redacted, single-snapshot `PIPESTATUS`) -> `terraform show -json` (stderr redacted) -> `break_glass_git_data_gate` -> `break_glass_plan_has_changes` zero-changes check -> stdin exact-`yes` confirmation -> `terraform apply -no-color -input=false "$PLAN_BIN" </dev/null` (redacted). Wiring parity is enforced by `tests/scripts/test-break-glass-git-data-refusal.sh` across all three call sites.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Reorder `break-glass-apply.sh` so stdin confirmation or `terraform apply` runs before `break_glass_git_data_gate` (order/window mutation), then run against a stubbed plan replacing `hcloud_server.git_data` | RED |
| 2 | Remove or weaken the `break_glass_git_data_gate` return-code check (e.g. append `\|\| true`, dispatch-vacuity mutation), then run against a stubbed plan mutating `hcloud_volume.git_data_luks` | RED |
| 3 | Add a second raw `terraform apply` command after a compliant `break-glass-apply.sh` line in `.github/workflows/apply-web-platform-infra.yml` or revert `.github/workflows/apply-deploy-pipeline-fix.yml` / `web-host-birth.md` § 4 to omit `break-glass-apply.sh` | RED |
| 4 | Allow `-auto-approve`, `-input=true`, `TF_CLI_ARGS_plan=-destroy`, or a bare positional plan file (`tfplan`) past validation, or omit `xtrace` / `TF_LOG` exit `78` | RED |

## Scope Check

<!-- lint-infra-ignore start: verbatim issue quotes for Scope Check table; prescribes no human infra step -->

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Design a refusal that sees the interactive apply the texts print, not only a saved plan." | FR-1 (`tests/scripts/lib/break-glass-git-data-gate.sh`), FR-2 (`apps/web-platform/infra/scripts/break-glass-apply.sh`), FR-3 (workflow & runbook text wiring) | mapped |
| 2 | "Options: a `terraform` wrapper the break-glass text invokes, or a `lifecycle.precondition` keyed on an explicit variable that only the dispatch path sets." | CTO ruling T1 (`decision-challenges.md`), FR-2 (`apps/web-platform/infra/scripts/break-glass-apply.sh`), FR-3 (`apply-web-platform-infra.yml`, `apply-deploy-pipeline-fix.yml`, `web-host-birth.md`) | mapped |
| 3 | "The refusal must cover a replace of `hcloud_server.git_data` and any change to `hcloud_volume.git_data_luks` or `hcloud_primary_ip.git_data_v4` outside `apply_target=git-data-host-replace`." | FR-1 (`break_glass_git_data_gate` strict non-mutating + import/moved predicate across the 3 named resources + 2 CTO-ruled LUKS passphrase resources), FR-4 (unit + behavioral + mutation suite) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `tests/scripts/lib/break-glass-git-data-gate.sh` | "Design a refusal that sees the interactive apply the texts print, not only a saved plan." / "The refusal must cover a replace of `hcloud_server.git_data` and any change to `hcloud_volume.git_data_luks` or `hcloud_primary_ip.git_data_v4` outside `apply_target=git-data-host-replace`." (asks 1, 3) | asked |
| Protecting `random_password.git_data_luks` and `doppler_secret.git_data_luks_key` inside `break_glass_git_data_gate` | — | inferred — justification: CTO ruling T2 (`decision-challenges.md`): mutating the LUKS passphrase pair during a break-glass apply strands `hcloud_volume.git_data_luks` with an unopenable header (already CTO High-if-mis-scoped in `git-data-host-replace-gate.sh`); zero false positives when untouched. |
| `apps/web-platform/infra/scripts/break-glass-apply.sh` | "Options: a `terraform` wrapper the break-glass text invokes" (asks 1, 2) | asked |
| `.github/workflows/apply-web-platform-infra.yml` (line 836 break-glass command) | "the break-glass route (printed in `apply-web-platform-infra.yml` and `apply-deploy-pipeline-fix.yml`)" / "a `terraform` wrapper the break-glass text invokes" (asks 1, 2) | asked |
| `.github/workflows/apply-deploy-pipeline-fix.yml` (line 413 break-glass text) | "the break-glass route (printed in `apply-web-platform-infra.yml` and `apply-deploy-pipeline-fix.yml`)" / "a `terraform` wrapper the break-glass text invokes" (asks 1, 2) | asked |
| `knowledge-base/engineering/operations/runbooks/web-host-birth.md` (§ 4 Apply with the pin) | — | inferred — justification: `web-host-birth.md` § 4 mirrors `apply-web-platform-infra.yml`'s break-glass command block; leaving it on raw `terraform apply` would keep a live unguarded break-glass copy-paste command in the runbook. |
| `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md` | — | inferred — justification: CTO ruling T4 & `wg-architecture-decision-is-a-plan-deliverable`: ADR-341's 2026-12-14 D-9 entry states the mechanical refusal is an open follow-up; amending it in this PR keeps the architecture record accurate and documents the raw-apply residual. |
| `tests/scripts/test-break-glass-git-data-refusal.sh`, `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv` | — | inferred — justification: TDD + CI registration contracts (`lint-orphan-test-suites.sh`, `test-affected-kb-consumers.test.sh`, `test-all-corpus-weight-budget.test.sh` M4) require every new `tests/scripts/test-*.sh` suite to be registered, edge-mapped, and shard-allocated or CI fails. |

<!-- lint-infra-ignore end -->

### Split Assessment

- Subsystems touched: 4 — `apps/web-platform`, `.github`, `tests`, `scripts` (plus `knowledge-base` docs/ADR)
- Planned files: 10 | Estimated changed lines: ~480
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — although 4 path prefixes are touched, all 10 files form one indivisible atomic unit (the gate library, its executable wrapper, the 3 call-site text edits that invoke the wrapper, the ADR-341 residual record, and the suite + mandatory CI registration manifests). Splitting would either ship dead uninvoked code or broken call sites / red orphan-test CI gates.

## Technical Approach & Implementation Phases

### Phase 1 — Fail-closed plan-grading library (`tests/scripts/lib/break-glass-git-data-gate.sh`)

- Create `tests/scripts/lib/break-glass-git-data-gate.sh` (sourced-only, mode `0644`, line 1 `# shellcheck shell=bash`, **no `#!` shebang** so `lint-shell-trace-credential-refusal.py` treats it as a sourced library matching all 16 sibling gates).
- Source `plan-gate-preamble.sh` idempotently (`if ! declare -F plan_gate_assert_readable >/dev/null 2>&1; then ...`).
- Expose `break_glass_git_data_gate()`:
  1. First parameter MUST be `local plan_json="${1:-}"` (`set -u` safe AND discovered by `tests/scripts/test-plan-gate-preamble.sh`).
  2. Call at statement start (redirected to stderr so all ABORT lines land consistently on stderr while keeping `^\s*plan_gate_assert_readable` anchored for `test-plan-gate-preamble.sh`):
     ```bash
     plan_gate_assert_readable     "break_glass_git_data_gate" "$plan_json" >&2 || return 1
     plan_gate_assert_classifiable "break_glass_git_data_gate" "$plan_json" >&2 || return 1
     ```
  3. Evaluate a single jq expression against `$plan_json` that FIRST asserts every `.resource_changes[]` entry carries a valid non-empty string `.address` and valid optional `.type`/`.name`/`.previous_address` strings (if false, emits `"status":"unaddressable"` and aborts fail-closed to stderr!). Then checks the 5 protected `(type, name)` pairs:
     - `("hcloud_server", "git_data")`
     - `("hcloud_volume", "git_data_luks")`
     - `("hcloud_primary_ip", "git_data_v4")`
     - `("random_password", "git_data_luks")`
     - `("doppler_secret", "git_data_luks_key")`
     Matching predicate per pair `($t, $n)` with `$r = $t + "." + $n` (covers root, indexed, module-prefixed, and `moved` `.previous_address`; intentionally does NOT filter `.mode == "data"` because real `data` sources carry `["read"]`/`["no-op"]` and pass `is_non_mutating`):
     ```jq
     def addr_matches($a; $r):
       ($a | type) == "string"
       and ($a == $r
            or ($a | startswith($r + "["))
            or ($a | endswith("." + $r))
            or ($a | contains("." + $r + "[")));
     def entry_matches($t; $n):
       ($t + "." + $n) as $r
       | ((.type == $t and .name == $n)
          or addr_matches(.address; $r)
          or addr_matches(.previous_address // ""; $r));
     def is_non_mutating:
       ((.change.actions == ["no-op"]) or (.change.actions == ["read"]))
       and ((.change.importing? // null) == null)
       and (((.previous_address? // "") == "") or (.previous_address == .address));
     ```
  4. Extract `violations` count and offending summary strings formatted ONLY from `.address`, `.previous_address`, `.change.actions`, and boolean `importing`/`moved`/`deposed` tags — **NEVER** `.change.before`, `.change.after`, or `.change.importing.id`.
  5. Validate `violations` via `plan_gate_assert_numeric "break_glass_git_data_gate" "violations=${violations}" >&2 || return 1`.
  6. If `violations -gt 0`: emit to **stderr** (satisfying CPO Condition C1):
     - `break_glass_git_data_gate: ABORT — refusing break-glass apply: <N> protected git-data resource(s) would be mutated/imported/moved: <offenders>.`
     - `Do NOT bypass this refusal by running raw terraform apply.`
     - Per-resource recovery routes:
       - `hcloud_server.git_data`: dispatch `apply_target=git-data-host-replace` in `.github/workflows/apply-web-platform-infra.yml` (enforces keyward window, B-3, asset checksums, and root-key arm; ADR-341).
       - `hcloud_volume.git_data_luks`, `random_password.git_data_luks`, `doppler_secret.git_data_luks_key`: never mutate in break-glass (the LUKS store holds every user's bare repos; `apply_target=git-data-host-rotate` is destructive and requires `served_repos=0`).
       - `hcloud_primary_ip.git_data_v4`: managed by the per-merge apply or a reviewed `removed {}` block only (`prevent_destroy = true`).
     - `return 1`.
  7. If `violations -eq 0`: print `break_glass_git_data_gate: PASS — 0 protected git-data resource changes (checked 5 protected resources: hcloud_server.git_data, hcloud_volume.git_data_luks, hcloud_primary_ip.git_data_v4, random_password.git_data_luks, doppler_secret.git_data_luks_key)` and `return 0`.
- Expose standalone-safe `break_glass_plan_has_changes "$plan_json"`:
  - Calls `plan_gate_assert_readable` and `plan_gate_assert_classifiable` redirected `>&2` (returning `2` on failure).
  - Runs a single `jq -r` producing exactly one token (`changes` | `none` | `malformed`):
    - Checks `.resource_changes` non-empty string `.address` invariant AND `.output_changes` shape (`(.output_changes == null) or ((.output_changes | type) == "object" and all(.output_changes[]; (type == "object") and (.actions | type) == "array" and (.actions | length) > 0 and all(.actions[]; type == "string")))`). If invalid -> prints `malformed`.
    - If any `.resource_changes[]` fails `is_non_mutating` OR any `.output_changes[]` has `.actions` other than `["no-op"]` or `["read"]` -> prints `changes`.
    - Otherwise -> prints `none`.
  - Dispatches via `case "$verdict" in changes) return 0;; none) return 1;; *) return 2;; esac` (never `jq -e`).

### Phase 2 — Zero-TOCTOU break-glass apply wrapper (`apps/web-platform/infra/scripts/break-glass-apply.sh`)

- Create executable `apps/web-platform/infra/scripts/break-glass-apply.sh` (`chmod +x`, `#!/usr/bin/env bash`, `set -uo pipefail`).
- **Step 1 — Xtrace & secret-leak env refusal (first executable statements):**
  1. **Immediately after `set -uo pipefail` (0 commands before it per `lint-shell-trace-credential-refusal.py` Rule A):**
     ```bash
     case "$-" in
       *x*) printf '[FATAL] break-glass-apply.sh: refusing to run under xtrace (exit 78)\n' >&2; exit 78 ;;
     esac
     ```
  2. Immediately after: refuse `SHELLOPTS=*xtrace*` (exit `78`), any non-empty `TF_LOG`, `TF_LOG_CORE`, `TF_LOG_PROVIDER`, `TF_LOG_PATH` (exit `78` — prevents unredacted Terraform HTTP/credential debug dumps), and any non-empty `TF_CLI_ARGS`, `TF_CLI_ARGS_plan`, `TF_CLI_ARGS_apply`, `TF_CLI_ARGS_show` (exit `2` — prevents env-injected `-auto-approve`/`-destroy`/`-out`/`-json`/`-input=true`).
- **Step 2 — Closed positive CLI argument allow-list (fail-closed, zero bypass):**
  - If `$# -eq 1` and `$1` is `-h` / `-help` / `--help`: print concise usage (noting relative `-var-file` paths resolve relative to `apps/web-platform/infra`) and `exit 0`.
  - Walk all `"$@"` in a closed `case` loop:
    - Allowed value-taking flags (single or double dash): `-var`, `-var-file`, `-target`, `-replace`, `-lock-timeout`, `-parallelism` (in `-flag VAL` form requiring `$# -ge 2` and non-empty `$2`, consuming `$2` verbatim so `-var foo=-bar` works; or `-flag=VAL` requiring non-empty `VAL`).
    - Allowed boolean flags (single or double dash): exact `-no-color`, `-compact-warnings`, `-concise`, `-lock=true`, `-lock=false`, `-refresh=true`, `-refresh=false`.
    - **Everything else** — including `-auto-approve*`, `-out*`, `-destroy*`, `-chdir*`, `-input*`, `-refresh-only*`, `-detailed-exitcode*`, `-json*`, `-state*`, `-state-out*`, `-backup*`, `-generate-config-out*`, `-no-color=*`, `--`, empty `""`, unknown flags, and any positional argument (e.g. `tfplan`) — prints a clear refusal naming the refused flag/token (never echoing any `-var` value) to stderr and exits `2` BEFORE invoking `terraform`.
- **Step 3 — Symlink-safe path resolution & dependency checks (all explicit under `set -uo pipefail`):**
  - Resolve `BASH_SOURCE[0]` through symlinks (`while [[ -L "$src" ]]; do ... done` + `cd -P`), derive `INFRA_DIR="$(cd -P "${SCRIPT_DIR}/.." && pwd)"` (non-overridable — no `INFRA_DIR` env injection) and `REPO_ROOT="$(cd -P "${INFRA_DIR}/../../.." && pwd)"`.
  - Verify `[[ -f "${INFRA_DIR}/git-data.tf" ]]` or exit `1`.
  - Verify `command -v terraform >/dev/null 2>&1` and `command -v jq >/dev/null 2>&1` or exit `1`.
  - Source `"${REPO_ROOT}/tests/scripts/lib/break-glass-git-data-gate.sh"` and `"${REPO_ROOT}/tests/scripts/lib/tf-redact-random-ids.sh"` with explicit `|| { ... >&2; exit 1; }`, and assert `declare -F break_glass_git_data_gate break_glass_plan_has_changes tf_redact_random_ids >/dev/null 2>&1 || { ... >&2; exit 1; }`.
- **Step 4 — Private temp dir & signal-exiting cleanup traps:**
  ```bash
  umask 077
  TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/soleur-break-glass-apply.XXXXXXXX")" || {
    echo "break-glass-apply.sh: ABORT — failed to create private temp directory." >&2
    exit 1
  }
  chmod 700 "$TMP_DIR" || { rm -rf -- "$TMP_DIR"; exit 1; }
  _bg_cleanup() {
    if [[ -n "${TMP_DIR:-}" && -d "${TMP_DIR}" ]]; then
      rm -rf -- "${TMP_DIR}"
    fi
  }
  trap '_bg_cleanup' EXIT
  trap '_bg_cleanup; exit 130' INT
  trap '_bg_cleanup; exit 143' TERM
  trap '_bg_cleanup; exit 129' HUP
  PLAN_BIN="${TMP_DIR}/tfplan"
  PLAN_JSON="${TMP_DIR}/tfplan.json"
  SHOW_ERR="${TMP_DIR}/show.err"
  ```
- **Step 5 — Plan generation (redacted, `</dev/null`, single-snapshot `PIPESTATUS`):**
  - `cd "$INFRA_DIR" || { echo "break-glass-apply.sh: ABORT — cannot cd to ${INFRA_DIR}." >&2; exit 1; }`
  - Run:
    ```bash
    terraform plan -no-color -input=false -out="$PLAN_BIN" "$@" </dev/null 2>&1 | tf_redact_random_ids
    pipe_rc=("${PIPESTATUS[@]}")
    plan_rc="${pipe_rc[0]}"
    redact_rc="${pipe_rc[1]}"
    ```
  - If `plan_rc -ne 0` or `redact_rc -ne 0` or `[[ ! -s "$PLAN_BIN" ]]`: print failure to stderr and exit non-zero (`plan_rc` if non-zero, else `1`).
- **Step 6 — Structured JSON export (stderr redacted) & mechanical refusal gate:**
  - `show_rc=0; terraform show -json -no-color "$PLAN_BIN" </dev/null > "$PLAN_JSON" 2> "$SHOW_ERR" || show_rc=$?`
  - If `[[ -s "$SHOW_ERR" ]]`: `tf_redact_random_ids < "$SHOW_ERR" >&2 || true`.
  - If `show_rc -ne 0` or `[[ ! -s "$PLAN_JSON" ]]`: print failure to stderr and `exit 1`.
  - `if ! break_glass_git_data_gate "$PLAN_JSON"; then exit 1; fi`
- **Step 7 — Fail-closed zero-changes short-circuit:**
  - `hc_rc=0; break_glass_plan_has_changes "$PLAN_JSON" || hc_rc=$?`
  - `hc_rc == 1` -> print `break-glass-apply.sh: No changes to apply.` and `exit 0` (never prompts, never calls `terraform apply`).
  - `hc_rc != 0` -> print `break-glass-apply.sh: ABORT — could not classify plan changes (malformed output_changes or resource_changes). Refusing to apply.` to stderr and `exit 1`.
- **Step 8 — Interactive exact-`yes` confirmation:**
  - Print prompt to stderr:
    ```
    break-glass-apply.sh: git-data refusal gate PASSED. Review the plan above carefully (also verify inngest, bastion, and app.soleur.ai load balancer per ADR-096 / cf-lb-a-record-gaplessness-verify.md).
    Only 'yes' will be accepted to approve.

    Enter a value:
    ```
  - `reply=""`; `if ! IFS= read -r reply; then echo "break-glass-apply.sh: Apply cancelled (EOF)." >&2; exit 1; fi`
  - `if [[ "$reply" != "yes" ]]; then echo "break-glass-apply.sh: Apply cancelled." >&2; exit 1; fi`
- **Step 9 — Zero-TOCTOU apply of the exact graded plan file:**
  - Run:
    ```bash
    terraform apply -no-color -input=false "$PLAN_BIN" </dev/null 2>&1 | tf_redact_random_ids
    pipe_rc=("${PIPESTATUS[@]}")
    apply_rc="${pipe_rc[0]}"
    redact_rc="${pipe_rc[1]}"
    ```
  - Exit non-zero if `apply_rc -ne 0` or `redact_rc -ne 0` (`apply_rc` if non-zero, else `1`), else `exit 0`.

### Phase 3 — Update printed break-glass texts & ADR-341

- **`.github/workflows/apply-web-platform-infra.yml`** (anchor: `PINNED-IMAGE CHAIN`, line ~836 — DO NOT touch line ~834 `host-image-coherence-preflight.sh` pinned by T15):
  - Replace `terraform apply -var image_name="\$PINNED"` with `bash scripts/break-glass-apply.sh -var image_name="\$PINNED"` and note that `break-glass-apply.sh` mechanically refuses any mutation to `hcloud_server.git_data`, `hcloud_volume.git_data_luks`, `hcloud_primary_ip.git_data_v4`, `random_password.git_data_luks`, or `doppler_secret.git_data_luks_key` (`apply_target=git-data-host-replace` only, ADR-341), while keeping the existing inngest / bastion / LB abort guidance intact.
- **`.github/workflows/apply-deploy-pipeline-fix.yml`** (anchor: `ROUTING — do NOT re-run`, line ~413):
  - Update the break-glass fallback text to name `apps/web-platform/infra/scripts/break-glass-apply.sh -var image_name=<pinned digest>` (noting it mechanically refuses any mutation to `hcloud_server.git_data`, `hcloud_volume.git_data_luks`, `hcloud_primary_ip.git_data_v4`, `random_password.git_data_luks`, or `doppler_secret.git_data_luks_key`; `apply_target=git-data-host-replace` only, ADR-341), keeping the LB pre-step reference intact.
- **`knowledge-base/engineering/operations/runbooks/web-host-birth.md`** (§ `### 4. Apply with the pin` only — DO NOT touch § 2 pinned by T15):
  - Update the fenced bash command block in § 4 from `terraform apply -var image_name="$PINNED"` to `bash scripts/break-glass-apply.sh -var image_name="$PINNED"` and describe the wrapper's plan/grade/refusal/confirm flow in mechanism voice (no human-actor + infra-imperative co-occurrence). Verify `python3 scripts/lint-infra-no-human-steps.py knowledge-base/engineering/operations/runbooks/web-host-birth.md` exits 0!
- **`knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md`**:
  - Add `- "#14149 (2026-12-16) — break-glass full-apply mechanical refusal (D-9(ii)); see ## Amendment 2026-12-16"` to YAML frontmatter `amended_by:` and append `## Amendment 2026-12-16: break-glass full-apply mechanical refusal (D-9(ii), #14149)` at EOF recording the wrapper + sourced gate, the 5 guarded resources, why HCL `precondition`/`prevent_destroy` were rejected, and both residuals (direct raw-`terraform apply` / `doppler-read.sh tfapply`, plus standalone `hcloud_volume_attachment.git_data_luks`). Verify `python3 scripts/lint-infra-no-human-steps.py` exits 0 on ADR-341!

### Phase 4 — Hermetic behavioral, wiring, and mutation tests + CI registration

- Create `tests/scripts/test-break-glass-git-data-refusal.sh` (`chmod +x`, `set -uo pipefail`, all helper functions prefixed `_bg_*`, stubs ONLY `terraform` in a private temp bin dir, ZERO `| grep -q` / `| grep -m`, self-contained anti-vacuity assertion floor `_ran=$((passes + fails))` directly checked before exit):
  - **Part A — Unit tests for `break_glass_git_data_gate` & `break_glass_plan_has_changes` (`tests/scripts/lib/break-glass-git-data-gate.sh`):**
    - Passes when protected resources are absent, `["no-op"]`, or `["read"]`, alongside mutating unrelated resources (`hcloud_server.web["web-2"]` `["create"]`).
    - Refuses EVERY one of the 5 protected resources across: `["delete","create"]`, `["create","delete"]`, `["create"]`, `["update"]`, `["delete"]`, `["forget"]`, `["no-op","delete"]`, unknown verb `["future-verb"]`, `import` (`actions: ["no-op"]`, `importing: {"id":"123"}`), `moved` into a protected address, and `moved` out of a protected address (`previous_address: "hcloud_server.git_data"`, `address: "hcloud_server.other"`, `actions: ["no-op"]`).
    - Refuses indexed (`hcloud_volume.git_data_luks[0]`), module-prefixed (`module.git_data.hcloud_volume.git_data_luks` both with and without `.type`/`.name`), and deposed (`live no-op` + `deposed delete`) forms.
    - Refuses a mutating SECOND protected resource after a compliant `["no-op"]` first protected resource.
    - Fails closed on missing file, empty path, 0 args (`set -u`), invalid JSON, `resource_changes: null`, missing `resource_changes`, empty `actions: []`, scalar `.change`, nested `actions: [["delete"]]`, missing `.address`, and non-string `.address: 123`.
    - Asserts CPO C1 refusal copy: ABORT goes to stderr, contains `"Do NOT bypass this refusal by running raw terraform apply"`, names `apply_target=git-data-host-replace`, states `served_repos=0` caveat for volume/passphrase rotation, and names per-merge / `removed {}` for `hcloud_primary_ip.git_data_v4`.
    - Secret hygiene sentinel: plants a synthetic sentinel string inside `.change.before.user_data`, `.change.after.user_data`, and `.change.importing.id` and asserts it NEVER appears in gate stdout/stderr on PASS or ABORT.
    - Standalone `break_glass_plan_has_changes`: verifies `0` (`changes`) for mutating resources, `import`-only, `moved`-only, or mutating `output_changes`; `1` (`none`) for pure `no-op`/`read` with absent/null/no-op `output_changes`; `2` (`malformed`) for array/scalar `output_changes`, scalar entry value, empty `actions: []`, or missing `.address`.
  - **Part B — Behavioral integration tests for `apps/web-platform/infra/scripts/break-glass-apply.sh` (stubbed `terraform`):**
    - Refusal path (each of the 5 resources mutated, plus `import`/`moved`): `terraform plan -out=...` and `terraform show -json` run, gate ABORTs (non-zero exit), `terraform apply` is **NEVER called** (even with `yes\n` on stdin!), temp dir removed.
    - Happy path (mutating `hcloud_server.web["web-2"]`, git-data `["no-op"]`) with `yes\n` on stdin: works when invoked from `apps/web-platform/infra`, from repo root, AND via a symlink; `terraform apply -no-color -input=false <plan_file>` receives the **exact plan path/bytes** written by `terraform plan -out=<plan_file>` (zero TOCTOU), exit `0`, temp dir deleted.
    - Confirmation refusal paths: `no\n`, empty line `\n`, `YES\n`, `yes please\n`, `yes` (no trailing newline / EOF), and empty EOF all exit non-zero and NEVER invoke `terraform apply`.
    - Zero-changes short-circuit: all `["no-op"]`/`["read"]` with no output changes -> exits `0` without prompting or invoking `terraform apply`; malformed `.output_changes` -> exits non-zero, never calls `terraform apply`.
    - Refused CLI flags & env vars: `-auto-approve`, `-auto-approve=true`, `--auto-approve`, `-out=x`, `-out x`, `-destroy`, `-chdir=/tmp`, `-input=true`, `-json`, `-refresh-only`, `-detailed-exitcode`, `-state=x`, `-backup=x`, `-no-color=false`, `--`, `-- tfplan`, bare `tfplan`, empty `""`, unknown `-foo`, `-var` missing value, `-var=` empty, and `TF_CLI_ARGS_plan=-destroy` all exit `2` BEFORE calling `terraform`.
    - Valid passthrough flags: `-var image_name=ghcr.io/x@sha256:abc`, `-var foo=-bar`, `-var=foo=bar`, `-var-file=x.tfvars`, `-target=hcloud_server.web["web-2"]`, `-no-color`, `-lock=false` are forwarded verbatim to `terraform plan`; `-h`/`--help` prints usage and exits `0`.
    - Xtrace & `TF_LOG*` refusals: `bash -x break-glass-apply.sh`, `SHELLOPTS=xtrace bash break-glass-apply.sh`, and `TF_LOG=DEBUG bash break-glass-apply.sh` exit `78` before calling `terraform`.
    - Redaction: stub `terraform plan`, `terraform show` stderr, and `terraform apply` printing `random_id.test: Refreshing state... [id=SUPERSECRETKEY123]` emit `[id=<redacted>]` and never leak `SUPERSECRETKEY123`.
  - **Part C — Static wiring parity & mutation tests (Guards 1 & 2 mutation matrices):**
    - Asserts `.github/workflows/apply-web-platform-infra.yml` `PINNED-IMAGE CHAIN` invokes `break-glass-apply.sh` (and NOT raw `terraform apply`) while preserving the T15 `host-image-coherence-preflight.sh` line.
    - Asserts `.github/workflows/apply-deploy-pipeline-fix.yml` `ROUTING` names `break-glass-apply.sh`.
    - Asserts `knowledge-base/engineering/operations/runbooks/web-host-birth.md` § 4 invokes `break-glass-apply.sh` (and NOT raw `terraform apply`) while preserving § 2.
    - Runs all mutation rows from Guard 1 (M1–M5) and Guard 2 (M1–M4) against scratch copies and asserts each mutation flips RED for its specific expected failure reason.
- Register in `scripts/test-all.sh`, add `AFFECTED_TESTS_SCRIPTS_BREAK_GLASS_GIT_DATA_REFUSAL_PATHS` (9 files) in `scripts/lib/test-affected-paths.sh`, and run `python3 scripts/regenerate-shard-manifest.py --incremental --write` to update `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`.

## Files to Create

- `tests/scripts/lib/break-glass-git-data-gate.sh` — sourced-only (`0644`) fail-closed plan-grading gate for the 5 protected git-data resources (enrolled in `plan-gate-preamble.sh`)
- `apps/web-platform/infra/scripts/break-glass-apply.sh` — executable zero-TOCTOU break-glass apply wrapper
- `tests/scripts/test-break-glass-git-data-refusal.sh` — hermetic unit, behavioral, wiring-parity, and mutation test suite

## Files to Edit

- `.github/workflows/apply-web-platform-infra.yml` — update the `PINNED-IMAGE CHAIN` break-glass apply command line (~line 836) to invoke `bash scripts/break-glass-apply.sh -var image_name="\$PINNED"`
- `.github/workflows/apply-deploy-pipeline-fix.yml` — update the `ROUTING` break-glass fallback prose (~line 413) to invoke `apps/web-platform/infra/scripts/break-glass-apply.sh`
- `knowledge-base/engineering/operations/runbooks/web-host-birth.md` — update § 4 (`Apply with the pin`) command block to invoke `bash scripts/break-glass-apply.sh -var image_name="$PINNED"`
- `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md` — add `amended_by:` frontmatter entry + append dated amendment closing D-9(ii) (#14149) and documenting residuals
- `scripts/test-all.sh` — register `run_suite "tests/scripts/break-glass-git-data-refusal" bash tests/scripts/test-break-glass-git-data-refusal.sh`
- `scripts/lib/test-affected-paths.sh` — add `AFFECTED_TESTS_SCRIPTS_BREAK_GLASS_GIT_DATA_REFUSAL_PATHS` covering all 9 guarded/read files and self-including `scripts/lib/test-affected-paths.sh`
- `scripts/suite-durations.tsv` & `scripts/suite-shard-legs.tsv` — regenerated via `python3 scripts/regenerate-shard-manifest.py --incremental --write`

## Acceptance Criteria

- [ ] **AC-1 (Gate refuses all 5 protected resources on any mutation/import/move):** `tests/scripts/lib/break-glass-git-data-gate.sh` (sourced-only, mode `0644`) exposes `break_glass_git_data_gate` (`local plan_json="${1:-}"`), calls `plan_gate_assert_readable`, `plan_gate_assert_classifiable`, and `plan_gate_assert_numeric` from `tests/scripts/lib/plan-gate-preamble.sh` (stderr), enforces non-empty string `.address`, and returns non-zero whenever any of `hcloud_server.git_data`, `hcloud_volume.git_data_luks`, `hcloud_primary_ip.git_data_v4`, `random_password.git_data_luks`, or `doppler_secret.git_data_luks_key` (matched by `type+name` or exact/indexed/module `.address`/`.previous_address`) has `.change.actions` other than strictly `["no-op"]` or `["read"]`, or carries `.change.importing` or a `.previous_address` rename. ABORT diagnostics go to stderr, explicitly forbid raw `terraform apply` bypass, and route each resource class accurately (CPO C1).
- [ ] **AC-2 (Zero-TOCTOU wrapper contract):** `apps/web-platform/infra/scripts/break-glass-apply.sh` enforces `case "$-"` xtrace exit `78` immediately after `set -uo pipefail`, refuses `SHELLOPTS=*xtrace*` and `TF_LOG*` (exit `78`), refuses `TF_CLI_ARGS*` and all non-allowlisted CLI flags/positionals (exit `2`), resolves symlinks on `BASH_SOURCE[0]`, plans (`</dev/null`) to a private `mktemp -d` (`umask 077`, `chmod 700`, signal-exiting cleanup traps) with single-snapshot `PIPESTATUS`, runs `terraform show -json` (stderr redacted) + `break_glass_git_data_gate` BEFORE any prompt or apply, short-circuits exit `0` on validated zero-changes plans (fail-closed on malformed `.output_changes`), prompts for exact `yes` on stdin, applies (`</dev/null`) the exact graded plan file with `tf_redact_random_ids` output filtering, and has zero bypass env vars or flags.
- [ ] **AC-3 (Secret hygiene):** Neither `break_glass_git_data_gate` nor `break-glass-apply.sh` prints `.change.before`, `.change.after`, `.change.importing.id`, or unredacted `random_*` IDs (including from `terraform show` stderr); temp plan artifacts are always removed on exit/abort/signal.
- [ ] **AC-4 (Break-glass text wiring):** `.github/workflows/apply-web-platform-infra.yml` (`PINNED-IMAGE CHAIN`), `.github/workflows/apply-deploy-pipeline-fix.yml` (`ROUTING`), and `knowledge-base/engineering/operations/runbooks/web-host-birth.md` (§ 4) all invoke/name `break-glass-apply.sh` instead of raw `terraform apply`, without altering the T15-pinned `host-image-coherence-preflight.sh` line or § 2.
- [ ] **AC-5 (ADR-341 amendment & zero C4 drift):** `ADR-341` carries an additive `amended_by:` frontmatter entry and EOF `## Amendment 2026-12-16` recording D-9(ii) (#14149) and disclosing the raw-`terraform apply` / `doppler-read.sh tfapply` and `hcloud_volume_attachment.git_data_luks` residuals; `bash plugins/soleur/test/c4-count-parity.test.sh` passes.
- [ ] **AC-6 (Hermetic tests, mutations, and CI registration green):**
  - `bash tests/scripts/test-break-glass-git-data-refusal.sh` passes (0 failures, meets self-contained assertion floor, all Guard 1 & Guard 2 mutations verified RED).
  - `bash tests/scripts/test-plan-gate-preamble.sh` passes (automatically discovers and verifies `break-glass-git-data-gate.sh`).
  - `bash tests/scripts/test-host-image-coherence-preflight.sh` passes (T15 unbroken).
  - `shellcheck apps/web-platform/infra/scripts/break-glass-apply.sh tests/scripts/lib/break-glass-git-data-gate.sh tests/scripts/test-break-glass-git-data-refusal.sh` passes.
  - `bash scripts/lint-orphan-test-suites.sh`, `bash scripts/test-affected-kb-consumers.test.sh`, `bash scripts/test-all-corpus-weight-budget.test.sh`, `python3 scripts/lint-shell-trace-credential-refusal.py --changed`, `bash .claude/hooks/grep-q-pipe-guard.test.sh`, and `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` all pass.
  - `bun test plugins/soleur/test/workflow-file-size.test.ts plugins/soleur/test/terraform-target-parity.test.ts` passes.

## Domain Review

**Domains relevant:** Engineering (CTO), Product (CPO — `brand_survival_threshold: single-user incident`).

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Issued binding rulings T1–T4 recorded in `knowledge-base/project/specs/feat-one-shot-14149-break-glass-git-data-refusal/decision-challenges.md`: dedicated wrapper `apps/web-platform/infra/scripts/break-glass-apply.sh` + sourced fail-closed gate `tests/scripts/lib/break-glass-git-data-gate.sh` (T1), strict non-mutating predicate across 5 protected resources including the LUKS passphrase pair (T2), zero-TOCTOU plan-out/show/gate/exact-`yes`/apply contract with no bypass and full secret hygiene (T3), and additive `ADR-341` amendment disclosing the direct raw-apply residual (T4).

### Product / User-Impact Gate (CPO)

**Tier:** none (no UI surface touched; CPO invoked per `brand_survival_threshold: single-user incident` / `requires_cpo_signoff: true`)
**Decision:** reviewed — **CPO Sign-Off: APPROVED WITH CONDITIONS (Condition C1 folded into Phase 1 step 6, AC-1, and TS-1)**
**Agents invoked:** `soleur:product:cpo`, `soleur:product:spec-flow-analyzer`
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

- **CPO Condition C1 (folded):** Hardened `break_glass_git_data_gate`'s ABORT diagnostic to explicitly forbid bypassing via raw `terraform apply` and to differentiate recovery routes cleanly across `hcloud_server.git_data` (`git-data-host-replace`), the LUKS volume/passphrase (never mutate in break-glass; destructive `git-data-host-rotate` requires `served_repos=0`), and `hcloud_primary_ip.git_data_v4` (per-merge apply / reviewed `removed {}` block).
- **CPO Advisory 1 (folded):** Recorded `hcloud_volume_attachment.git_data_luks` standalone mutation as an explicit residual in the `ADR-341` amendment alongside direct raw-apply / `doppler-read.sh tfapply`.
- **SpecFlow Findings #1–#13 (all folded):** Closed `import`/`moved`, `TF_CLI_ARGS*`/`TF_LOG*`, single-snapshot `PIPESTATUS`, signal-exiting cleanup traps, non-empty string `.address` check, closed positive CLI allow-list, `</dev/null` stdin protection, `show` stderr redaction, symlink resolution, standalone `break_glass_plan_has_changes`, deposed-instance coverage, `ADR-341` `amended_by:` frontmatter, and self-contained anti-vacuity floor.

## Test Scenarios

- **TS-1 (`unit`) — Protected resource refusal matrix & CPO C1 copy:** Given a synthetic `tfplan.json` where any one of the 5 protected resources (`hcloud_server.git_data`, `hcloud_volume.git_data_luks`, `hcloud_primary_ip.git_data_v4`, `random_password.git_data_luks`, `doppler_secret.git_data_luks_key`) has action `["delete","create"]`, `["create","delete"]`, `["create"]`, `["update"]`, `["delete"]`, `["forget"]`, `["no-op","delete"]`, `["future-verb"]`, `import` (`actions: ["no-op"]`, `importing: {"id":"123"}`), or `moved` (into or out of a protected address with `actions: ["no-op"]`) — in root, indexed `[0]`, module-prefixed (`module.git_data.*`), or deposed (`live no-op` + `deposed delete`) form — when `break_glass_git_data_gate` runs, then it exits non-zero, prints to stderr naming the offending address and action, includes `"Do NOT bypass this refusal by running raw terraform apply"` and the differentiated recovery routes (CPO C1), and never prints `.change.before`/`.change.after`/`.change.importing.id` sentinel values.
- **TS-2 (`unit`) — Clean pass & multi-member ordering:** Given a `tfplan.json` where `hcloud_server.web["web-2"]` is `["create"]` and all 5 protected resources are `["no-op"]` or `["read"]` (or absent), when `break_glass_git_data_gate` runs, then it exits `0`; given a `["no-op"]` first protected resource followed by a mutating second protected resource, it exits non-zero naming the second.
- **TS-3 (`unit`) — Fail-closed malformed / unaddressed plan inputs:** Given 0 args under `set -u`, missing file, empty path, non-JSON, `resource_changes: null`, missing `resource_changes`, `actions: []`, scalar `.change: 42`, nested `actions: [["delete"]]`, missing `.address`, or non-string `.address: 123`, when `break_glass_git_data_gate` runs, then it exits non-zero with diagnostic on stderr.
- **TS-4 (`integration`) — Wrapper refusal precedes confirmation and apply:** Given a stubbed `terraform` emitting a plan replacing `hcloud_server.git_data` (or mutating/importing/moving any of the other 4 resources) and `yes\n` on stdin, when `break-glass-apply.sh` runs, then it exits non-zero, logs `plan` and `show`, NEVER invokes `terraform apply`, and deletes its `mktemp` directory.
- **TS-5 (`integration`) — Wrapper zero-TOCTOU happy path, invocation modes, & confirmation cancellation:** Given a stubbed `terraform` emitting a clean web-2 create plan, when `yes\n` is supplied on stdin (invoked from `apps/web-platform/infra`, from repo root, and via a symlink), then `terraform apply -no-color -input=false <plan_file>` receives the exact plan path/bytes written by `terraform plan -out=<plan_file>` and exits `0`; when `no\n`, `YES\n`, `yes please\n`, empty line `\n`, `yes` without newline, or EOF is supplied, it exits non-zero and NEVER invokes `terraform apply`.
- **TS-6 (`integration` + `unit`) — Zero-changes short-circuit, import/move-only plans, & malformed `output_changes`:** Given an all-`no-op`/`read` plan with absent/null/no-op `output_changes`, `break-glass-apply.sh` exits `0` without prompting or calling `terraform apply`; given an `import`-only or `moved`-only plan on a non-protected resource, `break_glass_plan_has_changes` returns `0` (does NOT short-circuit); given malformed `output_changes` (array, scalar, scalar entry, empty `actions: []`), it aborts non-zero without calling `terraform apply`.
- **TS-7 (`integration`) — Closed CLI allow-list, `TF_CLI_ARGS*`, `TF_LOG*`, `xtrace`, and redaction:** Given `-auto-approve`, `-auto-approve=true`, `--auto-approve`, `-out=x`, `-out x`, `-destroy`, `-chdir=/tmp`, `-input=true`, `-json`, `-refresh-only`, `-detailed-exitcode`, `-state=x`, `-backup=x`, `-no-color=false`, `--`, `-- tfplan`, bare `tfplan`, empty `""`, unknown `-foo`, `-var` missing value, `-var=`, or `TF_CLI_ARGS_plan=-destroy`, `break-glass-apply.sh` exits `2` before calling `terraform`; valid `-var foo=-bar`, `-var image_name=...`, `-var-file=...`, `-target=...`, `-no-color` pass through; `-h`/`--help` exits `0`; under `bash -x`, `SHELLOPTS=xtrace`, or `TF_LOG=DEBUG`, it exits `78` before calling `terraform`; `random_id` IDs in `plan`, `show` stderr, and `apply` output are redacted to `[id=<redacted>]`.
- **TS-8 (`unit` / static parity & mutation battery):** Verifies all 3 break-glass text sites (`apply-web-platform-infra.yml`, `apply-deploy-pipeline-fix.yml`, `web-host-birth.md` § 4) reference `break-glass-apply.sh` while leaving T15 untouched, and mutates scratch copies per Guard 1 (M1–M5) and Guard 2 (M1–M4) verifying every mutation flips RED for its expected failure message.

## Non-Goals

- **Guarding `scripts/lib/doppler-read.sh tfapply`:** Kept untouched as a generic passthrough per CTO ruling T1 (pinned by 3 security census suites); direct raw-`terraform` / `tfapply` invocation residual is explicitly disclosed in ADR-341 (T4).
- **Guarding `hcloud_server.inngest`, `hcloud_server.bastion`, or Cloudflare LB resources inside `break-glass-apply.sh`:** Out of scope for #14149 (their existing prose abort clauses remain untouched on the printed break-glass lines; extending the wrapper's refusal set to those hosts can be evaluated separately if desired).
- **Modifying any `.tf` file or adding `lifecycle.ignore_changes` / `lifecycle.precondition`:** Empirically falsified and explicitly excluded per CTO ruling T1.
- **Replacing the CI `git-data-host-replace` / `git-data-host-rotate` / `git-data-host-create` workflows:** Unchanged; those remain the sole sanctioned routes for mutating git-data resources.

## Sharp Edges

- **Do NOT touch line 834 of `.github/workflows/apply-web-platform-infra.yml` or `web-host-birth.md` § 2:** `tests/scripts/test-host-image-coherence-preflight.sh` (T15) enforces exact string equality on both.
- **Avoid `PJ_TRIPLES` collisions in `tests/scripts/test-break-glass-git-data-refusal.sh`:** Stub ONLY `terraform` (never `jq`, `grep`, `awk`, `doppler`, or `tf_redact_random_ids`), prefix all shell helper functions (`_bg_*`), and never use `| grep -q` or `| grep -m`.
- **`lint-shell-trace-credential-refusal.py` ordering & sourced-only mode:** In `break-glass-apply.sh`, `case "$-" in *x*) ... exit 78 ;; esac` MUST be the very first command after `set -uo pipefail` (0 commands before it). Keep `tests/scripts/lib/break-glass-git-data-gate.sh` sourced-only (`# shellcheck shell=bash`, no shebang, mode `0644`).
- **Plan-gate preamble auto-discovery:** `tests/scripts/lib/break-glass-git-data-gate.sh` MUST use `local plan_json="${1:-}"` and call `plan_gate_assert_readable` at statement start so `tests/scripts/test-plan-gate-preamble.sh` stays green.
- **Shard manifest update required:** Adding a `run_suite` line to `scripts/test-all.sh` without running `python3 scripts/regenerate-shard-manifest.py --incremental --write` fails `scripts/test-all-corpus-weight-budget.test.sh` (M4).
- **Lint-infra-no-human-steps on runbook/ADR edits:** Run `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` after editing `web-host-birth.md` and `ADR-341`.
- **A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6.** (Filled above.)
