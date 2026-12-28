# Tasks — Gate G1 Layer 2 Disposable Hetzner LUKS Rehearsal Harness (`Ref #14081`)

- [x] **1.1** Run 2026-12-28 Class R read-only telemetry baseline checks and obtain binding CTO Technical Rulings Items 1–3.
- [x] **1.2** Author plan, decision-challenges, session-state, and tasks artifacts in `feat-one-shot-14081-web1-luks-rehearsal`.
- [x] **2.1** Write standalone Terraform root `infra/web1-luks-rehearsal/` (`main.tf`, `variables.tf`, `rehearsal.tf`, `outputs.tf`, `cloud-init-seed.sh`, `cloud-init-adopt.sh`, `.terraform.lock.hcl`, `.pr-plan-skip`, `.gitignore`, `tests/rehearsal-guardrails.tftest.hcl`, `main.test.sh`).
- [x] **2.2** Write fail-closed plan-shape guard `scripts/web1-luks-rehearsal-plan-shape.sh` and pre-F read-only volume metadata parity verifier `tests/scripts/lib/web1-luks-rehearsal-gate.sh`.
- [x] **2.3** Write manual-only AP-024 workflow `.github/workflows/web1-luks-rehearsal.yml` (`preview`, `rehearse`, `teardown`, `teardown_only`).
- [x] **2.4** Write offline unit & mutation suites `tests/scripts/test-web1-luks-rehearsal-plan-shape.sh` and `tests/scripts/test-web1-luks-rehearsal-workflow.sh`.
- [x] **2.5** Wire CI, census, and runbook updates (`r2-state-move.sh`, `r2-state-move.test.sh`, `r2-p4-fence.test.sh`, `infra-validation.yml`, `test-all.sh`, `test-affected-paths.sh`, `suite-durations.tsv`, `suite-shard-legs.tsv`, `lint-orphan-consumed-workflows.txt`, `test-relevance-paths.sh`, `web1-replacement-dispatch-evidence-package.md` §3.5).
- [x] **3.1** Run all local Terraform, shell, and repo-guard test suites to 100% green.
- [ ] **3.2** Push draft PR (`Ref #14081`), run multi-seat review including mandatory CLO M6 compliance re-review, fix all P1/P2 findings inline, archive KB artifacts, mark ready, merge, and verify post-merge.
