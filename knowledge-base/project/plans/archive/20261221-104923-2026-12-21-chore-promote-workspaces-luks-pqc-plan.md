---
title: "chore(pqc): promote hcloud_volume.workspaces_luks to symmetric_key_bits 256 after live web-1 cipher verification"
type: chore
date: 2026-12-21
slug: chore-promote-workspaces-luks-pqc
branch: feat-one-shot-14020-workspaces-luks-pqc
issue: 14020
closes: 14020
priority: p2-medium
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: false
---

# chore(pqc): promote `hcloud_volume.workspaces_luks` to `symmetric_key_bits: 256` after live `web-1` cipher verification

## Enhancement Summary

**Deepened on:** 2026-12-21
**Sections enhanced:** Proposed Change, Encryption Posture, Research Insights, Acceptance Criteria, Test Scenarios
**Research & review lenses used:** Plan Review Eng Panel (`architecture-strategist` + `code-simplicity-reviewer` + `spec-flow-analyzer`), Security & ADR-343 Compliance Auditor (CTO/CLO lens + §4.45 Verify-the-Negative), Downstream Consumer & Affected-Suites Auditor

### Key Improvements

1. **Replaced hardcoded global ledger counts with merge-base delta assertions (Eng Panel F1, `cq-ac-must-not-depend-on-concurrent-sessions`):** AC4 and TS3 now assert `+1 symmetric-256-grover-safe`, `-1 unverified`, and `0` total-store delta relative to `origin/main` instead of hardcoded `(28): ...=16, unverified=9`, preventing false failures if another PR updates `scripts/encryption-posture-ledger.json` before merge.
2. **Eliminated JSON double-quote escaping trap and added surgical-edit + ratchet guardrails (Eng Panel F2 + Security Auditor + Downstream Consumer Auditor):** Switched the embedded live log line inside `at_rest.evidence` to backticks (matching existing backtick anchors on line 372), added an explicit surgical in-place edit instruction preserving 1-space indentation and raw UTF-8, and documented the repo-global `apps/web-platform/infra/web-hosts-generic.test.sh` `"web-1"` ratchet (`KEY_CEIL=437`, currently at ceiling — keep `web-1` unquoted and omit `10.0.1.10`).
3. **Closed AC-to-TS verification gaps and pre-commit diff blind spot (Eng Panel F3):** Tightened TS1 with cardinality assertion (`length == 1 and all`), `outcome_class=pass outcome_reason=verified`, `boot_id`, preserved `#13365`/content anchors, and removal of the stale pending phrase; added a `diff -u` non-target-row invariance check in TS2; and anchored TS5 against `git merge-base origin/main HEAD` so it works both pre-commit and post-commit.

### New Considerations Discovered

- **ADR-343 C2 zero-decay proof:** `git diff 183f1f0736f2a0b190b16ce55812ca8174f90286..origin/main` across `luks-monitor.sh`, `workspaces-cutover.sh`, `workspaces-luks.tf`, `soleur-host-bootstrap.sh`, and `.github/workflows/workspaces-luks-verify.yml` is empty, making run `50613085740` (`2026-12-20`) the zero-decay C2 evidence anchor.
- **Guard 1 shared-anchor weakest-row guarantee:** Three stores (`hcloud_volume.workspaces_luks`, `hcloud_volume.workspaces`, and `hcloud_volume.git_data_luks`) resolve to `docs/legal/privacy-policy.md:775` (mirror `:776`). Because `scripts/lib/encryption_posture/sweep.py` evaluates `check_at_rest` independently per row and accumulates failures, promoting `hcloud_volume.workspaces_luks` to `grover-symmetric` does not weaken `MB-P1` or `MB-P1b` while the two sibling rows remain `unverified`.
- **Complete consumer & suite clearance:** Audited all 47 non-KB files referencing `encryption-posture-ledger` (43 `.json`, 4 `.schema.json`) — zero tests hardcode `workspaces_luks` as `unverified` or assert store `pqc_status` counts, and `scripts/lint-betterstack-emitter-read.sh` cannot false-positive on the edited text.

