---
title: "infra: re-enable DNSSEC on the soleur.ai zone in the Soleur Cloudflare account"
type: feat
date: 2026-12-31
slug: infra-reenable-soleur-ai-dnssec
branch: feat-one-shot-12982-soleur-ai-dnssec
issue: 12982
closes: []
priority: p2-medium
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# infra: re-enable DNSSEC on the soleur.ai zone in the Soleur Cloudflare account

## Enhancement Summary

**Deepened on:** 2026-12-31
**Sections enhanced:** 11 (`Research Insights`, `Phase 1.1`–`Phase 1.5`, `Files to Edit`, `Downtime & Cutover`, `Operator Holds`, `User-Brand Impact`, `Observability`, `Encryption Posture`, `Guard Contract`, `Scope Check`, `Test Scenarios`, `Sharp Edges`)
**Research & review agents used:**
- Domain rulings: `soleur:engineering:cto` (Rule interface `T1`–`T5`), `soleur:legal:clo` (`L1`–`L3`), `soleur:product:cpo` (`P1` sign-off C1–C5)
- Local research: `soleur:engineering:research:repo-research-analyst` + `learnings-researcher`
- Deepen-plan passes: `terraform-architect` + `deployment-verification-agent`, `security-sentinel` + `user-impact-reviewer`, `observability-coverage-reviewer` + `test-design-reviewer`, and Round-1 Implementation-Realism (§4.45 verify-the-negative + dropped-symbol sweep) + Precedent-Diff (§4.4)

### Key Improvements
1. **Prevented permanent false-FAIL on `api.soleur.ai` and `mail.soleur.ai`:** Live DoH proved `supabase.co` (`api.soleur.ai` CNAME target) and `onbuttondown.com` (`mail.soleur.ai` NS delegation) are unsigned, so `AD` is always `false` on `api.soleur.ai A` and `mail.soleur.ai NS`. Split `api.soleur.ai` into `CNAME` (`AD=true`) + `A` (`Status=0`), added missing `send.soleur.ai` (`MX`/`TXT`), `inbound.soleur.ai` (`MX`), and `_dmarc.soleur.ai` (`TXT`), and filtered `type=DS&do=true` strictly on `.type == 43` (excluding `type == 46` `RRSIG`).
2. **Prevented guaranteed preflight Check 10 failure:** Raw `curl '...&...'` trips `SUBST_REJECT_RE` (`&`) and `'"Status":0'` splits on `"` so `"Status"` vacuously matches `SERVFAIL` (`{"Status":2}`). Replaced `discoverability_test` with `bash scripts/followthroughs/soleur-ai-dnssec-12982.sh --status` emitting unambiguous quote-free tokens (`DNSSEC_NOERROR_UNSIGNED or DNSSEC_NOERROR_PENDING or DNSSEC_NOERROR_ACTIVE`), verified live with `discoverability-test-parser.ts` and `probe-verb-gate.sh`.
3. **Prevented guaranteed `terraform-drift-step-order.test.sh` break:** `cla_startup_failure` is pinned to `label - 1` directly above `Ensure infra-drift label exists`. Moved `soleur_ai_dnssec` placement to immediately AFTER `Email notification (tunnel zone ...)` and BEFORE `CLA pull_request_target startup_failure check`, pinned exact `split_top`-safe `if:`/`status:` clauses across all 5 reporters (including the existing-issue comment branch and `Prepare email content`), and added PyYAML workflow-wiring + sandbox mutant positive controls to `tests/scripts/test-soleur-ai-dnssec-drift.sh`.
4. **Resolved `_cf_admin_curl` conflict & hardened `soleur-ai-dnssec-drift.sh`:** Removed the incompatible `CF_API_BASE` test override (`_cf_admin_curl` hard-pins `https://api.cloudflare.com/client/v4/*`), enforced `--proto '=https' --tlsv1.2`, unconditional xtrace refusal, pre-masking token shape validation, and `set -uo pipefail` in the follow-through probe so transient errors never misreport `exit 1` (`FAIL`).
5. **Closed dropped-symbol, registration, and rollback gaps:** Added `knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md` (`:1063,1070`) and `domains.md` nameserver hygiene (`:9`) to `## Files to Edit`, pinned exact `test-all.sh` labels + both `AFFECTED_*_PATHS` arrays (including mandatory self-inclusion of `scripts/lib/test-affected-paths.sh`), verified `web-hosts-eu-pin.tftest.hcl` dry-run (`15 passed, 0 failed`), and corrected Branch B rollback for Cloudflare Registrar's RFC 8078 `pending-disabled` / `CDS 0 0 0 00` lifecycle (`.ai` DS TTL `3600 s`).

### New Considerations Discovered
- `cloudflare/cloudflare@4.52.7` `resourceCloudflareZoneDNSSECRead` returns a hard error on `status == "disabled"` while silently accepting `status == "pending-disabled"` with zero plan diff, and `Delete` sends `PATCH {"status":"disabled"}` (entering `pending-disabled` while keeping signing active).
- Editing `enforced_at`, `algorithm`, or `does_not_defend` in `scripts/encryption-posture-ledger.json` trips `posture_upgraded = True` in `scripts/pqc-public-claim-guard.test.sh:891-895` — safe in this PR because zero public legal/marketing/skill surfaces carry PQC changes, so do not bundle any public PQC copy changes here.

## Overview

During the 2026-11-18 Cloudflare account migration (`Ref #12931`, `ADR-329`), `soleur.ai` moved to a new zone (`951ce525552201ec6c696b24251abed7`) in the dedicated Soleur Cloudflare account (`66d4f93f7397f196544e9fe84c3557c2`), and `cloudflare_zone_dnssec.soleur_ai` in `apps/web-platform/infra/dns.tf` was count-gated off behind `var.cf_zone_dnssec_enabled` (`default = false`, locked by a variable validation in `apps/web-platform/infra/variables.tf`) to prevent adding a whole-domain DNSSEC validation failure mode mid-cutover. All migration phases in `#12931` are complete and `apply-web-platform-infra.yml` / `scheduled-terraform-drift.yml` are green on `main`.

Live read-only verification on `2026-12-31` confirms a clean slate: RDAP reports `registrar="Cloudflare, Inc"`, `nameservers=["laila.ns.cloudflare.com","lennon.ns.cloudflare.com"]`, `secureDNS.delegationSigned=false`; public DoH (`1.1.1.1`) reports zero `DS` records and `AD=false`; the Cloudflare DNSSEC API reports `status="disabled"` with `ds=null`; and `cloudflare_zone_dnssec.soleur_ai` is absent from Terraform state.

This plan:

1. Removes the migration-only `var.cf_zone_dnssec_enabled` latch and `count` meta-argument so `resource "cloudflare_zone_dnssec" "soleur_ai"` is unconditional and unindexed (CTO ruling `T1`, `2026-12-31`), and updates `apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl`.
2. Adds continuous out-of-band DNSSEC disable drift detection (`scripts/soleur-ai-dnssec-drift.sh` + `tests/scripts/test-soleur-ai-dnssec-drift.sh` including workflow-wiring & sandbox positive-control assertions) wired into `.github/workflows/scheduled-terraform-drift.yml` on the `apps/web-platform/infra` matrix leg (CTO ruling `T4`, `2026-12-31`).
3. Adds a zero-secret post-merge follow-through verification probe (`scripts/followthroughs/soleur-ai-dnssec-12982.sh` + `.test.sh`, with `--clean-slate`, `--stage1`, and `--status` modes) and enrolls `#12982` with the `follow-through` label so the sweeper transitions the tracker only once live `.ai` DS publication, RDAP `delegationSigned=true` DS agreement, and validating-resolver `AD=true` across all in-zone CPO C3 surfaces on both `1.1.1.1` and `8.8.8.8` hold, escalating to `ACTION REQUIRED` (`exit 5`) if propagation stalls past 72 hours (CTO rulings `T2` and `T5`, `2026-12-31`).
4. Updates code-coupled architecture, runbook, ops, and posture docs (`ADR-329`, `model.c4` + `model.likec4.json`, `cloudflare-account-migration.md`, `knowledge-base/operations/domains.md`, and `scripts/encryption-posture-ledger.json` prose/path references) while holding `scripts/encryption-posture-ledger.json` `pqc_status="disabled"`, `knowledge-base/legal/public-security-claim-ledger.md` row `P11`, and the 2026-11-18 post-mortem row at `open` until live `AD=true` is verified in a Phase 2 post-activation PR (CTO ruling `T3` and CLO rulings `L1`–`L2`, `2026-12-31`).

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform)

## Research Insights

### Premise Validation (Phase 0.6)

- **Issue `#12982`:** verified `OPEN` (`gh issue view 12982`, `2026-12-31`); labels `priority/p2-medium`, `domain/engineering`, `type/security`.
- **Related issues:** `#12931` verified `OPEN` (all migration checklist items ticked complete; remaining Phase 5 items are unrelated old-account deletions). `#13091` (`rundevoo.run` DNSSEC stuck `pending` >8 days due to Cloudflare Registrar → `.run` DS submission stall) verified `OPEN` — directly motivates the bounded 72h stall escalation in `T5`.
- **Collision pre-check (`collision-precheck.sh 12982`):** the only open PR referencing `#12982` is `#15100`, which is this branch's own draft PR (`headRefName: feat-one-shot-12982-soleur-ai-dnssec`, 0 files). Running `test-all.sh` PIDs belong to unrelated worktree `feat-one-shot-broker-switch-steps-agent-texts-11637`. No competing work.
- **Verified live facts (read-only, 2026-12-31 ~22:34–23:05 UTC):**
  - RDAP (`https://rdap.identitydigital.services/rdap/domain/soleur.ai`): `registrar="Cloudflare, Inc"`, `nameservers=["laila.ns.cloudflare.com","lennon.ns.cloudflare.com"]`, `secureDNS.delegationSigned=false` (`dsData` key absent when unsigned).
  - DoH (`https://cloudflare-dns.com/dns-query` & `https://dns.google/resolve`): `NS=laila/lennon.ns.cloudflare.com`, `DS=none`, `A` (`do=true`) `Status=0`, `AD=false`; `supabase.co` `DS` empty (unsigned); `onbuttondown.com` `DS` empty (unsigned); `.ai` DS TTL measured live on `nic.ai` = `3600 s` (1 h), and `type=DS&do=true` returns both `type:43` (`DS`) and `type:46` (`RRSIG`).
  - Cloudflare API (`GET /zones/951ce525552201ec6c696b24251abed7/dnssec` via Doppler `soleur/prd_terraform` `CF_API_TOKEN`, verified active token id prefix `b0b1fa3a`): `success=true`, `status="disabled"`, `ds=null`, `key_tag=null`, `algorithm=null`, `modified_on=null`.
  - Terraform state (`terraform -chdir=apps/web-platform/infra state list | grep -i dnssec`): `NOT_IN_STATE`.
  - Doppler `soleur/prd_terraform`: zero keys matching `DNSSEC` (`CF_ZONE_DNSSEC_ENABLED` absent).
  - Recent `apply-web-platform-infra.yml` (runs `53037210265`, `53026604099`, `53022846806`) and `scheduled-terraform-drift.yml` (runs `53012995777`, `52912525236`, `52808184969`) on `main`: all `success`.
- **Mechanism vs ADR corpus:** checked `ADR-329` (Decision 4 locks `cf_zone_dnssec_enabled=false` pending `#12982`), `ADR-136` (`cloudflare_zone_dnssec` explicitly adjudicated `OUT` of entrypoint enumeration), and `ADR-343` (Class C classical signing, anti-premature-claim contract, `disclosed_as: "not-publicly-claimed"`). No conflict with rejected alternatives.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**

- **P1:** Terraform declares `cloudflare_zone_dnssec.soleur_ai` unconditionally on zone `var.cf_zone_id` (`951ce525552201ec6c696b24251abed7`) with no Doppler `TF_VAR_*` disable latch, and `apply-web-platform-infra.yml` creates it cleanly through the routine push-to-main path.
- **P2:** `soleur.ai` DNSSEC transitions cleanly (`disabled -> pending -> active`) with zero `SERVFAIL` across all user-impacting surfaces (`soleur.ai`, `www.soleur.ai`, `app.soleur.ai`, `api.soleur.ai`, apex `MX`/`TXT`, `send.soleur.ai` `MX`/`TXT`, `inbound.soleur.ai` `MX`, `_dmarc.soleur.ai` `TXT`, `mail.soleur.ai` `NS`) and a DS-safe two-branch rollback contract.
- **P3:** Issue `#12982` remains open until automated, zero-secret verification proves live `.ai` DS publication, RDAP `delegationSigned=true` DS agreement, and validating-resolver `AD=true` across all in-zone surfaces on both `1.1.1.1` and `8.8.8.8`, escalating to `ACTION REQUIRED` if propagation stalls past 72 hours.
- **P4:** Out-of-band DNSSEC disable or `pending-disabled` drift on `soleur.ai` (where provider v4.52.7 `Read` either errors opaquely on `disabled` or silently no-ops on `pending-disabled`) is caught by `scheduled-terraform-drift.yml` and routed to the drift issue, email, and Sentry monitor channels.
- **P5:** Code-coupled architecture, runbook, ops, and posture records reflect committed state without making premature live-active security claims before `AD=true` is measured.

**Cut List:**

