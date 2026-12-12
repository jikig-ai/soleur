---
title: "J-b2 and J-c: flip local.jump_holder to bastion with stacked web-1 drain"
date: 2026-12-12
slug: feat-jump-holder-flip-j-b2-and-drain-j-c
branch: feat-12867-jump-b2-flip
issue: 12867
type: feat
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# J-b2 and J-c: flip `local.jump_holder` to `"bastion"`, with a stacked drain back to `"web-1"`

Ref #12867 (never Closes; #12867 stays open until C-b lands). Ref #9421. Ref #14046 (R12 follow-up).

Supersedes Phase 6–7 execution of the archived governing plan `knowledge-base/project/plans/archive/20261210-232415-2026-12-08-feat-jump-holder-flip-j-b-and-drain-j-c-plan.md` (J-b1 #13763 merged as `ee465b718d`, deployed v0.438.1, `via-web-2` rehearsal run `48910818094` PASSED, #14023 merged as `7bdcb7dc9c`).

## Overview

This PR (**J-b2**) flips `apps/web-platform/infra/tunnel.tf` `local.jump_holder` from `"web-1"` to `"bastion"`, moving CI's `ssh.` tunnel ingress to `ssh://10.0.1.70:22` (`soleur-bastion`) and carrying both ADR-327 "Jump PR" drain conditions and "CI dial change" conditions (#14009). A sibling stacked PR (**J-c**, branch `feat-12867-jump-c-drain` based on J-b2's head) flips `local.jump_holder` back to `"web-1"` so one merge restores the web-1 jump if any stop trigger fires.

**Does merging J-b2 alone change production?** **Yes.** The per-merge `apply-web-platform-infra.yml` push-apply rewrites Cloudflare Tunnel `soleur-web-platform`'s `ssh.` ingress to `ssh://10.0.1.70:22`. Neither J-b2 nor J-c is merged without the operator's explicit typed `go` naming the exact commands (`hr-menu-option-ack-not-prod-write-auth`).

## Rulings Followed

All carried from the archived governing plan (`20261210-232415-2026-12-08-feat-jump-holder-flip-j-b-and-drain-j-c-plan.md`) and #14009 (`20261211-184814-2026-12-10-docs-ci-key-moves-with-jump-flip-plan.md`):

