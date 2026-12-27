# Tasks: Promote `:8443`/`:8445` Ledger Rows to `hybrid-mlkem` & Retire `#13769` Probe (`#13840`)

**Branch:** `feat-one-shot-13840-node24-mlkem-ledger-flip`
**Plan:** [2026-12-21-feat-promote-web-platform-pqc-ledger-retire-13769-probe-plan.md](../../../plans/2026-12-21-feat-promote-web-platform-pqc-ledger-retire-13769-probe-plan.md)
**Lane:** `cross-domain` *(Spec lacks valid `lane:` — defaulted to `cross-domain` per TR2 fail-closed)*
**Decisions:** [decision-challenges.md](./decision-challenges.md)

---

## Phase 1: Encryption Posture Ledger Promotion

- [x] **1.1** Update the `:8443` (`web hosts <-> web hosts session-router proxy (:8443, private network)`) and `:8445` (`web hosts -> exec web host inngest-exec-receiver (:8445, private network)`) connection rows in `scripts/encryption-posture-ledger.json`:
  - [x] **1.1.1** Set `in_transit.pqc_kex` to `"hybrid-mlkem"` and delete the entire `in_transit.pqc_exception` object on both rows.
  - [x] **1.1.2** Keep `enforced_at`, `cert_verification: "on"`, `disclosed_as: "not-publicly-claimed"`, and `min_tls_version: "1.3"` unchanged; make ZERO edits to `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, or `knowledge-base/legal/**`.
  - [x] **1.1.3** Update `in_transit.tls`, `in_transit.does_not_defend` (removing the stale pre-verification HNDL clause and stating the CTO T4 + CLO post-promotion residuals), and `in_transit.pqc_evidence` (citing the 2026-12-21 live Better Stack `ci-deploy` telemetry across `soleur-web-platform` and `soleur-web-2` with ZERO literal `10.0.1.10`, ZERO quoted `"web-1"`, and ZERO dangling references to `scripts/followthroughs/web-platform-node24-pqc-13769.sh`).

## Phase 2: Retire `#13769` Follow-Through Probe, Registrations & Case 11 Consumer

- [x] **2.1** Delete both retired probe files via `git rm` (never plain `rm`, so git-index guards reflect deletion immediately):
  - `git rm scripts/followthroughs/web-platform-node24-pqc-13769.sh scripts/followthroughs/web-platform-node24-pqc-13769.test.sh`
- [x] **2.2** Remove the 2-line `# #13769 / ADR-343:` comment + `run_suite "scripts/followthroughs/web-platform-node24-pqc-13769" ...` registration from `scripts/test-all.sh`.
- [x] **2.3** Remove the 11-line `AFFECTED_SCRIPTS_FOLLOWTHROUGHS_WEB_PLATFORM_NODE24_PQC_13769_PATHS=( ... )` array from `scripts/lib/test-affected-paths.sh`.
- [x] **2.4** Hand-delete the single `scripts/followthroughs/web-platform-node24-pqc-13769` row from `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` (CTO ruling T3; fall back to diff-audited `python3 scripts/regenerate-shard-manifest.py --incremental --write` only if shard parity tests fail or after an `origin/main` TSV merge conflict).
- [x] **2.5** Update `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` (CTO ruling T2): remove the C11 header bullet, `FT_SCRIPT` assignment, and Case 11 block, and lower `MIN_CASES=11` to `MIN_CASES=10` directly above `if [[ "$CASES" -lt "$MIN_CASES" ]]`.
- [x] **2.6** Leave `apps/web-platform/infra/ci-deploy.sh` untouched (CTO ruling T1 — prevents `sha256sum` parity drift and avoids firing live production Terraform apply via `.github/workflows/apply-deploy-pipeline-fix.yml`).

## Phase 3: Verification & Ship/Close Sequencing

- [x] **3.1** Run ledger & ratchet verification suites:
  - `python3 scripts/lint-encryption-posture.py --repo-sweep` (`0 failing checks -> PASS`)
  - `bash scripts/lint-encryption-posture.test.sh`
  - `bash apps/web-platform/infra/web-hosts-generic.test.sh` (`N_IP <= 292`, `N_KEY <= 437`)
- [x] **3.2** Run probe-retirement, guard, vacuity, pipe, shard, and orphan verification suites (after `git rm`):
  - `bash apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` (`10 passed, 0 failed (10 cases)`)
  - `bash scripts/guard-vacuity-floor.test.sh`
  - `bash .claude/hooks/grep-q-pipe-guard.test.sh`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash scripts/followthrough-exec-bit.test.sh`
  - `bash scripts/lint-followthrough-varq-ban.sh` and `bash scripts/lint-followthrough-varq-ban.test.sh`
  - `bash plugins/soleur/test/scripts-shard-manifest.test.sh`
  - `bash plugins/soleur/test/scripts-shard-totality.test.sh`
  - `bash scripts/test-all-corpus-weight-budget.test.sh`
  - `bash scripts/test-affected-kb-consumers.test.sh`
  - `bash scripts/test-all.sh --enumerate scripts | { grep -c web-platform-node24-pqc-13769 || true; }` prints `0`
- [x] **3.3** Run negative-scope checks:
  - `git grep -n 'web-platform-node24-pqc-13769' -- ':!knowledge-base/**' ':!apps/web-platform/infra/ci-deploy.sh'` returns empty
  - `git diff origin/main -- docs/legal/ plugins/soleur/docs/pages/legal/ knowledge-base/legal/ apps/web-platform/infra/ci-deploy.sh` returns empty
  - Verify `10.0.1.10` and `"web-1"` do not appear in `git diff -- scripts/encryption-posture-ledger.json`
- [ ] **3.4** Verify affected gate and CI's required `test` + `infra-validation` checks on the pushed head (note: removing a `run_suite` line triggers `G1-removal` `runner-changed` degrade on branch-scope `--affected`; `--affected-scope=staged` stays bounded, and CI runs the full required checks on push).
- [ ] **3.5** At ship/close time, **before** merging PR `#14484`: run `gh issue edit 13840 --remove-label follow-through` (verify via `gh issue view 13840 --json labels`), put `Closes #13840` in the PR body (not title), and after merge confirm `#13840` closed (`COMPLETED`) without `follow-through` and `.github/workflows/apply-deploy-pipeline-fix.yml` did not trigger.