- Retaining `variable "cf_zone_dnssec_enabled"` (`default = true`) + `count` → P1 → cut per CTO ruling `T1` (`2026-12-31`): `cloudflare_zone_dnssec.soleur_ai` is absent from state today and lives in the routine push-apply target list where `doppler run --name-transformer tf-var` runs; deleting the migration-only variable closes the `TF_VAR_cf_zone_dnssec_enabled` override surface and avoids `[0]` index debt.
- Wiring a new Cloudflare zone-DNS-read secret into `scheduled-followthrough-sweeper.yml` → P3 → cut per CTO ruling `T5` (`2026-12-31`): public DoH (`1.1.1.1` + `8.8.8.8`) + RDAP cryptographically proves live signing and DS agreement with zero secrets, while `scheduled-terraform-drift.yml` (`T4`) already covers `GET /zones/{id}/dnssec` using existing `prd_terraform` `CF_API_TOKEN`.
- Flipping `scripts/encryption-posture-ledger.json` `pqc_status` to `"vendor-blocked"` and editing `public-security-claim-ledger.md` row `P11` in this PR → P5 → cut per CTO ruling `T3` and CLO ruling `L1` (`2026-12-31`): held until Phase 2 post-activation PR after live `status=active` + `AD=true` is measured.

### Mechanism Facts Measured (Including Deepen-Plan Verification)

- **Provider pin & binary schema (`apps/web-platform/infra/.terraform.lock.hcl` + `terraform providers schema -json` on `cloudflare/cloudflare` `4.52.7`):**
  - `zone_id` is `required: true` (ForceNew); `id` and `modified_on` are `optional: true, computed: true`; `status`, `algorithm`, `digest`, `digest_algorithm`, `digest_type`, `ds`, `flags`, `key_tag`, `key_type`, `public_key` are **`computed: true` ONLY** (`dnssec_multi_signer` and `dnssec_presigned` do NOT exist in v4.52.7; `lifecycle { ignore_changes = [status] }` is redundant and warns).
  - `Create` sends `PATCH /zones/{id}/dnssec` (`status: "active"`), stores the immediate `pending` response + DS metadata in state, and returns immediately (never blocks 1–2 days).
  - `Read` returns zero diff (`No changes`) while `status == "pending"`, while `status == "active"`, AND silently on `status == "pending-disabled"`, while throwing a hard error (`already disabled`) on `status == "disabled"` (`resource_cloudflare_zone_dnssec.go:78-80`).
  - `Delete` sends `PATCH /zones/{id}/dnssec` (`status: "disabled"`), transitioning to `pending-disabled` (keeping signing active while publishing RFC 8078 `CDS 0 0 0 00` / `CDNSKEY 0 3 0 AA==` for Cloudflare Registrar auto-DS removal).
- **Isolated `terraform test` dry-run verified (`web-hosts-eu-pin.tftest.hcl`):** Running the exact planned edits to `dns.tf`, `variables.tf`, and `web-hosts-eu-pin.tftest.hcl` against pinned provider `4.52.7` passed **`15 passed, 0 failed`**, confirming `run "dnssec_planned_by_default"` evaluates cleanly under `mock_provider "cloudflare" {}`.
- **API token (`apps/web-platform/infra/main.tf` default `provider "cloudflare"`, `variables.tf` `cf_api_token`):** uses `CF_API_TOKEN` from Doppler `soleur/prd_terraform` (Tunnel, Access, DNS, Notifications permissions). `Zone:DNS:Edit` covers `PATCH /zones/{id}/dnssec` (proven on `infra/rundevoo-run/bootstrap.sh`). Live `GET /zones/$CF_ZONE_ID/dnssec` with `CF_API_TOKEN` returned `200 success=true`.
- **Push-apply gate trace (`.github/workflows/apply-web-platform-infra.yml`):**
  - `-target=cloudflare_zone_dnssec.soleur_ai` is already present at `apply-web-platform-infra.yml:498`.
  - `tests/scripts/lib/destroy-guard-filter-web-platform.jq`: `+ create cloudflare_zone_dnssec.soleur_ai` produces `plan_ok=true` and `0` on all 10 counters.
  - `tests/scripts/lib/deploy-policy-gate.sh`, `jump-holder-gate.sh`, `preapply-entrypoint-gate.sh` (adjudicated `OUT` in `tests/scripts/test-preapply-entrypoint-gate.sh:685` and `ADR-136:80`), `apply-refusals.sh`, and `bastion-host-replace-gate.sh`: all pass with 0 findings and no `[ack-destroy]`.
  - Rollback PR deleting `cloudflare_zone_dnssec.soleur_ai`: `resource_deletes=1`, `destroy_count=1` → requires own-line `[ack-destroy]` in merge commit, zero non-ackable HALTs tripped.
- **Drift workflow step ordering & `cf_tunnel_zone_id` (`.github/workflows/scheduled-terraform-drift.yml`, `apps/web-platform/infra/tunnel.tf:488-491`, `plugins/soleur/test/terraform-drift-*.test.sh`):**
  - `output "cf_tunnel_zone_id"` (`tunnel.tf:488-491`) outputs `cloudflare_record.deploy.zone_id` (`951ce525552201ec6c696b24251abed7`, Soleur account).
  - `plugins/soleur/test/terraform-drift-step-order.test.sh:259` strictly asserts `cla_startup_failure` (`:1574`) sits at `label - 1` directly above `Ensure infra-drift label exists` (`:1629`).
  - Therefore `DNSSEC posture (soleur.ai)` (`id: soleur_ai_dnssec`, `if: always() && matrix.directory == 'apps/web-platform/infra'`) MUST sit **immediately AFTER `Email notification (tunnel zone — drift, or the issue channel is unreachable)` (`:1548`) and BEFORE `CLA pull_request_target startup_failure check` (`:1574`)**.
  - `t4.py` (`terraform-drift-step-order.test.sh:299-313,385-391`) requires `steps.soleur_ai_dnssec.outcome == 'failure'` INSIDE the existing `always() && (... || ...)` disjunction on `Ensure infra-drift label exists`, `Prepare email content`, and `Email notification (drift/error)`, and `&& steps.soleur_ai_dnssec.outcome != 'failure'` inside the `'ok'` branch of `Sentry check-in (final)` (`:2081`).
  - `scheduled-terraform-drift.yml` is `354,266` bytes vs the `490,000`-byte cap (`workflow-file-size.test.ts:32`, ~135 KB headroom).
- **Precedent-Diff Summary (§4.4):**
  - **`scripts/soleur-ai-dnssec-drift.sh` vs `scripts/rundevoo-dns-set-equality.sh`:** matches hardcoded `CF_API_BASE="https://api.cloudflare.com/client/v4"` (required by `_cf_admin_curl` at `apps/cla-evidence/scripts/_cf-admin-token.sh:46-55`), `red`/`green` defined before `source`, unconditional xtrace refusal (`case "$-" in *x*)` + `SHELLOPTS == *xtrace*`), PATH-stubbed `curl` unit tests with `EXPECTED_TESTS` conservation; strengthens precedent by also asserting `.success == true`, passing `--proto '=https' --tlsv1.2`, and including PyYAML workflow-wiring + sandbox mutant positive controls.
  - **`scripts/followthroughs/soleur-ai-dnssec-12982.sh` vs `scripts/followthroughs/inngest-stunnel-pqc-13778.sh` + `scripts/sweep-followthroughs.sh`:** matches `set -uo pipefail` (no `-e` so transient tool/parse faults exit `3` `CANNOT ESTABLISH`, never `1` `FAIL`), exact `SOLEUR_FT_EARLIEST` env var forwarded by `FT_LAUNCHER` (`scripts/sweep-followthroughs.sh:178,826`), zero secrets (`FT_ARM=sweep`), `# RETIREMENT:` header, `100755` exec bit on both `.sh` and `.test.sh`, and `AFFECTED_SCRIPTS_FOLLOWTHROUGHS_SOLEUR_AI_DNSSEC_12982_PATHS` in `test-affected-paths.sh`.

### Institutional Learnings Applied

- `knowledge-base/project/learnings/integration-issues/2026-04-10-context7-terraform-provider-version-mismatch.md`: `cloudflare_zone_dnssec` in v4.52.x has only `zone_id` (no `status`, `dnssec_multi_signer`, `dnssec_presigned`, or `ignore_changes = [status]`).
- `knowledge-base/project/learnings/2026-06-05-followthrough-pr-body-prose-closes-keyword-autocloses-tracker.md` & `2026-09-17-the-sentence-i-wrote-to-prevent-the-close-is-what-assigned-it.md`: PR title and body must contain ZERO closing-keyword adjacencies to `#12982`; verify `gh pr view <PR> --json closingIssuesReferences` equals `[]` after every PR body edit.
- `knowledge-base/project/learnings/2026-09-17-followthrough-directive-on-existing-issue-three-silent-traps.md`: ensure `follow-through` label is present on `#12982`, directive is column-0 unfenced with full `script=scripts/followthroughs/soleur-ai-dnssec-12982.sh`, and dry-run `scheduled-followthrough-sweeper.yml` on branch before merge.
- `knowledge-base/project/learnings/2026-10-01-a-followthrough-probe-s-earliest-gate-was-also-its-deadline.md`: set `earliest=` to the apply UTC timestamp (not +48h) so `exit 2` (`NOT YET`) is live during propagation and `exit 5` (`ACTION REQUIRED`) triggers cleanly at +72h.
- `knowledge-base/project/learnings/test-failures/2026-12-01-my-failable-stubs-exited-without-reading-and-ci-ignores-sigpipe.md`: failable stubs in `.test.sh` drain stdin (`cat >/dev/null`) before exiting and run under ignored SIGPIPE.
- `knowledge-base/project/learnings/2026-12-03-a-comment-only-sweep-of-one-stale-state-needs-the-subject-grep-not-the-edited-lines.md`: sweep every stale `cf_zone_dnssec_enabled` / `DNSSEC locked off` mention across `dns.tf`, `variables.tf`, `web-hosts-eu-pin.tftest.hcl`, `ADR-329`, `model.c4`, `cloudflare-account-migration.md`, `domains.md`, and `encryption-posture-ledger.json` in one pass.

### CLAUDE.md / AGENTS Conventions Applied

- `hr-all-infrastructure-provisioning-servers`: DNSSEC activation goes exclusively through Terraform (`apps/web-platform/infra/dns.tf`) via `apply-web-platform-infra.yml`.
- `hr-menu-option-ack-not-prod-write-auth` & `hr-technical-fork-is-not-an-operator-question`: all five technical forks (`T1`–`T5`) are ruled by the CTO agent, legal posture (`L1`–`L3`) by the CLO agent, user-brand sign-off (`P1`) by the CPO agent; production-mutating merge is split as `Operator-authorizes: gh pr merge <PR>`.
- `hr-weigh-every-decision-against-target-user-impact`, `hr-observability-as-plan-quality-gate`, `hr-observability-layer-citation`, `hr-no-ssh-fallback-in-runbooks`, `wg-use-closes-n-in-pr-body-not-title-to`.

## Open Code-Review Overlap

Queried open `code-review` issues (`gh issue list --label code-review --state open --limit 200`) against planned file paths (`dns.tf`, `variables.tf`, `web-hosts-eu-pin.tftest.hcl`, `scheduled-terraform-drift.yml`, `encryption-posture-ledger.json`):

- `#15068` (`docs(infra): five P3 follow-ups on the per-host tunnel verify runbook rows and parity test`) — **Acknowledge:** unrelated to DNSSEC (`verify-tunnel-ingress-origin.sh` runbook/parity test P3s; remains open for its own cycle).
- `#13854` (`Pin every graded apply line and workflow-level keys for host-creating jobs in other workflows`) — **Acknowledge:** unrelated to DNSSEC (`apply-web-platform-infra.yml` host-creating jobs; this PR does not modify `apply-web-platform-infra.yml`; remains open).
- `#7098` (`ci: audit the 56 run: bodies whose set omits -e against GitHub's inherited bash -e`) — **Acknowledge:** repo-wide shell-flag audit; all new workflow `run:` steps in this PR explicitly declare `set -euo pipefail` (remains open).

## Proposed Solution

