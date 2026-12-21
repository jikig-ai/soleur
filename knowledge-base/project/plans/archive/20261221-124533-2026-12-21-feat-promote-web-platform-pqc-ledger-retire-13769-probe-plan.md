---
title: "feat: promote :8443/:8445 ledger rows to hybrid-mlkem and retire #13769 follow-through probe"
type: feat
date: 2026-12-21
slug: feat-promote-web-platform-pqc-ledger-retire-13769-probe
branch: feat-one-shot-13840-node24-mlkem-ledger-flip
issue: 13840
closes: 13840
priority: p2-medium
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
lane: cross-domain
---

# feat: promote :8443/:8445 ledger rows to hybrid-mlkem and retire #13769 follow-through probe

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Overview

Promote the two internal web-platform TLS 1.3 connection rows in `scripts/encryption-posture-ledger.json` (`:8443` session-router proxy and `:8445` inngest-exec-receiver) from `pqc_kex: "classical-exception"` to `pqc_kex: "hybrid-mlkem"` using live Better Stack `ci-deploy` telemetry verified on 2026-12-21 across `soleur-web-platform` and `soleur-web-2`, keeping `disclosed_as: "not-publicly-claimed"` and zero changes to `docs/legal/**`. Retire the completed notify-only follow-through probe (`scripts/followthroughs/web-platform-node24-pqc-13769.sh` and `.test.sh`), all runner/shard/affected-path registrations, and the live round-trip consumer in `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` (Case 11) without violating any repo guard, baseline, or ratchet ceiling.

## Problem Statement / Motivation

Wave 1.2 of Epic `#13780` (`#13769`, PR `#13836`) upgraded `apps/web-platform` to `node:24-trixie-slim` (OpenSSL 3.5+ / Trixie `OpenSSH_10.0p2`), enforced TLS 1.3 on internal `:8443` and `:8445`, and enrolled notify-only post-deploy probe `scripts/followthroughs/web-platform-node24-pqc-13769.sh` on `#13840`. Per `ADR-343` C1 ("measured, never inferred"), `:8443` and `:8445` stayed at `pqc_kex: "classical-exception"` with a 90-day `pqc_exception` clock expiring `2027-03-06` until live production `ci-deploy` telemetry across every expected web host verified `node=v24.*`, `openssl >= 3.5`, `ssh_mlkem=yes`, `origin_kex_cap=X25519MLKEM768`, and `:8443`/`:8445` `TLSv1.3/X25519MLKEM768`.

Live verification is now complete (daily sweeper `VERIFIED_READY_FOR_LEDGER_FLIP` comments `#7821850516`..`#7894371016` on `#13840` plus fresh 2026-12-21 probe run exiting `5`). Keeping the rows at `classical-exception` leaves a stale 90-day merge-freeze clock in `scripts/encryption-posture-ledger.json` and leaves the retired notify-only probe firing daily `ACTION REQUIRED` comments on `#13840`.

## Proposed Solution

### 1. Promote `:8443` and `:8445` in `scripts/encryption-posture-ledger.json`

Update the two internal web-host connection objects (`web hosts <-> web hosts session-router proxy (:8443, private network)` and `web hosts -> exec web host inngest-exec-receiver (:8445, private network)`) while keeping `enforced_at`, `cert_verification: "on"`, `disclosed_as: "not-publicly-claimed"`, and `min_tls_version: "1.3"` unchanged:

- Flip `pqc_kex` from `"classical-exception"` to `"hybrid-mlkem"`.
- Remove the entire `pqc_exception` object (required by `scripts/lib/encryption_posture/sweep.py` `MB-P2`: `hybrid-mlkem` rows must not carry `pqc_exception`).
- Update `tls` to reflect live-verified hybrid `X25519MLKEM768` on Node 24 / OpenSSL 3.5+.
- Update `does_not_defend` to remove the obsolete `"or HNDL until live X25519MLKEM768 is verified post-deploy"` clause and explicitly state the post-promotion residuals per CTO T4 and CLO review (classical TLS 1.3 `X25519` fallback not rejected at the TLS layer because `ecdhCurve` is not pinned PQ-only — caught at next deploy by `ci-deploy` `pqc_peer_kex_probe` rather than continuous alerting; classical ECDSA `PROXY_TLS_CERT` server identity, ADR-343 Class C; or a future break of both ML-KEM-768 and X25519).
- Replace `pqc_evidence` with the verified 2026-12-21 live Better Stack `ci-deploy` telemetry citing hostnames `soleur-web-platform` and `soleur-web-2` (ZERO literal `10.0.1.10`, ZERO quoted `"web-1"`, ZERO dangling path to the retired probe script):

```json
  {
   "connection": "web hosts <-> web hosts session-router proxy (:8443, private network)",
   "enforced_at": "apps/web-platform/server/proxy-tls.ts (INTERNAL_TLS_MIN_VERSION TLSv1.3 + pinned PROXY_TLS_CERT); apps/web-platform/server/session-proxy.ts (createProxyServer and proxyClientToOwner minVersion TLSv1.3 + SOLEUR_PROXY_PEER_ALLOWLIST); apps/web-platform/infra/proxy-tls.tf",
   "in_transit": {
    "tls": "TLS 1.3 enforced (minVersion TLSv1.3, hybrid X25519MLKEM768 on Node 24 / OpenSSL 3.5+) with pinned ECDSA PROXY_TLS_CERT over Hetzner private network",
    "cert_verification": "on",
    "does_not_defend": "A compromised web host holding PROXY_TLS_KEY/PROXY_HELLO_HMAC_KEY, a Terraform-state reader with private-net access, classical TLS 1.3 fallback (X25519) if a peer downgrades or during rolling-upgrade skew (ecdhCurve is not pinned PQ-only; caught at next deploy by ci-deploy pqc_peer_kex_probe rather than continuous real-time alerting), classical ECDSA server identity (PROXY_TLS_CERT, ADR-343 Class C), or a future break of both ML-KEM-768 and X25519",
    "disclosed_as": "not-publicly-claimed",
    "min_tls_version": "1.3",
    "pqc_kex": "hybrid-mlkem",
    "pqc_evidence": "Verified live post-deploy on 2026-12-21 via Better Stack ci-deploy telemetry (#13769 / #13840, VERIFIED_READY_FOR_LEDGER_FLIP; corroborated by daily sweeper comments 7821850516..7894371016 on #13840): soleur-web-platform@2026-12-20T22:33:27Z (node=v24.23.0, openssl=3.5.9, ssh=OpenSSH_10.0p2, ssh_mlkem=yes, origin_kex_cap=X25519MLKEM768, peer soleur-web-2 :8443=TLSv1.3/X25519MLKEM768) and soleur-web-2@2026-12-20T22:34:58Z (node=v24.23.0, openssl=3.5.9, ssh=OpenSSH_10.0p2, ssh_mlkem=yes, origin_kex_cap=X25519MLKEM768, peer soleur-web-platform :8443=TLSv1.3/X25519MLKEM768)."
   }
  },
  {
   "connection": "web hosts -> exec web host inngest-exec-receiver (:8445, private network)",
   "enforced_at": "apps/web-platform/server/proxy-tls.ts (INTERNAL_TLS_MIN_VERSION TLSv1.3 + pinned PROXY_TLS_CERT); apps/web-platform/server/inngest-exec-receiver.ts (startInngestExecReceiver minVersion TLSv1.3 + SOLEUR_PROXY_PEER_ALLOWLIST); apps/web-platform/server/inngest/exec-forward-client.ts (forwardStepCall minVersion TLSv1.3); apps/web-platform/infra/proxy-tls.tf",
   "in_transit": {
    "tls": "TLS 1.3 enforced (minVersion TLSv1.3, hybrid X25519MLKEM768 on Node 24 / OpenSSL 3.5+) with pinned ECDSA PROXY_TLS_CERT over Hetzner private network",
    "cert_verification": "on",
    "does_not_defend": "A compromised web host holding PROXY_TLS_KEY and Inngest signing material, a Terraform-state reader with private-network access, classical TLS 1.3 fallback (X25519) if a peer downgrades or during rolling-upgrade skew (ecdhCurve is not pinned PQ-only; caught at next deploy by ci-deploy pqc_peer_kex_probe rather than continuous real-time alerting), classical ECDSA server identity (PROXY_TLS_CERT, ADR-343 Class C), or a future break of both ML-KEM-768 and X25519",
    "disclosed_as": "not-publicly-claimed",
    "min_tls_version": "1.3",
    "pqc_kex": "hybrid-mlkem",
    "pqc_evidence": "Verified live post-deploy on 2026-12-21 via Better Stack ci-deploy telemetry (#13769 / #13840, VERIFIED_READY_FOR_LEDGER_FLIP; corroborated by daily sweeper comments 7821850516..7894371016 on #13840): soleur-web-platform@2026-12-20T22:33:27Z (node=v24.23.0, openssl=3.5.9, ssh=OpenSSH_10.0p2, ssh_mlkem=yes, origin_kex_cap=X25519MLKEM768, peer soleur-web-2 :8445=TLSv1.3/X25519MLKEM768) and soleur-web-2@2026-12-20T22:34:58Z (node=v24.23.0, openssl=3.5.9, ssh=OpenSSH_10.0p2, ssh_mlkem=yes, origin_kex_cap=X25519MLKEM768, peer soleur-web-platform :8445=TLSv1.3/X25519MLKEM768)."
   }
  }
```

