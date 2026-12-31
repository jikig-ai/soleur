# Tasks: PQC Encryption-Posture Ledger Ratchet and 2026-12-31 Cloudflare TLS Re-evaluation

Plan: `knowledge-base/project/plans/2026-12-31-chore-pqc-ledger-ratchet-and-cf-tls-reeval-plan.md`

## Phase 1: Setup & Baseline Verification

- [x] 1.1 Verify worktree CWD (`/data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14848-14964-pqc-ledger-ratchet`), branch `feat-one-shot-14848-14964-pqc-ledger-ratchet`, and baseline `python3 scripts/lint-encryption-posture.py --repo-sweep --today 2026-12-31` passes.
- [x] 1.2 Confirm 1-space JSON indentation in `scripts/encryption-posture-ledger.json` before editing.

## Phase 2: Core Ledger Updates (`scripts/encryption-posture-ledger.json` only)

- [x] 2.1 Ratchet `providers[2]` (`Stripe`) in `scripts/encryption-posture-ledger.json`:
  - [x] 2.1.1 Set `tls_endpoints[0].expected_kex_group` (`api.stripe.com:443`) and top-level `expected_kex_group` to `"X25519MLKEM768"`.
  - [x] 2.1.2 Update `notes` to record `2026-12-31` live `X25519MLKEM768` measurement (`#14848`), removing stale `"currently negotiates classical X25519"` wording, and keep `retrieved_on: "2026-12-09"` and `verify_by: "2027-06-07"` unchanged (CTO Ruling T3).
- [x] 2.2 Ratchet `providers[23]` (`Canonical`) in `scripts/encryption-posture-ledger.json`:
  - [x] 2.2.1 Set `tls_endpoints[0].expected_kex_group` (`archive.ubuntu.com:443`), `tls_endpoints[1].expected_kex_group` (`security.ubuntu.com:443`), and top-level `expected_kex_group` to `"X25519MLKEM768"`.
  - [x] 2.2.2 Update `notes` with `2026-12-31` measurement (`#14848`) and note that `connections[18]` stays `vendor-blocked` pending live bastion `apt`/GnuTLS client KEX measurement (CTO Ruling T2); keep `retrieved_on: "2026-12-09"` and `verify_by: "2027-06-07"` unchanged (CTO Ruling T3).
  - [x] 2.2.3 Confirm `connections[18]` (`bastion -> Ubuntu apt mirrors`) remains `pqc_kex: "vendor-blocked"` and `min_tls_version: "1.2"`.
- [x] 2.3 Record `2026-12-31` `#14964` re-evaluation on `connections[6]` (`dedicated inngest host -> web-platform app sdk_url poll`) and `connections[7]` (`Cloudflare edge -> web hosts origin for app.soleur.ai`):
  - [x] 2.3.1 Roll `in_transit.pqc_exception.expires_on` from `"2027-03-06"` to `"2027-03-31"` on both rows, preserving `tracking_issue: "#14964"`.
  - [x] 2.3.2 Append the `2026-12-31` read-only Cloudflare GraphQL analytics (`487,889` TLSv1.3 / `99.93%` vs `348` TLSv1.2 / `0.07%`, trailing 24h TLSv1.2 HTTP 200 on `app.soleur.ai` (60), `soleur.ai` (26), `deploy.soleur.ai` (1)), `ssl-mode = strict`, Inngest v1.53.0 hop-1 status, and `#14081` hold evidence to `in_transit.pqc_evidence` on both rows (without adding private IP literals or altering `does_not_defend` / `disclosed_as`).
- [x] 2.4 Refresh `providers[3]` (`Cloudflare`) in `scripts/encryption-posture-ledger.json`:
  - [x] 2.4.1 Set `retrieved_on` to `"2026-12-31"` and `verify_by` to `"2027-06-29"`.
  - [x] 2.4.2 Append the `2026-12-31` `#14964` re-evaluation summary to `notes`, explicitly stating this refresh covers the `#14964` TLS/PQC review and does not discharge open `soleur:legal:clo` Cloudflare DPA checks (`Soleur Keyward`, `PA-42`) (CTO Rulings T1/T3).

## Phase 3: Verification & Scope Guard

- [x] 3.1 Run `python3 scripts/lint-encryption-posture.py --repo-sweep --today 2026-12-31` and `python3 scripts/lint-encryption-posture.py --repo-sweep` and verify `0 failing checks -> PASS`.
- [x] 3.2 Run affected security and guard suites:
  - [x] 3.2.1 `bash scripts/lint-encryption-posture.test.sh` (PASS=470/470)
  - [x] 3.2.2 `bash scripts/pqc-public-claim-guard.test.sh` (pass=72/72)
  - [x] 3.2.3 `bash plugins/soleur/test/pqc-provider-probe.test.sh` (PASS=46/46)
  - [x] 3.2.4 `bash apps/web-platform/infra/inngest-replace-preflight.test.sh` (264/264)
  - [x] 3.2.5 `(cd apps/web-platform && npx vitest run test/seo-config-rules.test.ts)` (115/115)
- [x] 3.3 Run live probe `bash scripts/probe-pqc-compliance.sh --ledger scripts/encryption-posture-ledger.json` and confirm `api.stripe.com`, `archive.ubuntu.com`, and `security.ubuntu.com` pass cleanly with zero upgrades/regressions (`verdict: clean targets=40 regressions=0 errors=0 upgrades=0`).
- [x] 3.4 Verify strict scope guard: `git diff --name-only origin/main...HEAD` has zero files under `apps/web-platform/infra/**`, `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, or `knowledge-base/legal/public-security-claim-ledger.md`, and `git diff --stat` confirms surgical ledger-only diff.
- [ ] 3.5 Verify PR `#15083` body uses `Closes #14848`, `Ref #14964`, `Ref #13780` (never `Closes #14964`) and CI's required `test` and `guards-ruleset` checks pass on the pushed head.
