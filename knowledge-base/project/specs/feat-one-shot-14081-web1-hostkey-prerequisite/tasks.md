# Tasks — Vehicle #5 Non-Destructive Web-1 Host-Key Automation & Containment Prerequisite (`Ref #14081`)

Controlling plan: `knowledge-base/project/plans/2026-12-25-feat-web1-hostkey-prerequisite-plan.md`
Branch: `feat-one-shot-14081-web1-hostkey-prerequisite`
PR: `#14684` (`Ref #14081` — NEVER `Closes #14081`)

## Phase 1 — Multi-Phase Manifest Extension & Kind Isolation (TDD)

- [x] **1.1 (RED):** Extend `tests/scripts/test-command-manifest.sh` with failing tests for:
  - `HOSTKEY_PREP` and `HOSTKEY_CAPTURE` valid manifests (RFC 8785 key-order invariance, `--expected-kind hostkey_verify`)
  - Cross-kind rejection (`hostkey_verify` passed to `--expected-kind terraform_saved_plan_apply` and `--graded-plan-sha256` / `--applied-plan-sha256`)
  - `--attestation-file` cryptographic binding (JCS SHA-256 + `new_server_id`, `primary_ip.address`, `config_merge_sha`, `rendered_template_sha256`, `app_image_digest`, `new_hetzner_image_id`) and mismatch rejections
  - `--evidence-file` JCS SHA-256 binding and mismatch rejection
  - Semantic allowlist rejections: `allow_tofu: true`, wrong `pin_path`, wrong `expected_web1_provisioners`/`expected_web2_provisioners`, RFC 1918/loopback `admin_ips_vantage_ipv4`, non-empty `targets`/`secret_refs`, missing `prior_attestation_sha256` on `HOSTKEY_CAPTURE`, direct guest/vendor argv
- [x] **1.2 (GREEN):** Extend `scripts/lib/command-manifest.py` with `"hostkey_verify"`, closed `HOSTKEY_PREP` and `HOSTKEY_CAPTURE` semantic allowlists, and `--attestation-file` / `--evidence-file` flags in `grade`; bump `MIN_CASES` in `tests/scripts/test-command-manifest.sh` and verify `bash tests/scripts/test-command-manifest.sh` passes.

## Phase 2 — Host-Key Chronology, Containment & 28/10 Parity Gate (TDD)

- [x] **2.1 (RED):** Create `tests/scripts/test-web1-hostkey-gate.sh` with:
  - ADR-193 instrument self-test + non-tautological `CASES` conservation + `MIN_CASES` floor
  - Ephemeral keys generated at runtime via `ssh-keygen` (ECDSA-P256, ED25519, RSA) and RFC 5737 test IPv4s (`192.0.2.x`, `198.51.100.x`, `203.0.113.x`)
  - Live HCL census test verifying `28` web-1, `10` web-2, `0` other across `apps/web-platform/infra/*.tf` + reordered synthetic sandbox test
  - Positive & negative tests for all 7 stages: `web1_hostkey_verify_nondial_nowriter`, `web1_hostkey_verify_offhost_and_admin_ips` (including CRLF pin must-PASS, `write-known-hosts.sh` shape rejections, H1 header mismatch, CI/tunnel/private-IPv4 rejections), `web1_hostkey_verify_pin_pr_containment` (single-file path allowlist, concluded merge, continuous release exclusion during freeze), `web1_hostkey_verify_fresh_freeze_revalidation` (strictly post-merge authoritative freeze), `web1_hostkey_grade_parity` (exact 28/10 set equality, pinned auth, zero TOFU/ad-hoc SSH, all 5 web-2→web-1 anti-substitution checks), and `web1_hostkey_grade_chronology` (monotonic timestamps)
  - `cmp -s`-verified library-copy mutation controls proving every guard arm is load-bearing
- [x] **2.2 (GREEN):** Create `tests/scripts/lib/web1-hostkey-gate.sh` (sourced library, xtrace-refusing rc 78, NO `EXIT` trap, `# lint-trap-ownership: ok`, NO `local plan_json`, fingerprint-only output, delegating pin shape validation to `.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh`) and verify `bash tests/scripts/test-web1-hostkey-gate.sh` passes.