---

Promote the `hcloud_volume.workspaces_luks` store row in `scripts/encryption-posture-ledger.json` from `pqc_status: "unverified"` to `symmetric_key_bits: 256` and `pqc_status: "symmetric-256-grover-safe"`, recording the two verified post-merge live `workspaces-luks-verify.yml` runs on `web-1` (`48904602323` on `2026-12-12` and `50613085740` on `2026-12-20`) that observed `cipher=aes-xts-plain64 keysize=512`.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform; not modified by this PR)

## Files to Edit

1. `scripts/encryption-posture-ledger.json` — Update only the `hcloud_volume.workspaces_luks` entry under `stores[]`: record live `workspaces-luks-verify.yml` runs `48904602323` (`2026-12-12`) and `50613085740` (`2026-12-20`) with observed `cipher=aes-xts-plain64 keysize=512` in `at_rest.evidence`, add `"symmetric_key_bits": 256`, and update `"pqc_status"` from `"unverified"` to `"symmetric-256-grover-safe"`. Leave `disclosed_as`, `defends_against`, `does_not_defend`, `live_verification`, `device_binding`, `web_host.container_writable_layer`, `hcloud_volume.workspaces`, and all other ledger rows unchanged.

## Files to Create

None (data-only ledger promotion; zero edits to `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, scripts, workflows, or application code).

## Proposed Change

Perform a surgical in-place edit on only the `hcloud_volume.workspaces_luks` object in `scripts/encryption-posture-ledger.json` (lines 362–379). Do **not** re-serialize the whole file with default `jq` (2-space indent) or `json.dump(..., indent=1)` (`ensure_ascii=True`), which would disturb the file's 1-space indentation (4 spaces inside `stores[].at_rest`) or raw UTF-8 punctuation (`—`, `…`) on unrelated rows.

- In `at_rest.evidence`, replace the pending tracking parenthetical:
  `(#13772; pqc_status stays unverified until live post-merge observation on web-1, promotion tracked #14020)`
  with (using backticks around the log line for valid JSON without extra backslash escapes, and keeping `web-1` unquoted with zero `10.0.1.10` literals):
  `(#13772, PR #14016); OBSERVED LIVE on web-1 (#14020): workspaces-luks-verify.yml run 48904602323 (2026-12-12, main 1c9073ccb94efd77499c71df93a9c56e98bcb83a) and scheduled run 50613085740 (2026-12-20, main 183f1f0736f2a0b190b16ce55812ca8174f90286, zero-decay C2 anchor) both succeeded (outcome_class=pass outcome_reason=verified) with \`[luks-monitor] OK: /mnt/data is LUKS-backed (device_type=crypto_LUKS mount_source=/dev/mapper/workspaces escrow=ok header=readable cipher=aes-xts-plain64 keysize=512 boot_id=8c86d413-5e03-46de-9c73-dabec64c096e)\` (aes-xts-plain64 keysize=512 => 256-bit effective XTS symmetric key per ADR-343; web_host.container_writable_layer and shared-anchor siblings hcloud_volume.workspaces and hcloud_volume.git_data_luks stay unverified until live-measured)`
- Insert `    "symmetric_key_bits": 256,` (4 leading spaces, matching sibling promoted rows `byok.encryption_envelope`, `keyward.durable_objects`, and `cloudflare_r2_bucket.*`) immediately before `"pqc_status"`.
- Change `    "pqc_status": "unverified"` to `    "pqc_status": "symmetric-256-grover-safe"`.
- Keep `web_host.container_writable_layer` at `pqc_status: "unverified"` (omitting `symmetric_key_bits`) per ADR-343 C1 weakest-row parity until `web-2`'s `hcloud_volume.workspaces` is also live-measured.
- Keep `disclosed_as` (`docs/legal/privacy-policy.md:Encrypted workspace storage`) unchanged and make zero edits to `docs/legal/**` or `plugins/soleur/docs/pages/legal/**`.

### Research Insights

- **Ratchet safety (`apps/web-platform/infra/web-hosts-generic.test.sh`):** This repo-global guard counts literal `"web-1"` (`KEY_CEIL=437`, currently at ceiling) and `10.0.1.10` (`IP_CEIL=292`) across all non-KB non-`.md` tracked files including `scripts/encryption-posture-ledger.json`. Keeping `web-1` bare/unquoted (`OBSERVED LIVE on web-1`) and avoiding `10.0.1.10` keeps both counts strictly unchanged (`+0`).
- **JSON escaping & whitespace discipline:** Using backticks around the verbatim `[luks-monitor] OK: ...` string matches existing backtick anchors on line 372 (`` `cryptsetup luksFormat ...` ``, `` `WORKSPACES_MOUNT=...` ``) and avoids unescaped double-quote syntax errors in JSON.

## User-Brand Impact

- **If this lands broken, the user experiences:** Invalid ledger JSON or inconsistent `pqc_status`/`symmetric_key_bits` fails CI's merge-blocking `encryption-posture` check; worse, prematurely promoting `web_host.container_writable_layer` without `web-2` live measurement would misrepresent the weakest-row encryption posture of customer workspace working copies and session transcripts.
- **If this leaks, the user's workspace data is exposed via:** No secrets or runtime host configuration change in this PR, but relaxing Layer A Guard 1 (`MB-P1`) on a publicly disclosed store (`docs/legal/privacy-policy.md:Encrypted workspace storage`) without verified live cipher evidence would create a false-assurance legal/compliance gap (the `#6588` claim-vs-reality class).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Matches `ADR-343` (`brand_survival_threshold: single-user incident`) because `hcloud_volume.workspaces_luks` backs live `web-1` customer workspace storage with a public `disclosed_as` legal anchor, though the change itself is a single verified ledger row with zero runtime or legal-copy edits.

## Observability

```yaml
liveness_signal:
  what: "Daily workspaces-luks-verify.yml verify job (luks-monitor.sh live cryptsetup status cipher=aes-xts-plain64 keysize=512 probe on web-1) and CI encryption-posture Layer A --repo-sweep check"
  cadence: "daily (workspaces-luks-verify.yml schedule) and per-PR (CI test aggregator)"
  alert_target: "ops email + ci/luks-verify GitHub alarm issue + Sentry Crons check-in on workspaces-luks-verify.yml; required CI check failure on encryption-posture"
  configured_in: ".github/workflows/workspaces-luks-verify.yml and .github/workflows/ci.yml"

error_reporting:
  destination: "Sentry Crons monitor for workspaces-luks-verify.yml (web-platform) and GitHub Actions required check failure annotations"
  fail_loud: "luks-monitor.sh exits non-zero emitting [luks-monitor] FAIL (cipher_weak) -> outcome_class=posture; scripts/lint-encryption-posture.py prints FAIL: <what> -> <fix> on stderr and exits 1"

failure_modes:
  - mode: "Live web-1 /dev/mapper/workspaces cipher or keysize drifts from aes-xts-plain64 / 512"
    detection: "Daily workspaces-luks-verify.yml verify step parses cryptsetup status via luks-monitor.sh"
    alert_route: "outcome_class=posture triggers ops email, ci/luks-verify alarm issue, and Sentry Crons error check-in"
  - mode: "Ledger row violates schema, Guard 1 anti-overclaim, or symmetric_key_bits/pqc_status invariants"
    detection: "Hermetic Layer A python3 scripts/lint-encryption-posture.py --repo-sweep in CI required test check"
    alert_route: "PR merge blocked with FAIL: diagnostics naming the exact store and fix"

logs:
  where: "GitHub Actions run logs for workspaces-luks-verify.yml and ci.yml; Better Stack Logs for host luks-monitor emits"
  retention: "90 days in GitHub Actions logs; Better Stack retention policy for host logs"

discoverability_test:
  command: python3 scripts/lint-encryption-posture.py --repo-sweep
  expected_output: PASS
```

## Encryption Posture

```yaml
at_rest:
  - store: hcloud_volume.workspaces_luks
    mechanism: luks
    symmetric_key_bits: 256
    pqc_status: symmetric-256-grover-safe
    evidence: "apps/web-platform/infra/workspaces-cutover.sh pinned --cipher aes-xts-plain64 --key-size 512 (#13772, PR #14016); live web-1 cryptsetup status verified in workspaces-luks-verify.yml runs 48904602323 (2026-12-12) and 50613085740 (2026-12-20, zero-decay C2 anchor) reporting cipher=aes-xts-plain64 keysize=512 (256-bit effective XTS symmetric key per ADR-343)"
    defends_against: "a seized/RMA'd or snapshot-imaged Hetzner block volume: workspace working copies, CLI session transcripts, DSAR export temp workspace copies, and legacy /workspaces data are unreadable without the Doppler-held LUKS passphrase"
    does_not_defend: "a leaked service-role credential, an RLS bypass, an SSRF reaching the store, any read on the live unlocked host, or a compromise of the serving host (#8624: passphrase reachable via host credential); deleting/reaping generations or workspaces on ext4 does not overwrite freed blocks on the encrypted volume; Historical D38 residual on soleur-web-platform root disk (server 123931471, pre-2026-12-07 writes); container /tmp is --tmpfs /tmp (RAM-backed; host swap posture unmeasured); web_host.container_writable_layer and shared-anchor siblings hcloud_volume.workspaces and hcloud_volume.git_data_luks stay unverified until live-measured"
    disclosed_as: "docs/legal/privacy-policy.md:Encrypted workspace storage"
    live_verification: available
in_transit: []
```

## Research Insights

### Premise Validation (Phase 0.6)

- **Issue `#14020`:** Verified `OPEN` (`priority/p2-medium`, `domain/engineering`, `type/security`) via `gh issue view 14020`.
- **Blocker `#13772`:** Verified `CLOSED` by merged PR `#14016` (`2026-12-11T23:57:13Z`, merge commit `1c9073ccb94efd77499c71df93a9c56e98bcb83a`, verified ancestor of `origin/main`).
- **Parent Epic `#13780`:** Verified `OPEN`.
- **Collision pre-check (`collision-precheck.sh 14020`):** Reported `prs=14479` and `foreign=1010232`. PR `#14479` is this branch's own draft PR (`headRefName: feat-one-shot-14020-workspaces-luks-pqc`, `isDraft: true`); no foreign duplicate PR exists. PID `1010232` is an unrelated worktree's `prepush-lane` process.
- **Live post-merge verification runs (resolved live via `gh run view`):**
  - Run `48904602323` (`workflow_dispatch`, `2026-12-12T00:17:15Z`, `headSha: 1c9073ccb94efd77499c71df93a9c56e98bcb83a`, `conclusion: success`): `verify` logged `2026-12-12T00:17:42.3167466Z [luks-monitor] OK: /mnt/data is LUKS-backed (device_type=crypto_LUKS mount_source=/dev/mapper/workspaces escrow=ok header=readable cipher=aes-xts-plain64 keysize=512 boot_id=8c86d413-5e03-46de-9c73-dabec64c096e)` and `outcome_class=pass outcome_reason=verified`.
  - Run `50613085740` (`schedule`, `2026-12-20T10:24:41Z`, `headSha: 183f1f0736f2a0b190b16ce55812ca8174f90286`, verified ancestor of `origin/main`, `conclusion: success`): `verify` logged `2026-12-20T10:25:19.5153158Z [luks-monitor] OK: /mnt/data is LUKS-backed (device_type=crypto_LUKS mount_source=/dev/mapper/workspaces escrow=ok header=readable cipher=aes-xts-plain64 keysize=512 boot_id=8c86d413-5e03-46de-9c73-dabec64c096e)` and `outcome_class=pass outcome_reason=verified`. `git diff 183f1f0736f2a0b190b16ce55812ca8174f90286..origin/main` across `luks-monitor.sh`, `workspaces-cutover.sh`, `workspaces-luks.tf`, `soleur-host-bootstrap.sh`, and `.github/workflows/workspaces-luks-verify.yml` is empty (ADR-343 C2 zero-decay verified).
- **ADR & Validator Check:** `ADR-343` (`status: accepted`, 2026-12-08) defines LUKS2 `aes-xts-plain64 --key-size 512` as 256-bit effective symmetric (`symmetric_key_bits: 256`, `pqc_status: "symmetric-256-grover-safe"`) and mandates C1 weakest-row parity (`web_host.container_writable_layer` remains `pqc_status: "unverified"` until `web-2`'s `hcloud_volume.workspaces` is also live-measured). `scripts/lib/encryption_posture/schema.py` and `sweep.py` (`check_at_rest`) require `symmetric_key_bits >= 256` when `pqc_status == "symmetric-256-grover-safe"`, forbid `symmetric_key_bits` on `unverified` rows, and keep `check_bind_mounted_luks_row` (`scripts/lib/encryption_posture/luks.py`) independent of `pqc_status`.
- **Legal Anchor & Shared-Anchor Guard 1 Proof:** `docs/legal/privacy-policy.md:775` and `plugins/soleur/docs/pages/legal/privacy-policy.md:776` are byte-identical (4,609 chars) with 0 matches against `PQC_OVERCLAIM_RE`, `PQC_ASYM_OVERCLAIM_RE`, and `_GROVER_TRANSPORT_BLEED_RE`. Three ledger rows resolve to that span (`hcloud_volume.workspaces_luks`, `hcloud_volume.workspaces`, `hcloud_volume.git_data_luks`); because `sweep.py` evaluates `check_at_rest` per row into a shared `fails` list, `MB-P1` enforcement on that paragraph remains governed by the strictest (`unverified`) sibling rows — zero weakening.
- **Verify-the-Negative (§4.45):** All 7 negative security/scope claims (zero legal edits, `disclosed_as` unchanged, `symmetric_key_bits` omitted on unverified rows, zero PQC wording in legal corpus, `check_bind_mounted_luks_row` independent of `pqc_status`, zero runtime/secret/UI changes, zero overlap/duplicate PR) confirmed with `file:line` citations.
- **Downstream Consumers & Baseline Snapshot:** Audited all 47 non-KB files referencing `encryption-posture-ledger` (43 `.json`, 4 `.schema.json`). Only `scripts/lint-encryption-posture.py` (and `scripts/lib/encryption_posture/*`, called by CI `encryption-posture`, `preflight` Check 12, and `scripts/lint-encryption-posture.test.sh` `WC-30`/`PQC-PARITY`) reads `stores[].at_rest.{symmetric_key_bits, pqc_status}`. Zero tests assert store `pqc_status` counts or `workspaces_luks == "unverified"`. Point-in-time baseline (`python3 scripts/lint-encryption-posture.py --report` on 2026-12-21): `stores.pqc_status (28): plaintext-exception=3, symmetric-256-grover-safe=15, unverified=10` -> `PASS`.

### Property List (Phase 0.6b)

1. `hcloud_volume.workspaces_luks` in `scripts/encryption-posture-ledger.json` records verified live `workspaces-luks-verify.yml` runs `48904602323` and `50613085740` (`cipher=aes-xts-plain64 keysize=512`, `outcome_class=pass outcome_reason=verified`) in `at_rest.evidence` and sets `symmetric_key_bits: 256` and `pqc_status: "symmetric-256-grover-safe"`.
2. `web_host.container_writable_layer` and `hcloud_volume.workspaces` remain `pqc_status: "unverified"` with `symmetric_key_bits` omitted (ADR-343 C1 weakest-row parity).
3. `disclosed_as` stays unchanged on all rows and zero files under `docs/legal/**` or `plugins/soleur/docs/pages/legal/**` are modified.
4. `scripts/lint-encryption-posture.py --repo-sweep` and all affected ledger test suites pass with zero regressions.

### Cut List (Phase 0.6b)

None — no new script, workflow, or guard is proposed; the change updates one row in an existing schema-validated JSON ledger.

### Relevant Institutional Learnings

- `knowledge-base/project/learnings/2026-12-08-pqc-anti-overclaim-guards-pre-shlex-fd-stripping-and-adjacent-wrap.md`: Run `--repo-sweep` against the live repository immediately after editing the ledger, and verify `git fetch origin main` before shipping so ledger state matches `origin/main`.
- `knowledge-base/project/plans/archive/20261211-233005-2026-12-11-feat-pqc-keyward-luks-byok-plan.md`: Origin of CTO ruling `T3`, CLO ruling `T3-legal`, and the exact unblock criterion fulfilled by runs `48904602323` and `50613085740`.

## Open Code-Review Overlap

None — queried open `code-review` issues (`gh issue list --label code-review --state open --limit 200`) for `scripts/encryption-posture-ledger.json`; 0 matches.

## Domain Review

- **Engineering (CTO):** Governed by already-settled CTO ruling `T3` (`#13772` / PR `#14016`, `knowledge-base/project/specs/archive/20261211-233005-feat-one-shot-13772-pqc-keyward-luks-byok/decision-challenges.md`) and `ADR-343` (accepted): promoting `hcloud_volume.workspaces_luks` once live `workspaces-luks-verify.yml` observes `cipher=aes-xts-plain64 keysize=512` on `web-1` is the mechanical discharge of `T3`.
- **Legal (CLO):** Governed by already-settled CLO ruling `T3-legal` (`#13772`) and `ADR-343` C1: `web_host.container_writable_layer` stays `unverified` (weakest-row parity with `web-2`'s `hcloud_volume.workspaces`), `disclosed_as` stays unchanged, and zero files under `docs/legal/**` or `plugins/soleur/docs/pages/legal/**` are touched.
- **Product / UX Gate:** `NONE` — zero UI-surface files in `## Files to Edit` or `## Files to Create`.
- **Marketing / Operations / Sales / Finance / Support:** Not implicated — internal security-posture ledger promotion with no vendor, spend, pricing, support workflow, or public messaging change.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "[issue #14020] Record the live `workspaces-luks-verify.yml` run ID and observed `cipher=aes-xts-plain64 keysize=512` on `hcloud_volume.workspaces_luks` in `scripts/encryption-posture-ledger.json`, setting `symmetric_key_bits: 256` and `pqc_status: \"symmetric-256-grover-safe\"`." | Files to Edit #1 (`scripts/encryption-posture-ledger.json`) / Proposed Change / AC1 | mapped |
| 2 | "[brief] using verified live workspaces-luks-verify.yml runs 48904602323 (2026-12-12) and 50613085740 (2026-12-20, outcome_class=pass outcome_reason=verified, [luks-monitor] OK: /mnt/data is LUKS-backed (device_type=crypto_LUKS mount_source=/dev/mapper/workspaces escrow=ok header=readable cipher=aes-xts-plain64 keysize=512 boot_id=8c86d413-5e03-46de-9c73-dabec64c096e))" | Files to Edit #1 (`at_rest.evidence` update) / Proposed Change / AC1 | mapped |
| 3 | "[issue #14020] Keep `web_host.container_writable_layer` at `pqc_status: \"unverified\"` until `web-2`'s `hcloud_volume.workspaces` is also live-measured with `cipher=aes-xts-plain64 keysize=512` (weakest-row parity, `ADR-343` C1)." | Proposed Change / AC2 | mapped |
| 4 | "[issue #14020] Keep `disclosed_as` unchanged and make zero edits to `docs/legal/**`." | Proposed Change / AC3 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Files to Edit #1: `scripts/encryption-posture-ledger.json` (`hcloud_volume.workspaces_luks` promotion) | asks 1–4 ("Record the live `workspaces-luks-verify.yml` run ID and observed `cipher=aes-xts-plain64 keysize=512` on `hcloud_volume.workspaces_luks` in `scripts/encryption-posture-ledger.json`, setting `symmetric_key_bits: 256` and `pqc_status: \"symmetric-256-grover-safe\"`." / "Keep `web_host.container_writable_layer` at `pqc_status: \"unverified\"`" / "Keep `disclosed_as` unchanged and make zero edits to `docs/legal/**`.") | asked |

### Split Assessment

- Subsystems touched: 1 — `scripts`
- Planned files: 1 | Estimated changed lines: 6
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **AC1 (`hcloud_volume.workspaces_luks` promoted with live run evidence):** In `scripts/encryption-posture-ledger.json`, the `stores[]` entry where `store == "hcloud_volume.workspaces_luks"` has `at_rest.symmetric_key_bits == 256`, `at_rest.pqc_status == "symmetric-256-grover-safe"`, and `at_rest.evidence` records both verified live `workspaces-luks-verify.yml` runs (`48904602323` and `50613085740`), `outcome_class=pass outcome_reason=verified`, `cipher=aes-xts-plain64 keysize=512`, and `boot_id=8c86d413-5e03-46de-9c73-dabec64c096e`, removes the stale `pqc_status stays unverified` note, and preserves the existing `#13365` bind-mount live-verification trail and content anchors (`workspaces-cutover.sh`, `workspaces-luks.tf`, `soleur-host-bootstrap.sh`).
- [ ] **AC2 (Weakest-row parity and non-target row invariance):** In `scripts/encryption-posture-ledger.json`, both `web_host.container_writable_layer` and `hcloud_volume.workspaces` retain `at_rest.pqc_status == "unverified"` with `symmetric_key_bits` absent, and zero other store, connection, primitive, provider, or endpoint rows are modified relative to `origin/main`.
- [ ] **AC3 (`disclosed_as` unchanged and zero legal-doc edits):** `hcloud_volume.workspaces_luks.at_rest.disclosed_as` remains `"docs/legal/privacy-policy.md:Encrypted workspace storage"`, and the diff against merge-base (`git merge-base origin/main HEAD`) under `docs/legal/` and `plugins/soleur/docs/pages/legal/` is empty (0 changed files).
- [ ] **AC4 (Layer A validation, delta parity, and affected suites pass):** `python3 scripts/lint-encryption-posture.py --report` exits 0 with `0 unledgered, 0 failing checks -> PASS`; relative to `origin/main`, `stores[].at_rest.pqc_status` tallies shift by exactly `+1` `symmetric-256-grover-safe` and `-1` `unverified` (`0` total-stores delta), attributable solely to `hcloud_volume.workspaces_luks`; directly affected suites (`scripts/lint-encryption-posture.test.sh`, `plugins/soleur/test/pqc-provider-probe.test.sh`, `scripts/lint-betterstack-emitter-read.sh`, `scripts/lint-betterstack-emitter-read.test.sh`, `apps/web-platform/infra/web-hosts-generic.test.sh`) and the affected-test exit gate (`gate-or-skip.sh`) pass locally, plus CI's required `test` check on the pushed head.

## Test Scenarios

- **TS1 (`unit` — ledger field contract via `jq`):** Given the edited `scripts/encryption-posture-ledger.json`, when running:

  ```bash
  jq -e '[.stores[] | select(.store=="hcloud_volume.workspaces_luks") | .at_rest | .symmetric_key_bits == 256 and .pqc_status == "symmetric-256-grover-safe" and .disclosed_as == "docs/legal/privacy-policy.md:Encrypted workspace storage" and (.evidence | contains("48904602323") and contains("50613085740") and contains("outcome_class=pass outcome_reason=verified") and contains("cipher=aes-xts-plain64 keysize=512") and contains("boot_id=8c86d413-5e03-46de-9c73-dabec64c096e") and contains("#13365") and contains("workspaces-cutover.sh") and contains("workspaces-luks.tf") and contains("soleur-host-bootstrap.sh") and (contains("pqc_status stays unverified") | not))] | length == 1 and all' scripts/encryption-posture-ledger.json
  ```

  then the command exits 0.

- **TS2 (`unit` — weakest-row parity & non-target row invariance via `jq` + `diff`):** Given the edited `scripts/encryption-posture-ledger.json`, when running:

  ```bash
  jq -e '[.stores[] | select(.store=="web_host.container_writable_layer" or .store=="hcloud_volume.workspaces") | .at_rest | .pqc_status == "unverified" and (has("symmetric_key_bits") | not)] | length == 2 and all' scripts/encryption-posture-ledger.json && \
  diff -u <(git show "$(git merge-base origin/main HEAD)":scripts/encryption-posture-ledger.json | jq 'del(.stores[] | select(.store=="hcloud_volume.workspaces_luks"))') <(jq 'del(.stores[] | select(.store=="hcloud_volume.workspaces_luks"))' scripts/encryption-posture-ledger.json)
  ```

  then both commands exit 0 with an empty diff.

- **TS3 (`integration` — Layer A sweep and merge-base PQC tally delta):** Given the edited `scripts/encryption-posture-ledger.json`, when running `python3 scripts/lint-encryption-posture.py --report` and comparing `stores[].at_rest.pqc_status` counts against `$(git merge-base origin/main HEAD):scripts/encryption-posture-ledger.json` via `jq`:

  ```bash
  python3 scripts/lint-encryption-posture.py --report | grep -q '0 unledgered, 0 failing checks -> PASS$' && \
  jq -ne --slurpfile base <(git show "$(git merge-base origin/main HEAD)":scripts/encryption-posture-ledger.json) --slurpfile cur scripts/encryption-posture-ledger.json '
    def c(s): reduce .stores[] as $r (0; if $r.at_rest.pqc_status == s then . + 1 else . end);
    ($cur[0].stores | length) == ($base[0].stores | length) and
    (($cur[0] | c("symmetric-256-grover-safe")) - ($base[0] | c("symmetric-256-grover-safe"))) == 1 and
    (($cur[0] | c("unverified")) - ($base[0] | c("unverified"))) == -1
  '
  ```

  then both commands exit 0.

- **TS4 (`integration` — directly affected suites & ratchet check):** Given the edited `scripts/encryption-posture-ledger.json`, when running:

  ```bash
  bash scripts/lint-encryption-posture.test.sh && \
  bash plugins/soleur/test/pqc-provider-probe.test.sh && \
  bash scripts/lint-betterstack-emitter-read.sh && \
  bash scripts/lint-betterstack-emitter-read.test.sh && \
  bash apps/web-platform/infra/web-hosts-generic.test.sh
  ```

  then all five suites exit 0 (zero regressions and zero `"web-1"` / `10.0.1.10` ratchet movement).

- **TS5 (`unit` — diff boundary check, pre- and post-commit safe):** Given the branch worktree and commits against `BASE="$(git merge-base origin/main HEAD)"`, when running:

  ```bash
  BASE="$(git merge-base origin/main HEAD)" && \
  test -z "$(git diff --name-only "$BASE" -- docs/legal/ plugins/soleur/docs/pages/legal/)" && \
  test "$(git diff --name-only "$BASE" -- ':!knowledge-base/')" = "scripts/encryption-posture-ledger.json"
  ```

  then the command exits 0 (empty legal diff and `scripts/encryption-posture-ledger.json` is the sole non-KB changed file).

## References

- Issue: `#14020`
- Parent epic: `#13780`
- Predecessor issue / PR: `#13772` / PR `#14016` (`1c9073ccb94efd77499c71df93a9c56e98bcb83a`)
- Governing ADR: `knowledge-base/engineering/architecture/decisions/ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract.md`
- Settled rulings record: `knowledge-base/project/specs/archive/20261211-233005-feat-one-shot-13772-pqc-keyward-luks-byok/decision-challenges.md` (`T3`, `T3-legal`)
- Live verification runs: `workspaces-luks-verify.yml` runs `48904602323` (`2026-12-12`) and `50613085740` (`2026-12-20`)