Implement `#12982` in two cleanly separated phases — **Phase 1 (this PR)** enables DNSSEC unconditionally in Terraform, wires live drift and follow-through verification, and updates code-coupled docs without premature active claims; **Phase 2 (post-activation PR, after `#12982`'s probe reaches `PASS`)** retires the one-shot probe, tightens the drift probe from `active|pending` to `active`-only, flips `scripts/encryption-posture-ledger.json` `pqc_status` to `"vendor-blocked"` and `public-security-claim-ledger.md` row `P11` using the CLO-drafted wording, and flips the 2026-11-18 post-mortem `#12982` row to `resolved`.

## Technical Approach

### Implementation Phases (Phase 1 — This PR)

#### Phase 1.1: Terraform & `tftest` Unlock (CTO Ruling T1)

1. **`apps/web-platform/infra/dns.tf`** (`cloudflare_zone_dnssec.soleur_ai` block):
   - Remove the `# Off during the #12931 cutover...` comment and `count = var.cf_zone_dnssec_enabled ? 1 : 0` line so the resource is unconditional and unindexed:
     ```hcl
     # DNSSEC for soleur.ai -- chain of trust via DS record at .ai registry.
     # Cloudflare Registrar auto-propagates DS records via CDS/CDNSKEY scanning.
     # Status transitions: disabled -> pending -> active (1-2 days for registry propagation).
     # Status is computed-only in provider v4.x (not configurable); out-of-band disable or
     # pending-disabled drift is probed by scripts/soleur-ai-dnssec-drift.sh in
     # scheduled-terraform-drift.yml.
     # Verify: dig +dnssec soleur.ai @1.1.1.1
     resource "cloudflare_zone_dnssec" "soleur_ai" {
       zone_id = var.cf_zone_id
     }
     ```
   - Run `terraform fmt -check` on `apps/web-platform/infra/dns.tf` (required by `generate-apex-rollback-pr.test.sh`). Do NOT edit `apps/web-platform/infra/fixtures/dns.tf.pr4a-baseline`.
2. **`apps/web-platform/infra/variables.tf`**:
   - Delete `variable "cf_zone_dnssec_enabled"` (`:662-671`) and its validation block completely.
   - Update both `:638` (`cf_zone_plan_pro and cf_zone_dnssec_enabled`) and `:640` (`Those two each carry a validation`) in the CTO D9 comment header to singular `cf_zone_plan_pro`, noting that `cf_zone_dnssec_enabled` was removed and DNSSEC enabled unconditionally under `#12982`. Avoid `/* */` block comments (`test-eu-location-allowset-parity.sh:113`).
3. **`apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl`**:
   - Replace `run "reject_zone_dnssec_enabled"` (`:300-306`) with `run "dnssec_planned_by_default"` (`command = plan`, `plan_options { target = [cloudflare_zone_dnssec.soleur_ai] }`, asserting `cloudflare_zone_dnssec.soleur_ai.zone_id == var.cf_zone_id`), mirroring `lb_planned_with_web2_drained_by_default` and `jump-holder-role.tftest.hcl` (`15 passed, 0 failed` verified in dry-run).
   - Update `:290-291` comment above `run "reject_zone_plan_pro"` so it names `cf_zone_plan_pro` alone.

#### Phase 1.2: Continuous Out-of-Band DNSSEC Drift Probe (CTO Ruling T4)

1. **`scripts/soleur-ai-dnssec-drift.sh`** (new, mode `100755`):
   - `set -euo pipefail`.
   - Unconditional xtrace refusal (`case "$-" in *x*) ... exit 78 ;; esac` and `[[ "${SHELLOPTS:-}" == *xtrace* ]]` check, matching `scripts/rundevoo-dns-set-equality.sh:57-59` and `lint-shell-trace-credential-refusal-repo`).
   - Define `red()` and `green()` helpers BEFORE sourcing `apps/cla-evidence/scripts/_cf-admin-token.sh` (`_cf-admin-token.sh:16-20`).
   - Hardcode `CF_API_BASE="https://api.cloudflare.com/client/v4"` (NO env override — `_cf_admin_curl` hard-pins `https://api.cloudflare.com/client/v4/*` to prevent bearer redirection).
   - Validate `CLOUDFLARE_API_TOKEN` (non-empty, matches `^[A-Za-z0-9._~+/=-]+$`) and `CF_ZONE_ID` (`^[0-9a-f]{32}$`), exiting `1` on invalid/missing inputs.
   - Call `_cf_admin_curl "$CLOUDFLARE_API_TOKEN" "$CF_API_BASE/zones/$CF_ZONE_ID/dnssec" --proto '=https' --tlsv1.2 --max-time 30 -fsS` (enforcing `min_tls_version: "1.2"` at the connecting code).
   - Parse `.success` and `.result.status` via `jq` (NEVER echo raw HTTP response body bytes on error — emit only parsed status, `.errors[0].code`, or curl rc per `observability-coverage-reviewer.md:58`):
     - Accept `active` or `pending` (`exit 0`, printing `soleur.ai dnssec posture ok: status=<status>`). (Tightened to `active`-only in Phase 2.)
     - Fail closed (`exit 1`) on `disabled`, `pending-disabled`, empty/unknown status, `success != true`, curl error, or malformed JSON, emitting `::error::soleur_ai_dnssec_drift ...`.
2. **`tests/scripts/test-soleur-ai-dnssec-drift.sh`** (new, mode `100755`):
   - **Instrument self-test + accounting conservation (`EXPECTED_TESTS`, `pass + fail == EXPECTED_TESTS`)** and strict stdin-draining `curl` PATH stub (ignored SIGPIPE, rejecting unexpected URLs/argv with `exit 64`, asserting `CURL_LOG` non-empty before verifying bearer token arrived on stdin only, never argv).
   - **Probe unit tests:** `active` (`exit 0`), `pending` (`exit 0`), `disabled` (`exit 1`), `pending-disabled` (`exit 1`), missing/unknown status (`exit 1`), `success: false` (`exit 1`), curl transport failure / non-JSON (`exit 1`), missing/malformed `CF_ZONE_ID` or `CLOUDFLARE_API_TOKEN` (`exit 1`), xtrace (`bash -x`) (`exit 78`), `--proto =https --tlsv1.2` flags present in `curl` argv, stdin-only bearer check.
   - **Workflow-wiring & sandbox positive-control section** (`TERRAFORM_DRIFT_WF="${TERRAFORM_DRIFT_WF:-$REPO_ROOT/.github/workflows/scheduled-terraform-drift.yml}"` + PyYAML `split_top` parser):
     - Verifies step `id: soleur_ai_dnssec` shape (`if: always() && matrix.directory == 'apps/web-platform/infra'`, `working-directory: apps/web-platform/infra`, `timeout-minutes` 1..5, no `continue-on-error`, `terraform output -raw cf_tunnel_zone_id`, pre-mask token validation + `::add-mask::`, `env -i` invocation of `scripts/soleur-ai-dnssec-drift.sh`).
     - Verifies step order: strictly AFTER `token_drift`, `ssh_token_drift`, and `Email notification (tunnel zone ...)`, and strictly BEFORE `cla_startup_failure`, `Ensure infra-drift label exists`, and `Enforce token-drift result`.
     - Verifies top-level fold-in on all 5 reporters (`Ensure infra-drift label exists`, `Create or update drift issue` + `DNSSEC_PROBE_FAILED` on BOTH existing-comment and new-issue branches, `Prepare email content` + `DNSSEC_PROBE_FAILED` additive subject/body, `Email notification (drift/error)`, and `Sentry check-in (final)`).
     - **In-suite sandbox positive controls (must-FAIL on `mktemp` copy of workflow):** (a) removing `steps.soleur_ai_dnssec.outcome == 'failure'` from a reporter `if:` fails wiring RED (Guard 1 Row 3); (b) moving `soleur_ai_dnssec` before `token_drift` or after `cla_startup_failure` fails order RED (Guard 1 Row 4).
3. **`.github/workflows/scheduled-terraform-drift.yml`**:
   - Insert step `DNSSEC posture (soleur.ai)` (`id: soleur_ai_dnssec`, `if: always() && matrix.directory == 'apps/web-platform/infra'`, `working-directory: apps/web-platform/infra`, `timeout-minutes: 2`) **immediately AFTER `Email notification (tunnel zone — drift, or the issue channel is unreachable)` (`:1548`) and BEFORE `CLA pull_request_target startup_failure check` (`:1574`)**.
   - Use `if ! ZONE_ID=...` / `if ! CF_TOKEN=...` (passing `lint-workflow-errexit-capture.py`), validate `CF_TOKEN` against `^[A-Za-z0-9._~+/=-]+$` BEFORE `printf '::add-mask::%s\n' "$CF_TOKEN"`, and invoke under `env -i PATH="$PATH" HOME="$HOME" CLOUDFLARE_API_TOKEN="$CF_TOKEN" CF_ZONE_ID="$ZONE_ID" bash "${GITHUB_WORKSPACE}/scripts/soleur-ai-dnssec-drift.sh"`.
   - Fold `steps.soleur_ai_dnssec.outcome == 'failure'` INSIDE the parenthesized `||` group on `Ensure infra-drift label exists` (`:1639`), `Create or update drift issue` (`:1647`), `Prepare email content` (`:1918`), and `Email notification (drift/error)` (`:2042`), and `&& steps.soleur_ai_dnssec.outcome != 'failure'` inside the `'ok'` branch of `Sentry check-in (final)` (`:2081`).
   - Add `DNSSEC_PROBE_FAILED: ${{ steps.soleur_ai_dnssec.outcome == 'failure' }}` (and `EXIT_CODE` on `Create or update drift issue`), using `${DNSSEC_PROBE_FAILED:-}` / `${EXIT_CODE:-}` defaults (preserving `terraform-drift-sentry-leg.test.sh`), handling BOTH existing-issue comments and new-issue bodies plus additive `SUBJ_PARTS`/`TYPE_PARTS` and HTML body in `Prepare email content`.

#### Phase 1.3: Zero-Secret Follow-Through Verification Probe (CTO Rulings T2 & T5, CPO C2 & C3)

1. **`scripts/followthroughs/soleur-ai-dnssec-12982.sh`** (new, mode `100755`):
   - `set -uo pipefail` (deliberately NO `-e` so transient curl/jq/python faults map cleanly to `exit 3` `CANNOT ESTABLISH` instead of aborting as `exit 1` `FAIL`).
   - Credential posture header: **zero secrets** (`secrets=` omitted; runs under `env -i` with public HTTPS reads only). Includes `# RETIREMENT:` header listing `scripts/followthroughs/soleur-ai-dnssec-12982.{sh,test.sh}`, `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv` (and note not to lower `MIN_PROBES` in `followthrough-exec-bit.test.sh` unless Phase 1 raised it).
   - Satisfies all 6 rules of `scripts/lint-followthrough-varq-ban.sh` (zero `${VAR:?}`, zero banned Sentry credential tokens anywhere in `.sh` or `.test.sh`, zero `author_association`, valid tracked paths).
   - Hardcodes the 3 canonical public HTTPS endpoints (no URL env overrides; test seam `DNSSEC_12982_NOW_EPOCH` validated `^[0-9]+$` + `DNSSEC_12982_RETRY_SLEEP` default `2`, `0` in tests; test via PATH-stubbed `curl`):
     - `https://cloudflare-dns.com/dns-query`
     - `https://dns.google/resolve`
     - `https://rdap.identitydigital.services/rdap/domain/soleur.ai`
   - Hardened `curl` flags on every call: `--disable --noproxy '*' --proto '=https' --proto-redir '=https' --tlsv1.2 --max-redirs 0 -fsS --max-time 15` (and `--max-time 5` in `--status` mode so Check 10 finishes in ~1–2 s).
   - **Exact CPO C3 query matrix** (queried on BOTH Cloudflare DoH and Google DoH with `do=true`; every row asserts `Status == 0`, `CD != true`, and ≥1 `.Answer[]` entry matching the expected numeric RRtype so `NODATA` never passes vacuously):
     - **In-zone signed surfaces (require `AD == true` on `PASS`):**
       - `soleur.ai` `A` (`type=1`), `www.soleur.ai` `A` (`type=1`), `app.soleur.ai` `A` (`type=1`), `api.soleur.ai` `CNAME` (`type=5`)
       - `soleur.ai` `MX` (`type=15`), `soleur.ai` `TXT` (`type=16`), `send.soleur.ai` `MX` (`type=15`), `send.soleur.ai` `TXT` (`type=16`), `inbound.soleur.ai` `MX` (`type=15`), `_dmarc.soleur.ai` `TXT` (`type=16`)
       - `soleur.ai` `DS` (`type=43` filtered strictly from `.Answer[]` so `type=46` `RRSIG` is excluded; `.name` lowercased with trailing `.` stripped; `AD == true` on `PASS`)
     - **External-target / delegated surfaces (require `Status == 0` + non-empty typed Answer; `AD` NOT required because targets `supabase.co` and `onbuttondown.com` are unsigned):**
       - `api.soleur.ai` `A` (`type=1`)
       - `mail.soleur.ai` `NS` (`type=2`)
   - **DS normalization:** split DoH `type == 43` `data` on whitespace → `<int keyTag> <int algorithm> <int digestType> <UPPER_CONCAT_HEX_DIGEST>` (validating integers + even-length `^[0-9A-F]+$`); parse RDAP `.secureDNS.dsData // []` into identical canonical tuples; sort & deduplicate sets before comparing (supports RFC 4034 digest whitespace and multi-DS key rollovers).
   - **Four CLI modes:**
     - **Default (sweeper follow-through mode):**
       - `exit 3` (`CANNOT ESTABLISH`): unset/invalid `SOLEUR_FT_EARLIEST`, missing tools (`curl`/`jq`/`python3`), HTTP/network failure, or malformed JSON.
       - `exit 1` (`FAIL` — immediate regardless of age `< 72h`): any C3 surface returns `Status != 0` (`SERVFAIL`/`NXDOMAIN`) or empty typed Answer or `CD == true`; OR non-empty `DS`/`dsData` sets disagree across CF DoH / Google DoH / RDAP; OR RDAP `delegationSigned == true` with empty `dsData`; OR a resolver observes non-empty `DS` while returning `AD == false` on `soleur.ai A` after 1 retry (`DNSSEC_12982_RETRY_SLEEP`, default `2s` anycast-skew guard).
       - `exit 0` (`PASS` — sweeper closes `#12982`): all C3 surfaces `Status == 0` + typed Answer on both resolvers, identical non-empty normalized `DS` across CF DoH + Google DoH + RDAP (`delegationSigned == true`), and `AD == true` on `DS` + all 10 in-zone signed surfaces on both resolvers.
       - `exit 2` (`NOT YET`): all C3 surfaces `Status == 0` + typed Answer, no resolver sees DS+`AD=false` after retry, DS not yet uniformly propagated across both resolvers + RDAP (including future `SOLEUR_FT_EARLIEST`), AND `now_epoch - earliest_epoch < 259200` (72 hours).
       - `exit 5` (`ACTION REQUIRED`): same incomplete/pending state with `now_epoch - earliest_epoch >= 259200` (72 hours elapsed — registrar DS propagation stalled; escalate per `#13091`).
     - **`--clean-slate` (CPO C2 pre-flight, ignores `SOLEUR_FT_EARLIEST`):** exits `0` ONLY when RDAP `delegationSigned == false`, `dsData` is empty, DoH `DS` is empty on both resolvers, and all C3 surfaces return `Status == 0` + non-empty typed Answer; exits `1` if any stale DS or resolution failure exists; exits `3` on transport/parse failure.
     - **`--stage1` (CPO C3 post-apply check, ignores `SOLEUR_FT_EARLIEST`):** exits `0` when all C3 surfaces return `Status == 0` + non-empty typed Answer on both resolvers with zero `SERVFAIL` and no DS mismatch (`AD=false` or `AD=true` both accepted); exits `1` on any surface failure or DS mismatch; exits `3` on transport/parse failure.
     - **`--status` (fast ~1–2 s preflight Check 10 discoverability probe, ignores `SOLEUR_FT_EARLIEST`, `--max-time 5`):** queries `soleur.ai` `A` (`do=true`) and `DS` (`do=true`) on `cloudflare-dns.com/dns-query`, printing exactly one unambiguous quote-free token and exiting `0` on healthy states (`DNSSEC_NOERROR_UNSIGNED`, `DNSSEC_NOERROR_PENDING`, `DNSSEC_NOERROR_ACTIVE`), or exiting `1` printing `DNSSEC_FAIL_SERVFAIL` / `DNSSEC_FAIL_MISMATCH`, or exiting `3` printing `DNSSEC_UNVERIFIED` on transport/JSON error.
2. **`scripts/followthroughs/soleur-ai-dnssec-12982.test.sh`** (new, mode `100755`):
   - Offline PATH-stubbed `curl` suite with `assert_fixture_dir`, ADR-193 instrument self-test, `MIN_CASES` + `PASS + FAIL == CASES` conservation, stdin-draining stubs under ignored SIGPIPE, rejecting unexpected URLs/argv (`exit 64`), and testing exact exit code + stdout line/count across:
     - Full `PASS` (`exit 0`): all 10 in-zone surfaces `AD=true`, `api.soleur.ai A` + `mail.soleur.ai NS` `Status=0` with `AD=false`, `type=43` filtered alongside `type=46` `RRSIG`, lowercase CF hex matching uppercase Google/RDAP hex, multi-DS rollover set equality.
     - `NOT YET` (`exit 2`): unsigned `< 72h` (`259199s`), partial propagation (RDAP has DS while DoH caches don't yet, `< 72h`), and future `SOLEUR_FT_EARLIEST`.
     - `ACTION REQUIRED` (`exit 5`): unsigned at exact boundary `259200s` (72h).
     - `FAIL` (`exit 1`): `SERVFAIL` (`Status=2`) on `api.soleur.ai`, `send.soleur.ai MX`, `inbound.soleur.ai MX`, or `soleur.ai` even at age `< 72h`; DS present with `AD=false` persisting across retry; DS keyTag/digest disagreement between DoH and RDAP; RDAP `delegationSigned=true` with empty `dsData`; empty `Answer` (`NODATA`) on a required surface.
     - `CANNOT ESTABLISH` (`exit 3`): curl failure, malformed JSON, unset/invalid `SOLEUR_FT_EARLIEST`.
     - `--clean-slate` (`exit 0` unsigned clean; `exit 1` stale DS in RDAP or DoH).
     - `--stage1` (`exit 0` healthy unsigned/pending across all C3 surfaces; `exit 1` on `send.soleur.ai` `SERVFAIL`).
     - `--status` (`DNSSEC_NOERROR_UNSIGNED`, `DNSSEC_NOERROR_ACTIVE`, `DNSSEC_FAIL_SERVFAIL`, `DNSSEC_FAIL_MISMATCH`).
3. **Suite registration & shard manifest:**
   - Add two single-line `run_suite` registrations in `scripts/test-all.sh` directly below existing single-line registrations (preserving the registration-only exemption):
     - `  run_suite "tests/scripts/soleur-ai-dnssec-drift" bash tests/scripts/test-soleur-ai-dnssec-drift.sh` (directly below `tests/scripts/rundevoo-dns-set-equality` at `:7673`; NO `test-` prefix in the label!).
     - `  run_suite "scripts/followthroughs/soleur-ai-dnssec-12982" bash scripts/followthroughs/soleur-ai-dnssec-12982.test.sh` (directly below an existing `scripts/followthroughs/...` entry).
   - Add BOTH contiguous arrays in `scripts/lib/test-affected-paths.sh`:
     - `AFFECTED_TESTS_SCRIPTS_SOLEUR_AI_DNSSEC_DRIFT_PATHS` (`.github/workflows/scheduled-terraform-drift.yml`, `apps/cla-evidence/scripts/_cf-admin-token.sh`, `scripts/soleur-ai-dnssec-drift.sh`, `tests/scripts/test-soleur-ai-dnssec-drift.sh`, `scripts/lib/test-affected-paths.sh`).
     - `AFFECTED_SCRIPTS_FOLLOWTHROUGHS_SOLEUR_AI_DNSSEC_12982_PATHS` (`scripts/followthroughs/soleur-ai-dnssec-12982.sh`, `scripts/followthroughs/soleur-ai-dnssec-12982.test.sh`, `scripts/lib/test-affected-paths.sh`).
   - Run `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write` AFTER editing `scripts/test-all.sh` to update `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`.

#### Phase 1.4: Code-Coupled Documentation, Runbook & Ledger Path Hygiene (CTO Ruling T3, CLO Rulings L1–L3)

1. **`knowledge-base/engineering/architecture/decisions/ADR-329-cloudflare-zone-resources-live-on-the-soleur-account-r2-stays.md`**:
   - Add an amended note under Decision 4 and a dated `## Addendum — 2026-12-31 (#12982): DNSSEC re-enabled unconditionally on soleur.ai` recording that `cf_zone_dnssec_enabled` and its validation were deleted, `cloudflare_zone_dnssec.soleur_ai` is unconditional in `dns.tf`, `cf_zone_plan_pro` is the one remaining locked-off flag, out-of-band disable / `pending-disabled` drift is probed by `scripts/soleur-ai-dnssec-drift.sh`, and live `.ai` DS / `AD=true` verification is tracked by `scripts/followthroughs/soleur-ai-dnssec-12982.sh`.
2. **`knowledge-base/engineering/architecture/diagrams/model.c4`** + regenerated **`knowledge-base/engineering/architecture/diagrams/model.likec4.json`**:
   - Update the single sentence in `cloudflare.description` (`The soleur.ai zone runs on the Free plan, with DNSSEC gated off (cf_zone_dnssec_enabled=false, locked by validation; re-enable tracked by #12982).`) to: `The soleur.ai zone runs on the Free plan, with DNSSEC enabled unconditionally in Terraform (cloudflare_zone_dnssec.soleur_ai; out-of-band disable probed by scheduled-terraform-drift.yml; live .ai DS propagation and AD=true verification tracked by #12982).`
   - Run `bash scripts/regenerate-c4-model.sh` to update `model.likec4.json` and run `bash plugins/soleur/test/c4-count-parity.test.sh` + `apps/web-platform/test/c4-code-syntax.test.ts` + `c4-canonical-mirror.test.ts`.
3. **`knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md`** (`:1063,1070`):
   - Update the off-by-default flags paragraph so `cf_zone_plan_pro` is the sole remaining locked-off flag and record that `cf_zone_dnssec_enabled` was removed and DNSSEC enabled unconditionally under `#12982` (matching how `#12983` updated `cf_load_balancing_enabled` on lines `:1064-1068`).
4. **`knowledge-base/operations/domains.md`** (`:9` and `:50`):
   - Update the `DNSSEC` row (`:50`, currently stale `expected active by 2026-04-12`) to reflect Terraform-enabled DNSSEC on the Soleur-account zone (`951ce525…`), pending Cloudflare Registrar → `.ai` DS propagation and live `AD=true` verification tracked in `#12982`, and update the stale `soleur.ai` nameservers cell (`:9`) from `ns1.cloudflare.com, ns2.cloudflare.com` to `laila.ns.cloudflare.com, lennon.ns.cloudflare.com`.
5. **`scripts/encryption-posture-ledger.json`** (per CLO ruling `L1`/`L2` & CTO ruling `T3` — exact CLO Phase 1 wording):
   - Keep `pqc_status: "disabled"`, `disclosed_as: "not-publicly-claimed"`, and `tracking_issue: "#12982"`.
   - Drop the deleted `; apps/web-platform/infra/variables.tf (cf_zone_dnssec_enabled)` from `enforced_at` (leaving `"apps/web-platform/infra/dns.tf (cloudflare_zone_dnssec.soleur_ai)"`) and update `algorithm`, `does_not_defend`, and `notes` to the CLO-drafted Phase 1 wording.
   - Run `python3 scripts/lint-encryption-posture.py --repo-sweep` and `bash scripts/pqc-public-claim-guard.test.sh` to confirm PASS (zero public PQC copy changes bundled in this PR).
6. **Files deliberately HELD until Phase 2 (post-activation PR, after `#12982` follow-through passes):**
   - `scripts/encryption-posture-ledger.json` `pqc_status` flip (`"disabled"` → `"vendor-blocked"`, `tracking_issue: "#13768"`, CLO-drafted Phase 2 wording).
   - `knowledge-base/legal/public-security-claim-ledger.md` row `P11` (CLO-drafted Phase 2 wording; stays `advisory`, `Do not claim = yes`).
   - `knowledge-base/engineering/operations/post-mortems/soleur-ai-cloudflare-account-move-outage-2026-11-18-postmortem.md` (`:166` historical action-item text + `Status: open` → `resolved` once live `AD=true` is verified).
   - `scripts/soleur-ai-dnssec-drift.sh` tightening (`active|pending` → `active`-only).
   - Retirement of `scripts/followthroughs/soleur-ai-dnssec-12982.{sh,test.sh}` and its `test-all.sh` / `test-affected-paths.sh` / manifest rows.

#### Phase 1.5: Pre-Merge & Post-Merge Verification Protocol

1. **Before merge (PR ready & CI green):**
   - Run `bash scripts/followthroughs/soleur-ai-dnssec-12982.sh --clean-slate` (CPO C2 clean-slate pre-flight -> exit 0) and verify `GET /zones/$CF_ZONE_ID/dnssec` still reads `status="disabled"` via `prd_terraform`.
   - Run `bash scripts/followthroughs/soleur-ai-dnssec-12982.sh --status` -> confirm `DNSSEC_NOERROR_UNSIGNED` (exit 0).
   - Dry-run the real follow-through sweeper on this branch (`gh workflow run scheduled-followthrough-sweeper.yml --ref feat-one-shot-12982-soleur-ai-dnssec -f dry_run=true`) and verify `gh pr view 15100 --json closingIssuesReferences` equals `[]`.
   - Respect `Operator-authorizes: gh pr merge 15100` during Mon–Fri CET business hours (prefer Mon–Wed CET morning so the 24–48h `.ai` DS propagation lands inside business hours) outside active design-partner demos/launches (CPO C5, CTO T2).
2. **Immediately post-merge (after `apply-web-platform-infra.yml` push run finishes green):**
   - Confirm `apply-web-platform-infra.yml` `leg1_apply` succeeded and created `cloudflare_zone_dnssec.soleur_ai`.
   - Run read-only `GET /zones/$CF_ZONE_ID/dnssec` via `prd_terraform` (`status` in `{"pending","active"}`, non-null `ds`/`key_tag`/`algorithm=13`) and run `scripts/soleur-ai-dnssec-drift.sh` (expect `exit 0`).
   - Run `bash scripts/followthroughs/soleur-ai-dnssec-12982.sh --stage1` (expect `exit 0`, proving CPO C3 Stage-1 `NOERROR` across all 12 surface queries on both `1.1.1.1` and `8.8.8.8`).
   - Trigger `gh workflow run scheduled-terraform-drift.yml --ref main` (`wg-after-merging-a-pr-that-adds-or-modifies`) and confirm `soleur_ai_dnssec` passes.
   - Enroll `#12982` with label `follow-through` and column-0 unfenced directive `<!-- soleur:followthrough script=scripts/followthroughs/soleur-ai-dnssec-12982.sh earliest=<apply-UTC> -->` and post Stage-1 evidence comment on `#12982`.

## Files to Edit

All paths verified via `git ls-files`:

- `apps/web-platform/infra/dns.tf` — remove `count` and migration-gate comment from `cloudflare_zone_dnssec.soleur_ai`
- `apps/web-platform/infra/variables.tf` — delete `variable "cf_zone_dnssec_enabled"` and update CTO D9 comment header (`:638,640`)
- `apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl` — replace `reject_zone_dnssec_enabled` with `dnssec_planned_by_default` and update comment (`:290-291`)
- `.github/workflows/scheduled-terraform-drift.yml` — insert `DNSSEC posture (soleur.ai)` step (`id: soleur_ai_dnssec`) after `tunnel_zone` email (`:1548`) and before `cla_startup_failure` (`:1574`), and fold failure outcome into label, drift-issue (both existing-comment & new-issue branches), email (additive subject/body), and Sentry check-in reporters
- `scripts/encryption-posture-ledger.json` — remove deleted `cf_zone_dnssec_enabled` reference from `cloudflare.dnssec_soleur_ai.enforced_at` and update prose to CLO Phase 1 wording (holding `pqc_status: "disabled"`, `disclosed_as: "not-publicly-claimed"`, `tracking_issue: "#12982"`)
- `scripts/test-all.sh` — register `tests/scripts/soleur-ai-dnssec-drift` and `scripts/followthroughs/soleur-ai-dnssec-12982` (single-line additions preserving registration-only exemption)
- `scripts/lib/test-affected-paths.sh` — add `AFFECTED_TESTS_SCRIPTS_SOLEUR_AI_DNSSEC_DRIFT_PATHS` (5 paths incl. workflow, `_cf-admin-token.sh`, and self) and `AFFECTED_SCRIPTS_FOLLOWTHROUGHS_SOLEUR_AI_DNSSEC_12982_PATHS` (3 paths incl. self)
- `scripts/suite-durations.tsv` — updated via `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write`
- `scripts/suite-shard-legs.tsv` — updated via `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write`
- `knowledge-base/engineering/architecture/decisions/ADR-329-cloudflare-zone-resources-live-on-the-soleur-account-r2-stays.md` — amend Decision 4 + add `2026-12-31` addendum
- `knowledge-base/engineering/architecture/diagrams/model.c4` — update `cloudflare` node description sentence for `soleur.ai` DNSSEC
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — regenerated via `bash scripts/regenerate-c4-model.sh`
- `knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md` — update off-by-default flags paragraph (`:1063,1070`) removing `cf_zone_dnssec_enabled` from the locked-off list
- `knowledge-base/operations/domains.md` — replace stale `2026-04-12` DNSSEC row (`:50`) and update stale nameservers cell (`:9`) to `laila`/`lennon.ns.cloudflare.com`

## Files to Create

- `scripts/soleur-ai-dnssec-drift.sh` (mode `100755`) — fail-closed Cloudflare API DNSSEC posture drift probe for `soleur.ai`
- `tests/scripts/test-soleur-ai-dnssec-drift.sh` (mode `100755`) — offline unit tests + PyYAML workflow-wiring & sandbox positive-control suite for `soleur-ai-dnssec-drift.sh`
- `scripts/followthroughs/soleur-ai-dnssec-12982.sh` (mode `100755`) — zero-secret public DoH + RDAP follow-through probe (`--clean-slate`, `--stage1`, `--status`, and default sweeper modes) for `#12982`
- `scripts/followthroughs/soleur-ai-dnssec-12982.test.sh` (mode `100755`) — offline unit test suite for `soleur-ai-dnssec-12982.sh`

## Infrastructure (IaC)

### Terraform changes

- **Root:** `apps/web-platform/infra` (existing R2 remote backend `soleur-terraform-state`, key `web-platform/terraform.tfstate`).
- **Modified files:** `apps/web-platform/infra/dns.tf`, `apps/web-platform/infra/variables.tf`, `apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl`.
- **Resource:** `cloudflare_zone_dnssec.soleur_ai` (`zone_id = var.cf_zone_id`, unconditional, unindexed).
- **Provider & version pin:** `cloudflare/cloudflare` `4.52.7` (`~> 4.0`, pinned in `apps/web-platform/infra/.terraform.lock.hcl`). No new providers, no lockfile changes.
- **Credentials / sensitive variables:** zero new sensitive variables (`hr-tf-variable-no-operator-mint-default`); reuses the existing default Cloudflare provider variable (`cf_api_token` in `apps/web-platform/infra/variables.tf`, backed by `CF_API_TOKEN` in Doppler `soleur/prd_terraform`, verified active with `Zone:DNS:Edit`).

### Apply path

- **Path:** Routine push-to-main targeted apply via `.github/workflows/apply-web-platform-infra.yml` (`leg1_apply`, which already includes `-target=cloudflare_zone_dnssec.soleur_ai`). Zero host replaces, zero cloud-init changes, zero SSH.
- **Expected diff:** `1 to add, 0 to change, 0 to destroy` (`+ cloudflare_zone_dnssec.soleur_ai`).
- **Downtime / blast radius:** Zero downtime under verified clean-slate preconditions (no pre-existing DS record at `.ai`). Blast radius if a stale/mismatched DS existed is whole-domain `SERVFAIL` across `soleur.ai`, `www`, `app`, `api`, and email (`single-user incident`).

### Host fan-out

- Not applicable: `cloudflare_zone_dnssec.soleur_ai` is a Cloudflare zone API resource with zero `terraform_data` SSH provisioners and zero Hetzner host touches.

### Distinctness / drift safeguards

- `var.cf_zone_id` is already validated against the old moved zone id (`5af02a2f…`) in `variables.tf` (`ADR-329` Decision 2).
- Deleting `var.cf_zone_dnssec_enabled` closes the `TF_VAR_cf_zone_dnssec_enabled` Doppler override vector completely.
- Because provider v4.52.7 `Read` silently no-ops on `pending-disabled` and fails opaquely on `disabled`, `scripts/soleur-ai-dnssec-drift.sh` in `scheduled-terraform-drift.yml` provides the authoritative out-of-band disable safeguard.

### Vendor-tier reality check

- Cloudflare DNSSEC and Cloudflare Registrar automatic `CDS`/`CDNSKEY` → `.ai` DS propagation are included on the **Free** plan (`$0/mo`, zero paid tier required). Confirmed by `soleur.ai` Free zone + Cloudflare Registrar documentation and `infra/rundevoo-run` (also Free plan + Cloudflare Registrar).

## Downtime & Cutover

- **Operation & affected surfaces:** Enabling DNSSEC signing on `soleur.ai` (`951ce525552201ec6c696b24251abed7`), affecting `soleur.ai`, `www.soleur.ai`, `app.soleur.ai`, `api.soleur.ai` (Supabase Auth / GitHub OAuth), and email (`@soleur.ai`, `send.soleur.ai`, `inbound.soleur.ai`, `_dmarc.soleur.ai`, `mail.soleur.ai`).
- **Zero-downtime path (default):**
  1. **Pre-apply clean-slate gate (CPO C2):** Run `bash scripts/followthroughs/soleur-ai-dnssec-12982.sh --clean-slate` and read `GET /zones/$CF_ZONE_ID/dnssec` immediately before merge. Require `delegationSigned=false`, zero `DS` at `.ai` on both `1.1.1.1` and `8.8.8.8`, and `status="disabled"`. Fail closed on any stale DS record.
  2. **Stage 1 — Zone signing (`disabled -> pending`, 0 s downtime):** Merging during Mon–Fri CET business hours (prefer Mon–Wed CET morning) outside active partner demos/launches (CPO C5) triggers `apply-web-platform-infra.yml` to create `cloudflare_zone_dnssec.soleur_ai`. Cloudflare signs the zone and publishes `DNSKEY`/`RRSIG`/`CDS`/`CDNSKEY` while `.ai` has no DS yet, so validating resolvers continue serving `NOERROR` (`AD=false`) without interruption. Immediately verify Stage 1 via `bash scripts/followthroughs/soleur-ai-dnssec-12982.sh --stage1` (all 12 CPO C3 queries on `1.1.1.1` and `8.8.8.8`).
  3. **Stage 2 — Automatic DS propagation (`pending -> active`, 1–2 days, 0 s downtime):** Cloudflare Registrar scans `CDS`/`CDNSKEY` and submits the matching `DS` record to `.ai`. Because the zone is already validly signed before the DS is published, validating resolvers transition atomically from `NOERROR (AD=false)` to `NOERROR (AD=true)`. `scripts/followthroughs/soleur-ai-dnssec-12982.sh` verifies full C3 surface `NOERROR`, `AD=true` on all 10 in-zone signed surfaces + `DS`, and RDAP/DoH DS agreement, escalating `exit 5` (`ACTION REQUIRED`) if stalled `>= 72h`.
- **Two-branch DS-safe rollback contract (CPO C4 — bare `git revert` or `DELETE /zones/{id}/dnssec` while DS is live is FORBIDDEN):**
  - **Branch A — While `status="pending"` AND zero `DS` at `.ai` (verified by both RDAP `delegationSigned=false` and DoH `DS=none` on `1.1.1.1` & `8.8.8.8`):** Safe to disable DNSSEC directly via a coordinated PR editing `apps/web-platform/infra/dns.tf` (removing `resource "cloudflare_zone_dnssec" "soleur_ai"`, carrying own-line `[ack-destroy]` for `resource_deletes=1`), `apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl`, `scripts/soleur-ai-dnssec-drift.sh`, and `tests/scripts/test-soleur-ai-dnssec-drift.sh` (relaxing the drift script/test to accept `disabled` rather than deleting the workflow step and shard manifest mid-incident).
  - **Branch B — Once ANY `DS` record is published or cached at `.ai` (`delegationSigned=true` or non-empty DoH `DS`):**
    1. **FORBIDDEN while DS is live or cached at `.ai`:** never call `DELETE /zones/{id}/dnssec`, never change nameservers, and never merge a bare `git revert` without coordinating `scripts/soleur-ai-dnssec-drift.sh`.
    2. **Planned rollback on Cloudflare Registrar (no manual "Delete DS" button exists):** Merge a coordinated PR (with own-line `[ack-destroy]`) touching `apps/web-platform/infra/dns.tf`, `apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl`, `scripts/soleur-ai-dnssec-drift.sh`, and `tests/scripts/test-soleur-ai-dnssec-drift.sh`: removing `cloudflare_zone_dnssec.soleur_ai` makes provider `v4.52.7` `Delete` send `PATCH {"status":"disabled"}` → **`pending-disabled`**, which **keeps zone signing active** while publishing RFC 8078 `CDS 0 0 0 00` / `CDNSKEY 0 3 0 AA==` so Cloudflare Registrar automatically removes the `.ai` DS record — AND relaxing `scripts/soleur-ai-dnssec-drift.sh` (plus its test) to accept `pending-disabled`/`disabled` during the 24–48h drain avoids false drift pages without touching `scheduled-terraform-drift.yml` or the shard manifest mid-incident.
    3. **Drain verification:** Wait until RDAP reports `delegationSigned == false`, wait at least one `.ai` DS TTL (**3600 s / 1 h**, measured live), confirm `DS = none` on both `1.1.1.1` and `8.8.8.8`, and confirm `GET /zones/{id}/dnssec` reads `status == "disabled"` before any subsequent key or nameserver change.
    4. **Emergency `SERVFAIL` (mismatched DS) or `pending-disabled` stuck >48h:** Open a Cloudflare Registrar Support ticket (Registrar/Billing category, available on Free plan) requesting immediate EPP DS deletion at Identity Digital (`.ai`); never force-delete zone keys until `.ai` DS is absent and TTL has expired.
- **Out-of-band contingency (CPO C5):** Proactive announcement is not required (zero-downtime DNS maintenance). If `SERVFAIL` ever occurs, `@soleur.ai` email is affected; notify active beta pilots via out-of-band channel (Discord / founder direct contact; X `@soleur_ai` if public impact > 15 min) in plain language (no DNSSEC/DS/SERVFAIL jargon; confirm user code/data is unaffected).

## Architecture Decision (ADR/C4)

### ADR

- **Amend `ADR-329`** (`knowledge-base/engineering/architecture/decisions/ADR-329-cloudflare-zone-resources-live-on-the-soleur-account-r2-stays.md`): update Decision 4 note and append dated addendum `2026-12-31 (#12982)` recording the removal of `cf_zone_dnssec_enabled`, unconditional `cloudflare_zone_dnssec.soleur_ai`, and the `scheduled-terraform-drift.yml` DNSSEC posture probe. No new ADR ordinal needed (this completes the deferred item already tracked in `ADR-329` Decision 4).

### C4 views

- **Completeness check (all three `.c4` files read in full + `plugins/soleur/test/c4-count-parity.test.sh` run: 13/13 PASS):**
  - **External human actors checked:** `founder`, `emailSender`, `betaContact`, `contributor`, `publicReader`, `supportUser` — no new actors, no access-relationship changes.
  - **External systems checked:** `cloudflare` (already modeled in `model.c4`, included in `context` and `containers` views of `views.c4`), `publicResolvers` (already modeled in `model.c4`, included in `context` view), `betterstack`, `sentry`, `github`, `doppler` — no new vendors or external systems.
  - **Containers / data stores checked:** `platform.infra.*`, `platform.webapp.*` — unchanged.
  - **Derived cardinalities (`c4-count-parity.test.sh`):** 0 new workflows, 0 new cron monitors, 0 new Resend emitters, 0 new agents — all 9 embedded counts (`C1`–`C9`) stay unchanged (13/13 PASS).
  - **Required `.c4` edit:** `model.c4` `cloudflare.description` currently states the falsified clause `with DNSSEC gated off (cf_zone_dnssec_enabled=false, locked by validation; re-enable tracked by #12982)`. Updating that clause to reflect unconditional Terraform enablement pending `#12982` live verification + regenerating `model.likec4.json` via `bash scripts/regenerate-c4-model.sh` is an in-scope Phase 1.4 task. No changes to `views.c4` or `spec.c4`.

### Sequencing

- `ADR-329` addendum and `model.c4` / `model.likec4.json` land in Phase 1 (this PR), stating clearly that Terraform enables DNSSEC while live `.ai` DS propagation and `AD=true` verification remain tracked in `#12982`.

## Operator Holds

<!-- Format per plugins/soleur/skills/ship/references/operator-holds.md -->

- Hold: Operator-authorizes: gh pr merge 15100
  Reason: Merging to `main` immediately triggers `.github/workflows/apply-web-platform-infra.yml` (push to `main`, no environment reviewer gate) to create `cloudflare_zone_dnssec.soleur_ai` and enable live DNSSEC on `soleur.ai` (`single-user incident` blast radius; CTO ruling `T2`, `hr-menu-option-ack-not-prod-write-auth`, CPO Condition C5 Mon–Fri CET business-hours window — prefer Mon–Wed CET morning so 24–48h `.ai` DS propagation lands inside business hours). Wait for an explicit in-session typed `go` naming the exact `gh pr merge 15100` command.

## User-Brand Impact

- **If this lands broken, the user experiences:** Whole-domain `SERVFAIL` across every validating DNS resolver (`1.1.1.1`, `8.8.8.8`, corporate and ISP resolvers) for `soleur.ai` and `www.soleur.ai` (marketing site, docs, `/pricing/#apply`), `app.soleur.ai` (founder web app), `api.soleur.ai` (Supabase Auth and GitHub OAuth sign-in), and `@soleur.ai` / `send.soleur.ai` / `inbound.soleur.ai` / `_dmarc.soleur.ai` / `mail.soleur.ai` email delivery (under `DMARC p=reject`). Because `soleur.ai` is HSTS-preloaded, affected users have zero browser click-through bypass.
  - Prospect: cannot load `soleur.ai`, docs, or apply form.
  - Authenticated app user / beta pilot: cannot load `app.soleur.ai` or sign in through `api.soleur.ai` (email or GitHub OAuth).
  - Legal-document signer: cannot load `/legal/*` pages.
  - Email correspondent / billing customer: outbound and inbound `@soleur.ai` mail fails DNS/DKIM/DMARC validation.
  - Inbound ops mail / webhook callers: `inbound.soleur.ai` Resend Inbound MX feeding `ops@soleur.ai` triage and GitHub App webhooks to `app.soleur.ai/api/webhooks/github` fail delivery.
  - Admin via Access: `deploy.soleur.ai`, `ssh.soleur.ai`, and `registry.soleur.ai` become unresolvable, halting deploys and CI pushes.
- **If this leaks, the user's data / workflow / money is exposed via:** No user data or credential is exposed directly by DNSSEC signing (public `DNSKEY`/`RRSIG`/`DS` records only); if `CF_API_TOKEN` used by `scripts/soleur-ai-dnssec-drift.sh` leaked into workflow logs or argv, an attacker could mutate `soleur.ai` DNS records, Cloudflare Tunnel, or Access policies (mitigated by stdin-only `_cf_admin_curl` with hardcoded `api.cloudflare.com` pin, pre-mask shape validation + `::add-mask::`, `env -i`, unconditional xtrace refusal `exit 78`, and zero raw HTTP body echoing).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Confirmed `single-user incident` (matching `ADR-329` ruling `D6` and CPO plan-time assessment `P1`) because a DNSSEC DS mismatch takes down the entire primary domain with zero bypass and breaks login, site, webhooks, and email for every validating-resolver user at a pre-validation beta stage where Soleur is recruiting 3–5 hand-picked Segment B design partners.
- **CPO plan-time sign-off:** `Approved with conditions` (2026-12-31, `soleur:product:cpo`) — Conditions C1–C5 satisfied in `## User-Brand Impact`, `## Downtime & Cutover`, `## Operator Holds`, and Phase 1.3/1.5. `soleur:engineering:review:user-impact-reviewer` will run at review time.

## Observability

```yaml
liveness_signal:
  what: "Cloudflare zone DNSSEC status (active or pending) via scheduled-terraform-drift.yml + public DoH/RDAP DS & AD=true verification via scheduled-followthrough-sweeper.yml + Better Stack uptime monitors on soleur.ai, www.soleur.ai, app.soleur.ai"
  cadence: "twice daily (06:00 & 18:00 UTC drift check) + daily (18:00 UTC follow-through sweeper) + 60s-180s Better Stack uptime probes"
  alert_target: "GitHub infra-drift issue + ops email (notify-ops-email) + Sentry cron monitor scheduled-terraform-drift + #12982 follow-through comment/escalation"
  configured_in: ".github/workflows/scheduled-terraform-drift.yml (soleur_ai_dnssec step), scripts/soleur-ai-dnssec-drift.sh, scripts/followthroughs/soleur-ai-dnssec-12982.sh, apps/web-platform/infra/uptime-alerts.tf"

error_reporting:
  destination: "Sentry cron monitor scheduled-terraform-drift (via ./.github/actions/sentry-heartbeat) + GitHub Actions workflow run log + Better Stack uptime alerts"
  fail_loud: "soleur-ai-dnssec-drift.sh emits ::error::soleur_ai_dnssec_drift (parsed status/code only, zero raw HTTP body) and exits 1 on disabled/pending-disabled/API failure (driving Sentry monitor error + infra-drift issue + ops email); soleur-ai-dnssec-12982.sh exits 1 immediately on SERVFAIL/DS-mismatch/AD-false-with-DS and exits 5 (ACTION REQUIRED) after 72h pending stall"

failure_modes:
  - mode: "Terraform apply fails to enable cloudflare_zone_dnssec.soleur_ai (API 403/5xx or state error)"
    detection: "Layer 6 (workflow run log / ::error::) in apply-web-platform-infra.yml leg1_apply step + notify-apply-failure job"
    alert_route: "GitHub Actions failure notification + ops email via apply-web-platform-infra.yml notify-apply-failure"
  - mode: "Out-of-band Cloudflare dashboard DNSSEC disable or pending-disabled (where provider v4.52.7 Read silently no-ops on pending-disabled or errors opaquely on disabled)"
    detection: "Layer 6 (workflow run log / ::error::) + Sentry monitor (scheduled-terraform-drift status=error) via scripts/soleur-ai-dnssec-drift.sh in scheduled-terraform-drift.yml"
    alert_route: "GitHub infra-drift issue + notify-ops-email + Sentry scheduled-terraform-drift monitor alert"
  - mode: "Cloudflare Registrar -> .ai DS submission stalls in pending >72h (the #13091 rundevoo.run failure class)"
    detection: "Layer 6 (workflow run log) in scheduled-followthrough-sweeper.yml running scripts/followthroughs/soleur-ai-dnssec-12982.sh (exit 5 ACTION REQUIRED at >= 72h)"
    alert_route: "ACTION REQUIRED comment posted on #12982 by scheduled-followthrough-sweeper.yml"
  - mode: "DS/zone signing mismatch causing SERVFAIL on soleur.ai, www, app, api, or email surfaces"
    detection: "Layer 6 (workflow run log) via scripts/followthroughs/soleur-ai-dnssec-12982.sh (exit 1 immediate FAIL on SERVFAIL or DS-with-AD-false across all 12 CPO C3 queries on 1.1.1.1 & 8.8.8.8) + Better Stack external uptime monitors (soleur_apex, soleur_www_redirect, app, app_health)"
    alert_route: "Immediate Better Stack ops alert (email + Slack) + FAIL comment on #12982"

logs:
  where: "GitHub Actions workflow run logs (apply-web-platform-infra.yml, scheduled-terraform-drift.yml, scheduled-followthrough-sweeper.yml) and Better Stack uptime incident logs"
  retention: "90 days (GitHub Actions default retention); Better Stack uptime incident history"

discoverability_test:
  command: bash scripts/followthroughs/soleur-ai-dnssec-12982.sh --status
  expected_output: "DNSSEC_NOERROR_UNSIGNED or DNSSEC_NOERROR_PENDING or DNSSEC_NOERROR_ACTIVE"
```

## Encryption Posture

```yaml
# ADR-140 & ADR-343 hybrid PQC-by-default declaration.
# Re-enabling Cloudflare DNSSEC adds Class C asymmetric DNS signing (ECDSA P-256, Algorithm 13,
# non-HNDL public DNS integrity) and introduces NO new persistent data store and NO new
# network transport connection. Existing stores/connections touched indirectly by the DNSSEC
# API calls are declared below with zero boilerplate and disclosed_as: "not-publicly-claimed".
at_rest:
  - store: cloudflare_r2_bucket.terraform_state_soleur (soleur-terraform-state, key web-platform/terraform.tfstate)
    mechanism: provider-managed:Cloudflare R2 Server-Side Encryption (AES-256-GCM; https://developers.cloudflare.com/r2/reference/data-security/, retrieved_on 2026-12-09)
    symmetric_key_bits: 256
    pqc_status: symmetric-256-grover-safe
    evidence: "apps/web-platform/infra/main.tf (backend s3 soleur-terraform-state); Cloudflare R2 Data Security docs https://developers.cloudflare.com/r2/reference/data-security/ retrieved_on 2026-12-09"
    defends_against: "Physical disk theft or raw storage-media compromise at Cloudflare R2 data centers"
    does_not_defend: "Compromised R2 S3 credentials, unauthorized Terraform state pull by an actor holding AWS_ACCESS_KEY_ID/AWS_SECRET_ACCESS_KEY, or DNS spoofing before DNSSEC reaches status=active + AD=true"
    disclosed_as: not-publicly-claimed
    live_verification: unavailable:provider-managed R2 internal key management not directly inspectable via API

in_transit:
  - connection: "GitHub Actions runner (apply-web-platform-infra.yml / scheduled-terraform-drift.yml) -> api.cloudflare.com:443 (Cloudflare DNSSEC API)"
    enforced_at: "apps/web-platform/infra/main.tf (provider cloudflare); scripts/soleur-ai-dnssec-drift.sh (_cf_admin_curl --proto '=https' --tlsv1.2 -> https://api.cloudflare.com/client/v4)"
    tls: "TLS 1.3 + X25519MLKEM768 (Cloudflare API edge supports hybrid PQ KEX; preserves classical TLS 1.2+ fallback)"
    min_tls_version: "1.2"
    cert_verification: "on"
    pqc_kex: hybrid-mlkem
    pqc_evidence: "scripts/encryption-posture-ledger.json providers[] Cloudflare api.cloudflare.com:443 expected_kex_group=X25519MLKEM768 (probed by scripts/probe-pqc-compliance.sh)"
    does_not_defend: "Compromised CF_API_TOKEN credential, rogue Cloudflare account admin disabling DNSSEC out-of-band, or post-quantum forgery of Class C ECDSA P-256 DNSSEC RRSIGs"
    disclosed_as: not-publicly-claimed
  - connection: "GitHub Actions runner (scheduled-followthrough-sweeper.yml) -> cloudflare-dns.com:443 & dns.google:443 (public read-only DoH)"
    enforced_at: "scripts/followthroughs/soleur-ai-dnssec-12982.sh (curl --proto '=https' --proto-redir '=https' --tlsv1.2 --max-redirs 0)"
    tls: "TLS 1.3 + X25519MLKEM768 (Cloudflare and Google DoH edges support hybrid PQ KEX; preserves classical TLS 1.2+ fallback)"
    min_tls_version: "1.2"
    cert_verification: "on"
    pqc_kex: hybrid-mlkem
    pqc_evidence: "Cloudflare and Google public HTTPS edges negotiate TLS 1.3 X25519MLKEM768 (public read-only DNS metadata only)"
    does_not_defend: "Compromise of an upstream public DoH provider response (mitigated by cross-checking both Cloudflare and Google DoH plus .ai RDAP)"
    disclosed_as: not-publicly-claimed
  - connection: "GitHub Actions runner (scheduled-followthrough-sweeper.yml) -> rdap.identitydigital.services:443 (public .ai registry RDAP)"
    enforced_at: "scripts/followthroughs/soleur-ai-dnssec-12982.sh (curl --proto '=https' --proto-redir '=https' --tlsv1.2 --max-redirs 0)"
    tls: "TLS 1.3 with classical TLS 1.2+ fallback (Identity Digital .ai registry RDAP TLS KEX is vendor-managed)"
    min_tls_version: "1.2"
    cert_verification: "on"
    pqc_kex: vendor-blocked
    pqc_evidence: "rdap.identitydigital.services (.ai registry RDAP) TLS KEX is third-party registry-controlled and carries public non-sensitive RDAP metadata only (tracked under #13768)"
    does_not_defend: "Compromise of Identity Digital RDAP responses or BGP hijack of a CA-issued certificate (mitigated by cross-checking RDAP dsData against both Cloudflare and Google DoH DS RRsets)"
    disclosed_as: not-publicly-claimed
```

**Class C Asymmetric Primitive Note (`scripts/encryption-posture-ledger.json`):** `cloudflare.dnssec_soleur_ai` (ECDSA P-256 Algorithm 13) is ADR-343 Class C (short-lived DNSSEC signatures, non-HNDL). Per CLO ruling `L1` and CTO ruling `T3`, it remains `pqc_status: "disabled"` and `disclosed_as: "not-publicly-claimed"` during Phase 1 (updating only `enforced_at` and prose to remove the deleted `cf_zone_dnssec_enabled` reference), and flips to `pqc_status: "vendor-blocked"` (`tracking_issue: "#13768"`, `disclosed_as: "not-publicly-claimed"`) in Phase 2 once live `status="active"` and `AD=true` are measured.

## Guard Contract

### Guard 1 — `scripts/soleur-ai-dnssec-drift.sh` + Workflow Wiring (Out-of-Band DNSSEC Disable Drift Guard)

**Property.** Any out-of-band disable, pending-disable, unreadable status, or API error on `soleur.ai` DNSSEC (`GET /zones/{cf_tunnel_zone_id}/dnssec`) fails `scheduled-terraform-drift.yml` on the `apps/web-platform/infra` leg and reaches the `infra-drift` issue, ops email, and `scheduled-terraform-drift` Sentry monitor without skipping `Cloudflare token drift` or breaking `cla_startup_failure == label - 1`.

**Assembly.** Structural chokepoint is the single invocation of `scripts/soleur-ai-dnssec-drift.sh` in `.github/workflows/scheduled-terraform-drift.yml` (`id: soleur_ai_dnssec`, `if: always() && matrix.directory == 'apps/web-platform/infra'`, placed after `Email notification (tunnel zone ...)` and before `CLA pull_request_target startup_failure check`), fed `CF_ZONE_ID` from `terraform output -raw cf_tunnel_zone_id` and `CLOUDFLARE_API_TOKEN` via stdin-only `_cf_admin_curl`, with `steps.soleur_ai_dnssec.outcome == 'failure'` folded into all five downstream reporter steps and verified structurally by PyYAML `split_top` + sandbox mutants in `tests/scripts/test-soleur-ai-dnssec-drift.sh`.

**Threat model.** Accidental drift (dashboard toggle, token scope revocation, or workflow expression/order drift). Deliberate evasion by an admin editing the workflow directly is accepted as outside a drift-probe's scope and governed by branch protection + `CODEOWNERS`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Mock `GET /zones/{id}/dnssec` returns `{"success":true,"result":{"status":"disabled"}}` (or `"pending-disabled"`) | RED (exit 1) |
| 2 | Drop `CLOUDFLARE_API_TOKEN` or return empty JSON `{}` / curl rc=22 (dispatch/vacuity mutation — probe must never exit 0 when it checked nothing) | RED (exit 1) |
| 3 | Sandbox workflow mutant: keep `terraform plan` healthy (`exit_code=0`) and remove `steps.soleur_ai_dnssec.outcome == 'failure'` from any of the 5 reporter `if:` / Sentry expressions | RED (PyYAML wiring assertion in `test-soleur-ai-dnssec-drift.sh` fails) |
| 4 | Sandbox workflow reorder mutant: move `soleur_ai_dnssec` BEFORE `Cloudflare token drift` or AFTER `CLA pull_request_target startup_failure check` | RED (`test-soleur-ai-dnssec-drift.sh` and `terraform-drift-step-order.test.sh` fail) |
| 5 | Harness row: invert assertion in `tests/scripts/test-soleur-ai-dnssec-drift.sh` so `disabled` expects exit 0, OR feed must-PASS non-canonical `status="pending"` | RED on inverted suite / self-test; PASS on `status="pending"` |

### Guard 2 — `scripts/followthroughs/soleur-ai-dnssec-12982.sh` (Live `.ai` DS Propagation & Multi-Surface Validation Guard)

**Property.** Issue `#12982` closes (`exit 0`) if and only if both Cloudflare DoH (`1.1.1.1`) and Google DoH (`8.8.8.8`) return `Status == 0` + non-empty typed answers across all 12 CPO C3 queries (`soleur.ai` `A`/`MX`/`TXT`/`DS`, `www` `A`, `app` `A`, `api` `CNAME`+`A`, `send` `MX`/`TXT`, `inbound` `MX`, `_dmarc` `TXT`, `mail` `NS`), identical non-empty normalized `type=43` `DS` RRsets, and `AD == true` on `DS` plus all 10 in-zone signed surfaces (without demanding `AD == true` on unsigned-target `api.soleur.ai A` or `mail.soleur.ai NS`), AND `.ai` RDAP reports `delegationSigned == true` with matching `dsData`; any `SERVFAIL` or DS-mismatch/AD-false-with-DS fails immediately (`exit 1`), and any pending stall `>= 72h` escalates (`exit 5`).

**Assembly.** Structural chokepoint is `scripts/followthroughs/soleur-ai-dnssec-12982.sh` (`set -uo pipefail`) invoked by `scripts/sweep-followthroughs.sh` under `env -i` via the column-0 unfenced directive on `#12982`, reading live responses from the three hardcoded public HTTPS endpoints (`cloudflare-dns.com/dns-query`, `dns.google/resolve`, `rdap.identitydigital.services/rdap/domain/soleur.ai`) and normalizing `type=43` DS tuples (`keyTag algorithm digestType UPPER_DIGEST`, stripping `type=46` `RRSIG`) before set comparison.

**Threat model.** Accidental drift / vendor pipeline stall (Cloudflare Registrar → `.ai` DS submission stalling like `#13091`, stale DS mismatch, or partial surface breakage on `api.soleur.ai`/email). Deliberate simultaneous compromise of Cloudflare DoH, Google DoH, and Identity Digital RDAP is accepted as out of scope.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `soleur.ai` passes on `1.1.1.1` (`AD=true`, DS valid), while a second member (`api.soleur.ai A` or `send.soleur.ai MX` on `8.8.8.8`) returns `Status: 2` (`SERVFAIL`) or empty `Answer` (`NODATA`) | RED (`exit 1` FAIL — must not stop at first surface or first resolver) |
| 2 | Unset `SOLEUR_FT_EARLIEST` or stub curl to fail (dispatch/vacuity mutation — probe must never exit 0 on unmeasured inputs) | RED (`exit 3` CANNOT ESTABLISH) |
| 3 | Resolver returns non-empty `type=43` `DS` alongside `AD=false` on `soleur.ai A` persisting across retry (or RDAP `dsData` keyTag differs from DoH `DS`), with age `< 72h` | RED (`exit 1` FAIL immediately, never masked as `exit 2` NOT YET) |
| 4 | Reorder / age boundary: `DS` absent and `delegationSigned=false` with `now - earliest == 259200` (exact 72h boundary) vs `259199` (72h - 1s) | `exit 5` (ACTION REQUIRED) at `259200`; `exit 2` (NOT YET) at `259199` |
| 5 | Harness row: curl stub receives an unexpected URL -> exits `64` and fails test; must-PASS non-canonical input uses lowercase hex digest in CF DoH + `type=46` `RRSIG` alongside `type=43` `DS` + `AD=false` on `api.soleur.ai A` & `mail.soleur.ai NS` | RED on unmodeled URL; PASS on normalized real-shape fixture |

### Guard 3 — `apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl` (`dnssec_planned_by_default`)

**Property.** A default `terraform plan` targeting `cloudflare_zone_dnssec.soleur_ai` with no variable overrides plans `cloudflare_zone_dnssec.soleur_ai` unconditionally bound to `var.cf_zone_id`.

**Assembly.** Structural chokepoint is `terraform test` in `.github/workflows/infra-validation.yml` executing `apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl` (`run "dnssec_planned_by_default"`).

**Threat model.** Accidental drift (re-introducing a false default gate, deleting the `cloudflare_zone_dnssec.soleur_ai` block, or hardcoding a wrong zone id).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Comment out or delete `resource "cloudflare_zone_dnssec" "soleur_ai"` in `dns.tf` | RED (`terraform test` fails on missing target / assertion) |
| 2 | Add `count = 0` to `cloudflare_zone_dnssec.soleur_ai` (dispatch/vacuity mutation) | RED (`terraform test` fails on attribute access / plan count) |
| 3 | Replace `zone_id = var.cf_zone_id` with a different literal 32-hex zone id in `dns.tf` | RED (`zone_id == var.cf_zone_id` assertion fails) |
| 4 | Harness row: invert `==` to `!=` in `web-hosts-eu-pin.tftest.hcl` (`assert` fails RED); non-canonical must-PASS overrides `cf_zone_id` to a different valid 32-hex literal (`fedcba9876543210fedcba9876543210`) | RED on inverted suite; PASS on overridden `cf_zone_id` |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #12982] The new zone's DNSSEC status and the registrar DS record agree (read both via API)." | Phase 1.3 (`scripts/followthroughs/soleur-ai-dnssec-12982.sh` RDAP + DoH DS agreement) & Phase 1.5 (post-apply Cloudflare API `GET /zones/$CF_ZONE_ID/dnssec` read + Stage-1/Stage-2 verification) | mapped |
| 2 | "[issue #12982] A PR deletes the `cf_zone_dnssec_enabled` validation, sets the flag true, and it is applied through the routine path after the migration completes." | Phase 1.1 (`dns.tf`, `variables.tf` — CTO ruling `T1` deletes `cf_zone_dnssec_enabled` and `count` cleanly instead of keeping a permanent flag; applied via routine `apply-web-platform-infra.yml` push path) & `## Operator Holds` (`Operator-authorizes: gh pr merge 15100`) | mapped |
| 3 | "[issue #12982] `dig +dnssec soleur.ai @1.1.1.1` returns the AD flag." | Phase 1.3 (`scripts/followthroughs/soleur-ai-dnssec-12982.sh` verifying `AD=true` on `1.1.1.1` and `8.8.8.8` before closing `#12982`) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/infra/dns.tf` | Ask 2 ("A PR deletes the `cf_zone_dnssec_enabled` validation, sets the flag true, and it is applied through the routine path") | asked |
| `apps/web-platform/infra/variables.tf` | Ask 2 ("A PR deletes the `cf_zone_dnssec_enabled` validation") | asked |
| `apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl` | — | inferred — justification: existing `run "reject_zone_dnssec_enabled"` fails `terraform test` in `infra-validation.yml` once `cf_zone_dnssec_enabled` is removed |
| `scripts/soleur-ai-dnssec-drift.sh`, `tests/scripts/test-soleur-ai-dnssec-drift.sh`, `.github/workflows/scheduled-terraform-drift.yml` | — | inferred — justification: CTO ruling `T4` (`2026-12-31`); provider v4.52.7 `Read` silently no-ops on `pending-disabled` and errors opaquely on `disabled`, so `terraform plan` alone cannot cleanly guard against out-of-band disable |
| `scripts/followthroughs/soleur-ai-dnssec-12982.sh`, `scripts/followthroughs/soleur-ai-dnssec-12982.test.sh` | Asks 1 and 3 ("The new zone's DNSSEC status and the registrar DS record agree"; "`dig +dnssec soleur.ai @1.1.1.1` returns the AD flag.") | asked |
| `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv` | — | inferred — justification: mandatory CI registration, affected-path mapping, and shard-manifest parity enforced by `lint-orphan-test-suites.sh`, `test-all-corpus-weight-budget.test.sh`, and `scripts-shard-totality.test.sh` |
| `scripts/encryption-posture-ledger.json` | — | inferred — justification: CTO ruling `T3` & CLO ruling `L1`; removes reference to deleted `cf_zone_dnssec_enabled` variable in `enforced_at` so Guard 3 and prose stay accurate while holding `pqc_status: "disabled"` until live `AD=true` |
| `ADR-329`, `model.c4`, `model.likec4.json`, `cloudflare-account-migration.md`, `knowledge-base/operations/domains.md` | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable` (plan §2.10), CTO ruling `T3`, and deepen-plan §4.45 dropped-symbol sweep; updates falsified `cf_zone_dnssec_enabled` locked-off claims and stale `2026-04-12` date / nameservers |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform`, `.github`, `scripts`, `tests`, `knowledge-base`
- Planned files: 18 (14 edited + 4 created) | Estimated changed lines: ~540
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — despite spanning 5 top-level directories, every file serves the single atomic `#12982` DNSSEC enablement + its day-1 drift guard, zero-secret follow-through probe, CI registrations, and required ADR/C4/runbook/ledger consistency; splitting the drift guard or follow-through probe into a second PR would either merge DNSSEC without its day-1 safety net or enroll a nonexistent probe. (Phase 2 post-activation cleanup — flipping `pqc_status` to `"vendor-blocked"`, updating `public-security-claim-ledger.md` row `P11`, closing the post-mortem row, tightening drift to `active`-only, and retiring the probe — IS properly split into a separate PR after live `AD=true` is verified.)

## Domain Review

**Domains relevant:** Engineering (CTO), Legal (CLO), Product (CPO)

### Engineering (CTO)

**Status:** reviewed (Rule interface, 2026-12-31)
**Assessment:** Ruled on all 5 technical forks (`T1`–`T5`), persisted in `knowledge-base/project/specs/feat-one-shot-12982-soleur-ai-dnssec/decision-challenges.md`:
- `T1`: Delete `variable "cf_zone_dnssec_enabled"` and remove `count` so `cloudflare_zone_dnssec.soleur_ai` is unconditional/unindexed.
- `T2`: Use `Ref #12982` (never auto-close at merge) + enroll `#12982` with `follow-through` probe; split merge authorization as `Operator-authorizes: gh pr merge 15100`.
- `T3`: Update `ADR-329`, `model.c4` (+ `model.likec4.json`), `domains.md`, `cloudflare-account-migration.md`, and `encryption-posture-ledger.json` prose/path now; hold `pqc_status` flip (`"disabled"` → `"vendor-blocked"`) and post-mortem status flip until live `AD=true`.
- `T4`: Add `scripts/soleur-ai-dnssec-drift.sh` (+ tests) to `scheduled-terraform-drift.yml` on `apps/web-platform/infra` in this PR (accepting `active|pending`, failing closed on `disabled`/`pending-disabled`/errors).
- `T5`: Zero-secret public DoH (`1.1.1.1` + `8.8.8.8`) + RDAP probe (`scripts/followthroughs/soleur-ai-dnssec-12982.sh`) with 72-hour (`259200s`) stall escalation (`exit 5`).

### Legal (CLO)

**Status:** reviewed (2026-12-31)
**Assessment:** Ruled on legal posture (`L1`–`L3`):
- `L1`: Hold `scripts/encryption-posture-ledger.json` `pqc_status: "disabled"` and hold `knowledge-base/legal/public-security-claim-ledger.md` row `P11` untouched until live `status=active` + `AD=true` is measured; update `enforced_at`/prose in `encryption-posture-ledger.json` with drafted Phase 1 wording.
- `L2`: Keep `disclosed_as: "not-publicly-claimed"` in both Phase 1 and Phase 2 (DNSSEC Algorithm 13 ECDSA P-256 is Class C classical/vendor-blocked; zero public legal/marketing claims). Provided exact drafted Phase 2 wording for `encryption-posture-ledger.json` and `public-security-claim-ledger.md` row `P11`.
- `L3`: Zero GDPR Art. 30 / Art. 13–14 / DPA / sub-processor / `soleur:gdpr-gate` obligation triggered (zero personal data processed; Cloudflare Inc already disclosed as registrar and DNS provider; zero edits to `docs/legal/*`, mirrors, `compliance-posture.md`, or `article-30-register.md`).

### Product (CPO)

**Status:** reviewed — `Approved with conditions` (`P1`, 2026-12-31)
**Assessment:** Confirmed `brand_survival_threshold: single-user incident` and `requires_cpo_signoff: true`. Conditions C1–C5 (threshold lock + user-role enumeration, clean-slate pre-flight, two-stage multi-surface validating-resolver checks including `api.soleur.ai` and email, two-branch DS-safe rollback forbidding bare `git revert` / `DELETE /dnssec` while DS is live, and Mon–Fri CET business-hours window + out-of-band contingency) are incorporated into this plan. `Product/UX Gate` tier is **NONE** (zero UI files touched; mechanical UI-surface override does not fire).

## Acceptance Criteria

### Functional Requirements

- [ ] **AC1 (`apps/web-platform/infra/dns.tf`, `variables.tf`):** `resource "cloudflare_zone_dnssec" "soleur_ai"` declares `zone_id = var.cf_zone_id` unconditionally with no `count`, `variable "cf_zone_dnssec_enabled"` is deleted, CTO D9 comment header is updated, and `terraform -chdir=apps/web-platform/infra fmt -check` + `terraform validate` pass.
- [ ] **AC2 (`apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl`):** `run "reject_zone_dnssec_enabled"` is replaced by `run "dnssec_planned_by_default"` verifying `cloudflare_zone_dnssec.soleur_ai` is planned unconditionally with `zone_id == var.cf_zone_id`, and `terraform -chdir=apps/web-platform/infra test -filter=tests/web-hosts-eu-pin.tftest.hcl` passes.
- [ ] **AC3 (`scripts/soleur-ai-dnssec-drift.sh`, `tests/scripts/test-soleur-ai-dnssec-drift.sh`, `.github/workflows/scheduled-terraform-drift.yml`):** Out-of-band DNSSEC disable probe exits `0` on `active|pending`, exits `1` on `disabled|pending-disabled`/API errors with `::error::soleur_ai_dnssec_drift` (zero raw HTTP body echo), refuses xtrace (`exit 78`), enforces `--proto '=https' --tlsv1.2` via `_cf_admin_curl`, sits after `tunnel_zone` email and before `cla_startup_failure` with failure folded into all 5 reporters (including existing-issue comment branch and additive email parts), and passes `tests/scripts/test-soleur-ai-dnssec-drift.sh` (including PyYAML wiring + sandbox positive controls).
- [ ] **AC4 (`scripts/followthroughs/soleur-ai-dnssec-12982.sh`, `.test.sh`):** Zero-secret follow-through probe (`set -uo pipefail`) passes all offline unit tests (including `--clean-slate`, `--stage1`, `--status`, `PASS` `0`, `FAIL` `1`, `NOT YET` `2`, `CANNOT ESTABLISH` `3`, `ACTION REQUIRED` `5` at `>= 72h`, `type=43` filtering with `type=46` `RRSIG`, and all 12 CPO C3 queries with unsigned-target `api.soleur.ai A` / `mail.soleur.ai NS` handling), is committed mode `100755`, and passes `scripts/lint-followthrough-varq-ban.sh` and `scripts/followthrough-exec-bit.test.sh`.
- [ ] **AC5 (Docs, ADR, C4, Runbook, Ledger):** `ADR-329`, `model.c4` + regenerated `model.likec4.json`, `cloudflare-account-migration.md` (`:1063,1070`), `knowledge-base/operations/domains.md` (`:9,50`), and `scripts/encryption-posture-ledger.json` (Phase 1 CLO wording, `pqc_status: "disabled"`, `disclosed_as: "not-publicly-claimed"`, `tracking_issue: "#12982"`) are updated and pass `lint-encryption-posture.py`, `pqc-public-claim-guard.test.sh`, `c4-count-parity.test.sh`, and `c4-code-syntax.test.ts`.
- [ ] **AC6 (No premature closure & operator merge authorization):** PR title/body uses `Ref #12982` with `gh pr view 15100 --json closingIssuesReferences` verified equal to `[]`; `#12982` carries label `follow-through` and column-0 unfenced directive; `gh pr merge 15100` waits on `Operator-authorizes: gh pr merge 15100` during Mon–Fri CET business hours (prefer Mon–Wed morning) after `--clean-slate` passes.
- [ ] **AC7 (Post-merge Stage-1 & drift verification):** After merge, `apply-web-platform-infra.yml` `leg1_apply` succeeds (`cloudflare_zone_dnssec.soleur_ai` created), `GET /zones/$CF_ZONE_ID/dnssec` reports `pending` or `active`, `bash scripts/followthroughs/soleur-ai-dnssec-12982.sh --stage1` exits `0`, and a triggered `scheduled-terraform-drift.yml` run passes `soleur_ai_dnssec`.
- [ ] **AC8 (Post-propagation Stage-2 close criterion — automated by `#12982` follow-through):** `scripts/followthroughs/soleur-ai-dnssec-12982.sh` exits `0` (`PASS`) confirming `.ai` DS published, RDAP `delegationSigned=true` matching DoH DS, and `AD=true` on `DS` + all 10 in-zone signed surfaces on `1.1.1.1` & `8.8.8.8`, auto-closing `#12982` and triggering Phase 2 cleanup PR.

### Non-Functional Requirements

- [ ] **NFR-014 (Externalized Environment Configuration):** Zero hardcoded credentials; `CF_API_TOKEN` stays in Doppler `prd_terraform`, validated before `::add-mask::`, passed via stdin-only `_cf_admin_curl`, and never echoed.
- [ ] **Security / Claimability (ADR-343):** Zero public DNSSEC or PQC claims (`disclosed_as: "not-publicly-claimed"`); zero premature active-status flips prior to live `AD=true` measurement.

### Quality Gates

- [ ] All touched test suites pass (`web-hosts-eu-pin.tftest.hcl`, `test-soleur-ai-dnssec-drift.sh`, `soleur-ai-dnssec-12982.test.sh`, `terraform-drift-step-order.test.sh`, `terraform-drift-tunnel-zone-authority.test.sh`, `terraform-drift-sentry-leg.test.sh`, `token-drift-workflow-causes.test.sh`, `terraform-target-parity.test.ts`, `generate-apex-rollback-pr.test.sh`, `lint-encryption-posture.py`, `pqc-public-claim-guard.test.sh`, `lint-followthrough-varq-ban.sh`, `followthrough-exec-bit.test.sh`, `lint-orphan-test-suites.sh`, `test-all-corpus-weight-budget.test.sh`, `scripts-shard-totality.test.sh`, `c4-count-parity.test.sh`, `c4-code-syntax.test.ts`, `workflow-file-size.test.ts`, `lint-workflow-errexit-capture.py`).
- [ ] Dry-run of `scheduled-followthrough-sweeper.yml --ref feat-one-shot-12982-soleur-ai-dnssec -f dry_run=true` executes without errors.
- [ ] `soleur:review` (including `soleur:engineering:review:user-impact-reviewer` and `observability-coverage-reviewer`) passes with all findings resolved.

## Test Scenarios

1. **[unit] Terraform default plan (`apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl`):**
   - Given no override variables, when `terraform test -filter=tests/web-hosts-eu-pin.tftest.hcl` runs `dnssec_planned_by_default` targeting `cloudflare_zone_dnssec.soleur_ai`, then `cloudflare_zone_dnssec.soleur_ai` is planned unconditionally with `zone_id == var.cf_zone_id`, and `reject_zone_plan_pro` still fails as expected.
2. **[unit] DNSSEC drift probe & workflow wiring (`tests/scripts/test-soleur-ai-dnssec-drift.sh`):**
   - Given PATH-stubbed stdin-draining `curl` returning `status="active"` or `status="pending"` with `success:true`, when `scripts/soleur-ai-dnssec-drift.sh` runs, then it exits `0`, enforces `--proto =https --tlsv1.2`, and sends the bearer token on stdin only (never argv).
   - Given `status="disabled"`, `status="pending-disabled"`, missing status, `success:false`, HTTP failure, or missing/malformed `CF_ZONE_ID`/`CLOUDFLARE_API_TOKEN`, then it exits `1` emitting `::error::soleur_ai_dnssec_drift` with zero raw response body.
   - Given `bash -x`, then it exits `78` before invoking `curl`.
   - Given `scheduled-terraform-drift.yml`, PyYAML `split_top` assertions verify exact placement (after `tunnel_zone` email, before `cla_startup_failure`) and fold-in on all 5 reporters; sandbox workflow mutants (dropped reporter fold-in; moved step order) fail RED.
3. **[unit] Follow-through probe (`scripts/followthroughs/soleur-ai-dnssec-12982.test.sh`):**
   - Given identical `type=43` DS RRsets (with `type=46` `RRSIG` present, lowercase CF hex matching uppercase Google/RDAP hex, multi-DS rollover) plus `Status=0` on all 12 C3 queries, `AD=true` on `DS` + all 10 in-zone surfaces, and `AD=false` on unsigned-target `api.soleur.ai A` & `mail.soleur.ai NS`, then it exits `0` (`PASS`).
   - Given no DS and `delegationSigned=false` with `Status=0` on all 12 C3 queries, when `now - earliest == 259199`, exits `2` (`NOT YET`); when `now - earliest == 259200`, exits `5` (`ACTION REQUIRED`).
   - Given `Status=2` (`SERVFAIL`) or empty `Answer` on any C3 query (e.g. `api.soleur.ai A`, `send.soleur.ai MX`, `inbound.soleur.ai MX`), OR `DS` present with `AD=false` persisting across retry, OR disagreeing DS tuples, then it exits `1` (`FAIL`) immediately regardless of age.
   - Given `--clean-slate`, exits `0` on clean unsigned zone and `1` if stale DS exists; given `--stage1`, exits `0` on healthy unsigned/pending across all 12 C3 queries; given `--status`, emits `DNSSEC_NOERROR_UNSIGNED` / `DNSSEC_NOERROR_PENDING` / `DNSSEC_NOERROR_ACTIVE` (exit 0) or `DNSSEC_FAIL_SERVFAIL` / `DNSSEC_FAIL_MISMATCH` (exit 1).
   - Given network/JSON error or unset/invalid `SOLEUR_FT_EARLIEST`, exits `3` (`CANNOT ESTABLISH`).
4. **[integration] Workflow, parity, C4, and posture gates:**
   - Run: `bash plugins/soleur/test/terraform-drift-step-order.test.sh && bash plugins/soleur/test/terraform-drift-tunnel-zone-authority.test.sh && bash plugins/soleur/test/terraform-drift-sentry-leg.test.sh && bash plugins/soleur/test/token-drift-workflow-causes.test.sh && bash apps/web-platform/infra/generate-apex-rollback-pr.test.sh && python3 scripts/lint-encryption-posture.py --repo-sweep && bash scripts/pqc-public-claim-guard.test.sh && bash scripts/lint-followthrough-varq-ban.sh && bash scripts/followthrough-exec-bit.test.sh && bash scripts/lint-orphan-test-suites.sh && bash scripts/test-all-corpus-weight-budget.test.sh && bash plugins/soleur/test/scripts-shard-totality.test.sh && bash plugins/soleur/test/c4-count-parity.test.sh && python3 scripts/lint-workflow-errexit-capture.py` — all exit `0`.
5. **[integration] Live read-only verification (pre-merge & post-merge):**
   - Clean-slate pre-flight: `bash scripts/followthroughs/soleur-ai-dnssec-12982.sh --clean-slate` expects exit `0`.
   - Discoverability probe (preflight Check 10): `bash scripts/followthroughs/soleur-ai-dnssec-12982.sh --status` expects `DNSSEC_NOERROR_UNSIGNED` (pre-merge) or `DNSSEC_NOERROR_PENDING` / `DNSSEC_NOERROR_ACTIVE` (post-merge).
   - Post-apply Stage-1 check: `bash scripts/followthroughs/soleur-ai-dnssec-12982.sh --stage1` expects exit `0`.
   - Post-apply API verify (stdin-only bearer via drift probe): `doppler run -p soleur -c prd_terraform -- bash -c 'CLOUDFLARE_API_TOKEN="$CF_API_TOKEN" bash scripts/soleur-ai-dnssec-drift.sh'` expects exit `0` (`soleur.ai dnssec posture ok: status=pending` or `status=active`).

## Sharp Edges

- **Never put a closing keyword (`Closes`, `Fixes`, `Resolves`) adjacent to `#12982` in PR title, PR body, or commit messages:** GitHub auto-closes the tracker on squash-merge before `.ai` DS propagation completes (`wg-use-closes-n-in-pr-body-not-title-to`). Always verify `gh pr view 15100 --json closingIssuesReferences` returns `[]` after every PR body edit.
- **Never call `DELETE /zones/{id}/dnssec`, switch nameservers, or merge a bare `git revert` once a DS record is live at `.ai`:** Follow Branch B of `## Downtime & Cutover` (coordinated PR transitioning to `pending-disabled` while keeping signing active and relaxing `soleur-ai-dnssec-drift.sh`, waiting for RDAP `delegationSigned=false` + `.ai` DS TTL `3600 s`).
- **Do not require `AD == true` on `api.soleur.ai A` or `mail.soleur.ai NS`:** Both resolve into unsigned external zones (`supabase.co` and `onbuttondown.com`), so validating resolvers always clear `AD`; check `api.soleur.ai CNAME` for `AD=true` and `api.soleur.ai A` / `mail.soleur.ai NS` for `Status=0` + non-empty Answer.
- **Filter DoH `DS` responses strictly on `.type == 43`:** `type=DS&do=true` returns `type=46` (`RRSIG`) alongside `type=43` (`DS`), and Cloudflare DoH emits lowercase hex while Google DoH and `.ai` RDAP emit uppercase hex.
- **Do not add a `CF_API_BASE` override to `scripts/soleur-ai-dnssec-drift.sh`:** `_cf_admin_curl` hard-pins `https://api.cloudflare.com/client/v4/*` and returns `2` with zero `curl` calls for any other URL; test via PATH-stubbed `curl`.
- **Step placement in `scheduled-terraform-drift.yml`:** `soleur_ai_dnssec` MUST sit AFTER `Email notification (tunnel zone ...)` (`:1548`) and BEFORE `CLA pull_request_target startup_failure check` (`:1574`) — placing it before `token_drift` skips token drift on failure, and placing it after `cla_startup_failure` breaks `terraform-drift-step-order.test.sh:259` (`chk == label - 1`).
- **Do not bundle any public-surface/skill/agent PQC text edits in this PR:** Editing `enforced_at`/`algorithm`/`does_not_defend` in `scripts/encryption-posture-ledger.json` triggers `posture_upgraded = True` in `scripts/pqc-public-claim-guard.test.sh:891-895`, which passes only when zero public PQC claims change in the same diff.
- **Do not edit `apps/web-platform/infra/fixtures/dns.tf.pr4a-baseline`:** `generate-apex-rollback-pr.test.sh` asserts byte-identity to PR4a commit `428e1ec7`.
- **Commit both `scripts/followthroughs/soleur-ai-dnssec-12982.sh` and `.test.sh` with mode `100755`:** `scripts/followthrough-exec-bit.test.sh` checks every `*.sh` file under `scripts/followthroughs/` (including `.test.sh`).
- **Keep `User-Brand Impact` and `Observability` non-placeholder:** Any `TODO`/`TBD`/`placeholder` token or missing field halts `deepen-plan` Phase 4.6/4.7 and preflight Checks 6/10.