- **U1 (Ruled by CTO agent, 2026-12-10):** `local.jump_holder` in `tunnel.tf` flips `"web-1"` -> `"bastion"`; `jump-holder-role.tftest.hcl` turns `default_holder_is_web_1` into `holder_is_bastion`; `web-hosts-generic.test.sh` flips the holder row, re-pins singular `WEB_HOST_PRIVATE_IP` workflow literals to web-1 (#12867 review note 2026-12-11), and drops `KEY_CEIL` by the measured literal decrease (`430 -> 428`).
- **R3 (Ruled by CTO agent, 2026-12-08):** Docs (ADR-220, ADR-114, ADR-327, `encryption-posture-ledger.json`, `model.c4`, `breach-access-log-investigation.md`) are worded against `local.jump_holder` naming both admissible values (`web-1` and `bastion`), so J-c touches no ADR body, ledger, or C4 file (only `tunnel.tf`, `jump-holder-role.tftest.hcl`, `web-hosts-generic.test.sh`, `scripts/lib/jump-holder.test.sh`, and one dated ADR-327 sentence).
- **R5 / Guard 2 (Ruled by CTO agent, 2026-12-08):** `plugins/soleur/test/terraform-target-parity.test.ts` adds Guard 2 assertions: (a) transitive dependency closure (`refClosure` + `tlsDependencyClosure`) of `cloudflare_zero_trust_tunnel_cloudflared_config.web` holds no `hcloud_*`/`tls_*` bastion address; (b) `apply-web-platform-infra.yml`'s non-SSH `Terraform apply` (tunnel write) precedes `CF Tunnel SSH bridge (gated)` and has no `if:` on the bridge's outcome, with mutation rows M1–M5 and anti-vacuity harness rows.
- **R6 / JB-EVIDENCE (Ruled by CTO agent, 2026-12-10):** Append the verbatim `JB_ARM_RUN` line from #12867 (run `48910818094`) to `knowledge-base/engineering/operations/jump-flip-evidence.md`.
- **R10 (Ruled by CTO agent, 2026-12-08):** J-b2 precedes C-b's activation replace.
- **R11 / U7 (Ruled by CTO agent, 2026-12-08 / 2026-12-10):** `apps/web-platform/infra/bastion.test.sh` sources `scripts/lib/jump-holder.sh` (`jump_holder_committed`) and adds a freeze row that fails RED when the committed holder is `bastion` and either `bastion-jump-inputs.lock` drifts from derived values or its J-b2 pinned sha256 (`20506d46...`), or `tls_private_key.ci_ssh` in `ci-ssh-key.tf` drifts from its J-b2 pinned sha256 (`6b7f46df...`); inert while non-bastion (pinned by `scripts/jump-flip-preflight.sh` `it_r11_lock_row`).
- **R12 (Ruled by CTO agent, 2026-12-08):** Narrow J-c dispatch route tracked in #14046 with both concrete triggers.
- **R13 (Ruled by CTO agent, 2026-12-08):** `.github/workflows/jump-drain-keeper.yml` + `scripts/jump-drain-keeper.sh` + `scripts/jump-drain-keeper.test.sh`: push-to-main keeper using `./.github/actions/mint-infra-app-token` (`environment: infra-privileged`, `contents:write` + `pull_requests:write`), inert unless committed holder is `bastion`, verifies J-c's base is `main` and diff sets `web-1`, runs `gh pr update-branch` with the App token, and opens/updates one deduplicated `action-required` issue via `GITHUB_TOKEN` on conflict, empty diff, or red checks.
- **CTO triage #13764 (2026-12-10):** Fix `"bridge NATs the holder's public IP"` wording in `model.c4`, ADR-327 J-a addendum, and `scripts/encryption-posture-ledger.json` (`connections[10]`), and fix `"every web-2 resource is reached through the -L forward"` in `model.c4`.
- **#14009 (Ruled by CTO agent, 2026-12-10):** J-b2 is also the CI key target move under ADR-327 "CI dial change"; its revert PR is J-c.

## Files to Edit

- `apps/web-platform/infra/tunnel.tf` — `jump_holder = "bastion"` (one-line flip).
- `apps/web-platform/infra/tests/jump-holder-role.tftest.hcl` — `default_holder_is_web_1` -> `holder_is_bastion` (asserts `local.jump_holder == "bastion"`, `local.jump_holder_private_ip == local.bastion_private_ip`, `ssh://${local.bastion_private_ip}:22`).
- `apps/web-platform/infra/web-hosts-generic.test.sh` — flip holder expectation to `"bastion"` / `"10.0.1.70"`, adapt the missing-web-1 console row to prove bastion independence, re-pin the three singular `WEB_HOST_PRIVATE_IP` workflow copies to `write-ssh-config.sh --print-web-targets` web-1 row, lower `KEY_CEIL` `430 -> 428`.
- `apps/web-platform/infra/bastion.test.sh` — source `scripts/lib/jump-holder.sh`, add R11 `jump_holder_committed` freeze row + mutation controls, bump `MIN_CASES`.
- `apps/web-platform/infra/lib/bastion-lint.py` — add `"jump-drain-keeper.yml"` to `EVERY_PUSH` (push-to-main with no path filter, read-only + PR branch sync, changes no production host).
- `plugins/soleur/test/terraform-target-parity.test.ts` — add Guard 2 describe (tunnel config `refClosure`/`tlsDependencyClosure` bastion-free + `Terraform apply` step precedes and is ungated by `CF Tunnel SSH bridge (gated)` + mutation matrix + harness rows), bump `TEST_FLOOR`.
- `tests/scripts/test-infra-privileged-tier-census.sh` — bump G7f `mint-infra-app-token` caller count `4 -> 5` with dated comment for `jump-drain-keeper.yml`.
- `knowledge-base/engineering/operations/jump-flip-evidence.md` — append verbatim `JB_ARM_RUN` line for run `48910818094`.
- `knowledge-base/engineering/architecture/decisions/ADR-220-git-data-root-access-via-web-1-jump-and-a-dedicated-terraform-minted-key.md` — D1a, D4 (`PerSourcePenaltyExemptList 10.0.1.10` + `10.0.1.70`, not set now), dated notes on `10.0.1.10` sites, update 2026-11-10 addendum.
- `knowledge-base/engineering/architecture/decisions/ADR-114-one-tunnel-many-connectors-ingress-must-be-origin-relative.md` — 2026-09-29 I2 amendment worded against `local.jump_holder` and correcting `"no cloudflared on web-2"`.
- `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md` — J-a addendum status `adopting` -> `accepted`, fix `"bridge NATs"` wording, add `### Addendum: 2026-12-12, J-b2 (#12867)` (with keeper note on crons/dispatches and `PerSourcePenalties` 10.0.1.11 at >=9.8 "not set now").
- `scripts/encryption-posture-ledger.json` — update `connections[9]`, `connections[10]`, `connections[11]`, `connections[14]` (plan `/8`, `/9`, `/10`, `/13` after index shift) against `local.jump_holder` without duplicating `ProxyJump` (Guard 2 allowlist `1`) or adding raw `10.0.1.10` (preserves `IP_CEIL=292`).
- `knowledge-base/engineering/architecture/diagrams/model.c4` + regenerated `model.likec4.json` — `tunnel` description, `bastion` container, `tunnel -> hetzner`, `github -> tunnel` (incl. CTO #13764 wording fixes), `github -> gitDataStore`, add `tunnel -> bastion`, `bastion -> hetzner`, `bastion -> gitDataStore`.
- `knowledge-base/engineering/operations/runbooks/breach-access-log-investigation.md` — scope paragraph worded against `local.jump_holder`, update rehearsal windows parenthetical.

## Files to Create

- `.github/workflows/jump-drain-keeper.yml` — R13 push-to-main keeper workflow.
- `scripts/jump-drain-keeper.sh` — keeper script (inert check, J-c PR discovery/base/diff/checks verification, App-token `gh pr update-branch`, deduplicated `action-required` issue via `GITHUB_TOKEN`).
- `scripts/jump-drain-keeper.test.sh` — unit test covering inert branch, happy path, conflict, empty diff, red checks, deduplication, and workflow shape.
- `knowledge-base/project/specs/feat-12867-jump-b2-flip/{tasks.md,decision-challenges.md,session-state.md}`.

## User-Brand Impact

Carried from the CPO-signed-off archived governing plan (`single-user incident`, CPO sign-off yes-with-changes 2026-12-08):

- **If this lands broken, the user experiences:** CI deploys and git-data/LUKS operations on `app.soleur.ai` fail until J-c is merged (~59 min push-apply budget); if the Cloudflare Tunnel config write fails or corrupts `deploy.`/`registry.`, production deploys stall.
- **If this leaks, the user's data / workflow / money is exposed via:**
  - **SSH jump MITM / bastion compromise:** CI SSH sessions traverse `soleur-bastion` as `soleur-jump` carrying access to web-host live founder sessions and runtime env secrets, `git-data` founder workspace repositories (`git-data-cutover.yml`), and `WORKSPACES_LUKS_BOOT_TOKEN` (sent over SSH stdin in `workspaces-luks-cutover.yml`). Mitigated by end-to-end target host-key pinning on every hop (`StrictHostKeyChecking yes`, committed pins for bastion/web-1/web-2 and Terraform-minted ED25519 pin for git-data) plus `PermitOpen`, `ForceCommand /usr/sbin/nologin`, `from=10.0.1.11`, and uid-bound nftables egress.
  - **Keeper workflow token:** No new secret is minted; `jump-drain-keeper.yml` mints a narrow `soleur-infra` token (`contents:write`, `pull_requests:write` on `soleur` only, revoked on exit) inside main-only `environment: infra-privileged`.
- **Brand-survival threshold:** `single-user incident` (inherited CPO sign-off; mandatory `soleur:engineering:review:user-impact-reviewer` at review time).

## Observability

```yaml
liveness_signal:
  where: GitHub Actions workflow runs for apply-web-platform-infra.yml, jump-dial-probe.yml, and jump-drain-keeper.yml; Better Stack bastion source 2868384 (J-log) and heartbeat soleur-bastion-prd
  cadence: Every push to main (push-apply + jump-drain-keeper); manual/scheduled jump-dial-probe; continuous J-log alive heartbeat (1h)
failure_modes:
  - mode: Post-flip SSH jump fails (hostkey mismatch, bastion refused, target unreachable)
    layer: GitHub Actions job logs + Better Stack Logs (bastion source 2868384)
    detection: push-apply jump_up reason!=ok or UF-d SOLEUR_JUMP_DIAL verdict!=PASS within 1h
    alert_route: Email ops on non-green apply run; stop rule triggers J-c merge
  - mode: J-c drain PR falls behind main, conflicts, loses its web-1 diff, or goes red
    layer: GitHub Actions workflow run (jump-drain-keeper.yml) + deduplicated action-required GitHub issue
    detection: SOLEUR_JUMP_DRAIN_KEEPER status=failed reason=<conflict|empty_diff|red_checks>
    alert_route: action-required issue with <!-- soleur:jump-drain-keeper --> marker
  - mode: bastion-jump-inputs.lock drifts while bastion holds the jump (R11)
    layer: CI infra-validation.yml (bastion.test.sh)
    detection: RED apps/web-platform/infra/bastion.test.sh (checked by jump-flip-preflight.sh it_r11_lock_row)
    alert_route: Required CI check fails PR merge
logs:
  where: GitHub Actions run logs (jump-drain-keeper.yml, apply-web-platform-infra.yml, jump-dial-probe.yml); Better Stack bastion source 2868384
  retention: GitHub Actions 90 days; Better Stack per source plan
discoverability_test:
  command: bash scripts/jump-flip-preflight.sh --print-f7
  expected_output: "apply-web-platform-infra.yml"
```

## Infrastructure (IaC)

- **Terraform changes:** `apps/web-platform/infra/tunnel.tf` `local.jump_holder = "bastion"` only (J-c: back to `"web-1"`). No new resource, provider, or sensitive variable.
- **Apply path:** Per-merge push-apply (`apply-web-platform-infra.yml`) rewrites `cloudflare_zero_trust_tunnel_cloudflared_config.web` before `CF Tunnel SSH bridge (gated)`. No host replace.
- **Drift / distinctness safeguards:** Guard 2 proves the tunnel config closure is bastion-free and applied before/ungated by the bridge; R11 freezes `bastion-jump-inputs.lock` while `jump_holder == "bastion"`; zero-pending-drift checked by `--act jb2-merge`.

## Encryption Posture

Unchanged store surface (`stores[]` untouched). In-transit rows `connections[9]`, `connections[10]`, `connections[11]`, `connections[14]` in `scripts/encryption-posture-ledger.json` are updated to name `local.jump_holder` (`web-1` ECDSA-P256 or `bastion` ED25519 committed host-key pin, `StrictHostKeyChecking yes`).

## Architecture Decision (ADR/C4)

- **ADR:** Edit ADR-220, ADR-114, ADR-327 (add `### Addendum: 2026-12-12, J-b2 (#12867)`, flip J-a addendum to `accepted`); J-c adds one dated ADR-327 sentence only. No new ADR.
- **C4:** Edit `knowledge-base/engineering/architecture/diagrams/model.c4` and regenerate `model.likec4.json` via `bash scripts/regenerate-c4-model.sh`. Verify with `c4-count-parity.test.sh` and `c4-model-freshness.test.sh`.
- **Legal sweep:** Audited `knowledge-base/legal/` (Art. 30 PA-36 item (13) is a past-tense 2026-09-16 measurement of run `35119099336`; zero `bastion` or active SSH-jump hits). No legal edit required.

## Operator Holds

Carried from `## Holds carried to J-b2 and J-c` of the archived governing plan:

- Hold: J-b1 (#13763) merged
  Gate: pr-merged 13763
- Hold: #13764 P3 sweep PR (#14031) merged before J-b2 flip
  Gate: pr-merged 14031
- Hold: No F7 workflow in flight at merge
  Gate: no-inflight-run apply-deploy-pipeline-fix.yml
  Gate: no-inflight-run apply-web-platform-infra.yml
  Gate: no-inflight-run cf-lb-overlay.yml
  Gate: no-inflight-run git-data-cutover.yml
  Gate: no-inflight-run inngest-key-rotate.yml
  Gate: no-inflight-run inngest-provision-rehearsal.yml
  Gate: no-inflight-run jump-dial-probe.yml
  Gate: no-inflight-run key-rotate.yml
  Gate: no-inflight-run scheduled-terraform-drift.yml
  Gate: no-inflight-run web-platform-release.yml
  Gate: no-inflight-run workspaces-luks-cutover.yml
  Gate: no-inflight-run workspaces-luks-verify.yml
- Hold: Operator-authorizes: `gh pr ready <J-c PR>` before `--act jb2-merge` (J-c opens as a draft; `rc3` and `jc_green` read a draft `unverified`; CTO review D3).
- Hold: Operator-authorizes: merge J-b2 and dispatch UF-d in one typed go naming both commands: `gh pr merge <J-b2 PR> --squash` and `gh workflow run jump-dial-probe.yml --ref main -f arm=holder` (between them: "during" read, J-c rebuilt via `git rebase --onto` and green, `--act post-flip`; after UF-d: `--act post-flip-after` in U5 window).
- Hold: Operator-authorizes: merge J-c (`gh pr merge <J-c PR> --squash`) when a stop trigger fires (under ADR-342 / `hr-menu-option-ack-not-prod-write-auth`, merging J-c still requires a fresh typed `go` naming the exact command unless a valid `delegation-verify.sh` Standing Delegation + Production Envelope is active; the 2026-12-08 advance note does not bypass the local pre-merge hook).
- Hold: Operator-authorizes: any `manual-rerun` dispatch or cancellation of J-b2's apply run under classified outcomes.

## Acceptance Criteria

### J-b2 (pre-merge, automated)

- [ ] `tunnel.tf` sets `jump_holder = "bastion"`, `jump-holder-role.tftest.hcl` `holder_is_bastion` passes `tofu test`/`terraform test`.
- [ ] `web-hosts-generic.test.sh` passes with `KEY_CEIL=428`, `IP_CEIL=292`, bastion jump holder assertions, and web-1 singular `WEB_HOST_PRIVATE_IP` parity.
- [ ] `bastion.test.sh` passes with R11 `jump_holder_committed` freeze row + mutants, and `EVERY_PUSH` includes `jump-drain-keeper.yml`.
- [ ] `terraform-target-parity.test.ts` passes Guard 2 (`refClosure` + `tlsDependencyClosure` bastion-free, tunnel write before & ungated by bridge, mutants M1–M5, anti-vacuity) with exact `TEST_FLOOR`.
- [ ] `jump-drain-keeper.yml` + `scripts/jump-drain-keeper.sh` + `scripts/jump-drain-keeper.test.sh` pass (inert, happy path, conflict, empty diff, red checks, dedupe) and `test-infra-privileged-tier-census.sh` passes with G7f count `5`.
- [ ] `jump-flip-evidence.md` carries the verbatim `JB_ARM_RUN` line for run `48910818094`.
- [ ] ADR-220, ADR-114, ADR-327, `encryption-posture-ledger.json`, `model.c4` + `model.likec4.json`, and `breach-access-log-investigation.md` updated and pass `lint-encryption-posture.py`, `c4-count-parity.test.sh`, `c4-model-freshness.test.sh`, and `test-no-tofu-ssh.sh`.
- [ ] R12 follow-up issue filed (#14046).
- [ ] Stacked J-c PR (`feat-12867-jump-c-drain`) open on J-b2's head, `rebase --onto` rebuild rehearsed in scratch worktree with matching patch-id, and all checks green before J-b2 merge.

### J-b2 (post-merge, operator-gated)

- [ ] `--act jb2-merge` returns `GO` (after #14031 and #14043 merge and J-c is ready).
- [ ] "During" read passes, J-c rebuilt on squash and green, UF-d prints `SOLEUR_JUMP_DIAL v=1 holder=bastion ... verdict=PASS` within 1 h, `--act post-flip-after` prints `GO`, and J-b1 standby revert PR #13944 closed unmerged.

## Test Scenarios

1. **Guard 2 mutations:** (M1) `-target=hcloud_server.bastion` in per-merge plan -> RED; (M2) `tunnel.tf` reads `hcloud_server.bastion.ipv4_address` -> RED; (M3) `local.bastion_private_ip` references `hcloud_server.bastion` -> RED; (M4) `Terraform apply` gated on bridge outcome -> RED; (M5) `Terraform apply` moved after `CF Tunnel SSH bridge (gated)` -> RED; (anti-vacuity) empty closure/step list -> RED.
2. **R11 freeze row:** live tree (`bastion` + matching lock) -> PASS; `bastion` + drifted lock -> RED; `web-1` + drifted lock -> PASS (inert when web-1 holds jump).
3. **R13 keeper:** `web-1` committed holder -> inert exit 0 with zero `gh` calls; `bastion` + valid J-c -> `gh pr update-branch` via App token, exit 0; conflict / empty diff / red checks -> exit 1 + deduplicated `action-required` issue via `GITHUB_TOKEN`.
4. **J-c `rebase --onto` rehearsal:** squash J-b2 onto `main` in a scratch repo/worktree, run `git rebase --onto <squash> <jb2-head> <jc-branch>`, verify `git patch-id --verbatim` matches pre-squash J-c diff and diff sets `jump_holder = "web-1"`.
