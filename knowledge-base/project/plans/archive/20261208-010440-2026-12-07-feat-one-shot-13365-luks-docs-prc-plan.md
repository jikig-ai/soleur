# Plan: Revert At-Rest System-Disk Qualification & Convert Writable-Layer Ledger Row to LUKS (#13365 Docs PR-C)

- **Issue:** `#13365` (`Closes #13365`)
- **Branch:** `feat-one-shot-13365-luks-docs-prc`
- **Date:** 2026-12-07
- **Prerequisites (all verified live):**
  - PR-3a (`#13677`, `52b4e703555e9a7dcb7b302e79c91c9f1c0f6e61`, merged `2026-12-07T15:41:55Z`, `apply-deploy-pipeline-fix.yml` run `47857249596`, `workspaces-luks-verify` run `47864713602`).
  - PR-3b (`#13701`, `8971711fe31f4ea5063b603b475485683f3e43f1`, merged `2026-12-07T23:05:46Z`, `Web Platform Release` run `47941271063` green on `deploy` + `live-verify` + `verify-peer-deploy`, `Apply web-platform infra` run `47940896148`, `Apply sentry infra` run `47940895945`).
  - Live Better Stack telemetry on **both** `soleur-web-platform` (container `beb22e978aff`, `23:19:02Z`–`23:19:21Z`, `8/8 WORKTREES_LUKS_CHECK: ok`, `WORKTREES_LUKS_CANARY: ok http=200`, `WORKTREES_REAP reaped_count=2 freed_bytes=838877184`, `worktrees_luks_probe enforced=1` all 6 booleans `true`) and `soleur-web-2` (container `17ff763fd062`, `23:20:38Z`–`23:20:52Z`, `8/8 WORKTREES_LUKS_CHECK: ok`, `WORKTREES_LUKS_CANARY: ok http=503`, `WORKTREES_REAP reaped_count=2 freed_bytes=49152`, `worktrees_luks_probe enforced=1` all 4 LUKS booleans `true`, `workspaces_populated=false`), with `0` new `workspaces-luks-drift` Sentry events post-deploy.

## Binding Rulings