### 2. Retire the Follow-Through Probe and All Live Registrations / Consumers

1. Stage deletions with `git rm` (never plain `rm`, so git-index guards see the deletion immediately):
   - `git rm scripts/followthroughs/web-platform-node24-pqc-13769.sh scripts/followthroughs/web-platform-node24-pqc-13769.test.sh`
2. Remove the 2-line registration in `scripts/test-all.sh` (the `# #13769 / ADR-343:` comment and `run_suite "scripts/followthroughs/web-platform-node24-pqc-13769" ...` inside `want_scripts`).
3. Remove the 11-line `AFFECTED_SCRIPTS_FOLLOWTHROUGHS_WEB_PLATFORM_NODE24_PQC_13769_PATHS=( ... )` array in `scripts/lib/test-affected-paths.sh`.
4. Hand-delete the single `scripts/followthroughs/web-platform-node24-pqc-13769` row from `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` (per CTO ruling T3; fall back to `python3 scripts/regenerate-shard-manifest.py --incremental --write` with diff audit only if manifest parity tests fail or after an `origin/main` TSV merge conflict).
5. Update `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` (per CTO ruling T2): remove the C11 header bullet, `FT_SCRIPT` variable assignment, Case 11 block (`# Case 11: Cross-file emitter -> parser round-trip ...`), and lower `MIN_CASES=11` to `MIN_CASES=10` directly above `if [[ "$CASES" -lt "$MIN_CASES" ]]` so `scripts/guard-vacuity-floor.test.sh` (`PROMOTED_FILES`) continues scoring `FIRES` and `PASS + FAIL == CASES` conservation holds at 10/10.
6. Leave `apps/web-platform/infra/ci-deploy.sh` untouched (per CTO ruling T1: avoids `sha256sum` parity drift in `scripts/check-deploy-script-parity.sh` and avoids firing live production Terraform apply via `.github/workflows/apply-deploy-pipeline-fix.yml`).
7. Leave `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, and `knowledge-base/legal/**` completely untouched (per ADR-343 C1 and CLO assessment).

### 3. Ship/Close Sequencing for `#13840`

At ship/close time, **before** merging the PR (so `scripts/sweep-followthroughs.sh`'s 14-day closed-set pass never sees `#13840` closed with the `follow-through` label pointing to a deleted script and exiting `1` via `SCRIPT_REFUSAL=1`):

1. Run `gh issue edit 13840 --remove-label follow-through` and confirm via `gh issue view 13840 --json labels`.
2. Ensure the PR body carries `Closes #13840` (never in the PR title, per `wg-use-closes-n-in-pr-body-not-title-to`) and avoids `Ref #<open-issue>` + soak phrasing that could trip `.claude/hooks/ship-soak-followthrough-gate.sh`.
3. After merge, verify `#13840` closed with `stateReason: COMPLETED`, has no `follow-through` label, and `.github/workflows/apply-deploy-pipeline-fix.yml` did not trigger on the merge commit.

## Files to Edit

- `scripts/encryption-posture-ledger.json` — promote `:8443` and `:8445` rows to `pqc_kex: "hybrid-mlkem"`, remove `pqc_exception`, update `tls`, `does_not_defend`, and `pqc_evidence` (zero `10.0.1.10` / `"web-1"` literals; `disclosed_as: "not-publicly-claimed"` unchanged).
- `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` — remove `FT_SCRIPT`, header C11 bullet, and Case 11 block; lower `MIN_CASES=11` to `MIN_CASES=10`.
- `scripts/test-all.sh` — remove the 2-line `scripts/followthroughs/web-platform-node24-pqc-13769` comment + `run_suite` registration.
- `scripts/lib/test-affected-paths.sh` — remove the `AFFECTED_SCRIPTS_FOLLOWTHROUGHS_WEB_PLATFORM_NODE24_PQC_13769_PATHS` array.
- `scripts/suite-durations.tsv` — delete the `scripts/followthroughs/web-platform-node24-pqc-13769` row.
- `scripts/suite-shard-legs.tsv` — delete the `scripts/followthroughs/web-platform-node24-pqc-13769` row.

## Files to Delete

- `scripts/followthroughs/web-platform-node24-pqc-13769.sh`
- `scripts/followthroughs/web-platform-node24-pqc-13769.test.sh`

## Files to Create

None.

## Stack Skills

- soleur:typescript-node *(note: all 8 planned files are `.json`, `.sh`, and `.tsv` — TS lint/build checklists are not applicable to this diff)*
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform) *(note: zero Next.js/React source files change in this diff)*

## Research Insights

### Premise Validation (Phase 0.6)

- **Issue `#13840`:** Verified `OPEN` via `gh issue view 13840 --json number,title,body,labels,state` (`follow-through`, `needs-attention`, `priority/p2-medium`, `domain/engineering`). Daily GitHub Actions sweeper comments `#7821850516`..`#7894371016` (2026-12-17..2026-12-20) and the 2026-12-21 live probe confirm `VERIFIED_READY_FOR_LEDGER_FLIP` across `soleur-web-platform` and `soleur-web-2`. `#13769` verified `CLOSED`; `#13779` and `#13780` verified `OPEN`.
- **Collision pre-check (`collision-precheck.sh 13840`):** Returned PR `#14484`, verified via `gh pr view 14484` to be this branch's own draft PR (`headRefName: feat-one-shot-13840-node24-mlkem-ledger-flip`). Foreign `test-all.sh` processes belong to unrelated worktree `feat-one-shot-14462-ratchet-lane-host-slow-timeout`. Zero competing PRs.
- **Cited files & hidden touch-points on `HEAD`:** All files named in `#13840` exist. Repo-wide grep surfaced two unenumerated live references:
  1. `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` (`FT_SCRIPT`, Case 11, `MIN_CASES=11`) — MUST be updated so `infra-validation.yml` stays green.
  2. `apps/web-platform/infra/ci-deploy.sh` (comment referencing `web-platform-node24-pqc-13769.sh` near `pqc_peer_kex_probe`) — MUST remain untouched (CTO ruling T1) to avoid `sha256sum` parity drift and a live `apply-deploy-pipeline-fix.yml` production apply.
- **ADR corpus:** `ADR-343` (`knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md`) mandates promoting `pqc_kex` only after live `production-image` measurement, removing `pqc_exception`, keeping `disclosed_as: "not-publicly-claimed"`, and making zero `docs/legal/**` edits in the same PR (C1 merge-base anti-self-certification).
- **Ratchet ceiling check (`apps/web-platform/infra/web-hosts-generic.test.sh`):** Measured live in worktree: `10.0.1.10` = `292 / 292` (`IP_CEIL=292`, 0 headroom) and `"web-1"` = `437 / 437` (`KEY_CEIL=437`, 0 headroom). Both scans include `scripts/encryption-posture-ledger.json`. Deleted probe files and `ci-deploy-pqc-probes.test.sh` hold `0` occurrences of either literal. `pqc_evidence` MUST cite hostnames (`soleur-web-platform`, `soleur-web-2`) and NEVER literal `10.0.1.10` or quoted `"web-1"`.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**
1. Both `:8443` and `:8445` rows in `scripts/encryption-posture-ledger.json` reflect live-verified `hybrid-mlkem` posture with `pqc_exception` removed, honest post-promotion `does_not_defend` residuals, `disclosed_as: "not-publicly-claimed"` unchanged, zero `docs/legal/**` edits, and zero `10.0.1.10` / `"web-1"` literal additions.
2. `scripts/followthroughs/web-platform-node24-pqc-13769.{sh,test.sh}`, all four runner/manifest registrations (`scripts/test-all.sh`, `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv`, `scripts/lib/test-affected-paths.sh`), and `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` Case 11 (`FT_SCRIPT`, `MIN_CASES=11 -> 10`) are cleanly retired with zero broken guards, baselines, ratchets, or shard manifests.
3. `#13840` has its `follow-through` label removed before merge and closes with `Closes #13840` so `scripts/sweep-followthroughs.sh`'s 14-day closed-set pass never hits `SCRIPT_REFUSAL=1`.

**Cut List:**
- **New scripts, guards, hooks, or workflows:** Cut (0 proposed) — existing Layer A linter, vacuity floor, pipe guard, orphan-suite lint, followthrough varq-ban, exec-bit check, shard manifest/totality tests, and `web-hosts-generic.test.sh` verify every property.
- **Editing `apps/web-platform/infra/ci-deploy.sh` comment:** Cut (CTO ruling T1) — zero linters scan `ci-deploy.sh` for the retired probe name, while editing any byte triggers live production Terraform apply via `.github/workflows/apply-deploy-pipeline-fix.yml`.
- **Replacing Case 11 in `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` with a synthetic regex test:** Cut (CTO ruling T2) — C4, C5, C6, C7, C8, and C10 already cover `pqc_runtime_probe` and `pqc_peer_kex_probe` formats and negative controls.

### Repo, Guard & Learnings Consolidation

- **Zero baseline/ratchet/census file edits required (all verified live):**
  - `scripts/guard-vacuity-floor.test.sh`: `ci-deploy-pqc-probes.test.sh` stays in `PROMOTED_FILES`; `build_mutant()` zeroes counters against `MIN_CASES=10` and scores `FIRES`; deleting `web-platform-node24-pqc-13769.test.sh` moves `n_fires` 503 -> 502 (`>= MIN_FIRING_SUITES=80`) and keeps `n_deferred` at `47 <= MAX_DEFERRED=47`.
  - `.claude/hooks/grep-q-pipe-guard.test.sh`: Live `PJ_AWK` derivation confirmed `web-platform-node24-pqc-13769.{sh,test.sh}` and `ci-deploy-pqc-probes.test.sh` Case 11 contribute `0` triples (`PJ_TRIPLES` stays `502`; both existing `docker`/`logger` exempt rows on `ci-deploy-pqc-probes.test.sh` stay required).
  - `scripts/followthrough-exec-bit.test.sh`: Live `git ls-files -s -- 'scripts/followthroughs/*.sh'` count is `253` (`251` after `git rm`, wide headroom above `MIN_PROBES=80`).
  - `scripts/lint-followthrough-varq-ban.sh`: Live counts `165` probes (`MIN_PROBES=10`), `165` rule-3 files (`MIN_REF_FILES=70`), `124` refs (`MIN_REFS=40`), `165` rule-5 files (`MIN_RULE5_FILES=100`); wide headroom after deleting 1 probe.
  - `plugins/soleur/test/fixture-relative-assert.baseline.txt`, `scripts/lint-shell-capture-exit.baseline.txt`, `scripts/lint-shell-trace-credential-refusal*.baseline.txt`, `scripts/test-affected-kb-consumers.baseline.txt`, `tests/scripts/trio-baseline.tsv`, `apps/web-platform/infra/suite-bounds-baseline.tsv`: **0** entries for `web-platform-node24-pqc-13769` or `ci-deploy-pqc-probes`.
  - Live GitHub closed-issue sweep (`gh issue list --state closed --label follow-through -L 200`): **0** closed `follow-through` issues cite `web-platform-node24-pqc-13769` or `#13840`.
- **Key institutional learnings applied:**
  - `knowledge-base/project/learnings/2026-09-24-followthrough-retirement-headers-underenumerate-touch-points.md` (caught `ci-deploy-pqc-probes.test.sh` Case 11 via repo-wide grep).
  - `knowledge-base/project/learnings/2026-10-24-retiring-probes-sweep-the-live-github-state-and-derive-the-audit-population.md` (swept closed `follow-through` issues live; hand-delete single TSV rows).
  - `knowledge-base/project/learnings/2026-12-18-a-status-flip-inherits-every-sentence-the-old-status-made-true.md` (trimmed stale pre-verification HNDL wording in `does_not_defend` on both `:8443` and `:8445`).
  - `knowledge-base/project/learnings/security-issues/2026-12-09-node24-trixie-bwrap-stderr-and-betterstack-mode1-stub-blindspot.md` (use `git rm` before running `lint-orphan-test-suites.sh`, `web-hosts-generic.test.sh`, and `guard-vacuity-floor.test.sh`).
  - `knowledge-base/project/learnings/workflow-patterns/2026-11-05-deleting-a-literal-referenced-file-reds-followthrough-varq-ban.md` (run `scripts/lint-followthrough-varq-ban.sh` before push).

### External Research Decision (Phase 1.6)

Skipped external research — sibling PQC ledger-flip precedent (`5af9f3c9f2` / PR `#13938`, `9c3e394ccb` / PR `#14359`), `ADR-343`, and deterministic local schema/guard checks cover 100% of the surface.

### Deepen-Plan Verification Summary (Plan Review + §4.45 + §4.5–§4.12)

- **Plan Review (Code Simplicity + Architecture Strategist):** `PASS` — 0 P1, 0 P2, 3 P3 (`F1` `10-line` → `11-line` array count and `F2` `grep -c` pipefail-safe form auto-applied; `F3` taste note added on `## Stack Skills`).
- **Verify-the-Negative Pass (§4.45):** 12 `confirms`, 0 `contradicts`, 1 `not-applicable` (external GitHub closed-issue sweep verified live in Phase 0.6). Verified `# growth-acked=` in `scripts/suite-durations.tsv` is read only by `regenerate-shard-manifest.py` (not `scripts-shard-manifest.test.sh` or `test-all-corpus-weight-budget.test.sh`), confirming CTO T3 hand-deletion is green.
- **Post-Edit Self-Audit Pass (§4.45):** 0 stale references to `pqc_exception`, `MIN_CASES=11`, `FT_SCRIPT`, `Case 11`, or `web-platform-node24-pqc-13769.sh` inside the proposed ledger JSON or post-deletion assertions; AC-6 grep excludes `knowledge-base/**` and `apps/web-platform/infra/ci-deploy.sh` with zero self-match risk.
- **Network-Outage Deep-Dive (§4.5) & Hard Gates (§4.6, §4.7, §4.8, §4.10, §4.12):** All 4 L3→L7 layers verified/opted out with concrete live artifacts; `## User-Brand Impact` carries explicit `threshold: none, reason: ...` scope-out; `## Observability` `discoverability_test` (`python3 scripts/lint-encryption-posture.py --repo-sweep` → `"PASS"`) measured at `5.1s` (< 15s cap, allowlisted verb, literal token); 0 PAT hits; `## Encryption Posture` and `## Scope Check` pass cleanly.

## Open Code-Review Overlap

- `#7942` (*Two mutation batteries in `plugins/soleur/test/` are named `*.mutation.sh` and run in no gate*) touches `scripts/test-all.sh` — **Acknowledge**: unrelated `plugins/soleur/test/*.mutation.sh` naming/registration cleanup; this PR only removes the retired `#13769` follow-through suite line from `scripts/test-all.sh`.

## Hypotheses

Triggered by `kex`/`ssh` substring match per `hr-ssh-diagnosis-verify-firewall` (`plan-network-outage-checklist.md`). This plan addresses a verified-green post-deploy ledger promotion and probe retirement, **not** an SSH or network outage; all four L3->L7 checklist layers are explicitly opted out with verified live telemetry artifacts:

1. **L3 firewall allow-list (opted out with artifact):** Not an outage; live private-network (`10.0.1.0/24`) peer traffic between `soleur-web-platform` and `soleur-web-2` on `:8443` and `:8445` succeeded on both hosts (`soleur-web-platform@2026-12-20T22:33:27Z`, `soleur-web-2@2026-12-20T22:34:58Z`, `VERIFIED_READY_FOR_LEDGER_FLIP`), and zero firewall/SSH/infra Terraform files are edited.
2. **L3 DNS / routing (opted out with artifact):** Both hosts resolved and reached each other over the Hetzner private subnet (`ci-deploy` `pqc_peer_kex_probe` `result=ok` on `:8443` and `:8445`, corroborated by `#13840` sweeper comments `7821850516`..`7894371016`).
3. **L7 TLS / proxy layer (verified via artifact):** Live `ci-deploy` telemetry proved `TLSv1.3` + `X25519MLKEM768` on both `:8443` and `:8445` across both hosts plus `origin_kex_cap=X25519MLKEM768` on loopback `/internal/metrics`.
4. **L7 application layer (verified via artifact):** Better Stack `ci-deploy` journal rows confirmed `node=v24.23.0`, `openssl=3.5.9`, `ssh=OpenSSH_10.0p2`, `ssh_mlkem=yes` on both `soleur-web-platform` and `soleur-web-2`.

## Technical Considerations

- **CTO Rulings (recorded in `knowledge-base/project/specs/feat-one-shot-13840-node24-mlkem-ledger-flip/decision-challenges.md`):**
  - **T1 (`apps/web-platform/infra/ci-deploy.sh` comment):** Ruled by CTO agent, 2026-12-21: leave `apps/web-platform/infra/ci-deploy.sh` untouched, keeping the historical comment referencing `web-platform-node24-pqc-13769.sh` - editing any byte alters `sha256sum` (`scripts/check-deploy-script-parity.sh`) and triggers live production Terraform apply via `.github/workflows/apply-deploy-pipeline-fix.yml`, while zero linters scan `ci-deploy.sh` for the retired probe name. Dissent: one historical comment hit remains outside `knowledge-base/` until a future substantive `ci-deploy.sh` edit cleans it up; flip to editing only if an unexpected linter fails on it.
  - **T2 (`apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` Case 11):** Ruled by CTO agent, 2026-12-21: remove `FT_SCRIPT` and Case 11, lower `MIN_CASES=11` to `MIN_CASES=10`, and update the file header comment - C1–C10 already assert probe line formats, negative controls, ADR-323 hygiene, ADR-280 curl argv, C9 static invariants, and C10 real `sh -c` execution, and `scripts/guard-vacuity-floor.test.sh` `PROMOTED_FILES` continues scoring `FIRES` at `MIN_CASES=10`. Dissent: if a future live consumer parses `pqc_peer_kex_probe` / `pqc_runtime_probe`, add a round-trip case against that real consumer then.
  - **T3 (`scripts/suite-durations.tsv` & `scripts/suite-shard-legs.tsv`):** Ruled by CTO agent, 2026-12-21: hand-delete the single `scripts/followthroughs/web-platform-node24-pqc-13769` row from each TSV and verify with `scripts-shard-manifest.test.sh` and `scripts-shard-totality.test.sh` - minimizes merge-queue conflict surface on shared TSVs and avoids `--incremental` pulling in unrelated suite churn. Dissent: fall back to `python3 scripts/regenerate-shard-manifest.py --incremental --write` (diff-audited) if manifest parity tests fail or after an `origin/main` TSV conflict.
  - **T4 (`brand_survival_threshold` & `does_not_defend` wording):** Ruled by CTO agent, 2026-12-21: set `brand_survival_threshold: none` (with explicit scope-out bullet for `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh`) and update `does_not_defend` on `:8443`/`:8445` to remove the obsolete pre-verification clause while stating post-promotion residuals (deploy-time-only KEX downgrade detection via `pqc_peer_kex_probe`, classical fallback not rejected at TLS layer, and cryptographic break of both ML-KEM-768 and X25519) - preserves `single-user incident` signal fidelity and Wave 4 `#13779` ledger honesty. Dissent: escalate immediately to `single-user incident` if scope expands to any runtime file or `docs/legal/**`.
- **CLO Domain Assessment (`soleur:legal:clo`):** Clear to proceed (zero legal blockers). Keeping `disclosed_as: "not-publicly-claimed"` and making zero edits to `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, `knowledge-base/legal/article-30-register.md`, and `knowledge-base/legal/compliance-posture.md` is mandatory under `ADR-343` C1 (merge-base anti-self-certification) and satisfies GDPR Art. 32(1) / Art. 5(2). `soleur:gdpr-gate` and CLO counsel-review attestation are not triggered. Added CLO wording precision to `does_not_defend` (`ecdhCurve` not pinned PQ-only + classical ECDSA `PROXY_TLS_CERT` Class C) and `pqc_evidence` (no dangling retired-script path, no unobserved runtime event claims, no path-wide PQC phrases).
- **CI surface activation & local runner behavior:**
  - Removing `run_suite` from `scripts/test-all.sh` and `AFFECTED_SCRIPTS_FOLLOWTHROUGHS_WEB_PLATFORM_NODE24_PQC_13769_PATHS` from `scripts/lib/test-affected-paths.sh` triggers `G1-removal` (`runner-changed` full-battery degrade on branch-scope `--affected`; `--affected-scope=staged` stays bounded) and hits `PR_GATE_MACHINERY_PATHS` + `scripts/ci-oracle-surface.txt` (human-admin `PR_AUTHOR` auto-passes `oracle-review-required`; otherwise requires SHA-bound admin approval).
  - Editing `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` triggers `.github/workflows/infra-validation.yml` (`validate`, `deploy-script-tests`, `terraform plan`), while NOT editing `ci-deploy.sh` keeps `.github/workflows/apply-deploy-pipeline-fix.yml` dormant on merge.
- **NFR register (`knowledge-base/engineering/architecture/nfr-register.md`):** No runtime behavior, latency, logging volume, or SLA changes; cryptographic posture accuracy in the Layer A ledger improves with zero NFR regression.

## User-Brand Impact

- **If this lands broken, the user experiences:** No direct runtime impact on end users (zero production runtime, UI, or legal-doc files change); a broken ledger schema or broken test-suite registration would red CI (`test` / `infra-validation.yml`) and block unrelated merges, or failing to strip the `follow-through` label from `#13840` would red the daily follow-through sweeper for 14 days.
- **If this leaks, the user's [data / workflow / money] is exposed via:** No user data, credentials, PII, or payment surfaces are read, stored, or exposed; `scripts/encryption-posture-ledger.json` is already public in `jikig-ai/soleur` and `pqc_evidence` records only non-sensitive hostnames (`soleur-web-platform`, `soleur-web-2`), software versions, UTC timestamps, and negotiated TLS 1.3 KEX group names.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Only internal ledger metadata (`disclosed_as: "not-publicly-claimed"`, zero `docs/legal/**` edits) and test/probe retirement files change, with zero production runtime or user-facing impact, so `none` avoids inflating the review panel while keeping `single-user incident` reserved for live user/runtime/disclosure risk (CTO ruling T4).
- `threshold: none, reason: apps/web-platform/infra/ci-deploy-pqc-probes.test.sh is a test-only file under apps/web-platform/infra/ retiring Case 11 for a deleted follow-through script, with zero production runtime, Terraform, or user-facing legal-doc modifications.`

## Observability

```yaml
liveness_signal:
  what: "Layer A encryption-posture sweep (scripts/lint-encryption-posture.py --repo-sweep) plus deploy-time Better Stack ci-deploy pqc_runtime_probe and pqc_peer_kex_probe telemetry"
  cadence: "Every PR/push via CI required check `test` (Layer A ledger sweep) and every web-platform deploy via ci-deploy.sh (runtime/peer KEX telemetry)"
  alert_target: "CI required check failure on PR / main-health-monitor issue on main"
  configured_in: "scripts/test-all.sh (scripts/lint-encryption-posture) and apps/web-platform/infra/ci-deploy.sh (pqc_runtime_probe, pqc_peer_kex_probe)"

error_reporting:
  destination: "GitHub Actions CI check annotations (scripts/lint-encryption-posture.py stderr/stdout FAIL lines) and Better Stack shared control log source (ci-deploy syslog rows)"
  fail_loud: "scripts/lint-encryption-posture.py prints `FAIL: ...` and exits 1 on schema, pqc_exception polarity, or legal overclaim violations; scripts/sweep-followthroughs.sh exits 1 with SCRIPT_REFUSAL=1 if a closed follow-through issue retains its label after probe deletion"

failure_modes:
  - mode: "pqc_exception left on hybrid-mlkem row or missing/short pqc_evidence"
    detection: "scripts/lint-encryption-posture.py --repo-sweep (MB-P2 polarity check) fails in CI"
    alert_route: "PR required check `test` blocks merge"
  - mode: "Literal 10.0.1.10 or \"web-1\" added in ledger pqc_evidence exceeding IP_CEIL=292 or KEY_CEIL=437"
    detection: "apps/web-platform/infra/web-hosts-generic.test.sh fails in infra-validation.yml"
    alert_route: "PR required check `infra-validation` blocks merge"
  - mode: "Orphaned Case 11 in ci-deploy-pqc-probes.test.sh or stale TSV/shard registration after probe deletion"
    detection: "apps/web-platform/infra/ci-deploy-pqc-probes.test.sh, scripts/lint-orphan-test-suites.sh, plugins/soleur/test/scripts-shard-manifest.test.sh, and scripts/guard-vacuity-floor.test.sh fail in CI"
    alert_route: "PR required checks `test` and `infra-validation` block merge"
  - mode: "Issue #13840 closed while still carrying `follow-through` label after probe deletion"
    detection: "scripts/sweep-followthroughs.sh 14-day closed-set pass sets SCRIPT_REFUSAL=1 and exits 1"
    alert_route: "scheduled-followthrough-sweeper.yml failure alert to ops"

logs:
  where: "Better Stack Logs shared control source (SYSLOG_IDENTIFIER=ci-deploy) for live probe telemetry; GitHub Actions run logs for Layer A and test-suite execution"
  retention: "Better Stack control source hot + S3 archive per BS_CONTROL_TABLE / BS_CONTROL_TABLE_S3; GitHub Actions logs 90 days"

discoverability_test:
  command: python3 scripts/lint-encryption-posture.py --repo-sweep
  expected_output: "PASS"
```

## Encryption Posture

```yaml
at_rest: []
in_transit:
  - connection: "web hosts <-> web hosts session-router proxy (:8443, private network)"
    enforced_at: "apps/web-platform/server/proxy-tls.ts (INTERNAL_TLS_MIN_VERSION TLSv1.3 + pinned PROXY_TLS_CERT); apps/web-platform/server/session-proxy.ts (createProxyServer and proxyClientToOwner minVersion TLSv1.3 + SOLEUR_PROXY_PEER_ALLOWLIST); apps/web-platform/infra/proxy-tls.tf"
    tls: "TLS 1.3 enforced (minVersion TLSv1.3, hybrid X25519MLKEM768 on Node 24 / OpenSSL 3.5+) with pinned ECDSA PROXY_TLS_CERT over Hetzner private network"
    min_tls_version: "1.3"
    cert_verification: "on"
    pqc_kex: "hybrid-mlkem"
    pqc_evidence: "Verified live post-deploy on 2026-12-21 via Better Stack ci-deploy telemetry (#13769 / #13840, VERIFIED_READY_FOR_LEDGER_FLIP; corroborated by daily sweeper comments 7821850516..7894371016 on #13840): soleur-web-platform@2026-12-20T22:33:27Z (node=v24.23.0, openssl=3.5.9, ssh=OpenSSH_10.0p2, ssh_mlkem=yes, origin_kex_cap=X25519MLKEM768, peer soleur-web-2 :8443=TLSv1.3/X25519MLKEM768) and soleur-web-2@2026-12-20T22:34:58Z (node=v24.23.0, openssl=3.5.9, ssh=OpenSSH_10.0p2, ssh_mlkem=yes, origin_kex_cap=X25519MLKEM768, peer soleur-web-platform :8443=TLSv1.3/X25519MLKEM768)."
    does_not_defend: "A compromised web host holding PROXY_TLS_KEY/PROXY_HELLO_HMAC_KEY, a Terraform-state reader with private-net access, classical TLS 1.3 fallback (X25519) if a peer downgrades or during rolling-upgrade skew (ecdhCurve is not pinned PQ-only; caught at next deploy by ci-deploy pqc_peer_kex_probe rather than continuous real-time alerting), classical ECDSA server identity (PROXY_TLS_CERT, ADR-343 Class C), or a future break of both ML-KEM-768 and X25519"
    disclosed_as: "not-publicly-claimed"
  - connection: "web hosts -> exec web host inngest-exec-receiver (:8445, private network)"
    enforced_at: "apps/web-platform/server/proxy-tls.ts (INTERNAL_TLS_MIN_VERSION TLSv1.3 + pinned PROXY_TLS_CERT); apps/web-platform/server/inngest-exec-receiver.ts (startInngestExecReceiver minVersion TLSv1.3 + SOLEUR_PROXY_PEER_ALLOWLIST); apps/web-platform/server/inngest/exec-forward-client.ts (forwardStepCall minVersion TLSv1.3); apps/web-platform/infra/proxy-tls.tf"
    tls: "TLS 1.3 enforced (minVersion TLSv1.3, hybrid X25519MLKEM768 on Node 24 / OpenSSL 3.5+) with pinned ECDSA PROXY_TLS_CERT over Hetzner private network"
    min_tls_version: "1.3"
    cert_verification: "on"
    pqc_kex: "hybrid-mlkem"
    pqc_evidence: "Verified live post-deploy on 2026-12-21 via Better Stack ci-deploy telemetry (#13769 / #13840, VERIFIED_READY_FOR_LEDGER_FLIP; corroborated by daily sweeper comments 7821850516..7894371016 on #13840): soleur-web-platform@2026-12-20T22:33:27Z (node=v24.23.0, openssl=3.5.9, ssh=OpenSSH_10.0p2, ssh_mlkem=yes, origin_kex_cap=X25519MLKEM768, peer soleur-web-2 :8445=TLSv1.3/X25519MLKEM768) and soleur-web-2@2026-12-20T22:34:58Z (node=v24.23.0, openssl=3.5.9, ssh=OpenSSH_10.0p2, ssh_mlkem=yes, origin_kex_cap=X25519MLKEM768, peer soleur-web-platform :8445=TLSv1.3/X25519MLKEM768)."
    does_not_defend: "A compromised web host holding PROXY_TLS_KEY and Inngest signing material, a Terraform-state reader with private-network access, classical TLS 1.3 fallback (X25519) if a peer downgrades or during rolling-upgrade skew (ecdhCurve is not pinned PQ-only; caught at next deploy by ci-deploy pqc_peer_kex_probe rather than continuous real-time alerting), classical ECDSA server identity (PROXY_TLS_CERT, ADR-343 Class C), or a future break of both ML-KEM-768 and X25519"
    disclosed_as: "not-publicly-claimed"
```

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief / issue #13840] promote the :8443 (session-router proxy) and :8445 (inngest-exec-receiver) connection rows in scripts/encryption-posture-ledger.json from pqc_kex \"classical-exception\" to \"hybrid-mlkem\" (removing pqc_exception and citing the verified live Better Stack ci-deploy telemetry below in pqc_evidence)" | Proposed Solution §1; `scripts/encryption-posture-ledger.json`; AC-1, AC-2, AC-3 | mapped |
| 2 | "[brief / issue #13840] retire scripts/followthroughs/web-platform-node24-pqc-13769.sh, scripts/followthroughs/web-platform-node24-pqc-13769.test.sh, and ALL their registrations and references (scripts/test-all.sh, scripts/suite-shard-legs.tsv, scripts/suite-durations.tsv, scripts/lib/test-affected-paths.sh, plus grep repo-wide for web-platform-node24-pqc-13769 so no guard/baseline/census/audit file breaks on deletion — e.g. guard-vacuity-floor.test.sh, fixture-relative-assert, lint-shell-capture-exit, lint-shell-trace-credential-refusal, etc.!)" | Proposed Solution §2; Files to Delete (2 probe files); Files to Edit (`scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh`); AC-4, AC-5, AC-6, AC-7 | mapped |
| 3 | "[brief] Keep disclosed_as unchanged and zero edits to docs/legal/**." | Proposed Solution §1 & §2; CLO Assessment; AC-1, AC-8 | mapped |
| 4 | "[brief] Check web-hosts-generic.test.sh ratchet (\"web-1\" / 10.0.1.10) — DO NOT add literal 10.0.1.10 or \"web-1\" into scripts/encryption-posture-ledger.json!" | Proposed Solution §1; AC-3, TS-3 | mapped |
| 5 | "[brief / issue #13840] Note: removing the follow-through label from #13840 happens at ship/close time before/with closing #13840." | Proposed Solution §3; AC-9 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/encryption-posture-ledger.json` | asks 1, 3, 4 ("promote the :8443 ... and :8445 ... connection rows in scripts/encryption-posture-ledger.json from pqc_kex \"classical-exception\" to \"hybrid-mlkem\" (removing pqc_exception and citing the verified live Better Stack ci-deploy telemetry below in pqc_evidence)") | asked |
| Delete `scripts/followthroughs/web-platform-node24-pqc-13769.sh` & `.test.sh` | ask 2 ("retire scripts/followthroughs/web-platform-node24-pqc-13769.sh, scripts/followthroughs/web-platform-node24-pqc-13769.test.sh") | asked |
| `scripts/test-all.sh`, `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv`, `scripts/lib/test-affected-paths.sh` | ask 2 ("and ALL their registrations and references (scripts/test-all.sh, scripts/suite-shard-legs.tsv, scripts/suite-durations.tsv, scripts/lib/test-affected-paths.sh ...)") | asked |
| `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` (remove `FT_SCRIPT` + Case 11, lower `MIN_CASES=11` -> `10`) | ask 2 ("plus grep repo-wide for web-platform-node24-pqc-13769 so no guard/baseline/census/audit file breaks on deletion") — Case 11 directly executes `web-platform-node24-pqc-13769.sh` and would fail `infra-validation.yml` immediately on deletion (CTO ruling T2) | asked |
| Update `tls` & `does_not_defend` on `:8443` / `:8445` rows | — | inferred — justification: both rows currently carry `"or HNDL until live X25519MLKEM768 is verified post-deploy"`, which becomes false on promotion to `hybrid-mlkem` (`2026-12-18-a-status-flip-inherits-every-sentence-the-old-status-made-true.md`, CTO ruling T4, CLO wording precision) |
| Ship-time `gh issue edit 13840 --remove-label follow-through` + `Closes #13840` | ask 5 ("removing the follow-through label from #13840 happens at ship/close time before/with closing #13840") | asked |

### Split Assessment

- Subsystems touched: 2 — `scripts`, `apps/web-platform`
- Planned files: 8 (6 edited, 2 deleted) | Estimated changed lines: ~1,150 deleted (2 retired files + C11 + 15 registration lines), ~30 edited
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines (note: deleted retired-probe lines exceed 800 lines, while net non-deletion diff is ~30 lines; probe deletion and ledger flip are atomic per `#13840` contract)
- Recommendation: single PR — `#13840`'s retirement contract pairs the ledger promotion and probe retirement in one atomic PR (mirroring sibling PR `#13938` / `5af9f3c9f2`, `-1,185` deletions / `+8` insertions); splitting would leave either a dead probe firing daily on promoted rows or a stale `classical-exception` with no probe watching it.

## Acceptance Criteria

- [ ] **AC-1 (`:8443` & `:8445` ledger promotion):** Both `web hosts <-> web hosts session-router proxy (:8443, private network)` and `web hosts -> exec web host inngest-exec-receiver (:8445, private network)` rows in `scripts/encryption-posture-ledger.json` have `in_transit.pqc_kex == "hybrid-mlkem"`, `in_transit.min_tls_version == "1.3"`, `in_transit.disclosed_as == "not-publicly-claimed"`, NO `pqc_exception` key, updated `tls` + `does_not_defend` (obsolete pre-verification clause removed and post-promotion residuals stated per CTO T4 + CLO), and `pqc_evidence` citing the 2026-12-21 verified live Better Stack `ci-deploy` telemetry (`soleur-web-platform@2026-12-20T22:33:27Z` and `soleur-web-2@2026-12-20T22:34:58Z`, `node=v24.23.0`, `openssl=3.5.9`, `ssh=OpenSSH_10.0p2`, `ssh_mlkem=yes`, `origin_kex_cap=X25519MLKEM768`, `:8443`/`:8445` `TLSv1.3/X25519MLKEM768`) with zero dangling references to `scripts/followthroughs/web-platform-node24-pqc-13769.sh`.
- [ ] **AC-2 (Layer A ledger sweep passes):** `python3 scripts/lint-encryption-posture.py --repo-sweep` exits `0` with `0 failing checks -> PASS`, and `bash scripts/lint-encryption-posture.test.sh` passes completely.
- [ ] **AC-3 (`web-hosts-generic.test.sh` literal ratchets flat):** Neither `10.0.1.10` nor `"web-1"` appears in the `git diff` of `scripts/encryption-posture-ledger.json` (or any edited non-KB file), and `bash apps/web-platform/infra/web-hosts-generic.test.sh` exits `0` with `N_IP <= 292` and `N_KEY <= 437`.
- [ ] **AC-4 (Probe & test retired cleanly via `git rm`):** `scripts/followthroughs/web-platform-node24-pqc-13769.sh` and `scripts/followthroughs/web-platform-node24-pqc-13769.test.sh` are removed from git (`git ls-files 'scripts/followthroughs/web-platform-node24-pqc-13769*'` returns empty), and their entries are removed from `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, and `scripts/suite-shard-legs.tsv`.
- [ ] **AC-5 (`ci-deploy-pqc-probes.test.sh` updated & vacuity-compliant):** `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` removes `FT_SCRIPT`, the C11 header bullet, and Case 11, lowers `MIN_CASES=11` to `MIN_CASES=10` directly above the floor `if`, passes `bash apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` (`10 passed, 0 failed (10 cases)`), and passes `bash scripts/guard-vacuity-floor.test.sh` + `bash .claude/hooks/grep-q-pipe-guard.test.sh`.
- [ ] **AC-6 (Repo-wide retirement grep clean & `ci-deploy.sh` untouched):** `git grep -n 'web-platform-node24-pqc-13769' -- ':!knowledge-base/**' ':!apps/web-platform/infra/ci-deploy.sh'` returns empty, AND `git diff origin/main -- apps/web-platform/infra/ci-deploy.sh` is empty (preventing `apply-deploy-pipeline-fix.yml` from firing on merge).
- [ ] **AC-7 (All guard, orphan, shard, followthrough, and baseline checks pass post-`git rm`):**
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash scripts/followthrough-exec-bit.test.sh`
  - `bash scripts/lint-followthrough-varq-ban.sh` and `bash scripts/lint-followthrough-varq-ban.test.sh`
  - `bash plugins/soleur/test/scripts-shard-manifest.test.sh`
  - `bash plugins/soleur/test/scripts-shard-totality.test.sh`
  - `bash scripts/test-all-corpus-weight-budget.test.sh`
  - `bash scripts/test-affected-kb-consumers.test.sh`
  - `bash scripts/test-all.sh --enumerate scripts | { grep -c web-platform-node24-pqc-13769 || true; }` prints `0`
- [ ] **AC-8 (Zero legal-doc edits):** `git diff origin/main -- docs/legal/ plugins/soleur/docs/pages/legal/ knowledge-base/legal/` is empty.
- [ ] **AC-9 (Ship/close ordering for `#13840`):** At ship time, **before** merging PR `#14484`, remove the `follow-through` label from `#13840` (`gh issue edit 13840 --remove-label follow-through`, verified via `gh issue view 13840 --json labels`), put `Closes #13840` in the PR body (not title), and after merge verify `#13840` is closed (`COMPLETED`) without `follow-through` so `scripts/sweep-followthroughs.sh` never hits `SCRIPT_REFUSAL=1`.

## Test Scenarios

- **TS-1 (`unit` — Layer A ledger schema & `MB-P2` polarity):** Given `:8443` and `:8445` promoted to `pqc_kex: "hybrid-mlkem"` with `pqc_exception` removed, `min_tls_version: "1.3"`, `disclosed_as: "not-publicly-claimed"`, and 2026-12-21 `pqc_evidence`, when running `python3 scripts/lint-encryption-posture.py --repo-sweep` and `bash scripts/lint-encryption-posture.test.sh`, then both exit `0` (`0 failing checks -> PASS`, all unit & mutation cases green).
- **TS-2 (`unit` — `ci-deploy-pqc-probes.test.sh` C1–C10 + vacuity floor):** Given `FT_SCRIPT` and Case 11 removed and `MIN_CASES=10` in `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh`, when running `bash apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` and `bash scripts/guard-vacuity-floor.test.sh`, then `ci-deploy-pqc-probes.test.sh` reports `10 passed, 0 failed (10 cases)` and `guard-vacuity-floor.test.sh` reports `PROMOTED_FILES` PASS (`FIRES`) with `n_deferred <= 47`.
- **TS-3 (`integration` — `web-hosts-generic.test.sh` IP/key ratchets):** Given `pqc_evidence` citing `soleur-web-platform` and `soleur-web-2` with zero `10.0.1.10` or `"web-1"` literals, when running `bash apps/web-platform/infra/web-hosts-generic.test.sh`, then `N_IP <= 292` and `N_KEY <= 437` and the suite exits `0`.
- **TS-4 (`integration` — Shard manifest, totality, orphan-suite, exec-bit, varq-ban, and pipe-guard parity post-`git rm`):** Given both retired probe files removed via `git rm` and their 4 registration sites cleaned up, when running `scripts/lint-orphan-test-suites.sh`, `scripts/followthrough-exec-bit.test.sh`, `scripts/lint-followthrough-varq-ban.sh`, `scripts/lint-followthrough-varq-ban.test.sh`, `plugins/soleur/test/scripts-shard-manifest.test.sh`, `plugins/soleur/test/scripts-shard-totality.test.sh`, `scripts/test-all-corpus-weight-budget.test.sh`, `scripts/test-affected-kb-consumers.test.sh`, and `.claude/hooks/grep-q-pipe-guard.test.sh`, then every suite exits `0` with zero phantom labels, zero orphan suites, and `PJ_TRIPLES == 502`.
- **TS-5 (`integration` — Negative scope / safety checks):** When checking `git diff origin/main -- docs/legal/ plugins/soleur/docs/pages/legal/ knowledge-base/legal/ apps/web-platform/infra/ci-deploy.sh` and `git grep -n 'web-platform-node24-pqc-13769' -- ':!knowledge-base/**' ':!apps/web-platform/infra/ci-deploy.sh'`, then both return empty output.

## Dependencies & Risks

### Precedent Diff (Deepen-Plan §4.4)

Canonical sibling precedent: commit `5af9f3c9f2` (PR `#13938` / `#13923`, *"feat(pqc): promote web-2 cloudflared tunnel to hybrid-mlkem and retire #13770 probe"*).

| Aspect | Precedent (`5af9f3c9f2` / PR `#13938`) | This Plan (`#13840`) | Reason for Difference |
|---|---|---|---|
| Ledger promotion (`scripts/encryption-posture-ledger.json`) | 1 connection row (`web-2 cloudflared connector`), `classical-exception` -> `hybrid-mlkem`, removed `pqc_exception`, updated `tls`/`does_not_defend`/`pqc_evidence`, kept `disclosed_as: "not-publicly-claimed"` | 2 connection rows (`:8443` session-router proxy, `:8445` inngest-exec-receiver), identical schema transition + explicit CLO/CTO post-promotion residuals in `does_not_defend` | Two internal ports share the `#13769` / `#13840` probe; `ecdhCurve` is not pinned PQ-only so classical fallback residual is stated explicitly |
| Probe & test deletion | `git rm` 2 files (`cloudflared-pq-tunnel-13770.{sh,test.sh}`) | `git rm` 2 files (`web-platform-node24-pqc-13769.{sh,test.sh}`) | Identical |
| Runner / shard / affected-paths cleanup | Removed entries in `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv` | Identical 4 files | Identical |
| Cross-file round-trip consumer test | None | Update `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` (remove `FT_SCRIPT` + Case 11, `MIN_CASES=11 -> 10`) | `#13769` added Case 11 round-tripping `ci-deploy.sh` output into `web-platform-node24-pqc-13769.sh`; deleting the probe breaks C11 |
| Live deploy script comment | None | Leave `apps/web-platform/infra/ci-deploy.sh` untouched (CTO T1) | Any edit alters `sha256sum` and fires live `apply-deploy-pipeline-fix.yml` on merge |

### Risks & Mitigations

- **`origin/main` merge conflicts on hot shared files (`scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, `scripts/encryption-posture-ledger.json`):**
  - *Mitigation:* Never resolve TSV conflicts with `--ours`. Resolve `scripts/test-all.sh` and `scripts/lib/test-affected-paths.sh` first, `git checkout --theirs scripts/suite-shard-legs.tsv scripts/suite-durations.tsv`, and run `python3 scripts/regenerate-shard-manifest.py --incremental --write` (diff-audited) to cleanly drop only `web-platform-node24-pqc-13769`. On `scripts/encryption-posture-ledger.json`, merge sibling row edits semantically and re-run `lint-encryption-posture.py --repo-sweep` + `web-hosts-generic.test.sh`.
- **Sweeper `SCRIPT_REFUSAL=1` race if `#13840` closes while still labelled `follow-through`:**
  - *Mitigation:* Run `gh issue edit 13840 --remove-label follow-through` **before** merging PR `#14484` (AC-9).
- **Accidental `10.0.1.10` or `"web-1"` literal in `pqc_evidence`:**
  - *Mitigation:* Both `IP_CEIL=292` and `KEY_CEIL=437` have `0` headroom; exact JSON snippet above uses `soleur-web-platform` / `soleur-web-2` only, verified by AC-3 / TS-3.
- **Heavy PR CI / `oracle-review-required` activation:**
  - *Mitigation:* Expected because `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-shard-legs.tsv`, and `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` are touched. Rely on CI's required `test` + `infra-validation` checks on the pushed head alongside the targeted local verification battery above.

## References & Research

- Tracking issue: `#13840` (parent Wave 1.2 `#13769` `CLOSED`, Epic `#13780`, Wave 4 public-disclosure tracker `#13779`)
- Draft PR: `#14484` (`feat-one-shot-13840-node24-mlkem-ledger-flip`)
- Governing ADR: `knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md`
- Sibling precedent: commit `5af9f3c9f2` (PR `#13938` / `#13923`), commit `9c3e394ccb` (PR `#14359`)
- Decision log: `knowledge-base/project/specs/feat-one-shot-13840-node24-mlkem-ledger-flip/decision-challenges.md`
- Key learnings:
  - `knowledge-base/project/learnings/2026-09-24-followthrough-retirement-headers-underenumerate-touch-points.md`
  - `knowledge-base/project/learnings/2026-10-24-retiring-probes-sweep-the-live-github-state-and-derive-the-audit-population.md`
  - `knowledge-base/project/learnings/2026-12-18-a-status-flip-inherits-every-sentence-the-old-status-made-true.md`
  - `knowledge-base/project/learnings/security-issues/2026-12-09-node24-trixie-bwrap-stderr-and-betterstack-mode1-stub-blindspot.md`
  - `knowledge-base/project/learnings/workflow-patterns/2026-11-05-deleting-a-literal-referenced-file-reds-followthrough-varq-ban.md`
