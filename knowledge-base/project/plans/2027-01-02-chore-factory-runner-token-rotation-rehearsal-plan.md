---
title: "chore(infra): factory runner token-rotation rehearsal (v2) and queued #14503 runbook/test fixes"
type: chore
status: active
date: 2027-01-02
branch: feat-one-shot-14503-token-rotation-rehearsal
issue: 14503
related_issues: [14450, 14503]
---

# Plan: Factory Runner Token-Rotation Rehearsal (#14450)

## Overview

Between A1 (`access`) and A2 (`host`), runbook `knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md` §3.2 requires rehearsing in-place rotation of the runner's Cloudflare Access service token (`soleur-factory-runner-staging`) before any host or Worker uses it. Live state at `access` was verified clean (`runner_apply steady` planned zero runner-owned changes, 0 deletes).

This PR commits:
1. `client_secret_version = 2` and `previous_client_secret_expires_at = "2027-01-01T00:00:00Z"` (literal integer and literal past UTC timestamp) on `cloudflare_zero_trust_access_service_token.factory_runner` in `apps/factory-orchestrator/infra/runner-access.tf`.
2. The queued wording and test-hygiene P3 items recorded on #14503 for this rehearsal PR (from #14742 VER-1..VER-3, VFY-1/2/4/6, and #15061's second review).

Merging this PR triggers no Terraform apply and no web-platform or registry deploy (checked `.github/workflows/`). The actual rotation runs post-merge via attended `runner_apply token-rotation` and owner-authorized `runner_apply token-rotation --apply <plan>`.

## User-Brand Impact

- **Worst the target user experiences if this fails, silently or loudly:** nothing directly. No runner host exists before A2 and no staging Worker binding reads this token until #14327 (Apply B).
- **If this leaks:** the PR contains only non-secret literals (`client_secret_version = 2`, past UTC timestamp) and runbook/test text.
- **Brand-survival threshold:** `none`
- **Reason:** staging-only internal runner Access token not yet consumed by any host or Worker; merge applies nothing.

## Observability

- **Layer coverage:**
  - Terraform static + mock validation: `infra-validation.yml` (`apps/factory-orchestrator/infra/tests/main.test.sh` + `terraform test`) catches any malformed `client_secret_version` / `previous_client_secret_expires_at` literal or Guard 1 drift.
  - Apply-time secret verification: `apps/factory-orchestrator/infra/scripts/runner-apply.sh` (`token-rotation` set) compares pre/post state secret digest and token `enabled`/`expires_at`, printing `secret=changed|unchanged|absent` and writing `$XDG_RUNTIME_DIR/factory-runner-apply/result.<UTC>.token-rotation.<rand>` with terminal `exit=<code>` (no secrets printed).
  - Expiry alerting: existing account-wide `cloudflare_notification_policy.service_token_expiry` in `apps/web-platform/infra/tunnel.tf`.
- **Silent failure modes & layer cites:**
  - Provider/API keeps old secret on version bump → detected by `runner-apply.sh` state secret comparison (`secret=unchanged`/`secret=absent`, runbook part 5).
  - Exported `TF_VAR_hcloud_token_factory` / `TF_VAR_cf_api_token_dns_edit` masking missing-token refusals in local `terraform test` → closed by setting both to `null` in `runner-stages.tftest.hcl` baseline `variables`.
- **Discoverability test (no SSH):**
  - `command`: `bash apps/factory-orchestrator/infra/tests/main.test.sh && terraform -chdir=apps/factory-orchestrator/infra test`
  - `expected`: all assertions pass with exit 0.

## Scope & Changes

1. `apps/factory-orchestrator/infra/runner-access.tf` — add `client_secret_version = 2` and `previous_client_secret_expires_at = "2027-01-01T00:00:00Z"` inside `cloudflare_zero_trust_access_service_token.factory_runner`.
2. `apps/factory-orchestrator/infra/tests/runner-stages.tftest.hcl` — set `hcloud_token_factory = null` and `cf_api_token_dns_edit = null` in top-level `variables` baseline.
3. `knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md` —
   - §2.2 item 2: point to `runner_server_type` in `runner.auto.tfvars` rather than naming a dated committed type inline.
   - §3.0: move "Record each go for a stage apply on the tracking issue before the command runs" into "Rules for every run" (rule 7) and point to it from §3.2 A1 authorization-hold blocks; note in "counts as started" that a refusal printed before `set <set> on app tree` also proves no apply started.
   - §3.4 (VER-1): change "When part 5 of the rotation procedure says not to bump again, A3 waits for the set that replaces the token." to "When part 5 of the rotation procedure asks for a set that replaces the token, A3 waits for it."
4. `knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md` —
   - Part 5 row 2 (VER-2 + VFY-4): scope "a refusal in the output" to a refusal of this run, explicitly excepting `another run already used this plan` and `errored.tfstate` (both report an earlier run — use the next row).
   - Part 5 row 6 (VER-3): change "or `/rotate` was called" to "or `/rotate` was called and this is the first bump after it".
5. `plugins/soleur/skills/plan/references/plan-sharp-edges.md` —
   - VFY-1 (#14790 bullet): change "No case may conclude that nothing happened from something ABSENT:" to "No case may conclude that nothing happened from something ABSENT alone: it needs positive evidence that the record is complete (for example an `exit=` line)."
6. `knowledge-base/project/learnings/2026-12-26-a-first-match-repair-table-read-a-missing-line-as-nothing-happened.md` —
   - VFY-6 (Problem item 2): clarify that a reboot or a logout removes the result file; a killed run leaves it without an `exit=` line.
   - VFY-4 (Solution bullet 1): except the `errored.tfstate` refusal alongside `another run already used this plan`.
   - VFY-2 (Session Error 2): note that the local timeout of the repo-wide ratchets was recorded for an earlier tree and no local run was recorded for the fix commits CI found red.
   - Solution bullet 3: note the rehearsal PR landed those queued points.

## Non-Goals

- Running `runner_apply token-rotation --apply` (post-merge operator-authorized hold, tracked on #14503).
- Alerts PR (F15, F16 — `betterstack-logs-alerts.tf` + `runner-observability-probe.sh`), which is its own separate PR before A2.
- A2 (`runner_stage = "host"`) tfvars PR.

## Acceptance Criteria

- [ ] `apps/factory-orchestrator/infra/runner-access.tf` declares literal `client_secret_version = 2` and `previous_client_secret_expires_at = "2027-01-01T00:00:00Z"` and passes `terraform fmt -check -recursive`.
- [ ] `apps/factory-orchestrator/infra/tests/runner-stages.tftest.hcl` baseline sets `hcloud_token_factory = null` and `cf_api_token_dns_edit = null`, and `TF_VAR_hcloud_token_factory=fake TF_VAR_cf_api_token_dns_edit=fake terraform -chdir=apps/factory-orchestrator/infra test` passes.
- [ ] All queued #14503 wording points (VER-1..VER-3, VFY-1/2/4/6, §2.2 item 2, §3.0 rule 7 + "counts as started") are applied accurately.
- [ ] `bash apps/factory-orchestrator/infra/tests/main.test.sh` and `terraform -chdir=apps/factory-orchestrator/infra test` (and `-test-directory=tests/tf-1.11`) pass with 0 failures.
- [ ] `soleur:review` panel + CTO ruling pass with 0 unresolved P1/P2 findings.
- [ ] Token sweep + ratchet lane print PASS and PR #15156 merges cleanly via auto-merge queue.