- **CLO (`R-L3-AT-REST-REVERT`, `R-L3-CHECKPOINT-ART412`, `R-L3-L7-SCOPE`, `R-L3-REGISTERS-AND-AUDIT`, `R-L3-MERGE-GATE`):**
  - Revert the present-tense unencrypted system-disk qualifications across DPD §4.2/§6.4/§10.3(b)/§2.3(ak), Privacy Policy §5.7/§11/§4.7/§7, and GDPR Policy §2.2/§3.7/§8.4 (canonical + Eleventy mirrors) while preserving the `#8624` host-held-passphrase qualification verbatim, all three historical unencrypted windows (`November 5, 2026`–`December 7, 2026`, `March 18, 2026`–`December 7, 2026`, `December 4, 2026`–`December 7, 2026`), D38 historical system-disk non-overwrite residue, and present-tense encrypted-volume non-overwrite wording.
  - Record Read 1 (Hetzner Cloud API `snapshot_count=0`, `backup_count=0`, `backup_window=null`, `0` retained snapshot/backup actions, with honest evidentiary boundary) and Read 2 (`inflight-checkpoint.ts` local-only `refs/checkpoints/*` ruled NOT an Art. 4(12) breach, no Art. 33/34 duty, resolving §5 item 5's second INCONCLUSIVE limb).
  - Verify CLO L7 scope (`os.tmpdir()` is RAM-backed `--tmpfs /tmp:rw,nosuid,nodev,size=256m`; L7 covers `<raw WORKTREE_ROOT>/.dsar-export-*`, now on `/dev/mapper/workspaces`).
  - Keep `TC_VERSION` (`2.6.1`), `TC_DOCUMENT_SHA`, `docs/legal/terms-and-conditions.md`, and `knowledge-base/legal/audits/2026-12-counsel-review-13311.md` untouched; keep `2026-12-counsel-review-13173.md` strictly append-only (`0` deletions).
- **CTO (`R-PR3C-LEDGER-LUKS`):**
  - Keep `web_host.container_writable_layer` (never delete), convert it from `plaintext-exception` to `mechanism: "luks"`, `kind: "guest-luks-volume"`, add fail-closed `bind_mounted_onto` (mutually exclusive with `device_binding`, barred on IaC `store_classes` / `tf_inventory` via `MB-B1`..`MB-B5`), add `"web_host.container_writable_layer"` to `non_iac_stores`, remove its `exception` block, set `live_verification: "available"`, and ratchet `live_coverage_floor` from `3` to `4`.

## Files Changed

1. `scripts/encryption-posture-ledger.schema.json`, `scripts/lint-encryption-posture.py`, `scripts/lib/test-affected-paths.sh`, `scripts/lint-encryption-posture.test.sh` — CTO `R-PR3C-LEDGER-LUKS` schema, fail-closed `bind_mounted_onto` linter checks (`MB-B1`..`MB-B5`), affected-paths entry for `apps/web-platform/server/readiness.ts`, and 236-case fixture + mutation test suite.
2. `scripts/encryption-posture-ledger.json` — Convert `web_host.container_writable_layer` to `mechanism: "luks"` with `bind_mounted_onto`, add to `non_iac_stores`, ratchet `live_coverage_floor` `3 -> 4`, pin post-revert DPD §4.2 `disclosed_as`, record verified live PR-3a/PR-3b Better Stack & Sentry evidence and `#8624`/D38/`--tmpfs /tmp`/`readiness.ts` honesty notes; cross-reference `#13365` on `hcloud_volume.workspaces_luks` and `hcloud_volume.workspaces`.
3. `docs/legal/{data-protection-disclosure,privacy-policy,gdpr-policy}.md` and Eleventy mirrors `plugins/soleur/docs/pages/legal/{data-protection-disclosure,privacy-policy,gdpr-policy}.md` — Verbatim CLO `R-L3-AT-REST-REVERT` updates in lockstep.
4. `apps/web-platform/lib/legal/legal-doc-shas.ts` — Re-pin `LEGAL_DOC_SHAS` for the 3 updated canonical legal documents (`TC_VERSION` and `TC_DOCUMENT_SHA` untouched).
5. `knowledge-base/legal/article-30-register.md` — Append-only in-cell `Superseded`/`Updated` markers on PA-1 `(g)`, PA-2 `(g)` (plus `#13311` amendment blockquote), and PA-36 `(g)`.
6. `knowledge-base/legal/compliance-posture.md` — Top HTML comment, `#13365` row moved to `CLOSED` (conditioned on merge; standing D38 end-event noted), `#13352` row `#13365`-limb `Superseded` marker (`#13352` stays `OPEN`).
7. `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` — Strictly append-only (`0` deletions) `addendum_2026_12_07_pr_c` frontmatter key and `Addendum — 2026-12-07 (docs PR-C — Finding A / #13365 discharge)`.

## Observability

```yaml
liveness_signal:
  what: "CI encryption-posture ledger sweep (`python3 scripts/lint-encryption-posture.py --repo-sweep`) plus live Better Stack Vector Source 3 `worktrees_luks_probe enforced=1` and Source 4 `WORKTREES_LUKS_CHECK: ok` / `WORKTREES_LUKS_CANARY: ok` markers on both `soleur-web-platform` and `soleur-web-2`"
  cadence: "every PR and push via CI test-scripts leg (`lint-encryption-posture.py` + legal CI gates); continuous `/internal/readyz`, per-boot `worktrees_luks_probe`, per-deploy `findmnt`/canary gates, and daily `workspaces-luks-verify.yml`"
  alert_target: "CI required check failure on any ledger/mount/anchor/SHA/mirror drift; runtime `resource sentry_alert.workspaces_luks_drift` in `apps/web-platform/infra/sentry/issue-alerts.tf` (feature=workspaces-luks AND op=workspaces-luks-drift, email to issue_owners / ActiveMembers, frequency_minutes = 25)"
  configured_in: "scripts/lint-encryption-posture.py, scripts/encryption-posture-ledger.json, apps/web-platform/scripts/check-tc-document-sha.sh, apps/web-platform/server/readiness.ts, apps/web-platform/infra/sentry/issue-alerts.tf"
error_reporting:
  destination: "GitHub Actions CI check annotations (`::error::`) for static ledger, SHA, mirror-drift, register, and corpus-truth gates; Sentry (`feature: workspaces-luks`, `op: workspaces-luks-drift`) and Better Stack Logs for runtime mount/readiness drift"
  fail_loud: "nonzero exit on any broken `bind_mounted_onto` mount/mapper/enforcement anchor, stale `LEGAL_DOC_SHAS`, canonical-vs-mirror drift, register placeholder, or `live_coverage_floor < 4`; runtime HTTP 503 + Sentry drift alert on any LUKS check failure"
  alert_route: "GitHub Actions branch protection required check + `sentry_alert.workspaces_luks_drift` in `apps/web-platform/infra/sentry/issue-alerts.tf`"
failure_modes:
  - mode: "Bind-mount or readiness enforcement regression (e.g. removed `-v ...:/var/lib/soleur/worktrees`, removed `/dev/mapper/workspaces`, or commented-out `readiness.ts` anchor)"
    detection: "`scripts/lint-encryption-posture.py --repo-sweep` fails closed (`MB-B3`, `MB-B4`, `MB-B5`); at runtime `ci-deploy.sh` refuses deploy and `readiness.ts` returns HTTP 503 + Sentry `workspaces-luks-drift`"
    alert_route: "CI required check failure + `sentry_alert.workspaces_luks_drift` in `apps/web-platform/infra/sentry/issue-alerts.tf`"
  - mode: "Canonical legal doc edited without mirror lockstep, `LEGAL_DOC_SHAS` re-pin, or valid `disclosed_as` anchor"
    detection: "`apps/web-platform/scripts/check-tc-document-sha.sh`, `scripts/lint-legal-mirror-drift-baseline.sh`, and `scripts/lint-encryption-posture.py` (`check_disclosed_as_resolves`) exit nonzero"
    alert_route: "GitHub Actions CI required check failure"
  - mode: "Accidental deletion of `web_host.container_writable_layer` ledger row or downgrade below `live_coverage_floor: 4`"
    detection: "`scripts/lint-encryption-posture.py` fails closed on `non_iac_stores` positive-work floor and `live_coverage_floor` check"
    alert_route: "GitHub Actions CI required check failure"
logs:
  where: "GitHub Actions job logs for static gates; Better Stack Vector Source 3 (`app_container`, `CONTAINER_NAME=soleur-web-platform`) and Source 4 (`journald`, `SYSLOG_IDENTIFIER=ci-deploy`) for runtime probes"
  retention: "GitHub Actions 90 days; Better Stack 30 days; Sentry 90 days"
  correlation_keys: "store (`web_host.container_writable_layer`), host (`web-1` / `web-2`), reason (`worktrees_luks_not_on_luks` | `worktrees_luks_not_writable`), gen"
discoverability_test:
  command: python3 scripts/lint-encryption-posture.py --repo-sweep
  expected_output: "0 failing checks -> PASS"
```

## Verification Suite

1. `python3 scripts/lint-encryption-posture.py --repo-sweep` (`0 failing checks -> PASS`, `live_coverage_floor: 4`)
2. `bash scripts/lint-encryption-posture.test.sh` (236/236 PASS)
3. All 5 legal CI gates:
   - `bash apps/web-platform/scripts/check-tc-document-sha.sh`
   - `bash scripts/lint-legal-scope-block-placement.sh`
   - `bash scripts/lint-legal-mirror-drift-baseline.sh`
   - `bash scripts/lint-legal-registers.sh`
   - `bash scripts/probe-legal-corpus-truth.sh`
4. Legal vitest suites: `(cd apps/web-platform && ./node_modules/.bin/vitest run test/legal-doc-consistency.test.ts test/legal-doc-shas-guard.test.ts)`
5. Eleventy docs build (`plugins/soleur/docs`)
6. `npx --no-install markdownlint-cli2` on all edited `.md` files
7. Append-only audit check: `git diff --numstat knowledge-base/legal/audits/2026-12-counsel-review-13173.md` shows `0` deletions