## Phase 3 — Sanctioned Manual-Only AP-024 Workflow (TDD)

- [x] **3.1 (RED):** Create `tests/scripts/test-web1-hostkey-workflow.sh` with ADR-193 self-test, non-tautological `CASES` conservation, `MIN_CASES` floor, PyYAML structural assertions (`workflow_dispatch`-only trigger, AP-024 read-only `preview` without `environment:`/`secrets.*`, independently reviewer-gated read-only `verify` under `environment: web-platform-infra-apply` with `contents: read, pull-requests: read, actions: read`, zero write/apply/dispatch/host-key-write credentials, zero Terraform, zero SSH/TOFU, `--expected-kind hostkey_verify`, `refs/heads/main`, `run_attempt == 1`, verbatim `confirm_manifest_sha256`, per-run concurrency groups, `if: always()` shred cleanup, byte-ceiling check), and `cmp -s`-verified workflow mutants.
- [x] **3.2 (GREEN):** Create `.github/workflows/web1-hostkey-capture.yml` and verify `bash tests/scripts/test-web1-hostkey-workflow.sh` passes.

## Phase 4 — Repo-Wide Registrations, Baseline Bump & Full Verification

- [x] **4.1:** Register the 4 Vehicle #5 paths in `.github/workflows/infra-validation.yml` (`pull_request.paths`).
- [x] **4.2:** Register `tests/scripts/test-web1-hostkey-gate.sh` and `tests/scripts/test-web1-hostkey-workflow.sh` in `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, and `scripts/suite-shard-legs.tsv`.
- [x] **4.3:** Bump `BASELINE_DECLARED_PROBES` from `128` to `129` in `plugins/soleur/test/preflight-discoverability-test.test.ts` with PLACEMENT/TRUTH/NO-SUBSTITUTE provenance comment for `2026-12-25-feat-web1-hostkey-prerequisite-plan.md`.
- [x] **4.4:** Run every AC8 repo-wide verification command and confirm 100% green:
  - `bash tests/scripts/test-command-manifest.sh`
  - `bash tests/scripts/test-web1-hostkey-gate.sh`
  - `bash tests/scripts/test-web1-hostkey-workflow.sh`
  - `bash tests/scripts/test-no-tofu-ssh.sh`
  - `bash tests/scripts/test-infra-privileged-tier-census.sh`
  - `bash tests/scripts/test-plan-gate-preamble.sh`
  - `bash tests/scripts/test-git-data-root-token-census.sh`
  - `bash scripts/jump-flip-preflight.test.sh`
  - `bun test plugins/soleur/test/terraform-target-parity.test.ts`
  - `bash plugins/soleur/test/r2-p4-fence.test.sh`
  - `bun test plugins/soleur/test/workflow-file-size.test.ts`
  - `python3 -I .github/scripts/check-workflow-duplicate-keys.py`
  - `python3 -I scripts/lint-actions-event-policy.py`
  - `bash scripts/lint-shell-trace-credential-refusal.test.sh`
  - `bash scripts/lint-trap-tempfile-ownership.test.sh`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash plugins/soleur/test/scripts-shard-totality.test.sh`
  - `bun test plugins/soleur/test/preflight-discoverability-test.test.ts`
  - `python3 scripts/lint-guard-contract.py`
  - `python3 scripts/lint-infra-no-human-steps.py --changed`
- [x] **4.5:** Verify AC10 strict non-destructive boundary (`git diff origin/main...HEAD --name-only` contains ZERO files under `apps/web-platform/`, `.github/workflows/apply-web-platform-infra.yml`, `.github/workflows/web-platform-release.yml`, `tests/scripts/lib/destroy-guard-filter-web-platform.jq`, `tests/scripts/lib/apply-refusals.sh`, runtime `plugins/soleur/`, `docs/legal/`, or `scripts/encryption-posture-ledger.json`).
